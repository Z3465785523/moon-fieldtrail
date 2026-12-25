///|
/// File-store failure categories: filesystem I/O, JSONL syntax/structure with
/// line information, or a decoded event chain that fails verify().
#derive(Eq, Debug)
pub(all) enum FileStoreError {
  FileIo(String)
  Format(JsonlDecodeError)
  Chain(VerifyError)
}

///|
/// Stable machine-readable error code used by CLI output and checked APIs.
pub fn FileStoreError::code(self : FileStoreError) -> String {
  match self {
    FileIo(_) => "FILE_IO"
    Format(_) => "FORMAT"
    Chain(error) => error.code
  }
}

///|
/// Readable description of a file-store error, including line/offset or
/// verification code/sequence when available.
pub fn FileStoreError::message(self : FileStoreError) -> String {
  match self {
    FileIo(message) => "file I/O error: " + message
    Format(error) =>
      "invalid JSONL at line " +
      error.line.to_string() +
      " offset " +
      error.offset.to_string() +
      ": " +
      error.message
    Chain(error) =>
      "hash chain invalid: " +
      error.code +
      " at seq " +
      error.seq.to_string() +
      ": " +
      error.message
  }
}

///|
/// A verified ledger loaded from a JSONL file together with its verify summary.
pub(all) struct LoadedLedger {
  ledger : Ledger
  summary : VerifySummary
}

///|
/// Construct a ledger only after verifying the supplied event chain. An empty
/// array is a valid empty ledger; an invalid chain is rejected.
pub fn Ledger::from_events(
  events : Array[AuditEvent],
) -> Result[Ledger, VerifyError] {
  match verify(events) {
    Err(error) => Err(error)
    Ok(_) => Ok(ledger_from_verified_events(events))
  }
}

///|
fn ledger_from_verified_events(events : Array[AuditEvent]) -> Ledger {
  let head = if events.is_empty() {
    genesis_hash()
  } else {
    events[events.length() - 1].hash
  }
  { items: clone_events(events), next_seq: events.length() + 1, head, }
}

///|
async fn read_file_text(path : String) -> Result[String, String] {
  Ok(@fs.read_text(path)) catch {
    error => Err("failed to read \"" + path + "\": " + error.to_string())
  }
}

///|
async fn remove_temp_file(path : String) -> Unit {
  let _ = try {
    @fs.remove(path, allow_missing=true)
    Ok(())
  } catch {
    _ => Err(())
  }
}

///|
async fn write_text_atomic(
  path : String,
  content : String,
) -> Result[Unit, FileStoreError] {
  let temp_path = path + ".tmp"
  let write_result : Result[Unit, String] = try {
    @fs.write_text(temp_path, content)
    Ok(())
  } catch {
    error => Err(error.to_string())
  }
  match write_result {
    Err(message) => {
      remove_temp_file(temp_path)
      Err(
        FileIo(
          "failed to write temporary file for \"" + path + "\": " + message,
        ),
      )
    }
    Ok(_) => {
      let rename_result : Result[Unit, String] = try {
        @fs.rename(temp_path, path, replace=true)
        Ok(())
      } catch {
        error => Err(error.to_string())
      }
      match rename_result {
        Ok(_) => Ok(())
        Err(message) => {
          remove_temp_file(temp_path)
          Err(FileIo("failed to replace \"" + path + "\": " + message))
        }
      }
    }
  }
}

///|
/// Read one JSONL ledger file, decode every event strictly, and verify the
/// whole hash chain. The file is read-only here; errors distinguish I/O,
/// JSONL line/format failures, and chain verification failures.
pub async fn read_ledger_file(
  path : String,
) -> Result[LoadedLedger, FileStoreError] {
  let text = match read_file_text(path) {
    Ok(text) => text
    Err(message) => return Err(FileIo(message))
  }
  let events = match decode_events_jsonl(text) {
    Ok(events) => events
    Err(error) => return Err(Format(error))
  }
  let summary = match verify(events) {
    Ok(summary) => summary
    Err(error) => return Err(Chain(error))
  }
  Ok({ ledger: ledger_from_verified_events(events), summary, })
}

///|
/// Overwrite a JSONL ledger file with canonical events (one per line and a
/// trailing newline for non-empty ledgers). The ledger is verified first, and
/// the file is written to a sibling temporary file then renamed into place.
/// A failed write leaves the previous target file untouched when possible.
pub async fn save_ledger_file(
  path : String,
  ledger : Ledger,
) -> Result[Unit, FileStoreError] {
  let events = ledger.events()
  match verify(events) {
    Err(error) => return Err(Chain(error))
    Ok(_) => ()
  }
  write_text_atomic(path, events_to_jsonl(events))
}

///|
/// Safely append one audited operation to a JSONL ledger file. A missing or
/// empty file starts from genesis with seq 1. An existing file is decoded and
/// verified before the new event is computed; a corrupted file is rejected
/// without changing it. No-op changes leave the file untouched. On success the
/// complete canonical JSONL is written via a temporary file and rename.
///
/// This compatibility API requires a valid action/before/after shape; invalid
/// combinations behave as a no-op. New callers should use
/// `try_append_to_file` to get an explicit error for invalid payloads.
///
/// This store is single-writer: concurrent writers are not coordinated and
/// can overwrite each other's updates.
pub async fn append_to_file(
  path : String,
  meta : AuditMeta,
  before : Value?,
  after : Value?,
  policy : Policy,
) -> Result[AuditEvent?, FileStoreError] {
  let exists = Ok(@fs.exists(path)) catch {
    error => Err("failed to check \"" + path + "\": " + error.to_string())
  }
  let ledger = match exists {
    Err(message) => return Err(FileIo(message))
    Ok(false) => Ledger::new()
    Ok(true) =>
      match read_ledger_file(path) {
        Ok(loaded) => loaded.ledger
        Err(error) => return Err(error)
      }
  }
  let appended = ledger.append(meta, before, after, policy)
  match appended {
    None => Ok(None)
    Some(event) => {
      let events = ledger.events()
      match ensure_parent_directory(path) {
        Err(message) => return Err(FileIo(message))
        Ok(_) => ()
      }
      match write_text_atomic(path, events_to_jsonl(events)) {
        Ok(_) => Ok(Some(clone_event(event)))
        Err(error) => Err(error)
      }
    }
  }
}

///|
/// Checked file append: validate the action payload shape before reading or
/// touching the ledger file. Invalid input returns `InvalidActionPayload` and
/// leaves the file unchanged; a valid no-op returns `Ok(None)` with unchanged
/// bytes; valid writes reuse the same atomic append path as append_to_file.
pub async fn try_append_to_file(
  path : String,
  meta : AuditMeta,
  before : Value?,
  after : Value?,
  policy : Policy,
) -> Result[AuditEvent?, AppendError] {
  match validate_action_payload(meta.action, before, after) {
    Err(message) => return Err(InvalidActionPayload(message))
    Ok(_) => ()
  }
  match append_to_file(path, meta, before, after, policy) {
    Ok(event) => Ok(event)
    Err(error) => Err(AppendFile(error))
  }
}

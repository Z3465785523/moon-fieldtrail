///|
/// A lightweight external anchor for a verified ledger prefix. It contains
/// only metadata (no event values, actor, or reason).
#derive(Eq, Debug)
pub(all) struct Checkpoint {
  version : Int32
  seq : Int32
  records : Int32
  head_hash : String
}

///|
/// A readable checkpoint structure or text encoding error.
#derive(Eq, Debug)
pub(all) struct CheckpointError {
  code : String
  message : String
}

///|
/// Failure categories for checkpoint files.
#derive(Eq, Debug)
pub(all) enum CheckpointFileError {
  CheckpointFileMissing(String)
  CheckpointFileIo(String)
  CheckpointFormat(CheckpointError)
  CheckpointTargetUnsafe(String)
}

///|
pub fn CheckpointFileError::code(self : CheckpointFileError) -> String {
  match self {
    CheckpointFileMissing(_) => "FILE_MISSING"
    CheckpointFileIo(_) => "FILE_IO"
    CheckpointFormat(_) => "FORMAT"
    CheckpointTargetUnsafe(_) => "UNSAFE_TARGET"
  }
}

///|
pub fn CheckpointFileError::message(self : CheckpointFileError) -> String {
  match self {
    CheckpointFileMissing(path) => "checkpoint file not found: " + path
    CheckpointFileIo(message) => "checkpoint file I/O error: " + message
    CheckpointFormat(error) =>
      "invalid checkpoint: " + error.code + ": " + error.message
    CheckpointTargetUnsafe(message) => "unsafe checkpoint target: " + message
  }
}

///|
/// Failure while anchoring a verified ledger against a checkpoint.
#derive(Eq, Debug)
pub(all) enum AnchorError {
  InvalidCheckpoint(CheckpointError)
  ChainError(VerifyError)
  Rollback(Int32, Int32, Int32, Int32)
  AnchorMismatch(Int32, String, String)
}

///|
pub fn AnchorError::code(self : AnchorError) -> String {
  match self {
    InvalidCheckpoint(_) => "INVALID_CHECKPOINT"
    ChainError(_) => "CHAIN_INVALID"
    Rollback(_, _, _, _) => "ROLLBACK"
    AnchorMismatch(_, _, _) => "ANCHOR_MISMATCH"
  }
}

///|
pub fn AnchorError::message(self : AnchorError) -> String {
  match self {
    InvalidCheckpoint(error) =>
      "invalid checkpoint: " + error.code + ": " + error.message
    ChainError(error) =>
      "hash chain invalid: " +
      error.code +
      " at seq " +
      error.seq.to_string() +
      ": " +
      error.message
    Rollback(anchor_seq, anchor_records, current_seq, current_records) =>
      "rollback or truncation detected: anchor seq=" +
      anchor_seq.to_string() +
      " records=" +
      anchor_records.to_string() +
      ", current seq=" +
      current_seq.to_string() +
      " records=" +
      current_records.to_string()
    AnchorMismatch(seq, _expected_hash, _actual_hash) =>
      "anchor head hash does not match the event at seq " + seq.to_string()
  }
}

///|
/// Result of verifying a ledger against a checkpoint. `summary` is the current
/// full verify result; anchor fields describe the confirmed prefix, and
/// unanchored fields count records beyond that prefix.
#derive(Eq, Debug)
pub(all) struct AnchoredSummary {
  summary : VerifySummary
  current_records : Int32
  current_seq : Int32
  anchor_seq : Int32
  anchor_records : Int32
  anchor_hash : String
  unanchored_records : Int32
  has_unanchored_records : Bool
}

///|
fn checkpoint_validate(
  checkpoint : Checkpoint,
) -> Result[Unit, CheckpointError] {
  if checkpoint.version != 1 {
    return Err({
      code: "UNSUPPORTED_VERSION",
      message: "only checkpoint version 1 is supported",
    })
  }
  if checkpoint.seq < 0 {
    return Err({ code: "INVALID_SEQ", message: "checkpoint seq must be >= 0", })
  }
  if checkpoint.records < 0 {
    return Err({
      code: "INVALID_RECORDS",
      message: "checkpoint records must be >= 0",
    })
  }
  if checkpoint.seq != checkpoint.records {
    return Err({
      code: "SEQ_RECORDS_MISMATCH",
      message: "checkpoint seq must equal records",
    })
  }
  if !is_lower_hex_64(checkpoint.head_hash) {
    return Err({
      code: "INVALID_HASH",
      message: "checkpoint head_hash must be 64 lowercase hexadecimal characters",
    })
  }
  if checkpoint.seq == 0 && checkpoint.head_hash != genesis_hash() {
    return Err({
      code: "INVALID_HASH",
      message: "empty checkpoint must use the genesis head hash",
    })
  }
  Ok(())
}

///|
/// Construct a checkpoint only from a chain that passes verify(). An empty
/// event array produces the canonical empty checkpoint (seq=0, records=0,
/// genesis hash).
pub fn checkpoint_from_events(
  events : Array[AuditEvent],
) -> Result[Checkpoint, VerifyError] {
  match verify(events) {
    Err(error) => Err(error)
    Ok(summary) => {
      let seq = if events.is_empty() {
        0
      } else {
        events[events.length() - 1].seq
      }
      Ok({
        version: 1,
        seq,
        records: summary.records,
        head_hash: summary.head_hash,
      })
    }
  }
}

///|
pub fn Ledger::checkpoint(self : Ledger) -> Result[Checkpoint, VerifyError] {
  checkpoint_from_events(self.events())
}

///|
/// Deterministic compact JSON with fixed member order:
/// version, seq, records, head_hash. No trailing newline is included.
pub fn encode_checkpoint(checkpoint : Checkpoint) -> String {
  let buf = Buffer::Buffer()
  buf.write_string_utf8("{\"version\":")
  buf.write_string_utf8(checkpoint.version.to_string())
  buf.write_string_utf8(",\"seq\":")
  buf.write_string_utf8(checkpoint.seq.to_string())
  buf.write_string_utf8(",\"records\":")
  buf.write_string_utf8(checkpoint.records.to_string())
  buf.write_string_utf8(",\"head_hash\":")
  write_json_string(buf, checkpoint.head_hash)
  buf.write_string_utf8("}")
  @utf8.decode_lossy(buf.to_bytes())
}

///|
fn checkpoint_check_unknown_fields(
  fields : Map[String, Value],
) -> Result[Unit, CheckpointError] {
  let keys : Array[String] = []
  for key, _ in fields {
    keys.push(key)
  }
  keys.sort_by(fn(a, b) { a.lexical_compare(b) })
  for key in keys {
    if key != "version" &&
      key != "seq" &&
      key != "records" &&
      key != "head_hash" {
      return Err({
        code: "UNKNOWN_FIELD",
        message: "unknown checkpoint field: " + key,
      })
    }
  }
  Ok(())
}

///|
fn checkpoint_required_int(
  fields : Map[String, Value],
  key : String,
) -> Result[Int64, CheckpointError] {
  match fields.get(key) {
    None =>
      Err({ code: "MISSING_FIELD", message: "missing required field: " + key, })
    Some(IntVal(number)) => Ok(number)
    Some(other) =>
      Err({
        code: "INVALID_TYPE",
        message: "checkpoint field " +
        key +
        " must be an integer, got " +
        other.kind(),
      })
  }
}

///|
fn checkpoint_required_nonnegative_int32(
  fields : Map[String, Value],
  key : String,
  invalid_code : String,
) -> Result[Int32, CheckpointError] {
  let number = match checkpoint_required_int(fields, key) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if number < 0L {
    Err({ code: invalid_code, message: "checkpoint " + key + " must be >= 0", })
  } else if number > 2147483647L {
    Err({
      code: invalid_code,
      message: "checkpoint " + key + " is outside the supported Int32 range",
    })
  } else {
    Ok(number.to_int())
  }
}

///|
fn checkpoint_required_string(
  fields : Map[String, Value],
  key : String,
) -> Result[String, CheckpointError] {
  match fields.get(key) {
    None =>
      Err({ code: "MISSING_FIELD", message: "missing required field: " + key, })
    Some(StrVal(text)) => Ok(text)
    Some(other) =>
      Err({
        code: "INVALID_TYPE",
        message: "checkpoint field " +
        key +
        " must be a string, got " +
        other.kind(),
      })
  }
}

///|
/// Parse checkpoint text strictly. JSON syntax errors and structure errors are
/// both reported as readable CheckpointError values.
pub fn parse_checkpoint(text : String) -> Result[Checkpoint, CheckpointError] {
  let value = match parse_json(text) {
    Err(error) =>
      return Err({
        code: "JSON_SYNTAX",
        message: "JSON syntax error at offset " +
        error.offset.to_string() +
        ": " +
        error.message,
      })
    Ok(value) => value
  }
  let fields = match value {
    ObjVal(fields) => fields
    _ =>
      return Err({
        code: "INVALID_OBJECT",
        message: "checkpoint must be a JSON object, got " + value.kind(),
      })
  }
  match checkpoint_check_unknown_fields(fields) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let version_number = match checkpoint_required_int(fields, "version") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  if version_number != 1L {
    return Err({
      code: "UNSUPPORTED_VERSION",
      message: "only checkpoint version 1 is supported",
    })
  }
  let seq = match
    checkpoint_required_nonnegative_int32(fields, "seq", "INVALID_SEQ") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let records = match
    checkpoint_required_nonnegative_int32(fields, "records", "INVALID_RECORDS") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let head_hash = match checkpoint_required_string(fields, "head_hash") {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let checkpoint = { version: 1, seq, records, head_hash, }
  match checkpoint_validate(checkpoint) {
    Err(error) => Err(error)
    Ok(_) => Ok(checkpoint)
  }
}

///|
/// Verify the current event chain first, then validate and compare the
/// checkpoint. Chain errors take precedence over checkpoint errors. The input
/// events and checkpoint are not modified.
pub fn verify_with_checkpoint(
  events : Array[AuditEvent],
  checkpoint : Checkpoint,
) -> Result[AnchoredSummary, AnchorError] {
  let summary = match verify(events) {
    Err(error) => return Err(ChainError(error))
    Ok(summary) => summary
  }
  match checkpoint_validate(checkpoint) {
    Err(error) => return Err(InvalidCheckpoint(error))
    Ok(_) => ()
  }
  let current_records = summary.records
  let current_seq = if events.is_empty() {
    0
  } else {
    events[events.length() - 1].seq
  }
  if current_records < checkpoint.records || current_seq < checkpoint.seq {
    return Err(
      Rollback(checkpoint.seq, checkpoint.records, current_seq, current_records),
    )
  }
  if checkpoint.seq > 0 {
    let anchored_event = events[checkpoint.seq - 1]
    if anchored_event.hash != checkpoint.head_hash {
      return Err(
        AnchorMismatch(
          checkpoint.seq,
          checkpoint.head_hash,
          anchored_event.hash,
        ),
      )
    }
  }
  let unanchored_records = current_records - checkpoint.records
  Ok({
    summary,
    current_records,
    current_seq,
    anchor_seq: checkpoint.seq,
    anchor_records: checkpoint.records,
    anchor_hash: checkpoint.head_hash,
    unanchored_records,
    has_unanchored_records: unanchored_records > 0,
  })
}

///|
/// Read and parse a checkpoint file. Missing files, other I/O failures, and
/// malformed checkpoint contents are reported as distinct error variants.
pub async fn read_checkpoint_file(
  path : String,
) -> Result[Checkpoint, CheckpointFileError] {
  let exists = Ok(@fs.exists(path)) catch {
    error => Err("failed to check \"" + path + "\": " + error.to_string())
  }
  match exists {
    Err(message) => return Err(CheckpointFileIo(message))
    Ok(false) => return Err(CheckpointFileMissing(path))
    Ok(true) => ()
  }
  let text = match read_file_text(path) {
    Ok(text) => text
    Err(message) => return Err(CheckpointFileIo(message))
  }
  match parse_checkpoint(text) {
    Ok(checkpoint) => Ok(checkpoint)
    Err(error) => Err(CheckpointFormat(error))
  }
}

///|
/// Validate and atomically save a checkpoint file with a trailing newline via
/// a sibling temporary file and rename. A failed write leaves an existing
/// target untouched when possible.
pub async fn save_checkpoint_file(
  path : String,
  checkpoint : Checkpoint,
) -> Result[Unit, CheckpointFileError] {
  match checkpoint_validate(checkpoint) {
    Err(error) => return Err(CheckpointFormat(error))
    Ok(_) => ()
  }
  let content = encode_checkpoint(checkpoint) + "\n"
  match write_text_atomic(path, content) {
    Ok(_) => Ok(())
    Err(error) => Err(CheckpointFileIo(checkpoint_file_io_message(error)))
  }
}

///|
fn checkpoint_file_io_message(error : FileStoreError) -> String {
  match error {
    FileIo(message) => message
    other => other.message()
  }
}

///|
fn checkpoint_split_path(path : String) -> (String, String) {
  let mut last_sep = -1
  for index in 0..<path.length() {
    if path[index] == '/' || path[index] == '\\' {
      last_sep = index
    }
  }
  if last_sep < 0 {
    return (".", path)
  }
  let parent_end = if last_sep == 0 {
    1
  } else if last_sep == 2 && path.length() > 2 && path[1] == ':' {
    3
  } else {
    last_sep
  }
  let parent = path[:parent_end].to_owned()
  let name = path[last_sep + 1:].to_owned()
  (parent, name)
}

///|
fn checkpoint_join_path(dir : String, name : String) -> String {
  if name.is_empty() {
    dir
  } else if dir.has_suffix("/") || dir.has_suffix("\\") {
    dir + name
  } else {
    dir + "/" + name
  }
}

///|
async fn checkpoint_realpath(path : String) -> Result[String, String] {
  Ok(@fs.realpath(path)) catch {
    error =>
      Err("failed to resolve path \"" + path + "\": " + error.to_string())
  }
}

///|
/// Validate and atomically save a checkpoint file while protecting the
/// ledger from path-alias overwrites. The checkpoint target must not resolve
/// to the ledger (including `.`/`..`, relative/absolute, symlink, or case
/// aliases), and an existing target must already be a valid checkpoint file;
/// otherwise nothing is written and `CheckpointTargetUnsafe` is returned.
/// Existing valid checkpoint files may be updated atomically.
pub async fn save_checkpoint_file_for_ledger(
  checkpoint_path : String,
  checkpoint : Checkpoint,
  ledger_path : String,
) -> Result[Unit, CheckpointFileError] {
  match checkpoint_validate(checkpoint) {
    Err(error) => return Err(CheckpointFormat(error))
    Ok(_) => ()
  }
  let ledger_real = match checkpoint_realpath(ledger_path) {
    Ok(path) => path
    Err(message) => return Err(CheckpointFileIo(message))
  }
  let exists = Ok(@fs.exists(checkpoint_path)) catch {
    error =>
      Err("failed to check \"" + checkpoint_path + "\": " + error.to_string())
  }
  match exists {
    Err(message) => return Err(CheckpointFileIo(message))
    Ok(true) => {
      let target_real = match checkpoint_realpath(checkpoint_path) {
        Ok(path) => path
        Err(message) => return Err(CheckpointFileIo(message))
      }
      if target_real == ledger_real {
        return Err(
          CheckpointTargetUnsafe(
            "checkpoint path resolves to the ledger file: " + checkpoint_path,
          ),
        )
      }
      let text = match read_file_text(checkpoint_path) {
        Ok(text) => text
        Err(message) => return Err(CheckpointFileIo(message))
      }
      match parse_checkpoint(text) {
        Err(_) =>
          return Err(
            CheckpointTargetUnsafe(
              "refusing to overwrite existing non-checkpoint file: " +
              checkpoint_path,
            ),
          )
        Ok(_) => ()
      }
    }
    Ok(false) => {
      let (parent, name) = checkpoint_split_path(checkpoint_path)
      let parent_real = match checkpoint_realpath(parent) {
        Ok(path) => path
        Err(message) => return Err(CheckpointFileIo(message))
      }
      let candidate = checkpoint_join_path(parent_real, name)
      if candidate == ledger_real {
        return Err(
          CheckpointTargetUnsafe(
            "checkpoint path resolves to the ledger file: " + checkpoint_path,
          ),
        )
      }
    }
  }
  save_checkpoint_file(checkpoint_path, checkpoint)
}

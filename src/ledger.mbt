///|
/// In-memory append-only audit ledger. Records are only added with the next
/// sequence number and previous hash; there is no edit or remove API.
pub struct Ledger {
  items : Array[AuditEvent]
  mut next_seq : Int32
  mut head : String
}

///|
pub fn Ledger::new() -> Ledger {
  { items: [], next_seq: 1, head: genesis_hash(), }
}

///|
fn sorted_field_names(fields : Map[String, Value]) -> Array[String] {
  let keys : Array[String] = []
  for key, _ in fields {
    keys.push(key)
  }
  keys.sort_by(fn(a, b) { a.lexical_compare(b) })
  keys
}

///|
fn collect_added(
  value : Value,
  prefix : String,
  out : Array[FieldChange],
) -> Unit {
  match value {
    ObjVal(fields) => {
      let keys = sorted_field_names(fields)
      if keys.is_empty() {
        let path = if prefix.is_empty() { "$" } else { prefix }
        out.push(Added(path, value))
      } else {
        for key in keys {
          match fields.get(key) {
            Some(child) => collect_added(child, append_path(prefix, key), out)
            None => ()
          }
        }
      }
    }
    _ => {
      let path = if prefix.is_empty() { "$" } else { prefix }
      out.push(Added(path, value))
    }
  }
}

///|
fn collect_removed(
  value : Value,
  prefix : String,
  out : Array[FieldChange],
) -> Unit {
  match value {
    ObjVal(fields) => {
      let keys = sorted_field_names(fields)
      if keys.is_empty() {
        let path = if prefix.is_empty() { "$" } else { prefix }
        out.push(Removed(path, value))
      } else {
        for key in keys {
          match fields.get(key) {
            Some(child) => collect_removed(child, append_path(prefix, key), out)
            None => ()
          }
        }
        if !prefix.is_empty() {
          out.push(Removed(prefix, ObjVal(Map([]))))
        }
      }
    }
    _ => {
      let path = if prefix.is_empty() { "$" } else { prefix }
      out.push(Removed(path, value))
    }
  }
}

///|
/// Produce raw field changes for one operation. UPDATE uses recursive diff.
/// CREATE and DELETE walk object leaves so the policy can allow one field
/// while redacting a sibling nested field. Arrays stay atomic.
pub fn raw_changes_for(
  action : Action,
  before : Value?,
  after : Value?,
) -> Array[FieldChange] {
  let out : Array[FieldChange] = []
  match (action, before, after) {
    (Create, None, Some(value)) => collect_added(value, "", out)
    (Update, Some(old), Some(new_val)) => return diff_values(old, new_val)
    (Delete, Some(value), None) => collect_removed(value, "", out)
    _ => ()
  }
  out
}

///|
/// Failure categories for checked append operations. Invalid action payload
/// shapes are reported separately from file-store failures.
#derive(Eq, Debug)
pub(all) enum AppendError {
  InvalidActionPayload(String)
  AppendFile(FileStoreError)
}

///|
pub fn AppendError::code(self : AppendError) -> String {
  match self {
    InvalidActionPayload(_) => "INVALID_ACTION_PAYLOAD"
    AppendFile(error) => error.code()
  }
}

///|
pub fn AppendError::message(self : AppendError) -> String {
  match self {
    InvalidActionPayload(message) => "invalid action payload: " + message
    AppendFile(error) => error.message()
  }
}

///|
pub fn AppendError::store_error(self : AppendError) -> FileStoreError? {
  match self {
    InvalidActionPayload(_) => None
    AppendFile(error) => Some(error)
  }
}

///|
/// Validate the action/before/after payload shape shared by record and
/// checked append APIs. Create accepts only after, update requires both, and
/// delete accepts only before.
pub fn validate_action_payload(
  action : Action,
  before : Value?,
  after : Value?,
) -> Result[Unit, String] {
  match action {
    Create =>
      match (before, after) {
        (None, Some(_)) => ()
        (Some(_), _) =>
          return Err("create accepts after only; before is not allowed")
        (None, None) => return Err("create requires after")
      }
    Update =>
      match (before, after) {
        (Some(_), Some(_)) => ()
        _ => return Err("update requires both before and after")
      }
    Delete =>
      match (before, after) {
        (Some(_), None) => ()
        (_, Some(_)) =>
          return Err("delete accepts before only; after is not allowed")
        (None, None) => return Err("delete requires before")
      }
  }
  Ok(())
}

///|
fn append_redacted_changes(
  self : Ledger,
  meta : AuditMeta,
  changes : Array[FieldChange],
) -> AuditEvent? {
  if changes.is_empty() {
    return None
  }
  let draft = draft_event(meta, self.next_seq, self.head, changes)
  let event = with_computed_hash(draft)
  self.items.push(event)
  self.next_seq += 1
  self.head = event.hash
  Some(clone_event(event))
}

///|
/// Compute changes, apply policy before hashing/storage, and append one event.
/// Returns None when no change survives the policy. This compatibility API
/// requires a valid action/before/after shape; invalid combinations also
/// return None. New callers should use `Ledger::try_append` to distinguish
/// invalid input from a genuine no-op.
pub fn Ledger::append(
  self : Ledger,
  meta : AuditMeta,
  before : Value?,
  after : Value?,
  policy : Policy,
) -> AuditEvent? {
  let redacted = apply_policy(
    raw_changes_for(meta.action, before, after),
    policy,
  )
  append_redacted_changes(self, meta, redacted)
}

///|
/// Checked append: validate the action payload shape before computing or
/// storing changes. Invalid combinations return `InvalidActionPayload`;
/// valid operations with no surviving change return `Ok(None)`.
pub fn Ledger::try_append(
  self : Ledger,
  meta : AuditMeta,
  before : Value?,
  after : Value?,
  policy : Policy,
) -> Result[AuditEvent?, AppendError] {
  match validate_action_payload(meta.action, before, after) {
    Err(message) => Err(InvalidActionPayload(message))
    Ok(_) => Ok(self.append(meta, before, after, policy))
  }
}

///|
/// Append changes that are already safe to store. Useful for adapters that
/// computed and redacted changes themselves. An empty list is a no-op.
/// Non-empty object payloads are fail-closed to path-only Redacted changes
/// because they cannot carry per-child policy decisions; atomic values such
/// as scalars, arrays, and empty objects are preserved.
pub fn Ledger::append_redacted(
  self : Ledger,
  meta : AuditMeta,
  changes : Array[FieldChange],
) -> AuditEvent? {
  append_redacted_changes(self, meta, sanitize_redacted_changes(changes))
}

///|
/// Defensive copy of records in append order.
pub fn Ledger::events(self : Ledger) -> Array[AuditEvent] {
  clone_events(self.items)
}

///|
pub fn Ledger::record_count(self : Ledger) -> Int32 {
  self.items.length()
}

///|
pub fn Ledger::head_hash(self : Ledger) -> String {
  self.head
}

///|
/// Return one entity's audit trail in append order. Match both type and id.
pub fn history(
  events : Array[AuditEvent],
  entity_type : String,
  entity_id : String,
) -> Array[AuditEvent] {
  let result : Array[AuditEvent] = []
  for event in events {
    if event.entity_type == entity_type && event.entity_id == entity_id {
      result.push(clone_event(event))
    }
  }
  result
}

///|
pub fn Ledger::history(
  self : Ledger,
  entity_type : String,
  entity_id : String,
) -> Array[AuditEvent] {
  history(self.items, entity_type, entity_id)
}

///|
pub fn Ledger::to_jsonl(self : Ledger) -> String {
  events_to_jsonl(self.items)
}

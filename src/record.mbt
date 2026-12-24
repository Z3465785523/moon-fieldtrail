///|
/// Failure categories for one record operation. Input validation errors are
/// separate from file-store and existing ledger failures.
#derive(Eq, Debug)
pub(all) enum RecordError {
  InvalidRecordInput(String)
  RecordFile(FileStoreError)
}

///|
pub fn RecordError::code(self : RecordError) -> String {
  match self {
    InvalidRecordInput(_) => "INVALID_RECORD_INPUT"
    RecordFile(FileIo(_)) => "FILE_IO"
    RecordFile(Format(_)) => "FORMAT"
    RecordFile(Chain(_)) => "CHAIN_INVALID"
  }
}

///|
pub fn RecordError::message(self : RecordError) -> String {
  match self {
    InvalidRecordInput(message) => "invalid record input: " + message
    RecordFile(error) => error.message()
  }
}

///|
/// Return the underlying file-store error when validation allowed the
/// operation to reach the ledger file.
pub fn RecordError::store_error(self : RecordError) -> FileStoreError? {
  match self {
    InvalidRecordInput(_) => None
    RecordFile(error) => Some(error)
  }
}

///|
/// Result of recording one event. `Recorded` carries the newly sealed event;
/// `NoChange` means the operation produced no surviving change after policy
/// and the ledger file was not touched or created.
#derive(Eq, Debug)
pub(all) enum RecordOutcome {
  Recorded(AuditEvent)
  NoChange
}

///|
/// Return a defensive copy of the recorded event, or None for a no-op.
pub fn RecordOutcome::event(self : RecordOutcome) -> AuditEvent? {
  match self {
    Recorded(event) => Some(clone_event(event))
    NoChange => None
  }
}

///|
pub fn RecordOutcome::is_no_change(self : RecordOutcome) -> Bool {
  match self {
    Recorded(_) => false
    NoChange => true
  }
}

///|
fn record_validate_payload(
  action : Action,
  before : Value?,
  after : Value?,
) -> Result[Unit, RecordError] {
  match action {
    Create =>
      match (before, after) {
        (None, Some(_)) => ()
        (Some(_), _) =>
          return Err(
            InvalidRecordInput(
              "create accepts after only; before is not allowed",
            ),
          )
        (None, None) => return Err(InvalidRecordInput("create requires after"))
      }
    Update =>
      match (before, after) {
        (Some(_), Some(_)) => ()
        _ =>
          return Err(
            InvalidRecordInput("update requires both before and after"),
          )
      }
    Delete =>
      match (before, after) {
        (Some(_), None) => ()
        (_, Some(_)) =>
          return Err(
            InvalidRecordInput(
              "delete accepts before only; after is not allowed",
            ),
          )
        (None, None) => return Err(InvalidRecordInput("delete requires before"))
      }
  }
  Ok(())
}

///|
/// A reusable record request with a small builder for optional values, reason,
/// and policy adjustments before executing the atomic append.
#derive(Eq, Debug)
pub(all) struct RecordRequest {
  path : String
  meta : AuditMeta
  before : Value?
  after : Value?
  policy : Policy
}

///|
pub fn RecordRequest::new(
  path : String,
  meta : AuditMeta,
  before : Value?,
  after : Value?,
  policy : Policy,
) -> RecordRequest {
  { path, meta, before, after, policy, }
}

///|
pub fn RecordRequest::with_policy(
  self : RecordRequest,
  policy : Policy,
) -> RecordRequest {
  { ..self, policy, }
}

///|
pub fn RecordRequest::with_reason(
  self : RecordRequest,
  reason : String?,
) -> RecordRequest {
  { ..self, meta: { ..self.meta, reason, }, }
}

///|
pub fn RecordRequest::with_meta(
  self : RecordRequest,
  meta : AuditMeta,
) -> RecordRequest {
  { ..self, meta, }
}

///|
pub fn RecordRequest::with_before(
  self : RecordRequest,
  before : Value?,
) -> RecordRequest {
  { ..self, before, }
}

///|
pub fn RecordRequest::with_after(
  self : RecordRequest,
  after : Value?,
) -> RecordRequest {
  { ..self, after, }
}

///|
/// Validate metadata fields and the action/before/after payload shape without
/// touching the ledger file.
pub fn RecordRequest::validate(
  self : RecordRequest,
) -> Result[Unit, RecordError] {
  if self.meta.actor.is_empty() {
    return Err(InvalidRecordInput("actor must not be empty"))
  }
  if self.meta.occurred_at.is_empty() {
    return Err(InvalidRecordInput("occurred_at must not be empty"))
  }
  if self.meta.entity_type.is_empty() {
    return Err(InvalidRecordInput("entity_type must not be empty"))
  }
  if self.meta.entity_id.is_empty() {
    return Err(InvalidRecordInput("entity_id must not be empty"))
  }
  record_validate_payload(self.meta.action, self.before, self.after)
}

///|
/// Validate this request's metadata and action payload, then append it through
/// the existing atomic file store.
pub async fn RecordRequest::execute(
  self : RecordRequest,
) -> Result[RecordOutcome, RecordError] {
  match self.validate() {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  match
    append_to_file(self.path, self.meta, self.before, self.after, self.policy) {
    Ok(Some(event)) => Ok(Recorded(event))
    Ok(None) => Ok(NoChange)
    Err(error) => Err(RecordFile(error))
  }
}

///|
/// Validate one record operation and append it through the existing atomic
/// file store. Metadata fields must be non-empty; reason may be absent or
/// explicitly empty. Action payload rules match the CLI: create needs only
/// after, update needs both before and after, delete needs only before.
pub async fn record_to_file(
  path : String,
  meta : AuditMeta,
  before : Value?,
  after : Value?,
  policy : Policy,
) -> Result[RecordOutcome, RecordError] {
  RecordRequest::new(path, meta, before, after, policy).execute()
}

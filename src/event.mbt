///|
/// Previous-hash value for the first event of every ledger.
pub fn genesis_hash() -> String {
  "0000000000000000000000000000000000000000000000000000000000000000"
}

///|
pub fn Action::as_str(self : Action) -> String {
  match self {
    Create => "create"
    Update => "update"
    Delete => "delete"
  }
}

///|
/// Caller-supplied context for one audited operation. FieldTrail records these
/// values but does not authenticate the actor. Do not place secrets in reason.
#derive(Eq, Debug)
pub(all) struct AuditMeta {
  occurred_at : String
  actor : String
  action : Action
  entity_type : String
  entity_id : String
  reason : String?
}

///|
/// One immutable audit entry. `hash` is the lowercase hex SHA-256 of the
/// canonical payload (all fields except hash itself).
#derive(Eq, Debug)
pub(all) struct AuditEvent {
  version : Int32
  seq : Int32
  occurred_at : String
  actor : String
  action : Action
  entity_type : String
  entity_id : String
  reason : String?
  changes : Array[FieldChange]
  prev_hash : String
  hash : String
}

///|
/// Build an unsigned draft with version 1 and an empty hash. Use
/// with_computed_hash (or Ledger::append) to seal it before storing.
pub fn draft_event(
  meta : AuditMeta,
  seq : Int32,
  prev_hash : String,
  changes : Array[FieldChange],
) -> AuditEvent {
  {
    version: 1,
    seq,
    occurred_at: meta.occurred_at,
    actor: meta.actor,
    action: meta.action,
    entity_type: meta.entity_type,
    entity_id: meta.entity_id,
    reason: meta.reason,
    changes: clone_changes(changes),
    prev_hash,
    hash: "",
  }
}

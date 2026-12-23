///|
/// Invalid query parameters. Every variant carries enough information for a
/// readable message and stable equality in tests.
#derive(Eq, Debug)
pub(all) enum QueryError {
  InvalidOffset(Int32)
  InvalidLimit(Int32)
  InvalidMinSeq(Int32)
  InvalidMaxSeq(Int32)
  InvalidSeqRange(Int32, Int32)
  InvalidPathPattern(String)
}

///|
pub fn QueryError::message(self : QueryError) -> String {
  match self {
    InvalidOffset(value) => "offset must be >= 0, got " + value.to_string()
    InvalidLimit(value) => "limit must be > 0, got " + value.to_string()
    InvalidMinSeq(value) =>
      "min_seq must be a positive integer, got " + value.to_string()
    InvalidMaxSeq(value) =>
      "max_seq must be a positive integer, got " + value.to_string()
    InvalidSeqRange(min_seq, max_seq) =>
      "min_seq (" +
      min_seq.to_string() +
      ") must not be greater than max_seq (" +
      max_seq.to_string() +
      ")"
    InvalidPathPattern(pattern) => "invalid path pattern: " + pattern
  }
}

///|
/// Optional AND filters plus offset/limit pagination. A fresh AuditQuery has
/// no filters, offset 0 and no limit. Public fields allow struct-update syntax
/// such as `{ ..AuditQuery::new(), actor: Some("cs:li") }`.
#derive(Eq, Debug)
pub(all) struct AuditQuery {
  entity_type : String?
  entity_id : String?
  actor : String?
  action : Action?
  min_seq : Int32?
  max_seq : Int32?
  path_pattern : String?
  offset : Int32
  limit : Int32?
}

///|
pub fn AuditQuery::new() -> AuditQuery {
  {
    entity_type: None,
    entity_id: None,
    actor: None,
    action: None,
    min_seq: None,
    max_seq: None,
    path_pattern: None,
    offset: 0,
    limit: None,
  }
}

///|
/// One filtered, paginated result. `total_matched` is counted before
/// pagination; `events` contains fresh event/change copies in input order.
#derive(Eq, Debug)
pub(all) struct QueryPage {
  total_matched : Int32
  offset : Int32
  limit : Int32?
  events : Array[AuditEvent]
}

///|
fn validate_query(query : AuditQuery) -> Result[Unit, QueryError] {
  if query.offset < 0 {
    return Err(InvalidOffset(query.offset))
  }
  match query.limit {
    Some(limit) => if limit <= 0 { return Err(InvalidLimit(limit)) }
    None => ()
  }
  match query.min_seq {
    Some(value) => if value <= 0 { return Err(InvalidMinSeq(value)) }
    None => ()
  }
  match query.max_seq {
    Some(value) => if value <= 0 { return Err(InvalidMaxSeq(value)) }
    None => ()
  }
  match (query.min_seq, query.max_seq) {
    (Some(min_seq), Some(max_seq)) =>
      if min_seq > max_seq {
        return Err(InvalidSeqRange(min_seq, max_seq))
      }
    _ => ()
  }
  match query.path_pattern {
    Some(pattern) =>
      match split_path(pattern) {
        None => return Err(InvalidPathPattern(pattern))
        Some(_) => ()
      }
    None => ()
  }
  Ok(())
}

///|
fn event_matches_query(event : AuditEvent, query : AuditQuery) -> Bool {
  match query.entity_type {
    Some(expected) => if event.entity_type != expected { return false }
    None => ()
  }
  match query.entity_id {
    Some(expected) => if event.entity_id != expected { return false }
    None => ()
  }
  match query.actor {
    Some(expected) => if event.actor != expected { return false }
    None => ()
  }
  match query.action {
    Some(expected) => if event.action != expected { return false }
    None => ()
  }
  match query.min_seq {
    Some(min_seq) => if event.seq < min_seq { return false }
    None => ()
  }
  match query.max_seq {
    Some(max_seq) => if event.seq > max_seq { return false }
    None => ()
  }
  match query.path_pattern {
    Some(pattern) => {
      let mut matched = false
      for change in event.changes {
        if !matched && path_matches(pattern, change.path()) {
          matched = true
        }
      }
      if !matched {
        return false
      }
    }
    None => ()
  }
  true
}

///|
/// Filter an already ordered event array without modifying it. All configured
/// conditions are combined with AND; matching events keep their input order.
/// `path_pattern` matches an event when at least one change path matches, and
/// returned events keep their complete original `changes` array.
pub fn query_events(
  events : Array[AuditEvent],
  query : AuditQuery,
) -> Result[QueryPage, QueryError] {
  match validate_query(query) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let matched : Array[AuditEvent] = []
  for event in events {
    if event_matches_query(event, query) {
      matched.push(event)
    }
  }
  let total_matched = matched.length()
  let page : Array[AuditEvent] = []
  let offset = query.offset
  match query.limit {
    None => {
      let mut index = offset
      while index < total_matched {
        let event = matched[index]
        page.push({ ..event, changes: event.changes.copy(), })
        index += 1
      }
    }
    Some(limit) => {
      let mut index = offset
      let mut taken = 0
      while index < total_matched && taken < limit {
        let event = matched[index]
        page.push({ ..event, changes: event.changes.copy(), })
        index += 1
        taken += 1
      }
    }
  }
  Ok({ total_matched, offset, limit: query.limit, events: page, })
}

///|
/// Read-only query over the ledger's verified events. The ledger itself,
/// its sequence state and head hash are not changed.
pub fn Ledger::query(
  self : Ledger,
  query : AuditQuery,
) -> Result[QueryPage, QueryError] {
  query_events(self.events(), query)
}

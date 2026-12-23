///|
fn q_meta(
  action : @src.Action,
  actor : String,
  entity_type : String,
  entity_id : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-24T10:00:00Z",
    actor,
    action,
    entity_type,
    entity_id,
    reason: Some("query test"),
  }
}

///|
fn q_ledger() -> @src.Ledger {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(q_meta(@src.Create, "cs:li", "User", "u-1"), [
      @src.Added("profile.name", @src.StrVal("Ada")),
      @src.Redacted("profile.contact.phone"),
      @src.Added("email", @src.StrVal("ada@example.com")),
    ]),
  )
  ignore(
    ledger.append_redacted(q_meta(@src.Update, "cs:wang", "User", "u-2"), [
      @src.Changed("profile.name", @src.StrVal("Ada"), @src.StrVal("Grace")),
      @src.Changed(
        "profile.contact.phone",
        @src.StrVal("111"),
        @src.StrVal("222"),
      ),
      @src.Removed("legacy.note", @src.StrVal("old")),
    ]),
  )
  ignore(
    ledger.append_redacted(q_meta(@src.Delete, "cs:li", "Order", "u-1"), [
      @src.Redacted("profile.phone"),
      @src.Removed("items", @src.ArrVal([@src.IntVal(1L)])),
    ]),
  )
  ignore(
    ledger.append_redacted(q_meta(@src.Update, "cs:wang", "User", "u-1"), [
      @src.Changed(
        "email",
        @src.StrVal("ada@example.com"),
        @src.StrVal("new@example.com"),
      ),
      @src.Changed(
        "profile.contact.phone",
        @src.StrVal("222"),
        @src.StrVal("333"),
      ),
      @src.Added("status", @src.StrVal("active")),
    ]),
  )
  let empty_change_event = @src.with_computed_hash(
    @src.draft_event(
      q_meta(@src.Delete, "auditor", "User", "u-3"),
      ledger.record_count() + 1,
      ledger.head_hash(),
      [],
    ),
  )
  let events = ledger.events()
  events.push(empty_change_event)
  @src.Ledger::from_events(events).unwrap()
}

///|
fn q_seqs(events : Array[@src.AuditEvent]) -> Array[Int32] {
  let out : Array[Int32] = []
  for event in events {
    out.push(event.seq)
  }
  out
}

///|
test "empty query returns all events in original order" {
  let ledger = q_ledger()
  let events = ledger.events()
  let page = @src.query_events(events, @src.AuditQuery::new()).unwrap()
  assert_eq(page.total_matched, 5)
  assert_eq(page.offset, 0)
  assert_eq(page.limit, None)
  assert_eq(page.events, events)
  assert_eq(q_seqs(page.events), [1, 2, 3, 4, 5])
}

///|
test "empty ledger and empty event array query successfully" {
  let page = @src.Ledger::new().query(@src.AuditQuery::new()).unwrap()
  assert_eq(page.total_matched, 0)
  assert_eq(page.offset, 0)
  assert_eq(page.limit, None)
  assert_eq(page.events, [])
  let empty : Array[@src.AuditEvent] = []
  let page2 = @src.query_events(empty, {
    ..@src.AuditQuery::new(),
    offset: 0,
    limit: Some(3),
  }).unwrap()
  assert_eq(page2.total_matched, 0)
  assert_eq(page2.events, [])
}

///|
test "entity_type and entity_id filters are exact and case-sensitive" {
  let events = q_ledger().events()
  let users = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_type: Some("User"),
  }).unwrap()
  assert_eq(users.total_matched, 4)
  assert_eq(q_seqs(users.events), [1, 2, 4, 5])
  let lower = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_type: Some("user"),
  }).unwrap()
  assert_eq(lower.total_matched, 0)
  let id_page = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_id: Some("u-1"),
  }).unwrap()
  assert_eq(id_page.total_matched, 3)
  assert_eq(q_seqs(id_page.events), [1, 3, 4])
  let id_miss = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_id: Some("u-10"),
  }).unwrap()
  assert_eq(id_miss.total_matched, 0)
  let cross = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_type: Some("User"),
    entity_id: Some("u-1"),
  }).unwrap()
  assert_eq(cross.total_matched, 2)
  assert_eq(q_seqs(cross.events), [1, 4])
}

///|
test "actor filter is exact and case-sensitive" {
  let events = q_ledger().events()
  let li = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    actor: Some("cs:li"),
  }).unwrap()
  assert_eq(li.total_matched, 2)
  assert_eq(q_seqs(li.events), [1, 3])
  let lower = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    actor: Some("CS:LI"),
  }).unwrap()
  assert_eq(lower.total_matched, 0)
  let partial = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    actor: Some("li"),
  }).unwrap()
  assert_eq(partial.total_matched, 0)
}

///|
test "action filter distinguishes create, update, and delete" {
  let events = q_ledger().events()
  let created = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    action: Some(@src.Create),
  }).unwrap()
  assert_eq(q_seqs(created.events), [1])
  let updated = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    action: Some(@src.Update),
  }).unwrap()
  assert_eq(q_seqs(updated.events), [2, 4])
  let deleted = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    action: Some(@src.Delete),
  }).unwrap()
  assert_eq(deleted.total_matched, 2)
  assert_eq(q_seqs(deleted.events), [3, 5])
}

///|
test "seq range filters include both boundaries" {
  let events = q_ledger().events()
  let range = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    min_seq: Some(2),
    max_seq: Some(4),
  }).unwrap()
  assert_eq(range.total_matched, 3)
  assert_eq(q_seqs(range.events), [2, 3, 4])
  let exact = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    min_seq: Some(3),
    max_seq: Some(3),
  }).unwrap()
  assert_eq(q_seqs(exact.events), [3])
  let min_only = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    min_seq: Some(5),
  }).unwrap()
  assert_eq(q_seqs(min_only.events), [5])
  let max_only = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    max_seq: Some(1),
  }).unwrap()
  assert_eq(q_seqs(max_only.events), [1])
  let outside = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    min_seq: Some(10),
    max_seq: Some(20),
  }).unwrap()
  assert_eq(outside.total_matched, 0)
}

///|
test "invalid seq bounds return readable query errors" {
  let events = q_ledger().events()
  let min_zero = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    min_seq: Some(0),
  }).unwrap_err()
  assert_eq(min_zero, @src.InvalidMinSeq(0))
  assert_true(min_zero.message().contains("min_seq"))
  let max_negative = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    max_seq: Some(-2),
  }).unwrap_err()
  assert_eq(max_negative, @src.InvalidMaxSeq(-2))
  assert_true(max_negative.message().contains("max_seq"))
  let reversed = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    min_seq: Some(4),
    max_seq: Some(2),
  }).unwrap_err()
  assert_eq(reversed, @src.InvalidSeqRange(4, 2))
  assert_true(reversed.message().contains("min_seq"))
}

///|
test "exact path pattern keeps complete event changes" {
  let events = q_ledger().events()
  let page = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("email"),
  }).unwrap()
  assert_eq(page.total_matched, 2)
  assert_eq(q_seqs(page.events), [1, 4])
  assert_eq(page.events[0].changes.length(), 3)
  assert_eq(page.events[1].changes.length(), 3)
  assert_eq(page.events[0], events[0])
  assert_eq(page.events[1], events[3])
  let miss = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("profile.none"),
  }).unwrap()
  assert_eq(miss.total_matched, 0)
}

///|
test "single and double star path patterns match the right events" {
  let events = q_ledger().events()
  let single = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("profile.*.phone"),
  }).unwrap()
  assert_eq(single.total_matched, 3)
  assert_eq(q_seqs(single.events), [1, 2, 4])
  let double = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("profile.**.phone"),
  }).unwrap()
  assert_eq(double.total_matched, 4)
  assert_eq(q_seqs(double.events), [1, 2, 3, 4])
}

///|
test "redacted paths match but empty changes do not" {
  let events = q_ledger().events()
  let phone = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("profile.phone"),
  }).unwrap()
  assert_eq(q_seqs(phone.events), [3])
  assert_eq(phone.events[0].changes.length(), 2)
  assert_eq(phone.events[0].changes[0], @src.Redacted("profile.phone"))
  let any_change = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("**"),
  }).unwrap()
  assert_eq(any_change.total_matched, 4)
  assert_eq(q_seqs(any_change.events), [1, 2, 3, 4])
}

///|
test "invalid path patterns return a query error instead of no match" {
  let events = q_ledger().events()
  for pattern in ["", "profile..phone", "profile.", ".phone", "profile\\"] {
    let error = @src.query_events(events, {
      ..@src.AuditQuery::new(),
      path_pattern: Some(pattern),
    }).unwrap_err()
    assert_eq(error, @src.InvalidPathPattern(pattern))
    assert_true(error.message().contains("invalid path pattern"))
  }
}

///|
test "multiple filters combine with AND" {
  let events = q_ledger().events()
  let page = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_type: Some("User"),
    entity_id: Some("u-1"),
    actor: Some("cs:wang"),
    action: Some(@src.Update),
    min_seq: Some(4),
    max_seq: Some(4),
    path_pattern: Some("profile.contact.phone"),
  }).unwrap()
  assert_eq(page.total_matched, 1)
  assert_eq(q_seqs(page.events), [4])
  let miss = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    entity_type: Some("User"),
    entity_id: Some("u-1"),
    actor: Some("cs:li"),
    action: Some(@src.Update),
  }).unwrap()
  assert_eq(miss.total_matched, 0)
}

///|
test "offset and limit paginate while total_matched counts all filtered" {
  let events = q_ledger().events()
  let page = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 1,
    limit: Some(2),
  }).unwrap()
  assert_eq(page.total_matched, 5)
  assert_eq(page.offset, 1)
  assert_eq(page.limit, Some(2))
  assert_eq(q_seqs(page.events), [2, 3])
  let first = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 0,
    limit: Some(2),
  }).unwrap()
  assert_eq(first.total_matched, 5)
  assert_eq(q_seqs(first.events), [1, 2])
}

///|
test "offset beyond total and limit beyond remaining are handled naturally" {
  let events = q_ledger().events()
  let tail = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 3,
    limit: Some(5),
  }).unwrap()
  assert_eq(tail.total_matched, 5)
  assert_eq(q_seqs(tail.events), [4, 5])
  let at_end = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 5,
    limit: Some(2),
  }).unwrap()
  assert_eq(at_end.total_matched, 5)
  assert_eq(at_end.events, [])
  let past_end = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 99,
    limit: Some(2),
  }).unwrap()
  assert_eq(past_end.total_matched, 5)
  assert_eq(past_end.events, [])
  let unlimited = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 2,
  }).unwrap()
  assert_eq(unlimited.total_matched, 5)
  assert_eq(unlimited.limit, None)
  assert_eq(q_seqs(unlimited.events), [3, 4, 5])
  let capped = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: 0,
    limit: Some(10),
  }).unwrap()
  assert_eq(q_seqs(capped.events), [1, 2, 3, 4, 5])
}

///|
test "invalid offset and limit return readable query errors" {
  let events = q_ledger().events()
  let negative_offset = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    offset: -1,
  }).unwrap_err()
  assert_eq(negative_offset, @src.InvalidOffset(-1))
  assert_true(negative_offset.message().contains("offset"))
  let zero_limit = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    limit: Some(0),
  }).unwrap_err()
  assert_eq(zero_limit, @src.InvalidLimit(0))
  assert_true(zero_limit.message().contains("limit"))
  let negative_limit = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    limit: Some(-3),
  }).unwrap_err()
  assert_eq(negative_limit, @src.InvalidLimit(-3))
}

///|
test "query results are defensive copies of events and changes" {
  let ledger = q_ledger()
  let events = ledger.events()
  let original = events[0]
  let page = ledger.query(@src.AuditQuery::new()).unwrap()
  page.events[0] = { ..page.events[0], actor: "mallory", }
  assert_eq(events[0], original)
  let page2 = ledger.query(@src.AuditQuery::new()).unwrap()
  page2.events[0].changes.push(@src.Redacted("injected.path"))
  assert_eq(events[0].changes.length(), original.changes.length())
  assert_eq(ledger.events()[0], original)
}

///|
test "ledger query is read-only and leaves head and verification unchanged" {
  let ledger = q_ledger()
  let count_before = ledger.record_count()
  let head_before = ledger.head_hash()
  let verify_before = ledger.verify()
  let events_before = ledger.events()
  let all = ledger.query(@src.AuditQuery::new()).unwrap()
  assert_eq(all.events, events_before)
  let filtered = ledger
    .query({ ..@src.AuditQuery::new(), action: Some(@src.Delete), })
    .unwrap()
  assert_eq(q_seqs(filtered.events), [3, 5])
  assert_eq(ledger.record_count(), count_before)
  assert_eq(ledger.head_hash(), head_before)
  assert_eq(ledger.verify(), verify_before)
  assert_eq(ledger.events(), events_before)
}

///|
test "query preserves caller input order without sorting" {
  let events = q_ledger().events()
  let unordered = [events[4], events[0], events[2]]
  let page = @src.query_events(unordered, @src.AuditQuery::new()).unwrap()
  assert_eq(q_seqs(page.events), [5, 1, 3])
  let filtered = @src.query_events(unordered, {
    ..@src.AuditQuery::new(),
    min_seq: Some(3),
  }).unwrap()
  assert_eq(q_seqs(filtered.events), [5, 3])
}

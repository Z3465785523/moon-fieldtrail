///|
fn ledger_meta(
  action : @src.Action,
  entity_type : String,
  entity_id : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-20T10:00:00Z",
    actor: "cs:li",
    action,
    entity_type,
    entity_id,
    reason: Some("integration test"),
  }
}

///|
test "new ledger is empty and verifies with the genesis head" {
  let ledger = @src.Ledger::new()
  assert_eq(ledger.record_count(), 0)
  assert_eq(ledger.head_hash(), @src.genesis_hash())
  assert_eq(
    ledger.verify(),
    Ok({ records: 0, head_hash: @src.genesis_hash(), }),
  )
}

///|
test "append redacts nested fields before hashing and never serializes sensitive originals" {
  let ledger = @src.Ledger::new()
  let before = diff_object([
    ("email", @src.StrVal("old@example.com")),
    ("phone", @src.StrVal("13800138000")),
    (
      "profile",
      diff_object([
        ("level", @src.IntVal(1L)),
        ("note", @src.StrVal("private-old")),
      ]),
    ),
  ])
  let after = diff_object([
    ("email", @src.StrVal("new@example.com")),
    ("phone", @src.StrVal("13900139000")),
    (
      "profile",
      diff_object([
        ("level", @src.IntVal(2L)),
        ("note", @src.StrVal("private-new")),
      ]),
    ),
  ])
  let rules = @src.Policy::new()
    .with_rule("email", @src.Allow)
    .with_rule("profile.level", @src.Allow)
  let event = ledger
    .append(
      ledger_meta(@src.Update, "User", "u-1042"),
      Some(before),
      Some(after),
      rules,
    )
    .unwrap()
  assert_eq(event.seq, 1)
  assert_eq(event.prev_hash, @src.genesis_hash())
  assert_eq(event.changes, [
    @src.Changed(
      "email",
      @src.StrVal("old@example.com"),
      @src.StrVal("new@example.com"),
    ),
    @src.Redacted("phone"),
    @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
    @src.Redacted("profile.note"),
  ])
  assert_eq(event.hash.length(), 64)
  assert_eq(event.hash, @src.compute_event_hash(event))
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: event.hash, }))
  let text = ledger.to_jsonl()
  assert_eq(text, @src.encode_event(event) + "\n")
  assert_true(text.contains("old@example.com"))
  assert_true(text.contains("new@example.com"))
  assert_true(!text.contains("13800138000"))
  assert_true(!text.contains("13900139000"))
  assert_true(!text.contains("private-old"))
  assert_true(!text.contains("private-new"))
}

///|
test "create and delete walk object leaves so sibling policies stay independent" {
  let rules = @src.Policy::new()
    .with_rule("email", @src.Allow)
    .with_rule("profile.name", @src.Allow)
  let record = diff_object([
    ("email", @src.StrVal("ada@example.com")),
    (
      "profile",
      diff_object([
        ("phone", @src.StrVal("13800138000")),
        ("name", @src.StrVal("Ada")),
      ]),
    ),
  ])
  let created = @src.raw_changes_for(@src.Create, None, Some(record))
  let redacted = @src.apply_policy(created, rules)
  assert_eq(redacted, [
    @src.Added("email", @src.StrVal("ada@example.com")),
    @src.Added("profile.name", @src.StrVal("Ada")),
    @src.Redacted("profile.phone"),
  ])
  let deleted = @src.raw_changes_for(@src.Delete, Some(record), None)
  let redacted_delete = @src.apply_policy(deleted, rules)
  assert_eq(redacted_delete, [
    @src.Removed("email", @src.StrVal("ada@example.com")),
    @src.Removed("profile.name", @src.StrVal("Ada")),
    @src.Redacted("profile.phone"),
    @src.Redacted("profile"),
  ])
}

///|
test "no-op update does not change sequence or head" {
  let ledger = @src.Ledger::new()
  let rules = @src.Policy::new().with_rule("status", @src.Allow)
  let state = diff_object([("status", @src.StrVal("active"))])
  let first = ledger.append(
    ledger_meta(@src.Update, "User", "u-1"),
    Some(state),
    Some(state),
    rules,
  )
  assert_true(first is None)
  assert_eq(ledger.record_count(), 0)
  assert_eq(ledger.head_hash(), @src.genesis_hash())
  let next = ledger
    .append(
      ledger_meta(@src.Update, "User", "u-1"),
      Some(diff_object([("status", @src.StrVal("new"))])),
      Some(state),
      rules,
    )
    .unwrap()
  assert_eq(next.seq, 1)
}

///|
test "ledger chains sequences and supports entity history" {
  let ledger = @src.Ledger::new()
  let rules = @src.Policy::new().with_rule("status", @src.Allow)
  let e1 = ledger
    .append(
      ledger_meta(@src.Update, "User", "u-1"),
      Some(diff_object([("status", @src.StrVal("new"))])),
      Some(diff_object([("status", @src.StrVal("active"))])),
      rules,
    )
    .unwrap()
  let e2 = ledger
    .append(
      ledger_meta(@src.Create, "Order", "u-1"),
      None,
      Some(diff_object([("status", @src.StrVal("paid"))])),
      rules,
    )
    .unwrap()
  let e3 = ledger
    .append(
      ledger_meta(@src.Update, "User", "u-1"),
      Some(diff_object([("status", @src.StrVal("active"))])),
      Some(diff_object([("status", @src.StrVal("closed"))])),
      rules,
    )
    .unwrap()
  assert_eq(e1.seq, 1)
  assert_eq(e2.seq, 2)
  assert_eq(e3.seq, 3)
  assert_eq(e2.prev_hash, e1.hash)
  assert_eq(e3.prev_hash, e2.hash)
  assert_eq(ledger.head_hash(), e3.hash)
  assert_eq(ledger.verify(), Ok({ records: 3, head_hash: e3.hash, }))
  let user_history = ledger.history("User", "u-1")
  assert_eq(user_history.length(), 2)
  assert_eq(user_history[0].seq, 1)
  assert_eq(user_history[1].seq, 3)
  let order_history = ledger.history("Order", "u-1")
  assert_eq(order_history.length(), 1)
  assert_eq(order_history[0].seq, 2)
}

///|
test "returned event arrays are defensive copies" {
  let ledger = @src.Ledger::new()
  let e1 = ledger
    .append_redacted(ledger_meta(@src.Create, "User", "u-1"), [
      @src.Added("name", @src.StrVal("Ada")),
    ])
    .unwrap()
  let snapshot = ledger.events()
  snapshot[0] = { ..e1, actor: "attacker", }
  assert_eq(ledger.events()[0], e1)
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: e1.hash, }))
}

///|
test "empty redacted changes are not appended" {
  let ledger = @src.Ledger::new()
  let result = ledger.append_redacted(ledger_meta(@src.Update, "User", "u-1"), [])
  assert_true(result is None)
  assert_eq(ledger.record_count(), 0)
}

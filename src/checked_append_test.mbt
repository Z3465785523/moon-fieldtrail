///|
fn ca_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
fn ca_meta(action : @src.Action, entity_id : String) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-30T13:00:00Z",
    actor: "checked-api-tester",
    action,
    entity_type: "User",
    entity_id,
    reason: Some("checked append"),
  }
}

///|
test "try_append rejects invalid action payloads without changing ledger" {
  let ledger = @src.Ledger::new()
  let policy = @src.Policy::new().with_rule("email", @src.Allow)
  let before = ca_object([("email", @src.StrVal("old@example.com"))])
  let after = ca_object([("email", @src.StrVal("new@example.com"))])
  let invalid_cases : Array[(@src.Action, @src.Value?, @src.Value?, String)] = [
    (@src.Update, None, Some(after), "update requires both"),
    (@src.Update, Some(before), None, "update requires both"),
    (@src.Create, Some(before), Some(after), "create accepts after only"),
    (@src.Create, None, None, "create requires after"),
    (@src.Delete, Some(before), Some(after), "delete accepts before only"),
    (@src.Delete, None, None, "delete requires before"),
  ]
  for entry in invalid_cases {
    let (action, before_value, after_value, needle) = entry
    match
      ledger.try_append(
        ca_meta(action, "u-invalid"),
        before_value,
        after_value,
        policy,
      ) {
      Err(error) => {
        assert_eq(error.code(), "INVALID_ACTION_PAYLOAD")
        assert_true(error.message().contains(needle))
        assert_eq(error.store_error(), None)
      }
      Ok(_) => fail("expected invalid action payload error")
    }
  }
  assert_eq(ledger.record_count(), 0)
  assert_eq(ledger.head_hash(), @src.genesis_hash())
  assert_eq(
    ledger.verify(),
    Ok({ records: 0, head_hash: @src.genesis_hash(), }),
  )
  let noop = ledger
    .try_append(ca_meta(@src.Update, "u-1"), Some(before), Some(before), policy)
    .unwrap()
  assert_eq(noop, None)
  assert_eq(ledger.record_count(), 0)
  let created = ledger
    .try_append(ca_meta(@src.Create, "u-1"), None, Some(before), policy)
    .unwrap()
    .unwrap()
  assert_eq(created.seq, 1)
  assert_eq(ledger.record_count(), 1)
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: created.hash, }))
}

///|
async test "try_append_to_file rejects invalid payloads and preserves file or missing file" {
  let dir = @fs.tmpdir(prefix="fieldtrail-checked-")
  let path = dir + "/audit.jsonl"
  let policy = @src.Policy::new().with_rule("email", @src.Allow)
  let before = ca_object([("email", @src.StrVal("old@example.com"))])
  let after = ca_object([("email", @src.StrVal("new@example.com"))])
  let created = @src.append_to_file(
      path,
      ca_meta(@src.Create, "u-1"),
      None,
      Some(before),
      policy,
    )
    .unwrap()
    .unwrap()
  assert_eq(created.seq, 1)
  let bytes_before = @fs.read_text(path)
  let invalid_cases : Array[(@src.Action, @src.Value?, @src.Value?, String)] = [
    (@src.Update, None, Some(after), "update requires both"),
    (@src.Update, Some(before), None, "update requires both"),
    (@src.Create, Some(before), Some(after), "create accepts after only"),
    (@src.Create, None, None, "create requires after"),
    (@src.Delete, Some(before), Some(after), "delete accepts before only"),
    (@src.Delete, None, None, "delete requires before"),
  ]
  for entry in invalid_cases {
    let (action, before_value, after_value, needle) = entry
    match
      @src.try_append_to_file(
        path,
        ca_meta(action, "u-1"),
        before_value,
        after_value,
        policy,
      ) {
      Err(error) => {
        assert_eq(error.code(), "INVALID_ACTION_PAYLOAD")
        assert_true(error.message().contains(needle))
        assert_eq(error.store_error(), None)
      }
      Ok(_) => fail("expected invalid action payload error")
    }
    assert_eq(@fs.read_text(path), bytes_before)
    assert_true(!@fs.exists(path + ".tmp"))
  }
  let noop = @src.try_append_to_file(
    path,
    ca_meta(@src.Update, "u-1"),
    Some(before),
    Some(before),
    policy,
  ).unwrap()
  assert_eq(noop, None)
  assert_eq(@fs.read_text(path), bytes_before)
  let updated = @src.try_append_to_file(
      path,
      ca_meta(@src.Update, "u-1"),
      Some(before),
      Some(after),
      policy,
    )
    .unwrap()
    .unwrap()
  assert_eq(updated.seq, 2)
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.summary.records, 2)
  assert_eq(loaded.summary.head_hash, updated.hash)
  assert_true(@fs.read_text(path).has_prefix(bytes_before))
  let missing = dir + "/missing.jsonl"
  match
    @src.try_append_to_file(
      missing,
      ca_meta(@src.Delete, "u-missing"),
      Some(before),
      Some(after),
      policy,
    ) {
    Err(error) => assert_eq(error.code(), "INVALID_ACTION_PAYLOAD")
    Ok(_) => fail("expected invalid payload on missing file")
  }
  assert_true(!@fs.exists(missing))
  let noop_missing = @src.try_append_to_file(
    missing,
    ca_meta(@src.Update, "u-missing"),
    Some(before),
    Some(before),
    policy,
  ).unwrap()
  assert_eq(noop_missing, None)
  assert_true(!@fs.exists(missing))
  @fs.remove(dir, recursive=true, allow_missing=true)
}

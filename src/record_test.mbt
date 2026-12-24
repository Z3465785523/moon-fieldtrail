///|
fn rec_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
fn rec_meta(
  action : @src.Action,
  actor : String,
  entity_id : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-30T09:00:00Z",
    actor,
    action,
    entity_type: "User",
    entity_id,
    reason: Some("record test"),
  }
}

///|
async fn rec_expect_invalid(
  path : String,
  meta : @src.AuditMeta,
  before : @src.Value?,
  after : @src.Value?,
  needle : String,
) -> Unit {
  match @src.record_to_file(path, meta, before, after, @src.Policy::new()) {
    Err(@src.InvalidRecordInput(message)) =>
      assert_true(message.contains(needle))
    Err(error) => fail("expected invalid record input, got " + error.message())
    Ok(_) => fail("expected invalid record input")
  }
}

///|
async test "read_value_file reports missing, invalid JSON, and parsed values" {
  let dir = @fs.tmpdir(prefix="fieldtrail-record-")
  let missing = dir + "/missing.json"
  match @src.read_value_file(missing) {
    Err(@src.ValueFileMissing(path)) => assert_eq(path, missing)
    Err(error) => fail("expected missing value file, got " + error.message())
    Ok(_) => fail("expected missing value file")
  }
  let bad = dir + "/bad.json"
  @fs.write_text(bad, "{\"email\":")
  match @src.read_value_file(bad) {
    Err(@src.ValueFileJson(path, error)) => {
      assert_eq(path, bad)
      assert_true(error.offset > 0)
    }
    Err(error) => fail("expected JSON value file error, got " + error.message())
    Ok(_) => fail("expected JSON value file error")
  }
  let float_path = dir + "/float.json"
  @fs.write_text(float_path, "{\"amount\":1.5}")
  match @src.read_value_file(float_path) {
    Err(@src.ValueFileJson(path, _)) => assert_eq(path, float_path)
    Err(error) =>
      fail("expected unsupported float error, got " + error.message())
    Ok(_) => fail("expected unsupported float error")
  }
  let good = dir + "/good.json"
  @fs.write_text(
    good, "{\"email\":\"a@example.com\",\"count\":2,\"tags\":[true,null,\"中文\"]}",
  )
  let value = @src.read_value_file(good).unwrap()
  assert_eq(
    value,
    rec_object([
      ("email", @src.StrVal("a@example.com")),
      ("count", @src.IntVal(2L)),
      (
        "tags",
        @src.ArrVal([@src.BoolVal(true), @src.Null, @src.StrVal("中文")]),
      ),
    ]),
  )
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "record_to_file validates metadata and action payload shapes" {
  let dir = @fs.tmpdir(prefix="fieldtrail-record-")
  let path = dir + "/ledger.jsonl"
  let before = rec_object([("email", @src.StrVal("old@example.com"))])
  let after = rec_object([("email", @src.StrVal("new@example.com"))])
  rec_expect_invalid(
    path,
    rec_meta(@src.Create, "", "u-1"),
    None,
    Some(after),
    "actor",
  )
  rec_expect_invalid(
    path,
    { ..rec_meta(@src.Create, "alice", "u-1"), occurred_at: "", },
    None,
    Some(after),
    "occurred_at",
  )
  rec_expect_invalid(
    path,
    { ..rec_meta(@src.Create, "alice", "u-1"), entity_type: "", },
    None,
    Some(after),
    "entity_type",
  )
  rec_expect_invalid(
    path,
    { ..rec_meta(@src.Create, "alice", "u-1"), entity_id: "", },
    None,
    Some(after),
    "entity_id",
  )
  rec_expect_invalid(
    path,
    rec_meta(@src.Create, "alice", "u-1"),
    Some(before),
    Some(after),
    "create accepts after only",
  )
  rec_expect_invalid(
    path,
    rec_meta(@src.Create, "alice", "u-1"),
    None,
    None,
    "create requires after",
  )
  rec_expect_invalid(
    path,
    rec_meta(@src.Update, "alice", "u-1"),
    Some(before),
    None,
    "update requires both",
  )
  rec_expect_invalid(
    path,
    rec_meta(@src.Update, "alice", "u-1"),
    None,
    Some(after),
    "update requires both",
  )
  rec_expect_invalid(
    path,
    rec_meta(@src.Delete, "alice", "u-1"),
    Some(before),
    Some(after),
    "delete accepts before only",
  )
  rec_expect_invalid(
    path,
    rec_meta(@src.Delete, "alice", "u-1"),
    None,
    None,
    "delete requires before",
  )
  assert_true(!@fs.exists(path))
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "record_to_file creates missing directories and handles no-op files" {
  let dir = @fs.tmpdir(prefix="fieldtrail-record-")
  let path = dir + "/nested/deep/ledger.jsonl"
  let policy = @src.Policy::new().with_rule("email", @src.Allow)
  let secret = "RECORD-SECRET-SENTINEL"
  let record_value = rec_object([
    ("email", @src.StrVal("ada@example.com")),
    ("secret", @src.StrVal(secret)),
  ])
  let event = match
    @src.record_to_file(
      path,
      rec_meta(@src.Create, "alice", "u-1"),
      None,
      Some(record_value),
      policy,
    ) {
    Ok(@src.Recorded(event)) => event
    Ok(@src.NoChange) => fail("expected recorded event")
    Err(error) => fail(error.message())
  }
  assert_eq(event.seq, 1)
  assert_eq(event.changes.length(), 2)
  let text = @fs.read_text(path)
  assert_true(text.contains("ada@example.com"))
  assert_true(!text.contains(secret))
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.summary.records, 1)
  assert_eq(loaded.ledger.verify(), Ok(loaded.summary))
  let bytes_before = @fs.read_text(path)
  match
    @src.record_to_file(
      path,
      rec_meta(@src.Update, "alice", "u-1"),
      Some(record_value),
      Some(record_value),
      policy,
    ) {
    Ok(@src.NoChange) => ()
    Ok(@src.Recorded(_)) => fail("expected no-op update")
    Err(error) => fail(error.message())
  }
  assert_eq(@fs.read_text(path), bytes_before)
  let omit_policy = @src.Policy::new().with_rule("*", @src.Omit)
  let absent = dir + "/absent/ledger.jsonl"
  match
    @src.record_to_file(
      absent,
      rec_meta(@src.Update, "alice", "u-1"),
      Some(record_value),
      Some(record_value),
      omit_policy,
    ) {
    Ok(@src.NoChange) => ()
    Ok(@src.Recorded(_)) => fail("expected omitted no-op")
    Err(error) => fail(error.message())
  }
  assert_true(!@fs.exists(absent))
  assert_true(!@fs.exists(dir + "/absent"))
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "record_to_file appends update and delete with ordered policy rules" {
  let dir = @fs.tmpdir(prefix="fieldtrail-record-")
  let path = dir + "/ledger.jsonl"
  let policy = @src.Policy::new()
    .with_rule("*", @src.Allow)
    .with_rule("secret", @src.Redact)
  let secret_one = "RECORD-SECRET-ONE"
  let secret_two = "RECORD-SECRET-TWO"
  let before = rec_object([
    ("email", @src.StrVal("old@example.com")),
    ("secret", @src.StrVal(secret_one)),
  ])
  let after = rec_object([
    ("email", @src.StrVal("new@example.com")),
    ("secret", @src.StrVal(secret_two)),
  ])
  let first = match
    @src.record_to_file(
      path,
      rec_meta(@src.Create, "alice", "u-1"),
      None,
      Some(before),
      policy,
    ) {
    Ok(@src.Recorded(event)) => event
    Ok(@src.NoChange) => fail("expected create event")
    Err(error) => fail(error.message())
  }
  assert_eq(first.seq, 1)
  let after_first = @fs.read_text(path)
  let second = match
    @src.record_to_file(
      path,
      rec_meta(@src.Update, "alice", "u-1"),
      Some(before),
      Some(after),
      policy,
    ) {
    Ok(@src.Recorded(event)) => event
    Ok(@src.NoChange) => fail("expected update event")
    Err(error) => fail(error.message())
  }
  assert_eq(second.seq, 2)
  assert_eq(second.prev_hash, first.hash)
  let after_second = @fs.read_text(path)
  assert_true(after_second.has_prefix(after_first))
  assert_true(after_second.contains("new@example.com"))
  assert_true(!after_second.contains(secret_one))
  assert_true(!after_second.contains(secret_two))
  let third = match
    @src.record_to_file(
      path,
      rec_meta(@src.Delete, "alice", "u-1"),
      Some(after),
      None,
      policy,
    ) {
    Ok(@src.Recorded(event)) => event
    Ok(@src.NoChange) => fail("expected delete event")
    Err(error) => fail(error.message())
  }
  assert_eq(third.seq, 3)
  assert_eq(third.prev_hash, second.hash)
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.summary.records, 3)
  assert_eq(loaded.ledger.verify(), Ok(loaded.summary))
  let replay = loaded.ledger.replay("User", "u-1")
  assert_eq(replay.events_applied, 3)
  assert_eq(replay.deleted, true)
  assert_eq(replay.known_value("email"), None)
  assert_true(!replay.has_conflicts())
  let ordered_path = dir + "/ordered.jsonl"
  let ordered_policy = @src.Policy::new()
    .with_rule("*", @src.Omit)
    .with_rule("email", @src.Allow)
  let ordered = match
    @src.record_to_file(
      ordered_path,
      rec_meta(@src.Create, "alice", "u-2"),
      None,
      Some(before),
      ordered_policy,
    ) {
    Ok(@src.Recorded(event)) => event
    Ok(@src.NoChange) => fail("expected allowed email event")
    Err(error) => fail(error.message())
  }
  assert_eq(ordered.changes.length(), 1)
  assert_eq(ordered.changes[0].path(), "email")
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "record request builder and policy helpers preserve order" {
  let dir = @fs.tmpdir(prefix="fieldtrail-record-")
  let path = dir + "/builder.jsonl"
  assert_eq(@src.PolicyRule::Allow.as_str(), "allow")
  assert_eq(@src.PolicyRule::Redact.as_str(), "redact")
  assert_eq(@src.PolicyRule::Omit.as_str(), "omit")
  let base_rules = [("secret", @src.Redact), ("*", @src.Allow)]
  let base = @src.Policy::from_rules(base_rules)
  assert_eq(base.decision_for("secret"), @src.Allow)
  assert_eq(base.decision_for("public"), @src.Allow)
  let extended = base.with_rules([
    ("secret", @src.Redact),
    ("public", @src.Allow),
  ])
  assert_eq(extended.decision_for("secret"), @src.Redact)
  assert_eq(extended.decision_for("public"), @src.Allow)
  assert_eq(extended.decision_for("other"), @src.Allow)
  assert_eq(base.decision_for("secret"), @src.Allow)
  assert_eq(base.rules.length(), 2)
  let after = rec_object([
    ("public", @src.StrVal("builder@example.com")),
    ("secret", @src.StrVal("BUILDER-SECRET")),
  ])
  let meta = rec_meta(@src.Create, "alice", "u-builder")
  let request = @src.RecordRequest::new(
      path,
      meta,
      None,
      Some(after),
      @src.Policy::new(),
    )
    .with_reason(Some("builder reason"))
    .with_policy(@src.Policy::new().with_rule("public", @src.Allow))
  assert_eq(request.validate(), Ok(()))
  let invalid_request = request.with_meta(
    rec_meta(@src.Create, "", "u-builder"),
  )
  assert_eq(
    invalid_request.validate().unwrap_err().code(),
    "INVALID_RECORD_INPUT",
  )
  let outcome = request.execute().unwrap()
  assert_eq(outcome.is_no_change(), false)
  let event = outcome.event().unwrap()
  assert_eq(event.seq, 1)
  assert_eq(event.reason, Some("builder reason"))
  assert_eq(event.changes.length(), 2)
  assert_true(!@fs.read_text(path).contains("BUILDER-SECRET"))
  let no_change = @src.RecordRequest::new(
      path,
      rec_meta(@src.Update, "alice", "u-builder"),
      Some(after),
      Some(after),
      @src.Policy::new(),
    )
    .execute()
    .unwrap()
  assert_eq(no_change.is_no_change(), true)
  assert_eq(no_change.event(), None)
  let invalid = @src.RecordRequest::new(
      path,
      rec_meta(@src.Create, "", "u-builder"),
      None,
      Some(after),
      @src.Policy::new(),
    )
    .execute()
    .unwrap_err()
  assert_eq(invalid.store_error(), None)
  assert_eq(invalid.code(), "INVALID_RECORD_INPUT")
  let missing = dir + "/missing.json"
  let missing_error = @src.read_value_file(missing).unwrap_err()
  assert_eq(missing_error.path(), Some(missing))
  assert_eq(missing_error.code(), "VALUE_FILE_MISSING")
  assert_eq(missing_error.is_missing(), true)
  @fs.remove(dir, recursive=true, allow_missing=true)
}

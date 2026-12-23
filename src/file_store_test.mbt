///|
fn w2_meta(
  action : @src.Action,
  actor : String,
  reason : String?,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-23T10:00:00Z",
    actor,
    action,
    entity_type: "User",
    entity_id: "u-2042",
    reason,
  }
}

///|
fn w2_policy() -> @src.Policy {
  @src.Policy::new()
  .with_rule("email", @src.Allow)
  .with_rule("profile.level", @src.Allow)
}

///|
fn w2_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let map : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => map.set(key, value)
    }
  }
  @src.ObjVal(map)
}

///|
fn w2_event_ledger() -> @src.Ledger {
  let ledger = @src.Ledger::new()
  let policy = w2_policy()
  let record_v1 = w2_object([
    ("email", @src.StrVal("old@example.com")),
    ("phone", @src.StrVal("13800138000")),
    (
      "profile",
      w2_object([
        ("level", @src.IntVal(1L)),
        ("note", @src.StrVal("私密备注一")),
      ]),
    ),
  ])
  let record_v2 = w2_object([
    ("email", @src.StrVal("new@example.com")),
    ("phone", @src.StrVal("13900139000")),
    (
      "profile",
      w2_object([
        ("level", @src.IntVal(2L)),
        ("note", @src.StrVal("私密备注二")),
      ]),
    ),
  ])
  ignore(
    ledger.append(
      w2_meta(@src.Create, "cs:li", Some("创建用户")),
      None,
      Some(record_v1),
      policy,
    ),
  )
  ignore(
    ledger.append(
      w2_meta(@src.Update, "审计员", Some("调整资料")),
      Some(record_v1),
      Some(record_v2),
      policy,
    ),
  )
  ignore(
    ledger.append(
      w2_meta(@src.Delete, "cs:li", None),
      Some(record_v2),
      None,
      policy,
    ),
  )
  ledger
}

///|
fn w2_special_event() -> @src.AuditEvent {
  @src.with_computed_hash(
    @src.draft_event(
      w2_meta(@src.Update, "审计员", Some("中文原因")),
      1,
      @src.genesis_hash(),
      [
        @src.Added("profile\\.nickname", @src.StrVal("新昵称")),
        @src.Removed(
          "legacy.items",
          @src.ArrVal([@src.IntVal(1L), @src.Null, @src.BoolVal(true)]),
        ),
        @src.Changed(
          "root\\\\.branch\\.leaf",
          @src.Null,
          @src.ObjVal({ "金额": @src.IntVal(250L) }),
        ),
        @src.Redacted("profile.contact.phone"),
      ],
    ),
  )
}

///|
fn w2_replace_once(
  text : String,
  needle : String,
  replacement : String,
) -> String {
  match text.split_once(needle) {
    Some((before, after)) => before.to_owned() + replacement + after.to_owned()
    None => text
  }
}

///|
async fn w2_format_error(
  path : String,
  content : String,
) -> @src.JsonlDecodeError {
  @fs.write_text(path, content)
  match @src.read_ledger_file(path) {
    Err(@src.Format(error)) => error
    Err(other) => fail("expected format error, got " + other.message())
    Ok(_) => fail("expected format error, got Ok")
  }
}

///|
async fn w2_chain_error(path : String, content : String) -> @src.VerifyError {
  @fs.write_text(path, content)
  match @src.read_ledger_file(path) {
    Err(@src.Chain(error)) => error
    Err(other) => fail("expected chain error, got " + other.message())
    Ok(_) => fail("expected chain error, got Ok")
  }
}

///|
async fn w2_cleanup(dir : String) -> Unit {
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "file store saves and reads a one-event ledger" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/one.jsonl"
  let ledger = @src.Ledger::new()
  let event = ledger
    .append(
      w2_meta(@src.Create, "cs:li", Some("创建用户")),
      None,
      Some(w2_object([("email", @src.StrVal("ada@example.com"))])),
      w2_policy(),
    )
    .unwrap()
  match @src.save_ledger_file(path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let text = @fs.read_text(path)
  assert_eq(text, @src.events_to_jsonl([event]))
  assert_true(text.has_suffix("\n"))
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.summary.records, 1)
  assert_eq(loaded.summary.head_hash, event.hash)
  assert_eq(loaded.ledger.events(), [event])
  assert_eq(loaded.ledger.record_count(), 1)
  assert_eq(loaded.ledger.head_hash(), event.hash)
  assert_eq(loaded.ledger.verify(), Ok(loaded.summary))
  w2_cleanup(dir)
}

///|
async test "file store round-trips a multi-event Chinese ledger" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/multi.jsonl"
  let ledger = w2_event_ledger()
  let events = ledger.events()
  assert_eq(events.length(), 3)
  match @src.save_ledger_file(path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let text = @fs.read_text(path)
  assert_eq(text, @src.events_to_jsonl(events))
  assert_true(text.contains("创建用户"))
  assert_true(!text.contains("13800138000"))
  assert_true(!text.contains("13900139000"))
  assert_true(!text.contains("私密备注一"))
  assert_true(!text.contains("私密备注二"))
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.ledger.events(), events)
  assert_eq(loaded.summary.records, 3)
  assert_eq(loaded.summary.head_hash, events[2].hash)
  assert_eq(loaded.ledger.verify(), Ok(loaded.summary))
  w2_cleanup(dir)
}

///|
async test "file store round-trips all field change kinds and escaped paths" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/special.jsonl"
  let event = w2_special_event()
  assert_eq(@src.verify([event]), Ok({ records: 1, head_hash: event.hash, }))
  let ledger = @src.Ledger::from_events([event]).unwrap()
  match @src.save_ledger_file(path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.ledger.events(), [event])
  assert_eq(
    @src.encode_event(loaded.ledger.events()[0]),
    @src.encode_event(event),
  )
  let text = @fs.read_text(path)
  assert_true(text.contains("nickname"))
  assert_true(text.contains(".branch"))
  assert_true(text.contains(".leaf"))
  assert_true(text.contains("\\\\"))
  assert_true(text.contains("新昵称"))
  w2_cleanup(dir)
}

///|
async test "append_to_file resumes seq and prev_hash without changing old records" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/append.jsonl"
  let ledger = @src.Ledger::new()
  let first = ledger
    .append(
      w2_meta(@src.Create, "cs:li", Some("创建用户")),
      None,
      Some(w2_object([("email", @src.StrVal("old@example.com"))])),
      w2_policy(),
    )
    .unwrap()
  match @src.save_ledger_file(path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let old_text = @fs.read_text(path)
  let first_line = @src.encode_event(first)
  let appended = match
    @src.append_to_file(
      path,
      w2_meta(@src.Update, "cs:li", Some("修改邮箱")),
      Some(w2_object([("email", @src.StrVal("old@example.com"))])),
      Some(w2_object([("email", @src.StrVal("new@example.com"))])),
      w2_policy(),
    ) {
    Ok(Some(event)) => event
    Ok(None) => fail("expected an appended event")
    Err(error) => fail(error.message())
  }
  assert_eq(appended.seq, 2)
  assert_eq(appended.prev_hash, first.hash)
  let new_text = @fs.read_text(path)
  assert_true(new_text.has_prefix(first_line + "\n"))
  assert_eq(new_text, @src.events_to_jsonl([first, appended]))
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.ledger.events(), [first, appended])
  assert_eq(loaded.summary.records, 2)
  assert_eq(loaded.summary.head_hash, appended.hash)
  assert_eq(loaded.ledger.verify(), Ok(loaded.summary))
  assert_eq(old_text, first_line + "\n")
  w2_cleanup(dir)
}

///|
async test "no-op append leaves file bytes unchanged" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/noop.jsonl"
  let created = match
    @src.append_to_file(
      path,
      w2_meta(@src.Create, "cs:li", Some("创建用户")),
      None,
      Some(w2_object([("email", @src.StrVal("ada@example.com"))])),
      w2_policy(),
    ) {
    Ok(Some(event)) => event
    Ok(None) => fail("expected initial event")
    Err(error) => fail(error.message())
  }
  assert_eq(created.seq, 1)
  assert_eq(created.prev_hash, @src.genesis_hash())
  let bytes_before = @fs.read_text(path)
  let unchanged = match
    @src.append_to_file(
      path,
      w2_meta(@src.Update, "cs:li", None),
      Some(w2_object([("email", @src.StrVal("ada@example.com"))])),
      Some(w2_object([("email", @src.StrVal("ada@example.com"))])),
      w2_policy(),
    ) {
    Ok(Some(_)) => fail("expected no-op append")
    Ok(None) => true
    Err(error) => fail(error.message())
  }
  assert_true(unchanged)
  assert_eq(@fs.read_text(path), bytes_before)
  let omit_policy = @src.Policy::new().with_rule("secret", @src.Omit)
  let omitted = match
    @src.append_to_file(
      path,
      w2_meta(@src.Update, "cs:li", None),
      Some(w2_object([("secret", @src.StrVal("old-secret"))])),
      Some(w2_object([("secret", @src.StrVal("new-secret"))])),
      omit_policy,
    ) {
    Ok(Some(_)) => fail("expected Omit to produce no event")
    Ok(None) => true
    Err(error) => fail(error.message())
  }
  assert_true(omitted)
  assert_eq(@fs.read_text(path), bytes_before)
  let loaded = @src.read_ledger_file(path).unwrap()
  assert_eq(loaded.summary.records, 1)
  let absent = dir + "/absent.jsonl"
  match
    @src.append_to_file(
      absent,
      w2_meta(@src.Update, "cs:li", None),
      Some(w2_object([("email", @src.StrVal("x@example.com"))])),
      Some(w2_object([("email", @src.StrVal("x@example.com"))])),
      w2_policy(),
    ) {
    Ok(None) => ()
    Ok(Some(_)) => fail("expected no-op on absent file")
    Err(error) => fail(error.message())
  }
  assert_true(!@fs.exists(absent))
  w2_cleanup(dir)
}

///|
async test "missing file is an I/O error and empty file is a valid empty ledger" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let missing = dir + "/missing.jsonl"
  match @src.read_ledger_file(missing) {
    Err(@src.FileIo(message)) => {
      assert_true(message.contains("failed to read"))
      assert_true(message.contains("missing.jsonl"))
    }
    Err(other) => fail("expected I/O error, got " + other.message())
    Ok(_) => fail("expected missing file to fail")
  }
  let empty_path = dir + "/empty.jsonl"
  @fs.write_text(empty_path, "")
  let loaded = @src.read_ledger_file(empty_path).unwrap()
  assert_eq(loaded.summary.records, 0)
  assert_eq(loaded.summary.head_hash, @src.genesis_hash())
  assert_eq(loaded.ledger.record_count(), 0)
  assert_eq(@fs.read_text(empty_path), "")
  let appended = match
    @src.append_to_file(
      empty_path,
      w2_meta(@src.Create, "cs:li", None),
      None,
      Some(w2_object([("email", @src.StrVal("new@example.com"))])),
      w2_policy(),
    ) {
    Ok(Some(event)) => event
    Ok(None) => fail("expected append to empty file")
    Err(error) => fail(error.message())
  }
  assert_eq(appended.seq, 1)
  assert_eq(appended.prev_hash, @src.genesis_hash())
  let reloaded = @src.read_ledger_file(empty_path).unwrap()
  assert_eq(reloaded.summary.records, 1)
  assert_eq(reloaded.ledger.events(), [appended])
  w2_cleanup(dir)
}

///|
async test "saving into a missing directory returns an I/O error" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let bad_path = dir + "/missing-dir/ledger.jsonl"
  match @src.save_ledger_file(bad_path, @src.Ledger::new()) {
    Err(@src.FileIo(message)) =>
      assert_true(message.contains("failed to write"))
    Err(other) => fail("expected I/O error, got " + other.message())
    Ok(_) => fail("expected save into missing directory to fail")
  }
  w2_cleanup(dir)
}

///|
async test "file store reports JSONL syntax, structure, and line errors" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/bad.jsonl"
  let line = @src.encode_event(w2_event_ledger().events()[0])
  let error = w2_format_error(path, "{\"version\":1")
  assert_eq(error.line, 1)
  assert_true(error.offset > 0)
  assert_true(error.message.contains("JSON syntax error"))
  let missing = w2_replace_once(line, "\"actor\":\"cs:li\",", "")
  let error = w2_format_error(path, missing + "\n")
  assert_eq(error.line, 1)
  assert_true(error.message.contains("$.actor"))
  assert_true(error.message.contains("missing required field"))
  let extra = w2_replace_once(
    line, "\"version\":1", "\"version\":1,\"extra\":true",
  )
  let error = w2_format_error(path, extra + "\n")
  assert_eq(error.line, 1)
  assert_true(error.message.contains("$.extra"))
  assert_true(error.message.contains("unknown field"))
  let wrong_type = w2_replace_once(line, "\"seq\":1", "\"seq\":\"1\"")
  let error = w2_format_error(path, wrong_type + "\n")
  assert_eq(error.line, 1)
  assert_true(error.message.contains("$.seq"))
  assert_true(error.message.contains("expected integer"))
  let redacted_with_value = w2_replace_once(
    line, "\"kind\":\"redacted\"", "\"kind\":\"redacted\",\"after\":\"secret\"",
  )
  let error = w2_format_error(path, redacted_with_value + "\n")
  assert_eq(error.line, 1)
  assert_true(error.message.contains("unknown field"))
  assert_true(error.message.contains("$.changes[1].after"))
  let blank = w2_format_error(path, line + "\n\n")
  assert_eq(blank.line, 2)
  assert_true(blank.message.contains("empty line"))
  let multiple = w2_format_error(path, line + line + "\n")
  assert_eq(multiple.line, 1)
  assert_true(multiple.message.contains("trailing content"))
  w2_cleanup(dir)
}

///|
async test "file store rejects tampered chains and keeps corrupt files unchanged on append" {
  let dir = @fs.tmpdir(prefix="fieldtrail-w2-")
  let path = dir + "/chain.jsonl"
  let events = w2_event_ledger().events()
  let lines = events.map(event => @src.encode_event(event))
  let tampered = w2_replace_once(
    lines.join("\n") + "\n",
    "\"actor\":\"审计员\"",
    "\"actor\":\"mallory\"",
  )
  let error = w2_chain_error(path, tampered)
  assert_eq(error.code, "HASH_MISMATCH")
  assert_eq(error.seq, 2)
  let deleted = lines[0] + "\n" + lines[2] + "\n"
  let error = w2_chain_error(path, deleted)
  assert_eq(error.code, "SEQ_NOT_CONTIGUOUS")
  assert_eq(error.seq, 2)
  let changed_prev = w2_replace_once(
    lines[1],
    "\"prev_hash\":\"" + events[0].hash + "\"",
    "\"prev_hash\":\"" + @src.genesis_hash() + "\"",
  )
  assert_true(changed_prev != lines[1])
  let relinked = lines[0] + "\n" + changed_prev + "\n" + lines[2] + "\n"
  let error = w2_chain_error(path, relinked)
  assert_eq(error.code, "PREV_HASH_MISMATCH")
  assert_eq(error.seq, 2)
  @fs.write_text(path, tampered)
  let before = @fs.read_text(path)
  match
    @src.append_to_file(
      path,
      w2_meta(@src.Update, "cs:li", None),
      Some(w2_object([("email", @src.StrVal("old@example.com"))])),
      Some(w2_object([("email", @src.StrVal("new@example.com"))])),
      w2_policy(),
    ) {
    Err(@src.Chain(error)) => {
      assert_eq(error.code, "HASH_MISMATCH")
      assert_eq(error.seq, 2)
    }
    Err(other) => fail("expected chain error, got " + other.message())
    Ok(_) => fail("expected append on tampered chain to fail")
  }
  assert_eq(@fs.read_text(path), before)
  let bad_format = w2_replace_once(lines[0], "\"actor\":\"cs:li\",", "") + "\n"
  @fs.write_text(path, bad_format)
  match
    @src.append_to_file(
      path,
      w2_meta(@src.Update, "cs:li", None),
      Some(w2_object([("email", @src.StrVal("old@example.com"))])),
      Some(w2_object([("email", @src.StrVal("new@example.com"))])),
      w2_policy(),
    ) {
    Err(@src.Format(error)) => {
      assert_eq(error.line, 1)
      assert_true(error.message.contains("$.actor"))
    }
    Err(other) => fail("expected format error, got " + other.message())
    Ok(_) => fail("expected append on bad format to fail")
  }
  assert_eq(@fs.read_text(path), bad_format)
  w2_cleanup(dir)
}

///|
test "Ledger::from_events verifies chains before allowing appends" {
  let events = w2_event_ledger().events()
  let restored = @src.Ledger::from_events(events).unwrap()
  assert_eq(restored.events(), events)
  assert_eq(restored.record_count(), 3)
  assert_eq(restored.head_hash(), events[2].hash)
  let next = restored
    .append_redacted(w2_meta(@src.Update, "cs:li", None), [
      @src.Changed("x", @src.IntVal(1L), @src.IntVal(2L)),
    ])
    .unwrap()
  assert_eq(next.seq, 4)
  assert_eq(next.prev_hash, events[2].hash)
  assert_eq(restored.verify(), Ok({ records: 4, head_hash: next.hash, }))
  let empty = @src.Ledger::from_events([]).unwrap()
  assert_eq(empty.record_count(), 0)
  assert_eq(empty.head_hash(), @src.genesis_hash())
  let first = empty
    .append_redacted(w2_meta(@src.Create, "cs:li", None), [
      @src.Added("name", @src.StrVal("Ada")),
    ])
    .unwrap()
  assert_eq(first.seq, 1)
  assert_eq(first.prev_hash, @src.genesis_hash())
  let tampered = events.copy()
  tampered[1] = { ..tampered[1], actor: "mallory", }
  let error = @src.Ledger::from_events(tampered).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
  assert_eq(error.seq, 2)
}

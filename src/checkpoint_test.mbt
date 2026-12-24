///|
fn cp_meta(actor : String, action : @src.Action) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-27T10:00:00Z",
    actor,
    action,
    entity_type: "User",
    entity_id: "u-1",
    reason: None,
  }
}

///|
fn cp_ledger_with(actor : String, count : Int32) -> @src.Ledger {
  let ledger = @src.Ledger::new()
  for index in 0..<count {
    let action = if index == 0 { @src.Create } else { @src.Update }
    let path = "field_" + index.to_string()
    ignore(
      ledger.append_redacted(cp_meta(actor, action), [
        @src.Added(path, @src.IntVal(index.to_int64())),
      ]),
    )
  }
  ledger
}

///|
fn cp_prefix(
  events : Array[@src.AuditEvent],
  count : Int32,
) -> Array[@src.AuditEvent] {
  let out : Array[@src.AuditEvent] = []
  for index in 0..<count {
    out.push(events[index])
  }
  out
}

///|
fn cp_sample_hash() -> String {
  "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
}

///|
fn cp_empty_checkpoint() -> @src.Checkpoint {
  { version: 1, seq: 0, records: 0, head_hash: @src.genesis_hash(), }
}

///|
fn cp_parse_code(text : String) -> String {
  match @src.parse_checkpoint(text) {
    Ok(_) => "OK"
    Err(error) => error.code
  }
}

///|
test "empty ledger checkpoint is canonical" {
  let ledger = @src.Ledger::new()
  let checkpoint = ledger.checkpoint().unwrap()
  assert_eq(checkpoint, cp_empty_checkpoint())
  let events : Array[@src.AuditEvent] = []
  assert_eq(@src.checkpoint_from_events(events).unwrap(), checkpoint)
  let text = @src.encode_checkpoint(checkpoint)
  assert_eq(
    text,
    "{\"version\":1,\"seq\":0,\"records\":0,\"head_hash\":\"" +
    @src.genesis_hash() +
    "\"}",
  )
  assert_eq(@src.parse_checkpoint(text).unwrap(), checkpoint)
  assert_eq(@src.parse_checkpoint(text + "\n").unwrap(), checkpoint)
}

///|
test "checkpoint from ledger and events matches and does not modify ledger" {
  let ledger = cp_ledger_with("alice", 3)
  let events = ledger.events()
  let from_ledger = ledger.checkpoint().unwrap()
  let from_events = @src.checkpoint_from_events(events).unwrap()
  assert_eq(from_ledger, from_events)
  assert_eq(from_ledger.version, 1)
  assert_eq(from_ledger.seq, 3)
  assert_eq(from_ledger.records, 3)
  assert_eq(from_ledger.head_hash, events[2].hash)
  assert_eq(ledger.record_count(), 3)
  assert_eq(ledger.head_hash(), events[2].hash)
  assert_eq(ledger.events(), events)
  assert_eq(ledger.verify(), Ok({ records: 3, head_hash: events[2].hash, }))
}

///|
test "checkpoint_from_events rejects invalid chains" {
  let events = cp_ledger_with("alice", 3).events()
  let tampered = events.copy()
  tampered[1] = { ..tampered[1], actor: "mallory", }
  let error = @src.checkpoint_from_events(tampered).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
  assert_eq(error.seq, 2)
  let missing_middle = [events[0], events[2]]
  let error = @src.checkpoint_from_events(missing_middle).unwrap_err()
  assert_eq(error.code, "SEQ_NOT_CONTIGUOUS")
  assert_eq(error.seq, 2)
}

///|
test "encode_checkpoint has fixed compact member order and round-trips" {
  let hash = cp_sample_hash()
  let checkpoint : @src.Checkpoint = {
    version: 1,
    seq: 5,
    records: 5,
    head_hash: hash,
  }
  let expected = "{\"version\":1,\"seq\":5,\"records\":5,\"head_hash\":\"" +
    hash +
    "\"}"
  assert_eq(@src.encode_checkpoint(checkpoint), expected)
  assert_eq(
    @src.encode_checkpoint(checkpoint),
    @src.encode_checkpoint(checkpoint),
  )
  assert_eq(@src.parse_checkpoint(expected).unwrap(), checkpoint)
  assert_eq(@src.parse_checkpoint("  " + expected + "\n").unwrap(), checkpoint)
}

///|
test "parse_checkpoint rejects syntax and structure errors" {
  let hash = cp_sample_hash()
  let valid = "{\"version\":1,\"seq\":3,\"records\":3,\"head_hash\":\"" +
    hash +
    "\"}"
  assert_eq(cp_parse_code(""), "JSON_SYNTAX")
  assert_eq(cp_parse_code("{"), "JSON_SYNTAX")
  assert_eq(cp_parse_code(valid + "x"), "JSON_SYNTAX")
  assert_eq(cp_parse_code("[]"), "INVALID_OBJECT")
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":3,\"records\":3,\"head_hash\":\"" +
      hash +
      "\",\"extra\":1}",
    ),
    "UNKNOWN_FIELD",
  )
  assert_eq(
    cp_parse_code("{\"version\":1,\"seq\":3,\"records\":3}"),
    "MISSING_FIELD",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":\"3\",\"records\":3,\"head_hash\":\"" +
      hash +
      "\"}",
    ),
    "INVALID_TYPE",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":2,\"seq\":3,\"records\":3,\"head_hash\":\"" + hash + "\"}",
    ),
    "UNSUPPORTED_VERSION",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":-1,\"records\":-1,\"head_hash\":\"" + hash + "\"}",
    ),
    "INVALID_SEQ",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":0,\"records\":-1,\"head_hash\":\"" + hash + "\"}",
    ),
    "INVALID_RECORDS",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":1,\"records\":2,\"head_hash\":\"" + hash + "\"}",
    ),
    "SEQ_RECORDS_MISMATCH",
  )
  let upper = "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":3,\"records\":3,\"head_hash\":\"" + upper + "\"}",
    ),
    "INVALID_HASH",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":3,\"records\":3,\"head_hash\":\"abc\"}",
    ),
    "INVALID_HASH",
  )
  let non_hex = "zzzz6789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":3,\"records\":3,\"head_hash\":\"" +
      non_hex +
      "\"}",
    ),
    "INVALID_HASH",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"seq\":0,\"records\":0,\"head_hash\":\"" + hash + "\"}",
    ),
    "INVALID_HASH",
  )
  assert_eq(
    cp_parse_code(
      "{\"version\":1,\"version\":1,\"seq\":3,\"records\":3,\"head_hash\":\"" +
      hash +
      "\"}",
    ),
    "JSON_SYNTAX",
  )
}

///|
test "verify_with_checkpoint validates direct checkpoint structure" {
  let ledger = cp_ledger_with("alice", 1)
  let events = ledger.events()
  let hash = cp_sample_hash()
  let invalid_checkpoints = [
    @src.Checkpoint::{ version: 2, seq: 1, records: 1, head_hash: hash, },
    @src.Checkpoint::{ version: 1, seq: -1, records: -1, head_hash: hash, },
    @src.Checkpoint::{ version: 1, seq: 2, records: 1, head_hash: hash, },
    @src.Checkpoint::{ version: 1, seq: 1, records: 1, head_hash: "bad", },
    @src.Checkpoint::{ version: 1, seq: 0, records: 0, head_hash: hash, },
  ]
  for invalid in invalid_checkpoints {
    let error = @src.verify_with_checkpoint(events, invalid).unwrap_err()
    assert_eq(error.code(), "INVALID_CHECKPOINT")
    assert_true(error.message().contains("invalid checkpoint"))
    match error {
      @src.InvalidCheckpoint(parse_error) => {
        assert_true(parse_error.code.length() > 0)
        assert_true(parse_error.message.length() > 0)
      }
      _ => fail("expected InvalidCheckpoint variant")
    }
  }
}

///|
test "verify_with_checkpoint accepts an unchanged anchored ledger" {
  let ledger = cp_ledger_with("alice", 3)
  let events = ledger.events()
  let checkpoint = ledger.checkpoint().unwrap()
  let result = @src.verify_with_checkpoint(events, checkpoint).unwrap()
  assert_eq(result.summary.records, 3)
  assert_eq(result.summary.head_hash, events[2].hash)
  assert_eq(result.current_records, 3)
  assert_eq(result.current_seq, 3)
  assert_eq(result.anchor_seq, 3)
  assert_eq(result.anchor_records, 3)
  assert_eq(result.anchor_hash, checkpoint.head_hash)
  assert_eq(result.unanchored_records, 0)
  assert_eq(result.has_unanchored_records, false)
  assert_eq(ledger.events(), events)
}

///|
test "old checkpoint remains valid after extension and counts unanchored records" {
  let ledger = cp_ledger_with("alice", 5)
  let events = ledger.events()
  let old_checkpoint = @src.checkpoint_from_events(cp_prefix(events, 2)).unwrap()
  let result = @src.verify_with_checkpoint(events, old_checkpoint).unwrap()
  assert_eq(result.summary.records, 5)
  assert_eq(result.summary.head_hash, events[4].hash)
  assert_eq(result.current_records, 5)
  assert_eq(result.current_seq, 5)
  assert_eq(result.anchor_seq, 2)
  assert_eq(result.anchor_records, 2)
  assert_eq(result.anchor_hash, old_checkpoint.head_hash)
  assert_eq(result.unanchored_records, 3)
  assert_eq(result.has_unanchored_records, true)
}

///|
test "truncated valid prefixes are detected as rollback" {
  let ledger = cp_ledger_with("alice", 5)
  let events = ledger.events()
  let checkpoint = ledger.checkpoint().unwrap()
  for count in [4, 3, 0] {
    let prefix = cp_prefix(events, count)
    let error = @src.verify_with_checkpoint(prefix, checkpoint).unwrap_err()
    assert_eq(error.code(), "ROLLBACK")
    assert_true(error.message().contains("rollback"))
    match error {
      @src.Rollback(anchor_seq, anchor_records, current_seq, current_records) => {
        assert_eq(anchor_seq, 5)
        assert_eq(anchor_records, 5)
        assert_eq(current_seq, count)
        assert_eq(current_records, count)
      }
      _ => fail("expected Rollback variant")
    }
  }
}

///|
test "valid divergent chain with same length is detected as anchor mismatch" {
  let anchor_checkpoint = cp_ledger_with("alice", 3).checkpoint().unwrap()
  let current_events = cp_ledger_with("mallory", 3).events()
  assert_true(@src.verify(current_events) is Ok(_))
  let error = @src.verify_with_checkpoint(current_events, anchor_checkpoint).unwrap_err()
  assert_eq(error.code(), "ANCHOR_MISMATCH")
  let message = error.message()
  assert_true(!message.contains("alice"))
  assert_true(!message.contains("mallory"))
  match error {
    @src.AnchorMismatch(seq, expected, actual) => {
      assert_eq(seq, 3)
      assert_eq(expected, anchor_checkpoint.head_hash)
      assert_eq(actual, current_events[2].hash)
      assert_true(expected != actual)
    }
    _ => fail("expected AnchorMismatch variant")
  }
}

///|
test "verify_with_checkpoint reports chain errors before checkpoint errors" {
  let ledger = cp_ledger_with("alice", 3)
  let events = ledger.events()
  let checkpoint = ledger.checkpoint().unwrap()
  let tampered = events.copy()
  tampered[1] = { ..tampered[1], actor: "mallory", }
  let error = @src.verify_with_checkpoint(tampered, checkpoint).unwrap_err()
  assert_eq(error.code(), "CHAIN_INVALID")
  match error {
    @src.ChainError(chain_error) => {
      assert_eq(chain_error.code, "HASH_MISMATCH")
      assert_eq(chain_error.seq, 2)
    }
    _ => fail("expected ChainError variant")
  }
  let invalid_checkpoint = @src.Checkpoint::{
    version: 2,
    seq: 1,
    records: 1,
    head_hash: cp_sample_hash(),
  }
  let error = @src.verify_with_checkpoint(tampered, invalid_checkpoint).unwrap_err()
  assert_eq(error.code(), "CHAIN_INVALID")
}

///|
test "empty checkpoint anchors genesis and reports later records unanchored" {
  let empty_checkpoint = cp_empty_checkpoint()
  let empty_events : Array[@src.AuditEvent] = []
  let empty_result = @src.verify_with_checkpoint(empty_events, empty_checkpoint).unwrap()
  assert_eq(empty_result.current_records, 0)
  assert_eq(empty_result.current_seq, 0)
  assert_eq(empty_result.anchor_seq, 0)
  assert_eq(empty_result.anchor_records, 0)
  assert_eq(empty_result.unanchored_records, 0)
  assert_eq(empty_result.has_unanchored_records, false)
  let events = cp_ledger_with("alice", 3).events()
  let result = @src.verify_with_checkpoint(events, empty_checkpoint).unwrap()
  assert_eq(result.current_records, 3)
  assert_eq(result.current_seq, 3)
  assert_eq(result.anchor_seq, 0)
  assert_eq(result.anchor_records, 0)
  assert_eq(result.unanchored_records, 3)
  assert_eq(result.has_unanchored_records, true)
  assert_eq(result.summary.head_hash, events[2].hash)
}

///|
test "checkpoint text contains no actor, entity, reason, or business values" {
  let ledger = @src.Ledger::new()
  let meta = @src.AuditMeta::{
    occurred_at: "2026-12-27T10:00:00Z",
    actor: "secret-actor",
    action: @src.Create,
    entity_type: "SecretType",
    entity_id: "secret-entity",
    reason: Some("secret-reason"),
  }
  ignore(
    ledger.append_redacted(meta, [
      @src.Added("secret.field", @src.StrVal("top-secret-value")),
      @src.Changed(
        "other.field",
        @src.StrVal("old-secret"),
        @src.StrVal("new-secret"),
      ),
    ]),
  )
  let checkpoint = ledger.checkpoint().unwrap()
  let text = @src.encode_checkpoint(checkpoint)
  assert_true(text.contains("\"version\":1"))
  assert_true(text.contains(checkpoint.head_hash))
  assert_true(!text.contains("secret-actor"))
  assert_true(!text.contains("SecretType"))
  assert_true(!text.contains("secret-entity"))
  assert_true(!text.contains("secret-reason"))
  assert_true(!text.contains("secret.field"))
  assert_true(!text.contains("top-secret-value"))
  assert_true(!text.contains("old-secret"))
  assert_true(!text.contains("new-secret"))
}

///|
async test "checkpoint file save and read round-trip" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-")
  let path = dir + "/audit.checkpoint.json"
  let ledger = cp_ledger_with("alice", 3)
  let checkpoint = ledger.checkpoint().unwrap()
  match @src.save_checkpoint_file(path, checkpoint) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let text = @fs.read_text(path)
  assert_eq(text, @src.encode_checkpoint(checkpoint) + "\n")
  let loaded = @src.read_checkpoint_file(path).unwrap()
  assert_eq(loaded, checkpoint)
  let anchored = @src.verify_with_checkpoint(ledger.events(), loaded).unwrap()
  assert_eq(anchored.anchor_records, 3)
  assert_eq(anchored.unanchored_records, 0)
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "checkpoint file read distinguishes missing, I/O, and format errors" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-")
  let missing = dir + "/missing.json"
  match @src.read_checkpoint_file(missing) {
    Err(@src.CheckpointFileMissing(path)) => assert_eq(path, missing)
    Err(error) => fail("expected missing file error, got: " + error.message())
    Ok(_) => fail("expected missing file error")
  }
  let bad = dir + "/bad.json"
  @fs.write_text(bad, "{\"version\":1}")
  match @src.read_checkpoint_file(bad) {
    Err(@src.CheckpointFormat(error)) => assert_eq(error.code, "MISSING_FIELD")
    Err(error) => fail("expected format error, got: " + error.message())
    Ok(_) => fail("expected format error")
  }
  let directory = dir + "/as_dir"
  @fs.mkdir(directory)
  match @src.read_checkpoint_file(directory) {
    Err(@src.CheckpointFileIo(message)) => assert_true(message.length() > 0)
    Err(error) => fail("expected I/O error, got: " + error.message())
    Ok(_) => fail("expected I/O error")
  }
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "checkpoint file save rejects invalid checkpoints and reports write failures" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-")
  let checkpoint = cp_ledger_with("alice", 1).checkpoint().unwrap()
  let bad_path = dir + "/missing-dir/checkpoint.json"
  match @src.save_checkpoint_file(bad_path, checkpoint) {
    Err(@src.CheckpointFileIo(message)) => assert_true(message.length() > 0)
    Err(error) => fail("expected I/O error, got: " + error.message())
    Ok(_) => fail("expected I/O error")
  }
  assert_true(!@fs.exists(bad_path))
  let good_path = dir + "/good.json"
  let invalid = @src.Checkpoint::{
    version: 2,
    seq: 1,
    records: 1,
    head_hash: checkpoint.head_hash,
  }
  match @src.save_checkpoint_file(good_path, invalid) {
    Err(@src.CheckpointFormat(error)) =>
      assert_eq(error.code, "UNSUPPORTED_VERSION")
    Err(error) => fail("expected format error, got: " + error.message())
    Ok(_) => fail("expected format error")
  }
  assert_true(!@fs.exists(good_path))
  match @src.save_checkpoint_file(good_path, checkpoint) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let before = @fs.read_text(good_path)
  match @src.save_checkpoint_file(good_path, invalid) {
    Err(@src.CheckpointFormat(_)) => ()
    Err(error) => fail("expected format error, got: " + error.message())
    Ok(_) => fail("expected format error")
  }
  assert_eq(@fs.read_text(good_path), before)
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "append_to_file leaves checkpoint file untouched and old anchor validates extension" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-")
  let ledger_path = dir + "/ledger.jsonl"
  let checkpoint_path = dir + "/ledger.checkpoint.json"
  let ledger = cp_ledger_with("alice", 2)
  match @src.save_ledger_file(ledger_path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let old_checkpoint = ledger.checkpoint().unwrap()
  match @src.save_checkpoint_file(checkpoint_path, old_checkpoint) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let checkpoint_before = @fs.read_text(checkpoint_path)
  let before = @src.parse_json("{\"email\":\"old@example.com\"}").unwrap()
  let after = @src.parse_json("{\"email\":\"new@example.com\"}").unwrap()
  let policy = @src.Policy::new().with_rule("email", @src.Allow)
  let meta = @src.AuditMeta::{
    occurred_at: "2026-12-27T10:00:00Z",
    actor: "alice",
    action: @src.Update,
    entity_type: "User",
    entity_id: "u-1",
    reason: None,
  }
  let appended = match
    @src.append_to_file(ledger_path, meta, Some(before), Some(after), policy) {
    Ok(Some(event)) => event
    Ok(None) => fail("expected appended event")
    Err(error) => fail(error.message())
  }
  assert_eq(appended.seq, 3)
  assert_eq(@fs.read_text(checkpoint_path), checkpoint_before)
  let loaded = @src.read_ledger_file(ledger_path).unwrap()
  let loaded_checkpoint = @src.read_checkpoint_file(checkpoint_path).unwrap()
  let anchored = @src.verify_with_checkpoint(
    loaded.ledger.events(),
    loaded_checkpoint,
  ).unwrap()
  assert_eq(anchored.anchor_records, 2)
  assert_eq(anchored.current_records, 3)
  assert_eq(anchored.unanchored_records, 1)
  assert_eq(anchored.has_unanchored_records, true)
  let new_checkpoint = @src.checkpoint_from_events(loaded.ledger.events()).unwrap()
  match @src.save_checkpoint_file(checkpoint_path, new_checkpoint) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let anchored_new = @src.verify_with_checkpoint(
    loaded.ledger.events(),
    @src.read_checkpoint_file(checkpoint_path).unwrap(),
  ).unwrap()
  assert_eq(anchored_new.anchor_records, 3)
  assert_eq(anchored_new.unanchored_records, 0)
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "checkpoint file detects a truncated ledger file rollback" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-")
  let ledger_path = dir + "/ledger.jsonl"
  let checkpoint_path = dir + "/ledger.checkpoint.json"
  let ledger = cp_ledger_with("alice", 5)
  let events = ledger.events()
  match @src.save_ledger_file(ledger_path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let checkpoint = ledger.checkpoint().unwrap()
  match @src.save_checkpoint_file(checkpoint_path, checkpoint) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let truncated = @src.Ledger::from_events(cp_prefix(events, 3)).unwrap()
  match @src.save_ledger_file(ledger_path, truncated) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let loaded = @src.read_ledger_file(ledger_path).unwrap()
  let loaded_checkpoint = @src.read_checkpoint_file(checkpoint_path).unwrap()
  let error = @src.verify_with_checkpoint(
    loaded.ledger.events(),
    loaded_checkpoint,
  ).unwrap_err()
  assert_eq(error.code(), "ROLLBACK")
  match error {
    @src.Rollback(anchor_seq, anchor_records, current_seq, current_records) => {
      assert_eq(anchor_seq, 5)
      assert_eq(anchor_records, 5)
      assert_eq(current_seq, 3)
      assert_eq(current_records, 3)
    }
    _ => fail("expected Rollback variant")
  }
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "safe checkpoint save rejects ledger path aliases without modifying ledger" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-alias-")
  let ledger_path = dir + "/ledger.jsonl"
  let ledger = cp_ledger_with("alice", 3)
  match @src.save_ledger_file(ledger_path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let ledger_before = @fs.read_text(ledger_path)
  let checkpoint = ledger.checkpoint().unwrap()
  @fs.mkdir(dir + "/sub")
  @fs.mkdir(dir + "/space dir")
  let attempts = [
    (ledger_path, ledger_path),
    (dir + "/./ledger.jsonl", ledger_path),
    (dir + "/sub/../ledger.jsonl", ledger_path),
    (dir + "/space dir/../ledger.jsonl", ledger_path),
    (ledger_path, dir + "/./ledger.jsonl"),
    (dir + "/sub/../ledger.jsonl", dir + "/space dir/../ledger.jsonl"),
  ]
  for attempt in attempts {
    let (checkpoint_path, ledger_arg) = attempt
    match
      @src.save_checkpoint_file_for_ledger(
        checkpoint_path, checkpoint, ledger_arg,
      ) {
      Err(error) => {
        assert_eq(error.code(), "UNSAFE_TARGET")
        match error {
          @src.CheckpointTargetUnsafe(message) =>
            assert_true(message.length() > 0)
          _ => fail("expected CheckpointTargetUnsafe")
        }
      }
      Ok(_) =>
        fail("expected alias to ledger to be rejected: " + checkpoint_path)
    }
    assert_eq(@fs.read_text(ledger_path), ledger_before)
    assert_true(!@fs.exists(checkpoint_path + ".tmp"))
    assert_true(!@fs.exists(ledger_path + ".tmp"))
  }
  let upper_alias = dir + "/LEDGER.JSONL"
  if @fs.exists(upper_alias) {
    match
      @src.save_checkpoint_file_for_ledger(upper_alias, checkpoint, ledger_path) {
      Err(error) => assert_eq(error.code(), "UNSAFE_TARGET")
      Ok(_) => fail("expected case alias to ledger to be rejected")
    }
    assert_eq(@fs.read_text(ledger_path), ledger_before)
    assert_true(!@fs.exists(upper_alias + ".tmp"))
  }
  let loaded = @src.read_ledger_file(ledger_path).unwrap()
  assert_eq(loaded.summary.records, 3)
  assert_eq(@fs.read_text(ledger_path), ledger_before)
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "safe checkpoint save refuses to overwrite existing non-checkpoint files" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-alias-")
  let ledger_path = dir + "/ledger.jsonl"
  let ledger = cp_ledger_with("alice", 2)
  match @src.save_ledger_file(ledger_path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let ledger_before = @fs.read_text(ledger_path)
  let checkpoint = ledger.checkpoint().unwrap()
  let notes_path = dir + "/notes.txt"
  @fs.write_text(notes_path, "keep this file\n")
  let notes_before = @fs.read_text(notes_path)
  match
    @src.save_checkpoint_file_for_ledger(notes_path, checkpoint, ledger_path) {
    Err(error) => {
      assert_eq(error.code(), "UNSAFE_TARGET")
      match error {
        @src.CheckpointTargetUnsafe(message) =>
          assert_true(message.contains("non-checkpoint"))
        _ => fail("expected CheckpointTargetUnsafe")
      }
    }
    Ok(_) => fail("expected existing non-checkpoint file to be rejected")
  }
  assert_eq(@fs.read_text(notes_path), notes_before)
  assert_true(!@fs.exists(notes_path + ".tmp"))
  let corrupt_path = dir + "/corrupt.checkpoint.json"
  @fs.write_text(corrupt_path, "{\"version\":1}")
  match
    @src.save_checkpoint_file_for_ledger(corrupt_path, checkpoint, ledger_path) {
    Err(error) => assert_eq(error.code(), "UNSAFE_TARGET")
    Ok(_) => fail("expected corrupt checkpoint target to be rejected")
  }
  assert_eq(@fs.read_text(corrupt_path), "{\"version\":1}")
  assert_true(!@fs.exists(corrupt_path + ".tmp"))
  assert_eq(@fs.read_text(ledger_path), ledger_before)
  assert_true(!@fs.exists(ledger_path + ".tmp"))
  @fs.remove(dir, recursive=true, allow_missing=true)
}

///|
async test "safe checkpoint save writes new target and updates existing checkpoint" {
  let dir = @fs.tmpdir(prefix="fieldtrail-cp-alias-")
  let ledger_path = dir + "/ledger.jsonl"
  let checkpoint_path = dir + "/audit.checkpoint.json"
  let ledger = cp_ledger_with("alice", 2)
  match @src.save_ledger_file(ledger_path, ledger) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let checkpoint = ledger.checkpoint().unwrap()
  match
    @src.save_checkpoint_file_for_ledger(
      checkpoint_path, checkpoint, ledger_path,
    ) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  assert_eq(
    @fs.read_text(checkpoint_path),
    @src.encode_checkpoint(checkpoint) + "\n",
  )
  assert_eq(@src.read_checkpoint_file(checkpoint_path).unwrap(), checkpoint)
  let anchored = @src.verify_with_checkpoint(ledger.events(), checkpoint).unwrap()
  assert_eq(anchored.anchor_records, 2)
  assert_eq(anchored.unanchored_records, 0)
  assert_true(!@fs.exists(checkpoint_path + ".tmp"))
  let updated = cp_ledger_with("alice", 3)
  match @src.save_ledger_file(ledger_path, updated) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  let ledger_before_update = @fs.read_text(ledger_path)
  let new_checkpoint = updated.checkpoint().unwrap()
  match
    @src.save_checkpoint_file_for_ledger(
      checkpoint_path, new_checkpoint, ledger_path,
    ) {
    Ok(_) => ()
    Err(error) => fail(error.message())
  }
  assert_eq(
    @fs.read_text(checkpoint_path),
    @src.encode_checkpoint(new_checkpoint) + "\n",
  )
  assert_eq(@fs.read_text(ledger_path), ledger_before_update)
  assert_eq(@src.read_checkpoint_file(checkpoint_path).unwrap(), new_checkpoint)
  let anchored_new = @src.verify_with_checkpoint(
    updated.events(),
    new_checkpoint,
  ).unwrap()
  assert_eq(anchored_new.anchor_records, 3)
  assert_eq(anchored_new.unanchored_records, 0)
  assert_true(!@fs.exists(checkpoint_path + ".tmp"))
  @fs.remove(dir, recursive=true, allow_missing=true)
}

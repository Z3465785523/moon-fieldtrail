///|
fn decoder_meta(
  action : @src.Action,
  actor : String,
  reason : String?,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-22T10:00:00Z",
    actor,
    action,
    entity_type: "User",
    entity_id: "u-1",
    reason,
  }
}

///|
fn decoder_chain() -> Array[@src.AuditEvent] {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      decoder_meta(@src.Create, "cs:li", Some("create user")),
      [
        @src.Added("email", @src.StrVal("ada@example.com")),
        @src.Redacted("phone"),
      ],
    ),
  )
  ignore(
    ledger.append_redacted(decoder_meta(@src.Update, "cs:wang", None), [
      @src.Changed(
        "email",
        @src.StrVal("ada@example.com"),
        @src.StrVal("new@example.com"),
      ),
      @src.Redacted("phone"),
    ]),
  )
  ignore(
    ledger.append_redacted(decoder_meta(@src.Delete, "cs:li", Some("")), [
      @src.Removed("email", @src.StrVal("new@example.com")),
    ]),
  )
  ledger.events()
}

///|
fn decoder_valid_fields() -> Map[String, @src.Value] {
  {
    "version": @src.IntVal(1L),
    "seq": @src.IntVal(1L),
    "occurred_at": @src.StrVal("2026-12-22T10:00:00Z"),
    "actor": @src.StrVal("cs:li"),
    "action": @src.StrVal("update"),
    "entity_type": @src.StrVal("User"),
    "entity_id": @src.StrVal("u-1"),
    "changes": @src.ArrVal([
      @src.ObjVal({
        "path": @src.StrVal("email"),
        "kind": @src.StrVal("changed"),
        "before": @src.StrVal("old@example.com"),
        "after": @src.StrVal("new@example.com"),
      }),
    ]),
    "prev_hash": @src.StrVal(@src.genesis_hash()),
    "hash": @src.StrVal("h"),
  }
}

///|
fn decoder_reject(value : @src.Value) -> @src.EventDecodeError {
  @src.decode_event(value).unwrap_err()
}

///|
fn decoder_replace_once(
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
test "JSONL round-trips chained ledger events exactly" {
  let events = decoder_chain()
  assert_eq(events.length(), 3)
  let jsonl = @src.events_to_jsonl(events)
  let decoded = @src.decode_events_jsonl(jsonl).unwrap()
  assert_eq(decoded, events)
  assert_eq(@src.events_to_jsonl(decoded), jsonl)
  let summary = @src.verify(decoded).unwrap()
  assert_eq(summary.records, 3)
  assert_eq(summary.head_hash, events[2].hash)
}

///|
test "JSONL handles empty input, single events and trailing newlines" {
  assert_eq(@src.events_to_jsonl([]), "")
  assert_eq(@src.decode_events_jsonl("").unwrap(), [])
  let event = decoder_chain()[0]
  let line = @src.encode_event(event)
  assert_eq(@src.decode_events_jsonl(line).unwrap(), [event])
  assert_eq(@src.decode_events_jsonl(line + "\n").unwrap(), [event])
}

///|
test "JSONL accepts CRLF line endings with or without a final newline" {
  let events = decoder_chain()
  let lines = events.map(event => @src.encode_event(event))
  let crlf_with_end = lines.join("\r\n") + "\r\n"
  let crlf_without_end = lines.join("\r\n")
  assert_eq(@src.decode_events_jsonl(crlf_with_end).unwrap(), events)
  assert_eq(@src.decode_events_jsonl(crlf_without_end).unwrap(), events)
}

///|
test "all four field changes and value kinds round-trip" {
  let event = @src.draft_event(
    decoder_meta(@src.Update, "cs:li", Some("调整资料")),
    7,
    "previous-hash",
    [
      @src.Added("profile\\.nickname", @src.StrVal("ada")),
      @src.Removed(
        "legacy.items",
        @src.ArrVal([@src.IntVal(1L), @src.Null, @src.BoolVal(true)]),
      ),
      @src.Changed(
        "root\\\\.branch\\.leaf",
        @src.Null,
        @src.ObjVal({
          "amount": @src.IntVal(250L),
          "meta": @src.ObjVal({ "ok": @src.BoolVal(true) }),
        }),
      ),
      @src.Redacted("profile.contact.phone"),
    ],
  )
  let event = { ..event, hash: "deadbeef", }
  let encoded = @src.encode_event(event)
  let decoded = @src.parse_event_json(encoded).unwrap()
  assert_eq(decoded, event)
  assert_eq(@src.encode_event(decoded), encoded)
}

///|
test "reason None and Some empty string stay distinct after decoding" {
  let absent = @src.draft_event(
    decoder_meta(@src.Update, "cs:li", None),
    1,
    @src.genesis_hash(),
    [@src.Added("x", @src.IntVal(1L))],
  )
  let blank = { ..absent, reason: Some(""), }
  let encoded_absent = @src.encode_event(absent)
  let encoded_blank = @src.encode_event(blank)
  let decoded_absent = @src.parse_event_json(encoded_absent).unwrap()
  let decoded_blank = @src.parse_event_json(encoded_blank).unwrap()
  assert_eq(decoded_absent.reason, None)
  assert_eq(decoded_blank.reason, Some(""))
  assert_true(decoded_absent != decoded_blank)
  assert_true(!encoded_absent.contains("\"reason\""))
  assert_true(encoded_blank.contains("\"reason\":\"\""))
}

///|
test "parse_event_json separates syntax errors from structure errors" {
  let syntax = @src.parse_event_json("{\"version\":1").unwrap_err()
  match syntax {
    @src.JsonSyntax(json_error) => {
      assert_true(json_error.offset > 0)
      assert_true(!json_error.message.is_empty())
    }
    _ => fail("expected JSON syntax error")
  }
  assert_true(syntax.message().contains("offset"))
  let structure = @src.parse_event_json("{}").unwrap_err()
  match structure {
    @src.InvalidEvent(event_error) => {
      assert_eq(event_error.path, "$.version")
      assert_true(!event_error.message.is_empty())
    }
    _ => fail("expected invalid event error")
  }
  assert_true(structure.message().contains("$.version"))
  let extra = decoder_valid_fields()
  extra.set("extra", @src.IntVal(1L))
  let value = @src.parse_json(@src.encode_json(@src.ObjVal(extra))).unwrap()
  let extra_error = @src.parse_event_json(@src.encode_json(value)).unwrap_err()
  match extra_error {
    @src.InvalidEvent(event_error) => assert_eq(event_error.path, "$.extra")
    _ => fail("expected invalid event error")
  }
}

///|
test "decode_event rejects missing fields and wrong field types" {
  let missing_actor = decoder_valid_fields()
  missing_actor.remove("actor")
  let error = decoder_reject(@src.ObjVal(missing_actor))
  assert_eq(error.path, "$.actor")
  assert_eq(error.message, "missing required field: actor")
  let bad_version = decoder_valid_fields()
  bad_version.set("version", @src.StrVal("1"))
  let error = decoder_reject(@src.ObjVal(bad_version))
  assert_eq(error.path, "$.version")
  assert_true(error.message.contains("expected integer"))
  let bad_reason = decoder_valid_fields()
  bad_reason.set("reason", @src.Null)
  let error = decoder_reject(@src.ObjVal(bad_reason))
  assert_eq(error.path, "$.reason")
  assert_true(error.message.contains("expected string"))
  let bad_changes = decoder_valid_fields()
  bad_changes.set("changes", @src.ObjVal(Map([])))
  let error = decoder_reject(@src.ObjVal(bad_changes))
  assert_eq(error.path, "$.changes")
  assert_true(error.message.contains("array"))
  let non_object = decoder_reject(@src.StrVal("event"))
  assert_eq(non_object.path, "$")
  assert_true(non_object.message.contains("object"))
}

///|
test "decode_event rejects unknown fields and unsupported versions" {
  let extra = decoder_valid_fields()
  extra.set("extra", @src.IntVal(1L))
  let error = decoder_reject(@src.ObjVal(extra))
  assert_eq(error.path, "$.extra")
  assert_true(error.message.contains("unknown field"))
  let version_two = decoder_valid_fields()
  version_two.set("version", @src.IntVal(2L))
  let error = decoder_reject(@src.ObjVal(version_two))
  assert_eq(error.path, "$.version")
  assert_true(error.message.contains("unsupported event version"))
}

///|
test "decode_event validates seq is a positive Int32 integer" {
  let non_integer = decoder_valid_fields()
  non_integer.set("seq", @src.StrVal("1"))
  let error = decoder_reject(@src.ObjVal(non_integer))
  assert_eq(error.path, "$.seq")
  assert_true(error.message.contains("expected integer"))
  for invalid in [0L, -1L, 2147483648L] {
    let fields = decoder_valid_fields()
    fields.set("seq", @src.IntVal(invalid))
    let error = decoder_reject(@src.ObjVal(fields))
    assert_eq(error.path, "$.seq")
    assert_true(
      error.message.contains("positive") || error.message.contains("range"),
    )
  }
  let valid = decoder_valid_fields()
  valid.set("seq", @src.IntVal(2147483647L))
  let event = @src.decode_event(@src.ObjVal(valid)).unwrap()
  assert_eq(event.seq, 2147483647)
}

///|
test "decode_event rejects unknown action and change kinds" {
  let bad_action = decoder_valid_fields()
  bad_action.set("action", @src.StrVal("upsert"))
  let error = decoder_reject(@src.ObjVal(bad_action))
  assert_eq(error.path, "$.action")
  assert_true(error.message.contains("unknown action"))
  let bad_kind = decoder_valid_fields()
  bad_kind.set(
    "changes",
    @src.ArrVal([
      @src.ObjVal({
        "path": @src.StrVal("email"),
        "kind": @src.StrVal("renamed"),
      }),
    ]),
  )
  let error = decoder_reject(@src.ObjVal(bad_kind))
  assert_eq(error.path, "$.changes[0].kind")
  assert_true(error.message.contains("unknown change kind"))
}

///|
test "decode_event validates change entries strictly" {
  let redacted_with_after = decoder_valid_fields()
  redacted_with_after.set(
    "changes",
    @src.ArrVal([
      @src.ObjVal({
        "path": @src.StrVal("phone"),
        "kind": @src.StrVal("redacted"),
        "after": @src.StrVal("secret"),
      }),
    ]),
  )
  let error = decoder_reject(@src.ObjVal(redacted_with_after))
  assert_eq(error.path, "$.changes[0].after")
  assert_true(error.message.contains("unknown field"))
  let redacted_with_before = decoder_valid_fields()
  redacted_with_before.set(
    "changes",
    @src.ArrVal([
      @src.ObjVal({
        "path": @src.StrVal("phone"),
        "kind": @src.StrVal("redacted"),
        "before": @src.StrVal("secret"),
      }),
    ]),
  )
  let error = decoder_reject(@src.ObjVal(redacted_with_before))
  assert_eq(error.path, "$.changes[0].before")
  assert_true(error.message.contains("unknown field"))
  let added_missing_after = decoder_valid_fields()
  added_missing_after.set(
    "changes",
    @src.ArrVal([
      @src.ObjVal({
        "path": @src.StrVal("nickname"),
        "kind": @src.StrVal("added"),
      }),
    ]),
  )
  let error = decoder_reject(@src.ObjVal(added_missing_after))
  assert_eq(error.path, "$.changes[0].after")
  assert_true(error.message.contains("missing required field"))
  let added_with_before = decoder_valid_fields()
  added_with_before.set(
    "changes",
    @src.ArrVal([
      @src.ObjVal({
        "path": @src.StrVal("nickname"),
        "kind": @src.StrVal("added"),
        "after": @src.StrVal("new"),
        "before": @src.StrVal("old"),
      }),
    ]),
  )
  let error = decoder_reject(@src.ObjVal(added_with_before))
  assert_eq(error.path, "$.changes[0].before")
  assert_true(error.message.contains("unknown field"))
  let empty_path = decoder_valid_fields()
  empty_path.set(
    "changes",
    @src.ArrVal([
      @src.ObjVal({ "path": @src.StrVal(""), "kind": @src.StrVal("redacted") }),
    ]),
  )
  let error = decoder_reject(@src.ObjVal(empty_path))
  assert_eq(error.path, "$.changes[0].path")
  assert_true(error.message.contains("non-empty"))
  let non_object_change = decoder_valid_fields()
  non_object_change.set("changes", @src.ArrVal([@src.StrVal("bad")]))
  let error = decoder_reject(@src.ObjVal(non_object_change))
  assert_eq(error.path, "$.changes[0]")
  assert_true(error.message.contains("object"))
}

///|
test "decode_events_jsonl reports syntax and structure errors by line" {
  let events = decoder_chain()
  let lines = events.map(event => @src.encode_event(event))
  let broken_line = lines[1][:lines[1].length() - 1].to_owned()
  let error = @src.decode_events_jsonl(lines[0] + "\n" + broken_line + "\n").unwrap_err()
  assert_eq(error.line, 2)
  assert_true(error.offset > 0)
  assert_true(error.message.contains("JSON syntax error"))
  let bad_structure = decoder_replace_once(
    lines[1],
    "\"action\":\"update\"",
    "\"action\":\"upsert\"",
  )
  assert_true(bad_structure != lines[1])
  let error = @src.decode_events_jsonl(lines[0] + "\n" + bad_structure + "\n").unwrap_err()
  assert_eq(error.line, 2)
  assert_eq(error.offset, 0)
  assert_true(error.message.contains("$.action"))
  assert_true(error.message.contains("unknown action"))
}

///|
test "decode_events_jsonl rejects blank lines and multiple objects per line" {
  let line = @src.encode_event(decoder_chain()[0])
  let trailing_blank = @src.decode_events_jsonl(line + "\n\n").unwrap_err()
  assert_eq(trailing_blank.line, 2)
  assert_true(trailing_blank.message.contains("empty line"))
  let leading_blank = @src.decode_events_jsonl("\n" + line + "\n").unwrap_err()
  assert_eq(leading_blank.line, 1)
  assert_true(leading_blank.message.contains("empty line"))
  let crlf_blank = @src.decode_events_jsonl(line + "\r\n\r\n").unwrap_err()
  assert_eq(crlf_blank.line, 2)
  let multiple = @src.decode_events_jsonl(line + line + "\n").unwrap_err()
  assert_eq(multiple.line, 1)
  assert_true(multiple.message.contains("trailing content"))
}

///|
test "decoded ledger verifies and tampered actor yields HASH_MISMATCH" {
  let events = decoder_chain()
  let stored = @src.events_to_jsonl(events)
  let decoded = @src.decode_events_jsonl(stored).unwrap()
  let summary = @src.verify(decoded).unwrap()
  assert_eq(summary.records, events.length())
  assert_eq(summary.head_hash, events[events.length() - 1].hash)
  let tampered = decoder_replace_once(
    stored, "\"actor\":\"cs:wang\"", "\"actor\":\"mallory\"",
  )
  assert_true(tampered != stored)
  let tampered_events = @src.decode_events_jsonl(tampered).unwrap()
  let error = @src.verify(tampered_events).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
  assert_eq(error.seq, 2)
}

///|
test "decode_events_jsonl rejects a bare trailing carriage return" {
  let event = decoder_chain()[0]
  let line = @src.encode_event(event)
  let error = @src.decode_events_jsonl(line + "\r").unwrap_err()
  assert_eq(error.line, 1)
  assert_eq(error.offset, line.length())
  assert_true(error.message.contains("carriage return"))
}

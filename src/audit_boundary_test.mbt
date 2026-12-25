///|
fn audit_meta(action : @src.Action, entity_id : String) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2027-01-01T00:00:00Z",
    actor: "audit-tester",
    action,
    entity_type: "Audit",
    entity_id,
    reason: Some("audit boundary"),
  }
}

///|
fn audit_repeat(text : String, count : Int32) -> String {
  let buf = StringBuilder()
  for _ in 0..<count {
    buf.write_string(text)
  }
  buf.to_string()
}

///|
test "audit: empty object key path cannot collapse into top-level allow" {
  assert_eq(@src.escape_path_segment(""), "\\0")
  assert_eq(@src.append_path("", ""), "\\0")
  assert_eq(@src.append_path("a", ""), "a.\\0")
  let split_empty : Array[String]? = Some(["a", ""])
  assert_eq(@src.split_path("a.\\0"), split_empty)
  let invalid : Array[String]? = None
  assert_eq(@src.split_path("a."), invalid)
  let value = @src.parse_json("{\"\":{\"secret\":\"LEAK-EMPTY-KEY\"}}").unwrap()
  let policy = @src.Policy::new().with_rule("secret", @src.Allow)
  let ledger = @src.Ledger::new()
  let event = ledger
    .append(audit_meta(@src.Create, "empty-key-1"), None, Some(value), policy)
    .unwrap()
  assert_eq(event.changes, [@src.Redacted("\\0.secret")])
  let text = @src.encode_event(event)
  assert_true(!text.contains("LEAK-EMPTY-KEY"))
}

///|
test "audit: JSON nesting depth is bounded with deterministic error" {
  let max_depth = 512
  let ok_text = audit_repeat("[", max_depth) +
    "0" +
    audit_repeat("]", max_depth)
  assert_true(@src.parse_json(ok_text) is Ok(_))
  let too_deep = audit_repeat("[", max_depth + 1) +
    "0" +
    audit_repeat("]", max_depth + 1)
  let error = @src.parse_json(too_deep).unwrap_err()
  assert_true(error.message.contains("nesting depth"))
  assert_eq(error.offset, max_depth)
  let mixed = audit_repeat("{\"a\":", max_depth + 1) +
    "0" +
    audit_repeat("}", max_depth + 1)
  let mixed_error = @src.parse_json(mixed).unwrap_err()
  assert_true(mixed_error.message.contains("nesting depth"))
}

///|
fn audit_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
test "audit: path escaping is injective for empty dots backslashes wildcards and dollar" {
  let keys = [
    "", ".", "..", "\\", "a.b", "a\\b", "*", "**", "$", "中文", "sp ace", "0",
    "\\0",
  ]
  for key in keys {
    assert_eq(@src.split_path(@src.escape_path_segment(key)), Some([key]))
    assert_eq(@src.split_path(@src.append_path("p", key)), Some(["p", key]))
    assert_eq(@src.split_path(@src.append_path("", key)), Some([key]))
  }
  let invalid : Array[String]? = None
  for path in ["a.", ".a", "a..b", "a\\", "a\\x", "a\\0b", "a\\0", "\\0.\\"] {
    assert_eq(@src.split_path(path), invalid)
  }
  assert_eq(@src.path_matches("\\0", "\\0"), true)
  assert_eq(@src.path_matches("*", "\\0"), true)
  assert_eq(@src.path_matches("\\0", "secret"), false)
}

///|
test "audit: path matcher handles many double-star segments deterministically" {
  let keys : Array[String] = []
  for index in 0..<80 {
    keys.push("k_" + index.to_string())
  }
  let path = keys.join(".")
  let many_stars = "**.**.**.**.**.**.**.**.**.**"
  assert_true(!@src.path_matches(many_stars + ".absent", path))
  assert_true(@src.path_matches(many_stars + ".k_79", path))
  assert_true(@src.path_matches("**." + "k_79", path))
  assert_true(!@src.path_matches("*.k_79", path))
  assert_true(@src.path_matches("k_0.**.k_79", path))
  assert_true(!@src.path_matches("k_0.**.k_80", path))
  assert_true(!@src.path_matches("**", ""))
  assert_true(!@src.path_matches("**", "a..b"))
}

///|
test "audit: empty key object diff update delete keep distinct paths and policy" {
  let before = @src.parse_json(
    "{\"\":{\"keep\":1,\"secret\":\"NESTED-OLD\"},\"secret\":\"top-old\"}",
  ).unwrap()
  let after = @src.parse_json(
    "{\"\":{\"keep\":2,\"secret\":\"NESTED-NEW\"},\"secret\":\"top-new\"}",
  ).unwrap()
  let policy = @src.Policy::new()
    .with_rule("secret", @src.Allow)
    .with_rule("\\0.keep", @src.Allow)
    .with_rule("\\0.secret", @src.Redact)
  let ledger = @src.Ledger::new()
  let update = ledger
    .append(
      audit_meta(@src.Update, "empty-key-2"),
      Some(before),
      Some(after),
      policy,
    )
    .unwrap()
  assert_eq(update.changes, [
    @src.Changed("\\0.keep", @src.IntVal(1L), @src.IntVal(2L)),
    @src.Redacted("\\0.secret"),
    @src.Changed("secret", @src.StrVal("top-old"), @src.StrVal("top-new")),
  ])
  assert_true(!@src.encode_event(update).contains("NESTED-OLD"))
  assert_true(!@src.encode_event(update).contains("NESTED-NEW"))
  let allow_all = @src.Policy::new().with_rule("**", @src.Allow)
  let delete = ledger
    .append(
      audit_meta(@src.Delete, "empty-key-2"),
      Some(after),
      None,
      allow_all,
    )
    .unwrap()
  assert_eq(delete.changes, [
    @src.Removed("\\0.keep", @src.IntVal(2L)),
    @src.Removed("\\0.secret", @src.StrVal("NESTED-NEW")),
    @src.Removed("\\0", @src.ObjVal(Map([]))),
    @src.Removed("secret", @src.StrVal("top-new")),
  ])
  let events = ledger.events()
  let decoded = @src.decode_events_jsonl(@src.events_to_jsonl(events)).unwrap()
  assert_eq(decoded, events)
  assert_eq(@src.verify(decoded), Ok({ records: 2, head_hash: delete.hash, }))
}

///|
test "audit: JSON value boundaries encode and parse round-trip deterministically" {
  let values : Array[@src.Value] = [
    @src.Null,
    @src.BoolVal(true),
    @src.BoolVal(false),
    @src.IntVal(0L),
    @src.IntVal(-1L),
    @src.IntVal(9223372036854775807L),
    @src.IntVal(-9223372036854775807L - 1L),
    @src.StrVal(""),
    @src.StrVal("quote\"slash\\newline\n\t\r\u{0008}\u{000C}"),
    @src.StrVal("\u{0000}\u{0001}中文😀"),
    @src.ArrVal([]),
    @src.ArrVal([@src.Null, @src.StrVal("x")]),
    @src.ObjVal(Map([])),
    audit_object([
      ("", @src.IntVal(1L)),
      (".", @src.StrVal("dot")),
      ("\\", @src.StrVal("slash")),
      ("a.b", @src.ArrVal([@src.BoolVal(true)])),
      ("中文😀", @src.ObjVal({ "k": @src.StrVal("v") })),
    ]),
  ]
  for value in values {
    let encoded = @src.encode_json(value)
    let parsed = @src.parse_json(encoded)
    assert_eq(parsed, Ok(value))
    assert_eq(@src.encode_json(parsed.unwrap()), encoded)
  }
  assert_eq(@src.parse_json(" -0 "), Ok(@src.IntVal(0L)))
  assert_eq(@src.parse_json("\"\\u0000\""), Ok(@src.StrVal("\u{0000}")))
  assert_eq(@src.encode_json(@src.StrVal("\u{0000}")), "\"\\u0000\"")
  let bad_inputs = [
    "", " ", "truefalse", "nul", "01", "-01", "1.", "1e0", "1E+2", "9223372036854775808",
    "-9223372036854775809", "\"\\uD800\"", "\"\\uDC00\"", "\"\\uD800\\u0041\"", "\"a\nb\"",
    "{\"a\":1,\"a\":1}", "{\"a\":}", "[,1]", "[1,,2]", "{\"a\":1,}", "[]x", "{]",
    "\"\\x\"", "\"\\u12G4\"", "[[[", "{{\"a\":1}",
  ]
  for bad in bad_inputs {
    assert_true(@src.parse_json(bad) is Err(_))
  }
}

///|
test "audit: every non-empty prefix of a canonical event line is rejected" {
  let ledger = @src.Ledger::new()
  let first = ledger
    .append_redacted(audit_meta(@src.Create, "trunc-1"), [
      @src.Added("profile.name", @src.StrVal("Ada")),
      @src.Redacted("profile.phone"),
    ])
    .unwrap()
  let second = ledger
    .append_redacted(audit_meta(@src.Update, "trunc-1"), [
      @src.Changed("profile.name", @src.StrVal("Ada"), @src.StrVal("Grace")),
    ])
    .unwrap()
  let line = @src.encode_event(first)
  assert_eq(@src.decode_events_jsonl(line).unwrap(), [first])
  for cut in 1..<line.length() {
    let prefix = line[:cut].to_owned()
    match @src.decode_events_jsonl(prefix) {
      Err(_) => ()
      Ok(_) => fail("truncated line at \{cut} unexpectedly decoded")
    }
  }
  assert_true(@src.decode_events_jsonl(line + "\r") is Err(_))
  assert_eq(@src.decode_events_jsonl(line + "\r\n").unwrap(), [first])
  let both = @src.events_to_jsonl([first, second])
  assert_eq(@src.decode_events_jsonl(both).unwrap(), [first, second])
  assert_true(@src.decode_events_jsonl(both + "\n") is Err(_))
  assert_true(
    @src.decode_events_jsonl(both + second_line_truncated(second)) is Err(_),
  )
}

///|
fn second_line_truncated(event : @src.AuditEvent) -> String {
  let line = @src.encode_event(event)
  line[:line.length() - 1].to_owned()
}

///|
test "audit: JSON depth limit propagates through event and checkpoint loaders" {
  let too_deep = audit_repeat("[", 513) + "0" + audit_repeat("]", 513)
  match @src.parse_event_json(too_deep) {
    Err(@src.JsonSyntax(error)) =>
      assert_true(error.message.contains("nesting depth"))
    _ => fail("expected JsonSyntax depth error")
  }
  match @src.parse_checkpoint(too_deep) {
    Err(error) => assert_eq(error.code, "JSON_SYNTAX")
    Ok(_) => fail("expected checkpoint syntax error")
  }
  let line = too_deep + "\n"
  let jsonl_error = @src.decode_events_jsonl(line).unwrap_err()
  assert_eq(jsonl_error.line, 1)
  assert_true(jsonl_error.message.contains("nesting depth"))
}

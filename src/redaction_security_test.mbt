///|
fn rs_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
fn rs_meta(action : @src.Action, entity_id : String) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-30T12:00:00Z",
    actor: "security-tester",
    action,
    entity_type: "User",
    entity_id,
    reason: Some("redaction regression"),
  }
}

///|
fn rs_secret_in_event(event : @src.AuditEvent, secret : String) -> Bool {
  let texts = [
    @src.encode_event_payload(event),
    @src.encode_event(event),
    @src.events_to_jsonl([event]),
  ]
  for text in texts {
    if text.contains(secret) {
      return true
    }
  }
  false
}

///|
fn rs_secret_in_reports(
  events : Array[@src.AuditEvent],
  entity_type : String,
  entity_id : String,
  secret : String,
) -> Bool {
  let texts = [
    @src.render_ledger_report(events, @src.Markdown).unwrap(),
    @src.render_ledger_report(events, @src.Json).unwrap(),
    @src.render_entity_report(events, entity_type, entity_id, @src.Markdown).unwrap(),
    @src.render_entity_report(events, entity_type, entity_id, @src.Json).unwrap(),
  ]
  for text in texts {
    if text.contains(secret) {
      return true
    }
  }
  false
}

///|
fn rs_changes_have_nonempty_object(changes : Array[@src.FieldChange]) -> Bool {
  fn nonempty(value : @src.Value) -> Bool {
    match value {
      @src.ObjVal(fields) => !fields.is_empty()
      _ => false
    }
  }
  for change in changes {
    match change {
      @src.Added(_, value) if nonempty(value) => return true
      @src.Removed(_, value) if nonempty(value) => return true
      @src.Changed(_, old, new_val) =>
        if nonempty(old) || nonempty(new_val) {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn rs_assert_event_roundtrip(event : @src.AuditEvent) -> Unit raise {
  let line = @src.encode_event(event)
  assert_eq(@src.parse_event_json(line).unwrap(), event)
  let value = @src.parse_json(line).unwrap()
  assert_eq(@src.decode_event(value).unwrap(), event)
}

///|
test "security: update null to object cannot leak redacted child via parent allow" {
  let secret = "TOP-SECRET-NOTE-123"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let before = rs_object([("profile", @src.Null)])
  let after = rs_object([
    (
      "profile",
      rs_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let ledger = @src.Ledger::new()
  ignore(ledger.append(rs_meta(@src.Create, "u-1"), None, Some(before), policy))
  let event = ledger
    .append(rs_meta(@src.Update, "u-1"), Some(before), Some(after), policy)
    .unwrap()
  assert_eq(event.changes, [
    @src.Removed("profile", @src.Null),
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
  ])
  assert_true(!rs_changes_have_nonempty_object(event.changes))
  assert_true(!rs_secret_in_event(event, secret))
  assert_true(!rs_secret_in_reports(ledger.events(), "User", "u-1", secret))
  assert_eq(ledger.verify(), Ok({ records: 2, head_hash: event.hash, }))
  rs_assert_event_roundtrip(event)
  let jsonl = @src.events_to_jsonl(ledger.events())
  assert_true(!jsonl.contains(secret))
  assert_eq(@src.decode_events_jsonl(jsonl).unwrap(), ledger.events())
  let replay = ledger.replay("User", "u-1")
  assert_eq(replay.known_value("profile.level"), Some(@src.IntVal(1L)))
  assert_eq(replay.known_value("profile.note"), None)
  assert_true(replay.unknown_paths.contains("profile.note"))
  assert_eq(replay.has_conflicts(), false)
}

///|
test "security: update added and removed whole objects enforce child rules" {
  let secret = "TOP-SECRET-REMOVED-OR-ADDED"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
    .with_rule("profile.deep.hide", @src.Omit)
  let object_value = rs_object([
    (
      "profile",
      rs_object([
        ("level", @src.IntVal(1L)),
        ("note", @src.StrVal(secret)),
        (
          "deep",
          rs_object([
            ("keep", @src.StrVal("visible")),
            ("hide", @src.StrVal(secret + "-deep")),
          ]),
        ),
      ]),
    ),
  ])
  let ledger = @src.Ledger::new()
  let added = ledger
    .append(rs_meta(@src.Create, "u-2"), None, Some(object_value), policy)
    .unwrap()
  assert_eq(added.changes, [
    @src.Added("profile.deep.keep", @src.StrVal("visible")),
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
  ])
  assert_true(!rs_secret_in_event(added, secret))
  let removed = ledger
    .append(rs_meta(@src.Delete, "u-2"), Some(object_value), None, policy)
    .unwrap()
  assert_eq(removed.changes, [
    @src.Removed("profile.deep.keep", @src.StrVal("visible")),
    @src.Removed("profile.deep", @src.ObjVal(Map([]))),
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  assert_true(!rs_secret_in_event(removed, secret))
  assert_eq(ledger.verify(), Ok({ records: 2, head_hash: removed.hash, }))
  rs_assert_event_roundtrip(removed)
}

///|
test "security: object scalar and array transitions keep protected children out" {
  let secret = "TOP-SECRET-TRANSITION"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let object_value = rs_object([
    (
      "profile",
      rs_object([("level", @src.IntVal(7L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let scalar_value = rs_object([("profile", @src.StrVal("scalar"))])
  let array_value = rs_object([
    ("profile", @src.ArrVal([@src.IntVal(1L), @src.IntVal(2L)])),
  ])
  let cases = [
    (object_value, scalar_value),
    (scalar_value, object_value),
    (object_value, array_value),
    (array_value, object_value),
  ]
  for pair in cases {
    let (before, after) = pair
    let ledger = @src.Ledger::new()
    ignore(
      ledger.append(rs_meta(@src.Create, "u-3"), None, Some(before), policy),
    )
    let event = ledger
      .append(rs_meta(@src.Update, "u-3"), Some(before), Some(after), policy)
      .unwrap()
    assert_true(!rs_changes_have_nonempty_object(event.changes))
    assert_true(!rs_secret_in_event(event, secret))
    assert_eq(ledger.verify(), Ok({ records: 2, head_hash: event.hash, }))
    rs_assert_event_roundtrip(event)
    let replay = ledger.replay("User", "u-3")
    assert_eq(replay.has_conflicts(), false)
    assert_eq(replay.known_value("profile.note"), None)
    assert_true(!rs_secret_in_event(event, secret))
  }
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append(rs_meta(@src.Create, "u-3"), None, Some(object_value), policy),
  )
  let to_scalar = ledger
    .append(
      rs_meta(@src.Update, "u-3"),
      Some(object_value),
      Some(scalar_value),
      policy,
    )
    .unwrap()
  assert_eq(to_scalar.changes, [
    @src.Removed("profile.level", @src.IntVal(7L)),
    @src.Redacted("profile.note"),
    @src.Changed("profile", @src.ObjVal(Map([])), @src.StrVal("scalar")),
  ])
  let replay = ledger.replay("User", "u-3")
  assert_eq(replay.known_value("profile"), Some(@src.StrVal("scalar")))
  assert_eq(replay.known_value("profile.note"), None)
  assert_eq(replay.unknown_paths, [])
}

///|
test "security: escaped keys and multiple nested redacts are enforced" {
  let secret = "TOP-SECRET-ESCAPED"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.secret\\.key", @src.Redact)
    .with_rule("profile.deep.**", @src.Redact)
  let before = rs_object([("profile", rs_object([("level", @src.IntVal(1L))]))])
  let after = rs_object([
    (
      "profile",
      rs_object([
        ("level", @src.IntVal(2L)),
        ("secret.key", @src.StrVal(secret)),
        (
          "deep",
          rs_object([
            ("one", @src.StrVal(secret + "-one")),
            ("two", @src.StrVal(secret + "-two")),
          ]),
        ),
      ]),
    ),
  ])
  let ledger = @src.Ledger::new()
  ignore(ledger.append(rs_meta(@src.Create, "u-4"), None, Some(before), policy))
  let event = ledger
    .append(rs_meta(@src.Update, "u-4"), Some(before), Some(after), policy)
    .unwrap()
  assert_true(!rs_secret_in_event(event, secret))
  assert_eq(event.changes, [
    @src.Redacted("profile.deep.one"),
    @src.Redacted("profile.deep.two"),
    @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
    @src.Redacted("profile.secret\\.key"),
  ])
  assert_true(!rs_changes_have_nonempty_object(event.changes))
  rs_assert_event_roundtrip(event)
}

///|
test "security: later policy rules override earlier rules on object children" {
  let secret = "TOP-SECRET-ORDER"
  let object_value = rs_object([
    (
      "profile",
      rs_object([
        ("level", @src.IntVal(1L)),
        ("note", @src.StrVal(secret)),
        ("other", @src.StrVal("visible")),
      ]),
    ),
  ])
  let allow_last = @src.Policy::new()
    .with_rule("**", @src.Redact)
    .with_rule("profile.level", @src.Allow)
  let ledger = @src.Ledger::new()
  let event = ledger
    .append(rs_meta(@src.Create, "u-5"), None, Some(object_value), allow_last)
    .unwrap()
  assert_eq(event.changes, [
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Redacted("profile.other"),
  ])
  assert_true(!rs_secret_in_event(event, secret))
  let override_to_allow = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
    .with_rule("profile.note", @src.Allow)
  let allowed = ledger
    .append(
      rs_meta(@src.Update, "u-5"),
      Some(object_value),
      Some(
        rs_object([
          (
            "profile",
            rs_object([
              ("level", @src.IntVal(1L)),
              ("note", @src.StrVal(secret + "-2")),
              ("other", @src.StrVal("visible")),
            ]),
          ),
        ]),
      ),
      override_to_allow,
    )
    .unwrap()
  assert_true(
    allowed.changes.contains(
      @src.Changed(
        "profile.note",
        @src.StrVal(secret),
        @src.StrVal(secret + "-2"),
      ),
    ),
  )
}

///|
test "security: allowing only a leaf keeps it while object siblings stay redacted" {
  let secret = "TOP-SECRET-LEAF-ONLY"
  let policy = @src.Policy::new().with_rule("profile.level", @src.Allow)
  let before = rs_object([("profile", @src.Null)])
  let after = rs_object([
    (
      "profile",
      rs_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let ledger = @src.Ledger::new()
  ignore(ledger.append(rs_meta(@src.Create, "u-6"), None, Some(before), policy))
  let event = ledger
    .append(rs_meta(@src.Update, "u-6"), Some(before), Some(after), policy)
    .unwrap()
  assert_eq(event.changes, [
    @src.Redacted("profile"),
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
  ])
  assert_true(!rs_secret_in_event(event, secret))
  let replay = ledger.replay("User", "u-6")
  assert_eq(replay.known_value("profile.level"), Some(@src.IntVal(1L)))
  assert_eq(replay.known_value("profile.note"), None)
  assert_true(replay.unknown_paths.contains("profile.note"))
  let added_only = @src.Ledger::new()
  let added_event = added_only
    .append(rs_meta(@src.Create, "u-6b"), None, Some(after), policy)
    .unwrap()
  assert_eq(added_event.changes, [
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
  ])
}

///|
test "security: omitted child path and value disappear while siblings remain" {
  let secret = "TOP-SECRET-OMITTED"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Omit)
  let before = rs_object([
    (
      "profile",
      rs_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let after = rs_object([
    (
      "profile",
      rs_object([
        ("level", @src.IntVal(2L)),
        ("note", @src.StrVal(secret + "-new")),
      ]),
    ),
  ])
  let ledger = @src.Ledger::new()
  ignore(ledger.append(rs_meta(@src.Create, "u-7"), None, Some(before), policy))
  let event = ledger
    .append(rs_meta(@src.Update, "u-7"), Some(before), Some(after), policy)
    .unwrap()
  assert_eq(event.changes, [
    @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
  ])
  let text = @src.encode_event(event)
  assert_true(!text.contains(secret))
  assert_true(!text.contains("profile.note"))
  assert_true(!rs_secret_in_event(event, secret))
  rs_assert_event_roundtrip(event)
}

///|
test "security: empty objects null arrays and false remain distinct atomic values" {
  let secret = "TOP-SECRET-BOUNDARY"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.arr", @src.Redact)
    .with_rule("profile.note", @src.Redact)
  let value = rs_object([
    (
      "profile",
      rs_object([
        ("empty", @src.ObjVal(Map([]))),
        ("empty_str", @src.StrVal("")),
        ("flag", @src.BoolVal(false)),
        ("zero", @src.IntVal(0L)),
        ("nothing", @src.Null),
        (
          "arr",
          @src.ArrVal([
            @src.IntVal(1L),
            rs_object([("note", @src.StrVal(secret))]),
          ]),
        ),
        ("note", @src.StrVal(secret)),
      ]),
    ),
  ])
  let ledger = @src.Ledger::new()
  let event = ledger
    .append(rs_meta(@src.Create, "u-8"), None, Some(value), policy)
    .unwrap()
  assert_eq(event.changes, [
    @src.Redacted("profile.arr"),
    @src.Added("profile.empty", @src.ObjVal(Map([]))),
    @src.Added("profile.empty_str", @src.StrVal("")),
    @src.Added("profile.flag", @src.BoolVal(false)),
    @src.Redacted("profile.note"),
    @src.Added("profile.nothing", @src.Null),
    @src.Added("profile.zero", @src.IntVal(0L)),
  ])
  assert_true(!rs_secret_in_event(event, secret))
  assert_true(!rs_changes_have_nonempty_object(event.changes))
}

///|
test "security: arrays are atomic and child patterns do not reach array elements" {
  let secret = "TOP-SECRET-IN-ARRAY"
  let value = rs_object([
    (
      "profile",
      rs_object([
        ("arr", @src.ArrVal([rs_object([("note", @src.StrVal(secret))])])),
      ]),
    ),
  ])
  let array_allowed = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let result = @src.apply_policy(
    [
      @src.Added(
        "profile.arr",
        @src.ArrVal([rs_object([("note", @src.StrVal(secret))])]),
      ),
    ],
    array_allowed,
  )
  assert_eq(result.length(), 1)
  match result[0] {
    @src.Added("profile.arr", @src.ArrVal(_)) => ()
    _ => fail("expected whole array change to be preserved")
  }
  let array_redacted = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.arr", @src.Redact)
  let redacted = @src.apply_policy(
    [
      @src.Added(
        "profile.arr",
        @src.ArrVal([rs_object([("note", @src.StrVal(secret))])]),
      ),
    ],
    array_redacted,
  )
  assert_eq(redacted, [@src.Redacted("profile.arr")])
  assert_true(
    !@src.encode_event(
      @src.with_computed_hash(
        @src.draft_event(
          rs_meta(@src.Create, "u-9"),
          1,
          @src.genesis_hash(),
          redacted,
        ),
      ),
    ).contains(secret),
  )
  ignore(value)
}

///|
test "security: create update and delete agree on child policy for same shape" {
  let secret = "TOP-SECRET-CONSISTENCY"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let empty = rs_object([])
  let value = rs_object([
    (
      "profile",
      rs_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let ledger = @src.Ledger::new()
  let create = ledger
    .append(rs_meta(@src.Create, "u-10"), None, Some(value), policy)
    .unwrap()
  let update_missing = ledger
    .append(rs_meta(@src.Update, "u-10"), Some(empty), Some(value), policy)
    .unwrap()
  assert_eq(create.changes, update_missing.changes)
  let delete = ledger
    .append(rs_meta(@src.Delete, "u-10"), Some(value), None, policy)
    .unwrap()
  let update_removed = ledger
    .append(rs_meta(@src.Update, "u-10"), Some(value), Some(empty), policy)
    .unwrap()
  assert_eq(delete.changes, update_removed.changes)
  assert_true(!rs_secret_in_event(create, secret))
  assert_true(!rs_secret_in_event(delete, secret))
}

///|
test "security: direct apply_policy expands object values fail-closed" {
  let secret = "TOP-SECRET-DIRECT"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let old_object = rs_object([
    ("level", @src.IntVal(1L)),
    ("note", @src.StrVal(secret)),
  ])
  let new_object = rs_object([
    ("level", @src.IntVal(2L)),
    ("note", @src.StrVal(secret + "-new")),
  ])
  let added = @src.apply_policy([@src.Added("profile", new_object)], policy)
  assert_eq(added, [
    @src.Added("profile.level", @src.IntVal(2L)),
    @src.Redacted("profile.note"),
  ])
  let removed = @src.apply_policy([@src.Removed("profile", old_object)], policy)
  assert_eq(removed, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let changed = @src.apply_policy(
    [@src.Changed("profile", old_object, @src.Null)],
    policy,
  )
  assert_eq(changed, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Changed("profile", @src.ObjVal(Map([])), @src.Null),
  ])
  let both_objects = @src.apply_policy(
    [@src.Changed("profile", old_object, new_object)],
    policy,
  )
  assert_eq(both_objects, [
    @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
    @src.Redacted("profile.note"),
  ])
  let default_redacted = @src.apply_policy(
    [@src.Added("profile", new_object)],
    @src.Policy::new(),
  )
  assert_eq(default_redacted, [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
  ])
}

///|
test "security: append_redacted fails closed for non-empty object payloads" {
  let secret = "TOP-SECRET-APPEND-REDACTED"
  let ledger = @src.Ledger::new()
  let event = ledger
    .append_redacted(rs_meta(@src.Create, "u-11"), [
      @src.Added(
        "profile",
        rs_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
      ),
      @src.Changed(
        "meta",
        rs_object([("secret", @src.StrVal(secret))]),
        @src.Null,
      ),
      @src.Removed(
        "legacy",
        rs_object([("secret", @src.StrVal(secret + "-old"))]),
      ),
      @src.Added("safe", @src.ArrVal([@src.IntVal(1L)])),
      @src.Added("empty", @src.ObjVal(Map([]))),
      @src.Redacted("phone"),
    ])
    .unwrap()
  assert_eq(event.changes, [
    @src.Redacted("profile"),
    @src.Redacted("meta"),
    @src.Redacted("legacy"),
    @src.Added("safe", @src.ArrVal([@src.IntVal(1L)])),
    @src.Added("empty", @src.ObjVal(Map([]))),
    @src.Redacted("phone"),
  ])
  assert_true(!rs_secret_in_event(event, secret))
  assert_true(!rs_secret_in_reports(ledger.events(), "User", "u-11", secret))
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: event.hash, }))
  rs_assert_event_roundtrip(event)
}

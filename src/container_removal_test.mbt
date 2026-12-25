///|
fn cr_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
fn cr_meta(action : @src.Action, entity_id : String) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-31T10:00:00Z",
    actor: "container-tester",
    action,
    entity_type: "User",
    entity_id,
    reason: Some("container removal"),
  }
}

///|
fn cr_assert_roundtrip(events : Array[@src.AuditEvent]) -> Unit raise {
  let text = @src.events_to_jsonl(events)
  assert_eq(@src.decode_events_jsonl(text).unwrap(), events)
  for event in events {
    let line = @src.encode_event(event)
    assert_eq(@src.parse_event_json(line).unwrap(), event)
    assert_eq(@src.decode_event(@src.parse_json(line).unwrap()).unwrap(), event)
  }
  assert_eq(@src.verify(events).unwrap().records, events.length())
}

///|
fn cr_report_objects(
  events : Array[@src.AuditEvent],
  entity_id : String,
) -> Array[String] raise {
  let text = @src.render_entity_report(events, "User", entity_id, @src.Json).unwrap()
  match @src.parse_json(text).unwrap() {
    @src.ObjVal(fields) =>
      match fields.get("known_object_paths") {
        Some(@src.ArrVal(items)) => {
          let out : Array[String] = []
          for item in items {
            match item {
              @src.StrVal(path) => out.push(path)
              _ => fail("expected string known_object_path")
            }
          }
          out
        }
        _ => fail("expected known_object_paths array")
      }
    _ => fail("expected report object")
  }
}

///|
fn cr_assert_no_secret(
  events : Array[@src.AuditEvent],
  entity_id : String,
  secret : String,
) -> Unit raise {
  for event in events {
    assert_true(!@src.encode_event(event).contains(secret))
    assert_true(!@src.encode_event_payload(event).contains(secret))
  }
  assert_true(!@src.events_to_jsonl(events).contains(secret))
  let entity_report = @src.render_entity_report(
    events,
    "User",
    entity_id,
    @src.Json,
  ).unwrap()
  assert_true(!entity_report.contains(secret))
  let ledger_report = @src.render_ledger_report(events, @src.Markdown).unwrap()
  assert_true(!ledger_report.contains(secret))
  let replay = @src.replay_entity(events, "User", entity_id)
  match replay.known_value("profile") {
    Some(@src.StrVal(value)) => assert_true(!value.contains(secret))
    _ => ()
  }
}

///|
test "container removal: all-allow whole object update removes parent object" {
  let before = cr_object([
    (
      "profile",
      cr_object([
        ("level", @src.IntVal(1L)),
        ("note", @src.StrVal("visiblenote")),
      ]),
    ),
  ])
  let empty = cr_object([])
  let policy = @src.Policy::new().with_rule("**", @src.Allow)
  let ledger = @src.Ledger::new()
  ignore(ledger.append(cr_meta(@src.Create, "u-a"), None, Some(before), policy))
  let update = ledger
    .append(cr_meta(@src.Update, "u-a"), Some(before), Some(empty), policy)
    .unwrap()
  assert_eq(update.changes, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Removed("profile.note", @src.StrVal("visiblenote")),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let events = ledger.events()
  cr_assert_roundtrip(events)
  let replay = ledger.replay("User", "u-a")
  assert_eq(replay.known_fields.length(), 0)
  assert_eq(replay.known_object_paths, [])
  assert_eq(replay.known_value("profile"), None)
  assert_eq(replay.known_value("profile.level"), None)
  assert_eq(replay.known_value("profile.note"), None)
  assert_eq(replay.unknown_paths, [])
  assert_eq(replay.deleted, false)
  assert_eq(replay.has_issues(), false)
  assert_eq(cr_report_objects(events, "u-a"), [])
}

///|
test "container removal: redacted child whole object update clears unknown subtree" {
  let secret = "TOP-SECRET-CONTAINER-B"
  let before = cr_object([
    (
      "profile",
      cr_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let empty = cr_object([])
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let ledger = @src.Ledger::new()
  ignore(ledger.append(cr_meta(@src.Create, "u-b"), None, Some(before), policy))
  let update = ledger
    .append(cr_meta(@src.Update, "u-b"), Some(before), Some(empty), policy)
    .unwrap()
  assert_eq(update.changes, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let events = ledger.events()
  cr_assert_no_secret(events, "u-b", secret)
  cr_assert_roundtrip(events)
  let replay = ledger.replay("User", "u-b")
  assert_eq(replay.known_fields.length(), 0)
  assert_eq(replay.known_object_paths, [])
  assert_eq(replay.unknown_paths, [])
  assert_eq(replay.known_value("profile"), None)
  assert_eq(replay.known_value("profile.note"), None)
  assert_eq(replay.has_issues(), false)
  assert_eq(cr_report_objects(events, "u-b"), [])
}

///|
test "container removal: Delete action clears nested objects and state" {
  let secret = "TOP-SECRET-CONTAINER-C"
  let value = cr_object([
    (
      "profile",
      cr_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let ledger = @src.Ledger::new()
  ignore(ledger.append(cr_meta(@src.Create, "u-c"), None, Some(value), policy))
  let delete_event = ledger
    .append(cr_meta(@src.Delete, "u-c"), Some(value), None, policy)
    .unwrap()
  assert_eq(delete_event.changes, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let events = ledger.events()
  cr_assert_no_secret(events, "u-c", secret)
  cr_assert_roundtrip(events)
  let replay = ledger.replay("User", "u-c")
  assert_eq(replay.deleted, true)
  assert_eq(replay.known_fields.length(), 0)
  assert_eq(replay.known_object_paths, [])
  assert_eq(replay.unknown_paths, [])
  assert_eq(replay.known_value("profile"), None)
  assert_eq(replay.known_value("profile.level"), None)
  assert_eq(replay.has_issues(), false)
  let all_allow = @src.Policy::new().with_rule("**", @src.Allow)
  let allow_ledger = @src.Ledger::new()
  ignore(
    allow_ledger.append(
      cr_meta(@src.Create, "u-c2"),
      None,
      Some(value),
      all_allow,
    ),
  )
  ignore(
    allow_ledger.append(
      cr_meta(@src.Delete, "u-c2"),
      Some(value),
      None,
      all_allow,
    ),
  )
  let allow_replay = allow_ledger.replay("User", "u-c2")
  assert_eq(allow_replay.deleted, true)
  assert_eq(allow_replay.known_fields.length(), 0)
  assert_eq(allow_replay.known_object_paths, [])
  assert_eq(allow_replay.unknown_paths, [])
  assert_eq(allow_replay.known_value("profile"), None)
}

///|
test "container removal: nested contact deletion clears descendants only" {
  let secret = "TOP-SECRET-CONTAINER-NESTED"
  let before = cr_object([
    (
      "profile",
      cr_object([
        ("contact", cr_object([("phone", @src.StrVal(secret))])),
        ("name", @src.StrVal("Ada")),
      ]),
    ),
  ])
  let after = cr_object([("profile", cr_object([("name", @src.StrVal("Ada"))]))])
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.contact.phone", @src.Redact)
  let ledger = @src.Ledger::new()
  ignore(ledger.append(cr_meta(@src.Create, "u-d"), None, Some(before), policy))
  let update = ledger
    .append(cr_meta(@src.Update, "u-d"), Some(before), Some(after), policy)
    .unwrap()
  assert_eq(update.changes, [
    @src.Redacted("profile.contact.phone"),
    @src.Removed("profile.contact", @src.ObjVal(Map([]))),
  ])
  let events = ledger.events()
  cr_assert_no_secret(events, "u-d", secret)
  cr_assert_roundtrip(events)
  let replay = ledger.replay("User", "u-d")
  assert_eq(replay.known_value("profile.name"), Some(@src.StrVal("Ada")))
  assert_eq(replay.known_value("profile.contact"), None)
  assert_eq(replay.known_value("profile.contact.phone"), None)
  assert_eq(replay.unknown_paths, [])
  assert_eq(replay.known_object_paths, ["profile"])
  assert_eq(replay.has_issues(), false)
  assert_eq(cr_report_objects(events, "u-d"), ["profile"])
}

///|
test "container removal: actual empty object stays a known empty object" {
  let before = cr_object([("profile", cr_object([("level", @src.IntVal(1L))]))])
  let after = cr_object([("profile", cr_object([]))])
  let policy = @src.Policy::new().with_rule("**", @src.Allow)
  let ledger = @src.Ledger::new()
  ignore(ledger.append(cr_meta(@src.Create, "u-e"), None, Some(before), policy))
  let update = ledger
    .append(cr_meta(@src.Update, "u-e"), Some(before), Some(after), policy)
    .unwrap()
  assert_eq(update.changes, [@src.Removed("profile.level", @src.IntVal(1L))])
  let events = ledger.events()
  cr_assert_roundtrip(events)
  let replay = ledger.replay("User", "u-e")
  assert_eq(replay.known_fields.length(), 0)
  assert_eq(replay.known_object_paths, ["profile"])
  assert_eq(replay.known_value("profile"), Some(@src.ObjVal(Map([]))))
  assert_eq(replay.known_value("profile.level"), None)
  assert_eq(replay.unknown_paths, [])
  assert_eq(replay.has_issues(), false)
  assert_eq(cr_report_objects(events, "u-e"), ["profile"])
  let whole_deleted = @src.Ledger::new()
  ignore(
    whole_deleted.append(
      cr_meta(@src.Create, "u-e2"),
      None,
      Some(before),
      policy,
    ),
  )
  ignore(
    whole_deleted.append(
      cr_meta(@src.Update, "u-e2"),
      Some(before),
      Some(cr_object([])),
      policy,
    ),
  )
  let deleted_replay = whole_deleted.replay("User", "u-e2")
  assert_eq(deleted_replay.known_object_paths, [])
  assert_eq(deleted_replay.known_value("profile"), None)
}

///|
test "container removal: default redact and omit combinations keep no ghost objects" {
  let secret = "TOP-SECRET-CONTAINER-COMBO"
  let value = cr_object([
    (
      "profile",
      cr_object([("level", @src.IntVal(1L)), ("note", @src.StrVal(secret))]),
    ),
  ])
  let empty = cr_object([])
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append(
      cr_meta(@src.Create, "u-f"),
      None,
      Some(value),
      @src.Policy::new(),
    ),
  )
  let default_delete = ledger
    .append(
      cr_meta(@src.Update, "u-f"),
      Some(value),
      Some(empty),
      @src.Policy::new(),
    )
    .unwrap()
  assert_true(!@src.encode_event(default_delete).contains(secret))
  let default_replay = ledger.replay("User", "u-f")
  assert_eq(default_replay.known_fields.length(), 0)
  assert_eq(default_replay.known_object_paths, [])
  assert_eq(default_replay.unknown_paths, ["profile"])
  assert_eq(default_replay.known_value("profile"), None)
  let omit_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Omit)
  let omit_ledger = @src.Ledger::new()
  ignore(
    omit_ledger.append(
      cr_meta(@src.Create, "u-g"),
      None,
      Some(value),
      omit_policy,
    ),
  )
  let omit_delete = omit_ledger
    .append(cr_meta(@src.Update, "u-g"), Some(value), Some(empty), omit_policy)
    .unwrap()
  assert_true(!@src.encode_event(omit_delete).contains(secret))
  assert_true(!@src.encode_event(omit_delete).contains("profile.note"))
  let omit_replay = omit_ledger.replay("User", "u-g")
  assert_eq(omit_replay.known_fields.length(), 0)
  assert_eq(omit_replay.known_object_paths, [])
  assert_eq(omit_replay.unknown_paths, [])
  assert_eq(omit_replay.known_value("profile"), None)
  let all_omit = @src.Policy::new().with_rule("**", @src.Omit)
  let noop_ledger = @src.Ledger::new()
  ignore(
    noop_ledger.append(
      cr_meta(@src.Create, "u-h"),
      None,
      Some(value),
      @src.Policy::new().with_rule("**", @src.Allow),
    ),
  )
  assert_true(
    noop_ledger.append(
      cr_meta(@src.Update, "u-h"),
      Some(value),
      Some(empty),
      all_omit,
    )
    is None,
  )
}

///|
test "container removal: create update delete and report stay consistent" {
  let secret = "TOP-SECRET-CONTAINER-REPORT"
  let value = cr_object([
    (
      "profile",
      cr_object([
        ("contact", cr_object([("phone", @src.StrVal(secret))])),
        ("name", @src.StrVal("Ada")),
      ]),
    ),
  ])
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.contact.phone", @src.Redact)
  let ledger = @src.Ledger::new()
  let create = ledger
    .append(cr_meta(@src.Create, "u-i"), None, Some(value), policy)
    .unwrap()
  let update = ledger
    .append(
      cr_meta(@src.Update, "u-i"),
      Some(value),
      Some(cr_object([])),
      policy,
    )
    .unwrap()
  assert_eq(update.changes, [
    @src.Redacted("profile.contact.phone"),
    @src.Removed("profile.contact", @src.ObjVal(Map([]))),
    @src.Removed("profile.name", @src.StrVal("Ada")),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let events = ledger.events()
  cr_assert_no_secret(events, "u-i", secret)
  cr_assert_roundtrip(events)
  assert_eq(cr_report_objects([create], "u-i"), ["profile"])
  assert_eq(cr_report_objects(events, "u-i"), [])
  let replay = ledger.replay("User", "u-i")
  assert_eq(replay.known_fields.length(), 0)
  assert_eq(replay.known_object_paths, [])
  assert_eq(replay.unknown_paths, [])
  assert_eq(replay.has_issues(), false)
}

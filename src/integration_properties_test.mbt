///|
fn ip_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
fn ip_generate_value(seed : Int32, depth : Int32) -> @src.Value {
  if depth <= 0 {
    match seed % 6 {
      0 => @src.Null
      1 => @src.BoolVal(seed % 2 == 0)
      2 => @src.IntVal(seed.to_int64())
      3 => @src.StrVal("中文-emoji-😀-" + seed.to_string())
      4 => @src.StrVal("dot.key\\slash-" + seed.to_string())
      _ => @src.StrVal("")
    }
  } else {
    match seed % 5 {
      0 => @src.ObjVal(Map([]))
      1 =>
        @src.ArrVal([
          ip_generate_value(seed + 1, depth - 1),
          ip_generate_value(seed + 7, depth - 1),
        ])
      2 =>
        ip_object([
          ("普通", ip_generate_value(seed + 2, depth - 1)),
          ("dot.key", ip_generate_value(seed + 3, depth - 1)),
          ("back\\slash", ip_generate_value(seed + 4, depth - 1)),
        ])
      3 =>
        ip_object([
          ("public", ip_generate_value(seed + 5, depth - 1)),
          ("secret", @src.StrVal("SENTINEL-" + seed.to_string())),
        ])
      _ =>
        ip_object([
          ("meta", ip_generate_value(seed + 6, depth - 1)),
          ("empty", @src.ObjVal(Map([]))),
          ("flags", @src.ArrVal([@src.BoolVal(true), @src.Null])),
        ])
    }
  }
}

///|
fn ip_meta(
  action : @src.Action,
  entity_type : String,
  entity_id : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-29T10:00:00Z",
    actor: "property-tester",
    action,
    entity_type,
    entity_id,
    reason: Some("deterministic property"),
  }
}

///|
test "deterministic nested values round-trip through JSON" {
  for seed in 0..<120 {
    let value = ip_generate_value(seed, 3)
    let encoded = @src.encode_json(value)
    let parsed = @src.parse_json(encoded)
    assert_eq(parsed, Ok(value))
    let parsed_value = parsed.unwrap()
    assert_eq(parsed_value, value)
    assert_eq(@src.encode_json(parsed_value), encoded)
  }
  let special = ip_object([
    ("中文键", @src.StrVal("你好，世界 🌙")),
    ("dot.key", @src.IntVal(-9007199254740991L)),
    ("back\\slash", @src.ArrVal([@src.Null, @src.BoolVal(false)])),
    ("empty", @src.ObjVal(Map([]))),
  ])
  let encoded_special = @src.encode_json(special)
  assert_eq(@src.parse_json(encoded_special), Ok(special))
  assert_true(encoded_special.contains("你好，世界 🌙"))
}

///|
test "diff policy event encode decode verify stays structurally consistent" {
  let policy = @src.Policy::new()
    .with_rule("**", @src.Redact)
    .with_rule("public", @src.Allow)
    .with_rule("meta.*", @src.Allow)
  let meta = ip_meta(@src.Update, "Thing", "t-1")
  for seed in 0..<32 {
    let before = ip_generate_value(seed, 2)
    let after = ip_generate_value(seed + 101, 2)
    let raw = @src.raw_changes_for(@src.Update, Some(before), Some(after))
    let diff = @src.diff_values(before, after)
    assert_eq(raw, diff)
    let applied = @src.apply_policy(diff, policy)
    let ledger = @src.Ledger::new()
    match ledger.append(meta, Some(before), Some(after), policy) {
      Some(event) => {
        assert_eq(event.changes, applied)
        assert_eq(event.seq, 1)
        let event_text = @src.encode_event(event)
        let parsed_event = @src.parse_event_json(event_text).unwrap()
        assert_eq(parsed_event, event)
        let parsed_value = @src.parse_json(event_text).unwrap()
        assert_eq(@src.decode_event(parsed_value).unwrap(), event)
        assert_eq(
          @src.verify([event]),
          Ok({ records: 1, head_hash: event.hash, }),
        )
      }
      None => assert_true(applied.is_empty())
    }
  }
}

///|
test "redacted sentinels stay out of events JSONL and reports" {
  let sentinel = "PROPSECRET-不含明文-🧪"
  let before = ip_object([
    ("public", @src.StrVal("before-public")),
    ("secret", @src.StrVal(sentinel)),
    (
      "nested",
      ip_object([
        ("keep", @src.IntVal(1L)),
        ("hide", @src.StrVal(sentinel + "-before")),
      ]),
    ),
  ])
  let after = ip_object([
    ("public", @src.StrVal("after-public")),
    ("secret", @src.StrVal(sentinel + "-after-secret")),
    (
      "nested",
      ip_object([
        ("keep", @src.IntVal(2L)),
        ("hide", @src.StrVal(sentinel + "-after")),
      ]),
    ),
  ])
  let policy = @src.Policy::new()
    .with_rule("**", @src.Redact)
    .with_rule("public", @src.Allow)
    .with_rule("nested.keep", @src.Allow)
  let ledger = @src.Ledger::new()
  let event = ledger
    .append(
      ip_meta(@src.Update, "Thing", "t-2"),
      Some(before),
      Some(after),
      policy,
    )
    .unwrap()
  assert_eq(event.changes.length(), 4)
  let event_text = @src.encode_event(event)
  let jsonl = @src.events_to_jsonl(ledger.events())
  let report_md = @src.render_ledger_report(ledger.events(), @src.Markdown).unwrap()
  let report_json = @src.render_ledger_report(ledger.events(), @src.Json).unwrap()
  let entity_json = @src.render_entity_report(
    ledger.events(),
    "Thing",
    "t-2",
    @src.Json,
  ).unwrap()
  let combined = event_text + jsonl + report_md + report_json + entity_json
  assert_true(combined.contains("before-public"))
  assert_true(combined.contains("after-public"))
  assert_true(combined.contains("public"))
  assert_true(combined.contains("nested.keep"))
  assert_true(!combined.contains(sentinel))
  assert_true(!combined.contains("PROPSECRET"))
  assert_true(!combined.contains("before-before"))
  assert_eq(@src.decode_events_jsonl(jsonl).unwrap(), ledger.events())
  assert_eq(
    @src.verify(ledger.events()),
    Ok({ records: 1, head_hash: event.hash, }),
  )
}

///|
test "long deterministic ledger supports verify jsonl query pagination and replay" {
  let policy = @src.Policy::new()
    .with_rule("public", @src.Allow)
    .with_rule("level", @src.Allow)
  let ledger = @src.Ledger::new()
  let total = 120
  for index in 0..<total {
    let entity_number = index % 20
    let stage = index / 20
    let entity_id = "e-" + entity_number.to_string()
    let event = if stage == 0 {
      let after = ip_object([
        ("public", @src.StrVal("stage-0")),
        ("level", @src.IntVal(entity_number.to_int64())),
        ("secret", @src.StrVal("SECRET-" + entity_id + "-0")),
      ])
      ledger.append(
        ip_meta(@src.Create, "Load", entity_id),
        None,
        Some(after),
        policy,
      )
    } else {
      let before = ip_object([
        ("public", @src.StrVal("stage-" + (stage - 1).to_string())),
        ("level", @src.IntVal((entity_number + stage - 1).to_int64())),
        (
          "secret",
          @src.StrVal("SECRET-" + entity_id + "-" + (stage - 1).to_string()),
        ),
      ])
      let after = ip_object([
        ("public", @src.StrVal("stage-" + stage.to_string())),
        ("level", @src.IntVal((entity_number + stage).to_int64())),
        ("secret", @src.StrVal("SECRET-" + entity_id + "-" + stage.to_string())),
      ])
      ledger.append(
        ip_meta(@src.Update, "Load", entity_id),
        Some(before),
        Some(after),
        policy,
      )
    }
    let recorded = match event {
      Some(value) => value
      None => fail("expected event at index " + index.to_string())
    }
    assert_eq(recorded.seq, index + 1)
    assert_eq(
      ledger.verify(),
      Ok({ records: index + 1, head_hash: recorded.hash, }),
    )
  }
  let events = ledger.events()
  assert_eq(events.length(), total)
  let jsonl = @src.events_to_jsonl(events)
  let decoded = @src.decode_events_jsonl(jsonl).unwrap()
  assert_eq(decoded, events)
  assert_eq(
    @src.verify(decoded),
    Ok({ records: total, head_hash: events[total - 1].hash, }),
  )
  assert_true(!jsonl.contains("SECRET-"))
  assert_true(jsonl.contains("stage-5"))
  let all_query = @src.AuditQuery::new()
  let all_page = @src.query_events(events, all_query).unwrap()
  assert_eq(all_page.total_matched, total)
  assert_eq(all_page.events.length(), total)
  let paged : Array[@src.AuditEvent] = []
  let mut offset = 0
  while offset < total {
    let query : @src.AuditQuery = {
      ..@src.AuditQuery::new(),
      offset,
      limit: Some(7),
    }
    let page = @src.query_events(events, query).unwrap()
    assert_eq(page.total_matched, total)
    assert_eq(page.offset, offset)
    assert_eq(page.limit, Some(7))
    for event in page.events {
      paged.push(event)
    }
    offset += 7
  }
  assert_eq(paged.length(), total)
  assert_eq(paged, events)
  for entity_number in 0..<20 {
    let entity_id = "e-" + entity_number.to_string()
    let replay = ledger.replay("Load", entity_id)
    assert_eq(replay.events_applied, 6)
    assert_eq(replay.deleted, false)
    assert_eq(replay.has_issues(), false)
    assert_eq(replay.has_conflicts(), false)
    assert_eq(replay.known_value("public"), Some(@src.StrVal("stage-5")))
    assert_eq(
      replay.known_value("level"),
      Some(@src.IntVal((entity_number + 5).to_int64())),
    )
    assert_eq(replay.known_value("secret"), None)
    assert_eq(replay.unknown_paths, ["secret"])
  }
  let history = @src.history(events, "Load", "e-0")
  assert_eq(history.length(), 6)
  assert_eq(history[0].seq, 1)
  assert_eq(history[5].seq, 101)
  let deterministic_report = @src.render_ledger_report(events, @src.Markdown).unwrap()
  assert_eq(
    deterministic_report,
    @src.render_ledger_report(events, @src.Markdown).unwrap(),
  )
  assert_true(!deterministic_report.contains("SECRET-"))
  let deterministic_entity = @src.render_entity_report(
    events,
    "Load",
    "e-0",
    @src.Markdown,
  ).unwrap()
  assert_true(deterministic_entity.contains("stage-5"))
  assert_true(!deterministic_entity.contains("SECRET-"))
  assert_eq(
    deterministic_entity,
    @src.render_entity_report(events, "Load", "e-0", @src.Markdown).unwrap(),
  )
  let update_page = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    action: Some(@src.Update),
  }).unwrap()
  assert_eq(update_page.total_matched, 100)
}

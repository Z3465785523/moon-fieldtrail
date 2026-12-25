///|
fn dc_meta(
  action : @src.Action,
  actor : String,
  entity_type : String,
  entity_id : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-25T10:00:00Z",
    actor,
    action,
    entity_type,
    entity_id,
    reason: Some("deep copy test"),
  }
}

///|
fn dc_seal(
  seq : Int32,
  prev_hash : String,
  meta : @src.AuditMeta,
  changes : Array[@src.FieldChange],
) -> @src.AuditEvent {
  @src.with_computed_hash(@src.draft_event(meta, seq, prev_hash, changes))
}

///|
fn dc_ledger() -> @src.Ledger {
  let first = dc_seal(
    1,
    @src.genesis_hash(),
    dc_meta(@src.Create, "审计员", "User", "u-1"),
    [
      @src.Added("profile.name", @src.StrVal("张三😀")),
      @src.Added(
        "items",
        @src.ArrVal([
          @src.IntVal(1L),
          @src.ObjVal({
            "nested": @src.ArrVal([@src.Null, @src.StrVal("中文")]),
          }),
        ]),
      ),
      @src.Redacted("profile.phone"),
    ],
  )
  let second = dc_seal(
    2,
    first.hash,
    dc_meta(@src.Update, "审计员", "User", "u-1"),
    [
      @src.Changed(
        "items",
        @src.ArrVal([@src.IntVal(1L)]),
        @src.ArrVal([@src.IntVal(1L), @src.IntVal(2L)]),
      ),
      @src.Changed(
        "profile.meta",
        @src.ObjVal({ "标签": @src.ArrVal([@src.StrVal("旧")]) }),
        @src.ObjVal({ "标签": @src.ArrVal([@src.StrVal("新")]) }),
      ),
      @src.Added("something", @src.Null),
    ],
  )
  let third = dc_seal(
    3,
    second.hash,
    dc_meta(@src.Delete, "审计员", "Order", "o-1"),
    [
      @src.Removed("items", @src.ArrVal([@src.IntVal(1L)])),
      @src.Removed(
        "profile.meta",
        @src.ObjVal({ "标签": @src.ArrVal([@src.StrVal("删除")]) }),
      ),
      @src.Redacted("secret"),
    ],
  )
  @src.Ledger::from_events([first, second, third]).unwrap()
}

///|
test "query ArrVal result mutation stays isolated from source and ledger" {
  let ledger = dc_ledger()
  let source = ledger.events()
  let original_third = source[2]
  let count_before = ledger.record_count()
  let head_before = ledger.head_hash()
  let verify_before = ledger.verify()
  let query = { ..@src.AuditQuery::new(), path_pattern: Some("items"), }
  let page = @src.query_events(source, query).unwrap()
  assert_eq(page.total_matched, 3)
  match page.events[2].changes[0] {
    @src.Removed(_, @src.ArrVal(items)) => items.push(@src.IntVal(999L))
    _ => fail("expected Removed ArrVal at seq 3")
  }
  assert_true(page.events[2] != original_third)
  assert_eq(source[2], original_third)
  assert_eq(ledger.events(), source)
  let ledger_page = ledger.query(query).unwrap()
  match ledger_page.events[2].changes[0] {
    @src.Removed(_, @src.ArrVal(items)) => items.push(@src.IntVal(777L))
    _ => fail("expected Removed ArrVal from ledger query")
  }
  assert_true(ledger_page.events[2] != original_third)
  assert_eq(ledger.events()[2], original_third)
  assert_eq(ledger.record_count(), count_before)
  assert_eq(ledger.head_hash(), head_before)
  assert_eq(ledger.verify(), verify_before)
}

///|
test "query ObjVal result mutation stays isolated from source and ledger" {
  let ledger = dc_ledger()
  let source = ledger.events()
  let original_second = source[1]
  let verify_before = ledger.verify()
  let query = { ..@src.AuditQuery::new(), path_pattern: Some("profile.meta"), }
  let page = @src.query_events(source, query).unwrap()
  assert_eq(page.total_matched, 2)
  match page.events[0].changes[1] {
    @src.Changed(_, @src.ObjVal(old_map), @src.ObjVal(new_map)) => {
      old_map.set("注入旧", @src.StrVal("旧值"))
      new_map.set("注入新", @src.StrVal("新值"))
    }
    _ => fail("expected Changed ObjVal for profile.meta")
  }
  assert_true(page.events[0] != original_second)
  assert_eq(source[1], original_second)
  assert_eq(ledger.events(), source)
  assert_eq(ledger.verify(), verify_before)
}

///|
test "Ledger::events snapshot nested mutation does not affect ledger" {
  let ledger = dc_ledger()
  let original = ledger.events()
  let snapshot = ledger.events()
  let verify_before = ledger.verify()
  match snapshot[0].changes[1] {
    @src.Added(_, @src.ArrVal(items)) => {
      items.push(@src.IntVal(42L))
      match items[1] {
        @src.ObjVal(fields) => fields.set("注入", @src.StrVal("快照"))
        _ => fail("expected nested object in items")
      }
    }
    _ => fail("expected Added ArrVal in first event")
  }
  assert_true(snapshot != original)
  assert_eq(ledger.events(), original)
  assert_eq(ledger.verify(), verify_before)
}

///|
test "Ledger::history and free history return isolated nested values" {
  let ledger = dc_ledger()
  let original = ledger.events()
  let verify_before = ledger.verify()
  let ledger_history = ledger.history("User", "u-1")
  assert_eq(ledger_history.length(), 2)
  match ledger_history[0].changes[1] {
    @src.Added(_, @src.ArrVal(items)) => items.push(@src.IntVal(88L))
    _ => fail("expected history ArrVal")
  }
  match ledger_history[1].changes[1] {
    @src.Changed(_, @src.ObjVal(old_map), _) =>
      old_map.set("注入", @src.StrVal("历史"))
    _ => fail("expected history ObjVal")
  }
  assert_true(ledger_history != [original[0], original[1]])
  assert_eq(ledger.events(), original)
  assert_eq(ledger.verify(), verify_before)
  let source = ledger.events()
  let free_history = @src.history(source, "Order", "o-1")
  assert_eq(free_history.length(), 1)
  match free_history[0].changes[0] {
    @src.Removed(_, @src.ArrVal(items)) => items.push(@src.IntVal(66L))
    _ => fail("expected free history ArrVal")
  }
  assert_eq(source, original)
}

///|
test "Ledger::from_events clones nested input before storing" {
  let source_events = dc_ledger().events()
  let restored = @src.Ledger::from_events(source_events).unwrap()
  let original = restored.events()
  let verify_before = restored.verify()
  match source_events[0].changes[1] {
    @src.Added(_, @src.ArrVal(items)) => items.push(@src.IntVal(555L))
    _ => fail("expected input ArrVal")
  }
  match source_events[1].changes[1] {
    @src.Changed(_, @src.ObjVal(old_map), _) =>
      old_map.set("注入", @src.StrVal("输入"))
    _ => fail("expected input ObjVal")
  }
  assert_eq(restored.events(), original)
  assert_eq(restored.verify(), verify_before)
}

///|
test "Ledger::append isolates returned event and input values from ledger" {
  let ledger = @src.Ledger::new()
  let after = @src.ObjVal({
    "items": @src.ArrVal([
      @src.IntVal(1L),
      @src.ObjVal({ "nested": @src.StrVal("值") }),
    ]),
    "name": @src.StrVal("Ada"),
  })
  let policy = @src.Policy::new()
    .with_rule("items", @src.Allow)
    .with_rule("name", @src.Allow)
  let returned = ledger
    .append(
      dc_meta(@src.Create, "审计员", "User", "u-1"),
      None,
      Some(after),
      policy,
    )
    .unwrap()
  let stored = ledger.events()
  assert_eq(returned, stored[0])
  returned.changes.push(@src.Redacted("injected.change"))
  match returned.changes[0] {
    @src.Added(_, @src.ArrVal(items)) => {
      items.push(@src.IntVal(99L))
      match items[1] {
        @src.ObjVal(fields) => fields.set("注入", @src.StrVal("返回值"))
        _ => fail("expected returned nested object")
      }
    }
    _ => fail("expected returned Added ArrVal")
  }
  match after {
    @src.ObjVal(fields) =>
      match fields.get("items") {
        Some(@src.ArrVal(items)) => {
          items.push(@src.IntVal(123L))
          match items[1] {
            @src.ObjVal(nested) => nested.set("注入", @src.StrVal("输入"))
            _ => fail("expected input nested object")
          }
        }
        _ => fail("expected input items array")
      }
    _ => fail("expected input object")
  }
  assert_true(returned != stored[0])
  assert_eq(ledger.events(), stored)
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: stored[0].hash, }))
}

///|
test "Ledger::append_redacted isolates returned event and input changes" {
  let ledger = @src.Ledger::new()
  let changes = [
    @src.Added("items", @src.ArrVal([@src.IntVal(1L)])),
    @src.Changed("meta", @src.ObjVal(Map([])), @src.Null),
    @src.Redacted("phone"),
  ]
  let returned = ledger
    .append_redacted(dc_meta(@src.Create, "审计员", "User", "u-1"), changes)
    .unwrap()
  let stored = ledger.events()
  returned.changes.push(@src.Redacted("injected.change"))
  match returned.changes[0] {
    @src.Added(_, @src.ArrVal(items)) => items.push(@src.IntVal(11L))
    _ => fail("expected returned ArrVal")
  }
  match returned.changes[1] {
    @src.Changed(_, @src.ObjVal(old_map), _) =>
      old_map.set("注入", @src.StrVal("返回"))
    _ => fail("expected returned ObjVal")
  }
  changes.push(@src.Redacted("injected.input"))
  match changes[0] {
    @src.Added(_, @src.ArrVal(items)) => items.push(@src.IntVal(22L))
    _ => fail("expected input ArrVal")
  }
  match changes[1] {
    @src.Changed(_, @src.ObjVal(old_map), _) =>
      old_map.set("注入", @src.StrVal("输入"))
    _ => fail("expected input ObjVal")
  }
  assert_true(returned != stored[0])
  assert_eq(ledger.events(), stored)
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: stored[0].hash, }))
}

///|
test "deep clone preserves nested values and all four field change kinds" {
  let nested = @src.ObjVal({
    "中文键": @src.ArrVal([
      @src.Null,
      @src.ObjVal({
        "emoji": @src.StrVal("😀"),
        "深层": @src.ArrVal([@src.IntVal(7L), @src.BoolVal(true)]),
      }),
    ]),
  })
  let event = @src.with_computed_hash(
    @src.draft_event(
      dc_meta(@src.Update, "审计员", "User", "u-1"),
      1,
      @src.genesis_hash(),
      [
        @src.Added("新增字段", nested),
        @src.Removed("删除字段", nested),
        @src.Changed("修改字段", @src.Null, nested),
        @src.Redacted("脱敏字段"),
      ],
    ),
  )
  let encoded = @src.encode_event(event)
  let ledger = @src.Ledger::from_events([event]).unwrap()
  let page = ledger.query(@src.AuditQuery::new()).unwrap()
  assert_eq(page.events.length(), 1)
  assert_eq(page.events[0].changes.length(), 4)
  assert_eq(page.events[0], event)
  assert_eq(@src.encode_event(page.events[0]), encoded)
  match page.events[0].changes[0] {
    @src.Added(_, @src.ObjVal(fields)) =>
      match fields.get("中文键") {
        Some(@src.ArrVal(items)) =>
          match items[1] {
            @src.ObjVal(inner) =>
              match inner.get("深层") {
                Some(@src.ArrVal(deep)) => deep.push(@src.IntVal(99L))
                _ => fail("expected deep array")
              }
            _ => fail("expected inner object")
          }
        _ => fail("expected Chinese key array")
      }
    _ => fail("expected Added object value")
  }
  assert_true(page.events[0] != event)
  assert_eq(ledger.events()[0], event)
  assert_eq(ledger.verify(), Ok({ records: 1, head_hash: event.hash, }))
}

///|
test "event constructors and decoder isolate their nested inputs" {
  let meta = dc_meta(@src.Create, "审计员", "User", "u-1")
  let changes = [
    @src.Added(
      "items",
      @src.ArrVal([@src.IntVal(1L), @src.ObjVal({ "k": @src.StrVal("v") })]),
    ),
  ]
  let draft = @src.draft_event(meta, 1, @src.genesis_hash(), changes)
  let draft_payload = @src.encode_event_payload(draft)
  match changes[0] {
    @src.Added(_, @src.ArrVal(items)) => {
      items.push(@src.IntVal(77L))
      match items[1] {
        @src.ObjVal(fields) => fields.set("注入", @src.StrVal("输入"))
        _ => fail("expected changes object")
      }
    }
    _ => fail("expected changes ArrVal")
  }
  assert_eq(@src.encode_event_payload(draft), draft_payload)
  let sealed_event = @src.with_computed_hash(draft)
  let sealed_hash = sealed_event.hash
  match draft.changes[0] {
    @src.Added(_, @src.ArrVal(items)) => items.push(@src.IntVal(88L))
    _ => fail("expected draft ArrVal")
  }
  draft.changes.push(@src.Redacted("injected.draft"))
  assert_eq(sealed_event.changes.length(), 1)
  assert_eq(@src.compute_event_hash(sealed_event), sealed_hash)
  let input_value = @src.parse_json(@src.encode_event(sealed_event)).unwrap()
  let decoded = @src.decode_event(input_value).unwrap()
  let decoded_encoded = @src.encode_event(decoded)
  match input_value {
    @src.ObjVal(fields) =>
      match fields.get("changes") {
        Some(@src.ArrVal(changes_array)) =>
          match changes_array[0] {
            @src.ObjVal(change_fields) =>
              match change_fields.get("after") {
                Some(@src.ArrVal(items)) => items.push(@src.IntVal(999L))
                _ => fail("expected after array")
              }
            _ => fail("expected change object")
          }
        _ => fail("expected changes array")
      }
    _ => fail("expected event object")
  }
  assert_eq(@src.encode_event(decoded), decoded_encoded)
}

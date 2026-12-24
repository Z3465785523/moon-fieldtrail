///|
fn rep_meta(
  actor : String,
  action : @src.Action,
  entity_type : String,
  entity_id : String,
  occurred_at : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at,
    actor,
    action,
    entity_type,
    entity_id,
    reason: None,
  }
}

///|
fn rep_ledger() -> @src.Ledger {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "u-1", "2026-12-28T10:00:00Z"),
      [
        @src.Added("email", @src.StrVal("ada@example.com")),
        @src.Added("profile.level", @src.IntVal(1L)),
        @src.Redacted("phone"),
      ],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("bob", @src.Update, "User", "u-1", "2026-12-28T10:05:00Z"),
      [
        @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
        @src.Redacted("profile.note"),
      ],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "Order", "o-1", "2026-12-28T10:10:00Z"),
      [@src.Added("status", @src.StrVal("new"))],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("carol", @src.Update, "Order", "o-1", "2026-12-28T10:15:00Z"),
      [
        @src.Changed("status", @src.StrVal("new"), @src.StrVal("paid")),
        @src.Redacted("phone"),
      ],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Delete, "User", "u-2", "2026-12-28T10:20:00Z"),
      [@src.Removed("email", @src.StrVal("gone@example.com"))],
    ),
  )
  ledger
}

///|
fn rep_parse_object(text : String) -> Map[String, @src.Value] raise {
  match @src.parse_json(text) {
    Ok(@src.ObjVal(fields)) => fields
    Ok(_) => fail("expected JSON object")
    Err(error) => fail("expected valid JSON: " + error.message)
  }
}

///|
test "ledger report empty ledger is stable in Markdown and JSON" {
  let events : Array[@src.AuditEvent] = []
  let markdown = @src.render_ledger_report(events, @src.Markdown).unwrap()
  assert_true(markdown.contains("# FieldTrail Ledger Audit Report"))
  assert_true(markdown.contains("- Report version: 1"))
  assert_true(markdown.contains("- Records: 0"))
  assert_true(markdown.contains("- First seq: n/a"))
  assert_true(markdown.contains("- Last seq: n/a"))
  assert_true(markdown.contains("- First occurred_at: n/a"))
  assert_true(markdown.contains("- Last occurred_at: n/a"))
  assert_true(markdown.contains("| create | 0 |"))
  assert_true(markdown.contains("| update | 0 |"))
  assert_true(markdown.contains("| delete | 0 |"))
  assert_true(markdown.contains("| (none) | 0 |"))
  assert_true(markdown.contains("- (none)"))
  let json_text = @src.render_ledger_report(events, @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("report"), Some(@src.StrVal("ledger")))
  assert_eq(fields.get("version"), Some(@src.IntVal(1L)))
  assert_eq(fields.get("records"), Some(@src.IntVal(0L)))
  assert_eq(fields.get("first_seq"), Some(@src.Null))
  assert_eq(fields.get("last_seq"), Some(@src.Null))
  assert_eq(fields.get("first_occurred_at"), Some(@src.Null))
  assert_eq(fields.get("last_occurred_at"), Some(@src.Null))
  assert_eq(fields.get("head_hash"), Some(@src.StrVal(@src.genesis_hash())))
  assert_eq(@src.render_ledger_report(events, @src.Markdown).unwrap(), markdown)
}

///|
test "ledger report counts and content match independent statistics" {
  let ledger = rep_ledger()
  let events = ledger.events()
  let json_text = @src.render_ledger_report(events, @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("records"), Some(@src.IntVal(5L)))
  assert_eq(fields.get("first_seq"), Some(@src.IntVal(1L)))
  assert_eq(fields.get("last_seq"), Some(@src.IntVal(5L)))
  assert_eq(
    fields.get("first_occurred_at"),
    Some(@src.StrVal("2026-12-28T10:00:00Z")),
  )
  assert_eq(
    fields.get("last_occurred_at"),
    Some(@src.StrVal("2026-12-28T10:20:00Z")),
  )
  assert_eq(fields.get("head_hash"), Some(@src.StrVal(events[4].hash)))
  assert_eq(fields.get("distinct_actor_count"), Some(@src.IntVal(3L)))
  assert_eq(fields.get("redacted_event_count"), Some(@src.IntVal(3L)))
  assert_eq(fields.get("redacted_change_count"), Some(@src.IntVal(3L)))
  match fields.get("action_counts") {
    Some(@src.ObjVal(counts)) => {
      assert_eq(counts.get("create"), Some(@src.IntVal(2L)))
      assert_eq(counts.get("update"), Some(@src.IntVal(2L)))
      assert_eq(counts.get("delete"), Some(@src.IntVal(1L)))
    }
    _ => fail("expected action_counts object")
  }
  match fields.get("entity_type_counts") {
    Some(@src.ObjVal(counts)) => {
      assert_eq(counts.get("User"), Some(@src.IntVal(3L)))
      assert_eq(counts.get("Order"), Some(@src.IntVal(2L)))
    }
    _ => fail("expected entity_type_counts object")
  }
  match fields.get("actor_counts") {
    Some(@src.ObjVal(counts)) => {
      assert_eq(counts.get("alice"), Some(@src.IntVal(3L)))
      assert_eq(counts.get("bob"), Some(@src.IntVal(1L)))
      assert_eq(counts.get("carol"), Some(@src.IntVal(1L)))
    }
    _ => fail("expected actor_counts object")
  }
  assert_eq(
    fields.get("redacted_paths"),
    Some(@src.ArrVal([@src.StrVal("phone"), @src.StrVal("profile.note")])),
  )
  let markdown = @src.render_ledger_report(events, @src.Markdown).unwrap()
  assert_true(markdown.contains("| create | 2 |"))
  assert_true(markdown.contains("| update | 2 |"))
  assert_true(markdown.contains("| delete | 1 |"))
  assert_true(markdown.contains("| User | 3 |"))
  assert_true(markdown.contains("| Order | 2 |"))
  assert_true(markdown.contains("| alice | 3 |"))
  assert_true(markdown.contains("| bob | 1 |"))
  assert_true(markdown.contains("| carol | 1 |"))
  assert_true(markdown.contains("- Redacted events: 3"))
  assert_true(markdown.contains("- Redacted changes: 3"))
  assert_true(markdown.contains("- phone"))
  assert_true(markdown.contains("- profile.note"))
}

///|
test "report count table ordering is deterministic regardless of insertion order" {
  let first = @src.Ledger::new()
  for actor in ["zeta", "alpha", "beta"] {
    ignore(
      first.append_redacted(
        rep_meta(actor, @src.Create, "User", actor, "2026-12-28T10:00:00Z"),
        [@src.Added("x", @src.IntVal(1L))],
      ),
    )
  }
  let second = @src.Ledger::new()
  for actor in ["beta", "zeta", "alpha"] {
    ignore(
      second.append_redacted(
        rep_meta(actor, @src.Create, "User", actor, "2026-12-28T10:00:00Z"),
        [@src.Added("x", @src.IntVal(1L))],
      ),
    )
  }
  let first_md = @src.render_ledger_report(first.events(), @src.Markdown).unwrap()
  let second_md = @src.render_ledger_report(second.events(), @src.Markdown).unwrap()
  let expected = "| alpha | 1 |\n| beta | 1 |\n| zeta | 1 |"
  assert_true(first_md.contains(expected))
  assert_true(second_md.contains(expected))
}

///|
test "ledger report rejects invalid chains without producing a report" {
  let events = rep_ledger().events()
  let tampered = events.copy()
  tampered[1] = { ..tampered[1], actor: "mallory", }
  let error = @src.render_ledger_report(tampered, @src.Markdown).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
  assert_eq(error.seq, 2)
  let error = @src.render_ledger_report(tampered, @src.Json).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
  let dropped = [events[0], events[2], events[3], events[4]]
  let error = @src.render_ledger_report(dropped, @src.Markdown).unwrap_err()
  assert_eq(error.code, "SEQ_NOT_CONTIGUOUS")
  assert_eq(error.seq, 2)
}

///|
test "ledger report escapes Markdown free text and preserves JSON strings" {
  let ledger = @src.Ledger::new()
  let meta = @src.AuditMeta::{
    occurred_at: "2026-12-28T10:00:00Z|time\n# bad",
    actor: "a|b\n# h`c`",
    action: @src.Create,
    entity_type: "T|ype\n# fake",
    entity_id: "u|1\n# fake`id`",
    reason: Some("SECRET-REASON"),
  }
  ignore(
    ledger.append_redacted(meta, [
      @src.Added("p|q`r\ns", @src.StrVal("v|w`x\ny")),
    ]),
  )
  let events = ledger.events()
  let markdown = @src.render_ledger_report(events, @src.Markdown).unwrap()
  assert_true(markdown.contains("a\\|b \\# h\\`c\\`"))
  assert_true(markdown.contains("T\\|ype \\# fake"))
  assert_true(markdown.contains("2026-12-28T10:00:00Z\\|time \\# bad"))
  assert_true(!markdown.contains("a|b\n# h`c`"))
  assert_true(!markdown.contains("\n# fake"))
  assert_true(!markdown.contains("SECRET-REASON"))
  let json_text = @src.render_ledger_report(events, @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(
    fields.get("first_occurred_at"),
    Some(@src.StrVal("2026-12-28T10:00:00Z|time\n# bad")),
  )
  match fields.get("actor_counts") {
    Some(@src.ObjVal(counts)) =>
      assert_eq(counts.get("a|b\n# h`c`"), Some(@src.IntVal(1L)))
    _ => fail("expected actor_counts")
  }
}

///|
test "entity report for a nonexistent entity is stable" {
  let events = rep_ledger().events()
  let markdown = @src.render_entity_report(
    events,
    "Ghost",
    "g-1",
    @src.Markdown,
  ).unwrap()
  assert_true(markdown.contains("# FieldTrail Entity Audit Report"))
  assert_true(markdown.contains("- Entity type: Ghost"))
  assert_true(markdown.contains("- Entity id: g-1"))
  assert_true(markdown.contains("- Matching records: 0"))
  assert_true(markdown.contains("- First seq: n/a"))
  assert_true(markdown.contains("- Last seq: n/a"))
  assert_true(markdown.contains("- Deleted: false"))
  assert_true(markdown.contains("- Events applied: 0"))
  assert_true(markdown.contains("| (none) | - |"))
  let json_text = @src.render_entity_report(events, "Ghost", "g-1", @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("entity_type"), Some(@src.StrVal("Ghost")))
  assert_eq(fields.get("entity_id"), Some(@src.StrVal("g-1")))
  assert_eq(fields.get("records"), Some(@src.IntVal(0L)))
  assert_eq(fields.get("first_seq"), Some(@src.Null))
  assert_eq(fields.get("last_seq"), Some(@src.Null))
  assert_eq(fields.get("deleted"), Some(@src.BoolVal(false)))
  assert_eq(fields.get("events_applied"), Some(@src.IntVal(0L)))
  assert_eq(fields.get("has_issues"), Some(@src.BoolVal(false)))
  assert_eq(fields.get("has_conflicts"), Some(@src.BoolVal(false)))
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => assert_eq(known.length(), 0)
    _ => fail("expected known_fields object")
  }
  assert_eq(fields.get("unknown_paths"), Some(@src.ArrVal([])))
}

///|
test "entity report reconstructs known fields, unknowns, counts, and actors" {
  let events = rep_ledger().events()
  let json_text = @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("entity_type"), Some(@src.StrVal("User")))
  assert_eq(fields.get("entity_id"), Some(@src.StrVal("u-1")))
  assert_eq(fields.get("records"), Some(@src.IntVal(2L)))
  assert_eq(fields.get("first_seq"), Some(@src.IntVal(1L)))
  assert_eq(fields.get("last_seq"), Some(@src.IntVal(2L)))
  assert_eq(
    fields.get("first_occurred_at"),
    Some(@src.StrVal("2026-12-28T10:00:00Z")),
  )
  assert_eq(
    fields.get("last_occurred_at"),
    Some(@src.StrVal("2026-12-28T10:05:00Z")),
  )
  assert_eq(fields.get("deleted"), Some(@src.BoolVal(false)))
  assert_eq(fields.get("events_applied"), Some(@src.IntVal(2L)))
  assert_eq(fields.get("distinct_actor_count"), Some(@src.IntVal(2L)))
  assert_eq(fields.get("has_issues"), Some(@src.BoolVal(false)))
  assert_eq(fields.get("has_conflicts"), Some(@src.BoolVal(false)))
  match fields.get("action_counts") {
    Some(@src.ObjVal(counts)) => {
      assert_eq(counts.get("create"), Some(@src.IntVal(1L)))
      assert_eq(counts.get("update"), Some(@src.IntVal(1L)))
      assert_eq(counts.get("delete"), Some(@src.IntVal(0L)))
    }
    _ => fail("expected action_counts")
  }
  assert_eq(
    fields.get("actors"),
    Some(@src.ArrVal([@src.StrVal("alice"), @src.StrVal("bob")])),
  )
  match fields.get("actor_counts") {
    Some(@src.ObjVal(counts)) => {
      assert_eq(counts.get("alice"), Some(@src.IntVal(1L)))
      assert_eq(counts.get("bob"), Some(@src.IntVal(1L)))
    }
    _ => fail("expected actor_counts")
  }
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => {
      assert_eq(known.length(), 2)
      assert_eq(known.get("email"), Some(@src.StrVal("ada@example.com")))
      assert_eq(known.get("profile.level"), Some(@src.IntVal(2L)))
      assert_eq(known.get("phone"), None)
    }
    _ => fail("expected known_fields")
  }
  assert_eq(
    fields.get("known_object_paths"),
    Some(@src.ArrVal([@src.StrVal("profile")])),
  )
  assert_eq(
    fields.get("unknown_paths"),
    Some(@src.ArrVal([@src.StrVal("phone"), @src.StrVal("profile.note")])),
  )
  assert_eq(fields.get("issues"), Some(@src.ArrVal([])))
  let markdown = @src.render_entity_report(events, "User", "u-1", @src.Markdown).unwrap()
  assert_true(markdown.contains("| profile.level | 2 |"))
  assert_true(markdown.contains("| email | \"ada@example.com\" |"))
  assert_true(markdown.contains("- phone"))
  assert_true(markdown.contains("- profile.note"))
  assert_true(!markdown.contains("| phone |"))
}

///|
test "entity report isolates same id different type and same type different id" {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "shared", "2026-12-28T10:00:00Z"),
      [@src.Added("email", @src.StrVal("user@example.com"))],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("bob", @src.Create, "Order", "shared", "2026-12-28T10:01:00Z"),
      [@src.Added("status", @src.StrVal("paid"))],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("carol", @src.Create, "User", "other", "2026-12-28T10:02:00Z"),
      [@src.Added("email", @src.StrVal("other@example.com"))],
    ),
  )
  let events = ledger.events()
  let user = @src.render_entity_report(events, "User", "shared", @src.Json).unwrap()
  let user_fields = rep_parse_object(user)
  assert_eq(user_fields.get("records"), Some(@src.IntVal(1L)))
  assert_eq(
    user_fields.get("actors"),
    Some(@src.ArrVal([@src.StrVal("alice")])),
  )
  match user_fields.get("known_fields") {
    Some(@src.ObjVal(known)) => {
      assert_eq(known.length(), 1)
      assert_eq(known.get("email"), Some(@src.StrVal("user@example.com")))
    }
    _ => fail("expected User known_fields")
  }
  let order = @src.render_entity_report(events, "Order", "shared", @src.Json).unwrap()
  let order_fields = rep_parse_object(order)
  assert_eq(order_fields.get("records"), Some(@src.IntVal(1L)))
  assert_eq(order_fields.get("actors"), Some(@src.ArrVal([@src.StrVal("bob")])))
  match order_fields.get("known_fields") {
    Some(@src.ObjVal(known)) => {
      assert_eq(known.length(), 1)
      assert_eq(known.get("status"), Some(@src.StrVal("paid")))
      assert_eq(known.get("email"), None)
    }
    _ => fail("expected Order known_fields")
  }
}

///|
test "entity report reflects create update delete and deleted state" {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "u-9", "2026-12-28T11:00:00Z"),
      [
        @src.Added("name", @src.StrVal("Ada")),
        @src.Added("level", @src.IntVal(1L)),
      ],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("bob", @src.Update, "User", "u-9", "2026-12-28T11:05:00Z"),
      [@src.Changed("level", @src.IntVal(1L), @src.IntVal(2L))],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("carol", @src.Delete, "User", "u-9", "2026-12-28T11:10:00Z"),
      [
        @src.Removed("name", @src.StrVal("Ada")),
        @src.Removed("level", @src.IntVal(2L)),
      ],
    ),
  )
  let events = ledger.events()
  let json_text = @src.render_entity_report(events, "User", "u-9", @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("records"), Some(@src.IntVal(3L)))
  assert_eq(fields.get("first_seq"), Some(@src.IntVal(1L)))
  assert_eq(fields.get("last_seq"), Some(@src.IntVal(3L)))
  assert_eq(fields.get("deleted"), Some(@src.BoolVal(true)))
  assert_eq(fields.get("events_applied"), Some(@src.IntVal(3L)))
  match fields.get("action_counts") {
    Some(@src.ObjVal(counts)) => {
      assert_eq(counts.get("create"), Some(@src.IntVal(1L)))
      assert_eq(counts.get("update"), Some(@src.IntVal(1L)))
      assert_eq(counts.get("delete"), Some(@src.IntVal(1L)))
    }
    _ => fail("expected action_counts")
  }
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => assert_eq(known.length(), 0)
    _ => fail("expected empty known_fields")
  }
  assert_eq(
    fields.get("actors"),
    Some(
      @src.ArrVal([
        @src.StrVal("alice"),
        @src.StrVal("bob"),
        @src.StrVal("carol"),
      ]),
    ),
  )
  let markdown = @src.render_entity_report(events, "User", "u-9", @src.Markdown).unwrap()
  assert_true(markdown.contains("- Deleted: true"))
}

///|
test "entity report includes replay issues in JSON and Markdown" {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "u-1", "2026-12-28T10:00:00Z"),
      [@src.Added("x", @src.IntVal(1L))],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Update, "User", "u-1", "2026-12-28T10:01:00Z"),
      [@src.Changed("x", @src.IntVal(99L), @src.IntVal(2L))],
    ),
  )
  let events = ledger.events()
  let json_text = @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("has_issues"), Some(@src.BoolVal(true)))
  assert_eq(fields.get("has_conflicts"), Some(@src.BoolVal(true)))
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => assert_eq(known.get("x"), Some(@src.IntVal(1L)))
    _ => fail("expected known_fields")
  }
  match fields.get("issues") {
    Some(@src.ArrVal(issues)) => {
      assert_eq(issues.length(), 1)
      match issues[0] {
        @src.ObjVal(issue) => {
          assert_eq(issue.get("code"), Some(@src.StrVal("CONFLICT")))
          assert_eq(issue.get("seq"), Some(@src.IntVal(2L)))
          assert_eq(issue.get("path"), Some(@src.StrVal("x")))
          assert_true(
            match issue.get("message") {
              Some(@src.StrVal(message)) => message.length() > 0
              _ => false
            },
          )
        }
        _ => fail("expected issue object")
      }
    }
    _ => fail("expected issues array")
  }
  let markdown = @src.render_entity_report(events, "User", "u-1", @src.Markdown).unwrap()
  assert_true(markdown.contains("| CONFLICT | 2 | x |"))
  assert_true(markdown.contains("- Has issues: true"))
  assert_true(markdown.contains("- Has conflicts: true"))
}

///|
test "entity report never leaks redacted or original sensitive values" {
  let ledger = @src.Ledger::new()
  let policy = @src.Policy::new().with_rule("email", @src.Allow)
  let after = @src.parse_json(
    "{\"email\":\"ada@example.com\",\"phone\":\"13800138000\",\"profile\":{\"level\":1,\"note\":\"TOP-SECRET-NOTE\"}}",
  ).unwrap()
  ignore(
    ledger.append(
      @src.AuditMeta::{
        occurred_at: "2026-12-28T10:00:00Z",
        actor: "alice",
        action: @src.Create,
        entity_type: "User",
        entity_id: "u-1",
        reason: Some("SECRET-REASON"),
      },
      None,
      Some(after),
      policy,
    ),
  )
  let events = ledger.events()
  for
    text in [
      @src.render_ledger_report(events, @src.Markdown).unwrap(),
      @src.render_ledger_report(events, @src.Json).unwrap(),
      @src.render_entity_report(events, "User", "u-1", @src.Markdown).unwrap(),
      @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap(),
    ] {
    assert_true(!text.contains("13800138000"))
    assert_true(!text.contains("TOP-SECRET-NOTE"))
    assert_true(!text.contains("SECRET-REASON"))
  }
  let fields = rep_parse_object(
    @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap(),
  )
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => {
      assert_eq(known.length(), 1)
      assert_eq(known.get("email"), Some(@src.StrVal("ada@example.com")))
      assert_eq(known.get("phone"), None)
    }
    _ => fail("expected known_fields")
  }
  assert_eq(
    fields.get("unknown_paths"),
    Some(
      @src.ArrVal([
        @src.StrVal("phone"),
        @src.StrVal("profile.level"),
        @src.StrVal("profile.note"),
      ]),
    ),
  )
}

///|
test "entity report escapes Markdown free text fields and paths" {
  let ledger = @src.Ledger::new()
  let entity_type = "T|ype\n# fake"
  let entity_id = "u|1\n# fake`id`"
  let actor = "a|b\n# h`c`"
  ignore(
    ledger.append_redacted(
      @src.AuditMeta::{
        occurred_at: "2026-12-28T10:00:00Z|t\n# x",
        actor,
        action: @src.Create,
        entity_type,
        entity_id,
        reason: Some("SECRET-REASON"),
      },
      [
        @src.Added("p|q`r\ns", @src.StrVal("known")),
        @src.Redacted("red|act`ed\npath"),
      ],
    ),
  )
  let events = ledger.events()
  let markdown = @src.render_entity_report(
    events,
    entity_type,
    entity_id,
    @src.Markdown,
  ).unwrap()
  assert_true(markdown.contains("T\\|ype \\# fake"))
  assert_true(markdown.contains("u\\|1 \\# fake\\`id\\`"))
  assert_true(markdown.contains("a\\|b \\# h\\`c\\`"))
  assert_true(markdown.contains("p\\|q\\`r s"))
  assert_true(markdown.contains("red\\|act\\`ed path"))
  assert_true(markdown.contains("2026-12-28T10:00:00Z\\|t \\# x"))
  assert_true(!markdown.contains("\n# fake"))
  assert_true(!markdown.contains("SECRET-REASON"))
  let json_text = @src.render_entity_report(
    events,
    entity_type,
    entity_id,
    @src.Json,
  ).unwrap()
  let fields = rep_parse_object(json_text)
  assert_eq(fields.get("entity_type"), Some(@src.StrVal(entity_type)))
  assert_eq(fields.get("entity_id"), Some(@src.StrVal(entity_id)))
  assert_eq(fields.get("actors"), Some(@src.ArrVal([@src.StrVal(actor)])))
}

///|
test "entity report rejects invalid chains" {
  let events = rep_ledger().events()
  let tampered = events.copy()
  tampered[0] = { ..tampered[0], actor: "mallory", }
  let error = @src.render_entity_report(tampered, "User", "u-1", @src.Markdown).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
  assert_eq(error.seq, 1)
  let error = @src.render_entity_report(tampered, "User", "u-1", @src.Json).unwrap_err()
  assert_eq(error.code, "HASH_MISMATCH")
}

///|
test "report rendering is deterministic across repeated calls and JSON parses round-trip" {
  let events = rep_ledger().events()
  let ledger_md = @src.render_ledger_report(events, @src.Markdown).unwrap()
  let ledger_json = @src.render_ledger_report(events, @src.Json).unwrap()
  assert_eq(
    @src.render_ledger_report(events, @src.Markdown).unwrap(),
    ledger_md,
  )
  assert_eq(@src.render_ledger_report(events, @src.Json).unwrap(), ledger_json)
  ignore(rep_parse_object(ledger_json))
  let entity_md = @src.render_entity_report(
    events,
    "User",
    "u-1",
    @src.Markdown,
  ).unwrap()
  let entity_json = @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap()
  assert_eq(
    @src.render_entity_report(events, "User", "u-1", @src.Markdown).unwrap(),
    entity_md,
  )
  assert_eq(
    @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap(),
    entity_json,
  )
  ignore(rep_parse_object(entity_json))
  assert_true(ledger_json.has_prefix("{"))
  assert_true(ledger_md.has_prefix("# FieldTrail Ledger Audit Report"))
  assert_true(entity_md.has_prefix("# FieldTrail Entity Audit Report"))
}

///|
test "entity report includes known object paths and empty object projections" {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "u-1", "2026-12-28T10:00:00Z"),
      [@src.Added("profile", @src.ObjVal(Map([])))],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Update, "User", "u-1", "2026-12-28T10:01:00Z"),
      [@src.Added("profile.name", @src.StrVal("Ada"))],
    ),
  )
  let events = ledger.events()
  let fields = rep_parse_object(
    @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap(),
  )
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => {
      assert_eq(known.length(), 1)
      assert_eq(known.get("profile.name"), Some(@src.StrVal("Ada")))
    }
    _ => fail("expected known_fields")
  }
  assert_eq(
    fields.get("known_object_paths"),
    Some(@src.ArrVal([@src.StrVal("profile")])),
  )
  assert_eq(fields.get("unknown_paths"), Some(@src.ArrVal([])))
  let markdown = @src.render_entity_report(events, "User", "u-1", @src.Markdown).unwrap()
  assert_true(markdown.contains("- profile"))
  assert_true(markdown.contains("| profile.name | \"Ada\" |"))
}

///|
test "entity report JSON preserves known field value types" {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "u-1", "2026-12-28T10:00:00Z"),
      [
        @src.Added(
          "arr",
          @src.ArrVal([
            @src.IntVal(1L),
            @src.Null,
            @src.BoolVal(false),
            @src.ObjVal({ "k": @src.StrVal("v") }),
          ]),
        ),
        @src.Added("zero", @src.IntVal(0L)),
        @src.Added("empty", @src.StrVal("")),
        @src.Added("false_value", @src.BoolVal(false)),
        @src.Added("null_value", @src.Null),
      ],
    ),
  )
  let fields = rep_parse_object(
    @src.render_entity_report(ledger.events(), "User", "u-1", @src.Json).unwrap(),
  )
  match fields.get("known_fields") {
    Some(@src.ObjVal(known)) => {
      assert_eq(
        known.get("arr"),
        Some(
          @src.ArrVal([
            @src.IntVal(1L),
            @src.Null,
            @src.BoolVal(false),
            @src.ObjVal({ "k": @src.StrVal("v") }),
          ]),
        ),
      )
      assert_eq(known.get("zero"), Some(@src.IntVal(0L)))
      assert_eq(known.get("empty"), Some(@src.StrVal("")))
      assert_eq(known.get("false_value"), Some(@src.BoolVal(false)))
      assert_eq(known.get("null_value"), Some(@src.Null))
    }
    _ => fail("expected known_fields")
  }
}

///|
test "entity report on an empty ledger is stable" {
  let events : Array[@src.AuditEvent] = []
  let markdown = @src.render_entity_report(events, "User", "u-1", @src.Markdown).unwrap()
  assert_true(markdown.contains("# FieldTrail Entity Audit Report"))
  assert_true(markdown.contains("- Entity type: User"))
  assert_true(markdown.contains("- Entity id: u-1"))
  assert_true(markdown.contains("- Matching records: 0"))
  assert_true(markdown.contains("- Deleted: false"))
  assert_true(markdown.contains("| (none) | - |"))
  let fields = rep_parse_object(
    @src.render_entity_report(events, "User", "u-1", @src.Json).unwrap(),
  )
  assert_eq(fields.get("records"), Some(@src.IntVal(0L)))
  assert_eq(fields.get("first_seq"), Some(@src.Null))
  assert_eq(fields.get("last_seq"), Some(@src.Null))
  assert_eq(fields.get("unknown_paths"), Some(@src.ArrVal([])))
  assert_eq(fields.get("issues"), Some(@src.ArrVal([])))
}

///|
test "ledger report deduplicates redacted paths while counting all redacted changes" {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Create, "User", "u-1", "2026-12-28T10:00:00Z"),
      [
        @src.Redacted("z.path"),
        @src.Redacted("a.path"),
        @src.Redacted("z.path"),
      ],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Update, "User", "u-1", "2026-12-28T10:01:00Z"),
      [@src.Redacted("a.path")],
    ),
  )
  ignore(
    ledger.append_redacted(
      rep_meta("alice", @src.Update, "User", "u-1", "2026-12-28T10:02:00Z"),
      [@src.Added("known", @src.IntVal(1L))],
    ),
  )
  let fields = rep_parse_object(
    @src.render_ledger_report(ledger.events(), @src.Json).unwrap(),
  )
  assert_eq(fields.get("records"), Some(@src.IntVal(3L)))
  assert_eq(fields.get("redacted_event_count"), Some(@src.IntVal(2L)))
  assert_eq(fields.get("redacted_change_count"), Some(@src.IntVal(4L)))
  assert_eq(
    fields.get("redacted_paths"),
    Some(@src.ArrVal([@src.StrVal("a.path"), @src.StrVal("z.path")])),
  )
  let markdown = @src.render_ledger_report(ledger.events(), @src.Markdown).unwrap()
  assert_true(markdown.contains("- Redacted events: 2"))
  assert_true(markdown.contains("- Redacted changes: 4"))
  assert_true(markdown.contains("- a.path\n- z.path"))
}

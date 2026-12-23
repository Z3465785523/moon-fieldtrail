///|
fn rp_meta(
  action : @src.Action,
  entity_type : String,
  entity_id : String,
) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-26T10:00:00Z",
    actor: "auditor",
    action,
    entity_type,
    entity_id,
    reason: None,
  }
}

///|
fn rp_event(
  seq : Int32,
  action : @src.Action,
  entity_type : String,
  entity_id : String,
  changes : Array[@src.FieldChange],
) -> @src.AuditEvent {
  @src.with_computed_hash(
    @src.draft_event(
      rp_meta(action, entity_type, entity_id),
      seq,
      @src.genesis_hash(),
      changes,
    ),
  )
}

///|
fn rp_find_issue(
  result : @src.ReplayResult,
  kind : @src.ReplayIssueKind,
) -> @src.ReplayIssue? {
  for issue in result.issues {
    if issue.kind == kind {
      return Some(issue)
    }
  }
  None
}

///|
fn rp_ledger() -> @src.Ledger {
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append_redacted(rp_meta(@src.Create, "User", "u-1"), [
      @src.Added(
        "profile",
        @src.ObjVal({ "level": @src.IntVal(1L), "name": @src.StrVal("Ada") }),
      ),
      @src.Redacted("phone"),
    ]),
  )
  ignore(
    ledger.append_redacted(rp_meta(@src.Create, "Order", "o-1"), [
      @src.Added("status", @src.StrVal("new")),
    ]),
  )
  ignore(
    ledger.append_redacted(rp_meta(@src.Update, "User", "u-1"), [
      @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
      @src.Added("tags", @src.ArrVal([@src.StrVal("a")])),
    ]),
  )
  ignore(
    ledger.append_redacted(rp_meta(@src.Create, "User", "u-2"), [
      @src.Added("email", @src.StrVal("u2@example.com")),
    ]),
  )
  ignore(
    ledger.append_redacted(rp_meta(@src.Create, "Order", "u-1"), [
      @src.Added("status", @src.StrVal("other")),
    ]),
  )
  ledger
}

///|
test "replay single CREATE with nested paths, arrays, null, Chinese and redacted" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile.level", @src.IntVal(1L)),
      @src.Added("profile.name", @src.StrVal("张三😀")),
      @src.Added(
        "tags",
        @src.ArrVal([
          @src.StrVal("中文"),
          @src.Null,
          @src.IntVal(0L),
          @src.BoolVal(false),
        ]),
      ),
      @src.Added("note", @src.StrVal("")),
      @src.Added("misc", @src.Null),
      @src.Redacted("phone"),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.level"), Some(@src.IntVal(1L)))
  assert_eq(result.known_value("profile.name"), Some(@src.StrVal("张三😀")))
  assert_eq(
    result.known_value("tags"),
    Some(
      @src.ArrVal([
        @src.StrVal("中文"),
        @src.Null,
        @src.IntVal(0L),
        @src.BoolVal(false),
      ]),
    ),
  )
  assert_eq(result.known_value("note"), Some(@src.StrVal("")))
  assert_eq(result.known_value("misc"), Some(@src.Null))
  assert_eq(result.known_value("phone"), None)
  assert_eq(result.unknown_paths, ["phone"])
  assert_eq(result.deleted, false)
  assert_eq(result.issues, [])
  assert_eq(result.events_applied, 1)
  assert_true(!result.has_issues())
  assert_true(!result.has_conflicts())
}

///|
test "replay CREATE and multiple UPDATE changes reach final values" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile.level", @src.IntVal(1L)),
      @src.Added("email", @src.StrVal("old@example.com")),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
      @src.Added("status", @src.StrVal("active")),
      @src.Removed("email", @src.StrVal("old@example.com")),
    ]),
    rp_event(3, @src.Update, "User", "u-1", [
      @src.Changed("status", @src.StrVal("active"), @src.StrVal("closed")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.level"), Some(@src.IntVal(2L)))
  assert_eq(result.known_value("status"), Some(@src.StrVal("closed")))
  assert_eq(result.known_value("email"), None)
  assert_eq(result.events_applied, 3)
  assert_eq(result.issues, [])
}

///|
test "whole object Added then child Changed does not create a false conflict" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added(
        "profile",
        @src.ObjVal({ "level": @src.IntVal(1L), "name": @src.StrVal("Ada") }),
      ),
      @src.Redacted("profile.phone"),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("profile.level", @src.IntVal(1L), @src.IntVal(2L)),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.level"), Some(@src.IntVal(2L)))
  assert_eq(result.known_value("profile.name"), Some(@src.StrVal("Ada")))
  assert_eq(
    result.known_value("profile"),
    Some(@src.ObjVal({ "level": @src.IntVal(2L), "name": @src.StrVal("Ada") })),
  )
  assert_eq(result.unknown_paths, ["profile.phone"])
  assert_eq(result.issues, [])
  assert_true(!result.has_conflicts())
}

///|
test "Changed before mismatch records Conflict without overwriting known value" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile.level", @src.IntVal(1L)),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("profile.level", @src.IntVal(99L), @src.IntVal(2L)),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.level"), Some(@src.IntVal(1L)))
  assert_eq(result.issues.length(), 1)
  let issue = result.issues[0]
  assert_eq(issue.kind, @src.Conflict)
  assert_eq(issue.kind.code(), "CONFLICT")
  assert_eq(issue.seq, 2)
  assert_eq(issue.path, "profile.level")
  assert_eq(issue.expected, Some(@src.IntVal(99L)))
  assert_eq(issue.actual, Some(@src.IntVal(1L)))
  assert_true(issue.message.length() > 0)
  assert_true(result.has_issues())
  assert_true(result.has_conflicts())
}

///|
test "whole object Changed matches before, replaces subtree, and detects mismatch" {
  let original = @src.ObjVal({
    "level": @src.IntVal(1L),
    "name": @src.StrVal("Ada"),
  })
  let next = @src.ObjVal({
    "level": @src.IntVal(2L),
    "name": @src.StrVal("Grace"),
  })
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("profile", original)]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("profile", original, next),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.level"), Some(@src.IntVal(2L)))
  assert_eq(result.known_value("profile.name"), Some(@src.StrVal("Grace")))
  assert_eq(result.known_value("profile"), Some(next))
  assert_eq(result.issues, [])
  let mismatch_events = events +
    [
      rp_event(3, @src.Update, "User", "u-1", [
        @src.Changed(
          "profile",
          @src.ObjVal({ "level": @src.IntVal(99L) }),
          @src.ObjVal({ "level": @src.IntVal(3L) }),
        ),
      ]),
    ]
  let mismatched = @src.replay_entity(mismatch_events, "User", "u-1")
  assert_eq(mismatched.known_value("profile.level"), Some(@src.IntVal(2L)))
  assert_true(mismatched.has_conflicts())
  let issue = rp_find_issue(mismatched, @src.Conflict)
  assert_true(issue is Some(_))
}

///|
test "CREATE with Redacted field marks unknown and keeps it out of known fields" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("email", @src.StrVal("ada@example.com")),
      @src.Redacted("phone"),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("email"), Some(@src.StrVal("ada@example.com")))
  assert_eq(result.known_value("phone"), None)
  assert_eq(result.known_fields.length(), 1)
  assert_eq(result.unknown_paths, ["phone"])
  assert_eq(result.issues, [])
}

///|
test "Redacted clears previously known value and parent redaction clears subtree" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("phone", @src.StrVal("13800138000")),
      @src.Added(
        "profile",
        @src.ObjVal({ "level": @src.IntVal(1L), "name": @src.StrVal("Ada") }),
      ),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Redacted("phone")]),
    rp_event(3, @src.Update, "User", "u-1", [@src.Redacted("profile")]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("phone"), None)
  assert_eq(result.known_value("profile"), None)
  assert_eq(result.known_value("profile.level"), None)
  assert_eq(result.known_value("profile.name"), None)
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.unknown_paths, ["phone", "profile"])
}

///|
test "unknown field later Changed adopts after and records UnknownBefore" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Redacted("phone")]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("phone", @src.StrVal("old"), @src.StrVal("new")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("phone"), Some(@src.StrVal("new")))
  assert_eq(result.unknown_paths, [])
  assert_eq(result.issues.length(), 1)
  let issue = result.issues[0]
  assert_eq(issue.kind, @src.UnknownBefore)
  assert_eq(issue.seq, 2)
  assert_eq(issue.path, "phone")
  assert_eq(issue.expected, Some(@src.StrVal("old")))
  assert_eq(issue.actual, None)
  assert_true(result.has_issues())
  assert_true(!result.has_conflicts())
}

///|
test "Removed removes known and unknown fields cleanly when values match" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("email", @src.StrVal("ada@example.com")),
      @src.Redacted("phone"),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Removed("email", @src.StrVal("ada@example.com")),
      @src.Removed("phone", @src.StrVal("whatever")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("email"), None)
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.unknown_paths, [])
  assert_eq(result.issues, [])
  assert_eq(result.events_applied, 2)
}

///|
test "Removed mismatch reports RemoveConflict and removes the field" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("name", @src.StrVal("Ada")),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Removed("name", @src.StrVal("Grace")),
      @src.Removed("absent", @src.IntVal(1L)),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("name"), None)
  assert_true(result.has_conflicts())
  let mismatch = rp_find_issue(result, @src.RemoveConflict)
  match mismatch {
    Some(issue) => {
      assert_eq(issue.seq, 2)
      assert_eq(issue.path, "name")
      assert_eq(issue.expected, Some(@src.StrVal("Grace")))
      assert_eq(issue.actual, Some(@src.StrVal("Ada")))
    }
    None => fail("expected RemoveConflict issue")
  }
  let missing = rp_find_issue(result, @src.MissingValue)
  assert_true(missing is Some(_))
}

///|
test "arrays stay atomic whole values and Null, empty string, zero, false are preserved" {
  let old_array = @src.ArrVal([
    @src.IntVal(1L),
    @src.ObjVal({ "k": @src.StrVal("v") }),
    @src.Null,
    @src.BoolVal(false),
  ])
  let new_array = @src.ArrVal([@src.StrVal("next"), @src.IntVal(9L)])
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("arr", old_array),
      @src.Added("zero", @src.IntVal(0L)),
      @src.Added("empty", @src.StrVal("")),
      @src.Added("false", @src.BoolVal(false)),
      @src.Added("null", @src.Null),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("arr", old_array, new_array),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("arr"), Some(new_array))
  assert_true(!result.known_fields.contains("arr.0"))
  assert_eq(result.known_value("zero"), Some(@src.IntVal(0L)))
  assert_eq(result.known_value("empty"), Some(@src.StrVal("")))
  assert_eq(result.known_value("false"), Some(@src.BoolVal(false)))
  assert_eq(result.known_value("null"), Some(@src.Null))
  assert_eq(result.issues, [])
}

///|
test "UPDATE without CREATE reports MissingCreate and MissingValue" {
  let events = [
    rp_event(1, @src.Update, "User", "u-1", [
      @src.Changed("name", @src.StrVal("old"), @src.StrVal("new")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("name"), Some(@src.StrVal("new")))
  assert_eq(result.events_applied, 1)
  assert_true(result.has_issues())
  assert_true(rp_find_issue(result, @src.MissingCreate) is Some(_))
  let missing = rp_find_issue(result, @src.MissingValue)
  match missing {
    Some(issue) => {
      assert_eq(issue.seq, 1)
      assert_eq(issue.path, "name")
    }
    None => fail("expected MissingValue issue")
  }
}

///|
test "DELETE marks deleted and later events report EventAfterDelete without reviving state" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("name", @src.StrVal("Ada")),
      @src.Added("level", @src.IntVal(1L)),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("level", @src.IntVal(1L), @src.IntVal(2L)),
    ]),
    rp_event(3, @src.Delete, "User", "u-1", [
      @src.Removed("name", @src.StrVal("Ada")),
      @src.Removed("level", @src.IntVal(2L)),
    ]),
    rp_event(4, @src.Update, "User", "u-1", [
      @src.Changed("level", @src.IntVal(2L), @src.IntVal(3L)),
    ]),
    rp_event(5, @src.Create, "User", "u-1", [
      @src.Added("level", @src.IntVal(9L)),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.deleted, true)
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_value("level"), None)
  assert_eq(result.events_applied, 5)
  assert_true(rp_find_issue(result, @src.EventAfterDelete) is Some(_))
  assert_eq(result.issues.length(), 2)
  assert_eq(result.issues[0].seq, 4)
  assert_eq(result.issues[1].seq, 5)
}

///|
test "DELETE of nonexistent entity reports MissingCreate and is marked deleted" {
  let events = [rp_event(1, @src.Delete, "User", "ghost", [])]
  let result = @src.replay_entity(events, "User", "ghost")
  assert_eq(result.deleted, true)
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.events_applied, 1)
  assert_eq(result.issues.length(), 1)
  assert_eq(result.issues[0].kind, @src.MissingCreate)
  assert_eq(result.issues[0].seq, 1)
}

///|
test "replay ignores other entities and tolerates global sequence gaps" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("a", @src.IntVal(1L))]),
    rp_event(2, @src.Create, "Order", "o-1", [@src.Added("b", @src.IntVal(2L))]),
    rp_event(3, @src.Create, "User", "u-2", [@src.Added("c", @src.IntVal(3L))]),
    rp_event(4, @src.Update, "User", "u-1", [
      @src.Changed("a", @src.IntVal(1L), @src.IntVal(4L)),
    ]),
    rp_event(5, @src.Create, "Order", "u-1", [@src.Added("d", @src.IntVal(5L))]),
    rp_event(6, @src.Update, "User", "u-1", [
      @src.Changed("a", @src.IntVal(4L), @src.IntVal(6L)),
    ]),
  ]
  let user = @src.replay_entity(events, "User", "u-1")
  assert_eq(user.events_applied, 3)
  assert_eq(user.known_value("a"), Some(@src.IntVal(6L)))
  assert_eq(user.known_fields.length(), 1)
  assert_eq(user.issues, [])
  assert_eq(user.known_value("b"), None)
  assert_eq(user.known_value("c"), None)
  assert_eq(user.known_value("d"), None)
  let order_same_id = @src.replay_entity(events, "Order", "u-1")
  assert_eq(order_same_id.events_applied, 1)
  assert_eq(order_same_id.known_value("d"), Some(@src.IntVal(5L)))
  assert_eq(order_same_id.known_value("a"), None)
}

///|
test "Ledger::replay matches free replay and leaves ledger unchanged" {
  let ledger = rp_ledger()
  let count_before = ledger.record_count()
  let head_before = ledger.head_hash()
  let verify_before = ledger.verify()
  let events_before = ledger.events()
  let via_method = ledger.replay("User", "u-1")
  let via_free = @src.replay_entity(ledger.events(), "User", "u-1")
  assert_eq(via_method, via_free)
  assert_eq(via_method.events_applied, 2)
  assert_eq(via_method.known_value("profile.level"), Some(@src.IntVal(2L)))
  assert_eq(via_method.known_value("profile.name"), Some(@src.StrVal("Ada")))
  assert_eq(
    via_method.known_value("tags"),
    Some(@src.ArrVal([@src.StrVal("a")])),
  )
  assert_eq(via_method.unknown_paths, ["phone"])
  assert_eq(via_method.issues, [])
  assert_eq(ledger.record_count(), count_before)
  assert_eq(ledger.head_hash(), head_before)
  assert_eq(ledger.verify(), verify_before)
  assert_eq(ledger.events(), events_before)
}

///|
test "replay result is a defensive copy and does not mutate source events" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added(
        "arr",
        @src.ArrVal([@src.IntVal(1L), @src.ObjVal({ "k": @src.StrVal("v") })]),
      ),
      @src.Redacted("hidden"),
    ]),
  ]
  let original_encoded = @src.encode_event(events[0])
  let result = @src.replay_entity(events, "User", "u-1")
  match result.known_fields.get("arr") {
    Some(@src.ArrVal(items)) => {
      items.push(@src.IntVal(99L))
      match items[1] {
        @src.ObjVal(fields) => fields.set("注入", @src.StrVal("结果"))
        _ => fail("expected nested object")
      }
    }
    _ => fail("expected known_arr array")
  }
  result.unknown_paths.push("extra")
  result.known_fields.set("new", @src.StrVal("x"))
  assert_eq(@src.encode_event(events[0]), original_encoded)
  match events[0].changes[0] {
    @src.Added(_, @src.ArrVal(items)) => {
      assert_eq(items.length(), 2)
      match items[1] {
        @src.ObjVal(fields) =>
          assert_eq(fields.get("k"), Some(@src.StrVal("v")))
        _ => fail("expected source nested object")
      }
    }
    _ => fail("expected source array")
  }
}

///|
test "replay empty input or no matching entity returns empty result" {
  let empty = @src.replay_entity([], "User", "u-1")
  assert_eq(empty.entity_type, "User")
  assert_eq(empty.entity_id, "u-1")
  assert_eq(empty.known_fields.length(), 0)
  assert_eq(empty.unknown_paths, [])
  assert_eq(empty.deleted, false)
  assert_eq(empty.issues, [])
  assert_eq(empty.events_applied, 0)
  let other = [
    rp_event(1, @src.Create, "Order", "o-1", [
      @src.Added("status", @src.StrVal("new")),
    ]),
  ]
  let none = @src.replay_entity(other, "User", "u-1")
  assert_eq(none.known_fields.length(), 0)
  assert_eq(none.unknown_paths, [])
  assert_eq(none.deleted, false)
  assert_eq(none.issues, [])
  assert_eq(none.events_applied, 0)
}

///|
test "unknown paths are sorted and deduplicated" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Redacted("zeta"),
      @src.Redacted("alpha"),
      @src.Redacted("zeta"),
      @src.Added("known", @src.StrVal("v")),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Redacted("alpha")]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.unknown_paths, ["alpha", "zeta"])
  assert_eq(result.known_value("known"), Some(@src.StrVal("v")))
}

///|
test "Added conflicting with an existing known value records AddConflict" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("email", @src.StrVal("old@example.com")),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Added("email", @src.StrVal("other@example.com")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("email"), Some(@src.StrVal("other@example.com")))
  assert_true(result.has_conflicts())
  let issue = rp_find_issue(result, @src.AddConflict)
  match issue {
    Some(issue) => {
      assert_eq(issue.seq, 2)
      assert_eq(issue.path, "email")
      assert_eq(issue.expected, Some(@src.StrVal("old@example.com")))
      assert_eq(issue.actual, Some(@src.StrVal("other@example.com")))
    }
    None => fail("expected AddConflict issue")
  }
}

///|
test "empty object later gains a direct child without stale parent shadowing" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile", @src.ObjVal(Map([]))),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Added("profile.name", @src.StrVal("Ada")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.name"), Some(@src.StrVal("Ada")))
  assert_eq(
    result.known_value("profile"),
    Some(@src.ObjVal({ "name": @src.StrVal("Ada") })),
  )
  assert_true(!result.known_fields.contains("profile"))
  assert_eq(result.known_object_paths, ["profile"])
  assert_eq(result.issues, [])
}

///|
test "deep empty object later gains a grandchild and every ancestor reads consistently" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("a", @src.ObjVal({ "b": @src.ObjVal(Map([])) })),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Added("a.b.c", @src.StrVal("x")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("a.b.c"), Some(@src.StrVal("x")))
  assert_eq(
    result.known_value("a.b"),
    Some(@src.ObjVal({ "c": @src.StrVal("x") })),
  )
  assert_eq(
    result.known_value("a"),
    Some(@src.ObjVal({ "b": @src.ObjVal({ "c": @src.StrVal("x") }) })),
  )
  assert_true(!result.known_fields.contains("a.b"))
  assert_eq(result.known_object_paths, ["a", "a.b"])
  assert_eq(result.issues, [])
}

///|
test "removing the last child keeps the known parent as an empty object" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile", @src.ObjVal({ "name": @src.StrVal("Ada") })),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Removed("profile.name", @src.StrVal("Ada")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("profile.name"), None)
  assert_eq(result.known_value("profile"), Some(@src.ObjVal(Map([]))))
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_object_paths, ["profile"])
  assert_eq(result.issues, [])
}

///|
test "removing the last nested grandchild restores nested empty objects" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added(
        "a",
        @src.ObjVal({ "b": @src.ObjVal({ "c": @src.StrVal("x") }) }),
      ),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Removed("a.b.c", @src.StrVal("x")),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("a.b.c"), None)
  assert_eq(result.known_value("a.b"), Some(@src.ObjVal(Map([]))))
  assert_eq(
    result.known_value("a"),
    Some(@src.ObjVal({ "b": @src.ObjVal(Map([])) })),
  )
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_object_paths, ["a", "a.b"])
  assert_eq(result.issues, [])
}

///|
test "removing one of several children keeps siblings and deleting all yields empty object" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added(
        "profile",
        @src.ObjVal({ "level": @src.IntVal(1L), "name": @src.StrVal("Ada") }),
      ),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Removed("profile.name", @src.StrVal("Ada")),
    ]),
    rp_event(3, @src.Update, "User", "u-1", [
      @src.Removed("profile.level", @src.IntVal(1L)),
    ]),
  ]
  let after_one = @src.replay_entity([events[0], events[1]], "User", "u-1")
  assert_eq(after_one.known_value("profile.name"), None)
  assert_eq(
    after_one.known_value("profile"),
    Some(@src.ObjVal({ "level": @src.IntVal(1L) })),
  )
  assert_eq(after_one.known_value("profile.level"), Some(@src.IntVal(1L)))
  assert_eq(after_one.issues, [])
  let after_all = @src.replay_entity(events, "User", "u-1")
  assert_eq(after_all.known_value("profile.level"), None)
  assert_eq(after_all.known_value("profile"), Some(@src.ObjVal(Map([]))))
  assert_eq(after_all.known_fields.length(), 0)
  assert_eq(after_all.known_object_paths, ["profile"])
  assert_eq(after_all.issues, [])
}

///|
test "whole object replacement to empty object stays consistent via Changed and Added" {
  let old = @src.ObjVal({ "level": @src.IntVal(1L) })
  let empty = @src.ObjVal(Map([]))
  let changed_events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("profile", old)]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Changed("profile", old, empty),
    ]),
  ]
  let changed = @src.replay_entity(changed_events, "User", "u-1")
  assert_eq(changed.known_value("profile"), Some(@src.ObjVal(Map([]))))
  assert_eq(changed.known_value("profile.level"), None)
  assert_eq(changed.known_fields.length(), 0)
  assert_eq(changed.known_object_paths, ["profile"])
  assert_eq(changed.issues, [])
  let added_events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("profile", old)]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Added("profile", empty)]),
  ]
  let added = @src.replay_entity(added_events, "User", "u-1")
  assert_eq(added.known_value("profile"), Some(@src.ObjVal(Map([]))))
  assert_eq(added.known_value("profile.level"), None)
  assert_eq(added.known_fields.length(), 0)
  assert_eq(added.known_object_paths, ["profile"])
  assert_true(added.has_conflicts())
  let add_conflict = rp_find_issue(added, @src.AddConflict)
  assert_true(add_conflict is Some(_))
}

///|
test "empty object is distinct from null, empty string, zero, and false" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("empty_obj", @src.ObjVal(Map([]))),
      @src.Added("null_value", @src.Null),
      @src.Added("empty_string", @src.StrVal("")),
      @src.Added("zero", @src.IntVal(0L)),
      @src.Added("false_value", @src.BoolVal(false)),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_eq(result.known_value("empty_obj"), Some(@src.ObjVal(Map([]))))
  assert_eq(result.known_value("null_value"), Some(@src.Null))
  assert_eq(result.known_value("empty_string"), Some(@src.StrVal("")))
  assert_eq(result.known_value("zero"), Some(@src.IntVal(0L)))
  assert_eq(result.known_value("false_value"), Some(@src.BoolVal(false)))
  assert_eq(result.known_fields.length(), 4)
  assert_eq(result.known_object_paths, ["empty_obj"])
  assert_eq(result.issues, [])
}

///|
test "empty object with redacted branch reports known projection and unknown separately" {
  let with_known_sibling = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile", @src.ObjVal(Map([]))),
      @src.Added("profile.name", @src.StrVal("Ada")),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Redacted("profile.phone")]),
  ]
  let result = @src.replay_entity(with_known_sibling, "User", "u-1")
  assert_eq(result.known_value("profile.name"), Some(@src.StrVal("Ada")))
  assert_eq(result.known_value("profile.phone"), None)
  assert_eq(
    result.known_value("profile"),
    Some(@src.ObjVal({ "name": @src.StrVal("Ada") })),
  )
  assert_eq(result.unknown_paths, ["profile.phone"])
  assert_eq(result.known_object_paths, ["profile"])
  assert_eq(result.issues, [])
  let only_unknown_child = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("profile", @src.ObjVal(Map([]))),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Redacted("profile.phone")]),
  ]
  let projected = @src.replay_entity(only_unknown_child, "User", "u-1")
  assert_eq(projected.known_value("profile.phone"), None)
  assert_eq(projected.unknown_paths, ["profile.phone"])
  assert_eq(projected.known_value("profile"), Some(@src.ObjVal(Map([]))))
  assert_eq(projected.known_object_paths, ["profile"])
  assert_eq(projected.known_fields.length(), 0)
  assert_eq(projected.issues, [])
}

///|
fn rp_test_path_within(path : String, prefix : String) -> Bool {
  path == prefix || path.has_prefix(prefix + ".")
}

///|
fn rp_assert_state_consistent(result : @src.ReplayResult) -> Unit raise {
  for path, value in result.known_fields {
    match value {
      @src.ObjVal(_) => fail("known_fields must not contain object values")
      _ => ()
    }
    for object_path in result.known_object_paths {
      assert_true(path != object_path)
      assert_true(!rp_test_path_within(object_path, path))
    }
    for other, _ in result.known_fields {
      assert_true(other == path || !rp_test_path_within(other, path))
    }
  }
}

///|
test "Added child under known scalar ancestor reports AddConflict and preserves scalar" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("x", @src.IntVal(1L))]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Added("x.y", @src.IntVal(2L))]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_true(result.has_conflicts())
  assert_eq(result.known_value("x"), Some(@src.IntVal(1L)))
  assert_eq(result.known_value("x.y"), None)
  assert_eq(result.known_fields.length(), 1)
  assert_eq(result.known_fields.get("x"), Some(@src.IntVal(1L)))
  assert_true(!result.known_fields.contains("x.y"))
  assert_eq(result.known_object_paths, [])
  assert_eq(result.issues.length(), 1)
  let issue = result.issues[0]
  assert_eq(issue.kind, @src.AddConflict)
  assert_eq(issue.seq, 2)
  assert_eq(issue.path, "x.y")
  assert_eq(issue.expected, Some(@src.IntVal(1L)))
  assert_eq(issue.actual, None)
  assert_true(issue.message.contains("x"))
  rp_assert_state_consistent(result)
}

///|
test "Added child under array, null, empty string, and false reports conflict" {
  for
    ancestor in [
      @src.ArrVal([@src.IntVal(1L)]),
      @src.Null,
      @src.StrVal(""),
      @src.BoolVal(false),
    ] {
    let events = [
      rp_event(1, @src.Create, "User", "u-1", [@src.Added("x", ancestor)]),
      rp_event(2, @src.Update, "User", "u-1", [
        @src.Added("x.y", @src.IntVal(2L)),
      ]),
    ]
    let result = @src.replay_entity(events, "User", "u-1")
    assert_true(result.has_conflicts())
    assert_eq(result.known_value("x"), Some(ancestor))
    assert_eq(result.known_value("x.y"), None)
    assert_eq(result.known_fields.length(), 1)
    assert_eq(result.known_object_paths, [])
    assert_eq(result.issues.length(), 1)
    assert_eq(result.issues[0].kind, @src.AddConflict)
    assert_eq(result.issues[0].path, "x.y")
    rp_assert_state_consistent(result)
  }
}

///|
test "Changed child under known atomic ancestor reports Conflict without writing child" {
  for
    ancestor in [
      @src.IntVal(1L),
      @src.ArrVal([@src.IntVal(1L)]),
      @src.Null,
      @src.StrVal(""),
      @src.BoolVal(false),
    ] {
    let events = [
      rp_event(1, @src.Create, "User", "u-1", [@src.Added("x", ancestor)]),
      rp_event(2, @src.Update, "User", "u-1", [
        @src.Changed("x.y", @src.IntVal(2L), @src.IntVal(3L)),
      ]),
    ]
    let result = @src.replay_entity(events, "User", "u-1")
    assert_true(result.has_conflicts())
    assert_eq(result.known_value("x"), Some(ancestor))
    assert_eq(result.known_value("x.y"), None)
    assert_eq(result.known_fields.length(), 1)
    assert_eq(result.known_object_paths, [])
    assert_eq(result.issues.length(), 1)
    assert_eq(result.issues[0].kind, @src.Conflict)
    assert_eq(result.issues[0].path, "x.y")
    assert_true(!result.issues[0].message.contains("no prior known value"))
    rp_assert_state_consistent(result)
  }
}

///|
test "deep child paths under a known scalar ancestor all report conflicts and preserve scalar" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("x", @src.IntVal(1L))]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Added("x.y.z", @src.IntVal(2L)),
    ]),
    rp_event(3, @src.Update, "User", "u-1", [
      @src.Changed("x.y.z", @src.IntVal(2L), @src.IntVal(3L)),
    ]),
    rp_event(4, @src.Update, "User", "u-1", [
      @src.Added("x.y", @src.ObjVal({ "z": @src.IntVal(4L) })),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_true(result.has_conflicts())
  assert_eq(result.known_value("x"), Some(@src.IntVal(1L)))
  assert_eq(result.known_value("x.y"), None)
  assert_eq(result.known_value("x.y.z"), None)
  assert_eq(result.known_fields.length(), 1)
  assert_eq(result.known_object_paths, [])
  assert_eq(result.issues.length(), 3)
  assert_eq(result.issues[0].kind, @src.AddConflict)
  assert_eq(result.issues[1].kind, @src.Conflict)
  assert_eq(result.issues[2].kind, @src.AddConflict)
  assert_eq(result.issues[0].path, "x.y.z")
  assert_eq(result.issues[1].path, "x.y.z")
  assert_eq(result.issues[2].path, "x.y")
  rp_assert_state_consistent(result)
}

///|
test "intermediate scalar ancestor inside a known object blocks deeper child write" {
  let events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("x", @src.ObjVal({ "a": @src.IntVal(1L) })),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [
      @src.Added("x.a.z", @src.IntVal(2L)),
    ]),
  ]
  let result = @src.replay_entity(events, "User", "u-1")
  assert_true(result.has_conflicts())
  assert_eq(result.known_value("x.a"), Some(@src.IntVal(1L)))
  assert_eq(result.known_value("x.a.z"), None)
  assert_eq(
    result.known_value("x"),
    Some(@src.ObjVal({ "a": @src.IntVal(1L) })),
  )
  assert_eq(result.known_fields.length(), 1)
  assert_eq(result.known_object_paths, ["x"])
  assert_eq(result.issues.length(), 1)
  assert_eq(result.issues[0].kind, @src.AddConflict)
  assert_eq(result.issues[0].path, "x.a.z")
  rp_assert_state_consistent(result)
}

///|
test "normal parent inference, known object child addition, and empty object child addition still work" {
  let inferred_events = [
    rp_event(1, @src.Create, "User", "u-1", [@src.Added("x.y", @src.IntVal(2L))]),
  ]
  let inferred = @src.replay_entity(inferred_events, "User", "u-1")
  assert_eq(inferred.known_value("x.y"), Some(@src.IntVal(2L)))
  assert_eq(
    inferred.known_value("x"),
    Some(@src.ObjVal({ "y": @src.IntVal(2L) })),
  )
  assert_eq(inferred.known_object_paths, ["x"])
  assert_eq(inferred.issues, [])
  rp_assert_state_consistent(inferred)
  let object_events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("x", @src.ObjVal({ "a": @src.StrVal("A") })),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Added("x.y", @src.IntVal(2L))]),
  ]
  let object_result = @src.replay_entity(object_events, "User", "u-1")
  assert_eq(object_result.known_value("x.a"), Some(@src.StrVal("A")))
  assert_eq(object_result.known_value("x.y"), Some(@src.IntVal(2L)))
  assert_eq(
    object_result.known_value("x"),
    Some(@src.ObjVal({ "a": @src.StrVal("A"), "y": @src.IntVal(2L) })),
  )
  assert_eq(object_result.known_object_paths, ["x"])
  assert_eq(object_result.issues, [])
  rp_assert_state_consistent(object_result)
  let empty_events = [
    rp_event(1, @src.Create, "User", "u-1", [
      @src.Added("x", @src.ObjVal(Map([]))),
    ]),
    rp_event(2, @src.Update, "User", "u-1", [@src.Added("x.y", @src.IntVal(2L))]),
  ]
  let empty_result = @src.replay_entity(empty_events, "User", "u-1")
  assert_eq(empty_result.known_value("x.y"), Some(@src.IntVal(2L)))
  assert_eq(
    empty_result.known_value("x"),
    Some(@src.ObjVal({ "y": @src.IntVal(2L) })),
  )
  assert_eq(empty_result.known_object_paths, ["x"])
  assert_eq(empty_result.issues, [])
  rp_assert_state_consistent(empty_result)
}

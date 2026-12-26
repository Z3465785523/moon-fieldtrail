///|
fn rps_meta(action : @src.Action, entity_id : String) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2027-01-03T00:00:00Z",
    actor: "replay-switch-tester",
    action,
    entity_type: "PolicySwitch",
    entity_id,
    reason: Some("replay policy switch"),
  }
}

///|
test "replay policy switch: Allow to Omit child marker clears subtree without conflict" {
  let allow_policy = @src.Policy::new().with_rule("**", @src.Allow)
  let omit_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Omit)
  let before = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"visiblenote\"}}",
  ).unwrap()
  let empty = @src.parse_json("{}").unwrap()
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append(
      rps_meta(@src.Create, "switch-1"),
      None,
      Some(before),
      allow_policy,
    ),
  )
  let update = ledger
    .append(
      rps_meta(@src.Update, "switch-1"),
      Some(before),
      Some(empty),
      omit_policy,
    )
    .unwrap()
  assert_eq(update.changes, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let event_text = @src.encode_event(update)
  assert_true(!event_text.contains("profile.note"))
  assert_true(!event_text.contains("visiblenote"))
  let events = ledger.events()
  assert_eq(@src.verify(events), Ok({ records: 2, head_hash: update.hash, }))
  let result = ledger.replay("PolicySwitch", "switch-1")
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_object_paths, [])
  assert_eq(result.unknown_paths, [])
  assert_eq(result.issues, [])
  assert_true(!result.has_issues())
  assert_true(!result.has_conflicts())
}

///|
test "replay policy switch: nested Allow to Omit markers clear omitted subtrees without conflicts" {
  let allow_policy = @src.Policy::new().with_rule("**", @src.Allow)
  let omit_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.contact.phone", @src.Omit)
    .with_rule("profile.note", @src.Omit)
  let before = @src.parse_json(
    "{\"profile\":{\"contact\":{\"phone\":\"nested-phone-secret\",\"public\":\"ok\"},\"level\":1,\"note\":\"visiblenote\"}}",
  ).unwrap()
  let empty = @src.parse_json("{}").unwrap()
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append(
      rps_meta(@src.Create, "switch-2"),
      None,
      Some(before),
      allow_policy,
    ),
  )
  let update = ledger
    .append(
      rps_meta(@src.Update, "switch-2"),
      Some(before),
      Some(empty),
      omit_policy,
    )
    .unwrap()
  assert_eq(update.changes, [
    @src.Removed("profile.contact.public", @src.StrVal("ok")),
    @src.Removed("profile.contact", @src.ObjVal(Map([]))),
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  let event_text = @src.encode_event(update)
  assert_true(!event_text.contains("profile.contact.phone"))
  assert_true(!event_text.contains("profile.note"))
  assert_true(!event_text.contains("nested-phone-secret"))
  assert_true(!event_text.contains("visiblenote"))
  let result = ledger.replay("PolicySwitch", "switch-2")
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_object_paths, [])
  assert_eq(result.unknown_paths, [])
  assert_eq(result.issues, [])
  assert_true(!result.has_conflicts())
}

///|
test "replay policy switch: Redacted to Omit clears unknown subtree without issues" {
  let create_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  let omit_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Omit)
  let before = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"visiblenote\"}}",
  ).unwrap()
  let empty = @src.parse_json("{}").unwrap()
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append(
      rps_meta(@src.Create, "switch-3"),
      None,
      Some(before),
      create_policy,
    ),
  )
  let update = ledger
    .append(
      rps_meta(@src.Update, "switch-3"),
      Some(before),
      Some(empty),
      omit_policy,
    )
    .unwrap()
  assert_eq(update.changes, [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Removed("profile", @src.ObjVal(Map([]))),
  ])
  assert_true(!@src.encode_event(update).contains("visiblenote"))
  let result = ledger.replay("PolicySwitch", "switch-3")
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_object_paths, [])
  assert_eq(result.unknown_paths, [])
  assert_eq(result.issues, [])
  assert_true(!result.has_conflicts())
}

///|
test "replay policy switch: default Redact removal clears state without issues" {
  let allow_policy = @src.Policy::new().with_rule("**", @src.Allow)
  let default_policy = @src.Policy::new()
  let before = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"visiblenote\"}}",
  ).unwrap()
  let empty = @src.parse_json("{}").unwrap()
  let ledger = @src.Ledger::new()
  ignore(
    ledger.append(
      rps_meta(@src.Create, "switch-4"),
      None,
      Some(before),
      allow_policy,
    ),
  )
  let update = ledger
    .append(
      rps_meta(@src.Update, "switch-4"),
      Some(before),
      Some(empty),
      default_policy,
    )
    .unwrap()
  assert_eq(update.changes, [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
    @src.Redacted("profile"),
  ])
  assert_true(!@src.encode_event(update).contains("visiblenote"))
  let result = ledger.replay("PolicySwitch", "switch-4")
  assert_eq(result.known_fields.length(), 0)
  assert_eq(result.known_object_paths, [])
  assert_eq(result.unknown_paths, ["profile"])
  assert_eq(result.issues, [])
  assert_true(!result.has_conflicts())
}

///|
test "replay policy switch: ordinary empty-object removal against scalar still conflicts" {
  let first = @src.with_computed_hash(
    @src.draft_event(
      rps_meta(@src.Create, "conflict-1"),
      1,
      @src.genesis_hash(),
      [@src.Added("x", @src.IntVal(1L))],
    ),
  )
  let second = @src.with_computed_hash(
    @src.draft_event(rps_meta(@src.Update, "conflict-1"), 2, first.hash, [
      @src.Removed("x", @src.ObjVal(Map([]))),
    ]),
  )
  let result = @src.replay_entity([first, second], "PolicySwitch", "conflict-1")
  assert_true(result.has_conflicts())
  assert_true(result.has_issues())
  assert_eq(result.known_value("x"), None)
  let mut saw_conflict = false
  for issue in result.issues {
    if issue.kind == @src.RemoveConflict && issue.path == "x" {
      saw_conflict = true
    }
  }
  assert_true(saw_conflict)
}

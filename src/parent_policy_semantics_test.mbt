///|
fn pp_object(entries : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for entry in entries {
    match entry {
      (key, value) => fields.set(key, value)
    }
  }
  @src.ObjVal(fields)
}

///|
fn pp_meta(action : @src.Action, entity_id : String) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2027-01-02T00:00:00Z",
    actor: "parent-policy-tester",
    action,
    entity_type: "ParentPolicy",
    entity_id,
    reason: Some("parent policy semantics"),
  }
}

///|
fn pp_contains_text(value : @src.Value, text : String) -> Bool {
  @src.encode_json(value).contains(text)
}

///|
fn pp_changes_contain(changes : Array[@src.FieldChange], text : String) -> Bool {
  for change in changes {
    match change {
      @src.Added(_, value) if pp_contains_text(value, text) => return true
      @src.Removed(_, value) if pp_contains_text(value, text) => return true
      @src.Changed(_, old, new_val) if pp_contains_text(old, text) ||
        pp_contains_text(new_val, text) => return true
      _ => ()
    }
  }
  false
}

///|
fn pp_assert_no_secret(
  events : Array[@src.AuditEvent],
  entity_id : String,
  secret : String,
) -> Unit raise {
  for event in events {
    assert_true(!@src.encode_event(event).contains(secret))
    assert_true(!@src.encode_event_payload(event).contains(secret))
  }
  assert_true(!@src.events_to_jsonl(events).contains(secret))
  let ledger_md = @src.render_ledger_report(events, @src.Markdown).unwrap()
  let ledger_json = @src.render_ledger_report(events, @src.Json).unwrap()
  let entity_md = @src.render_entity_report(
    events,
    "ParentPolicy",
    entity_id,
    @src.Markdown,
  ).unwrap()
  let entity_json = @src.render_entity_report(
    events,
    "ParentPolicy",
    entity_id,
    @src.Json,
  ).unwrap()
  assert_true(!ledger_md.contains(secret))
  assert_true(!ledger_json.contains(secret))
  assert_true(!entity_md.contains(secret))
  assert_true(!entity_json.contains(secret))
  let replay = @src.replay_entity(events, "ParentPolicy", entity_id)
  for _, value in replay.known_fields {
    assert_true(!pp_contains_text(value, secret))
  }
}

///|
test "parent policy: decision_for inherits Redact and Omit but not Allow" {
  let redact = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
  assert_eq(redact.decision_for("profile"), @src.Redact)
  assert_eq(redact.decision_for("profile.level"), @src.Redact)
  assert_eq(redact.decision_for("profile.contact.phone"), @src.Redact)
  assert_eq(redact.decision_for("profile2"), @src.Allow)
  let omit = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Omit)
  assert_eq(omit.decision_for("profile"), @src.Omit)
  assert_eq(omit.decision_for("profile.level"), @src.Omit)
  assert_eq(omit.decision_for("profile.contact.phone"), @src.Omit)
  assert_eq(omit.decision_for("profile2"), @src.Allow)
  let allow_parent = @src.Policy::new().with_rule("profile", @src.Allow)
  assert_eq(allow_parent.decision_for("profile"), @src.Allow)
  assert_eq(allow_parent.decision_for("profile.level"), @src.Redact)
  assert_eq(allow_parent.decision_for("profile.level.deep"), @src.Redact)
  assert_true(!@src.path_matches("profile", "profile.level"))
  let wildcard_ancestor = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.*", @src.Redact)
  assert_eq(
    wildcard_ancestor.decision_for("profile.contact.phone"),
    @src.Redact,
  )
  let later_child_allow = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
    .with_rule("profile.level", @src.Allow)
  assert_eq(later_child_allow.decision_for("profile.level"), @src.Allow)
  assert_eq(later_child_allow.decision_for("profile.level.deep"), @src.Redact)
  assert_eq(later_child_allow.decision_for("profile.note"), @src.Redact)
  let later_broad_allow = @src.Policy::new()
    .with_rule("profile", @src.Redact)
    .with_rule("**", @src.Allow)
  assert_eq(later_broad_allow.decision_for("profile.note"), @src.Allow)
  assert_eq(later_broad_allow.decision_for("profile.contact.phone"), @src.Allow)
}

///|
test "parent policy: parent Omit hides added whole object on create update delete" {
  let secret = "PARENT-SECRET-NOTE"
  let policy = @src.Policy::new()
    .with_rule("id", @src.Allow)
    .with_rule("profile", @src.Omit)
  let before = @src.parse_json("{\"id\":1}").unwrap()
  let after = @src.parse_json(
    "{\"id\":1,\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let profile_only = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let create_profile = @src.apply_policy(
    @src.raw_changes_for(@src.Create, None, Some(profile_only)),
    policy,
  )
  assert_eq(create_profile, [])
  let delete_profile = @src.apply_policy(
    @src.raw_changes_for(@src.Delete, Some(profile_only), None),
    policy,
  )
  assert_eq(delete_profile, [])
  let both = @src.parse_json(
    "{\"id\":1,\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  assert_eq(
    @src.apply_policy(
      @src.raw_changes_for(@src.Create, None, Some(both)),
      policy,
    ),
    [@src.Added("id", @src.IntVal(1L))],
  )
  assert_eq(
    @src.apply_policy(
      @src.raw_changes_for(@src.Delete, Some(both), None),
      policy,
    ),
    [@src.Removed("id", @src.IntVal(1L))],
  )
  let ledger = @src.Ledger::new()
  let created = ledger
    .append(pp_meta(@src.Create, "omit-1"), None, Some(before), policy)
    .unwrap()
  assert_eq(created.seq, 1)
  assert_eq(
    ledger.append(
      pp_meta(@src.Update, "omit-1"),
      Some(before),
      Some(after),
      policy,
    ),
    None,
  )
  assert_eq(ledger.record_count(), 1)
  let after_id_change = @src.parse_json(
    "{\"id\":2,\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let update = ledger
    .append(
      pp_meta(@src.Update, "omit-1"),
      Some(before),
      Some(after_id_change),
      policy,
    )
    .unwrap()
  assert_eq(update.seq, 2)
  assert_eq(update.changes, [
    @src.Changed("id", @src.IntVal(1L), @src.IntVal(2L)),
  ])
  assert_true(!@src.encode_event(update).contains("profile"))
  assert_true(!@src.encode_event(update).contains(secret))
  let events = ledger.events()
  pp_assert_no_secret(events, "omit-1", secret)
  assert_eq(@src.verify(events), Ok({ records: 2, head_hash: update.hash, }))
}

///|
test "parent policy: parent Redact blocks descendant allows and secret stays out" {
  let secret = "PARENT-SECRET-NOTE"
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
  let profile_only = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let create_changes = @src.apply_policy(
    @src.raw_changes_for(@src.Create, None, Some(profile_only)),
    policy,
  )
  assert_eq(create_changes, [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
  ])
  let delete_changes = @src.apply_policy(
    @src.raw_changes_for(@src.Delete, Some(profile_only), None),
    policy,
  )
  assert_eq(delete_changes, [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
    @src.Redacted("profile"),
  ])
  let before = @src.parse_json("{\"id\":1}").unwrap()
  let after = @src.parse_json(
    "{\"id\":1,\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let ledger = @src.Ledger::new()
  let create_policy = @src.Policy::new().with_rule("id", @src.Allow)
  let created = ledger
    .append(pp_meta(@src.Create, "redact-1"), None, Some(before), create_policy)
    .unwrap()
  assert_eq(created.seq, 1)
  let update = ledger
    .append(pp_meta(@src.Update, "redact-1"), Some(before), Some(after), policy)
    .unwrap()
  assert_eq(update.seq, 2)
  assert_eq(update.changes, [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
  ])
  let events = ledger.events()
  pp_assert_no_secret(events, "redact-1", secret)
  let replay = ledger.replay("ParentPolicy", "redact-1")
  assert_eq(replay.known_value("id"), Some(@src.IntVal(1L)))
  assert_eq(replay.known_value("profile.level"), None)
  assert_eq(replay.known_value("profile.note"), None)
  assert_eq(replay.unknown_paths, ["profile.level", "profile.note"])
  assert_eq(replay.issues, [])
  assert_eq(@src.verify(events), Ok({ records: 2, head_hash: update.hash, }))
}

///|
test "parent policy: deep nested parent restrictions inherit consistently" {
  let secret = "DEEP-PARENT-SECRET"
  let nested = @src.parse_json(
    "{\"id\":1,\"profile\":{\"contact\":{\"phone\":\"DEEP-PARENT-SECRET\",\"public\":\"ok\"},\"level\":1}}",
  ).unwrap()
  let omit_policy = @src.Policy::new()
    .with_rule("id", @src.Allow)
    .with_rule("profile", @src.Omit)
  let create_omit = @src.apply_policy(
    @src.raw_changes_for(@src.Create, None, Some(nested)),
    omit_policy,
  )
  assert_eq(create_omit, [@src.Added("id", @src.IntVal(1L))])
  let redact_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
  let create_redact = @src.apply_policy(
    @src.raw_changes_for(@src.Create, None, Some(nested)),
    redact_policy,
  )
  assert_eq(create_redact, [
    @src.Added("id", @src.IntVal(1L)),
    @src.Redacted("profile.contact.phone"),
    @src.Redacted("profile.contact.public"),
    @src.Redacted("profile.level"),
  ])
  assert_true(!pp_changes_contain(create_redact, secret))
  let child_allow_policy = @src.Policy::new()
    .with_rule("id", @src.Allow)
    .with_rule("profile", @src.Omit)
    .with_rule("profile.contact.phone", @src.Allow)
  let create_child_allow = @src.apply_policy(
    @src.raw_changes_for(@src.Create, None, Some(nested)),
    child_allow_policy,
  )
  assert_eq(create_child_allow, [
    @src.Added("id", @src.IntVal(1L)),
    @src.Added("profile.contact.phone", @src.StrVal(secret)),
  ])
  let delete_child_allow = @src.apply_policy(
    @src.raw_changes_for(@src.Delete, Some(nested), None),
    child_allow_policy,
  )
  assert_eq(delete_child_allow, [
    @src.Removed("id", @src.IntVal(1L)),
    @src.Removed("profile.contact.phone", @src.StrVal(secret)),
  ])
}

///|
test "parent policy: ordered overrides handle broad and narrow allow rules" {
  let secret = "PARENT-SECRET-NOTE"
  let value = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let raw = @src.raw_changes_for(@src.Create, None, Some(value))
  let allow_then_redact = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
  assert_eq(@src.apply_policy(raw, allow_then_redact), [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
  ])
  let redact_then_level_allow = @src.Policy::new()
    .with_rule("profile", @src.Redact)
    .with_rule("profile.level", @src.Allow)
  assert_eq(@src.apply_policy(raw, redact_then_level_allow), [
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
  ])
  let omit_then_level_allow = @src.Policy::new()
    .with_rule("profile", @src.Omit)
    .with_rule("profile.level", @src.Allow)
  assert_eq(@src.apply_policy(raw, omit_then_level_allow), [
    @src.Added("profile.level", @src.IntVal(1L)),
  ])
  let allow_then_omit = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Omit)
  assert_eq(@src.apply_policy(raw, allow_then_omit), [])
  let omit_then_broad_allow = @src.Policy::new()
    .with_rule("profile", @src.Omit)
    .with_rule("**", @src.Allow)
  assert_eq(@src.apply_policy(raw, omit_then_broad_allow), [
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Added("profile.note", @src.StrVal(secret)),
  ])
  let redact_then_broad_allow = @src.Policy::new()
    .with_rule("profile", @src.Redact)
    .with_rule("**", @src.Allow)
  assert_eq(@src.apply_policy(raw, redact_then_broad_allow), [
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Added("profile.note", @src.StrVal(secret)),
  ])
  let delete_raw = @src.raw_changes_for(@src.Delete, Some(value), None)
  assert_eq(@src.apply_policy(delete_raw, redact_then_level_allow), [
    @src.Removed("profile.level", @src.IntVal(1L)),
    @src.Redacted("profile.note"),
    @src.Redacted("profile"),
  ])
  assert_eq(@src.apply_policy(delete_raw, omit_then_level_allow), [
    @src.Removed("profile.level", @src.IntVal(1L)),
  ])
}

///|
test "parent policy: allow on parent does not allow descendants while profile double-star does" {
  let secret = "PARENT-SECRET-NOTE"
  let value = @src.parse_json(
    "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
  ).unwrap()
  let raw = @src.raw_changes_for(@src.Create, None, Some(value))
  let allow_parent = @src.Policy::new().with_rule("profile", @src.Allow)
  assert_eq(allow_parent.decision_for("profile"), @src.Allow)
  assert_eq(allow_parent.decision_for("profile.note"), @src.Redact)
  let parent_applied = @src.apply_policy(raw, allow_parent)
  assert_eq(parent_applied, [
    @src.Redacted("profile.level"),
    @src.Redacted("profile.note"),
  ])
  assert_true(!pp_changes_contain(parent_applied, secret))
  let allow_subtree = @src.Policy::new().with_rule("profile.**", @src.Allow)
  assert_eq(allow_subtree.decision_for("profile"), @src.Allow)
  assert_eq(allow_subtree.decision_for("profile.note"), @src.Allow)
  let subtree_applied = @src.apply_policy(raw, allow_subtree)
  assert_eq(subtree_applied, [
    @src.Added("profile.level", @src.IntVal(1L)),
    @src.Added("profile.note", @src.StrVal(secret)),
  ])
  let allow_parent_and_note = @src.Policy::new()
    .with_rule("profile", @src.Allow)
    .with_rule("profile.note", @src.Allow)
  let mixed_applied = @src.apply_policy(raw, allow_parent_and_note)
  assert_eq(mixed_applied, [
    @src.Redacted("profile.level"),
    @src.Added("profile.note", @src.StrVal(secret)),
  ])
  assert_eq(allow_parent_and_note.decision_for("profile.level"), @src.Redact)
}

///|
test "parent policy: empty object array null scalar and mixed transitions stay restricted" {
  let secret = "PARENT-SECRET-NOTE"
  let pairs = [
    (
      "{\"profile\":null}", "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
    ),
    ("{\"profile\":1}", "{\"profile\":[1,2]}"),
    (
      "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}", "{\"profile\":null}",
    ),
    (
      "{\"profile\":{}}", "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
    ),
    (
      "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}", "{\"profile\":{}}",
    ),
    (
      "{\"profile\":[1,2]}", "{\"profile\":{\"level\":1,\"note\":\"PARENT-SECRET-NOTE\"}}",
    ),
    ("{\"profile\":[]}", "{\"profile\":{\"level\":1}}"),
    ("{\"profile\":{\"level\":1}}", "{\"profile\":[]}"),
  ]
  let omit_policy = @src.Policy::new().with_rule("profile", @src.Omit)
  let redact_policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
  for pair in pairs {
    let before = @src.parse_json(pair.0).unwrap()
    let after = @src.parse_json(pair.1).unwrap()
    let raw = @src.raw_changes_for(@src.Update, Some(before), Some(after))
    assert_eq(@src.apply_policy(raw, omit_policy), [])
    let redacted = @src.apply_policy(raw, redact_policy)
    assert_true(!redacted.is_empty())
    for change in redacted {
      assert_eq(change.kind(), "redacted")
    }
    assert_true(!pp_changes_contain(redacted, secret))
  }
  let shapes : Array[@src.Value] = [
    @src.Null,
    @src.IntVal(7L),
    @src.ArrVal([@src.StrVal(secret)]),
    @src.ObjVal(Map([])),
    @src.ObjVal({ "level": @src.IntVal(1L), "note": @src.StrVal(secret) }),
  ]
  for shape in shapes {
    let value = pp_object([("profile", shape)])
    assert_eq(
      @src.apply_policy(
        @src.raw_changes_for(@src.Create, None, Some(value)),
        omit_policy,
      ),
      [],
    )
    assert_eq(
      @src.apply_policy(
        @src.raw_changes_for(@src.Delete, Some(value), None),
        omit_policy,
      ),
      [],
    )
    let create_redacted = @src.apply_policy(
      @src.raw_changes_for(@src.Create, None, Some(value)),
      redact_policy,
    )
    assert_true(!create_redacted.is_empty())
    for change in create_redacted {
      assert_eq(change.kind(), "redacted")
    }
    assert_true(!pp_changes_contain(create_redacted, secret))
    let delete_redacted = @src.apply_policy(
      @src.raw_changes_for(@src.Delete, Some(value), None),
      redact_policy,
    )
    assert_true(!delete_redacted.is_empty())
    for change in delete_redacted {
      assert_eq(change.kind(), "redacted")
    }
    assert_true(!pp_changes_contain(delete_redacted, secret))
  }
}

///|
test "parent policy: omit with child allow survives update and removes omitted siblings" {
  let allowed = "ALLOWED-VALUE"
  let omitted = "OMITTED-SIBLING-SECRET"
  let before = @src.parse_json(
    "{\"profile\":{\"contact\":{\"phone\":\"OLD-VALUE\",\"public\":\"OMITTED-SIBLING-SECRET\"},\"level\":1,\"note\":\"OMITTED-SIBLING-SECRET\"}}",
  ).unwrap()
  let after = @src.parse_json(
    "{\"profile\":{\"contact\":{\"phone\":\"ALLOWED-VALUE\",\"public\":\"OMITTED-SIBLING-SECRET\"},\"level\":2,\"note\":\"OMITTED-SIBLING-SECRET\"}}",
  ).unwrap()
  let policy = @src.Policy::new()
    .with_rule("profile", @src.Omit)
    .with_rule("profile.contact.phone", @src.Allow)
  let raw = @src.raw_changes_for(@src.Update, Some(before), Some(after))
  let applied = @src.apply_policy(raw, policy)
  assert_eq(applied, [
    @src.Changed(
      "profile.contact.phone",
      @src.StrVal("OLD-VALUE"),
      @src.StrVal(allowed),
    ),
  ])
  assert_true(!pp_changes_contain(applied, omitted))
  let ledger = @src.Ledger::new()
  let created = ledger
    .append(pp_meta(@src.Create, "omit-child"), None, Some(before), policy)
    .unwrap()
  assert_eq(created.changes, [
    @src.Added("profile.contact.phone", @src.StrVal("OLD-VALUE")),
  ])
  let updated = ledger
    .append(
      pp_meta(@src.Update, "omit-child"),
      Some(before),
      Some(after),
      policy,
    )
    .unwrap()
  assert_eq(updated.changes, applied)
  let events = ledger.events()
  pp_assert_no_secret(events, "omit-child", omitted)
  assert_eq(@src.verify(events), Ok({ records: 2, head_hash: updated.hash, }))
}

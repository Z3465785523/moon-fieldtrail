///|
fn ap_sorted_keys(fields : Map[String, @src.Value]) -> Array[String] {
  let keys : Array[String] = []
  for key, _ in fields {
    keys.push(key)
  }
  keys.sort_by(fn(a, b) { a.lexical_compare(b) })
  keys
}

///|
fn ap_escape(segment : String) -> String {
  if segment.is_empty() {
    return "\\0"
  }
  let mut out = ""
  for c in segment {
    if c == '.' || c == '\\' {
      out = out + "\\"
    }
    out = out + c.to_string()
  }
  out
}

///|
fn ap_append(prefix : String, segment : String) -> String {
  let escaped = ap_escape(segment)
  if prefix.is_empty() {
    escaped
  } else {
    prefix + "." + escaped
  }
}

///|
fn ap_is_nonempty_object(value : @src.Value) -> Bool {
  match value {
    @src.ObjVal(fields) => !fields.is_empty()
    _ => false
  }
}

///|
/// Independent oracle helper: return every strict encoded ancestor path of
/// `path` without using the production path parser. Escaped dots/backslashes
/// stay inside one segment; unescaped dots separate segments.
fn ap_ancestors(path : String) -> Array[String] {
  let out : Array[String] = []
  let chars : Array[Char] = path.iter().collect()
  let mut current = ""
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '\\' {
      current = current + c.to_string()
      if i + 1 < chars.length() {
        current = current + chars[i + 1].to_string()
        i += 2
      } else {
        i += 1
      }
    } else if c == '.' {
      out.push(current)
      current = current + "."
      i += 1
    } else {
      current = current + c.to_string()
      i += 1
    }
  }
  out
}

///|
/// Independent Policy decision oracle for the inherited-restriction contract:
/// direct matches apply for every rule; Redact/Omit additionally apply when
/// the pattern matches any strict ancestor of `path`; Allow never inherits;
/// later applicable rules override earlier ones.
fn ap_decision(policy : @src.Policy, path : String) -> @src.PolicyRule {
  let ancestors = ap_ancestors(path)
  let mut decision = @src.Redact
  for entry in policy.rules {
    let pattern = entry.0
    let rule = entry.1
    let direct = @src.path_matches(pattern, path)
    let mut inherited = false
    if !direct && rule != @src.Allow {
      for ancestor in ancestors {
        if @src.path_matches(pattern, ancestor) {
          inherited = true
        }
      }
    }
    if direct || inherited {
      decision = rule
    }
  }
  decision
}

///|
fn ap_oracle_added(
  path : String,
  value : @src.Value,
  out : Array[@src.FieldChange],
) -> Unit {
  match value {
    @src.ObjVal(fields) if !fields.is_empty() =>
      for key in ap_sorted_keys(fields) {
        match fields.get(key) {
          Some(child) => ap_oracle_added(ap_append(path, key), child, out)
          None => ()
        }
      }
    _ => {
      let path = if path.is_empty() { "$" } else { path }
      out.push(@src.Added(path, value))
    }
  }
}

///|
fn ap_oracle_removed_children(
  path : String,
  value : @src.Value,
  out : Array[@src.FieldChange],
) -> Unit {
  match value {
    @src.ObjVal(fields) =>
      for key in ap_sorted_keys(fields) {
        match fields.get(key) {
          Some(child) => ap_oracle_removed(ap_append(path, key), child, out)
          None => ()
        }
      }
    _ => ()
  }
}

///|
fn ap_oracle_removed(
  path : String,
  value : @src.Value,
  out : Array[@src.FieldChange],
) -> Unit {
  match value {
    @src.ObjVal(fields) if !fields.is_empty() => {
      ap_oracle_removed_children(path, value, out)
      if !path.is_empty() {
        out.push(@src.Removed(path, @src.ObjVal(Map([]))))
      }
    }
    _ => {
      let path = if path.is_empty() { "$" } else { path }
      out.push(@src.Removed(path, value))
    }
  }
}

///|
fn ap_oracle_diff_into(
  before : @src.Value,
  after : @src.Value,
  prefix : String,
  out : Array[@src.FieldChange],
) -> Unit {
  if before == after {
    return
  }
  match (before, after) {
    (@src.ObjVal(left), @src.ObjVal(right)) => {
      let keys : Array[String] = []
      for key, _ in left {
        keys.push(key)
      }
      for key, _ in right {
        if !left.contains(key) {
          keys.push(key)
        }
      }
      keys.sort_by(fn(a, b) { a.lexical_compare(b) })
      for key in keys {
        let path = ap_append(prefix, key)
        match (left.get(key), right.get(key)) {
          (Some(old), Some(new_val)) =>
            ap_oracle_diff_into(old, new_val, path, out)
          (Some(old), None) => out.push(@src.Removed(path, old))
          (None, Some(new_val)) => out.push(@src.Added(path, new_val))
          (None, None) => ()
        }
      }
    }
    _ => {
      let path = if prefix.is_empty() { "$" } else { prefix }
      out.push(@src.Changed(path, before, after))
    }
  }
}

///|
fn ap_oracle_raw(
  action : @src.Action,
  before : @src.Value?,
  after : @src.Value?,
) -> Array[@src.FieldChange] {
  let out : Array[@src.FieldChange] = []
  match (action, before, after) {
    (@src.Create, None, Some(value)) => ap_oracle_added("", value, out)
    (@src.Update, Some(old), Some(new_val)) =>
      ap_oracle_diff_into(old, new_val, "", out)
    (@src.Delete, Some(value), None) => ap_oracle_removed("", value, out)
    _ => ()
  }
  out
}

///|
fn ap_oracle_apply_added(
  path : String,
  value : @src.Value,
  policy : @src.Policy,
  out : Array[@src.FieldChange],
) -> Unit {
  if ap_is_nonempty_object(value) {
    match value {
      @src.ObjVal(fields) =>
        for key in ap_sorted_keys(fields) {
          match fields.get(key) {
            Some(child) =>
              ap_oracle_apply_added(ap_append(path, key), child, policy, out)
            None => ()
          }
        }
      _ => ()
    }
  } else {
    match ap_decision(policy, path) {
      @src.Omit => ()
      @src.Redact => out.push(@src.Redacted(path))
      @src.Allow => out.push(@src.Added(path, value))
    }
  }
}

///|
fn ap_oracle_apply_removed_children(
  path : String,
  value : @src.Value,
  policy : @src.Policy,
  out : Array[@src.FieldChange],
) -> Unit {
  match value {
    @src.ObjVal(fields) =>
      for key in ap_sorted_keys(fields) {
        match fields.get(key) {
          Some(child) =>
            ap_oracle_apply_removed(ap_append(path, key), child, policy, out)
          None => ()
        }
      }
    _ => ()
  }
}

///|
fn ap_oracle_apply_removed(
  path : String,
  value : @src.Value,
  policy : @src.Policy,
  out : Array[@src.FieldChange],
) -> Unit {
  if ap_is_nonempty_object(value) {
    ap_oracle_apply_removed_children(path, value, policy, out)
    match ap_decision(policy, path) {
      @src.Omit => ()
      @src.Redact => out.push(@src.Redacted(path))
      @src.Allow => out.push(@src.Removed(path, @src.ObjVal(Map([]))))
    }
  } else {
    match ap_decision(policy, path) {
      @src.Omit => ()
      @src.Redact => out.push(@src.Redacted(path))
      @src.Allow => out.push(@src.Removed(path, value))
    }
  }
}

///|
fn ap_oracle_apply_changed(
  path : String,
  old : @src.Value,
  new_val : @src.Value,
  policy : @src.Policy,
  out : Array[@src.FieldChange],
) -> Unit {
  if old == new_val {
    return
  }
  match (old, new_val) {
    (@src.ObjVal(left), @src.ObjVal(right)) => {
      let keys : Array[String] = []
      for key, _ in left {
        keys.push(key)
      }
      for key, _ in right {
        if !left.contains(key) {
          keys.push(key)
        }
      }
      keys.sort_by(fn(a, b) { a.lexical_compare(b) })
      for key in keys {
        let child_path = ap_append(path, key)
        match (left.get(key), right.get(key)) {
          (Some(old_child), Some(new_child)) =>
            ap_oracle_apply_changed(
              child_path, old_child, new_child, policy, out,
            )
          (Some(old_child), None) =>
            ap_oracle_apply_removed(child_path, old_child, policy, out)
          (None, Some(new_child)) =>
            ap_oracle_apply_added(child_path, new_child, policy, out)
          (None, None) => ()
        }
      }
    }
    _ =>
      if ap_is_nonempty_object(old) {
        ap_oracle_apply_removed_children(path, old, policy, out)
        match ap_decision(policy, path) {
          @src.Omit => ()
          @src.Redact => out.push(@src.Redacted(path))
          @src.Allow =>
            out.push(@src.Changed(path, @src.ObjVal(Map([])), new_val))
        }
      } else if ap_is_nonempty_object(new_val) {
        match ap_decision(policy, path) {
          @src.Omit => ()
          @src.Redact => out.push(@src.Redacted(path))
          @src.Allow => out.push(@src.Removed(path, old))
        }
        ap_oracle_apply_added(path, new_val, policy, out)
      } else {
        match ap_decision(policy, path) {
          @src.Omit => ()
          @src.Redact => out.push(@src.Redacted(path))
          @src.Allow => out.push(@src.Changed(path, old, new_val))
        }
      }
  }
}

///|
fn ap_oracle_apply(
  changes : Array[@src.FieldChange],
  policy : @src.Policy,
) -> Array[@src.FieldChange] {
  let out : Array[@src.FieldChange] = []
  for change in changes {
    match change {
      @src.Added(path, value) => ap_oracle_apply_added(path, value, policy, out)
      @src.Removed(path, value) =>
        ap_oracle_apply_removed(path, value, policy, out)
      @src.Changed(path, old, new_val) =>
        ap_oracle_apply_changed(path, old, new_val, policy, out)
      @src.Redacted(path) =>
        match ap_decision(policy, path) {
          @src.Omit => ()
          @src.Redact | @src.Allow => out.push(@src.Redacted(path))
        }
    }
  }
  out
}

///|
fn ap_has_nonempty_object(changes : Array[@src.FieldChange]) -> Bool {
  for change in changes {
    match change {
      @src.Added(_, value) if ap_is_nonempty_object(value) => return true
      @src.Removed(_, value) if ap_is_nonempty_object(value) => return true
      @src.Changed(_, old, new_val) if ap_is_nonempty_object(old) ||
        ap_is_nonempty_object(new_val) => return true
      _ => ()
    }
  }
  false
}

///|
fn ap_change_contains(change : @src.FieldChange, text : String) -> Bool {
  match change {
    @src.Added(_, value) => @src.encode_json(value).contains(text)
    @src.Removed(_, value) => @src.encode_json(value).contains(text)
    @src.Changed(_, old, new_val) =>
      @src.encode_json(old).contains(text) ||
      @src.encode_json(new_val).contains(text)
    @src.Redacted(_) => false
  }
}

///|
fn ap_gen_value(seed : Int32, depth : Int32) -> @src.Value {
  if depth <= 0 {
    match seed % 7 {
      0 => @src.Null
      1 => @src.BoolVal(seed % 2 == 0)
      2 => @src.IntVal(seed.to_int64() - 500L)
      3 => @src.StrVal("value-" + seed.to_string())
      4 => @src.StrVal("secret-" + seed.to_string())
      5 => @src.StrVal("dot.key\\slash-" + seed.to_string())
      _ => @src.StrVal("")
    }
  } else {
    let next = depth - 1
    match seed % 6 {
      0 => @src.ObjVal(Map([]))
      1 =>
        @src.ArrVal([
          ap_gen_value(seed + 11, next),
          ap_gen_value(seed + 23, next),
        ])
      2 =>
        audit_object([
          ("", ap_gen_value(seed + 1, next)),
          ("a.b", ap_gen_value(seed + 2, next)),
          (
            "profile",
            audit_object([
              ("level", @src.IntVal((seed % 5).to_int64())),
              ("note", @src.StrVal("SECRET-GEN-" + seed.to_string())),
              (
                "contact",
                audit_object([
                  ("phone", @src.StrVal("phone-" + seed.to_string())),
                  ("public", @src.StrVal("public-" + seed.to_string())),
                ]),
              ),
            ]),
          ),
          ("secret", @src.StrVal("SECRET-GEN-" + seed.to_string())),
          ("public", ap_gen_value(seed + 4, next)),
        ])
      3 =>
        audit_object([
          (
            "profile",
            audit_object([
              ("level", @src.IntVal((seed % 7).to_int64())),
              ("note", @src.StrVal("PROFILE-SECRET-GEN-" + seed.to_string())),
              (
                "contact",
                audit_object([
                  ("phone", @src.StrVal("phone-" + seed.to_string())),
                  ("public", @src.StrVal("public-" + seed.to_string())),
                ]),
              ),
            ]),
          ),
          ("secret", @src.StrVal("SECRET-GEN-" + seed.to_string())),
          (
            "",
            audit_object([
              ("keep", ap_gen_value(seed + 7, next)),
              ("secret", @src.StrVal("EMPTY-SECRET-GEN-" + seed.to_string())),
            ]),
          ),
        ])
      4 =>
        audit_object([
          (
            "nested",
            audit_object([
              ("public", ap_gen_value(seed + 9, next)),
              ("secret", @src.StrVal("SECRET-GEN-" + seed.to_string())),
            ]),
          ),
          ("empty", @src.ObjVal(Map([]))),
          ("flags", @src.ArrVal([@src.BoolVal(true), @src.Null])),
        ])
      _ =>
        audit_object([
          ("\\.", ap_gen_value(seed + 13, next)),
          ("**", ap_gen_value(seed + 17, next)),
          ("$", ap_gen_value(seed + 19, next)),
          ("中文", ap_gen_value(seed + 29, next)),
        ])
    }
  }
}

///|
fn ap_policies() -> Array[@src.Policy] {
  [
    @src.Policy::new(),
    @src.Policy::new().with_rule("**", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("secret", @src.Redact),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("secret", @src.Omit),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("\\0.secret", @src.Redact)
    .with_rule("\\0", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Redact)
    .with_rule("public", @src.Allow)
    .with_rule("profile.*", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.**", @src.Redact)
    .with_rule("profile.public", @src.Allow),
    @src.Policy::new().with_rule("*", @src.Allow).with_rule("**", @src.Redact),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("**.secret", @src.Omit)
    .with_rule("secret", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("*.secret", @src.Redact)
    .with_rule("secret", @src.Allow),
    @src.Policy::new()
    .with_rule("a\\.b", @src.Allow)
    .with_rule("\\0.keep", @src.Allow)
    .with_rule("**", @src.Redact),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("nested.**", @src.Redact)
    .with_rule("nested.public", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Omit),
    @src.Policy::new()
    .with_rule("profile", @src.Redact)
    .with_rule("profile.level", @src.Allow),
    @src.Policy::new()
    .with_rule("profile", @src.Omit)
    .with_rule("profile.level", @src.Allow),
    @src.Policy::new().with_rule("profile", @src.Allow),
    @src.Policy::new()
    .with_rule("profile", @src.Redact)
    .with_rule("**", @src.Allow),
    @src.Policy::new()
    .with_rule("profile", @src.Omit)
    .with_rule("**", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.*", @src.Redact),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.*", @src.Redact)
    .with_rule("profile.contact.phone", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.**", @src.Omit)
    .with_rule("profile.level", @src.Allow),
    @src.Policy::new().with_rule("profile.**", @src.Allow),
    @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.contact.phone", @src.Allow)
    .with_rule("profile", @src.Redact),
  ]
}

///|
fn ap_prefix(
  events : Array[@src.AuditEvent],
  count : Int32,
) -> Array[@src.AuditEvent] {
  let out : Array[@src.AuditEvent] = []
  for index in 0..<count {
    out.push(events[index])
  }
  out
}

///|
fn ap_chain_value(entity : Int32, stage : Int32, secret : String) -> @src.Value {
  audit_object([
    ("public", @src.StrVal("stage-" + stage.to_string())),
    ("level", @src.IntVal((entity + stage).to_int64())),
    ("secret", @src.StrVal(secret)),
    (
      "profile",
      audit_object([
        ("public", @src.StrVal("p-" + stage.to_string())),
        ("secret", @src.StrVal(secret + "-p")),
      ]),
    ),
    (
      "",
      audit_object([
        ("keep", @src.IntVal((stage * 2).to_int64())),
        ("hide", @src.StrVal(secret + "-empty")),
      ]),
    ),
  ])
}

///|
test "audit property: oracle tracks inherited Redact/Omit and non-inherited Allow" {
  let allow_then_parent_redact = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Redact)
  assert_eq(ap_decision(allow_then_parent_redact, "profile.note"), @src.Redact)
  assert_eq(
    ap_decision(allow_then_parent_redact, "profile.contact.phone"),
    @src.Redact,
  )
  assert_eq(ap_decision(allow_then_parent_redact, "public"), @src.Allow)
  let allow_then_parent_omit = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile", @src.Omit)
  assert_eq(ap_decision(allow_then_parent_omit, "profile.note.deep"), @src.Omit)
  assert_eq(ap_decision(allow_then_parent_omit, "profile2"), @src.Allow)
  let allow_then_child_redact = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.note", @src.Redact)
  assert_eq(ap_decision(allow_then_child_redact, "profile.level"), @src.Allow)
  assert_eq(
    ap_decision(allow_then_child_redact, "profile.note.deep"),
    @src.Redact,
  )
  let allow_parent_only = @src.Policy::new().with_rule("profile", @src.Allow)
  assert_eq(ap_decision(allow_parent_only, "profile"), @src.Allow)
  assert_eq(ap_decision(allow_parent_only, "profile.note"), @src.Redact)
  assert_eq(ap_decision(allow_parent_only, "profile.note.deep"), @src.Redact)
  let wildcard_parent_redact = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.*", @src.Redact)
  assert_eq(
    ap_decision(wildcard_parent_redact, "profile.contact.phone"),
    @src.Redact,
  )
  assert_eq(ap_decision(wildcard_parent_redact, "profile2.public"), @src.Allow)
  let omit_parent_child_allow = @src.Policy::new()
    .with_rule("profile", @src.Omit)
    .with_rule("profile.level", @src.Allow)
  assert_eq(ap_decision(omit_parent_child_allow, "profile.level"), @src.Allow)
  assert_eq(
    ap_decision(omit_parent_child_allow, "profile.level.deep"),
    @src.Omit,
  )
  assert_eq(ap_decision(omit_parent_child_allow, "profile.note"), @src.Omit)
  let redact_parent_then_broad_allow = @src.Policy::new()
    .with_rule("profile", @src.Redact)
    .with_rule("**", @src.Allow)
  assert_eq(
    ap_decision(redact_parent_then_broad_allow, "profile.note"),
    @src.Allow,
  )
  let child_allow_then_parent_redact = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("profile.contact.phone", @src.Allow)
    .with_rule("profile", @src.Redact)
  assert_eq(
    ap_decision(child_allow_then_parent_redact, "profile.contact.phone"),
    @src.Redact,
  )
}

///|
test "audit property: randomized raw changes and policy match independent oracle" {
  let policies = ap_policies()
  let actions : Array[@src.Action] = [@src.Create, @src.Update, @src.Delete]
  for seed in 0..<140 {
    let before = ap_gen_value(seed, 3)
    let after = ap_gen_value(seed + 431, 3)
    for action_index, action in actions {
      let input_before : @src.Value? = if action == @src.Create {
        None
      } else {
        Some(before)
      }
      let input_after : @src.Value? = if action == @src.Delete {
        None
      } else {
        Some(after)
      }
      let raw = @src.raw_changes_for(action, input_before, input_after)
      let oracle_raw = ap_oracle_raw(action, input_before, input_after)
      assert_eq(raw, oracle_raw)
      let policy = policies[(seed + action_index) % policies.length()]
      let applied = @src.apply_policy(raw, policy)
      let oracle_applied = ap_oracle_apply(raw, policy)
      assert_eq(applied, oracle_applied)
      assert_true(!ap_has_nonempty_object(applied))
      let ledger = @src.Ledger::new()
      let event = ledger.append(
        audit_meta(action, "property-" + seed.to_string()),
        input_before,
        input_after,
        policy,
      )
      match event {
        Some(ev) => {
          assert_eq(ev.changes, applied)
          assert_eq(@src.verify([ev]), Ok({ records: 1, head_hash: ev.hash, }))
          let line = @src.encode_event(ev)
          assert_eq(@src.parse_event_json(line).unwrap(), ev)
          assert_eq(@src.decode_events_jsonl(line + "\n").unwrap(), [ev])
        }
        None => {
          assert_true(applied.is_empty())
          assert_eq(ledger.record_count(), 0)
        }
      }
    }
  }
}

///|
test "audit property: deterministic generated values round-trip through JSON" {
  for seed in 0..<100 {
    let value = ap_gen_value(seed, 4)
    let encoded = @src.encode_json(value)
    let parsed = @src.parse_json(encoded)
    assert_eq(parsed, Ok(value))
    assert_eq(@src.encode_json(parsed.unwrap()), encoded)
  }
}

///|
test "audit property: randomized redaction never emits secrets outside allowed paths" {
  let policies = ap_policies()
  let sentinel = "AUDIT-LEAK-SENTINEL-77c1"
  let actions : Array[@src.Action] = [@src.Update, @src.Create, @src.Delete]
  for seed in 0..<60 {
    let before = audit_object([
      ("public", @src.StrVal("before-" + seed.to_string())),
      ("secret", @src.StrVal(sentinel + "-b1")),
      (
        "profile",
        audit_object([
          ("public", @src.StrVal("bp")),
          ("secret", @src.StrVal(sentinel + "-b2")),
        ]),
      ),
      (
        "",
        audit_object([
          ("keep", @src.IntVal(1L)),
          ("secret", @src.StrVal(sentinel + "-b3")),
        ]),
      ),
    ])
    let after = audit_object([
      ("public", @src.StrVal("after-" + seed.to_string())),
      ("secret", @src.StrVal(sentinel + "-a1")),
      (
        "profile",
        audit_object([
          ("public", @src.StrVal("ap")),
          ("secret", @src.StrVal(sentinel + "-a2")),
        ]),
      ),
      (
        "",
        audit_object([
          ("keep", @src.IntVal(2L)),
          ("secret", @src.StrVal(sentinel + "-a3")),
        ]),
      ),
    ])
    let policy = policies[seed % policies.length()]
    for action_index, action in actions {
      let input_before : @src.Value? = if action == @src.Create {
        None
      } else {
        Some(before)
      }
      let input_after : @src.Value? = if action == @src.Delete {
        None
      } else {
        Some(after)
      }
      let raw = @src.raw_changes_for(action, input_before, input_after)
      let applied = @src.apply_policy(raw, policy)
      let oracle_applied = ap_oracle_apply(raw, policy)
      assert_eq(applied, oracle_applied)
      let mut any_allowed_secret = false
      for change in applied {
        if ap_change_contains(change, sentinel) {
          assert_eq(policy.decision_for(change.path()), @src.Allow)
          any_allowed_secret = true
        }
      }
      let ledger = @src.Ledger::new()
      let entity_id = "leak-" +
        seed.to_string() +
        "-" +
        action_index.to_string()
      let event = ledger.append(
        audit_meta(action, entity_id),
        input_before,
        input_after,
        policy,
      )
      match event {
        Some(ev) => {
          let event_text = @src.encode_event(ev)
          let jsonl = @src.events_to_jsonl(ledger.events())
          assert_eq(event_text.contains(sentinel), any_allowed_secret)
          assert_eq(jsonl.contains(sentinel), any_allowed_secret)
          if !any_allowed_secret {
            let entity_report = @src.render_entity_report(
              ledger.events(),
              "Audit",
              entity_id,
              @src.Json,
            ).unwrap()
            let ledger_report = @src.render_ledger_report(
              ledger.events(),
              @src.Markdown,
            ).unwrap()
            assert_true(!entity_report.contains(sentinel))
            assert_true(!ledger_report.contains(sentinel))
          }
        }
        None => assert_true(applied.is_empty())
      }
    }
  }
}

///|
test "audit property: 200-event deterministic ledger supports checkpoints query replay report" {
  let policy = @src.Policy::new()
    .with_rule("public", @src.Allow)
    .with_rule("level", @src.Allow)
    .with_rule("\\0.keep", @src.Allow)
    .with_rule("profile.public", @src.Allow)
  let secret_prefix = "AUDIT-CHAIN-SECRET-"
  let ledger = @src.Ledger::new()
  let total = 200
  for index in 0..<total {
    let entity = index % 25
    let stage = index / 25
    let entity_id = "e-" + entity.to_string()
    let secret = secret_prefix + entity_id + "-" + stage.to_string()
    let event = if stage == 0 {
      ledger.append(
        audit_meta(@src.Create, entity_id),
        None,
        Some(ap_chain_value(entity, 0, secret)),
        policy,
      )
    } else if stage == 7 {
      let before_secret = secret_prefix + entity_id + "-6"
      ledger.append(
        audit_meta(@src.Delete, entity_id),
        Some(ap_chain_value(entity, 6, before_secret)),
        None,
        policy,
      )
    } else {
      let before_secret = secret_prefix +
        entity_id +
        "-" +
        (stage - 1).to_string()
      ledger.append(
        audit_meta(@src.Update, entity_id),
        Some(ap_chain_value(entity, stage - 1, before_secret)),
        Some(ap_chain_value(entity, stage, secret)),
        policy,
      )
    }
    let recorded = match event {
      Some(ev) => ev
      None => fail("expected recorded event at index " + index.to_string())
    }
    assert_eq(recorded.seq, index + 1)
    let summary = ledger.verify().unwrap()
    assert_eq(summary.records, index + 1)
    assert_eq(summary.head_hash, recorded.hash)
  }
  let events = ledger.events()
  assert_eq(events.length(), total)
  assert_eq(
    @src.verify(events),
    Ok({ records: total, head_hash: events[total - 1].hash, }),
  )
  let jsonl = @src.events_to_jsonl(events)
  assert_true(!jsonl.contains(secret_prefix))
  let decoded = @src.decode_events_jsonl(jsonl).unwrap()
  assert_eq(decoded, events)
  assert_eq(@src.events_to_jsonl(decoded), jsonl)
  let all = @src.query_events(events, @src.AuditQuery::new()).unwrap()
  assert_eq(all.total_matched, total)
  let paged : Array[@src.AuditEvent] = []
  let mut offset = 0
  while offset < total {
    let page = @src.query_events(events, {
      ..@src.AuditQuery::new(),
      offset,
      limit: Some(7),
    }).unwrap()
    assert_eq(page.total_matched, total)
    assert_eq(page.offset, offset)
    for event in page.events {
      paged.push(event)
    }
    offset += 7
  }
  assert_eq(paged, events)
  let keep_query = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("\\0.keep"),
  }).unwrap()
  assert_eq(keep_query.total_matched, total)
  let secret_query = @src.query_events(events, {
    ..@src.AuditQuery::new(),
    path_pattern: Some("secret"),
  }).unwrap()
  assert_eq(secret_query.total_matched, total)
  let history = @src.history(events, "Audit", "e-0")
  assert_eq(history.length(), 8)
  assert_eq(history[0].seq, 1)
  assert_eq(history[7].seq, 176)
  let first_seven : Array[@src.AuditEvent] = []
  for index in 0..<7 {
    first_seven.push(history[index])
  }
  let partial = @src.replay_entity(first_seven, "Audit", "e-0")
  assert_eq(partial.deleted, false)
  assert_eq(partial.known_value("public"), Some(@src.StrVal("stage-6")))
  assert_eq(partial.known_value("level"), Some(@src.IntVal(6L)))
  assert_eq(partial.known_value("profile.public"), Some(@src.StrVal("p-6")))
  assert_eq(partial.known_value("\\0.keep"), Some(@src.IntVal(12L)))
  assert_eq(partial.known_value("secret"), None)
  assert_eq(partial.known_value("\\0.hide"), None)
  assert_eq(partial.unknown_paths, ["\\0.hide", "profile.secret", "secret"])
  assert_eq(partial.known_object_paths, ["\\0", "profile"])
  assert_eq(partial.issues, [])
  let full_replay = @src.replay_entity(history, "Audit", "e-0")
  assert_eq(full_replay.deleted, true)
  assert_eq(full_replay.known_fields.length(), 0)
  assert_eq(full_replay.known_object_paths, [])
  assert_eq(full_replay.unknown_paths, [])
  assert_eq(full_replay.issues, [])
  let old_checkpoint = @src.checkpoint_from_events(ap_prefix(events, 100)).unwrap()
  let anchored = @src.verify_with_checkpoint(events, old_checkpoint).unwrap()
  assert_eq(anchored.anchor_records, 100)
  assert_eq(anchored.current_records, 200)
  assert_eq(anchored.unanchored_records, 100)
  assert_true(anchored.has_unanchored_records)
  let full_checkpoint = ledger.checkpoint().unwrap()
  assert_eq(full_checkpoint.seq, 200)
  assert_eq(full_checkpoint.records, 200)
  assert_eq(full_checkpoint.head_hash, events[199].hash)
  let full_anchor = @src.verify_with_checkpoint(events, full_checkpoint).unwrap()
  assert_eq(full_anchor.unanchored_records, 0)
  assert_eq(full_anchor.has_unanchored_records, false)
  let ledger_md = @src.render_ledger_report(events, @src.Markdown).unwrap()
  assert_eq(
    ledger_md,
    @src.render_ledger_report(events, @src.Markdown).unwrap(),
  )
  let ledger_json = @src.render_ledger_report(events, @src.Json).unwrap()
  assert_true(@src.parse_json(ledger_json) is Ok(_))
  assert_true(!ledger_md.contains(secret_prefix))
  assert_true(!ledger_json.contains(secret_prefix))
  let entity_md = @src.render_entity_report(
    events,
    "Audit",
    "e-0",
    @src.Markdown,
  ).unwrap()
  let entity_json = @src.render_entity_report(events, "Audit", "e-0", @src.Json).unwrap()
  assert_true(@src.parse_json(entity_json) is Ok(_))
  assert_true(!entity_md.contains(secret_prefix))
  assert_true(!entity_json.contains(secret_prefix))
  assert_true(entity_md.contains("- Deleted: true"))
  assert_true(entity_json.contains("\"deleted\":true"))
  let snapshot = ledger.events()
  snapshot[0] = { ..snapshot[0], actor: "mallory", }
  assert_eq(ledger.events()[0].actor, "audit-tester")
  assert_eq(ledger.verify().unwrap().records, total)
}

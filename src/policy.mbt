///|
/// What may happen to the value(s) at a matching field path.
#derive(Eq, Debug)
pub(all) enum PolicyRule {
  Allow
  Redact
  Omit
}

///|
pub fn PolicyRule::as_str(self : PolicyRule) -> String {
  match self {
    Allow => "allow"
    Redact => "redact"
    Omit => "omit"
  }
}

///|
/// An ordered rule list. Rules are tried in order; the last matching rule
/// wins. If nothing matches, the decision is Redact.
#derive(Eq, Debug)
pub(all) struct Policy {
  rules : Array[(String, PolicyRule)]
}

///|
pub fn Policy::new() -> Policy {
  { rules: [], }
}

///|
/// Return a new policy with one more rule at the end. The receiver is not
/// modified, so a base policy can be reused safely.
pub fn Policy::with_rule(
  self : Policy,
  pattern : String,
  rule : PolicyRule,
) -> Policy {
  let next = self.rules.copy()
  next.push((pattern, rule))
  { rules: next, }
}

///|
/// Build a policy from an ordered rule array. The input array is copied so
/// later caller mutations cannot change the policy.
pub fn Policy::from_rules(rules : Array[(String, PolicyRule)]) -> Policy {
  { rules: rules.copy(), }
}

///|
/// Return a new policy with all supplied rules appended in order. Later rules
/// keep overriding earlier matching rules exactly like repeated with_rule.
pub fn Policy::with_rules(
  self : Policy,
  rules : Array[(String, PolicyRule)],
) -> Policy {
  let next = self.rules.copy()
  for entry in rules {
    next.push(entry)
  }
  { rules: next, }
}

///|
fn match_path_segment_flags(
  path : Array[String],
  pattern : Array[String],
) -> (Bool, Bool) {
  let total = path.length() + 1
  let mut previous : Array[Bool] = []
  for _ in 0..<total {
    previous.push(false)
  }
  previous[0] = true
  for part in pattern {
    let next : Array[Bool] = []
    for _ in 0..<total {
      next.push(false)
    }
    if part == "**" {
      let mut matched = false
      for index in 0..<total {
        if previous[index] {
          matched = true
        }
        next[index] = matched
      }
    } else if part == "*" {
      for index in 1..<total {
        next[index] = previous[index - 1]
      }
    } else {
      for index in 1..<total {
        if previous[index - 1] && path[index - 1] == part {
          next[index] = true
        }
      }
    }
    previous = next
  }
  let full = previous[path.length()]
  let mut ancestor = false
  for index in 1..<path.length() {
    if previous[index] {
      ancestor = true
    }
  }
  (full, ancestor)
}

///|
fn match_path_segments(path : Array[String], pattern : Array[String]) -> Bool {
  let (full, _) = match_path_segment_flags(path, pattern)
  full
}

///|
/// Match one raw dot/wildcard pattern against an escaped FieldTrail path.
/// Invalid or empty paths/patterns simply do not match.
pub fn path_matches(pattern : String, path : String) -> Bool {
  match (split_path(pattern), split_path(path)) {
    (Some(pattern_parts), Some(path_parts)) =>
      match_path_segments(path_parts, pattern_parts)
    _ => false
  }
}

///|
/// Decide what to do with a field path. Default is Redact. Rules are evaluated
/// in declaration order and later applicable rules override earlier ones.
/// Redact and Omit apply both to a direct pattern match and to descendants of
/// a matched path. Allow applies only to a direct match, never automatically
/// to descendants (use `profile.**` or explicit leaf paths to allow a subtree).
pub fn Policy::decision_for(self : Policy, path : String) -> PolicyRule {
  let mut decision = Redact
  let path_parts = match split_path(path) {
    Some(parts) => parts
    None => return decision
  }
  for entry in self.rules {
    match split_path(entry.0) {
      None => ()
      Some(pattern_parts) => {
        let (full, ancestor) = match_path_segment_flags(
          path_parts, pattern_parts,
        )
        let inherited = match entry.1 {
          Allow => false
          Redact | Omit => ancestor
        }
        if full || inherited {
          decision = entry.1
        }
      }
    }
  }
  decision
}

///|
/// Return object keys in stable lexicographic order for deterministic policy
/// expansion.
fn policy_sorted_keys(fields : Map[String, Value]) -> Array[String] {
  let keys : Array[String] = []
  for key, _ in fields {
    keys.push(key)
  }
  keys.sort_by(fn(a, b) { a.lexical_compare(b) })
  keys
}

///|
/// Non-empty objects are containers whose leaves must each be evaluated by
/// policy; empty objects and all non-object values are atomic leaves.
fn policy_is_nonempty_object(value : Value) -> Bool {
  match value {
    ObjVal(fields) => !fields.is_empty()
    _ => false
  }
}

///|
fn policy_apply_added(
  path : String,
  value : Value,
  policy : Policy,
  out : Array[FieldChange],
) -> Unit {
  if policy_is_nonempty_object(value) {
    match value {
      ObjVal(fields) =>
        for key in policy_sorted_keys(fields) {
          match fields.get(key) {
            Some(child) =>
              policy_apply_added(append_path(path, key), child, policy, out)
            None => ()
          }
        }
      _ => ()
    }
  } else {
    match policy.decision_for(path) {
      Omit => ()
      Redact => out.push(Redacted(path))
      Allow => out.push(Added(path, value))
    }
  }
}

///|
/// Apply policy to the children of a removed non-empty object without emitting
/// a marker for `path` itself. Nested child containers still emit their own
/// removal markers.
fn policy_apply_removed_children(
  path : String,
  value : Value,
  policy : Policy,
  out : Array[FieldChange],
) -> Unit {
  match value {
    ObjVal(fields) =>
      for key in policy_sorted_keys(fields) {
        match fields.get(key) {
          Some(child) =>
            policy_apply_removed(append_path(path, key), child, policy, out)
          None => ()
        }
      }
    _ => ()
  }
}

///|
fn policy_apply_removed(
  path : String,
  value : Value,
  policy : Policy,
  out : Array[FieldChange],
) -> Unit {
  if policy_is_nonempty_object(value) {
    policy_apply_removed_children(path, value, policy, out)
    // Emit a secret-free container removal marker so replay can distinguish
    // deleting the whole parent object from leaving a legitimate empty object.
    match policy.decision_for(path) {
      Omit => ()
      Redact => out.push(Redacted(path))
      Allow => out.push(Removed(path, ObjVal(Map([]))))
    }
  } else {
    match policy.decision_for(path) {
      Omit => ()
      Redact => out.push(Redacted(path))
      Allow => out.push(Removed(path, value))
    }
  }
}

///|
fn policy_apply_changed_atomic(
  path : String,
  old : Value,
  new_val : Value,
  policy : Policy,
  out : Array[FieldChange],
) -> Unit {
  match policy.decision_for(path) {
    Omit => ()
    Redact => out.push(Redacted(path))
    Allow => out.push(Changed(path, old, new_val))
  }
}

///|
/// Recursively apply policy to a changed value pair. Objects on both sides are
/// diffed by field; mixed object/non-object transitions are projected into
/// child leaf changes plus a parent leaf transition whose before value is an
/// empty object. This prevents a parent-path Allow from bypassing specific
/// child Redact/Omit rules while preserving allowed leaves.
fn policy_apply_changed(
  path : String,
  old : Value,
  new_val : Value,
  policy : Policy,
  out : Array[FieldChange],
) -> Unit {
  if old == new_val {
    return
  }
  match (old, new_val) {
    (ObjVal(left), ObjVal(right)) => {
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
        let child_path = append_path(path, key)
        match (left.get(key), right.get(key)) {
          (Some(old_child), Some(new_child)) =>
            policy_apply_changed(child_path, old_child, new_child, policy, out)
          (Some(old_child), None) =>
            policy_apply_removed(child_path, old_child, policy, out)
          (None, Some(new_child)) =>
            policy_apply_added(child_path, new_child, policy, out)
          (None, None) => ()
        }
      }
    }
    _ =>
      if policy_is_nonempty_object(old) {
        policy_apply_removed_children(path, old, policy, out)
        match policy.decision_for(path) {
          Omit => ()
          Redact => out.push(Redacted(path))
          Allow => out.push(Changed(path, ObjVal(Map([])), new_val))
        }
      } else if policy_is_nonempty_object(new_val) {
        match policy.decision_for(path) {
          Omit => ()
          Redact => out.push(Redacted(path))
          Allow => out.push(Removed(path, old))
        }
        policy_apply_added(path, new_val, policy, out)
      } else {
        policy_apply_changed_atomic(path, old, new_val, policy, out)
      }
  }
}

///|
/// Apply redaction before changes ever reach an audit event.
/// Object-valued changes are recursively expanded to leaf paths so parent
/// path decisions cannot override child Redact/Omit rules. Allow only copies
/// an existing change and never reveals an upstream Redacted change. Redact
/// drops values; Omit drops the whole leaf change.
pub fn apply_policy(
  changes : Array[FieldChange],
  policy : Policy,
) -> Array[FieldChange] {
  let out : Array[FieldChange] = []
  for change in changes {
    match change {
      Added(path, value) => policy_apply_added(path, value, policy, out)
      Removed(path, value) => policy_apply_removed(path, value, policy, out)
      Changed(path, old, new_val) =>
        policy_apply_changed(path, old, new_val, policy, out)
      Redacted(path) =>
        match policy.decision_for(path) {
          Omit => ()
          Redact | Allow => out.push(Redacted(path))
        }
    }
  }
  out
}

///|
pub fn Policy::apply(
  self : Policy,
  changes : Array[FieldChange],
) -> Array[FieldChange] {
  apply_policy(changes, self)
}

///|
/// Defensive sanitizer for already-precomputed redacted changes. Non-empty
/// object payloads cannot carry per-child policy decisions, so they are
/// fail-closed to a path-only Redacted change. Atomic values (including empty
/// objects and arrays) remain as supplied by the caller.
fn sanitize_redacted_changes(
  changes : Array[FieldChange],
) -> Array[FieldChange] {
  let out : Array[FieldChange] = []
  for change in changes {
    match change {
      Added(path, value) =>
        if policy_is_nonempty_object(value) {
          out.push(Redacted(path))
        } else {
          out.push(change)
        }
      Removed(path, value) =>
        if policy_is_nonempty_object(value) {
          out.push(Redacted(path))
        } else {
          out.push(change)
        }
      Changed(path, old, new_val) =>
        if policy_is_nonempty_object(old) || policy_is_nonempty_object(new_val) {
          out.push(Redacted(path))
        } else {
          out.push(change)
        }
      Redacted(_) => out.push(change)
    }
  }
  out
}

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
fn match_path_segments(
  path : Array[String],
  path_index : Int32,
  pattern : Array[String],
  pattern_index : Int32,
) -> Bool {
  if pattern_index == pattern.length() {
    return path_index == path.length()
  }
  let part = pattern[pattern_index]
  if part == "**" {
    // ** matches zero segments...
    if match_path_segments(path, path_index, pattern, pattern_index + 1) {
      return true
    }
    // ...or consumes one path segment and stays on the same **.
    if path_index < path.length() {
      return match_path_segments(path, path_index + 1, pattern, pattern_index)
    }
    return false
  }
  if path_index == path.length() {
    return false
  }
  if part == "*" || part == path[path_index] {
    return match_path_segments(path, path_index + 1, pattern, pattern_index + 1)
  }
  false
}

///|
/// Match one raw dot/wildcard pattern against an escaped FieldTrail path.
/// Invalid or empty paths/patterns simply do not match.
pub fn path_matches(pattern : String, path : String) -> Bool {
  match (split_path(pattern), split_path(path)) {
    (Some(pattern_parts), Some(path_parts)) =>
      match_path_segments(path_parts, 0, pattern_parts, 0)
    _ => false
  }
}

///|
/// Decide what to do with a field path. Default is Redact. Later matching
/// rules override earlier ones.
pub fn Policy::decision_for(self : Policy, path : String) -> PolicyRule {
  let mut decision = Redact
  for entry in self.rules {
    if path_matches(entry.0, path) {
      decision = entry.1
    }
  }
  decision
}

///|
/// Apply redaction before changes ever reach an audit event.
/// Allow only copies an existing change. It can never reveal a change that
/// was already Redacted upstream. Redact drops both values. Omit drops the
/// whole FieldChange.
pub fn apply_policy(
  changes : Array[FieldChange],
  policy : Policy,
) -> Array[FieldChange] {
  let out : Array[FieldChange] = []
  for change in changes {
    let path = change.path()
    match policy.decision_for(path) {
      Omit => ()
      Redact => out.push(Redacted(path))
      Allow =>
        match change {
          Added(p, value) => out.push(Added(p, value))
          Removed(p, value) => out.push(Removed(p, value))
          Changed(p, old, new_val) => out.push(Changed(p, old, new_val))
          Redacted(p) => out.push(Redacted(p))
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

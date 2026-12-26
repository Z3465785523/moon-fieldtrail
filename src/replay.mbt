///|
/// Kind of inconsistency or lossy condition encountered while replaying.
#derive(Eq, Debug)
pub(all) enum ReplayIssueKind {
  MissingCreate
  EventAfterDelete
  MissingValue
  UnknownBefore
  Conflict
  AddConflict
  RemoveConflict
}

///|
pub fn ReplayIssueKind::code(self : ReplayIssueKind) -> String {
  match self {
    MissingCreate => "MISSING_CREATE"
    EventAfterDelete => "EVENT_AFTER_DELETE"
    MissingValue => "MISSING_VALUE"
    UnknownBefore => "UNKNOWN_BEFORE"
    Conflict => "CONFLICT"
    AddConflict => "ADD_CONFLICT"
    RemoveConflict => "REMOVE_CONFLICT"
  }
}

///|
/// One replay problem with the event sequence number and field path involved.
#derive(Eq, Debug)
pub(all) struct ReplayIssue {
  kind : ReplayIssueKind
  seq : Int32
  path : String
  message : String
  expected : Value?
  actual : Value?
}

///|
/// Result of replaying one entity's events. Known leaf values are keyed by
/// stable FieldTrail paths; known object existence is tracked separately so
/// empty objects remain readable; unknown paths are sorted and deduplicated.
#derive(Eq, Debug)
pub(all) struct ReplayResult {
  entity_type : String
  entity_id : String
  known_fields : Map[String, Value]
  known_object_paths : Array[String]
  unknown_paths : Array[String]
  deleted : Bool
  issues : Array[ReplayIssue]
  events_applied : Int32
}

///|
pub fn ReplayResult::known_value(self : ReplayResult, path : String) -> Value? {
  let known_objects : Map[String, Unit] = Map([])
  for object_path in self.known_object_paths {
    known_objects.set(object_path, ())
  }
  replay_known_value_at(self.known_fields, known_objects, path)
}

///|
pub fn ReplayResult::has_issues(self : ReplayResult) -> Bool {
  !self.issues.is_empty()
}

///|
pub fn ReplayResult::has_conflicts(self : ReplayResult) -> Bool {
  for issue in self.issues {
    match issue.kind {
      Conflict | AddConflict | RemoveConflict => return true
      _ => ()
    }
  }
  false
}

///|
priv struct ReplayState {
  known : Map[String, Value]
  known_objects : Map[String, Unit]
  unknown : Map[String, Unit]
  issues : Array[ReplayIssue]
  mut created : Bool
  mut deleted : Bool
  mut events_applied : Int32
}

///|
fn replay_new_state() -> ReplayState {
  {
    known: Map([]),
    known_objects: Map([]),
    unknown: Map([]),
    issues: [],
    created: false,
    deleted: false,
    events_applied: 0,
  }
}

///|
fn replay_path_within(path : String, prefix : String) -> Bool {
  path == prefix || path.has_prefix(prefix + ".")
}

///|
fn replay_has_known_subtree(
  known : Map[String, Value],
  prefix : String,
) -> Bool {
  for key, _ in known {
    if replay_path_within(key, prefix) {
      return true
    }
  }
  false
}

///|
fn replay_has_unknown_subtree(
  unknown : Map[String, Unit],
  prefix : String,
) -> Bool {
  for key, _ in unknown {
    if replay_path_within(key, prefix) {
      return true
    }
  }
  false
}

///|
fn replay_is_unknown(unknown : Map[String, Unit], path : String) -> Bool {
  for key, _ in unknown {
    if replay_path_within(path, key) {
      return true
    }
  }
  false
}

///|
fn replay_remove_known_subtree(
  known : Map[String, Value],
  prefix : String,
) -> Unit {
  let keys : Array[String] = []
  for key, _ in known {
    if replay_path_within(key, prefix) {
      keys.push(key)
    }
  }
  for key in keys {
    known.remove(key)
  }
}

///|
fn replay_remove_unknown_subtree(
  unknown : Map[String, Unit],
  prefix : String,
) -> Unit {
  let keys : Array[String] = []
  for key, _ in unknown {
    if replay_path_within(key, prefix) {
      keys.push(key)
    }
  }
  for key in keys {
    unknown.remove(key)
  }
}

///|
fn replay_remove_known_objects_subtree(
  known_objects : Map[String, Unit],
  prefix : String,
) -> Unit {
  let keys : Array[String] = []
  for key, _ in known_objects {
    if replay_path_within(key, prefix) {
      keys.push(key)
    }
  }
  for key in keys {
    known_objects.remove(key)
  }
}

///|
fn replay_has_known_presence(
  known : Map[String, Value],
  known_objects : Map[String, Unit],
  prefix : String,
) -> Bool {
  if known_objects.contains(prefix) {
    return true
  }
  if replay_has_known_subtree(known, prefix) {
    return true
  }
  for key, _ in known_objects {
    if replay_path_within(key, prefix) {
      return true
    }
  }
  false
}

///|
fn replay_ensure_known_ancestors(state : ReplayState, path : String) -> Unit {
  match split_path(path) {
    Some(segments) => {
      let mut prefix = ""
      for index in 0..<(segments.length() - 1) {
        prefix = append_path(prefix, segments[index])
        state.known_objects.set(prefix, ())
      }
    }
    None => ()
  }
}

///|
fn replay_atomic_ancestor(
  state : ReplayState,
  path : String,
) -> (String, Value)? {
  match split_path(path) {
    Some(segments) => {
      let mut prefix = ""
      for index in 0..<(segments.length() - 1) {
        prefix = append_path(prefix, segments[index])
        match state.known.get(prefix) {
          Some(value) => return Some((prefix, clone_value(value)))
          None => ()
        }
      }
      None
    }
    None => None
  }
}

///|
fn replay_reject_atomic_ancestor(
  state : ReplayState,
  seq : Int32,
  path : String,
  kind : ReplayIssueKind,
) -> Bool {
  match replay_atomic_ancestor(state, path) {
    Some((ancestor, value)) => {
      replay_add_issue(
        state,
        kind,
        seq,
        path,
        "known ancestor is a non-object value: " + ancestor,
        Some(value),
        None,
      )
      true
    }
    None => false
  }
}

///|
fn replay_flatten_into(
  state : ReplayState,
  path : String,
  value : Value,
) -> Unit {
  match value {
    ObjVal(fields) => {
      replay_ensure_known_ancestors(state, path)
      state.known_objects.set(path, ())
      for key, child in fields {
        replay_flatten_into(state, append_path(path, key), child)
      }
    }
    _ => {
      replay_ensure_known_ancestors(state, path)
      state.known.set(path, clone_value(value))
    }
  }
}

///|
fn replay_set_known(state : ReplayState, path : String, value : Value) -> Unit {
  replay_remove_known_subtree(state.known, path)
  replay_remove_known_objects_subtree(state.known_objects, path)
  replay_remove_unknown_subtree(state.unknown, path)
  replay_flatten_into(state, path, value)
}

///|
fn replay_mark_unknown(state : ReplayState, path : String) -> Unit {
  replay_remove_known_subtree(state.known, path)
  replay_remove_known_objects_subtree(state.known_objects, path)
  replay_remove_unknown_subtree(state.unknown, path)
  state.unknown.set(path, ())
}

///|
fn replay_ensure_nested_object(
  tree : Map[String, Value],
  segments : Array[String],
  index : Int32,
) -> Unit {
  if index >= segments.length() {
    return
  }
  let key = segments[index]
  if index + 1 == segments.length() {
    if !tree.contains(key) {
      tree.set(key, ObjVal(Map([])))
    }
  } else {
    let child : Map[String, Value] = match tree.get(key) {
      Some(ObjVal(existing)) => existing
      _ => {
        let created : Map[String, Value] = Map([])
        tree.set(key, ObjVal(created))
        created
      }
    }
    replay_ensure_nested_object(child, segments, index + 1)
  }
}

///|
fn replay_insert_nested(
  tree : Map[String, Value],
  segments : Array[String],
  index : Int32,
  value : Value,
) -> Unit {
  let key = segments[index]
  if index + 1 == segments.length() {
    tree.set(key, value)
  } else {
    let child : Map[String, Value] = match tree.get(key) {
      Some(ObjVal(existing)) => existing
      _ => {
        let created : Map[String, Value] = Map([])
        tree.set(key, ObjVal(created))
        created
      }
    }
    replay_insert_nested(child, segments, index + 1, value)
  }
}

///|
fn replay_known_value_at(
  known : Map[String, Value],
  known_objects : Map[String, Unit],
  path : String,
) -> Value? {
  match known.get(path) {
    Some(value) => Some(clone_value(value))
    None => {
      if !replay_has_known_presence(known, known_objects, path) {
        return None
      }
      let prefix_segments = match split_path(path) {
        Some(segments) => segments
        None => return None
      }
      let root : Map[String, Value] = Map([])
      for key, _ in known_objects {
        if key != path && replay_path_within(key, path) {
          match split_path(key) {
            Some(segments) =>
              if segments.length() > prefix_segments.length() {
                replay_ensure_nested_object(
                  root,
                  segments,
                  prefix_segments.length(),
                )
              }
            None => ()
          }
        }
      }
      for key, value in known {
        if key != path && replay_path_within(key, path) {
          match split_path(key) {
            Some(segments) =>
              if segments.length() > prefix_segments.length() {
                replay_insert_nested(
                  root,
                  segments,
                  prefix_segments.length(),
                  clone_value(value),
                )
              }
            None => ()
          }
        }
      }
      Some(ObjVal(root))
    }
  }
}

///|
fn replay_add_issue(
  state : ReplayState,
  kind : ReplayIssueKind,
  seq : Int32,
  path : String,
  message : String,
  expected : Value?,
  actual : Value?,
) -> Unit {
  state.issues.push({ kind, seq, path, message, expected, actual, })
}

///|
fn replay_apply_added(
  state : ReplayState,
  seq : Int32,
  path : String,
  value : Value,
) -> Unit {
  if replay_reject_atomic_ancestor(state, seq, path, AddConflict) {
    return
  }
  match replay_known_value_at(state.known, state.known_objects, path) {
    Some(existing) =>
      if existing != value {
        replay_add_issue(
          state,
          AddConflict,
          seq,
          path,
          "added value conflicts with current known value",
          Some(existing),
          Some(clone_value(value)),
        )
      }
    None => ()
  }
  replay_set_known(state, path, value)
}

///|
/// A container-removal marker is an empty-object `Removed` payload against
/// known object state. When a policy changes and omits some children, those
/// omitted children remain in replayed state while the marker still clears the
/// whole subtree; do not report a false REMOVE_CONFLICT for that case.
fn replay_is_container_removal(value : Value, current : Value) -> Bool {
  match (value, current) {
    (ObjVal(fields), ObjVal(_)) => fields.is_empty()
    _ => false
  }
}

///|
fn replay_apply_removed(
  state : ReplayState,
  seq : Int32,
  path : String,
  value : Value,
) -> Unit {
  match replay_known_value_at(state.known, state.known_objects, path) {
    Some(current) =>
      if current != value && !replay_is_container_removal(value, current) {
        replay_add_issue(
          state,
          RemoveConflict,
          seq,
          path,
          "removed value does not match current known value",
          Some(clone_value(value)),
          Some(current),
        )
      }
    None =>
      if !replay_has_known_presence(state.known, state.known_objects, path) &&
        !replay_is_unknown(state.unknown, path) &&
        !replay_has_unknown_subtree(state.unknown, path) {
        replay_add_issue(
          state,
          MissingValue,
          seq,
          path,
          "removed path is not present in the replayed state",
          None,
          None,
        )
      }
  }
  replay_remove_known_subtree(state.known, path)
  replay_remove_known_objects_subtree(state.known_objects, path)
  replay_remove_unknown_subtree(state.unknown, path)
}

///|
fn replay_apply_changed(
  state : ReplayState,
  seq : Int32,
  path : String,
  before : Value,
  after : Value,
) -> Unit {
  if replay_reject_atomic_ancestor(state, seq, path, Conflict) {
    return
  }
  match replay_known_value_at(state.known, state.known_objects, path) {
    Some(current) =>
      if current == before {
        replay_set_known(state, path, after)
      } else {
        replay_add_issue(
          state,
          Conflict,
          seq,
          path,
          "changed before value does not match current known value",
          Some(clone_value(before)),
          Some(current),
        )
      }
    None =>
      if replay_is_unknown(state.unknown, path) ||
        replay_has_unknown_subtree(state.unknown, path) {
        replay_add_issue(
          state,
          UnknownBefore,
          seq,
          path,
          "changed path was unknown before; adopting after value",
          Some(clone_value(before)),
          None,
        )
        replay_set_known(state, path, after)
      } else {
        replay_add_issue(
          state,
          MissingValue,
          seq,
          path,
          "changed path has no prior known value; adopting after value",
          Some(clone_value(before)),
          None,
        )
        replay_set_known(state, path, after)
      }
  }
}

///|
fn replay_apply_change(
  state : ReplayState,
  seq : Int32,
  change : FieldChange,
) -> Unit {
  match change {
    Added(path, value) => replay_apply_added(state, seq, path, value)
    Removed(path, value) => replay_apply_removed(state, seq, path, value)
    Changed(path, before, after) =>
      replay_apply_changed(state, seq, path, before, after)
    Redacted(path) => replay_mark_unknown(state, path)
  }
}

///|
fn replay_clear_known_map(known : Map[String, Value]) -> Unit {
  let keys : Array[String] = []
  for key, _ in known {
    keys.push(key)
  }
  for key in keys {
    known.remove(key)
  }
}

///|
fn replay_clear_unit_map(map : Map[String, Unit]) -> Unit {
  let keys : Array[String] = []
  for key, _ in map {
    keys.push(key)
  }
  for key in keys {
    map.remove(key)
  }
}

///|
/// Clear all current field state for a deleted entity. Historical issues are
/// preserved; a deleted entity has no current known/unknown fields or objects.
fn replay_clear_entity_state(state : ReplayState) -> Unit {
  replay_clear_known_map(state.known)
  replay_clear_unit_map(state.known_objects)
  replay_clear_unit_map(state.unknown)
}

///|
/// Replay the matching entity's events in input order. Only events with both
/// matching entity_type and entity_id are considered; other entities are
/// ignored. Redacted paths are never reconstructed from earlier known values.
pub fn replay_entity(
  events : Array[AuditEvent],
  entity_type : String,
  entity_id : String,
) -> ReplayResult {
  let state = replay_new_state()
  for event in events {
    if event.entity_type != entity_type || event.entity_id != entity_id {
      continue
    }
    state.events_applied += 1
    if state.deleted {
      replay_add_issue(
        state,
        EventAfterDelete,
        event.seq,
        "",
        "event appears after the entity was deleted",
        None,
        None,
      )
      continue
    }
    if event.action == Create {
      state.created = true
    } else if !state.created {
      replay_add_issue(
        state,
        MissingCreate,
        event.seq,
        "",
        "event appears before any create event for this entity",
        None,
        None,
      )
    }
    for change in event.changes {
      replay_apply_change(state, event.seq, change)
    }
    if event.action == Delete {
      state.deleted = true
      replay_clear_entity_state(state)
    }
  }
  let unknown_paths : Array[String] = []
  for path, _ in state.unknown {
    unknown_paths.push(path)
  }
  unknown_paths.sort_by(fn(a, b) { a.lexical_compare(b) })
  let known_object_paths : Array[String] = []
  for path, _ in state.known_objects {
    known_object_paths.push(path)
  }
  known_object_paths.sort_by(fn(a, b) { a.lexical_compare(b) })
  {
    entity_type,
    entity_id,
    known_fields: state.known,
    known_object_paths,
    unknown_paths,
    deleted: state.deleted,
    issues: state.issues,
    events_applied: state.events_applied,
  }
}

///|
/// Read-only replay over a ledger. The ledger, its sequence state and its
/// verification result are not modified.
pub fn Ledger::replay(
  self : Ledger,
  entity_type : String,
  entity_id : String,
) -> ReplayResult {
  replay_entity(self.events(), entity_type, entity_id)
}

///|
/// Recursively copy a Value so arrays and object maps never share mutable
/// nested structure with the source.
fn clone_value(value : Value) -> Value {
  match value {
    Null => Null
    BoolVal(boolean) => BoolVal(boolean)
    IntVal(number) => IntVal(number)
    StrVal(text) => StrVal(text)
    ArrVal(items) => {
      let copied : Array[Value] = []
      for item in items {
        copied.push(clone_value(item))
      }
      ArrVal(copied)
    }
    ObjVal(fields) => {
      let copied : Map[String, Value] = Map([])
      for key, item in fields {
        copied.set(key, clone_value(item))
      }
      ObjVal(copied)
    }
  }
}

///|
fn clone_change(change : FieldChange) -> FieldChange {
  match change {
    Added(path, value) => Added(path, clone_value(value))
    Removed(path, value) => Removed(path, clone_value(value))
    Changed(path, old, new_value) =>
      Changed(path, clone_value(old), clone_value(new_value))
    Redacted(path) => Redacted(path)
  }
}

///|
fn clone_changes(changes : Array[FieldChange]) -> Array[FieldChange] {
  let copied : Array[FieldChange] = []
  for change in changes {
    copied.push(clone_change(change))
  }
  copied
}

///|
/// Copy an AuditEvent including all change values and nested arrays/objects.
fn clone_event(event : AuditEvent) -> AuditEvent {
  { ..event, changes: clone_changes(event.changes), }
}

///|
fn clone_events(events : Array[AuditEvent]) -> Array[AuditEvent] {
  let copied : Array[AuditEvent] = []
  for event in events {
    copied.push(clone_event(event))
  }
  copied
}

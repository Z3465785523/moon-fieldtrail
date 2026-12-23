///|
/// A structural error found while decoding one audit event from a Value.
/// `path` points at the offending JSON member or change entry.
#derive(Eq, Debug)
pub(all) struct EventDecodeError {
  path : String
  message : String
}

///|
/// Failure while loading one event from JSON text. Syntax errors keep the
/// parser's JsonError (including its character offset); structure errors
/// carry the offending member path and message.
#derive(Eq, Debug)
pub(all) enum EventLoadError {
  JsonSyntax(JsonError)
  InvalidEvent(EventDecodeError)
}

///|
/// Human-readable description of an EventLoadError, including the parser
/// offset or the event field path.
pub fn EventLoadError::message(self : EventLoadError) -> String {
  match self {
    JsonSyntax(error) =>
      "JSON syntax error at offset " +
      error.offset.to_string() +
      ": " +
      error.message
    InvalidEvent(error) =>
      "invalid audit event at " + error.path + ": " + error.message
  }
}

///|
/// Failure while loading one line of a JSONL stream. `line` is 1-based.
/// `offset` is the parser's character offset within that line for syntax
/// errors, and 0 for structure errors (whose message carries the field path).
#derive(Eq, Debug)
pub(all) struct JsonlDecodeError {
  line : Int32
  offset : Int32
  message : String
}

///|
fn event_decode_error(path : String, message : String) -> EventDecodeError {
  { path, message, }
}

///|
fn reject_unknown_fields(
  fields : Map[String, Value],
  allowed : Array[String],
  base : String,
) -> Result[Unit, EventDecodeError] {
  let keys : Array[String] = []
  for key, _ in fields {
    keys.push(key)
  }
  // Deterministic diagnostics do not depend on Map iteration order.
  keys.sort_by(fn(a, b) { a.lexical_compare(b) })
  for key in keys {
    let mut known = false
    for allowed_key in allowed {
      if key == allowed_key {
        known = true
      }
    }
    if !known {
      return Err(event_decode_error(base + "." + key, "unknown field: " + key))
    }
  }
  Ok(())
}

///|
fn required_value(
  fields : Map[String, Value],
  key : String,
  base : String,
) -> Result[Value, EventDecodeError] {
  match fields.get(key) {
    Some(value) => Ok(value)
    None =>
      Err(
        event_decode_error(base + "." + key, "missing required field: " + key),
      )
  }
}

///|
fn required_string(
  fields : Map[String, Value],
  key : String,
  base : String,
) -> Result[String, EventDecodeError] {
  match required_value(fields, key, base) {
    Ok(StrVal(text)) => Ok(text)
    Ok(other) =>
      Err(
        event_decode_error(
          base + "." + key,
          "expected string for " + key + ", got " + other.kind(),
        ),
      )
    Err(error) => Err(error)
  }
}

///|
fn decode_version(
  fields : Map[String, Value],
  base : String,
) -> Result[Int32, EventDecodeError] {
  let path = base + ".version"
  match fields.get("version") {
    None => Err(event_decode_error(path, "missing required field: version"))
    Some(IntVal(number)) =>
      if number == 1L {
        Ok(1)
      } else {
        Err(
          event_decode_error(
            path,
            "unsupported event version: " + number.to_string(),
          ),
        )
      }
    Some(other) =>
      Err(
        event_decode_error(
          path,
          "expected integer for version, got " + other.kind(),
        ),
      )
  }
}

///|
fn decode_seq(
  fields : Map[String, Value],
  base : String,
) -> Result[Int32, EventDecodeError] {
  let path = base + ".seq"
  match fields.get("seq") {
    None => Err(event_decode_error(path, "missing required field: seq"))
    Some(IntVal(number)) =>
      if number <= 0L {
        Err(event_decode_error(path, "seq must be a positive integer"))
      } else if number > 2147483647L {
        Err(
          event_decode_error(path, "seq is outside the supported Int32 range"),
        )
      } else {
        Ok(number.to_int())
      }
    Some(other) =>
      Err(
        event_decode_error(
          path,
          "expected integer for seq, got " + other.kind(),
        ),
      )
  }
}

///|
fn decode_action(
  fields : Map[String, Value],
  base : String,
) -> Result[Action, EventDecodeError] {
  let path = base + ".action"
  match fields.get("action") {
    None => Err(event_decode_error(path, "missing required field: action"))
    Some(StrVal(text)) =>
      if text == "create" {
        Ok(Create)
      } else if text == "update" {
        Ok(Update)
      } else if text == "delete" {
        Ok(Delete)
      } else {
        Err(event_decode_error(path, "unknown action: " + text))
      }
    Some(other) =>
      Err(
        event_decode_error(
          path,
          "expected string for action, got " + other.kind(),
        ),
      )
  }
}

///|
fn decode_reason(
  fields : Map[String, Value],
  base : String,
) -> Result[String?, EventDecodeError] {
  let path = base + ".reason"
  match fields.get("reason") {
    None => Ok(None)
    Some(StrVal(text)) => Ok(Some(text))
    Some(other) =>
      Err(
        event_decode_error(
          path,
          "expected string for reason, got " + other.kind(),
        ),
      )
  }
}

///|
fn decode_change_path(
  fields : Map[String, Value],
  base : String,
) -> Result[String, EventDecodeError] {
  let path = match required_string(fields, "path", base) {
    Ok(text) => text
    Err(error) => return Err(error)
  }
  if path.is_empty() {
    Err(event_decode_error(base + ".path", "path must be a non-empty string"))
  } else {
    Ok(path)
  }
}

///|
fn decode_change(
  value : Value,
  base : String,
) -> Result[FieldChange, EventDecodeError] {
  match value {
    ObjVal(fields) => {
      let path = match decode_change_path(fields, base) {
        Ok(text) => text
        Err(error) => return Err(error)
      }
      let kind = match required_string(fields, "kind", base) {
        Ok(text) => text
        Err(error) => return Err(error)
      }
      if kind == "added" {
        match reject_unknown_fields(fields, ["path", "kind", "after"], base) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
        let after = match required_value(fields, "after", base) {
          Ok(found) => found
          Err(error) => return Err(error)
        }
        Ok(Added(path, after))
      } else if kind == "removed" {
        match reject_unknown_fields(fields, ["path", "kind", "before"], base) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
        let before = match required_value(fields, "before", base) {
          Ok(found) => found
          Err(error) => return Err(error)
        }
        Ok(Removed(path, before))
      } else if kind == "changed" {
        match
          reject_unknown_fields(
            fields,
            ["path", "kind", "before", "after"],
            base,
          ) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
        let before = match required_value(fields, "before", base) {
          Ok(found) => found
          Err(error) => return Err(error)
        }
        let after = match required_value(fields, "after", base) {
          Ok(found) => found
          Err(error) => return Err(error)
        }
        Ok(Changed(path, before, after))
      } else if kind == "redacted" {
        match reject_unknown_fields(fields, ["path", "kind"], base) {
          Err(error) => return Err(error)
          Ok(_) => ()
        }
        Ok(Redacted(path))
      } else {
        Err(event_decode_error(base + ".kind", "unknown change kind: " + kind))
      }
    }
    _ =>
      Err(
        event_decode_error(
          base,
          "change entry must be an object, got " + value.kind(),
        ),
      )
  }
}

///|
fn decode_changes(
  value : Value,
  base : String,
) -> Result[Array[FieldChange], EventDecodeError] {
  match value {
    ArrVal(items) => {
      let changes : Array[FieldChange] = []
      for index, item in items {
        let item_path = base + "[" + index.to_string() + "]"
        let change = match decode_change(item, item_path) {
          Ok(found) => found
          Err(error) => return Err(error)
        }
        changes.push(change)
      }
      Ok(changes)
    }
    _ =>
      Err(
        event_decode_error(
          base,
          "changes must be an array, got " + value.kind(),
        ),
      )
  }
}

///|
/// Strictly decode one audit event from a parsed JSON Value. Unknown fields,
/// wrong field types, unsupported versions, non-positive/out-of-range seq and
/// malformed change entries are rejected; redacted changes must not carry
/// before/after values. Hash-chain verification remains the job of verify().
pub fn decode_event(value : Value) -> Result[AuditEvent, EventDecodeError] {
  let fields = match value {
    ObjVal(fields) => fields
    _ =>
      return Err(
        event_decode_error("$", "event must be an object, got " + value.kind()),
      )
  }
  match
    reject_unknown_fields(
      fields,
      [
        "version", "seq", "occurred_at", "actor", "action", "entity_type", "entity_id",
        "reason", "changes", "prev_hash", "hash",
      ],
      "$",
    ) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let version = match decode_version(fields, "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let seq = match decode_seq(fields, "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let occurred_at = match required_string(fields, "occurred_at", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let actor = match required_string(fields, "actor", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let action = match decode_action(fields, "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let entity_type = match required_string(fields, "entity_type", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let entity_id = match required_string(fields, "entity_id", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let reason = match decode_reason(fields, "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let changes_value = match required_value(fields, "changes", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let changes = match decode_changes(changes_value, "$.changes") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let prev_hash = match required_string(fields, "prev_hash", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  let hash = match required_string(fields, "hash", "$") {
    Ok(found) => found
    Err(error) => return Err(error)
  }
  Ok(
    clone_event({
      version,
      seq,
      occurred_at,
      actor,
      action,
      entity_type,
      entity_id,
      reason,
      changes,
      prev_hash,
      hash,
    }),
  )
}

///|
/// Parse one JSON text and decode it as an audit event. JSON syntax errors
/// and event structure errors stay distinct in the returned error.
pub fn parse_event_json(text : String) -> Result[AuditEvent, EventLoadError] {
  match parse_json(text) {
    Err(error) => Err(JsonSyntax(error))
    Ok(value) =>
      match decode_event(value) {
        Ok(event) => Ok(event)
        Err(error) => Err(InvalidEvent(error))
      }
  }
}

///|
/// Parse JSON Lines containing one complete audit event per line. LF and CRLF
/// line endings are accepted; a bare carriage return is rejected. Empty text
/// yields an empty array; otherwise an optional single trailing newline is
/// allowed and blank lines are rejected. Any failing line stops the whole
/// decode and reports its 1-based line number.
pub fn decode_events_jsonl(
  text : String,
) -> Result[Array[AuditEvent], JsonlDecodeError] {
  if text.is_empty() {
    return Ok([])
  }
  let parts = text.split("\n").collect()
  let count = if text.has_suffix("\n") {
    parts.length() - 1
  } else {
    parts.length()
  }
  let events : Array[AuditEvent] = []
  for index in 0..<count {
    let line_no = index + 1
    let terminated_by_lf = index + 1 < parts.length()
    let raw_line = parts[index].to_owned()
    if !terminated_by_lf && raw_line.has_suffix("\r") {
      return Err({
        line: line_no,
        offset: raw_line.length() - 1,
        message: "bare carriage return without line feed is not allowed in JSONL",
      })
    }
    let line = if terminated_by_lf && raw_line.has_suffix("\r") {
      raw_line[:raw_line.length() - 1].to_owned()
    } else {
      raw_line
    }
    if line.is_empty() {
      return Err({
        line: line_no,
        offset: 0,
        message: "empty line is not allowed in JSONL",
      })
    }
    match parse_event_json(line) {
      Ok(event) => events.push(event)
      Err(error) =>
        match error {
          JsonSyntax(json_error) =>
            return Err({
              line: line_no,
              offset: json_error.offset,
              message: "JSON syntax error: " + json_error.message,
            })
          InvalidEvent(event_error) =>
            return Err({
              line: line_no,
              offset: 0,
              message: "invalid audit event at " +
              event_error.path +
              ": " +
              event_error.message,
            })
        }
    }
  }
  Ok(events)
}

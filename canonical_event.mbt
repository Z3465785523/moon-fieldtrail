///|
fn write_field_change(buf : Buffer, change : FieldChange) -> Unit {
  match change {
    Added(path, value) => {
      buf.write_string_utf8("{\"path\":")
      write_json_string(buf, path)
      buf.write_string_utf8(",\"kind\":\"added\",\"after\":")
      write_json_value(buf, value)
    }
    Removed(path, value) => {
      buf.write_string_utf8("{\"path\":")
      write_json_string(buf, path)
      buf.write_string_utf8(",\"kind\":\"removed\",\"before\":")
      write_json_value(buf, value)
    }
    Changed(path, old, new_val) => {
      buf.write_string_utf8("{\"path\":")
      write_json_string(buf, path)
      buf.write_string_utf8(",\"kind\":\"changed\",\"before\":")
      write_json_value(buf, old)
      buf.write_string_utf8(",\"after\":")
      write_json_value(buf, new_val)
    }
    Redacted(path) => {
      buf.write_string_utf8("{\"path\":")
      write_json_string(buf, path)
      buf.write_string_utf8(",\"kind\":\"redacted\"")
    }
  }
  buf.write_char_utf8('}')
}

///|
fn write_event_changes(buf : Buffer, changes : Array[FieldChange]) -> Unit {
  buf.write_char_utf8('[')
  for index, change in changes {
    if index > 0 {
      buf.write_char_utf8(',')
    }
    write_field_change(buf, change)
  }
  buf.write_char_utf8(']')
}

///|
fn write_event_prefix(buf : Buffer, event : AuditEvent) -> Unit {
  buf.write_string_utf8("{\"version\":")
  buf.write_string_utf8(event.version.to_string())
  buf.write_string_utf8(",\"seq\":")
  buf.write_string_utf8(event.seq.to_string())
  buf.write_string_utf8(",\"occurred_at\":")
  write_json_string(buf, event.occurred_at)
  buf.write_string_utf8(",\"actor\":")
  write_json_string(buf, event.actor)
  buf.write_string_utf8(",\"action\":")
  write_json_string(buf, event.action.as_str())
  buf.write_string_utf8(",\"entity_type\":")
  write_json_string(buf, event.entity_type)
  buf.write_string_utf8(",\"entity_id\":")
  write_json_string(buf, event.entity_id)
  if event.reason is Some(reason) {
    buf.write_string_utf8(",\"reason\":")
    write_json_string(buf, reason)
  }
  buf.write_string_utf8(",\"changes\":")
  write_event_changes(buf, event.changes)
  buf.write_string_utf8(",\"prev_hash\":")
  write_json_string(buf, event.prev_hash)
}

///|
/// Canonical v1 payload whose UTF-8 bytes are hashed. Field order is fixed;
/// an absent reason is omitted, never encoded as null.
pub fn encode_event_payload(event : AuditEvent) -> String {
  let buf = Buffer::Buffer()
  write_event_prefix(buf, event)
  buf.write_char_utf8('}')
  @utf8.decode_lossy(buf.to_bytes())
}

///|
/// Complete canonical event JSON, including its recorded hash.
pub fn encode_event(event : AuditEvent) -> String {
  let buf = Buffer::Buffer()
  write_event_prefix(buf, event)
  buf.write_string_utf8(",\"hash\":")
  write_json_string(buf, event.hash)
  buf.write_char_utf8('}')
  @utf8.decode_lossy(buf.to_bytes())
}

///|
/// Serialize a sequence as JSON Lines (one complete event per line).
pub fn events_to_jsonl(events : Array[AuditEvent]) -> String {
  let buf = Buffer::Buffer()
  for event in events {
    buf.write_string_utf8(encode_event(event))
    buf.write_char_utf8('\n')
  }
  @utf8.decode_lossy(buf.to_bytes())
}

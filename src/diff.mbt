///|
/// A privacy-safe field change. Paths use dot notation; dots and backslashes
/// inside a field name are escaped with a backslash. Redacted is produced by
/// the policy layer later and carries no value.
#derive(Eq, Debug)
pub(all) enum FieldChange {
  Added(String, Value)
  Removed(String, Value)
  Changed(String, Value, Value)
  Redacted(String)
}

///|
pub fn FieldChange::path(self : FieldChange) -> String {
  match self {
    Added(path, _) => path
    Removed(path, _) => path
    Changed(path, _, _) => path
    Redacted(path) => path
  }
}

///|
pub fn FieldChange::kind(self : FieldChange) -> String {
  match self {
    Added(_, _) => "added"
    Removed(_, _) => "removed"
    Changed(_, _, _) => "changed"
    Redacted(_) => "redacted"
  }
}

///|
/// Escape one path segment: `a.b` becomes `a\.b`, `a\b` becomes `a\\b`.
/// The empty field name is encoded as `\0` so paths stay injective.
pub fn escape_path_segment(segment : String) -> String {
  if segment.is_empty() {
    return "\\0"
  }
  let buf = Buffer::Buffer()
  for c in segment {
    if c == '.' || c == '\\' {
      buf.write_char_utf8('\\')
    }
    buf.write_char_utf8(c)
  }
  @utf8.decode_lossy(buf.to_bytes())
}

///|
/// Append one raw field name to an already escaped path prefix.
pub fn append_path(prefix : String, field : String) -> String {
  let escaped = escape_path_segment(field)
  if prefix.is_empty() {
    escaped
  } else {
    prefix + "." + escaped
  }
}

///|
/// Split a FieldTrail dot path into raw field names. Returns None for an
/// empty path, an empty unescaped segment (`a..b`), a dangling backslash, or
/// an unsupported escape. The empty field name is encoded as `\0` so the
/// path encoding stays injective.
pub fn split_path(path : String) -> Array[String]? {
  if path.is_empty() {
    return None
  }
  let chars : Array[Char] = path.iter().collect()
  let segments : Array[String] = []
  let buf = Buffer::Buffer()
  let mut started = false
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '\\' {
      if i + 1 >= chars.length() {
        return None
      }
      let next = chars[i + 1]
      if next == '.' || next == '\\' {
        buf.write_char_utf8(next)
        started = true
        i += 2
      } else if next == '0' {
        if started {
          return None
        }
        if i + 2 < chars.length() && chars[i + 2] != '.' {
          return None
        }
        started = true
        i += 2
      } else {
        return None
      }
    } else if c == '.' {
      if !started {
        return None
      }
      segments.push(@utf8.decode_lossy(buf.to_bytes()))
      buf.reset()
      started = false
      i += 1
    } else {
      buf.write_char_utf8(c)
      started = true
      i += 1
    }
  }
  if !started {
    return None
  }
  segments.push(@utf8.decode_lossy(buf.to_bytes()))
  Some(segments)
}

///|
/// Compare two values recursively. Objects are compared member by member;
/// arrays and scalars are atomic. Equal values produce no entries.
fn diff_into(
  before : Value,
  after : Value,
  prefix : String,
  out : Array[FieldChange],
) -> Unit {
  if before == after {
    return
  }
  match (before, after) {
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
        let path = append_path(prefix, key)
        match (left.get(key), right.get(key)) {
          (Some(old), Some(new_val)) => diff_into(old, new_val, path, out)
          (Some(old), None) => out.push(Removed(path, old))
          (None, Some(new_val)) => out.push(Added(path, new_val))
          (None, None) => ()
        }
      }
    }
    _ => {
      let path = if prefix.is_empty() { "$" } else { prefix }
      out.push(Changed(path, before, after))
    }
  }
}

///|
/// Return all changed leaf/object paths in stable lexicographic order.
/// A changed container that is not an object on both sides is reported whole.
pub fn diff_values(before : Value, after : Value) -> Array[FieldChange] {
  let changes : Array[FieldChange] = []
  diff_into(before, after, "", changes)
  changes
}

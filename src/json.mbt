///|
fn write_hex_escape(buf : Buffer, code : Int32) -> Unit {
  buf.write_string_utf8("\\u00")
  let hi = (code >> 4) & 0xf
  let lo = code & 0xf
  buf.write_char_utf8(
    (if hi < 10 { hi + 48 } else { hi + 87 }).unsafe_to_char(),
  )
  buf.write_char_utf8(
    (if lo < 10 { lo + 48 } else { lo + 87 }).unsafe_to_char(),
  )
}

///|
/// Write one JSON string. Quotes, backslashes and common controls use short
/// escapes; other controls use lowercase \u00xx; non-ASCII stays UTF-8.
fn write_json_string(buf : Buffer, text : String) -> Unit {
  buf.write_char_utf8('"')
  for c in text {
    match c {
      '"' => buf.write_string_utf8("\\\"")
      '\\' => buf.write_string_utf8("\\\\")
      '\n' => buf.write_string_utf8("\\n")
      '\r' => buf.write_string_utf8("\\r")
      '\t' => buf.write_string_utf8("\\t")
      '\u{0008}' => buf.write_string_utf8("\\b")
      '\u{000C}' => buf.write_string_utf8("\\f")
      _ =>
        if c.to_int() < 0x20 {
          write_hex_escape(buf, c.to_int())
        } else {
          buf.write_char_utf8(c)
        }
    }
  }
  buf.write_char_utf8('"')
}

///|
fn write_json_value(buf : Buffer, value : Value) -> Unit {
  match value {
    Null => buf.write_string_utf8("null")
    BoolVal(true) => buf.write_string_utf8("true")
    BoolVal(false) => buf.write_string_utf8("false")
    IntVal(number) => buf.write_string_utf8(number.to_string())
    StrVal(text) => write_json_string(buf, text)
    ArrVal(items) => {
      buf.write_char_utf8('[')
      for index, item in items {
        if index > 0 {
          buf.write_char_utf8(',')
        }
        write_json_value(buf, item)
      }
      buf.write_char_utf8(']')
    }
    ObjVal(fields) => {
      let keys : Array[String] = []
      for key, _ in fields {
        keys.push(key)
      }
      // lexical_compare is character-by-character, like Java compareTo.
      // Do not use String's Compare/sort(): it uses shortlex order.
      keys.sort_by(fn(a, b) { a.lexical_compare(b) })
      buf.write_char_utf8('{')
      for index, key in keys {
        if index > 0 {
          buf.write_char_utf8(',')
        }
        write_json_string(buf, key)
        buf.write_char_utf8(':')
        match fields.get(key) {
          Some(item) => write_json_value(buf, item)
          None => ()
        }
      }
      buf.write_char_utf8('}')
    }
  }
}

///|
/// Encode a Value as compact JSON with lexicographically sorted object keys.
pub fn encode_json(value : Value) -> String {
  let buf = Buffer::Buffer()
  write_json_value(buf, value)
  @utf8.decode_lossy(buf.to_bytes())
}

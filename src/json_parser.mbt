///|
/// A syntax or value error found while parsing JSON input.
#derive(Eq, Debug)
pub(all) struct JsonError {
  offset : Int32
  message : String
}

///|
/// Recursive-descent parser state. `pos` is an index into Unicode characters.
priv struct JsonParser {
  chars : Array[Char]
  mut pos : Int32
  mut depth : Int32
}

///|
fn json_max_nesting_depth() -> Int32 {
  512
}

///|
fn JsonParser::new(text : String) -> JsonParser {
  let chars : Array[Char] = text.iter().collect()
  { chars, pos: 0, depth: 0, }
}

///|
fn JsonParser::peek(self : JsonParser) -> Char? {
  self.chars.get(self.pos)
}

///|
fn JsonParser::advance(self : JsonParser) -> Char? {
  match self.peek() {
    Some(c) => {
      self.pos += 1
      Some(c)
    }
    None => None
  }
}

///|
fn json_error_at(
  _parser : JsonParser,
  offset : Int32,
  message : String,
) -> JsonError {
  { offset, message, }
}

///|
fn json_error(parser : JsonParser, message : String) -> JsonError {
  json_error_at(parser, parser.pos, message)
}

///|
fn is_json_digit(c : Char) -> Bool {
  let code = c.to_int()
  code >= '0'.to_int() && code <= '9'.to_int()
}

///|
fn skip_json_whitespace(parser : JsonParser) -> Unit {
  while true {
    match parser.peek() {
      Some(' ') | Some('\n') | Some('\r') | Some('\t') =>
        ignore(parser.advance())
      _ => return
    }
  }
}

///|
fn parse_keyword(
  parser : JsonParser,
  word : String,
  result : Value,
) -> Result[Value, JsonError] {
  for expected in word {
    match parser.advance() {
      Some(actual) if actual == expected => ()
      _ => return Err(json_error(parser, "invalid literal, expected " + word))
    }
  }
  Ok(result)
}

///|
fn hex_digit_value(c : Char) -> Int32? {
  let code = c.to_int()
  if code >= '0'.to_int() && code <= '9'.to_int() {
    Some((code - '0'.to_int()).to_int())
  } else if code >= 'a'.to_int() && code <= 'f'.to_int() {
    Some((code - 'a'.to_int() + 10).to_int())
  } else if code >= 'A'.to_int() && code <= 'F'.to_int() {
    Some((code - 'A'.to_int() + 10).to_int())
  } else {
    None
  }
}

///|
fn parse_hex4(parser : JsonParser) -> Result[Int32, JsonError] {
  let mut value = 0
  for _ in 0..<4 {
    match parser.advance() {
      Some(c) =>
        match hex_digit_value(c) {
          Some(digit) => value = value * 16 + digit
          None =>
            return Err(
              json_error(parser, "invalid \\u escape: expected four hex digits"),
            )
        }
      None => return Err(json_error(parser, "incomplete \\u escape"))
    }
  }
  Ok(value)
}

///|
fn parse_json_string(parser : JsonParser) -> Result[String, JsonError] {
  let buf = Buffer::Buffer()
  ignore(parser.advance()) // the caller has checked the opening quote
  while true {
    match parser.advance() {
      None => return Err(json_error(parser, "unterminated string"))
      Some('"') => return Ok(@utf8.decode_lossy(buf.to_bytes()))
      Some('\\') =>
        match parser.advance() {
          Some('"') => buf.write_char_utf8('"')
          Some('\\') => buf.write_char_utf8('\\')
          Some('/') => buf.write_char_utf8('/')
          Some('b') => buf.write_char_utf8('\u{0008}')
          Some('f') => buf.write_char_utf8('\u{000C}')
          Some('n') => buf.write_char_utf8('\n')
          Some('r') => buf.write_char_utf8('\r')
          Some('t') => buf.write_char_utf8('\t')
          Some('u') => {
            let first = match parse_hex4(parser) {
              Ok(value) => value
              Err(error) => return Err(error)
            }
            if first >= 0xD800 && first <= 0xDBFF {
              // A high surrogate must be followed by \uXXXX for a low surrogate.
              match parser.advance() {
                Some('\\') => ()
                _ =>
                  return Err(
                    json_error(
                      parser, "high surrogate must be followed by a low surrogate",
                    ),
                  )
              }
              match parser.advance() {
                Some('u') => ()
                _ =>
                  return Err(
                    json_error(
                      parser, "high surrogate must be followed by a low surrogate",
                    ),
                  )
              }
              let second = match parse_hex4(parser) {
                Ok(value) => value
                Err(error) => return Err(error)
              }
              if second < 0xDC00 || second > 0xDFFF {
                return Err(
                  json_error(
                    parser, "invalid low surrogate after high surrogate",
                  ),
                )
              }
              let code_point = 0x10000 +
                ((first - 0xD800) << 10) +
                (second - 0xDC00)
              buf.write_char_utf8(code_point.unsafe_to_char())
            } else if first >= 0xDC00 && first <= 0xDFFF {
              return Err(
                json_error(
                  parser, "unexpected low surrogate without a high surrogate",
                ),
              )
            } else {
              buf.write_char_utf8(first.unsafe_to_char())
            }
          }
          _ =>
            return Err(json_error(parser, "invalid escape sequence in string"))
        }
      Some(c) =>
        if c.to_int() < 0x20 {
          return Err(
            json_error(parser, "unescaped control character in string"),
          )
        } else {
          buf.write_char_utf8(c)
        }
    }
  }
  Err(json_error(parser, "unreachable end of string parser"))
}

///|
fn parse_json_number(parser : JsonParser) -> Result[Value, JsonError] {
  let start = parser.pos
  let mut negative = false
  if parser.peek() == Some('-') {
    negative = true
    ignore(parser.advance())
  }
  let digits = Buffer::Buffer()
  match parser.peek() {
    Some('0') => {
      digits.write_char_utf8('0')
      ignore(parser.advance())
      match parser.peek() {
        Some(c) if is_json_digit(c) =>
          return Err(
            json_error(parser, "leading zeros are not allowed in a JSON number"),
          )
        _ => ()
      }
    }
    Some(c) if is_json_digit(c) =>
      while true {
        match parser.peek() {
          Some(ch) if is_json_digit(ch) => {
            digits.write_char_utf8(ch)
            ignore(parser.advance())
          }
          _ => break
        }
      }
    _ =>
      return Err(json_error_at(parser, start, "expected digits in JSON number"))
  }
  match parser.peek() {
    Some('.') | Some('e') | Some('E') =>
      return Err(
        json_error(
          parser, "floating point numbers are not supported; use an integer or decimal string",
        ),
      )
    _ => ()
  }
  let magnitude = @utf8.decode_lossy(digits.to_bytes())
  if magnitude.length() > 19 {
    return Err(
      json_error_at(parser, start, "integer is outside the Int64 range"),
    )
  }
  if magnitude.length() == 19 {
    let limit = if negative {
      "9223372036854775808"
    } else {
      "9223372036854775807"
    }
    if magnitude.lexical_compare(limit) > 0 {
      return Err(
        json_error_at(parser, start, "integer is outside the Int64 range"),
      )
    }
  }
  let mut value : Int64 = 0L
  for c in magnitude {
    let digit = (c.to_int() - '0'.to_int()).to_int64()
    value = value * 10L - digit
  }
  if negative {
    Ok(IntVal(value))
  } else {
    Ok(IntVal(-value))
  }
}

///|
fn parse_json_array(parser : JsonParser) -> Result[Value, JsonError] {
  ignore(parser.advance()) // [
  skip_json_whitespace(parser)
  let items : Array[Value] = []
  if parser.peek() == Some(']') {
    ignore(parser.advance())
    return Ok(ArrVal(items))
  }
  while true {
    skip_json_whitespace(parser)
    let item = match parse_json_value(parser) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    items.push(item)
    skip_json_whitespace(parser)
    match parser.advance() {
      Some(',') => {
        skip_json_whitespace(parser)
        if parser.peek() == Some(']') {
          return Err(
            json_error(parser, "trailing comma is not allowed in array"),
          )
        }
      }
      Some(']') => return Ok(ArrVal(items))
      Some(_) =>
        return Err(
          json_error(parser, "expected ',' or ']' after array element"),
        )
      None => return Err(json_error(parser, "unterminated array"))
    }
  }
  Err(json_error(parser, "unreachable end of array parser"))
}

///|
fn parse_json_object(parser : JsonParser) -> Result[Value, JsonError] {
  ignore(parser.advance()) // {
  skip_json_whitespace(parser)
  let fields : Map[String, Value] = Map([])
  if parser.peek() == Some('}') {
    ignore(parser.advance())
    return Ok(ObjVal(fields))
  }
  while true {
    skip_json_whitespace(parser)
    if parser.peek() != Some('"') {
      return Err(json_error(parser, "expected a quoted object key"))
    }
    let key = match parse_json_string(parser) {
      Ok(text) => text
      Err(error) => return Err(error)
    }
    if fields.contains(key) {
      return Err(json_error(parser, "duplicate object key: " + key))
    }
    skip_json_whitespace(parser)
    match parser.advance() {
      Some(':') => ()
      Some(_) => return Err(json_error(parser, "expected ':' after object key"))
      None => return Err(json_error(parser, "unterminated object"))
    }
    skip_json_whitespace(parser)
    let value = match parse_json_value(parser) {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    fields.set(key, value)
    skip_json_whitespace(parser)
    match parser.advance() {
      Some(',') => {
        skip_json_whitespace(parser)
        if parser.peek() == Some('}') {
          return Err(
            json_error(parser, "trailing comma is not allowed in object"),
          )
        }
      }
      Some('}') => return Ok(ObjVal(fields))
      Some(_) =>
        return Err(
          json_error(parser, "expected ',' or '}' after object member"),
        )
      None => return Err(json_error(parser, "unterminated object"))
    }
  }
  Err(json_error(parser, "unreachable end of object parser"))
}

///|
fn parse_json_value(parser : JsonParser) -> Result[Value, JsonError] {
  match parser.peek() {
    None =>
      Err(json_error(parser, "unexpected end of input, expected a JSON value"))
    Some('n') => parse_keyword(parser, "null", Null)
    Some('t') => parse_keyword(parser, "true", BoolVal(true))
    Some('f') => parse_keyword(parser, "false", BoolVal(false))
    Some('"') =>
      match parse_json_string(parser) {
        Ok(text) => Ok(StrVal(text))
        Err(error) => Err(error)
      }
    Some('[') =>
      if parser.depth >= json_max_nesting_depth() {
        Err(json_error(parser, "JSON nesting depth exceeds maximum of 512"))
      } else {
        parser.depth += 1
        let result = parse_json_array(parser)
        parser.depth -= 1
        result
      }
    Some('{') =>
      if parser.depth >= json_max_nesting_depth() {
        Err(json_error(parser, "JSON nesting depth exceeds maximum of 512"))
      } else {
        parser.depth += 1
        let result = parse_json_object(parser)
        parser.depth -= 1
        result
      }
    Some(c) if c == '-' || is_json_digit(c) => parse_json_number(parser)
    Some(c) =>
      Err(json_error(parser, "unexpected character '" + c.to_string() + "'"))
  }
}

///|
/// Parse strict JSON text into a Value. Returns the first error with a
/// character offset into the input. Floating point and exponent notation are
/// rejected by design; integers must fit signed 64-bit.
pub fn parse_json(text : String) -> Result[Value, JsonError] {
  let parser = JsonParser::new(text)
  skip_json_whitespace(parser)
  let value = match parse_json_value(parser) {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  skip_json_whitespace(parser)
  match parser.peek() {
    None => Ok(value)
    Some(_) =>
      Err(json_error(parser, "unexpected trailing content after JSON value"))
  }
}

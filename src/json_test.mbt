///|
fn json_object(pairs : Array[(String, @src.Value)]) -> Map[String, @src.Value] {
  let result : Map[String, @src.Value] = Map([])
  for pair in pairs {
    result.set(pair.0, pair.1)
  }
  result
}

///|
test "values encode as compact JSON with sorted object keys" {
  let value = @src.ObjVal(
    json_object([
      ("zeta", @src.IntVal(1L)),
      ("alpha", @src.ArrVal([@src.StrVal("x"), @src.BoolVal(true), @src.Null])),
    ]),
  )
  assert_eq(@src.encode_json(value), "{\"alpha\":[\"x\",true,null],\"zeta\":1}")
}

///|
test "map insertion order does not change encoded output" {
  let first = @src.ObjVal(
    json_object([("b", @src.IntVal(2L)), ("a", @src.IntVal(1L))]),
  )
  let second = @src.ObjVal(
    json_object([("a", @src.IntVal(1L)), ("b", @src.IntVal(2L))]),
  )
  assert_eq(@src.encode_json(first), "{\"a\":1,\"b\":2}")
  assert_eq(@src.encode_json(first), @src.encode_json(second))
}

///|
test "strings escape special characters and keep unicode" {
  let value = @src.StrVal("a\"b\\c\n\t\r\u{0008}\u{000C}中文😀")
  assert_eq(@src.encode_json(value), "\"a\\\"b\\\\c\\n\\t\\r\\b\\f中文😀\"")
  let control = @src.StrVal(String::from_array([(1).unsafe_to_char()]))
  assert_eq(@src.encode_json(control), "\"\\u0001\"")
}

///|
test "Int64 values keep their exact decimal form" {
  assert_eq(@src.encode_json(@src.IntVal(-42L)), "-42")
  assert_eq(
    @src.encode_json(@src.IntVal(9223372036854775807L)),
    "9223372036854775807",
  )
}

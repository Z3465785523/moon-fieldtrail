///|
fn json_object(
  pairs : Array[(String, @fieldtrail.Value)],
) -> Map[String, @fieldtrail.Value] {
  let result : Map[String, @fieldtrail.Value] = Map([])
  for pair in pairs {
    result.set(pair.0, pair.1)
  }
  result
}

///|
test "values encode as compact JSON with sorted object keys" {
  let value = @fieldtrail.ObjVal(
    json_object([
      ("zeta", @fieldtrail.IntVal(1L)),
      (
        "alpha",
        @fieldtrail.ArrVal([
          @fieldtrail.StrVal("x"),
          @fieldtrail.BoolVal(true),
          @fieldtrail.Null,
        ]),
      ),
    ]),
  )
  assert_eq(
    @fieldtrail.encode_json(value),
    "{\"alpha\":[\"x\",true,null],\"zeta\":1}",
  )
}

///|
test "map insertion order does not change encoded output" {
  let first = @fieldtrail.ObjVal(
    json_object([("b", @fieldtrail.IntVal(2L)), ("a", @fieldtrail.IntVal(1L))]),
  )
  let second = @fieldtrail.ObjVal(
    json_object([("a", @fieldtrail.IntVal(1L)), ("b", @fieldtrail.IntVal(2L))]),
  )
  assert_eq(@fieldtrail.encode_json(first), "{\"a\":1,\"b\":2}")
  assert_eq(@fieldtrail.encode_json(first), @fieldtrail.encode_json(second))
}

///|
test "strings escape special characters and keep unicode" {
  let value = @fieldtrail.StrVal("a\"b\\c\n\t\r\u{0008}\u{000C}中文😀")
  assert_eq(
    @fieldtrail.encode_json(value),
    "\"a\\\"b\\\\c\\n\\t\\r\\b\\f中文😀\"",
  )
  let control = @fieldtrail.StrVal(String::from_array([(1).unsafe_to_char()]))
  assert_eq(@fieldtrail.encode_json(control), "\"\\u0001\"")
}

///|
test "Int64 values keep their exact decimal form" {
  assert_eq(@fieldtrail.encode_json(@fieldtrail.IntVal(-42L)), "-42")
  assert_eq(
    @fieldtrail.encode_json(@fieldtrail.IntVal(9223372036854775807L)),
    "9223372036854775807",
  )
}

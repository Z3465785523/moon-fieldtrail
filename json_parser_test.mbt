///|
fn parse_ok(text : String) -> @fieldtrail.Value {
  @fieldtrail.parse_json(text).unwrap()
}

///|
fn is_json_error(
  result : Result[@fieldtrail.Value, @fieldtrail.JsonError],
) -> Bool {
  match result {
    Ok(_) => false
    Err(_) => true
  }
}

///|
test "parse primitive values" {
  assert_eq(parse_ok("null"), @fieldtrail.Null)
  assert_eq(parse_ok(" true "), @fieldtrail.BoolVal(true))
  assert_eq(parse_ok("false"), @fieldtrail.BoolVal(false))
  assert_eq(parse_ok("\"hello\""), @fieldtrail.StrVal("hello"))
  assert_eq(parse_ok("-42"), @fieldtrail.IntVal(-42L))
}

///|
test "parse nested containers and normalize on re-encode" {
  let input = " { \"b\" : 2 , \"a\" : [ true , null , \"x\" ] } "
  let value = parse_ok(input)
  assert_eq(@fieldtrail.encode_json(value), "{\"a\":[true,null,\"x\"],\"b\":2}")
}

///|
test "parse string escapes and unicode surrogate pairs" {
  assert_eq(
    parse_ok("\"a\\nb\\t\\\"c\\\"\\\\\""),
    @fieldtrail.StrVal("a\nb\t\"c\"\\"),
  )
  assert_eq(parse_ok("\"\\u4e2d\\u6587\""), @fieldtrail.StrVal("中文"))
  assert_eq(parse_ok("\"\\uD83D\\uDE00\""), @fieldtrail.StrVal("😀"))
  assert_eq(parse_ok("\"中文😀\""), @fieldtrail.StrVal("中文😀"))
}

///|
test "Int64 boundary values parse exactly" {
  assert_eq(
    parse_ok("9223372036854775807"),
    @fieldtrail.IntVal(9223372036854775807L),
  )
  assert_eq(
    parse_ok("-9223372036854775808"),
    @fieldtrail.IntVal(-9223372036854775807L - 1L),
  )
}

///|
test "invalid JSON returns an error instead of panicking" {
  assert_true(is_json_error(@fieldtrail.parse_json("")))
  assert_true(is_json_error(@fieldtrail.parse_json("[1,]")))
  assert_true(is_json_error(@fieldtrail.parse_json("{\"a\":1,}")))
  assert_true(is_json_error(@fieldtrail.parse_json("{\"a\":1,\"a\":2}")))
  assert_true(is_json_error(@fieldtrail.parse_json("\"unterminated")))
  assert_true(is_json_error(@fieldtrail.parse_json("\"\\uD800\"")))
  assert_true(is_json_error(@fieldtrail.parse_json("truex")))
}

///|
test "numbers outside the supported policy are rejected" {
  assert_true(is_json_error(@fieldtrail.parse_json("1.5")))
  assert_true(is_json_error(@fieldtrail.parse_json("1e3")))
  assert_true(is_json_error(@fieldtrail.parse_json("01")))
  assert_true(is_json_error(@fieldtrail.parse_json("9223372036854775808")))
  assert_true(is_json_error(@fieldtrail.parse_json("-")))
}

///|
test "error carries a useful character offset" {
  let err = @fieldtrail.parse_json("[1,]").unwrap_err()
  assert_eq(err.offset, 3)
  let empty_err = @fieldtrail.parse_json("").unwrap_err()
  assert_eq(empty_err.offset, 0)
}

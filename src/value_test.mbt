///|
test "all six value kinds are available" {
  let null_value : @src.Value = @src.Null
  let bool_value : @src.Value = @src.BoolVal(true)
  let int_value : @src.Value = @src.IntVal(42L)
  let string_value : @src.Value = @src.StrVal("Ada")
  let array_value : @src.Value = @src.ArrVal([int_value])
  let object_value : @src.Value = @src.ObjVal(Map([]))
  assert_eq(null_value.kind(), "null")
  assert_eq(bool_value.kind(), "bool")
  assert_eq(int_value.kind(), "int")
  assert_eq(string_value.kind(), "string")
  assert_eq(array_value.kind(), "array")
  assert_eq(object_value.kind(), "object")
}

///|
test "scalars and containers are distinguished" {
  let values : Array[@src.Value] = [
    @src.Null,
    @src.BoolVal(false),
    @src.IntVal(7L),
    @src.StrVal("x"),
    @src.ArrVal([]),
    @src.ObjVal(Map([])),
  ]
  assert_eq(values.map(v => v.is_scalar()), [
    true, true, true, true, false, false,
  ])
}

///|
test "typed accessors return values only for the matching kind" {
  let number = @src.IntVal(99L)
  assert_eq(number.as_int(), Some(99L))
  let missing_string : String? = None
  assert_eq(number.as_string(), missing_string)
  let flag = @src.BoolVal(true)
  assert_eq(flag.as_bool(), Some(true))
}

///|
test "object fields can be read without panicking on other kinds" {
  let fields : Map[String, @src.Value] = Map([])
  fields.set("name", @src.StrVal("Ada"))
  let person = @src.ObjVal(fields)
  assert_eq(person.field("name"), Some(@src.StrVal("Ada")))
  let missing : @src.Value? = None
  assert_eq(person.field("age"), missing)
  let number = @src.IntVal(1L)
  assert_eq(number.field("name"), missing)
}

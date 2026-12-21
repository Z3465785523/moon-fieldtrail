///|
test "all six value kinds are available" {
  let null_value : @fieldtrail.Value = @fieldtrail.Null
  let bool_value : @fieldtrail.Value = @fieldtrail.BoolVal(true)
  let int_value : @fieldtrail.Value = @fieldtrail.IntVal(42L)
  let string_value : @fieldtrail.Value = @fieldtrail.StrVal("Ada")
  let array_value : @fieldtrail.Value = @fieldtrail.ArrVal([int_value])
  let object_value : @fieldtrail.Value = @fieldtrail.ObjVal(Map([]))
  assert_eq(null_value.kind(), "null")
  assert_eq(bool_value.kind(), "bool")
  assert_eq(int_value.kind(), "int")
  assert_eq(string_value.kind(), "string")
  assert_eq(array_value.kind(), "array")
  assert_eq(object_value.kind(), "object")
}

///|
test "scalars and containers are distinguished" {
  let values : Array[@fieldtrail.Value] = [
    @fieldtrail.Null,
    @fieldtrail.BoolVal(false),
    @fieldtrail.IntVal(7L),
    @fieldtrail.StrVal("x"),
    @fieldtrail.ArrVal([]),
    @fieldtrail.ObjVal(Map([])),
  ]
  assert_eq(values.map(v => v.is_scalar()), [
    true, true, true, true, false, false,
  ])
}

///|
test "typed accessors return values only for the matching kind" {
  let number = @fieldtrail.IntVal(99L)
  assert_eq(number.as_int(), Some(99L))
  let missing_string : String? = None
  assert_eq(number.as_string(), missing_string)
  let flag = @fieldtrail.BoolVal(true)
  assert_eq(flag.as_bool(), Some(true))
}

///|
test "object fields can be read without panicking on other kinds" {
  let fields : Map[String, @fieldtrail.Value] = Map([])
  fields.set("name", @fieldtrail.StrVal("Ada"))
  let person = @fieldtrail.ObjVal(fields)
  assert_eq(person.field("name"), Some(@fieldtrail.StrVal("Ada")))
  let missing : @fieldtrail.Value? = None
  assert_eq(person.field("age"), missing)
  let number = @fieldtrail.IntVal(1L)
  assert_eq(number.field("name"), missing)
}

///|
fn diff_object(pairs : Array[(String, @src.Value)]) -> @src.Value {
  let fields : Map[String, @src.Value] = Map([])
  for pair in pairs {
    fields.set(pair.0, pair.1)
  }
  @src.ObjVal(fields)
}

///|
test "top-level diff reports added removed and changed in sorted order" {
  let before = diff_object([
    ("zeta", @src.IntVal(1L)),
    ("email", @src.StrVal("old@example.com")),
    ("obsolete", @src.BoolVal(true)),
  ])
  let after = diff_object([
    ("zeta", @src.IntVal(2L)),
    ("email", @src.StrVal("new@example.com")),
    ("active", @src.BoolVal(true)),
  ])
  assert_eq(@src.diff_values(before, after), [
    @src.Added("active", @src.BoolVal(true)),
    @src.Changed(
      "email",
      @src.StrVal("old@example.com"),
      @src.StrVal("new@example.com"),
    ),
    @src.Removed("obsolete", @src.BoolVal(true)),
    @src.Changed("zeta", @src.IntVal(1L), @src.IntVal(2L)),
  ])
}

///|
test "nested objects produce stable dotted paths" {
  let before = diff_object([
    (
      "profile",
      diff_object([
        (
          "contact",
          diff_object([
            ("phone", @src.StrVal("13800000000")),
            ("city", @src.StrVal("深圳")),
          ]),
        ),
        ("tags", @src.ArrVal([@src.StrVal("vip")])),
      ]),
    ),
  ])
  let after = diff_object([
    (
      "profile",
      diff_object([
        (
          "contact",
          diff_object([
            ("phone", @src.StrVal("13900000000")),
            ("city", @src.StrVal("深圳")),
          ]),
        ),
        ("tags", @src.ArrVal([@src.StrVal("normal"), @src.StrVal("new")])),
      ]),
    ),
  ])
  let changes = @src.diff_values(before, after)
  assert_eq(changes.length(), 2)
  assert_eq(changes[0].kind(), "changed")
  assert_eq(changes[0].path(), "profile.contact.phone")
  assert_eq(changes[1].path(), "profile.tags")
}

///|
test "missing field and explicit null are different" {
  let with_null = diff_object([("nickname", @src.Null)])
  let empty = diff_object([])
  assert_eq(@src.diff_values(empty, with_null), [
    @src.Added("nickname", @src.Null),
  ])
  assert_eq(@src.diff_values(with_null, empty), [
    @src.Removed("nickname", @src.Null),
  ])
  let old_name = diff_object([("nickname", @src.StrVal("Ada"))])
  let new_null = diff_object([("nickname", @src.Null)])
  assert_eq(@src.diff_values(old_name, new_null), [
    @src.Changed("nickname", @src.StrVal("Ada"), @src.Null),
  ])
}

///|
test "replacing an object with a scalar is one whole change" {
  let before = diff_object([
    ("profile", diff_object([("name", @src.StrVal("Ada"))])),
  ])
  let after = diff_object([("profile", @src.StrVal("not an object"))])
  let changes = @src.diff_values(before, after)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path(), "profile")
  assert_eq(changes[0].kind(), "changed")
}

///|
test "arrays compare as whole values and equal values produce no changes" {
  let a = diff_object([
    ("tags", @src.ArrVal([@src.StrVal("a"), @src.StrVal("b")])),
  ])
  let b = diff_object([
    ("tags", @src.ArrVal([@src.StrVal("b"), @src.StrVal("a")])),
  ])
  let changes = @src.diff_values(a, b)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path(), "tags")
  assert_eq(@src.diff_values(a, a), [])
}

///|
test "root scalar changes use the dollar path" {
  assert_eq(@src.diff_values(@src.IntVal(1L), @src.IntVal(2L)), [
    @src.Changed("$", @src.IntVal(1L), @src.IntVal(2L)),
  ])
  assert_eq(@src.diff_values(@src.Null, @src.Null), [])
}

///|
test "path escaping avoids dots and backslashes being ambiguous" {
  assert_eq(@src.escape_path_segment("a.b\\c"), "a\\.b\\\\c")
  assert_eq(
    @src.append_path("profile", "contact.phone"),
    "profile.contact\\.phone",
  )
  assert_eq(
    @src.split_path("profile.contact\\.phone"),
    Some(["profile", "contact.phone"]),
  )
  assert_eq(@src.split_path("a\\.b\\\\c"), Some(["a.b\\c"]))
  let invalid : Array[String]? = None
  assert_eq(@src.split_path("a..b"), invalid)
  assert_eq(@src.split_path("a\\"), invalid)
  assert_eq(@src.split_path(""), invalid)
}

///|
test "keys with dots use escaped diff paths" {
  let before = diff_object([("a.b", @src.IntVal(1L))])
  let after = diff_object([("a.b", @src.IntVal(2L))])
  let changes = @src.diff_values(before, after)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path(), "a\\.b")
}

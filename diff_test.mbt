///|
fn diff_object(pairs : Array[(String, @fieldtrail.Value)]) -> @fieldtrail.Value {
  let fields : Map[String, @fieldtrail.Value] = Map([])
  for pair in pairs {
    fields.set(pair.0, pair.1)
  }
  @fieldtrail.ObjVal(fields)
}

///|
test "top-level diff reports added removed and changed in sorted order" {
  let before = diff_object([
    ("zeta", @fieldtrail.IntVal(1L)),
    ("email", @fieldtrail.StrVal("old@example.com")),
    ("obsolete", @fieldtrail.BoolVal(true)),
  ])
  let after = diff_object([
    ("zeta", @fieldtrail.IntVal(2L)),
    ("email", @fieldtrail.StrVal("new@example.com")),
    ("active", @fieldtrail.BoolVal(true)),
  ])
  assert_eq(@fieldtrail.diff_values(before, after), [
    @fieldtrail.Added("active", @fieldtrail.BoolVal(true)),
    @fieldtrail.Changed(
      "email",
      @fieldtrail.StrVal("old@example.com"),
      @fieldtrail.StrVal("new@example.com"),
    ),
    @fieldtrail.Removed("obsolete", @fieldtrail.BoolVal(true)),
    @fieldtrail.Changed("zeta", @fieldtrail.IntVal(1L), @fieldtrail.IntVal(2L)),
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
            ("phone", @fieldtrail.StrVal("13800000000")),
            ("city", @fieldtrail.StrVal("深圳")),
          ]),
        ),
        ("tags", @fieldtrail.ArrVal([@fieldtrail.StrVal("vip")])),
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
            ("phone", @fieldtrail.StrVal("13900000000")),
            ("city", @fieldtrail.StrVal("深圳")),
          ]),
        ),
        (
          "tags",
          @fieldtrail.ArrVal([
            @fieldtrail.StrVal("normal"),
            @fieldtrail.StrVal("new"),
          ]),
        ),
      ]),
    ),
  ])
  let changes = @fieldtrail.diff_values(before, after)
  assert_eq(changes.length(), 2)
  assert_eq(changes[0].kind(), "changed")
  assert_eq(changes[0].path(), "profile.contact.phone")
  assert_eq(changes[1].path(), "profile.tags")
}

///|
test "missing field and explicit null are different" {
  let with_null = diff_object([("nickname", @fieldtrail.Null)])
  let empty = diff_object([])
  assert_eq(@fieldtrail.diff_values(empty, with_null), [
    @fieldtrail.Added("nickname", @fieldtrail.Null),
  ])
  assert_eq(@fieldtrail.diff_values(with_null, empty), [
    @fieldtrail.Removed("nickname", @fieldtrail.Null),
  ])
  let old_name = diff_object([("nickname", @fieldtrail.StrVal("Ada"))])
  let new_null = diff_object([("nickname", @fieldtrail.Null)])
  assert_eq(@fieldtrail.diff_values(old_name, new_null), [
    @fieldtrail.Changed("nickname", @fieldtrail.StrVal("Ada"), @fieldtrail.Null),
  ])
}

///|
test "replacing an object with a scalar is one whole change" {
  let before = diff_object([
    ("profile", diff_object([("name", @fieldtrail.StrVal("Ada"))])),
  ])
  let after = diff_object([("profile", @fieldtrail.StrVal("not an object"))])
  let changes = @fieldtrail.diff_values(before, after)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path(), "profile")
  assert_eq(changes[0].kind(), "changed")
}

///|
test "arrays compare as whole values and equal values produce no changes" {
  let a = diff_object([
    (
      "tags",
      @fieldtrail.ArrVal([@fieldtrail.StrVal("a"), @fieldtrail.StrVal("b")]),
    ),
  ])
  let b = diff_object([
    (
      "tags",
      @fieldtrail.ArrVal([@fieldtrail.StrVal("b"), @fieldtrail.StrVal("a")]),
    ),
  ])
  let changes = @fieldtrail.diff_values(a, b)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path(), "tags")
  assert_eq(@fieldtrail.diff_values(a, a), [])
}

///|
test "root scalar changes use the dollar path" {
  assert_eq(
    @fieldtrail.diff_values(@fieldtrail.IntVal(1L), @fieldtrail.IntVal(2L)),
    [@fieldtrail.Changed("$", @fieldtrail.IntVal(1L), @fieldtrail.IntVal(2L))],
  )
  assert_eq(@fieldtrail.diff_values(@fieldtrail.Null, @fieldtrail.Null), [])
}

///|
test "path escaping avoids dots and backslashes being ambiguous" {
  assert_eq(@fieldtrail.escape_path_segment("a.b\\c"), "a\\.b\\\\c")
  assert_eq(
    @fieldtrail.append_path("profile", "contact.phone"),
    "profile.contact\\.phone",
  )
  assert_eq(
    @fieldtrail.split_path("profile.contact\\.phone"),
    Some(["profile", "contact.phone"]),
  )
  assert_eq(@fieldtrail.split_path("a\\.b\\\\c"), Some(["a.b\\c"]))
  let invalid : Array[String]? = None
  assert_eq(@fieldtrail.split_path("a..b"), invalid)
  assert_eq(@fieldtrail.split_path("a\\"), invalid)
  assert_eq(@fieldtrail.split_path(""), invalid)
}

///|
test "keys with dots use escaped diff paths" {
  let before = diff_object([("a.b", @fieldtrail.IntVal(1L))])
  let after = diff_object([("a.b", @fieldtrail.IntVal(2L))])
  let changes = @fieldtrail.diff_values(before, after)
  assert_eq(changes.length(), 1)
  assert_eq(changes[0].path(), "a\\.b")
}

///|
test "three audit actions are available" {
  assert_eq(@src.Create, @src.Create)
  assert_eq(@src.Update, @src.Update)
  assert_eq(@src.Delete, @src.Delete)
}

///|
test "three audit actions are available" {
  assert_eq(@fieldtrail.Create, @fieldtrail.Create)
  assert_eq(@fieldtrail.Update, @fieldtrail.Update)
  assert_eq(@fieldtrail.Delete, @fieldtrail.Delete)
}

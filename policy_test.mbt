///|
fn top_change() -> Array[@fieldtrail.FieldChange] {
  [
    @fieldtrail.Changed(
      "email",
      @fieldtrail.StrVal("old@example.com"),
      @fieldtrail.StrVal("new@example.com"),
    ),
    @fieldtrail.Changed(
      "phone",
      @fieldtrail.StrVal("13800138000"),
      @fieldtrail.StrVal("13900139000"),
    ),
    @fieldtrail.Changed(
      "status",
      @fieldtrail.StrVal("pending"),
      @fieldtrail.StrVal("paid"),
    ),
  ]
}

///|
test "empty policy redacts every change kind by default" {
  let result = @fieldtrail.apply_policy(top_change(), @fieldtrail.Policy::new())
  assert_eq(result, [
    @fieldtrail.Redacted("email"),
    @fieldtrail.Redacted("phone"),
    @fieldtrail.Redacted("status"),
  ])
}

///|
test "explicit allow keeps values while unlisted fields stay redacted" {
  let rule = @fieldtrail.Policy::new()
    .with_rule("email", @fieldtrail.Allow)
    .with_rule("status", @fieldtrail.Allow)
  let result = @fieldtrail.apply_policy(top_change(), rule)
  assert_eq(result, [
    @fieldtrail.Changed(
      "email",
      @fieldtrail.StrVal("old@example.com"),
      @fieldtrail.StrVal("new@example.com"),
    ),
    @fieldtrail.Redacted("phone"),
    @fieldtrail.Changed(
      "status",
      @fieldtrail.StrVal("pending"),
      @fieldtrail.StrVal("paid"),
    ),
  ])
}

///|
test "omit removes field changes completely" {
  let input = top_change()
  let rule = @fieldtrail.Policy::new()
    .with_rule("phone", @fieldtrail.Omit)
    .with_rule("email", @fieldtrail.Omit)
    .with_rule("status", @fieldtrail.Omit)
  assert_eq(rule.apply(input), [])
}

///|
test "later rules override earlier rules" {
  let policy = @fieldtrail.Policy::new()
    .with_rule("**", @fieldtrail.Allow)
    .with_rule("**.phone", @fieldtrail.Redact)
  assert_eq(policy.decision_for("profile.contact.phone"), @fieldtrail.Redact)
  assert_eq(policy.decision_for("profile.contact.email"), @fieldtrail.Allow)
  assert_eq(policy.decision_for("phone"), @fieldtrail.Redact)
}

///|
test "single star does not cross dots but double star does" {
  assert_true(
    @fieldtrail.path_matches("profile.*.phone", "profile.contact.phone"),
  )
  assert_true(
    !@fieldtrail.path_matches("profile.*.phone", "profile.contact.office.phone"),
  )
  assert_true(@fieldtrail.path_matches("profile.**.phone", "profile.phone"))
  assert_true(
    @fieldtrail.path_matches("profile.**.phone", "profile.contact.office.phone"),
  )
}

///|
test "redaction is final and cannot be reversed by allow" {
  let already_hidden = [@fieldtrail.Redacted("phone")]
  let allow_all = @fieldtrail.Policy::new().with_rule("**", @fieldtrail.Allow)
  assert_eq(allow_all.apply(already_hidden), already_hidden)
}

///|
test "escaped dots are literal path segments not wildcard boundaries" {
  let allowed = @fieldtrail.Policy::new().with_rule("a\\.b", @fieldtrail.Allow)
  assert_true(@fieldtrail.path_matches("a\\.b", "a\\.b"))
  assert_eq(allowed.decision_for("a\\.b"), @fieldtrail.Allow)
  assert_true(!@fieldtrail.path_matches("a.b", "a\\.b"))
}

///|
test "constructing another policy does not mutate the base policy" {
  let base = @fieldtrail.Policy::new()
  let permissive = base.with_rule("**", @fieldtrail.Allow)
  assert_eq(base.decision_for("email"), @fieldtrail.Redact)
  assert_eq(permissive.decision_for("email"), @fieldtrail.Allow)
}

///|
test "invalid paths simply fail to match without panicking" {
  assert_true(!@fieldtrail.path_matches("a..b", "email"))
  assert_true(!@fieldtrail.path_matches("**", "a..b"))
  assert_true(!@fieldtrail.path_matches("", "email"))
}

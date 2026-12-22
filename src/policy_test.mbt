///|
fn top_change() -> Array[@src.FieldChange] {
  [
    @src.Changed(
      "email",
      @src.StrVal("old@example.com"),
      @src.StrVal("new@example.com"),
    ),
    @src.Changed(
      "phone",
      @src.StrVal("13800138000"),
      @src.StrVal("13900139000"),
    ),
    @src.Changed("status", @src.StrVal("pending"), @src.StrVal("paid")),
  ]
}

///|
test "empty policy redacts every change kind by default" {
  let result = @src.apply_policy(top_change(), @src.Policy::new())
  assert_eq(result, [
    @src.Redacted("email"),
    @src.Redacted("phone"),
    @src.Redacted("status"),
  ])
}

///|
test "explicit allow keeps values while unlisted fields stay redacted" {
  let rule = @src.Policy::new()
    .with_rule("email", @src.Allow)
    .with_rule("status", @src.Allow)
  let result = @src.apply_policy(top_change(), rule)
  assert_eq(result, [
    @src.Changed(
      "email",
      @src.StrVal("old@example.com"),
      @src.StrVal("new@example.com"),
    ),
    @src.Redacted("phone"),
    @src.Changed("status", @src.StrVal("pending"), @src.StrVal("paid")),
  ])
}

///|
test "omit removes field changes completely" {
  let input = top_change()
  let rule = @src.Policy::new()
    .with_rule("phone", @src.Omit)
    .with_rule("email", @src.Omit)
    .with_rule("status", @src.Omit)
  assert_eq(rule.apply(input), [])
}

///|
test "later rules override earlier rules" {
  let policy = @src.Policy::new()
    .with_rule("**", @src.Allow)
    .with_rule("**.phone", @src.Redact)
  assert_eq(policy.decision_for("profile.contact.phone"), @src.Redact)
  assert_eq(policy.decision_for("profile.contact.email"), @src.Allow)
  assert_eq(policy.decision_for("phone"), @src.Redact)
}

///|
test "single star does not cross dots but double star does" {
  assert_true(@src.path_matches("profile.*.phone", "profile.contact.phone"))
  assert_true(
    !@src.path_matches("profile.*.phone", "profile.contact.office.phone"),
  )
  assert_true(@src.path_matches("profile.**.phone", "profile.phone"))
  assert_true(
    @src.path_matches("profile.**.phone", "profile.contact.office.phone"),
  )
}

///|
test "redaction is final and cannot be reversed by allow" {
  let already_hidden = [@src.Redacted("phone")]
  let allow_all = @src.Policy::new().with_rule("**", @src.Allow)
  assert_eq(allow_all.apply(already_hidden), already_hidden)
}

///|
test "escaped dots are literal path segments not wildcard boundaries" {
  let allowed = @src.Policy::new().with_rule("a\\.b", @src.Allow)
  assert_true(@src.path_matches("a\\.b", "a\\.b"))
  assert_eq(allowed.decision_for("a\\.b"), @src.Allow)
  assert_true(!@src.path_matches("a.b", "a\\.b"))
}

///|
test "constructing another policy does not mutate the base policy" {
  let base = @src.Policy::new()
  let permissive = base.with_rule("**", @src.Allow)
  assert_eq(base.decision_for("email"), @src.Redact)
  assert_eq(permissive.decision_for("email"), @src.Allow)
}

///|
test "invalid paths simply fail to match without panicking" {
  assert_true(!@src.path_matches("a..b", "email"))
  assert_true(!@src.path_matches("**", "a..b"))
  assert_true(!@src.path_matches("", "email"))
}

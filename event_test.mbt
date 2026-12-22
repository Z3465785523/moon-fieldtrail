///|
fn event_meta(reason : String?) -> @fieldtrail.AuditMeta {
  @fieldtrail.AuditMeta::{
    occurred_at: "2026-12-20T10:00:00Z",
    actor: "cs:li",
    action: @fieldtrail.Update,
    entity_type: "User",
    entity_id: "u-1042",
    reason,
  }
}

///|
fn event_changes() -> Array[@fieldtrail.FieldChange] {
  [
    @fieldtrail.Changed(
      "email",
      @fieldtrail.StrVal("old@example.com"),
      @fieldtrail.StrVal("new@example.com"),
    ),
    @fieldtrail.Redacted("phone"),
  ]
}

///|
fn sample_draft(reason : String?) -> @fieldtrail.AuditEvent {
  @fieldtrail.draft_event(
    event_meta(reason),
    1,
    @fieldtrail.genesis_hash(),
    event_changes(),
  )
}

///|
test "draft event starts at version one with an empty signature hash" {
  let draft = sample_draft(None)
  assert_eq(draft.version, 1)
  assert_eq(draft.seq, 1)
  assert_eq(draft.hash, "")
}

///|
test "event payload has fixed member order and omits the hash member" {
  let event = sample_draft(Some("手机号换绑"))
  let expected = "{\"version\":1,\"seq\":1,\"occurred_at\":\"2026-12-20T10:00:00Z\",\"actor\":\"cs:li\",\"action\":\"update\",\"entity_type\":\"User\",\"entity_id\":\"u-1042\",\"reason\":\"手机号换绑\",\"changes\":[{\"path\":\"email\",\"kind\":\"changed\",\"before\":\"old@example.com\",\"after\":\"new@example.com\"},{\"path\":\"phone\",\"kind\":\"redacted\"}],\"prev_hash\":\"0000000000000000000000000000000000000000000000000000000000000000\"}"
  assert_eq(@fieldtrail.encode_event_payload(event), expected)
  let full = @fieldtrail.encode_event(event)
  assert_eq(
    full,
    expected[:expected.length() - 1].to_owned() + ",\"hash\":\"\"}",
  )
}

///|
test "absent reason is omitted while a present empty reason is encoded" {
  let absent = @fieldtrail.encode_event_payload(sample_draft(None))
  assert_true(!absent.contains("\"reason\""))
  let blank = @fieldtrail.encode_event_payload(sample_draft(Some("")))
  assert_true(blank.contains("\"reason\":\"\""))
}

///|
test "all change kinds follow the documented canonical member order" {
  let event = @fieldtrail.draft_event(
    event_meta(None),
    2,
    @fieldtrail.genesis_hash(),
    [
      @fieldtrail.Added("profile.nickname", @fieldtrail.StrVal("after")),
      @fieldtrail.Removed("old_field", @fieldtrail.StrVal("before")),
      @fieldtrail.Changed(
        "amount_cents",
        @fieldtrail.IntVal(1L),
        @fieldtrail.IntVal(2L),
      ),
      @fieldtrail.Redacted("profile.contact.phone"),
    ],
  )
  let encoded = @fieldtrail.encode_event_payload(event)
  assert_true(
    encoded.contains(
      "\"changes\":[{\"path\":\"profile.nickname\",\"kind\":\"added\",\"after\":\"after\"},{\"path\":\"old_field\",\"kind\":\"removed\",\"before\":\"before\"},{\"path\":\"amount_cents\",\"kind\":\"changed\",\"before\":1,\"after\":2},{\"path\":\"profile.contact.phone\",\"kind\":\"redacted\"}]",
    ),
  )
}

///|
test "JSONL emits one complete event per line with a trailing newline" {
  let first = { ..sample_draft(None), hash: "h1", }
  let second = @fieldtrail.draft_event(event_meta(None), 2, "h1", [
    @fieldtrail.Added("x", @fieldtrail.IntVal(9L)),
  ])
  let second = { ..second, hash: "h2", }
  let lines = @fieldtrail.events_to_jsonl([first, second])
  assert_eq(lines.split("\n").collect().length(), 3)
  assert_true(lines.has_suffix("\n"))
}

///|
test "action values serialize as stable lowercase words" {
  assert_eq(@fieldtrail.Create.as_str(), "create")
  assert_eq(@fieldtrail.Update.as_str(), "update")
  assert_eq(@fieldtrail.Delete.as_str(), "delete")
}

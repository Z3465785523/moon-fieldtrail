///|
fn event_meta(reason : String?) -> @src.AuditMeta {
  @src.AuditMeta::{
    occurred_at: "2026-12-20T10:00:00Z",
    actor: "cs:li",
    action: @src.Update,
    entity_type: "User",
    entity_id: "u-1042",
    reason,
  }
}

///|
fn event_changes() -> Array[@src.FieldChange] {
  [
    @src.Changed(
      "email",
      @src.StrVal("old@example.com"),
      @src.StrVal("new@example.com"),
    ),
    @src.Redacted("phone"),
  ]
}

///|
fn sample_draft(reason : String?) -> @src.AuditEvent {
  @src.draft_event(event_meta(reason), 1, @src.genesis_hash(), event_changes())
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
  assert_eq(@src.encode_event_payload(event), expected)
  let full = @src.encode_event(event)
  assert_eq(
    full,
    expected[:expected.length() - 1].to_owned() + ",\"hash\":\"\"}",
  )
}

///|
test "absent reason is omitted while a present empty reason is encoded" {
  let absent = @src.encode_event_payload(sample_draft(None))
  assert_true(!absent.contains("\"reason\""))
  let blank = @src.encode_event_payload(sample_draft(Some("")))
  assert_true(blank.contains("\"reason\":\"\""))
}

///|
test "all change kinds follow the documented canonical member order" {
  let event = @src.draft_event(event_meta(None), 2, @src.genesis_hash(), [
    @src.Added("profile.nickname", @src.StrVal("after")),
    @src.Removed("old_field", @src.StrVal("before")),
    @src.Changed("amount_cents", @src.IntVal(1L), @src.IntVal(2L)),
    @src.Redacted("profile.contact.phone"),
  ])
  let encoded = @src.encode_event_payload(event)
  assert_true(
    encoded.contains(
      "\"changes\":[{\"path\":\"profile.nickname\",\"kind\":\"added\",\"after\":\"after\"},{\"path\":\"old_field\",\"kind\":\"removed\",\"before\":\"before\"},{\"path\":\"amount_cents\",\"kind\":\"changed\",\"before\":1,\"after\":2},{\"path\":\"profile.contact.phone\",\"kind\":\"redacted\"}]",
    ),
  )
}

///|
test "JSONL emits one complete event per line with a trailing newline" {
  let first = { ..sample_draft(None), hash: "h1", }
  let second = @src.draft_event(event_meta(None), 2, "h1", [
    @src.Added("x", @src.IntVal(9L)),
  ])
  let second = { ..second, hash: "h2", }
  let lines = @src.events_to_jsonl([first, second])
  assert_eq(lines.split("\n").collect().length(), 3)
  assert_true(lines.has_suffix("\n"))
}

///|
test "action values serialize as stable lowercase words" {
  assert_eq(@src.Create.as_str(), "create")
  assert_eq(@src.Update.as_str(), "update")
  assert_eq(@src.Delete.as_str(), "delete")
}

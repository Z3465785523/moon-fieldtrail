///|
test "SHA-256 matches standard vectors including UTF-8 input" {
  assert_eq(
    @fieldtrail.sha256_hex(""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    @fieldtrail.sha256_hex("abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    @fieldtrail.sha256_hex("中文"),
    "72726d8818f693066ceb69afa364218b692e62ea92b385782363780f47529c21",
  )
}

///|
test "event hash matches an independently computed SHA-256 vector" {
  let draft = sample_draft(Some("手机号换绑"))
  let expected = "6354e78245491e4a17b9fea3f42ff1a70384827279dee9948c96302ce9cee6a1"
  assert_eq(@fieldtrail.compute_event_hash(draft), expected)
  let signed = @fieldtrail.with_computed_hash(draft)
  assert_eq(signed.hash, expected)
  assert_eq(@fieldtrail.compute_event_hash(signed), expected)
}

///|
test "changing a semantic field changes the event hash" {
  let draft = sample_draft(Some("review"))
  let original = @fieldtrail.compute_event_hash(draft)
  let changed = { ..draft, actor: "cs:wang", }
  assert_true(@fieldtrail.compute_event_hash(changed) != original)
  let changed_seq = { ..draft, seq: 2, }
  assert_true(@fieldtrail.compute_event_hash(changed_seq) != original)
}

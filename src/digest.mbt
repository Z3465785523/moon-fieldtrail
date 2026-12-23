///|
/// Lowercase hexadecimal SHA-256 of the UTF-8 encoding of text.
pub fn sha256_hex(text : String) -> String {
  let digest = @sha256.Digest::new()
  for byte in @utf8.encode(text) {
    digest.write(byte)
  }
  digest.check_sum()
}

///|
/// SHA-256 over the canonical event payload, which excludes the hash member.
pub fn compute_event_hash(event : AuditEvent) -> String {
  sha256_hex(encode_event_payload(event))
}

///|
/// Return a copy of the event whose hash matches its canonical payload.
pub fn with_computed_hash(event : AuditEvent) -> AuditEvent {
  { ..clone_event(event), hash: compute_event_hash(event), }
}

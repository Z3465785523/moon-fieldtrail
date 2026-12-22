///|
/// FieldTrail v0.1 end-to-end demo. It uses the same public library API that a
/// real service would call; no database or network is required.
fn main {
  let ledger = @fieldtrail.Ledger::new()
  let policy = @fieldtrail.Policy::new()
    .with_rule("email", @fieldtrail.Allow)
    .with_rule("profile.level", @fieldtrail.Allow)
    .with_rule("status", @fieldtrail.Allow)
  let before = @fieldtrail.parse_json(
    "{\"email\":\"old@example.com\",\"phone\":\"13800138000\",\"profile\":{\"level\":1,\"note\":\"private-old\"},\"status\":\"pending\"}",
  ).unwrap()
  let after = @fieldtrail.parse_json(
    "{\"email\":\"new@example.com\",\"phone\":\"13900139000\",\"profile\":{\"level\":2,\"note\":\"private-new\"},\"status\":\"paid\"}",
  ).unwrap()
  let meta = @fieldtrail.AuditMeta::{
    occurred_at: "2026-12-22T10:00:00Z",
    actor: "cs:li",
    action: @fieldtrail.Update,
    entity_type: "User",
    entity_id: "u-1042",
    reason: Some("手机号与等级调整"),
  }
  let event = ledger.append(meta, Some(before), Some(after), policy).unwrap()
  println("== FieldTrail v0.1 demo ==")
  println("A) Audit event as JSONL (unlisted fields are redacted):")
  println(ledger.to_jsonl())
  println("B) Verify the intact ledger:")
  match ledger.verify() {
    Ok(summary) =>
      println("OK records=\{summary.records} head=\{summary.head_hash}")
    Err(error) => println("ERROR code=\{error.code} seq=\{error.seq}")
  }
  let tampered = ledger.events()
  tampered[0] = { ..tampered[0], actor: "mallory", }
  println("C) Verify after changing actor without re-hashing:")
  match @fieldtrail.verify(tampered) {
    Ok(_) => println("UNEXPECTED: tampered ledger passed")
    Err(error) => println("DETECTED code=\{error.code} seq=\{error.seq}")
  }
  println("Event hash: \{event.hash}")
}

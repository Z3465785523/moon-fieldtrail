///|
/// Result of a successful full-chain verification.
#derive(Eq, Debug)
pub(all) struct VerifySummary {
  records : Int32
  head_hash : String
}

///|
/// The first integrity error found by verify.
#derive(Eq, Debug)
pub(all) struct VerifyError {
  code : String
  seq : Int32
  message : String
}

///|
fn is_lower_hex_64(text : String) -> Bool {
  if text.length() != 64 {
    return false
  }
  for c in text {
    let code = c.to_int()
    let digit = code >= '0'.to_int() && code <= '9'.to_int()
    let lower = code >= 'a'.to_int() && code <= 'f'.to_int()
    if !digit && !lower {
      return false
    }
  }
  true
}

///|
fn verify_failure(
  code : String,
  seq : Int32,
  message : String,
) -> Result[VerifySummary, VerifyError] {
  Err({ code, seq, message, })
}

///|
/// Verify sequence continuity, previous-hash links, hash format and every
/// recomputed SHA-256. Reports only the first failing event.
///
/// A self-consistent prefix cannot reveal that trailing records were removed.
/// Such truncation is only detectable by comparing the head to an external
/// anchor. A full rewrite of every record and hash also needs an anchor or
/// signatures outside this v1 design.
pub fn verify(events : Array[AuditEvent]) -> Result[VerifySummary, VerifyError] {
  if events.is_empty() {
    return Ok({ records: 0, head_hash: genesis_hash(), })
  }
  let mut expected_prev = genesis_hash()
  for index, event in events {
    let position = index + 1
    if event.version != 1 {
      return verify_failure(
        "UNSUPPORTED_VERSION", position, "only audit event version 1 is supported",
      )
    }
    if index == 0 {
      if event.seq != 1 || event.prev_hash != genesis_hash() {
        return verify_failure(
          "BAD_GENESIS", position, "first event must have seq 1 and the genesis prev_hash",
        )
      }
    } else {
      if event.seq != position {
        return verify_failure(
          "SEQ_NOT_CONTIGUOUS", position, "event sequence is not contiguous at this position",
        )
      }
      if event.prev_hash != expected_prev {
        return verify_failure(
          "PREV_HASH_MISMATCH", position, "prev_hash does not equal the previous event hash",
        )
      }
    }
    if !is_lower_hex_64(event.hash) {
      return verify_failure(
        "MALFORMED_RECORD", position, "hash must be 64 lowercase hexadecimal characters",
      )
    }
    let actual = compute_event_hash(event)
    if actual != event.hash {
      return verify_failure(
        "HASH_MISMATCH", position, "event payload does not hash to its recorded hash",
      )
    }
    expected_prev = event.hash
  }
  let last = events[events.length() - 1]
  Ok({ records: events.length(), head_hash: last.hash, })
}

///|
pub fn Ledger::verify(self : Ledger) -> Result[VerifySummary, VerifyError] {
  verify(self.items)
}

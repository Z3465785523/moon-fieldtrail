///|
fn verify_fixture() -> @fieldtrail.Ledger {
  let ledger = @fieldtrail.Ledger::new()
  let rules = @fieldtrail.Policy::new().with_rule(
    "amount_cents",
    @fieldtrail.Allow,
  )
  let first = ledger
    .append(
      ledger_meta(@fieldtrail.Create, "Order", "o-1"),
      None,
      Some(diff_object([("amount_cents", @fieldtrail.IntVal(80000L))])),
      rules,
    )
    .unwrap()
  ignore(first)
  let second = ledger
    .append(
      ledger_meta(@fieldtrail.Update, "Order", "o-1"),
      Some(diff_object([("amount_cents", @fieldtrail.IntVal(80000L))])),
      Some(diff_object([("amount_cents", @fieldtrail.IntVal(85000L))])),
      rules,
    )
    .unwrap()
  ignore(second)
  let third = ledger
    .append(
      ledger_meta(@fieldtrail.Update, "User", "u-1"),
      Some(diff_object([("amount_cents", @fieldtrail.IntVal(1L))])),
      Some(diff_object([("amount_cents", @fieldtrail.IntVal(2L))])),
      rules,
    )
    .unwrap()
  ignore(third)
  ledger
}

///|
fn verify_result_is_error(
  result : Result[@fieldtrail.VerifySummary, @fieldtrail.VerifyError],
  code : String,
  seq : Int32,
) -> Bool {
  match result {
    Ok(_) => false
    Err(error) => error.code == code && error.seq == seq
  }
}

///|
test "valid three-event ledger passes verification" {
  let ledger = verify_fixture()
  let events = ledger.events()
  assert_eq(events.length(), 3)
  let result = ledger.verify()
  assert_eq(result, Ok({ records: 3, head_hash: ledger.head_hash(), }))
}

///|
test "changing the payload of event two is detected as a hash mismatch" {
  let events = verify_fixture().events()
  events[1] = { ..events[1], actor: "mallory", }
  assert_true(
    verify_result_is_error(@fieldtrail.verify(events), "HASH_MISMATCH", 2),
  )
}

///|
test "changing prev_hash is detected before hash recomputation" {
  let events = verify_fixture().events()
  events[1] = { ..events[1], prev_hash: @fieldtrail.genesis_hash(), }
  assert_true(
    verify_result_is_error(@fieldtrail.verify(events), "PREV_HASH_MISMATCH", 2),
  )
}

///|
test "deleting a middle event breaks sequence continuity" {
  let events = verify_fixture().events()
  let shortened = [events[0], events[2]]
  assert_true(
    verify_result_is_error(
      @fieldtrail.verify(shortened),
      "SEQ_NOT_CONTIGUOUS",
      2,
    ),
  )
}

///|
test "deleting the first event or swapping events breaks genesis" {
  let events = verify_fixture().events()
  let without_first = [events[1], events[2]]
  assert_true(
    verify_result_is_error(@fieldtrail.verify(without_first), "BAD_GENESIS", 1),
  )
  let swapped = [events[1], events[0], events[2]]
  assert_true(
    verify_result_is_error(@fieldtrail.verify(swapped), "BAD_GENESIS", 1),
  )
}

///|
test "malformed hash and unsupported version have distinct errors" {
  let events = verify_fixture().events()
  let bad_hash = events.copy()
  bad_hash[1] = { ..bad_hash[1], hash: "not-a-hash", }
  assert_true(
    verify_result_is_error(@fieldtrail.verify(bad_hash), "MALFORMED_RECORD", 2),
  )
  let bad_version = events.copy()
  bad_version[0] = { ..bad_version[0], version: 2, }
  assert_true(
    verify_result_is_error(
      @fieldtrail.verify(bad_version),
      "UNSUPPORTED_VERSION",
      1,
    ),
  )
}

///|
test "truncating the tail still verifies as a prefix and differs from the anchored head" {
  let ledger = verify_fixture()
  let original_head = ledger.head_hash()
  let events = ledger.events()
  let prefix = [events[0], events[1]]
  let result = @fieldtrail.verify(prefix)
  match result {
    Ok(summary) => {
      assert_eq(summary.records, 2)
      assert_eq(summary.head_hash, events[1].hash)
      assert_true(summary.head_hash != original_head)
    }
    Err(_) => assert_true(false)
  }
}

///|
test "rewriting every hash is self-consistent without an external anchor" {
  let events = verify_fixture().events()
  let forged_second = @fieldtrail.with_computed_hash({
    ..events[1],
    actor: "mallory",
  })
  let forged_third = @fieldtrail.with_computed_hash({
    ..events[2],
    prev_hash: forged_second.hash,
  })
  let forged = [events[0], forged_second, forged_third]
  assert_eq(
    @fieldtrail.verify(forged),
    Ok({ records: 3, head_hash: forged_third.hash, }),
  )
}

///|
test "a forged appended event with the correct hash but wrong prev link is rejected" {
  let ledger = verify_fixture()
  let events = ledger.events()
  let forged = @fieldtrail.with_computed_hash({
    ..events[2],
    seq: 4,
    prev_hash: @fieldtrail.genesis_hash(),
  })
  events.push(forged)
  assert_true(
    verify_result_is_error(@fieldtrail.verify(events), "PREV_HASH_MISMATCH", 4),
  )
}

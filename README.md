# FieldTrail

**A MoonBit-native, privacy-first field-level change audit library.**

FieldTrail compares the before/after snapshots of a business record, lets a
policy decide which fields may keep values, redacts everything else by
default, and writes a tamper-evident audit event with a SHA-256 hash chain.

> Status: early v0.1 development. The core library and an end-to-end demo are
> runnable and tested. The larger audit toolkit (persistent storage, query
> filters, replay, reports, more CLI commands) is planned work, not claimed as
> complete below.

## What works now

- `Value`: Null, Bool, Int64, String, Array, Object; no floating point, so
  amounts can be represented exactly as integer cents or decimal strings.
- Strict JSON parser with character offsets for errors, plus deterministic
  compact JSON encoding with escaped strings and sorted object keys.
- Recursive object diff with stable dot paths, escaped `.`/`\` in names and
  whole-value comparison for arrays.
- Default-deny redaction policy with `Allow`, `Redact` and `Omit`, `*`/`**`
  path matching and last-match-wins precedence.
- Canonical audit event encoding and JSONL serialization with SHA-256 hashes.
- In-memory append-only ledger: append, history lookup, head hash and
  verification of sequence, previous-hash links and record hashes.
- A runnable CLI demo showing an allowed change, redacted fields and detection
  of a tampered event.

## Quick start

Run from the repository root. MoonBit toolchain and Git are required.

```powershell
moon version
moon test
moon run cmd/main
```

Expected test result at this commit:

```text
Total tests: 58, passed: 58, failed: 0
```

The demo builds one audited `User` update from JSON snapshots. It prints the
canonical JSONL event, a successful verification, then a failed verification
after the actor is changed without recomputing the hash.

Example output shape:

```json
{"version":1,"seq":1,"occurred_at":"2026-12-22T10:00:00Z","actor":"cs:li","action":"update","entity_type":"User","entity_id":"u-1042","reason":"手机号与等级调整","changes":[{"path":"email","kind":"changed","before":"old@example.com","after":"new@example.com"},{"path":"phone","kind":"redacted"},{"path":"profile.level","kind":"changed","before":1,"after":2},{"path":"profile.note","kind":"redacted"},{"path":"status","kind":"changed","before":"pending","after":"paid"}],"prev_hash":"0000000000000000000000000000000000000000000000000000000000000000","hash":"8f721dcbca11f87c1a50038d063c31420c38b292a6d6fe72200daccc3eafd72b"}
```

The actual run also prints `OK records=1`, the head hash, and
`DETECTED code=HASH_MISMATCH seq=1` after tampering with `actor`.

## Minimal library usage

```moonbit
let ledger = @fieldtrail.Ledger::new()
let policy = @fieldtrail.Policy::new()
  .with_rule("email", @fieldtrail.Allow)
  .with_rule("profile.level", @fieldtrail.Allow)
let before = @fieldtrail.parse_json(before_json).unwrap()
let after = @fieldtrail.parse_json(after_json).unwrap()
let meta = @fieldtrail.AuditMeta::{
  occurred_at: "2026-12-22T10:00:00Z",
  actor: "cs:li",
  action: @fieldtrail.Update,
  entity_type: "User",
  entity_id: "u-1042",
  reason: Some("request ticket-123"),
}
let event = ledger.append(meta, Some(before), Some(after), policy).unwrap()
match ledger.verify() {
  Ok(summary) => println("OK records=\{summary.records}")
  Err(error) => println("INVALID \{error.code} at \{error.seq}")
}
```

The exact runnable example is in `cmd/main/main.mbt`.

## Policy rules

- A path with no matching rule is **Redact**.
- `Allow` keeps the field name and before/after values. Only use it for fields
  that are safe to retain.
- `Redact` keeps only the path and `"kind":"redacted"`; neither value is stored
  in the event or hash payload.
- `Omit` drops the change entirely.
- Rules are ordered; the last matching rule wins. `*` matches one path
  segment, `**` matches zero or more. Escape literal dots in field names as
  `\.`.
- Redaction happens before an event is built, hashed or serialized. An
  explicit `Allow` cannot turn an already `Redacted` field back into plaintext.
- Allowing a whole object path retains that object value as a whole when it is
  reported by a `Changed` event. Prefer allowing specific scalar paths.

## Integrity model and limits

Each event contains a version, contiguous sequence number, metadata, redacted
changes, `prev_hash` and `hash`. The hash is lowercase SHA-256 over the
canonical payload with all fields except `hash`; the first `prev_hash` is
sixty-four zeroes.

`verify` detects changed payloads, malformed or mismatched hashes, missing or
reordered middle events, broken genesis and wrong previous-hash links.

It is **not** an absolute anti-tamper guarantee:

- A valid prefix cannot reveal that trailing events were deleted. Anchor the
  latest head hash externally to detect truncation.
- Someone able to rewrite every event and recompute every hash can produce a
  self-consistent forged chain unless the head is anchored elsewhere or
  signatures are added.
- `actor`, time and reason are supplied by the caller. FieldTrail records
  them; it does not authenticate identity or guarantee they are truthful.
- Redacted values cannot be reconstructed from an audit event.

No database, web server, login service, distributed consensus, digital
signature or legal compliance certification is part of v0.1.

## Project layout

| File | Responsibility |
| --- | --- |
| `fieldtrail.mbt` | `Action` operation type |
| `value.mbt` | Typed value model and accessors |
| `json.mbt` | Deterministic compact JSON encoder |
| `json_parser.mbt` | Strict JSON parser with character-offset errors |
| `diff.mbt` | Path escaping and recursive field-level diff |
| `policy.mbt` | Default-deny redaction rules and wildcard matching |
| `event.mbt` | Audit metadata and event model |
| `canonical_event.mbt` | Canonical event payload and JSONL encoding |
| `digest.mbt` | SHA-256 helpers |
| `ledger.mbt` | Append-only ledger, history and raw CREATE/DELETE field walking |
| `verify.mbt` | Chain integrity verification |
| `cmd/main/main.mbt` | Runnable end-to-end demo |
| `*_test.mbt` | Black-box unit/integration tests |

## Planned next

Persistent JSONL segments and checkpoints, event decoding from stored files,
query filters and paging, state replay with explicit unknown redacted fields,
Markdown reports, expanded CLI commands and more adversarial tests. These are
not implemented yet.

## License and dependencies

Project license: Apache-2.0 (see `LICENSE`).

Third-party dependency: `gmlewis/sha256@0.18.3` (Apache-2.0), declared in
`moon.mod`; it uses `gmlewis/base64` transitively. MoonBit core toolchain and
standard libraries are used for UTF-8, buffers and tests. No source code from
other audit libraries is copied.

Repository: <https://github.com/Z3465785523/moon-fieldtrail>

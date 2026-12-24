///|
/// Output format for deterministic audit reports.
#derive(Eq, Debug)
pub(all) enum ReportFormat {
  Markdown
  Json
}

///|
priv struct ReportStats {
  mut records : Int32
  mut first_seq : Int32?
  mut last_seq : Int32?
  mut first_occurred_at : String?
  mut last_occurred_at : String?
  mut create_count : Int32
  mut update_count : Int32
  mut delete_count : Int32
  entity_type_counts : Map[String, Int32]
  actor_counts : Map[String, Int32]
  mut redacted_event_count : Int32
  mut redacted_change_count : Int32
  redacted_paths : Map[String, Unit]
}

///|
fn report_new_stats() -> ReportStats {
  {
    records: 0,
    first_seq: None,
    last_seq: None,
    first_occurred_at: None,
    last_occurred_at: None,
    create_count: 0,
    update_count: 0,
    delete_count: 0,
    entity_type_counts: Map([]),
    actor_counts: Map([]),
    redacted_event_count: 0,
    redacted_change_count: 0,
    redacted_paths: Map([]),
  }
}

///|
fn report_bump(counts : Map[String, Int32], key : String) -> Unit {
  let next = match counts.get(key) {
    Some(count) => count + 1
    None => 1
  }
  counts.set(key, next)
}

///|
fn report_collect_stats(events : Array[AuditEvent]) -> ReportStats {
  let stats = report_new_stats()
  for event in events {
    stats.records += 1
    match stats.first_seq {
      None => {
        stats.first_seq = Some(event.seq)
        stats.first_occurred_at = Some(event.occurred_at)
      }
      Some(_) => ()
    }
    stats.last_seq = Some(event.seq)
    stats.last_occurred_at = Some(event.occurred_at)
    match event.action {
      Create => stats.create_count += 1
      Update => stats.update_count += 1
      Delete => stats.delete_count += 1
    }
    report_bump(stats.entity_type_counts, event.entity_type)
    report_bump(stats.actor_counts, event.actor)
    let mut has_redacted = false
    for change in event.changes {
      match change {
        Redacted(path) => {
          has_redacted = true
          stats.redacted_change_count += 1
          stats.redacted_paths.set(path, ())
        }
        _ => ()
      }
    }
    if has_redacted {
      stats.redacted_event_count += 1
    }
  }
  stats
}

///|
fn report_sort_keys(keys : Array[String]) -> Array[String] {
  keys.sort_by(fn(a, b) { a.lexical_compare(b) })
  keys
}

///|
fn report_count_keys(counts : Map[String, Int32]) -> Array[String] {
  let keys : Array[String] = []
  for key, _ in counts {
    keys.push(key)
  }
  report_sort_keys(keys)
}

///|
fn report_unit_keys(map : Map[String, Unit]) -> Array[String] {
  let keys : Array[String] = []
  for key, _ in map {
    keys.push(key)
  }
  report_sort_keys(keys)
}

///|
/// Escape free text for a single Markdown line/table cell: newlines and tabs
/// become spaces; pipes, backslashes, backticks and headings markers are
/// escaped so values cannot break tables or inject pseudo-headings.
fn report_markdown_text(text : String) -> String {
  let buf = Buffer::Buffer()
  for c in text {
    match c {
      '\\' => buf.write_string_utf8("\\\\")
      '|' => buf.write_string_utf8("\\|")
      '`' => buf.write_string_utf8("\\`")
      '#' => buf.write_string_utf8("\\#")
      '\n' | '\r' | '\t' => buf.write_char_utf8(' ')
      _ => buf.write_char_utf8(c)
    }
  }
  @utf8.decode_lossy(buf.to_bytes())
}

///|
fn report_option_int_text(value : Int32?) -> String {
  match value {
    Some(number) => number.to_string()
    None => "n/a"
  }
}

///|
fn report_option_string_text(value : String?) -> String {
  match value {
    Some(text) => report_markdown_text(text)
    None => "n/a"
  }
}

///|
fn report_bool_text(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

///|
fn report_counts_value(counts : Map[String, Int32]) -> Value {
  let fields : Map[String, Value] = Map([])
  for key, count in counts {
    fields.set(key, IntVal(count.to_int64()))
  }
  ObjVal(fields)
}

///|
fn report_strings_value(items : Array[String]) -> Value {
  let values : Array[Value] = []
  for item in items {
    values.push(StrVal(item))
  }
  ArrVal(values)
}

///|
fn report_action_counts_value(stats : ReportStats) -> Value {
  let fields : Map[String, Value] = Map([])
  fields.set("create", IntVal(stats.create_count.to_int64()))
  fields.set("update", IntVal(stats.update_count.to_int64()))
  fields.set("delete", IntVal(stats.delete_count.to_int64()))
  ObjVal(fields)
}

///|
fn report_opt_int_value(value : Int32?) -> Value {
  match value {
    Some(number) => IntVal(number.to_int64())
    None => Null
  }
}

///|
fn report_opt_string_value(value : String?) -> Value {
  match value {
    Some(text) => StrVal(text)
    None => Null
  }
}

///|
fn report_append_count_table(
  lines : Array[String],
  title : String,
  first_column : String,
  counts : Map[String, Int32],
) -> Unit {
  lines.push("## " + title)
  lines.push("")
  lines.push("| " + first_column + " | Count |")
  lines.push("| --- | ---: |")
  let keys = report_count_keys(counts)
  if keys.is_empty() {
    lines.push("| (none) | 0 |")
  } else {
    for key in keys {
      let count = match counts.get(key) {
        Some(value) => value
        None => 0
      }
      lines.push(
        "| " + report_markdown_text(key) + " | " + count.to_string() + " |",
      )
    }
  }
  lines.push("")
}

///|
fn report_ledger_markdown(stats : ReportStats, head_hash : String) -> String {
  let lines : Array[String] = []
  lines.push("# FieldTrail Ledger Audit Report")
  lines.push("")
  lines.push("- Report version: 1")
  lines.push("- Description: FieldTrail ledger audit report")
  lines.push("- Records: " + stats.records.to_string())
  lines.push("- First seq: " + report_option_int_text(stats.first_seq))
  lines.push("- Last seq: " + report_option_int_text(stats.last_seq))
  lines.push(
    "- First occurred_at: " + report_option_string_text(stats.first_occurred_at),
  )
  lines.push(
    "- Last occurred_at: " + report_option_string_text(stats.last_occurred_at),
  )
  lines.push("- Head hash: " + head_hash)
  lines.push("- Distinct actors: " + stats.actor_counts.length().to_string())
  lines.push("- Redacted events: " + stats.redacted_event_count.to_string())
  lines.push("- Redacted changes: " + stats.redacted_change_count.to_string())
  lines.push("")
  lines.push("## Action counts")
  lines.push("")
  lines.push("| Action | Count |")
  lines.push("| --- | ---: |")
  lines.push("| create | " + stats.create_count.to_string() + " |")
  lines.push("| update | " + stats.update_count.to_string() + " |")
  lines.push("| delete | " + stats.delete_count.to_string() + " |")
  lines.push("")
  report_append_count_table(
    lines,
    "Entity types",
    "Entity type",
    stats.entity_type_counts,
  )
  report_append_count_table(lines, "Actors", "Actor", stats.actor_counts)
  lines.push("## Redacted paths")
  lines.push("")
  let paths = report_unit_keys(stats.redacted_paths)
  if paths.is_empty() {
    lines.push("- (none)")
  } else {
    for path in paths {
      lines.push("- " + report_markdown_text(path))
    }
  }
  lines.join("\n")
}

///|
fn report_ledger_json(stats : ReportStats, head_hash : String) -> String {
  let fields : Map[String, Value] = Map([])
  fields.set("report", StrVal("ledger"))
  fields.set("version", IntVal(1L))
  fields.set("description", StrVal("FieldTrail ledger audit report"))
  fields.set("records", IntVal(stats.records.to_int64()))
  fields.set("first_seq", report_opt_int_value(stats.first_seq))
  fields.set("last_seq", report_opt_int_value(stats.last_seq))
  fields.set(
    "first_occurred_at",
    report_opt_string_value(stats.first_occurred_at),
  )
  fields.set(
    "last_occurred_at",
    report_opt_string_value(stats.last_occurred_at),
  )
  fields.set("head_hash", StrVal(head_hash))
  fields.set("action_counts", report_action_counts_value(stats))
  fields.set(
    "entity_type_counts",
    report_counts_value(stats.entity_type_counts),
  )
  fields.set("actor_counts", report_counts_value(stats.actor_counts))
  fields.set(
    "distinct_actor_count",
    IntVal(stats.actor_counts.length().to_int64()),
  )
  fields.set(
    "redacted_event_count",
    IntVal(stats.redacted_event_count.to_int64()),
  )
  fields.set(
    "redacted_change_count",
    IntVal(stats.redacted_change_count.to_int64()),
  )
  fields.set(
    "redacted_paths",
    report_strings_value(report_unit_keys(stats.redacted_paths)),
  )
  encode_json(ObjVal(fields))
}

///|
/// Render a deterministic ledger overview report. The event chain is
/// verified first; an invalid chain returns VerifyError and no report text.
pub fn render_ledger_report(
  events : Array[AuditEvent],
  format : ReportFormat,
) -> Result[String, VerifyError] {
  let summary = match verify(events) {
    Err(error) => return Err(error)
    Ok(summary) => summary
  }
  let stats = report_collect_stats(events)
  let text = match format {
    Markdown => report_ledger_markdown(stats, summary.head_hash)
    Json => report_ledger_json(stats, summary.head_hash)
  }
  Ok(text)
}

///|
fn report_entity_markdown(
  entity_type : String,
  entity_id : String,
  stats : ReportStats,
  replay : ReplayResult,
) -> String {
  let lines : Array[String] = []
  lines.push("# FieldTrail Entity Audit Report")
  lines.push("")
  lines.push("- Report version: 1")
  lines.push("- Entity type: " + report_markdown_text(entity_type))
  lines.push("- Entity id: " + report_markdown_text(entity_id))
  lines.push("- Matching records: " + stats.records.to_string())
  lines.push("- First seq: " + report_option_int_text(stats.first_seq))
  lines.push("- Last seq: " + report_option_int_text(stats.last_seq))
  lines.push(
    "- First occurred_at: " + report_option_string_text(stats.first_occurred_at),
  )
  lines.push(
    "- Last occurred_at: " + report_option_string_text(stats.last_occurred_at),
  )
  lines.push("- Deleted: " + report_bool_text(replay.deleted))
  lines.push("- Events applied: " + replay.events_applied.to_string())
  lines.push("- Distinct actors: " + stats.actor_counts.length().to_string())
  lines.push("- Has issues: " + report_bool_text(replay.has_issues()))
  lines.push("- Has conflicts: " + report_bool_text(replay.has_conflicts()))
  lines.push("")
  lines.push("## Action counts")
  lines.push("")
  lines.push("| Action | Count |")
  lines.push("| --- | ---: |")
  lines.push("| create | " + stats.create_count.to_string() + " |")
  lines.push("| update | " + stats.update_count.to_string() + " |")
  lines.push("| delete | " + stats.delete_count.to_string() + " |")
  lines.push("")
  report_append_count_table(lines, "Actors", "Actor", stats.actor_counts)
  lines.push("## Known fields")
  lines.push("")
  lines.push("| Path | Value |")
  lines.push("| --- | --- |")
  let known_keys : Array[String] = []
  for key, _ in replay.known_fields {
    known_keys.push(key)
  }
  ignore(report_sort_keys(known_keys))
  if known_keys.is_empty() {
    lines.push("| (none) | - |")
  } else {
    for key in known_keys {
      let value = match replay.known_fields.get(key) {
        Some(value) => value
        None => Null
      }
      lines.push(
        "| " +
        report_markdown_text(key) +
        " | " +
        report_markdown_text(encode_json(value)) +
        " |",
      )
    }
  }
  lines.push("")
  lines.push("## Known object paths")
  lines.push("")
  if replay.known_object_paths.is_empty() {
    lines.push("- (none)")
  } else {
    for path in replay.known_object_paths {
      lines.push("- " + report_markdown_text(path))
    }
  }
  lines.push("")
  lines.push("## Unknown / redacted paths")
  lines.push("")
  if replay.unknown_paths.is_empty() {
    lines.push("- (none)")
  } else {
    for path in replay.unknown_paths {
      lines.push("- " + report_markdown_text(path))
    }
  }
  lines.push("")
  lines.push("## Replay issues")
  lines.push("")
  lines.push("| Code | Seq | Path | Message |")
  lines.push("| --- | ---: | --- | --- |")
  if replay.issues.is_empty() {
    lines.push("| (none) | - | - | - |")
  } else {
    for issue in replay.issues {
      lines.push(
        "| " +
        issue.kind.code() +
        " | " +
        issue.seq.to_string() +
        " | " +
        report_markdown_text(issue.path) +
        " | " +
        report_markdown_text(issue.message) +
        " |",
      )
    }
  }
  lines.join("\n")
}

///|
fn report_entity_json(
  entity_type : String,
  entity_id : String,
  stats : ReportStats,
  replay : ReplayResult,
) -> String {
  let fields : Map[String, Value] = Map([])
  fields.set("report", StrVal("entity"))
  fields.set("version", IntVal(1L))
  fields.set("description", StrVal("FieldTrail entity audit report"))
  fields.set("entity_type", StrVal(entity_type))
  fields.set("entity_id", StrVal(entity_id))
  fields.set("records", IntVal(stats.records.to_int64()))
  fields.set("first_seq", report_opt_int_value(stats.first_seq))
  fields.set("last_seq", report_opt_int_value(stats.last_seq))
  fields.set(
    "first_occurred_at",
    report_opt_string_value(stats.first_occurred_at),
  )
  fields.set(
    "last_occurred_at",
    report_opt_string_value(stats.last_occurred_at),
  )
  fields.set("deleted", BoolVal(replay.deleted))
  fields.set("events_applied", IntVal(replay.events_applied.to_int64()))
  fields.set(
    "distinct_actor_count",
    IntVal(stats.actor_counts.length().to_int64()),
  )
  fields.set("action_counts", report_action_counts_value(stats))
  fields.set("actor_counts", report_counts_value(stats.actor_counts))
  fields.set(
    "actors",
    report_strings_value(report_count_keys(stats.actor_counts)),
  )
  fields.set("known_fields", ObjVal(replay.known_fields))
  fields.set(
    "known_object_paths",
    report_strings_value(replay.known_object_paths),
  )
  fields.set("unknown_paths", report_strings_value(replay.unknown_paths))
  fields.set("has_issues", BoolVal(replay.has_issues()))
  fields.set("has_conflicts", BoolVal(replay.has_conflicts()))
  let issue_values : Array[Value] = []
  for issue in replay.issues {
    let issue_fields : Map[String, Value] = Map([])
    issue_fields.set("code", StrVal(issue.kind.code()))
    issue_fields.set("seq", IntVal(issue.seq.to_int64()))
    issue_fields.set("path", StrVal(issue.path))
    issue_fields.set("message", StrVal(issue.message))
    issue_values.push(ObjVal(issue_fields))
  }
  fields.set("issues", ArrVal(issue_values))
  encode_json(ObjVal(fields))
}

///|
/// Render a deterministic entity audit report from replay output. Unknown or
/// redacted paths are listed only as paths and never assigned guessed values.
/// The event chain is verified first.
pub fn render_entity_report(
  events : Array[AuditEvent],
  entity_type : String,
  entity_id : String,
  format : ReportFormat,
) -> Result[String, VerifyError] {
  match verify(events) {
    Err(error) => return Err(error)
    Ok(_) => ()
  }
  let matching : Array[AuditEvent] = []
  for event in events {
    if event.entity_type == entity_type && event.entity_id == entity_id {
      matching.push(event)
    }
  }
  let stats = report_collect_stats(matching)
  let replay = replay_entity(events, entity_type, entity_id)
  let text = match format {
    Markdown => report_entity_markdown(entity_type, entity_id, stats, replay)
    Json => report_entity_json(entity_type, entity_id, stats, replay)
  }
  Ok(text)
}

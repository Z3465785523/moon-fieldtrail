///|
/// FieldTrail v0.1 end-to-end demo. It uses the same public library API that a
/// real service would call; no database or network is required.
fn run_demo() -> Unit {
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

///|
fn print_help() -> Unit {
  println("FieldTrail CLI")
  println("")
  println("用法：")
  println("  moon run cmd/main                  运行内存账本演示")
  println("  moon run cmd/main -- demo          运行内存账本演示")
  println(
    "  moon run cmd/main -- help          显示本帮助（也支持 --help / -h）",
  )
  println("  moon run cmd/main -- verify <ledger> [--checkpoint <file>]")
  println("  moon run cmd/main -- query <ledger> [options]")
  println(
    "      --entity-type <v> --entity-id <v> --actor <v> --action create|update|delete",
  )
  println(
    "      --min-seq <n> --max-seq <n> --path <pattern> --offset <n> --limit <n>",
  )
  println(
    "  moon run cmd/main -- replay <ledger> --entity-type <type> --entity-id <id>",
  )
  println("  moon run cmd/main -- report <ledger> [--format markdown|json]")
  println(
    "  moon run cmd/main -- report <ledger> --entity-type <type> --entity-id <id> [--format markdown|json]",
  )
  println("  moon run cmd/main -- checkpoint <ledger> <checkpoint-file>")
  println(
    "      拒绝检查点目标通过路径别名指向账本或覆盖已有非检查点文件",
  )
  println("  moon run cmd/main -- record <ledger> [options]")
  println(
    "      --actor <v> --action create|update|delete --entity-type <v> --entity-id <v>",
  )
  println(
    "      --occurred-at <timestamp> [--reason <text>] [--before <json-file>] [--after <json-file>]",
  )
  println(
    "      [--allow <pattern>]... [--omit <pattern>]... [--redact <pattern>]...",
  )
  println(
    "      按出现顺序应用策略规则，向账本追加一条脱敏事件",
  )
  println("      moon run cmd/main -- record --help 查看 record 详细规则")
  println("")
  println("退出码：")
  println(
    "  0  成功（合法空账本、help、demo、无匹配查询、report/checkpoint/record 成功、record NOOP）",
  )
  println(
    "  1  数据格式/链/锚点校验失败、record 遇到坏账本，或 replay 输出存在 issues",
  )
  println(
    "  2  用法错误、未知命令/选项、检查点缺失、检查点目标不安全、record 输入/文件错误或文件 I/O 失败",
  )
  println("")
  println("路径包含空格时请在命令行中给路径加引号。")
}

///|
fn usage_error(message : String) -> Unit {
  println(message)
  println("运行 moon run cmd/main -- help 查看完整用法。")
  @env.exit(2)
}

///|
async fn main {
  let args = @env.args()[1:]
  if args.is_empty() {
    run_demo()
    return
  }
  let command = args[0]
  if command == "demo" && args.length() == 1 {
    run_demo()
    return
  }
  if (command == "help" || command == "--help" || command == "-h") &&
    args.length() == 1 {
    print_help()
    return
  }
  if command == "verify" {
    cmd_verify(args)
    return
  }
  if command == "query" {
    cmd_query(args)
    return
  }
  if command == "replay" {
    cmd_replay(args)
    return
  }
  if command == "report" {
    cmd_report(args)
    return
  }
  if command == "checkpoint" {
    cmd_checkpoint(args)
    return
  }
  if command == "record" {
    cmd_record(args)
    return
  }
  usage_error("用法错误：未知命令或多余参数：" + args.join(" "))
}

///|
fn cli_value(
  args : ArrayView[String],
  index : Int32,
  option : String,
) -> String {
  if index + 1 < args.length() {
    args[index + 1]
  } else {
    println("用法错误：" + option + " 需要一个值。")
    println("运行 moon run cmd/main -- help 查看完整用法。")
    @env.exit(2)
  }
}

///|
fn parse_cli_int(text : String) -> Int32 {
  let value : Int32 = @string.from_str(text) catch {
    _ => {
      println("用法错误：无效整数：" + text)
      println("运行 moon run cmd/main -- help 查看完整用法。")
      @env.exit(2)
    }
  }
  value
}

///|
fn parse_cli_action(text : String) -> @fieldtrail.Action {
  if text == "create" {
    @fieldtrail.Create
  } else if text == "update" {
    @fieldtrail.Update
  } else if text == "delete" {
    @fieldtrail.Delete
  } else {
    println("用法错误：--action 必须是 create/update/delete。")
    println("运行 moon run cmd/main -- help 查看完整用法。")
    @env.exit(2)
  }
}

///|
fn parse_report_format(text : String) -> @fieldtrail.ReportFormat {
  if text == "markdown" {
    @fieldtrail.Markdown
  } else if text == "json" {
    @fieldtrail.Json
  } else {
    println("用法错误：--format 必须是 markdown 或 json。")
    println("运行 moon run cmd/main -- help 查看完整用法。")
    @env.exit(2)
  }
}

///|
fn require_nonempty(value : String?, flag : String) -> String {
  match value {
    Some(text) =>
      if text.is_empty() {
        println("用法错误：" + flag + " 不能为空。")
        println("运行 moon run cmd/main -- help 查看完整用法。")
        @env.exit(2)
      } else {
        text
      }
    None => {
      println("用法错误：缺少 " + flag + "。")
      println("运行 moon run cmd/main -- help 查看完整用法。")
      @env.exit(2)
    }
  }
}

///|
async fn load_ledger_or_exit(path : String) -> @fieldtrail.LoadedLedger {
  match @fieldtrail.read_ledger_file(path) {
    Ok(loaded) => loaded
    Err(@fieldtrail.Format(error)) => {
      println(
        "ERROR code=FORMAT line=\{error.line} offset=\{error.offset} message=\{error.message}",
      )
      @env.exit(1)
    }
    Err(@fieldtrail.Chain(error)) => {
      println(
        "ERROR code=\{error.code} seq=\{error.seq} message=\{error.message}",
      )
      @env.exit(1)
    }
    Err(@fieldtrail.FileIo(message)) => {
      println("ERROR code=IO message=\{message}")
      @env.exit(2)
    }
  }
}

///|
fn report_failure(error : @fieldtrail.VerifyError) -> Unit {
  println("ERROR code=\{error.code} seq=\{error.seq} message=\{error.message}")
  @env.exit(1)
}

///|
async fn cmd_verify(args : ArrayView[String]) -> Unit {
  let mut checkpoint_path : String? = None
  if args.length() == 2 {
    ()
  } else if args.length() == 4 && args[2] == "--checkpoint" {
    checkpoint_path = Some(args[3])
  } else {
    usage_error(
      "用法错误：verify 用法为 verify <ledger> [--checkpoint <file>]。",
    )
    return
  }
  let loaded = load_ledger_or_exit(args[1])
  match checkpoint_path {
    None =>
      println(
        "OK records=\{loaded.summary.records} head=\{loaded.summary.head_hash}",
      )
    Some(cp_path) => {
      let checkpoint = match @fieldtrail.read_checkpoint_file(cp_path) {
        Ok(checkpoint) => checkpoint
        Err(@fieldtrail.CheckpointFileMissing(path)) => {
          println(
            "ERROR code=CHECKPOINT_FILE_MISSING message=checkpoint file not found: \{path}",
          )
          @env.exit(2)
        }
        Err(@fieldtrail.CheckpointFileIo(message)) => {
          println("ERROR code=IO message=\{message}")
          @env.exit(2)
        }
        Err(@fieldtrail.CheckpointFormat(error)) => {
          println(
            "ERROR code=INVALID_CHECKPOINT message=\{error.code}: \{error.message}",
          )
          @env.exit(1)
        }
        Err(@fieldtrail.CheckpointTargetUnsafe(message)) => {
          println("ERROR code=UNSAFE_TARGET message=\{message}")
          @env.exit(2)
        }
      }
      match
        @fieldtrail.verify_with_checkpoint(loaded.ledger.events(), checkpoint) {
        Ok(summary) =>
          println(
            "OK records=\{summary.current_records} head=\{summary.summary.head_hash} anchored_records=\{summary.anchor_records} unanchored=\{summary.unanchored_records}",
          )
        Err(@fieldtrail.ChainError(error)) => {
          println(
            "ERROR code=\{error.code} seq=\{error.seq} message=\{error.message}",
          )
          @env.exit(1)
        }
        Err(error) => {
          println("ERROR code=\{error.code()} message=\{error.message()}")
          @env.exit(1)
        }
      }
    }
  }
}

///|
async fn cmd_query(args : ArrayView[String]) -> Unit {
  if args.length() < 2 || args[1].has_prefix("--") {
    usage_error("用法错误：query 需要 <ledger> 路径。")
    return
  }
  let ledger_path = args[1]
  let mut entity_type : String? = None
  let mut entity_id : String? = None
  let mut actor : String? = None
  let mut action : @fieldtrail.Action? = None
  let mut min_seq : Int32? = None
  let mut max_seq : Int32? = None
  let mut path_pattern : String? = None
  let mut offset = 0
  let mut limit : Int32? = None
  let mut index = 2
  while index < args.length() {
    let option = args[index]
    if option == "--entity-type" {
      entity_type = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--entity-id" {
      entity_id = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--actor" {
      actor = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--action" {
      action = Some(parse_cli_action(cli_value(args, index, option)))
      index += 2
    } else if option == "--min-seq" {
      min_seq = Some(parse_cli_int(cli_value(args, index, option)))
      index += 2
    } else if option == "--max-seq" {
      max_seq = Some(parse_cli_int(cli_value(args, index, option)))
      index += 2
    } else if option == "--path" {
      path_pattern = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--offset" {
      offset = parse_cli_int(cli_value(args, index, option))
      index += 2
    } else if option == "--limit" {
      limit = Some(parse_cli_int(cli_value(args, index, option)))
      index += 2
    } else {
      usage_error(
        "用法错误：query 未知选项或多余参数：" + option,
      )
      return
    }
  }
  let query : @fieldtrail.AuditQuery = {
    entity_type,
    entity_id,
    actor,
    action,
    min_seq,
    max_seq,
    path_pattern,
    offset,
    limit,
  }
  let empty : Array[@fieldtrail.AuditEvent] = []
  match @fieldtrail.query_events(empty, query) {
    Err(error) => {
      usage_error("用法错误：" + error.message())
      return
    }
    Ok(_) => ()
  }
  let loaded = load_ledger_or_exit(ledger_path)
  match @fieldtrail.query_events(loaded.ledger.events(), query) {
    Ok(page) => {
      let limit_text = match page.limit {
        Some(value) => value.to_string()
        None => "none"
      }
      println(
        "MATCHED total=\{page.total_matched} offset=\{page.offset} limit=\{limit_text} returned=\{page.events.length()}",
      )
      for event in page.events {
        println(@fieldtrail.encode_event(event))
      }
    }
    Err(error) => usage_error("用法错误：" + error.message())
  }
}

///|
async fn cmd_replay(args : ArrayView[String]) -> Unit {
  if args.length() < 2 || args[1].has_prefix("--") {
    usage_error("用法错误：replay 需要 <ledger> 路径。")
    return
  }
  let ledger_path = args[1]
  let mut entity_type : String? = None
  let mut entity_id : String? = None
  let mut index = 2
  while index < args.length() {
    let option = args[index]
    if option == "--entity-type" {
      entity_type = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--entity-id" {
      entity_id = Some(cli_value(args, index, option))
      index += 2
    } else {
      usage_error(
        "用法错误：replay 未知选项或多余参数：" + option,
      )
      return
    }
  }
  let entity_type = require_nonempty(entity_type, "--entity-type")
  let entity_id = require_nonempty(entity_id, "--entity-id")
  let loaded = load_ledger_or_exit(ledger_path)
  let events = loaded.ledger.events()
  let replay = @fieldtrail.replay_entity(events, entity_type, entity_id)
  match
    @fieldtrail.render_entity_report(
      events,
      entity_type,
      entity_id,
      @fieldtrail.Json,
    ) {
    Ok(text) => {
      println(text)
      if replay.has_issues() {
        @env.exit(1)
      }
    }
    Err(error) => report_failure(error)
  }
}

///|
async fn cmd_report(args : ArrayView[String]) -> Unit {
  if args.length() < 2 || args[1].has_prefix("--") {
    usage_error("用法错误：report 需要 <ledger> 路径。")
    return
  }
  let ledger_path = args[1]
  let mut format : @fieldtrail.ReportFormat = @fieldtrail.Markdown
  let mut entity_type : String? = None
  let mut entity_id : String? = None
  let mut index = 2
  while index < args.length() {
    let option = args[index]
    if option == "--format" {
      format = parse_report_format(cli_value(args, index, option))
      index += 2
    } else if option == "--entity-type" {
      entity_type = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--entity-id" {
      entity_id = Some(cli_value(args, index, option))
      index += 2
    } else {
      usage_error(
        "用法错误：report 未知选项或多余参数：" + option,
      )
      return
    }
  }
  match (entity_type, entity_id) {
    (None, None) => {
      let loaded = load_ledger_or_exit(ledger_path)
      match @fieldtrail.render_ledger_report(loaded.ledger.events(), format) {
        Ok(text) => println(text)
        Err(error) => report_failure(error)
      }
    }
    (Some(entity_type), Some(entity_id)) => {
      if entity_type.is_empty() || entity_id.is_empty() {
        usage_error(
          "用法错误：--entity-type 和 --entity-id 不能为空。",
        )
        return
      }
      let loaded = load_ledger_or_exit(ledger_path)
      match
        @fieldtrail.render_entity_report(
          loaded.ledger.events(),
          entity_type,
          entity_id,
          format,
        ) {
        Ok(text) => println(text)
        Err(error) => report_failure(error)
      }
    }
    _ =>
      usage_error(
        "用法错误：report 指定实体时必须同时提供 --entity-type 和 --entity-id。",
      )
  }
}

///|
async fn cmd_checkpoint(args : ArrayView[String]) -> Unit {
  if args.length() != 3 {
    usage_error(
      "用法错误：checkpoint 用法为 checkpoint <ledger> <checkpoint-file>。",
    )
    return
  }
  let ledger_path = args[1]
  let checkpoint_path = args[2]
  let loaded = load_ledger_or_exit(ledger_path)
  let checkpoint = match
    @fieldtrail.checkpoint_from_events(loaded.ledger.events()) {
    Ok(checkpoint) => checkpoint
    Err(error) => {
      println(
        "ERROR code=\{error.code} seq=\{error.seq} message=\{error.message}",
      )
      @env.exit(1)
    }
  }
  match
    @fieldtrail.save_checkpoint_file_for_ledger(
      checkpoint_path, checkpoint, ledger_path,
    ) {
    Ok(_) =>
      println(
        "OK records=\{checkpoint.records} seq=\{checkpoint.seq} head=\{checkpoint.head_hash} written=\{checkpoint_path}",
      )
    Err(@fieldtrail.CheckpointFormat(error)) => {
      println(
        "ERROR code=INVALID_CHECKPOINT message=\{error.code}: \{error.message}",
      )
      @env.exit(1)
    }
    Err(@fieldtrail.CheckpointTargetUnsafe(message)) => {
      println("ERROR code=UNSAFE_TARGET message=\{message}")
      @env.exit(2)
    }
    Err(error) => {
      println("ERROR code=\{error.code()} message=\{error.message()}")
      @env.exit(2)
    }
  }
}

///|
fn record_duplicate_option(value : String?, flag : String) -> Unit {
  match value {
    Some(_) =>
      usage_error("用法错误：选项 " + flag + " 不能重复出现。")
    None => ()
  }
}

///|
fn record_nonempty_option(
  args : ArrayView[String],
  index : Int32,
  option : String,
) -> String {
  let value = cli_value(args, index, option)
  if value.is_empty() {
    println("用法错误：" + option + " 不能为空。")
    println("运行 moon run cmd/main -- help 查看完整用法。")
    @env.exit(2)
  }
  value
}

///|
async fn load_record_value_or_exit(
  path : String,
  flag : String,
) -> @fieldtrail.Value {
  match @fieldtrail.read_value_file(path) {
    Ok(value) => value
    Err(@fieldtrail.ValueFileMissing(missing)) => {
      println(
        "ERROR code=INPUT_MISSING flag=\{flag} message=value file not found: \{missing}",
      )
      @env.exit(2)
    }
    Err(@fieldtrail.ValueFileIo(message)) => {
      println("ERROR code=INPUT_IO flag=\{flag} message=\{message}")
      @env.exit(2)
    }
    Err(@fieldtrail.ValueFileJson(file_path, error)) => {
      println(
        "ERROR code=INPUT_JSON flag=\{flag} path=\{file_path} offset=\{error.offset} message=\{error.message}",
      )
      @env.exit(2)
    }
  }
}

///|
fn print_record_help() -> Unit {
  println("record 用法：")
  println(
    "  moon run cmd/main -- record <ledger> --actor <v> --action create|update|delete --entity-type <v> --entity-id <v> --occurred-at <timestamp>",
  )
  println(
    "      [--reason <text>] [--before <json-file>] [--after <json-file>]",
  )
  println(
    "      [--allow <pattern>]... [--omit <pattern>]... [--redact <pattern>]...",
  )
  println("")
  println("规则：")
  println(
    "  create 只能配 --after；update 必须同时给 --before 与 --after；",
  )
  println(
    "  delete 只能配 --before；--reason 缺失省略，显式空串保存为空串。",
  )
  println(
    "  --allow/--omit/--redact 按出现顺序追加，后规则覆盖前规则，默认 Redact。",
  )
  println(
    "  成功输出 OK seq=<n> hash=<hash> path=<ledger>；无变化输出 NOOP 且不改文件。",
  )
  println("")
  println(
    "退出码：0 成功或 NOOP；1 账本格式/链错误；2 用法、输入 JSON 或 I/O 错误。",
  )
}

///|
async fn cmd_record(args : ArrayView[String]) -> Unit {
  if args.length() == 2 && (args[1] == "--help" || args[1] == "help") {
    print_record_help()
    return
  }
  if args.length() < 2 || args[1].has_prefix("--") {
    usage_error("用法错误：record 需要 <ledger> 路径。")
    return
  }
  let ledger_path = args[1]
  let mut actor : String? = None
  let mut action_text : String? = None
  let mut entity_type : String? = None
  let mut entity_id : String? = None
  let mut occurred_at : String? = None
  let mut reason : String? = None
  let mut before_path : String? = None
  let mut after_path : String? = None
  let mut policy = @fieldtrail.Policy::new()
  let mut index = 2
  while index < args.length() {
    let option = args[index]
    if option == "--actor" {
      record_duplicate_option(actor, option)
      actor = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--action" {
      record_duplicate_option(action_text, option)
      action_text = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--entity-type" {
      record_duplicate_option(entity_type, option)
      entity_type = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--entity-id" {
      record_duplicate_option(entity_id, option)
      entity_id = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--occurred-at" {
      record_duplicate_option(occurred_at, option)
      occurred_at = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--reason" {
      record_duplicate_option(reason, option)
      reason = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--before" {
      record_duplicate_option(before_path, option)
      before_path = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--after" {
      record_duplicate_option(after_path, option)
      after_path = Some(cli_value(args, index, option))
      index += 2
    } else if option == "--allow" {
      let pattern = record_nonempty_option(args, index, option)
      policy = policy.with_rule(pattern, @fieldtrail.Allow)
      index += 2
    } else if option == "--omit" {
      let pattern = record_nonempty_option(args, index, option)
      policy = policy.with_rule(pattern, @fieldtrail.Omit)
      index += 2
    } else if option == "--redact" {
      let pattern = record_nonempty_option(args, index, option)
      policy = policy.with_rule(pattern, @fieldtrail.Redact)
      index += 2
    } else {
      usage_error(
        "用法错误：record 未知选项或多余参数：" + option,
      )
      return
    }
  }
  let actor = require_nonempty(actor, "--actor")
  let action_text = require_nonempty(action_text, "--action")
  let action = parse_cli_action(action_text)
  let entity_type = require_nonempty(entity_type, "--entity-type")
  let entity_id = require_nonempty(entity_id, "--entity-id")
  let occurred_at = require_nonempty(occurred_at, "--occurred-at")
  let mut before : @fieldtrail.Value? = None
  let mut after : @fieldtrail.Value? = None
  match action {
    @fieldtrail.Create => {
      match before_path {
        Some(_) => {
          usage_error("用法错误：create 不能提供 --before。")
          return
        }
        None => ()
      }
      let path = match after_path {
        Some(path) => path
        None => {
          usage_error("用法错误：create 需要 --after <json-file>。")
          return
        }
      }
      after = Some(load_record_value_or_exit(path, "--after"))
    }
    @fieldtrail.Update => {
      let before_file = match before_path {
        Some(path) => path
        None => {
          usage_error("用法错误：update 需要 --before <json-file>。")
          return
        }
      }
      let after_file = match after_path {
        Some(path) => path
        None => {
          usage_error("用法错误：update 需要 --after <json-file>。")
          return
        }
      }
      before = Some(load_record_value_or_exit(before_file, "--before"))
      after = Some(load_record_value_or_exit(after_file, "--after"))
    }
    @fieldtrail.Delete => {
      match after_path {
        Some(_) => {
          usage_error("用法错误：delete 不能提供 --after。")
          return
        }
        None => ()
      }
      let path = match before_path {
        Some(path) => path
        None => {
          usage_error("用法错误：delete 需要 --before <json-file>。")
          return
        }
      }
      before = Some(load_record_value_or_exit(path, "--before"))
    }
  }
  let meta = @fieldtrail.AuditMeta::{
    occurred_at,
    actor,
    action,
    entity_type,
    entity_id,
    reason,
  }
  match @fieldtrail.record_to_file(ledger_path, meta, before, after, policy) {
    Ok(@fieldtrail.Recorded(event)) =>
      println("OK seq=\{event.seq} hash=\{event.hash} path=\{ledger_path}")
    Ok(@fieldtrail.NoChange) =>
      println(
        "NOOP path=\{ledger_path} action=\{action.as_str()} reason=no-changes",
      )
    Err(@fieldtrail.InvalidRecordInput(message)) =>
      usage_error("用法错误：" + message)
    Err(@fieldtrail.RecordFile(store_error)) =>
      match store_error {
        @fieldtrail.FileIo(message) => {
          println("ERROR code=IO message=\{message}")
          @env.exit(2)
        }
        @fieldtrail.Format(error) => {
          println(
            "ERROR code=FORMAT line=\{error.line} offset=\{error.offset} message=\{error.message}",
          )
          @env.exit(1)
        }
        @fieldtrail.Chain(error) => {
          println(
            "ERROR code=\{error.code} seq=\{error.seq} message=\{error.message}",
          )
          @env.exit(1)
        }
      }
  }
}

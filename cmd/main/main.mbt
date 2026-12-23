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
    "  moon run cmd/main -- verify <path> 读取 JSONL 账本并校验整条链",
  )
  println(
    "  moon run cmd/main -- help          显示本帮助（也支持 --help）",
  )
  println("")
  println("退出码：")
  println("  0  成功（包括合法空账本、help、demo）")
  println("  1  文件格式/结构/行错误或哈希链校验失败")
  println("  2  用法错误、未知命令或文件 I/O 失败")
  println("")
  println("路径包含空格时请在命令行中给路径加引号。")
}

///|
fn usage_error(message : String) -> Unit {
  println(message)
  println("用法：moon run cmd/main -- verify <path>")
  println("运行 moon run cmd/main -- help 查看完整说明。")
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
    if args.length() != 2 {
      usage_error(
        "用法错误：verify 需要且只接受一个文件路径。",
      )
    }
    let path = args[1]
    match @fieldtrail.read_ledger_file(path) {
      Ok(loaded) =>
        println(
          "OK records=\{loaded.summary.records} head=\{loaded.summary.head_hash}",
        )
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
    return
  }
  usage_error("用法错误：未知命令或多余参数：" + args.join(" "))
}

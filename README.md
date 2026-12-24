# FieldTrail

**MoonBit 原生、默认脱敏的字段级变更审计库。**

FieldTrail 比较业务记录修改前后的值，按策略决定哪些字段可以保留原值，未授权字段一律默认脱敏，最后生成带 SHA-256 哈希链的审计事件。

> 当前状态：v0.1 已完成（W1–W7）。核心库、默认脱敏、字段差异、事件编解码、JSONL 文件存储与安全续写、verify/query/replay/checkpoint/report、确定性集成属性测试，以及 CLI 的 verify/query/replay/report/checkpoint/record 工作流均已实现并验证。仍未实现：分段文件日志、数据库/Web 服务/登录鉴权/数字签名/分布式共识/法律合规认证。

## 现在能做什么

- `Value`：统一表示 Null、Bool、Int64、String、Array、Object；不引入浮点数，金额可用整数“分”或十进制字符串精确保存。
- 严格 JSON 解析：非法输入返回带字符偏移的错误，不崩溃；支持常见转义和 Unicode 代理对。
- 确定性 JSON 编码：输出紧凑、字符串转义一致、对象键排序，相同内容得到相同文本。
- 嵌套字段差异：递归比较对象，生成稳定的点路径；字段名里的 `.` 和 `\` 会被转义；数组按整体比较。
- 默认脱敏策略：`Allow`、`Redact`、`Omit` 三种规则，支持 `*`、`**` 通配，后面的规则覆盖前面的规则；没有规则时默认 `Redact`。
- 审计事件：把操作者、时间、实体、原因和脱敏后的差异组装成规范事件，计算 SHA-256，并可编码为 JSONL。
- 事件解码与 JSONL 读回：把规范事件 JSON 或 JSONL 严格还原为 `AuditEvent`，校验字段结构并保留带行号/偏移的错误；可与 `verify` 组合校验已保存记录。
- JSONL 文件存储：读取文件并严格解码、校验整条链；保存规范 JSONL；对已验证账本安全追加（同目录临时文件 + rename，拒绝在损坏链上追加，无变化为空操作，真正写入时可按需递归创建缺失父目录）；空文件是合法空账本，存储为单写者模型。
- 校验 CLI：`moon run cmd/main -- verify <ledger> [--checkpoint <file>]` 只读校验 JSONL 文件，区分合法、格式/行错误、哈希链错误、锚点错误和 I/O/用法错误，并返回明确退出码。
- CLI 工作流：`query` / `replay` / `report` / `checkpoint` 只读账本（`checkpoint` 只写检查点文件），`record` 显式向目标账本追加一条脱敏事件；支持结构化过滤分页、实体重放 JSON、账本/实体 Markdown 或 JSON 报告、锚定验证以及默认脱敏的原子续写。
- 结构化查询与分页：按实体类型/ID、操作者、动作、序号闭区间和字段路径模式（`*`/`**`）以 AND 组合过滤，支持 `offset`/`limit` 分页、`total_matched` 分页前计数、递归深拷贝和可读 `QueryError`。
- 状态重建（replay）：按实体重放已验证事件，返回已知字段、脱敏未知路径、已删除状态和冲突/问题列表；未知值不会被猜测，结果与账本隔离。
- 检查点与锚定校验：从已验证账本前缀生成轻量 `Checkpoint`，支持规范 JSON 文本与原子文件读写，以及 `verify_with_checkpoint` 检测尾部截断/回滚和锚点哈希不匹配。
- 确定性审计报告：`render_ledger_report` / `render_entity_report` 支持 Markdown 和可解析 JSON，先 `verify` 再渲染，排序/计数/转义确定且不泄露脱敏原值。
- 记录（record）：`read_value_file` 严格读取 UTF-8 JSON 值文件；`record_to_file` 校验 action/before/after 组合并复用 `append_to_file` 原子续写；CLI 支持必填元数据、可选 `--reason`、`--before`/`--after` 与按出现顺序重复的 `--allow`/`--omit`/`--redact`，默认脱敏，成功输出 `OK`，无变化输出 `NOOP` 且不改/不创建文件。
- 系统化收尾测试（W7）：确定性构造嵌套 `Value` 与长账本，覆盖 JSON 往返、diff→policy→event 编解码→verify、Redacted 哨兵不泄漏、分页/重放/报告一致性与红绿边界，不依赖真实计时阈值。
- 追加式账本：连续序号、前序哈希、历史查询、头哈希和完整性校验。
- 完整性校验：能发现局部改值、篡改元数据、改哈希、删除记录、调换顺序、断号等不一致。
- 可运行演示：`moon run cmd/main` 展示允许字段明文、敏感字段脱敏、正常链校验通过、篡改被检出。

## 快速开始

在仓库根目录运行（需要 Git 和 MoonBit 工具链）：

```powershell
moon version
moon test
moon run cmd/main
moon run cmd/main -- help
```

当前测试结果（W1–W6 原有 180 个 + 检查点路径保护 3 个 + W7 record/value-file 5 个 + 确定性集成属性 4 个）：

```text
Total tests: 192, passed: 192, failed: 0.
```

演示会创建一个 `User` 更新审计事件：`email`、`profile.level`、`status` 按白名单保留新旧值，`phone`、`profile.note` 默认脱敏。它会打印完整 JSONL 事件、校验成功结果，以及篡改 `actor` 后检出的 `HASH_MISMATCH`。

演示输出中的事件示例：

```json
{"version":1,"seq":1,"occurred_at":"2026-12-22T10:00:00Z","actor":"cs:li","action":"update","entity_type":"User","entity_id":"u-1042","reason":"手机号与等级调整","changes":[{"path":"email","kind":"changed","before":"old@example.com","after":"new@example.com"},{"path":"phone","kind":"redacted"},{"path":"profile.level","kind":"changed","before":1,"after":2},{"path":"profile.note","kind":"redacted"},{"path":"status","kind":"changed","before":"pending","after":"paid"}],"prev_hash":"0000000000000000000000000000000000000000000000000000000000000000","hash":"8f721dcbca11f87c1a50038d063c31420c38b292a6d6fe72200daccc3eafd72b"}
```

## 作为库使用

在自己的 MoonBit 包中声明依赖别名 `@fieldtrail`，例如：

```text
import {
  "Z3465785523/fieldtrail/src" @fieldtrail,
}
```

最小用法：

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
  Ok(summary) => println("校验通过，记录数=\{summary.records}")
  Err(error) => println("校验失败：\{error.code}，位置=\{error.seq}")
}
```

完整可运行示例见 `cmd/main/main.mbt`。

## 事件解码与 JSONL 读回

`parse_event_json` 读取单条规范事件 JSON，`decode_events_jsonl` 逐行读取 JSONL。JSONL 接受 LF 和 CRLF 行尾，文件末尾可以有且仅有一个结尾换行；空文本返回空数组；空行或把多个对象放在同一行都会报错并指出行号。解码只还原结构，不保证整条哈希链有效，可继续交给 `verify`：

```moonbit
let events = @fieldtrail.decode_events_jsonl(saved_jsonl).unwrap()
match @fieldtrail.verify(events) {
  Ok(summary) => println("校验通过，记录数=\{summary.records}")
  Err(error) => println("校验失败：\{error.code}，位置=\{error.seq}")
}
let event = @fieldtrail.parse_event_json(single_line).unwrap()
```

错误类型：`EventDecodeError` 给出出错字段路径 `path` 和 `message`；`EventLoadError` 区分 `JsonSyntax(JsonError)`（保留解析偏移 `offset`）与 `InvalidEvent(EventDecodeError)`，可调用 `message()`；`JsonlDecodeError` 给出从 1 开始的行号 `line`、行内偏移 `offset` 和 `message`。

## JSONL 文件存储与校验 CLI

库提供以下文件工作流（UTF-8 JSONL，每行一条规范事件）：

```moonbit
let ledger = @fieldtrail.Ledger::new()
let event = ledger.append(meta, Some(before), Some(after), policy).unwrap()
@fieldtrail.save_ledger_file("audit.jsonl", ledger).unwrap()
let loaded = @fieldtrail.read_ledger_file("audit.jsonl").unwrap()
let verified = @fieldtrail.Ledger::from_events(loaded.ledger.events()).unwrap()
let appended = @fieldtrail.append_to_file(
  "audit.jsonl", meta2, Some(before2), Some(after2), policy,
).unwrap()
```

语义约定：

- 空文件是合法空账本；读取不存在的文件返回 `FileStoreError::FileIo`；空文本也可被 `decode_events_jsonl` 还原为空数组。
- 首次保存会把账本规范 JSONL 写入文件；非空账本末尾带一个换行。写入使用同目录临时文件后 `rename` 替换目标文件，写入或替换失败时不会把旧文件当成已成功更新，并尽力清理临时文件。
- `append_to_file` 对已有文件先严格解码并 `verify`，验证通过后才计算新事件并整体原子替换写入；损坏或被篡改的文件会返回 `FileStoreError::Format` 或 `FileStoreError::Chain`，原文件内容保持不变。若目标文件不存在且父目录缺失，仅在确实产生新事件并写入时递归创建父目录；无变化时不创建目录或文件。
- 无变化或被 `Omit` 规则全部丢弃时返回 `Ok(None)`，不写文件、不改动已有字节；不存在的文件在无变化时也不会被创建。
- 文件存储按单写者设计，不支持多个进程并发写入；并发写可能互相覆盖。
- 错误类型 `FileStoreError`：`FileIo(message)`（路径/系统错误）、`Format(JsonlDecodeError)`（带行号和行内偏移）、`Chain(VerifyError)`（带 `code`/`seq`/`message`）；`Ledger::from_events` 只接受能通过现有 `verify` 的事件数组（空数组合法），否则返回 `VerifyError`。

命令行校验：

```powershell
# 运行内存演示（退出码 0）
moon run cmd/main
moon run cmd/main -- demo

# 查看用法和退出码约定（退出码 0）
moon run cmd/main -- help
moon run cmd/main -- --help

# 只读校验 JSONL 文件
moon run cmd/main -- verify audit.jsonl
moon run cmd/main -- verify "C:\path with spaces\audit.jsonl"
```

`verify` 输出与退出码约定：合法（包括空账本）输出 `OK records=<记录数> head=<最新哈希>` 并返回 0；JSON 语法/结构/行错误输出 `ERROR code=FORMAT line=<行号> offset=<偏移> message=<原因>` 并返回 1；哈希链校验失败输出 `ERROR code=<VERIFY_CODE> seq=<序号> message=<原因>` 并返回 1；缺参数、多参数、未知命令或文件 I/O 失败输出用法/`ERROR code=IO ...` 并返回 2。`verify` 只读取，不修改文件。

## 查询与分页

`AuditQuery::new()` 返回没有过滤条件、`offset = 0`、`limit = None` 的查询；可通过公开字段或结构更新设置条件：

```moonbit
let query = {
  ..@fieldtrail.AuditQuery::new(),
  actor: Some("cs:li"),
  action: Some(@fieldtrail.Update),
  min_seq: Some(1),
  max_seq: Some(100),
  path_pattern: Some("profile.**.phone"),
  offset: 0,
  limit: Some(20),
}
let page = ledger.query(query).unwrap()
// page.total_matched 是分页前的过滤总数，page.events 是当前页
let page2 = @fieldtrail.query_events(events, query).unwrap()
```

支持的过滤条件（全部可选，多个条件之间为 **AND**）：

- `entity_type`、`entity_id`、`actor`：精确字符串匹配，大小写敏感，不做模糊包含。
- `action`：精确匹配 `Create` / `Update` / `Delete`。
- `min_seq`、`max_seq`：按事件 `seq` 的闭区间过滤（包含边界）；必须为正整数，且 `min_seq <= max_seq`。
- `path_pattern`：复用 `path_matches` 的 `*`/`**` 语义，只保留至少有一条 `FieldChange` 路径匹配的事件；`Redacted(path)` 也参与匹配，空 `changes` 的事件不会匹配任何非空模式。返回事件保留完整原始 `changes` 和全部元数据，不会只截取匹配的变化。非法路径模式（如空串、空段、悬空转义）返回 `QueryError::InvalidPathPattern`。
- `offset`：默认 0，必须 `>= 0`；`limit`：`None` 表示不限制，`Some(n)` 要求 `n > 0`。

结果 `QueryPage` 包含 `total_matched`（满足过滤条件的事件总数，分页之前计数）、实际使用的 `offset`/`limit` 和分页后的 `events`。结果保持输入/账本中的顺序，不重新排序；`offset` 超过总数时返回空 `events` 且 `total_matched` 仍正确；`limit` 超出剩余数量时自然截断。查询只读，不修改账本、序号或头哈希；返回的事件数组、事件 `changes` 以及嵌套的 `ArrVal`/`ObjVal` 都是递归深拷贝，修改查询结果不影响原账本或输入 `events`。`Ledger::events()`、`history(...)`、`Ledger::from_events(...)`、`Ledger::append`/`append_redacted`、`draft_event`、`with_computed_hash`、`decode_event` 与 `append_to_file` 的公开事件边界也会做递归深拷贝，账本内部记录不与调用者共享可变 `Value` 引用。`query_events` 不替代 `verify`，它按调用者提供的已有序事件过滤，不“修复”无效链。非法 offset、limit、seq 范围或路径模式会返回带 `message()` 的 `QueryError` 变体，不会 panic。

## 状态重建（replay）

对已验证且按序号排列的事件数组，可以按实体重建当前可确定的字段状态：

```moonbit
let result = @fieldtrail.replay_entity(events, "User", "u-1")
let from_ledger = ledger.replay("User", "u-1")
let level = result.known_value("profile.level")
let unknown = result.unknown_paths
let deleted = result.deleted
let issues = result.issues
let applied = result.events_applied
```

`ReplayResult` 包含 `entity_type`、`entity_id`、`known_fields`、`known_object_paths`、`unknown_paths`、`deleted`、`issues`、`events_applied`，并提供 `known_value(path)`、`has_issues()`、`has_conflicts()`。`known_fields` 只保存叶/原子值（标量、数组、`Null` 等）；已知对象（包括空对象）的存在性单独保存在排序后的 `known_object_paths` 中。`ReplayIssue` 带 `kind`、`seq`、`path`、`message`、`expected`、`actual`，错误类别包括 `MISSING_CREATE`、`EVENT_AFTER_DELETE`、`MISSING_VALUE`、`UNKNOWN_BEFORE`、`CONFLICT`、`ADD_CONFLICT`、`REMOVE_CONFLICT`。

语义约定：

- 只处理 `entity_type` 与 `entity_id` 同时匹配的事件，其他实体完全忽略；全局 `seq` 不在本实体事件间连续是正常的。`Ledger::replay` 与自由函数 `replay_entity` 结果一致。自由函数假设调用者传入已排序、已验证的事件，不替代 `verify`。
- 已知字段使用稳定的 FieldTrail 路径：非空 `ObjVal` 会递归展平为带转义字段名的叶路径（如 `profile.level`、`profile.name`），因此先 `Added("profile", ObjVal(...))` 再 `Changed("profile.level", ...)` 会正常匹配，不会出现假冲突。空 `ObjVal` 通过对象存在性（`known_object_paths`）表示，不写入 `known_fields` 作为父条目；空对象后续新增任意深度子字段不会被旧空对象遮蔽，删除最后一个子字段后父对象仍保留为已知空对象（读取为 `ObjVal({})`）。整体替换为空对象（`Changed` 或 `Added`）也保持同样语义。`ArrVal`、标量、`Null`、空字符串、`0`、`false` 都按整体值保留，数组不按索引拆分。`known_value(path)` 可读取叶路径，也可从已知子树和已知对象路径重建对象值；若路径下存在 `unknown_paths` 的未知分支，`known_value` 只返回已知投影（不包含未知分支，可能为空对象），需结合 `unknown_paths` 判断完整性，不能把投影当作完整实际对象。
- 父路径类型一致性：向子路径写入（`Added` / `Changed`）前会检查路径上的所有**严格祖先**。祖先已是已知对象（包括空对象或由子字段推断建立的对象）或从未记录时正常继续；若祖先是已知原子值（标量、数组、`Null`、字符串、Bool 等），则记录结构冲突（`Added` 用 `ADD_CONFLICT`，`Changed` 用 `CONFLICT`），**拒绝该子路径写入并保留原原子值**，不会留下父子并存的矛盾状态。由此保证：`known_fields` 中的叶值路径不会同时出现在 `known_object_paths`，也不会成为其他已知字段或已知对象路径的祖先；`known_value(parent)` 与 `known_value(child)` 始终相容。
- `Added` 设置/整体替换路径（对象会展开并清理旧子树）；与已有已知值不同会记录 `ADD_CONFLICT` 并采用新值。`Removed` 移除路径及其子树；不再处于未知列表；若与已知值不一致记录 `REMOVE_CONFLICT`，对不存在路径记录 `MISSING_VALUE`。
- `Changed` 在当前已知值等于 `before` 时更新为 `after`；不相等时记录 `CONFLICT`（带 `seq`、`path`、`expected`/`actual`）并保留原已知值，不静默覆盖。当前路径未知时记录 `UNKNOWN_BEFORE` 并采用显式给出的 `after`；从未记录过时记录 `MISSING_VALUE` 并采用 `after`。
- `Redacted(path)` 立即清除该路径及子树的已知值并标记为未知；此前即使已知明文也不会保留，后续读取为 `None`。未知路径列表按字典序排序并去重；未知路径之后被显式 `Changed` 会变为已知并记录 `UNKNOWN_BEFORE`，被 `Removed` 后不再未知。
- 没有 CREATE 事件就出现 UPDATE/DELETE 会记录 `MISSING_CREATE`；仅删除不存在的实体也会记录问题并标记删除。DELETE 后 `deleted = true`，后续同实体事件记录 `EVENT_AFTER_DELETE` 且不再应用变化，不会静默复活。
- `events_applied` 统计匹配该实体并已处理的事件数（包括删除后产生问题的事件）。
- 查询/重放只读：不修改输入事件或账本，不重算/改写哈希，不写文件；结果中的 known 值、嵌套数组/对象和各类列表都是独立副本，修改结果不会污染源事件或账本。

## 检查点与锚定校验

`verify(events)` 只能证明当前给定的链内部自洽；如果攻击者截掉末尾若干条并保留一个合法前缀，单独的 `verify` 看不出尾部被删除，整链重写并重算哈希也可能通过。检查点是一个**独立保存**的轻量锚点，只记录已验证前缀的元数据：

```moonbit
#derive(Eq, Debug)
pub(all) struct Checkpoint {
  version : Int32   // 固定为 1
  seq : Int32       // 该前缀最后一条记录的 seq；空检查点为 0
  records : Int32   // 记录数，合法账本中 seq == records
  head_hash : String // 该记录哈希；空检查点为 genesis_hash() 的全 0
}
```

检查点不包含任何业务值、字段路径、actor、实体信息或原因，只含上述四个元数据字段。

公开 API：

```moonbit
let checkpoint = @fieldtrail.checkpoint_from_events(events)?
let same = ledger.checkpoint()?
let anchored = @fieldtrail.verify_with_checkpoint(events, checkpoint)?
let text = @fieldtrail.encode_checkpoint(checkpoint)
let parsed = @fieldtrail.parse_checkpoint(text)?
// 真实文件（async）：缺失、I/O 错误、格式错误分别报错
let loaded = @fieldtrail.read_checkpoint_file("audit.checkpoint.json")?
@fieldtrail.save_checkpoint_file("audit.checkpoint.json", checkpoint)?
// CLI/调用方推荐：同时保护账本，拒绝路径别名指向账本或覆盖非检查点文件
@fieldtrail.save_checkpoint_file_for_ledger(
  "audit.checkpoint.json", checkpoint, "audit.jsonl",
)?
```

锚定语义：

- `checkpoint_from_events(events)` 与 `Ledger::checkpoint()` 都先完整调用 `verify`，无效链返回 `VerifyError`，不会产生锚点；空账本产生 `version=1, seq=0, records=0, head_hash=genesis_hash()` 的合法空检查点。
- `verify_with_checkpoint(events, checkpoint)` 首先执行 `verify(events)`；当前链本身坏（`HASH_MISMATCH`、断号等）返回 `AnchorError::ChainError(VerifyError)`，不会用锚点错误掩盖。随后验证检查点结构，最后比较：
  - 当前记录数/末 seq 小于检查点的 `records`/`seq`：返回 `AnchorError::Rollback(anchor_seq, anchor_records, current_seq, current_records)`（`code() == "ROLLBACK"`），表示回滚或尾部截断；
  - 当前长度足够但 `seq == checkpoint.seq` 的当前事件哈希与 `head_hash` 不同：返回 `AnchorError::AnchorMismatch(seq, expected_hash, actual_hash)`（`code() == "ANCHOR_MISMATCH"`），表示分叉或改写重算；
  - 匹配则通过。`AnchoredSummary` 包含当前 `summary : VerifySummary`、`current_records`、`current_seq`、`anchor_seq`、`anchor_records`、`anchor_hash`、`unanchored_records` 和 `has_unanchored_records`。账本在旧锚点之后继续追加时旧锚点仍合法，`unanchored_records` 明确告诉调用方有多少新记录尚未锚定；直到保存新检查点前，旧锚点不保护这些新增尾部。
  - 空检查点 `seq=0` 对空账本和任意合法扩展都合法，但只代表创世起点，不代表锚定了任何具体记录（非空账本会报告全部记录为 unanchored）。
- 无效检查点结构（错误 version、负 seq/records、`seq != records`、坏 hash、空检查点非 genesis hash、解析时缺字段/未知字段/错类型/尾随垃圾等）返回 `AnchorError::InvalidCheckpoint(CheckpointError)`（`code() == "INVALID_CHECKPOINT"`）或 `CheckpointError`；错误带 `code`/`message`，可读且不包含敏感业务值。

检查点文本与文件：

- `encode_checkpoint` 输出确定性单行紧凑 JSON，字段顺序固定为 `version`、`seq`、`records`、`head_hash`，不含结尾换行，例如：`{"version":1,"seq":3,"records":3,"head_hash":"..."}`；`parse_checkpoint` 严格拒绝缺字段、多余字段、错类型、重复键、尾随垃圾、非法 version/seq/records/hash。
- `save_checkpoint_file` 验证检查点后写入 `encode_checkpoint + "\n"`，使用同目录临时文件 + `rename` 原子替换；验证或写入失败不会让调用方误以为保存成功。`save_checkpoint_file_for_ledger` 在保存前额外保护账本：解析账本与目标的真实路径（覆盖 `.`/`..`、相对/绝对路径、符号链接、空格和大小写别名）并拒绝目标指向账本；已有目标文件必须已经是合法检查点文件，否则以 `CheckpointTargetUnsafe`（`code() == "UNSAFE_TARGET"`）拒绝覆盖，不写入任何字节也不留下 `.tmp`；已有合法检查点可原子更新。`read_checkpoint_file` 区分 `CheckpointFileMissing`、`CheckpointFileIo`、`CheckpointFormat` 与 `CheckpointTargetUnsafe`。
- **更新顺序与信任边界**：应先把账本可靠保存，再保存新检查点；`append_to_file` 不会自动生成或更新检查点文件。若攻击者能同时替换账本与本地检查点，单靠本地检查点仍不能证明最新版本；检查点必须放到调用方控制的外部可信位置（例如只读存储、CI artifact、外部锚定或后续签名）才能真正保护回滚与整链改写。不要用旧检查点掩盖新增尾部未锚定的事实。

## 记录命令与 record 库 API

`record` 是唯一会向账本文件追加新事件的 CLI；它复用 `append_to_file` 的读取、校验、默认脱敏、哈希计算与“同目录临时文件 + rename”原子替换，不重新实现哈希链。

CLI 用法：

```powershell
moon run cmd/main -- record <ledger> --actor <actor> --action create|update|delete --entity-type <type> --entity-id <id> --occurred-at <timestamp> [--reason <text>] [--before <json-file>] [--after <json-file>] [--allow <pattern>]... [--omit <pattern>]... [--redact <pattern>]...
```

语义约定：

- `--actor`、`--action`、`--entity-type`、`--entity-id`、`--occurred-at` 必填且非空（动作仍只允许 create/update/delete）；`--occurred-at` 完全来自参数，不读取当前时间或随机数。`--reason` 缺失时为 `None`（规范事件省略该字段），显式 `--reason ""` 为 `Some("")` 并保存为空字符串。
- action 与 before/after 组合：`create` 必须且只能给 `--after`；`update` 必须同时给 `--before` 和 `--after`；`delete` 必须且只能给 `--before`。缺参数、多参数、空值或重复单值选项均为用法错误，退出 2。
- `--before`/`--after` 文件按 UTF-8 读取并用 `parse_json` 严格解析为 `Value`：文件缺失、读取失败、JSON 语法错误或不支持的值（如浮点数）输出清晰 `INPUT_*` 错误并退出 2，期间不写入或改动账本。
- `--allow`、`--omit`、`--redact` 可重复并**按命令行出现顺序**调用 `Policy::with_rule`，后面的规则覆盖前面的规则（例如 `--allow ** --redact secret`、`--redact * --allow email`）；没有任何规则时默认 `Redact`。`*` 匹配一个路径段，`**` 匹配零个或多个路径段。
- 策略在构造事件和计算哈希前应用，未被规则允许的原值不会出现在 stdout、账本 JSONL 或报告中；`--reason` 是调用方显式提供的审计原因，可保存。
- 成功输出稳定行 `OK seq=<seq> hash=<hash> path=<ledger>` 并退出 0；无变化或所有变化被 `Omit` 丢弃时输出 `NOOP path=<ledger> action=<action> reason=no-changes` 并退出 0，已有账本字节不变，不存在的账本文件（以及其缺失父目录）不会被创建。
- 真正写入新事件时复用 `append_to_file` 原子替换并续链；目标账本父目录缺失会递归创建。已有账本格式或哈希链损坏时退出 1，原文件保持不变，不留下 `.tmp`；用法/输入/I/O 错误退出 2。带空格的路径作为单个命令行参数传入即可。
- 单写者模型不变：record 只追加到目标账本末尾，不改写旧记录；其他命令仍只读账本（`checkpoint` 只写检查点文件）。

库级 API：

```moonbit
let value = @fieldtrail.read_value_file("after.json")?
let outcome = @fieldtrail.record_to_file(
  "audit.jsonl", meta, before, after, policy,
)?
match outcome {
  @fieldtrail.Recorded(event) => println("seq=\{event.seq} hash=\{event.hash}")
  @fieldtrail.NoChange => println("no changes")
}
```

- `read_value_file(path)` 返回 `Result[Value, ValueFileError]`；`ValueFileError` 区分 `ValueFileMissing`、`ValueFileIo` 与 `ValueFileJson(path, JsonError)`，可调用 `code()`、`message()`、`path()` 与 `is_missing()`。
- `record_to_file(path, meta, before, after, policy)` 先校验非空元数据与 action 负载形状，再调用现有 `append_to_file`；成功返回 `Recorded(event)`，无变化返回 `NoChange`；`RecordError` 区分 `InvalidRecordInput(message)` 与 `RecordFile(FileStoreError)`，不会绕过原子写入或校验链，并可调用 `code()`、`message()`、`store_error()`；`RecordOutcome::event()` 返回事件副本（NOOP 为 `None`），`is_no_change()` 判断空操作。
- 需要逐步构建请求时可用 `RecordRequest::new(...).with_meta(...).with_reason(...).with_policy(...).with_before/with_after(...)`，先调用 `validate()` 可在不触碰文件的情况下预检，再调用 `execute()` 执行；`record_to_file` 等价于创建请求并执行。策略辅助 API 包括 `PolicyRule::as_str()`、`Policy::from_rules(...)` 与 `Policy::with_rules(...)`，均保持规则数组顺序并复制输入，后规则继续覆盖前规则。

## 审计报告与 CLI 工作流

### 审计报告库（确定性）

公开函数：

```moonbit
let md = @fieldtrail.render_ledger_report(events, @fieldtrail.Markdown)?
let json = @fieldtrail.render_ledger_report(events, @fieldtrail.Json)?
let entity_md = @fieldtrail.render_entity_report(events, "User", "u-1", @fieldtrail.Markdown)?
let entity_json = @fieldtrail.render_entity_report(events, "User", "u-1", @fieldtrail.Json)?
```

- 两个函数都先完整执行 `verify(events)`；无效链直接返回 `VerifyError`，不会生成看似成功的报告。空账本/不存在实体返回稳定空报告，不 panic。
- 账本概览包含：报告版本/说明、记录总数、首尾 `seq`、首尾 `occurred_at`、`action` 的 create/update/delete 计数、实体类型计数、actor 计数与去重 actor 数、redacted 事件数/变化数及排序去重后的 redacted 路径、当前头哈希。
- 实体报告包含：实体 type/id、匹配记录数、首尾 `seq`/时间和操作计数、actor 计数/列表、`deleted`、`events_applied`、重放已知字段（仅来自 `replay_entity` 的 known 值）、已知对象路径、未知/脱敏路径、`has_issues`/`has_conflicts` 以及 issues（code/seq/path/message）。
- 确定性：不依赖当前时间/随机数/Map 遍历顺序；计数键、actor、redacted 路径、已知字段路径均按字典序输出；相同输入重复渲染得到相同字节。JSON 使用 `encode_json(Value)` 的排序对象键，可被 `parse_json` 再解析；Markdown 使用标题、列表和表格。
- Markdown 自由文本（actor、entity_id、路径、occurred_at、issue message 等）会转义 `|`、反斜杠、反引号、`#`，并把换行/制表符转成空格，防止破坏表格或注入伪标题。
- 隐私：已知字段只取重放可知值；`Redacted` 路径只列入未知路径，不赋猜测值；issue 不输出 expected/actual；报告不包含被脱敏原值、原因文本或事件里不存在的敏感数据。

### CLI 用法与退出码

退出码统一定义：

- `0`：成功（包括合法空账本、help/demo、无匹配查询、成功生成的 report、成功写入 checkpoint、record 成功写入或 NOOP）。
- `1`：数据格式/结构/行错误、哈希链校验失败、锚点校验失败、record 遇到坏账本，或 `replay` 输出的重放结果存在 issues。
- `2`：用法错误、未知命令/选项、缺失参数、检查点文件缺失、检查点目标不安全、record 输入/文件错误或文件 I/O 失败。

命令：

```powershell
moon run cmd/main                         # 原内存演示，退出 0
moon run cmd/main -- demo
moon run cmd/main -- help                 # 也支持 --help / -h，退出 0

moon run cmd/main -- verify <ledger>      # 旧行为不变：OK records=<n> head=<hash>
moon run cmd/main -- verify <ledger> --checkpoint <file>
# 成功：OK records=<n> head=<hash> anchored_records=<n> unanchored=<n>

moon run cmd/main -- query <ledger> [options]
# 选项：--entity-type <v> --entity-id <v> --actor <v> --action create|update|delete
#       --min-seq <n> --max-seq <n> --path <pattern> --offset <n> --limit <n>
# 输出第一行固定为：MATCHED total=<n> offset=<n> limit=<none|n> returned=<m>
# 之后每行一条当前页事件的 canonical JSON（encode_event）；无匹配时只有头部，退出 0。

moon run cmd/main -- replay <ledger> --entity-type <type> --entity-id <id>
# 输出与实体 JSON 报告相同结构的确定性 JSON（含 known_fields/unknown_paths/deleted/events_applied/issues）
# 有 issues 时仍打印完整 JSON，然后退出 1；正常退出 0；缺/空 type/id 退出 2。

moon run cmd/main -- report <ledger> [--format markdown|json]
moon run cmd/main -- report <ledger> --entity-type <type> --entity-id <id> [--format markdown|json]
# 默认 markdown，只打印到 stdout，不写文件；同时给 type/id。

moon run cmd/main -- checkpoint <ledger> <checkpoint-file>
# 成功：OK records=<n> seq=<n> head=<hash> written=<path>，只写检查点文件，不改账本。
# 目标通过路径别名指向账本，或已有目标不是合法检查点文件：
# ERROR code=UNSAFE_TARGET message=...，退出 2，账本与目标均不修改，不留下 .tmp。

moon run cmd/main -- record <ledger> --actor <v> --action create|update|delete --entity-type <v> --entity-id <v> --occurred-at <timestamp> [--reason <text>] [--before <json-file>] [--after <json-file>] [--allow <pattern>]... [--omit <pattern>]... [--redact <pattern>]...
# 成功：OK seq=<n> hash=<hash> path=<path>
# 无变化/全 Omit：NOOP path=<path> action=<action> reason=no-changes，退出 0，不改/不创建文件
# 用法/输入文件/JSON 错误退出 2；坏账本格式/链退出 1；旧记录字节不变。
```

细节约定：

- `query` 对账本做完整读取/校验；无效 query（非法整数、负 offset、limit<=0、min>max、非法 action、非法 path pattern）退出 2 并输出可读用法错误；文件 I/O 退出 2；账本坏退出 1。`--path` 只筛选整条事件，返回事件的完整 changes 不会被裁剪。
- `replay` 读文件并验证，坏格式/坏链退出 1，I/O 或用法错误退出 2；历史冲突不会崩溃，而是输出带 issues 的 JSON 并退出 1。
- `report` 只写 stdout；指定实体必须同时给 `--entity-type` 和 `--entity-id`，只给一个或空值退出 2；非法 format 退出 2；账本 I/O 退出 2，格式/链坏退出 1；即使实体存在 replay issues，报告仍成功生成并退出 0（问题在报告的 issues 中）。
- `checkpoint` 先从已验证账本生成检查点，再通过 `save_checkpoint_file_for_ledger` 原子保存；账本坏/格式错退出 1 且不写检查点，文件 I/O 或保存失败退出 2；检查点目标解析后指向账本（含相同路径、`.`/`..`、相对/绝对、符号链接、空格、大小写别名）或已有目标不是合法检查点文件时输出 `ERROR code=UNSAFE_TARGET ...` 并退出 2，绝不修改账本或已有非检查点文件，也不留下 `.tmp`；已有合法检查点文件允许原子更新。
- `record` 显式向目标账本追加一条脱敏事件；必填非空 `--actor`/`--action`/`--entity-type`/`--entity-id`/`--occurred-at`，`--reason` 缺失时省略、显式空串时保存为空串；action 与 before/after 规则、策略顺序、JSON 输入错误、`OK`/`NOOP` 输出和退出码见上一节。通过 `record_to_file`/`append_to_file` 原子续写，缺失父目录只在真正写入时递归创建，坏格式/坏链退出 1 且原文件不变，路径含空格按单个参数传递。
- `verify --checkpoint` 先校验账本，再读取/校验检查点并锚定：`ROLLBACK`（截断/回滚）、`ANCHOR_MISMATCH`（分叉/改写重算）、`INVALID_CHECKPOINT`（无效检查点）、链错误均退出 1；检查点文件缺失/I/O 失败退出 2；旧锚点后追加记录会正常输出 `unanchored=<n>`，不会误报为完全已锚定。
- 所有数据命令只读账本；`checkpoint` 只写检查点文件，`record` 只写目标账本文件。检查点更新顺序与信任边界见上一节：先可靠保存账本，再保存新检查点；本地检查点不能抵抗同时替换两个文件的攻击，需要外部可信锚点/签名。

真实输出示例（来自临时测试账本，节选）：

```text
$ moon run cmd/main -- query cli_valid.jsonl --entity-type User --action update --limit 1
MATCHED total=1 offset=0 limit=1 returned=1
{"version":1,"seq":2,"occurred_at":"2026-12-28T10:05:00Z","actor":"bob","action":"update","entity_type":"User","entity_id":"u-1","changes":[{"path":"profile.level","kind":"changed","before":1,"after":2},{"path":"profile.note","kind":"redacted"}],"prev_hash":"6726e79d3c9fc15a1b62b8335e849fa05237c0ded086dcd2d5ef595d847030fa","hash":"293a06d15df1b3edc3efbd59730156bd7da1702cca4c49315430ebf3127370d9"}

$ moon run cmd/main -- checkpoint cli_valid.jsonl cli_valid.checkpoint.json
OK records=5 seq=5 head=fc99c4936dafab97ca567b5bd69736efe330b1208aa9f55b2e43db01b199eba7 written=cli_valid.checkpoint.json

$ moon run cmd/main -- record record_demo.jsonl --actor alice --action create --entity-type User --entity-id u-1 --occurred-at 2026-12-29T10:00:00Z --after after.json
OK seq=1 hash=5e353b3d5365a8bccb103fbf2eb7cd39ff84ac05455a9226e9d1bdacaa4c8584 path=record_demo.jsonl

$ moon run cmd/main -- verify record_demo.jsonl
OK records=1 head=5e353b3d5365a8bccb103fbf2eb7cd39ff84ac05455a9226e9d1bdacaa4c8584

$ moon run cmd/main -- record record_demo.jsonl --actor alice --action update --entity-type User --entity-id u-1 --occurred-at 2026-12-29T10:02:00Z --before before.json --after before.json
NOOP path=record_demo.jsonl action=update reason=no-changes

$ moon run cmd/main -- verify cli_truncated.jsonl --checkpoint cli_valid.checkpoint.json
ERROR code=ROLLBACK message=rollback or truncation detected: anchor seq=5 records=5, current seq=3 records=3

$ moon run cmd/main -- report cli_valid.jsonl --entity-type User --entity-id u-1
# FieldTrail Entity Audit Report

- Report version: 1
- Entity type: User
- Entity id: u-1
- Matching records: 2
- Deleted: false
...
## Known fields

| Path | Value |
| --- | --- |
| email | "ada@example.com" |
| profile.level | 2 |

## Unknown / redacted paths

- phone
- profile.note
```

## 脱敏规则

- 一个字段路径没有任何规则匹配时，默认 **Redact（脱敏）**。
- `Allow`：保留字段路径、修改前后值、修改前值和新值。只应对确实可以留存的字段使用。
- `Redact`：事件里只留下路径和 `"kind":"redacted"`，旧值、新值都不进入事件和哈希输入。
- `Omit`：整条字段变化完全丢弃，连路径都不留。
- 规则按声明顺序匹配，**后面的规则覆盖前面的规则**。
- `*` 匹配一个路径段，`**` 匹配零个或多个路径段；字段名里的字面点写成 `\.`。
- 脱敏发生在事件构造、哈希和序列化之前；已经 `Redacted` 的变化不会被后面的 `Allow` 恢复明文。
- 如果允许的是整个对象路径且该对象作为整体被修改/新增，那么对象内容会一并保留。应优先只允许具体标量字段路径。

## 完整性模型与限制

每条事件包含：版本、连续序号、时间、操作者、动作、实体类型与 ID、可选原因、脱敏后的字段变化、`prev_hash` 和 `hash`。`hash` 是除 `hash` 字段本身外整个规范 payload 的小写十六进制 SHA-256；第一条记录的 `prev_hash` 是 64 个 `0`。

`verify` 可以发现：

- 某条事件 payload 被改但哈希没改；
- 哈希格式错误或重新计算不一致；
- 中间记录被删除、后面记录序号断裂；
- 首条记录被删除或顺序被调换；
- 追加记录的 `prev_hash` 与上一条不一致；
- 不支持的事件版本。

需要明确的边界：

- **有效前缀不能证明尾部没有被截断**。要把最新头哈希写到外部可信位置做锚定。
- 如果有人能改写全部事件并重算整条链，单靠 `verify` 无法发现；需要外部锚点或数字签名。
- `actor`、时间、原因都由调用方传入。FieldTrail 只负责记录，不证明身份真实性。
- 已脱敏的字段无法从审计事件还原原值。
- v0.1 不包含数据库、Web 服务、登录鉴权、分布式共识、数字签名或法律合规认证。

## 项目结构

```text
moon-fieldtrail/
├─ src/                    # 核心库与测试都在这里
│  ├─ fieldtrail.mbt       # Action 操作类型
│  ├─ value.mbt            # 值模型与访问器
│  ├─ json.mbt             # 确定性 JSON 编码
│  ├─ json_parser.mbt      # 严格 JSON 解析与错误位置
│  ├─ diff.mbt             # 路径转义、嵌套字段差异
│  ├─ policy.mbt           # 默认脱敏与通配规则
│  ├─ event.mbt            # 审计元数据与事件模型
│  ├─ canonical_event.mbt  # 规范事件编码与 JSONL
│  ├─ event_decoder.mbt    # 事件反向解码与 JSONL 读回
│  ├─ file_store.mbt       # JSONL 文件读取、保存与安全追加
│  ├─ path_util.mbt        # 路径拆分与缺失父目录创建
│  ├─ value_file.mbt       # JSON Value 输入文件读取与错误分类
│  ├─ record.mbt           # record_to_file 负载校验与原子追加封装
│  ├─ digest.mbt           # SHA-256
│  ├─ ledger.mbt           # 追加式账本与历史查询
│  ├─ query.mbt            # 结构化查询与分页
│  ├─ replay.mbt           # 状态重建、未知路径与冲突报告
│  ├─ checkpoint.mbt       # 检查点、锚定校验与检查点文件
│  ├─ report.mbt           # 确定性账本/实体审计报告（Markdown/JSON）
│  ├─ verify.mbt           # 哈希链完整性校验
│  └─ *_test.mbt           # 黑盒单元、record 与确定性集成属性测试
├─ cmd/main/main.mbt       # 内存演示与 verify/query/replay/report/checkpoint/record CLI
├─ moon.mod                # 模块元数据和依赖
├─ .moonbit-toolchain      # CI 固定的 MoonBit 工具链版本
├─ README.md
└─ LICENSE
```

## 已实现范围与未实现限制（W7 最终收口）

W1–W7 已全部完成并通过测试：W1 事件解码与 JSONL 读回；W2 单文件 JSONL 读取/保存/安全追加与 `verify <path>`；W3 库级结构化查询与分页；W4 库级状态重建、冲突与未知报告；W5 库级检查点、锚定校验与检查点文件；W6 确定性账本/实体审计报告（Markdown/JSON）与 CLI `query`/`replay`/`report`/`checkpoint`/`verify --checkpoint`；W7 CLI `record` 脱敏写入、`read_value_file`/`record_to_file`、确定性集成属性测试以及最终文档/接口/规模核对。

v0.1 已实现：事件模型、默认脱敏、差异、diff 事件编解码、JSONL 文件读写与安全续写、verify、query、replay、checkpoint、report、record。仍未实现：持久化 JSONL 分段文件日志、数据库/Web 服务/登录鉴权/数字签名/分布式共识/法律合规认证；文件存储仍是单写者模型，检查点需要外部可信位置才能抵抗同时替换两个文件的攻击，actor/时间/原因由调用方提供，Float 不受支持。本项目不宣称已实现上述未实现能力。

## CI 与工具链

CI 通过仓库根目录的 `.moonbit-toolchain` 固定 MoonBit 工具链版本为 `1.0.0-rc2+ca74ebe6d`（对应 `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d`），与本地验证版本一致。原因：`moonbit-community/setup-moonbit` 的 `version` 输入只接受 `latest`/`nightly`/`pre-release` 频道，直接使用 `latest` 会拉到更新编译器，而新编译器会把 `pkg.generated.mbti` 头部改写为 `// Generated file, DON'T EDIT IT`，导致 `moon fmt` 后的 `git diff --exit-code` 失败；因此 workflow 改用官方安装脚本并显式传入 `.moonbit-toolchain` 中的完整版本号。升级工具链时需同步运行 `moon info`/`moon fmt` 并提交生成接口的真实格式变化。

模块声明 `supported_targets = "+wasm+native+llvm"`：存储层使用的 `moonbitlang/core/async/fs` 在 `js` 与 `wasm-gc` 后端不提供文件 API，因此这两个后端不在支持范围内；`moon test --target all` 会对支持的 `wasm` 与 `native` 后端运行测试。

## 许可证与依赖

- 项目许可证：Apache-2.0，见 `LICENSE`。
- 第三方依赖：`gmlewis/sha256@0.18.3`，Apache-2.0，在 `moon.mod` 中声明；传递依赖为 `gmlewis/base64`。W2–W7 未引入新的第三方依赖。
- 使用 MoonBit 工具链与标准库（包括 `moonbitlang/core/async/fs`、`moonbitlang/core/async`、`moonbitlang/core/env` 等）完成 UTF-8 编码、文件 I/O、缓冲区和测试。
- 没有复制其他审计类开源项目的源代码。

仓库地址：<https://github.com/Z3465785523/moon-fieldtrail>

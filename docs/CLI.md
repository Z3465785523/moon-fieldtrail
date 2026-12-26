# FieldTrail CLI 指南

本文档说明 `moon run cmd/main` 提供的全部命令、参数、输出和退出码。库级 API 见 [API.md](API.md)，架构与安全模型见 [DESIGN.md](DESIGN.md)。

## 目录

- [退出码约定](#退出码约定)
- [help 与 demo](#help-与-demo)
- [verify](#verify)
- [query](#query)
- [replay](#replay)
- [report](#report)
- [checkpoint](#checkpoint)
- [record](#record)
- [真实输出示例](#真实输出示例)
- [常见错误](#常见错误)

## 退出码约定

| 退出码 | 含义 |
| --- | --- |
| `0` | 成功；包括合法空账本、`help`/`demo`、无匹配查询、成功生成 report、成功写入 checkpoint、record 成功写入或 `NOOP` |
| `1` | 数据格式/结构/行错误、哈希链校验失败、锚点校验失败、record 遇到坏账本，或 `replay` 输出存在 issues |
| `2` | 用法错误、未知命令/选项、缺失参数、检查点文件缺失、检查点目标不安全、record 输入/文件错误或文件 I/O 失败 |

所有数据命令除 `record` 和 `checkpoint` 的显式写入外均为只读；`checkpoint` 只写检查点文件，`record` 只写目标账本文件。路径包含空格时，将其作为单个命令行参数传入（在 shell 中加引号）。

## help 与 demo

```powershell
moon run cmd/main
moon run cmd/main -- demo
moon run cmd/main -- help
moon run cmd/main -- --help
moon run cmd/main -- -h
moon run cmd/main -- record --help
```

- 不带参数或 `demo`（且无多余参数）运行内存演示，退出 0。
- `help` / `--help` / `-h` 显示全局帮助，退出 0。
- `record --help` / `record help` 显示 record 详细规则，退出 0。
- 未知命令或多余参数输出用法错误，退出 2。

演示会创建一个 `User` 更新审计事件：`email`、`profile.level`、`status` 按白名单保留新旧值，`phone`、`profile.note` 默认脱敏。它会打印完整 JSONL 事件、校验成功结果，以及篡改 `actor` 后检出的 `HASH_MISMATCH`。

演示输出中的完整事件示例：

```json
{"version":1,"seq":1,"occurred_at":"2026-12-22T10:00:00Z","actor":"cs:li","action":"update","entity_type":"User","entity_id":"u-1042","reason":"手机号与等级调整","changes":[{"path":"email","kind":"changed","before":"old@example.com","after":"new@example.com"},{"path":"phone","kind":"redacted"},{"path":"profile.level","kind":"changed","before":1,"after":2},{"path":"profile.note","kind":"redacted"},{"path":"status","kind":"changed","before":"pending","after":"paid"}],"prev_hash":"0000000000000000000000000000000000000000000000000000000000000000","hash":"8f721dcbca11f87c1a50038d063c31420c38b292a6d6fe72200daccc3eafd72b"}
```

演示末尾的关键输出：

```text
B) Verify the intact ledger:
OK records=1 head=8f721dcbca11f87c1a50038d063c31420c38b292a6d6fe72200daccc3eafd72b
C) Verify after changing actor without re-hashing:
DETECTED code=HASH_MISMATCH seq=1
```

## verify

```powershell
moon run cmd/main -- verify <ledger>
moon run cmd/main -- verify <ledger> --checkpoint <file>
moon run cmd/main -- verify "C:\path with spaces\audit.jsonl"
```

- 无检查点：合法账本（包括空账本）输出 `OK records=<n> head=<hash>`，退出 0。
- 带 `--checkpoint`：先校验账本，再校验/读取检查点并锚定；通过时输出 `OK records=<n> head=<hash> anchored_records=<n> unanchored=<n>`，退出 0。
- JSONL 语法/结构/行错误：`ERROR code=FORMAT line=<行号> offset=<偏移> message=<原因>`，退出 1。
- 哈希链错误：`ERROR code=<VERIFY_CODE> seq=<序号> message=<原因>`，退出 1。
- 锚定错误：
  - `ROLLBACK`（尾部截断/回滚）
  - `ANCHOR_MISMATCH`（分叉/整链改写重算）
  - `INVALID_CHECKPOINT`（锚点结构无效）
  - 链本身错误优先于锚点错误
- 缺参数、多参数、未知选项或账本文件 I/O 失败输出用法/`ERROR code=FILE_IO message=...`，退出 2。
- 检查点文件缺失：`ERROR code=FILE_MISSING message=checkpoint file not found: ...`，退出 2。
- 检查点文件读取 I/O 失败：`ERROR code=FILE_IO message=...`，退出 2；检查点格式错误：`ERROR code=FORMAT message=invalid checkpoint: ...`，退出 1。
- `verify` 只读取，不修改任何文件。旧检查点后追加记录会正常输出 `unanchored=<n>`，不会误报为完全已锚定。

## query

```powershell
moon run cmd/main -- query <ledger> [options]
```

选项：

| 选项 | 说明 |
| --- | --- |
| `--entity-type <v>` | 实体类型精确匹配 |
| `--entity-id <v>` | 实体 ID 精确匹配 |
| `--actor <v>` | 操作者精确匹配 |
| `--action create\|update\|delete` | 动作精确匹配 |
| `--min-seq <n>` / `--max-seq <n>` | 序号闭区间（包含边界，正整数，`min <= max`） |
| `--path <pattern>` | 静默复用 `*`/`**` 路径匹配，只保留至少一条 `FieldChange` 路径匹配的事件 |
| `--offset <n>` | 默认 0，必须 `>= 0` |
| `--limit <n>` | 默认不限制；提供时要求 `n > 0` |

输出：

- 第一行固定为 `MATCHED total=<n> offset=<n> limit=<none|n> returned=<m>`。
- 之后每行一条当前页事件的 canonical JSON（`encode_event`）；无匹配时只有头部，退出 0。
- 查询对账本做完整读取/校验；无效 query（非法整数、负 offset、`limit<=0`、`min>max`、非法 action、非法 path pattern）退出 2 并输出可读用法错误；文件 I/O 退出 2；账本坏退出 1。
- `--path` 只筛选整条事件，返回事件的完整 `changes` 不会被裁剪。
- 查询只读，不修改账本、序号或头哈希；结果保持账本顺序。

## replay

```powershell
moon run cmd/main -- replay <ledger> --entity-type <type> --entity-id <id>
```

- 输出与实体 JSON 报告相同结构的确定性 JSON，包含 `known_fields`、`known_object_paths`、`unknown_paths`、`deleted`、`events_applied`、`issues`。
- 有 issues 时仍打印完整 JSON，然后退出 1；正常退出 0。
- 缺少或空的 `--entity-type`/`--entity-id`、未知选项退出 2。
- 账本格式/链错误退出 1；文件 I/O 退出 2。
- 未知字段不会被猜测，脱敏路径进入 `unknown_paths`。
- 删除整个对象字段不会留下幽灵 `known_object_paths`/已删除子路径；若对象仍存在但变成空对象（例如 after `{"profile":{}}`），`profile` 仍保留为已知空对象。Delete 动作后实体 `deleted=true`，当前 known/unknown 状态清空（历史 issues 保留）。

## report

```powershell
moon run cmd/main -- report <ledger> [--format markdown|json]
moon run cmd/main -- report <ledger> --entity-type <type> --entity-id <id> [--format markdown|json]
```

- 默认 `--format markdown`；支持 `markdown` 与 `json`。
- 只打印到 stdout，不写文件。
- 指定实体时必须同时给 `--entity-type` 和 `--entity-id`，只给一个或空值退出 2。
- 非法 `--format` 退出 2；账本 I/O 退出 2，格式/链坏退出 1。
- 即使实体存在 replay issues，报告仍成功生成并退出 0（问题列在报告的 `issues` 中）。
- 报告不包含被脱敏原值、原因文本或事件里不存在的敏感数据。

## checkpoint

```powershell
moon run cmd/main -- checkpoint <ledger> <checkpoint-file>
```

- 先从已验证账本生成检查点，再通过 `save_checkpoint_file_for_ledger` 保存；只写检查点文件，不改账本。
- 成功输出：`OK records=<n> seq=<n> head=<hash> written=<path>`，退出 0。
- 账本坏/格式错退出 1 且不写检查点；文件 I/O 或保存失败退出 2。
- 检查点目标解析后指向账本（含相同路径、`.`/`..`、相对/绝对、符号链接、空格、大小写别名）或已有目标不是合法检查点文件时，输出 `ERROR code=UNSAFE_TARGET message=unsafe checkpoint target: ...` 并退出 2；绝不修改账本或已有非检查点文件，也不留下 `.tmp`。
- 已有合法检查点文件允许原子更新；新增/更新使用同目录临时文件 + `rename`（未做 fsync，不能承诺断电持久性）。
- 检查点只包含元数据，不包含业务值、路径、actor、实体或原因。
- 更新顺序与信任边界：先可靠保存账本，再保存新检查点；`append_to_file`/`record` 不会自动更新检查点文件。本地检查点不能抵抗同时替换两个文件的攻击，应放到调用方控制的外部可信位置（例如只读存储、CI artifact、外部锚定或后续签名）。

## record

```powershell
moon run cmd/main -- record <ledger> --actor <actor> --action create|update|delete --entity-type <type> --entity-id <id> --occurred-at <timestamp> [--reason <text>] [--before <json-file>] [--after <json-file>] [--allow <pattern>]... [--omit <pattern>]... [--redact <pattern>]...
```

### 参数与动作形状

- `--actor`、`--action`、`--entity-type`、`--entity-id`、`--occurred-at` 必填且非空；`--action` 只允许 `create`/`update`/`delete`。
- **元数据不受 Policy 脱敏**：`--actor`、`--occurred-at`、`--entity-type`、`--entity-id`、`--reason` 始终进入事件与哈希；`--reason` 是自由文本，不得放入密码、Token 或客户隐私。
- `--occurred-at` 完全来自参数，不读取当前时间或随机数。
- `--reason` 缺失时为 `None`（规范事件省略该字段）；显式 `--reason ""` 为 `Some("")` 并保存为空字符串。
- 单值选项（元数据、`--reason`、`--before`、`--after`）重复出现是用法错误，退出 2。
- action 与 before/after 组合：

| action | `--before` | `--after` |
| --- | --- | --- |
| `create` | 不允许 | 必须提供 |
| `update` | 必须提供 | 必须提供 |
| `delete` | 必须提供 | 不允许 |

缺参数、多参数、空值或错误组合均为用法错误，输出提示并退出 2。

### JSON 输入文件

- `--before`/`--after` 文件按 UTF-8 读取并用 `parse_json` 严格解析为 `Value`。
- 文件缺失：`ERROR code=VALUE_FILE_MISSING flag=<flag> message=value file not found: <path>`，退出 2。
- 读取失败：`ERROR code=VALUE_FILE_IO flag=<flag> message=...`，退出 2。
- JSON 语法错误或不支持的值（如浮点数、嵌套深度超过 512）：`ERROR code=VALUE_FILE_JSON flag=<flag> message=invalid JSON in "<path>" at offset <n>: <reason>`，退出 2。
- 任何输入错误都发生在写入前，不会改动账本。

### 策略规则

- `--allow`、`--omit`、`--redact` 可重复，按命令行出现顺序调用 `Policy::with_rule`；后面的规则覆盖前面的规则。
- 没有任何规则时默认 `Redact`。
- `*` 匹配一个路径段，`**` 匹配零个或多个路径段；字段名里的字面点写成 `\.`，反斜杠写成 `\\`，空字段名编码为 `\0`。根标量路径 `$` 与顶层字面字段 `"$"` 共享同一路径字符串，字面 `*`/`**` 字段名不能与通配符精确区分。
- 有效决定按命令行规则顺序计算：直接命中路径的规则生效；`--redact`/`--omit` 规则还会从匹配的父路径向下继承到所有后代。`--allow` 不自动继承：`--allow profile` 只允许 `profile` 本身，不会允许 `profile.*`；允许子树必须显式写 `--allow profile.**` 或具体叶路径。
- 对象值的 `Added`/`Removed`/`Changed` 会递归展开到子字段叶路径后逐叶应用决定；父路径 `Allow` 仍不能越过子路径更具体的 `Redact`/`Omit`。例如 `--allow ** --redact profile` 会限制 `profile` 及全部后代；`--redact profile --allow profile.level` 只允许 `profile.level`、其余后代仍 `Redact`；`--omit profile --allow profile.level` 只保留 `profile.level`，其余后代连路径和值都不留；`--redact profile --allow **` 因后面的显式宽规则覆盖而允许后代，反向顺序 `--allow ** --redact profile` 则限制后代。
- 示例：`--allow ** --redact profile.note` 会保留 `profile.level` 等允许字段，只把 `profile.note` 记为 `redacted`；`--allow ** --omit profile.note` 则连 `profile.note` 路径都不留；`--redact * --allow profile.level` 让 `profile.level` 覆盖默认脱敏。
- 数组按整体原子值处理，数组内嵌对象的字段不是 FieldTrail 路径，不能按数组元素套用子路径规则；含敏感内容的数组请对数组路径整体 `Redact`/`Omit`。
- 策略在构造事件和计算哈希前应用，未被规则允许的原值不会出现在 stdout、账本 JSONL 或报告中。`Redacted(path)` 仍会保留字段路径并暴露字段存在性；如需隐藏字段名，应使用 `--omit`；元数据仍始终保存。

### 输出与文件行为

- 成功：`OK seq=<seq> hash=<hash> path=<ledger>`，退出 0。
- 无变化或所有变化被 `Omit` 丢弃：`NOOP path=<ledger> action=<action> reason=no-changes`，退出 0；已有账本字节不变，不存在的账本文件及其缺失父目录不会被创建。
- 真正写入新事件时复用 `record_to_file` → `append_to_file` 临时文件 + `rename` 替换并续链；目标账本父目录缺失会递归创建。
- 已有账本格式或哈希链损坏时退出 1，原文件保持不变，不留下 `.tmp`。
- 用法/输入/I/O 错误退出 2。
- record 只追加到目标账本末尾，不改写旧记录；文件存储仍是单写者模型，每次追加读取、校验并整体重写完整账本 O(n)，适合小/中型账本。临时文件固定为 `<path>.tmp`，未做 fsync，不能承诺断电/掉盘后的持久性。

### record 快速示例

准备 `before.json`：

```json
{"email":"old@example.com","phone":"13800138000","profile":{"level":1,"note":"private-old"},"status":"pending"}
```

准备 `after.json`：

```json
{"email":"new@example.com","phone":"13900139000","profile":{"level":2,"note":"private-new"},"status":"paid"}
```

新文件 create（默认规则全部脱敏）：

```powershell
moon run cmd/main -- record audit.jsonl --actor alice --action create --entity-type User --entity-id u-1 --occurred-at 2026-12-29T10:00:00Z --after after.json
# OK seq=1 hash=5e353b3d5365a8bccb103fbf2eb7cd39ff84ac05455a9226e9d1bdacaa4c8584 path=audit.jsonl
moon run cmd/main -- verify audit.jsonl
# OK records=1 head=5e353b3d5365a8bccb103fbf2eb7cd39ff84ac05455a9226e9d1bdacaa4c8584
```

允许部分字段的 update（`before.json` → `after.json`）：

```powershell
moon run cmd/main -- record audit.jsonl --actor alice --action update --entity-type User --entity-id u-1 --occurred-at 2026-12-29T10:01:00Z --reason "" --before before.json --after after.json --allow email --allow profile.level --allow status
# 旧记录字节保持不变，新事件 seq 连续；允许字段保存新旧值，未允许的 phone/profile.note 只有 redacted 标记
```

无变化 update：

```powershell
moon run cmd/main -- record audit.jsonl --actor alice --action update --entity-type User --entity-id u-1 --occurred-at 2026-12-29T10:02:00Z --before before.json --after before.json
# NOOP path=audit.jsonl action=update reason=no-changes
```

## 真实输出示例

来自临时测试账本的输出节选：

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

## 常见错误

| 场景 | 输出/退出码 |
| --- | --- |
| 未知命令、未知选项、缺参数 | 用法错误，退出 2 |
| 账本 JSONL 语法/结构错误 | `ERROR code=FORMAT line=... offset=...`，退出 1 |
| 哈希链断号/改值/前序哈希不匹配 | `ERROR code=<VERIFY_CODE> seq=...`，退出 1 |
| 检查点目标指向账本或已有非检查点文件 | `ERROR code=UNSAFE_TARGET message=unsafe checkpoint target: ...`，退出 2 |
| 检查点文件缺失 / I/O / 格式错误 | `FILE_MISSING`（退出 2）/ `FILE_IO`（退出 2）/ `FORMAT`（退出 1） |
| record 的 action 与 before/after 组合错误 | 用法错误，退出 2 |
| record 的 JSON 输入缺失/坏语法/浮点 | `ERROR code=VALUE_FILE_MISSING` / `VALUE_FILE_IO` / `VALUE_FILE_JSON`，退出 2 |
| 文件读取或写入 I/O 失败 | `ERROR code=FILE_IO message=...`，退出 2 |

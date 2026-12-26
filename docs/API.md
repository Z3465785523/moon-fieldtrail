# FieldTrail API 指南

本文档说明 `Z3465785523/fieldtrail/src` 提供的库级 API。CLI 用法见 [CLI.md](CLI.md)，设计原理与安全边界见 [DESIGN.md](DESIGN.md)。

## 目录

- [导入与约定](#导入与约定)
- [Value 与 JSON](#value-与-json)
- [差异与路径](#差异与路径)
- [策略 Policy](#策略-policy)
- [审计事件与编解码](#审计事件与编解码)
- [Ledger 内存账本](#ledger-内存账本)
- [JSONL 文件存储](#jsonl-文件存储)
- [查询与分页](#查询与分页)
- [状态重建 replay](#状态重建-replay)
- [检查点与锚定](#检查点与锚定)
- [审计报告](#审计报告)
- [record 记录 API](#record-记录-api)
- [摘要与错误辅助](#摘要与错误辅助)

## 导入与约定

在自己的 MoonBit 包中声明依赖别名 `@fieldtrail`：

```text
import {
  "Z3465785523/fieldtrail/src" @fieldtrail,
}
```

- 公开函数默认不修改输入；事件、`Value`、查询/重放结果等公开边界做递归深拷贝，避免调用方与账本共享可变数据。
- 需要异步文件 I/O 的函数标记为 `async fn`。
- 使用 `Result[T, E]` 表示可恢复错误；错误类型提供 `code()`/`message()` 等辅助方法，不通过 `null` 或 `-1` 表示失败。
- `Value` 不包含浮点数；金额可用整数“分”或十进制字符串精确保存。

## Value 与 JSON

`Value` 是 JSON 兼容的数据模型：

```moonbit
#derive(Eq, Debug)
pub(all) enum Value {
  Null
  BoolVal(Bool)
  IntVal(Int64)
  StrVal(String)
  ArrVal(Array[Value])
  ObjVal(Map[String, Value])
}
```

访问器：

```moonbit
value.kind()        // "null" / "bool" / "int" / "string" / "array" / "object"
value.is_scalar()   // 数组和对象为 false，其余为 true
value.as_bool()     // Bool?
value.as_int()      // Int64?
value.as_string()   // String?
value.as_array()    // Array[Value]?
value.as_object()   // Map[String, Value]?
value.field(key)    // 顶层对象字段，缺失或非对象返回 None
```

JSON 函数：

```moonbit
let value : @fieldtrail.Value = @fieldtrail.parse_json(text)?
let text : String = @fieldtrail.encode_json(value)
```

- `parse_json` 严格解析 JSON，拒绝语法错误、尾随垃圾、重复键等，错误为 `JsonError { offset : Int32, message : String }`，包含字符偏移。
- 嵌套容器（数组/对象）深度上限为 512；超过时返回带偏移的 `JsonError`（消息含 `nesting depth`），不会发生栈溢出。
- 支持常见转义和 Unicode 代理对。
- `encode_json` 输出确定性紧凑 JSON：字符串转义一致、对象键排序、相同内容得到相同文本。
- 不支持浮点数；解析浮点输入会返回 `JsonError`。

## 差异与路径

字段变化类型：

```moonbit
#derive(Eq, Debug)
pub(all) enum FieldChange {
  Added(String, Value)
  Removed(String, Value)
  Changed(String, Value, Value)
  Redacted(String)
}
```

方法：`change.kind()` 返回 `"added"`/`"removed"`/`"changed"`/`"redacted"`，`change.path()` 返回路径。

主要函数：

```moonbit
let changes = @fieldtrail.diff_values(before, after)
let raw = @fieldtrail.raw_changes_for(@fieldtrail.Update, Some(before), Some(after))
```

路径辅助与匹配：

```moonbit
let escaped = @fieldtrail.escape_path_segment(segment)
let joined = @fieldtrail.append_path(prefix, segment)
let parts : Array[String]? = @fieldtrail.split_path(path)
let matched = @fieldtrail.path_matches(pattern, path)
```

- 嵌套对象递归比较，生成稳定的点路径；字段名里的 `.` 和 `\` 会被转义，空字段名编码为 `\0`；数组按整体比较，不按索引拆分。根标量使用 `$` 作为哨兵路径，顶层字面字段 `"$"` 与该哨兵共享同一路径字符串；字面 `*`/`**` 字段名不能与通配符模式精确区分，配置策略时应避免宽泛允许这些路径。
- `raw_changes_for(Create, None, Some(value))` 遍历对象叶子为 `Added`；`Delete` 类似生成 `Removed`；`Update` 使用 `diff_values`；其他组合返回空数组。
- `path_matches` 支持 `*`（一个路径段）与 `**`（零个或多个路径段）；它是纯 glob 匹配，不包含 Policy 的父路径 `Redact`/`Omit` 继承语义（query 的 `--path` 也使用该纯 glob 语义）；非法或空路径/模式不匹配任何路径。

## 策略 Policy

```moonbit
#derive(Eq, Debug)
pub(all) enum PolicyRule {
  Allow
  Redact
  Omit
}
```

规则方法：

```moonbit
@fieldtrail.PolicyRule::Allow.as_str()  // "allow" / "redact" / "omit"
```

策略构造与应用：

```moonbit
let policy = @fieldtrail.Policy::new()
  .with_rule("email", @fieldtrail.Allow)
  .with_rule("profile.level", @fieldtrail.Allow)
  .with_rule("**", @fieldtrail.Redact)

let rules = @fieldtrail.Policy::from_rules([
  ("email", @fieldtrail.Allow),
  ("**", @fieldtrail.Redact),
])
let extended = policy.with_rules(rules)
let decision = policy.decision_for("profile.level")
let applied = policy.apply(changes)
// 或者：@fieldtrail.apply_policy(changes, policy)
```

语义：

- 没有任何规则匹配时默认 `Redact`（默认拒绝）。
- 规则按声明/加入顺序计算有效决定，后面的适用规则覆盖前面的规则。
- 直接命中路径的规则按类型生效；此外，`Redact`/`Omit` 规则若模式匹配路径的任一严格祖先，也会作为该路径的候选决定（向所有后代继承）。`Allow` 不继承：`profile Allow` 只允许精确路径 `profile`，不会自动允许 `profile.*`；要允许子树必须显式写 `profile.**` 或具体叶路径。
- `Policy::decision_for(path)` 返回上述有效决定（含祖先限制继承）；`path_matches(pattern, path)` 仍是纯 glob 匹配，不包含 Policy 继承语义，query 的 `--path` 也继续使用纯 glob。
- `Allow` 保留原值；`Redact` 只留下路径和 `"kind":"redacted"`；`Omit` 整条丢弃。
- 脱敏发生在事件构造、哈希和序列化之前；已经 `Redacted` 的变化不会被后面的 `Allow` 恢复明文。
- 示例：`** Allow` + `profile Redact` 会限制 `profile` 及全部后代；`profile Redact` + `profile.level Allow` 只允许 `profile.level`，其余后代仍 `Redact`；`profile Omit` + `profile.level Allow` 只保留 `profile.level`，其余后代连路径都不留；`profile Redact` + `** Allow` 因后规则显式覆盖而允许后代（与 `** Allow` + `profile Redact` 顺序相反）。
- 包含非空对象的 `Added`/`Removed`/`Changed` 会在策略层递归展开到子字段叶路径（对象键按字典序），每个叶路径调用 `decision_for`；父路径 `Allow` 仍不能越过子路径更具体的 `Redact`/`Omit`，而父路径 `Redact`/`Omit` 按继承语义限制所有后代。对象/空对象/数组/Null/标量的新增、删除和类型转换都遵循同一规则。
- 对象与标量/数组/Null 之间的 Update 转换会拆成旧对象叶变化、新对象叶变化和一个父路径原子变化：旧对象侧为 `Changed(path, {}, newScalar)` 时，before 是空对象占位（表示已移除子字段之后的父容器），不会携带被脱敏的旧值。
- 非空对象整体删除（Update 删除整个字段或 Delete 动作中的嵌套对象）在子叶变化之后追加无秘密的父容器移除标记：父路径 `Allow` 生成 `Removed(path, ObjVal({}))`，父路径 `Redact` 生成 `Redacted(path)`，父路径 `Omit` 不生成。标记不携带任何旧值或敏感明文，用于让 replay 区分“整个父字段被删除”与“父对象仍存在但子字段清空（合法空对象）”。
- replay 将 `Removed(path, ObjVal({}))` 视为容器移除标记并清理该路径子树，而不是把剩余已知投影当作精确值比较；当策略中途改为 `Omit` 某些子字段、旧重放状态仍记得这些字段时，不会产生虚假的 `REMOVE_CONFLICT`，`has_issues()` 保持 `false`。`Omit` 仍不会在事件中留下被隐藏的路径或值。
- 空对象和数组是原子值：路径规则作用于其自身路径；数组内部对象字段不是 FieldTrail 路径，不能按 `arr.*`/`arr.note` 拆分，含敏感数组请对数组路径整体 `Redact`/`Omit`。
- **元数据永远不受 Policy 脱敏**：`actor`、`occurred_at`、`entity_type`、`entity_id`、`reason` 始终进入事件与哈希；`reason` 不得含密码、Token 或客户隐私。`Redacted(path)` 保留字段路径，会暴露字段存在性；需隐藏字段名应在写入前使用 `Omit`。
- `apply_policy` 直接调用也会递归展开对象并保证子规则生效；输入中已为 `Redacted` 的变化不会被 `Allow` 恢复。
- `Policy::from_rules` 与 `Policy::with_rules` 复制输入数组并保持顺序，调用方后续修改数组不会改变策略。

## 审计事件与编解码

基础类型：

```moonbit
#derive(Eq, Debug)
pub(all) enum Action {
  Create
  Update
  Delete
}

#derive(Eq, Debug)
pub(all) struct AuditMeta {
  occurred_at : String
  actor : String
  action : Action
  entity_type : String
  entity_id : String
  reason : String?
}

#derive(Eq, Debug)
pub(all) struct AuditEvent {
  version : Int32
  seq : Int32
  occurred_at : String
  actor : String
  action : Action
  entity_type : String
  entity_id : String
  reason : String?
  changes : Array[FieldChange]
  prev_hash : String
  hash : String
}
```

构造与摘要：

```moonbit
let draft = @fieldtrail.draft_event(meta, 1, @fieldtrail.genesis_hash(), changes)
let sealed = @fieldtrail.with_computed_hash(draft)
let hash = @fieldtrail.compute_event_hash(sealed)
let hex = @fieldtrail.sha256_hex("text")
let genesis = @fieldtrail.genesis_hash()
```

`Action::as_str()` 返回 `"create"`/`"update"`/`"delete"`。`genesis_hash()` 是 64 个 `0`。

事件编码与解码：

```moonbit
let line = @fieldtrail.encode_event(event)
let payload = @fieldtrail.encode_event_payload(event)
let jsonl = @fieldtrail.events_to_jsonl(events)
let event = @fieldtrail.parse_event_json(line)?
let decoded = @fieldtrail.decode_event(json_value)?
let events = @fieldtrail.decode_events_jsonl(jsonl)?
```

错误类型：

- `EventDecodeError`：`path` + `message`，指出结构错误字段路径。
- `EventLoadError`：`JsonSyntax(JsonError)`（保留解析偏移）与 `InvalidEvent(EventDecodeError)`，提供 `message()`。
- `JsonlDecodeError`：从 1 开始的 `line`、行内偏移 `offset`、`message`。

JSONL 约定：

- 接受 LF 和 CRLF 行尾；文件末尾可以有且仅有一个结尾换行；空文本返回空数组。
- 空行或把多个对象放在同一行都会报错并指出行号。
- 解码只还原结构，不保证整条哈希链有效；需要继续交给 `verify`。
- 规范事件 JSON 的 `reason` 缺失时省略，不编码为 `null`。

## Ledger 内存账本

```moonbit
let ledger = @fieldtrail.Ledger::new()
let event : AuditEvent? = ledger.append(meta, Some(before), Some(after), policy)
let event2 : AuditEvent? = ledger.append_redacted(meta, changes)
let events = ledger.events()
let count = ledger.record_count()
let head = ledger.head_hash()
let history = ledger.history("User", "u-1")
let page = ledger.query(query)
let replay = ledger.replay("User", "u-1")
let checkpoint = ledger.checkpoint()
let summary = ledger.verify()
let jsonl = ledger.to_jsonl()
```

- `Ledger::append` 计算原始变化、应用策略、生成事件并计算哈希；没有变化时返回 `None`（不分配 seq、不改变头哈希）。该兼容 API 要求合法的 action/before/after 形状；非法组合也会返回 `None`，新代码应使用 `Ledger::try_append(meta, before, after, policy) -> Result[AuditEvent?, AppendError]`。
- `Ledger::try_append` 先执行共享的 `validate_action_payload(action, before, after)`：非法组合返回 `AppendError::InvalidActionPayload(message)`，合法无变化返回 `Ok(None)`，合法写入返回 `Ok(Some(event))`；账本不变。
- `append_redacted` 接受调用方已脱敏的变化；空列表为 no-op。非空对象 payload 因无法携带逐子字段策略决策会 fail-closed 为路径级 `Redacted(path)`；标量、数组和空对象保持原样。
- `Ledger::from_events(events)` 先执行 `verify`，只接受有效链（空数组合法），否则返回 `VerifyError`。
- `AppendError` 提供 `code()`（`INVALID_ACTION_PAYLOAD` 或底层 `FileStoreError::code()`）、`message()`、`store_error()`。
- `Ledger::events()`、`history(...)`、`from_events(...)`、`append`/`append_redacted`、`draft_event`、`with_computed_hash`、`decode_event`、`append_to_file` 的公开事件边界做递归深拷贝。
- 自由函数 `verify(events)` 返回 `Result[VerifySummary, VerifyError]`；`VerifySummary { records, head_hash }`；`VerifyError { code, seq, message }`。

## JSONL 文件存储

```moonbit
@fieldtrail.save_ledger_file("audit.jsonl", ledger)?
let loaded = @fieldtrail.read_ledger_file("audit.jsonl")?
let verified = @fieldtrail.Ledger::from_events(loaded.ledger.events())?
let appended = @fieldtrail.append_to_file(
  "audit.jsonl", meta, Some(before), Some(after), policy,
)?
```

- `LoadedLedger { ledger : Ledger, summary : VerifySummary }`。
- UTF-8 JSONL，每行一条规范事件；非空账本末尾带一个换行。
- 空文件是合法空账本；读取不存在的文件返回 `FileStoreError::FileIo`。
- `save_ledger_file` 与 `append_to_file` 使用同目录临时文件 + `rename` 原子替换，失败时不会把旧文件当成已成功更新，并尽力清理临时文件。
- `append_to_file` 对已有文件先严格解码并 `verify`，验证通过后才计算新事件并整体原子替换写入；损坏或被篡改的文件返回 `FileStoreError::Format` / `FileStoreError::Chain`，原文件内容保持不变。该兼容 API 对非法 action 形状也表现为 no-op；新代码应使用 `try_append_to_file(path, meta, before, after, policy) -> Result[AuditEvent?, AppendError]`，它会在读取或触碰文件前校验 action payload，非法输入返回 `InvalidActionPayload`，合法无变化返回 `Ok(None)`，缺失文件不会被创建。
- 若目标文件不存在且父目录缺失，仅在确实产生新事件并写入时递归创建父目录；无变化时不创建目录或文件。
- 无变化或被 `Omit` 全部丢弃时返回 `Ok(None)`，不写文件、不改动已有字节；不存在的文件在无变化时也不会被创建。
- 文件存储按单写者设计，不支持多进程并发写入；并发写可能互相覆盖。`append_to_file` 每次读取、解码、校验、深拷贝并整体重写完整文件，时间/空间成本随记录数 O(n) 增长，适合小/中型账本。
- 保存/追加使用同目录临时文件 `<path>.tmp` + `rename`，只保证模型内不暴露半写入目标并保护失败时的旧文件；未显式执行 fsync/目录 fsync，不能承诺断电或掉盘后的持久性；固定临时文件名也依赖单写者假设，异常退出可能留下 `.tmp`。
- `FileStoreError`：`FileIo(message)`、`Format(JsonlDecodeError)`、`Chain(VerifyError)`，提供 `code()` 与 `message()`；`code()` 返回 `FILE_IO`、`FORMAT` 或底层 verify 错误码（如 `HASH_MISMATCH`）。

## 查询与分页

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
let page = ledger.query(query)?
let page2 = @fieldtrail.query_events(events, query)?
```

`AuditQuery` 字段全部可选（`offset` 默认 0，`limit` 默认 `None`），多个过滤条件为 AND：

- `entity_type`、`entity_id`、`actor`：精确字符串匹配，大小写敏感，不做模糊包含。
- `action`：精确匹配 `Create` / `Update` / `Delete`。
- `min_seq`、`max_seq`：按 `seq` 闭区间过滤；必须为正整数且 `min_seq <= max_seq`。
- `path_pattern`：复用 `path_matches` 的 `*`/`**` 语义，只保留至少有一条 `FieldChange` 路径匹配的事件；`Redacted(path)` 也参与匹配，空 `changes` 的事件不匹配任何非空模式。返回事件保留完整原始 `changes` 和全部元数据，不只截取匹配的变化。非法路径模式返回 `QueryError::InvalidPathPattern`。
- `offset`：默认 0，必须 `>= 0`；`limit`：`None` 不限，`Some(n)` 要求 `n > 0`。

`QueryPage` 包含 `total_matched`（满足条件的总数，分页前计数）、`offset`、`limit`、`events`。结果保持输入/账本顺序；`offset` 超过总数返回空 `events` 但 `total_matched` 仍正确；`limit` 超出剩余数量自然截断。

- 查询只读，不修改账本、序号或头哈希；返回事件及嵌套 `Value` 为递归深拷贝。
- `query_events` 不替代 `verify`，按调用方提供的已有序事件过滤，不“修复”无效链。
- 非法 offset、limit、seq 范围或路径模式返回 `QueryError` 变体，提供 `message()`，不会 panic。

## 状态重建 replay

```moonbit
let result = @fieldtrail.replay_entity(events, "User", "u-1")
let from_ledger = ledger.replay("User", "u-1")
let level = result.known_value("profile.level")
let unknown = result.unknown_paths
let deleted = result.deleted
let issues = result.issues
let applied = result.events_applied
```

`ReplayResult` 包含 `entity_type`、`entity_id`、`known_fields`、`known_object_paths`、`unknown_paths`、`deleted`、`issues`、`events_applied`，并提供 `known_value(path)`、`has_issues()`、`has_conflicts()`。`ReplayIssue` 包含 `kind`、`seq`、`path`、`message`、`expected`、`actual`。`ReplayIssueKind` 包括 `MissingCreate`、`EventAfterDelete`、`MissingValue`、`UnknownBefore`、`Conflict`、`AddConflict`、`RemoveConflict`，`code()` 返回对应错误码。

语义：

- 只处理 `entity_type` 与 `entity_id` 同时匹配的事件；全局 `seq` 在本实体事件间不连续是正常的。`Ledger::replay` 与 `replay_entity` 结果一致；自由函数假设调用方传入已排序、已验证的事件，不替代 `verify`。
- `known_fields` 只保存叶/原子值；已知对象（包括空对象）的存在性保存在排序后的 `known_object_paths` 中。
- 非空 `ObjVal` 递归展平为带转义字段名的叶路径；空 `ObjVal` 通过对象存在性表示；空对象后续新增子字段不被旧空对象遮蔽。仅删除对象中的最后一个子字段（对象字段仍存在，例如 after `{"profile":{}}`）时，父对象仍保留为已知空对象（读取为 `ObjVal({})`，进入 `known_object_paths`）。
- 应用策略后的事件若包含 `Removed(path, ObjVal({}))` 容器移除标记，replay 会清理该路径及其子树的 known/known_objects/unknown；因此整对象字段删除不会留下幽灵 `known_object_paths`，被删除的 Redact 子路径也不会继续留在当前 `unknown_paths`。
- `ArrVal`、标量、`Null`、空字符串、`0`、`false` 按整体值保留，数组不按索引拆分。
- `known_value(path)` 可读取叶路径，也可从已知子树和已知对象路径重建对象值；若路径下存在 `unknown_paths` 的未知分支，`known_value` 只返回已知投影（不包含未知分支，可能为空对象），需结合 `unknown_paths` 判断完整性。
- 父路径类型一致性：向子路径写入（`Added`/`Changed`）前检查所有严格祖先。祖先已是已知对象或从未记录时继续；若祖先是已知原子值，则记录结构冲突（`Added` 用 `ADD_CONFLICT`，`Changed` 用 `CONFLICT`），拒绝该子路径写入并保留原原子值。
- `Added` 设置/整体替换路径；与已有已知值不同记录 `ADD_CONFLICT` 并采用新值。`Removed` 移除路径及子树；不再处于未知列表；与已知值不一致记录 `REMOVE_CONFLICT`，对不存在路径记录 `MISSING_VALUE`。
- `Changed` 在当前已知值等于 `before` 时更新为 `after`；不相等记录 `CONFLICT`（带 `seq`、`path`、`expected`/`actual`）并保留原已知值。当前路径未知时记录 `UNKNOWN_BEFORE` 并采用显式 `after`；从未记录过记录 `MISSING_VALUE` 并采用 `after`。
- `Redacted(path)` 立即清除该路径及子树的已知值并标记为未知；此前已知明文也不会保留，后续读取为 `None`。未知路径列表按字典序排序去重；未知路径之后显式 `Changed` 会变为已知并记录 `UNKNOWN_BEFORE`，`Removed` 后不再未知。
- 没有 CREATE 事件就出现 UPDATE/DELETE 记录 `MISSING_CREATE`；仅删除不存在的实体也会记录问题并标记删除。DELETE 后 `deleted = true`，并清空当前 `known_fields`、`known_object_paths` 与 `unknown_paths`（历史 issues 保留）；后续同实体事件记录 `EVENT_AFTER_DELETE` 且不再应用变化，不会静默复活。
- `events_applied` 统计匹配该实体并已处理的事件数（包括删除后产生问题的事件）。
- 查询/重放只读：不修改输入事件或账本，不重算/改写哈希，不写文件；结果中的 known 值、嵌套数组/对象和列表都是独立副本。

## 检查点与锚定

```moonbit
#derive(Eq, Debug)
pub(all) struct Checkpoint {
  version : Int32    // 固定为 1
  seq : Int32        // 前缀最后一条记录的 seq；空检查点为 0
  records : Int32    // 记录数；合法账本中 seq == records
  head_hash : String // 该记录哈希；空检查点为 genesis_hash()
}
```

检查点不包含任何业务值、字段路径、actor、实体信息或原因。

API：

```moonbit
let checkpoint = @fieldtrail.checkpoint_from_events(events)?
let same = ledger.checkpoint()?
let anchored = @fieldtrail.verify_with_checkpoint(events, checkpoint)?
let text = @fieldtrail.encode_checkpoint(checkpoint)
let parsed = @fieldtrail.parse_checkpoint(text)?
let loaded = @fieldtrail.read_checkpoint_file("audit.checkpoint.json")?
@fieldtrail.save_checkpoint_file("audit.checkpoint.json", checkpoint)?
@fieldtrail.save_checkpoint_file_for_ledger(
  "audit.checkpoint.json", checkpoint, "audit.jsonl",
)?
```

语义：

- `checkpoint_from_events` 与 `Ledger::checkpoint` 先完整 `verify`；无效链返回 `VerifyError`。空账本产生 `version=1, seq=0, records=0, head_hash=genesis_hash()` 的合法空检查点。
- `verify_with_checkpoint(events, checkpoint)` 首先执行 `verify(events)`；链错误返回 `AnchorError::ChainError(VerifyError)`，不会被锚点错误掩盖。随后验证检查点结构，再比较：
  - 当前记录数/末 seq 小于检查点：`AnchorError::Rollback(anchor_seq, anchor_records, current_seq, current_records)`（`code() == "ROLLBACK"`）。
  - 当前长度足够但 `seq == checkpoint.seq` 的事件哈希与 `head_hash` 不同：`AnchorError::AnchorMismatch(seq, expected_hash, actual_hash)`（`code() == "ANCHOR_MISMATCH"`）。
  - 匹配则通过。`AnchoredSummary` 包含 `summary : VerifySummary`、`current_records`、`current_seq`、`anchor_seq`、`anchor_records`、`anchor_hash`、`unanchored_records`、`has_unanchored_records`。账本在旧锚点后继续追加时旧锚点仍合法，`unanchored_records` 告知尚未锚定的新记录数。
  - 空检查点 `seq=0` 对空账本和任意合法扩展合法，但只代表创世起点，不代表锚定了具体记录。
- 无效检查点结构（错误 version、负 seq/records、`seq != records`、坏 hash、空检查点非 genesis hash、解析缺字段/未知字段/错类型/尾随垃圾等）返回 `AnchorError::InvalidCheckpoint(CheckpointError)`（`code() == "INVALID_CHECKPOINT"`）或 `CheckpointError`；错误带 `code`/`message`，不含敏感业务值。
- `encode_checkpoint` 输出确定性单行紧凑 JSON，固定字段顺序 `version`、`seq`、`records`、`head_hash`，无结尾换行；`parse_checkpoint` 严格拒绝缺字段、多余字段、错类型、重复键、尾随垃圾、非法字段。
- `save_checkpoint_file` 验证后写入 `encode_checkpoint + "\n"`，同目录临时文件 + `rename` 原子替换。
- `save_checkpoint_file_for_ledger` 额外保护账本：解析账本与目标真实路径（覆盖 `.`/`..`、相对/绝对路径、符号链接、空格和大小写别名）并拒绝目标指向账本；已有目标必须已经是合法检查点文件，否则返回 `CheckpointTargetUnsafe`（`code() == "UNSAFE_TARGET"`）且不写字节、不留 `.tmp`；已有合法检查点可原子更新。
- `read_checkpoint_file` 只返回 `CheckpointFileMissing`、`CheckpointFileIo` 与 `CheckpointFormat`；`CheckpointTargetUnsafe`（`code() == "UNSAFE_TARGET"`）只由 `save_checkpoint_file_for_ledger` 返回。
- 更新顺序：先可靠保存账本，再保存新检查点；`append_to_file`/`record` 不自动生成或更新检查点。本地检查点不能抵抗同时替换两个文件的攻击，需要外部可信位置。

## 审计报告

```moonbit
let md = @fieldtrail.render_ledger_report(events, @fieldtrail.Markdown)?
let json = @fieldtrail.render_ledger_report(events, @fieldtrail.Json)?
let entity_md = @fieldtrail.render_entity_report(events, "User", "u-1", @fieldtrail.Markdown)?
let entity_json = @fieldtrail.render_entity_report(events, "User", "u-1", @fieldtrail.Json)?
```

- 两个函数先完整 `verify(events)`；无效链返回 `VerifyError`。空账本/不存在实体返回稳定空报告，不 panic。
- 账本概览包含报告版本/说明、记录总数、首尾 `seq`、首尾 `occurred_at`、动作计数、实体类型计数、actor 计数与去重数、redacted 事件/变化数及排序去重 redacted 路径、当前头哈希。
- 实体报告包含实体 type/id、匹配记录数、首尾 `seq`/时间与操作计数、actor 计数/列表、`deleted`、`events_applied`、重放已知字段、已知对象路径、未知/脱敏路径、`has_issues`/`has_conflicts` 以及 issues（code/seq/path/message）。
- 确定性：不依赖当前时间/随机数/Map 遍历顺序；计数键、actor、redacted 路径、已知字段路径按字典序输出；相同输入重复渲染得到相同字节。JSON 使用 `encode_json(Value)` 的排序对象键，可被 `parse_json` 再解析；Markdown 使用标题、列表和表格。
- Markdown 自由文本（actor、entity_id、路径、occurred_at、issue message 等）会转义 `|`、反斜杠、反引号、`#`，换行/制表符转成空格，防止破坏表格或注入伪标题。
- 隐私：已知字段只取重放可知值；`Redacted` 路径只列入未知路径，不赋猜测值；issue 不输出 expected/actual；报告不包含被脱敏原值、原因文本或事件里不存在的敏感数据。

## record 记录 API

### 读取 JSON Value 文件

```moonbit
let value = @fieldtrail.read_value_file("after.json")?
```

`ValueFileError` 区分：

- `ValueFileMissing(path)`
- `ValueFileIo(message)`
- `ValueFileJson(path, JsonError)`

提供 `code()`（`VALUE_FILE_MISSING` / `VALUE_FILE_IO` / `VALUE_FILE_JSON`）、`message()`、`path()` 与 `is_missing()`。读取失败、语法错误、浮点等不支持值分别报告，不返回部分数据。

### record_to_file 与 RecordRequest

```moonbit
let outcome = @fieldtrail.record_to_file(
  "audit.jsonl", meta, before, after, policy,
)?
match outcome {
  @fieldtrail.Recorded(event) => println("seq=\{event.seq} hash=\{event.hash}")
  @fieldtrail.NoChange => println("no changes")
}
```

Builder 形式：

```moonbit
let request = @fieldtrail.RecordRequest::new(
  "audit.jsonl", meta, before, after, policy,
)
  .with_meta(meta2)
  .with_reason(Some("request ticket-123"))
  .with_policy(policy2)
  .with_before(before2)
  .with_after(after2)
let valid : Result[Unit, RecordError] = request.validate()
let outcome = request.execute()?
```

- `RecordRequest::validate()` 只校验非空元数据与 action/before/after 形状，不触碰文件。
- `RecordRequest::execute()` 等价于 `record_to_file`；先校验，再调用现有 `append_to_file`。
- 元数据字段 `actor`、`occurred_at`、`entity_type`、`entity_id` 必须非空；`reason` 可为 `None` 或空字符串。**元数据不受 Policy 脱敏**，始终进入事件与哈希；`reason` 不得含密码、Token 或客户隐私。
- `record_to_file` 与 `RecordRequest::execute` 使用共享的 `validate_action_payload`，非法形状返回 `InvalidRecordInput`；`RecordOutcome::NoChange` 只在合法输入但无变化时返回。
- 负载规则：`Create` 仅允许 `after`；`Update` 必须同时有 `before`/`after`；`Delete` 仅允许 `before`。
- `RecordOutcome`：`Recorded(AuditEvent)` 或 `NoChange`；`event()` 返回事件副本（NOOP 为 `None`），`is_no_change()` 判断空操作。
- `RecordError`：`InvalidRecordInput(message)` 或 `RecordFile(FileStoreError)`；提供 `code()`、`message()`、`store_error()`。
- 无变化/被 `Omit` 全部丢弃时返回 `NoChange`，不写文件、不创建不存在的文件或父目录；已有坏账本返回 `RecordFile(Format/Chain)` 且原文件不变。

## 摘要与错误辅助

- `sha256_hex(text)`：UTF-8 文本的小写十六进制 SHA-256。
- `compute_event_hash(event)` / `with_computed_hash(event)`：规范 payload 摘要与事件封口。
- `FileStoreError::code()` / `message()`、`AppendError::code()` / `message()` / `store_error()`、`EventLoadError::message()`、`QueryError::message()`、`AnchorError::code()` / `message()`、`CheckpointFileError::code()` / `message()`、`RecordError::code()` / `message()`、`ValueFileError::code()` / `message()` / `path()` / `is_missing()` 均用于生成可读诊断，不包含未授权敏感值。

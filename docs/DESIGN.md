# FieldTrail 设计与安全模型

本文档说明 FieldTrail 的分层结构、数据流、规范事件格式、默认脱敏、状态重放、原子写入、检查点锚定和威胁边界。具体 API 见 [API.md](API.md)，CLI 用法见 [CLI.md](CLI.md)。

## 目录

- [设计目标](#设计目标)
- [分层与模块职责](#分层与模块职责)
- [项目结构](#项目结构)
- [数据流](#数据流)
- [规范事件与哈希格式](#规范事件与哈希格式)
- [默认脱敏与差异语义](#默认脱敏与差异语义)
- [状态重建的未知与冲突语义](#状态重建的未知与冲突语义)
- [JSONL 文件与原子写入](#jsonl-文件与原子写入)
- [检查点、锚定与威胁边界](#检查点锚定与威胁边界)
- [完整性模型能发现什么](#完整性模型能发现什么)
- [限制与非目标](#限制与非目标)

## 设计目标

FieldTrail 面向“字段级变更审计”这一单一目标：

1. **默认安全**：字段路径没有任何规则匹配时默认 `Redact`，不把敏感原值写进事件、哈希输入、JSONL 或报告。
2. **可验证**：事件按规范格式编码并计算 SHA-256，使用前序哈希形成链；提供 `verify` 与独立检查点锚定。
3. **确定性**：JSON 编码、事件编码、报告、检查点和测试构造不依赖当前时间、随机数或 Map 遍历顺序。
4. **失败不破坏数据**：文件写入使用同目录临时文件 + `rename`；坏账本、坏输入、No-op 写入不修改原文件，不留下临时文件。
5. **显式未知**：脱敏字段不会被猜测恢复，重放结果明确区分已知字段与未知路径。

## 分层与模块职责

| 层次 | 模块 | 职责 |
| --- | --- | --- |
| 基础数据 | `value.mbt` | `Value` 模型与访问器，不支持浮点数 |
| 基础数据 | `json.mbt` | 确定性 JSON 编码（对象键排序、转义一致） |
| 基础数据 | `json_parser.mbt` | 严格 JSON 解析、偏移错误与 Unicode 代理对 |
| 基础数据 | `digest.mbt` | SHA-256 摘要与事件哈希 |
| 业务核心 | `fieldtrail.mbt` | `Action` 操作类型 |
| 业务核心 | `diff.mbt` | 路径转义、嵌套字段差异、`FieldChange` |
| 业务核心 | `policy.mbt` | `Allow`/`Redact`/`Omit` 规则、通配符与顺序覆盖 |
| 业务核心 | `event.mbt` | `AuditMeta`、`AuditEvent`、`draft_event` |
| 业务核心 | `canonical_event.mbt` | 规范事件 JSON、payload 编码与 JSONL 输出 |
| 业务核心 | `event_decoder.mbt` | 事件反向解码与 JSONL 读回 |
| 业务核心 | `ledger.mbt` | 内存追加账本、历史查询、头哈希 |
| 业务核心 | `verify.mbt` | 事件链完整性校验 |
| 扩展能力 | `file_store.mbt` | JSONL 文件读取、保存、安全追加与单写者模型 |
| 扩展能力 | `path_util.mbt` | 路径父目录/文件名拆分、缺失父目录创建 |
| 扩展能力 | `value_file.mbt` | 读取 JSON `Value` 文件并分类错误 |
| 扩展能力 | `record.mbt` | record 请求校验、构建器与原子追加封装 |
| 扩展能力 | `query.mbt` | 结构化过滤、分页与深拷贝结果 |
| 扩展能力 | `replay.mbt` | 实体状态重建、未知路径与冲突/问题报告 |
| 扩展能力 | `checkpoint.mbt` | 检查点生成、编码、文件读写、锚定验证与路径保护 |
| 扩展能力 | `report.mbt` | 确定性账本/实体 Markdown/JSON 报告 |
| 入口 | `cmd/main/main.mbt` | 演示与 verify/query/replay/report/checkpoint/record CLI |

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
├─ docs/                   # 面向用户和维护者的分层文档
├─ moon.mod                # 模块元数据和依赖
├─ .moonbit-toolchain      # CI 固定的 MoonBit 工具链版本
├─ README.md
└─ LICENSE
```

## 数据流

一次记录的完整流程：

```text
before/after Value 或 JSON 文件
        ↓
diff_values / raw_changes_for  ──→ 原始 FieldChange 列表
        ↓
Policy::apply(apply_policy)      ──→ 脱敏/Omit 后的变化（在哈希前完成）
        ↓
draft_event + with_computed_hash ──→ 规范 AuditEvent + SHA-256
        ↓
Ledger 内存追加 / append_to_file 读取旧链并 verify
        ↓
同目录临时文件写入 + rename 原子替换
        ↓
JSONL 账本文件（每行一条 canonical event）
```

校验与读取流程：

```text
JSONL 文件
  → decode_events_jsonl（只还原结构，不保证链有效）
  → verify（检查格式、连续序号、prev_hash、hash）
  → verify_with_checkpoint（可选：检查检查点与当前链的锚定关系）
```

## 规范事件与哈希格式

每条 `AuditEvent` 包含：

- `version`：当前固定为 `1`
- `seq`：从 1 开始连续递增
- `occurred_at`、`actor`、`action`、`entity_type`、`entity_id`：调用方提供的上下文
- `reason`：可选；缺失时规范 JSON 省略该字段，不编码为 `null`
- `changes`：经过 Policy 处理后的 `FieldChange` 列表
- `prev_hash`：前一条事件的 `hash`；第一条为 64 个 `0` 的 `genesis_hash()`
- `hash`：除 `hash` 字段本身外整个规范 payload 的小写十六进制 SHA-256

`encode_event` 输出固定字段顺序的紧凑规范 JSON；`encode_event_payload` 用于计算哈希。事件解码严格检查字段结构、类型、未知字段和非法内容，JSONL 解码保留行号/偏移诊断。

## 默认脱敏与差异语义

- 字段路径没有规则匹配时默认 `Redact`。
- `Allow`：保留路径、旧值和新值；只应对确实可留存的字段使用。
- `Redact`：事件里只留下路径与 `"kind":"redacted"`，旧值/新值不进入事件和哈希输入。
- `Omit`：整条字段变化完全丢弃，连路径都不留。
- 规则按声明顺序计算有效决定，后面的适用规则覆盖前面的规则；`*` 匹配一个路径段，`**` 匹配零个或多个路径段。
- `Redact`/`Omit` 规则若匹配路径本身或其任一严格祖先，就对路径及全部后代生效（向下继承）；`Allow` 只作用于精确匹配的路径，不自动向下继承。需要允许子树时必须写 `profile.**` 或具体叶路径。`Policy::decision_for(path)` 返回含继承后的有效决定；`path_matches` 保持纯 glob 语义不变（query 的 `--path` 也继续使用纯 glob）。
- 规则顺序仍决定覆盖：`** Allow` 后接 `profile Redact` 会限制 profile 后代；`profile Redact` 后接 `profile.level Allow` 只放开 level；`profile Omit` 后接 `profile.level Allow` 只保留 level，其余后代隐藏；`profile Redact` 后接 `** Allow` 是显式后规则覆盖，会重新允许后代。
- 字段名中的字面点写成 `\.`，反斜杠写成 `\\`，空字段名编码为 `\0`；`diff` 生成转义路径。根标量使用 `$` 作为哨兵路径，顶层字面字段 `"$"` 与根路径共享同一路径字符串；字面 `*`/`**` 字段名不能与通配符模式区分。
- 脱敏发生在事件构造、哈希和序列化之前；已经 `Redacted` 的变化不会被后面的 `Allow` 恢复明文。
- 包含非空对象的 `Added`/`Removed`/`Changed` 会递归拆成子字段叶路径（对象键按字典序），每个叶路径调用 `decision_for`；父路径 `Allow` 不能越过子路径更具体的 `Redact`/`Omit`（Allow 不继承，且子级限制按规则顺序生效），父路径 `Redact`/`Omit` 通过继承限制所有后代。对象、空对象、数组、Null 和标量的新增/删除/类型转换遵循同一语义。例如 `** Allow` + `profile Redact` 会限制 profile 全部后代；`** Allow` + `profile.note Redact` 只把 `profile.note` 记为 `Redacted`。
- 非空对象整体删除在子叶变化之后追加无值的父容器移除标记：父路径 `Allow` 用 `Removed(path, ObjVal({}))`，父路径 `Redact` 用 `Redacted(path)`，父路径 `Omit` 省略。标记不含任何旧值/秘密，用来区分“整个父字段被删除”和“父对象仍存在但子字段清空（合法空对象）”。Delete 动作中的嵌套对象也会生成对应容器标记。
- 对象与标量/数组/Null 的 Update 转换被投影为旧对象叶变化、新对象叶变化和父路径的原子变化：旧对象侧 `Changed(path, {}, newScalar)` 的 before 是空对象占位，不携带被脱敏的旧值。
- 空对象和数组是原子值；数组内部对象字段不是 FieldTrail 路径，不能按数组元素套用 `*`/`**` 子路径规则，含敏感数组应对数组路径整体 `Redact`/`Omit`。
- 裸 `apply_policy` 也执行同样的对象展开；`Ledger::append_redacted` 对非空对象 payload fail-closed 为 `Redacted(path)`，避免绕过逐子字段策略。
- **元数据不受 Policy 脱敏**：`actor`、`occurred_at`、`entity_type`、`entity_id`、`reason` 始终进入事件与哈希；`reason` 是自由文本，不得存入密码/Token/客户隐私。`Redacted(path)` 保留字段路径并暴露字段存在性；需要连字段名一起隐藏时应使用 `Omit`（元数据仍保留）。

## 状态重建的未知与冲突语义

`replay_entity(events, entity_type, entity_id)` 按实体重建可确定状态：

- 只处理实体类型与实体 ID 同时匹配的事件；其他实体忽略。
- 已知字段使用稳定路径；非空对象递归展平为叶路径，空对象通过 `known_object_paths` 表示存在性；数组与标量按整体保留。
- 仅删除最后一个子字段但对象字段仍存在（例如 after `{"profile":{}}`）时，父对象保留为已知空对象；若事件包含容器移除标记 `Removed(path, ObjVal({}))`，则清理该路径及子树的 known/known_objects/unknown，因此整对象字段删除不会留下幽灵 `known_object_paths`，被删除的 Redact 子路径也不会继续留在当前 `unknown_paths`。
- 容器移除标记按“清理子树”处理而不是精确值比较：策略中途从 `Allow`/`Redact` 改为对部分子字段 `Omit` 时，旧重放状态仍可能记得已省略字段，整对象删除仍是正常的容器清理，不应报告虚假的 `REMOVE_CONFLICT`；事件中仍不会出现被 `Omit` 的路径/值，重放最终清理该子树（或按 `Redacted` 标记未知），不把 `Omit` 当作历史冲突。
- Delete 动作应用变化后清空当前实体的 `known_fields`、`known_object_paths` 与 `unknown_paths`（保留历史 `issues`）；`deleted=true` 后不再应用后续事件。
- `Redacted(path)` 立即清除该路径及子树的已知值并标记为未知；未知值不会被猜测。`unknown_paths` 按字典序排序去重。
- 向子路径写入前检查严格祖先；若祖先是已知原子值，记录结构冲突并拒绝该子路径写入，保留原原子值，保证父子状态不矛盾。
- `Changed` 要求当前已知值匹配 `before`，否则记录 `CONFLICT` 并保留旧值，不静默覆盖；未知路径上显式 `Changed` 记录 `UNKNOWN_BEFORE` 并采用 `after`。
- 没有 CREATE 就出现 UPDATE/DELETE 记录 `MISSING_CREATE`；DELETE 后 `deleted=true`，后续事件记录 `EVENT_AFTER_DELETE` 且不再应用，不会静默复活。
- `known_value(path)` 可读取叶路径或重建子树；若路径下存在未知分支，只返回已知投影，必须结合 `unknown_paths` 判断完整性。
- 重放只读，不修改事件/账本、不重算哈希、不写文件；结果中的数据和列表是独立副本。

## JSONL 文件与原子写入

- UTF-8 JSONL，每行一条规范事件；非空账本末尾带一个换行。
- 空文件是合法空账本；读取不存在文件返回 I/O 错误。
- `save_ledger_file` 和 `append_to_file` 使用同目录临时文件 `<path>.tmp` 后 `rename` 替换目标文件；写入或替换失败不会把旧文件当成成功更新，并尽力清理临时文件。
- 该 `rename` 只保证模型/进程逻辑失败时不暴露半写入目标；代码未显式执行 fsync/目录 fsync，不能承诺断电或掉盘后一定保留新文件或旧文件。固定临时文件名依赖单写者假设，异常退出可能残留 `.tmp`，并发写可能冲突。
- `append_to_file` 对已有文件先严格解码并 `verify`，通过后才计算新事件并整体重写；每次追加读取、解码、校验、深拷贝并重写完整文件，时间/空间成本随记录数 O(n) 增长，适合小/中型账本。损坏或篡改文件返回 `Format`/`Chain` 错误，原文件字节保持不变。
- 无变化或被 `Omit` 全部丢弃时不写文件、不改动已有字节；不存在的文件（及其缺失父目录）不会被创建。
- 目标文件不存在且父目录缺失时，仅在确实产生新事件并写入时递归创建父目录。
- `append_to_file` 兼容旧调用：非法 action 形状表现为 no-op；推荐使用 `try_append_to_file`，会在读取/触碰文件前校验 action payload（`append_to_file` 自身未做该检查）。`Ledger::append_redacted` 对非空对象 payload fail-closed 为 `Redacted(path)`。
- 文件存储按**单写者**设计，不协调多个进程并发写入；并发写可能互相覆盖。

## 检查点、锚定与威胁边界

`verify(events)` 只能证明当前给定链内部自洽。如果攻击者截掉末尾若干条并保留一个合法前缀，单独 `verify` 看不出尾删；如果攻击者改写全部事件并重算整条链，`verify` 也可能通过。

检查点是**独立保存**的轻量锚点，只含 `version`、`seq`、`records`、`head_hash` 四个元数据字段，不含业务值、路径、actor、实体或原因。

锚定关系：

- `verify_with_checkpoint` 先执行 `verify(events)`，链错误优先返回 `ChainError`。
- 当前记录数/末 seq 小于检查点：`Rollback(anchor_seq, anchor_records, current_seq, current_records)`，表示截断/回滚。
- 当前长度足够但 `seq == checkpoint.seq` 的事件哈希与 `head_hash` 不同：`AnchorMismatch`，表示分叉或整链改写重算。
- 通过时返回 `AnchoredSummary`；`unanchored_records` 表示旧锚点之后新增、尚未锚定的记录数。
- 空检查点 `seq=0` 对空账本和任意合法扩展合法，但只代表创世起点，不锚定具体记录。
- 无效检查点结构返回 `InvalidCheckpoint`/`CheckpointError`。

文件与更新：

- 检查点文本为固定字段顺序的紧凑 JSON；解析严格拒绝缺字段、多余字段、错类型、重复键、尾随垃圾和非法字段。
- 保存使用同目录临时文件 + `rename` 原子替换；`save_checkpoint_file_for_ledger` 解析真实路径，拒绝通过 `.`/`..`、相对/绝对、符号链接、空格或大小写别名指向账本，并拒绝覆盖已有非检查点文件（`UNSAFE_TARGET`）。
- 更新顺序：先可靠保存账本，再保存新检查点；`append_to_file`/`record` 不自动更新检查点。
- 本地检查点不是可信根：若攻击者能同时替换账本和本地检查点，单靠本地检查点无法证明最新版本。检查点需要放到调用方控制的外部可信位置（例如只读存储、CI artifact、外部锚定或后续签名）；旧检查点也不保护新增尾部。

## 完整性模型能发现什么

`verify` 可以发现：

- 某条事件 payload 被修改但哈希未改；
- 哈希格式错误或重新计算不一致；
- 中间记录被删除、后续序号断裂；
- 首条记录被删除或顺序调换；
- 追加记录的 `prev_hash` 与上一条不一致；
- 不支持的事件版本。

不能单独发现：

- 有效前缀尾部被截断（需要外部检查点锚定）；
- 攻击者改写全部事件并重算整条链（需要外部锚点或数字签名）。

## 限制与非目标

v0.1 明确不实现：

- 持久化 JSONL 分段文件日志；
- 数据库存储、Web 服务、登录鉴权；
- 数字签名、分布式共识、法律合规认证；
- 多进程并发写协调（文件存储是单写者模型）。

其他边界：

- `actor`、时间、原因由调用方传入，FieldTrail 只负责记录，不证明身份真实性。
- **元数据不受 Policy 脱敏**：`actor`、`occurred_at`、`entity_type`、`entity_id`、`reason` 始终进入事件与哈希；`reason` 不得写入密码/Token/客户隐私。
- 已脱敏字段无法从审计事件还原原值；`Redacted(path)` 保留字段路径并暴露字段存在性，隐藏字段名需用 `Omit`。`Omit` 同时隐藏路径和值；策略中途改为 `Omit` 时，replay 以容器移除标记清理子树，不保留被省略子路径的旧已知值，也不因此产生虚假冲突。
- 数组是原子值，数组内对象字段不能按 FieldTrail 路径单独配置策略；含敏感数组请整体 `Redact`/`Omit`。
- JSON 嵌套容器深度上限为 512；更深的输入返回 `JsonError`（不会栈溢出），但单个超大字符串/数组仍受内存与时间资源限制。
- 路径语法用 `$` 表示根标量，顶层字面字段 `"$"` 无法与根哨兵区分；字面 `*`/`**` 字段名无法被模式精确指定。配置策略时应避免对 `$` 或宽泛通配符配置 `Allow`，或先使用 `Omit`/`Redact` 的父路径规则。
- 不支持浮点数；金额请使用整数分或十进制字符串。
- 哈希链/检查点的本地校验不能替代外部可信锚定。
- 文件存储适合小/中型单写者账本；追加为 O(n) 整文件重写，未做 fsync/断电持久性保证，固定 `.tmp` 文件名不允许并发写。
- 报告确定性、脱敏与校验能力以当前测试覆盖和公开 API 契约为准，不做未经测量的性能宣称。

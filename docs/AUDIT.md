# FieldTrail 独立审计报告

本报告记录对 `moon-fieldtrail` 仓库 `main` 分支基线 `331073d`（`fix(policy): preserve container removal semantics during replay`）的独立工程审计，以及随后针对基线 `891700f` 外部评审阻断项的第二轮修复。审计目标不是增加功能，而是从磁盘重新读取全部源码、测试、配置、CI 与文档，独立建立风险矩阵，用确定性回归/属性/边界测试和真实 CLI 黑盒测试验证关键安全承诺，修复确认的缺陷，并明确记录残余风险。

## 结论摘要

- **未发现 Critical 问题。**
- 首轮审计发现 **2 个 High** 与 **1 个 Medium**，外部评审追加发现 **1 组 High（父路径 `Redact`/`Omit` 继承语义回退，含两个反例）** 与 **1 个 Medium（策略切换为 `Omit` 时虚假 `REMOVE_CONFLICT`）**；全部已修复并加入确定性回归测试和真实 CLI 黑盒检查：
  1. **High — 空字段名路径碰撞导致策略绕过**：`{"":{"secret":"..."}}` 的空键段被编码成空字符串，嵌套字段被压平成顶层路径 `secret`，`--allow secret` 错误允许了嵌套值。修复提交 `12a8e95`。
  2. **High — JSON 无嵌套深度上限导致栈溢出/进程崩溃**：真实 CLI 在约 20000 层嵌套输入上触发 wasm `Maximum call stack size exceeded`，退出码 1 且无诊断。修复提交 `4400eae`，现在超过 512 层返回带偏移的 `JsonError`。
  3. **Medium — 多个 `**` 通配符规则指数级回溯**：`match_path_segments` 无记忆化，恶意/误配的多 `**` 模式可在较长路径上耗尽 CPU。修复提交 `0aecd93`，改为 O(模式段数 × 路径段数) 动态规划。
  4. **High — 父路径 `Omit`/`Redact` 不再限制后代（AUD-04）**：`--omit profile` 仍写出 `profile.level`/`profile.note`；`--allow ** --redact profile` 反而把 `PARENT-SECRET-NOTE` 明文写入账本。修复提交 `5c8fe72`，实现 `Redact`/`Omit` 向下继承、`Allow` 不继承、规则顺序覆盖。
  5. **Medium — `Omit` 策略切换误报 `REMOVE_CONFLICT`（AUD-05）**：Allow→Omit 后整对象删除的容器 marker 与旧重放状态比较失败，实际应清理子树。修复提交 `ba961fe`。
- 既有安全承诺复核未发现回归：默认 `Redact`、父 `Redact`/`Omit` 继承限制后代、父 `Allow` 不越过子 `Redact`/`Omit`（且 Allow 不自动继承）、`append_redacted` 非空对象 fail-closed、规范事件 SHA-256 链、严格 JSONL/事件解码、重放未知路径与容器删除语义、检查点路径别名保护、公开边界深拷贝、CLI 错误码与失败不破坏账本。
- 最终 `moon test` 为 **239 / 239 通过**；生产代码保守口径规模为 **raw 5632 / non-empty 5373 / non-empty-non-comment 4819**。真实 CLI 黑盒脚本（`scripts/cli_blackbox.mbtx`）全部检查通过，并已通过 `moon run scripts/cli_blackbox.mbtx` 加入 Linux CI job。属性测试 oracle 已独立实现父路径继承语义并加入自检。

## 已读文件与截断说明

所有以下文件均从磁盘重新读取；长文件使用分段读取，工具提示 `truncated=true` 的片段均已继续读取直至 `truncated=false`。没有未读取的仓库源码、测试、配置、CI 或文档文件。第三方依赖（`gmlewis/sha256` 等）的外部源码未纳入本仓库审计范围。

### 生产源码

- `src/`：`diff.mbt`、`json.mbt`、`clone.mbt`、`event.mbt`、`query.mbt`、`value.mbt`、`digest.mbt`、`ledger.mbt`、`policy.mbt`、`record.mbt`、`replay.mbt`、`report.mbt`、`verify.mbt`、`path_util.mbt`、`checkpoint.mbt`、`fieldtrail.mbt`、`file_store.mbt`、`value_file.mbt`、`json_parser.mbt`、`event_decoder.mbt`、`canonical_event.mbt`
- `cmd/main/main.mbt`
- 生成接口：`src/pkg.generated.mbti`、`cmd/main/pkg.generated.mbti`

### 测试

- 既有 23 个测试文件：`diff_test.mbt`、`json_test.mbt`、`event_test.mbt`、`query_test.mbt`、`value_test.mbt`、`digest_test.mbt`、`json_parser_test.mbt`、`ledger_test.mbt`、`policy_test.mbt`、`record_test.mbt`、`replay_test.mbt`、`report_test.mbt`、`verify_test.mbt`、`deep_copy_test.mbt`、`checkpoint_test.mbt`、`fieldtrail_test.mbt`、`file_store_test.mbt`、`event_decoder_test.mbt`、`checked_append_test.mbt`、`container_removal_test.mbt`、`redaction_security_test.mbt`、`integration_properties_test.mbt`、`fieldtrail_wbtest.mbt`
- 本次新增：`src/audit_boundary_test.mbt`（8 个测试）、`src/audit_properties_test.mbt`（4 个测试）、`src/parent_policy_semantics_test.mbt`（8 个测试）、`src/replay_policy_switch_test.mbt`（5 个测试）、`scripts/cli_blackbox.mbtx`（真实 CLI 黑盒审计脚本）

### 配置、CI、脚本与文档

- `moon.mod`、`src/moon.pkg`、`cmd/main/moon.pkg`、`.moonbit-toolchain`、`.gitignore`、`AGENTS.md`
- `.githooks/pre-commit`、`.githooks/README.md`
- `.github/workflows/stable_check.yml`
- `README.md`、`docs/README.md`、`docs/API.md`、`docs/CLI.md`、`docs/DESIGN.md`、`docs/DEVELOPMENT.md`
- `LICENSE`

## 审计追踪矩阵

| 范围 | 已读文件 | 已有测试 | 本次审计补充 | 发现/修复 | 结论 |
| --- | --- | --- | --- | --- | --- |
| Value / JSON 编码 | `value.mbt`、`json.mbt` | `value_test`、`json_test`、`integration_properties_test` | 随机嵌套值 JSON 往返、Int64/控制字符/Unicode/空键边界 | 发现并修复嵌套深度缺失（AUD-02） | 修复后通过 |
| JSON 解析 | `json_parser.mbt` | `json_parser_test`、`json_test` | 深度 512/513 边界、代理对/非法转义/重复键/尾随内容对抗列表、加载器错误传播 | AUD-02；修复提交 `4400eae` | 修复后通过 |
| 路径与 diff | `diff.mbt` | `diff_test`、`event_test`、`decoder_test` | 空字段名编码、`.`/`\`/`*`/`**`/`$` 键往返、空键对象 diff/update/delete | AUD-01；修复提交 `12a8e95` | 修复后通过；`$` 与字面通配符限制已文档化 |
| 策略 Policy | `policy.mbt` | `policy_test`、`redaction_security_test`、`integration_properties_test` | 独立 oracle、随机哨兵检查、多 `**` 对抗、父路径继承/顺序/Allow 不继承 8 个回归测试 | AUD-03 `0aecd93`、AUD-04 `5c8fe72`；AUD-01 通过路径修复解决 | 修复后通过 |
| 事件规范/哈希/verify | `event.mbt`、`canonical_event.mbt`、`digest.mbt`、`verify.mbt` | `event_test`、`digest_test`、`verify_test` | 200 条确定性链逐条 verify、JSONL 往返、篡改/截断/顺序错误检查 | 未发现新缺陷 | 通过 |
| 事件解码/JSONL | `event_decoder.mbt`、`json_parser.mbt` | `event_decoder_test`、`file_store_test` | 逐前缀截断拒绝、深度错误传播、CRLF/裸 CR/空行 | 未发现新缺陷 | 通过 |
| 内存账本/Ledger | `ledger.mbt`、`clone.mbt`、`event.mbt` | `ledger_test`、`deep_copy_test`、`checked_append_test` | 200 条链、返回事件/快照深拷贝隔离、NOOP 不分配 seq | 未发现新缺陷；低层兼容 API 不校验元数据已列入残余风险 | 通过 |
| 文件存储/record | `file_store.mbt`、`path_util.mbt`、`value_file.mbt`、`record.mbt` | `file_store_test`、`record_test`、`checked_append_test` | CLI 黑盒：缺失文件/坏 JSON/坏 action/坏账本/篡改链前后 SHA-256、无 `.tmp`、父目录创建、NOOP | 未发现新缺陷；固定 `.tmp`/无 fsync/单写者已列入残余风险 | 通过 |
| 查询 Query | `query.mbt` | `query_test` | 200 条链分页拼回、`\\0.keep`/`secret` 路径查询、非法参数 CLI 退出码 | 未发现新缺陷 | 通过 |
| 重放 Replay | `replay.mbt` | `replay_test`、`container_removal_test`、`integration_properties_test` | 200 条链按实体重放、空键路径、删除后清空、容器标记/unknown 检查；策略切换 Allow/Redacted/default→Omit 5 个回归测试 | AUD-05；修复提交 `ba961fe` | 修复后通过 |
| 检查点/锚定 | `checkpoint.mbt` | `checkpoint_test`、`file_store_test` | CLI 锚定/扩展 unanchored/rollback、路径别名/非检查点目标拒绝、缺失/坏格式、深度错误传播 | 未发现新缺陷 | 通过 |
| 报告/隐私 | `report.mbt` | `report_test`、`redaction_security_test`、`integration_properties_test` | 200 条链账本/实体 Markdown 与 JSON 确定性、哨兵不泄漏 | 未发现新缺陷 | 通过 |
| CLI 入口 | `cmd/main/main.mbt` | 间接由库测试和文档示例覆盖 | `scripts/cli_blackbox.mbtx` 真实子进程黑盒，Linux CI job 通过 `moon run` 执行 | 未发现新缺陷；AUD-01/AUD-02/AUD-04/AUD-05 经真实 CLI 复现与验证 | 通过 |
| 配置/CI/文档 | 所有清单文件、YAML、hooks、文档、LICENSE | 无独立测试 | 与代码逐项核对计数、阈值、边界与链接；hook 升级 `--deny-warn`、CI 增加 Linux CLI 黑盒步骤与显式 `moon build --release`、工具链同步为 `1.0.0-rc3+59b6157b9` | 已同步继承语义、Omit marker、统计、rc3 工具链与残余风险 | 通过 |

## 问题详情与修复

### AUD-01（High）空字段名路径碰撞导致策略绕过

- **复现**：修复前，JSON `{"":{"secret":"LEAK-EMPTY-KEY"}}` 配合策略 `--allow secret` 执行 `record ... --action create --after empty_key.json`，真实输出事件包含 `{"path":"secret","kind":"added","after":"LEAK-EMPTY-KEY"}`；用 `--redact secret` 又能把它当作顶层字段脱敏。根因是 `escape_path_segment("")` 返回 `""`，`append_path("", "")` 仍为空，空键对象内部的 `secret` 被 `append_path("", "secret")` 编码成顶层 `secret`，路径编码不是单射，策略按错误路径作出 `Allow` 决策。
- **修复**：`escape_path_segment` 将空字段名编码为 `\0`；`split_path` 支持 `\0` 空段并继续拒绝 `a.`、`a..b`、`a\0`、`a\0b`、`a\` 等非法形式；所有 diff/策略/replay/JSONL/报告沿用同一编码。提交 `12a8e95`（`fix(path): encode empty field names without path collisions`）。
- **回归测试**：`audit_boundary_test` 的 `audit: empty object key path cannot collapse into top-level allow`、`audit: empty key object diff update delete keep distinct paths and policy`、`audit: path escaping is injective ...`；`audit_properties_test` 的独立 oracle 随机测试（空键键名包含在生成器关键集合中）；`scripts/cli_blackbox.mbtx` 的 `empty key record/verify` 检查。修复后同一输入产生 `Redacted("\\0.secret")`，账本/报告不含 `LEAK-EMPTY-KEY`，空键路径 `\0.secret` 与顶层 `secret` 的策略决策互相独立。

### AUD-02（High）JSON 嵌套深度无上限导致栈溢出/进程崩溃

- **复现**：修复前通过真实 CLI `record --action create --after deep.json` 输入 20000 层嵌套数组，进程退出码为 1 且 stderr 为 `Error: remote execution failed: RangeError: Maximum call stack size exceeded`（wasm 递归解析/构造耗尽栈）；2000 层此前可以成功。`parse_checkpoint`、`parse_event_json`、`decode_events_jsonl`、`read_value_file` 均共用无界递归解析器。
- **修复**：`json_parser.mbt` 增加 `JsonParser.depth` 与上限 `512`（`json_max_nesting_depth()`），超过时在进入第 513 个容器前返回带当前字符偏移的 `JsonError`，消息含 `JSON nesting depth exceeds maximum of 512`；通过所有加载器传播为 `VALUE_FILE_JSON` / `JsonSyntax` / `JSON_SYNTAX` / JSONL 行错误。提交 `4400eae`（`fix(json): bound nesting depth to reject pathological input`）。
- **回归测试**：`audit_boundary_test` 的 `audit: JSON nesting depth is bounded with deterministic error`（512 可解析、513 返回错误且 offset=512、混合对象也拒绝）、`audit: JSON depth limit propagates through event and checkpoint loaders`；`scripts/cli_blackbox.mbtx` 的 512 层成功与 513 层 `VALUE_FILE_JSON` 且不创建账本检查。

### AUD-03（Medium）多个 `**` 模式指数级回溯

- **复现/分析**：原 `match_path_segments` 对 `**` 递归尝试“零段/消耗一段”，无记忆化；模式含多个 `**` 且最终字面段不匹配时，回溯次数随路径段数组合爆炸。该路径由 `Policy::decision_for`（每条变化路径）和 `path_matches`/`query --path`（调用方/配置提供模式）触发；JSON 深度上限降低单条路径最大段数但不能消除组合复杂度。
- **修复**：改为迭代动态规划：`previous[j]` 表示当前模式前缀匹配路径前 `j` 段；`**` 用前缀 OR，`*` 用单段转移，字面段做相等转移，复杂度 O(模式段数 × 路径段数)，不改变匹配语义。提交 `0aecd93`（`fix(policy): replace exponential wildcard matching with DP`）。
- **回归测试**：`audit_boundary_test` 的 `audit: path matcher handles many double-star segments deterministically`（80 段路径、10 个 `**` 的匹配/不匹配与边界语义），以及既有 `policy_test`/`query_test` 的全部通配符语义测试。

### AUD-04（High）父路径 `Omit`/`Redact` 不再限制后代（外部评审阻断项）

- **修复前真实复现（负责人独立复现）**：before=`{"id":1}`、after=`{"id":1,"profile":{"level":1,"note":"PARENT-SECRET-NOTE"}}`，已有 Create before 账本后：
  - `record ... --action update --before before.json --after after.json --allow id --omit profile` 产生 seq2 changes：`[{"path":"profile.level","kind":"redacted"},{"path":"profile.note","kind":"redacted"}]`。用户明确 `--omit profile`，但子字段路径仍写入账本。
  - `record ... --action update --before before.json --after after.json --allow ** --redact profile` 产生 seq2 changes：`[{"path":"profile.level","kind":"added","after":1},{"path":"profile.note","kind":"added","after":"PARENT-SECRET-NOTE"}]`，秘密明文重新进入账本。
- **根因**：`Policy::decision_for` 只让规则直接匹配路径本身，`Redact`/`Omit` 的父路径规则不参与后代判定；对象递归展开后按叶路径判决策略，父规则被绕过。
- **修复**：实现保守继承语义。规则按声明顺序计算有效决定：直接命中路径的规则生效；`Redact`/`Omit` 规则若匹配路径本身或其任一严格祖先，则作为该路径（及子树）候选决定；`Allow` 只直接匹配路径、不向下继承（允许子树需显式 `profile.**` 或叶路径）；后面的适用规则按顺序覆盖前面（例如 `profile Redact` 后接 `profile.level Allow` 允许 level，`--redact profile --allow **` 显式后规则可覆盖，反向顺序 `--allow ** --redact profile` 限制后代）。有效决定体现在公开 `Policy::decision_for(path)`；`path_matches` 保持纯 glob 语义不变。提交 `5c8fe72`（`fix(policy): inherit Redact/Omit rules to descendant fields`）。
- **修复后真实 CLI 输出**：
  - `--allow id --omit profile` 且 after 只新增 profile：`NOOP path=.audit-report-tmp/omit.jsonl action=update reason=no-changes`（不写事件、账本字节不变）；若同时修改 id，seq2 changes 仅 `[{"path":"id","kind":"changed","before":1,"after":2}]`，不含任何 `profile` 路径/值。
  - `--allow ** --redact profile`：seq2 changes `[{"path":"profile.level","kind":"redacted"},{"path":"profile.note","kind":"redacted"}]`；replay 输出 `known_fields":{"id":1}`、`unknown_paths":["profile.level","profile.note"]`、`has_issues":false`、`has_conflicts":false`，账本/JSONL/报告无 `PARENT-SECRET-NOTE`。
- **回归测试**：`parent_policy_semantics_test` 8 个测试覆盖 `decision_for` 继承与 Allow 不继承、父 Omit 的 Create/Update/Delete、父 Redact 与秘密隔离、深层嵌套、顺序覆盖（`** Allow`→`profile Redact`、`profile Redact`→`profile.level Allow`、`profile Omit`→`profile.level Allow`、`profile Redact`→`** Allow`）、单独 `--allow profile` 不放开 `profile.note`、空对象/数组/Null/标量各形状；`scripts/cli_blackbox.mbtx` 增加真实 CLI 的父 Omit/Redact 检查。

### AUD-05（Medium）策略切换为 `Omit` 时容器删除 marker 虚假 `REMOVE_CONFLICT`

- **修复前真实复现（负责人独立复现）**：seq1 Create `{"profile":{"level":1,"note":"visiblenote"}}`，`--allow **`；seq2 Update after=`{}`，`--allow ** --omit profile.note`。seq2 changes 为 `[{"path":"profile.level","kind":"removed","before":1},{"path":"profile","kind":"removed","before":{}}]`；replay 输出 `has_issues=true has_conflicts=true REMOVE_CONFLICT seq=2 path="profile": removed value does not match current known value`。根因是 `Removed("profile", ObjVal({}))` 容器 marker 被当作精确期望值与仍记得被 Omit 子字段（`profile.note`）的旧重放状态比较。
- **修复**：`replay_is_container_removal` 将“空对象 `Removed` 载荷 against 已知对象状态”识别为容器移除 marker，只清理路径子树（known/known_objects/unknown），不报 `REMOVE_CONFLICT`；普通非空对象/标量 `Removed` 不一致仍报告冲突，`Removed(path, ObjVal({}))` 对已知标量也仍报告冲突（有回归测试）。事件仍不含被 `Omit` 的路径/值。提交 `ba961fe`（`fix(replay): treat container removal markers as subtree clears`）。
- **修复后真实 CLI 输出**：同一 seq2 changes 保持 `[{"path":"profile.level","kind":"removed","before":1},{"path":"profile","kind":"removed","before":{}}]`；replay 输出 `known_fields:{}`、`known_object_paths:[]`、`unknown_paths:[]`、`has_issues:false`、`has_conflicts:false`、`issues:[]`。嵌套 Allow→Omit、Redacted→Omit、默认 Redact 切换和普通标量冲突均在 `replay_policy_switch_test` 覆盖，并已加入 CLI 黑盒切换检查。
- **文档**：`docs/API.md`、`docs/DESIGN.md` 已说明 `Omit` 隐藏路径/值、策略切换清理子树但不产生虚假冲突的边界；`README.md` 也补充 `Omit` 可见性说明。

### 观察项（未改代码，已写入文档/残余风险）

- 路径语法保留 `$` 作为根标量哨兵；顶层字面字段 `"$"` 与根哨兵共享路径字符串；字面 `*`/`**` 字段名无法与通配符模式区分。已在 `README.md`、`docs/API.md`、`docs/CLI.md`、`docs/DESIGN.md` 明确，建议不对 `$` 或宽泛通配符配置 `Allow`。
- 旧版本若已写出空键导致的非法路径（例如 `a.`），新编码不会改写历史账本；解码器为兼容仍接受非空原始路径字符串，非法路径在策略匹配中自然不匹配（默认 `Redact` 的 fail-closed 方向）。
- 低层兼容 API `Ledger::append`/`append_redacted` 与 `append_to_file` 不强制校验元数据非空或 action 形状（非法形状表现为 no-op）；`record_to_file`/CLI/checked API 才做显式校验。建议新代码使用 `try_append`/`try_append_to_file`/`record_to_file`。
- 文件存储仍为单写者、每次追加读取校验并整体 O(n) 重写；固定临时路径 `<path>.tmp`，无 fsync/目录 fsync，未防御可写目录本地攻击者的符号链接/竞态；这些与既有 README/DESIGN/API 边界一致，未在本次审计中改变。

## 新增测试与真实 CLI 黑盒

- `src/audit_boundary_test.mbt`：8 个确定性边界测试（空键路径编码与策略隔离、JSON 深度 512/513、路径注入性、多个 `**`、空键 diff/update/delete、Value/JSON 边界、规范事件逐字节前缀截断、深度错误传播）。
- `src/audit_properties_test.mbt`：5 个确定性属性测试（含 1 个 oracle 自检测试）：
  - 独立测试侧 oracle 重新实现路径编码、raw changes 与 `apply_policy`，对 140 个种子 × 3 种 action × 23 组策略逐项比较；
  - 100 个深度 4 随机 `Value` 的 `encode_json`/`parse_json` 往返与幂等；
  - 60 个种子 × 3 种 action 的随机脱敏哨兵检查（仅在策略明确允许的路径才允许出现哨兵值）；
  - 200 条确定性账本链（Create/Update/Delete、空键、转义键、特殊键、哨兵），覆盖逐条 verify、JSONL 往返、分页拼回、路径查询、replay 的 known/unknown/删除状态、锚定/扩展 `unanchored`、报告确定性与不泄漏、快照深拷贝隔离。
- `scripts/cli_blackbox.mbtx`：通过真实 `moon run cmd/main` 子进程在临时目录执行，覆盖 help/demo/record create/update/delete/NOOP、坏 JSON/坏 action/缺文件、坏账本/篡改链前后 SHA-256 一致、query/replay/report、checkpoint 写入/扩展/rollback/路径别名/非检查点覆盖保护、缺失/坏检查点、空键策略检查、父路径 Omit/Redact、策略切换 Allow→Omit marker、深度 512/513、无 `.tmp` 残留并清理临时目录。运行结果：`CLI black-box audit: ALL CHECKS PASSED`；CI 的 Linux job 已通过 `moon run scripts/cli_blackbox.mbtx` 执行（macOS/Windows job 继续运行标准 `moon` 检查）。
- `src/parent_policy_semantics_test.mbt`：8 个父路径语义测试（`decision_for` 继承、Omit/Redact 各 action/形状、顺序覆盖、Allow 不继承、深层嵌套、子叶 Allow）。
- `src/replay_policy_switch_test.mbt`：5 个策略切换 marker 测试（Allow→Omit 顶层/嵌套、Redacted→Omit、默认 Redact、普通 empty-object 对标量仍报冲突）。
- 属性测试 oracle 更新：`ap_decision` 独立计算路径前缀集合与继承规则（不调用生产 `decision_for`），`ap_policies` 增加父路径限制 + 子路径 Allow、父 Omit、父 Allow、`profile.*`、`profile.**` 顺序覆盖样本，随机 Value 固定包含嵌套 profile 字段；新增自检断言并验证故意退回旧直接匹配 oracle 时 3 个属性测试失败（自检 + 两个随机属性测试）。

## 本地验证与规模

- 固定工具链：`.moonbit-toolchain` 为 `1.0.0-rc3+59b6157b9`（`moonc v1.0.0-rc3+59b6157b9 (2026-12-22)`、`moonrun 0.1.20261218`）。
- `moon info`：exit 0；rc3 下仅将生成接口文件头更新为 `// Generated file, DON'T EDIT IT`，未产生公共接口变化。
- `moon fmt`：exit 0；`git diff --check`：exit 0。
- `moon check --deny-warn`：exit 0。
- `moon build --release`：exit 0。
- `moon test`：`Total tests: 239, passed: 239, failed: 0.`
- `moon test --target all`：wasm 239/239、native 239/239，wasm-gc/js 0 tests（无测试入口），exit 0。
- `moon test --target all --release`：wasm 239/239、native 239/239，wasm-gc/js 0 tests，exit 0。
- `moon run cmd/main`（demo）、`moon run cmd/main -- help`、`moon run cmd/main -- record --help`：退出码 0，输出与文档一致（由 CLI 黑盒脚本逐项断言）。
- 真实 CLI 黑盒：`moon run scripts/cli_blackbox.mbtx` 输出 `CLI black-box audit: ALL CHECKS PASSED`（含父 Omit/Redact、策略切换 marker、父级 SHA-256 不变与无 `.tmp` 检查）。
- mooncakes.io 发布后实测（2026-12-27）：`moon view Z3465785523/fieldtrail` 返回 `0.1.0`；`moon view Z3465785523/fieldtrail --versions` 显示 `0.1.0`；`moon search fieldtrail` 返回该模块；文档页面 `https://mooncakes.io/docs/Z3465785523/fieldtrail` 渲染 README 内容；临时模块中 `moon add Z3465785523/fieldtrail@0.1.0`、`moon check --deny-warn` 与 `moon run main` 均通过（输出 `OK records=1`）。
- 生产代码规模（与 `docs/DEVELOPMENT.md` 同口径）：`raw=5632`、`non_empty=5373`、`non_empty_non_comment=4819`。

## 残余风险与未验证边界

1. **路径语义限制**：`$` 根哨兵与顶层字面字段 `"$"` 共享路径字符串；字面 `*`/`**` 字段名无法被模式精确指定；空键旧账本中的历史非法路径不迁移。建议策略默认拒绝、只对明确字段 `Allow`，并先整体 `Redact`/`Omit` 或避免宽泛通配。
2. **资源限制**：本次增加 JSON 嵌套深度上限 512，但没有单文件/单字符串/单数组的总体大小上限或流式解析；超大输入仍可能消耗内存/CPU。程序代码直接构造的超深 `Value` 仍会在编码/深拷贝/diff/策略中递归；仅解析输入受深度保护。
3. **文件与并发**：单写者模型无并发协调；固定 `<path>.tmp` 可被同目录写权限攻击者预置/竞态；无 fsync/目录 fsync，断电或掉盘不保证新/旧文件持久性；异常退出可能留下 `.tmp`。这些是已有设计边界。
4. **隐私与元数据**：`actor`/`occurred_at`/`entity_type`/`entity_id`/`reason` 不受 Policy 脱敏；`reason` 是自由文本，绝不能写入秘密；`Redacted(path)` 保留字段路径，暴露字段存在性；数组是原子值，数组内对象的字段不会按子路径规则处理。
5. **锚定与信任**：哈希链不能单独证明尾部未截断或整链未重写；本地检查点可被同时替换，必须放到外部可信位置；没有数字签名、身份认证、登录、数据库或分布式共识。
6. **校验/兼容细节**：低层 `Ledger::append`/`append_redacted`/`append_to_file` 不校验元数据非空和 action 形状（兼容行为）；事件解码器接受非空但语法上不规范的路径字符串，策略匹配按 fail-closed 不匹配；`parse_json` 对非法 UTF-8 文件内容未单独做专门模糊测试（按文档要求 UTF-8 输入）；第三方依赖源码未审计。
7. **验证范围**：本地固定工具链（`1.0.0-rc3+59b6157b9`）下 wasm/native 通过；`llvm` 为固定工具链不构建的实验后端，`js`/`wasm-gc` 不在 `supported_targets`；CI 三系统运行 `moon check`、`moon build --release`、`moon fmt` 与 `moon test`，2026-12-27 发布准备提交推送后 Ubuntu/macOS/Windows 三系统实际运行全部成功（日志确认 `moonc v1.0.0-rc3+59b6157b9`）；CLI 黑盒脚本已通过 `moon run scripts/cli_blackbox.mbtx` 纳入 Linux CI job，但 macOS/Windows job 仍只运行标准 `moon check/build/fmt/test` 步骤，且该脚本不计入 `moon test` 的 239 个测试；确定性属性测试是固定种子与有限生成器，不等同于穷尽式模糊/形式化验证。
8. **策略语义边界**：`Omit` 不保留路径/值，策略中途改为 `Omit` 时 replay 以容器移除 marker 清理子树，不保留被省略子路径旧已知值；父 `Redact`/`Omit` 继承、`Allow` 精确匹配和声明顺序覆盖是当前公开契约，`path_matches` 纯 glob 语义保持不变。

## 结论

在本次基线审计及外部评审补充修复范围内，FieldTrail 的核心安全模型（默认脱敏、父路径 `Redact`/`Omit` 继承限制、`Allow` 精确不继承、对象子路径策略、哈希链、严格解码、重放未知与容器清理语义、检查点锚定、失败不破坏文件、深拷贝）经代码核查和确定性测试验证成立。首轮发现的两个 High、一个 Medium 以及外部评审补充的一组 High（两个父路径反例）和一个 Medium 均已修复并提供回归和真实 CLI 黑盒覆盖；剩余风险主要是已文档化的资源、文件持久性、单写者/并发、路径语法与外部锚定边界。`scripts/cli_blackbox.mbtx` 已进入 Linux CI；macOS/Windows CLI 黑盒仍为残余边界。

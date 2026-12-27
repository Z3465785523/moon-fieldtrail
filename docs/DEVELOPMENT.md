# FieldTrail 开发记录与维护指南

本文档面向维护者和需要了解实现历程的读者，记录 W1–W7 的阶段内容、关键决策与修复、AI 参与方式、测试/CI 配置以及代码规模统计口径。设计细节见 [DESIGN.md](DESIGN.md)，API 见 [API.md](API.md)，CLI 见 [CLI.md](CLI.md)。

## 目录

- [当前基线](#当前基线)
- [开发阶段与关键提交](#开发阶段与关键提交)
- [AI 辅助与验收方式](#ai-辅助与验收方式)
- [独立复核与反例修复](#独立复核与反例修复)
- [测试体系](#测试体系)
- [CI 与工具链](#ci-与工具链)
- [本地验证命令](#本地验证命令)
- [代码规模统计口径](#代码规模统计口径)

## 当前基线

- 版本：`0.1.0`（v0.1 可运行实现）
- 发布：mooncakes.io [Z3465785523/fieldtrail@0.1.0](https://mooncakes.io/docs/Z3465785523/fieldtrail)，2026-12-27 发布
- 分支：`main`
- 当前测试数：`Total tests: 239, passed: 239, failed: 0.`
- 固定工具链：`.moonbit-toolchain` 为 `1.0.0-rc3+59b6157b9`（`moonc v1.0.0-rc3+59b6157b9`、`moonrun 0.1.20261218`）
- 支持目标：`wasm`、`native`、`llvm`（模块声明 `supported_targets = "+wasm+native+llvm"`）
- 生产代码规模（保守口径）：raw 5632 行，非空 5373 行，非空非注释 4819 行
- 许可证：Apache-2.0
- 第三方依赖：`gmlewis/sha256@0.18.3`（传递依赖 `gmlewis/base64`），未引入其他新第三方依赖

## 开发阶段与关键提交

基础模型、JSON、差异、策略、事件、账本和内存演示在 W1 之前完成，之后按 W1–W7 推进：

| 阶段 | 主要内容 | 关键提交与说明 |
| --- | --- | --- |
| 基础 | Value/JSON/diff/Policy/事件/哈希链/内存演示 | `035ad59`、`61832a6`、`f99e8e8`、`1f96907`、`7f9bb39`、`2bd5d71`、`62e905e` 等 |
| W1 | 事件反向解码与 JSONL 读回 | `521aefc`；`90d1531` 修复 JSONL 裸 CR 拒绝逻辑 |
| W2 | JSONL 文件读取/保存/安全追加与 `verify` CLI | `eec4cfb`、`f5cc0fc`；`2547991` 加强公开边界深拷贝；`3a66b42` 固定可复现格式化 CI |
| W3 | 结构化查询与分页 | `b975d89` |
| W4 | 状态重建、未知路径与冲突报告 | `770f198`；`ab94e41` 保留空对象状态；`a4935cb` 拒绝已知标量祖先下的子路径写入 |
| W5 | 检查点、锚定校验与检查点文件 | `6a5ab57` |
| W6 | 确定性账本/实体审计报告与 CLI 工作流 | `9023faf`、`3707b3a` |
| 复核修复 | 检查点路径别名覆盖账本修复 | `65ee6ec`：从字符串比较改为真实路径比较，拒绝 `.`/`..`、相对/绝对、空格、大小写等别名及已有非检查点目标，增加 `UNSAFE_TARGET` 与回归测试 |
| W7 | `record` CLI、record/value-file 库 API、确定性集成属性测试、最终文档与规模收口 | `50b507e`、`dab1ff1`、`d465939` |
| 文档重构 | 精简 README，拆分 CLI/API/DESIGN/DEVELOPMENT 文档 | `df7cb06`、`88add73` |
| 安全复核 P0 | 修复 Update 整对象变化绕过子字段策略；对象变化递归按叶路径应用 Policy；`append_redacted` 非空对象 fail-closed；新增 12 个安全回归测试 | `264e6a6` `fix(policy): enforce nested redaction on whole-object changes` |
| 安全复核 P1 | 新增 checked append API（`try_append`/`try_append_to_file`/`validate_action_payload`/`AppendError`）；统一 CLI 与库错误码；明确元数据不脱敏、Redacted 路径存在性、O(n) 单写者/无 fsync 等边界；更新文档与回归测试 | `ff3fbe2`、`c995489` |
| 重放语义修复 | 为整对象删除追加无秘密父容器标记；replay 清理容器子树与 Delete 当前状态；区分真实空对象与已删除父对象；新增 7 个容器删除/空对象对照回归测试 | `331073d` `fix(policy): preserve container removal semantics during replay` |
| 独立审计（本轮） | 修复空字段名路径碰撞、JSON 嵌套深度上限 512（拒绝病态输入）、多个 `**` 通配符指数级回溯；新增 12 个确定性边界/属性测试、200 条链测试和真实 CLI 黑盒脚本；补充审计报告与残余风险文档 | `4400eae`、`12a8e95`、`0aecd93`、`f98ae54`（审计报告见 [AUDIT.md](AUDIT.md)） |
| 外部评审 P0/P1 | 修复父路径 `Redact`/`Omit` 继承语义（`Allow` 不继承、声明顺序覆盖、`decision_for` 生效）；修复策略切换为 `Omit` 时容器移除 marker 的虚假 `REMOVE_CONFLICT`；新增 14 个回归测试（含属性 oracle 自检）与 CLI 黑盒父策略/切换场景；CLI 黑盒纳入 Linux CI；githook 使用 `--deny-warn`；replay 清空逻辑去重 | `5c8fe72`、`ba961fe`（`fix(policy): inherit Redact/Omit...`、`fix(replay): treat container removal...`） |
| 发布准备与发布 | 工具链升级到 `1.0.0-rc3`，README 补充安装说明，CI 增加显式 `moon build --release`，发布 `0.1.0` 到 mooncakes.io | `7ebbc7c`、`6b7ed2d`；`moon view`/`--versions`/`search`、文档页面与临时 `moon add` 实测通过（发布 2026-12-27） |

关键决策：

- **默认拒绝脱敏**：Policy 默认 `Redact`，规则按顺序后者覆盖前者；`Redact`/`Omit` 从匹配的父路径向下继承到后代，`Allow` 只精确匹配不继承（允许子树需写 `profile.**` 或叶路径），脱敏发生在哈希与存储之前。对象值的整体变化在策略层递归展开为子字段叶路径，父路径 Allow 不会越过子路径 Redact/Omit；数组是原子值。
- **元数据边界**：`actor`、`occurred_at`、`entity_type`、`entity_id`、`reason` 不受 Policy 脱敏；`reason` 由调用方保证不含秘密；`Redacted(path)` 仍保留路径并暴露字段存在性。
- **规范事件和哈希链**：事件固定字段顺序，哈希覆盖除 `hash` 外的规范 payload，首条 `prev_hash` 为全 0。
- **深拷贝边界**：账本、查询、重放、事件解码等公开边界返回独立副本，避免调用方修改共享 `Value`。
- **失败不破坏数据**：文件写入使用同目录临时文件 + `rename`；追加前先解码并 `verify`；无变化不写、不创建文件或父目录。该原子替换仅为模型/进程级旧文件保护，不做 fsync/断电持久性承诺。
- **checked 写入入口**：`try_append`/`try_append_to_file` 用 `AppendError` 区分非法 action 负载与真正 NoChange；旧 `append`/`append_to_file` 为兼容保留。
- **检查点显式锚定**：检查点只保存元数据；截断/回滚与分叉检测必须依赖独立保存的检查点。
- **路径安全**：检查点保存前解析真实路径，拒绝任何指向账本的别名和已有非检查点文件；空字段名编码为 `\0`，避免路径碰撞。
- **输入与匹配健壮性**：JSON 嵌套容器深度上限 512，超过返回明确 `JsonError`；策略通配符匹配使用 O(模式段数 × 路径段数) 动态规划，避免多 `**` 指数级回溯。
- **确定性与无计时断言**：测试和报告不依赖当前时间、随机数、Map 遍历顺序或真实耗时阈值。

## AI 辅助与验收方式

- 本项目使用 AI 编程助手辅助编写 MoonBit 代码、测试和文档。
- 每个阶段的目标、功能边界、验收标准由用户提出并逐阶段验收；实现路径、取舍和质量由参赛者掌握并可结合代码与提交历史解释。
- 发现的问题不会隐藏：例如 W6 后复核发现 `checkpoint` 只用原始字符串比较账本路径，存在路径别名覆盖账本的数据安全风险，随后通过独立提交修复并补充回归测试。
- 测试、构建命令和提交历史均可在仓库中公开复现；项目不依赖不可解释的外部服务或私有数据。

## 独立复核与反例修复

复核过程中重点检查并修复了以下反例：

1. **对象整体变化绕过子字段策略（P0）**：Update 在 null→对象、新增/删除整对象、对象↔标量/数组时，`diff_values` 可能在父路径产生携带完整对象的 `FieldChange`；原 `apply_policy` 只判断父路径，`--allow ** --redact profile.note` 会把包含 `profile.note` 的整个对象写入事件。修复在 `apply_policy`/`diff` 路径上递归展开对象为叶路径并按完整路径匹配策略，混合转换拆为叶变化 + 父路径占位变化；`append_redacted` 对非空对象 fail-closed；新增 12 个安全回归测试，覆盖 null→对象、整增/整删、对象↔标量/数组、嵌套/转义键、规则顺序、Omit、空对象/数组原子性，以及编码/校验/report/replay 联测。
2. **检查点路径别名覆盖账本**：原实现仅检查 `ledger_path == checkpoint_path`，`dir/./ledger.jsonl`、`dir/sub/../ledger.jsonl`、相对/绝对路径、空格、大小写别名可能绕过检查。修复使用真实路径解析，并对已有目标校验其是否为合法检查点文件，失败返回 `UNSAFE_TARGET`，不写字节、不留下 `.tmp`。
3. **Replay 标量祖先冲突**：向已知原子值的子路径写入会形成父子矛盾，修复为拒绝该子路径写入并记录 `ADD_CONFLICT`/`CONFLICT`，保留原值。
4. **Replay 空对象状态丢失**：空对象通过 `known_object_paths` 独立表示，删除最后一个子字段后父对象仍保留为已知空对象。
5. **公开边界共享可变值**：补充深拷贝，避免查询/重放/解码结果修改污染账本或输入事件。
6. **低层非法 action 负载静默返回无变化**：新增 `try_append`/`try_append_to_file` 与共享 `validate_action_payload`，用 `AppendError::InvalidActionPayload` 明确区分非法输入与合法 NoChange。
7. **CLI/库错误码不一致**：CLI 统一复用库 `code()`（`FILE_IO`/`FILE_MISSING`/`VALUE_FILE_MISSING`/`VALUE_FILE_JSON` 等），文档给出统一对照。
8. **文档事实修正**：明确元数据不脱敏、Redacted 泄露字段路径存在性、数组原子边界、单写者 O(n) 追加、固定 `.tmp` 与无 fsync 持久性边界；修正 `read_checkpoint_file` 不返回 `TargetUnsafe`。
9. **JSONL 裸 CR**：解码严格拒绝裸 CR，只接受 LF 和 CRLF。
10. **整对象删除后的 replay 幽灵父对象**：W8 叶路径拆分后，删除对象字段只发出叶子 `Removed`，W4 replay 会保留合法空父对象，导致整对象已删除却残留 `known_object_paths`/`unknown_paths`。修复为删除非空对象时追加无秘密父容器标记 `Removed(path, ObjVal({}))`（或 Redacted 标记），replay 清理容器子树；Delete 动作清空当前 known/unknown 状态，并明确区分“真正空对象仍存在”与“父对象字段已删除”。

## 测试体系

当前 239 个测试：

- W1–W6 基线：180 个
- 检查点路径别名保护回归：3 个
- W7 record/value-file 测试：5 个
- W7 确定性集成属性测试：4 个
- 安全复核 P0 回归测试（redaction_security_test）：12 个
- 安全复核 P1 checked append 测试（checked_append_test）：2 个
- 容器删除/空对象对照回归测试（container_removal_test）：7 个
- 审计边界回归（audit_boundary_test）：8 个
- 审计确定性属性测试（audit_properties_test）：5 个
- 父路径策略继承回归（parent_policy_semantics_test）：8 个
- replay 策略切换 marker 回归（replay_policy_switch_test）：5 个

测试类型与覆盖重点：

- `src/*_test.mbt`：黑盒测试，通过 `@src` 访问公开 API；覆盖 Value/JSON、diff、Policy、事件编解码、账本/verify、文件存储、查询、replay、checkpoint、report、record。
- `src/fieldtrail_wbtest.mbt`：白盒测试。
- `src/integration_properties_test.mbt`：确定性构造嵌套 `Value` 和 120 条长账本，覆盖 `parse_json(encode_json(value)) == Ok(value)`、diff→Policy→事件编解码→verify 一致性、Redacted 哨兵不泄漏、JSONL 往返、query 分页拼回、replay 一致性、报告确定性。
- `src/audit_boundary_test.mbt`：空字段名路径编码与策略隔离、JSON 嵌套深度上限 512、Int64/Unicode/控制字符/空对象边界、多 `**` 路径匹配对抗、逐字节前缀截断、事件/检查点加载器的深度错误传播。
- `src/audit_properties_test.mbt`：独立 oracle 对照 `raw_changes_for`/`apply_policy`、随机嵌套值 JSON 往返、随机脱敏哨兵泄漏检查、200 条确定性账本（verify/JSONL/分页/路径查询/replay/检查点/报告/深拷贝隔离）；oracle 独立实现父路径 `Redact`/`Omit` 继承与 `Allow` 不继承语义，并包含 oracle 自检回归测试及父限制/子 Allow/`profile.*`/`profile.**` 策略样本。
- `src/parent_policy_semantics_test.mbt`：父路径 `Redact`/`Omit` 向后代继承、`Allow` 不继承、声明顺序覆盖、对象/空对象/数组/Null/标量各形状与 Create/Update/Delete 一致性、深层嵌套和子叶 Allow 组合。
- `src/replay_policy_switch_test.mbt`：策略中途从 Allow/Redacted/default Redact 切到 Omit 时的容器移除 marker 清理与防虚假 `REMOVE_CONFLICT`；普通 empty-object 删除对已知标量仍报告冲突。
- `scripts/cli_blackbox.mbtx`：真实 CLI 黑盒审计脚本（临时目录、退出码、stdout、失败前后 SHA-256 一致、坏账本/坏输入不改账本、父 Omit/Redact 与策略切换、无 `.tmp` 残留、临时目录清理），通过 `moon run scripts/cli_blackbox.mbtx` 执行，Linux CI job 已包含该步骤，不纳入 `moon test` 计数。
- 不依赖真实计时阈值，不在 CI 中跑易抖动的性能断言。

## CI 与工具链

CI workflow：`.github/workflows/stable_check.yml`，在 `ubuntu-latest`、`macos-latest`、`windows-latest` 三系统运行：

1. 安装固定版本 MoonBit 工具链
2. `moon version --all`
3. `moon update`
4. `moon check --deny-warn`
5. `moon build --release`
6. `moon fmt` + `git diff --exit-code`
7. `moon test --target all`
8. `moon test --target all --release`
9. `moon run scripts/cli_blackbox.mbtx`（Linux job；macOS/Windows 仍运行 1–8 步标准检查）

2026-12-27 推送后 Ubuntu、macOS、Windows 三系统 CI 全部成功，日志均确认 `moonc v1.0.0-rc3+59b6157b9 (2026-12-22)`，新增 `moon build --release` 与 Linux CLI 黑盒步骤通过。

工具链固定：

- `.moonbit-toolchain` 固定 `1.0.0-rc3+59b6157b9`（对应官方 rc3 工具链 `moon 0.1.20261218` / `moonc v1.0.0-rc3+59b6157b9 (2026-12-22)` / `moonrun 0.1.20261218`）。此前固定 `1.0.0-rc2+ca74ebe6d`；升级后 `moon info` 仅更新生成接口文件头，公开 API 无变化。
- 原因：`moonbit-community/setup-moonbit` 的 `version` 输入只接受 `latest`/`nightly`/`pre-release`；使用 `latest` 可能拉到更新编译器并改写 `pkg.generated.mbti` 头部，导致 `moon fmt` 后 `git diff --exit-code` 失败。因此 workflow 使用官方安装脚本并显式传入 `.moonbit-toolchain` 的完整版本号。
- 升级工具链时需同步运行 `moon info` / `moon fmt` 并提交生成接口的真实格式变化。

目标说明：

- 模块声明 `supported_targets = "+wasm+native+llvm"`；`moon test --target all` 会对模块声明支持的后端运行测试。
- 存储层使用 `moonbitlang/core/async/fs`，该 API 在 `js` 和 `wasm-gc` 后端不可用，因此这两个后端未列入 `supported_targets`。在当前固定工具链下，`moon test --target all` 实际执行 `wasm` 与 `native` 测试；`llvm` 后端目前是仅 nightly 工具链支持的实验性后端（固定工具链不会构建它），`js`/`wasm-gc` 不在支持声明内，输出中仅显示 `0 tests` / `no test entry found`。

## 本地验证命令

在仓库根目录运行：

```powershell
moon version
moon test
moon check --deny-warn
moon build --release
moon run cmd/main
moon run cmd/main -- help
moon run cmd/main -- record --help
```

真实 CLI 黑盒审计脚本（在仓库根运行；使用现有固定工具链，不引入额外依赖）：

```text
moon run scripts/cli_blackbox.mbtx
```

修改公开 API 时：

```powershell
moon info
moon fmt
moon check --deny-warn
moon test
git diff --check
```

提交前确认工作区没有临时账本、检查点、`_build` 等未跟踪文件。

## 代码规模统计口径

生产代码统计采用保守口径：

- 只统计 `src/*.mbt`（排除 `*_test.mbt`、`*_wbtest.mbt`）和 `cmd/main/main.mbt`。
- 不计 README/`docs/`、测试、第三方依赖、`_build` 或生成文件。
- `raw`：按行计数。
- `non_empty`：排除仅含空白字符的行。
- `non_empty_non_comment`：在 `non_empty` 基础上再排除 trim 后以 `//` 开头的纯注释行（包括 `///` 文档注释和 `///|` 分块标记）。

当前基线（含 P0/P1 与容器删除 replay 修复）实测：

```text
raw=5632, non_empty=5373, non_empty_non_comment=4819
```

统计只用于说明有效代码规模；项目未通过灌水注释、空壳、重复代码或复制第三方代码凑数。

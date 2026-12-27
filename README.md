# FieldTrail

**MoonBit 原生、默认脱敏的字段级变更审计库 / JSONL 账本工具。**

[![check](https://github.com/Z3465785523/moon-fieldtrail/actions/workflows/stable_check.yml/badge.svg)](https://github.com/Z3465785523/moon-fieldtrail/actions/workflows/stable_check.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![mooncakes.io](https://img.shields.io/badge/mooncakes.io-0.1.0-blue)](https://mooncakes.io/docs/Z3465785523/fieldtrail)

`v0.1` 可运行实现：提供默认脱敏审计事件、SHA-256 哈希链、JSONL 账本文件以及 verify/query/replay/checkpoint/report/record 工作流。文件存储为单写者模型，适合小/中型账本，安全边界与限制见下文。

## 为什么是 FieldTrail

- **默认拒绝脱敏**：字段未被规则明确允许时默认 `Redact`，敏感原值不进入事件、哈希输入、JSONL 或报告；`Redact`/`Omit` 会从匹配的父路径向下继承到所有后代，`Allow` 只作用于直接匹配路径（允许子树需显式 `profile.**` 或具体叶路径）；父路径 `Allow` 不能越过子路径的 `Redact`/`Omit`。
- **安全差异**：嵌套对象递归比较为稳定字段路径，字段名中的 `.` 和 `\` 会转义、空字段名编码为 `\0`；数组按整体原子值处理，不能按数组元素单独套用路径规则。
- **规范化事件与 SHA-256 链**：每条事件包含前序哈希和自身哈希，能发现改值、删记录、调序和断号。
- **可验证的 JSONL 文件**：读取后严格解码并校验整条链；追加与保存使用同目录临时文件 + `rename` 替换，坏账本拒绝写入；每次追加会读取、校验并整体重写文件，成本随账本大小线性增长。
- **显式未知的状态重建**：`replay` 只重建可确定字段，脱敏路径进入 `unknown_paths`，从不猜测原值；冲突与缺失单独报告。
- **外部锚点检测截断与回滚**：轻量检查点只保存元数据，可检测尾部截断（`ROLLBACK`）和分叉/整链改写（`ANCHOR_MISMATCH`）。

## 安装

环境要求：MoonBit 工具链 `moonc >= 1.0.0-rc3`（仓库 `.moonbit-toolchain` 固定 `1.0.0-rc3+59b6157b9`）、Git、终端；安装指引见 [MoonBit 下载页](https://www.moonbitlang.com/download)。

从源码获取并验证：

```powershell
git clone https://github.com/Z3465785523/moon-fieldtrail.git
cd moon-fieldtrail
moon version --all
moon update
moon test
```

已发布到 mooncakes.io：[Z3465785523/fieldtrail@0.1.0](https://mooncakes.io/docs/Z3465785523/fieldtrail)。

```powershell
moon add Z3465785523/fieldtrail@0.1.0
```

安装后在 `moon.pkg` 中导入 `"Z3465785523/fieldtrail/src" @fieldtrail`。

## 快速开始

前置条件：MoonBit 工具链 `moonc >= 1.0.0-rc3`（仓库 `.moonbit-toolchain` 固定 `1.0.0-rc3+59b6157b9`，支持目标 `wasm`/`native`/`llvm`）、Git、终端。

```powershell
moon version --all
moon test
moon run cmd/main
moon run cmd/main -- help
```

当前实测测试结果：

```text
Total tests: 239, passed: 239, failed: 0.
```

演示会创建一条 `User` 更新事件：`email`、`profile.level`、`status` 保留新旧值，`phone`、`profile.note` 只留下 `redacted`；随后验证通过，并演示篡改 `actor` 后检出 `HASH_MISMATCH`。完整单行 JSONL 事件见 [docs/CLI.md](docs/CLI.md)，末尾关键输出如下：

```text
B) Verify the intact ledger:
OK records=1 head=8f721dcbca11f87c1a50038d063c31420c38b292a6d6fe72200daccc3eafd72b
C) Verify after changing actor without re-hashing:
DETECTED code=HASH_MISMATCH seq=1
```

## 60 秒体验

| 想验证什么 | 运行什么 | 看到什么 |
| --- | --- | --- |
| 测试基线 | `moon test` | `Total tests: 239, passed: 239, failed: 0.` |
| 默认脱敏与篡改检测 | `moon run cmd/main` | 敏感字段仅 `redacted`；校验输出 `OK`，篡改后 `HASH_MISMATCH` |
| 命令与退出码全貌 | `moon run cmd/main -- help` | demo/verify/query/replay/report/checkpoint/record 用法 |
| `record` 详细规则 | `moon run cmd/main -- record --help` | 动作形状、策略顺序与退出码 |

`record`、`verify --checkpoint`、`query`、`replay`、`report` 的真实账本读写示例见 [docs/CLI.md](docs/CLI.md)。

## 核心能力

| 能力 | 说明 | 文档 |
| --- | --- | --- |
| Value / 严格 JSON | 统一 Null/Bool/Int64/String/Array/Object；严格解析带偏移诊断与嵌套深度上限 512；确定性编码；不支持浮点 | [API](docs/API.md) |
| 差异与路径 | `diff_values` / `raw_changes_for` 生成 `Added`/`Removed`/`Changed` 路径 | [API](docs/API.md) |
| Policy 脱敏 | `Allow`/`Redact`/`Omit`，支持 `*`/`**`，后规则覆盖前规则，默认 `Redact`；父路径 `Redact`/`Omit` 向下继承、`Allow` 仅精确匹配；对象变化按叶路径展开判断，数组按整体值 | [API](docs/API.md) / [DESIGN](docs/DESIGN.md) |
| 事件与哈希链 | 规范事件 JSON、SHA-256、`prev_hash`、`verify` 完整性校验 | [API](docs/API.md) / [DESIGN](docs/DESIGN.md) |
| 编解码与 JSONL | `parse_event_json`、`decode_events_jsonl`、`events_to_jsonl` 严格往返 | [API](docs/API.md) |
| 文件存储与续写 | 同目录临时文件 + `rename`；追加前校验链、No-op 不写文件、缺失父目录仅在写入时创建；单写者、O(n) 整文件重写 | [API](docs/API.md) / [DESIGN](docs/DESIGN.md) |
| 查询与分页 | 实体/actor/action/seq 区间/路径过滤，`offset`/`limit`，深拷贝结果 | [API](docs/API.md) / [CLI](docs/CLI.md) |
| 状态重建 | 已知字段、空对象、未知/脱敏路径、删除状态、冲突与缺失 issues | [API](docs/API.md) |
| 检查点与锚定 | 轻量元数据锚点、`ROLLBACK`/`ANCHOR_MISMATCH`、路径别名保护 | [API](docs/API.md) / [CLI](docs/CLI.md) |
| 审计报告 | 账本/实体 Markdown 与 JSON 报告，确定性、不泄漏脱敏原值 | [API](docs/API.md) / [CLI](docs/CLI.md) |
| record 写入 | CLI 与库级 `record_to_file`；动作形状校验、策略顺序、原子续写、`OK`/`NOOP` | [CLI](docs/CLI.md) / [API](docs/API.md) |

## 最小示例

```moonbit
let ledger = @fieldtrail.Ledger::new()
let policy = @fieldtrail.Policy::new()
  .with_rule("email", @fieldtrail.Allow)
let before = @fieldtrail.parse_json(
  "{\"email\":\"old@example.com\",\"phone\":\"13800138000\"}",
).unwrap()
let after = @fieldtrail.parse_json(
  "{\"email\":\"new@example.com\",\"phone\":\"13900139000\"}",
).unwrap()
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
  Err(error) => println("ERROR \{error.code} seq=\{error.seq}")
}
println("Event hash: \{event.hash}")
```

完整可运行示例见 `cmd/main/main.mbt`，库 API 说明见 [docs/API.md](docs/API.md)。

## 项目结构

```text
src/       核心库与测试：Value/JSON、diff、Policy、事件/哈希链、文件存储、query/replay/checkpoint/report/record
cmd/main/  CLI 演示与 verify/query/replay/report/checkpoint/record 命令入口
docs/      分层文档：CLI、API、设计、开发与维护
```

完整模块清单见 [docs/DESIGN.md](docs/DESIGN.md)。

## 安全边界与限制

- 默认脱敏字段无法从审计事件还原；`replay` 遇到未知路径只报告未知，不猜测原值，`Redacted` 不会被后续 `Allow` 恢复。
- **元数据不受 Policy 脱敏**：`actor`、`occurred_at`、`entity_type`、`entity_id`、`reason` 始终进入事件与哈希；`reason` 是自由文本，不得放入密码、Token 或客户隐私。
- **`Redacted(path)` 会保留字段路径**，会暴露字段存在性；如需连字段名也不记录，请在写入前使用 `Omit`（但元数据仍始终保存）。
- **`Omit` 可见性与策略切换**：`Omit` 同时隐藏路径和值；策略中途改为 `Omit` 时，重放以容器移除标记清理子树，不保留被省略子路径的旧已知值，也不会因此报告虚假 `REMOVE_CONFLICT`。
- 数组按整体值处理，数组内嵌对象的字段不会按路径规则拆分；含敏感内容的数组应对数组路径整体 `Redact`/`Omit`。
- 哈希链能发现链内篡改，但不能单独证明尾部未被截断或整条链未被重写；需要外部可信锚点。
- 本地检查点不可信，需要放到只读存储、CI artifact 或外部锚定位置；应先把账本可靠保存，再保存新检查点。
- `actor`、时间、原因由调用方提供，FieldTrail 只负责记录，不证明身份真实性。
- 文件存储是单写者模型，不协调多进程并发写入；追加每次读取、校验并整体重写 O(n)，适合小/中型账本。临时文件固定为 `<path>.tmp`，未显式执行 fsync/目录 fsync，`rename` 只保证模型内不暴露半写入目标，不承诺断电或掉盘后的持久性。
- JSON 嵌套容器深度上限为 512；更深的输入返回 `JsonError`（不会栈溢出），但单个超大字符串/数组仍受内存与时间资源限制。
- 路径语法保留 `$` 作为根标量哨兵，顶层字面字段 `"$"` 会与根路径共享同一路径字符串；字段名 `*`/`**` 不能与通配符模式区分。避免对 `$` 或通配符路径配置宽泛 `Allow`。
- 不支持浮点数；v0.1 不实现分段文件日志、数据库、Web 服务、登录鉴权、数字签名、分布式共识或法律合规认证。

## 文档

| 文档 | 内容 |
| --- | --- |
| [docs/CLI.md](docs/CLI.md) | 全部 CLI 命令、选项、真实输出示例、退出码与常见错误 |
| [docs/API.md](docs/API.md) | 库级 API、类型、错误处理与语义约定 |
| [docs/DESIGN.md](docs/DESIGN.md) | 分层架构、数据流、规范事件/哈希格式、脱敏、原子写入与检查点威胁边界 |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | 开发阶段与关键提交、AI 辅助与验收方式、复核修复、测试/CI、工具链与规模统计口径 |
| [docs/AUDIT.md](docs/AUDIT.md) | 独立审计范围、已读文件、风险矩阵、问题复现与修复、回归测试、残余风险与结论 |
| [CHANGELOG.md](CHANGELOG.md) | v0.1.0 mooncakes.io 发布记录、工具链升级与 Policy 父路径继承语义变更说明 |
| [docs/README.md](docs/README.md) | 文档导航索引 |

## 许可证与依赖

- 许可证：Apache-2.0，见 [LICENSE](LICENSE)。
- 第三方依赖：`gmlewis/sha256@0.18.3`（Apache-2.0，声明于 `moon.mod`），传递依赖 `gmlewis/base64`；未引入其他新第三方依赖。
- 使用 MoonBit 工具链与标准库完成 UTF-8 编码、文件 I/O、缓冲区和测试；未复制其他审计项目源码。

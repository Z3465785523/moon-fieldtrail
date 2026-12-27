# 变更记录

## v0.1 开发期间：工具链升级到 MoonBit 1.0.0-rc3

**状态说明**：这是 `0.1.0` 开发期间的发布准备变更，不改变审计语义或公开 API；本文不声称 mooncakes.io 已发布或给出发布日期，实际发布记录将在完成后补充。

- `.moonbit-toolchain` 从 `1.0.0-rc2+ca74ebe6d` 升级为 `1.0.0-rc3+59b6157b9`，满足 `moonc >= 1.0.0-rc3` 要求（实际 `moonc v1.0.0-rc3+59b6157b9 (2026-12-22)`、`moonrun 0.1.20261218`）。
- 使用 rc3 重新运行 `moon info`，生成接口文件头由 ``// Generated using `moon info`, DON'T EDIT IT`` 更新为 `// Generated file, DON'T EDIT IT`；公开 API 无变化。
- rc3 下 `moon test` 仍为 `Total tests: 239, passed: 239, failed: 0.`；`moon check --deny-warn`、`moon build --release` 与 CLI 黑盒均通过。
- README 补充从源码安装步骤与可复现最小示例；CI 增加显式 `moon build --release` 步骤。

## v0.1 开发期间：Policy 父路径继承语义安全修正

**状态说明**：这是 `0.1.0` 开发期间的安全语义修正。当前仓库没有已发布的稳定版本，也没有提供外部升级 API 或自动迁移服务；本文不声称具体发布日期或发布的版本号。

### 变更前与变更后

- **变更前**：`Policy` 规则只对直接匹配路径生效。父路径上的 `Redact`/`Omit` 不影响后代字段；例如 `profile` 的 `Redact` 不会限制 `profile.note`，`profile` 的 `Omit` 仍可能留下 `profile.level` 等子路径。`Allow` 也只按直接匹配处理。
- **变更后**（当前行为）：
  - 规则仍按声明/加入顺序计算有效决定，**后规则覆盖前规则**。
  - 直接命中路径的规则按类型生效。
  - `Redact`/`Omit` 规则若匹配路径本身或其**任一严格祖先**，会继承到该路径及整棵子树（父路径隐藏整个子树）。
  - `Allow` 只直接匹配精确路径，**不向下继承**；允许子树必须显式使用 `profile.**` 或列出具体叶路径。
  - 有效决定由公开 `Policy::decision_for(path)` 返回；`policy.apply`/`apply_policy` 及 CLI `record` 均使用该语义。
  - `path_matches` 和 query 的 `--path` 仍是**纯 glob 匹配**，不采用 Policy 的父路径继承语义。

### 例子

- `--allow ** --redact profile`：现在 `profile` 下所有后代值都会被限制（不再因为 `** Allow` 把 `profile.note` 等子字段明文写入事件/账本）；与 `--redact profile --allow **` 不同，后者因显式后规则顺序覆盖而允许后代。
- `--omit profile`：现在连 `profile` 下所有子字段路径和值都不保留。
- `--redact profile.*`：不再只影响一层；匹配到 `profile.contact` 这类子路径后也会继续限制 `profile.contact.phone` 等更深后代。旧配置若依赖 `--redact profile.*` 只脱敏一层，需要改成更精确的叶路径模式，并在确实要放开更深字段时显式添加后面的 `Allow` 规则（如具体叶路径或 `profile.*.**`），然后用测试确认最终 `decision_for` 结果。
- 规则顺序仍可表达父子冲突：`--omit profile --allow profile.level` 只允许 `profile.level`，其余 `profile` 后代仍 `Omit`；`--redact profile --allow profile.level` 只允许该叶路径，其他后代仍 `Redact`。
- 单独 `--allow profile` **不会**自动允许 `profile.note`；要允许子树请写 `--allow profile.**` 或显式列出 `profile.note` 等叶路径。

### 调用方检查建议

- 检查所有 `Policy`/CLI 规则中作为父路径使用的 `Redact`/`Omit` 模式，确认现在对后代的限制是预期行为。
- 旧配置若依靠父路径 `Allow` 扩大子字段权限，请改成 `profile.**` 或具体叶路径；若依靠 `--redact profile.*` 只影响一层，请改用更精确的叶路径模式或显式后续 `Allow` 规则。
- 若需要保留先前行为，必须显式重写规则顺序/叶路径规则，并通过 `Policy::decision_for`、`apply_policy` 与真实 CLI 测试验证；不要依赖旧父路径规则的隐式行为。

### 相关 replay 说明

`Redact`/`Omit` 隐藏的路径/值不会进入事件；策略中途改为 `Omit` 时，replay 将容器移除标记 `Removed(path, ObjVal({}))` 按子树清理处理，不因旧状态仍记得被省略子字段而产生虚假 `REMOVE_CONFLICT`（详见 `docs/API.md`、`docs/DESIGN.md`、`docs/AUDIT.md`）。

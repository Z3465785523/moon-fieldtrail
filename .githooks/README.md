# Git Hooks

## 提交前钩子（pre-commit）

该钩子用于在最终生成提交前执行自动检查（`moon check --deny-warn`）。

### 使用方法

1. 如脚本还没有可执行权限，先赋予权限：

   ```bash
   chmod +x .githooks/pre-commit
   ```

2. 让 Git 使用 `.githooks` 目录中的钩子：

   ```bash
   git config core.hooksPath .githooks
   ```

3. 之后运行 `git commit` 时会自动触发检查。

> 本项目当前主要使用 `moon fmt`、`moon check --deny-warn`、`moon test` 做本地验证；是否启用该钩子由开发者自行决定。

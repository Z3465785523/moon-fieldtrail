# 项目协作说明（面向 AI 编程助手）

这是一个 [MoonBit](https://docs.moonbitlang.com) 项目。更多 MoonBit 助手技巧可从
<https://github.com/moonbitlang/skills> 了解。

## 项目结构

- 核心库和它的黑盒/白盒测试都在 `src/`，该目录下的 `moon.pkg` 声明库依赖。
- `cmd/main/` 是演示用可执行程序，依赖 `Z3465785523/fieldtrail/src`。
- 模块根目录的 `moon.mod` 保存模块元数据与第三方依赖。
- 以 `_test.mbt` 结尾的是黑盒测试，通过 `@src` 访问库的公开 API；以 `_wbtest.mbt` 结尾的是白盒测试。
- 不要在根目录堆放库源码；新增核心功能或测试请放到 `src/`。

## 编码约定

- MoonBit 代码按 `///|` 分块组织，每个块应职责单一、便于独立重构。
- 不要把已弃用的块留在普通文件里；确需保留时放到 `deprecated.mbt`。
- 修改公开 API 后运行 `moon info` 更新 `.mbti` 接口文件。
- 提交前运行 `moon fmt`、`moon check --deny-warn`、`moon test`。
- 新增功能时同时补测试；需要截断输出调试时优先使用 `debug_inspect` 与 `Debug`，稳定断言优先 `assert_eq` / `assert_true`。
- 不要为了让行数变多而写注释、空壳代码或重复代码。有效规模必须来自真实功能、边界处理与测试。

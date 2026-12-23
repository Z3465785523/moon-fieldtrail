// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x
//
// Or manually declare it in `import`, for example:
// import {
//   "moonbitlang/x@0.4.6",
// }

name = "Z3465785523/fieldtrail"

version = "0.1.0"

readme = "README.md"

repository = "https://github.com/Z3465785523/moon-fieldtrail"

license = "Apache-2.0"

keywords = [ "audit", "security", "json", "sha256", "redaction" ]

preferred_target = "wasm"

supported_targets = "+wasm+native+llvm"

description = "MoonBit-native field-level change audit ledger with default redaction and SHA-256 hash chains"

import {
  "gmlewis/sha256@0.18.3",
}

# AGENTS.md

本文件约束在此仓库内工作的自动化代理与人类协作者。改动前请通读。

---

## 1. 项目定位

`dstmlite` 是《饥荒联机版》的 iOS 启动器，参考第三方 DSTM 启动器的行为、
从零实现的洁净室版本。核心能力是导入、校验并解包 `.dstpack` 数据包。

仓库同时承载三条交付线：

| 目录 | 产物 | 语言 |
|---|---|---|
| `app/` | 独立启动器，未签名 IPA | Objective-C |
| `inject/` | 注入组件，嵌入用户自己的游戏副本 | Objective-C / C |
| `toolchain/` | `dstmlite` CLI，打包 / 校验 / Mach-O 注入 | Python |

`docs/` 存放逆向分析、设计记录和资源提取教程。

---

## 2. 硬边界（不可协商）

**不提交任何版权内容。**

以下内容禁止进入仓库、禁止写入提交、禁止出现在产物里：

- `dontstarvetogether` 二进制、`.ipa`、`.app`、`.dylib`
- `.dstpack` 或任何从游戏提取出的资源
- 贴图（`.tex` / KTEX）、音频（`.fsb` / `.fev`）、动画、字体
- 用于绕过正版校验的补丁、凭据、session 文件

`ipa_extracted/` 在本机存在但已被 `.gitignore` 排除，**永远不要**取消忽略。
修改 `.gitignore` 时若涉及资源类扩展名，先确认不会把版权内容放进来。

**洁净室实现。** `libmodmgr.dylib` 是第三方作者的专有代码。不反编译它、
不复制它的实现，只依据 `docs/` 中已记录的行为规格从零编写。不要在提交信息、
注释或文档里声称本仓库的代码来自反编译。

**不做凭据与 DRM。** 不实现 Steam / Klei 票据签发、session 伪造、账号校验
绕过。会话相关接口保持占位。

收到含上述内容的文件时：不要提交，不要上传为 artifact，直接告知用户并停止。

---

## 3. 目录归属

新文件必须放在正确的目录，不要在仓库根目录堆代码。

| 要加什么 | 放哪 |
|---|---|
| iOS App 的界面、逻辑 | `app/` |
| 注入用的 dylib 源码 | `inject/` |
| Python 包源码 | `toolchain/src/dstmlite/` |
| Python 测试 | `toolchain/tests/` |
| 面向使用者的文档 | `docs/` |
| CI 工作流 | `.github/workflows/` |

根目录只保留 `README.md`、`AGENTS.md`、`.gitignore`、`.gitattributes` 和
`.github/`。

---

## 4. 语言与编码

| 内容 | 语言 | 编码 |
|---|---|---|
| 文档、README、提交说明 | 简体中文 | UTF-8 |
| 代码标识符、注释、日志 | 英文 | ASCII |
| 面向用户的 App 文案 | 简体中文 | UTF-8 |

源码注释用英文，除非注释解释的是中文 UI 文案。不要在代码里混用中英文标识符。

行尾统一 LF，由 `.gitattributes` 强制。不要因为本机是 Windows 就把 Makefile、
shell 片段或 YAML 改成 CRLF，那会在 CI 上直接失败。

---

## 5. 构建与测试

### toolchain（本机可跑）

```bash
cd toolchain
pip install -e .
python -m pytest -q        # 69 项，必须全绿
python -m build            # 构建发行包
```

Python 3.10+，零运行时依赖。新增功能必须带测试；修 bug 必须先写能复现的测试。
`dstpack`、`macho`、`mods` 这三个模块涉及字节级格式，改动后跑全量测试。

### app 与 inject（需要 macOS）

本机是 Windows，无法编译 iOS 代码。本地只能做静态检查：

```bash
# C 语法检查（用桩头文件）
clang -fsyntax-only -Wall -Wextra -I <stub-dir> inject/changmods/changmods.c
```

完整编译交给 CI。推送后看 Actions 的 `Launcher IPA` 与 `Inject dylibs` 两个 job，
编译错误会直接暴露。不要凭记忆断言 ObjC API 能编译，让 CI 说话。

### CI

推送到 `main` 触发 `.github/workflows/build.yml`，三个 job：

| Job | Runner | 产物 |
|---|---|---|
| `Launcher IPA` | `macos-latest` | `launcher-ipa` |
| `Inject dylibs` | `macos-latest` | `inject-dylibs` |
| `Python package` | `ubuntu-latest` | `python-distributions` |

改了 `app/` 或 `inject/` 后必须等 CI 结果，不要只看本地静态检查就宣布完成。

---

## 6. 代码规范

### Python

- 标准 `dataclass`、类型注解、`from __future__ import annotations`；
- 错误继承各模块的基类（如 `PackError`、`MachOError`），不要裸抛 `Exception`；
- CLI 输出用 `cli._print` 统一序列化为 JSON，不要混用 `print` 调试输出；
- 大文件用流式读写（`CHUNK`），不要把 GB 级数据读进内存。

### Objective-C / C

- `-fobjc-arc`，不要手写 `retain` / `release`；
- 属性在头文件里 `readonly`，用类扩展重声明为 `readwrite`，不要直接写 ivar；
- 常量缓冲区大小用 `enum`，不要用 `static const`（会触发 VLA 警告）；
- UIKit selector 名以 SDK 头文件为准，不确定就让 CI 编译；
- 后台线程回调里改 UI 必须 `dispatch_async` 到主队列；
- ZIP 条目路径要拒绝绝对路径和 `..` 穿越。

### makefile

缩进必须是制表符，不是空格。构建产物写到 `build/`，不要污染源码目录。

---

## 7. 提交规范

提交信息第一行用英文祈使句，不超过 72 字符：

```text
Correct two UIKit selector names in the launcher
```

正文可空，复杂改动用空行隔开后写要点，每行不超过 80 字符。不要在提交信息里
写中文标点或全角空格。

一次提交只做一件事。重构、修 bug、加功能分开提交。

不要用 `git reset --hard` 或 `git checkout --` 清理工作区，除非用户明确要求。
工作区里有不相关改动时保持原样，不要顺手回滚。

---

## 8. 与用户协作

用户用简体中文交流，回复也用简体中文。

动手改文件前先说清要改什么、为什么。改完要说明验证方式：跑了哪些测试、
CI 是否通过、哪些部分没有验证。

遇到无法在本机验证的部分（iOS 编译、签名、真机安装），如实说明，不要编造
结果。CI 日志是唯一可靠的 ObjC 编译证据。

用户禁止修改的内容，例如其 PC 上的 DST 数据资源，只读检查，绝不写入。

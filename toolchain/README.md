# dstmlite

参考 DSTM 架构、从零实现的 DST 启动器工具链。洁净室产物，不含任何
Klei / Playdigious / 原启动器作者的代码或资源。

设计与实施计划见 [PLAN.md](../docs/PLAN.md)，逆向依据见
`docs/IPA_REVERSE_ANALYSIS.md` 与 `docs/DSTM_LAUNCHER_DESIGN.md`。

## 两条前提

**自带 IPA。** 工具不包含游戏引擎。所有命令都要求你提供自己合法拥有的
IPA 或解包结果，只在本地副本上操作，原文件不被修改。

**不做凭据与 DRM。** 没有实现、也不会实现 Steam / Klei 票据签发、会话伪造
或校验绕过。会话相关的接口是空的，需要使用者自己决定如何处理。

## 能做什么

| 能力 | 模块 | 状态 |
|---|---|---|
| 解析 Mach-O、注入 `LC_LOAD_DYLIB` | `macho` | 已实现并验证 |
| `.dstpack` 打包 / 解包 / 校验 | `dstpack` | 已实现并验证 |
| PC 模组导入、`modinfo.lua` 解析 | `mods` | 已实现并验证 |
| Steam Workshop 公开元数据 | `workshop` | 已实现；不自动下载或绕过权限 |
| 房间登记与自动进房 Lua | `room` | 已实现并验证 |
| EasyTier 隧道配置生成 | `tunnel` | 已实现 |
| PC 构建版本状态 | `version` | 已实现 |
| 引擎内路径重定向 | `inject/changmods` | 源码，需 macOS 编译 |
| 启动器运行时 | `inject/libdstmlauncher` | 源码，需 macOS 编译 |
| 系统分享导入 | `inject/DSTModImport` | 源码，需 macOS 编译 |

## 安装

```bash
pip install -e .
```

或直接用源码树：

```bash
$env:PYTHONPATH = "src"   # PowerShell
python -m dstmlite.cli --help
```

## 用法

```bash
# 查看二进制结构（只读）
dstmlite macho inspect Payload/dontstarvetogether.app/dontstarvetogether

# 注入启动器 dylib（会写 .orig 备份）
dstmlite macho inject app/dontstarvetogether \
  --dylib @executable_path/libdstmlauncher.dylib

# 从 PC data 目录打包，附 SHA-256 清单
dstmlite pack pack --src "D:/Steam/.../data" --out dstm_media_768513.dstpack --build 768513

# 校验（有清单比哈希，无清单退化为 CRC）
dstmlite pack verify dstm_media_768513.dstpack

# 只读查看包结构，1.8 GB 也只读中央目录
dstmlite pack inspect dstm_media_768513.dstpack

# 导入模组
dstmlite mod import mymod.zip --root mods
dstmlite mod list --root mods
dstmlite mod settings --root mods --out modsettings.lua

# 登记房间并生成自动进房状态
dstmlite room add home --ip 1.2.3.4 --port 10999 --password pw
dstmlite room autojoin home --out mods/dstm_auto_join.lua

# 生成隧道配置
dstmlite tunnel config 203.0.113.7 --out easytier.toml

# 版本状态
dstmlite version set . 768513 --pack-name dstm_media_768513.dstpack

# 引擎基线：默认 2.3.3，旧基线可显式选择
dstmlite engine show
dstmlite engine verify-ipa YourCopy.ipa --baseline 2.3.3
dstmlite engine verify-ipa YourCopy.ipa --baseline 2.3.1

# 只读查询公开 Workshop 元数据；获取内容仍走 Steam Client / SteamCMD
dstmlite workshop info 123456789
dstmlite workshop info "https://steamcommunity.com/sharedfiles/filedetails/?id=123456789"
```

## 实测结果

对真实 IPA 主程序副本做注入：

```text
before: 83 load commands, 6240 bytes padding
after : 84 load commands, 6176 bytes padding
delta : 64 bytes of load command added
size  : unchanged (in-place edit)
lost  : 0 of 63 dylibs
```

对真实 `dstm_media_768513.dstpack` 做只读检查：

```text
size      : 1,878,474,383 bytes
entries   : 9,466
unpacked  : 1,877,142,897 bytes
manifest  : none (original-style pack)
inspect in: 0.04s
```

原版包没有清单，这印证了校验逻辑在启动器 dylib 里而不在包里。`dstmlite`
打包时会额外写入 `manifest.json`，读取时兼容两种形态。

## 测试

```bash
python -m pytest -q
```

96 项，覆盖 Mach-O 解析与注入、打包往返与篡改检测、Lua 字面量解析、模组
导入、房间状态、隧道配置、版本状态、账号身份、引擎基线、Workshop 元数据和
CLI 全流程。

## 已知限制

- **注入依赖零填充。** 实测原 IPA 有 6240 字节填充，够用。若换到其他构建
  填充不足，会抛 `NoPaddingError`，需要整体后移 `__TEXT` 段，v1 不做。
- **注入会让签名失效。** 必须在 macOS 上重签，顺序不能反。
- **iOS 代码未编译验证。** 本机是 Windows，`inject/` 下只有通过语法检查的
  源码，未在 Xcode 中实际编译。
- **不处理贴图转码。** 从 PC `data` 直接打包得到的是 PC 原始资源；面向
  iOS 的贴图优化（KTEX 重编码）不在本项目范围。
- **隧道配置未对齐具体 EasyTier 版本。** 输出形态来自二进制中观察到的
  字符串，实际 schema 可能随版本变化。

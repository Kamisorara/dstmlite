# DSTM 复刻启动器实施计划

本文件是 `dstmlite` 项目的实施计划。目标是参考 DSTM 的架构，实现一套可以自行构建的
启动器工具链与 iOS 侧集成代码。

上游依据：

- `IPA_REVERSE_ANALYSIS.md`：静态证据与版本关系
- `DSTM_LAUNCHER_DESIGN.md`：行为级设计推断

---

## 0. 目标与边界

## 0.0 当前进度

截至 2026-12-27，工具链与 iOS 源码骨架已经覆盖：

| 能力 | 状态 | 说明 |
|---|---|---|
| 引擎基线校验 | 已实现 | `engine.py` 默认 2.3.3 砸壳基线，2.3.1 仍可选；注入前只读校验 IPA |
| `.dstpack` | 已实现 | 打包、清单校验、CRC 回退、解包和只读检查 |
| PC 模组导入 | 已实现 | `modinfo.lua` 解析、依赖提示和 `modsettings.lua` 生成 |
| Workshop 元数据 | 已实现 | 只读公开元数据；获取仍走 Steam Client / SteamCMD |
| 房间状态 | 已实现 | 房间登记与自动进房 Lua |
| 隧道配置 | 已实现 | EasyTier listeners 和 UDP 端口白名单生成 |
| Steam OpenID | 已实现 | 只验证 SteamID64，不保存密码或会话 |
| Klei 入口 | 已实现 | 只指向官方登录/奖励页 |
| iOS App UI | 骨架可用 | 数据包导入、账号、房间、PC 模组 ZIP 导入页面已接入口 |
| 自研路径 dylib | 骨架可用 | 模组强制重定向；PC 媒体存在才覆盖，缺失回退 IPA |
| 自研启动器 dylib | 骨架可用 | 读取版本/房间状态并生成自动进房文件 |
| 共享状态层 | 骨架可用 | 优先 App Group；无 entitlement 时回退沙盒 Documents |
| CI 路径测试 | 已接入 | macOS job 会运行 `changmods` 路径策略测试并 ad-hoc 签名 |
| 2.3.3 逆向结论 | 已记录 | 与完整砸壳基线完成 1,664 字节结构差异归因 |

尚未完成的关键项见“0.0.1 下一步”。

### 0.0.1 下一步

按依赖顺序推进：

1. 推送并等待 CI 编译 iOS 源码；确认 host path 测试和 ad-hoc 签名通过；
2. 用 2.3.3 基线对用户提供的 IPA 副本做注入后静态验证；
3. 完善 PC 模组来源适配：App ZIP 导入和公开 Workshop 元数据已可用；
   后续只补充依赖解析和本地缓存，不实现非授权下载或私有会话抓取；
4. 真机账号、资源和联机验证需要用户提供设备并单独执行；
5. 在工程修正确认前，不直接复制 DSTM 的机器码补丁；只从行为规格实现
   自有 hook 或状态层。

### 0.1 目标

产出一套"自带 IPA"的启动器实现，覆盖 DSTM 的四个核心能力：

| 能力 | 对应模块 |
|---|---|
| 把启动器 dylib 注入 IPA 主程序 | `macho.py` |
| 资源包打包 / 校验 / 解包 | `dstpack.py` |
| PC 模组导入与状态生成 | `mods.py` |
| 房间选择与自动进房状态 | `room.py` |
| EasyTier 隧道配置 | `tunnel.py` |
| PC 构建版本状态 | `version.py` |
| Steam 身份 / Klei 入口 | `account.py` |
| 固定引擎基线校验 | `engine.py` |
| 引擎内路径重定向 | `inject/changmods` |
| 运行时启动器 | `inject/libdstmlauncher` |
| 系统分享导入 | `inject/DSTModImport` |

### 0.2 三条硬边界

**边界一：不重新分发游戏引擎。**

`dontstarvetogether` 是 Klei / Playdigious 的版权代码。本项目不包含、不拷贝、不上传该
二进制。所有命令都要求操作者提供自己合法拥有的 IPA，工具只在本地副本上工作。

**边界二：洁净室实现。**

`libmodmgr.dylib` 是第三方作者的专有代码。本项目不反编译、不复制它的实现，只依据已经
记录在案的**行为规格**从零编写。因此产物是功能等价物，不是同一份代码；内部结构、类名、
文件格式细节都与原版不同，这是有意为之。

**边界三：不实现凭据提取与 DRM 绕过。**

Steam / Klei 会话模块只提供"由用户提供自己的会话"的接口占位。不实现票据伪造、
session 盗取、账号校验绕过或任何规避正版验证的逻辑。

### 0.3 环境限制

| 项目 | 状态 |
|---|---|
| 当前系统 | Windows，PowerShell |
| Python | 3.14.8 / 3.10.11 可用 |
| macOS + Xcode | 不可用 |
| iOS 编译 / 签名 | 本机无法执行 |

因此：Python 工具链在本机完整实现并测试；iOS 侧只产出可编译源码骨架与构建说明，
编译签名需在 macOS 上完成。

---

## 1. 架构决策

### 1.1 为什么工具链用 Python

资源打包、哈希校验、Lua 生成、Mach-O 解析都是"一次性脚本 + 强调试需求"的场景。
Python 的 `zipfile` / `hashlib` / `struct` 足够，且无构建步骤，Windows 与 macOS 行为一致。

### 1.2 为什么自己写 Mach-O 注入器

常规做法依赖 macOS 上的 `insert_dylib` 或 `optool`。自己实现的好处是注入步骤可以在
任意平台复现，便于做自动化验证，也不必为了改一条 load command 而准备一台 Mac。

代价是要自己处理页对齐与签名失效问题，见 1.4。

### 1.3 为什么给 dstpack 加清单

实测原版 `dstm_media_768513.dstpack` 是**纯资源树 ZIP**：

```text
entries: 9466
top-level: anim, bigportraits, databundles, fx, images, levels, minimap, movies, sound
非资源文件: 0
```

也就是说它内部没有任何完整性元数据，校验逻辑完全在外部 dylib 里。

`dstmlite` 采用**可选清单**设计：打包时写入 `manifest.json`（逐文件 SHA-256 + 构建号），
校验时若存在清单则逐文件比对，不存在则退化为 ZIP CRC 校验。这样既能校验自己的包，
也不会破坏对原版包的读取。

### 1.4 Mach-O 注入的约束

注入 `LC_LOAD_DYLIB` 需要在 load command 区末尾找到足够大的零填充。若二进制没有填充，
就需要整体后移 `__TEXT` 段并重算偏移，同时会使原有代码签名失效。

v1 的策略是：**有填充则注入，无填充则明确报错**，不静默降级。签名问题在 macOS 上用
`codesign -f -s <identity>` 重签解决，文档中说明。

### 1.5 为什么 iOS 侧用 syscall interpose

引擎里 `scripts/mods`、`../mods` 这类路径是硬编码的。与其 patch 大量调用点，不如在
`open` / `stat` / `opendir` 这一层做重定向。这与原版思路一致，但实现是独立的。

---

## 2. 模块规格

### 2.1 `macho.py`

```text
parse(path) -> MachO            # 头、load commands、已链接 dylib 列表
inject_dylib(path, dylib_path)  # 写入 LC_LOAD_DYLIB，更新 ncmds / sizeofcmds
```

约束：

- 只支持 64 位 Mach-O（`0xfeedfacf`），不支持 fat binary 切片以外的场景；
- 注入前检查填充，不足则抛 `NoPaddingError`；
- 修改前备份原文件。

### 2.2 `dstpack.py`

```text
inspect(path)          # 列出条目、大小、CRC，只读
pack(src, dst, build)  # 从 PC data 目录打包，附 manifest.json
unpack(path, dst)      # 解包
verify(path)           # 清单优先，其次 ZIP CRC
```

清单结构：

```json
{
  "format": "dstpack",
  "version": 1,
  "build": "768513",
  "created": "2026-12-25T00:00:00Z",
  "files": [
    { "path": "anim/abigail.zip", "size": 35514, "sha256": "..." }
  ]
}
```

### 2.3 `mods.py`

```text
parse_modinfo(text) -> ModInfo      # 解析 Lua 字面量，非完整 Lua 解释器
import_zip(zip, mods_root) -> ModRecord
write_modsettings(mods, path)       # 生成 ForceEnableMod 列表
resolve_dependencies(mods) -> list  # 依赖缺失检测
```

`modinfo.lua` 是 Lua 表面量量，需要处理注释、单双引号、转义、数字、布尔、数组与哈希混合的
table。不做完整 Lua 语义，只做字面量求值。

### 2.4 `room.py`

房间登记与自动进房状态生成。生成格式与逆向出的模板一致：

```lua
return { ip="%@", port=%d, password="%@", ts=%lld, nonce="%@" }
```

对应字段：`ip` 字符串、`port` 整数、`password` 字符串、`ts` Unix 秒、`nonce` 随机十六进制。

### 2.5 `tunnel.py`

生成 EasyTier 配置，形态与二进制中观察到的一致：

```toml
listeners = ["udp://0.0.0.0:0", "tcp://0.0.0.0:0"]
udp_whitelist = ["10998-11005"]
```

并输出本地端口映射表：`127.0.0.1:<local> -> <remote>:<port>`。

### 2.6 `version.py`

维护两层落点：

- `dstm-version.txt`：纯文本构建号；
- `dstm_pc_version.lua`：`return { pc_version = "768513", ... }`。

外加一份 JSON 状态记录包名与哈希，供 CLI 查询。

### 2.7 `cli.py`

统一入口，子命令：

```text
macho  inspect | inject
engine show | verify | verify-ipa
pack   inspect | pack | unpack | verify
mod    import | list | settings | check
room   add | list | autojoin
tunnel config
version show | set
account steam-url | steam-verify | steam-profile | steam-inventory | klei-url | state
```

---

## 3. iOS 侧骨架

三个组件，均为源码，需 macOS 编译：

| 组件 | 形态 | 职责 |
|---|---|---|
| `inject/changmods/changmods.c` | dylib | interpose 文件函数，重定向模组路径 |
| `inject/libdstmlauncher/` | dylib | 启动器运行时：状态读取、UI 覆盖层、自动进房写入 |
| `inject/DSTModImport/` | appex | Share Extension，接收 zip 并回调主应用 |

注入顺序（`Makefile`）：

```text
1. 拷贝 IPA 解包结果到工作副本
2. clang 编译 changmods + libdstmlauncher（arm64, iOS）
3. dstmlite macho inject 主程序
4. 拷入 Frameworks / PlugIns
5. plutil 调整 Info.plist
6. codesign 重签
```

---

## 4. 里程碑

| 编号 | 内容 | 验收方式 |
|---|---|---|
| M1 | `macho.py` 解析与注入 | 对真实二进制副本注入后能重新解析出新 load command |
| M2 | `dstpack.py` 打包与校验 | 小样本往返一致；能只读 inspect 原版 1.88 GB 包 |
| M3 | `mods.py` 模组管线 | 合成模组 zip 导入、`modinfo.lua` 解析、`modsettings.lua` 生成 |
| M4 | `room.py` 房间与自动进房 | 生成的 Lua 与逆向模板逐字段一致 |
| M5 | `tunnel.py` 隧道配置 | 输出配置含 listeners / udp_whitelist / 端口映射 |
| M6 | `version.py` 版本状态 | 两层落点内容一致 |
| M7 | `cli.py` 串联 | 全部子命令可跑通 |
| M8 | iOS 源码骨架 | 源码结构完整，构建说明清晰 |
| M9 | 端到端演练 | 对真实 IPA 副本完成注入，主程序仍可解析 |

---

## 5. 验证策略

**单元测试**：每个模块独立测试，覆盖正常路径与边界（空包、缺 modinfo、无填充二进制）。

**集成验证**：

- 拷贝 `ipa_extracted/Payload/dontstarvetogether.app/dontstarvetogether` 到临时目录，
  注入后重新解析，确认 `ncmds` 增一、新 dylib 出现在列表中、文件其余部分字节不变；
- 对真实 `.dstpack` 只做 `inspect` 与 `verify`，不写入。

**不做的事**：不在本机尝试安装到设备、不模拟 Klei 服务端、不测试真实联机。

账号边界：Steam OpenID 不接触密码，只按官方协议验证 SteamID64；Steam 库存
适配器只读取公开可见库存；Klei 皮肤不通过第三方伪造会话获取，而是保留官方
`accounts.klei.com/login/auto` 入口并让官方引擎完成同步。相关公开依据：

- Steamworks 用户验证与所有权：
  <https://partner.steamgames.com/doc/features/auth>
- Steamworks Web API 概览：
  <https://partner.steamgames.com/doc/webapi_overview>
- Steam Web API / OpenID 入口：
  <https://steamcommunity.com/dev>
- Steamworks ISteamUser 接口：
  <https://partner.steamgames.com/doc/webapi/ISteamUser>

Klei 没有公开、稳定的玩家皮肤 API；不要猜测或转用未签名的私有客户端接口。

---

## 6. 已知风险

| 风险 | 影响 | 应对 |
|---|---|---|
| 注入后代码签名失效 | 设备拒绝加载 | macOS 上重签，文档说明 |
| 二进制无零填充 | 注入失败 | 明确报错，不静默降级 |
| EasyTier 配置 schema 随版本变化 | 隧道起不来 | 配置生成集中在一处，便于调整 |
| `modinfo.lua` 含非字面量表达式 | 解析失败 | 降级为"未识别"，不中断导入 |
| PC 资源与 iOS 引擎不匹配 | 崩溃或贴图异常 | 版本状态显式记录构建号，不自动混用 |
| 平台条款风险 | 账号风险 | 文档中持续提示，不提供规避手段 |

---

## 7. 不在本项目范围内

- 重新实现 DST 网络协议（由引擎本身负责，不改）
- Steam / Klei 账号密码登录、私有会话抓取与票据签发
- 资源贴图转码管线（KTEX 重编码）需要的专用工具链
- 破解、绕过或规避任何正版校验
- 分发任何 Klei / Playdigious / 第三方作者的原始二进制

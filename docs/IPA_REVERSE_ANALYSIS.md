# DSTM 启动器 / 饥荒联机 iOS IPA 逆向分析记录

分析对象：

```text
D:\SoftWare\Games\饥荒联机版ios_pc启动器\饥荒联机Chang版PC端-iOS\DSTM启动器-PC端版-v1.9.42.ipa
```

解包输出：

```text
D:\Data\Code\reverse\DST_MOBIOLE_PC\ipa_extracted\Payload\dontstarvetogether.app
```

分析时间：2026-12-25

---

## 1. 结论摘要

这个 IPA **不是 Windows PC 版《饥荒联机版》，也不是 PC 程序模拟器**。

它本质上是：

> 一个被第三方改造的 iOS 版《饥荒联机版》客户端 + 启动器 / 模组管理器 / PC 内容兼容层。

所谓“PC 端版”更准确的理解是：

- 运行本体仍然是 **iOS arm64 的 DST 移植引擎**；
- 通过第三方动态库补上 PC 资源包、PC 模组导入、Steam/Klei 会话、房间隧道等能力；
- 尝试让 iOS DST 引擎连接 PC 生态中的房间或服务器；
- 不是把 Windows PC 版 `dontstarve.exe` 或 x86/x64 引擎跑在 iOS 上。

主 bundle 是：

```text
Payload/dontstarvetogether.app
```

主可执行文件是：

```text
Payload/dontstarvetogether.app/dontstarvetogether
```

---

## 2. 原 IPA 文件信息

| 项目 | 值 |
|---|---|
| 文件名 | `DSTM启动器-PC端版-v1.9.42.ipa` |
| 原始大小 | `94,676,440` 字节 |
| 解压后文件数 | `701` |
| 解压后总大小 | 约 `118 MB` |
| SHA-256 | `7BB132E5CD1B6DFD40705B993674F6B4C822891A234ADE69DAE154F0A6452618` |

7-Zip 解包结果：

```text
Files: 701
Size: 118420898
Compressed: 94676440
Everything is Ok
```

---

## 3. Info.plist 关键信息

关键文件：

```text
Payload/dontstarvetogether.app/Info.plist
```

| 键 | 值 | 含义 |
|---|---|---|
| `CFBundleDisplayName` | `饥荒联机·PC` | 显示为“PC”版本 |
| `CFBundleIdentifier` | `com.playdigious.dst.pc` | 非官方 App Store bundle ID |
| `CFBundleExecutable` | `dontstarvetogether` | 主引擎可执行文件 |
| `CFBundleShortVersionString` | `2.3.3` | 内容/应用版本标记 |
| `CFBundleVersion` | `2` | 构建号 |
| `DSTMReleaseVersion` | `1.9.42` | DSTM 第三方启动器版本 |
| `DSTMPackEdition` | `pc-only` | 第三方标记：PC-only 内容模式 |
| `DSTMPackMode` | `thin` | 精简包模式，需要外部数据包 |
| `CFBundleSupportedPlatforms` | `iPhoneOS` | 明确是 iOS 平台 |
| `MinimumOSVersion` | `15.0` | 最低 iOS 15 |
| `UIRequiredDeviceCapabilities` | 包含 `arm64` | 要求 arm64 |
| `CFBundleURLSchemes` | `dstmodmgrpc` | 自定义 URL Scheme，用于导入/联动 |

### 与官方包的差异

官方 App Store《Don't Starve Together》的 bundle ID 是：

```text
com.playdigious.dst
```

而这个改造包是：

```text
com.playdigious.dst.pc
```

因此它不是官方 App Store 原包，而是改过身份、加入第三方组件的分发包。

参考来源：

- <https://itunes.apple.com/lookup?id=6474194438>
- <https://apps.apple.com/us/app/dont-starve-together/id6474194438>

---

## 4. 主引擎架构

### 4.1 主可执行文件

路径：

```text
Payload/dontstarvetogether.app/dontstarvetogether
```

| 项目 | 结果 |
|---|---|
| 格式 | Mach-O |
| 架构 | arm64 / aarch64 |
| 地址宽度 | 64 bit |
| 类型 | Executable |
| 大小 | `14,829,952` 字节 |

`llvm-readobj` 输出的关键信息：

```text
Format: Mach-O arm64
Arch: aarch64
AddressSize: 64bit
FileType: Executable
CpuType: Arm64
```

主程序链接了大量 iOS 系统库，包括：

- UIKit
- Metal / MetalKit
- OpenGLES
- AVFoundation / AVFAudio
- GameController
- GameKit
- StoreKit
- WebKit
- Security
- SystemConfiguration

这说明它是标准 iOS 游戏程序，不是 Windows PE/x86/x64 程序。

### 4.2 Mach-O 修改状态

结论：这个主程序**不是官方 iOS 引擎的原样拷贝**。

它更像是：

```text
疑似官方 2.3.3 iOS 解密基座（结构与官方导出包一致）
  + 注入两个第三方 dylib load command
  + 多处 __TEXT,__text 内的定点机器码修改 / hook 跳板
  + 重新生成代码签名
```

取证依据：

| 证据 | 结论 |
|---|---|
| `CFBundleShortVersionString=2.3.3`，SDK 为 `27.2` | 与本地旧项目留档的 2.3.1 基座不是同一构建 |
| SHA-256 和文件大小均不同于 2.3.1 原版/补丁版 | 不是旧项目产物的直接复用 |
| `ChangMods.dylib` 与 `libmodmgr.dylib` 位于 `LC_DATA_IN_CODE` 后、`LC_CODE_SIGNATURE` 前 | 典型的后期 dylib 注入，再重签 |
| Mach-O 只有 5 个标准 segment | 没有 2.3.1 渠道 dump 里的 `__IPF_*` 额外段 |
| 某处受限内容判定函数与 2.3.1 补丁态语义指纹一致，而 2.3.1 原版是原始判断流程 | 主程序内至少存在一处引擎机器码定点修改 |
| 常见日志刷屏补丁锚点仍处于原始调用状态 | 不是旧项目 2.3.1 三补丁二进制的整体搬运 |
| 184 条编译器断言路径从 `/Users/julesm/DoNotStarveTogether/` 根改为 `/Volumes/Benjamin/Repositories/DST_fix/` | 构建源码根改变；该字符串本身不能证明构建者是官方或第三方 |

#### 4.2.1 已确认的引擎修改类型

把 DSTM 1.9.12 / 1.9.15 / 1.9.17 / 1.9.36 / 1.9.39 / 1.9.42 的主程序互相比较后，可以确认以下分层事实：

| 层级 | 结论 |
|---|---|
| 受限角色判定 | 主程序已经把某个购买/受限角色出生判定改成直接通过。该行为属于权利校验相关修改。 |
| Hook 跳板表 | 引擎内存在一组可空函数指针跳板。1.9.12 已有约 23 个，1.9.15 增加 1 个，后续保持不变。 |
| zlib hook | `libmodmgr.dylib` 的指针表明确引用其中两个 hook 槽，目标分别是 zlib 解压初始化和压缩初始化路径。 |
| 版本/修订 hook | 1.9.15 在一个与版本/修订校验相关的调用点加入 hook；该 hook 若无外部函数指针则回到原始逻辑。 |
| 内部构建号 | 1.9.36 起主程序内的 `768513` 版本标记和对应常量同步变成 `768999`。 |
| 1.9.42 引擎本体 | 1.9.36 / 1.9.39 / 1.9.42 的可执行代码区一致，三者差异主要在签名、链接编辑元数据和 `libmodmgr.dylib`。 |

这些 hook 的形式是：先把原始 `BL` 改为进入跳板；跳板读取 `__DATA` 尾部的函数指针槽，如果槽为空就跳回原函数，否则调用第三方提供的处理函数。静态看，并非所有槽都由当前 `libmodmgr.dylib` 安装，部分是预留/休眠点。

因此，不能把它描述为“完全干净的官方引擎”。结合 4.2.2 与
[DSTM_ENGINE_BASELINE_AUDIT.md](DSTM_ENGINE_BASELINE_AUDIT.md)，当前证据支持的方向是：
**一个结构与官方 2.3.3 导出基座一致的解密基座，加上 DSTM 的 hook 跳板、
版本标记、dylib 注入和重签处理**。

由于本地官方 2.3.3 导出包的代码区仍是 FairPlay 加密态，不能证明上面这一处
就是全部修改。要做完整字节级证明，必须拿到同一构建号、同一渠道、同一 SDK
产出的官方解密基座后逐段对比。公开仓库中只保留取证结论，不记录可复现的
绕过补丁配方。

#### 4.2.2 与 2.3.1 原版对比（2026-12-27 补充）

对比基线：

```text
D:\SoftWare\Games\饥荒联机版IPA\砸壳正版\饥荒联机版_2.3.1_ipa.store.ipa
```

该 IPA 的主程序 cryptid = 0（已砸壳），入口函数指令序列与改造版一致（仅数据地址不同），可以直接对比。

段与代码量：

| 项目 | 2.3.1 原版 | 1.9.42 改造版 |
|---|---|---|
| segment 数 | 10（含 `__IPF_BOOT` / `__IPF_INIT` / `__IPF000` / `__DATA_F001` / `__DATA_DIRTY`） | 5（标准段） |
| `__text` 大小 | `0x8FEB50` | `0x907A60`（+`0x8910`） |
| 函数起点数 | 43,288 | 43,437（+149） |
| 符号数 | 2,938 | 2,949 |

关键更正——基座来源：

改造版 `__cstring` 中的 184 条编译器断言路径全部指向
`/Volumes/Benjamin/Repositories/DST_fix/`；而 2.3.1 原版有 184 条
`/Users/julesm/DoNotStarveTogether/` 路径。按文件名对齐后，两侧源文件集合
几乎一致，只有 3 条断言的行号不同。`iOSCloudSaves` 在 2.3.1 中已有 40 条，
DSTM 2.3.3 增加到 50 条。

这说明 1.9.42 的引擎层来自一次以 `DST_fix` 为源码根的构建，但该字符串本身
不能证明构建者是 Klei 内部还是第三方。后续获得的官方导出 2.3.3 加密包显示，
它与 DSTM 主程序的文件大小、段/节布局、函数起点和符号表完全一致；因此旧的
“非官方整体重编译”结论过强，应改为“结构与官方同版本基座一致，代码区仍需
解密基线才能完整归因”。

DSTM 后处理证据（在同版本基座之上）：

| 检查 | 2.3.1 原版 | 1.9.42 改造版 |
|---|---|---|
| `__DATA` 尾部跳板模式（`ADRP;LDR;CBZ;BR`） | 0 处 | 25 个槽 / 36 个调用点 |
| 三个跳板调用点回溯 2.3.1（偏移 `0x3288`） | 原始直接 `BL` | 已改成 `BL 跳板` |
| `768513` / `768999` 版本标记 | 两者都不存在 | `__text` 内联字符串 `768999`（`0x1006C0B38`）+ 常量 `0xBBBE7`，机器级补丁 |

三个可字节级验证的调用点是 `0x100699520`、`0x100699690`、`0x1006B5494`：
在 2.3.1 的对应位置（偏移 `0x3288`）都是直接 `BL` 原函数，说明这些点
在编译后被改成跳板。其余 33 个 hook 调用点所在函数在 2.3.1 → 2.3.3
之间有正当的功能更新（如云存档），在没有官方 2.3.3 成品基座的情况下，
无法把“引擎更新”与“DSTM 补丁”完全分离。

结论修正：引擎层来自一次以 `DST_fix` 为源码根的构建；hook 跳板与版本
标记是编译后的机器级补丁（2.3.1 无此模式；官方 2.3.3 的可读未加密区域
未见 `768999`，但代码区仍加密）。两个阶段都存在。

### 4.3 非官方动态库

主可执行文件额外加载了两个非官方动态库：

```text
@executable_path/ChangMods.dylib
@executable_path/libmodmgr.dylib
```

这两个库是判断该包性质的核心证据。

---

## 5. 自定义组件

### 5.1 `libmodmgr.dylib`

路径：

```text
Payload/dontstarvetogether.app/libmodmgr.dylib
```

大小：

```text
13,042,704 字节，约 12.44 MB
```

它是一个大型第三方启动器 / 模组管理 / 联机辅助库。

静态字符串中包含大量相关功能痕迹：

#### PC 内容同步

```text
pc_version_sync
pc_version
dstm_pc_version
.dstm_pc_version.lua
dstm-version.txt
pc_version_updated
version_str
dstm_media_768513.dstpack
.dstpack
.dstpack.zip
```

说明它管理 PC 版本号和 PC 资源包。

#### Steam / Klei 会话

```text
.dstm_steam_sess.enc
.dstm_klei_sess.enc
cluster_token.txt
SteamTicket
KleiToken
ClientToken
Authentication.BeginAuthSessionViaQR#1
Authentication.PollAuthSessionStatus#1
Authentication.GenerateAccessTokenForApp#1
DSTMAuth
```

说明它处理 Steam/Klei 相关登录、会话、票据或凭据。

#### 房间 / 自动进房

```text
dstm_room
room_id
room_passwd
room_game
dstm_auto_join
client_save/dstm_auto_join
mods/.dstm_auto_join.lua
return { ip="%@", port=%d, password="%@", ts=%lld, nonce="%@"... }
```

说明它会把远端房间的 IP、端口、密码等信息写入自动进房状态，然后让 DST 引擎执行加入逻辑。

#### 服务器列表 / 服务器查询

```text
ContentServerDirectory.GetServersForSteamPipe#1
cell_id
max_servers=20
room_join
serverlist
```

说明它有获取或筛选 PC 服务器列表的逻辑。

#### EasyTier 隧道

`libmodmgr.dylib` 中嵌入大量 EasyTier 相关路径和符号。EasyTier 是开源 mesh VPN：

<https://github.com/EasyTier/EasyTier>

相关配置片段：

```text
listeners = ["udp://0.0.0.0:0", "tcp://0.0.0.0:0"]
udp_whitelist = ["10998-11005"]
bind_addr = "%s:10998"
dst_addr = "%s:10998"
127.0.0.1:(10999/10998) -> %s:%u
```

DST 常用游戏端口就在 `10998-11000` 一带。这里说明 DSTM 会通过虚拟局域网 / 隧道 / 端口转发方式，让 iOS 引擎能够访问 NAT 后面的 PC 服务器。

### 5.2 `ChangMods.dylib`

路径：

```text
Payload/dontstarvetogether.app/ChangMods.dylib
```

大小：

```text
86,352 字节
```

这是一个小型路径重定向 / 模组加载辅助库。

关键字符串：

```text
%s/Documents/DoNotStarveTogether/mods
modsettings.lua
scripts/mods
_changmods_init
```

它的符号表显示它 interpose 了常见 POSIX 文件函数：

```text
my_open
my_fopen
my_stat
my_lstat
my_access
my_opendir
my_readdir
my_closedir
my_rewinddir
```

初始化逻辑 `_changmods_init` 使用：

```c
HOME
%s/Documents/DoNotStarveTogether/mods
```

拼接模组根目录，并创建目录。

用途：

- 把 DST 引擎尝试读取的 `scripts/mods` / `../mods` 路径重定向；
- 让引擎读取 `Documents/DoNotStarveTogether/mods` 下的 PC 模组；
- 忽略 `.off` / `.disabled` 后缀的模组；
- 对 `modsettings.lua` 做特殊处理。

### 5.3 `DSTModImport.appex`

路径：

```text
Payload/dontstarvetogether.app/PlugIns/DSTModImport.appex
```

关键 Info.plist 信息：

| 键 | 值 |
|---|---|
| `CFBundleDisplayName` | `饥荒PC模组导入` |
| `CFBundleIdentifier` | `com.playdigious.dst.pc.ModImport` |
| `CFBundleExecutable` | `DSTModImport` |
| `NSExtensionPointIdentifier` | `com.apple.share-services` |
| 支持附件数 | 最多 25 |
| 支持文件数 | 最多 25 |

它是一个 iOS Share Extension，用于接收外部分享的 zip / 文件并导入主应用。

二进制中相关字符串：

```text
copyItemAtURL:toURL:error:
loadFileRepresentationForTypeIdentifier:completionHandler:
public.zip-archive
public.file-url
dstmodmgrpc
://import
DSTModImportPC
[DSTModImport] copy failed %@
```

功能是导入 PC 模组压缩包。

---

## 6. 数据包分析

数据包路径：

```text
D:\SoftWare\Games\饥荒联机版ios_pc启动器\饥荒联机Chang版PC端-iOS\数据包\dstm_media_768513.dstpack
```

### 6.1 基本信息

| 项目 | 值 |
|---|---|
| 文件名 | `dstm_media_768513.dstpack` |
| 大小 | `1,878,474,383` 字节，约 `1.88 GB` |
| 格式 | ZIP 容器 |
| 文件头 | `50 4B 03 04`，即 `PK..` |
| SHA-256 | `D48196ECEC6D3EA42F955648E0B6089BD4AF8373B331F6978482DA791E845971` |

7-Zip 校验结果：

```text
Everything is Ok
Files: 9466
Size: 1877142897
Compressed: 1878474383
```

这个数据包有效。

### 6.2 顶层目录统计

| 目录 | 文件数 | 大小约 |
|---|---:|---:|
| `anim` | 7314 | 808.96 MB |
| `sound` | 213 | 604.97 MB |
| `images` | 1355 | 161.57 MB |
| `movies` | 1 | 90.29 MB |
| `databundles` | 4 | 48.43 MB |
| `bigportraits` | 382 | 42.43 MB |
| `levels` | 164 | 27.32 MB |
| `minimap` | 8 | 5.11 MB |
| `fx` | 25 | 1.10 MB |

### 6.3 文件类型统计

| 扩展名 | 数量 | 类型含义 |
|---|---:|---|
| `.zip` | 3722 | DST 动画/资源子包 |
| `.dyn` | 3596 | 动态资源/动画相关数据 |
| `.tex` | 1550 | 贴图资源 |
| `.xml` | 383 | 资源描述/图集元数据 |
| `.fsb` | 154 | FMOD 音频库 |
| `.fev` | 59 | FMOD 事件描述 |
| `.bin` | 1 | 二进制数据 |
| `.ogv` | 1 | Ogg Theora 视频 |

### 6.4 重点内容

`databundles/` 下包含：

```text
databundles/anim_dynamic.zip
databundles/bigportraits.zip
databundles/fonts.zip
databundles/images.zip
```

`movies/` 下只有一个：

```text
movies/intro.ogv
```

最大的单个文件：

| 文件 | 大小 |
|---|---:|
| `movies/intro.ogv` | 约 90.29 MB |
| `sound/meta5.fsb` | 约 81.58 MB |
| `sound/music.fsb` | 约 66.54 MB |
| `sound/together.fsb` | 约 61.36 MB |

### 6.5 数据包结论

这个数据包是 **PC 资源 / 媒体包**。

它主要包含：

- 动画；
- 贴图；
- 音效；
- 音乐；
- 大头像；
- 关卡/地图资源；
- 小地图资源；
- 字体；
- 开场动画。

它不包含 PC 引擎、Windows 可执行文件，也不包含完整 PC 版游戏逻辑。引擎仍在 IPA 主程序里。

文件名中的 `768513` 很可能对应 Klei/PC 构建号。

Klei 构建页面参考：

<https://kleiforums.com/game-updates/dst/768513-r2862/>

---

## 7. 版本号关系

这里不能只看一个版本号，实际涉及多层版本：

| 层级 | 示例值 | 作用 |
|---|---|---|
| DSTM 启动器版本 | `1.9.42` | 第三方启动器自己的版本 |
| iOS bundle 应用版本 | `2.3.3` | IPA 内的应用/内容标记 |
| Klei 构建号 | `768513` | Klei 构建标识 |
| 内部协议修订号 | 未知具体值 | 联机握手兼容性判断 |
| App Store 官方版本 | 官方查询接口显示 `1.3.0` | 官方包发行版本 |

真正决定能不能联机的不是外层 App 版本号，而是 DST 引擎内部的：

```text
protocol_version
revision
client_base_revision
version_server_revision
IsRevisionCompatible
```

主程序中存在这些字符串：

```text
Version Mismatch: Server: %i Client: %i
Protocol version mismatch
ID_INCOMPATIBLE_PROTOCOL_VERSION
ID_DST_INCOMPATIBLE_PROTOCOL_VERSION
IsRevisionCompatibleEi
client_base_revision
version_server_revision
```

因此，如果客户端和 PC 服务器的内部协议修订号不兼容，服务器会拒绝连接。

### 7.1 数据包资源来源判断

`dstm_media_768513.dstpack` 里的资源应理解为 **PC 构建 768513 的媒体资源**，而不是官方 iOS 包自带的移动端资源。

判断依据如下：

| 证据 | 说明 |
|---|---|
| 文件名为 `dstm_media_768513.dstpack` | `768513` 对应 Klei/DST 构建号，而不是 iOS App Store 版本号 |
| `libmodmgr.dylib` 中有 Steam depot 下载字符串 | 包括 `steam_download`、`download_steam_app`、`depot/%u/manifest/...`、`depot/%u/chunk/%@` |
| 数据包目录结构为 DST PC 资源形态 | `anim`、`images`、`sound`、`levels`、`minimap`、`bigportraits`、`databundles` 等 |
| 数据包内资源时间戳集中在 2026-12-19 | 与 Klei 构建页面 `768513 / r2862` 的发布日期一致 |
| IPA 内置 `data` 是另一套精简移动端资源 | 包体较小，且包含 `klump.zip`、`shaders.zip` 等移动端包体结构 |
| 数据包内 `databundles/images.zip` 与 IPA 内置版本大小接近但不相同 | 分别是 `18,781,344` 和 `18,785,970` 字节，说明不是同一个容器 |

需要注意：这些资源虽然是 PC 构建来源，但**不是 PC 引擎**。它们仍然是 DST 的跨平台资源格式，例如：

```text
anim/*.zip
images/*.tex
sound/*.fsb
levels/*
minimap/*
databundles/*.zip
```

iOS DST 引擎本身可以读取这些 DST 资源格式；DSTM 只是让 iOS 引擎优先加载/混合加载 PC 构建对应的媒体资源。

因此准确表述是：

```text
数据包 = PC 构建来源的资源，由 iOS DST 引擎读取
引擎   = iOS arm64 引擎，不来自 PC 可执行文件
```

它不是“手机版资源”，也不是“把 PC 引擎搬到了手机上”；而是“PC 版资源 + iOS 引擎”的组合。

### 7.2 与本机 PC 版安装的只读对照

本机 PC 版安装位置：

```text
D:\SteamLibrary\steamapps\common\Don't Starve Together
```

Steam App ID：

```text
322330
```

本机 PC 版关键版本信息：

| 项目 | 值 |
|---|---|
| `version.txt` | `768736` |
| Steam 安装 buildid | `27519578` |
| Steam 目标 buildid | `27588026` |
| 安装大小 | `4,557,835,022` 字节 |
| 主程序 | `bin64/dontstarve_steam_x64.exe` |

PC 版 `data` 目录统计：

| 目录 | 文件数 | 大小约 |
|---|---:|---:|
| `anim` | 7309 | 1572.62 MB |
| `images` | 1359 | 1017.57 MB |
| `sound` | 216 | 1005.79 MB |
| `bigportraits` | 382 | 271.39 MB |
| `databundles` | 9 | 174.39 MB |
| `movies` | 1 | 102.83 MB |
| `levels` | 164 | 78.36 MB |
| `haptics` | 1762 | 5.15 MB |
| `minimap` | 8 | 18.78 MB |
| `fx` | 25 | 3.70 MB |

PC 版包含 DSTM 数据包没有的：

```text
data/databundles/scripts.zip
data/databundles/shaders.zip
data/haptics
data/unsafedata
```

其中 PC 的 `data/databundles/scripts.zip` 大小为 `57,969,856` 字节；DSTM 数据包没有这个文件。

### 7.3 DSTM 数据包与本机 PC 资源的文件名对照

将 `dstm_media_768513.dstpack` 内的 9466 个文件映射到本机 PC 的 `data` 目录：

| 项目 | 数量 |
|---|---:|
| 数据包文件 | 9466 |
| 在 PC `data` 中找到同名文件 | 9456 |
| 大小完全相同 | 471 |
| 在 PC `data` 中缺失 | 10 |
| 同名但大小不同 | 8985 |

这说明：

1. 数据包的文件组织来源于 PC `data` 资源树；
2. 但不是当前 PC 安装的原样复制；
3. 大部分资源经过 DSTM 重打包或格式转换；
4. 数据包名 `768513` 与当前 PC `version.txt=768736` 不一致，二者不是同一个构建。

抽查示例：

#### `anim/abigail_attack_fx.zip`

| 位置 | `anim.bin` | `atlas-0.tex` | `build.bin` |
|---|---:|---:|---:|
| DSTM 包 | 35514 | 34892 | 2897 |
| 当前 PC | 35514 | 21960 | 2897 |

`anim.bin` 和 `build.bin` 长度一致，说明动画逻辑/骨架数据同源；`atlas-0.tex` 大小和 KTEX 头不同，说明贴图被重新编码。

#### `databundles/images.zip`

| 位置 | 容器大小 | 条目数 | `images/avatars.tex` |
|---|---:|---:|---:|
| 当前 PC | 33,934,082 | 755 | 1,398,246 |
| DSTM 包 | 18,781,344 | 763 | 225,084 |

同样的图片资源在 DSTM 包中明显更小，说明贴图被面向移动端重新压缩或转码。

### 7.4 更准确的来源结论

`dstm_media_768513.dstpack` 不是手机官方资源的原样集合，也不是 PC 资源的原样复制。

更准确的描述是：

```text
来源：PC DST 资源树
处理：DSTM 面向 iOS 做选择性重打包/贴图优化
内容：媒体资源为主，不含 PC 引擎和 PC scripts
用途：由 iOS arm64 DST 引擎读取
```

因此不能把它简单称为“手机资源包”或“PC 原版资源包”。最准确的说法是：

> 以 PC DST 资源为来源、面向 iOS 移动引擎优化后的 DSTM 媒体资源包。

---

## 8. iOS 引擎如何连接 PC 服务器

官方移动端本身不支持 PC/主机跨平台联机。Playdigious FAQ 明确说明：

> Unfortunately not, and it is not planned to add it. You can only play with mobile players, it is not possible to play with a PC or a console player!

来源：

<https://playdigious.helpshift.com/hc/en/39-don-t-starve-together/faq/794-is-there-crossplay-with-pc-or-consoles-players/>

所以 DSTM 的能力来自第三方改造，而不是官方跨平台功能。

### 8.1 总体流程

```text
DSTM 启动器
  ├─ 登录/会话准备：Steam/Klei 会话、票据、cluster token
  ├─ PC 版本同步：pc_version_sync / dstm_pc_version / dstpack
  ├─ 模组同步：导入、解包、校验、路径重定向
  ├─ 房间发现：Steam/Klei 服务器列表或第三方房间信息
  ├─ 网络打通：EasyTier 隧道 / 端口转发
  └─ 写自动进房状态
            |
            v
iOS DST 引擎 dontstarvetogether
  ├─ 读取自动进房 IP / port / password
  ├─ 加载 PC 资源和模组
  ├─ 使用 DST 网络协议握手
  └─ 与 PC 服务器建立游戏会话
```

### 8.2 关键点

#### 引擎本体仍是 iOS

主程序是：

```text
Mach-O arm64
```

不是 Windows PE。

#### 网络协议来自 DST 引擎

主程序中保留了大量 DST 网络逻辑符号和字符串：

```text
QueryServer
DirectJoinRequested
ValidateGameSessionToken
/lobby/read
/lobby/getIP
NetworkManager
RakNet
```

真正发包、握手、实体同步、RPC 通信由 DST 引擎处理。

#### DSTM 是兼容层

`libmodmgr.dylib` 不重写 DST 游戏协议，而是负责：

1. 获取 PC 房间信息；
2. 对齐 PC 版本；
3. 下载/导入 PC 资源和模组；
4. 建立 EasyTier 隧道；
5. 写入自动进房参数；
6. 让 iOS DST 引擎按普通流程连接。

#### 版本兼容不是靠外层版本号

外层的 App Store 版本、启动器版本、数据包名都不直接决定连接成功。

真正依赖：

- 内部 protocol revision；
- 世界/模组兼容性；
- PC 服务器接受的客户端 revision；
- Klei/Steam 会话是否被服务器接受；
- 网络路径是否可达。

如果 PC 服务器升级到当前 iOS 引擎不支持的协议，连接可能失败，报 `Version Mismatch`、卡加载、崩溃或被踢出。

---

## 9. 数据流向推测

基于静态字符串和配置片段，运行时数据流可概括为：

```text
PC Dedicated Server
  UDP 10998/10999
        |
        | EasyTier / 端口转发 / mesh VPN
        v
DSTM libmodmgr.dylib
  房间信息、隧道控制、版本同步、模组同步
        |
        | 写入 client_save/dstm_auto_join
        | 写入 mods/.dstm_auto_join.lua
        v
iOS DST Engine
  dontstarvetogether
        |
        | 原生 DST 网络协议
        v
PC 房间 / 服务器
```

---

## 10. 风险与注意事项

### 10.1 非官方分发

该 IPA 修改了 bundle ID、显示名，并加入第三方动态库。

它不是 App Store 官方包。

### 10.2 签名风险

解包后的主 bundle 顶层没有 `_CodeSignature/CodeResources`。

部分 framework 内部仍有 `_CodeSignature`，但整体包更像是经过拆改后准备重新签名的分发形态。

因此安装行为取决于用户自己的签名/分发方式。

### 10.3 网络与凭据风险

`libmodmgr.dylib` 涉及：

- Steam 会话；
- Klei 会话；
- cluster token；
- 本地网络扫描；
- 第三方隧道；
- 自定义服务器查询；
- HTTP/HTTPS 请求。

`Info.plist` 还启用了：

```xml
NSAllowsArbitraryLoads = true
```

应谨慎对待账号登录、凭据保存和第三方隧道服务。

### 10.4 联机兼容性风险

数据包只解决资源和部分版本对齐问题，不能保证任意 PC 服务器都能进。

如果 PC 服务器的内部协议 revision 更新，而 iOS 引擎没有同步升级，就无法兼容。

### 10.5 服务条款风险

第三方修改客户端、伪装/同步平台身份、绕过官方跨平台限制，可能违反 Klei、Playdigious、Steam 或相关平台的服务条款。

---

## 11. 相关开源项目参考

### 直接相关：DST Mobile <-> PC 跨平台桥接

仓库：

<https://github.com/dinhkarate/dst-crossplay-mobile-pc>

许可证：

```text
AGPL-3.0
```

README 描述其目标是让 DST Mobile 和 PC Steam 专用服务器进同一个世界。

其架构为：

```text
DST Mobile
  -> Epic Online Services relay
  -> protocol bridge
  -> patched PC dedicated server
```

关键差异：

| 项目 | 方式 |
|---|---|
| `dst-crossplay-mobile-pc` | 主要改 PC 服务器侧 + 桥接服务，手机客户端保持原版 |
| DSTM | 修改 iOS 包，加入启动器、资源同步、模组管理、隧道和自动进房逻辑 |

该仓库声明不包含 Klei/Epic 文件、凭据或资源，需要用户自备合法文件和账号凭据。

### 相关组件：EasyTier

仓库：

<https://github.com/EasyTier/EasyTier>

描述：

> A simple, decentralized mesh VPN with WireGuard support.

DSTM 的 `libmodmgr.dylib` 内嵌了大量 EasyTier 路径、符号和协议字符串。

### 其它 DST 服务器相关项目

以下项目与跨平台桥接不同，只是 DST 服务器部署/管理工具：

#### `Jamesits/docker-dst-server`

<https://github.com/Jamesits/docker-dst-server>

用于 Docker 部署 DST 专用服务器。

#### `mathielo/dst-dedicated-server`

<https://github.com/mathielo/dst-dedicated-server>

DST 专用服务器配置、部署与文档。

#### `yechentide/dst-server-manager`

<https://github.com/yechentide/dst-server-manager>

中文向 DST 服务器管理脚本。

---

## 12. 最终判断

这个 IPA 是：

```text
iOS arm64 DST 引擎 + 第三方 DSTM 启动器/兼容层 + PC 资源包机制
```

不是：

```text
Windows PC 版 DST
x86/x64 PC 引擎
PC 程序模拟器
官方跨平台包
```

它能尝试连接 PC 房间的原因是：

1. iOS DST 引擎保留了 DST 网络协议栈；
2. DSTM 同步 PC 版本号、资源和模组；
3. DSTM 处理 Steam/Klei 会话；
4. DSTM 用 EasyTier 打通网络；
5. 最终让 iOS 引擎用原生 DST 协议连接 PC 服务器。

但成功与否取决于内部协议修订号、服务器版本、模组兼容性、账号会话和网络路径。它不是官方支持的能力，也不是“运行 PC 版引擎”。

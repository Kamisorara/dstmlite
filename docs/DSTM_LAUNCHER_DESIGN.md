# DSTM 启动器设计思路总结

本文基于对 `DSTM启动器-PC端版-v1.9.42.ipa` 的静态分析和 PC 版资源对照，总结其设计思路。这里的“源码结论”是行为级推断，不代表原始工程源码。

分析对象：

```text
DSTM启动器-PC端版-v1.9.42.ipa
```

核心结论：

```text
它不是 PC 引擎移植到 iOS。
它是一个运行在 iOS DST 引擎之上的第三方兼容层 / 启动器。
目标是让 iOS DST 引擎加载 PC 内容、PC 模组，并连接 PC 生态中的房间。
```

---

## 1. 设计目标

DSTM 想解决的问题可以概括为四类：

1. **体积问题**
   - 官方 iOS DST 完整包很大。
   - DSTM 的 IPA 只有约 94 MB。
   - 它采用“thin 精简主包 + 外部 `.dstpack` 资源包”的方式，把大体积媒体资源延迟到启动器内下载或导入。

2. **PC 内容兼容问题**
   - 官方移动版与 PC 版在发行节奏、资源形态、界面和账号体系上不完全一致。
   - DSTM 引入 `pc-only`、`pc_version`、`.dstpack` 等概念，使 iOS 客户端能加载与 PC 构建对应的媒体资源。

3. **PC 模组兼容问题**
   - PC DST 模组通常位于 `DoNotStarveTogether/mods`。
   - iOS 沙盒应用不能像桌面程序那样自由读取全局模组目录。
   - DSTM 通过 Share Extension 导入 zip、路径 interpose、状态文件和模组目录重定向，把 PC 模组映射到 iOS 沙盒内的路径。

4. **联机可达性问题**
   - 官方移动端本身不支持与 PC/主机跨平台联机。
   - PC 服务器经常在 NAT 后面，iOS 客户端也不能假设和 PC 处于同一局域网。
   - DSTM 通过 EasyTier 这类 mesh VPN / 隧道组件建立虚拟网络，把远端 PC 房间映射成客户端可达的本地端口。

---

## 2. 总体架构

DSTM 并不是一个独立的 PC 游戏模拟器，而是一个“包装在 iOS DST 引擎周围”的启动器层。

```text
┌────────────────────────────────────────────────────────────┐
│                    DSTM 启动器 / 兼容层                     │
│                                                            │
│  UI 覆盖层 / 启动界面 / 进度提示 / 登录页 / 房间管理          │
│  PC 资源包管理 / 版本同步 / 模组同步 / 房间隧道 / 自动进房     │
└──────────────────────────┬─────────────────────────────────┘
                           │
                           v
┌────────────────────────────────────────────────────────────┐
│                  iOS DST 游戏引擎本体                       │
│                                                            │
│  dontstarvetogether                                         │
│  Mach-O arm64                                               │
│  UIKit / Metal / OpenGL ES / GameKit / StoreKit             │
│  DST 网络协议 / 实体同步 / Lua 代理 / 资源加载               │
└──────────────────────────┬─────────────────────────────────┘
                           │
                           v
┌────────────────────────────────────────────────────────────┐
│                    沙盒数据 / 外部资源                       │
│                                                            │
│  Documents/DoNotStarveTogether                              │
│    ├─ mods                                                  │
│    ├─ client_save                                           │
│    ├─ 自动进房状态                                           │
│    └─ DSTM 状态文件                                          │
│                                                            │
│  dstm_media_768513.dstpack                                  │
│  PC 来源、面向 iOS 优化后的媒体资源                          │
└────────────────────────────────────────────────────────────┘
```

---

## 3. 关键组件

### 3.1 主引擎：`dontstarvetogether`

主程序路径：

```text
Payload/dontstarvetogether.app/dontstarvetogether
```

性质：

- Mach-O `arm64`；
- iOS 可执行文件；
- 链接 UIKit、Metal、OpenGL ES、GameKit、StoreKit 等 iOS 系统库；
- 保留 DST 网络协议、实体同步、Lua 代理等核心逻辑。

它在整个设计中的角色不是“PC 引擎”，而是：

```text
真正执行游戏逻辑、渲染画面和维护 DST 网络协议的 iOS 引擎。
```

DSTM 没有重写 DST 网络协议，而是让这个引擎按 PC 兼容内容去运行。

---

### 3.2 启动器核心：`libmodmgr.dylib`

路径：

```text
Payload/dontstarvetogether.app/libmodmgr.dylib
```

它大约 12.4 MB，是 DSTM 最核心的第三方组件。

它不是单一功能库，而是一个混合启动器运行时，包含多个子系统：

| 子系统 | 推断职责 |
|---|---|
| 启动 UI | 覆盖层、按钮、进度条、状态提示、输入辅助 |
| 版本管理 | `pc_version`、`pc_version_sync`、`.dstm_pc_version.lua` |
| 资源包管理 | `.dstpack`、`.dstpack.zip`、媒体资源下载、校验、解包 |
| 模组管理 | Workshop 信息、模组下载、模组对齐、模组缓存 |
| 会话管理 | Steam/Klei 会话、cluster token、加密状态文件 |
| 房间管理 | 房间列表、房间密码、房间状态、收藏、自动进房 |
| 联机隧道 | EasyTier mesh VPN、端口转发、UDP 白名单 |
| 文件桥接 | 与 Share Extension、Documents 目录、client_save 交互 |

它的设计特点是“嵌入式启动器”，不是独立进程。

主程序直接链接它：

```text
@executable_path/libmodmgr.dylib
```

因此它可以在游戏启动前后参与流程，而不是像外挂工具那样完全旁路运行。

---

### 3.3 路径兼容层：`ChangMods.dylib`

路径：

```text
Payload/dontstarvetogether.app/ChangMods.dylib
```

它很小，约 86 KB，但作用明确。

静态符号显示它 interpose 了大量 POSIX 文件函数：

```text
open
fopen
stat
lstat
access
opendir
readdir
closedir
rewinddir
```

它的目标是解决 iOS 沙盒路径和 PC 模组路径不一致的问题。

设计逻辑可以概括为：

```text
PC 引擎习惯读取：
  scripts/mods
  ../mods
  modsettings.lua

iOS 实际应读取：
  HOME/Documents/DoNotStarveTogether/mods

ChangMods.dylib:
  拦截文件访问
  -> 检测模组路径
  -> 重定向到沙盒 Documents/DoNotStarveTogether/mods
```

它还处理 `.off` / `.disabled` 等禁用模组状态。

这个组件体现了 DSTM 的一个核心设计思想：

> 不修改 PC 模组内容，而是修改引擎看到的路径视图。

---

### 3.4 模组导入扩展：`DSTModImport.appex`

路径：

```text
Payload/dontstarvetogether.app/PlugIns/DSTModImport.appex
```

它是一个 iOS Share Extension，显示名是：

```text
饥荒PC模组导入
```

Bundle ID：

```text
com.playdigious.dst.pc.ModImport
```

它的职责很窄：

```text
用户从系统分享面板发送 zip / 文件
        |
        v
DSTModImport.appex
  校验文件 URL / zip 类型
  拷贝到主应用可访问位置
  通过 dstmodmgrpc://import 通知主应用
        |
        v
主应用 / libmodmgr.dylib
  解包、登记、同步模组状态
```

这是一种典型的 iOS 沙盒设计：

- Extension 不直接改游戏状态；
- 只负责接收外部文件；
- 主应用负责解包、登记和实际生效。

---

## 4. 启动流程推断

结合静态字符串和组件结构，启动流程可以概括为以下阶段。

### 4.1 初始化阶段

应用启动后，主引擎加载：

```text
ChangMods.dylib
libmodmgr.dylib
EOSSDK
官方系统 framework
```

`ChangMods.dylib` 早期建立模组路径重定向。

`libmodmgr.dylib` 初始化启动器状态、UI 和后台任务。

### 4.2 版本与资源检查

启动器读取本地版本状态：

```text
pc_version
pc_version_sync
dstm_pc_version
.dstm_pc_version.lua
dstm-version.txt
```

然后判断是否已有对应 PC 构建的数据包：

```text
dstm_media_768513.dstpack
.dstpack
.dstpack.zip
```

如果资源缺失，则进入资源包流程：

```text
检查本地资源
    -> 缺失则下载 / 导入
    -> 校验
    -> 解包 / 登记
    -> 标记 pc_version_updated
```

资源包本身不是 PC 引擎，而是 PC 来源的媒体资源，经过移动端优化后由 iOS 引擎读取。

### 4.3 模组准备

模组来源可能包括：

```text
本机导入 zip
Share Extension 接收
启动器下载/同步
用户放入 Documents/DoNotStarveTogether/mods
```

启动器会维护模组状态和缓存，例如：

```text
modsettings.lua
mods/.dstm_auto_join.lua
.off / .disabled 状态
Workshop ID 解析
模组依赖检查
```

`ChangMods.dylib` 再把这些路径暴露给引擎。

### 4.4 账号与会话

静态证据显示它处理 Steam/Klei 相关状态：

```text
.dstm_steam_sess.enc
.dstm_klei_sess.enc
cluster_token.txt
SteamTicket
ClientToken
DSTMAuth
```

设计目的不是重新实现 DST 全部账号系统，而是维护启动器侧的会话状态，使后续房间加入流程能获得必要凭据。

这部分是最敏感的模块，涉及账号安全和平台条款风险。

### 4.5 房间发现与选择

启动器维护房间相关状态：

```text
dstm_room
room_id
room_passwd
room_game
room_max
room_join
lan_scan
lan_favs
serverlist
```

可能的房间来源包括：

```text
局域网扫描
服务器列表查询
第三方房间信息
EasyTier 隧道内房间
用户手动输入 IP / 端口 / 密码
```

它并不直接模拟完整 PC 大厅，而是把房间信息转换成 iOS 引擎可以使用的连接参数。

### 4.6 网络隧道

如果房间不可直接访问，DSTM 会使用 EasyTier 相关逻辑建立虚拟网络。

静态证据中出现的端口范围：

```text
10998-11005
```

以及转发形态：

```text
127.0.0.1:10999/10998 -> 远端主机:端口
```

设计思路是：

```text
PC 房间在远端网络不可直达
        |
        v
EasyTier 建立 mesh / relay / hole punching 隧道
        |
        v
iOS 本地暴露一个可达端口
        |
        v
iOS DST 引擎连接本地映射地址
```

这样游戏引擎不需要理解远端 NAT 或 VPN 细节。

### 4.7 自动进房

选定房间后，启动器写入类似结构的状态：

```text
client_save/dstm_auto_join
mods/.dstm_auto_join.lua
return { ip="%@", port=%d, password="%@", ts=%lld, nonce="%@"... }
```

然后将控制权交给 DST 引擎。

引擎仍然使用自己的网络协议栈完成：

```text
握手
协议版本检查
模组校验
会话验证
实体同步
游戏进入
```

---

## 5. 版本模型

DSTM 中存在多层版本概念，不能混为一谈。

| 层级 | 示例 | 说明 |
|---|---|---|
| DSTM 启动器版本 | `1.9.42` | 第三方启动器自身版本 |
| iOS bundle 应用版本 | `2.3.3` | IPA 内的应用/内容版本标记 |
| PC/Klei 构建号 | `768513` | 数据包名称中出现的构建标识 |
| 本机 PC 当前版本 | `768736` | 用户本机 PC 安装时的 `version.txt` |
| 内部协议 revision | 未固定展示 | 真正决定网络握手是否兼容 |

DSTM 的资源包名使用 PC 构建号，而 IPA 主程序仍保留自己的 bundle 应用版本。这说明它采用“外层应用版本 + PC 内容构建 + 内部协议 revision”的分层版本模型。

资源包对应关系：

```text
dstm_media_768513.dstpack
    = PC DST 资源树来源
    = DSTM 面向 iOS 优化后的媒体包
    = 不含 PC 引擎
    = 不含 PC scripts
```

---

## 6. 资源策略

DSTM 的资源策略是“薄主包 + 外部媒体包”。

IPA 内置资源较少，`data/databundles` 只保留必要结构。

外部数据包 `dstm_media_768513.dstpack` 包含：

| 目录 | 作用 |
|---|---|
| `anim` | 动画 |
| `images` | 贴图 |
| `sound` | FMOD 音效与音乐 |
| `bigportraits` | 大头像 |
| `levels` | 关卡/世界相关资源 |
| `minimap` | 小地图 |
| `movies` | 开场视频 |
| `databundles` | 动画、图片、字体、大头像等聚合包 |
| `fx` | 特效资源 |

PC 对照显示，数据包中的文件名大部分能映射到 PC `data` 目录，但大小通常不同。

这说明资源包不是 PC 资源原样复制，而是：

```text
PC DST 资源树
    -> 选择媒体资源
    -> 面向 iOS 转码 / 压缩
    -> 重新打包为 dstpack
```

例如：

```text
PC databundles/images.zip
    约 33.9 MB

DSTM databundles/images.zip
    约 18.8 MB
```

同名贴图明显变小，说明存在移动端优化。

---

## 7. 模组策略

DSTM 的模组设计围绕一个矛盾展开：

```text
PC 模组生态希望使用 PC 目录结构。
iOS 应用必须运行在沙盒内。
```

它的解法分三层。

### 7.1 导入层

通过 Share Extension 接收外部 zip/文件：

```text
DSTModImport.appex
```

Extension 只做文件接收和拷贝，不直接修改引擎状态。

### 7.2 路径层

`ChangMods.dylib` 重定向路径：

```text
scripts/mods
../mods
        |
        v
HOME/Documents/DoNotStarveTogether/mods
```

### 7.3 管理层

`libmodmgr.dylib` 维护模组状态、依赖、Workshop ID、缓存和同步。

这样可以让 PC 模组的语义尽量保留，同时满足 iOS 沙盒限制。

---

## 8. 联机策略

官方移动端不支持 PC/主机跨平台联机，因此 DSTM 的联机能力属于第三方兼容层。

它的联机策略不是重写 DST 协议，而是“准备条件 + 交给原生引擎”。

启动器负责：

```text
房间发现
会话准备
版本对齐
模组对齐
隧道建立
自动进房状态写入
```

引擎负责：

```text
协议握手
协议版本检查
会话验证
实体同步
RPC
游戏状态同步
```

主程序中保留了协议不兼容判断相关字符串：

```text
Version Mismatch: Server: %i Client: %i
Protocol version mismatch
ID_INCOMPATIBLE_PROTOCOL_VERSION
ID_DST_INCOMPATIBLE_PROTOCOL_VERSION
IsRevisionCompatible
```

所以如果内部协议 revision 不匹配，连接仍会失败。

---

## 9. 数据与状态文件

从静态证据推断，启动器维护的状态大致分为以下几类。

### 9.1 版本状态

```text
pc_version
pc_version_sync
dstm_pc_version
.dstm_pc_version.lua
dstm-version.txt
pc_version_updated
```

用于记录当前应使用的 PC 内容版本。

### 9.2 资源包状态

```text
dstm_media_768513.dstpack
.dstpack
.dstpack.zip
pack_status
pack_import
pack_progress
pack_cancel
pack_done
need_pack
```

用于表示资源包是否下载、导入、解包或校验完成。

### 9.3 模组状态

```text
modsettings.lua
mods/.dstm_auto_join.lua
server_only_mod
Workshop ID
模组依赖
模组缓存
.off
.disabled
```

用于控制模组启用、禁用、依赖和进房前准备。

### 9.4 会话状态

```text
.dstm_steam_sess.enc
.dstm_klei_sess.enc
cluster_token.txt
SteamTicket
ClientToken
DSTMAuth
```

用于维持后续房间加入和账号相关流程。

### 9.5 进房状态

```text
client_save/dstm_auto_join
dstm_auto_join
room_id
room_passwd
return { ip=..., port=..., password=..., ts=..., nonce=... }
```

用于把用户选择的房间传递给引擎。

---

## 10. UI 策略

DSTM 不是简单地在游戏外面套一个独立窗口，而是在 iOS 应用内部提供启动器 UI。

`libmodmgr.dylib` 中存在 UIKit、UIView、UIButton、UILabel、NSTimer、WKWebView 等相关字符串。

推断 UI 职责包括：

| UI 模块 | 作用 |
|---|---|
| 启动覆盖层 | 显示资源包下载、校验、导入进度 |
| 房间面板 | 展示局域网/隧道/服务器房间 |
| 登录/账号页 | 处理 Steam/Klei 相关状态入口 |
| 模组页面 | 展示模组状态、导入、依赖 |
| 设置页 | 控制内存限制、自动进房、HUD、焦点模式等 |
| WebView | 承接网页登录或第三方网盘页面 |

它的设计思路是：

```text
启动器 UI 只负责准备流程和状态展示。
真正进入游戏后仍以 iOS DST 引擎画面为主。
```

---

## 11. 设计权衡

### 11.1 为什么不移植 PC 引擎？

移植 PC 引擎需要解决：

```text
x86/x64 到 arm64
Windows API
DirectX/图形栈
Steam 客户端依赖
脚本与资产路径
移动端输入
性能
授权问题
```

难度极高，而且体积和稳定性不可控。

DSTM 选择重用 iOS DST 引擎，是因为它已经实现了：

```text
DST 协议
实体系统
Lua 代理
移动端渲染
输入
音频
存档
```

这大幅降低工程复杂度。

### 11.2 为什么使用外部数据包？

原因是分发体积。

如果完整打包 PC 资源，IPA 体积会接近或超过官方移动版。

使用 `.dstpack` 后：

```text
IPA 保持小体积
资源包可以按版本分发
用户可导入/下载/更新
不同 PC 构建可使用不同资源包
```

### 11.3 为什么使用路径 interpose？

iOS 不能自由改写应用代码中所有硬编码路径。

与其 patch 大量调用点，不如在系统调用层重定向：

```text
引擎请求路径
    -> interpose 文件函数
    -> 判断是否模组路径
    -> 改写成沙盒真实路径
```

这比修改引擎二进制更可控。

### 11.4 为什么使用 EasyTier？

联机最大的问题不是协议，而是网络可达性。

EasyTier 提供：

```text
mesh VPN
NAT traversal
relay
端口转发
UDP 隧道
```

DSTM 借助它把远端 PC 房间映射成本地可达端口，避免修改 DST 引擎的网络层。

### 11.5 为什么保留 iOS 引擎协议检查？

因为协议一致性由 DST 引擎保证更可靠。

如果启动器强行绕过协议检查，资源、实体表、RPC 不一致时会导致严重崩坏。

所以更稳妥的设计是：

```text
对齐资源、模组和会话；
协议不兼容就明确失败。
```

---

## 12. 主要风险

### 12.1 版本漂移

PC DST 持续更新。

DSTM 数据包绑定某个构建，例如 `768513`；用户 PC 当前可能是 `768736`。

当协议 revision、实体表、RPC 或模组 API 变化时，旧客户端无法保证兼容。

### 12.2 资源不一致

数据包是 DSTM 重编码后的资源，不是 PC 原样资源。

如果资源版本与服务器世界内容不一致，可能出现贴图、动画、音效或对象状态异常。

### 12.3 模组不兼容

PC 模组可能依赖：

```text
桌面文件系统
Steam Workshop
PC UI
PC 分辨率
特定脚本 API
服务器端环境
```

iOS 移植引擎不一定提供完全一致的运行环境。

### 12.4 账号与凭据安全

启动器涉及 Steam/Klei 会话状态。

使用第三方启动器处理账号凭据存在安全风险。

### 12.5 平台条款风险

修改客户端、第三方分发、绕开官方平台限制可能违反 Klei、Playdigious、Steam 或苹果相关条款。

---

## 13. 高层设计总结

DSTM 的设计思想可以压缩成一句话：

```text
不移植 PC 引擎；
复用 iOS DST 引擎；
用外部启动器补齐 PC 资源、PC 模组、账号状态和网络可达性。
```

更具体地说：

```text
主程序 dontstarvetogether
    = 真正的游戏引擎和网络协议实现

libmodmgr.dylib
    = 启动器运行时、资源包管理、模组同步、房间管理、隧道控制

ChangMods.dylib
    = PC 模组路径到 iOS 沙盒路径的兼容层

DSTModImport.appex
    = 系统级 PC 模组文件导入入口

dstm_media_768513.dstpack
    = PC 来源、面向 iOS 优化后的媒体资源包

EasyTier
    = mesh VPN / 端口转发 / 联机可达性层
```

因此它不是“手机版资源包”，也不是“PC 引擎移植包”。

更准确的产品定义是：

> 一个以 iOS DST 引擎为运行时、以 PC 内容生态为兼容目标、以第三方启动器为控制面的跨环境联机辅助方案。

---

## 14. 尚未完全确认的点

以下内容只能从静态证据推断，仍需运行时观察或反编译验证：

1. `libmodmgr.dylib` 中具体类和函数的完整调用关系。
2. Steam/Klei 会话状态的确切结构和刷新逻辑。
3. 房间列表服务的完整协议。
4. `.dstpack` 是否有独立校验清单或只依赖启动器内部逻辑。
5. 模组转换、缓存和依赖解析的全部规则。
6. EasyTier 的具体启动参数和房间拓扑。
7. 自动进房状态由引擎原生逻辑读取，还是由启动器/Lua 层桥接读取。

这些不确认点不影响整体架构判断，但会影响更细粒度的源码级还原。

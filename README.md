# dstmlite

《饥荒联机版》iOS 启动器。参考第三方 DSTM 启动器的行为，从零实现的洁净室版本。

核心能力是**手动导入数据包**：把 `.dstpack` 拖进 App，校验完整性，解包到本地，
再配合账号状态、模组和房间状态一起使用。

```text
导入 .dstpack  ->  校验 SHA-256  ->  解包  ->  模组 / 房间就绪
Steam OpenID   ->  本地验证 SteamID64  ->  账号状态就绪
```

注入默认基线为官方 2.3.3 砸壳引擎；旧的 2.3.1 解密基线仍可选。工具只记录
主程序大小、SHA-256、版本和 Bundle ID；二进制仍由使用者提供，仓库不包含也
不分发。`inject prepare` 会先执行 `dstmlite engine verify-ipa --baseline 2.3.3`，
引擎不一致就停止。

## 目录

| 路径 | 内容 |
|---|---|
| [app/](app/) | 独立启动器 App，构建产物是可安装的 IPA |
| [inject/](inject/) | 注入组件，把启动器嵌进你自己的游戏副本 |
| [toolchain/](toolchain/) | Python 工具链：打包、校验、Mach-O 注入 |
| [docs/](docs/) | 逆向分析、设计记录、资源提取教程 |

## 资源从哪来

本仓库**不包含**任何游戏资源、贴图、音频或二进制。启动器是一个空壳，
数据包需要你自己从合法拥有的 DST 安装中提取。

完整步骤见 [资源提取教程](docs/EXTRACT_RESOURCES.md)。流程很短：

```text
Steam 安装目录 / data
    -> dstmlite pack pack --src ... --build auto
    -> dstm_media_<构建号>.dstpack
    -> 传到设备，在启动器里导入
```

## 两条使用路径

### 路径一：独立启动器 App

```text
dstmlite.app
  ├─ 导入 .dstpack
  ├─ 校验 / 解包
  ├─ Steam / Klei 账号状态
  ├─ 模组管理
  └─ 房间管理
```

能出真 IPA，装上就能用。局限是 iOS 沙盒：它和 DST 游戏是两个独立容器，
没法直接往游戏目录写文件。两个 App 之间要共享数据，需要声明同一个 App Group。

### 路径二：注入游戏副本

```text
你的 IPA
  -> inject/ 编译 dylib
  -> dstmlite engine thin 剥离官方移动版媒体
  -> 注入 LC_LOAD_DYLIB
  -> 重签
  -> 得到和参考包同形态的启动器
```

这条路和参考 IPA 同形态：主包是 DSTM 式的精简底座，只保留引擎和
`data/databundles`（iOS 引擎自己的 scripts/shaders 等平台文件）与启动
splash，官方移动版的松散媒体全部剔除，游戏内容改由启动器里导入的
`.dstpack` 提供。`ChangMods` 对 `data/` 请求逐文件重定向：沙盒里有的用
`.dstpack` 提供：资源包解包到引擎自己的数据根
（`Documents/Applications/<bundle-id>/data`，即引擎日志里的 `FULLPATH`），
引擎按根相对路径自然命中 PC 内容，未覆盖的文件回落到内置 databundles。
代价是必须自己提供 IPA 和签名证书。

游戏内顶部会出现 DSTMLite 面板，展开后点击"导入资源包"即可选择
`.dstpack` 或 `.zip` 文件，或者把文件拷进"文件"App 里游戏 Documents 的
`dstpack` 收件箱，下次启动自动导入。启动器会校验 ZIP CRC 与 manifest
SHA-256，解包到引擎数据根并刷新 `version.json`；导入完成重启游戏后生效。

## 构建

### 本地预检

推送前先运行：

```bash
python .github/scripts/precheck.py
```

它会检查 Python 测试、C/ObjC 语法、指针类型、plist 结构和空白错误。
Windows 使用本地 stub 头文件；macOS 会优先使用真实 iOS SDK。预检不能完全
替代 CI，真实链接、签名和 API 完整性仍以 macOS 构建为准。

### 启动器 App

```bash
cd app
make ipa
```

产物是未签名的 `dstmlite.ipa`，用 Sideloadly / AltStore 等工具自签后安装。
签名时必须带上 [launcher.entitlements](app/launcher.entitlements)，否则 iOS
不会开放 `group.com.dstmlite.shared`，启动器会自动退回自己的沙盒 Documents。

```bash
codesign --force --sign "Apple Development: ..." \
  --entitlements app/launcher.entitlements app/build/dstmlite.app
```

### 注入组件

```bash
cd inject
make all IPA=/path/to/你的副本.ipa IDENTITY="Apple Development: ..."
```

### 工具链

```bash
cd toolchain
pip install -e .
dstmlite --help
```

账号命令：

```bash
# 构建 Steam OpenID 登录链接，回调必须带 state
dstmlite account steam-url "https://launcher.example/callback?state=x"

# 校验回调并保存非敏感 SteamID64
dstmlite account steam-verify "https://launcher.example/callback?state=x&openid..." \
  --allowed-return-to "https://launcher.example/callback?state=x" \
  --state-dir .

# 只读取公开 Steam 社区库存；私有库存会明确返回 403
dstmlite account steam-inventory 76561198000000001

# 打开官方 Klei 账号登录入口；皮肤奖励仍由游戏引擎同步
dstmlite account klei-url

# 只读查询公开 Workshop 元数据；获取内容仍走 Steam Client / SteamCMD
dstmlite workshop info 123456789
```

## GitHub Actions

每次推送会在云端构建三样东西：

| Job | 产物 |
|---|---|
| `launcher-ipa` | 未签名的 `.ipa` |
| `inject-dylibs` | arm64 dylib |
| `python-distributions` | wheel / sdist |

iOS 构建跑在 arm64 macOS runner 上，用真实 Xcode 工具链验证源码可编译。

## 边界

**不含任何版权内容。** `dontstarvetogether` 是 Klei / Playdigious 的版权代码，
游戏资源受其最终用户许可协议约束。本仓库不包含、不分发、不接受任何一方
的二进制或资源文件。所有流程都要求使用者提供自己合法拥有的副本。

**洁净室实现。** 原启动器的 `libmodmgr.dylib` 是第三方作者的专有代码。
本仓库不反编译、不复制它，只依据公开记录的行为规格从零编写。

**不做凭据与 DRM。** 没有实现、也不会实现 Steam / Klei 票据签发、会话伪造
或校验绕过。

**不修改授权判定。** 固定引擎版本是为了稳定互操作分析和注入目标。后续如果
确认必须加入引擎 hook，也只允许覆盖路径映射、版本状态、房间状态、资源选择
和联机兼容层；不实现购买/受限内容判定、DRM、票据或登录绕过。

账号模块只做三件事：Steam OpenID 只验证 SteamID64；Steam 社区库存只读取公开
可见数据；Klei 登录入口只指向官方网页。本仓库不保存 Steam 密码、Cookie、
Klei session 或任何票据。Klei 皮肤和游戏内库存由官方 iOS 引擎自己的
账号 / InventoryHandshaking 流程同步，启动器不伪造客户端会话。

**平台条款风险。** 修改客户端、第三方分发可能违反 Klei、Playdigious、Steam
或苹果的相关条款，使用者自行承担。

## 贡献规则

只接受代码和文档。以下内容的 PR 会被直接关闭：

- 游戏二进制、`.ipa`、`.app`、`.dylib`
- `.dstpack` 或任何提取出的游戏资源
- 贴图、音频、动画、字体文件
- 用于绕过正版校验的补丁或凭据

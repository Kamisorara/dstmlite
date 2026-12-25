# dstmlite

《饥荒联机版》iOS 启动器。参考第三方 DSTM 启动器的行为，从零实现的洁净室版本。

核心能力是**手动导入数据包**：把 `.dstpack` 拖进 App，校验完整性，解包到本地，
再配合模组和房间状态一起使用。

```text
导入 .dstpack  ->  校验 SHA-256  ->  解包  ->  模组 / 房间就绪
```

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
  ├─ 模组管理
  └─ 房间管理
```

能出真 IPA，装上就能用。局限是 iOS 沙盒：它和 DST 游戏是两个独立容器，
没法直接往游戏目录写文件。两个 App 之间要共享数据，需要声明同一个 App Group。

### 路径二：注入游戏副本

```text
你的 IPA
  -> inject/ 编译 dylib
  -> 注入 LC_LOAD_DYLIB
  -> 重签
  -> 得到和参考包同形态的启动器
```

这条路和参考 IPA 完全一致，启动器直接运行在游戏进程里，能读写游戏的
`Documents/DoNotStarveTogether`。代价是必须自己提供 IPA 和签名证书。

## 构建

### 启动器 App

```bash
cd app
make ipa
```

产物是未签名的 `dstmlite.ipa`，用 Sideloadly / AltStore 等工具自签后安装。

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

**平台条款风险。** 修改客户端、第三方分发可能违反 Klei、Playdigious、Steam
或苹果的相关条款，使用者自行承担。

## 贡献规则

只接受代码和文档。以下内容的 PR 会被直接关闭：

- 游戏二进制、`.ipa`、`.app`、`.dylib`
- `.dstpack` 或任何提取出的游戏资源
- 贴图、音频、动画、字体文件
- 用于绕过正版校验的补丁或凭据

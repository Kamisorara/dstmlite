# DST 移动端 PC 兼容层研究

对第三方《饥荒联机版》iOS 启动器（DSTM）的逆向分析，以及一套参考其架构、
从零实现的洁净室工具链。

## 这个仓库是什么

```text
分析          DSTM 启动器如何让 iOS 引擎加载 PC 内容、连接 PC 房间
    |
    v
实现          dstmlite：等价能力的洁净室实现
```

结论先行：那个 IPA **不是** Windows PC 版 DST，也不是 PC 引擎模拟器。
它是一个被第三方改造的 iOS DST 客户端，外加启动器 / 模组管理 / 兼容层。

```text
运行引擎 = iOS arm64 Mach-O 的 dontstarvetogether
DSTM 层  = libmodmgr.dylib + ChangMods.dylib + DSTModImport.appex
资源包   = PC 来源、面向 iOS 优化后的媒体资源包
联机     = 启动器准备房间与隧道，最终仍由 iOS 引擎执行 DST 协议连接
```

## 目录

| 路径 | 内容 |
|---|---|
| [IPA_REVERSE_ANALYSIS.md](IPA_REVERSE_ANALYSIS.md) | 完整逆向记录：组件、数据包、版本关系、联机机制 |
| [DSTM_LAUNCHER_DESIGN.md](DSTM_LAUNCHER_DESIGN.md) | 启动器设计思路与权衡 |
| [dstmlite/](dstmlite/) | 洁净室实现 |
| [dstmlite/PLAN.md](dstmlite/PLAN.md) | 实施计划 |

## 边界

**不重新分发游戏引擎。** `dontstarvetogether` 是 Klei / Playdigious 的版权
代码，本仓库不包含它。`dstmlite` 的所有命令都要求使用者提供自己合法拥有的
IPA，工具只在本地副本上操作。

**洁净室实现。** 原启动器的 `libmodmgr.dylib` 是第三方作者的专有代码。
本仓库不反编译、不复制它，只依据公开记录的行为规格从零编写。产物是功能
等价物，不是同一份代码。

**不做凭据与 DRM。** 没有实现、也不会实现 Steam / Klei 票据签发、会话
伪造或校验绕过。相关接口是空的。

**平台条款风险。** 修改客户端、第三方分发、绕开官方跨平台限制，可能违反
Klei、Playdigious、Steam 或苹果的相关条款。使用者自行承担。

## 快速开始

```bash
cd dstmlite
pip install -e .
dstmlite --help
```

测试：

```bash
python -m pytest -q
```

## 构建状态

GitHub Actions 做两件事：在 Ubuntu 上跑测试并构建 Python 发行包；在
arm64 macOS runner 上编译 iOS dylib，验证 `ios/` 下的源码确实能通过
Xcode 工具链。

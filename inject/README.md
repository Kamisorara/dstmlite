# iOS 侧骨架

这里是需要 macOS + Xcode 才能编译的部分。Windows 上只做源码产出，不做构建。

## 组件

| 组件 | 形态 | 源码 |
|---|---|---|
| 路径重定向 | dylib | `changmods/changmods.c` |
| 启动器运行时 | dylib | `libdstmlauncher/dstm_launcher.m` |
| 资源包导入 | dylib | `libdstmlauncher/dstm_pack_importer.m`、`libdstmlauncher/dstm_zip.c` |
| 分享导入 | appex | `DSTModImport/ShareViewController.m` |

## 构建顺序

```bash
# 1. 准备工作副本（不修改原始 IPA；默认校验 2.3.3）
make prepare IPA=/path/to/YourCopy.ipa

# 2. 剥离官方移动版松散媒体，保留 databundles 与启动 splash
make thin

# 3. 在 Info.plist 注册 .dstpack 文档类型，保证文件选择器能列出资源包
make declare

# 4. 编译两个 dylib（arm64, iOS 15+）
make dylibs

# 5. 运行宿主路径策略测试
make test

# 6. 拷入 .app 并注入两条 LC_LOAD_DYLIB
make inject

# 7. 重签（注入会让原签名失效）
make sign IDENTITY="Apple Development: Your Name (TEAMID)"
```

一步到位：

```bash
make all IPA=/path/to/YourCopy.ipa IDENTITY="Apple Development: Your Name (TEAMID)"
```

## 精简主包

`make thin` 等价于 `dstmlite engine thin Payload/dontstarvetogether.app`。
它只处理 `data/` 目录：`databundles/`（移动端聚合包，含 iOS 引擎自己的
`scripts.zip`、`shaders.zip`）和 `splash_screen_mobile.tex` 保留，其余
松散媒体目录与文件全部删除。PC 内容运行时由导入的 `.dstpack` 提供，
`ChangMods` 按文件存在与否决定是否重定向，因此底座必须保留这些平台文件。

## 关键约束

### 引擎基线

`make prepare` 会先运行 `dstmlite engine verify-ipa --baseline 2.3.3`。它只读
IPA 内的 `Info.plist` 和主程序，校验版本、构建号、Bundle ID、大小和 SHA-256。
默认基线是官方 2.3.3 砸壳引擎；旧的 2.3.1 解密基线可以用
`ENGINE=2.3.1` 显式选择。不同引擎构建会被拒绝；不要手动跳过这个检查。

这里固定基线是为了稳定互操作层。不得为实现购买、DRM 或账号校验绕过而
修改引擎。

### 注入会让签名失效

`dstmlite macho inject` 只改 load command 区，不碰代码段。Apple 的代码签名覆盖
整个 `__TEXT` 段，所以注入 `libdstmlauncher` 和 `ChangMods` 后必须重签。
顺序不能反。

### 无填充时注入会失败

注入需要 load command 区之后有足够的零填充。实测原 IPA 主程序有 6240 字节填充，
足够放两条 64 字节左右的 `LC_LOAD_DYLIB`。若换到别的构建上填充不足，工具会抛
`NoPaddingError` 而不是静默降级，此时需要整体后移 `__TEXT` 段，v1 不做。

### 路径重定向依赖 interpose 段

`changmods.c` 用 `__DATA,__interpose` 让 dyld 替换全进程的 libc 文件函数。这要求
dylib 必须被真正加载进进程，也就是必须先完成 `macho inject`。

重定向策略是分层的：

1. `mods`、`scripts/mods` 和 `../mods` 强制映射到
   `<HOME>/Documents/DoNotStarveTogether/mods`；
2. 媒体不依赖 interpose：iOS 引擎的数据根是
   `<HOME>/Documents/Applications/<bundle-id>/data`（引擎日志里的
   `FULLPATH`），资源包保留为 `packs/active.dstpack`；ChangMods 启动时读
   ZIP 中央目录，`stat/access/open/read/lseek/fstat/close` 命中条目时直接
   返回虚拟文件；
3. 底座保留 `databundles/`（引擎自己的 scripts/shaders），资源包未覆盖的
   文件回退到 IPA 自带媒体。

`data` 根目录只保留运行时目录骨架，不复制资源字节。资源字节来源是游戏内
面板的"导入资源包"；导入器读取 ZIP 中央目录，检查安全路径和关键资源，然后把
原包复制成 `packs/active.dstpack`，并重写 `version.json` /
`dstm-version.txt` / `dstm_pc_version.lua`。

游戏内有两条导入路径，参考 DSTM 的接口设计：

1. 面板"导入资源包"按钮：`UIDocumentPickerViewController` 在独立
   `UIWindow` 上呈现，不依赖游戏自身的 rootViewController；
2. 文件共享收件箱：`make declare` 会给 Info.plist 写入
   `UIFileSharingEnabled`，在"文件"App / Finder 里把 `.dstpack` / `.zip`
   拷进游戏 Documents 的 `dstpack` 文件夹，下次启动自动校验导入，完成后
   文件改名加 `.done` 后缀。

DSTM 原版走的是 Share Extension（`PlugIns/DSTModImport.appex`）接收分享
文件并通过 `dstmodmgrpc://import` URL scheme 唤起主应用；我们不在游戏
IPA 里嵌扩展，改用文档选择器与文件共享收件箱覆盖同样的场景。

这样 PC 资源包可以按构建增量覆盖，同时不会把 iOS 引擎专属内容一起换掉。

路径根会优先解析 `group.com.dstmlite.shared`；主程序没有该 entitlement 时，
自动回退到游戏自身的 `HOME/Documents`。独立 App 和注入 dylib 都使用这个规则。

### Share Extension 需要共享容器

扩展跑在独立进程，不能直接写主应用沙盒。当前实现写入
`group.com.dstmlite.shared` 再通过 URL scheme 唤起主应用。主应用和扩展的
entitlements 都要声明同一个 app group。

### 需要手工补的 Info.plist

构建脚本不生成 plist。扩展的 `Info.plist` 至少需要：

```xml
<key>NSExtensionPointIdentifier</key>
<string>com.apple.share-services</string>
<key>NSExtensionAttributes</key>
<dict>
  <key>NSExtensionActivationSupportsFileWithMaxCount</key>
  <integer>25</integer>
</dict>
```

主应用的 `Info.plist` 需要注册 URL scheme `dstmlite`。

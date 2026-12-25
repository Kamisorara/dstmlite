# iOS 侧骨架

这里是需要 macOS + Xcode 才能编译的部分。Windows 上只做源码产出，不做构建。

## 组件

| 组件 | 形态 | 源码 |
|---|---|---|
| 路径重定向 | dylib | `changmods/changmods.c` |
| 启动器运行时 | dylib | `libdstmlauncher/dstm_launcher.m` |
| 分享导入 | appex | `DSTModImport/ShareViewController.m` |

## 构建顺序

```bash
# 1. 准备工作副本（不修改原始 IPA）
make prepare IPA=/path/to/YourCopy.ipa

# 2. 编译两个 dylib（arm64, iOS 15+）
make dylibs

# 3. 拷入 .app 并注入 LC_LOAD_DYLIB
make inject

# 4. 重签（注入会让原签名失效）
make sign IDENTITY="Apple Development: Your Name (TEAMID)"
```

一步到位：

```bash
make all IPA=/path/to/YourCopy.ipa IDENTITY="Apple Development: Your Name (TEAMID)"
```

## 关键约束

### 注入会让签名失效

`dstmlite macho inject` 只改 load command 区，不碰代码段，但 Apple 的代码签名覆盖
整个 `__TEXT` 段，所以注入后必须重签。顺序不能反。

### 无填充时注入会失败

注入需要 load command 区之后有足够的零填充。实测原 IPA 主程序有 6240 字节填充，
足够放一条 64 字节的 `LC_LOAD_DYLIB`。若换到别的构建上填充不足，工具会抛
`NoPaddingError` 而不是静默降级，此时需要整体后移 `__TEXT` 段，v1 不做。

### 路径重定向依赖 interpose 段

`changmods.c` 用 `__DATA,__interpose` 让 dyld 替换全进程的 libc 文件函数。这要求
dylib 必须被真正加载进进程，也就是必须先完成 `macho inject`。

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

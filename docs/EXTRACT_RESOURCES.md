# 从自己的 DST 安装中提取数据包

本仓库只提供启动器，不包含任何游戏资源。这份文档说明如何从**你自己合法拥有**
的《饥荒联机版》安装中提取媒体资源，打包成启动器能识别的 `.dstpack`。

## 前提

| 项目 | 要求 |
|---|---|
| 游戏副本 | 你自己购买的 DST，Steam App ID `322330` |
| 工具 | 本仓库 `toolchain/` 下的 `dstmlite` |
| 磁盘空间 | 约 5 GB（源文件 4.2 GB + 打包产物） |

**边界**：提取出的资源仍然受 Klei 的最终用户许可协议约束。你可以为自己使用
而提取，但**不要分发**提取出的 `.dstpack`。本仓库不接受任何资源文件。

## 1. 找到安装目录

### Windows

默认路径：

```text
C:\Program Files (x86)\Steam\steamapps\common\Don't Starve Together
```

如果你把游戏装在别的库，打开 Steam，右键游戏，`管理` -> `浏览本地文件`。

### macOS

```text
~/Library/Application Support/Steam/steamapps/common/Don't Starve Together
```

### 确认构建号

进入 `data` 目录，`version.txt` 里就是当前构建号：

```text
data/version.txt    ->  768736
```

记下这个数字。它决定你的资源包和哪个 PC 构建对应。

## 2. 认识 data 目录

```text
data/
  anim/          动画，最大的一块，约 1.5 GB
  images/        贴图，约 1.0 GB
  sound/         FMOD 音频，约 1.0 GB
  bigportraits/  大头像，约 270 MB
  databundles/   聚合包，约 174 MB
  movies/        开场动画，约 103 MB
  levels/        关卡，约 78 MB
  minimap/       小地图，约 19 MB
  fx/            特效，约 4 MB
  haptics/       触觉反馈，iOS 用不上
  unsafedata/    不需要
```

### 必须排除的内容

`dstmlite pack` 默认会跳过这些，因为它们要么平台绑定，要么与移动端引擎冲突：

| 路径 | 原因 |
|---|---|
| `haptics/` | iOS 无对应的触觉反馈实现 |
| `unsafedata/` | 调试/安全数据，运行时不需要 |
| `databundles/scripts.zip` | iOS 引擎有自己的一套脚本，混用会崩 |
| `databundles/shaders.zip` | 着色器二进制是平台相关的 |

## 3. 打包

```bash
cd toolchain
pip install -e .
```

Windows PowerShell：

```powershell
dstmlite pack pack `
  --src "D:\SteamLibrary\steamapps\common\Don't Starve Together\data" `
  --out dstm_media_768736.dstpack `
  --build auto
```

`--build auto` 会自动读 `data/version.txt`，你也可以直接写死 `--build 768736`。

打包过程会逐文件计算 SHA-256 并写入包内的 `manifest.json`，所以 4 GB 源文件
大约需要几分钟。

## 4. 校验

```bash
dstmlite pack verify dstm_media_768736.dstpack
```

`mode` 有两种：

- `manifest`：包内有清单，逐文件比对 SHA-256
- `crc-only`：没有清单（比如你拿到的原版 DSTM 包），退化为 ZIP CRC 校验

## 5. 体积差异说明

直接从 PC 提取的包大约 **4.2 GB**，而原版 DSTM 包只有 **1.88 GB**。

差距来自贴图重编码。DSTM 把 PC 的 KTEX 贴图重新压缩成了更适合移动端的格式：

```text
databundles/images.zip
  PC 原版    33.9 MB
  DSTM 版    18.8 MB
```

本仓库**不提供**贴图转码管线。所以直接提取的包能跑，但体积偏大。如果你的
设备空间紧张，可以只打包实际需要的目录，比如省掉 `movies/` 能省 100 MB。

## 6. 导入启动器

把 `.dstpack` 传到设备上（AirDrop、文件 App、iCloud 都行），然后在启动器里
选择导入。启动器会校验并解包到自己的沙盒目录。

## 7. 常见问题

**打包时报 `No such file or directory`**

路径里有空格，记得加引号。PowerShell 用反引号续行。

**校验失败，`hash mismatch`**

源文件在打包过程中被修改了。关掉 Steam，确认游戏没在更新，重新打包。

**启动器识别不了**

确认扩展名是 `.dstpack`，不是 `.zip`。容器格式确实是 ZIP，但启动器按扩展名
分发。想看内容可以用 7-Zip 直接打开。

**能只打包一部分吗**

可以。把 `--src` 指向一个只包含所需子目录的临时目录，但 `anim`、`images`、
`sound` 是运行时必需的，省掉会崩。

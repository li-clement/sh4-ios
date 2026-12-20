<p align="center"><img src="logo.webp" alt="Silent Hill 4: The Room" width="600"></p>

<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

# 寂静岭 4：密室 (Silent Hill 4: The Room) — iOS / macOS / Switch 原生移植版

本项目是基于 [cutarev/sh4-nx](https://github.com/cutarev/sh4-nx) 的 **iOS / macOS 原生静态重编译移植分支**（同时保留 Linux 与 Nintendo Switch 支持）。

**它不是模拟器。** 项目将 PC 版 `SILENT HILL 4.exe`（x86）提前静态重编译（Static Recompilation）为 C 代码，并直接编译为目标平台的原生 ARM64 机器码；游戏依赖的 Windows 底层接口（Direct3D 8、DirectSound、DirectInput、kernel32、user32 等）均基于 SDL2 与 OpenGL / OpenGL ES 3.0 重新实现，过场动画则通过 FFmpeg 原生解码播放。

> **免责声明**：本仓库不包含任何游戏本体文件，请自行准备正版 PC 游戏数据（基于 GOG 版构建并验证）。

---

## 当前进展

### iOS 真机（已在 iPhone 16e / iOS 27.2.1 实机跑通）
- **原生 ARM64 + GLES 3.0 渲染**：在 `SH4_GLES3=1` 模式下运行于 Apple A18 GPU（OpenGL ES 3.0），支持 iOS 动态默认帧缓冲检测（`g_default_fbo`）、着色器 `#version 300 es` 统一、CPU DXT1/DXT3/DXT5 纹理软解与顶点着色器 Y/Z 重映射。
- **iOS 27+ UIScene 生命周期适配**：在 `Info.plist` 与 `ios_bridge.m` 中完整实现 `SH4SceneDelegate` 与 `UIApplicationSceneManifest`，满足新版 iOS 对 Scene 生命周期的强制校验，并自动将 SDL2 窗口绑定至当前活动 `UIWindowScene`。
- **前后台自动暂停与防锁屏**：切后台或熄屏时自动暂停音频并阻断后台 GPU 绘制提交（防止触发 `Insufficient Permission`），回前台自动恢复并开启防自动锁屏。
- **FFmpeg 过场动画（FMV）**：`ios/frameworks/` 已内置交叉编译好的精简版 FFmpeg 7.1.1（`libavformat`、`libavcodec`、`libswscale`、`libswresample`、`libavutil`），支持原生播放 `movie/m_XX.pac` 过场动画。
- **UIKit 半透明虚拟触控手柄 + 蓝牙手柄**：
  - 自动适配安全区（灵动岛/刘海与底部横条）：左下角虚拟摇杆 + 十字方向键（`▲ ▼ ◄ ►`）、右下角菱形按键（`X / A / B / Y`）+ 右摇杆、顶部左右肩键（`L1 / L2 / R1 / R2`）、`SEL / STA`，以及一键切换举枪/锁定的 `AIM` 按钮（映射到 `R1`）。
  - 右上角 `PAD` 按钮可随时显隐虚拟手柄；检测到蓝牙手柄接入时自动隐藏。
- **局内实时金手指（`CHT`）**：
  - 点击右上角 `CHT` 按钮可随时弹出原生菜单，实时开关 **无限生命（Inf Health）** 与 **无限弹药（Inf Ammo，免换弹）**；开启任意一项时 `CHT` 按钮高亮为琥珀金色。
  - 也支持在启动器 `Options` 中配置并持久化写入 `sh4.ini`（`cheat_hp=1` / `cheat_ammo=1`）。

### macOS（Apple Silicon）
- 已完整打通并验证 CMake 双目标构建：
  - Desktop OpenGL 4.1（`build/macos`）
  - OpenGL ES 3.0 / ANGLE Metal（`build/macos-gles3`）

---

## iOS 真机快速部署

仓库中的 `ios/frameworks/` 已预置编译好的 `SDL2.xcframework` 与 5 个精简版 FFmpeg `.xcframework`，`ios/sh4-ios.xcodeproj` 也已生成就绪。

1. **生成静态重编译 C 源码**（`src/recomp/gen/` 不在版本库中，首次构建前需将 GOG 游戏目录链接或放到 `game/` 后执行一次）：
   ```sh
   python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
   tools/regen.sh
   ```
2. **打开 Xcode 工程并签名**：
   ```sh
   open ios/sh4-ios.xcodeproj
   ```
   在 **Signing & Capabilities** 中选择你的 Apple Developer Team（如提示 Bundle ID 冲突可自行修改前缀），连接 iPhone 后按 `Cmd + R` 编译安装。
3. **拷入游戏数据**：
   通过 Mac **访达**（iPhone → 文件 → Silent Hill 4）或 iPhone **文件** App，将 GOG 版游戏目录下的全部文件（`SILENT HILL 4.exe`、`data/`、`demo/`、`movie/`、`sound/`、`sh4_caps.dat` 等）拷入 App 的 `Documents/` 目录。
4. **日志排查与进阶构建**：
   运行时日志自动写入 `Documents/sh4.log`，崩溃日志写入 `Documents/sh4-crash.log`。如需从源码重新编译 `SDL2.xcframework`、精简版 FFmpeg 或配置 ANGLE Metal，请参阅 [ios/README_IOS.md](ios/README_IOS.md)。

---

## macOS / Linux / Switch 构建

将 PC 版游戏目录放到仓库根目录的 `game/` 下：

```sh
# 1. 从 "SILENT HILL 4.exe" 生成静态重编译 C 代码
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
tools/regen.sh

# 2. macOS (Desktop OpenGL 4.1)
cmake -S . -B build/macos -G Ninja -DCMAKE_PREFIX_PATH=/opt/homebrew
cmake --build build/macos -j

# 3. macOS (OpenGL ES 3.0 / ANGLE Metal 验证)
cmake -S . -B build/macos-gles3 -G Ninja -DCMAKE_PREFIX_PATH=/opt/homebrew -DSH4_GLES3=ON
cmake --build build/macos-gles3 -j

# 4. Linux (需安装 SDL2 与 FFmpeg)
cmake -S . -B build/linux && cmake --build build/linux -j

# 5. Nintendo Switch (devkitPro podman 容器)
tools/build-switch.sh
```

桌面端运行方式：`build/macos/sh4 ./game`（或 `build/linux/sh4 ./game`）。

---

Silent Hill 为 Konami 商标。本项目与 Konami 无任何关联或背书关系。

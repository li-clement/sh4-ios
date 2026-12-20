# Silent Hill 4 iOS (iPhone 16e / ARM64) 构建与运行指南

## 1. 图形后端说明（GLES 3.0 + EAGL / ANGLE Metal）

在 `SH4_GLES3=1`（iOS 工程默认开启，macOS 上可通过 `-DSH4_GLES3=ON` 开启）模式下：
- 着色器统一收口为 `#version 300 es`（`precision highp float`），移除桌面 OpenGL 专属扩展与调用。
- 自动检测系统默认帧缓冲绑定（`g_default_fbo`，兼容 iOS EAGL 非 0 默认 FBO，避免真机黑屏）。
- 顶点 `D3DCOLOR` 在着色器中做 `.bgra` 分量重排，纹理统一以 `GL_RGBA8` 上传/回读并做 CPU BGRA↔RGBA 转换。
- 当驱动不支持硬件 S3TC（如 iOS EAGL / ANGLE）时，自动启用内置 DXT1/DXT3/DXT5 软解。
- 当驱动不支持 `glClipControl` / `GL_DEPTH_CLAMP` / `glDrawElementsBaseVertex` 时，自动走兼容回退路径。

## 2. 真机特性概览

- **UIScene 生命周期兼容（iOS 27+）**：`ios/project.yml` 与 `ios/Info.plist` 已配置 `UIApplicationSceneManifest`（`SH4SceneDelegate`），`src/runtime/ios_bridge.m` 自动将 SDL2 创建的 `UIWindow` 关联至当前活动的 `UIWindowScene`。
- **前后台自动暂停与防锁屏**：切后台时暂停音频设备并进入等待循环，阻断后台 GPU 提交避免触发 `Insufficient Permission`；回到前台自动恢复并开启防自动锁屏。
- **半透明虚拟触控手柄 + 蓝牙手柄**：支持左/右摇杆、左下内侧十字方向键（`▲ ▼ ◄ ►`）、`X / A / B / Y`、`L1 / L2 / R1 / R2`、`SEL / STA`、举枪锁定 `AIM`（映射 `R1`），右上角 `PAD` 随时显隐，接入蓝牙手柄后自动隐藏。
- **局内金手指（`CHT`）**：右上角 `CHT` 按钮可随时开关 **无限生命（Inf Health）** 与 **无限弹药（Inf Ammo，免换弹）**，也支持在启动器 Options 中保存到 `sh4.ini`。

## 3. 在 Xcode 中构建并部署到 iPhone 16e

仓库 `ios/frameworks/` 已内置编译好的 `SDL2.xcframework` 与 5 个精简版 FFmpeg `.xcframework`（`libavformat`、`libavcodec`、`libswscale`、`libswresample`、`libavutil`），`ios/sh4-ios.xcodeproj` 已可直接打开使用。

1. 确保先生成静态重编译源码（`src/recomp/gen/`）：
   ```bash
   python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
   tools/regen.sh
   ```
2. 打开工程并签名：
   ```bash
   open ios/sh4-ios.xcodeproj
   ```
   在 *Signing & Capabilities* 选择你的 Apple Developer Team，连接 iPhone 16e 后按 `Cmd + R` 安装运行。
   - 提示：使用个人免费 Apple ID 时，如 `SH4.entitlements` 中的 `extended-virtual-addressing` / `increased-memory-limit` 在特定描述文件下触发签名报错，可按需调整。
3. 拷入游戏数据：
   将 GOG 解包后的游戏目录内容（`SILENT HILL 4.exe`, `data/`, `demo/`, `movie/`, `sound/`, `sh4_caps.dat` 等）通过 **访达（Finder）** 或 iPhone **文件 App** 拷入 App 的 `Documents/` 目录。
4. 真机日志：
   运行时日志自动写入 `Documents/sh4.log`，崩溃日志写入 `Documents/sh4-crash.log`。

## 4. 从源码重编依赖（可选）

### 重编 `SDL2.xcframework`（iOS arm64）
```bash
curl -L https://www.libsdl.org/release/SDL2-2.32.10.tar.gz -o /tmp/SDL2-2.32.10.tar.gz
tar -xzf /tmp/SDL2-2.32.10.tar.gz -C /tmp
sh ios/scripts/build_sdl2_ios.sh /tmp/SDL2-2.32.10
```

### 重编精简版 FFmpeg XCFrameworks（仅含 SH4 FMV 所需解码器）
```bash
curl -L https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz -o /tmp/ffmpeg-7.1.1.tar.xz
tar -xf /tmp/ffmpeg-7.1.1.tar.xz -C /tmp
sh ios/scripts/build_ffmpeg_ios.sh /tmp/ffmpeg-7.1.1 --enable
```

### 如需修改 `ios/project.yml` 后重新生成工程
```bash
cd ios && xcodegen generate
```

## 5. 在 macOS 上用 ANGLE (Metal) 本地验证 GLES 3.0

1. 构建 GLES 3.0 版本：
   ```bash
   cmake -S . -B build/macos-gles3 -G Ninja -DCMAKE_PREFIX_PATH=/opt/homebrew -DSH4_GLES3=ON
   cmake --build build/macos-gles3 -j
   ```
2. 获取 macOS arm64 的 ANGLE 动态库（`libEGL.dylib` 与 `libGLESv2.dylib`），放到任意目录（例如 `./angle-macos/`）。
3. 使用 ANGLE Metal 后端启动游戏：
   ```bash
   DYLD_LIBRARY_PATH=./angle-macos ./build/macos-gles3/sh4 ./game
   ```

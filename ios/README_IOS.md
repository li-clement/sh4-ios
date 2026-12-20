# Silent Hill 4 iOS (iPhone 16e / ARM64) 构建与运行指南

## 1. 图形后端说明（GLES 3.0 + ANGLE Metal）

在 `SH4_GLES3=1`（iOS 上自动开启，macOS 上可通过 `-DSH4_GLES3=ON` 开启）模式下：
- 着色器统一收口为 `#version 300 es`（`precision highp float`），移除所有桌面 OpenGL 专属扩展与调用。
- 顶点 `D3DCOLOR` 在着色器中做 `.bgra` 分量重排，纹理统一以 `GL_RGBA8` 上传/回读并做 CPU BGRA↔RGBA 转换。
- 当驱动不支持硬件 S3TC（如 iOS Metal / ANGLE）时，自动启用内置 DXT1/DXT3/DXT5 软解。
- 当驱动不支持 `glClipControl` / `GL_DEPTH_CLAMP` / `glDrawElementsBaseVertex` 时，自动走兼容回退路径。

## 2. 在 macOS 上用 ANGLE (Metal) 本地验证 GLES 3.0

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
   （也可在配置 CMake 时传 `-DANGLE_LIB_DIR=/path/to/angle-macos` 将 rpath 写入可执行文件。）

## 3. 在 Xcode 中构建并部署到 iPhone 16e

1. 安装完整版 **Xcode**（App Store）。
2. 将以下 iOS arm64 依赖放入 `ios/frameworks/`：
   - `SDL2.xcframework`（建议 SDL2 2.30+，支持 iOS Metal/ANGLE 与 MFi/Xbox/DualSense 手柄）
   - `libEGL.xcframework` + `libGLESv2.xcframework`（ANGLE iOS Metal 后端；若暂不引入 ANGLE，可直接走系统 `OpenGLES.framework` 进行首屏验证）
   - FFmpeg iOS 静态库或 XCFramework（`libavformat`, `libavcodec`, `libswscale`, `libswresample`, `libavutil`）
3. 取消 `ios/project.yml` 底部对应 `.xcframework` 的注释后重新生成工程（或直接在 Xcode 中拖入 *Frameworks, Libraries, and Embedded Content*）：
   ```bash
   cd ios && xcodegen generate
   ```
4. 打开 `ios/sh4-ios.xcodeproj`，在 *Signing & Capabilities* 选择你的 Apple Developer Team。
   - `SH4.entitlements` 已配置 `extended-virtual-addressing` 与 `increased-memory-limit`，用于 4GB 虚拟地址空间映射。
5. 将 GOG 解包后的游戏目录内容（`SILENT HILL 4.exe`, `data/`, `demo/`, `movie/`, `sound/`, `sh4_caps.dat` 等）通过 **Finder / 文件 App** 拷入 App 的 `Documents/` 目录（`Info.plist` 已开启 `UIFileSharingEnabled` 与 `LSSupportsOpeningDocumentsInPlace`）。
6. 连接 iPhone 16e，选择真机目标运行。日志会自动写入 `Documents/sh4.log`，崩溃日志写入 `Documents/sh4-crash.log`。

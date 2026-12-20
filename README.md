<p align="center"><img src="logo.webp" alt="Silent Hill 4: The Room" width="600"></p>

<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

# Silent Hill 4: The Room — iOS / macOS / Switch Native Port

A native static-recompilation port of the PC version of **Silent Hill 4: The Room** for **iOS (ARM64)**, **macOS (Apple Silicon)**, **Linux**, and **Nintendo Switch**, forked from and built on top of [cutarev/sh4-nx](https://github.com/cutarev/sh4-nx).

It is **not an emulator**. The game's x86 executable is statically recompiled ahead of time to C and compiled directly to native ARM64 machine code. The Windows APIs the game expects (Direct3D 8, DirectSound, DirectInput, kernel32, user32...) are reimplemented over SDL2 and OpenGL / OpenGL ES 3.0; FMV cutscenes play natively via FFmpeg.

> **Disclaimer**: No game files are included. You need your own legal copy of the PC game (built and verified against the GOG release).

---

## Current Progress (iOS & macOS)

### iOS (Verified on iPhone 16e / iOS 27.2.1)
- **Native ARM64 Execution & Rendering**: Compiles and links cleanly with `SH4_GLES3=1` on Apple A18 GPU (OpenGL ES 3.0 over EAGL) with dynamic default FBO detection (`g_default_fbo`), CPU DXT1/DXT3/DXT5 decompression, and vertex-shader Y/Z remap.
- **iOS 27+ UIScene Lifecycle**: Implements `SH4SceneDelegate` + `UIApplicationSceneManifest` in `Info.plist` to satisfy modern iOS Scene lifecycle enforcement and bind SDL2's `UIWindow` automatically.
- **Background Pause & Wake Lock**: Automatically pauses audio (`dsound`) and blocks background GPU command submissions when entering background (`rt_wait_foreground`), preventing `kIOGPUCommandBufferCallbackErrorBackgroundExecutionNotPermitted`, while keeping the screen awake during active play.
- **FFmpeg Cutscenes (FMV)**: Pre-built minimal FFmpeg 7.1.1 static `.xcframework`s (`libavformat`, `libavcodec`, `libswscale`, `libswresample`, `libavutil`) are bundled in `ios/frameworks/` for native `movie/m_XX.pac` playback.
- **Virtual Touch Controller + Bluetooth Gamepad**:
  - Multi-touch overlay adapting to Safe Area insets: left virtual stick + D-Pad (`▲ ▼ ◄ ►`), right face buttons (`X / A / B / Y`) + right stick, shoulder buttons (`L1 / L2 / R1 / R2`), `SEL / STA`, and a dedicated `AIM` toggle button mapped to `R1` (lock-on/aim).
  - Top-right `PAD` button toggles the overlay anytime; automatically hides when a Bluetooth controller is connected.
- **In-Game Cheats (`CHT`)**:
  - Top-right `CHT` button opens a native menu anytime to toggle **Infinite Health** and **Infinite Ammo** (no reload) in real time, and also persists via `sh4.ini` (`cheat_hp` / `cheat_ammo`) from the launcher Options.

### macOS (Apple Silicon)
- Dual CMake build targets verified:
  - Desktop OpenGL 4.1 (`build/macos`)
  - OpenGL ES 3.0 / ANGLE Metal (`build/macos-gles3`)

---

## Quick Start for iOS

`ios/frameworks/` already includes pre-built `SDL2.xcframework` and the 5 minimal FFmpeg `.xcframework`s, and `ios/sh4-ios.xcodeproj` is ready to open.

1. **Generate static recompilation sources** (required once if `src/recomp/gen/` is not yet generated; place your GOG game folder at `game/`):
   ```sh
   python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
   tools/regen.sh
   ```
2. **Open Xcode project & sign**:
   ```sh
   open ios/sh4-ios.xcodeproj
   ```
   Select your **Apple Developer Team** under *Signing & Capabilities* (adjust Bundle Identifier if needed), connect your iPhone, and press `Cmd + R`.
3. **Copy PC game data**:
   Copy all contents of your GOG game folder (`SILENT HILL 4.exe`, `data/`, `demo/`, `movie/`, `sound/`, `sh4_caps.dat`, etc.) into the app's `Documents/` directory via **Finder** (iPhone → Files → Silent Hill 4) or the iOS **Files** app.
4. **Logs & Troubleshooting**:
   Runtime logs are written to `Documents/sh4.log`, and fatal crash logs to `Documents/sh4-crash.log`. See [ios/README_IOS.md](ios/README_IOS.md) for advanced build options (rebuilding SDL2/FFmpeg XCFrameworks or ANGLE Metal setup).

---

## Building for macOS / Linux / Switch

Place the PC game folder (or a symlink) at `game/` in the repository root, then:

```sh
# 1. Regenerate lifted C sources from "SILENT HILL 4.exe"
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
tools/regen.sh

# 2. macOS (Desktop OpenGL 4.1)
cmake -S . -B build/macos -G Ninja -DCMAKE_PREFIX_PATH=/opt/homebrew
cmake --build build/macos -j

# 3. macOS (OpenGL ES 3.0 / ANGLE Metal validation)
cmake -S . -B build/macos-gles3 -G Ninja -DCMAKE_PREFIX_PATH=/opt/homebrew -DSH4_GLES3=ON
cmake --build build/macos-gles3 -j

# 4. Linux (needs SDL2 and FFmpeg)
cmake -S . -B build/linux && cmake --build build/linux -j

# 5. Nintendo Switch (in the devkitPro podman container)
tools/build-switch.sh
```

Run desktop builds with: `build/macos/sh4 ./game` (or `build/linux/sh4 ./game`).

---

Silent Hill is a trademark of Konami. This project is not affiliated with or endorsed by Konami.

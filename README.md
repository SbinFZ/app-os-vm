<div align="center">

<img src="screenshots/AppIcon-1024.png" width="128" height="128" alt="UnkernelDebian App Icon" style="border-radius: 28px;" />

# app-os-vm (`UnkernelDebian`)

**Native iOS Debian 13 (Trixie) Desktop OS & Linux 7.3.4 VM — Pure C/Objective-C Static Compilation, Zero WebView, Zero Dynamic JIT**

**原生 iOS Debian 13 (Trixie) 桌面系统与 Linux 7.3.4 虚拟机 — 纯 C/OC 静态编译 · 彻底移除 WebView · 零动态 JIT**

[![Platform](https://img.shields.io/badge/Platform-iOS%2016.0%2B%20%7C%20iPadOS-007AFF?logo=apple&logoColor=white)](https://github.com/SbinFZ/app-os-vm)
[![Kernel](https://img.shields.io/badge/Linux%20Kernel-7.3.4%2B%20(arch%2Fwasm%20Sv48)-FCC624?logo=linux&logoColor=black)](https://unkernel.dev/)
[![Distro](https://img.shields.io/badge/RootFS-Debian%2013%20(Trixie)%20arm64-A81D33?logo=debian&logoColor=white)](https://www.debian.org/)
[![Architecture](https://img.shields.io/badge/Runtime-wasm2c%20%2B%20ARM64%20Coroutines-3B82F6)](Sources/Core/UKKernelBridge.m)
[![License: MIT](https://img.shields.io/badge/License-MIT-10B981.svg)](LICENSE)
[![Community: LINUX DO](https://img.shields.io/badge/Community-LINUX%20DO-FFB000?logo=discourse&logoColor=white)](https://linux.do/)

[**English**](#1-overview-english) · [**中文介绍**](#2-项目介绍-中文) · [**Live Preview / 动态预览**](#-live-preview--动态效果预览) · [**Architecture / 核心架构**](#-system-architecture--系统架构) · [**Quick Start / 快速开始**](#-quick-start--快速构建与安装)

</div>

---

## 🎬 Live Preview / 动态效果预览

<div align="center">

### Multi-Scene Showcase (Boot Splash → CLI → Landscape Quad Desktop → iPad Workspace)
<img src="screenshots/preview.gif" width="100%" alt="UnkernelDebian Multi-Scene Animated Showcase" />

<br/>

### Real-Time Boot & 4-Window Desktop Recording (157 ms Kernel Boot)
<img src="screenshots/boot_demo.gif" width="360" alt="Real-time iOS Simulator Boot to Debian 13 Desktop GIF" />

</div>

---

## 📸 Screenshots / 实测截图快照

| Boot Splash Waiting Screen<br/>内核引导启动等待图 | iPhone 15 Pro Max Portrait<br/>竖屏多标签终端与桌面 | Native AArch64 ELF Commands<br/>终端执行原生 Debian 命令 |
| :---: | :---: | :---: |
| <img src="screenshots/sim_boot_splash.png" width="260" alt="Boot Splash Screen" /> | <img src="screenshots/sim_iphone15promax_debian.png" width="260" alt="iPhone 15 Pro Max Portrait Desktop" /> | <img src="screenshots/sim_iphone_commands.png" width="260" alt="Debian 13 Terminal Commands" /> |

| iPhone Landscape Quad-Window Desktop<br/>iPhone 横屏四窗全景桌面 | iPad Pro Adaptive Quad-Window Workspace<br/>iPad Pro 四窗平铺桌面 |
| :---: | :---: |
| <img src="screenshots/sim_iphone_landscape.png" width="460" alt="iPhone Landscape Quad Desktop" /> | <img src="screenshots/sim_ipad_quad.png" width="380" alt="iPad Pro Quad Desktop" /> |

---

## 1. Overview (English)

**app-os-vm (`UnkernelDebian`)** brings a full interactive **Debian 13 (Trixie)** environment running on a real **Linux 7.3.4+** kernel directly onto **iPhone and iPad** as a single native Mach-O binary—**with zero `WKWebView`, zero JavaScript engine, and zero runtime JIT entitlements**.

Inspired by the core architecture of [unkernel.dev](https://unkernel.dev/), which compiles the Linux kernel (`arch/wasm` with Sv48 virtual memory MMU) together with the `kwemu` AArch64 CPU emulator into WebAssembly, this project takes the **hardcore native static compilation route**:

1. **Ahead-of-Time Static Compilation (`wasm2c` → `libunkernel.a`)**: Transpiles `unkernel.wasm` into 8 C compilation units (~1.47M lines of generated C) and compiles them with Clang into static libraries (`lib/device/libunkernel.a` for physical iOS devices and `lib/sim/libunkernel.a` for iOS Simulator).
2. **Custom ARM64 Assembly Coroutine Switcher (`uk_co_switch`)**: Replaces browser `WebAssembly.Suspending` (JSPI) with a naked ARM64 assembly context switcher (`Sources/Core/UKKernelBridge.m`) that saves and restores `x19..x30`, `sp`, and NEON `d8..d15` across dedicated 512 KiB per-task kernel coroutine stacks.
3. **iOS-Compliant Interpreter Mode (`jit=0`)**: Forces `kw_host_jit_caps() = 0` to disable dynamic user-space Wasm JIT, running unmodified AArch64 Debian 13 ELF binaries (`/bin/bash`, `coreutils`, `glimmer`, etc.) through `kwemu`'s decoded-instruction-cache interpreter inside standard iOS sandbox constraints.
4. **Pure C/Objective-C Paravirtual Host Drivers**:
   - **`wasi_snapshot_preview1`**: High-resolution monotonic/realtime clocks, `arc4random_buf` entropy, `/initrd` preopen, `hvc0` console streams, and `pthread_cond_timedwait` idle parking.
   - **`kwblk` Block Storage**: Read-only `/dev/wda` (`debian.erofs`, 74 MiB) + read-write `/dev/wdb` (`datadisk.kwsparse`, 4 GiB `ext4` `LABEL=kwdata`) backed by a 4 KiB block Copy-on-Write (COW) hash table persisted to `Documents/debian_cow.overlay`.
   - **`kwfb` + `kwinput` Display & Input**: Renders guest physical RAM `/dev/fb0` (`XRGB8888`) at 30–60 FPS via `CADisplayLink` and injects Linux `evdev` events (`event0` keyboard, `event1` relative mouse, `event2` normalized `0..32767` absolute touch tablet).
   - **`kwvsock` + `kwtty` Multiplexer**: Full `virtio-vsock` packet state machine (Host CID 2 ⇄ Guest CID 3 Port 1022) enabling concurrent multi-tab interactive PTY sessions (`pts/0`, `pts/1`, ...) and background `PIPES` command execution for the File Manager and System Monitor.
5. **Responsive Portrait & Landscape Desktop UI**:
   - Built with pure UIKit (`UISceneDelegate` lifecycle compatible with iOS 16 through iOS 27+).
   - Supports **floating, draggable, resizable, and auto-tiled windows** across Portrait and Landscape orientations.
   - Includes a full **VT100/ANSI Multi-Tab Terminal** with a custom iOS keyboard dismiss accessory bar (`⌨️ 收起键盘 ▾`), interactive scroll-to-dismiss, quick shortcut bar (`Tab`, `Ctrl+C`, `Ctrl+D`, arrows, `uname -a`, `htop`, `df -h`), **`/dev/fb0` Graphical Framebuffer Display**, **Debian File Manager**, and **Kernel & System Monitor**.

---

## 2. 项目介绍 (中文)

> 完整纯中文文档亦可参阅：[README_CN.md](README_CN.md)

**app-os-vm (`UnkernelDebian`)** 是一款运行在 iPhone 与 iPad 上的原生 **Debian 13 (Trixie) 桌面操作系统与 Linux 7.3.4 虚拟机应用**。项目参考 [unkernel.dev](https://unkernel.dev/) 的核心架构，采用**“纯 C/Objective-C 静态编译，彻底去掉 WebView”**的硬核工程路线，将整个 Linux 内核、AArch64 用户态模拟器与宿主驱动打包进单个原生 iOS Mach-O 可执行文件中：

### 核心技术亮点

- **零 WebView · 纯静态 Mach-O 编译 (`wasm2c`)**
  使用 WABT `wasm2c --num-outputs=8` 将 `unkernel.wasm`（内含 Linux 7.3.4 `arch/wasm` Sv48 MMU 内核与 `kwemu` AArch64 模拟器）转译为 8 个 C 源码分片，配合 `-DWASM_RT_USE_MMAP=0 -DWASM_RT_MEMCHECK_BOUNDS_CHECK=1 -DWASM_RT_SKIP_SIGNAL_RECOVERY=1` 编译为静态库 `libunkernel.a`，在 iPhone 15 Pro Max 真机上仅需 **157 ms** 即可完成 Linux 内核引导并挂载 Debian 13 根文件系统。
- **手写 ARM64 汇编协程栈切换 (`uk_co_switch`)**
  在脱离浏览器 JS 引擎后，无需 `WebAssembly.Suspending` (JSPI)。我们在 `Sources/Core/UKKernelBridge.m` 中编写了纯 ARM64 汇编上下文切换函数 `uk_co_switch`，直接保存/恢复 `x19..x30`、`sp` 与浮点寄存器 `d8..d15`，为每个 Linux 内核线程分配独立 512 KiB 协程栈并同步维护 `wasm_rt_call_stack_depth`，无缝衔接 `wasm_switch_to` 与 `ret_from_fork`。
- **关闭动态 JIT (`jit=0`) · 100% 符合 iOS 沙盒规范**
  `w2c_unkernel_kw_host_jit_caps` 恒定返回 `0`，彻底关闭运行期用户态动态 JIT 编译，完全依托 `kwemu` 内置的解码指令缓存解释器（Decoded Instruction Cache Interpreter）直接运行标准 Debian 13 `aarch64` ELF 二进制程序，无需越狱或特殊 Entitlement 即可在真机直接签名运行。
- **纯 C/Objective-C 重写五大宿主半虚拟化驱动**
  1. **`wasi_snapshot_preview1`**：提供纳秒级时钟、`arc4random_buf` 硬件随机数熵、`/initrd` 预打开文件表、`hvc0` 主控制台流与 `pthread_cond_timedwait` 休眠唤醒。
  2. **`kwblk` 块设备与 4 GiB 写时复制持久化**：设备 `0` (`/dev/wda`) 只读零拷贝挂载 74 MiB `debian.erofs`；设备 `1` (`/dev/wdb`) 解析 `datadisk.kwsparse` (4 GiB `ext4` `LABEL=kwdata`) 并实现 4 KiB 块粒度 Copy-on-Write 哈希表，实时持久化至 iOS 沙盒 `Documents/debian_cow.overlay`。
  3. **`kwfb` 帧缓冲显示 (`/dev/fb0`)**：通过 `CADisplayLink` 与 `CGBitmapContextCreateImage` 直接映射客户机物理内存中的 `XRGB8888` 像素缓冲，实时渲染 Linux 原生图形界面（如 Debian 自带的 `glimmer` 桌面应用）。
  4. **`kwinput` Linux `evdev` 键鼠触控注入**：在视图内滑动/点击即可注入 `event2` 绝对坐标触控事件 (`0..32767`)、`event1` 相对鼠标事件与 `event0` 方向键/回车按键码。
  5. **`kwvsock` + `kwtty` 多路复用通道**：完整实现 44 字节 `virtio_vsock_hdr` 状态机（Host CID 2 ⇄ Guest CID 3 Port 1022），支持开启无限个独立 PTY 终端标签页 (`pts/0`, `pts/1`...) 以及供文件管理器和系统监控器并发调用的后台 `PIPES` 通道。
- **全功能原生桌面环境（横竖屏自适应 + 键盘便捷收起）**
  - 支持**竖屏 / 横屏一键切换**与重力感应旋转、窗口自由拖拽、右下角缩放、最大化及**一键四窗平铺 (`Tile 4`)**。
  - 专为移动端优化的 **VT100 终端键盘收起体验**：配备键盘顶部 `⌨️ 收起键盘 ▾` 辅助栏、快捷栏/输入栏双 `⌨️▾` 按钮、下滑交互式收起键盘、点击终端输出区收起键盘，以及点击 `Run ⏎` 自动执行并收起键盘。

---

## 🏗️ System Architecture / 系统架构

```
+-----------------------------------------------------------------------------------+
|                        UnkernelDebian Native iOS App (UIKit)                      |
|                                                                                   |
|  +-----------------------+  +-----------------------+  +-----------------------+  |
|  |   UKTerminalView      |  |   UKFramebufferView   |  |  UKFileManagerView &  |  |
|  |  Multi-Tab VT100 CLI  |  |   /dev/fb0 XRGB8888   |  |  UKSystemMonitorView  |  |
|  |  (hvc0 + vsock PTYs)  |  |  + Linux evdev Touch  |  | (vsock PIPES Channel) |  |
|  +-----------+-----------+  +-----------+-----------+  +-----------+-----------+  |
|              |                          |                          |              |
|              +--------------------------+--------------------------+              |
|                                         |                                         |
|  +--------------------------------------v--------------------------------------+  |
|  |                     UKKernelBridge (Objective-C / C11)                      |  |
|  |                                                                             |  |
|  |  * ARM64 Assembly Coroutine Switcher (`uk_co_switch`: x19..x30, sp, d8..15) |  |
|  |  * Host Drivers: wasi_snapshot_preview1 | kwblk (EROFS + 4GB ext4 COW)      |  |
|  |                  kwfb (/dev/fb0) | kwinput (evdev) | kwvsock (CID 2<->3)    |  |
|  +--------------------------------------+--------------------------------------+  |
|                                         | Static Link (-lunkernel)                |
|  +--------------------------------------v--------------------------------------+  |
|  |               libunkernel.a (wasm2c AOT C Shards 0..7, jit=0)               |  |
|  |                                                                             |  |
|  |  * Linux Kernel 7.3.4+ (arch/wasm, Sv48 MMU, virtio/kw paravirt drivers)    |  |
|  |  * kwemu AArch64 CPU Interpreter (Executes Debian 13 arm64 ELF binaries)    |  |
|  |  * /dev/wda -> debian.erofs (74 MB) | /dev/wdb -> datadisk.kwsparse (4 GB)  |  |
|  +-----------------------------------------------------------------------------+  |
+-----------------------------------------------------------------------------------+
```

### Key Subsystems & Source Files

| File / Directory | Responsibility |
| --- | --- |
| `Sources/Core/UKKernelBridge.h/.m` | C/Objective-C kernel runtime, ARM64 `uk_co_switch` coroutine engine, `wasi_snapshot_preview1`, `kwblk` COW storage, `kwfb`, `kwinput`, and `kwvsock` (`kwtty` port 1022) protocol stack |
| `Sources/Terminal/UKVT100Screen.h/.m` | VT100/ANSI escape sequence parser and terminal character grid buffer |
| `Sources/Terminal/UKTerminalView.h/.m` | Multi-tab terminal emulator UI, command runner, shortcut bar, and keyboard dismiss toolbar |
| `Sources/Desktop/UKDesktopViewController.h/.m` | Root Debian 13 desktop workspace, top telemetry bar, Dock, orientation switcher, window tiling, and animated boot splash overlay |
| `Sources/Desktop/UKWindowView.h/.m` | Draggable, resizable, focus-aware floating desktop window container |
| `Sources/Desktop/UKFramebufferView.h/.m` | Real-time `/dev/fb0` (`XRGB8888`) display renderer + `evdev` touch/mouse/keyboard pad |
| `Sources/Desktop/UKFileManagerView.h/.m` | Visual Debian filesystem explorer powered by asynchronous `vsock` `PIPES` commands |
| `Sources/Desktop/UKSystemMonitorView.h/.m` | Real-time Linux kernel & process telemetry monitor (`uname`, `uptime`, `free`, `ps`) |
| `Sources/Core/UKNetStack.h/.m` | User-space SLIRP NAT virtual network stack (`eth0` `10.0.2.15/24`, ARP, DHCP, ICMP, UDP/DNS, TCP NAT) |
| `Sources/App/SceneDelegate.h/.m` | `UIWindowSceneDelegate` lifecycle support (compatible with iOS 16 through iOS 27+) |
| `guest/src/uk_fb_desktop.c` | Full-screen Debian 13 (Trixie) `/dev/fb0` graphical multi-window desktop environment + 1:1 `evdev` tablet cursor |
| `guest/src/sysbench_lite.c` | Native Linux `aarch64` CPU & memory bandwidth benchmark utility |
| `guest/layer/` | Custom `/kw/layer` overlay scripts (`neofetch`, `pkg`, `busybox` 305-applet symlink, `/etc/profile.d/kw-path.sh`) |
| `scripts/build_libunkernel.sh` | Automated pipeline to fetch `debian.erofs`, inject `guest/layer` into `unkernel.initrd`, and compile `libunkernel.a` |
| `scripts/build_ipa.sh` | One-command `.ipa` packager producing `build/UnkernelDebian.ipa` (unsigned for AltStore/SideStore/TrollStore or Team-signed) |
| `.github/workflows/build-ipa.yml` | GitHub Actions workflow that builds and uploads `UnkernelDebian.ipa` automatically on every push or manual trigger |

---

## 🚀 Quick Start / 快速构建与安装

### 1. Prerequisites / 环境准备

- **macOS** (Apple Silicon recommended) with **Xcode 16+**
- Install **WABT** (`wasm2c`) and **XcodeGen**:
  ```bash
  brew install wabt xcodegen
  ```

### 2. Clone & Prepare Static Libraries / 克隆与准备静态库

```bash
git clone https://github.com/SbinFZ/app-os-vm.git
cd app-os-vm

# If lib/sim/libunkernel.a or lib/device/libunkernel.a is not present, build it from assets/unkernel.wasm:
./scripts/build_libunkernel.sh

# Generate UnkernelDebian.xcodeproj from project.yml:
xcodegen generate
```

### 3. Run in iOS Simulator / 在 iOS 模拟器中编译运行

```bash
# Build for iOS Simulator (arm64)
xcodebuild -project UnkernelDebian.xcodeproj \
  -scheme UnkernelDebian \
  -sdk iphonesimulator \
  -derivedDataPath ./build \
  CODE_SIGNING_ALLOWED=NO \
  build

# Install & launch on the currently booted Simulator
xcrun simctl install booted ./build/Build/Products/Debug-iphonesimulator/UnkernelDebian.app
xcrun simctl launch booted dev.unkernel.debian.ios
```

### 4. Build `.ipa` & Install on Physical iPhone / iPad / 编译 `.ipa` 与安装真机

#### Option A: One-Command Local `.ipa` Build (AltStore / SideStore / Sideloadly / TrollStore)

```bash
# Builds libunkernel.a (if needed), compiles Release-iphoneos, and packages build/UnkernelDebian.ipa:
./scripts/build_ipa.sh

# Or build a signed IPA with your Apple Developer Team ID:
DEVELOPMENT_TEAM="YOUR_TEAM_ID" BUNDLE_ID="com.yourname.unkernel" ./scripts/build_ipa.sh
```

The resulting `build/UnkernelDebian.ipa` can be installed directly via **AltStore**, **SideStore**, **Sideloadly**, **TrollStore**, or **Xcode Devices**.

#### Option B: Cloud `.ipa` Build via GitHub Actions (No Local Mac Required)

1. **Fork** this repository on GitHub.
2. Open the **Actions** tab in your forked repository and select **Build iOS IPA & Simulator CI**.
3. Click **Run workflow** (or push any commit to `main`).
4. Once completed, download **`UnkernelDebian-iOS-IPA`** (`UnkernelDebian.ipa`) from the workflow run's **Artifacts** section and sideload it onto your device.

#### Option C: Direct USB / Wi-Fi Install via Xcode / `xcrun devicectl`

1. Open `UnkernelDebian.xcodeproj` in Xcode (or set `DEVELOPMENT_TEAM: "YOUR_TEAM_ID"` in `project.yml` and run `xcodegen generate`).
2. Connect your iPhone/iPad and run:
   ```bash
   xcodebuild -project UnkernelDebian.xcodeproj \
     -scheme UnkernelDebian \
     -destination "generic/platform=iOS" \
     -derivedDataPath ./build \
     -allowProvisioningUpdates \
     build

   # Replace <DEVICE_UDID> with your iPhone UDID from `xcrun devicectl list devices`
   xcrun devicectl device install app --device <DEVICE_UDID> ./build/Build/Products/Debug-iphoneos/UnkernelDebian.app
   xcrun devicectl device process launch --device <DEVICE_UDID> dev.unkernel.debian.ios
   ```

---

## 📊 Benchmarks / 实测性能指标

| Metric / 指标 | iOS Simulator (Apple Silicon) | iPhone 15 Pro Max (Physical Device) |
| --- | --- | --- |
| **Kernel Boot to Debian 13 Shell** | `~145 ms` | **`157 ms`** |
| **Guest RAM Allocation** | `512 MiB` (Bounds-Checked Heap) | `512 MiB` (Bounds-Checked Heap) |
| **Root Filesystem (`/dev/wda`)** | `74 MiB` `debian.erofs` (Read-Only) | `74 MiB` `debian.erofs` (Read-Only) |
| **Persistent Data Disk (`/dev/wdb`)** | `4.0 GiB` `ext4` (4 KiB COW Overlay) | `4.0 GiB` `ext4` (4 KiB COW Overlay) |
| **Framebuffer Refresh (`/dev/fb0`)** | `30–60 FPS` (`XRGB8888`) | `30–60 FPS` (`XRGB8888`) |
| **Runtime Dynamic JIT Required** | `None (jit=0)` | `None (jit=0)` |

---

## 🔒 Hardware Sandbox Boundaries & Platform Roadmap / 硬件边界分析与跨平台规划

### 1. Can This App Replace Hardware Multi-Tools (e.g., Flipper Zero)? / 本应用能否替代 Flipper Zero 等硬件工具？

**Short Answer: No.** The virtual Linux kernel does **not** directly drive the phone's physical hardware. Guest Debian runs inside an unprivileged user-space sandbox (`Sources/Core/UKKernelBridge.m`) completely isolated from underlying silicon. The paravirtual device layer exposes only a virtual block device (`kwblk`), framebuffer (`kwfb`), input queue (`kwinput`), and virtual console/socket (`kwvsock`/`kwtty`), while `Sources/Core/UKNetStack.m` translates guest Ethernet frames into standard iOS user-space BSD socket requests via SLIRP NAT. Even with custom host-side bridges, the app remains bound by iOS system entitlements and physical antenna hardware:

- **Missing Dedicated RF Transceivers & GPIO Pins / 缺失专用物理射频与引脚**: Flipper Zero relies on Sub-1GHz radio transceivers (300–928 MHz), 125 kHz LF RFID coils, infrared (IR) TX/RX LEDs, and physical GPIO / 1-Wire pins. iPhone hardware physically lacks these antennas and pins; software cannot synthesize those physical signals.
- **No Wi-Fi Monitor Mode or Frame Injection / 无线网卡不支持监听与注入**: The iPhone Wi-Fi chipset is strictly locked down by Apple firmware and exposes no raw 802.11 frame interface to third-party apps. Tools inside Debian can initiate standard TCP/UDP network connections, but cannot capture over-the-air handshakes or inject management frames.
- **System-Restricted Bluetooth & NFC / 蓝牙与近场通信受系统限制**: iOS only permits standard BLE GATT scanning and characteristic read/write via `CoreBluetooth`, prohibiting raw HCI controller takeover (`hci0`) or arbitrary advertisement spoofing. Similarly, `CoreNFC` restricts low-level sector access and arbitrary card UID emulation.
- **No Raw USB Device Passthrough / 外接硬件无法直通虚拟内核**: Even if an external radio dongle is plugged into the USB-C port, the iOS app sandbox does not grant raw USB device passthrough or custom USB HID gadget emulation to the guest Linux kernel.

**Feasible Portable Debugging Extensions via Host Bridging / 可通过宿主层桥接实现的随身调试能力**:
- **LAN Protocol Debugging & Probing / 局域网协议调试与探测**: Over the existing `UKNetStack` user-space network stack, Debian can natively run standard TCP/UDP port scanners, service probes, DNS diagnostics, and SSH/TLS terminal tools.
- **Standard BLE GATT Debugger / 标准低功耗蓝牙调试器**: By bridging iOS `CoreBluetooth` over `virtio-vsock` or a virtual serial port, Linux user-space tools can inspect nearby BLE peripherals and test GATT characteristic reads/writes.
- **Portable Console for External MCU Nodes / 外置微控制器开发板的随身主控**: The phone can connect to external MCU boards (such as ESP32 / Sub-GHz modules) over BLE or Wi-Fi TCP/UDP, using Debian on the phone for graphical UI and script orchestration while offloading physical RF operations to the external board.

### 2. Platform Roadmap (Android Support) / 平台规划（关于 Android）

- **iOS / iPadOS First**: The project currently focuses on native iOS and iPadOS (`wasm2c` static compilation + ARM64 coroutine switching).
- **No Immediate Android Plan / 当前暂无安卓计划**: There is no active plan for an Android version at this stage, though an Android port (`JNI` + `Bionic` ARM64 coroutine bridge) remains technically possible in the future depending on actual community and personal interest (**当前还没有安卓的计划，但后续有可能，看实际的兴趣走向**).

---

## 🙏 Acknowledgments / 致谢

- **[unkernel.dev](https://unkernel.dev/)**: For pioneering the WebAssembly Linux kernel (`arch/wasm` Sv48 MMU), `kwemu` AArch64 emulator, and paravirtual device specifications (`kwblk`, `kwfb`, `kwinput`, `kwvsock`, `kwtty`).
- **[WABT (WebAssembly Binary Toolkit)](https://github.com/WebAssembly/wabt)**: For `wasm2c` and the `wasm-rt` C runtime.
- **[Debian Project](https://www.debian.org/)**: For the Debian 13 (Trixie) `arm64` userland.
- **[LINUX DO](https://linux.do/)**: 感谢 [LINUX DO 社区](https://linux.do/) 的技术交流与开源支持（友情链接：[https://linux.do/](https://linux.do/)）。

---

## 📄 License

Released under the [MIT License](LICENSE).

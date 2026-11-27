# Contributing to app-os-vm (UnkernelDebian for iOS)

Thank you for your interest in contributing to **app-os-vm** (`UnkernelDebian`)! This document provides guidelines and instructions for building, debugging, and contributing to the project.

---

## Architecture Overview

Unlike browser-based WebAssembly Linux runners, **app-os-vm** compiles the entire Linux 7.3.4 kernel (`arch/wasm` + Sv48 virtual memory MMU) and `kwemu` AArch64 user-space emulator ahead-of-time into a native iOS Mach-O executable via `wasm2c`:

- `Sources/Core/UKKernelBridge.h/.m`: Core C/Objective-C bridge hosting `libunkernel.a`, ARM64 inline assembly coroutine stack switching (`uk_co_switch`), `wasi_snapshot_preview1`, `kwblk` (EROFS + 4 GiB ext4 COW overlay), `kwfb` (`/dev/fb0`), `kwinput` (`evdev`), and `kwvsock` (`virtio-vsock` CID 2 ⇄ CID 3 port 1022 `kwtty` multiplexer).
- `Sources/Terminal/`: VT100/ANSI screen state machine (`UKVT100Screen`) and multi-tab interactive terminal view (`UKTerminalView`) with iOS keyboard accessory bar and quick keybar.
- `Sources/Desktop/`: Native UIKit desktop environment (`UKDesktopViewController`), floating/resizable window manager (`UKWindowView`), `/dev/fb0` display + virtual D-pad (`UKFramebufferView`), Debian file manager (`UKFileManagerView`), and real-time kernel telemetry monitor (`UKSystemMonitorView`).

---

## Development Setup

### Prerequisites

1. **macOS** with **Xcode 16+** and iOS Simulator runtime installed.
2. **Homebrew packages**:
   ```bash
   brew install wabt xcodegen
   ```

### Rebuilding `libunkernel.a` from `unkernel.wasm`

If you update `assets/unkernel.wasm` or want to build the static libraries from scratch:

```bash
./scripts/build_libunkernel.sh
```

### Regenerating the Xcode Project

Whenever files are added or `project.yml` is modified:

```bash
xcodegen generate
```

---

## Pull Request Checklist

1. Ensure the project compiles cleanly for both `iphonesimulator` and `iphoneos` SDKs without errors.
2. Verify both **Portrait** and **Landscape** layouts on iPhone and iPad simulators.
3. Keep `w2c_unkernel_kw_host_jit_caps` returning `0` (`jit=0`) so the app runs strictly within standard iOS sandbox policies without dynamic JIT entitlements.
4. Use clear, conventional commit messages (`feat:`, `fix:`, `docs:`, `refactor:`).

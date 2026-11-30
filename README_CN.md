<div align="center">

<img src="screenshots/AppIcon-1024.png" width="128" height="128" alt="UnkernelDebian App Icon" style="border-radius: 28px;" />

# app-os-vm (`UnkernelDebian`) — 中文文档

**iOS / iPadOS 原生 Debian 13 (Trixie) 桌面系统与 Linux 7.3.4 虚拟机**  
*纯 C/Objective-C 静态编译 · 手写 ARM64 汇编协程切换 · 零 WebView · 零动态 JIT*

[![Community: LINUX DO](https://img.shields.io/badge/Community-LINUX%20DO-FFB000?logo=discourse&logoColor=white)](https://linux.do/)

[**English README**](README.md) · [**动态预览**](#-动态预览) · [**实测截图**](#-实测截图) · [**核心技术揭秘**](#-核心技术揭秘) · [**快速构建与安装**](#-快速构建与真机安装)

</div>

---

## 🎬 动态预览

<div align="center">

### 全流程多场景轮播预览（启动等待画面 → 竖屏终端 → 原生命令执行 → 横屏四窗桌面 → iPad 四窗工作台）
<img src="screenshots/preview.gif" width="100%" alt="UnkernelDebian 全流程预览动图" />

<br/>

### 模拟器实时录制：启动等待进度动画 → 157 ms 内核挂载 → 四窗桌面并发运行
<img src="screenshots/boot_demo.gif" width="360" alt="UnkernelDebian 实时录制启动动图" />

</div>

---

## 📸 实测截图

| 启动等待画面 (`BootSplash`) | iPhone 15 Pro Max 竖屏桌面 | 终端运行 Debian 13 命令 |
| :---: | :---: | :---: |
| <img src="screenshots/sim_boot_splash.png" width="260" /> | <img src="screenshots/sim_iphone15promax_debian.png" width="260" /> | <img src="screenshots/sim_iphone_commands.png" width="260" /> |

| iPhone 横屏四窗全景桌面 | iPad Pro 四窗平铺桌面 |
| :---: | :---: |
| <img src="screenshots/sim_iphone_landscape.png" width="460" /> | <img src="screenshots/sim_ipad_quad.png" width="380" /> |

---

## 💡 核心技术揭秘

本项目基于 [unkernel.dev](https://unkernel.dev/) 的核心思路，彻底摒弃了传统的 `WKWebView` 容器方案，采用**纯 C/Objective-C 静态编译路线**将完整的 Linux 7.3.4 内核与 Debian 13 桌面带入原生 iOS 应用：

1. **静态编译 Wasm 内核 (`wasm2c` → `libunkernel.a`)**
   - 将包含 Linux 7.3.4 (`arch/wasm` Sv48 虚拟内存 MMU) 与 `kwemu` AArch64 模拟器的 `unkernel.wasm` 通过 `wasm2c --num-outputs=8` 转译为 8 个 C 源码文件（共约 147 万行 C 代码），直接用 Clang 编译为原生 ARM64 静态库并与 Objective-C 界面代码链接为单一 Mach-O 可执行文件。
2. **手写 ARM64 汇编协程栈切换 (`uk_co_switch`)**
   - 浏览器中 `unkernel` 依赖 JSPI (`WebAssembly.Suspending`) 实现 Linux 内核线程上下文切换。本项目在 `Sources/Core/UKKernelBridge.m` 中编写了裸 ARM64 汇编函数 `uk_co_switch`，直接保存/恢复 `x19..x30`、`sp` 与 `d8..d15` 寄存器，并为每个内核任务分配独立 512 KiB 原生栈，完美接管 `wasm_switch_to` 与 `ret_from_fork`。
3. **关闭动态用户态 JIT (`jit=0`)**
   - iOS 普通应用沙盒禁止动态映射可执行内存（`MAP_JIT`）。本项目将 `w2c_unkernel_kw_host_jit_caps` 固定返回 `0`，完全使用 `kwemu` 的解码指令缓存解释器运行 Debian 13 原生 `aarch64` ELF 二进制文件，普通开发者账号签名即可直接安装至 iPhone 15 Pro Max 真机运行。
4. **纯 C/Objective-C 重写全套宿主驱动**
   - **`kwblk` 块设备驱动**：`/dev/wda` 只读挂载 74 MiB `debian.erofs`；`/dev/wdb` 挂载 4 GiB `datadisk.kwsparse` (`ext4` `/data`)，配合 4 KiB 块粒度写时复制（COW）持久化至沙盒 `Documents/debian_cow.overlay`。
   - **`kwfb` + `kwinput` 帧缓冲与键鼠触控**：实时将客户机物理内存中的 `/dev/fb0` (`XRGB8888`) 渲染至 UIKit 窗口，并将触控操作转换为 Linux `evdev` 输入事件。
   - **`kwvsock` + `kwtty` 多路复用**：实现 `virtio_vsock_hdr`（Host CID 2 ⇄ Guest CID 3 端口 1022），支持多标签页 PTY 终端与文件管理器/系统监控器后台命令并发执行。

---

## 🚀 快速构建与真机安装

### 方式一：本地一键打包 `UnkernelDebian.ipa`（支持 AltStore / SideStore / Sideloadly / TrollStore / 爱思自签）

```bash
# 1. 安装依赖工具
brew install wabt xcodegen

# 2. 一键拉取根文件系统、编译静态库并生成 build/UnkernelDebian.ipa（默认免签名包，适合自签工具安装）
./scripts/build_ipa.sh

# 若使用自己的 Apple Developer Team ID 自动签名打包：
DEVELOPMENT_TEAM="YOUR_TEAM_ID" BUNDLE_ID="com.yourname.unkernel" ./scripts/build_ipa.sh
```

### 方式二：Fork 仓库使用 GitHub Actions 云端自动编译 `.ipa`（无需本地 Mac）

1. 点击右上角 **Fork** 本仓库到您自己的 GitHub 账号下。
2. 进入仓库顶部的 **Actions** 页面，选择 **Build iOS IPA & Simulator CI** 工作流并点击 **Run workflow**（或向 `main` 分支推送任意提交）。
3. 构建完成后，在任务底部的 **Artifacts** 区域直接下载 **`UnkernelDebian-iOS-IPA`**（内含 `UnkernelDebian.ipa`），即可用自签工具安装至手机。

### 方式三：iOS 模拟器运行或数据线直装真机

```bash
# 生成静态库与 Xcode 工程
./scripts/build_libunkernel.sh
xcodegen generate

# 在 iOS 模拟器中编译并启动
xcodebuild -project UnkernelDebian.xcodeproj -scheme UnkernelDebian -sdk iphonesimulator -derivedDataPath ./build CODE_SIGNING_ALLOWED=NO build
xcrun simctl install booted ./build/Build/Products/Debug-iphonesimulator/UnkernelDebian.app
xcrun simctl launch booted dev.unkernel.debian.ios
```

---

## 🔗 友情链接与社区致谢

- **[LINUX DO - 新的理想型社区](https://linux.do/)**
- **[unkernel.dev](https://unkernel.dev/)**

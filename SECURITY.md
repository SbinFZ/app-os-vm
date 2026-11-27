# Security Policy

## Sandbox & Execution Model

**app-os-vm (`UnkernelDebian`)** is designed to run safely inside an unmodified iOS Application Sandbox:

1. **Zero Dynamic JIT (`jit=0`)**: Dynamic runtime code generation is explicitly disabled (`w2c_unkernel_kw_host_jit_caps() -> 0`). All guest instructions execute either as ahead-of-time compiled C functions (`wasm2c` with `WASM_RT_MEMCHECK_BOUNDS_CHECK=1`) or inside the `kwemu` AArch64 interpreter.
2. **Bounds-Checked Guest Memory**: Guest RAM (512 MiB default) is allocated via standard heap buffers with explicit bounds checks enabled (`WASM_RT_USE_MMAP=0`, `WASM_RT_MEMCHECK_BOUNDS_CHECK=1`).
3. **Copy-on-Write Storage Isolation**: The root filesystem (`debian.erofs`) is strictly read-only. All writes to `/dev/wdb` (`/data`) are stored in an app-local sandbox overlay (`Documents/debian_cow.overlay`).

## Reporting a Vulnerability

If you discover a security vulnerability, memory safety bug in the host drivers (`kwblk`, `kwfb`, `kwinput`, `kwvsock`), or coroutine stack corruption issue, please open a GitHub Security Advisory or report it via GitHub Issues with reproduction steps.

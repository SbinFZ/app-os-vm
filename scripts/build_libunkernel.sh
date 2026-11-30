#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# build_libunkernel.sh
# Downloads missing OS rootfs assets (debian.erofs, unkernel.wasm, initrd) from
# upstream pithings/unkernel release v0.3.0-261129-61519ce, injects the custom
# /kw/layer guest desktop & utilities from guest/, and transpiles
# assets/unkernel.wasm into 8 C shards via WABT wasm2c, compiling static
# libraries for both iOS Simulator (lib/sim/libunkernel.a) and physical
# iOS devices (lib/device/libunkernel.a).
# ==============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WASM_FILE="${ROOT_DIR}/assets/unkernel.wasm"
RELEASE_TAG="v0.3.0-261129-61519ce"
RELEASE_BASE="https://github.com/pithings/unkernel/releases/download/${RELEASE_TAG}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/unkernel_w2c.XXXXXX")"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${ROOT_DIR}/assets"

if [[ ! -f "${WASM_FILE}" ]]; then
  echo "Downloading unkernel-up.wasm (${RELEASE_TAG}) -> assets/unkernel.wasm ..."
  curl -fL "${RELEASE_BASE}/unkernel-up.wasm" -o "${WASM_FILE}"
fi

if [[ ! -f "${ROOT_DIR}/assets/debian.erofs" ]]; then
  echo "Downloading debian.erofs (${RELEASE_TAG}) -> assets/debian.erofs ..."
  curl -fL "${RELEASE_BASE}/debian.erofs" -o "${ROOT_DIR}/assets/debian.erofs"
fi

if [[ "${1:-}" == "--rebuild-initrd" ]] || [[ ! -f "${ROOT_DIR}/assets/unkernel.initrd" ]]; then
  echo "Building customized assets/unkernel.initrd (upstream initrd + guest/layer overlay) ..."
  RAW_INITRD="${WORK_DIR}/base.initrd"
  python3 -I - "${WASM_FILE}" "${RAW_INITRD}" <<'PY'
import sys
wasm_path, out_path = sys.argv[1], sys.argv[2]
with open(wasm_path, "rb") as f:
    data = f.read()
pos = 8
def read_leb(p):
    res, shift = 0, 0
    while True:
        b = data[p]; p += 1
        res |= (b & 0x7f) << shift
        if not (b & 0x80): break
        shift += 7
    return res, p
while pos < len(data):
    sec_id = data[pos]; pos += 1
    sec_len, pos = read_leb(pos)
    sec_end = pos + sec_len
    if sec_id == 0:
        name_len, p2 = read_leb(pos)
        name = data[p2:p2+name_len].decode("utf-8", errors="replace")
        if name == "unkernel.initrd":
            with open(out_path, "wb") as out:
                out.write(data[p2+name_len:sec_end])
            break
    pos = sec_end
PY

  if command -v zig >/dev/null 2>&1 && [[ -f "${ROOT_DIR}/guest/src/uk_fb_desktop.c" ]]; then
    echo "Compiling guest arm64 binaries (uk-fb-desktop, sysbench-lite) via zig cc ..."
    mkdir -p "${ROOT_DIR}/guest/layer/usr/local/bin"
    zig cc -target aarch64-linux-musl -O2 -s -static \
      "${ROOT_DIR}/guest/src/uk_fb_desktop.c" \
      -o "${ROOT_DIR}/guest/layer/usr/local/bin/uk-fb-desktop"
    zig cc -target aarch64-linux-musl -O2 -s -static \
      "${ROOT_DIR}/guest/src/sysbench_lite.c" \
      -o "${ROOT_DIR}/guest/layer/usr/local/bin/sysbench-lite"
    chmod +x "${ROOT_DIR}/guest/layer/usr/local/bin/uk-fb-desktop" \
             "${ROOT_DIR}/guest/layer/usr/local/bin/sysbench-lite"
  fi

  INITRD_STAGE="${WORK_DIR}/initrd_root"
  mkdir -p "${INITRD_STAGE}"
  (cd "${INITRD_STAGE}" && cpio -idmu < "${RAW_INITRD}" 2>/dev/null)
  if [[ -d "${ROOT_DIR}/guest/layer" ]]; then
    mkdir -p "${INITRD_STAGE}/kw/layer"
    cp -R "${ROOT_DIR}/guest/layer/." "${INITRD_STAGE}/kw/layer/"
  fi
  (cd "${INITRD_STAGE}" && find . -print | cpio -o -H newc --quiet > "${ROOT_DIR}/assets/unkernel.initrd")
  ls -lh "${ROOT_DIR}/assets/unkernel.initrd"
fi

if ! command -v wasm2c >/dev/null 2>&1; then
  echo "Error: wasm2c not found. Install WABT via: brew install wabt" >&2
  exit 1
fi

echo "[1/4] Running wasm2c --num-outputs=8 on unkernel.wasm (${RELEASE_TAG}) ..."
wasm2c "${WASM_FILE}" -n unkernel --num-outputs=8 -o "${WORK_DIR}/unkernel.c"

cp "${WORK_DIR}/unkernel.h" "${WORK_DIR}/unkernel-impl.h" "${ROOT_DIR}/lib/"

COMMON_FLAGS=(
  -O1
  -std=gnu11
  -w
  -I"${ROOT_DIR}/lib"
  -I"${WORK_DIR}"
  -DWASM_RT_USE_MMAP=0
  -DWASM_RT_MEMCHECK_BOUNDS_CHECK=1
  -DWASM_RT_STACK_DEPTH_COUNT=1
  -DWASM_RT_MAX_CALL_STACK_DEPTH=100000000
  -DWASM_RT_SKIP_SIGNAL_RECOVERY=1
)

build_arch_lib() {
  local sdk="$1"
  local target="$2"
  local out_dir="$3"
  local obj_dir="${WORK_DIR}/obj_${sdk}"
  mkdir -p "${obj_dir}" "${out_dir}"

  local sdk_path
  sdk_path="$(xcrun --sdk "${sdk}" --show-sdk-path)"

  echo "Compiling runtime & 8 C shards for ${sdk} (${target}) ..."
  for src in "${ROOT_DIR}/lib/wasm-rt-impl.c" "${ROOT_DIR}/lib/wasm-rt-mem-impl.c"; do
    local base
    base="$(basename "${src}" .c)"
    xcrun --sdk "${sdk}" clang -target "${target}" -isysroot "${sdk_path}" \
      "${COMMON_FLAGS[@]}" -c "${src}" -o "${obj_dir}/${base}.o" &
  done

  for i in {0..7}; do
    xcrun --sdk "${sdk}" clang -target "${target}" -isysroot "${sdk_path}" \
      "${COMMON_FLAGS[@]}" -c "${WORK_DIR}/unkernel_${i}.c" -o "${obj_dir}/unkernel_${i}.o" &
  done
  wait

  libtool -static -o "${out_dir}/libunkernel.a" "${obj_dir}"/*.o
  ls -lh "${out_dir}/libunkernel.a"
}

echo "[2/4] Building iOS Simulator static library (lib/sim/libunkernel.a) ..."
build_arch_lib "iphonesimulator" "arm64-apple-ios16.0-simulator" "${ROOT_DIR}/lib/sim"

echo "[3/4] Building iOS Device static library (lib/device/libunkernel.a) ..."
build_arch_lib "iphoneos" "arm64-apple-ios16.0" "${ROOT_DIR}/lib/device"

echo "[4/4] Done! Static libraries are ready in lib/sim and lib/device."

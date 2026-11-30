#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# build_ipa.sh
# One-command builder that produces build/UnkernelDebian.ipa for iOS devices.
#
# Usage:
#   ./scripts/build_ipa.sh
#     -> Builds an ad-hoc pseudo-signed IPA ready for AltStore, SideStore,
#        Sideloadly, TrollStore, or third-party signing tools.
#
#   DEVELOPMENT_TEAM="YOUR_TEAM_ID" BUNDLE_ID="com.yourname.unkernel" ./scripts/build_ipa.sh
#     -> Builds an Apple Developer signed IPA using automatic provisioning.
# ==============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build"
CONFIGURATION="${CONFIGURATION:-Release}"
BUNDLE_ID="${BUNDLE_ID:-dev.unkernel.debian.ios}"
TEAM_ID="${DEVELOPMENT_TEAM:-}"

cd "${ROOT_DIR}"

if [[ ! -f "${ROOT_DIR}/lib/device/libunkernel.a" ]] || [[ ! -f "${ROOT_DIR}/assets/debian.erofs" ]] || [[ ! -f "${ROOT_DIR}/assets/unkernel.initrd" ]]; then
  echo "[1/4] Preparing static libraries and Debian 13 rootfs assets ..."
  "${ROOT_DIR}/scripts/build_libunkernel.sh"
else
  echo "[1/4] Found existing lib/device/libunkernel.a and rootfs assets."
fi

if command -v xcodegen >/dev/null 2>&1; then
  echo "[2/4] Regenerating UnkernelDebian.xcodeproj via xcodegen ..."
  xcodegen generate
else
  echo "[2/4] Using checked-in UnkernelDebian.xcodeproj (xcodegen not installed)."
fi

echo "[3/4] Compiling UnkernelDebian (${CONFIGURATION} for iphoneos arm64) ..."
if [[ -n "${TEAM_ID}" ]]; then
  echo "      Using Apple Developer Team ID: ${TEAM_ID} (Bundle ID: ${BUNDLE_ID})"
  xcodebuild -project UnkernelDebian.xcodeproj \
    -scheme UnkernelDebian \
    -configuration "${CONFIGURATION}" \
    -sdk iphoneos \
    -destination "generic/platform=iOS" \
    -derivedDataPath "${BUILD_DIR}" \
    DEVELOPMENT_TEAM="${TEAM_ID}" \
    PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" \
    -allowProvisioningUpdates \
    build
else
  echo "      Building unsigned app bundle (for AltStore / SideStore / Sideloadly / TrollStore) ..."
  xcodebuild -project UnkernelDebian.xcodeproj \
    -scheme UnkernelDebian \
    -configuration "${CONFIGURATION}" \
    -sdk iphoneos \
    -destination "generic/platform=iOS" \
    -derivedDataPath "${BUILD_DIR}" \
    PRODUCT_BUNDLE_IDENTIFIER="${BUNDLE_ID}" \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    AD_HOC_CODE_SIGNING_ALLOWED=YES \
    build
fi

APP_PATH="${BUILD_DIR}/Build/Products/${CONFIGURATION}-iphoneos/UnkernelDebian.app"
if [[ ! -d "${APP_PATH}" ]]; then
  echo "Error: Expected app bundle not found at ${APP_PATH}" >&2
  exit 1
fi

echo "[4/4] Packaging ${APP_PATH} -> ${BUILD_DIR}/UnkernelDebian.ipa ..."
rm -rf "${BUILD_DIR}/Payload" "${BUILD_DIR}/UnkernelDebian.ipa"
mkdir -p "${BUILD_DIR}/Payload"
cp -R "${APP_PATH}" "${BUILD_DIR}/Payload/UnkernelDebian.app"

if [[ -z "${TEAM_ID}" ]]; then
  echo "      Applying ad-hoc signature (Signature=adhoc) for TrollStore & sideloaders ..."
  /usr/bin/codesign --force --deep --sign - --timestamp=none "${BUILD_DIR}/Payload/UnkernelDebian.app"
fi

(cd "${BUILD_DIR}" && ditto -c -k --norsrc --keepParent Payload UnkernelDebian.ipa)
rm -rf "${BUILD_DIR}/Payload"

echo "=============================================================================="
echo "IPA successfully generated:"
ls -lh "${BUILD_DIR}/UnkernelDebian.ipa"
echo "Install with AltStore, SideStore, Sideloadly, TrollStore, or Xcode Devices."
echo "=============================================================================="

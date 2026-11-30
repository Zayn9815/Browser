#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
    echo "Usage: $0 <path/to/PrismDM.app>" >&2
    exit 1
fi

APP_BUNDLE="$1"
APP_PLIST="${APP_BUNDLE}/Info.plist"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
EXPECTED_MIN_OS="${IPHONEOS_DEPLOYMENT_TARGET:-26.0}"

fail() {
    echo "error: $1" >&2
    exit 1
}

[ -d "${APP_BUNDLE}" ] || fail "App bundle missing: ${APP_BUNDLE}"
[ -f "${APP_PLIST}" ] || fail "Info.plist missing: ${APP_PLIST}"

resolve_bundle_executable() {
    local bundle_path="$1"
    local fallback_name="$2"
    local plist_path="${bundle_path}/Info.plist"
    local exec_name=""
    if [ -f "${plist_path}" ] && [ -x "${PLIST_BUDDY}" ]; then
        exec_name="$("${PLIST_BUDDY}" -c "Print :CFBundleExecutable" "${plist_path}" 2>/dev/null || true)"
    fi
    if [ -z "${exec_name}" ]; then
        exec_name="${fallback_name}"
    fi
    echo "${bundle_path}/${exec_name}"
}

verify_macho_binary() {
    local bin_path="$1"
    local label="$2"
    [ -f "${bin_path}" ] || fail "Expected Mach-O binary missing: ${bin_path}"

    local archs
    archs="$(lipo -archs "${bin_path}")"
    [ "${archs}" = "arm64" ] || fail "${label}: expected arm64-only Mach-O binary, found '${archs}'"

    if command -v vtool >/dev/null 2>&1; then
        local build_info
        build_info="$(vtool -show-build "${bin_path}" 2>/dev/null || true)"
        echo "${build_info}" | grep -Eq 'platform[[:space:]]+IOS([[:space:]]|$)' \
            || fail "${label}: expected vtool platform IOS, got: ${build_info}"
    fi
}

APP_DEFAULT_NAME="$(basename "${APP_BUNDLE}" .app)"
APP_BINARY="$(resolve_bundle_executable "${APP_BUNDLE}" "${APP_DEFAULT_NAME}")"
[ -f "${APP_BINARY}" ] || fail "Main executable missing: ${APP_BINARY}"

# 0. Verify zero stale _CodeSignature directories or embedded.mobileprovision files remain anywhere
STALE_SIG="$(find "${APP_BUNDLE}" -type d -name "_CodeSignature" -print -quit)"
[ -z "${STALE_SIG}" ] || fail "Stale _CodeSignature directory remains: ${STALE_SIG}"

STALE_PROV="$(find "${APP_BUNDLE}" -type f -name "embedded.mobileprovision" -print -quit)"
[ -z "${STALE_PROV}" ] || fail "Stale embedded.mobileprovision remains: ${STALE_PROV}"

# 1. Verify arm64-only iOS Mach-O main executable
verify_macho_binary "${APP_BINARY}" "Main executable ($(basename "${APP_BINARY}"))"
echo "[verify] Verified main executable ($(basename "${APP_BINARY}")): arm64 / platform IOS"

# 2. Verify strict iPhone-only Info.plist keys
DEVICE_FAMILY="$("${PLIST_BUDDY}" -c "Print :UIDeviceFamily" "${APP_PLIST}" | tr -d ' \n')"
echo "[verify] UIDeviceFamily: ${DEVICE_FAMILY}"
echo "${DEVICE_FAMILY}" | grep -q "Array{1}" || fail "UIDeviceFamily must be [1] (iPhone-only), got ${DEVICE_FAMILY}"

REQUIRES_IOS="$("${PLIST_BUDDY}" -c "Print :LSRequiresIPhoneOS" "${APP_PLIST}")"
echo "[verify] LSRequiresIPhoneOS: ${REQUIRES_IOS}"
[ "${REQUIRES_IOS}" = "true" ] || fail "LSRequiresIPhoneOS must be true"

APP_MIN_OS="$("${PLIST_BUDDY}" -c "Print :MinimumOSVersion" "${APP_PLIST}")"
echo "[verify] App MinimumOSVersion: ${APP_MIN_OS}"
[ "${APP_MIN_OS}" = "${EXPECTED_MIN_OS}" ] || fail "Expected App MinimumOSVersion ${EXPECTED_MIN_OS}, found ${APP_MIN_OS}"

# 3. Verify compiled Assets.car containing AppIcon
ASSETS_CAR="${APP_BUNDLE}/Assets.car"
[ -s "${ASSETS_CAR}" ] || fail "Compiled Assets.car is missing or empty"
if command -v assetutil >/dev/null 2>&1; then
    assetutil --info "${ASSETS_CAR}" | grep -q '"Name" : "AppIcon"' || fail "AppIcon not found inside compiled Assets.car"
    echo "[verify] Verified AppIcon present inside Assets.car ($(wc -c < "${ASSETS_CAR}" | tr -d ' ') bytes)."
fi

for ALT_ICON in AppIcon-Duo AppIcon-Glacier AppIcon-ObsidianMint AppIcon-Sahara AppIcon-Classic AppIcon-Frost; do
    "${PLIST_BUDDY}" -c "Print :CFBundleIcons:CFBundleAlternateIcons:${ALT_ICON}" "${APP_PLIST}" >/dev/null 2>&1 \
        || fail "Alternate app icon missing from CFBundleAlternateIcons: ${ALT_ICON}"
done
echo "[verify] Verified all 6 alternate PrismDM app icons in CFBundleAlternateIcons."

# 4. Verify bundled SDMCore CA certificate bundle (cacert.pem)
CACERT_PATH="$(find "${APP_BUNDLE}" -name 'cacert.pem' -print -quit)"
[ -n "${CACERT_PATH}" ] && [ -s "${CACERT_PATH}" ] || fail "Bundled SDMCore cacert.pem is missing"
echo "[verify] Found cacert.pem: ${CACERT_PATH}"

# 5. Verify embedded FFmpegKit + libmpv + Python frameworks, MinimumOSVersion, arm64, and IOS platform
FRAMEWORKS_DIR="${APP_BUNDLE}/Frameworks"
[ -d "${FRAMEWORKS_DIR}" ] || fail "Embedded Frameworks directory missing"

for REQUIRED_FW in Libavformat.framework Libavcodec.framework Libavutil.framework libmpv.framework libssl.framework libcrypto.framework Python.framework; do
    FW_PATH="${FRAMEWORKS_DIR}/${REQUIRED_FW}"
    [ -d "${FW_PATH}" ] || fail "Required embedded framework missing: ${REQUIRED_FW}"
    FW_MIN_OS="$("${PLIST_BUDDY}" -c "Print :MinimumOSVersion" "${FW_PATH}/Info.plist")"
    [ "${FW_MIN_OS}" = "${EXPECTED_MIN_OS}" ] || fail "${REQUIRED_FW} MinimumOSVersion is ${FW_MIN_OS}, expected ${EXPECTED_MIN_OS}"
done

[ -d "${APP_BUNDLE}/python/lib" ] || fail "Bundled yt-dlp Python stdlib missing at ${APP_BUNDLE}/python/lib"
YTDLP_PKG_PATH="$(find "${APP_BUNDLE}" -path '*ytdlp-apple_YTDLP.bundle*yt_dlp/__init__.py' -print -quit)"
[ -n "${YTDLP_PKG_PATH}" ] && [ -s "${YTDLP_PKG_PATH}" ] || fail "Bundled ytdlp-apple_YTDLP.bundle yt_dlp package is missing"
echo "[verify] Verified Python.framework, python/lib stdlib, and yt_dlp bundle: ${YTDLP_PKG_PATH}"

READABILITY_PATH="$(find "${APP_BUNDLE}" -name 'Readability.js' -print -quit)"
[ -n "${READABILITY_PATH}" ] && [ -s "${READABILITY_PATH}" ] || fail "Bundled Mozilla Readability.js is missing"
echo "[verify] Found Readability.js: ${READABILITY_PATH}"

VERIFIED_FW_COUNT=0
for FW in "${FRAMEWORKS_DIR}"/*.framework; do
    [ -d "${FW}" ] || continue
    FW_NAME="$(basename "${FW}")"
    [ ! -d "${FW}/_CodeSignature" ] || fail "Stale _CodeSignature remains in ${FW}"
    if [ -f "${FW}/Info.plist" ]; then
        FW_MIN_OS="$("${PLIST_BUDDY}" -c "Print :MinimumOSVersion" "${FW}/Info.plist")"
        [ "${FW_MIN_OS}" = "${EXPECTED_MIN_OS}" ] || fail "${FW_NAME} MinimumOSVersion is ${FW_MIN_OS}, expected ${EXPECTED_MIN_OS}"
    fi
    FW_BIN="$(resolve_bundle_executable "${FW}" "${FW_NAME%.framework}")"
    if [ -f "${FW_BIN}" ]; then
        verify_macho_binary "${FW_BIN}" "${FW_NAME}"
    fi
    VERIFIED_FW_COUNT=$((VERIFIED_FW_COUNT + 1))
done

VERIFIED_DYLIB_COUNT=0
while IFS= read -r -d '' DYLIB_FILE; do
    verify_macho_binary "${DYLIB_FILE}" "${DYLIB_FILE#"${APP_BUNDLE}/"}"
    VERIFIED_DYLIB_COUNT=$((VERIFIED_DYLIB_COUNT + 1))
done < <(find "${APP_BUNDLE}" -type f -name "*.dylib" -print0)

VERIFIED_SO_COUNT=0
while IFS= read -r -d '' SO_FILE; do
    verify_macho_binary "${SO_FILE}" "${SO_FILE#"${APP_BUNDLE}/"}"
    VERIFIED_SO_COUNT=$((VERIFIED_SO_COUNT + 1))
done < <(find "${APP_BUNDLE}/python/lib" -type f -name "*.so" -print0)

echo "[verify] Verified ${VERIFIED_FW_COUNT} framework(s), ${VERIFIED_DYLIB_COUNT} dylib(s), ${VERIFIED_SO_COUNT} python .so module(s) (arm64, IOS, MinimumOSVersion=${EXPECTED_MIN_OS})."

# 6. Verify AdBlockShards manifest and shards
ADBLOCK_MANIFEST="${APP_BUNDLE}/AdBlockShards/manifest.json"
[ -s "${ADBLOCK_MANIFEST}" ] || fail "Bundled AdBlockShards/manifest.json missing or empty"
python3 - "${ADBLOCK_MANIFEST}" "${APP_BUNDLE}/AdBlockShards" <<'PY'
import json, os, sys
manifest_path, shard_dir = sys.argv[1], sys.argv[2]
with open(manifest_path, "r", encoding="utf-8") as f:
    manifest = json.load(f)
shards = manifest.get("shards", [])
assert len(shards) >= 2, f"Expected at least 2 adblock shards, found {len(shards)}"
total = 0
for s in shards:
    p = os.path.join(shard_dir, s["filename"])
    assert os.path.isfile(p) and os.path.getsize(p) > 0, f"Missing shard file {p}"
    with open(p, "r", encoding="utf-8") as sf:
        rules = json.load(sf)
    assert isinstance(rules, list) and 0 < len(rules) <= 150000, f"Invalid rule count {len(rules)} in {p}"
    for r in rules:
        if r.get("action", {}).get("type") == "block":
            trig = r.get("trigger", {})
            uf = trig.get("url-filter", "")
            if not trig.get("if-domain") and uf in (".*", "^.*"):
                raise AssertionError(f"Unscoped wildcard block rule found in {p}: {r}")
    total += len(rules)
print(f"[verify] Verified {len(shards)} AdBlock shards totaling {total} rules (zero unscoped wildcard blockers).")
PY

# 7. Verify non-trivial bundle size (> 15 MB with native FFmpeg/libmpv/libcurl)
BUNDLE_KB="$(du -sk "${APP_BUNDLE}" | awk '{print $1}')"
echo "[verify] Total PrismDM.app payload size: $((BUNDLE_KB / 1024)) MB (${BUNDLE_KB} KB)"
[ "${BUNDLE_KB}" -ge 15360 ] || fail "PrismDM.app payload unexpectedly small (${BUNDLE_KB} KB < 15360 KB)"

echo "[verify] ALL iPhone arm64 IPA payload integrity checks PASSED."

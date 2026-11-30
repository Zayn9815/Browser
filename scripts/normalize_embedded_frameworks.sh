#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
    echo "Usage: $0 <path/to/PrismDM.app>" >&2
    exit 1
fi

APP_BUNDLE="$1"
FRAMEWORKS_DIR="${APP_BUNDLE}/Frameworks"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
MIN_OS_VERSION="${IPHONEOS_DEPLOYMENT_TARGET:-26.0}"

if [ ! -d "${APP_BUNDLE}" ]; then
    echo "error: App bundle not found at ${APP_BUNDLE}" >&2
    exit 1
fi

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

strip_and_thin_binary() {
    local bin_path="$1"
    local label="$2"
    [ -f "${bin_path}" ] || return 0

    if command -v lipo >/dev/null 2>&1; then
        local archs
        archs="$(lipo -archs "${bin_path}" 2>/dev/null || true)"
        if [ -n "${archs}" ] && [ "${archs}" != "arm64" ] && echo "${archs}" | grep -qw "arm64"; then
            echo "[normalize] ${label}: thinning '${archs}' -> arm64"
            lipo -thin arm64 "${bin_path}" -output "${bin_path}.arm64"
            mv "${bin_path}.arm64" "${bin_path}"
        fi
    fi

    if command -v codesign >/dev/null 2>&1; then
        codesign --remove-signature "${bin_path}" 2>/dev/null || true
    fi
}

# 1. Recursively remove all _CodeSignature directories and embedded.mobileprovision files
find "${APP_BUNDLE}" -type d -name "_CodeSignature" -exec rm -rf {} +
find "${APP_BUNDLE}" -type f -name "embedded.mobileprovision" -delete

# 2. Strip signature from main app executable resolved via PlistBuddy CFBundleExecutable
APP_DEFAULT_NAME="$(basename "${APP_BUNDLE}" .app)"
APP_BINARY="$(resolve_bundle_executable "${APP_BUNDLE}" "${APP_DEFAULT_NAME}")"
strip_and_thin_binary "${APP_BINARY}" "$(basename "${APP_BINARY}")"

# 3. Normalize embedded frameworks (thin to arm64, remove signature, set MinimumOSVersion)
NORMALIZED_COUNT=0
if [ -d "${FRAMEWORKS_DIR}" ]; then
    for FW in "${FRAMEWORKS_DIR}"/*.framework; do
        [ -d "${FW}" ] || continue
        FW_NAME="$(basename "${FW}")"
        FW_DEFAULT_BIN="${FW_NAME%.framework}"
        FW_BIN="$(resolve_bundle_executable "${FW}" "${FW_DEFAULT_BIN}")"

        strip_and_thin_binary "${FW_BIN}" "${FW_NAME}"

        PLIST="${FW}/Info.plist"
        if [ -f "${PLIST}" ]; then
            if [ -x "${PLIST_BUDDY}" ]; then
                if "${PLIST_BUDDY}" -c "Print :MinimumOSVersion" "${PLIST}" >/dev/null 2>&1; then
                    OLD_VER="$("${PLIST_BUDDY}" -c "Print :MinimumOSVersion" "${PLIST}")"
                    if [ "${OLD_VER}" != "${MIN_OS_VERSION}" ]; then
                        echo "[normalize] ${FW_NAME}: MinimumOSVersion ${OLD_VER} -> ${MIN_OS_VERSION}"
                        "${PLIST_BUDDY}" -c "Set :MinimumOSVersion ${MIN_OS_VERSION}" "${PLIST}"
                    fi
                else
                    echo "[normalize] ${FW_NAME}: Adding MinimumOSVersion = ${MIN_OS_VERSION}"
                    "${PLIST_BUDDY}" -c "Add :MinimumOSVersion string ${MIN_OS_VERSION}" "${PLIST}"
                fi
            fi
            if command -v plutil >/dev/null 2>&1; then
                plutil -lint "${PLIST}" >/dev/null
            fi
            NORMALIZED_COUNT=$((NORMALIZED_COUNT + 1))
        fi
    done
else
    echo "[normalize] No embedded Frameworks directory found in ${APP_BUNDLE}."
fi

# 4. Strip signatures and thin all embedded .dylib files
DYLIB_COUNT=0
while IFS= read -r -d '' DYLIB_FILE; do
    strip_and_thin_binary "${DYLIB_FILE}" "$(basename "${DYLIB_FILE}")"
    DYLIB_COUNT=$((DYLIB_COUNT + 1))
done < <(find "${APP_BUNDLE}" -type f -name "*.dylib" -print0)

# 5. Strip signatures and thin all Python C-extension .so modules under python/lib
SO_COUNT=0
if [ -d "${APP_BUNDLE}/python/lib" ]; then
    while IFS= read -r -d '' SO_FILE; do
        strip_and_thin_binary "${SO_FILE}" "${SO_FILE#"${APP_BUNDLE}/"}"
        SO_COUNT=$((SO_COUNT + 1))
    done < <(find "${APP_BUNDLE}/python/lib" -type f -name "*.so" -print0)
fi

# Final sweep to ensure zero _CodeSignature dirs or embedded.mobileprovision files remain
find "${APP_BUNDLE}" -type d -name "_CodeSignature" -exec rm -rf {} +
find "${APP_BUNDLE}" -type f -name "embedded.mobileprovision" -delete

echo "[normalize] Normalized ${NORMALIZED_COUNT} framework(s), ${DYLIB_COUNT} dylib(s), ${SO_COUNT} python .so module(s) (MinimumOSVersion=${MIN_OS_VERSION})."

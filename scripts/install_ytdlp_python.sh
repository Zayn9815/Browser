#!/usr/bin/env bash
set -euo pipefail

case "${PLATFORM_NAME:-}" in
  iphoneos|iphonesimulator) ;;
  *) echo "[ytdlp-python] Skipping for PLATFORM_NAME=${PLATFORM_NAME:-unknown}"; exit 0 ;;
esac

export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-26.0}"

DERIVED_PACKAGES="${BUILD_DIR%/Build/*}/SourcePackages"
CI_PACKAGES="${SRCROOT}/.build/SourcePackages"

SCRIPT_PATH=""
for candidate in \
    "${CI_PACKAGES}/checkouts/ytdlp-apple/scripts/install-python.sh" \
    "${DERIVED_PACKAGES}/checkouts/ytdlp-apple/scripts/install-python.sh"; do
  if [ -f "${candidate}" ]; then
    SCRIPT_PATH="${candidate}"
    break
  fi
done

if [ -z "${SCRIPT_PATH}" ]; then
  echo "error: ytdlp-apple/scripts/install-python.sh not found in ${CI_PACKAGES} or ${DERIVED_PACKAGES}" >&2
  exit 1
fi

XCF_PATH=""
for candidate in \
    "${CI_PACKAGES}/artifacts/ytdlp-apple/Python/Python.xcframework" \
    "${CI_PACKAGES}/artifacts/ytdlp-apple/Python.xcframework" \
    "${DERIVED_PACKAGES}/artifacts/ytdlp-apple/Python/Python.xcframework" \
    "${DERIVED_PACKAGES}/artifacts/ytdlp-apple/Python.xcframework"; do
  if [ -f "${candidate}/build/utils.sh" ]; then
    XCF_PATH="${candidate}"
    break
  fi
done

if [ -z "${XCF_PATH}" ]; then
  echo "error: Python.xcframework not found in SourcePackages artifacts" >&2
  exit 1
fi

echo "[ytdlp-python] Using script: ${SCRIPT_PATH}"
echo "[ytdlp-python] Using xcframework: ${XCF_PATH}"
echo "[ytdlp-python] IPHONEOS_DEPLOYMENT_TARGET=${IPHONEOS_DEPLOYMENT_TARGET}"

export YTDLP_PYTHON_XCFRAMEWORK="${XCF_PATH}"
# On unsigned CI builds (CODE_SIGNING_ALLOWED=NO), EXPANDED_CODE_SIGN_IDENTITY is empty,
# while BeeWare's utils.sh unconditionally runs `codesign --sign "$EXPANDED_CODE_SIGN_IDENTITY"`.
# Use Apple's ad-hoc identity ("-") when unset, then strip signatures afterward for unsigned IPAs.
UNSIGNED_BUILD=0
if [ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] || [ "${CODE_SIGNING_ALLOWED:-NO}" = "NO" ]; then
  UNSIGNED_BUILD=1
fi

if [ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  export EXPANDED_CODE_SIGN_IDENTITY="-"
  export EXPANDED_CODE_SIGN_IDENTITY_NAME="${EXPANDED_CODE_SIGN_IDENTITY_NAME:-Ad-Hoc}"
else
  export EXPANDED_CODE_SIGN_IDENTITY_NAME="${EXPANDED_CODE_SIGN_IDENTITY_NAME:-${EXPANDED_CODE_SIGN_IDENTITY}}"
fi
export CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-${EXPANDED_CODE_SIGN_IDENTITY}}"
export CODE_SIGNING_ALLOWED="${CODE_SIGNING_ALLOWED:-NO}"
export CODE_SIGNING_REQUIRED="${CODE_SIGNING_REQUIRED:-NO}"

bash "${SCRIPT_PATH}"

if [ "${UNSIGNED_BUILD}" -eq 1 ] && [ -n "${TARGET_BUILD_DIR:-}" ] && [ -n "${WRAPPER_NAME:-}" ]; then
  APP_BUNDLE="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
  if [ -d "${APP_BUNDLE}" ]; then
    find "${APP_BUNDLE}" -type d -name "_CodeSignature" -exec rm -rf {} +
    find "${APP_BUNDLE}" -type f -name "embedded.mobileprovision" -delete
    if command -v codesign >/dev/null 2>&1 && [ -d "${APP_BUNDLE}/python/lib" ]; then
      while IFS= read -r -d '' SO_FILE; do
        codesign --remove-signature "${SO_FILE}" 2>/dev/null || true
      done < <(find "${APP_BUNDLE}/python/lib" -type f -name "*.so" -print0)
    fi
  fi
fi

#!/bin/bash
# Fetch the pinned Mesa Turnip driver (Android HAL driver-bundle format) and stage it
# as the mandatory Vulkan ICD for the Q92 Turnip-only test APK.
#
# SetupActivity installs this exact package and SDL3Main.cpp refuses to launch
# if it is missing. The NetherSX2-derived namespace shim routes the Android
# Vulkan loader to this HAL and fails closed instead of using Qualcomm stock.
#
# Pinned upstream K11MCH1 release asset for the R8 experiment.
# SHA-256 is taken from the official GitHub Release asset metadata.
# The archive is checked for ZIP integrity, Android HAL exports, ELF architecture,
# SONAME safety, metadata/library consistency and Turnip-identifying strings.
set -euo pipefail

TURNIP_VERSION="v26.0.0-rc08"
# LG Q92 / Adreno 620 test: use the Auto bundle, not the Gmem variant.
TURNIP_URL="https://github.com/K11MCH1/AdrenoToolsDrivers/releases/download/${TURNIP_VERSION}/Turnip_v26.0.0_R8.zip"
TURNIP_SHA256="e634db0f929e2205e95511c769071817d0390180ec72c8e690bc76375e813715"
DEST="${GX_DEFAULT_DRIVER:-${HOME}/GeneralsX/android-staging/default_driver}"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

echo "==> Downloading Turnip ${TURNIP_VERSION}"
curl -fL --retry 3 -o "${TMP}/turnip.zip" "${TURNIP_URL}"
echo "${TURNIP_SHA256}  ${TMP}/turnip.zip" | sha256sum -c -
unzip -tq "${TMP}/turnip.zip"
unzip -q "${TMP}/turnip.zip" -d "${TMP}/extracted"

META_FILE="$(find "${TMP}/extracted" -name meta.json -print -quit)"
if [[ -z "${META_FILE}" ]]; then
    echo "ERROR: meta.json not found in ${TURNIP_URL} (not a valid Turnip driver bundle)"
    exit 1
fi
DRIVER_SRC_DIR="$(dirname "${META_FILE}")"

LIBRARY_NAME="$(grep -o '"libraryName"[[:space:]]*:[[:space:]]*"[^"]*"' "${META_FILE}" | sed -E 's/.*"([^"]+)"$/\1/')"
if [[ -z "${LIBRARY_NAME}" || ! -f "${DRIVER_SRC_DIR}/${LIBRARY_NAME}" ]]; then
    echo "ERROR: meta.json has no usable libraryName, or the named file is missing"
    exit 1
fi

if command -v file >/dev/null 2>&1; then
    ARCH="$(file -b "${DRIVER_SRC_DIR}/${LIBRARY_NAME}")"
    if [[ "${ARCH}" != *"ARM aarch64"* && "${ARCH}" != *"AArch64"* ]]; then
        echo "ERROR: ${LIBRARY_NAME} is not an AArch64 shared object (got: ${ARCH})"
        exit 1
    fi
fi
READELF="$(command -v llvm-readelf || command -v readelf || true)"
if [[ -z "${READELF}" ]]; then
    echo "ERROR: llvm-readelf/readelf is required to validate the direct Android Turnip HAL"
    exit 1
fi
SYMBOLS="$("${READELF}" --dyn-syms -W "${DRIVER_SRC_DIR}/${LIBRARY_NAME}")"
if ! awk '$NF == "HMI" && $(NF-1) != "UND" { found=1 } END { exit !found }' <<<"${SYMBOLS}"; then
    echo "ERROR: ${LIBRARY_NAME} does not export Android HAL symbol HMI; it cannot be loaded by Android's Vulkan HAL loader"
    exit 1
fi
SONAME="$("${READELF}" -d "${DRIVER_SRC_DIR}/${LIBRARY_NAME}" | awk -F'[][]' '/SONAME/ { print $2; exit }')"
if [[ "${SONAME}" == "libvulkan.so" ]]; then
    echo "ERROR: Turnip ICD SONAME conflicts with Android's system Vulkan loader"
    exit 1
fi
echo "==> Turnip ICD SONAME: ${SONAME:-"(not set)"}"
echo "==> Turnip ICD dynamic dependencies:"
"${READELF}" -d "${DRIVER_SRC_DIR}/${LIBRARY_NAME}" | grep NEEDED || true
# Capture to a variable first, rather than piping `strings` straight into
# `grep -q`: grep exits right after the first match and closes its end of
# the pipe, and `strings` (still mid-write on a multi-MB .so) gets SIGPIPE
# for it, which `pipefail` above then reports as the pipeline failing even
# though the match was found -- same hazard already documented and worked
# around in build-local-sandboxed.sh's DXVK strings check.
driver_strings="$(strings "${DRIVER_SRC_DIR}/${LIBRARY_NAME}" 2>/dev/null)"
if ! grep -qiE "turnip|freedreno|mesa" <<< "${driver_strings}"; then
    echo "ERROR: ${LIBRARY_NAME} doesn't look like a Turnip/Mesa driver (no identifying strings found)"
    exit 1
fi

mkdir -p "$(dirname "${DEST}")"
rm -rf "${DEST}"
mkdir -p "${DEST}"
cp -R "${DRIVER_SRC_DIR}/." "${DEST}/"
printf '%s\n' "${TURNIP_VERSION}" > "${DEST}/turnip-version.txt"
echo "==> Staged Turnip ${TURNIP_VERSION} (${LIBRARY_NAME}) at ${DEST}"

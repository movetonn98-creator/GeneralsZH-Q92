#!/usr/bin/env bash
# Stage the exact DXVK Native 1.9.2b + d3d8to9 runtime pair used by the
# maintained Android reference port. The donor APK is pinned by SHA-256;
# only the two DXVK libraries are extracted. The engine, SDL3, libc++ and
# Turnip HAL remain the versions built by this R8-derived ENCHANCE tree.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
BUILD_DIR="${1:-${PROJECT_ROOT}/build/android-vulkan}"

DONOR_URL="https://github.com/l3ad3r1/GeneralsZH-Android/releases/download/v0.12/GeneralsZH-v0.12.apk"
DONOR_SHA256="ce4f7d21bfce0c178da96f0423783eb9bbe0ffc030dc55380b204409ff0f6f21"
CACHE_ROOT="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/generalszh-dxvk-native-1.9.2b"
DONOR_APK="${CACHE_ROOT}/GeneralsZH-v0.12.apk"

mkdir -p "${CACHE_ROOT}" "${BUILD_DIR}"

if [[ ! -s "${DONOR_APK}" ]]; then
    echo "==> Downloading pinned DXVK Native 1.9.2b donor APK (v0.12)"
    curl -fL --retry 3 --retry-all-errors --connect-timeout 30 \
        -o "${DONOR_APK}.part" "${DONOR_URL}"
    mv "${DONOR_APK}.part" "${DONOR_APK}"
fi

if command -v sha256sum >/dev/null 2>&1; then
    ACTUAL_SHA256="$(sha256sum "${DONOR_APK}" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
    ACTUAL_SHA256="$(shasum -a 256 "${DONOR_APK}" | awk '{print $1}')"
else
    echo "ERROR: sha256sum or shasum is required to verify the donor APK."
    exit 1
fi

if [[ "${ACTUAL_SHA256}" != "${DONOR_SHA256}" ]]; then
    echo "ERROR: donor APK SHA-256 mismatch."
    echo "       expected: ${DONOR_SHA256}"
    echo "       actual:   ${ACTUAL_SHA256}"
    exit 1
fi
echo "==> Donor APK SHA-256 verified: ${ACTUAL_SHA256}"

for lib in libdxvk_d3d8.so libdxvk_d3d9.so; do
    unzip -p "${DONOR_APK}" "lib/arm64-v8a/${lib}" > "${BUILD_DIR}/${lib}"
    if [[ ! -s "${BUILD_DIR}/${lib}" ]]; then
        echo "ERROR: donor APK did not contain a non-empty arm64-v8a/${lib}."
        exit 1
    fi
done

SDL3_LIB="${BUILD_DIR}/_deps/sdl3-build/libSDL3.so"
if [[ ! -s "${SDL3_LIB}" ]]; then
    echo "ERROR: the R8-derived SDL3 runtime is missing at ${SDL3_LIB}."
    echo "       DXVK Native's SDL3 WSI must resolve against the packaged SDL3 library."
    exit 1
fi

READELF=""
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    READELF="$(find "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt" -path '*/bin/llvm-readelf' -type f -print -quit 2>/dev/null || true)"
fi
if [[ -z "${READELF}" ]]; then
    READELF="$(command -v llvm-readelf || command -v readelf || true)"
fi
if [[ -z "${READELF}" ]]; then
    echo "ERROR: llvm-readelf or readelf is required to validate the staged libraries."
    exit 1
fi

for lib in libdxvk_d3d8.so libdxvk_d3d9.so; do
    HEADER="$("${READELF}" -h "${BUILD_DIR}/${lib}")"
    if ! grep -q "AArch64" <<< "${HEADER}"; then
        echo "ERROR: donor library ${lib} is not AArch64."
        exit 1
    fi
done

DXVK_STRINGS="$(strings "${BUILD_DIR}/libdxvk_d3d9.so")"
grep -Fq "DXVK v1.9.2" <<< "${DXVK_STRINGS}" || {
    echo "ERROR: donor D3D9 library does not identify itself as DXVK Native 1.9.2b."
    exit 1
}
grep -Fq "SDL3 WSI" <<< "${DXVK_STRINGS}" || {
    echo "ERROR: donor D3D9 library does not contain the SDL3 WSI backend."
    exit 1
}

D3D8_SYMBOLS="$("${READELF}" --dyn-syms -W "${BUILD_DIR}/libdxvk_d3d8.so")"
grep -Fq "Direct3DCreate8" <<< "${D3D8_SYMBOLS}" || {
    echo "ERROR: D3D8 bridge does not export Direct3DCreate8."
    exit 1
}
D3D9_SYMBOLS="$("${READELF}" --dyn-syms -W "${BUILD_DIR}/libdxvk_d3d9.so")"
grep -Fq "Direct3DCreate9" <<< "${D3D9_SYMBOLS}" || {
    echo "ERROR: DXVK Native library does not export Direct3DCreate9."
    exit 1
}

D3D8_NEEDED="$("${READELF}" -d "${BUILD_DIR}/libdxvk_d3d8.so")"
grep -Fq "libdxvk_d3d9.so" <<< "${D3D8_NEEDED}" || {
    echo "ERROR: D3D8 bridge is not dynamically linked to libdxvk_d3d9.so."
    exit 1
}
D3D9_NEEDED="$("${READELF}" -d "${BUILD_DIR}/libdxvk_d3d9.so")"
grep -Fq "libSDL3.so" <<< "${D3D9_NEEDED}" || {
    echo "ERROR: DXVK Native library is not linked to the SDL3 runtime packaged by this build."
    exit 1
}

echo "==> Staged verified DXVK Native 1.9.2b runtime:"
sha256sum "${BUILD_DIR}/libdxvk_d3d8.so" "${BUILD_DIR}/libdxvk_d3d9.so" 2>/dev/null || true
echo "    D3D8 entry: Direct3DCreate8"
echo "    D3D9 entry: Direct3DCreate9"
echo "    Bridge dependency: libdxvk_d3d9.so"
echo "    WSI: SDL3"

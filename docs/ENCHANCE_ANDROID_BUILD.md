# ENCHANCE Android variant

This branch builds a separate ENCHANCE APK from the R8-derived Android port.

## App identity and storage

- Application ID: `com.generalsx.zerohour.enchance`
- Launcher label: `Generals ZH ENCHANCE`
- Version: `1.4.6-enchance-r1` (versionCode `10407`)
- The R8 APK remains separately installable as `com.generalsx.zerohour`.
- Android gives this package its own data directories. Game files for this APK belong in:

  `/storage/emulated/0/Android/data/com.generalsx.zerohour.enchance/files/`

  Existing R8 game files are not moved or deleted. Import/copy the game archives into the ENCHANCE app's folder separately.

## Graphics runtime

The native engine and Turnip Vulkan shim are built from this R8-derived tree. The runtime pair is staged from the maintained Android reference port's v0.12 APK:

- `libdxvk_d3d8.so`: Android-patched d3d8to9 bridge; exports `Direct3DCreate8`.
- `libdxvk_d3d9.so`: DXVK Native 1.9.2b; exports `Direct3DCreate9` and uses the SDL3 WSI.
- SDL3, libc++, game engine libraries and Turnip v26.0.0-rc08 remain from this branch's build; the donor APK is not installed or copied wholesale.

The donor asset is pinned to SHA-256:

`ce4f7d21bfce0c178da96f0423783eb9bbe0ffc030dc55380b204409ff0f6f21`

The staging script verifies the donor APK hash, AArch64 ELF headers, DXVK version marker, D3D8/D3D9 exports, bridge dependency and SDL3 WSI marker before packaging. Gradle also refuses to package a D3D9 library that does not identify itself as DXVK Native 1.9.2.

## What is retained

- R8 engine code and Android-side performance/input optimizations.
- Turnip v26.0.0-rc08 and the Q92 Vulkan namespace shim.
- Existing SDL3 integration and app-private Vulkan/driver setup.
- The 16x D3D9 anisotropic filtering default, which is supported by DXVK Native 1.9.2.

The DXVK 2.x-only `dxvk.enableMemoryDefrag` override is omitted because it is not part of the 1.9.2 configuration interface.

## Device validation

The reference runtime was used on other Adreno hardware, but this exact combination has not yet been validated on the LG Q92 / Adreno 620. The APK is a test candidate, not a claim that the black-menu issue is already fixed. A full menu, skirmish, mouse, suspend/resume and extended-session test on the Q92 is still required.

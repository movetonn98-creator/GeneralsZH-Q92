# Generals ZH Android — Vulkan / Turnip build

**Unofficial experimental fork** of [MYSOREZ/GeneralsZH-Android-Port](https://github.com/MYSOREZ/GeneralsZH-Android-Port), based on its Android port and launcher lineage. This fork focuses on a Vulkan-only rendering path using a bundled Mesa Turnip driver.

It is not an official release and is not affiliated with or endorsed by MYSOREZ, Electronic Arts, Qualcomm, Mesa, or the NetherSX2 project.

## Device and compatibility

| Item | Details |
|---|---|
| Tested device | LG Q92 5G (LM-Q920N) |
| Android | 12 |
| SoC | Qualcomm Snapdragon 765G |
| GPU | Qualcomm Adreno 620 |
| Renderer | Vulkan through DXVK and Mesa Turnip |
| Tested driver | Mesa Turnip **v25.2.0-rc.06** |
| Driver source | [K11MCH1/AdrenoToolsDrivers](https://github.com/K11MCH1/AdrenoToolsDrivers) |

**Compatibility is verified only on the device listed above.** The APK bundles a Turnip driver intended for compatible Qualcomm Adreno GPUs. Mali, PowerVR, Samsung Xclipse and other non-Adreno GPUs are not supported by this bundled driver. Other Adreno devices have not been tested, so compatibility and performance on them are not guaranteed.

The APK contains the driver; a separate manual driver installation is not intended to be necessary. The exact bundled version is recorded in `assets/default_driver/turnip-version.txt` and the driver metadata is in `assets/default_driver/meta.json`.

## What this fork changes

- Uses a Vulkan-only rendering path; the standard OpenGL ES renderer paths are not part of this build.
- Bundles Mesa Turnip v25.2.0-rc.06 for compatible Adreno hardware.
- Adapts the Android driver-loading and initialization path. The integration work used the implementation approach in [NetherSX2](https://github.com/Trixarian/NetherSX2) as a technical reference when addressing the original driver initialization problem.
- Includes targeted engine-side fixes and performance work. Changes to pathfinding are intended as implementation-level optimizations, not changes to the game's pathfinding rules.

This is an experimental device-focused build, not a universal Android port. Vulkan support in Android alone does not mean a device can run this APK correctly: the GPU, driver, Android version and required Vulkan features all matter.

## Build

The APK is produced by the repository's GitHub Actions workflow. See the [Actions page](../../actions) for available runs and build artifacts. Artifacts are temporary and may expire.

## Credits and lineage

- **MYSOREZ** — original [Generals ZH Android Port](https://github.com/MYSOREZ/GeneralsZH-Android-Port). The original Android project and its author are credited; this repository is an independent fork.
- **NetherSX2 contributors** — technical reference for the driver integration/initialization approach.
- **Mesa / Turnip contributors** — Vulkan driver.
- **KIMCHI / K11MCH1/AdrenoToolsDrivers** — source distribution used for the bundled Turnip build.
- **This fork** — Vulkan-only adaptation, driver integration, LG Q92 / Adreno 620 testing, diagnostics and additional fixes.

## Disclaimer

Use at your own risk. Back up your game data before testing. Performance, stability and compatibility may vary across devices and driver versions. No game assets are included; use legally obtained game files.


// SPDX-License-Identifier: BSD-2-Clause
// NetherSX2-Turnip linker-namespace parameter structure, adapted for GeneralsZH.
#pragma once
#include <string>
enum { Q92_DRIVER_CUSTOM = 1 << 0 };
struct HookImplParams {
    int featureFlags;
    std::string hookLibDir;
    std::string customDriverDir;
    std::string customDriverName;
    HookImplParams(int flags, const char *hookDir, const char *driverDir, const char *driverName)
        : featureFlags(flags), hookLibDir(hookDir ? hookDir : ""),
          customDriverDir(driverDir ? driverDir : ""),
          customDriverName(driverName ? driverName : "") {}
};

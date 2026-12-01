// SPDX-License-Identifier: BSD-2-Clause
#pragma once
#include <android/dlext.h>
#ifdef __cplusplus
extern "C" {
#endif
void init_hook_param(const void *param);
void *hook_android_dlopen_ext(const char *filename, int flags, const android_dlextinfo *extinfo);
void *hook_android_load_sphal_library(const char *filename, int flags);
#ifdef __cplusplus
}
#endif

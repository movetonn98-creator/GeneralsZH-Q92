// SPDX-License-Identifier: BSD-2-Clause
// Interpose the Android Vulkan loader's two HAL-loading entry points.
#include <stdint.h>
#include <string.h>
#include "hook_impl.h"
static volatile uint32_t g_turnip_redirect_count;
static int is_vulkan_hal_name(const char *filename) {
    if (!filename) return 0;
    const char *base = strrchr(filename, '/');
    base = base ? base + 1 : filename;
    size_t length = strlen(base);
    return length > 10 && strncmp(base, "vulkan.", 7) == 0 && strcmp(base + length - 3, ".so") == 0;
}
__attribute__((visibility("default")))
void *android_dlopen_ext(const char *filename, int flags, const android_dlextinfo *extinfo) {
    void *result = hook_android_dlopen_ext(filename, flags, extinfo);
    if (result && is_vulkan_hal_name(filename))
        __atomic_add_fetch(&g_turnip_redirect_count, 1, __ATOMIC_RELAXED);
    return result;
}
__attribute__((visibility("default")))
void *android_load_sphal_library(const char *filename, int flags) {
    void *result = hook_android_load_sphal_library(filename, flags);
    if (result && is_vulkan_hal_name(filename))
        __atomic_add_fetch(&g_turnip_redirect_count, 1, __ATOMIC_RELAXED);
    return result;
}
__attribute__((visibility("default")))
uint32_t q92_turnip_redirect_count(void) {
    return __atomic_load_n(&g_turnip_redirect_count, __ATOMIC_RELAXED);
}

/*
 * App-private Android Vulkan HAL adapter for a directly loaded Mesa Turnip ICD.
 * The Android system loader owns WSI, surface creation, swapchains and dispatch.
 */
#include <vulkan/vulkan.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

#if !defined(__ANDROID__) || !defined(__LP64__)
#error "The Turnip HAL adapter is only supported for Android 64-bit builds"
#endif

struct TurnipHwModule;
struct TurnipHwDevice;
struct TurnipHwModuleMethods {
    int (*open)(const TurnipHwModule *module, const char *id, TurnipHwDevice **device);
};
struct TurnipHwModule {
    uint32_t tag;
    uint16_t module_api_version;
    uint16_t hal_api_version;
    const char *id;
    const char *name;
    const char *author;
    TurnipHwModuleMethods *methods;
    void *dso;
    uint64_t reserved[25];
};
struct TurnipHwDevice {
    uint32_t tag;
    uint32_t version;
    TurnipHwModule *module;
    uint64_t reserved[12];
    int (*close)(TurnipHwDevice *device);
};
struct TurnipHwVulkanModule { TurnipHwModule common; };
struct TurnipHwVulkanDevice {
    TurnipHwDevice common;
    PFN_vkEnumerateInstanceExtensionProperties EnumerateInstanceExtensionProperties;
    PFN_vkCreateInstance CreateInstance;
    PFN_vkGetInstanceProcAddr GetInstanceProcAddr;
};

extern "C" __attribute__((visibility("default"))) TurnipHwVulkanModule HMI;
static PFN_vkGetInstanceProcAddr g_turnipGipa = nullptr;
static uint32_t g_openCount = 0;

static int CloseTurnipDevice(TurnipHwDevice *) { return 0; }
static TurnipHwVulkanDevice g_turnipDevice = {
    {0x48574454u, 0x00010000u, &HMI.common, {}, CloseTurnipDevice},
    nullptr, nullptr, nullptr
};

static int OpenTurnipDevice(const TurnipHwModule *module, const char *id, TurnipHwDevice **device)
{
    if (module != &HMI.common || id == nullptr || strcmp(id, "vk0") != 0 || device == nullptr)
        return -EINVAL;
    if (g_turnipGipa == nullptr || g_turnipDevice.EnumerateInstanceExtensionProperties == nullptr
        || g_turnipDevice.CreateInstance == nullptr)
        return -ENODEV;
    g_turnipDevice.common.module = const_cast<TurnipHwModule *>(module);
    *device = &g_turnipDevice.common;
    __atomic_add_fetch(&g_openCount, 1u, __ATOMIC_RELEASE);
    fprintf(stderr, "INFO: TURNIP-HAL: Android Vulkan loader opened the direct Mesa ICD adapter\n");
    return 0;
}

static TurnipHwModuleMethods g_turnipModuleMethods = {OpenTurnipDevice};

extern "C" __attribute__((visibility("default"))) TurnipHwVulkanModule HMI = {
    {
        0x48574D54u, 0x0001u, 0x0100u,
        "vulkan", "Mesa Turnip app-private Vulkan HAL adapter", "GeneralsZH",
        &g_turnipModuleMethods, nullptr, {}
    }
};

extern "C" __attribute__((visibility("default")))
int turnip_hal_set_gipa(PFN_vkGetInstanceProcAddr gipa)
{
    if (gipa == nullptr) return 0;
    auto enumerate = reinterpret_cast<PFN_vkEnumerateInstanceExtensionProperties>(
        gipa(VK_NULL_HANDLE, "vkEnumerateInstanceExtensionProperties"));
    auto create = reinterpret_cast<PFN_vkCreateInstance>(
        gipa(VK_NULL_HANDLE, "vkCreateInstance"));
    if (enumerate == nullptr || create == nullptr) return 0;
    g_turnipGipa = gipa;
    g_turnipDevice.EnumerateInstanceExtensionProperties = enumerate;
    g_turnipDevice.CreateInstance = create;
    g_turnipDevice.GetInstanceProcAddr = gipa;
    fprintf(stderr, "INFO: TURNIP-HAL: installed vk_icdGetInstanceProcAddr=%p\n",
        reinterpret_cast<void *>(gipa));
    return 1;
}

extern "C" __attribute__((visibility("default")))
uint32_t turnip_hal_get_open_count()
{
    return __atomic_load_n(&g_openCount, __ATOMIC_ACQUIRE);
}

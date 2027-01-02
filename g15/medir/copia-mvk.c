// The copies a Vulkan program makes through MoltenVK, as Novabench does: one vkCmdCopyBuffer per submission, wait for its fence. MB/s by wall time.
// clang -O1 -I<folder with vulkan/> -o out/copia-mvk g15/medir/copia-mvk.c ; out/copia-mvk <library that has MoltenVK> [part of the GPU's name] [address of _vkGetInstanceProcAddr in nm, when it is not exported] [any symbol it does export]
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <time.h>
#define VK_NO_PROTOTYPES 1
#include <vulkan/vulkan_core.h>
#define F(n) static PFN_##n n
F(vkGetInstanceProcAddr); F(vkCreateInstance); F(vkEnumeratePhysicalDevices); F(vkGetPhysicalDeviceProperties); F(vkGetPhysicalDeviceMemoryProperties); F(vkCreateDevice); F(vkGetDeviceQueue); F(vkCreateBuffer);
F(vkGetBufferMemoryRequirements); F(vkAllocateMemory); F(vkBindBufferMemory); F(vkMapMemory); F(vkCreateCommandPool); F(vkAllocateCommandBuffers); F(vkBeginCommandBuffer); F(vkCmdCopyBuffer); F(vkEndCommandBuffer);
F(vkQueueSubmit); F(vkCreateFence); F(vkWaitForFences); F(vkResetFences); F(vkFreeMemory); F(vkDestroyBuffer);
static VkInstance in; static VkDevice dv; static VkPhysicalDeviceMemoryProperties mp;
#define G(n) n = (PFN_##n)vkGetInstanceProcAddr(in, #n)
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static VkBuffer buf(size_t n, VkMemoryPropertyFlags want, VkMemoryPropertyFlags not, VkDeviceMemory *m, void **p) {
    VkBufferCreateInfo bi = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, 0, 0, n, VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_STORAGE_BUFFER_BIT }; VkBuffer b; if (vkCreateBuffer(dv, &bi, 0, &b)) exit(2);
    VkMemoryRequirements r; vkGetBufferMemoryRequirements(dv, b, &r); int t = -1;
    for (int i = 0; i < (int)mp.memoryTypeCount && t < 0; i++) if (r.memoryTypeBits >> i & 1 && (mp.memoryTypes[i].propertyFlags & want) == want && !(mp.memoryTypes[i].propertyFlags & not)) t = i;
    if (t < 0) return 0;
    VkMemoryAllocateInfo ai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, 0, r.size, (uint32_t)t }; if (vkAllocateMemory(dv, &ai, 0, m)) exit(3); vkBindBufferMemory(dv, b, *m, 0);
    if (p) { vkMapMemory(dv, *m, 0, VK_WHOLE_SIZE, 0, p); memset(*p, 0x5a, n); } printf("[type %d flags %x] ", t, mp.memoryTypes[t].propertyFlags); return b; }
int main(int c, char **v) {
    void *h = dlopen(v[1], RTLD_NOW | RTLD_LOCAL); if (!h) { puts(dlerror()); return 1; }
    vkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)dlsym(h, "vkGetInstanceProcAddr"); if (!vkGetInstanceProcAddr && c > 3) { Dl_info i; void *k = dlsym(h, v[4 < c ? 4 : 3]); if (k && dladdr(k, &i)) vkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)((char *)i.dli_fbase + strtoul(v[3], 0, 16)); }   // hidden in the library: its address from nm, and a symbol the library does export
    if (!vkGetInstanceProcAddr) { puts("no vkGetInstanceProcAddr"); return 1; } G(vkCreateInstance);
    VkApplicationInfo a = { VK_STRUCTURE_TYPE_APPLICATION_INFO, 0, "copia-mvk", 1, "", 1, VK_API_VERSION_1_1 }; VkInstanceCreateInfo ii = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, 0, 0, &a }; if (vkCreateInstance(&ii, 0, &in)) { puts("instance"); return 1; }
    G(vkEnumeratePhysicalDevices); G(vkGetPhysicalDeviceProperties); G(vkGetPhysicalDeviceMemoryProperties); G(vkCreateDevice); G(vkGetDeviceQueue); G(vkCreateBuffer); G(vkGetBufferMemoryRequirements); G(vkAllocateMemory); G(vkBindBufferMemory); G(vkMapMemory);
    G(vkCreateCommandPool); G(vkAllocateCommandBuffers); G(vkBeginCommandBuffer); G(vkCmdCopyBuffer); G(vkEndCommandBuffer); G(vkQueueSubmit); G(vkCreateFence); G(vkWaitForFences); G(vkResetFences); G(vkFreeMemory); G(vkDestroyBuffer);
    VkPhysicalDevice pd[8], use = 0; uint32_t n = 8; vkEnumeratePhysicalDevices(in, &n, pd); for (uint32_t i = 0; i < n; i++) { VkPhysicalDeviceProperties p; vkGetPhysicalDeviceProperties(pd[i], &p); if (strstr(p.deviceName, c > 2 ? v[2] : "Intel")) { use = pd[i]; puts(p.deviceName); } }
    if (!use) return 1;
    vkGetPhysicalDeviceMemoryProperties(use, &mp); for (uint32_t i = 0; i < mp.memoryTypeCount; i++) printf("memory type %u: flags %x heap %u\n", i, mp.memoryTypes[i].propertyFlags, mp.memoryTypes[i].heapIndex);
    float pr = 1; VkDeviceQueueCreateInfo qi = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, 0, 0, 0, 1, &pr }; VkDeviceCreateInfo di = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, 0, 0, 1, &qi }; if (vkCreateDevice(use, &di, 0, &dv)) { puts("device"); return 1; }
    VkQueue q; vkGetDeviceQueue(dv, 0, 0, &q); VkCommandPoolCreateInfo ci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, 0, VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, 0 }; VkCommandPool cp; vkCreateCommandPool(dv, &ci, 0, &cp);
    VkCommandBufferAllocateInfo cai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, 0, cp, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1 }; VkCommandBuffer cb; vkAllocateCommandBuffers(dv, &cai, &cb); VkFenceCreateInfo fi = { VK_STRUCTURE_TYPE_FENCE_CREATE_INFO }; VkFence fe; vkCreateFence(dv, &fi, 0, &fe);
    for (int mb = 1; mb <= 256; mb *= 4) for (int host = 0; host < 2; host++) { const size_t z = (size_t)mb << 20; VkDeviceMemory ma, mb2; void *p = 0; printf("%4d MB %-14s ", mb, host ? "host->device" : "on-device");
        VkBuffer s = host ? buf(z, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, 0, &ma, &p) : buf(z, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, 0, &ma, 0), d = buf(z, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, 0, &mb2, 0); const int N = mb >= 64 ? 12 : 60; double best = 1e9, t0 = now();
        for (int i = 0; i < N; i++) { const double t = now(); VkCommandBufferBeginInfo b = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, 0, VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT }; vkBeginCommandBuffer(cb, &b); VkBufferCopy r = { 0, 0, z }; vkCmdCopyBuffer(cb, s, d, 1, &r); vkEndCommandBuffer(cb);
            VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO, 0, 0, 0, 0, 1, &cb }; vkQueueSubmit(q, 1, &si, fe); vkWaitForFences(dv, 1, &fe, 1, ~0ull); vkResetFences(dv, 1, &fe); const double e = now() - t; if (e < best) best = e; }
        printf(" mean %6.0f  best %6.0f MB/s\n", N * (double)z / 1e6 / (now() - t0), z / 1e6 / best); vkDestroyBuffer(dv, s, 0); vkDestroyBuffer(dv, d, 0); vkFreeMemory(dv, ma, 0); vkFreeMemory(dv, mb2, 0); }
}

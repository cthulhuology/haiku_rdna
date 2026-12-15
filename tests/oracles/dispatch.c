#define _POSIX_C_SOURCE 200809L
#include <hsa/hsa.h>
#include <hsa/hsa_ext_amd.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <time.h>

#define CHECK(x) do { hsa_status_t e = (x); if (e != HSA_STATUS_SUCCESS) { const char *s = NULL; hsa_status_string(e, &s); fprintf(stderr, "%s: %s (%u)\n", #x, s ? s : "HSA error", e); exit(1); } } while (0)
static hsa_agent_t gpu, cpu;
static hsa_region_t kernarg;
static hsa_status_t agent_cb(hsa_agent_t a, void *unused) {
    (void)unused;
    hsa_device_type_t type;
    CHECK(hsa_agent_get_info(a, HSA_AGENT_INFO_DEVICE, &type));
    if (type == HSA_DEVICE_TYPE_CPU) cpu = a;
    if (type == HSA_DEVICE_TYPE_GPU && !gpu.handle) gpu = a;
    return HSA_STATUS_SUCCESS;
}
static hsa_status_t region_cb(hsa_region_t r, void *unused) {
    (void)unused;
    hsa_region_segment_t segment;
    CHECK(hsa_region_get_info(r, HSA_REGION_INFO_SEGMENT, &segment));
    if (segment == HSA_REGION_SEGMENT_GLOBAL) {
        uint32_t flags;
        CHECK(hsa_region_get_info(r, HSA_REGION_INFO_GLOBAL_FLAGS, &flags));
        if (flags & HSA_REGION_GLOBAL_FLAG_KERNARG) kernarg = r;
    }
    return HSA_STATUS_SUCCESS;
}
static double seconds(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}
int main(int argc, char **argv) {
    if (argc != 4) { fprintf(stderr, "usage: dispatch kernel.co count output.u32\n"); return 2; }
    char *end;
    unsigned long n = strtoul(argv[2], &end, 10);
    if (!*argv[2] || *end || n == 0 || n > (1u << 28) || n % 32) {
        fprintf(stderr, "count must be a multiple of 32, 32..268435456\n"); return 2;
    }
    CHECK(hsa_init());
    CHECK(hsa_iterate_agents(agent_cb, NULL));
    if (!gpu.handle || !cpu.handle) { fprintf(stderr, "CPU/GPU agent missing\n"); return 1; }
    char name[64] = {0};
    CHECK(hsa_agent_get_info(gpu, HSA_AGENT_INFO_NAME, name));
    printf("agent: %s; wave32; %lu items\n", name, n);
    if (strcmp(name, "gfx1151")) { fprintf(stderr, "this prototype requires gfx1151\n"); return 1; }
    CHECK(hsa_agent_iterate_regions(cpu, region_cb, NULL));
    if (!kernarg.handle) { fprintf(stderr, "kernarg region missing\n"); return 1; }
    uint32_t *out;
    void **args;
    CHECK(hsa_memory_allocate(kernarg, n * sizeof(*out), (void **)&out));
    CHECK(hsa_memory_allocate(kernarg, 8, (void **)&args));
    CHECK(hsa_amd_agents_allow_access(1, &gpu, NULL, out));
    CHECK(hsa_amd_agents_allow_access(1, &gpu, NULL, args));
    memset(out, 0xcd, n * sizeof(*out));
    *args = out;
    int fd = open(argv[1], O_RDONLY);
    if (fd < 0) { perror(argv[1]); return 1; }
    hsa_code_object_reader_t reader;
    CHECK(hsa_code_object_reader_create_from_file(fd, &reader));
    hsa_executable_t executable;
    CHECK(hsa_executable_create_alt(HSA_PROFILE_BASE, HSA_DEFAULT_FLOAT_ROUNDING_MODE_DEFAULT, NULL, &executable));
    CHECK(hsa_executable_load_agent_code_object(executable, gpu, reader, NULL, NULL));
    CHECK(hsa_executable_freeze(executable, NULL));
    hsa_executable_symbol_t symbol;
    CHECK(hsa_executable_get_symbol_by_name(executable, "experiment.kd", &gpu, &symbol));
    uint64_t object;
    CHECK(hsa_executable_symbol_get_info(symbol, HSA_EXECUTABLE_SYMBOL_INFO_KERNEL_OBJECT, &object));
    hsa_queue_t *queue;
    CHECK(hsa_queue_create(gpu, 64, HSA_QUEUE_TYPE_SINGLE, NULL, NULL, 0, 0, &queue));
    hsa_signal_t done;
    CHECK(hsa_signal_create(1, 0, NULL, &done));
    uint64_t index = hsa_queue_add_write_index_relaxed(queue, 1);
    hsa_kernel_dispatch_packet_t *p = (hsa_kernel_dispatch_packet_t *)queue->base_address + (index & (queue->size - 1));
    /* Keep the INVALID header until atomic publication; zero denotes vendor-specific. */
    memset((char *)p + 4, 0, sizeof(*p) - 4);
    p->setup = 1 << HSA_KERNEL_DISPATCH_PACKET_SETUP_DIMENSIONS;
    p->workgroup_size_x = 32; p->workgroup_size_y = p->workgroup_size_z = 1;
    p->grid_size_x = (uint32_t)n; p->grid_size_y = p->grid_size_z = 1;
    p->kernel_object = object; p->kernarg_address = args; p->completion_signal = done;
    uint16_t header = (HSA_PACKET_TYPE_KERNEL_DISPATCH << HSA_PACKET_HEADER_TYPE)
        | (HSA_FENCE_SCOPE_SYSTEM << HSA_PACKET_HEADER_SCACQUIRE_FENCE_SCOPE)
        | (HSA_FENCE_SCOPE_SYSTEM << HSA_PACKET_HEADER_SCRELEASE_FENCE_SCOPE);
    __atomic_store_n((uint32_t *)p, (uint32_t)header | ((uint32_t)p->setup << 16), __ATOMIC_RELEASE);
    hsa_signal_store_screlease(queue->doorbell_signal, (hsa_signal_value_t)index);
    double deadline = seconds() + 10;
    while (hsa_signal_load_scacquire(done) != 0) {
        if (seconds() > deadline) { fprintf(stderr, "dispatch timed out after 10s\n"); _Exit(1); }
        struct timespec pause = {0, 1000000}; nanosleep(&pause, NULL);
    }
    FILE *f = fopen(argv[3], "wb");
    if (!f) { perror(argv[3]); return 1; }
    if (fwrite(out, sizeof(*out), n, f) != n || fclose(f)) { fprintf(stderr, "output write failed\n"); return 1; }
    for (unsigned long i = 0; i < n && i < 8; ++i) printf("%u%s", out[i], i + 1 == n || i == 7 ? "\n" : " ");
    CHECK(hsa_signal_destroy(done)); CHECK(hsa_queue_destroy(queue));
    CHECK(hsa_executable_destroy(executable)); CHECK(hsa_code_object_reader_destroy(reader)); close(fd);
    CHECK(hsa_memory_free(args)); CHECK(hsa_memory_free(out)); CHECK(hsa_shut_down());
    return 0;
}

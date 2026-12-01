/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Host hardware topology probes, backend identity, OS thread bucket telemetry,
 * and non-Metal platform stubs.
 */

#include "kontinuum_internal.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <mach/mach.h>
#include <sys/sysctl.h>
#endif

int kont_backend_kind(void) {
#if defined(KONT_ENABLE_CUDA)
    return KONT_BACKEND_CUDA_VMM;
#elif defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return KONT_BACKEND_METAL;
#elif defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    return KONT_BACKEND_ACCELERATE;
#else
    return KONT_BACKEND_CPU_C11;
#endif
}

uint32_t kont_os_thread_bucket(void) {
    uintptr_t tid = (uintptr_t)pthread_self();
    uint64_t h = (uint64_t)tid * 11400714819323198485ULL;
    return (uint32_t)((h >> 58) & 63u);
}

#if defined(__APPLE__)
static int sysctl_read_u64(const char *name, uint64_t *out) {
    uint64_t v64 = 0;
    size_t sz = sizeof(v64);
    if (sysctlbyname(name, &v64, &sz, NULL, 0) == 0 && sz == sizeof(v64)) {
        *out = v64;
        return 1;
    }
    uint32_t v32 = 0;
    sz = sizeof(v32);
    if (sysctlbyname(name, &v32, &sz, NULL, 0) == 0 && sz == sizeof(v32)) {
        *out = (uint64_t)v32;
        return 1;
    }
    return 0;
}
#endif

uint32_t kont_hw_total_cores(void) {
#if defined(__APPLE__)
    uint64_t v = 0;
    if (sysctl_read_u64("hw.logicalcpu", &v) && v > 0) return (uint32_t)v;
    if (sysctl_read_u64("hw.ncpu", &v) && v > 0) return (uint32_t)v;
#endif
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    return (n > 0) ? (uint32_t)n : 1u;
}

uint32_t kont_hw_pcore_count(void) {
#if defined(__APPLE__)
    uint64_t v = 0;
    if (sysctl_read_u64("hw.perflevel0.physicalcpu", &v) && v > 0) return (uint32_t)v;
    if (sysctl_read_u64("hw.physicalcpu", &v) && v > 0) return (uint32_t)v;
#endif
    return kont_hw_total_cores();
}

uint32_t kont_hw_ecore_count(void) {
#if defined(__APPLE__)
    uint64_t v = 0;
    if (sysctl_read_u64("hw.perflevel1.physicalcpu", &v)) return (uint32_t)v;
#endif
    uint32_t total = kont_hw_total_cores();
    uint32_t pcores = kont_hw_pcore_count();
    return (total > pcores) ? (total - pcores) : 0u;
}

uint32_t kont_hw_ram_mb(void) {
#if defined(__APPLE__)
    uint64_t mem = 0;
    if (sysctl_read_u64("hw.memsize", &mem) && mem > 0) {
        return (uint32_t)(mem / (1024ULL * 1024ULL));
    }
#endif
#if defined(_SC_PHYS_PAGES) && defined(_SC_PAGESIZE)
    long pages = sysconf(_SC_PHYS_PAGES);
    long psz = sysconf(_SC_PAGESIZE);
    if (pages > 0 && psz > 0) {
        return (uint32_t)(((uint64_t)pages * (uint64_t)psz) / (1024ULL * 1024ULL));
    }
#endif
    return 4096u;
}

uint32_t kont_hw_cacheline_bytes(void) {
#if defined(__APPLE__)
    uint64_t v = 0;
    if (sysctl_read_u64("hw.cachelinesize", &v) && v >= 32 && v <= 512) return (uint32_t)v;
#endif
#if defined(_SC_LEVEL1_DCACHE_LINESIZE)
    long v = sysconf(_SC_LEVEL1_DCACHE_LINESIZE);
    if (v >= 32 && v <= 512) return (uint32_t)v;
#endif
    return 64u;
}

uint32_t kont_hw_l2_cache_kb(void) {
#if defined(__APPLE__)
    uint64_t v = 0;
    if (sysctl_read_u64("hw.perflevel0.l2cachesize", &v) && v > 0) return (uint32_t)(v / 1024ULL);
    if (sysctl_read_u64("hw.l2cachesize", &v) && v > 0) return (uint32_t)(v / 1024ULL);
#endif
#if defined(_SC_LEVEL2_CACHE_SIZE)
    long v = sysconf(_SC_LEVEL2_CACHE_SIZE);
    if (v > 0) return (uint32_t)((uint64_t)v / 1024ULL);
#endif
    return 1024u;
}

uint64_t kont_process_rss_kb(void) {
#if defined(__APPLE__)
    mach_task_basic_info_data_t info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        return (uint64_t)info.resident_size / 1024ULL;
    }
#elif defined(__linux__)
    FILE *f = fopen("/proc/self/statm", "r");
    if (f) {
        unsigned long size_pages = 0, rss_pages = 0;
        if (fscanf(f, "%lu %lu", &size_pages, &rss_pages) == 2) {
            fclose(f);
            long psz = sysconf(_SC_PAGESIZE);
            return ((uint64_t)rss_pages * (uint64_t)(psz > 0 ? psz : 4096)) / 1024ULL;
        }
        fclose(f);
    }
#endif
    return kont_process_peak_rss_kb();
}

uint64_t kont_process_peak_rss_kb(void) {
    struct rusage ru;
    if (getrusage(RUSAGE_SELF, &ru) == 0) {
#if defined(__APPLE__)
        return (uint64_t)ru.ru_maxrss / 1024ULL;
#else
        return (uint64_t)ru.ru_maxrss;
#endif
    }
    return 0ULL;
}

#if !defined(KONT_ENABLE_METAL) || !defined(__APPLE__)
int32_t kont_metal_available(void) { return 0; }
const char *kont_metal_device_name(void) { return "unavailable"; }
int32_t kont_metal_has_unified_memory(void) { return 0; }
uint32_t kont_metal_working_set_mb(void) { return 0; }
int32_t kont_metal_verify_0ulp_gemm_f32(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
int32_t kont_metal_verify_0ulp_gemm_f16(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
int32_t kont_metal_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
int32_t kont_metal_verify_0ulp_rmsnorm_f32(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
uint64_t kont_metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters) { (void)batch_size; (void)iters; return 0; }
kont_metal_ctx_t *kont_metal_ctx_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t ms) { (void)m; (void)a; (void)mb; (void)ms; return NULL; }
void kont_metal_ctx_destroy(kont_metal_ctx_t *mc) { (void)mc; }
int32_t kont_metal_ctx_zero_copy_arena(const kont_metal_ctx_t *mc) { (void)mc; return 0; }
int32_t kont_metal_batch_exec(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t det) { (void)mc; (void)bc; (void)det; return 0; }
int32_t kont_metal_batch_exec_ex(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t det, int32_t cl) { (void)mc; (void)bc; (void)det; (void)cl; return 0; }
kont_metal_ticket_t kont_metal_batch_submit_ticket(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t det, int32_t cl) {
    (void)mc; (void)bc; (void)det; (void)cl;
    return (kont_metal_ticket_t){ .slot_id = -1 };
}
kont_ticket_status_t kont_metal_ticket_status(kont_metal_ctx_t *mc, kont_metal_ticket_t ticket) {
    (void)mc; (void)ticket; return KONT_TICKET_UNKNOWN;
}
int32_t kont_metal_batch_await_ticket(kont_metal_ctx_t *mc, kont_metal_ticket_t ticket, kont_batch_ctx_t *bc) {
    (void)mc; (void)ticket; (void)bc; return 0;
}
int32_t kont_metal_ctx_inflight_slots(kont_metal_ctx_t *mc) { (void)mc; return 0; }
uint64_t kont_metal_ctx_gpu_prefill_us(kont_metal_ctx_t *mc) { (void)mc; return 0; }
uint64_t kont_metal_ctx_gpu_decode_us(kont_metal_ctx_t *mc) { (void)mc; return 0; }
uint64_t kont_metal_batch_logits_fnv64(const kont_metal_ctx_t *mc, uint32_t idx) { (void)mc; (void)idx; return 0; }
int32_t kont_metal_batch_logits_equal(const kont_metal_ctx_t *mc, uint32_t a, uint32_t b) { (void)mc; (void)a; (void)b; return 0; }
int32_t kont_metal_eval_is_healthy(void) { return 0; }
void kont_metal_eval_trip_fault(void) {}
void kont_metal_eval_reset_worker(void) {}
uint64_t kont_metal_eval_last_compile_us(void) { return 0; }
uint64_t kont_metal_eval_last_baseline_us(void) { return 0; }
uint64_t kont_metal_eval_last_candidate_us(void) { return 0; }
int32_t kont_metal_eval_rmsnorm_candidate_0ulp(const char *src, const char *fn, uint32_t dim, uint32_t bs) {
    (void)src; (void)fn; (void)dim; (void)bs; return -2;
}
int32_t kont_metal_eval_q4_gemm_candidate_0ulp(const char *src, const char *fn, uint32_t dim, uint32_t bs) {
    (void)src; (void)fn; (void)dim; (void)bs; return -2;
}
int32_t kont_metal_eval_flash_gqa_candidate_0ulp(const char *src, const char *fn, uint32_t nh, uint32_t bs) {
    (void)src; (void)fn; (void)nh; (void)bs; return -2;
}
int32_t kont_metal_verify_0ulp_flash_gqa_s32(uint32_t nh, uint32_t bs) { (void)nh; (void)bs; return 0; }
int32_t kont_metal_verify_0ulp_flash_gqa_d128_s32(uint32_t nh, uint32_t bs) { (void)nh; (void)bs; return 0; }
#endif

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Host hardware topology probes, default active backend identity,
 * OS thread hash bucket telemetry, and process resident memory queries.
 */

#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#define _DARWIN_C_SOURCE 1
#endif
#if defined(__linux__) && !defined(_DEFAULT_SOURCE)
#define _DEFAULT_SOURCE 1
#endif

#include "kont_internal.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <mach/mach.h>
#include <sys/sysctl.h>
#endif

int kont_backend_kind(void) {
    kont_backend_info_t info;
    if (kont_backend_probe("auto", &info) && info.available) {
        return (int)info.backend_id;
    }
    return (int)KONT_BACKEND_CPU;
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
    /* On Darwin/Apple Silicon, `TASK_VM_INFO.phys_footprint` reports the true physical
     * footprint (CPU + Metal wired GPU buffers + compressed pages, matching Activity Monitor). */
    task_vm_info_data_t vm;
    mach_msg_type_number_t vcount = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &vcount) == KERN_SUCCESS &&
        vm.phys_footprint > 0u) {
        return (uint64_t)vm.phys_footprint / 1024ULL;
    }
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

uint64_t kont_mincore_resident_bytes(const void *base, size_t size) {
    if (!base || size == 0u) return 0ULL;
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    uintptr_t p_lo = ((uintptr_t)base) & ~(psz - 1u);
    uintptr_t p_hi = (((uintptr_t)base + size) + psz - 1u) & ~(psz - 1u);
    if (p_hi <= p_lo) return 0ULL;
    size_t total_pages = (size_t)((p_hi - p_lo) / psz);
    uint64_t resident_pages = 0ULL;
    enum { CHUNK_PAGES = 4096 };
#if defined(__APPLE__)
    char vec[CHUNK_PAGES];
#else
    unsigned char vec[CHUNK_PAGES];
#endif
    for (size_t off_p = 0u; off_p < total_pages; off_p += (size_t)CHUNK_PAGES) {
        size_t n = total_pages - off_p;
        if (n > (size_t)CHUNK_PAGES) n = (size_t)CHUNK_PAGES;
        if (mincore((void *)(p_lo + off_p * psz), n * psz, vec) == 0) {
            for (size_t i = 0u; i < n; ++i) {
                if ((vec[i] & 1) != 0) resident_pages++;
            }
        }
    }
    return resident_pages * (uint64_t)psz;
}

uint64_t kont_madvise_dontneed_range(const void *base, size_t size) {
    if (!base || size == 0u) return 0ULL;
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    uintptr_t p_lo = (((uintptr_t)base) + psz - 1u) & ~(psz - 1u);
    uintptr_t p_hi = (((uintptr_t)base) + size) & ~(psz - 1u);
    if (p_hi <= p_lo) return 0ULL;
    size_t len = (size_t)(p_hi - p_lo);
    if (madvise((void *)p_lo, len, MADV_DONTNEED) == 0) {
        return (uint64_t)len;
    }
    return 0ULL;
}

#if !(defined(KONT_ENABLE_METAL) && defined(__APPLE__))
void kont_metal_eval_reset_worker(void) {}
int32_t kont_metal_eval_is_healthy(void) { return 0; }
uint64_t kont_metal_eval_last_compile_us(void) { return 0u; }
uint64_t kont_metal_eval_last_baseline_us(void) { return 0u; }
uint64_t kont_metal_eval_last_candidate_us(void) { return 0u; }
int32_t kont_metal_verify_msl_compiles(const char *s, const char *f) {
    (void)s; (void)f; return -2;
}
int32_t kont_metal_eval_rmsnorm_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_residual_rmsnorm_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_rmsnorm_fwht_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_fwht_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_head_rmsnorm_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_q4_gemm_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_flash_gqa_candidate_0ulp(const char *s, const char *f, uint32_t nh, uint32_t b) {
    (void)s; (void)f; (void)nh; (void)b; return -2;
}
int32_t kont_metal_eval_q2t_gemm_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_q2t_swiglu_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_ptq1_gemm_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_ptq1_swiglu_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_eval_ptq1_multi_candidate_0ulp(const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)s; (void)f; (void)d; (void)b; return -2;
}
int32_t kont_metal_promote_certified_pso(const char *op, const char *s, const char *f, uint32_t d, uint32_t b) {
    (void)op; (void)s; (void)f; (void)d; (void)b; return -2;
}
uint64_t kont_metal_pso_generation(void) { return 0u; }
void kont_metal_rollback_psos(void) {}
#endif

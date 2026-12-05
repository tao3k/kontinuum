/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 + macOS Apple Silicon Topology & Mach Thread QoS
 * Implementation (`csrc/core/silicon_concurrency.c`, Lever M3a).
 *
 * Zero Metal/Accelerate/OpenSSL link dependencies (strictly passes
 * `just verify-portable-c11`). On macOS (`__APPLE__`), probes real P-core and
 * E-core L2 cluster counts, 128 B cachelines, and 16 KiB VM pages via
 * `sysctlbyname` and sets Mach QoS classes via `pthread_set_qos_class_self_np`.
 */

#include "kont_silicon_concurrency.h"

#include <string.h>
#include <unistd.h>

#if KONT_PLATFORM_IS_APPLE_SILICON
#include <pthread.h>
#include <pthread/qos.h>
#include <sys/sysctl.h>

static int32_t read_sysctl_u64(const char *name, uint64_t *out) {
    uint64_t v = 0ULL;
    size_t sz = sizeof(v);
    if (sysctlbyname(name, &v, &sz, NULL, 0) == 0 && sz == sizeof(v)) {
        *out = v;
        return 1;
    }
    uint32_t v32 = 0u;
    size_t sz32 = sizeof(v32);
    if (sysctlbyname(name, &v32, &sz32, NULL, 0) == 0 && sz32 == sizeof(v32)) {
        *out = (uint64_t)v32;
        return 1;
    }
    return 0;
}
#endif

int32_t kont_silicon_probe_topology(kont_silicon_topo_t *out) {
    if (!out) return 0;
    memset(out, 0, sizeof(*out));

    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    uint32_t total = (ncpu > 0) ? (uint32_t)ncpu : 1u;
    long pgsz = sysconf(_SC_PAGESIZE);
    uint32_t page_b = (pgsz > 0) ? (uint32_t)pgsz : 4096u;

    out->total_cores = total;
    out->p_cores = total;
    out->e_cores = 0u;
    out->p_cpus_per_l2 = (total >= KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2)
                             ? KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2
                             : total;
    out->e_cpus_per_l2 = 0u;
    out->cacheline_bytes = KONT_PLATFORM_CACHELINE_BYTES;
    out->page_bytes = page_b;
    out->p_l2_bytes = KONT_PLATFORM_DEFAULT_P_L2_BYTES;
    out->e_l2_bytes = KONT_PLATFORM_DEFAULT_E_L2_BYTES;
    out->p_l1d_bytes = KONT_PLATFORM_DEFAULT_P_L1D_BYTES;
    out->e_l1d_bytes = KONT_PLATFORM_DEFAULT_E_L1D_BYTES;
    out->unified_mem_bytes = 0ULL;

#if KONT_PLATFORM_IS_APPLE_SILICON
    uint64_t v = 0ULL;
    if (read_sysctl_u64("hw.physicalcpu", &v) && v > 0ULL) {
        out->total_cores = (uint32_t)v;
    }
    if (read_sysctl_u64("hw.perflevel0.physicalcpu", &v) && v > 0ULL) {
        out->p_cores = (uint32_t)v;
    } else {
        out->p_cores = out->total_cores;
    }
    if (read_sysctl_u64("hw.perflevel1.physicalcpu", &v)) {
        out->e_cores = (uint32_t)v;
    }
    if (read_sysctl_u64("hw.perflevel0.cpusperl2", &v) && v > 0ULL) {
        out->p_cpus_per_l2 = (uint32_t)v;
    }
    if (read_sysctl_u64("hw.perflevel1.cpusperl2", &v) && v > 0ULL) {
        out->e_cpus_per_l2 = (uint32_t)v;
    }
    if (read_sysctl_u64("hw.perflevel0.l2cachesize", &v) && v > 0ULL) {
        out->p_l2_bytes = v;
    }
    if (read_sysctl_u64("hw.perflevel1.l2cachesize", &v)) {
        out->e_l2_bytes = v;
    }
    if (read_sysctl_u64("hw.perflevel0.l1dcachesize", &v) && v > 0ULL) {
        out->p_l1d_bytes = v;
    }
    if (read_sysctl_u64("hw.perflevel1.l1dcachesize", &v)) {
        out->e_l1d_bytes = v;
    }
    if (read_sysctl_u64("hw.cachelinesize", &v) && v > 0ULL) {
        out->cacheline_bytes = (uint32_t)v;
    }
    if (read_sysctl_u64("hw.pagesize", &v) && v > 0ULL) {
        out->page_bytes = (uint32_t)v;
    }
    if (read_sysctl_u64("hw.memsize", &v)) {
        out->unified_mem_bytes = v;
    }
#elif defined(_SC_PHYS_PAGES)
    long pp = sysconf(_SC_PHYS_PAGES);
    if (pp > 0) {
        out->unified_mem_bytes = (uint64_t)pp * (uint64_t)page_b;
    }
#endif
    return 1;
}

int32_t kont_silicon_probe_u64(uint64_t out12[12]) {
    if (!out12) return 0;
    kont_silicon_topo_t t;
    if (!kont_silicon_probe_topology(&t)) return 0;
    out12[0]  = (uint64_t)t.total_cores;
    out12[1]  = (uint64_t)t.p_cores;
    out12[2]  = (uint64_t)t.e_cores;
    out12[3]  = (uint64_t)t.p_cpus_per_l2;
    out12[4]  = (uint64_t)t.e_cpus_per_l2;
    out12[5]  = (uint64_t)t.cacheline_bytes;
    out12[6]  = (uint64_t)t.page_bytes;
    out12[7]  = t.p_l2_bytes;
    out12[8]  = t.e_l2_bytes;
    out12[9]  = t.p_l1d_bytes;
    out12[10] = t.e_l1d_bytes;
    out12[11] = t.unified_mem_bytes;
    return 1;
}

int32_t kont_silicon_apply_lane_qos(uint32_t lane_kind) {
#if KONT_PLATFORM_HAS_MACH_QOS
    qos_class_t qc = QOS_CLASS_DEFAULT;
    if (lane_kind == KONT_LANE_HOT_P_CORE) {
        qc = QOS_CLASS_USER_INTERACTIVE;
    } else if (lane_kind == KONT_LANE_BG_E_CORE) {
        qc = QOS_CLASS_BACKGROUND;
    } else {
        qc = QOS_CLASS_USER_INITIATED;
    }
    return (pthread_set_qos_class_self_np(qc, 0) == 0) ? 1 : 0;
#else
    (void)lane_kind;
    return 0;
#endif
}

uint32_t kont_silicon_current_qos_class(void) {
#if KONT_PLATFORM_HAS_MACH_QOS
    qos_class_t qc = QOS_CLASS_UNSPECIFIED;
    int rel = 0;
    if (pthread_get_qos_class_np(pthread_self(), &qc, &rel) == 0) {
        return (uint32_t)qc;
    }
    return 0u;
#else
    return 0u;
#endif
}

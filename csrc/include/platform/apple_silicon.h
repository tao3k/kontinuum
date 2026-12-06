/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon (macOS M-Series: M1 / M2 / M3 / M4) Platform Definitions
 * (`csrc/include/platform/apple_silicon.h`).
 *
 * Scope: All macOS ARM64 Apple M-series SoCs sharing 128-byte L1/L2 cachelines,
 * 16 KiB native Mach VM pages (required by `MTLBuffer(bytesNoCopy:)` &
 * `F_RDADVISE` / `MADV_DONTNEED`), coherent Unified Memory across CPU/GPU/AMX,
 * asymmetric Performance (`perflevel0`) + Efficiency (`perflevel1`) L2 clusters,
 * and Mach thread QoS scheduling (`pthread_set_qos_class_self_np`).
 *
 * Pure C11 + macOS libSystem (zero Metal / Accelerate / OpenSSL link deps).
 */

#ifndef KONT_PLATFORM_APPLE_SILICON_H
#define KONT_PLATFORM_APPLE_SILICON_H

#include <stdint.h>

#define KONT_PLATFORM_NAME                  "apple-silicon-macos"
#define KONT_PLATFORM_IS_APPLE_SILICON      1
#define KONT_PLATFORM_HAS_ASYMMETRIC_CORES  1
#define KONT_PLATFORM_HAS_MACH_QOS          1
#define KONT_PLATFORM_HAS_UNIFIED_MEMORY       1
#define KONT_PLATFORM_HAS_METAL_SIMDGROUP_AMX  1

/* Apple Silicon Metal 3 `simdgroup_matrix<float, 8, 8>` AMX tile contract (`REQ-EMMU-31`):
 * Strictly scoped to macOS Apple Silicon (`csrc/include/platform/apple_silicon.h`
 * & `profiles/platforms/macos-apple-silicon.ss`), keeping core VPT headers 100%
 * platform-neutral for CUDA / ROCm / Ascend / Vulkan / CPU backends. */
#define KONT_APPLE_AMX_TILE_M                  8u
#define KONT_APPLE_AMX_M_STRIPS_MAX            4u
#define KONT_APPLE_AMX_WAVE_GROUP_MAX          (KONT_APPLE_AMX_TILE_M * KONT_APPLE_AMX_M_STRIPS_MAX)
#define KONT_APPLE_AMX_TILE_N_PER_SG           8u
#define KONT_APPLE_AMX_TILE_K                  32u
#define KONT_APPLE_AMX_MAX_SG_PER_TG           4u

static inline int kont_apple_vpt_amx_tile_ok(uint32_t group_tokens,
                                             uint32_t hidden_dim,
                                             uint32_t ffn_dim,
                                             uint32_t simdgroups_per_tg) {
    if (group_tokens == 0u || group_tokens > KONT_APPLE_AMX_TILE_M) return 0;
    if (simdgroups_per_tg == 0u || simdgroups_per_tg > KONT_APPLE_AMX_MAX_SG_PER_TG) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_AMX_TILE_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_AMX_TILE_K - 1u)) != 0u) return 0;
    return 1;
}

/* Apple M-series hardware cacheline = 128 B (2x x86 64 B!). */
#define KONT_PLATFORM_CACHELINE_BYTES       128u
/* Apple M-series native Mach VM page = 16 KiB (`hw.pagesize = 16384`). */
#define KONT_PLATFORM_VM_PAGE_BYTES         16384u
/* Typical 4-core L2 cluster fallback when sysctl is unavailable. */
#define KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2 4u
#define KONT_PLATFORM_DEFAULT_P_L2_BYTES    16777216ULL /* 16 MiB (M2 Pro) */
#define KONT_PLATFORM_DEFAULT_E_L2_BYTES    4194304ULL  /* 4 MiB  (M2 Pro) */
#define KONT_PLATFORM_DEFAULT_P_L1D_BYTES   131072ULL   /* 128 KiB */
#define KONT_PLATFORM_DEFAULT_E_L1D_BYTES   65536ULL    /* 64 KiB */

/* Recommended reader telemetry stripe count (>= max M-series P+E core counts
 * for M1/M2/M3/M4 Pro/Max without power-of-2 modulo collision on <=16 cores). */
#define KONT_PLATFORM_STAT_STRIPES          16u
/* Adaptive bounded ARM64 `yield` spin count before parking on condvar (`M4`).
 * Short enough (~3-8 us) to waste negligible energy while eliminating ~20-50 us
 * Mach kernel wakeup traps across back-to-back single-host waves. */
#define KONT_PLATFORM_BARRIER_SPIN_ITERS    256u

/* Apple Silicon low-power spin-wait pause for bounded seqlock / SPSC / barrier
 * loops. On M1/M2/M3/M4, ARM64 `yield` executes as a 1-cycle NOP (~0.3 ns),
 * collapsing bounded spin windows to ~1 us and hammering coherency queues;
 * `isb` provides a ~10-15 ns pipeline pause (matching libdispatch & Rust std). */
static inline void kont_platform_cpu_pause(void) {
#if defined(__CPROVER__)
    /* Model-checker no-op (no inline assembly in CBMC). */
#else
    __asm__ __volatile__("isb" ::: "memory");
#endif
}

#endif /* KONT_PLATFORM_APPLE_SILICON_H */

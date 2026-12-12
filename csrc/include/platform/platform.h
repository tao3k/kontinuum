/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Platform Header Dispatch Entry (`csrc/include/platform/platform.h`).
 *
 * Selects the exact target-architecture contract header (`apple_silicon.h` on
 * macOS ARM64 M-series, `posix_generic.h` elsewhere) and defines portable
 * execution-lane IDs, cacheline alignment macros, and overflow-safe rounding.
 */

#ifndef KONT_PLATFORM_H
#define KONT_PLATFORM_H

#include <stddef.h>
#include <stdint.h>

#if defined(__APPLE__) && (defined(__aarch64__) || defined(__arm64__))
#include "apple_silicon.h"
#else
#include "posix_generic.h"
#endif

/* Cross-platform upper bound used when fixed struct ABI must avoid false
 * sharing on BOTH Apple Silicon (128 B) and x86/Linux (64 B). */
#define KONT_PLATFORM_MAX_CACHELINE_BYTES 128u

/* C11 `_Alignas` shorthand matching native destructive interference size. */
#define KONT_ALIGN_CACHELINE _Alignas(KONT_PLATFORM_CACHELINE_BYTES)

/* Logical execution-lane affinity classes shared across all platforms. */
#define KONT_LANE_HOT_P_CORE 0u /* Sync hot path: verify / CRC32C-64 / AMX */
#define KONT_LANE_BG_E_CORE  1u /* Async background: Ascent / TMS / prefetch */
#define KONT_LANE_ALL_ASYNC  2u /* Zero-barrier cold parallel batch work */

static inline const char *kont_platform_name(void) {
    return KONT_PLATFORM_NAME;
}

static inline uint64_t kont_platform_align_up(uint64_t n, uint64_t align_pow2) {
    if (align_pow2 == 0ULL || (align_pow2 & (align_pow2 - 1ULL)) != 0ULL) {
        return n;
    }
    uint64_t mask = align_pow2 - 1ULL;
    if (n > UINT64_MAX - mask) {
        return n;
    }
    return (n + mask) & ~mask;
}

static inline uint32_t kont_platform_l2_cluster_id(uint32_t worker_id, uint32_t cpus_per_l2) {
    return (cpus_per_l2 > 0u) ? (worker_id / cpus_per_l2) : 0u;
}

#endif /* KONT_PLATFORM_H */

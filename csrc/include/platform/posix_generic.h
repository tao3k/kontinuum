/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Generic POSIX Platform Definitions
 * (`csrc/include/platform/posix_generic.h`).
 *
 * Scope: Linux / BSD / x86_64 / non-Apple ARM64 hosts. Provides conservative
 * cacheline (64 B), VM page (4 KiB), and spin-pause fallbacks so higher-level
 * C11 concurrency modules remain 100% free of ad-hoc `#ifdef` scattering.
 */

#ifndef KONT_PLATFORM_POSIX_GENERIC_H
#define KONT_PLATFORM_POSIX_GENERIC_H

#include <stdatomic.h>
#include <stdint.h>

#define KONT_PLATFORM_NAME                  "posix-generic"
#define KONT_PLATFORM_IS_APPLE_SILICON      0
#define KONT_PLATFORM_HAS_ASYMMETRIC_CORES  0
#define KONT_PLATFORM_HAS_MACH_QOS          0
#define KONT_PLATFORM_HAS_UNIFIED_MEMORY       0
#define KONT_PLATFORM_HAS_METAL_SIMDGROUP_AMX  0

#define KONT_PLATFORM_CACHELINE_BYTES       64u
#define KONT_PLATFORM_VM_PAGE_BYTES         4096u
#define KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2 4u
#define KONT_PLATFORM_DEFAULT_P_L2_BYTES    4194304ULL
#define KONT_PLATFORM_DEFAULT_E_L2_BYTES    0ULL
#define KONT_PLATFORM_DEFAULT_P_L1D_BYTES   65536ULL
#define KONT_PLATFORM_DEFAULT_E_L1D_BYTES   0ULL
#define KONT_PLATFORM_STAT_STRIPES          16u
#define KONT_PLATFORM_BARRIER_SPIN_ITERS    128u

static inline void kont_platform_cpu_pause(void) {
#if defined(__CPROVER__)
    /* Model-checker no-op. */
#elif defined(__x86_64__) || defined(__i386__)
    __asm__ __volatile__("pause" ::: "memory");
#elif defined(__aarch64__) || defined(__arm__)
    __asm__ __volatile__("yield" ::: "memory");
#else
    atomic_signal_fence(memory_order_seq_cst);
#endif
}

#endif /* KONT_PLATFORM_POSIX_GENERIC_H */

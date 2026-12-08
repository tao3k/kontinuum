/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal OS Mach VM Available-RAM & Pressure Probe (`csrc/core/substrate_superwave_ops.c`).
 * ADR-0188 Wave-9 stripped all redundant superwave/merkle/attn3/qos C wrappers;
 * only the 3 kernel VM memory-headroom probes called by Metal VPT / pyramid ring
 * bridges remain.
 */

#include "kont_simd_emmu_superwave_unify.h"
#include "kont_abi.h"

#if defined(__APPLE__)
#include <mach/mach.h>
#include <mach/mach_host.h>
#elif defined(__linux__)
#include <stdio.h>
#include <unistd.h>
#endif

uint64_t kont_substrate_live_avail_ram_bytes(void) {
#if defined(__APPLE__)
    vm_size_t page_sz = 0u;
    if (host_page_size(mach_host_self(), &page_sz) != KERN_SUCCESS || page_sz == 0u) {
        return 0ULL;
    }
    vm_statistics64_data_t vm;
    mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64,
                          (host_info64_t)&vm, &cnt) != KERN_SUCCESS) {
        return 0ULL;
    }
    uint64_t avail_pages = (uint64_t)vm.free_count +
                           (uint64_t)vm.inactive_count +
                           (uint64_t)vm.purgeable_count;
    return avail_pages * (uint64_t)page_sz;
#elif defined(__linux__)
    FILE *fp = fopen("/proc/meminfo", "r");
    if (!fp) return 0ULL;
    char line[256];
    uint64_t avail_kb = 0ULL;
    while (fgets(line, sizeof(line), fp)) {
        if (sscanf(line, "MemAvailable: %llu kB", (unsigned long long *)&avail_kb) == 1) {
            break;
        }
    }
    fclose(fp);
    return avail_kb * 1024ULL;
#else
    return 0ULL;
#endif
}

uint32_t kont_substrate_live_os_pressure_level(uint32_t *out_avail_pct) {
    uint64_t total = (uint64_t)kont_hw_ram_mb() * 1048576ULL;
    uint64_t avail = kont_substrate_live_avail_ram_bytes();
    uint32_t pct   = 0u;
    if (total > 0ULL) {
        uint64_t p64 = (avail * 100ULL) / total;
        pct = (p64 > 100ULL) ? 100u : (uint32_t)p64;
    }
    if (out_avail_pct) *out_avail_pct = pct;
    if (pct >= 25u) return 0u;
    if (pct >= 15u) return 1u;
    return 2u;
}

int32_t kont_substrate_tdp_live_ram_admit(uint64_t model_bytes,
                                          uint64_t min_headroom_bytes) {
    uint32_t pct = 0u;
    uint32_t plvl = kont_substrate_live_os_pressure_level(&pct);
    uint64_t avail = kont_substrate_live_avail_ram_bytes();
    (void)pct;
    return (int32_t)kont_residency_live_avail_admit_ok(model_bytes, avail,
                                                       min_headroom_bytes, plvl);
}

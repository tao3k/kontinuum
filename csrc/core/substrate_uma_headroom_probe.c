/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Native OS UMA Headroom & Memory-Pressure Probe (`ADR-0116`,
 * `policy_bits == 0`):
 *
 * Uses Apple Silicon Mach VM (`host_statistics64(HOST_VM_INFO64)`) and
 * BSD `sysctlbyname("hw.memsize" / "kern.memorystatus_vm_pressure_level")`
 * directly from ISO C11 — ZERO shell subprocesses, ZERO `getenv()`, ZERO
 * Scheme callbacks, ZERO hardcoded host sizes.
 */

#include "kont_emmu_ctx_governed_wave_bridge.h"

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined(__APPLE__)
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <sys/sysctl.h>
#else
#include <unistd.h>
#endif

uint32_t kont_substrate_cgw_caps(void)
{
    uint32_t c = KONT_CGW_CAP_CTX_CEILING_GOV | KONT_CGW_CAP_LIVE_UMA_PROBE;
#if defined(__APPLE__)
    c |= KONT_CGW_CAP_ACTIVE_SHARED | KONT_CGW_CAP_SPINE_PURE | KONT_CGW_CAP_JOINT_MASS_KMIN;
#endif
    return c;
}

int32_t kont_substrate_czw_execute_ring_v13(void *handle,
                                            const float *x_logical,
                                            const uint32_t *tokens,
                                            const uint32_t *req_domains,
                                            const uint64_t *req_policy_seals,
                                            const uint32_t *logical_spine_bits,
                                            uint32_t logical_spine_words,
                                            const float *logical_surprisal,
                                            const uint32_t *cfg_u32_26,
                                            uint64_t base_epoch,
                                            float *y_final_out,
                                            double *out_f64_4,
                                            uint32_t *out_u32_11)
{
    if (!cfg_u32_26 || !out_u32_11) return -1;
    uint32_t cfg34[34];
    memcpy(cfg34, cfg_u32_26, 26u * sizeof(uint32_t));
    cfg34[26] = 0u; cfg34[27] = 0u; cfg34[28] = 0u; cfg34[29] = 0u;
    cfg34[30] = 32768u; cfg34[31] = 131072u; cfg34[32] = 10000u; cfg34[33] = 5000u;
    uint32_t out15[15];
    memset(out15, 0, sizeof(out15));
    int32_t rc = kont_substrate_czw_execute_ring_governed(
        handle, x_logical, tokens, req_domains, req_policy_seals,
        logical_spine_bits, logical_spine_words, logical_surprisal,
        cfg34, base_epoch, y_final_out, out_f64_4, out15);
    if (rc == 0) memcpy(out_u32_11, out15, 11u * sizeof(uint32_t));
    return rc;
}

int32_t kont_substrate_czw_execute_ring(void *handle,
                                        const float *x_logical,
                                        const uint32_t *tokens,
                                        const uint32_t *req_domains,
                                        const uint64_t *req_policy_seals,
                                        const uint32_t *logical_spine_bits,
                                        uint32_t logical_spine_words,
                                        const float *logical_surprisal,
                                        const uint32_t *cfg_u32_22,
                                        uint64_t base_epoch,
                                        float *y_final_out,
                                        double *out_f64_4,
                                        uint32_t *out_u32_9)
{
    if (!cfg_u32_22 || !out_u32_9) return -1;
    uint32_t cfg26[26];
    memcpy(cfg26, cfg_u32_22, 22u * sizeof(uint32_t));
    cfg26[22] = 0u; cfg26[23] = 0u; cfg26[24] = 0u; cfg26[25] = 1u;
    uint32_t out11[11];
    memset(out11, 0, sizeof(out11));
    int32_t rc = kont_substrate_czw_execute_ring_v13(
        handle, x_logical, tokens, req_domains, req_policy_seals,
        logical_spine_bits, logical_spine_words, logical_surprisal,
        cfg26, base_epoch, y_final_out, out_f64_4, out11);
    if (rc == 0) memcpy(out_u32_9, out11, 9u * sizeof(uint32_t));
    return rc;
}

int32_t kont_substrate_probe_uma_headroom(uint32_t *out_u32_3)
{
    if (!out_u32_3) return -1;

    uint64_t total_bytes = 0ULL;
    uint64_t avail_bytes = 0ULL;
    uint32_t pressure_lvl = 0u;

#if defined(__APPLE__)
    size_t sz_mem = sizeof(total_bytes);
    if (sysctlbyname("hw.memsize", &total_bytes, &sz_mem, NULL, 0) != 0) {
        total_bytes = 0ULL;
    }

    vm_size_t page_sz = 0;
    mach_port_t host = mach_host_self();
    if (host_page_size(host, &page_sz) == KERN_SUCCESS && page_sz > 0) {
        vm_statistics64_data_t vmstat;
        mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
        if (host_statistics64(host, HOST_VM_INFO64,
                              (host_info64_t)&vmstat, &count) == KERN_SUCCESS) {
            uint64_t free_pages = (uint64_t)vmstat.free_count
                                + (uint64_t)vmstat.inactive_count
                                + (uint64_t)vmstat.speculative_count;
            avail_bytes = free_pages * (uint64_t)page_sz;
        }
    }

    /* macOS kern.memorystatus_vm_pressure_level: 1=NORMAL, 2=WARN, 4=CRITICAL */
    int raw_lvl = 1;
    size_t sz_lvl = sizeof(raw_lvl);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &raw_lvl, &sz_lvl, NULL, 0) == 0) {
        if (raw_lvl >= 4)      pressure_lvl = 2u;
        else if (raw_lvl >= 2) pressure_lvl = 1u;
        else                   pressure_lvl = 0u;
    }
#else
    long ps = sysconf(_SC_PAGESIZE);
    long tp = sysconf(_SC_PHYS_PAGES);
    long ap = sysconf(_SC_AVPHYS_PAGES);
    if (ps > 0 && tp > 0) total_bytes = (uint64_t)ps * (uint64_t)tp;
    if (ps > 0 && ap > 0) avail_bytes = (uint64_t)ps * (uint64_t)ap;
#endif

    uint64_t total_mib = total_bytes >> 20u;
    uint64_t avail_mib = avail_bytes >> 20u;
    if (avail_mib > total_mib && total_mib > 0ULL) avail_mib = total_mib;
    if (total_mib > 0xFFFFFFFFULL) total_mib = 0xFFFFFFFFULL;
    if (avail_mib > 0xFFFFFFFFULL) avail_mib = 0xFFFFFFFFULL;

    out_u32_3[0] = (uint32_t)avail_mib;
    out_u32_3[1] = (uint32_t)total_mib;
    out_u32_3[2] = pressure_lvl;
    return 0;
}

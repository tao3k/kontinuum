/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 20 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_TRIM_MID_WAVE MUTANT_IGNORE_VM_PRESSURE_TRIM MUTANT_ALLOW_TIER1_UNDER_ACTIVE_REQS MUTANT_ALLOW_TIER1_UNDER_INFLIGHT_GPU MUTANT_ADMIT_BREACHED_TAIL_TELEMETRY MUTANT_UNBOUNDED_BACKOFF_BUDGET
 *
 * Bit-Precise C11 Verification Harness for Post-Harvest Cold-Expert `MADV_DONTNEED`
 * Page-Trim (`CHF-1`), Zero-Interference Live Daemon `Tier-1` Admission (`CHF-2`),
 * Continuous `Bucket-3` Cadence Health Telemetry (`CHF-3`), and Multi-Attempt UMA
 * Contention Backoff Cumulative Budget (`CHF-4`).
 */

#include <assert.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);

#define TAIL_REPLAY_CEIL    256u
#define LEASE_CAP_LIMIT_MS  60000u

static uint8_t cold_expert_trim_action(uint8_t is_moe, uint8_t active_wave,
                                       uint32_t harvest_done, uint32_t trim_cadence,
                                       uint32_t rss_mib, uint32_t soft_cap_mib,
                                       uint32_t vm_pressure) {
#ifdef MUTANT_TRIM_MID_WAVE
    (void)active_wave;
    if (!is_moe || trim_cadence == 0u || soft_cap_mib == 0u) return 0u;
#else
    if (!is_moe || active_wave || trim_cadence == 0u || soft_cap_mib == 0u) return 0u;
#endif
#ifdef MUTANT_IGNORE_VM_PRESSURE_TRIM
    (void)vm_pressure;
    if (rss_mib >= soft_cap_mib) return 2u;
#else
    if (vm_pressure >= 1u || rss_mib >= soft_cap_mib) return 2u;
#endif
    if (harvest_done >= trim_cadence) return 1u;
    return 0u;
}

static uint8_t daemon_tier1_verify_admission(uint8_t shutting_down, uint8_t tier1_enabled,
                                             uint32_t vm_pressure, uint32_t active_reqs,
                                             uint32_t max_bg_active, uint32_t inflight_gpu) {
    if (shutting_down) return 0u;
    if (!tier1_enabled || vm_pressure > 0u) return 1u;
#ifndef MUTANT_ALLOW_TIER1_UNDER_ACTIVE_REQS
    if (active_reqs > max_bg_active) return 1u;
#else
    (void)active_reqs;
    (void)max_bg_active;
#endif
#ifndef MUTANT_ALLOW_TIER1_UNDER_INFLIGHT_GPU
    if (inflight_gpu > 0u) return 1u;
#else
    (void)inflight_gpu;
#endif
    return 2u;
}

static uint8_t bucket3_cadence_telemetry_healthy(uint32_t cut_interval, uint32_t tail_limit,
                                                 uint32_t tokens_since_cut,
                                                 uint32_t max_tail_observed) {
    if (cut_interval == 0u || cut_interval >= tail_limit || tail_limit > TAIL_REPLAY_CEIL) {
        return 0u;
    }
#ifdef MUTANT_ADMIT_BREACHED_TAIL_TELEMETRY
    (void)tokens_since_cut;
    (void)max_tail_observed;
    return 1u;
#else
    return (tokens_since_cut <= cut_interval && max_tail_observed <= cut_interval) ? 1u : 0u;
#endif
}

static uint64_t contention_backoff_total_budget_ms(uint32_t max_attempts,
                                                   uint32_t base_ms, uint32_t cap_ms) {
    if (max_attempts <= 1u || max_attempts > 16u ||
        base_ms == 0u || cap_ms < base_ms || cap_ms > LEASE_CAP_LIMIT_MS) {
        return 0ULL;
    }
    uint64_t total = 0ULL;
    uint32_t retries = max_attempts - 1u;
    for (uint32_t i = 0u; i < retries; ++i) {
        uint32_t sh = i < 16u ? i : 16u;
        uint64_t raw = (uint64_t)base_ms * (1ULL << sh);
#ifdef MUTANT_UNBOUNDED_BACKOFF_BUDGET
        total += raw;
#else
        total += (raw < (uint64_t)cap_ms ? raw : (uint64_t)cap_ms);
#endif
    }
    return total;
}

int main(void) {
    /* 1. CHF-1: Never trim mid-wave or on non-MoE; VM pressure always triggers urgent trim */
    uint32_t hdone = (uint32_t)(nondet_u8() % 8u);
    uint32_t hcad  = 1u + (uint32_t)(nondet_u8() % 4u);
    uint32_t rss   = 512u + (uint32_t)(nondet_u16() % 6000u);
    uint32_t scap  = 1024u + (uint32_t)(nondet_u16() % 4096u);
    uint32_t vmp   = (uint32_t)(nondet_u8() % 3u);
    assert(cold_expert_trim_action(1u, 1u, hdone, hcad, rss, scap, vmp) == 0u);
    assert(cold_expert_trim_action(0u, 0u, hdone, hcad, rss, scap, vmp) == 0u);
    assert(cold_expert_trim_action(1u, 0u, 0u, 4u, 2000u, 4096u, 1u) == 2u);
    assert(cold_expert_trim_action(1u, 0u, 4u, 4u, 2000u, 4096u, 0u) == 1u);

    /* 2. CHF-2: Zero-interference Tier-1 admission under active reqs / inflight GPU / pressure */
    uint32_t act  = (uint32_t)(nondet_u8() % 6u);
    uint32_t inf  = (uint32_t)(nondet_u8() % 4u);
    assert(daemon_tier1_verify_admission(1u, 1u, 0u, 0u, 0u, 0u) == 0u);
    assert(daemon_tier1_verify_admission(0u, 1u, 0u, 1u, 0u, 0u) <= 1u);
    assert(daemon_tier1_verify_admission(0u, 1u, 0u, 0u, 0u, 1u) <= 1u);
    assert(daemon_tier1_verify_admission(0u, 1u, 1u, 0u, 0u, 0u) <= 1u);
    assert(daemon_tier1_verify_admission(0u, 1u, 0u, 0u, 0u, 0u) == 2u);
    if (act > 0u || inf > 0u) {
        assert(daemon_tier1_verify_admission(0u, 1u, 0u, act, 0u, inf) <= 1u);
    }

    /* 3. CHF-3: Healthy cadence telemetry implies strict tail < tail_limit */
    uint32_t ci = 1u + (uint32_t)(nondet_u8() % 15u);
    uint32_t tl = 16u;
    uint32_t ts = (uint32_t)(nondet_u8() % 20u);
    uint32_t mt = (uint32_t)(nondet_u8() % 20u);
    if (bucket3_cadence_telemetry_healthy(ci, tl, ts, mt)) {
        assert(ts < tl && mt < tl);
    }
    assert(bucket3_cadence_telemetry_healthy(8u, 16u, 9u, 9u) == 0u);
    assert(bucket3_cadence_telemetry_healthy(8u, 16u, 3u, 8u) == 1u);

    /* 4. CHF-4: Cumulative backoff budget satisfies linear lower & cap upper bounds */
    uint32_t max_a = 2u + (uint32_t)(nondet_u8() % 11u); /* 2..12 */
    uint32_t bms   = 100u + (uint32_t)(nondet_u8() % 200u);
    uint32_t cms   = bms + (uint32_t)(nondet_u16() % 3000u);
    uint64_t bud   = contention_backoff_total_budget_ms(max_a, bms, cms);
    assert(bud >= (uint64_t)(max_a - 1u) * (uint64_t)bms);
    assert(bud <= (uint64_t)(max_a - 1u) * (uint64_t)cms);
    assert(contention_backoff_total_budget_ms(8u, 250u, 2000u) == 9750ULL);

    return 0;
}

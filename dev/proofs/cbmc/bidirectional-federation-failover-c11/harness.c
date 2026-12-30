/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 20 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_SKIP_NON_WHITESPACE_PREFIX MUTANT_UNBOUNDED_PREFIX_CAP MUTANT_ALLOW_EQUAL_CUT_TAIL_INTERVAL MUTANT_SPIN_ON_STATIC_IMPOSSIBLE_UMA MUTANT_UNBOUNDED_BACKOFF_EXCEEDS_CAP MUTANT_ADMIT_UNSAFE_FEDERATION_BOOT
 *
 * Bit-Precise C11 Verification Harness for Bidirectional Template-Whitespace
 * Alignment (`BFL-1`), Periodic `Bucket-3` Split-Merkle Cut-Set Cadence (`BFL-2`),
 * Fail-Closed Bounded UMA Lease Takeover Backoff (`BFL-3`), and Live HTTP
 * Federation Boot Preflight (`BFL-4`).
 */

#include <assert.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);

#define MARGIN_BIAS          1000000u
#define TEMPLATE_WS_MAX_PFX  2u
#define BUCKET3_MAX_PAYLOAD  8388544u
#define LEASE_CAP_LIMIT_MS   60000u

static uint8_t template_prefix_align_action(uint32_t pfx_consumed, uint32_t max_pfx_cap,
                                            uint8_t top1_matches, uint8_t top1_is_ws,
                                            uint32_t cur_biased_margin, uint32_t eps_hw) {
#ifdef MUTANT_UNBOUNDED_PREFIX_CAP
    uint32_t eff_cap = max_pfx_cap;
#else
    uint32_t eff_cap = max_pfx_cap < TEMPLATE_WS_MAX_PFX ? max_pfx_cap : TEMPLATE_WS_MAX_PFX;
#endif
    if (pfx_consumed >= eff_cap) return 0u;
    if (top1_matches) return 0u;
#ifndef MUTANT_SKIP_NON_WHITESPACE_PREFIX
    if (!top1_is_ws) return 0u;
#else
    (void)top1_is_ws;
#endif
    if (cur_biased_margin > MARGIN_BIAS + 2u * eps_hw) return 1u;
    return 0u;
}

static uint8_t bucket3_cutset_cadence_action(uint32_t tok_since_cut, uint32_t cut_interval,
                                             uint32_t tail_limit, uint32_t dirty_bytes,
                                             uint32_t max_slab_payload) {
#ifdef MUTANT_ALLOW_EQUAL_CUT_TAIL_INTERVAL
    if (cut_interval == 0u || cut_interval > tail_limit || tail_limit > 256u || max_slab_payload == 0u) {
        return 2u;
    }
#else
    if (cut_interval == 0u || cut_interval >= tail_limit || tail_limit > 256u || max_slab_payload == 0u) {
        return 2u;
    }
#endif
    if (tok_since_cut >= cut_interval || dirty_bytes >= max_slab_payload) return 1u;
    return 0u;
}

static uint64_t bucket3_lease_retry_action(uint32_t attempt, uint32_t max_attempts,
                                           uint8_t transient_cont, uint8_t static_impossible,
                                           uint32_t base_ms, uint32_t cap_ms) {
#ifdef MUTANT_SPIN_ON_STATIC_IMPOSSIBLE_UMA
    (void)static_impossible;
    if (max_attempts == 0u || base_ms == 0u || cap_ms < base_ms || cap_ms > LEASE_CAP_LIMIT_MS ||
        attempt >= max_attempts) {
        return 0u;
    }
#else
    if (static_impossible || max_attempts == 0u || base_ms == 0u ||
        cap_ms < base_ms || cap_ms > LEASE_CAP_LIMIT_MS || attempt >= max_attempts) {
        return 0u;
    }
#endif
    if (!transient_cont) return 1u;
    uint32_t sh = attempt < 16u ? attempt : 16u;
    uint64_t raw_wait = (uint64_t)base_ms * (1ULL << sh);
#ifdef MUTANT_UNBOUNDED_BACKOFF_EXCEEDS_CAP
    uint64_t wait_ms = raw_wait;
#else
    uint64_t wait_ms = raw_wait < (uint64_t)cap_ms ? raw_wait : (uint64_t)cap_ms;
#endif
    return 2ULL + 2ULL * wait_ms;
}

static uint8_t live_federation_boot_admitted(uint8_t has_shm, uint32_t cut_interval,
                                             uint32_t tail_limit, uint32_t eps_hw,
                                             uint32_t lease_retries) {
    if (!has_shm) return 1u;
#ifdef MUTANT_ADMIT_UNSAFE_FEDERATION_BOOT
    if (cut_interval > 0u && tail_limit <= 16u && eps_hw > 0u && lease_retries > 0u) return 2u;
    return 0u;
#else
    if (cut_interval > 0u && cut_interval < tail_limit && tail_limit <= 16u &&
        eps_hw > 0u && eps_hw <= 500u && lease_retries > 0u && lease_retries <= 16u) {
        return 2u;
    }
    return 0u;
#endif
}

int main(void) {
    /* 1. BFL-1: Non-whitespace is NEVER skipped; prefix cap never exceeds 2 */
    uint32_t pfx = (uint32_t)(nondet_u8() % 5u);
    uint32_t cap = (uint32_t)(nondet_u8() % 6u);
    uint32_t eps = 1u + (uint32_t)(nondet_u8() % 30u);
    assert(template_prefix_align_action(pfx, cap, 0u, 0u, MARGIN_BIAS + 5000u, eps) == 0u);
    assert(template_prefix_align_action(2u, 5u, 0u, 1u, MARGIN_BIAS + 5000u, eps) == 0u);
    assert(template_prefix_align_action(0u, 2u, 0u, 1u, MARGIN_BIAS + 5000u, 15u) == 1u);
    assert(template_prefix_align_action(0u, 2u, 1u, 1u, MARGIN_BIAS + 5000u, 15u) == 0u);

    /* 2. BFL-2: Continue-decode guarantees strict tail < tail_limit; cut == tail rejected */
    uint32_t t_since = (uint32_t)(nondet_u8() % 20u);
    uint32_t c_int   = (uint32_t)(nondet_u8() % 18u);
    uint32_t t_lim   = 16u;
    uint8_t  cad     = bucket3_cutset_cadence_action(t_since, c_int, t_lim, 0u, BUCKET3_MAX_PAYLOAD);
    if (cad == 0u) {
        assert(t_since < t_lim);
        assert(c_int < t_lim);
    }
    assert(bucket3_cutset_cadence_action(4u, 16u, 16u, 0u, BUCKET3_MAX_PAYLOAD) == 2u);

    /* 3. BFL-3: Static impossible fails closed immediately; wait strictly <= cap_ms */
    uint32_t att    = (uint32_t)(nondet_u8() % 10u);
    uint32_t max_a  = 1u + (uint32_t)(nondet_u8() % 8u);
    uint32_t base_m = 100u + (uint32_t)(nondet_u8() % 200u);
    uint32_t cap_m  = base_m + (uint32_t)(nondet_u16() % 3000u);
    assert(bucket3_lease_retry_action(att, max_a, 1u, 1u, base_m, cap_m) == 0u);
    uint64_t ract = bucket3_lease_retry_action(att, max_a, 1u, 0u, base_m, cap_m);
    if (att >= max_a) {
        assert(ract == 0u);
    } else {
        assert(ract >= 2u);
        uint64_t wms = (ract - 2u) / 2u;
        assert(wms >= base_m && wms <= cap_m);
    }

    /* 4. BFL-4: Disabled boot always admits (1); unsafe cut interval rejected (0) */
    assert(live_federation_boot_admitted(0u, 16u, 16u, 999u, 99u) == 1u);
    assert(live_federation_boot_admitted(1u, 8u, 16u, 15u, 8u) == 2u);
    assert(live_federation_boot_admitted(1u, 16u, 16u, 15u, 8u) == 0u);
    assert(live_federation_boot_admitted(1u, 8u, 16u, 600u, 8u) == 0u);

    return 0;
}

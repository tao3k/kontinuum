/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 12 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_DEFER_PRESSURE_ASYNC MUTANT_SKIP_URGENT_FULL_STRIDE MUTANT_STRIDE_DROP_REMAINDER MUTANT_BLEED_DEFEATER_L0 MUTANT_OPT_OUT_SERVED_L0 MUTANT_ADMIT_FAST_BIT_UNDER_AUDIT
 *
 * Bit-Precise C11 Verification Harness for Async Single-Writer Cold-Expert Trim
 * Dispatch (`AFG-1`), Rotating Stride Partition Completeness (`AFG-2`),
 * Unified Delimited-Gateway Pre-GPU Short-Circuit Cascade (`AFG-3`), and
 * Canonical Single-Step 32-Bit FNV-64 DAG Digest Admission (`AFG-4`).
 */

#include <assert.h>
#include <stdint.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static uint8_t cold_expert_trim_dispatch_mode(uint32_t base_action, uint8_t has_async_actor,
                                              uint32_t vm_pressure, uint32_t rss_mib,
                                              uint32_t soft_cap_mib) {
    if (base_action == 0u || base_action > 2u) return 0u;
#ifdef MUTANT_DEFER_PRESSURE_ASYNC
    if (base_action == 2u) return 2u;
    if (has_async_actor) return 3u;
#else
    if (base_action == 2u || vm_pressure >= 1u ||
        (soft_cap_mib > 0u && rss_mib >= soft_cap_mib)) {
        return 2u;
    }
    if (has_async_actor) return 3u;
#endif
    return 1u;
}

static uint32_t cold_expert_stride_selected_count(uint32_t total_spans, uint32_t stride_k,
                                                  uint32_t epoch_idx, uint8_t is_urgent) {
    if (total_spans == 0u) return 0u;
#ifdef MUTANT_SKIP_URGENT_FULL_STRIDE
    if (stride_k <= 1u) return total_spans;
#else
    if (is_urgent || stride_k <= 1u) return total_spans;
#endif
    uint32_t k = stride_k < 8u ? stride_k : 8u;
    uint32_t phase = epoch_idx % k;
#ifdef MUTANT_STRIDE_DROP_REMAINDER
    (void)phase;
    return total_spans / k;
#else
    return (total_spans / k) + ((phase < (total_spans % k)) ? 1u : 0u);
#endif
}

static uint8_t delimited_gateway_pre_gpu_route(uint8_t opt_out, uint8_t has_tools,
                                               uint8_t is_waterfill, uint8_t has_defeaters,
                                               uint8_t det_req, uint8_t no_stop_ban,
                                               uint8_t l0_hit, uint8_t ecc_hit) {
    if (has_tools) return 4u;
    if (is_waterfill) return 3u;
#ifdef MUTANT_OPT_OUT_SERVED_L0
    if (has_defeaters || !det_req || !no_stop_ban) return 0u;
#elif defined(MUTANT_BLEED_DEFEATER_L0)
    if (opt_out || !det_req || !no_stop_ban) return 0u;
#else
    if (opt_out || has_defeaters || !det_req || !no_stop_ban) return 0u;
#endif
    if (l0_hit) return 1u;
    if (ecc_hit) return 2u;
    return 0u;
}

static uint64_t dag_fnv64_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

static uint8_t dag_desc_digest_match_admitted(uint64_t lowered_dig, uint64_t computed_dig,
                                              uint32_t flags, uint32_t known_mask,
                                              uint32_t req0_bit, uint32_t fast_only_mask,
                                              uint8_t req0) {
    if (lowered_dig == 0ULL || lowered_dig != computed_dig) return 0u;
    if ((flags & known_mask) != flags) return 0u;
    if (req0) {
        if ((flags & req0_bit) == 0u) return 0u;
#ifndef MUTANT_ADMIT_FAST_BIT_UNDER_AUDIT
        if ((flags & fast_only_mask) != 0u) return 0u;
#else
        (void)fast_only_mask;
#endif
    }
    return 1u;
}

int main(void) {
    /* 1. AFG-1: Calm async dispatch & strict urgent escalation */
    uint32_t rss  = 512u + (uint32_t)(nondet_u16() % 4096u);
    uint32_t scap = 2048u;
    assert(cold_expert_trim_dispatch_mode(0u, 1u, 0u, rss, scap) == 0u);
    assert(cold_expert_trim_dispatch_mode(2u, 1u, 0u, 1024u, scap) == 2u);
    assert(cold_expert_trim_dispatch_mode(1u, 1u, 1u, 1024u, scap) == 2u);
    assert(cold_expert_trim_dispatch_mode(1u, 1u, 0u, 2048u, scap) == 2u);
    assert(cold_expert_trim_dispatch_mode(1u, 1u, 0u, 1024u, scap) == 3u);
    assert(cold_expert_trim_dispatch_mode(1u, 0u, 0u, 1024u, scap) == 1u);

    /* 2. AFG-2: Exact stride partition completeness & urgent 100% coverage */
    uint32_t nspans = 1u + (uint32_t)(nondet_u8() % 64u);
    uint32_t k      = 2u + (uint32_t)(nondet_u8() % 7u); /* 2..8 */
    assert(cold_expert_stride_selected_count(nspans, k, 0u, 1u) == nspans);
    uint32_t sum = 0u;
    for (uint32_t p = 0u; p < k; ++p) {
        uint32_t c = cold_expert_stride_selected_count(nspans, k, p, 0u);
        assert(c <= nspans);
        sum += c;
    }
    assert(sum == nspans);

    /* 3. AFG-3: Delimited-gateway fail-closed L0 short-circuit cascade */
    uint8_t l0 = nondet_u8() & 1u;
    uint8_t ec = nondet_u8() & 1u;
    assert(delimited_gateway_pre_gpu_route(0u, 1u, 0u, 0u, 1u, 1u, l0, ec) == 4u);
    assert(delimited_gateway_pre_gpu_route(0u, 0u, 1u, 0u, 1u, 1u, l0, ec) == 3u);
    assert(delimited_gateway_pre_gpu_route(1u, 0u, 0u, 0u, 1u, 1u, 1u, 1u) == 0u);
    assert(delimited_gateway_pre_gpu_route(0u, 0u, 0u, 1u, 1u, 1u, 1u, 1u) == 0u);
    assert(delimited_gateway_pre_gpu_route(0u, 0u, 0u, 0u, 0u, 1u, 1u, 1u) == 0u);
    assert(delimited_gateway_pre_gpu_route(0u, 0u, 0u, 0u, 1u, 1u, 1u, ec) == 1u);
    assert(delimited_gateway_pre_gpu_route(0u, 0u, 0u, 0u, 1u, 1u, 0u, 1u) == 2u);

    /* 4. AFG-4: Canonical single-step FNV-64 DAG digest parity & Audit0ULP custody */
    uint32_t known = 0x8FFFFFFFu;
    uint32_t req0b = (1u << 10u);
    uint32_t fastm = (1u << 11u) | (1u << 16u);
    uint32_t goodf = 0x80000401u; /* SCHEME_OWNED | REQUIRE_0ULP | bit0 */
    uint64_t d0 = dag_fnv64_mix_u32(14695981039346656037ULL, goodf);
    if (d0 == 0ULL) d0 = 1ULL;
    assert(dag_desc_digest_match_admitted(d0, d0, goodf, known, req0b, fastm, 1u) == 1u);
    assert(dag_desc_digest_match_admitted(0ULL, 0ULL, goodf, known, req0b, fastm, 1u) == 0u);
    assert(dag_desc_digest_match_admitted(d0, d0 ^ 1ULL, goodf, known, req0b, fastm, 1u) == 0u);
    assert(dag_desc_digest_match_admitted(d0, d0, goodf | (1u << 11u), known, req0b, fastm, 1u) == 0u);

    return 0;
}

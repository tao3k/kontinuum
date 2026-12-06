/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 9 Red-Team Mutant Harness for REQ-EMMU-58..59
 * (`csrc/include/kont_emmu_superwave_hetero.h` + `csrc/include/platform/apple_silicon.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_superwave_hetero.h"
#include "platform/apple_silicon.h"

extern uint32_t nondet_uint(void);
extern uint64_t nondet_uint64(void);

int main(void) {
    /* 1. B <= 1024 Super-Wave capacity & half-core SRAM */
    uint32_t b = nondet_uint(), e = nondet_uint(), k = nondet_uint();
    uint32_t h = nondet_uint(), f = nondet_uint(), cap = nondet_uint();
    int sw_ok = kont_superwave_plan_ok(b, e, k, h, f, cap);
#ifdef MUTANT_1_ALLOW_PAIRS_OVERFLOW
    if (b == 1024u && e == 256u && k == 16u && h == 2048u && f == 512u && cap == 128u) sw_ok = 1;
#endif
    if (sw_ok) {
        assert(b >= 1u && b <= 1024u);
        assert(e >= 1u && e <= 512u);
        assert(k >= 1u && k <= 16u);
        assert(b * k <= 8192u);
        assert(e + (b * k) / cap <= 640u);
    }

    /* 2. Parameterized Weight-Stationary Router & Super-Wave OOPP-1 half-core SRAM */
    uint32_t rsram = kont_apple_router_ws_sram_bytes(128u, 32u, 40u);
    uint32_t osram = kont_apple_oopp_compact_sram_bytes_for(1024u);
#ifdef MUTANT_2_OVERFLOW_WS128_ROUTER_SRAM
    rsram = 18432u;
#endif
    assert(rsram == 12800u && rsram <= KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    assert(osram == 12288u && osram <= KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    assert(kont_apple_router_ws_ok(2048u, 128u, 32u, 32u, 40u, 8u) == 1);
    assert(kont_apple_router_ws_ok(2816u, 128u, 32u, 32u, 40u, 8u) == 1);

    /* 3. Parameterized Super-Wave OOPP-1 AST Spine Immunity */
    uint32_t prev = nondet_uint(), nxt = nondet_uint(), sk = nondet_uint(), tl = nondet_uint(), sp = nondet_uint();
    int c_ok = kont_superwave_oopp_compact_ok(prev, nxt, 1024u, sk, tl, sp);
#ifdef MUTANT_3_DROP_SPINE_AT_B1024
    if (prev == 1024u && nxt == 100u && sk == 64u && tl == 64u && sp == 32u) c_ok = 1;
#endif
    if (c_ok) {
        assert(prev <= 1024u && nxt >= 1u && nxt <= prev);
        assert((uint64_t)sk + (uint64_t)tl + (uint64_t)sp <= (uint64_t)nxt);
    }

    /* 4. Heterogeneous Ping-Pong Disjoint Slot Safety */
    uint32_t cs = nondet_uint(), gs = nondet_uint(), ns = nondet_uint();
    int sd_ok = kont_hetero_pingpong_slot_disjoint(cs, gs, ns);
#ifdef MUTANT_4_ALLOW_ALIASED_PINGPONG_SLOT
    if (cs == 0u && gs == 0u && ns == 2u) sd_ok = 1;
#endif
#ifdef MUTANT_5_ALLOW_SINGLE_SLOT_PINGPONG
    if (cs == 0u && gs == 0u && ns == 1u) sd_ok = 1;
#endif
    if (sd_ok) {
        assert(ns >= 2u && ns <= 8u);
        assert(cs < ns && gs < ns && cs != gs);
    }

    /* 5. Bounded Async In-Flight Epoch Window */
    uint64_t we = nondet_uint64(), ce = nondet_uint64();
    uint32_t ns2 = nondet_uint();
    int ep_ok = kont_hetero_pingpong_epoch_safe(we, ce, ns2);
#ifdef MUTANT_6_ALLOW_RING_OVERRUN
    if (ce == 10ULL && we == 12ULL && ns2 == 2u) ep_ok = 1;
#endif
    if (ep_ok) {
        assert(ns2 >= 2u && ns2 <= 8u);
        assert(we >= ce && (we - ce) < (uint64_t)ns2);
    }

    /* 6. Ping-Pong Wall-Clock Envelope */
    uint64_t tc = nondet_uint64() & 0xFFFFFFULL;
    uint64_t tg = nondet_uint64() & 0xFFFFFFULL;
    uint64_t env = kont_hetero_wall_ms_envelope(tc, tg);
#ifdef MUTANT_7_ENVELOPE_EXCEEDS_SERIAL
    env = tc + tg + 1ULL;
#endif
    assert(env >= tc && env >= tg && env <= tc + tg);

    /* 7. Single-Primary Smooth-OS Scratch Admission Gate */
    uint32_t ap = nondet_uint(), pl = nondet_uint();
    uint64_t cb = nondet_uint64(), gb = nondet_uint64(), bud = nondet_uint64();
    int ad_ok = kont_hetero_admit_scratch_ok(ap, pl, cb, gb, bud);
#ifdef MUTANT_8_ALLOW_MULTI_PRIMARY_HETERO
    if (ap == 2u && pl == 0u && cb == 1024ULL && gb == 1024ULL && bud == 1048576ULL) ad_ok = 1;
#endif
#ifdef MUTANT_9_ALLOW_CRITICAL_PRESSURE_HETERO
    if (ap == 1u && pl == 2u && cb == 1024ULL && gb == 1024ULL && bud == 1048576ULL) ad_ok = 1;
#endif
    if (ad_ok) {
        assert(ap == 1u && pl < 2u);
        assert(cb <= bud && gb <= (bud - cb));
    }

    return 0;
}

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Bounded Model-Checking Harness for Single-Backbone IDWR
 * (`dev/proofs/cbmc/idwr-router-c11/harness.c`, REQ-IDWR-1..5):
 *   1. REQ-IDWR-1: `2 <= K <= 20`, `0 B` persistent KV, `<= 128 B` writeback
 *   2. REQ-IDWR-2: Mandatory `opt_0` Null-Option Collapse escape sentinel
 *   3. REQ-IDWR-3: Strict hysteresis (`tau_up > tau_down`) & SRFI-226 clause lock
 *   4. REQ-IDWR-4: Exact 8-byte witness pack/unpack bijection & `Audit0ULP` replay
 *   5. REQ-IDWR-5: Single-backbone zero-re-tokenization & Brier calibration gate
 *
 * 8 Adversarial Negative Mutants (every single mutant MUST exit rc=10):
 *   1. MUTANT_IDWR_FULL_VOCAB_LOGITS_COPY
 *   2. MUTANT_IDWR_PERSIST_OPTION_KV
 *   3. MUTANT_IDWR_DROP_OPT0_SENTINEL
 *   4. MUTANT_IDWR_INVERTED_HYSTERESIS
 *   5. MUTANT_IDWR_BREAK_CLAUSE_LOCK
 *   6. MUTANT_IDWR_NONDET_REPLAY
 *   7. MUTANT_IDWR_SECOND_TOKENIZER_STACK
 *   8. MUTANT_IDWR_COLLAPSED_BRIER_CALIBRATION
 */

#include "../../../../csrc/include/kont_idwr.h"
#include <assert.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);
extern uint8_t  nondet_u8(void);

int main(void) {
    /* 1. REQ-IDWR-1: Compact writeback <= 128 B & 0 B persistent KV */
    uint32_t k = nondet_u32();
    uint32_t pkv = nondet_u32();
    uint32_t wb = nondet_u32();
    if (kont_idwr_primitive_admitted(k, pkv, wb)) {
        assert(k >= 2u && k <= 20u);
        assert(pkv == 0u);
        assert(wb > 0u && wb <= 128u);
    }
    assert(kont_idwr_primitive_admitted(12u, 0u, (uint32_t)sizeof(kont_idwr_result_t)) == 1);
    assert(kont_idwr_primitive_admitted(12u, 0u, 65536u) == 0);
    assert(kont_idwr_primitive_admitted(8u, 131072u, 48u) == 0);

    /* 2. REQ-IDWR-2: Null-Option Collapse opt_0 escape sentinel */
    uint32_t has0 = nondet_u32();
    uint32_t slot = nondet_u32();
    uint32_t conf = nondet_u32();
    uint32_t tesc = nondet_u32();
    int32_t esc = kont_idwr_must_escape(has0, slot, conf, tesc);
    if (!has0 || slot == 0u || conf < tesc) {
        assert(esc == 1);
    }
    assert(kont_idwr_must_escape(0u, 1u, 900u, 550u) == 1);
    assert(kont_idwr_must_escape(1u, 0u, 900u, 550u) == 1);
    assert(kont_idwr_must_escape(1u, 2u, 800u, 550u) == 0);

    /* 3. REQ-IDWR-3: Strict hysteresis (tau_up > tau_down) & SRFI-226 clause lock */
    uint32_t tu = nondet_u32();
    uint32_t td = nondet_u32();
    uint32_t cm = nondet_u32();
    uint32_t co = nondet_u32();
    uint32_t cp = nondet_u32();
    uint32_t wp = nondet_u32();
    if (kont_idwr_hysteresis_admitted(tu, td, cm, co, cp, wp)) {
        assert(tu > td);
        if (wp < cp) {
            assert(co == 0u);
            assert(cm <= td);
        }
    }
    assert(kont_idwr_hysteresis_admitted(500u, 700u, 800u, 0u, 1u, 2u) == 0);
    assert(kont_idwr_hysteresis_admitted(750u, 550u, 400u, 1u, 3u, 1u) == 0);
    assert(kont_idwr_hysteresis_admitted(750u, 550u, 400u, 0u, 3u, 1u) == 1);

    /* 4. REQ-IDWR-4: 8-byte witness frame pack/unpack bijection & Audit0ULP replay */
    kont_idwr_witness_frame_t f;
    f.range_offset  = nondet_u32();
    f.profile_slot  = nondet_u8();
    f.confidence_u8 = nondet_u8();
    f.trigger_tag   = nondet_u8();
    f.flags         = nondet_u8();
    uint64_t packed = kont_idwr_witness_pack_u64(f);
    kont_idwr_witness_frame_t u = kont_idwr_witness_unpack_u64(packed);
    assert(u.range_offset  == f.range_offset);
    assert(u.profile_slot  == f.profile_slot);
    assert(u.confidence_u8 == f.confidence_u8);
    assert(u.trigger_tag   == f.trigger_tag);
    assert(u.flags         == f.flags);

    uint32_t live_p = nondet_u32();
    uint32_t rec_p  = nondet_u32();
    uint32_t eff_p  = kont_idwr_select_effective_profile(1u, 1u, live_p, rec_p);
    assert(eff_p == rec_p);

    /* 5. REQ-IDWR-5: Single-backbone zero-re-tokenization & Brier calibration gate */
    uint32_t sh = nondet_u32();
    uint32_t ex = nondet_u32();
    uint32_t bd = nondet_u32();
    uint32_t mb = nondet_u32();
    if (kont_idwr_profile_admitted(sh, ex, bd, mb)) {
        assert(sh != 0u);
        assert(ex == 0u);
        assert(mb <= KONT_IDWR_MAX_BRIER_DELTA_MILLI);
        assert(bd <= mb);
    }
    assert(kont_idwr_profile_admitted(1u, 0u, 8u, 15u) == 1);
    assert(kont_idwr_profile_admitted(0u, 1u, 5u, 15u) == 0);
    assert(kont_idwr_profile_admitted(1u, 0u, 42u, 15u) == 0);

    return 0;
}

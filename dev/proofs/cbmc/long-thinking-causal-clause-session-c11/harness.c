/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Red-Team Harness for Beyond-Transformer Long-Thinking Causal
 * Clause Sessions, Ephemeral Scratchpad Fold, Rolling Unboxed Spin-Loop Ring,
 * Clause-Coupled MoE Reclamation & Real-GGUF Slice Bounds.
 *
 * Adversarial mutants (compiled with -DMUTANT_K, expected rc=10):
 *   1: Skip ancestor-mask check (cross-branch ghost leak)
 *   2: Skip retraction bitmask check (dead-branch zombie read)
 *   3: Break exact-lossless firewall (premature early close)
 *   4: Break ephemeral scratchpad fold (active answer bleed)
 *   5: Off-by-one wrap in rolling spin-period ring buffer
 *   6: Overflowing GGUF slice bounds check (offset<=shard && len<=shard)
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint8_t nondet_u8(void);
extern bool nondet_bool(void);

#define MAX_TOKENS 8
#define MAX_CLAUSES 16
#define RING_CAP 8

static bool clause_visible(uint8_t cid, uint32_t q_anc, uint32_t ret_mask) {
    uint32_t bit = 1u << cid;
#ifdef MUTANT_1
    bool anc_ok = true;
#else
    bool anc_ok = (q_anc & bit) != 0u;
#endif
#ifdef MUTANT_2
    bool not_ret = true;
#else
    bool not_ret = (ret_mask & bit) == 0u;
#endif
    return anc_ok && not_ret;
}

static uint8_t decide_step(bool exact_lossless, bool in_think, bool closed,
                           uint8_t think_toks, uint8_t min_b, uint8_t max_b,
                           uint8_t spin_streak, uint8_t spin_thr, uint8_t grace,
                           bool certified, bool boundary) {
#ifdef MUTANT_3
    if (!in_think || closed) return 0;
#else
    if (!in_think || closed || exact_lossless) return 0;
#endif
    if (max_b > 0 && think_toks >= max_b) return 1;
    if (think_toks < min_b) return 0;
    if (certified) return 2;
    uint16_t hard_spin = (uint16_t)spin_thr + (uint16_t)grace;
    if ((boundary && spin_streak >= spin_thr) || (uint16_t)spin_streak >= hard_spin) return 3;
    return 0;
}

static bool scratchpad_visible(bool in_answer, bool folded, bool audit_view) {
    if (!in_answer) return true;
#ifdef MUTANT_4
    return true;
#else
    return (!folded) || audit_view;
#endif
}

static uint8_t ring_back_index(uint8_t head, uint8_t back) {
#ifdef MUTANT_5
    return (uint8_t)((head + RING_CAP - back) % (RING_CAP + 1));
#else
    return (uint8_t)((head + RING_CAP - back) & (RING_CAP - 1));
#endif
}

static bool gguf_slice_ok(uint32_t off, uint32_t len, uint32_t shard) {
#ifdef MUTANT_6
    return (off <= shard) && (len <= shard);
#else
    return (off <= shard) && (len <= shard - off);
#endif
}

int main(void) {
    /* 1. Non-chronological causal clause DRed & logical position compaction */
    uint8_t cids[MAX_TOKENS];
    for (uint8_t t = 0; t < MAX_TOKENS; t++) {
        cids[t] = nondet_u8() % MAX_CLAUSES;
    }
    /* Fix root=0 at t=0, dead branch=1 at t=1..2, independent surviving branch=2 at t=3..4 */
    cids[0] = 0;
    cids[1] = 1;
    cids[2] = 1;
    cids[3] = 2;
    cids[4] = 2;

    uint32_t q_anc = (1u << 0) | (1u << 2); /* query on surviving branch 2 (root + 2) */
    uint32_t ret_mask = (1u << 1);          /* branch 1 retracted */

    /* Cross-branch isolation: branch 1 is neither ancestor nor un-retracted */
    assert(!clause_visible(1, q_anc, 0u));
    /* Retraction isolation: even if branch 1 were in q_anc, retraction hides it */
    assert(!clause_visible(1, q_anc | (1u << 1), ret_mask));
    /* Surviving branch & root preserved */
    assert(clause_visible(0, q_anc, ret_mask));
    assert(clause_visible(2, q_anc, ret_mask));

    uint8_t lpos = 0;
    for (uint8_t t = 0; t < MAX_TOKENS; t++) {
        if (clause_visible(cids[t], q_anc, ret_mask)) {
            assert(lpos <= t);
            lpos++;
        }
    }
    assert(lpos <= MAX_TOKENS - 2); /* at least 2 dead-branch tokens excised */

    /* 2. Exact-lossless firewall & min-budget floor */
    uint8_t tt = nondet_u8();
    uint8_t st = nondet_u8();
    bool cert = nondet_bool();
    bool bnd = nondet_bool();
    assert(decide_step(true, true, false, tt, 32, 128, st, 4, 8, cert, bnd) == 0);
    if (tt < 32) {
        assert(decide_step(false, true, false, tt, 32, 0, st, 4, 8, true, true) == 0);
    }

    /* 3. Ephemeral scratchpad fold & dual-view audit conservation */
    assert(scratchpad_visible(false, true, false));
    assert(!scratchpad_visible(true, true, false));
    assert(scratchpad_visible(true, true, true));

    /* 4. Unboxed rolling spin-period ring index safety */
    uint8_t head = nondet_u8() & (RING_CAP - 1);
    uint8_t back = (nondet_u8() % (RING_CAP - 1)) + 1;
    uint8_t idx = ring_back_index(head, back);
    assert(idx < RING_CAP);
    assert(idx != head);

    /* 5. GGUF shard slice bounds check (overflow-free) */
    uint32_t shard = nondet_uint() & 0xFFFFFu;
    uint32_t off = nondet_uint() & 0xFFFFFu;
    uint32_t len = nondet_uint() & 0xFFFFFu;
    if (gguf_slice_ok(off, len, shard)) {
        assert((uint64_t)off + (uint64_t)len <= (uint64_t)shard);
    }
    assert(!gguf_slice_ok(800u, 400u, 1000u));

    /* 6. Clause-coupled MoE reclamation dominance */
    uint8_t active = (nondet_u8() % 32) + 1;
    uint8_t unl = (nondet_u8() % active) + 1;
    uint32_t bpe = 4096u;
    uint32_t after_bytes = (uint32_t)(active - unl) * bpe;
    uint32_t before_bytes = (uint32_t)active * bpe;
    assert(after_bytes < before_bytes);

    return 0;
}

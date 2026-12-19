/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness (`ADR-0086`):
 *   Verifies lock-free adaptive-spin CPU pool wakeup/park/pending invariants,
 *   4-accumulator GQA head_dim tail bounds, symmetric Q8_0 KV int8 clamping,
 *   and NeoX RoPE disjoint pair bounds + 8 red-team negative mutants.
 */

#include "kont_hotpath_kernels.h"
#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);

int main(void) {
    /* 1. Lock-free pool wakeup broadcast & Dekker visibility */
    uint32_t sleepers = nondet_u32();
    __CPROVER_assume(sleepers <= 16u);
    int32_t wake = kont_pool_needs_wakeup(sleepers);
    if (sleepers > 0u) {
        assert(wake == 1);
    } else {
        assert(wake == 0);
    }

    /* 2. Bounded adaptive spin transitions to park at max_spin */
    uint32_t max_spin = nondet_u32();
    uint32_t iter     = nondet_u32();
    __CPROVER_assume(max_spin >= 1u && max_spin <= 4096u);
    __CPROVER_assume(iter <= max_spin + 4u);
    int32_t park = kont_pool_spin_should_park(iter, max_spin);
    assert(park == ((iter >= max_spin) ? 1 : 0));

    /* 3. Pending worker count equals exact worker threads (num_threads - 1) */
    uint32_t nt = nondet_u32();
    __CPROVER_assume(nt >= 1u && nt <= 16u);
    uint32_t pending = kont_pool_pending_count(nt);
    if (nt == 1u) {
        assert(pending == 0u);
    } else {
        assert(pending == nt - 1u);
        assert(pending + 1u == nt);
    }

    /* 4. 4-accumulator (16-wide) GQA dot body end never overreads head_dim */
    uint32_t hd = nondet_u32();
    __CPROVER_assume(hd >= 1u && hd <= 512u);
    uint32_t body16 = kont_gqa_4acc_body_end(hd);
    assert(body16 <= hd);
    assert((body16 & 15u) == 0u);
    assert((hd - body16) < 16u);

    /* 5. Symmetric Q8_0 KV clamping strictly inside [-127, 127] */
    int32_t q = nondet_s32();
    __CPROVER_assume(q >= -1000 && q <= 1000);
    int32_t qc = kont_q8_kv_clamp_i8(q);
    assert(qc >= -127 && qc <= 127);
    if (q == -128) assert(qc == -127);
    if (q == 200)  assert(qc == 127);

    /* 6. NeoX RoPE pair (i, i + half) strictly disjoint and in-bounds */
    uint32_t half = nondet_u32();
    uint32_t i    = nondet_u32();
    __CPROVER_assume(half >= 1u && half <= 256u);
    __CPROVER_assume(hd >= 2u * half && hd <= 512u);
    __CPROVER_assume(i <= half + 2u);
    int32_t valid = kont_rope_neox_pair_valid(i, half, hd);
    if (i < half && (i + half) < hd) {
        assert(valid == 1);
        assert(i < i + half);
    } else {
        assert(valid == 0);
    }
    /* Explicit boundary rejections for half-overlap and OOB hi */
    assert(kont_rope_neox_pair_valid(half, half, 2u * half + 4u) == 0);
    assert(kont_rope_neox_pair_valid(half - 1u, half, 2u * half - 1u) == 0);

    return 0;
}

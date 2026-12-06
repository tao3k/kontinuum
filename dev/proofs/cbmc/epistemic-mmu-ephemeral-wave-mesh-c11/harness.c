/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: -Icsrc/include --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 12
 * CBMC_MUTANTS: MUTANT_ARENA_EVICT_PINNED MUTANT_ARENA_CPU_RACE MUTANT_ARENA_GPU_RACE MUTANT_ARENA_PARKED_RACE MUTANT_ARENA_OOB_SLOT MUTANT_ARENA_UNALIGNED_STRIDE MUTANT_WAVE_DUP_EXPERT MUTANT_WAVE_UNSORTED_ORDER
 *
 * Bit-Accurate C11 Verification Harness (`epistemic-mmu-ephemeral-wave-mesh-c11`):
 * Directly `#include`s production `csrc/include/kont_emmu_ephemeral_arena.h` and proves:
 *   1. `kont_emmu_ephemeral_victim_reusable` strictly requires `pins == 0` AND
 *      `cpu_safe > retire`, `gpu_fence > retire`, `min_parked > retire`.
 *   2. `kont_emmu_ephemeral_slot_offset` enforces `slot_idx < cap_slots`,
 *      OS-page-aligned `slot_stride`, and zero out-of-bounds access.
 *   3. `kont_emmu_wave_coalesce_dedup` produces strictly ascending unique
 *      expert IDs (`out[i] < out[i+1]`), `1 <= unique_n <= n_pairs`, and exact
 *      pair count conservation (`sum(out_counts) == n_pairs`).
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_emmu_ephemeral_arena.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Tri-domain QSBR + unpinned victim reuse guard */
    uint32_t pins   = nondet_u32() & 3u;
    uint64_t cpu_ep = nondet_u64();
    uint64_t gpu_ep = nondet_u64();
    uint64_t pk_ep  = nondet_u64();
    uint64_t ret_ep = nondet_u64();
    int reusable = kont_emmu_ephemeral_victim_reusable(pins, cpu_ep, gpu_ep, pk_ep, ret_ep);
    if (reusable) {
        assert(pins == 0u);
        assert(cpu_ep > ret_ep);
        assert(gpu_ep > ret_ep);
        assert(pk_ep > ret_ep);
    }

    /* 2. Single-MTLBuffer slot offset containment & page alignment */
    uint64_t page = 16384u;
    uint32_t cap  = 8u;
    uint32_t sidx = nondet_u32();
    __CPROVER_assume(sidx <= 16u);
    uint64_t stride = nondet_u64();
    __CPROVER_assume(stride >= 16384u && stride <= 65536u);
    uint64_t total = (uint64_t)cap * 65536u;
    uint64_t off = 0u;
    int sok = kont_emmu_ephemeral_slot_offset(sidx, cap, stride, page, total, &off);
    if (sok) {
        assert(sidx < cap);
        assert((stride % page) == 0u);
        assert((off % page) == 0u);
        assert(off + stride <= total);
    }

    /* 3. Lock-free wave coalescer: strictly ascending unique experts & count conservation */
    uint32_t routed[4];
    for (uint32_t i = 0u; i < 4u; i++) {
        routed[i] = nondet_u32() & 7u; /* experts in 0..7 */
    }
    uint32_t uniq[8];
    uint32_t cnts[8];
    uint32_t un = 0u;
    int rc = kont_emmu_wave_coalesce_dedup(routed, 4u, 8u, uniq, cnts, &un);
    assert(rc == 0);
    assert(un >= 1u && un <= 4u);
    uint32_t sum_cnt = 0u;
    for (uint32_t i = 0u; i < un; i++) {
        assert(uniq[i] < 8u);
        assert(cnts[i] >= 1u);
        sum_cnt += cnts[i];
        if (i > 0u) {
            assert(uniq[i - 1u] < uniq[i]); /* strictly ascending & zero duplicates! */
        }
    }
    assert(sum_cnt == 4u);

    return 0;
}

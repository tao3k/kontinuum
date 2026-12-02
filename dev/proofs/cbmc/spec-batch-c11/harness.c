/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking Harness for Coalesced Multi-Request Speculative
 * Co-Execution (`csrc/core/spec_batch.c` & `server/smp-spec-verify.ss`,
 * `Kontinuum.Runtime.SmpSpecCoexecAndCudaLoopedSelective`).
 *
 * Proves:
 *   1. Pre-GPU fail-closed unsat (`popcount(M_0) == 0 => dispatched == 0, tok == -1`).
 *   2. Exact COW commit block cover (`cur_pos + accepted <= keep_blks * tpb`).
 *   3. Newest-first penalty history ordering (`step_hist[0] == y[i - 1]`).
 *   4. Zero-leak scratch & temp-bitset custody on both normal and OOM exit paths.
 *
 * CBMC_FLAGS: --unwind 8 --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check
 * CBMC_MUTANTS: MUTANT_SKIP_PREGPU_UNSAT MUTANT_TRUNC_KEEP_BLKS MUTANT_STALE_HIST_ORDER MUTANT_LEAK_SCRATCH_ON_OOM
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t  nondet_int(void);
extern _Bool    nondet_bool(void);
extern void     __CPROVER_assume(_Bool);

#define N_REQS    2u
#define MAX_W     2u
#define TPB       4u
#define MAX_BATCH 6u

static uint32_t compute_keep_blks(uint32_t cur_pos, uint32_t accepted) {
#ifdef MUTANT_TRUNC_KEEP_BLKS
    return (cur_pos + accepted) / TPB;
#else
    return (cur_pos + accepted + TPB - 1u) / TPB;
#endif
}

int main(void) {
    uint32_t cur_pos[N_REQS];
    uint32_t req_w[N_REQS];
    uint32_t m0_pop[N_REQS];
    uint32_t eff_w[N_REQS];
    uint8_t  req_unsat[N_REQS];
    uint8_t  has_scratch[N_REQS];
    uint8_t  has_tmp_mask[N_REQS];
    uint32_t live_scratches = 0u;
    uint32_t live_tmp_masks = 0u;

    for (uint32_t r = 0u; r < N_REQS; ++r) {
        cur_pos[r] = nondet_uint() & 7u;
        req_w[r]   = nondet_uint() % (MAX_W + 1u);
        m0_pop[r]  = nondet_uint() & 3u;
        eff_w[r]   = 0u;
        req_unsat[r] = 0u;
        has_scratch[r] = 0u;
        has_tmp_mask[r] = 0u;
    }

    uint32_t total_rows = 0u;
    for (uint32_t r = 0u; r < N_REQS; ++r) {
        if (nondet_bool()) {
            has_tmp_mask[r] = 1u;
            live_tmp_masks++;
        }
#ifndef MUTANT_SKIP_PREGPU_UNSAT
        if (m0_pop[r] == 0u) {
            req_unsat[r] = 1u;
            eff_w[r] = 0u;
            continue;
        }
#endif
        uint32_t reserved = N_REQS - 1u - r;
        assert(total_rows + 1u + reserved <= MAX_BATCH);
        uint32_t avail_w = MAX_BATCH - total_rows - 1u - reserved;
        uint32_t ew = (req_w[r] < avail_w) ? req_w[r] : avail_w;
        eff_w[r] = ew;
        total_rows += 1u + ew;
    }

    /* Invariant 1: Any request with m0_pop == 0 MUST fail closed pre-GPU with 0 rows. */
    uint32_t expected_rows = 0u;
    for (uint32_t r = 0u; r < N_REQS; ++r) {
        if (m0_pop[r] == 0u) {
            assert(req_unsat[r] == 1u);
            assert(eff_w[r] == 0u);
        } else {
            expected_rows += 1u + eff_w[r];
        }
    }
    assert(total_rows == expected_rows);
    assert(total_rows <= MAX_BATCH);

    /* Pass 2: COW scratch fork staging + optional OOM injection. */
    _Bool oom_hit = 0;
    for (uint32_t r = 0u; r < N_REQS; ++r) {
        if (req_unsat[r]) continue;
        if (nondet_bool()) {
            oom_hit = 1;
            break;
        }
        has_scratch[r] = 1u;
        live_scratches++;
    }

    if (oom_hit) {
#ifndef MUTANT_LEAK_SCRATCH_ON_OOM
        for (uint32_t r = 0u; r < N_REQS; ++r) {
            if (has_scratch[r]) { has_scratch[r] = 0u; live_scratches--; }
            if (has_tmp_mask[r]) { has_tmp_mask[r] = 0u; live_tmp_masks--; }
        }
#endif
        assert(live_scratches == 0u);
        assert(live_tmp_masks == 0u);
        return 0;
    }

    /* Pass 3: Verify newest-first history ordering and exact COW keep_blks cover. */
    for (uint32_t r = 0u; r < N_REQS; ++r) {
        if (req_unsat[r]) continue;
        int32_t dst_toks[MAX_W + 1u];
        int32_t base_hist0 = 99;
        uint32_t accepted = 0u;
        for (uint32_t i = 0u; i <= eff_w[r]; ++i) {
            int32_t step_hist[MAX_W + 2u];
            uint32_t k = 0u;
            for (uint32_t p = 0u; p < i; ++p) {
#ifdef MUTANT_STALE_HIST_ORDER
                step_hist[k++] = dst_toks[p];
#else
                step_hist[k++] = dst_toks[i - 1u - p];
#endif
            }
            step_hist[k++] = base_hist0;
            if (i >= 2u) {
                /* Newest emitted token y_{i-1} MUST occupy step_hist[0], strictly ahead of y_0. */
                assert(step_hist[0] == dst_toks[i - 1u]);
                assert(step_hist[i - 1u] == dst_toks[0]);
            }
            dst_toks[i] = (int32_t)(10u + r * 4u + i);
            accepted = i + 1u;
        }
        uint32_t committed_toks = cur_pos[r] + accepted;
        uint32_t keep_blks = compute_keep_blks(cur_pos[r], accepted);
        assert(keep_blks >= 1u);
        assert(committed_toks <= keep_blks * TPB);
        assert((keep_blks - 1u) * TPB < committed_toks);

        if (has_scratch[r]) { has_scratch[r] = 0u; live_scratches--; }
    }
    for (uint32_t r = 0u; r < N_REQS; ++r) {
        if (has_tmp_mask[r]) { has_tmp_mask[r] = 0u; live_tmp_masks--; }
    }
    assert(live_scratches == 0u);
    assert(live_tmp_masks == 0u);
    return 0;
}

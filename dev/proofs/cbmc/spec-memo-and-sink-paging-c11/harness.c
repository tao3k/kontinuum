/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC 6.11.0 `--z3` verification harness for Round 12
 * (`csrc/include/kont_spec_memo_tree.h`):
 *   1. H19 adaptive draft window (`<= 63`, `<= req_w`, `<= avail`, and `<= 4`
 *      when MoE unique experts blow C1 DRAM envelope).
 *   2. H19 trace model/quant domain separation & bi-temporal zone/kt validity.
 *   3. H19 exact greedy verification count (zero mismatch accepted -> 0-ULP).
 *   4. H20a dual-custody attention-sink KV paging: exact conservation sum,
 *      Audit0ULP forbids quantized middle pages, sinks & tail ALWAYS exact,
 *      and strict wire reduction under FastCommodity.
 *
 * Negative mutants (8/8 MUST fail with rc=10):
 *   -DMUTANT_SMT_ALLOW_W_OVER_63
 *   -DMUTANT_SMT_IGNORE_MOE_THRASH
 *   -DMUTANT_SMT_GRAFT_DIRTY_ZONE
 *   -DMUTANT_SMT_GRAFT_WRONG_MODEL
 *   -DMUTANT_SMT_VERIFY_ACCEPT_MISMATCH
 *   -DMUTANT_KV_QUANT_UNDER_AUDIT0ULP
 *   -DMUTANT_KV_DROP_TAIL_PAGE
 *   -DMUTANT_KV_QUANT_ATTENTION_SINK
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_spec_memo_tree.h"

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static void check_spec_memo_helpers(void) {
    uint32_t req = nondet_u32();
    uint32_t av = nondet_u32();
    int32_t moe = nondet_i32() ? 1 : 0;
    uint32_t bs = nondet_u32();
    uint32_t be = nondet_u32();
    uint32_t u = nondet_u32();
    uint32_t k = nondet_u32();
    uint32_t acc = nondet_u32();
    __CPROVER_assume(req <= 256u && av <= 256u);
    __CPROVER_assume(bs <= 10000u && be <= 1000u && u <= 256u && k <= 16u && acc <= 64u);

    uint32_t w = kont_smt_choose_draft_len(req, av, moe, bs, be, u, k, acc);
    assert(w <= KONT_SMT_MAX_DRAFT);
    assert(w <= req && w <= av);
    if (moe && (uint64_t)bs + (uint64_t)u * (uint64_t)be >=
               (uint64_t)acc * ((uint64_t)bs + (uint64_t)k * (uint64_t)be)) {
        assert(w <= 4u);
    }

    uint64_t tm = nondet_u64(), wm = nondet_u64();
    uint32_t tq = nondet_u32(), wq = nondet_u32();
    uint64_t zm = nondet_u64(), dm = nondet_u64();
    uint64_t kt = nondet_u64(), mkt = nondet_u64();
    int32_t ok = kont_smt_trace_valid(tm, tq, zm, kt, wm, wq, dm, mkt);
    if (tm != wm || tq != wq || kt > mkt || (zm & dm) != 0ULL) {
        assert(ok == 0);
    } else {
        assert(ok == 1);
    }

    /* Exact greedy verification count over bounded symbolic draft/target */
    uint32_t d[6], tgt[6];
    uint32_t len = nondet_u32();
    __CPROVER_assume(len <= 6u);
    for (uint32_t i = 0u; i < len; ++i) {
        d[i] = nondet_u32();
        tgt[i] = nondet_u32();
    }
    uint32_t got = kont_smt_verify_greedy_count(d, tgt, len);
    assert(got <= len);
    for (uint32_t j = 0u; j < got; ++j) {
        assert(d[j] == tgt[j]);
    }
    if (got < len) {
        assert(d[got] != tgt[got]);
    }
}

static void check_sink_kv_paging(void) {
    uint32_t total = nondet_u32();
    uint32_t ws = nondet_u32();
    uint32_t wt = nondet_u32();
    int32_t audit = nondet_i32() ? 1 : 0;
    __CPROVER_assume(total <= 65536u && ws <= 1024u && wt <= 4096u);

    kont_kv_sink_plan_t p = kont_kv_plan_sink_paging(total, ws, wt, audit);
    assert(p.sink_pages + p.middle_fp16 + p.middle_quant + p.tail_pages == total);
    uint32_t exp_s = (ws < total) ? ws : total;
    uint32_t exp_t = (wt < total - exp_s) ? wt : (total - exp_s);
    assert(p.sink_pages == exp_s);
    assert(p.tail_pages == exp_t);
    if (audit) {
        assert(p.middle_quant == 0u);
    }
    uint64_t wb = kont_kv_paging_wire_bytes(p, 16384ULL, 4096ULL);
    if (p.middle_quant > 0u) {
        assert(wb < (uint64_t)total * 16384ULL);
    } else {
        assert(wb == (uint64_t)total * 16384ULL);
    }
}

int main(void) {
    check_spec_memo_helpers();
    check_sink_kv_paging();
    return 0;
}

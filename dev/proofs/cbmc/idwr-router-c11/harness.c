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
 * 24 Adversarial Negative Mutants (every single mutant MUST exit rc=10):
 *   1. MUTANT_IDWR_FULL_VOCAB_LOGITS_COPY
 *   2. MUTANT_IDWR_PERSIST_OPTION_KV
 *   3. MUTANT_IDWR_DROP_OPT0_SENTINEL
 *   4. MUTANT_IDWR_INVERTED_HYSTERESIS
 *   5. MUTANT_IDWR_BREAK_CLAUSE_LOCK
 *   6. MUTANT_IDWR_NONDET_REPLAY
 *   7. MUTANT_IDWR_SECOND_TOKENIZER_STACK
 *   8. MUTANT_IDWR_COLLAPSED_BRIER_CALIBRATION
 *   9. MUTANT_IDWR_EE_IGNORE_MARGIN
 *  10. MUTANT_IDWR_EE_RECOMPUTE_FROM_ZERO
 *  11. MUTANT_IDWR_EE_IGNORE_OPT0
 *  12. MUTANT_IDWR_PREFETCH_UNBOUNDED_FLOOR
 *  13. MUTANT_IDWR_TREE_CROSS_OPTION_LEAK
 *  14. MUTANT_IDWR_TREE_EXCEEDS_64_NODES
 *  15. MUTANT_IDWR_PARASITIC_LOADS_EXTRA_BACKBONE
 *  16. MUTANT_IDWR_PARASITIC_HALT_BELOW_TAU
 *  17. MUTANT_IDWR_5LANE_IGNORE_HOST_PRESSURE
 *  18. MUTANT_IDWR_5LANE_AMX_CHUNK_OOB
 *  19. MUTANT_IDWR_5LANE_SPEC_TREE_OOB
 *  20. MUTANT_IDWR_5LANE_PREFETCH_OOB
 *  21. MUTANT_IDWR_FUSED_RUNS_WV_GEMM
 *  22. MUTANT_IDWR_FUSED_ALLOC_QKV_DRAM
 *  23. MUTANT_IDWR_FUSED_GATHER_ROW_OOB
 *  24. MUTANT_IDWR_FUSED_SRAM_OVER_16K
 *  25. MUTANT_IDWR_HIER_DROP_OPT0_SLOT
 *  26. MUTANT_IDWR_HIER_UNBALANCED_BEAM2_PRIOR
 *  27. MUTANT_IDWR_MEMTREE_LEAK_CROSS_TENANT
 *  28. MUTANT_IDWR_BACKTRACK_EXCEED_O1_SSM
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

    /* 6. REQ-IDWR-6: Zero-recompute split-depth early exit & bounded E-core prefetch */
    uint32_t pl = nondet_u32();
    uint32_t tl = nondet_u32();
    uint32_t cs = nondet_u32();
    uint32_t cee = nondet_u32();
    uint32_t tee = nondet_u32();
    uint32_t mm = nondet_u32();
    uint32_t tm = nondet_u32();
    uint32_t be = nondet_u32();
    if (kont_idwr_early_exit_admitted(pl, tl, cs, cee, tee, mm, tm, be)) {
        assert(pl > 0u && pl < tl);
        assert(cs != 0u);
        assert(be <= KONT_IDWR_MAX_BRIER_DELTA_MILLI);
        assert(cee >= tee);
        assert(mm >= tm);
    }
    assert(kont_idwr_early_exit_admitted(12u, 36u, 2u, 920u, 880u, 340u, 250u, 8u) == 1);
    assert(kont_idwr_early_exit_admitted(12u, 36u, 2u, 910u, 880u, 80u, 250u, 8u) == 0);
    assert(kont_idwr_early_exit_admitted(12u, 36u, 0u, 950u, 880u, 500u, 250u, 8u) == 0);
    assert(kont_idwr_continuation_start_layer(12u, 36u) == 12u);

    uint32_t s0 = nondet_u32();
    uint32_t sw = nondet_u32();
    uint32_t rk = nondet_u32();
    uint32_t tr = nondet_u32();
    uint32_t pf_mb = nondet_u32();
    if (kont_idwr_prefetch_admitted(s0, sw, rk, tr, cs, cee, tee, pf_mb)) {
        assert(s0 == 0u);
        assert(sw == 0u);
        assert(pf_mb > 0u && pf_mb <= KONT_IDWR_MAX_PREFETCH_MB);
    }
    assert(kont_idwr_prefetch_admitted(0u, 0u, 800u, 600u, 2u, 700u, 550u, 256u) == 1);
    assert(kont_idwr_prefetch_admitted(0u, 0u, 800u, 600u, 2u, 700u, 550u, 2048u) == 0);
    assert(kont_idwr_prefetch_admitted(1u, 0u, 900u, 600u, 0u, 200u, 550u, 128u) == 0);

    /* 7. REQ-IDWR-7: Shared-prefix B=K option-tree SpecTree isolation & <=64 node bound */
    uint32_t tk = nondet_u32();
    uint32_t tn = nondet_u32();
    uint32_t ekv = nondet_u32();
    uint32_t wr = nondet_u32();
    uint32_t ov = nondet_u32();
    if (kont_idwr_option_tree_admitted(tk, tn, ekv, wr, ov)) {
        assert(tk >= 2u && tk <= 20u);
        assert(tn >= tk && tn <= 64u);
        assert(ekv == 0u);
        assert(wr == 1u);
        assert(ov == 0u);
    }
    assert(kont_idwr_option_tree_admitted(12u, 48u, 0u, 1u, 0u) == 1);
    assert(kont_idwr_option_tree_admitted(12u, 48u, 0u, 1u, 4u) == 0);
    assert(kont_idwr_option_tree_admitted(20u, 80u, 0u, 1u, 0u) == 0);

    /* 8. REQ-IDWR-8: Zero-extra-backbone parasitic mid-generation Q_halt probe */
    uint32_t tap = nondet_u32();
    uint32_t pb = nondet_u32();
    uint32_t ebb = nondet_u32();
    uint32_t hp = nondet_u32();
    uint32_t th = nondet_u32();
    if (kont_idwr_parasitic_probe_admitted(tap, tl, pb, ebb, hp, th, be)) {
        assert(tap > 0u && tap < tl);
        assert(pb > 0u && pb <= KONT_IDWR_MAX_PARASITIC_PROBE_B);
        assert(ebb == 0u);
        assert(be <= KONT_IDWR_MAX_BRIER_DELTA_MILLI);
        assert(hp >= th);
    }
    assert(kont_idwr_parasitic_probe_admitted(12u, 36u, 32768u, 0u, 910u, 850u, 7u) == 1);
    assert(kont_idwr_parasitic_probe_admitted(12u, 36u, 32768u, 1073741824u, 910u, 850u, 7u) == 0);
    assert(kont_idwr_parasitic_probe_admitted(12u, 36u, 32768u, 0u, 610u, 850u, 7u) == 0);

    /* 9. REQ-IDWR-9: Closed-loop IDWR x 5-Lane Actuator Tri-Axis Governor */
    uint32_t ghp = nondet_u32();
    uint32_t gamx = nondet_u32();
    uint32_t gst = nondet_u32();
    uint32_t gpf = nondet_u32();
    if (kont_idwr_5lane_gov_admitted(ghp, gamx, gst, gpf)) {
        assert(gamx >= KONT_IDWR_AMX_CHUNK_MIN && gamx <= KONT_IDWR_AMX_CHUNK_MAX);
        assert(gst >= KONT_IDWR_MIN_OPTIONS && gst <= KONT_IDWR_MAX_TREE_NODES);
        assert(gpf <= KONT_IDWR_MAX_PREFETCH_MB);
        if (ghp >= 2u) {
            assert(gamx == KONT_IDWR_AMX_CHUNK_MIN);
            assert(gpf == 0u);
        }
    }
    assert(kont_idwr_5lane_gov_admitted(2u, 32u, 16u, 0u) == 1);
    assert(kont_idwr_5lane_gov_admitted(2u, 256u, 48u, 256u) == 0);
    assert(kont_idwr_5lane_gov_admitted(0u, 512u, 48u, 128u) == 0);
    assert(kont_idwr_5lane_gov_admitted(0u, 128u, 96u, 128u) == 0);
    assert(kont_idwr_5lane_gov_admitted(0u, 128u, 48u, 1024u) == 0);

    /* 10. REQ-IDWR-10: Zero-intermediate fused buf_X gather + algebraic W_v^T*w_head fold */
    uint32_t fk = nondet_u32();
    uint32_t fm = nondet_u32();
    uint32_t fb = nondet_u32();
    uint32_t fw = nondet_u32();
    uint32_t fi = nondet_u32();
    uint32_t fs = nondet_u32();
    if (kont_idwr_fused_gather_admitted(fk, fm, fb, fw, fi, fs)) {
        assert(fk >= KONT_IDWR_MIN_OPTIONS && fk <= KONT_IDWR_MAX_OPTIONS);
        assert(fb >= fk && fm < fb);
        assert(fw == 0u);
        assert(fi == 0u);
        assert(fs <= KONT_IDWR_MAX_STATIC_SRAM_B);
    }
    assert(kont_idwr_fused_gather_admitted(12u, 47u, 48u, 0u, 0u, 6880u) == 1);
    assert(kont_idwr_fused_gather_admitted(12u, 47u, 48u, 1u, 0u, 6880u) == 0);
    assert(kont_idwr_fused_gather_admitted(12u, 47u, 48u, 0u, 393216u, 6880u) == 0);
    assert(kont_idwr_fused_gather_admitted(12u, 64u, 48u, 0u, 0u, 6880u) == 0);
    assert(kont_idwr_fused_gather_admitted(12u, 47u, 48u, 0u, 0u, 32768u) == 0);

    /* 11. REQ-IDWR-11: Hierarchical O(log K) tree soundness & Beam-2 normalization */
    uint32_t hc = nondet_u32();
    uint32_t hd = nondet_u32();
    uint32_t he = nondet_u32();
    uint32_t hb = nondet_u32();
    uint32_t hw = nondet_u32();
    uint32_t hprior = nondet_u32();
    if (kont_idwr_hier_level_admitted(hc, hd, he, hb, hw, hprior)) {
        assert(hc >= 1u && hc <= (KONT_IDWR_MAX_OPTIONS - 1u));
        assert(hd >= 1u && hd <= 16u);
        assert(he >= 750u && he <= 1000u);
        assert(hb >= 500u && hb <= 990u);
        assert(hw == 1u || hw == 2u);
        assert(hprior == 1000u);
    }
    assert(kont_idwr_hier_level_admitted(8u, 3u, 850u, 700u, 2u, 1000u) == 1);
    assert(kont_idwr_hier_level_admitted(20u, 3u, 850u, 700u, 1u, 1000u) == 0);
    assert(kont_idwr_hier_level_admitted(8u, 2u, 850u, 700u, 2u, 1250u) == 0);

    /* 12. REQ-IDWR-12: EMMU-MemTree tenant/DRed isolation & O(1)-VRAM backtracking bound */
    uint32_t mr = nondet_u32();
    uint32_t ml = nondet_u32();
    uint32_t ma = nondet_u32();
    uint32_t ms = nondet_u32();
    if (kont_idwr_memtree_leaf_admitted(mr, ml, ma, ms)) {
        assert(mr != 0u && mr == ml);
        assert(ma == 1u && ms == 1u);
    }
    assert(kont_idwr_memtree_leaf_admitted(42u, 42u, 1u, 1u) == 1);
    assert(kont_idwr_memtree_leaf_admitted(42u, 999u, 1u, 1u) == 0);
    assert(kont_idwr_memtree_leaf_admitted(42u, 42u, 0u, 1u) == 0);

    uint32_t bp = nondet_u32();
    uint32_t bm = nondet_u32();
    uint32_t bu = nondet_u32();
    uint32_t bx = nondet_u32();
    uint32_t bh = nondet_u32();
    if (kont_idwr_backtrack_budget_admitted(bp, bm, bu, bx, bh)) {
        assert(bm >= 1u && bm <= 2u);
        assert(bp <= bm && bu <= bx && bh == 1u);
    }
    assert(kont_idwr_backtrack_budget_admitted(2u, 2u, 1u, 3u, 1u) == 1);
    assert(kont_idwr_backtrack_budget_admitted(4u, 2u, 1u, 3u, 1u) == 0);

    /* 13. REQ-IDWR-13: Neuro-Symbolic Datalog pruning conservation & Zero-GPU short-circuit soundness */
    uint32_t pk_raw  = nondet_u32();
    uint32_t pk_surv = nondet_u32();
    uint32_t pk_elim = nondet_u32();
    uint32_t pk_tnt  = nondet_u32();
    uint32_t pk_fw   = nondet_u32();
    uint32_t pk_skip = nondet_u32();
    if (kont_idwr_symbolic_prune_admitted(pk_raw, pk_surv, pk_elim, pk_tnt, pk_fw, pk_skip)) {
        assert(pk_raw >= 1u && pk_raw <= KONT_IDWR_MAX_OPTIONS);
        assert(pk_surv <= pk_raw && pk_elim <= pk_raw);
        assert(pk_surv + pk_elim == pk_raw);
        if (pk_skip == 1u) {
            assert(pk_surv <= 1u);
            if (pk_surv == 1u) assert(pk_fw == 1u);
        }
        if (pk_surv == 0u) assert(pk_fw == 0u);
    }
    assert(kont_idwr_symbolic_prune_admitted(4u, 1u, 3u, 2u, 1u, 1u) == 1);
    assert(kont_idwr_symbolic_prune_admitted(4u, 2u, 2u, 0u, 0u, 1u) == 0);
    assert(kont_idwr_symbolic_prune_admitted(4u, 2u, 1u, 0u, 0u, 0u) == 0);

    /* 14. REQ-IDWR-14: True-SMP deterministic fan-out merge & nested epistemic-amb O(1)-VRAM bound */
    uint32_t aw = nondet_u32();
    uint32_t ao = nondet_u32();
    uint32_t ad = nondet_u32();
    uint32_t al = nondet_u32();
    uint32_t am = nondet_u32();
    uint32_t av = nondet_u32();
    if (kont_idwr_smp_amb_admitted(aw, ao, ad, al, am, av)) {
        assert(aw >= 1u && aw <= 64u);
        assert(ao == 1u);
        assert(ad >= 1u && ad <= 32u);
        assert(am >= 1u && am <= 2u && al <= am);
        assert(av == 1u);
    }
    assert(kont_idwr_smp_amb_admitted(4u, 1u, 2u, 2u, 2u, 1u) == 1);
    assert(kont_idwr_smp_amb_admitted(4u, 0u, 2u, 2u, 2u, 1u) == 0);
    assert(kont_idwr_smp_amb_admitted(4u, 1u, 3u, 3u, 2u, 1u) == 0);

    /* 15. REQ-IDWR-15: Actor mailbox coalescing same-tenant isolation & 1:1 reply conservation */
    {
        uint32_t qm = nondet_u32();
        uint32_t qs = nondet_u32();
        uint32_t qd = nondet_u32();
        uint32_t qx = nondet_u32();
        uint32_t qr = nondet_u32();
        if (kont_idwr_actor_coalesce_admitted(qm, qs, qd, qx, qr)) {
            assert(qx >= 1u && qx <= 16u);
            assert(qm >= 1u && qm <= qx);
            assert(qs == 1u && qd == 1u);
            assert(qr == qm);
        }
        assert(kont_idwr_actor_coalesce_admitted(4u, 1u, 1u, 8u, 4u) == 1);
        assert(kont_idwr_actor_coalesce_admitted(4u, 1u, 0u, 8u, 4u) == 0);
        assert(kont_idwr_actor_coalesce_admitted(4u, 1u, 1u, 8u, 3u) == 0);
    }

    /* 16. REQ-IDWR-16: Multi-Oracle unanimous consensus & same-tenant atomic MemTree consolidation */
    {
        uint32_t mo_n = nondet_u32();
        uint32_t mo_p = nondet_u32();
        uint32_t mo_r = nondet_u32();
        uint32_t mo_t = nondet_u32();
        uint32_t mo_s = nondet_u32();
        uint32_t mo_a = nondet_u32();
        if (kont_idwr_multi_oracle_consolidate_admitted(mo_n, mo_p, mo_r, mo_t, mo_s, mo_a)) {
            assert(mo_n >= 1u && mo_n <= 16u);
            assert(mo_p == 1u);
            assert(mo_r != 0u && mo_t != 0u && mo_r == mo_t);
            assert(mo_s == 1u && mo_a == 1u);
        }
        assert(kont_idwr_multi_oracle_consolidate_admitted(2u, 1u, 42u, 42u, 1u, 1u) == 1);
        assert(kont_idwr_multi_oracle_consolidate_admitted(2u, 0u, 42u, 42u, 1u, 1u) == 0);
        assert(kont_idwr_multi_oracle_consolidate_admitted(2u, 1u, 42u, 999u, 1u, 1u) == 0);
    }

    /* 17. REQ-IDWR-17: Tri-Plane atomic commit/rollback coherence (PackStore + Workspace + CDCL) */
    {
        uint32_t tx_c = nondet_u32();
        uint32_t tx_o = nondet_u32();
        uint32_t tx_s = nondet_u32();
        uint32_t tx_d = nondet_u32();
        uint32_t tx_r = nondet_u32();
        uint32_t tx_m = nondet_u32();
        uint32_t tx_e = nondet_u32();
        uint32_t tx_b = nondet_u32();
        uint32_t tx_a = nondet_u32();
        if (kont_idwr_triplane_tx_admitted(tx_c, tx_o, tx_s, tx_d, tx_r, tx_m, tx_e, tx_b, tx_a)) {
            assert(tx_m >= 1u && tx_m <= 64u);
            assert(tx_d == 1u && tx_r == 0u);
            assert(tx_a >= tx_b);
            assert(tx_e == tx_m);
            if (tx_c != 0u) assert(tx_o == 1u);
            else assert(tx_s == 0u);
        }
        assert(kont_idwr_triplane_tx_admitted(0u, 0u, 0u, 1u, 0u, 3u, 3u, 1u, 2u) == 1);
        assert(kont_idwr_triplane_tx_admitted(1u, 1u, 0u, 1u, 0u, 3u, 3u, 2u, 2u) == 1);
        assert(kont_idwr_triplane_tx_admitted(0u, 0u, 0u, 1u, 0u, 3u, 2u, 1u, 2u) == 0);
        assert(kont_idwr_triplane_tx_admitted(0u, 0u, 0u, 1u, 1u, 3u, 3u, 1u, 2u) == 0);
        assert(kont_idwr_triplane_tx_admitted(0u, 0u, 1u, 1u, 0u, 3u, 3u, 1u, 2u) == 0);
    }

    /* 18. REQ-IDWR-18: 32GB Metal working-set residency & nested depth-2+ savepoint unwind */
    {
        uint32_t r_ws = nondet_u32();
        uint32_t r_fl = nondet_u32();
        uint32_t r_ac = nondet_u32();
        uint32_t r_dp = nondet_u32();
        uint32_t r_sa = nondet_u32();
        uint32_t r_ex = nondet_u32();
        uint32_t r_mu = nondet_u32();
        uint32_t r_rp = nondet_u32();
        if (kont_idwr_residency_nested_coevo_admitted(r_ws, r_fl, r_ac, r_dp, r_sa, r_ex, r_mu, r_rp)) {
            assert(r_ws >= 4096u && r_fl >= 5120u);
            assert(r_ac >= 1u && r_ac <= r_ws);
            assert(r_dp >= 1u && r_dp <= 8u);
            assert(r_sa < r_dp);
            assert(r_mu >= 1u && r_mu <= 64u && r_ex == r_mu);
            assert(r_rp <= 1u);
        }
        assert(kont_idwr_residency_nested_coevo_admitted(25559u, 5120u, 16764u, 2u, 0u, 3u, 3u, 1u) == 1);
        assert(kont_idwr_residency_nested_coevo_admitted(25559u, 5120u, 34044u, 2u, 0u, 3u, 3u, 0u) == 0);
        assert(kont_idwr_residency_nested_coevo_admitted(25559u, 5120u, 16764u, 2u, 2u, 2u, 3u, 1u) == 0);
    }

    /* 19. REQ-IDWR-19: Single-active-big-MoE zero-cache-pollution sparse pager lean RSS budget */
    {
        uint32_t p_ab = nondet_u32();
        uint32_t p_vm = nondet_u32();
        uint32_t p_sp = nondet_u32();
        uint32_t p_he = nondet_u32();
        uint32_t p_pl = nondet_u32();
        uint32_t p_rs = nondet_u32();
        uint32_t p_cp = nondet_u32();
        uint32_t p_md = nondet_u32();
        if (kont_idwr_sparse_pager_budget_admitted(p_ab, p_vm, p_sp, p_he, p_pl, p_rs, p_cp, p_md)) {
            assert(p_ab <= 1u);
            assert(p_vm >= 1u && p_vm >= p_sp);
            assert(p_cp >= 512u && p_cp <= 8192u);
            assert((uint64_t)p_sp + (uint64_t)p_he + (uint64_t)p_pl <= (uint64_t)p_cp);
            assert(p_rs <= p_cp);
            if (p_vm > p_cp) assert(p_md == 1u);
        }
        assert(kont_idwr_sparse_pager_budget_admitted(1u, 16020u, 3754u, 1024u, 0u, 4500u, 6144u, 1u) == 1);
        assert(kont_idwr_sparse_pager_budget_admitted(1u, 32802u, 4637u, 1024u, 128u, 5500u, 6144u, 1u) == 1);
        assert(kont_idwr_sparse_pager_budget_admitted(2u, 46572u, 6141u, 1024u, 128u, 6800u, 8192u, 1u) == 0);
        assert(kont_idwr_sparse_pager_budget_admitted(1u, 32802u, 4637u, 1024u, 128u, 16384u, 6144u, 1u) == 0);
        assert(kont_idwr_sparse_pager_budget_admitted(1u, 32802u, 4637u, 1024u, 128u, 5500u, 6144u, 0u) == 0);
    }

    /* 20. REQ-IDWR-20: Double-buffered Ping-Pong bytesNoCopy race freedom & bounded LFU L1 pool */
    {
        uint32_t o_ab = nondet_u32();
        uint32_t o_pp = nondet_u32();
        uint32_t o_pr = nondet_u32();
        uint32_t o_co = nondet_u32();
        uint32_t o_nc = nondet_u32();
        uint32_t o_lu = nondet_u32();
        uint32_t o_lc = nondet_u32();
        if (kont_idwr_pingpong_lfu_overlap_admitted(o_ab, o_pp, o_pr, o_co, o_nc, o_lu, o_lc)) {
            assert(o_ab <= 1u && o_pp == 2u);
            assert(o_pr < 2u && o_co < 2u && o_pr != o_co);
            assert(o_nc == 1u);
            assert(o_lc >= 64u && o_lc <= 1024u && o_lu <= o_lc);
        }
        assert(kont_idwr_pingpong_lfu_overlap_admitted(1u, 2u, 1u, 0u, 1u, 256u, 512u) == 1);
        assert(kont_idwr_pingpong_lfu_overlap_admitted(1u, 2u, 0u, 0u, 1u, 256u, 512u) == 0);
        assert(kont_idwr_pingpong_lfu_overlap_admitted(1u, 2u, 1u, 0u, 1u, 768u, 512u) == 0);
    }

    /* 21. REQ-IDWR-21: Real Metal 3 AMX zero-copy Ping-Pong VPT bank + Markov prefetch soundness */
    {
        uint32_t m_ab = nondet_u32();
        uint32_t m_gs = nondet_u32();
        uint32_t m_is = nondet_u32();
        uint32_t m_va = nondet_u32();
        uint32_t m_vs = nondet_u32();
        uint32_t m_su = nondet_u32();
        uint32_t m_sc = nondet_u32();
        uint32_t m_hp = nondet_u32();
        uint32_t m_nf = nondet_u32();
        if (kont_idwr_metal_moe_markov_admitted(m_ab, m_gs, m_is, m_va, m_vs, m_su, m_sc, m_hp, m_nf)) {
            assert(m_ab <= 1u);
            assert(m_gs < 2u && m_is < 2u && m_gs != m_is);
            assert(m_va < 2u && m_vs < 2u && m_va != m_vs);
            assert(m_sc >= (16u * 1024u * 1024u) && m_su > 0u && m_su <= m_sc);
            assert(m_hp <= 100u && m_nf == 0u);
        }
        assert(kont_idwr_metal_moe_markov_admitted(1u, 0u, 1u, 0u, 1u, 26763264u, 33554432u, 100u, 0u) == 1);
        assert(kont_idwr_metal_moe_markov_admitted(1u, 0u, 1u, 1u, 1u, 13631488u, 33554432u, 95u, 0u) == 0);
        assert(kont_idwr_metal_moe_markov_admitted(1u, 0u, 1u, 0u, 1u, 40000000u, 33554432u, 90u, 0u) == 0);
        assert(kont_idwr_metal_moe_markov_admitted(1u, 0u, 1u, 0u, 1u, 13631488u, 33554432u, 100u, 3u) == 0);
    }

    /* 22. REQ-IDWR-22: Zero-Copy Unified L1 Slab Stratum 2 + Single-CB Fused Multi-Layer AMX + Sealed Markov Journal */
    {
        uint32_t s_ab = nondet_u32();
        uint32_t s_ns = nondet_u32();
        uint32_t s_st = nondet_u32();
        uint32_t s_fl = nondet_u32();
        uint32_t s_cb = nondet_u32();
        uint32_t s_mc = nondet_u32();
        uint32_t s_su = nondet_u32();
        uint32_t s_sc = nondet_u32();
        uint32_t s_dm = nondet_u32();
        uint32_t s_sl = nondet_u32();
        if (kont_idwr_slab_fused_multilayer_admitted(s_ab, s_ns, s_st, s_fl, s_cb, s_mc, s_su, s_sc, s_dm, s_sl)) {
            assert(s_ab <= 1u);
            assert(s_ns >= 3u && s_st >= 2u && s_st < s_ns);
            assert(s_fl >= 1u && s_fl <= 64u);
            assert(s_cb >= 1u && s_cb <= s_fl);
            assert(s_mc == 0u);
            assert(s_sc >= 16u && s_su <= s_sc);
            assert(s_dm == 1u && s_sl == 1u);
        }
        assert(kont_idwr_slab_fused_multilayer_admitted(1u, 3u, 2u, 8u, 1u, 0u, 64u, 76u, 1u, 1u) == 1);
        assert(kont_idwr_slab_fused_multilayer_admitted(1u, 3u, 2u, 8u, 1u, 209715200u, 64u, 76u, 1u, 1u) == 0);
        assert(kont_idwr_slab_fused_multilayer_admitted(1u, 3u, 2u, 8u, 1u, 0u, 80u, 76u, 1u, 1u) == 0);
        assert(kont_idwr_slab_fused_multilayer_admitted(1u, 3u, 2u, 8u, 1u, 0u, 64u, 76u, 0u, 0u) == 0);
    }

    /* 23. REQ-IDWR-23: Full-Depth 30L/41L Double-Banked Sliding-Window Zero-Copy Slab Soundness */
    {
        uint32_t w_ab = nondet_u32();
        uint32_t w_tl = nondet_u32();
        uint32_t w_wl = nondet_u32();
        uint32_t w_gb = nondet_u32();
        uint32_t w_ib = nondet_u32();
        uint32_t w_es = nondet_u32();
        uint32_t w_hs = nondet_u32();
        uint32_t w_cb = nondet_u32();
        uint32_t w_rs = nondet_u32();
        uint32_t w_bd = nondet_u32();
        uint32_t w_nf = nondet_u32();
        if (kont_idwr_full_depth_sliding_window_admitted(w_ab, w_tl, w_wl, w_gb, w_ib, w_es, w_hs, w_cb, w_rs, w_bd, w_nf)) {
            assert(w_ab <= 1u);
            assert(w_tl >= 8u && w_tl <= 64u && w_wl >= 1u && w_wl <= w_tl);
            assert(w_gb < 2u && w_ib < 2u && w_gb != w_ib);
            assert(w_hs > 0u && w_es > 0u && w_es <= w_hs);
            assert(w_cb >= 1u && w_cb <= (w_tl + w_wl - 1u) / w_wl);
            assert(w_bd >= 512u && w_bd <= 6144u && w_rs <= w_bd && w_nf == 0u);
        }
        assert(kont_idwr_full_depth_sliding_window_admitted(1u, 30u, 5u, 0u, 1u, 40u, 40u, 6u, 620u, 6144u, 0u) == 1);
        assert(kont_idwr_full_depth_sliding_window_admitted(1u, 41u, 8u, 1u, 0u, 64u, 78u, 6u, 720u, 6144u, 0u) == 1);
        assert(kont_idwr_full_depth_sliding_window_admitted(1u, 30u, 5u, 1u, 1u, 40u, 40u, 6u, 620u, 6144u, 0u) == 0);
        assert(kont_idwr_full_depth_sliding_window_admitted(1u, 30u, 5u, 0u, 1u, 48u, 40u, 6u, 620u, 6144u, 0u) == 0);
        assert(kont_idwr_full_depth_sliding_window_admitted(1u, 30u, 5u, 0u, 1u, 40u, 40u, 30u, 620u, 6144u, 0u) == 0);
    }

    /* 24. REQ-IDWR-24: True 2-OS-Process TCP fast-rpc Single-Active-Big-MoE Hot-Swap Soundness */
    {
        uint32_t d_cg = nondet_u32();
        uint32_t d_ab = nondet_u32();
        uint32_t d_pu = nondet_u32();
        uint32_t d_op = nondet_u32();
        uint32_t d_sq = nondet_u32();
        uint32_t d_st = nondet_u32();
        uint32_t d_rs = nondet_u32();
        uint32_t d_bd = nondet_u32();
        uint32_t d_nf = nondet_u32();
        if (kont_idwr_remote_moe_hotswap_admitted(d_cg, d_ab, d_pu, d_op, d_sq, d_st, d_rs, d_bd, d_nf)) {
            assert(d_cg == 0u && d_ab <= 1u && d_pu == 1u);
            assert(d_op >= 17u && d_op <= 20u && d_sq == 1u && d_st == 1u);
            assert(d_bd >= 512u && d_bd <= 6144u && d_rs <= d_bd && d_nf == 0u);
        }
        assert(kont_idwr_remote_moe_hotswap_admitted(0u, 1u, 1u, 18u, 1u, 1u, 1298u, 6144u, 0u) == 1);
        assert(kont_idwr_remote_moe_hotswap_admitted(2100u, 1u, 1u, 18u, 1u, 1u, 1298u, 6144u, 0u) == 0);
        assert(kont_idwr_remote_moe_hotswap_admitted(0u, 1u, 0u, 18u, 1u, 1u, 2400u, 6144u, 0u) == 0);
        assert(kont_idwr_remote_moe_hotswap_admitted(0u, 1u, 1u, 17u, 0u, 1u, 1298u, 6144u, 0u) == 0);
    }

    /* 25. REQ-IDWR-25: Direct mmap(MAP_ANON)/munmap Instant VM Reclaim & Pressure-Adaptive Routing */
    {
        uint32_t v_ma = nondet_u32();
        uint32_t v_rb = nondet_u32();
        uint32_t v_ra = nondet_u32();
        uint32_t v_mr = nondet_u32();
        uint32_t v_dp = nondet_u32();
        uint32_t v_cm = nondet_u32();
        uint32_t v_cs = nondet_u32();
        uint32_t v_ab = nondet_u32();
        uint32_t v_cg = nondet_u32();
        uint32_t v_nf = nondet_u32();
        if (kont_idwr_vm_reclaim_adaptive_route_admitted(v_ma, v_rb, v_ra, v_mr, v_dp, v_cm, v_cs, v_ab, v_cg, v_nf)) {
            assert(v_ma == 1u && v_ra <= v_rb && (v_rb - v_ra) >= v_mr);
            assert(v_dp <= 1u && v_cm <= 1u);
            if (v_dp == 1u) assert(v_cm == 0u && v_cs <= 320u);
            assert(v_cs >= 128u && v_cs <= 1024u && v_ab <= 1u && v_cg == 0u && v_nf == 0u);
        }
        assert(kont_idwr_vm_reclaim_adaptive_route_admitted(1u, 1054u, 290u, 400u, 0u, 1u, 600u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_vm_reclaim_adaptive_route_admitted(1u, 880u, 295u, 400u, 1u, 0u, 288u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_vm_reclaim_adaptive_route_admitted(0u, 1054u, 290u, 400u, 0u, 1u, 600u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_vm_reclaim_adaptive_route_admitted(1u, 1054u, 1050u, 400u, 0u, 1u, 600u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_vm_reclaim_adaptive_route_admitted(1u, 1054u, 290u, 400u, 1u, 1u, 832u, 1u, 0u, 0u) == 0);
    }

    /* 26. REQ-IDWR-26: Real Darwin Mach/sysctl Kernel Memory Pressure Governor Soundness */
    {
        uint32_t g_tr = nondet_u32();
        uint32_t g_av = nondet_u32();
        uint32_t g_kp = nondet_u32();
        uint32_t g_mh = nondet_u32();
        uint32_t g_th = nondet_u32();
        uint32_t g_cm = nondet_u32();
        uint32_t g_cs = nondet_u32();
        uint32_t g_ab = nondet_u32();
        uint32_t g_nf = nondet_u32();
        if (kont_idwr_kernel_pressure_governor_admitted(g_tr, g_av, g_kp, g_mh, g_th, g_cm, g_cs, g_ab, g_nf)) {
            assert(g_tr >= 8192u && g_av <= g_tr);
            assert(g_kp == 1u || g_kp == 2u || g_kp == 4u);
            assert(g_mh >= 4096u && g_mh <= 16384u);
            if (g_kp >= 2u || g_av < g_mh) assert(g_th == 1u);
            if (g_th == 1u) assert(g_cm == 0u && g_cs <= 320u);
            else assert((uint64_t)g_cs + (uint64_t)g_mh <= (uint64_t)g_av);
            assert(g_ab <= 1u && g_nf == 0u);
        }
        assert(kont_idwr_kernel_pressure_governor_admitted(32768u, 14000u, 1u, 6144u, 0u, 1u, 832u, 1u, 0u) == 1);
        assert(kont_idwr_kernel_pressure_governor_admitted(32768u, 5000u, 2u, 6144u, 1u, 0u, 288u, 1u, 0u) == 1);
        assert(kont_idwr_kernel_pressure_governor_admitted(32768u, 10000u, 2u, 6144u, 0u, 1u, 600u, 1u, 0u) == 0);
        assert(kont_idwr_kernel_pressure_governor_admitted(32768u, 4500u, 2u, 6144u, 1u, 0u, 600u, 1u, 0u) == 0);
        assert(kont_idwr_kernel_pressure_governor_admitted(32768u, 6500u, 1u, 6144u, 0u, 1u, 832u, 1u, 0u) == 0);
    }

    /* 27. REQ-IDWR-27: Unified 5-Stage 2-OS-Process OpenJev + Governor + Cold PLE + 30L/40L E2E Soundness */
    {
        uint32_t e_ab = nondet_u32();
        uint32_t e_cg = nondet_u32();
        uint32_t e_oj = nondet_u32();
        uint32_t e_pr = nondet_u32();
        uint32_t e_po = nondet_u32();
        uint32_t e_pb = nondet_u32();
        uint32_t e_ml = nondet_u32();
        uint32_t e_nf = nondet_u32();
        uint32_t e_gv = nondet_u32();
        uint32_t e_rs = nondet_u32();
        uint32_t e_bd = nondet_u32();
        if (kont_idwr_unified_e2e_pipeline_admitted(e_ab, e_cg, e_oj, e_pr, e_po, e_pb, e_ml, e_nf, e_gv, e_rs, e_bd)) {
            assert(e_ab <= 1u && e_cg == 0u && e_oj == 1u);
            assert(e_pr <= 1u);
            if (e_pr == 1u) assert(e_po == 1u && e_pb >= 64u && e_pb <= 4096u);
            assert(e_ml >= 30u && e_ml <= 64u && e_nf == 0u && e_gv == 1u);
            assert(e_bd >= 512u && e_bd <= 6144u && e_rs <= e_bd);
        }
        assert(kont_idwr_unified_e2e_pipeline_admitted(1u, 0u, 1u, 0u, 0u, 0u, 30u, 0u, 1u, 1056u, 6144u) == 1);
        assert(kont_idwr_unified_e2e_pipeline_admitted(1u, 0u, 1u, 1u, 1u, 256u, 40u, 0u, 1u, 812u, 6144u) == 1);
        assert(kont_idwr_unified_e2e_pipeline_admitted(1u, 0u, 0u, 1u, 1u, 256u, 40u, 0u, 1u, 812u, 6144u) == 0);
        assert(kont_idwr_unified_e2e_pipeline_admitted(1u, 0u, 1u, 1u, 0u, 0u, 40u, 0u, 1u, 812u, 6144u) == 0);
        assert(kont_idwr_unified_e2e_pipeline_admitted(1u, 0u, 1u, 1u, 1u, 256u, 40u, 0u, 0u, 812u, 6144u) == 0);
    }

    /* 28. REQ-IDWR-28: Epistemic Epoch-Amortized Multi-Token Burst Decode Soundness */
    {
        uint32_t b_et = nondet_u32();
        uint32_t b_tg = nondet_u32();
        uint32_t b_oj = nondet_u32();
        uint32_t b_ab = nondet_u32();
        uint32_t b_cg = nondet_u32();
        uint32_t b_pr = nondet_u32();
        uint32_t b_pl = nondet_u32();
        uint32_t b_po = nondet_u32();
        uint32_t b_gc = nondet_u32();
        uint32_t b_nf = nondet_u32();
        uint32_t b_rs = nondet_u32();
        uint32_t b_bd = nondet_u32();
        if (kont_idwr_epoch_burst_decode_admitted(b_et, b_tg, b_oj, b_ab, b_cg, b_pr, b_pl, b_po, b_gc, b_nf, b_rs, b_bd)) {
            assert(b_et >= 1u && b_et <= 64u && b_tg >= 1u && b_tg <= b_et);
            assert(b_oj == 1u && b_ab <= 1u && b_cg == 0u && b_pr <= 1u);
            if (b_pr == 1u) assert(b_pl == b_tg && b_po == 1u);
            assert(b_gc >= 1u && b_nf == 0u && b_bd >= 512u && b_bd <= 6144u && b_rs <= b_bd);
        }
        assert(kont_idwr_epoch_burst_decode_admitted(32u, 32u, 1u, 1u, 0u, 1u, 32u, 1u, 8u, 0u, 812u, 6144u) == 1);
        assert(kont_idwr_epoch_burst_decode_admitted(16u, 16u, 1u, 1u, 0u, 0u, 0u, 0u, 4u, 0u, 1056u, 6144u) == 1);
        assert(kont_idwr_epoch_burst_decode_admitted(16u, 16u, 16u, 1u, 0u, 1u, 16u, 1u, 4u, 0u, 812u, 6144u) == 0);
        assert(kont_idwr_epoch_burst_decode_admitted(16u, 16u, 1u, 1u, 0u, 1u, 1u, 1u, 4u, 0u, 812u, 6144u) == 0);
        assert(kont_idwr_epoch_burst_decode_admitted(16u, 16u, 1u, 1u, 0u, 1u, 16u, 1u, 0u, 0u, 812u, 6144u) == 0);
    }

    /* 29. REQ-IDWR-29: Mid-Burst Preemption & Lossless Continuation Handoff Soundness */
    {
        uint32_t h_tt = nondet_u32();
        uint32_t h_e1 = nondet_u32();
        uint32_t h_e2 = nondet_u32();
        uint32_t h_es = nondet_u32();
        uint32_t h_cm = nondet_u32();
        uint32_t h_m1 = nondet_u32();
        uint32_t h_m2 = nondet_u32();
        uint32_t h_s2 = nondet_u32();
        uint32_t h_rc = nondet_u32();
        uint32_t h_cg = nondet_u32();
        uint32_t h_ab = nondet_u32();
        uint32_t h_nf = nondet_u32();
        if (kont_idwr_preemptible_handoff_admitted(h_tt, h_e1, h_e2, h_es, h_cm, h_m1, h_m2, h_s2, h_rc, h_cg, h_ab, h_nf)) {
            assert(h_tt >= 2u && h_tt <= 128u && h_e1 >= 1u);
            assert((uint64_t)h_e1 + (uint64_t)h_e2 == (uint64_t)h_tt);
            assert(h_cg == 0u && h_ab <= 1u && h_nf == 0u);
            if (h_es == 1u) {
                assert(h_e2 >= 1u && h_cm == 1u && h_m1 == 1u && h_m2 == 0u && h_s2 <= 320u && h_rc >= 200u);
            } else {
                assert(h_e2 == 0u);
            }
        }
        assert(kont_idwr_preemptible_handoff_admitted(32u, 32u, 0u, 0u, 1u, 1u, 1u, 600u, 0u, 0u, 1u, 0u) == 1);
        assert(kont_idwr_preemptible_handoff_admitted(12u, 4u, 8u, 1u, 1u, 1u, 0u, 256u, 340u, 0u, 1u, 0u) == 1);
        assert(kont_idwr_preemptible_handoff_admitted(12u, 4u, 6u, 1u, 1u, 1u, 0u, 256u, 340u, 0u, 1u, 0u) == 0);
        assert(kont_idwr_preemptible_handoff_admitted(12u, 4u, 8u, 1u, 0u, 1u, 0u, 256u, 340u, 0u, 1u, 0u) == 0);
        assert(kont_idwr_preemptible_handoff_admitted(12u, 4u, 8u, 1u, 1u, 1u, 1u, 600u, 0u, 0u, 1u, 0u) == 0);
    }

    /* 30. REQ-IDWR-30: Delimited-Continuation Algebraic Inference Control Plane Soundness */
    {
        uint32_t d_np = nondet_u32();
        uint32_t d_os = nondet_u32();
        uint32_t d_mp = nondet_u32();
        uint32_t d_fb = nondet_u32();
        uint32_t d_ab = nondet_u32();
        uint32_t d_pa = nondet_u32();
        uint32_t d_pr = nondet_u32();
        uint32_t d_cb = nondet_u32();
        uint32_t d_cg = nondet_u32();
        uint32_t d_nf = nondet_u32();
        if (kont_idwr_delimited_control_admitted(d_np, d_os, d_mp, d_fb, d_ab, d_pa, d_pr, d_cb, d_cg, d_nf)) {
            assert(d_np == 1u && d_os >= 1u && d_mp == 1u && d_fb >= 2u && d_fb <= 8u);
            assert(d_ab <= 1u && d_pa == 0u && d_pr >= 300u && d_cb == 1u && d_cg == 0u && d_nf == 0u);
        }
        assert(kont_idwr_delimited_control_admitted(1u, 2u, 1u, 2u, 1u, 0u, 520u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_delimited_control_admitted(1u, 3u, 1u, 3u, 1u, 0u, 768u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_delimited_control_admitted(1u, 2u, 1u, 2u, 2u, 0u, 520u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_delimited_control_admitted(1u, 2u, 1u, 2u, 1u, 1u, 0u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_delimited_control_admitted(1u, 2u, 1u, 2u, 1u, 0u, 520u, 0u, 0u, 0u) == 0);
    }

    /* 31. REQ-IDWR-31: Worker SIGKILL Crash-Resilient Continuation & Entropy-Pruned Search */
    {
        uint32_t r_ci = nondet_u32();
        uint32_t r_cr = nondet_u32();
        uint32_t r_ok = nondet_u32();
        uint32_t r_be = nondet_u32();
        uint32_t r_bp = nondet_u32();
        uint32_t r_ts = nondet_u32();
        uint32_t r_ab = nondet_u32();
        uint32_t r_cg = nondet_u32();
        uint32_t r_nf = nondet_u32();
        if (kont_idwr_resilient_pruned_continuation_admitted(r_ci, r_cr, r_ok, r_be, r_bp, r_ts, r_ab, r_cg, r_nf)) {
            assert(r_ci >= 1u && r_ci <= 8u && r_cr == r_ci && r_ok == 1u);
            assert(r_be >= 3u && r_be <= 16u && r_bp >= 1u && r_bp < r_be && r_ts >= 4u);
            assert(r_ab <= 1u && r_cg == 0u && r_nf == 0u);
        }
        assert(kont_idwr_resilient_pruned_continuation_admitted(1u, 1u, 1u, 3u, 1u, 12u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_resilient_pruned_continuation_admitted(2u, 2u, 1u, 5u, 2u, 24u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_resilient_pruned_continuation_admitted(1u, 0u, 0u, 3u, 1u, 12u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_resilient_pruned_continuation_admitted(1u, 1u, 1u, 3u, 3u, 36u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_resilient_pruned_continuation_admitted(1u, 1u, 1u, 3u, 1u, 0u, 1u, 0u, 0u) == 0);
    }

    /* 32. REQ-IDWR-32: Cross-Process FNV-1a Portable Continuation Checkpoint & Zero-RAM Hibernation */
    {
        uint32_t c_sv = nondet_u32();
        uint32_t c_tr = nondet_u32();
        uint32_t c_he = nondet_u32();
        uint32_t c_hr = nondet_u32();
        uint32_t c_np = nondet_u32();
        uint32_t c_cm = nondet_u32();
        uint32_t c_tt = nondet_u32();
        uint32_t c_p1 = nondet_u32();
        uint32_t c_p2 = nondet_u32();
        uint32_t c_ab = nondet_u32();
        uint32_t c_cg = nondet_u32();
        uint32_t c_nf = nondet_u32();
        if (kont_idwr_portable_continuation_ckpt_admitted(c_sv, c_tr, c_he, c_hr, c_np, c_cm, c_tt, c_p1, c_p2, c_ab, c_cg, c_nf)) {
            assert(c_sv == 1u && c_tr == 1u && c_he == 1u && c_hr == 0u);
            assert(c_np == 1u && c_cm == 1u && (uint64_t)c_p1 + (uint64_t)c_p2 == (uint64_t)c_tt);
            assert(c_ab <= 1u && c_cg == 0u && c_nf == 0u);
        }
        assert(kont_idwr_portable_continuation_ckpt_admitted(1u, 1u, 1u, 0u, 1u, 1u, 32u, 16u, 16u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_portable_continuation_ckpt_admitted(1u, 1u, 1u, 0u, 1u, 1u, 24u, 8u, 16u, 1u, 0u, 0u) == 1);
        assert(kont_idwr_portable_continuation_ckpt_admitted(1u, 0u, 1u, 0u, 1u, 1u, 32u, 16u, 16u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_portable_continuation_ckpt_admitted(1u, 1u, 0u, 800u, 1u, 1u, 32u, 16u, 16u, 1u, 0u, 0u) == 0);
        assert(kont_idwr_portable_continuation_ckpt_admitted(1u, 1u, 1u, 0u, 1u, 1u, 32u, 16u, 12u, 1u, 0u, 0u) == 0);
    }

    /* 33. REQ-IDWR-33: Unified Server.delimited-control Desktop CLI Lifecycle */
    {
        uint32_t u_ce = nondet_u32(), u_fk = nondet_u32(), u_pk = nondet_u32();
        uint32_t u_hb = nondet_u32(), u_rs = nondet_u32(), u_ab = nondet_u32();
        uint32_t u_cg = nondet_u32(), u_ez = nondet_u32(), u_nf = nondet_u32();
        if (kont_idwr_desktop_cli_session_admitted(u_ce, u_fk, u_pk, u_hb, u_rs, u_ab, u_cg, u_ez, u_nf)) {
            assert(u_ce >= 5u && u_ce <= 256u && u_fk == 1u && u_pk == 1u);
            assert(u_hb == 1u && u_rs == 1u && u_ab <= 1u && u_cg == 0u && u_ez == 1u && u_nf == 0u);
        }
        assert(kont_idwr_desktop_cli_session_admitted(7u, 1u, 1u, 1u, 1u, 1u, 0u, 1u, 0u) == 1);
        assert(kont_idwr_desktop_cli_session_admitted(7u, 0u, 1u, 1u, 1u, 1u, 0u, 1u, 0u) == 0);
        assert(kont_idwr_desktop_cli_session_admitted(7u, 1u, 1u, 1u, 0u, 1u, 0u, 1u, 0u) == 0);
        assert(kont_idwr_desktop_cli_session_admitted(7u, 1u, 1u, 1u, 1u, 1u, 0u, 0u, 0u) == 0);
    }

    return 0;
}

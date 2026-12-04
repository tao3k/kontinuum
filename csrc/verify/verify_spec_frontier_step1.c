/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0071 Step 1 (Stage XXI-1): Adversarial 0-ULP Regression & Conformance
 * Oracle for Unified SpecFrontier, Compact Identity-Prefix Looped Layout,
 * and Stride-S Sparse Hybrid-SSM Ring Replay (`verify_spec_frontier_step1.c`).
 *
 * Verifies every defect caught by `Step1SpecFrontierLayoutAndSparseRing.lean`
 * and `step1_frontier_sparse_ssm.qnt` (18 Apalache VCs, 9 mutants):
 *   1. SpecFrontier forest causality & cross-request parent rejection.
 *   2. Compact `[Prelude|Core0|Coda|Core1..]` slot counts (T=1 -> 4, T=3 -> 8 vs 10)
 *      + live-engine fail-closed `kont_model_set_loop_passes(4) == 0`.
 *   3. BUG A regression: read-only decoupled-SSM (`ssm_decoupled_pool=1`)
 *      `kont_engine_spec_tree_parent_verify_step` where a MAX-DEPTH LEAF wins
 *      (`is_tail == 1`) MUST copy `spec_ssm_ring[winning_node]` into
 *      `seq->ssm_slot_id` and match serial `B=1` post-commit logits `memcmp == 0`!
 *   4. Stride-S=4 sparse SSM checkpointing + mismatch replay `memcmp == 0`
 *      across EVERY mismatch position `k = 0..7` and `tpb=4` block boundary.
 *   5. Heterogeneous multi-request (`L=5, L=8`, `S=4`) coalesced wave sparse
 *      `ckpt_base` disjointness & single-batch coalesced replay `memcmp == 0`.
 */

#include "kont_internal.h"
#include "kont_abi_spec_frontier.h"
#include "kont_abi_spec_tree.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int check_frontier_topology(void) {
    kont_spec_frontier_t f;
    kont_spec_frontier_init(&f, 4u);
    if (kont_spec_frontier_add_node(&f, -1, 0u, 10u, 1, 0u, 3u) != 0) return 0;
    if (kont_spec_frontier_add_node(&f, 0, 0u, 11u, 2, 0u, 3u) != 1) return 0;
    if (kont_spec_frontier_add_node(&f, -1, 1u, 5u, 3, 1u, 1u) != 2) return 0;
    /* Reject cross-request parent edge (req 1 pointing to req 0 node 0). */
    if (kont_spec_frontier_add_node(&f, 0, 1u, 11u, 4, 0u, 1u) != -1) return 0;
    /* Reject forward/self parent edge. */
    if (kont_spec_frontier_add_node(&f, 3, 1u, 6u, 5, 0u, 1u) != -1) return 0;
    /* Reject non-contiguous pos edge. */
    if (kont_spec_frontier_add_node(&f, 2, 1u, 9u, 6, 0u, 1u) != -1) return 0;
    /* Valid sibling branch on req 0 (sets is_tree = 1). */
    if (kont_spec_frontier_add_node(&f, 0, 0u, 11u, 7, 0u, 3u) != 3) return 0;
    if (!f.is_tree || !kont_spec_frontier_finalize(&f)) return 0;
    if (f.n_nodes != 4u || f.max_depth != 1u || f.n_reqs != 2u) return 0;
    return 1;
}

static int check_bug_a_decoupled_tree_max_depth_leaf(const char *bk) {
    const uint32_t V = 64u, tpb = 4u;
    kont_model_t *m_ref  = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 2u, 64u, 64u, 4u, "SSSA", 0u, 0u, 0u, 0u, V, tpb, 4101ULL);
    kont_model_t *m_tree = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 2u, 64u, 64u, 4u, "SSSA", 0u, 0u, 0u, 0u, V, tpb, 4101ULL);
    if (!m_ref || !m_tree) { kont_model_destroy(m_ref); kont_model_destroy(m_tree); return 0; }
    int ok = (kont_model_set_ssm_pool_config(m_ref, 0u, 1u) == 0 &&
              kont_model_set_ssm_pool_config(m_tree, 0u, 1u) == 0);
    kont_arena_t *a_ref  = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_ref)) : NULL;
    kont_arena_t *a_tree = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_tree)) : NULL;
    if (!a_ref || !a_tree ||
        kont_arena_attach_ssm_pool(a_ref, 4u, kont_model_ssm_pool_slot_bytes(m_ref)) != 0 ||
        kont_arena_attach_ssm_pool(a_tree, 4u, kont_model_ssm_pool_slot_bytes(m_tree)) != 0) ok = 0;
    kont_engine_t *e_ref  = ok ? kont_engine_create(bk, m_ref, a_ref, 16u, 64u) : NULL;
    kont_engine_t *e_tree = ok ? kont_engine_create(bk, m_tree, a_tree, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_r = ok ? kont_batch_ctx_create(m_ref, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_t = ok ? kont_batch_ctx_create(m_tree, 16u, 64u) : NULL;
    if (!e_ref || !e_tree || !bc_r || !bc_t) ok = 0;

    if (ok) {
        kont_seq_t *sr = kont_seq_create(a_ref, 16u);
        kont_seq_t *st = kont_seq_create(a_tree, 16u);
        const int32_t prompt[3] = {3, 11, 27};
        kont_batch_reset(bc_r); kont_batch_reset(bc_t);
        for (uint32_t i = 0u; i < 3u; ++i) {
            kont_batch_push(bc_r, sr, i, prompt[i], NULL);
            kont_batch_push(bc_t, st, i, prompt[i], NULL);
        }
        if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 3 ||
            kont_engine_batch_exec(e_tree, bc_t, 1, 1) != 3) ok = 0;
        int32_t root_tok = kont_batch_result_token(bc_r, 2u);
        int32_t oracle[5] = {0};
        int32_t cur = root_tok;
        for (uint32_t s = 0u; ok && s < 4u; ++s) {
            kont_batch_reset(bc_r);
            kont_batch_push(bc_r, sr, 3u + s, cur, NULL);
            if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 1) { ok = 0; break; }
            cur = kont_batch_result_token(bc_r, 0u);
            oracle[s] = cur;
        }
        /* Build 2-branch tree whose branch 1 matches ALL 3 oracle tokens down to MAX-DEPTH LEAF! */
        int32_t wrong0 = (oracle[0] + 1) % (int32_t)V;
        int32_t ntok[7] = { root_tok, wrong0, (wrong0 + 1) % (int32_t)V, (wrong0 + 2) % (int32_t)V,
                            oracle[0], oracle[1], oracle[2] };
        int32_t npar[7] = { -1, 0, 1, 2, 0, 4, 5 };
        int32_t acc_toks[8] = {0};
        int32_t win_node = -1;
        uint32_t lin_acc = 0u;
        if (ok) {
            int32_t n_acc = kont_engine_spec_tree_parent_verify_step(
                e_tree, bc_t, st, 3u, ntok, npar, 7u, NULL, 1, acc_toks, &win_node, &lin_acc);
            if (n_acc != 4 || win_node != 6 || lin_acc != 1u ||
                memcmp(acc_toks, oracle, 4u * sizeof(int32_t)) != 0) ok = 0;
        }
        /* Critical BUG A check: follow-up token at pos=7 MUST match serial logits bit-for-bit! */
        if (ok) {
            kont_batch_reset(bc_r); kont_batch_reset(bc_t);
            kont_batch_push(bc_r, sr, 7u, oracle[3], NULL);
            kont_batch_push(bc_t, st, 7u, oracle[3], NULL);
            if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 1 ||
                kont_engine_batch_exec(e_tree, bc_t, 1, 1) != 1) ok = 0;
            const uint64_t hr = kont_engine_batch_logits_fnv64(e_ref, 0u);
            const uint64_t ht = kont_engine_batch_logits_fnv64(e_tree, 0u);
            const int32_t  tr = kont_batch_result_token(bc_r, 0u);
            const int32_t  tt = kont_batch_result_token(bc_t, 0u);
            if (hr == 0ULL || hr != ht || tr != tt) {
                fprintf(stderr, "verify_spec_frontier: BUG A regression (stale decoupled SSM after leaf win, %s hr=%llx ht=%llx tr=%d tt=%d)\n",
                        bk, (unsigned long long)hr, (unsigned long long)ht, tr, tt);
                ok = 0;
            }
        }
        kont_seq_release_all(sr); kont_seq_release_all(st);
        if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
                   kont_arena_live_blocks(a_tree) != 0u || kont_arena_ssm_live_slots(a_tree) != 0u)) ok = 0;
    }
    kont_batch_ctx_destroy(bc_r); kont_batch_ctx_destroy(bc_t);
    kont_engine_destroy(e_ref); kont_engine_destroy(e_tree);
    kont_arena_destroy(a_ref); kont_arena_destroy(a_tree);
    kont_model_destroy(m_ref); kont_model_destroy(m_tree);
    return ok;
}

static int check_sparse_s4_replay_and_live_pass_guard(const char *bk) {
    const uint32_t V = 64u, tpb = 4u;
    kont_model_t *m_ref  = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 2u, 64u, 64u, 4u, "SSSA", 0u, 0u, 0u, 0u, V, tpb, 5201ULL);
    kont_model_t *m_spec = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 2u, 64u, 64u, 4u, "SSSA", 0u, 0u, 0u, 0u, V, tpb, 5201ULL);
    if (!m_ref || !m_spec) { kont_model_destroy(m_ref); kont_model_destroy(m_spec); return 0; }
    int ok = 1;
    /* Verify compact alloc_passes=2 vs max_passes=4 (4 + 1*2 = 6 slots, NOT 10!). */
    if (!kont_model_attach_synthetic_looped_adapter(m_ref, 1u, 3u, 4u, 2u, 8u, 8u, 4u, 8.0f, 1u, 0.2f, 1, 6101ULL) ||
        !kont_model_attach_synthetic_looped_adapter(m_spec, 1u, 3u, 4u, 2u, 8u, 8u, 4u, 8.0f, 1u, 0.2f, 1, 6101ULL)) ok = 0;
    if (ok && kont_model_logical_cache_slots(m_spec) != 6u) ok = 0;
    if (ok && (kont_model_set_ssm_pool_config(m_ref, 0u, 1u) != 0 ||
               kont_model_set_ssm_pool_config(m_spec, 0u, 1u) != 0)) ok = 0;

    kont_arena_t *a_ref  = ok ? kont_arena_create(32u, kont_model_kv_block_bytes(m_ref)) : NULL;
    kont_arena_t *a_spec = ok ? kont_arena_create(32u, kont_model_kv_block_bytes(m_spec)) : NULL;
    if (!a_ref || !a_spec ||
        kont_arena_attach_ssm_pool(a_ref, 8u, kont_model_ssm_pool_slot_bytes(m_ref)) != 0 ||
        kont_arena_attach_ssm_pool(a_spec, 8u, kont_model_ssm_pool_slot_bytes(m_spec)) != 0) ok = 0;
    kont_engine_t *e_ref  = ok ? kont_engine_create(bk, m_ref, a_ref, 32u, 64u) : NULL;
    kont_engine_t *e_spec = ok ? kont_engine_create(bk, m_spec, a_spec, 32u, 64u) : NULL;
    kont_batch_ctx_t *bc_r = ok ? kont_batch_ctx_create(m_ref, 32u, 64u) : NULL;
    kont_batch_ctx_t *bc_s = ok ? kont_batch_ctx_create(m_spec, 32u, 64u) : NULL;
    if (!e_ref || !e_spec || !bc_r || !bc_s) ok = 0;

    /* Live-engine fail-closed guard: escalating 2 -> 3 MUST fail while e_spec is alive! */
    if (ok && kont_model_set_loop_passes(m_spec, 3u) != 0) ok = 0;
    /* Down-switching 2 -> 1 -> 2 MUST succeed in O(1)! */
    if (ok && (!kont_model_set_loop_passes(m_spec, 1u) || !kont_model_set_loop_passes(m_spec, 2u))) ok = 0;

    /* Exhaustive mismatch index k = 0..7 for W=7 (L=8, S=4 -> ONLY 2 checkpoints!) */
    for (uint32_t force_k = 0u; ok && force_k <= 7u; ++force_k) {
        kont_seq_t *sr = kont_seq_create(a_ref, 16u);
        kont_seq_t *ss = kont_seq_create(a_spec, 16u);
        const int32_t pr[2] = {5, 19};
        kont_batch_reset(bc_r); kont_batch_reset(bc_s);
        for (uint32_t i = 0u; i < 2u; ++i) {
            kont_batch_push(bc_r, sr, i, pr[i], NULL);
            kont_batch_push(bc_s, ss, i, pr[i], NULL);
        }
        if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 2 ||
            kont_engine_batch_exec(e_spec, bc_s, 1, 1) != 2) { ok = 0; break; }
        int32_t tok0 = kont_batch_result_token(bc_r, 1u);
        int32_t oracle[10] = {0};
        int32_t cur = tok0;
        for (uint32_t s = 0u; s <= force_k + 1u; ++s) {
            kont_batch_reset(bc_r);
            kont_batch_push(bc_r, sr, 2u + s, cur, NULL);
            if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 1) { ok = 0; break; }
            cur = kont_batch_result_token(bc_r, 0u);
            oracle[s] = cur;
        }
        int32_t drafts[7];
        for (uint32_t j = 0u; j < 7u; ++j) {
            drafts[j] = (j < force_k) ? oracle[j] : ((oracle[force_k] + 1 + (int32_t)j) % (int32_t)V);
        }
        int32_t out_acc[8] = {0};
        int32_t got = kont_engine_spec_verify_step(e_spec, bc_s, ss, 2u, tok0, drafts, 7u, NULL, 1, out_acc);
        if (got != (int32_t)(force_k + 1u) ||
            memcmp(out_acc, oracle, (size_t)got * sizeof(int32_t)) != 0) {
            fprintf(stderr, "verify_spec_frontier: sparse S=4 acc mismatch at force_k=%u got=%d (%s)\n", force_k, got, bk);
            ok = 0;
        }
        /* Verify follow-up token & full FP32 logits are bit-exact vs serial B=1! */
        if (ok) {
            kont_batch_reset(bc_s);
            kont_batch_push(bc_s, ss, 2u + (uint32_t)got, oracle[force_k], NULL);
            if (kont_engine_batch_exec(e_spec, bc_s, 1, 1) != 1) ok = 0;
            const uint64_t hr = kont_engine_batch_logits_fnv64(e_ref, 0u);
            const uint64_t hs = kont_engine_batch_logits_fnv64(e_spec, 0u);
            if (hr == 0ULL || hr != hs ||
                kont_batch_result_token(bc_r, 0u) != kont_batch_result_token(bc_s, 0u)) {
                fprintf(stderr, "verify_spec_frontier: sparse S=4 logits drift at force_k=%u (%s hr=%llx hs=%llx)\n",
                        force_k, bk, (unsigned long long)hr, (unsigned long long)hs);
                ok = 0;
            }
        }
        kont_seq_release_all(sr); kont_seq_release_all(ss);
    }

    /* Heterogeneous multi-request wave (L=5, L=8, S=4 -> ckpt_base=[0, 1], total=3!) with coalesced replay */
    if (ok) {
        kont_seq_t *sr0 = kont_seq_create(a_ref, 16u), *sr1 = kont_seq_create(a_ref, 16u);
        kont_seq_t *ss0 = kont_seq_create(a_spec, 16u), *ss1 = kont_seq_create(a_spec, 16u);
        int32_t p0[2] = {2, 9}, p1[2] = {13, 21};
        kont_batch_reset(bc_r); kont_batch_reset(bc_s);
        for (uint32_t i = 0u; i < 2u; ++i) {
            kont_batch_push(bc_r, sr0, i, p0[i], NULL); kont_batch_push(bc_r, sr1, i, p1[i], NULL);
            kont_batch_push(bc_s, ss0, i, p0[i], NULL); kont_batch_push(bc_s, ss1, i, p1[i], NULL);
        }
        if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 4 ||
            kont_engine_batch_exec(e_spec, bc_s, 1, 1) != 4) ok = 0;
        int32_t t0 = kont_batch_result_token(bc_r, 2u), t1 = kont_batch_result_token(bc_r, 3u);
        int32_t o0[6] = {0}, o1[8] = {0};
        int32_t c0 = t0, c1 = t1;
        for (uint32_t s = 0u; ok && s < 4u; ++s) {
            kont_batch_reset(bc_r); kont_batch_push(bc_r, sr0, 2u + s, c0, NULL);
            if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 1) ok = 0;
            c0 = kont_batch_result_token(bc_r, 0u); o0[s] = c0;
        }
        for (uint32_t s = 0u; ok && s < 7u; ++s) {
            kont_batch_reset(bc_r); kont_batch_push(bc_r, sr1, 2u + s, c1, NULL);
            if (kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 1) ok = 0;
            c1 = kont_batch_result_token(bc_r, 0u); o1[s] = c1;
        }
        /* Req 0 (L=5, w=4): mismatch at k=2 (replay 2); Req 1 (L=8, w=7): mismatch at k=5 (anchor=4, replay 1). */
        int32_t dr0[4] = { o0[0], o0[1], (o0[2] + 3) % (int32_t)V, 0 };
        int32_t dr1[7] = { o1[0], o1[1], o1[2], o1[3], o1[4], (o1[5] + 5) % (int32_t)V, 0 };
        kont_spec_wave_t *w = kont_spec_wave_create(4u, 7u);
        int32_t out_t[16] = {0}; uint32_t out_c[2] = {0};
        if (!w || kont_spec_wave_push(w, ss0, 2u, t0, dr0, 4u, NULL) < 0 ||
            kont_spec_wave_push(w, ss1, 2u, t1, dr1, 7u, NULL) < 0 ||
            kont_spec_wave_exec(w, e_spec, bc_s, 1, 0, out_t, out_c, NULL) != 2 ||
            out_c[0] != 3u || out_c[1] != 6u ||
            memcmp(out_t, o0, 3u * sizeof(int32_t)) != 0 ||
            memcmp(out_t + 8, o1, 6u * sizeof(int32_t)) != 0) ok = 0;
        kont_spec_wave_destroy(w);
        if (ok) {
            kont_batch_reset(bc_s);
            kont_batch_push(bc_s, ss0, 5u, o0[2], NULL);
            kont_batch_push(bc_s, ss1, 8u, o1[5], NULL);
            if (kont_engine_batch_exec(e_spec, bc_s, 1, 1) != 2 ||
                kont_batch_result_token(bc_s, 0u) != o0[3] ||
                kont_batch_result_token(bc_s, 1u) != o1[6]) ok = 0;
        }
        kont_seq_release_all(sr0); kont_seq_release_all(sr1);
        kont_seq_release_all(ss0); kont_seq_release_all(ss1);
    }

    if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
               kont_arena_live_blocks(a_spec) != 0u || kont_arena_ssm_live_slots(a_spec) != 0u)) ok = 0;
    kont_batch_ctx_destroy(bc_r); kont_batch_ctx_destroy(bc_s);
    kont_engine_destroy(e_ref); kont_engine_destroy(e_spec);
    /* After destroying e_spec (live_engines == 0), escalating 2 -> 3 MUST succeed! */
    if (ok && (!kont_model_set_loop_passes(m_spec, 3u) || kont_model_logical_cache_slots(m_spec) != 8u)) ok = 0;
    kont_arena_destroy(a_ref); kont_arena_destroy(a_spec);
    kont_model_destroy(m_ref); kont_model_destroy(m_spec);
    return ok;
}

/* BUG H closure verifier: native d_k=d_v=128 quantized F16 (mode=1), Q8_0 (mode=2),
 * fast-DAG Q8_0 (mode=0, det=0), and strict Audit0ULP F32 (mode=0, det=1)
 * depth-parallel zero-clone Metal Spec-Tree MUST match serial B=1 decode
 * (exact FNV-64 in Audit0ULP det=1; <= 1e-6f / ~1-ULP in FastCommodity det=0). */
static int check_bug_h_quantized_d128_spec_tree(const char *bk) {
    if (strcmp(bk, "metal") != 0) return 1;
    const uint32_t V = 64u, tpb = 4u;
    const uint32_t modes[4] = { 1u, 2u, 0u, 0u };
    const int      dets[4]  = { 0,  0,  0,  1  };
    for (int mi = 0; mi < 4; ++mi) {
        const uint32_t smode = modes[mi];
        const int      det   = dets[mi];
        kont_model_t *m_ref  = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, "SSSA", 0u, 0u, 0u, 0u, V, tpb, 5201ULL + (uint64_t)mi);
        kont_model_t *m_tree = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, "SSSA", 0u, 0u, 0u, 0u, V, tpb, 5201ULL + (uint64_t)mi);
        if (!m_ref || !m_tree) { kont_model_destroy(m_ref); kont_model_destroy(m_tree); return 0; }
        int ok = (kont_model_set_ssm_pool_config(m_ref, smode, 1u) == 0 &&
                  kont_model_set_ssm_pool_config(m_tree, smode, 1u) == 0);
        kont_arena_t *a_ref  = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_ref)) : NULL;
        kont_arena_t *a_tree = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_tree)) : NULL;
        if (!a_ref || !a_tree ||
            kont_arena_attach_ssm_pool(a_ref, 4u, kont_model_ssm_pool_slot_bytes(m_ref)) != 0 ||
            kont_arena_attach_ssm_pool(a_tree, 4u, kont_model_ssm_pool_slot_bytes(m_tree)) != 0) ok = 0;
        kont_engine_t *e_ref  = ok ? kont_engine_create(bk, m_ref, a_ref, 16u, 64u) : NULL;
        kont_engine_t *e_tree = ok ? kont_engine_create(bk, m_tree, a_tree, 16u, 64u) : NULL;
        kont_batch_ctx_t *bc_r = ok ? kont_batch_ctx_create(m_ref, 16u, 64u) : NULL;
        kont_batch_ctx_t *bc_t = ok ? kont_batch_ctx_create(m_tree, 16u, 64u) : NULL;
        if (!e_ref || !e_tree || !bc_r || !bc_t) ok = 0;

        if (ok) {
            kont_seq_t *sr = kont_seq_create(a_ref, 16u);
            kont_seq_t *st = kont_seq_create(a_tree, 16u);
            const int32_t prompt[3] = {5, 13, 29};
            kont_batch_reset(bc_r); kont_batch_reset(bc_t);
            for (uint32_t i = 0u; i < 3u; ++i) {
                kont_batch_push(bc_r, sr, i, prompt[i], NULL);
                kont_batch_push(bc_t, st, i, prompt[i], NULL);
            }
            if (kont_engine_batch_exec(e_ref, bc_r, det, 1) != 3 ||
                kont_engine_batch_exec(e_tree, bc_t, det, 1) != 3) ok = 0;
            int32_t root_tok = kont_batch_result_token(bc_r, 2u);
            int32_t oracle[5] = {0};
            int32_t cur = root_tok;
            for (uint32_t s = 0u; ok && s < 4u; ++s) {
                kont_batch_reset(bc_r);
                kont_batch_push(bc_r, sr, 3u + s, cur, NULL);
                if (kont_engine_batch_exec(e_ref, bc_r, det, 1) != 1) { ok = 0; break; }
                cur = kont_batch_result_token(bc_r, 0u);
                oracle[s] = cur;
            }
            int32_t wrong0 = (oracle[0] + 1) % (int32_t)V;
            int32_t ntok[7] = { root_tok, wrong0, (wrong0 + 1) % (int32_t)V, (wrong0 + 2) % (int32_t)V,
                                oracle[0], oracle[1], oracle[2] };
            int32_t npar[7] = { -1, 0, 1, 2, 0, 4, 5 };
            int32_t acc_toks[8] = {0};
            int32_t win_node = -1;
            uint32_t lin_acc = 0u;
            if (ok) {
                int32_t n_acc = kont_engine_spec_tree_parent_verify_step(
                    e_tree, bc_t, st, 3u, ntok, npar, 7u, NULL, det, acc_toks, &win_node, &lin_acc);
                if (n_acc != 4 || win_node != 6 || lin_acc != 1u ||
                    memcmp(acc_toks, oracle, 4u * sizeof(int32_t)) != 0) {
                    fprintf(stderr, "verify_spec_frontier: BUG H quantized d128 tree mismatch (mode=%u det=%d n_acc=%d win=%d lin=%u)\n",
                            smode, det, n_acc, win_node, lin_acc);
                    ok = 0;
                }
            }
            if (ok) {
                kont_batch_reset(bc_r); kont_batch_reset(bc_t);
                kont_batch_push(bc_r, sr, 7u, oracle[3], NULL);
                kont_batch_push(bc_t, st, 7u, oracle[3], NULL);
                if (kont_engine_batch_exec(e_ref, bc_r, det, 1) != 1 ||
                    kont_engine_batch_exec(e_tree, bc_t, det, 1) != 1) ok = 0;
                const uint64_t hr = kont_engine_batch_logits_fnv64(e_ref, 0u);
                const uint64_t ht = kont_engine_batch_logits_fnv64(e_tree, 0u);
                const int32_t  tr = kont_batch_result_token(bc_r, 0u);
                const int32_t  tt = kont_batch_result_token(bc_t, 0u);
                float max_diff = 0.0f;
                const float *lr = kont_engine_batch_logits_ptr(e_ref, 0u);
                const float *lt = kont_engine_batch_logits_ptr(e_tree, 0u);
                if (lr && lt) {
                    for (uint32_t v = 0u; v < V; ++v) {
                        float d = lr[v] - lt[v];
                        if (d < 0.0f) d = -d;
                        if (d > max_diff) max_diff = d;
                    }
                }
                if (hr == 0ULL || tr != tt || (det ? (hr != ht) : (max_diff > 1e-6f))) {
                    fprintf(stderr, "verify_spec_frontier: BUG H quantized d128 follow-up logits drift (mode=%u det=%d hr=%llx ht=%llx tr=%d tt=%d max_diff=%g)\n",
                            smode, det, (unsigned long long)hr, (unsigned long long)ht, tr, tt, (double)max_diff);
                    ok = 0;
                }
            }
            kont_seq_release_all(sr); kont_seq_release_all(st);
            if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
                       kont_arena_live_blocks(a_tree) != 0u || kont_arena_ssm_live_slots(a_tree) != 0u)) ok = 0;
        }
        kont_batch_ctx_destroy(bc_r); kont_batch_ctx_destroy(bc_t);
        kont_engine_destroy(e_ref); kont_engine_destroy(e_tree);
        kont_arena_destroy(a_ref); kont_arena_destroy(a_tree);
        kont_model_destroy(m_ref); kont_model_destroy(m_tree);
        if (!ok) return 0;
    }
    return 1;
}

int32_t kont_verify_spec_frontier_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    if (!check_frontier_topology()) return 0;
    if (!check_bug_a_decoupled_tree_max_depth_leaf(bk)) return 0;
    if (!check_bug_h_quantized_d128_spec_tree(bk)) return 0;
    if (!check_sparse_s4_replay_and_live_pass_guard(bk)) return 0;
    return 1;
}

/* ── Step 2 (ADR-0071 Pillar II) 0-ULP Regression Oracle ────────────────── */
int32_t kont_verify_spec_frontier_step2_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    const uint32_t V = 64u, tpb = 4u;
    int ok = 1;

    /* 1. Build compact Looped Hybrid-SSM model (4L "SSAS" so Coda layer 3 IS an SSM layer!). */
    kont_model_t *m_mix = kont_model_create_hybrid_ssm(
        4u, 64u, 4u, 2u, 1u, 4u, 16u, 16u, 4u, "SSAS", 0u, 0u, 64u, 32u, V, tpb, 20261205ULL);
    kont_model_t *m_ref = kont_model_create_hybrid_ssm(
        4u, 64u, 4u, 2u, 1u, 4u, 16u, 16u, 4u, "SSAS", 0u, 0u, 64u, 32u, V, tpb, 20261205ULL);
    if (!m_mix || !m_ref) {
        if (m_mix) kont_model_destroy(m_mix);
        if (m_ref) kont_model_destroy(m_ref);
        return 0;
    }
    if (!kont_model_attach_synthetic_looped_adapter(m_mix, 1u, 3u, 4u, 3u, 4u, 4u, 4u, 8.0f, 1u, 0.5f, 0, 7711ULL) ||
        !kont_model_attach_synthetic_looped_adapter(m_ref, 1u, 3u, 4u, 3u, 4u, 4u, 4u, 8.0f, 1u, 0.5f, 0, 7711ULL) ||
        kont_model_set_ssm_pool_config(m_mix, 0u, 1u) != 0 ||
        kont_model_set_ssm_pool_config(m_ref, 0u, 1u) != 0) {
        kont_model_destroy(m_mix); kont_model_destroy(m_ref);
        return 0;
    }
    kont_arena_t *a_mix = kont_arena_create(128u, kont_model_kv_block_bytes(m_mix));
    kont_arena_t *a_ref = kont_arena_create(128u, kont_model_kv_block_bytes(m_ref));
    if (!a_mix || !a_ref ||
        kont_arena_attach_ssm_pool(a_mix, 32u, kont_model_ssm_pool_slot_bytes(m_mix)) != 0 ||
        kont_arena_attach_ssm_pool(a_ref, 32u, kont_model_ssm_pool_slot_bytes(m_ref)) != 0) {
        if (a_mix) kont_arena_destroy(a_mix);
        if (a_ref) kont_arena_destroy(a_ref);
        kont_model_destroy(m_mix); kont_model_destroy(m_ref);
        return 0;
    }
    kont_engine_t *e_mix = kont_engine_create(bk, m_mix, a_mix, 16u, 32u);
    kont_engine_t *e_ref = kont_engine_create(bk, m_ref, a_ref, 16u, 32u);
    kont_batch_ctx_t *bc_m = kont_batch_ctx_create(m_mix, 16u, 32u);
    kont_batch_ctx_t *bc_r = kont_batch_ctx_create(m_ref, 16u, 32u);
    if (!e_mix || !e_ref || !bc_m || !bc_r) {
        if (bc_m) kont_batch_ctx_destroy(bc_m);
        if (bc_r) kont_batch_ctx_destroy(bc_r);
        if (e_mix) kont_engine_destroy(e_mix);
        if (e_ref) kont_engine_destroy(e_ref);
        kont_arena_destroy(a_mix); kont_arena_destroy(a_ref);
        kont_model_destroy(m_mix); kont_model_destroy(m_ref);
        return 0;
    }

    /* 2. Coalesced Mixed-Depth [easy=T1, hard=T3, easy=T1] across tpb=4 boundary (cur_pos=3). */
    kont_seq_t *sm[3] = { kont_seq_create(a_mix, 16u), kont_seq_create(a_mix, 16u), kont_seq_create(a_mix, 16u) };
    kont_seq_t *sr[3] = { kont_seq_create(a_ref, 16u), kont_seq_create(a_ref, 16u), kont_seq_create(a_ref, 16u) };
    const int32_t t0[3] = { 13, 27, 41 };
    const uint32_t pos3[3] = { 3u, 3u, 3u };
    const uint32_t pins[3] = { 1u, 3u, 1u };
    for (uint32_t r = 0u; r < 3u && ok; ++r) {
        if (!sm[r] || !sr[r]) { ok = 0; break; }
        for (uint32_t p = 0u; p < 3u; ++p) {
            int32_t tok = (int32_t)((r * 7u + p * 5u + 2u) % V);
            kont_batch_reset(bc_m); kont_batch_push(bc_m, sm[r], p, tok, NULL);
            kont_batch_reset(bc_r); kont_batch_push(bc_r, sr[r], p, tok, NULL);
            if (kont_engine_batch_exec(e_mix, bc_m, 1, 1) != 1 ||
                kont_engine_batch_exec(e_ref, bc_r, 1, 1) != 1) ok = 0;
        }
    }

    /* Ground truth: sr[0], sr[2] run at T=1; sr[1] runs at T=3. Also validate row_topk_tokens! */
    int32_t ref_tok[3] = { -1, -1, -1 };
    for (uint32_t r = 0u; r < 3u && ok; ++r) {
        if (!kont_model_set_loop_passes(m_ref, pins[r])) { ok = 0; break; }
        kont_batch_reset(bc_r); kont_batch_push(bc_r, sr[r], 3u, t0[r], NULL);
        if (kont_engine_batch_exec(e_ref, bc_r, 1, 3) != 1) { ok = 0; break; }
        ref_tok[r] = kont_batch_result_token(bc_r, 0u);
        if (r == 0u) {
            int32_t top_ids[4] = { -1, -1, -1, -1 };
            float   top_pr[4]  = { 0, 0, 0, 0 };
            int32_t nk = kont_engine_row_topk_tokens(e_ref, 0u, 4u, top_ids, top_pr);
            if (nk != 4 || top_ids[0] != ref_tok[0] ||
                top_pr[0] < top_pr[1] || top_pr[1] < top_pr[2] || top_pr[2] < top_pr[3] ||
                top_pr[0] <= 0.0f || top_pr[0] > 1.0001f) ok = 0;
            for (int a = 0; a < 4; ++a)
                for (int b = a + 1; b < 4; ++b)
                    if (top_ids[a] == top_ids[b]) ok = 0;
        }
    }
    (void)kont_model_set_loop_passes(m_ref, 3u);

    int32_t mix_tok[3] = { -1, -1, -1 };
    uint32_t mix_used[3] = { 0u, 0u, 0u };
    float mix_mg[3] = { 0.0f, 0.0f, 0.0f };
    if (ok) {
        int32_t rc = kont_engine_mixed_depth_batch_step(
            e_mix, bc_m, 3u, sm, pos3, t0, pins, 3u, 0.0f, 0.0f, 1, mix_tok, mix_used, mix_mg);
        if (rc != 3 || mix_used[0] != 1u || mix_used[1] != 3u || mix_used[2] != 1u ||
            mix_tok[0] != ref_tok[0] || mix_tok[1] != ref_tok[1] || mix_tok[2] != ref_tok[2]) ok = 0;
    }
    /* Follow-up decode parity at pos=4: easy rows kept post-T1 Coda AND hard row got exact T=3 Coda! */
    for (uint32_t r = 0u; r < 3u && ok; ++r) {
        if (!kont_model_set_loop_passes(m_mix, pins[r]) || !kont_model_set_loop_passes(m_ref, pins[r])) {
            ok = 0; break;
        }
        kont_batch_reset(bc_m); kont_batch_push(bc_m, sm[r], 4u, mix_tok[r], NULL);
        kont_batch_reset(bc_r); kont_batch_push(bc_r, sr[r], 4u, ref_tok[r], NULL);
        if (kont_engine_batch_exec(e_mix, bc_m, 1, 3) != 1 ||
            kont_engine_batch_exec(e_ref, bc_r, 1, 3) != 1 ||
            kont_batch_result_token(bc_m, 0u) != kont_batch_result_token(bc_r, 0u) ||
            kont_engine_batch_logits_fnv64(e_mix, 0u) != kont_engine_batch_logits_fnv64(e_ref, 0u)) {
            ok = 0;
        }
    }
    (void)kont_model_set_loop_passes(m_mix, 3u);
    (void)kont_model_set_loop_passes(m_ref, 3u);

    /* 3. All-easy fast exit (n_hard == 0, skips T=3 pass completely!) + pre-mutation invalid reject (-1). */
    if (ok) {
        const uint32_t all_easy[3] = { 1u, 1u, 1u };
        const uint32_t pos5[3] = { 5u, 5u, 5u };
        const int32_t t5[3] = { 3, 4, 5 };
        if (kont_engine_mixed_depth_batch_step(
                e_mix, bc_m, 3u, sm, pos5, t5, all_easy, 3u, 0.0f, 0.0f, 1, mix_tok, mix_used, mix_mg) != 3 ||
            mix_used[0] != 1u || mix_used[1] != 1u || mix_used[2] != 1u) ok = 0;
        kont_seq_t *dup[2] = { sm[0], sm[0] };
        if (kont_engine_mixed_depth_batch_step(
                e_mix, bc_m, 2u, dup, pos5, t5, NULL, 3u, 0.0f, 0.0f, 1, mix_tok, mix_used, NULL) != -1) ok = 0;
        if (kont_engine_mixed_depth_batch_step(
                e_mix, bc_m, 2u, sm, pos5, t5, NULL, 9u, 0.0f, 0.0f, 1, mix_tok, mix_used, NULL) != -1) ok = 0;
    }

    for (uint32_t r = 0u; r < 3u; ++r) {
        if (sm[r]) kont_seq_release_all(sm[r]);
        if (sr[r]) kont_seq_release_all(sr[r]);
    }
    if (ok && (kont_arena_live_blocks(a_mix) != 0u || kont_arena_ssm_live_slots(a_mix) != 0u)) ok = 0;
    kont_batch_ctx_destroy(bc_m); kont_batch_ctx_destroy(bc_r);
    kont_engine_destroy(e_mix); kont_engine_destroy(e_ref);
    kont_arena_destroy(a_mix); kont_arena_destroy(a_ref);
    kont_model_destroy(m_mix); kont_model_destroy(m_ref);

    /* 4. Live MoE strata flat stats FFI check on synthetic GQA-MoE model. */
    if (ok) {
        kont_model_t *mm = kont_model_create_gqa_moe(2u, 32u, 4u, 2u, 0u, 4u, 2u, 32u, 16u, 32u, 4u, 12345ULL);
        if (!mm) {
            ok = 0;
        } else {
            uint64_t flat[15] = { 0 };
            if (kont_model_moe_strata_stats_flat(mm, flat) != 0) ok = 0;
            if (kont_model_attach_moe_strata(mm, 4096ULL, 4096ULL * 8ULL, 4096ULL * 8ULL) != 1 ||
                kont_model_moe_strata_stats_flat(mm, flat) != 1) ok = 0;
            kont_arena_t *am = kont_arena_create(16u, kont_model_kv_block_bytes(mm));
            kont_engine_t *em = am ? kont_engine_create("cpu", mm, am, 4u, 16u) : NULL;
            kont_batch_ctx_t *bcm = kont_batch_ctx_create(mm, 4u, 16u);
            kont_seq_t *sqm = am ? kont_seq_create(am, 8u) : NULL;
            if (!am || !em || !bcm || !sqm) {
                ok = 0;
            } else {
                kont_batch_reset(bcm); kont_batch_push(bcm, sqm, 0u, 1, NULL);
                if (kont_engine_batch_exec(em, bcm, 1, 1) != 1 ||
                    kont_model_moe_strata_stats_flat(mm, flat) != 1 ||
                    flat[7] < 2ULL) ok = 0;
                (void)kont_model_moe_strata_reclaim(mm);
                kont_seq_release_all(sqm);
            }
            if (bcm) kont_batch_ctx_destroy(bcm);
            if (em) kont_engine_destroy(em);
            if (am) kont_arena_destroy(am);
            kont_model_destroy(mm);
        }
    }
    return ok;
}

/* Stage XXI-3 BUG H root-cause oracle: real d_k=d_v=128 Hybrid-SSM ("SAS") zero-clone
 * depth-parallel parent-indexed tree (`kont_engine_spec_tree_parent_verify_step`) vs
 * branch-chain verifier (`kont_engine_spec_tree_verify_step`) across F32 (CPU+Metal)
 * and shrunk F16/Q8_0 decoupled slabs (Metal). Exercises BOTH root (`par < 0`) slab load,
 * multi-depth child (`par >= 0`) ring load, symmetric `spec_ring[b]` store (no OOB),
 * winning depth-3 leaf commit, partial-reject depth-1 rollback, follow-up token parity,
 * and strict zero KV/SSM slab leak. */
static int run_step3_tree_mode_check(const char *backend_name, uint32_t state_mode,
                                     int32_t kv_dtype, int is_metal) {
    const uint32_t det = (state_mode == 0u && kv_dtype == (int32_t)KONT_DTYPE_F32) ? 1u : 0u;
    const uint32_t dec = (state_mode > 0u) ? 1u : 0u;
    const uint32_t tpb = 8u;
    /* Use n_h=2, n_k=1 (via grouped key heads when available) and kv_dim=64 (%32==0 for Q8_0 KV). */
    kont_model_t *m = kont_model_create_hybrid_ssm(
        3u, 128u, 2u, 1u, 2u, 2u, 128u, 128u, 4u, "SAS",
        0u, 0u, 0u, 128u, 32u, tpb, 99173ULL + (uint64_t)state_mode * 17ULL + (uint64_t)kv_dtype);
    if (!m) return 0;
    if (dec && kont_model_set_ssm_pool_config(m, state_mode, 1u) != 0) {
        kont_model_destroy(m);
        return 0;
    }
    if (kv_dtype != (int32_t)kont_model_kv_dtype(m) &&
        kont_model_set_kv_dtype(m, kv_dtype) != 0) {
        kont_model_destroy(m);
        return 0;
    }
    kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    if (!a) { kont_model_destroy(m); return 0; }
    if (dec && kont_arena_attach_ssm_pool(a, 16u, kont_model_ssm_pool_slot_bytes(m)) != 0) {
        kont_arena_destroy(a); kont_model_destroy(m); return 0;
    }
    kont_engine_t *eng = kont_engine_create(backend_name, m, a, 24u, 64u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 24u, 64u);
    kont_seq_t *s_par = kont_seq_create(a, 16u);
    kont_seq_t *s_ref = kont_seq_create(a, 16u);
    int ok = (eng && bc && s_par && s_ref);

    /* Prefill 3 prompt tokens so base_pos = 3 > 0 (exercises slab read with active state). */
    const int32_t prompt[3] = { 2, 7, 11 };
    for (uint32_t p = 0u; ok && p < 3u; ++p) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, s_par, p, prompt[p], NULL) < 0 ||
            kont_batch_push(bc, s_ref, p, prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, (int32_t)det, 1) != 2) ok = 0;
    }

    /* Probe true 4-step greedy oracle path on a temp fork so branch 1 wins at depth 3! */
    int32_t gold[5] = { 0 };
    gold[0] = 5;
    if (ok) {
        kont_seq_t *s_tmp = kont_seq_fork(s_ref);
        if (!s_tmp) ok = 0;
        for (uint32_t k = 0u; ok && k < 4u; ++k) {
            kont_batch_reset(bc);
            if (kont_batch_push(bc, s_tmp, 3u + k, gold[k], NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, (int32_t)det, 1) != 1) ok = 0;
            else gold[k + 1u] = kont_batch_result_token(bc, 0u);
        }
        if (s_tmp) kont_seq_release_all(s_tmp);
    }

    /* Case A: 10-node depth-3, 3-branch tree where branch 1 matches gold[1..3] (full leaf win). */
    if (ok) {
        const int32_t w0 = (gold[1] + 1) % 32, w2 = (gold[1] + 2) % 32;
        const int32_t ntoks[10] = {
            gold[0],
            w0, (w0 + 3) % 32, (w0 + 5) % 32,
            gold[1], gold[2], gold[3],
            w2, (w2 + 4) % 32, (w2 + 6) % 32
        };
        const int32_t npars[10] = { -1, 0, 1, 2, 0, 4, 5, 0, 7, 8 };
        const int32_t btoks[3 * 4] = {
            ntoks[1], ntoks[2], ntoks[3], 0,
            ntoks[4], ntoks[5], ntoks[6], 0,
            ntoks[7], ntoks[8], ntoks[9], 0
        };
        const uint32_t blens[3] = { 3u, 3u, 3u };
        int32_t acc_p[8] = { 0 }, acc_r[8] = { 0 };
        int32_t win_n = -1, win_b = -1;
        int32_t np = kont_engine_spec_tree_parent_verify_step(
            eng, bc, s_par, 3u, ntoks, npars, 10u, NULL, (int32_t)det, acc_p, &win_n, NULL);
        int32_t nr = kont_engine_spec_tree_verify_step(
            eng, bc, s_ref, 3u, gold[0], btoks, blens, 3u, 4u, NULL, (int32_t)det, 0, acc_r, &win_b, NULL);
        if (np != 4 || nr != 4 || win_n != 6 || win_b != 1) ok = 0;
        for (int32_t i = 0; ok && i < 4; ++i) {
            if (acc_p[i] != acc_r[i]) ok = 0;
        }
        /* Follow-up step at pos=7 verifies committed quantized SSM ring slot & KV match! */
        if (ok) {
            kont_batch_reset(bc);
            if (kont_batch_push(bc, s_par, 7u, acc_p[3], NULL) < 0 ||
                kont_batch_push(bc, s_ref, 7u, acc_r[3], NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, (int32_t)det, 1) != 2 ||
                kont_batch_result_token(bc, 0u) != kont_batch_result_token(bc, 1u)) {
                ok = 0;
            }
            /* Strict 0-ULP logits hash parity on F32 CPU when both SSM & KV are F32. */
            if (ok && state_mode == 0u && kv_dtype == (int32_t)KONT_DTYPE_F32 && !is_metal) {
                if (kont_engine_batch_logits_fnv64(eng, 0u) != kont_engine_batch_logits_fnv64(eng, 1u))
                    ok = 0;
            }
        }
    }

    /* Case B: Partial mismatch (all 3 branches wrong at depth 1 -> rollback to root commit, acc=1). */
    if (ok) {
        const int32_t cur_tok = 9;
        kont_seq_t *s_tmp = kont_seq_fork(s_ref);
        int32_t y_exp = -1;
        if (!s_tmp) ok = 0;
        else {
            kont_batch_reset(bc);
            if (kont_batch_push(bc, s_tmp, 8u, cur_tok, NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, (int32_t)det, 1) != 1) ok = 0;
            else y_exp = kont_batch_result_token(bc, 0u);
            kont_seq_release_all(s_tmp);
        }
        if (ok) {
            const int32_t bad0 = (y_exp + 1) % 32, bad1 = (y_exp + 2) % 32, bad2 = (y_exp + 3) % 32;
            const int32_t ntoks[7] = { cur_tok, bad0, 1, bad1, 2, bad2, 3 };
            const int32_t npars[7] = { -1, 0, 1, 0, 3, 0, 5 };
            const int32_t btoks[3 * 2] = { bad0, 1, bad1, 2, bad2, 3 };
            const uint32_t blens[3] = { 2u, 2u, 2u };
            int32_t acc_p[4] = { 0 }, acc_r[4] = { 0 };
            int32_t win_n = -1;
            int32_t np = kont_engine_spec_tree_parent_verify_step(
                eng, bc, s_par, 8u, ntoks, npars, 7u, NULL, (int32_t)det, acc_p, &win_n, NULL);
            int32_t nr = kont_engine_spec_tree_verify_step(
                eng, bc, s_ref, 8u, cur_tok, btoks, blens, 3u, 2u, NULL, (int32_t)det, 0, acc_r, NULL, NULL);
            if (np != 1 || nr != 1 || win_n != 0 || acc_p[0] != y_exp || acc_r[0] != y_exp) ok = 0;
        }
        if (ok) {
            kont_batch_reset(bc);
            if (kont_batch_push(bc, s_par, 9u, y_exp, NULL) < 0 ||
                kont_batch_push(bc, s_ref, 9u, y_exp, NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, (int32_t)det, 1) != 2 ||
                kont_batch_result_token(bc, 0u) != kont_batch_result_token(bc, 1u)) ok = 0;
        }
    }

    if (s_par) kont_seq_release_all(s_par);
    if (s_ref) kont_seq_release_all(s_ref);
    if (ok && (kont_arena_live_blocks(a) != 0u || (dec && kont_arena_ssm_live_slots(a) != 0u))) ok = 0;
    if (bc) kont_batch_ctx_destroy(bc);
    if (eng) kont_engine_destroy(eng);
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return ok;
}

int32_t kont_verify_spec_frontier_step3_q8_tree_0ulp(const char *backend_name) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;
    const int is_metal = (strcmp(backend_name, "metal") == 0);
    if (!run_step3_tree_mode_check(backend_name, 0u, (int32_t)KONT_DTYPE_F32, is_metal)) return 0;
    if (!run_step3_tree_mode_check(backend_name, 0u, (int32_t)KONT_DTYPE_Q8_0, is_metal)) return 0; /* BUG H-4 guard */
    if (is_metal) {
        if (!run_step3_tree_mode_check(backend_name, 1u, (int32_t)KONT_DTYPE_F16, 1)) return 0;  /* F16 SSM + F16 KV */
        if (!run_step3_tree_mode_check(backend_name, 2u, (int32_t)KONT_DTYPE_Q8_0, 1)) return 0; /* Q8_0 SSM + Q8_0 KV (27B prod) */
    }
    return 1;
}

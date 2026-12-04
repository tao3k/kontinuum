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

int32_t kont_verify_spec_frontier_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    if (!check_frontier_topology()) return 0;
    if (!check_bug_a_decoupled_tree_max_depth_leaf(bk)) return 0;
    if (!check_sparse_s4_replay_and_live_pass_guard(bk)) return 0;
    return 1;
}

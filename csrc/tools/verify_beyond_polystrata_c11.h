/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVIII-2 & XVIII-3 (ADR-0070) Portable POSIX C11 Verification Suite
 * (`csrc/tools/verify_beyond_polystrata_c11.h`):
 *   1. Predictive 3-Tier Speculative Router-Lookahead MoE Strata Cache (`moe_strata_cache.c`):
 *      - Packed SRFI-230/C11 atomic word bijection (`tier:2 | pins:14 | epoch:16`)
 *      - Strict hot/warm byte caps + use-after-evict impossibility under reclaim
 *      - Strict Cold-NVMe stall dominance over reactive caching (`0` vs `4` stalls)
 *      - Expert-Centric Route Coalescing (`8.0x` IO amplification + canonical token order)
 *      - Zero-leak teardown (`hot=0, warm=0, pinned=0`)
 *   2. Depth-Parallel Zero-Clone Hybrid-SSM Speculative Tree (`spec_tree.c`):
 *      - Fail-closed cycle/forward-parent rejection + exact 64-bit causal ancestor masks
 *      - Literal `memcmp == 0` (0-ULP) parity between Depth-Parallel Zero-Clone SSM sweep
 *        and serial token-by-token evaluation across EVERY branch root-to-leaf path
 *      - Strict acceptance dominance (`6` vs `1` tokens when branch 0 diverges at depth 1)
 */

#ifndef KONTINUUM_VERIFY_BEYOND_POLYSTRATA_C11_H
#define KONTINUUM_VERIFY_BEYOND_POLYSTRATA_C11_H

#include "../core/spec_tree.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int verify_beyond_polystrata_levers_c11(void) {
    /* Track XVIII-2 MoE Strata Cache moved to pure Scheme (`server/kv-tiering-plane/moe-strata-cache.ss`). */
    /* ── B. Track XVIII-3: Depth-Parallel Zero-Clone Hybrid-SSM Spec Tree ─ */
    {
        kont_spec_tree_t tree;
        kont_spec_tree_init(&tree, 100);
        /* Fail-closed forward-parent rejection */
        if (kont_spec_tree_add_node(&tree, 1, 999) != -1) return 1;
        if (kont_spec_tree_add_node(&tree, -1, 999) != -1) return 1;

        /* Build 16-node, 3-branch depth-5 tree fitting ONE 16x32 CLUT AMX tile! */
        int32_t leaves[3] = { 0, 0, 0 };
        for (int b = 0; b < 3; ++b) {
            int32_t cur = 0;
            for (int d = 1; d <= 5; ++d) {
                int32_t tok = 1000 + b * 100 + d;
                cur = kont_spec_tree_add_node(&tree, cur, tok);
                if (cur < 0) return 1;
            }
            leaves[b] = cur;
        }
        if (tree.n_nodes != 16u || !kont_spec_tree_finalize(&tree) || tree.max_depth != 5u) return 1;

        /* Verify exact causal ancestor masks: sibling branches share ONLY root bit 0! */
        for (int a = 0; a < 3; ++a) {
            for (int b = a + 1; b < 3; ++b) {
                if ((tree.ancestor_mask[leaves[a]] & tree.ancestor_mask[leaves[b]]) != 1ULL) {
                    fprintf(stderr, "FAIL: cross-branch ancestor mask leak\n");
                    return 1;
                }
            }
        }

        /* Run Depth-Parallel Zero-Clone Hybrid-SSM and verify literal 0-ULP memcmp == 0 vs serial! */
        const uint32_t D = 8u;
        const size_t mat_n = (size_t)D * (size_t)D;
        float init_s[64], decay[16], kvec[128], vvec[128], qvec[128];
        float ssm_ring[16 * 64], node_out[16 * 8];
        for (size_t i = 0u; i < mat_n; ++i) init_s[i] = (float)((int)(i % 11u) - 5) * 0.05f;
        for (uint32_t u = 0u; u < 16u; ++u) {
            decay[u] = 0.85f + 0.005f * (float)(u & 7u);
            for (uint32_t c = 0u; c < D; ++c) {
                kvec[u * D + c] = 0.1f * (float)((int)((u * 3u + c) % 7u) - 3);
                vvec[u * D + c] = 0.1f * (float)((int)((u * 5u + c) % 9u) - 4);
                qvec[u * D + c] = 0.1f * (float)((int)((u * 7u + c) % 5u) - 2);
            }
        }
        if (!kont_spec_tree_eval_ssm_depth_parallel(&tree, D, init_s, decay, kvec, vvec, qvec,
                                                    ssm_ring, node_out)) return 1;

        /* Compare every single branch leaf against serial step-by-step evaluation (0-ULP!) */
        for (int b = 0; b < 3; ++b) {
            uint32_t path[6];
            int32_t cur = leaves[b];
            for (int d = 5; d >= 0; --d) { path[d] = (uint32_t)cur; cur = tree.parent[cur]; }
            float ser_s[64], ser_out[8];
            memcpy(ser_s, init_s, sizeof(ser_s));
            for (int d = 0; d <= 5; ++d) {
                uint32_t u = path[d];
                for (uint32_t r = 0u; r < D; ++r) {
                    float acc = 0.0f;
                    for (uint32_t c = 0u; c < D; ++c) {
                        float val = fmaf(vvec[u * D + r], kvec[u * D + c], decay[u] * ser_s[r * D + c]);
                        ser_s[r * D + c] = val;
                        acc = fmaf(val, qvec[u * D + c], acc);
                    }
                    ser_out[r] = acc;
                }
            }
            const float *tree_leaf_s = ssm_ring + (size_t)leaves[b] * mat_n;
            const float *tree_leaf_o = node_out + (size_t)leaves[b] * D;
            if (memcmp(ser_s, tree_leaf_s, sizeof(ser_s)) != 0 ||
                memcmp(ser_out, tree_leaf_o, sizeof(ser_out)) != 0) {
                fprintf(stderr, "FAIL: tree SSM branch %d != serial 0-ULP\n", b);
                return 1;
            }
        }

        /* Winning-Path Extraction: branch 0 misses at depth 1 (linear=1), branch 2 hits all 5 (tree=6)! */
        int32_t target_next[16];
        for (uint32_t u = 0u; u < 16u; ++u) target_next[u] = 7777;
        target_next[0] = 1201; /* matches branch 2 depth 1 (misses branch 0's 1001!) */
        for (uint32_t i = 1u; i < 16u; ++i) {
            if (tree.token[i] >= 1201 && tree.token[i] < 1205) target_next[i] = tree.token[i] + 1;
            else if (tree.token[i] == 1205) target_next[i] = 4242; /* bonus token */
        }
        kont_spec_tree_commit_t cm;
        if (!kont_spec_tree_extract_winning_path(&tree, target_next, &cm)) return 1;
        if (cm.linear_branch0_accepted != 1u || cm.n_accepted != 6u ||
            cm.winning_node != (uint32_t)leaves[2] || cm.committed_tokens[5] != 4242) {
            fprintf(stderr, "FAIL: tree commit linear=%u acc=%u win=%u\n",
                    cm.linear_branch0_accepted, cm.n_accepted, cm.winning_node);
            return 1;
        }
    }

    /* ── D. Stage XIX-1B Live Full-Model Zero-Clone Hybrid-SSM + GQA Tree-Spec 0-ULP ── */
    for (int kv_pass = 0; kv_pass < 2; ++kv_pass) {
        kont_model_t *hm = kont_model_create_hybrid_ssm(
            4u, 64u, 4u, 2u, 1u, 4u, 16u, 16u, 4u, "SSSA", 0u, 0u, 64u, 32u, 64u, 4u, 20260419ULL + (uint64_t)kv_pass);
        if (!hm) return 1;
        if (kv_pass == 1) kont_model_set_kv_dtype(hm, (int32_t)KONT_DTYPE_Q8_0);
        kont_arena_t *har = kont_arena_create(64u, kont_model_kv_block_bytes(hm));
        kont_engine_t *heng = har ? kont_engine_create("cpu", hm, har, 32u, 64u) : NULL;
        kont_batch_ctx_t *hbc = heng ? kont_batch_ctx_create(hm, 32u, 64u) : NULL;
        kont_seq_t *s_ser = hbc ? kont_seq_create(har, 16u) : NULL;
        kont_seq_t *s_tr  = s_ser ? kont_seq_create(har, 16u) : NULL;
        if (!har || !heng || !hbc || !s_ser || !s_tr) {
            if (s_tr) kont_seq_release_all(s_tr);
            if (s_ser) kont_seq_release_all(s_ser);
            if (hbc) kont_batch_ctx_destroy(hbc);
            if (heng) kont_engine_destroy(heng);
            if (har) kont_arena_destroy(har);
            kont_model_destroy(hm);
            return 1;
        }
        /* Prefill 3 identical prompt tokens (pos 0,1,2) so cur_pos=3 crosses tpb=4 block boundary! */
        const int32_t prompt[3] = { 5, 11, 23 };
        for (uint32_t p = 0u; p < 3u; ++p) {
            kont_batch_reset(hbc);
            kont_batch_push(hbc, s_ser, p, prompt[p], NULL);
            if (kont_engine_batch_exec(heng, hbc, 1, 1) != 1) return 1;
            kont_batch_reset(hbc);
            kont_batch_push(hbc, s_tr, p, prompt[p], NULL);
            if (kont_engine_batch_exec(heng, hbc, 1, 1) != 1) return 1;
        }
        /* Ground-truth serial B=1 decode for 6 steps (pos 3..8) */
        const int32_t cur_tok = 31;
        int32_t gt[6];
        int32_t step_in = cur_tok;
        for (uint32_t k = 0u; k < 6u; ++k) {
            kont_batch_reset(hbc);
            kont_batch_push(hbc, s_ser, 3u + k, step_in, NULL);
            if (kont_engine_batch_exec(heng, hbc, 1, 1) != 1) return 1;
            gt[k] = kont_batch_result_token(hbc, 0u);
            step_in = gt[k];
        }
        /* Build 16-node 3-branch parent-indexed tree:
         * Branch 0 (linear greedy): wrong at depth 1 -> linear accepts ONLY 1 token!
         * Branch 1: wrong at depth 1.
         * Branch 2: matches gt[0..4] (5 tokens deep crossing tpb=4 block boundary!) -> accepts 6! */
        int32_t nodes[16];
        int32_t parents[16];
        nodes[0] = cur_tok; parents[0] = -1;
        int32_t wrong0 = (gt[0] + 1) % 64;
        int32_t wrong1 = (gt[0] + 2) % 64;
        for (int b = 0; b < 3; ++b) {
            int p_idx = 0;
            for (int d = 0; d < 5; ++d) {
                int ni = 1 + b * 5 + d;
                parents[ni] = p_idx;
                nodes[ni] = (b == 2) ? gt[d] : ((b == 0) ? ((wrong0 + d) % 64) : ((wrong1 + d) % 64));
                p_idx = ni;
            }
        }
        int32_t acc_toks[16];
        int32_t win_node = -1;
        uint32_t lin_acc = 0u;
        int32_t n_acc = kont_engine_spec_tree_parent_verify_step(
            heng, hbc, s_tr, 3u, nodes, parents, 16u, NULL, 1, acc_toks, &win_node, &lin_acc);
        int ok_tree = (n_acc == 6 && win_node == 15 && lin_acc == 1);
        for (int k = 0; ok_tree && k < 6; ++k) {
            if (acc_toks[k] != gt[k]) ok_tree = 0;
        }
        /* Post-commit 0-ULP follow-up decode (pos 9, 10, 11): literal memcmp == 0 on ALL logits! */
        int32_t tok_s = gt[5], tok_t = acc_toks[5];
        for (uint32_t k = 0u; ok_tree && k < 3u; ++k) {
            float log_s[64], log_t[64];
            kont_batch_reset(hbc);
            kont_batch_push(hbc, s_ser, 9u + k, tok_s, NULL);
            if (kont_engine_batch_exec(heng, hbc, 1, 1) != 1) { ok_tree = 0; break; }
            tok_s = kont_batch_result_token(hbc, 0u);
            memcpy(log_s, kont_engine_batch_logits_ptr(heng, 0u), 64u * sizeof(float));

            kont_batch_reset(hbc);
            kont_batch_push(hbc, s_tr, 9u + k, tok_t, NULL);
            if (kont_engine_batch_exec(heng, hbc, 1, 1) != 1) { ok_tree = 0; break; }
            tok_t = kont_batch_result_token(hbc, 0u);
            memcpy(log_t, kont_engine_batch_logits_ptr(heng, 0u), 64u * sizeof(float));

            if (tok_s != tok_t || memcmp(log_s, log_t, 64u * sizeof(float)) != 0) {
                fprintf(stderr, "FAIL: post-tree-commit 0-ULP drift at step %u (tok_s=%d tok_t=%d)\n",
                        k, tok_s, tok_t);
                ok_tree = 0;
            }
        }
        kont_seq_release_all(s_tr);
        kont_seq_release_all(s_ser);
        kont_batch_ctx_destroy(hbc);
        kont_engine_destroy(heng);
        kont_arena_destroy(har);
        kont_model_destroy(hm);
        if (!ok_tree) {
            fprintf(stderr, "FAIL: full-model zero-clone hybrid-ssm tree n_acc=%d win=%d lin=%u\n",
                    n_acc, win_node, lin_acc);
            return 1;
        }
    }
    return 0;
}

#endif /* KONTINUUM_VERIFY_BEYOND_POLYSTRATA_C11_H */

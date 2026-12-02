/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0026 Verification Oracle & Silicon Benchmark:
 *   Zero-Recompute Speculative Hybrid Gated DeltaNet SSM Step-Snapshot Ring
 *   (Quint Spec #34; Lean 4 Theorems 120--122).
 *
 * Proves bit-exact 0-ULP (`w=W == w=0`, exact FNV-64 FP32 logits chain) across:
 *   1. Mid-block partial rejection (`cur_pos % tpb != 0`, `a < 1 + w`)
 *   2. Exhaustive cross-block boundary partial rejection (`a in {1, 2, 3, 4, 5}`)
 *   3. Parent mid-block COW fork immutability under child speculative restore
 *   4. Multi-branch COW speculative tree (`M=3`: 0-match root fallback & partial win)
 *   5. Coalesced multi-request Byte-DFA + SplitMix64 sampling (`kont_spec_wave_exec_ex`)
 *   6. Mid-block SRFI-226 COW rollback & zero-leak arena teardown (`live_blocks == 0`)
 */

#include "kont_internal.h"
#include "kont_dfa.h"
#include "kont_sampler.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double spec_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec * 1e-6;
}

static int run_serial_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                           kont_seq_t *seq, uint32_t pos, int32_t in_tok,
                           int32_t *out_tok, uint64_t *out_hash) {
    kont_batch_reset(bc);
    if (kont_batch_push(bc, seq, pos, in_tok, NULL) < 0) return 0;
    if (kont_engine_batch_exec(eng, bc, 1, 3) != 1) return 0;
    if (out_tok)  *out_tok  = kont_batch_result_token(bc, 0u);
    if (out_hash) *out_hash = kont_engine_batch_logits_fnv64(eng, 0u);
    return 1;
}

/* Verify that continuing `seq` serially from `start_pos` for `n_follow` steps
 * produces bit-exact tokens & FNV-64 FP32 logit hashes matching `oracle_toks/hashes`. */
static int verify_followup_matches_oracle(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                          kont_seq_t *seq, uint32_t start_pos,
                                          uint32_t n_follow,
                                          const int32_t *oracle_in,
                                          const int32_t *oracle_out,
                                          const uint64_t *oracle_h) {
    for (uint32_t k = 0u; k < n_follow; ++k) {
        uint32_t p = start_pos + k;
        int32_t y = -1;
        uint64_t h = 0ULL;
        if (!run_serial_step(eng, bc, seq, p, oracle_in[p], &y, &h)) return 0;
        if (y != oracle_out[p] || h != oracle_h[p]) return 0;
    }
    return 1;
}

int32_t kont_verify_hybrid_ssm_spec_0ulp(const char *backend_name) {
    const char *be = (backend_name && backend_name[0]) ? backend_name : "cpu";
    /* 3:1 Hybrid DeltaNet + GQA + QK-Norm + Sigmoid+Bias Sparse MoE, Q8_0 KV, tpb=8 */
    const uint32_t n_layers = 4u, H = 64u, n_heads = 4u, n_kv_heads = 2u;
    const uint32_t ssm_h = 4u, d_k = 16u, d_v = 16u, d_conv = 4u;
    const uint32_t vocab = 64u, tpb = 8u;

    kont_model_t *m = kont_model_create_hybrid_ssm(
        n_layers, H, n_heads, n_kv_heads, 1u,
        ssm_h, d_k, d_v, d_conv, "SSSA",
        4u, 2u, 64u, 32u, vocab, tpb, 2601ULL);
    if (!m) return 0;
    kont_model_set_kv_dtype(m, (uint32_t)KONT_DTYPE_Q8_0);

    kont_arena_t *arena = kont_arena_create(512u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng  = arena ? kont_engine_create(be, m, arena, 64u, 128u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 64u, 128u) : NULL;
    if (!arena || !eng || !bc) {
        kont_batch_ctx_destroy(bc); kont_engine_destroy(eng);
        kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    int ok = 1;
    const uint32_t total_oracle = 32u;
    int32_t  oracle_in[32];
    int32_t  oracle_out[32];
    uint64_t oracle_h[32];

    /* 1. Build ground-truth serial B=1 (w=0) oracle trajectory across 4 blocks (tpb=8). */
    kont_seq_t *s_oracle = kont_seq_create(arena, 16u);
    if (!s_oracle) { ok = 0; goto cleanup; }
    oracle_in[0] = 3;
    for (uint32_t p = 0u; p < total_oracle; ++p) {
        if (!run_serial_step(eng, bc, s_oracle, p, oracle_in[p], &oracle_out[p], &oracle_h[p])) {
            ok = 0; break;
        }
        if (p + 1u < total_oracle) oracle_in[p + 1u] = oracle_out[p];
    }
    /* Verify lazy ring allocated strictly ZERO bytes during pure serial B=1 (Lean Thm 122). */
    if (ok && bc->spec_ssm_ring != NULL) ok = 0;
    kont_seq_release_all(s_oracle);
    if (!ok) goto cleanup;

    /* 2. Exhaustive cross-block boundary partial rejection:
     *    cur_pos = 6 (blk 0, tpb = 8), w = 4 -> batch spans [6, 7] (blk 0) & [8, 9, 10] (blk 1).
     *    Test EVERY exact accepted count target_a in {1, 2, 3, 4, 5}, plus mid-block parent COW guard! */
    for (uint32_t target_a = 1u; ok && target_a <= 5u; ++target_a) {
        const uint32_t cur_pos = 6u;
        const uint32_t w = 4u;
        kont_seq_t *parent = kont_seq_create(arena, 16u);
        if (!parent) { ok = 0; break; }
        for (uint32_t p = 0u; p < cur_pos; ++p) {
            int32_t y = -1; uint64_t h = 0ULL;
            if (!run_serial_step(eng, bc, parent, p, oracle_in[p], &y, &h) ||
                y != oracle_out[p] || h != oracle_h[p]) { ok = 0; break; }
        }
        /* Fork child mid-block from parent so blk 0 has refcount == 2! */
        kont_seq_t *child = ok ? kont_seq_fork(parent) : NULL;
        if (!child) { kont_seq_release_all(parent); ok = 0; break; }

        int32_t drafts[4];
        for (uint32_t j = 0u; j < w; ++j) {
            if (j + 1u < target_a) {
                drafts[j] = oracle_out[cur_pos + j]; /* matches oracle */
            } else {
                drafts[j] = (oracle_out[cur_pos + j] + 1) % (int32_t)vocab; /* forces exact reject */
            }
        }
        int32_t acc_toks[8];
        int32_t got_a = kont_engine_spec_verify_step(
            eng, bc, child, cur_pos, oracle_in[cur_pos], drafts, w, NULL, 1, acc_toks);
        if (got_a != (int32_t)target_a) ok = 0;
        for (uint32_t j = 0u; ok && j < target_a; ++j) {
            if (acc_toks[j] != oracle_out[cur_pos + j]) ok = 0;
        }
        /* Child must match oracle bit-for-bit across next 8 steps (crossing another block!). */
        if (ok && !verify_followup_matches_oracle(
                eng, bc, child, cur_pos + target_a, 8u, oracle_in, oracle_out, oracle_h)) {
            ok = 0;
        }
        /* Parent (unmodified mid-block COW ancestor) must ALSO still match oracle bit-for-bit! */
        if (ok && !verify_followup_matches_oracle(
                eng, bc, parent, cur_pos, 8u, oracle_in, oracle_out, oracle_h)) {
            ok = 0;
        }
        kont_seq_release_all(child);
        kont_seq_release_all(parent);
    }
    if (!ok) goto cleanup;

    /* 3. Multi-branch COW speculative tree (`M=3` branches):
     *    Case 3a: 0-match fallback (win == -1 -> must restore branch 0's root step ring[0]!).
     *    Case 3b: Branch 1 partial win across block boundary (cur_pos=6, win=1, acc=3). */
    for (int mode = 0; ok && mode < 2; ++mode) {
        const uint32_t cur_pos = 6u;
        kont_seq_t *seq = kont_seq_create(arena, 16u);
        if (!seq) { ok = 0; break; }
        for (uint32_t p = 0u; p < cur_pos; ++p) {
            int32_t y = -1; uint64_t h = 0ULL;
            if (!run_serial_step(eng, bc, seq, p, oracle_in[p], &y, &h)) { ok = 0; break; }
        }
        int32_t b_toks[3 * 4];
        uint32_t b_lens[3] = { 4u, 4u, 4u };
        int32_t y0 = oracle_out[cur_pos];
        for (uint32_t b = 0u; b < 3u; ++b) {
            for (uint32_t j = 0u; j < 4u; ++j) {
                b_toks[b * 4u + j] = (y0 + (int32_t)(b + 1u) + (int32_t)j) % (int32_t)vocab;
            }
        }
        if (mode == 1) {
            /* Make branch 1 match first 2 drafts then mismatch on 3rd (accepted = 3, across blk 0->1!) */
            b_toks[1u * 4u + 0u] = oracle_out[cur_pos];
            b_toks[1u * 4u + 1u] = oracle_out[cur_pos + 1u];
            b_toks[1u * 4u + 2u] = (oracle_out[cur_pos + 2u] + 3) % (int32_t)vocab;
        }
        int32_t acc_toks[8];
        uint64_t acc_h[8];
        int32_t win = -99;
        int32_t got_a = kont_engine_spec_tree_verify_step(
            eng, bc, seq, cur_pos, oracle_in[cur_pos],
            b_toks, b_lens, 3u, 4u, NULL, 1, 1, acc_toks, &win, acc_h);
        if (mode == 0) {
            if (got_a != 1 || win != -1 || acc_toks[0] != y0 || acc_h[0] != oracle_h[cur_pos]) ok = 0;
        } else {
            if (got_a != 3 || win != 1 ||
                acc_toks[0] != oracle_out[cur_pos] || acc_h[0] != oracle_h[cur_pos] ||
                acc_toks[1] != oracle_out[cur_pos + 1u] || acc_h[1] != oracle_h[cur_pos + 1u] ||
                acc_toks[2] != oracle_out[cur_pos + 2u] || acc_h[2] != oracle_h[cur_pos + 2u]) ok = 0;
        }
        if (ok && !verify_followup_matches_oracle(
                eng, bc, seq, cur_pos + (uint32_t)got_a, 8u, oracle_in, oracle_out, oracle_h)) {
            ok = 0;
        }
        kont_seq_release_all(seq);
    }
    if (!ok) goto cleanup;

    /* 4. Coalesced multi-request speculative co-execution (`kont_spec_wave_exec_ex`, R=4):
     *    Compare `w={0, 3, 4, 2}` with SplitMix64 sampling (T=0.7, top_p=0.9, presence=0.4, logprobs)
     *    against serial `w=0` reference across 3 waves -> exact token & logprob bit-equality! */
    {
        const uint32_t R = 4u;
        kont_seq_t *s_ref[4] = {NULL}, *s_spec[4] = {NULL};
        uint32_t pos_ref[4] = {0u}, pos_spec[4] = {0u};
        int32_t  tok_ref[4] = {3, 5, 7, 11}, tok_spec[4] = {3, 5, 7, 11};
        int32_t  hist_ref[4][64], hist_spec[4][64];
        uint32_t hlen_ref[4] = {0u}, hlen_spec[4] = {0u};
        uint32_t req_w[4] = {0u, 3u, 4u, 2u};
        kont_spec_wave_t *wave_ref  = kont_spec_wave_create(8u, 4u);
        kont_spec_wave_t *wave_spec = kont_spec_wave_create(8u, 4u);
        if (!wave_ref || !wave_spec) { ok = 0; }
        for (uint32_t r = 0u; ok && r < R; ++r) {
            s_ref[r]  = kont_seq_create(arena, 16u);
            s_spec[r] = kont_seq_create(arena, 16u);
            if (!s_ref[r] || !s_spec[r]) { ok = 0; break; }
            /* Prime each tenant to different mid-block positions (5, 6, 7, 9) so waves cross boundaries! */
            uint32_t prime_n = (r == 0u) ? 5u : ((r == 1u) ? 6u : ((r == 2u) ? 7u : 9u));
            for (uint32_t p = 0u; p < prime_n; ++p) {
                int32_t y1 = -1, y2 = -1;
                if (!run_serial_step(eng, bc, s_ref[r], p, tok_ref[r], &y1, NULL) ||
                    !run_serial_step(eng, bc, s_spec[r], p, tok_spec[r], &y2, NULL) ||
                    y1 != y2) { ok = 0; break; }
                tok_ref[r] = tok_spec[r] = y1;
                pos_ref[r] = pos_spec[r] = p + 1u;
            }
        }
        /* Generate 10 tokens per request on ref (`w=0`) with deterministic SplitMix64 sampling */
        int32_t ref_seq_toks[4][12];
        double  ref_seq_lps[4][12];
        for (uint32_t step = 0u; ok && step < 10u; ++step) {
            kont_spec_wave_reset(wave_ref);
            for (uint32_t r = 0u; r < R; ++r) {
                kont_spec_coexec_t cx;
                memset(&cx, 0, sizeof(cx));
                cx.dfa_state = -1; cx.eos_id = -1; cx.use_host_sampler = 1;
                cx.temperature = 0.7; cx.top_p = 0.9; cx.min_p = 0.0; cx.top_k = 16;
                cx.repetition_penalty = 1.05; cx.presence_penalty = 0.4; cx.frequency_penalty = 0.2;
                cx.seed = 9001ULL + r; cx.base_step = step; cx.want_logprobs = 1; cx.top_n = 2;
                cx.hist_ids = hist_ref[r]; cx.hist_len = hlen_ref[r];
                if (kont_spec_wave_push_coexec(wave_ref, s_ref[r], pos_ref[r], tok_ref[r], NULL, 0u, NULL, &cx) < 0) {
                    ok = 0; break;
                }
            }
            int32_t out_t[4 * 5]; uint32_t out_c[4]; double out_lp[4 * 5];
            if (ok && kont_spec_wave_exec_ex(wave_ref, eng, bc, 1, 0, out_t, out_c, NULL, NULL, out_lp, NULL, NULL, NULL) != (int32_t)R) {
                ok = 0; break;
            }
            for (uint32_t r = 0u; ok && r < R; ++r) {
                if (out_c[r] != 1u) { ok = 0; break; }
                int32_t y = out_t[r * 5u];
                ref_seq_toks[r][step] = y;
                ref_seq_lps[r][step]  = out_lp[r * 5u];
                /* Prepend newest-first history */
                if (hlen_ref[r] < 64u) {
                    memmove(hist_ref[r] + 1u, hist_ref[r], (size_t)hlen_ref[r] * sizeof(int32_t));
                    hist_ref[r][0] = y;
                    hlen_ref[r]++;
                }
                tok_ref[r] = y;
                pos_ref[r]++;
            }
        }
        /* Now run speculative coalesced waves (`w={0, 3, 4, 2}`) with mix of hits & forced partial rejects! */
        uint32_t spec_step[4] = {0u, 0u, 0u, 0u};
        for (uint32_t iter = 0u; ok && iter < 12u; ++iter) {
            int any_left = 0;
            kont_spec_wave_reset(wave_spec);
            uint32_t active_map[4];
            uint32_t n_act = 0u;
            for (uint32_t r = 0u; r < R; ++r) {
                if (spec_step[r] >= 10u) continue;
                any_left = 1;
                uint32_t rem = 10u - spec_step[r];
                uint32_t w = req_w[r];
                if (w >= rem) w = (rem > 1u) ? (rem - 1u) : 0u;
                int32_t dr[4];
                for (uint32_t j = 0u; j < w; ++j) {
                    /* Force deliberate partial acceptance on odd iterations & full/zero on even */
                    if ((iter & 1u) && j == 1u) {
                        dr[j] = (ref_seq_toks[r][spec_step[r] + j] + 1) % (int32_t)vocab;
                    } else {
                        dr[j] = ref_seq_toks[r][spec_step[r] + j];
                    }
                }
                kont_spec_coexec_t cx;
                memset(&cx, 0, sizeof(cx));
                cx.dfa_state = -1; cx.eos_id = -1; cx.use_host_sampler = 1;
                cx.temperature = 0.7; cx.top_p = 0.9; cx.min_p = 0.0; cx.top_k = 16;
                cx.repetition_penalty = 1.05; cx.presence_penalty = 0.4; cx.frequency_penalty = 0.2;
                cx.seed = 9001ULL + r; cx.base_step = spec_step[r]; cx.want_logprobs = 1; cx.top_n = 2;
                cx.hist_ids = hist_spec[r]; cx.hist_len = hlen_spec[r];
                if (kont_spec_wave_push_coexec(wave_spec, s_spec[r], pos_spec[r], tok_spec[r], dr, w, NULL, &cx) < 0) {
                    ok = 0; break;
                }
                active_map[n_act++] = r;
            }
            if (!any_left || !ok) break;
            int32_t out_t[4 * 5]; uint32_t out_c[4]; double out_lp[4 * 5];
            if (kont_spec_wave_exec_ex(wave_spec, eng, bc, 1, 0, out_t, out_c, NULL, NULL, out_lp, NULL, NULL, NULL) != (int32_t)n_act) {
                ok = 0; break;
            }
            for (uint32_t a_idx = 0u; ok && a_idx < n_act; ++a_idx) {
                uint32_t r = active_map[a_idx];
                uint32_t acc = out_c[a_idx];
                if (acc == 0u || spec_step[r] + acc > 10u) { ok = 0; break; }
                for (uint32_t j = 0u; j < acc; ++j) {
                    int32_t y = out_t[a_idx * 5u + j];
                    double lp = out_lp[a_idx * 5u + j];
                    uint32_t st = spec_step[r] + j;
                    if (y != ref_seq_toks[r][st] || fabs(lp - ref_seq_lps[r][st]) > 1e-12) {
                        ok = 0; break;
                    }
                    if (hlen_spec[r] < 64u) {
                        memmove(hist_spec[r] + 1u, hist_spec[r], (size_t)hlen_spec[r] * sizeof(int32_t));
                        hist_spec[r][0] = y;
                        hlen_spec[r]++;
                    }
                }
                spec_step[r] += acc;
                pos_spec[r]  += acc;
                tok_spec[r]   = out_t[a_idx * 5u + (acc - 1u)];
            }
        }
        for (uint32_t r = 0u; r < R; ++r) {
            if (ok && spec_step[r] != 10u) ok = 0;
            kont_seq_release_all(s_ref[r]);
            kont_seq_release_all(s_spec[r]);
        }
        kont_spec_wave_destroy(wave_ref);
        kont_spec_wave_destroy(wave_spec);
    }

cleanup:
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok ? 1 : 0;
}

/* Silicon ABBA benchmark for ADR-0026:
 * Compares Hybrid 3:1 Gated DeltaNet + GQA + MoE decode wall time at `draft_w = 0`
 * vs `draft_w = 4 / 8` under realistic prompt-grounded speculative drafting while
 * verifying bit-exact `w=W == w=0` parity and `live_blocks == 0`. */
double kont_bench_hybrid_ssm_spec_ms(const char *backend_name,
                                     int32_t weight_dtype,
                                     uint32_t draft_w,
                                     uint32_t ctx_len,
                                     uint32_t decode_steps,
                                     int32_t *out_accepted_total,
                                     int32_t *out_parity_ok) {
    if (out_accepted_total) *out_accepted_total = 0;
    if (out_parity_ok) *out_parity_ok = 0;
    if (decode_steps == 0u || decode_steps > 256u || ctx_len < 16u) return -1.0;

    const char *be = (backend_name && backend_name[0]) ? backend_name : "auto";
    kont_model_t *m_f32 = kont_model_create_hybrid_ssm(
        4u, 1024u, 16u, 4u, 1u,
        8u, 64u, 64u, 4u, "SSSA",
        16u, 2u, 512u, 512u, 256u, 16u, 2602ULL);
    if (!m_f32) return -1.0;

    kont_model_t *m = m_f32;
    if (weight_dtype != (int32_t)KONT_DTYPE_F32) {
        char gpath[256];
        snprintf(gpath, sizeof(gpath), "/tmp/kont_bench_spec_ssm_%d_%u.gguf",
                 weight_dtype, (unsigned)draft_w);
        int32_t saved = kont_model_save_gguf(m_f32, gpath, weight_dtype);
        kont_model_destroy(m_f32);
        if (!saved) return -1.0;
        m = kont_model_load(gpath, "gguf", "auto", 16u);
        (void)remove(gpath);
        if (!m) return -1.0;
    }
    kont_model_set_kv_dtype(m, (uint32_t)KONT_DTYPE_Q8_0);

    uint32_t max_seq = ctx_len + decode_steps + 32u;
    uint32_t max_blks = (max_seq + 15u) / 16u + 4u;
    uint32_t max_b = (draft_w + 1u > 32u) ? (draft_w + 1u) : 32u;
    kont_arena_t *arena = kont_arena_create(max_blks * 4u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng  = arena ? kont_engine_create(be, m, arena, max_b, max_seq) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, max_b, max_seq) : NULL;
    if (!arena || !eng || !bc) {
        kont_batch_ctx_destroy(bc); kont_engine_destroy(eng);
        kont_arena_destroy(arena); kont_model_destroy(m);
        return -1.0;
    }

    /* Prefill shared prompt of length `ctx_len` in chunks of 32 */
    kont_seq_t *root = kont_seq_create(arena, max_blks);
    int ok = (root != NULL);
    for (uint32_t p = 0u; ok && p < ctx_len; p += 32u) {
        uint32_t end = (p + 32u < ctx_len) ? (p + 32u) : ctx_len;
        kont_batch_reset(bc);
        for (uint32_t i = p; i < end; ++i) {
            if (kont_batch_push(bc, root, i, (int32_t)((i * 7u + 3u) % 256u), NULL) < 0) { ok = 0; break; }
        }
        if (ok && kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)(end - p)) ok = 0;
    }

    /* Compute serial w=0 reference trajectory (`decode_steps` tokens) for parity & draft oracle */
    int32_t ref_toks[256];
    kont_seq_t *s_ref = ok ? kont_seq_fork(root) : NULL;
    int32_t cur = 13;
    for (uint32_t s = 0u; ok && s < decode_steps; ++s) {
        int32_t y = -1;
        if (!run_serial_step(eng, bc, s_ref, ctx_len + s, cur, &y, NULL)) { ok = 0; break; }
        ref_toks[s] = y;
        cur = y;
    }
    kont_seq_release_all(s_ref);

    /* Timed run (w = draft_w): realistic ~75% acceptance rate (every 4th draft misses on w > 0) */
    kont_seq_t *s_run = ok ? kont_seq_fork(root) : NULL;
    kont_seq_release_all(root);
    double elapsed_ms = -1.0;
    int32_t acc_total = 0;
    int32_t parity_ok = 1;
    if (ok && s_run) {
        uint32_t pos = ctx_len;
        uint32_t done = 0u;
        int32_t cur_tok = 13;
        int32_t drafts[16];
        int32_t acc_out[17];
        double t0 = spec_now_ms();
        while (done < decode_steps) {
            uint32_t rem = decode_steps - done;
            uint32_t w = (draft_w < rem) ? draft_w : (rem > 1u ? rem - 1u : 0u);
            for (uint32_t j = 0u; j < w; ++j) {
                /* 75% realistic structured/JSON acceptance: mismatch on 4th draft when w >= 4 */
                if (w >= 4u && j == 3u) {
                    drafts[j] = (ref_toks[done + j] + 1) % 256;
                } else {
                    drafts[j] = ref_toks[done + j];
                }
            }
            int32_t got = kont_engine_spec_verify_step(
                eng, bc, s_run, pos, cur_tok, (w > 0u) ? drafts : NULL, w, NULL, 1, acc_out);
            if (got <= 0) { parity_ok = 0; break; }
            for (int32_t j = 0; j < got && done + (uint32_t)j < decode_steps; ++j) {
                if (acc_out[j] != ref_toks[done + (uint32_t)j]) parity_ok = 0;
            }
            done += (uint32_t)got;
            pos  += (uint32_t)got;
            acc_total += got;
            cur_tok = acc_out[got - 1];
        }
        elapsed_ms = spec_now_ms() - t0;
        kont_seq_release_all(s_run);
    }

    if (kont_arena_live_blocks(arena) != 0u) parity_ok = 0;
    if (out_accepted_total) *out_accepted_total = acc_total;
    if (out_parity_ok) *out_parity_ok = parity_ok;

    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return elapsed_ms;
}

/* =========================================================================
 * ADR-0026 Safetensors == GGUF Format-Invariant 0-ULP Verifier (All 8 Dtypes)
 * ========================================================================= */

static int verify_hybrid_st_vs_gguf(const char *backend_name, kont_dtype_t dt,
                                    int split_qkv, int per_expert_moe,
                                    int with_moe, uint32_t salt) {
    kont_model_t *m_src = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u,
        4u, 64u, 64u, 4u, "SSSA",
        with_moe ? 8u : 0u, with_moe ? 2u : 0u,
        with_moe ? 256u : 0u, with_moe ? 256u : 0u,
        128u, 8u, 20262650ULL + salt);
    if (!m_src) return 0;
    if (with_moe && kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0) {
        kont_model_destroy(m_src);
        return 0;
    }

    char st_dir[256], g_path[256], st_cfg[300], st_bin[300];
    snprintf(st_dir, sizeof(st_dir), "/tmp/kont-st-ssm-%ld-%u", (long)getpid(), salt);
    snprintf(g_path, sizeof(g_path), "/tmp/kont-gguf-ssm-%ld-%u.gguf", (long)getpid(), salt);
    snprintf(st_cfg, sizeof(st_cfg), "%s/config.json", st_dir);
    snprintf(st_bin, sizeof(st_bin), "%s/model.safetensors", st_dir);

    int is_native_st = (dt == KONT_DTYPE_F32 || dt == KONT_DTYPE_F16 ||
                        dt == KONT_DTYPE_BF16 || dt == KONT_DTYPE_FP8_E4M3);
    kont_dtype_t save_st_dt = is_native_st ? dt : KONT_DTYPE_F32;
    int saved = kont_model_save_hybrid_ssm_safetensors_dir(m_src, st_dir, (int32_t)save_st_dt,
                                                           split_qkv, per_expert_moe) &&
                kont_model_save_gguf(m_src, g_path, (int32_t)dt);
    kont_model_destroy(m_src);
    if (!saved) { unlink(st_cfg); unlink(st_bin); rmdir(st_dir); unlink(g_path); return 0; }

    kont_model_t *m_st   = kont_model_load(st_dir, "safetensors", kont_dtype_name(dt), 8u);
    kont_model_t *m_gguf = kont_model_load(g_path, "gguf", "auto", 8u);
    unlink(st_cfg); unlink(st_bin); rmdir(st_dir); unlink(g_path);
    if (!m_st || !m_gguf) { kont_model_destroy(m_st); kont_model_destroy(m_gguf); return 0; }

    int ok = (m_st->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
              m_st->ssm_n_layers == 3u && m_st->attn_n_layers == 1u &&
              m_st->weight_dtype == (uint32_t)dt &&
              kont_model_set_kv_dtype(m_st,   (int32_t)KONT_DTYPE_Q8_0) == 0 &&
              kont_model_set_kv_dtype(m_gguf, (int32_t)KONT_DTYPE_Q8_0) == 0);
    if (ok) {
        const uint32_t prefill_n = 11u;
        kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m_st));
        kont_engine_t *e_st = a ? kont_engine_create(backend_name, m_st,   a, 4u, 64u) : NULL;
        kont_engine_t *e_gg = a ? kont_engine_create(backend_name, m_gguf, a, 1u, 64u) : NULL;
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_st, 4u, 64u);
        kont_seq_t *s_st = a ? kont_seq_create(a, 8u) : NULL;
        kont_seq_t *s_gg = a ? kont_seq_create(a, 8u) : NULL;
        if (!a || !e_st || !e_gg || !bc || !s_st || !s_gg) {
            ok = 0;
        } else {
            for (uint32_t p = 0u; ok && p < prefill_n; ++p) {
                int32_t tok = (int32_t)((p * 19u + 7u + salt) % 128u);
                int32_t lg  = (p + 1u == prefill_n) ? 1 : 0;
                kont_batch_reset(bc); kont_batch_push(bc, s_st, p, tok, NULL);
                if (kont_engine_batch_exec(e_st, bc, 1, lg) != 1) { ok = 0; break; }
                kont_batch_reset(bc); kont_batch_push(bc, s_gg, p, tok, NULL);
                if (kont_engine_batch_exec(e_gg, bc, 1, lg) != 1) { ok = 0; break; }
            }
            if (ok) {
                const float *l_st = kont_engine_batch_logits_ptr(e_st, 0u);
                const float *l_gg = kont_engine_batch_logits_ptr(e_gg, 0u);
                if (!l_st || !l_gg || memcmp(l_st, l_gg, (size_t)m_st->vocab_size * sizeof(float)) != 0) {
                    ok = 0;
                }
            }
        }
        if (s_st) (void)kont_seq_release_all(s_st);
        if (s_gg) (void)kont_seq_release_all(s_gg);
        if (bc)   kont_batch_ctx_destroy(bc);
        if (e_st) kont_engine_destroy(e_st);
        if (e_gg) kont_engine_destroy(e_gg);
        if (a) {
            if (kont_arena_live_blocks(a) != 0u) ok = 0;
            kont_arena_destroy(a);
        }
    }
    kont_model_destroy(m_st);
    kont_model_destroy(m_gguf);
    return ok;
}

int32_t kont_verify_hybrid_ssm_safetensors_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    static const kont_dtype_t dtypes[] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K
    };
    const size_t nd = sizeof(dtypes) / sizeof(dtypes[0]);
    for (size_t i = 0u; i < nd; ++i) {
        int split_qkv = (int)(i & 1u);
        int per_exp   = (int)(i & 1u);
        if (!verify_hybrid_st_vs_gguf(backend_name, dtypes[i], split_qkv, per_exp, 1, (uint32_t)(i * 3u + 1u))) {
            return 0;
        }
    }
    if (!verify_hybrid_st_vs_gguf(backend_name, KONT_DTYPE_Q4_K_M, 1, 0, 1, 77u)) return 0;
    if (!verify_hybrid_st_vs_gguf(backend_name, KONT_DTYPE_BF16,   1, 0, 0, 88u)) return 0;
    return 1;
}

/* =========================================================================
 * Hybrid SSM SIMD Parallel CPU, Lazy Scratch & Metal Lineage-GQA Oracle
 * (`Kontinuum.HybridSsm.SimdLineageRollback`)
 * ========================================================================= */

static int verify_cpu_ssm_simd_and_scratch_once(uint32_t ssm_dv, uint64_t seed) {
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u,
        4u, 32u, ssm_dv, 4u, "SSSA",
        0u, 0u, 0u, 0u,
        128u, 16u, seed);
    if (!m) return 0;
    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t B = 8u;
    const uint32_t max_seq = 128u;
    kont_arena_t *a_ref = kont_arena_create(128u, kont_model_kv_block_bytes(m));
    kont_arena_t *a_par = kont_arena_create(128u, kont_model_kv_block_bytes(m));
    kont_batch_ctx_t *bc_ref = kont_batch_ctx_create(m, 16u, max_seq);
    kont_batch_ctx_t *bc_par = kont_batch_ctx_create(m, 16u, max_seq);
    int ok = (a_ref && a_par && bc_ref && bc_par &&
              kont_batch_ensure_spec_ssm_ring(bc_ref, m, 16u) &&
              kont_batch_ensure_spec_ssm_ring(bc_par, m, 16u));

    /* 2 distinct sequences x 4 consecutive positions each, scrambled across batch rows */
    kont_seq_t *s_ref[2] = { NULL, NULL };
    kont_seq_t *s_par[2] = { NULL, NULL };
    if (ok) {
        for (uint32_t s = 0u; s < 2u; ++s) {
            s_ref[s] = kont_seq_create(a_ref, 16u);
            s_par[s] = kont_seq_create(a_par, 16u);
            if (!s_ref[s] || !s_par[s]) { ok = 0; break; }
        }
    }

    /* Run 8 consecutive 4-token waves (spans block boundaries) checking:
     *   (1) 8-thread SIMD == 1-thread scalar literal `memcmp == 0` on logits & spec ring
     *   (2) Lazy CPU scratch allocates strictly once (`reallocs == 1`) across all waves */
    const size_t ring_bytes = (size_t)B * (size_t)m->ssm_n_layers * (size_t)kont_model_ssm_snapshot_bytes(m);
    for (uint32_t wave = 0u; ok && wave < 8u; ++wave) {
        uint32_t base_pos = wave * 4u;
        kont_batch_reset(bc_ref);
        kont_batch_reset(bc_par);
        bc_ref->spec_ssm_capture = 1;
        bc_par->spec_ssm_capture = 1;
        /* Push scrambled order: (seq1 pos+2, seq0 pos+3, seq1 pos+0, seq0 pos+1, ...) */
        static const uint32_t ord_seq[8] = { 1u, 0u, 1u, 0u, 0u, 1u, 0u, 1u };
        static const uint32_t ord_off[8] = { 2u, 3u, 0u, 1u, 2u, 3u, 0u, 1u };
        for (uint32_t r = 0u; r < B; ++r) {
            uint32_t si = ord_seq[r];
            uint32_t p  = base_pos + ord_off[r];
            int32_t tok = (int32_t)((p * 13u + si * 37u + 5u) % m->vocab_size);
            kont_batch_push(bc_ref, s_ref[si], p, tok, NULL);
            kont_batch_push(bc_par, s_par[si], p, tok, NULL);
        }
        int32_t n1 = kont_cpu_hybrid_ssm_batch_exec_ex(m, bc_ref, 1, 1, 1u, 1);
        int32_t n2 = kont_cpu_hybrid_ssm_batch_exec_ex(m, bc_par, 1, 1, 8u, 0);
        if (n1 != (int32_t)B || n2 != (int32_t)B) { ok = 0; break; }
        if (memcmp(bc_ref->logits, bc_par->logits, (size_t)B * (size_t)m->vocab_size * sizeof(float)) != 0) {
            ok = 0; break;
        }
        if (memcmp(bc_ref->spec_ssm_ring, bc_par->spec_ssm_ring, ring_bytes) != 0) {
            ok = 0; break;
        }
    }
    if (ok) {
        if (kont_batch_ctx_ssm_cpu_scratch_bytes(bc_par) == 0u ||
            kont_batch_ctx_ssm_cpu_scratch_reallocs(bc_par) != 1u) {
            ok = 0;
        }
    }

    for (uint32_t s = 0u; s < 2u; ++s) {
        if (s_ref[s]) (void)kont_seq_release_all(s_ref[s]);
        if (s_par[s]) (void)kont_seq_release_all(s_par[s]);
    }
    if (bc_ref) kont_batch_ctx_destroy(bc_ref);
    if (bc_par) kont_batch_ctx_destroy(bc_par);
    if (a_ref) { if (kont_arena_live_blocks(a_ref) != 0u) ok = 0; kont_arena_destroy(a_ref); }
    if (a_par) { if (kont_arena_live_blocks(a_par) != 0u) ok = 0; kont_arena_destroy(a_par); }
    kont_model_destroy(m);
    return ok;
}

static int verify_metal_hybrid_lineage_gqa_once(uint32_t B, uint32_t n_repos, uint32_t shared_toks) {
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 1024u, 16u, 4u, 1u,
        8u, 64u, 64u, 4u, "SSSA",
        0u, 0u, 0u, 0u,
        256u, 16u, 9101ULL + B);
    if (!m) return 0;
    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t max_seq = shared_toks + 64u;
    const uint32_t max_blks = (max_seq + 15u) / 16u + 4u;
    kont_arena_t *arena = kont_arena_create(512u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng_s8  = arena ? kont_engine_create("metal", m, arena, B + 16u, max_seq) : NULL;
    kont_engine_t *eng_lin = arena ? kont_engine_create("metal", m, arena, B + 16u, max_seq) : NULL;
    kont_batch_ctx_t *bc   = kont_batch_ctx_create(m, B + 16u, max_seq);
    kont_seq_t *spines[4]  = { NULL, NULL, NULL, NULL };
    kont_seq_t *seqs_s8[16]  = { NULL };
    kont_seq_t *seqs_lin[16] = { NULL };
    float *ref_logits = (float *)malloc((size_t)B * (size_t)m->vocab_size * sizeof(float));
    int ok = (arena && eng_s8 && eng_lin && bc && ref_logits && n_repos <= 4u && B <= 16u);

    /* Prefill distinct repo spines across shared_toks (multiple of 16) */
    for (uint32_t r = 0u; ok && r < n_repos; ++r) {
        spines[r] = kont_seq_create(arena, max_blks);
        if (!spines[r]) { ok = 0; break; }
        for (uint32_t p = 0u; ok && p < shared_toks; p += 16u) {
            uint32_t take = (shared_toks - p < 16u) ? (shared_toks - p) : 16u;
            kont_batch_reset(bc);
            for (uint32_t j = 0u; j < take; ++j) {
                int32_t tok = (int32_t)(((p + j) * 19u + r * 53u + 7u) % m->vocab_size);
                kont_batch_push(bc, spines[r], p + j, tok, NULL);
            }
            if (kont_engine_batch_exec(eng_s8, bc, 1, 0) != (int32_t)take) { ok = 0; break; }
        }
    }

    /* Fork B scrambled children from repo spines and advance private suffixes by 1..5 tokens */
    uint32_t child_pos[16];
    int32_t  child_tok[16];
    for (uint32_t b = 0u; ok && b < B; ++b) {
        uint32_t r = b % n_repos;
        seqs_s8[b]  = kont_seq_fork(spines[r]);
        seqs_lin[b] = kont_seq_fork(spines[r]);
        if (!seqs_s8[b] || !seqs_lin[b]) { ok = 0; break; }
        uint32_t priv = 1u + (b % 5u);
        for (uint32_t k = 0u; ok && k < priv; ++k) {
            int32_t tok = (int32_t)((b * 29u + k * 11u + 3u) % m->vocab_size);
            kont_batch_reset(bc); kont_batch_push(bc, seqs_s8[b],  shared_toks + k, tok, NULL);
            if (kont_engine_batch_exec(eng_s8,  bc, 1, 0) != 1) { ok = 0; break; }
            kont_batch_reset(bc); kont_batch_push(bc, seqs_lin[b], shared_toks + k, tok, NULL);
            if (kont_engine_batch_exec(eng_lin, bc, 1, 0) != 1) { ok = 0; break; }
        }
        child_pos[b] = shared_toks + priv;
        child_tok[b] = (int32_t)((b * 41u + 9u) % m->vocab_size);
    }

    /* Run Split-8 baseline vs Lineage-GQA via compiled execution policy hot-swap */
    if (ok) {
        kont_compiled_policy_t pol_s8, pol_lin;
        kont_compiled_policy_default(&pol_s8, 1u);
        pol_s8.fusion_flags &= ~KONT_POL_HYBRID_LINEAGE_GQA;
        if (!kont_engine_hotswap_policy(eng_s8, KONT_REGIME_MIXED, 1, &pol_s8)) ok = 0;
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) kont_batch_push(bc, seqs_s8[b], child_pos[b], child_tok[b], NULL);
        if (ok && kont_engine_batch_exec(eng_s8, bc, 1, 1) != (int32_t)B) {
            ok = 0;
        } else if (ok) {
            for (uint32_t b = 0u; b < B; ++b) {
                const float *lp = kont_engine_batch_logits_ptr(eng_s8, b);
                if (!lp) { ok = 0; break; }
                memcpy(ref_logits + (size_t)b * m->vocab_size, lp, (size_t)m->vocab_size * sizeof(float));
            }
        }

        kont_compiled_policy_default(&pol_lin, 1u);
        pol_lin.fusion_flags |= KONT_POL_HYBRID_LINEAGE_GQA;
        if (ok && !kont_engine_hotswap_policy(eng_lin, KONT_REGIME_MIXED, 1, &pol_lin)) ok = 0;
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) kont_batch_push(bc, seqs_lin[b], child_pos[b], child_tok[b], NULL);
        if (ok && kont_engine_batch_exec(eng_lin, bc, 1, 1) != (int32_t)B) ok = 0;
        if (ok) {
            for (uint32_t b = 0u; b < B; ++b) {
                const float *lp = kont_engine_batch_logits_ptr(eng_lin, b);
                if (!lp || memcmp(ref_logits + (size_t)b * m->vocab_size, lp, (size_t)m->vocab_size * sizeof(float)) != 0) {
                    ok = 0; break;
                }
            }
            if (kont_engine_lineage_gqa_batches(eng_lin) == 0ULL ||
                kont_engine_lineage_slabs_saved(eng_lin) == 0ULL) {
                ok = 0;
            }
            if (kont_batch_ctx_ssm_cpu_scratch_bytes(bc) != 0u) ok = 0;
        }
    }

    for (uint32_t b = 0u; b < B; ++b) {
        if (seqs_s8[b])  (void)kont_seq_release_all(seqs_s8[b]);
        if (seqs_lin[b]) (void)kont_seq_release_all(seqs_lin[b]);
    }
    for (uint32_t r = 0u; r < n_repos; ++r) {
        if (spines[r]) (void)kont_seq_release_all(spines[r]);
    }
    free(ref_logits);
    if (bc)      kont_batch_ctx_destroy(bc);
    if (eng_s8)  kont_engine_destroy(eng_s8);
    if (eng_lin) kont_engine_destroy(eng_lin);
    if (arena) {
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        kont_arena_destroy(arena);
    }
    kont_model_destroy(m);
    return ok;
}

int32_t kont_verify_hybrid_ssm_simd_lineage_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    if (strcmp(backend_name, "cpu") == 0) {
        /* Test non-multiple-of-8 tail (d_v=36) AND standard power-of-2 (d_v=64) */
        if (!verify_cpu_ssm_simd_and_scratch_once(36u, 7101ULL)) return 0;
        if (!verify_cpu_ssm_simd_and_scratch_once(64u, 7102ULL)) return 0;
        return 1;
    }
    if (strcmp(backend_name, "metal") == 0) {
        /* Test BOTH lineage_cow4 (B=4, 1 repo) and lineage_cow8 (B=8, 2 scrambled repos) */
        if (!verify_metal_hybrid_lineage_gqa_once(4u, 1u, 256u)) return 0;
        if (!verify_metal_hybrid_lineage_gqa_once(8u, 2u, 256u)) return 0;
        return 1;
    }
    return 0;
}

double kont_bench_hybrid_ssm_simd_lineage_ms(const char *backend_name,
                                             int32_t mode,
                                             uint32_t batch_size,
                                             uint32_t shared_ctx,
                                             uint32_t n_iters,
                                             uint64_t *slabs_saved_out) {
    if (slabs_saved_out) *slabs_saved_out = 0ULL;
    if (!backend_name || batch_size == 0u || batch_size > 32u || n_iters == 0u) return -1.0;
    const int is_cpu = (strcmp(backend_name, "cpu") == 0);
    /* Realistic Qwen3-Next Hybrid SSM geometry:
     *   - CPU:   H=512, 8 GQA heads (d=64), 8 SSM heads (64x64), SSSA
     *   - Metal: H=1024, 8 GQA heads (d=128, n_kv=2), 8 SSM heads (64x64), SSSA,
     *            with interleaved multi-repo COW swarms (`n_repos=2..4`) when `B >= 8`. */
    const uint32_t H = is_cpu ? 512u : 1024u;
    const uint32_t n_heads = 8u;
    const uint32_t n_kv = 2u;
    const uint32_t ssm_h = 8u;
    const uint32_t n_repos = (!is_cpu && batch_size >= 16u) ? 4u
                           : ((!is_cpu && batch_size >= 8u) ? 2u : 1u);
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, H, n_heads, n_kv, 1u,
        ssm_h, 64u, 64u, 4u, "SSSA",
        0u, 0u, 0u, 0u,
        256u, 16u, 9301ULL);
    if (!m) return -1.0;
    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t aligned_ctx = (shared_ctx / 16u) * 16u;
    const uint32_t max_seq = aligned_ctx + n_iters + 64u;
    const uint32_t max_blks = (max_seq + 15u) / 16u + 4u;
    const uint32_t arena_blks = n_repos * max_blks + batch_size * ((n_iters + 32u) / 16u + 4u) + 32u;
    kont_arena_t *arena = kont_arena_create(arena_blks, kont_model_kv_block_bytes(m));
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, batch_size + 32u, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, batch_size + 32u, max_seq);
    kont_seq_t *spines[4] = { NULL, NULL, NULL, NULL };
    kont_seq_t *seqs[32] = { NULL };
    int ok = (arena && eng && bc);

    for (uint32_t r = 0u; ok && r < n_repos; ++r) {
        spines[r] = kont_seq_create(arena, max_blks);
        if (!spines[r]) { ok = 0; break; }
        for (uint32_t p = 0u; ok && p < aligned_ctx; p += 32u) {
            uint32_t take = (aligned_ctx - p < 32u) ? (aligned_ctx - p) : 32u;
            kont_batch_reset(bc);
            for (uint32_t j = 0u; j < take; ++j) {
                kont_batch_push(bc, spines[r], p + j,
                                (int32_t)(((p + j) * 17u + r * 31u + 3u) % m->vocab_size), NULL);
            }
            if (kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)take) ok = 0;
        }
    }
    /* Round-robin interleaved arrival order across concurrent repositories/tenants */
    for (uint32_t b = 0u; ok && b < batch_size; ++b) {
        seqs[b] = kont_seq_fork(spines[b % n_repos]);
        if (!seqs[b]) ok = 0;
    }

    double elapsed_ms = -1.0;
    if (ok) {
        if (!is_cpu) {
            kont_compiled_policy_t pol;
            kont_compiled_policy_default(&pol, 1u);
            if (mode == 0) pol.fusion_flags &= ~KONT_POL_HYBRID_LINEAGE_GQA;
            else           pol.fusion_flags |= KONT_POL_HYBRID_LINEAGE_GQA;
            if (!kont_engine_hotswap_policy(eng, KONT_REGIME_MIXED, 1, &pol)) ok = 0;
        }
        /* 1 warmup step */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            kont_batch_push(bc, seqs[b], aligned_ctx, (int32_t)((b * 7u + 1u) % m->vocab_size), NULL);
        }
        int32_t wr = !ok ? 0
            : (is_cpu
               ? kont_cpu_hybrid_ssm_batch_exec_ex(m, bc, 1, 1, (mode == 0) ? 1u : 0u, (mode == 0) ? 1 : 0)
               : kont_engine_batch_exec(eng, bc, 1, 1));
        if (wr == (int32_t)batch_size) {
            uint64_t saved0 = kont_engine_lineage_slabs_saved(eng);
            struct timespec ts0, ts1;
            clock_gettime(CLOCK_MONOTONIC, &ts0);
            for (uint32_t it = 0u; ok && it < n_iters; ++it) {
                uint32_t pos = aligned_ctx + 1u + it;
                kont_batch_reset(bc);
                for (uint32_t b = 0u; b < batch_size; ++b) {
                    kont_batch_push(bc, seqs[b], pos, (int32_t)((pos * 13u + b * 5u) % m->vocab_size), NULL);
                }
                int32_t ran = is_cpu
                    ? kont_cpu_hybrid_ssm_batch_exec_ex(m, bc, 1, 1, (mode == 0) ? 1u : 0u, (mode == 0) ? 1 : 0)
                    : kont_engine_batch_exec(eng, bc, 1, 1);
                if (ran != (int32_t)batch_size) ok = 0;
            }
            clock_gettime(CLOCK_MONOTONIC, &ts1);
            if (ok) {
                elapsed_ms = (double)(ts1.tv_sec - ts0.tv_sec) * 1000.0 +
                             (double)(ts1.tv_nsec - ts0.tv_nsec) / 1e6;
                if (slabs_saved_out) *slabs_saved_out = kont_engine_lineage_slabs_saved(eng) - saved0;
            }
        }
    }

    for (uint32_t b = 0u; b < batch_size; ++b) {
        if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
    }
    for (uint32_t r = 0u; r < n_repos; ++r) {
        if (spines[r]) (void)kont_seq_release_all(spines[r]);
    }
    if (bc)    kont_batch_ctx_destroy(bc);
    if (eng)   kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);
    kont_model_destroy(m);
    return elapsed_ms;
}

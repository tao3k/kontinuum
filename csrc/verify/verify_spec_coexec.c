/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0013 Stage 2 Portable POSIX C11 0-ULP Conformance Oracle:
 *   Unified Co-Execution of Speculative Verification + Byte-DFA Stepping +
 *   Base-Bitset Intersection + SplitMix64 Seeded Sampling + Calibrated Logprobs
 *   + Pre-GPU Fail-Closed Unsat (Quint Spec #22, Lean Thms 72--74).
 */

#include "kont_internal.h"
#include "kont_dfa.h"
#include "kont_sampler.h"
#include "bpe_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

int32_t kont_verify_spec_coexec_dfa_sampling_0ulp(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;
    kont_dtype_t dt = (kont_dtype_t)dtype_int;
    if (dt < KONT_DTYPE_F32 || dt >= KONT_DTYPE_COUNT) return 0;

    const uint32_t V = 64u;
    kont_model_t *m = kont_build_spec_test_model(dt, V, 0xC0ECEC2026000013ULL);
    if (!m) return 0;

    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(256u, bsz);
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, 32u, 128u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 32u, 128u);
    kont_spec_wave_t *wave = kont_spec_wave_create(8u, 6u);
    if (!arena || !eng || !bc || !wave) {
        kont_spec_wave_destroy(wave); kont_batch_ctx_destroy(bc);
        kont_engine_destroy(eng); kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    /* Build synthetic 64-token tokenizer: token 0 = EOS, tokens 1..63 = single ASCII byte (33 + id). */
    kont_tokenizer_t tok;
    memset(&tok, 0, sizeof(tok));
    char piece_buf[64][2];
    char *piece_ptrs[64];
    uint32_t piece_lens[64];
    for (uint32_t id = 0u; id < V; ++id) {
        piece_buf[id][0] = (char)(33u + id);
        piece_buf[id][1] = '\0';
        piece_ptrs[id] = piece_buf[id];
        piece_lens[id] = 1u;
    }
    tok.num_tokens = V;
    tok.eos_id = 0;
    tok.id_to_utf8 = piece_ptrs;
    tok.id_to_utf8_len = piece_lens;

    /* 4-state cyclic Byte-DFA (states 0->1->2->0 + dead/unsat state 3):
     *   state 0 allows tokens 1..20 -> state 1
     *   state 1 allows tokens 21..40 -> state 2
     *   state 2 allows tokens 41..63 -> state 0 (accepting)
     *   state 3 allows NO tokens and is non-accepting (fail-closed unsat). */
    kont_dfa_t *dfa = kont_dfa_create(4u, 0);
    kont_bitset_t *ban_mask = kont_bitset_create(V);
    if (!dfa || !ban_mask) {
        kont_bitset_destroy(ban_mask); kont_dfa_destroy(dfa);
        kont_spec_wave_destroy(wave); kont_batch_ctx_destroy(bc);
        kont_engine_destroy(eng); kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }
    kont_dfa_set_trans_range(dfa, 0, 34u, 53u, 1); /* ids 1..20 */
    kont_dfa_set_trans_range(dfa, 1, 54u, 73u, 2); /* ids 21..40 */
    kont_dfa_set_trans_range(dfa, 2, 74u, 96u, 0); /* ids 41..63 */
    /* Keep states 0..2 non-accepting so 9-step cycle never terminates early on EOS (id=0). */
    kont_bitset_set_all(ban_mask);
    /* Ban a handful of tokens to exercise `dfa_mask(s_j) ∩ base_mask` intersection. */
    for (uint32_t b = 1u; b < V; b += 7u) kont_bitset_ban(ban_mask, b);

    int32_t ok = 1;
    const uint32_t plen = 6u;
    const uint32_t n_steps = 9u;
    const uint64_t seed0 = 0x123456789ABCDEF0ULL;

    /* Build shared prompt spine (`plen` tokens). */
    kont_seq_t *spine = kont_seq_create(arena, 16u);
    kont_batch_reset(bc);
    for (uint32_t p = 0u; p < plen; ++p) {
        kont_batch_push(bc, spine, p, (int32_t)(5u + p * 3u), NULL);
    }
    if (kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)plen) ok = 0;

    /* 1. Compute exact serial (w=0) reference trajectories for:
     *    - Ref 0: Byte-DFA + temp=0.8 + top_p=0.9 + min_p=0.05 + top_k=12 +
     *             rep_pen=1.15 + presence_penalty=0.5 + frequency_penalty=0.3 +
     *             logit_bias (incl. +100 on DFA-forbidden token 1 -> mask dominance!) +
     *             choice_seed(seed0, 2) + logprobs(top 4)
     *    - Ref 1: Byte-DFA + ban_mask intersection + greedy + logprobs(top 3) */
    const int32_t bias_ids[2]  = { 1, 22 }; /* id=1 is forbidden in state 1/2, id=22 allowed in state 1 */
    const double  bias_vals[2] = { 100.0, 1.25 };
    const uint64_t seed_r0 = kont_sampler_choice_seed(seed0, 2u);
    int32_t  ref_tok[2][12];
    uint64_t ref_h[2][12];
    double   ref_lp[2][12];
    int32_t  ref_top_cnt[2][12];
    int32_t  ref_top_id[2][12][KONT_SAMPLER_MAX_TOP_LOGPROBS];
    double   ref_top_lp[2][12][KONT_SAMPLER_MAX_TOP_LOGPROBS];
    int32_t  ref_dfa_end[2] = {0, 0};

    for (uint32_t r = 0u; r < 2u && ok; ++r) {
        kont_seq_t *sref = kont_seq_fork(spine);
        int32_t cur_tok = (int32_t)(5u + (plen - 1u) * 3u);
        int32_t cur_s = 0;
        int32_t hist_rev[32];
        uint32_t hlen = 0u;
        for (uint32_t t = 0u; t < n_steps && ok; ++t) {
            kont_bitset_t *dm = kont_dfa_get_state_mask(dfa, &tok, V, cur_s);
            kont_bitset_t *inter = NULL;
            const kont_bitset_t *em = dm;
            if (r == 1u && dm) {
                inter = kont_bitset_create(V);
                kont_bitset_intersect(inter, dm, ban_mask);
                em = inter;
            }
            kont_batch_reset(bc);
            kont_batch_push(bc, sref, plen + t, cur_tok, em);
            if (kont_engine_batch_exec(eng, bc, 1, 3) != 1) {
                ok = 0;
            } else {
                int32_t hbuf[32];
                for (uint32_t k = 0u; k < hlen; ++k) hbuf[k] = hist_rev[hlen - 1u - k];
                kont_sampler_cfg_t scfg;
                memset(&scfg, 0, sizeof(scfg));
                scfg.temperature        = (r == 0u ? 0.8 : 0.0);
                scfg.top_p              = (r == 0u ? 0.9 : 1.0);
                scfg.min_p              = (r == 0u ? 0.05 : 0.0);
                scfg.top_k              = (r == 0u ? 12 : 0);
                scfg.repetition_penalty = (r == 0u ? 1.15 : 1.0);
                scfg.presence_penalty   = (r == 0u ? 0.5 : 0.0);
                scfg.frequency_penalty  = (r == 0u ? 0.3 : 0.0);
                scfg.seed               = (r == 0u ? seed_r0 : seed0);
                scfg.step               = t;
                scfg.top_n              = (r == 0u ? 4 : 3);
                scfg.bias_ids           = (r == 0u ? bias_ids : NULL);
                scfg.bias_vals          = (r == 0u ? bias_vals : NULL);
                scfg.bias_len           = (r == 0u ? 2u : 0u);
                int32_t y = kont_engine_sample_batch_row_ex(
                    eng, 0u, em, (r == 0u ? hbuf : NULL), (r == 0u ? hlen : 0u), &scfg,
                    &ref_lp[r][t], ref_top_id[r][t], ref_top_lp[r][t], &ref_top_cnt[r][t]);
                ref_tok[r][t] = y;
                ref_h[r][t] = kont_engine_batch_logits_fnv64(eng, 0u);
                if (y <= 0) {
                    ok = 0;
                } else {
                    cur_s = kont_dfa_step_token(dfa, &tok, cur_s, y);
                    if (cur_s < 0) ok = 0;
                    hist_rev[hlen++] = y;
                    cur_tok = y;
                }
            }
            kont_bitset_destroy(inter);
        }
        ref_dfa_end[r] = cur_s;
        kont_seq_release_all(sref);
    }

    /* 2. Run coalesced speculative co-execution wave across Req 0 + Req 1 + Req 2 (unsat state 3),
     *    injecting exact-match drafts, DFA-illegal drafts (pruned pre-GPU), and partial-reject drafts. */
    if (ok) {
        kont_seq_t *s_spec[3];
        s_spec[0] = kont_seq_fork(spine);
        s_spec[1] = kont_seq_fork(spine);
        s_spec[2] = kont_seq_fork(spine);
        int32_t cur_tok[2] = { (int32_t)(5u + (plen - 1u) * 3u), (int32_t)(5u + (plen - 1u) * 3u) };
        int32_t cur_s[2] = { 0, 0 };
        uint32_t step[2] = { 0u, 0u };
        int32_t hist_rev[2][32];
        int unsat_checked = 0;

        int32_t  out_toks[3 * 7];
        uint32_t out_cnts[3];
        uint32_t out_eff_w[3];
        uint64_t out_h[3 * 7];
        double   out_lp[3 * 7];
        int32_t  out_tcnt[3 * 7];
        int32_t  out_tid[3 * 7 * KONT_SAMPLER_MAX_TOP_LOGPROBS];
        double   out_tlp[3 * 7 * KONT_SAMPLER_MAX_TOP_LOGPROBS];

        for (uint32_t round = 0u; round < 16u && ok && (step[0] < n_steps || step[1] < n_steps); ++round) {
            kont_spec_wave_reset(wave);
            uint32_t map_r[3];
            uint32_t n_pushed = 0u;

            for (uint32_t r = 0u; r < 2u; ++r) {
                if (step[r] >= n_steps) continue;
                uint32_t rem = n_steps - step[r] - 1u;
                uint32_t w = (rem > 4u) ? 4u : rem;
                int32_t drafts[6];
                for (uint32_t j = 0u; j < w; ++j) {
                    if (round == 0u && j < 2u) {
                        drafts[j] = ref_tok[r][step[r] + j]; /* multi-token accept across DFA states */
                    } else if (round == 0u && j == 2u) {
                        drafts[j] = 1; /* intentionally DFA-illegal in state 2 -> pruned pre-GPU */
                    } else if (round == 1u) {
                        drafts[j] = ref_tok[r][step[r] + j]; /* full accept */
                    } else {
                        drafts[j] = ref_tok[r][step[r] + j];
                        if (j == 1u) drafts[j] = (drafts[j] == 22 ? 23 : 22); /* partial reject */
                    }
                }
                int32_t hbuf[32];
                for (uint32_t k = 0u; k < step[r]; ++k) hbuf[k] = hist_rev[r][step[r] - 1u - k];
                kont_spec_coexec_t cx;
                memset(&cx, 0, sizeof(cx));
                cx.dfa = dfa;
                cx.tok = &tok;
                cx.dfa_state = cur_s[r];
                cx.eos_id = 0;
                cx.use_host_sampler = 1;
                cx.temperature        = (r == 0u ? 0.8 : 0.0);
                cx.top_p              = (r == 0u ? 0.9 : 1.0);
                cx.min_p              = (r == 0u ? 0.05 : 0.0);
                cx.top_k              = (r == 0u ? 12 : 0);
                cx.repetition_penalty = (r == 0u ? 1.15 : 1.0);
                cx.presence_penalty   = (r == 0u ? 0.5 : 0.0);
                cx.frequency_penalty  = (r == 0u ? 0.3 : 0.0);
                cx.seed               = (r == 0u ? seed_r0 : seed0);
                cx.base_step          = step[r];
                cx.want_logprobs      = 1;
                cx.top_n              = (r == 0u ? 4 : 3);
                cx.hist_ids           = (r == 0u ? hbuf : NULL);
                cx.hist_len           = (r == 0u ? step[r] : 0u);
                cx.bias_ids           = (r == 0u ? bias_ids : NULL);
                cx.bias_vals          = (r == 0u ? bias_vals : NULL);
                cx.bias_len           = (r == 0u ? 2u : 0u);
                if (kont_spec_wave_push_coexec(wave, s_spec[r], plen + step[r], cur_tok[r],
                                               drafts, w, (r == 1u ? ban_mask : NULL), &cx) < 0) {
                    ok = 0; break;
                }
                map_r[n_pushed++] = r;
            }
            if (!unsat_checked && ok) {
                /* Req 2 starts in dead DFA state 3 -> MUST fail closed pre-GPU with token -1 & eff_w 0. */
                int32_t d_unsat[2] = { 2, 22 };
                kont_spec_coexec_t cx_u;
                memset(&cx_u, 0, sizeof(cx_u));
                cx_u.dfa = dfa;
                cx_u.tok = &tok;
                cx_u.dfa_state = 3;
                cx_u.eos_id = 0;
                cx_u.use_host_sampler = 1;
                cx_u.temperature = 0.7;
                cx_u.top_p = 1.0;
                cx_u.repetition_penalty = 1.0;
                cx_u.seed = seed0;
                if (kont_spec_wave_push_coexec(wave, s_spec[2], plen, 5, d_unsat, 2u, NULL, &cx_u) < 0) {
                    ok = 0;
                } else {
                    map_r[n_pushed++] = 2u;
                }
            }
            if (!ok) break;

            int32_t ran = kont_spec_wave_exec_ex(
                wave, eng, bc, 1, 1,
                out_toks, out_cnts, out_eff_w, out_h,
                out_lp, out_tcnt, out_tid, out_tlp);
            if (ran != (int32_t)n_pushed) { ok = 0; break; }

            for (uint32_t p = 0u; p < n_pushed && ok; ++p) {
                uint32_t r = map_r[p];
                uint32_t base = p * 7u;
                if (r == 2u) {
                    if (out_cnts[p] != 1u || out_toks[base] != -1 || out_eff_w[p] != 0u) ok = 0;
                    unsat_checked = 1;
                    continue;
                }
                if (round == 0u && out_eff_w[p] != 2u) ok = 0; /* DFA-illegal draft[2]=1 pruned pre-GPU */
                if (round == 0u && out_cnts[p] != 3u) ok = 0;  /* y0==d0, y1==d1, plus bonus y2 -> 3 tokens */
                for (uint32_t i = 0u; i < out_cnts[p] && step[r] < n_steps && ok; ++i) {
                    uint32_t t = step[r];
                    uint32_t slot = base + i;
                    int32_t got_y = out_toks[slot];
                    if (got_y != ref_tok[r][t] || out_h[slot] != ref_h[r][t]) ok = 0;
                    if (fabs(out_lp[slot] - ref_lp[r][t]) > 1e-12) ok = 0;
                    if (out_tcnt[slot] != ref_top_cnt[r][t]) ok = 0;
                    for (int32_t k = 0; k < out_tcnt[slot] && ok; ++k) {
                        uint32_t tidx = slot * KONT_SAMPLER_MAX_TOP_LOGPROBS + (uint32_t)k;
                        if (out_tid[tidx] != ref_top_id[r][t][k] ||
                            fabs(out_tlp[tidx] - ref_top_lp[r][t][k]) > 1e-12) {
                            ok = 0;
                        }
                    }
                    cur_s[r] = kont_dfa_step_token(dfa, &tok, cur_s[r], got_y);
                    hist_rev[r][step[r]] = got_y;
                    cur_tok[r] = got_y;
                    step[r]++;
                }
            }
        }

        if (ok && (!unsat_checked || step[0] != n_steps || step[1] != n_steps ||
                   cur_s[0] != ref_dfa_end[0] || cur_s[1] != ref_dfa_end[1])) {
            ok = 0;
        }
        kont_seq_release_all(s_spec[0]);
        kont_seq_release_all(s_spec[1]);
        kont_seq_release_all(s_spec[2]);
    }

    kont_seq_release_all(spine);
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_bitset_destroy(ban_mask);
    kont_dfa_destroy(dfa);
    kont_spec_wave_destroy(wave);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

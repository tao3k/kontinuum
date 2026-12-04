/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0071 Step 1: Speculative & Looped Self-Speculation 0-ULP Conformance
 * Test Fixtures (relocated from retired csrc/core/{speculative,looped_self_spec,
 * looped_self_spec_batch}.c so csrc/core/ holds zero test harness code).
 */

#include "kont_internal.h"
#include "looped_depth.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static uint8_t *pack_q4_soa_from_f32(const float *src, uint32_t rows, uint32_t cols) {
    if (!src || (cols & 31u) != 0u) return NULL;
    size_t qs_off = kont_q4_qs_bytes(rows, cols);
    uint8_t *buf = kont_alloc_aligned_u8(kont_q4_matrix_bytes(rows, cols));
    if (!buf) return NULL;
    uint8_t  *qs = buf;
    uint16_t *sc = (uint16_t *)(buf + qs_off);
    uint32_t nb = cols / 32u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *p = src + (size_t)r * cols + (size_t)b * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float v = (p[i] < 0.0f) ? -p[i] : p[i];
                if (v > amax) amax = v;
            }
            float d = (amax > 0.0f) ? (amax / 7.0f) : 0.0f;
            float inv = (d > 0.0f) ? (1.0f / d) : 0.0f;
            size_t bi = (size_t)r * nb + b;
            sc[bi] = kont_pack_f16(d);
            uint8_t *qdst = qs + bi * 16u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                int q0 = (int)(p[i * 2u + 0u] * inv + 8.5f);
                int q1 = (int)(p[i * 2u + 1u] * inv + 8.5f);
                if (q0 < 0) q0 = 0; else if (q0 > 15) q0 = 15;
                if (q1 < 0) q1 = 0; else if (q1 > 15) q1 = 15;
                qdst[i] = (uint8_t)((q0 & 0xF) | ((q1 & 0xF) << 4));
            }
        }
    }
    return buf;
}

kont_model_t *kont_build_spec_test_model(kont_dtype_t dt, uint32_t vocab_size, uint64_t seed) {
    if (dt == KONT_DTYPE_F32) {
        return kont_model_create(2u, 64u, 4u, 2u, 128u, vocab_size, 4u, seed);
    }
    kont_model_t *base = kont_model_create(2u, 256u, 4u, 2u, 256u, vocab_size, 4u, seed);
    if (!base) return NULL;
    if (dt == KONT_DTYPE_Q4_0) {
        kont_model_t *qm = kont_alloc_empty_model(2u, 256u, 4u, 2u, 256u, vocab_size, 4u);
        if (!qm) { kont_model_destroy(base); return NULL; }
        qm->weight_dtype = (uint32_t)KONT_DTYPE_Q4_0;
        qm->rms_eps = base->rms_eps;
        qm->rope_theta = base->rope_theta;
        qm->rms_final = kont_alloc_aligned_f32(256u);
        if (qm->rms_final) memcpy(qm->rms_final, base->rms_final, 256u * sizeof(float));
        qm->tok_embed_q4 = pack_q4_soa_from_f32(base->tok_embed, vocab_size, 256u);
        qm->lm_head_q4   = pack_q4_soa_from_f32(base->lm_head,   vocab_size, 256u);
        int ok = (qm->rms_final && qm->tok_embed_q4 && qm->lm_head_q4);
        for (uint32_t l = 0u; ok && l < 2u; ++l) {
            kont_layer_weights_t *sl = &base->layers[l];
            kont_layer_weights_t *dl = &qm->layers[l];
            dl->rms_att = kont_alloc_aligned_f32(256u);
            dl->rms_ffn = kont_alloc_aligned_f32(256u);
            if (dl->rms_att) memcpy(dl->rms_att, sl->rms_att, 256u * sizeof(float));
            if (dl->rms_ffn) memcpy(dl->rms_ffn, sl->rms_ffn, 256u * sizeof(float));
            dl->wq_q4     = pack_q4_soa_from_f32(sl->wq,     256u, 256u);
            dl->wk_q4     = pack_q4_soa_from_f32(sl->wk,     128u, 256u);
            dl->wv_q4     = pack_q4_soa_from_f32(sl->wv,     128u, 256u);
            dl->wo_q4     = pack_q4_soa_from_f32(sl->wo,     256u, 256u);
            dl->w_gate_q4 = pack_q4_soa_from_f32(sl->w_gate, 256u, 256u);
            dl->w_up_q4   = pack_q4_soa_from_f32(sl->w_up,   256u, 256u);
            dl->w_down_q4 = pack_q4_soa_from_f32(sl->w_down, 256u, 256u);
            if (!dl->rms_att || !dl->rms_ffn || !dl->wq_q4 || !dl->wk_q4 || !dl->wv_q4 ||
                !dl->wo_q4 || !dl->w_gate_q4 || !dl->w_up_q4 || !dl->w_down_q4) ok = 0;
        }
        kont_model_destroy(base);
        if (!ok) { kont_model_destroy(qm); return NULL; }
        return qm;
    }
    static _Atomic uint64_t s_spec_tmp_seq = 0u;
    uint64_t seq = atomic_fetch_add_explicit(&s_spec_tmp_seq, 1u, memory_order_relaxed);
    char tmp[160];
    snprintf(tmp, sizeof(tmp), "/tmp/kont-spec-parity-%ld-%llu.gguf",
             (long)getpid(), (unsigned long long)seq);
    int saved = kont_model_save_gguf(base, tmp, dt);
    kont_model_destroy(base);
    if (!saved) return NULL;
    kont_model_t *m = kont_model_load(tmp, "gguf", kont_dtype_name(dt), 4u);
    remove(tmp);
    return m;
}

int32_t kont_verify_speculative_cow_parity(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || backend_name[0] == '\0') backend_name = "auto";
    kont_model_t *m = kont_build_spec_test_model((kont_dtype_t)dtype_int, 64u, 7777ULL);
    if (!m) return 0;

    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(128u, bsz);
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, 16u, 64u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 16u, 64u);
    if (!arena || !eng || !bc) {
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(eng);
        kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    kont_seq_t *s_serial = kont_seq_create(arena, 32u);
    kont_seq_t *s_spec   = kont_seq_create(arena, 32u);
    int ok = (s_serial != NULL && s_spec != NULL);

    /* 1. Serial B=1 greedy reference for 16 steps across 4 KV slab boundaries (tpb=4). */
    int32_t serial_toks[17];
    serial_toks[0] = 3;
    for (uint32_t p = 0u; ok && p < 16u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_serial, p, serial_toks[p], NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
        serial_toks[p + 1u] = kont_batch_result_token(bc, 0u);
    }

    /* 2. Speculative COW verify with a mix of exact, partial-match, and all-wrong drafts! */
    int32_t spec_toks[24];
    spec_toks[0] = 3;
    uint32_t pos = 0u;
    uint32_t round = 0u;
    while (ok && pos < 16u) {
        int32_t drafts[4];
        uint32_t dlen = 4u;
        if (pos + dlen > 15u) dlen = (pos < 15u) ? (15u - pos) : 0u;
        if (round == 0u) {
            /* Partial match: 2 right, 3rd wrong (forces mid-window COW rollback!) */
            for (uint32_t i = 0u; i < dlen; ++i) {
                drafts[i] = (i < 2u) ? serial_toks[pos + 1u + i] : ((serial_toks[pos + 1u + i] + 7) % 64);
            }
        } else if (round == 1u) {
            /* Full 100% match across slab boundary! */
            for (uint32_t i = 0u; i < dlen; ++i) drafts[i] = serial_toks[pos + 1u + i];
        } else {
            /* Complete mismatch on first draft (must still advance by exact bonus token!) */
            for (uint32_t i = 0u; i < dlen; ++i) drafts[i] = (serial_toks[pos + 1u + i] + 13) % 64;
        }
        int32_t out[8];
        int32_t acc = kont_engine_spec_verify_step(eng, bc, s_spec, pos, spec_toks[pos],
                                                   drafts, dlen, NULL, 1, out);
        if (acc <= 0) { ok = 0; break; }
        for (int32_t j = 0; j < acc && pos < 16u; ++j) {
            spec_toks[pos + 1u] = out[j];
            if (spec_toks[pos + 1u] != serial_toks[pos + 1u]) { ok = 0; break; }
            pos++;
        }
        round++;
    }

    /* 3. Verify next-step logit FNV64 hash is bit-for-bit identical after speculative commits! */
    if (ok) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_serial, 16u, serial_toks[16], NULL);
        kont_batch_push(bc, s_spec,   16u, spec_toks[16],   NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 2 ||
            kont_engine_batch_logits_fnv64(eng, 0u) != kont_engine_batch_logits_fnv64(eng, 1u)) {
            ok = 0;
        }
    }

    kont_seq_release_all(s_serial);
    kont_seq_release_all(s_spec);
    /* Exact zero-leak verification (Lean Theorem 26 & Quint Spec #7). */
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;

    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

/* =========================================================================
 * 4. Multi-Branch COW Tree + Active Bitset + Bitwise Logits FNV64 Oracle
 *    (Quint Spec #8 & Lean Theorems 29-30)
 * ========================================================================= */

int32_t kont_verify_speculative_tree_cow_parity(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || backend_name[0] == '\0') backend_name = "auto";
    /* Use vocab_size = 2560 with `id % 8 != 0` allowed (popcount = 2240 > 2048)
     * so Metal exercises the full dense 0-ULP vec4/b4 LM-Head + 152k-style GPU
     * bitset argmax AND writes real non-zero FP32 logits for bitwise FNV64 comparison! */
    kont_model_t *m = kont_build_spec_test_model((kont_dtype_t)dtype_int, 2560u, 9001ULL);
    if (!m) return 0;

    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(192u, bsz);
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, 32u, 64u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 32u, 64u);
    kont_bitset_t *mask = kont_bitset_create(m->vocab_size);
    if (!arena || !eng || !bc || !mask) {
        kont_bitset_destroy(mask);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(eng);
        kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }
    kont_bitset_set_all(mask);
    for (uint32_t v = 0u; v < m->vocab_size; v += 8u) kont_bitset_ban(mask, v);

    kont_seq_t *s_serial = kont_seq_create(arena, 32u);
    kont_seq_t *s_tree   = kont_seq_create(arena, 32u);
    int ok = (s_serial != NULL && s_tree != NULL);

    /* 1. Serial masked B=1 reference: record BOTH token IDs AND full FP32 logit FNV64 hashes! */
    int32_t  serial_toks[17];
    uint64_t serial_hashes[16];
    serial_toks[0] = 5;
    for (uint32_t p = 0u; ok && p < 16u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_serial, p, serial_toks[p], mask);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
        serial_toks[p + 1u] = kont_batch_result_token(bc, 0u);
        serial_hashes[p]    = kont_engine_batch_logits_fnv64(eng, 0u);
        if ((serial_toks[p + 1u] % 8) == 0 || serial_hashes[p] == 0ULL) { ok = 0; break; }
    }

    /* 2. Multi-branch M=3 COW tree verify WITH active bitset mask:
     *    - Round 0: Branch 1 wins completely (branches 0 & 2 pruned!)
     *    - Round 1: Branch 2 wins partially (2 tokens match, 3rd mismatches!)
     *    - Round 2: ALL 3 branches miss (0-match fallback commits bonus token!) */
    int32_t tree_toks[24];
    tree_toks[0] = 5;
    uint32_t pos = 0u, round = 0u;
    while (ok && pos < 16u) {
        uint32_t w = 3u;
        if (pos + w > 15u) w = (pos < 15u) ? (15u - pos) : 0u;
        int32_t btoks[3 * 3];
        uint32_t blens[3] = {w, w, w};
        for (uint32_t b = 0u; b < 3u; ++b) {
            for (uint32_t j = 0u; j < w; ++j) {
                int32_t truth = serial_toks[pos + 1u + j];
                int32_t wrong = (truth + (int32_t)(b * 5u + 2u)) % (int32_t)m->vocab_size;
                if (round == 0u && b == 1u) {
                    btoks[b * 3u + j] = truth;
                } else if (round == 1u && b == 2u) {
                    btoks[b * 3u + j] = (j < 2u) ? truth : wrong;
                } else {
                    btoks[b * 3u + j] = wrong;
                }
            }
        }
        int32_t out_t[8];
        uint64_t out_h[8];
        int32_t win = -1;
        int32_t acc = kont_engine_spec_tree_verify_step(
            eng, bc, s_tree, pos, tree_toks[pos],
            btoks, blens, (w > 0u) ? 3u : 0u, 3u,
            mask, 1, 1, out_t, &win, out_h);
        if (acc <= 0) { ok = 0; break; }
        if (round == 0u && w == 3u && win != 1) { ok = 0; break; }
        if (round == 1u && w == 3u && win != 2) { ok = 0; break; }
        for (int32_t j = 0; j < acc && pos < 16u; ++j) {
            tree_toks[pos + 1u] = out_t[j];
            if (tree_toks[pos + 1u] != serial_toks[pos + 1u]) { ok = 0; break; }
            if (out_h[j] != serial_hashes[pos]) { ok = 0; break; }
            pos++;
        }
        round++;
    }

    kont_seq_release_all(s_serial);
    kont_seq_release_all(s_tree);
    /* Exact zero-leak verification across all pruned sibling branches (Lean Thm 30). */
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;

    kont_bitset_destroy(mask);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

/* =========================================================================
 * 5. Bit-Accurate Conformance Self-Test (Coupled + Decoupled + Self-Spec + MTP)
 * ========================================================================= */

static int32_t verify_looped_self_spec_mode(const char *bk, uint32_t decoupled) {
    const char *sched = "SSSA";
    kont_model_t *m_ref  = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7711ULL);
    kont_model_t *m_spec = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7711ULL);
    if (!m_ref || !m_spec) {
        kont_model_destroy(m_ref); kont_model_destroy(m_spec);
        return 0;
    }
    int ok = 1;
    if (!kont_model_attach_synthetic_looped_adapter(m_ref,  1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9001ULL) ||
        !kont_model_attach_synthetic_looped_adapter(m_spec, 1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9001ULL)) {
        ok = 0;
    }
    if (ok && (kont_model_set_ssm_pool_config(m_ref,  0u, decoupled) != 0 ||
               kont_model_set_ssm_pool_config(m_spec, 0u, decoupled) != 0)) {
        ok = 0;
    }
    if (ok && decoupled) {
        if (kont_model_has_mtp_head(m_spec) != 0u) ok = 0;
        if (ok && (!kont_model_attach_synthetic_mtp_head(m_spec, 1337ULL) ||
                   kont_model_has_mtp_head(m_spec) != 1u)) ok = 0;
    }
    if (ok) {
        uint64_t ep0 = atomic_load_explicit(&m_spec->loop_adapter->fold_epoch, memory_order_acquire);
        if (!kont_model_set_loop_passes(m_spec, 1u) ||
            !kont_model_set_loop_passes(m_spec, 3u)) ok = 0;
        uint64_t ep1 = atomic_load_explicit(&m_spec->loop_adapter->fold_epoch, memory_order_acquire);
        if (ep0 != ep1) ok = 0;
    }

    kont_arena_t *a_ref  = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_ref))  : NULL;
    kont_arena_t *a_spec = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_spec)) : NULL;
    if (ok && (!a_ref || !a_spec)) ok = 0;
    if (ok && decoupled &&
        (kont_arena_attach_ssm_pool(a_ref,  8u, kont_model_ssm_pool_slot_bytes(m_ref))  != 0 ||
         kont_arena_attach_ssm_pool(a_spec, 8u, kont_model_ssm_pool_slot_bytes(m_spec)) != 0)) {
        ok = 0;
    }
    kont_engine_t *e_ref  = ok ? kont_engine_create(bk, m_ref,  a_ref,  16u, 64u) : NULL;
    kont_engine_t *e_spec = ok ? kont_engine_create(bk, m_spec, a_spec, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_ref  = ok ? kont_batch_ctx_create(m_ref,  16u, 64u) : NULL;
    kont_batch_ctx_t *bc_spec = ok ? kont_batch_ctx_create(m_spec, 16u, 64u) : NULL;
    if (!e_ref || !e_spec || !bc_ref || !bc_spec) ok = 0;

    if (ok) {
        kont_seq_t *s_ref  = kont_seq_create(a_ref,  16u);
        kont_seq_t *s_spec = kont_seq_create(a_spec, 16u);
        const int32_t prompt[3] = {7, 19, 31};
        kont_batch_reset(bc_ref); kont_batch_reset(bc_spec);
        for (uint32_t p = 0u; p < 3u; ++p) {
            kont_batch_push(bc_ref,  s_ref,  p, prompt[p], NULL);
            kont_batch_push(bc_spec, s_spec, p, prompt[p], NULL);
        }
        if (kont_engine_batch_exec(e_ref,  bc_ref,  1, 1) != 3 ||
            kont_engine_batch_exec(e_spec, bc_spec, 1, 1) != 3) ok = 0;

        /* Decode 10 tokens serially at T=3 (`ref`) across tpb=4 block boundaries. */
        int32_t ref_out[12], spec_out[12];
        int32_t tok_r = kont_batch_result_token(bc_ref, 2u);
        int32_t tok_s = kont_batch_result_token(bc_spec, 2u);
        if (ok && tok_r != tok_s) ok = 0;

        uint32_t pos_r = 3u;
        for (uint32_t k = 0u; ok && k < 10u; ++k) {
            kont_batch_reset(bc_ref);
            kont_batch_push(bc_ref, s_ref, pos_r, tok_r, NULL);
            if (kont_engine_batch_exec(e_ref, bc_ref, 1, 1) != 1) { ok = 0; break; }
            tok_r = kont_batch_result_token(bc_ref, 0u);
            ref_out[k] = tok_r;
            pos_r++;
        }

        /* First 8 tokens via Wave B3-B Prelude+Core0 Skip self-speculation (T=1 -> T=3)! */
        uint32_t pos_s = 3u, produced = 0u;
        while (ok && produced < 8u) {
            uint32_t rem = 8u - produced;
            uint32_t w = (rem > 3u) ? 3u : (rem - 1u);
            int32_t step_acc[16];
            uint32_t drafted = 0u;
            int32_t n = kont_engine_looped_self_spec_step(
                e_spec, bc_spec, s_spec, pos_s, tok_s, 1u, w, 0.0f,
                NULL, 0u, NULL, 1, step_acc, &drafted);
            if (n < 1) { ok = 0; break; }
            for (int32_t j = 0; j < n && produced < 8u; ++j) {
                spec_out[produced++] = step_acc[j];
                tok_s = step_acc[j];
                pos_s++;
            }
        }
        uint64_t skips_after_spec = kont_batch_looped_prelude_skips(bc_spec);
        if (ok && (skips_after_spec == 0ULL || memcmp(ref_out, spec_out, 8u * sizeof(int32_t)) != 0)) ok = 0;

        /* Token 8 via zero-fork w=1 Prelude+Core0 Skip, Token 9 via w=2 Prelude+Core0 Skip -> 0-ULP == ref! */
        uint32_t dd_wins[2] = { 1u, 2u };
        uint32_t ddi = 0u;
        while (ok && produced < 10u) {
            int32_t dd_out[8];
            uint32_t used_p = 0u, esc = 0u;
            float min_m = 0.0f;
            uint32_t win = dd_wins[ddi < 2u ? ddi++ : 1u];
            int32_t dn = kont_engine_dynamic_depth_step(
                e_spec, bc_spec, s_spec, pos_s, tok_s, 3u, win, 1000.0f, 0.9999f,
                NULL, 1, dd_out, &used_p, &esc, &min_m);
            if (dn < 1 || used_p != 3u || esc != 1u) { ok = 0; break; }
            for (int32_t j = 0; j < dn && produced < 10u; ++j) {
                spec_out[produced++] = dd_out[j];
                tok_s = dd_out[j];
                pos_s++;
            }
        }
        if (ok && (kont_batch_looped_prelude_skips(bc_spec) <= skips_after_spec ||
                   memcmp(ref_out, spec_out, 10u * sizeof(int32_t)) != 0)) {
            ok = 0;
        }

        kont_seq_release_all(s_ref);
        kont_seq_release_all(s_spec);
        kont_engine_reclaim_idle_gpu_mem(e_ref);
        kont_engine_reclaim_idle_gpu_mem(e_spec);
        if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
                   kont_arena_live_blocks(a_spec) != 0u || kont_arena_ssm_live_slots(a_spec) != 0u)) {
            ok = 0;
        }
    }

    kont_batch_ctx_destroy(bc_ref); kont_batch_ctx_destroy(bc_spec);
    kont_engine_destroy(e_ref); kont_engine_destroy(e_spec);
    kont_arena_destroy(a_ref); kont_arena_destroy(a_spec);
    kont_model_destroy(m_ref); kont_model_destroy(m_spec);
    return ok ? 1 : 0;
}

int32_t kont_verify_looped_self_spec_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    if (!verify_looped_self_spec_mode(bk, 1u)) return 0; /* decoupled O(1) SSM pool */
    if (!verify_looped_self_spec_mode(bk, 0u)) return 0; /* coupled KV+SSM slabs */
    return 1;
}

/* =========================================================================
 * Bit-Accurate Multi-Actor Conformance Self-Test (0-Free-Slot Decoupled + Coupled)
 * ========================================================================= */

static int32_t verify_batch_mode(const char *bk, uint32_t decoupled) {
    const char *sched = "SSSA";
    kont_model_t *m_ref = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7721ULL);
    kont_model_t *m_bat = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7721ULL);
    if (!m_ref || !m_bat) {
        kont_model_destroy(m_ref); kont_model_destroy(m_bat);
        return 0;
    }
    int ok = 1;
    if (!kont_model_attach_synthetic_looped_adapter(m_ref, 1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9011ULL) ||
        !kont_model_attach_synthetic_looped_adapter(m_bat, 1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9011ULL) ||
        kont_model_set_ssm_pool_config(m_ref, 0u, decoupled) != 0 ||
        kont_model_set_ssm_pool_config(m_bat, 0u, decoupled) != 0) {
        ok = 0;
    }
    kont_arena_t *a_ref = ok ? kont_arena_create(32u, kont_model_kv_block_bytes(m_ref)) : NULL;
    kont_arena_t *a_bat = ok ? kont_arena_create(32u, kont_model_kv_block_bytes(m_bat)) : NULL;
    if (ok && (!a_ref || !a_bat)) ok = 0;
    /* Tight decoupled SSM cap=2 for K=2 distinct sequences -> ZERO free SSM slots! */
    if (ok && decoupled &&
        (kont_arena_attach_ssm_pool(a_ref, 2u, kont_model_ssm_pool_slot_bytes(m_ref)) != 0 ||
         kont_arena_attach_ssm_pool(a_bat, 2u, kont_model_ssm_pool_slot_bytes(m_bat)) != 0)) {
        ok = 0;
    }
    kont_engine_t *e_ref = ok ? kont_engine_create(bk, m_ref, a_ref, 16u, 64u) : NULL;
    kont_engine_t *e_bat = ok ? kont_engine_create(bk, m_bat, a_bat, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_ref = ok ? kont_batch_ctx_create(m_ref, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_bat = ok ? kont_batch_ctx_create(m_bat, 16u, 64u) : NULL;
    if (!e_ref || !e_bat || !bc_ref || !bc_bat) ok = 0;

    if (ok) {
        const int32_t p0[3] = { 5, 17, 29 };
        const int32_t p1[3] = { 11, 23, 41 };
        kont_seq_t *sr[2] = { kont_seq_create(a_ref, 16u), kont_seq_create(a_ref, 16u) };
        kont_seq_t *sb[2] = { kont_seq_create(a_bat, 16u), kont_seq_create(a_bat, 16u) };
        int32_t tr[2] = { 0, 0 }, tb[2] = { 0, 0 };
        uint32_t pos_b[2] = { 3u, 3u };
        int32_t ref_out[2][10], bat_out[2][10];
        uint32_t prod[2] = { 0u, 0u };

        for (uint32_t r = 0u; ok && r < 2u; ++r) {
            const int32_t *pr = (r == 0u) ? p0 : p1;
            kont_batch_reset(bc_ref); kont_batch_reset(bc_bat);
            for (uint32_t j = 0u; j < 3u; ++j) {
                kont_batch_push(bc_ref, sr[r], j, pr[j], NULL);
                kont_batch_push(bc_bat, sb[r], j, pr[j], NULL);
            }
            if (kont_engine_batch_exec(e_ref, bc_ref, 1, 1) != 3 ||
                kont_engine_batch_exec(e_bat, bc_bat, 1, 1) != 3) {
                ok = 0; break;
            }
            tr[r] = kont_batch_result_token(bc_ref, 2u);
            tb[r] = kont_batch_result_token(bc_bat, 2u);
            if (tr[r] != tb[r]) ok = 0;
            for (uint32_t k = 0u; ok && k < 10u; ++k) {
                kont_batch_reset(bc_ref);
                kont_batch_push(bc_ref, sr[r], 3u + k, tr[r], NULL);
                if (kont_engine_batch_exec(e_ref, bc_ref, 1, 1) != 1) { ok = 0; break; }
                tr[r] = kont_batch_result_token(bc_ref, 0u);
                ref_out[r][k] = tr[r];
            }
        }

        uint64_t borrows0 = decoupled ? kont_arena_ssm_inplace_borrows() : 0ULL;
        int32_t forced_eos = ref_out[0][1]; /* Exercise early-EOS Prelude+Core0 ring compaction! */
        uint32_t wave = 0u;
        while (ok && (prod[0] < 8u || prod[1] < 8u) && wave < 16u) {
            kont_batch_reset(bc_bat);
            int32_t mw[2] = { 3, 3 };
            uint32_t idxs[2];
            uint32_t n_act = 0u;
            for (uint32_t r = 0u; r < 2u; ++r) {
                if (prod[r] < 8u) {
                    uint32_t rem = 8u - prod[r];
                    mw[n_act] = (rem > 3u) ? 3 : (int32_t)((rem > 1u) ? (rem - 1u) : 1u);
                    kont_batch_push(bc_bat, sb[r], pos_b[r], tb[r], NULL);
                    idxs[n_act++] = r;
                }
            }
            int32_t out_t[16];
            uint32_t out_c[2] = { 0u, 0u }, out_d[2] = { 0u, 0u };
            int32_t use_eos = (wave == 0u) ? forced_eos : -1;
            int32_t ran = kont_engine_looped_self_spec_batch_from_bc(
                e_bat, bc_bat, mw, 1u, use_eos, 1, 8u, out_t, out_c, out_d);
            if (ran <= 0) { ok = 0; break; }
            for (uint32_t a = 0u; a < n_act; ++a) {
                uint32_t r = idxs[a];
                if (out_c[a] == 0u) { ok = 0; break; }
                for (uint32_t j = 0u; j < out_c[a] && prod[r] < 10u; ++j) {
                    bat_out[r][prod[r]++] = out_t[a * 8u + j];
                    tb[r] = out_t[a * 8u + j];
                    pos_b[r]++;
                }
            }
            wave++;
        }

        if (ok && kont_batch_looped_prelude_skips(bc_bat) == 0ULL) ok = 0;
        if (ok && decoupled && kont_arena_ssm_inplace_borrows() <= borrows0) ok = 0;
        for (uint32_t r = 0u; ok && r < 2u; ++r) {
            if (prod[r] < 8u || memcmp(ref_out[r], bat_out[r], 8u * sizeof(int32_t)) != 0) ok = 0;
        }
        (void)kont_batch_advise_spec_ssm_ring_idle(bc_bat, m_bat, 0u);
        for (uint32_t r = 0u; r < 2u; ++r) {
            kont_seq_release_all(sr[r]);
            kont_seq_release_all(sb[r]);
        }
        kont_engine_reclaim_idle_gpu_mem(e_ref);
        kont_engine_reclaim_idle_gpu_mem(e_bat);
        if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
                   kont_arena_live_blocks(a_bat) != 0u || kont_arena_ssm_live_slots(a_bat) != 0u)) {
            ok = 0;
        }
    }

    kont_batch_ctx_destroy(bc_ref); kont_batch_ctx_destroy(bc_bat);
    kont_engine_destroy(e_ref); kont_engine_destroy(e_bat);
    kont_arena_destroy(a_ref); kont_arena_destroy(a_bat);
    kont_model_destroy(m_ref); kont_model_destroy(m_bat);
    return ok ? 1 : 0;
}

int32_t kont_verify_looped_self_spec_batch_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    if (!verify_batch_mode(bk, 1u)) return 0; /* 0-free-slot decoupled O(1) move-borrow */
    if (!verify_batch_mode(bk, 0u)) return 0; /* coupled KV+SSM cross-block rewind */
    return 1;
}

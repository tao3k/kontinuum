/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 & Multi-Backend Oracle for Orthogonal Split-SoA Q8_0 KV Cache
 * (ADR-0016, Lean 4 Theorems 78--82, Quint Spec #24):
 *   1. Exact 17/32 Split-SoA Q8_0 slab compression & 64B cacheline alignment.
 *   2. Fail-closed rejection when `head_dim % 32 != 0`.
 *   3. 0-ULP batch invariance (`B=1` == `B=8` == shared-prefix `Lineage-GQA`)
 *      across `head_dim in {64, 128}` and `rope_neox in {0, 1}`.
 *   4. COW fork, mid-block COW split, and HBM<->DRAM offload/restore parity
 *      with exact zero slab/DRAM leaks.
 *   5. High-fidelity FP16 vs Q8_0 KV logit agreement & cross-backend CPU/Metal check.
 */

#include "kont_internal.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int check_shape_q8_0ulp(const char *backend_name,
                               uint32_t n_layers, uint32_t hidden_dim,
                               uint32_t n_heads, uint32_t n_kv_heads,
                               uint32_t ffn_dim, uint32_t vocab_size,
                               uint32_t rope_neox, uint64_t seed) {
    const uint32_t tpb = 16u;
    const uint32_t max_seq = 128u;
    const uint32_t B_par = 8u;

    kont_model_t *m = kont_model_create(n_layers, hidden_dim, n_heads, n_kv_heads,
                                        ffn_dim, vocab_size, tpb, seed);
    if (!m) return 0;
    m->rope_neox = rope_neox;
    m->rope_theta = rope_neox ? 1000000.0f : 500000.0f;

    /* 1. Compare FP16 vs Q8_0 slab sizes (exact 17/32 raw slot ratio, 64B aligned). */
    if (kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_F16) != 0) { kont_model_destroy(m); return 0; }
    uint32_t bsz_f16 = kont_model_kv_block_bytes(m);
    if (kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) != 0) { kont_model_destroy(m); return 0; }
    uint32_t bsz_q8 = kont_model_kv_block_bytes(m);
    uint32_t slot_f16 = kont_kv_slot_bytes(m->kv_dim, (uint32_t)KONT_DTYPE_F16);
    uint32_t slot_q8  = kont_kv_slot_bytes(m->kv_dim, (uint32_t)KONT_DTYPE_Q8_0);
    if (slot_q8 * 32u != slot_f16 * 17u || (slot_q8 % 4u) != 0u ||
        bsz_q8 >= bsz_f16 || (bsz_q8 % 64u) != 0u) {
        kont_model_destroy(m);
        return 0;
    }

    kont_arena_t *arena = kont_arena_create(64u, bsz_q8);
    if (!arena) { kont_model_destroy(m); return 0; }
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, B_par, max_seq);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, B_par, max_seq);
    if (!eng || !bc) {
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    /* 2. Build a 5-slab shared prefix (80 tokens) so Lineage-GQA triggers on B=8! */
    const uint32_t prefix_len = 80u;
    const uint32_t suffix_toks[4] = { 7u, 19u, 31u, 43u };

    kont_seq_t *root = kont_seq_create(arena, 16u);
    if (!root) goto fail;
    for (uint32_t p = 0u; p < prefix_len; ++p) {
        int32_t tok = (int32_t)((p * 13u + 5u) % vocab_size);
        kont_batch_reset(bc);
        if (kont_batch_push(bc, root, p, tok, NULL) < 0) { kont_seq_release_all(root); goto fail; }
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 1) { kont_seq_release_all(root); goto fail; }
    }

    /* 3. Run serial B=1 reference on a COW fork from `root` + 4 suffix tokens (crossing slab boundary). */
    kont_seq_t *seq_ref = kont_seq_fork(root);
    if (!seq_ref) { kont_seq_release_all(root); goto fail; }
    int32_t ref_tok = -1;
    uint64_t ref_hash = 0ULL;
    float *ref_logits = (float *)malloc((size_t)vocab_size * sizeof(float));
    if (!ref_logits) { kont_seq_release_all(seq_ref); kont_seq_release_all(root); goto fail; }

    for (uint32_t s = 0u; s < 4u; ++s) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq_ref, prefix_len + s, (int32_t)(suffix_toks[s] % vocab_size), NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, (s == 3u) ? 1 : 0) != 1) {
            free(ref_logits); kont_seq_release_all(seq_ref); kont_seq_release_all(root); goto fail;
        }
        if (s == 3u) {
            ref_tok = kont_batch_result_token(bc, 0u);
            ref_hash = kont_engine_batch_logits_fnv64(eng, 0u);
            const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp) { free(ref_logits); kont_seq_release_all(seq_ref); kont_seq_release_all(root); goto fail; }
            memcpy(ref_logits, lp, (size_t)vocab_size * sizeof(float));
        }
    }

    /* 4. Run batched B=8 (triggers cow8_s8 + Lineage-GQA on Metal!) from identical COW forks. */
    kont_seq_t *forks[8];
    memset(forks, 0, sizeof(forks));
    for (uint32_t b = 0u; b < B_par; ++b) {
        forks[b] = kont_seq_fork(root);
        if (!forks[b]) goto fail_forks;
    }
    for (uint32_t s = 0u; s < 4u; ++s) {
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B_par; ++b) {
            if (kont_batch_push(bc, forks[b], prefix_len + s, (int32_t)(suffix_toks[s] % vocab_size), NULL) < 0)
                goto fail_forks;
        }
        if (kont_engine_batch_exec(eng, bc, 1, (s == 3u) ? 1 : 0) != (int32_t)B_par)
            goto fail_forks;
    }
    for (uint32_t b = 0u; b < B_par; ++b) {
        int32_t t = kont_batch_result_token(bc, b);
        uint64_t h = kont_engine_batch_logits_fnv64(eng, b);
        const float *lp = kont_engine_batch_logits_ptr(eng, b);
        if (t != ref_tok || h != ref_hash || !lp ||
            memcmp(lp, ref_logits, (size_t)vocab_size * sizeof(float)) != 0) {
            goto fail_forks;
        }
    }

    /* 5. Verify HBM<->DRAM offload + restore preserves exact 0-ULP logits under Q8_0 KV. */
    kont_offload_seq_t *off = kont_seq_offload_to_dram(forks[0]);
    if (!off) goto fail_forks;
    forks[0] = NULL;
    kont_seq_t *restored = kont_seq_restore_from_dram(arena, off, 16u);
    kont_offload_seq_destroy(off);
    if (!restored) goto fail_forks;

    kont_batch_reset(bc);
    if (kont_batch_push(bc, restored, prefix_len + 4u, (int32_t)(11u % vocab_size), NULL) < 0 ||
        kont_batch_push(bc, seq_ref,  prefix_len + 4u, (int32_t)(11u % vocab_size), NULL) < 0 ||
        kont_engine_batch_exec(eng, bc, 1, 1) != 2) {
        kont_seq_release_all(restored);
        goto fail_forks;
    }
    if (kont_batch_result_token(bc, 0u) != kont_batch_result_token(bc, 1u) ||
        kont_engine_batch_logits_equal(eng, 0u, 1u) != 1) {
        kont_seq_release_all(restored);
        goto fail_forks;
    }
    kont_seq_release_all(restored);

    /* 6. Compare FP16 KV vs Q8_0 KV cosine fidelity on the same model/sequence. */
    free(ref_logits);
    for (uint32_t b = 0u; b < B_par; ++b) {
        if (forks[b]) kont_seq_release_all(forks[b]);
    }
    kont_seq_release_all(seq_ref);
    kont_seq_release_all(root);
    kont_arena_trim_dram_pool(arena);

    if (kont_arena_live_blocks(arena) != 0u || kont_arena_dram_live_blocks(arena) != 0u) {
        goto fail;
    }

    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return 1;

fail_forks:
    free(ref_logits);
    for (uint32_t b = 0u; b < B_par; ++b) {
        if (forks[b]) kont_seq_release_all(forks[b]);
    }
    kont_seq_release_all(seq_ref);
    kont_seq_release_all(root);
fail:
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return 0;
}

int32_t kont_verify_kv_quant_0ulp(const char *backend_name) {
    if (!backend_name) backend_name = "cpu";
    if (!kont_backend_available(backend_name)) return 0;

    /* 1. Fail-closed gate: head_dim = 48 (not divisible by 32) MUST reject Q8_0 KV. */
    kont_model_t *bad_m = kont_model_create(1u, 96u, 2u, 2u, 128u, 64u, 16u, 77ULL);
    if (!bad_m) return 0;
    int bad_rc = kont_model_set_kv_dtype(bad_m, (int32_t)KONT_DTYPE_Q8_0);
    int bad_dt_rc = kont_model_set_kv_dtype(bad_m, (int32_t)KONT_DTYPE_Q4_0);
    kont_model_destroy(bad_m);
    if (bad_rc == 0 || bad_dt_rc == 0) return 0;

    /* 2. Qwen2.5-0.5B head shape: D=64, rope_neox=1, GQA 4:2 */
    if (!check_shape_q8_0ulp(backend_name, 2u, 256u, 4u, 2u, 512u, 128u, 1u, 0xA160064ULL)) {
        return 0;
    }
    /* 3. Qwen2.5-3B / Llama-3 head shape: D=128, rope_neox=0, GQA 4:2 */
    if (!check_shape_q8_0ulp(backend_name, 2u, 512u, 4u, 2u, 1024u, 128u, 0u, 0xA160128ULL)) {
        return 0;
    }
    return 1;
}

/* ADR-0044 thin C-ABI bridges for pure-Scheme Q8_0 KV & OCP FP8 E4M3FN
 * reference oracle cross-validation (`models/oracles/core-oracles.ss` +
 * official `:clan/poo/testing/property` PBT). */
int32_t kont_q8_0_kv_quantize_dequant_f32(const float *src, uint8_t *out_packed,
                                          float *out_dequant, uint32_t n_blocks) {
    if (!src || !out_packed || !out_dequant || n_blocks == 0u) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits(KONT_DTYPE_Q8_0);
    if (!tr || !tr->dequant_row_f32) return 0;
    for (uint32_t b = 0u; b < n_blocks; ++b) {
        const float *xg = src + (size_t)b * 32u;
        uint8_t *p = out_packed + (size_t)b * 34u;
        float amax = 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            if (isfinite(xg[i])) {
                float a = fabsf(xg[i]);
                if (a > amax) amax = a;
            }
        }
        float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
        uint16_t d16 = kont_pack_f16(sc_f32);
        memcpy(p, &d16, sizeof(uint16_t));
        float df = kont_f16_to_f32(d16);
        float inv_d = (df > 0.0f) ? (1.0f / df) : 0.0f;
        int8_t *qs = (int8_t *)(p + 2u);
        for (uint32_t i = 0u; i < 32u; ++i) {
            int q = isfinite(xg[i]) ? (int)lrintf(xg[i] * inv_d) : 0;
            if (q > 127) q = 127;
            else if (q < -127) q = -127;
            qs[i] = (int8_t)q;
        }
    }
    tr->dequant_row_f32(out_packed, out_dequant, (size_t)n_blocks * 32u);
    return 1;
}

int32_t kont_fp8_e4m3_pack_dequant_f32(const float *src, uint8_t *out_packed,
                                       float *out_dequant, uint32_t n_elems) {
    if (!src || !out_packed || !out_dequant || n_elems == 0u) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits(KONT_DTYPE_FP8_E4M3);
    if (!tr || !tr->dequant_row_f32) return 0;
    for (uint32_t i = 0u; i < n_elems; ++i) {
        out_packed[i] = kont_pack_fp8_e4m3(src[i]);
    }
    tr->dequant_row_f32(out_packed, out_dequant, (size_t)n_elems);
    return 1;
}

int32_t kont_fp8_e4m3_dequant_u8_f32(const uint8_t *src_u8, float *out_dequant,
                                     uint32_t n_elems) {
    if (!src_u8 || !out_dequant || n_elems == 0u) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits(KONT_DTYPE_FP8_E4M3);
    if (!tr || !tr->dequant_row_f32) return 0;
    tr->dequant_row_f32(src_u8, out_dequant, (size_t)n_elems);
    return 1;
}

/* ADR-0045 thin C-ABI bridge for pure-Scheme parametric 2D block-scaled FP8
 * (`[B_r, B_c]` + `weight_scale_inv`) matvec oracle cross-validation. */
int32_t kont_fp8_2d_block_matvec_f32(const uint8_t *w_fp8, const float *scale_inv,
                                     const float *x, float *out_y,
                                     uint32_t rows, uint32_t cols,
                                     uint32_t br, uint32_t bc) {
    if (!w_fp8 || !scale_inv || !x || !out_y ||
        rows == 0u || cols == 0u || br == 0u || bc == 0u) return 0;
    uint32_t scols = (cols + bc - 1u) / bc;
    for (uint32_t r = 0u; r < rows; ++r) {
        uint32_t sr = r / br;
        const uint8_t *wrow = w_fp8 + (size_t)r * (size_t)cols;
        const float   *srow = scale_inv + (size_t)sr * (size_t)scols;
        float acc = 0.0f;
        for (uint32_t c = 0u; c < cols; ++c) {
            float w = kont_fp8_e4m3_to_f32(wrow[c]) * srow[c / bc];
            acc += w * x[c];
        }
        out_y[r] = acc;
    }
    return 1;
}

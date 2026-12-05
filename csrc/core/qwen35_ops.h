/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Qwen3.5 / Looped-Qwen3.8-27B (`qwen35`) CPU Leaf Operators:
 *   - Exact thresholded softplus (`x > 20 ? x : log1p(exp(x))`)
 *   - Interleaved output-gated Q projection split `[Q, Gate]` & sigmoid gate
 *   - Partial NeoX RoPE (`rope_dim < head_dim`)
 *   - Grouped-DeltaNet value-head permutation (`tiled [r, k] <-> grouped [k, r]`)
 *   - HuggingFace grouped -> GGUF tiled LoRA B row alignment on adapter load
 */

#ifndef KONTINUUM_QWEN35_OPS_H
#define KONTINUUM_QWEN35_OPS_H

#include "kont_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static inline float qwen35_softplus_f32(float x) {
    return (x > 20.0f) ? x : log1pf(expf(x));
}

static inline void qwen35_split_qg_f32(const float *q_full, float *q_out, float *gate_out,
                                       uint32_t B, uint32_t n_heads, uint32_t hd) {
    const size_t hd_b = (size_t)hd * sizeof(float);
    const size_t total_heads = (size_t)B * (size_t)n_heads;
    for (size_t bh = 0u; bh < total_heads; ++bh) {
        const float *src = q_full + bh * (size_t)(2u * hd);
        memcpy(q_out    + bh * (size_t)hd, src,      hd_b);
        memcpy(gate_out + bh * (size_t)hd, src + hd, hd_b);
    }
}

static inline void qwen35_apply_sigmoid_gate_f32(float *x_inout, const float *gate, size_t n) {
    for (size_t i = 0u; i < n; ++i) {
        x_inout[i] *= 1.0f / (1.0f + expf(-gate[i]));
    }
}

/* Permute Gated DeltaNet value heads from GGML tiled `[r, k_h, d_v]`
 * (`src_h = r * n_k + k_h`) to HuggingFace grouped `[k_h, r, d_v]`
 * (`dst_h = k_h * rep + r`) prior to `ssm_out` Hadamard rotation & LoRA. */
static inline void qwen35_gdn_v_perm_f32(const float *src_tiled, float *dst_grouped,
                                         uint32_t B, uint32_t n_k, uint32_t n_v, uint32_t d_v) {
    const size_t D_v = (size_t)n_v * (size_t)d_v;
    if (n_k == 0u || n_k >= n_v || (n_v % n_k) != 0u) {
        if (dst_grouped != src_tiled) memcpy(dst_grouped, src_tiled, (size_t)B * D_v * sizeof(float));
        return;
    }
    const uint32_t rep = n_v / n_k;
    const size_t dv_b = (size_t)d_v * sizeof(float);
    for (uint32_t b = 0u; b < B; ++b) {
        const float *sb = src_tiled   + (size_t)b * D_v;
        float       *db = dst_grouped + (size_t)b * D_v;
        for (uint32_t k = 0u; k < n_k; ++k) {
            for (uint32_t r = 0u; r < rep; ++r) {
                uint32_t src_h = r * n_k + k;
                uint32_t dst_h = k * rep + r;
                memcpy(db + (size_t)dst_h * d_v, sb + (size_t)src_h * d_v, dv_b);
            }
        }
    }
}

static inline void qwen35_apply_partial_rope_head_f32(float *v, uint32_t head_dim, uint32_t rope_dim,
                                                      uint32_t pos, float theta, uint32_t neox) {
    uint32_t rdim = (rope_dim > 0u && rope_dim < head_dim) ? rope_dim : head_dim;
    kont_mla_apply_rope_single_head(v, rdim, pos, theta, neox);
}

/* Permute HuggingFace grouped `[k_h, r]` LoRA-B rows into GGML tiled `[r, k_h]`
 * order when attaching a PyTorch Looped-Qwen3.8 checkpoint to a GGUF `qwen35` base. */
static inline int qwen35_permute_lora_b_grouped_to_tiled_f32(float *lora_b, uint32_t row_off,
                                                             uint32_t n_k, uint32_t n_v,
                                                             uint32_t block_rows, uint32_t rank) {
    if (!lora_b || n_k == 0u || n_k >= n_v || (n_v % n_k) != 0u || block_rows == 0u || rank == 0u) return 1;
    const uint32_t rep = n_v / n_k;
    const size_t blk_elems = (size_t)block_rows * (size_t)rank;
    const size_t tot_elems = (size_t)n_v * blk_elems;
    float *tmp = (float *)malloc(tot_elems * sizeof(float));
    if (!tmp) return 0;
    float *base = lora_b + (size_t)row_off * (size_t)rank;
    for (uint32_t k = 0u; k < n_k; ++k) {
        for (uint32_t r = 0u; r < rep; ++r) {
            uint32_t src_h = k * rep + r; /* HF grouped */
            uint32_t dst_h = r * n_k + k; /* GGML tiled */
            memcpy(tmp + (size_t)dst_h * blk_elems,
                   base + (size_t)src_h * blk_elems,
                   blk_elems * sizeof(float));
        }
    }
    memcpy(base, tmp, tot_elems * sizeof(float));
    free(tmp);
    return 1;
}

/* Native 16-bit (BF16/F16) row-block permutation matching `qwen35_permute_lora_b_grouped_to_tiled_f32`
 * without temporary FP32 expansion. */
static inline int qwen35_permute_lora_b_grouped_to_tiled_u16(uint16_t *lora_b, uint32_t row_off,
                                                             uint32_t n_k, uint32_t n_v,
                                                             uint32_t block_rows, uint32_t rank) {
    if (!lora_b || n_k == 0u || n_k >= n_v || (n_v % n_k) != 0u || block_rows == 0u || rank == 0u) return 1;
    const uint32_t rep = n_v / n_k;
    const size_t blk_elems = (size_t)block_rows * (size_t)rank;
    const size_t tot_elems = (size_t)n_v * blk_elems;
    uint16_t *tmp = (uint16_t *)malloc(tot_elems * sizeof(uint16_t));
    if (!tmp) return 0;
    uint16_t *base = lora_b + (size_t)row_off * (size_t)rank;
    for (uint32_t k = 0u; k < n_k; ++k) {
        for (uint32_t r = 0u; r < rep; ++r) {
            uint32_t src_h = k * rep + r; /* HF grouped */
            uint32_t dst_h = r * n_k + k; /* GGML tiled */
            memcpy(tmp + (size_t)dst_h * blk_elems,
                   base + (size_t)src_h * blk_elems,
                   blk_elems * sizeof(uint16_t));
        }
    }
    memcpy(base, tmp, tot_elems * sizeof(uint16_t));
    free(tmp);
    return 1;
}

static inline uint8_t *qwen35_hybrid_layer_slab_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                                    int32_t block_id, uint32_t layer) {
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block +
           m->layer_slab_offsets[layer];
}

static inline void qwen35_encode_kv_slot_ptr(uint8_t *sp, uint32_t KV, uint32_t kv_dt,
                                             const float *k_vec, const float *v_vec) {
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        uint32_t ng = KV >> 5u;
        int8_t   *k_qs = (int8_t *)sp;
        int8_t   *v_qs = (int8_t *)(sp + (size_t)KV);
        uint16_t *k_sc = (uint16_t *)(sp + 2u * (size_t)KV);
        uint16_t *v_sc = (uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)ng);
        const float *vecs[2] = { k_vec, v_vec };
        int8_t      *qdst[2] = { k_qs, v_qs };
        uint16_t    *sdst[2] = { k_sc, v_sc };
        for (int which = 0; which < 2; ++which) {
            for (uint32_t g = 0u; g < ng; ++g) {
                const float *src = vecs[which] + (size_t)g * 32u;
                float amax = 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) { float a = fabsf(src[i]); if (a > amax) amax = a; }
                uint16_t dh = kont_pack_f16(amax / 127.0f);
                sdst[which][g] = dh;
                float df = kont_f16_to_f32(dh);
                float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) {
                    int q = (int)lrintf(src[i] * inv);
                    if (q > 127) q = 127;
                    if (q < -127) q = -127;
                    qdst[which][(size_t)g * 32u + i] = (int8_t)q;
                }
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        uint16_t *kdst = (uint16_t *)sp, *vdst = kdst + KV;
        for (uint32_t i = 0u; i < KV; ++i) { kdst[i] = kont_pack_f16(k_vec[i]); vdst[i] = kont_pack_f16(v_vec[i]); }
    } else {
        float *kdst = (float *)sp, *vdst = kdst + KV;
        memcpy(kdst, k_vec, (size_t)KV * sizeof(float));
        memcpy(vdst, v_vec, (size_t)KV * sizeof(float));
    }
}

static inline void qwen35_hybrid_gqa_store_kv_slot(const kont_model_t *m, const kont_arena_t *arena,
                                                   int32_t block_id, uint32_t layer, uint32_t slot,
                                                   const float *k_vec, const float *v_vec) {
    const uint32_t KV = m->kv_dim;
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const size_t slot_b = (size_t)kont_kv_slot_bytes(KV, kv_dt);
    uint8_t *sp = qwen35_hybrid_layer_slab_ptr(m, arena, block_id, layer) + (size_t)slot * slot_b;
    qwen35_encode_kv_slot_ptr(sp, KV, kv_dt, k_vec, v_vec);
}

#endif /* KONTINUUM_QWEN35_OPS_H */

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XIX-1B (ADR-0070): Depth-Parallel Zero-Clone Parent-Indexed Hybrid-SSM
 * + Ancestor-Masked GQA CPU Workers (`csrc/core/hybrid_ssm_tree_workers.h`).
 *
 * Included exclusively by `csrc/core/hybrid_ssm_cpu.c` to keep all `csrc/`
 * translation units strictly `< 800L`.
 *
 * Formal Guarantees (`TreeSpecHybridSsmSafety.lean` Theorems 1--5):
 *   1. Read-only base `seq`: ZERO writes to `seq`'s SSM slot or KV slabs during
 *      tree verification -> ZERO 64 MiB SSM branch clones!
 *   2. Depth-parallel race freedom: all nodes `b` at equal depth `d` read from
 *      `seq` (`d == 0`) or `spec_ssm_ring[parent[b]]` (`d - 1`) and write
 *      strictly to disjoint `spec_ssm_ring[b]`.
 *   3. Exact 0-ULP parity (`memcmp == 0`) vs serial `B=1` decode across `F32`,
 *      `F16`, and `Q8_0` KV dtypes and NEON == AVX2 == Scalar SIMD ISAs.
 */

#ifndef KONTINUUM_HYBRID_SSM_TREE_WORKERS_H
#define KONTINUUM_HYBRID_SSM_TREE_WORKERS_H

static inline uint32_t gqa_slot_for_cache_slot(const kont_model_t *m, uint32_t cache_slot) {
    const uint32_t total = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    uint32_t idx = 0u;
    for (uint32_t s = 0u; s < cache_slot && s < total; ++s) {
        if (kinds[s] != (uint8_t)KONT_LAYER_DELTANET_SSM) idx++;
    }
    return idx;
}

typedef struct {
    const kont_model_t                 *m;
    const kont_layer_weights_t         *lw;
    const kont_batch_ctx_t             *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            layer;
    uint32_t                            n_ch_tiles;
    uint32_t                            n_depth_nodes;
    const uint32_t                     *depth_nodes;
    float                              *ring_layer_base;
    size_t                              ring_row_stride_f32;
} ssm_tree_conv_ctx_t;

static void ssm_tree_conv_worker(void *raw, uint32_t worker_id, uint32_t t_lo, uint32_t t_hi) {
    const ssm_tree_conv_ctx_t *ctx = (const ssm_tree_conv_ctx_t *)raw;
    const kont_model_t *m = ctx->m;
    const kont_layer_weights_t *lw = ctx->lw;
    const kont_batch_ctx_t *bc = ctx->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = ctx->sc;

    const uint32_t d_c       = m->ssm_conv_kernel;
    const uint32_t hist_taps = (d_c > 0u) ? (d_c - 1u) : 0u;
    const uint32_t D_qkv     = 2u * kont_model_ssm_n_k_heads(m) * m->ssm_head_k_dim +
                               m->ssm_n_heads * m->ssm_head_v_dim;
    float *local_conv = sc->worker_conv + (size_t)worker_id * sc->worker_conv_stride;

    for (uint32_t tid = t_lo; tid < t_hi; ++tid) {
        uint32_t ni   = tid / ctx->n_ch_tiles;
        uint32_t tile = tid % ctx->n_ch_tiles;
        uint32_t b    = ctx->depth_nodes[ni];
        int32_t  p    = bc->spec_tree_parent[b];
        uint32_t c0   = tile * KONT_SSM_CONV_TILE_W;
        uint32_t c1   = c0 + KONT_SSM_CONV_TILE_W;
        if (c1 > D_qkv) c1 = D_qkv;
        uint32_t len  = c1 - c0;

        if (hist_taps > 0u) {
            if (p < 0) {
                load_conv_slice(m, bc->seqs[b], ctx->layer, bc->spec_tree_base_pos,
                                c0, len, hist_taps, local_conv);
            } else {
                const float *rsrc = ctx->ring_layer_base + (size_t)p * ctx->ring_row_stride_f32 +
                                    (size_t)c0 * hist_taps;
                memcpy(local_conv, rsrc, (size_t)len * hist_taps * sizeof(float));
            }
        }

        const float *qkv_in  = sc->qkv_all     + (size_t)b * D_qkv;
        float       *qkv_act = sc->qkv_act_all + (size_t)b * D_qkv;
        for (uint32_t c = c0; c < c1; ++c) {
            const float *cw   = lw->ssm_conv_w + (size_t)c * d_c;
            float       *ring = local_conv + (size_t)(c - c0) * hist_taps;
            float acc = 0.0f;
            for (uint32_t tap = 0u; tap < hist_taps; ++tap) {
                acc = fmaf(ring[tap], cw[tap], acc);
            }
            acc = fmaf(qkv_in[c], cw[hist_taps], acc);
            for (uint32_t tap = 0u; tap + 1u < hist_taps; ++tap) {
                ring[tap] = ring[tap + 1u];
            }
            if (hist_taps > 0u) ring[hist_taps - 1u] = qkv_in[c];
            qkv_act[c] = ssm_det_silu_f32(acc);
        }

        if (hist_taps > 0u) {
            float *rdst = ctx->ring_layer_base + (size_t)b * ctx->ring_row_stride_f32 +
                          (size_t)c0 * hist_taps;
            memcpy(rdst, local_conv, (size_t)len * hist_taps * sizeof(float));
        }
    }
}

typedef struct {
    const kont_model_t                 *m;
    const kont_layer_weights_t         *lw;
    const kont_batch_ctx_t             *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            layer;
    uint32_t                            n_depth_nodes;
    const uint32_t                     *depth_nodes;
    int                                 force_scalar;
    float                              *ring_layer_base;
    size_t                              ring_row_stride_f32;
} ssm_tree_deltanet_ctx_t;

static void ssm_tree_deltanet_worker(void *raw, uint32_t worker_id, uint32_t t_lo, uint32_t t_hi) {
    const ssm_tree_deltanet_ctx_t *ctx = (const ssm_tree_deltanet_ctx_t *)raw;
    const kont_model_t *m = ctx->m;
    const kont_layer_weights_t *lw = ctx->lw;
    const kont_batch_ctx_t *bc = ctx->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = ctx->sc;

    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t n_k   = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_k * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const float q_scale  = m->ssm_q_scale_inv_sqrt ? (1.0f / sqrtf((float)d_k)) : 1.0f;
    const size_t conv_elems = (size_t)(d_c - 1u) * (size_t)D_qkv;
    const size_t head_elems = (size_t)d_k * (size_t)d_v;

    float *Sh      = sc->worker_S  + (size_t)worker_id * sc->worker_S_stride;
    float *qk_base = sc->worker_qk + (size_t)worker_id * sc->worker_qk_stride;
    float *qh_norm = qk_base;
    float *kh_norm = qk_base + d_k;
    float *raw_o   = qk_base + 2u * d_k;

    for (uint32_t tid = t_lo; tid < t_hi; ++tid) {
        uint32_t ni  = tid / n_h;
        uint32_t h   = tid % n_h;
        uint32_t k_h = h % n_k;
        uint32_t b   = ctx->depth_nodes[ni];
        int32_t  p   = bc->spec_tree_parent[b];
        const size_t head_off_f32 = conv_elems + (size_t)h * head_elems;

        if (p < 0) {
            load_head_state(m, bc->seqs[b], ctx->layer, bc->spec_tree_base_pos,
                            head_off_f32, head_elems, Sh);
        } else {
            const float *rsrc = ctx->ring_layer_base + (size_t)p * ctx->ring_row_stride_f32 + head_off_f32;
            memcpy(Sh, rsrc, head_elems * sizeof(float));
        }

        const float *qkv_act = sc->qkv_act_all + (size_t)b * D_qkv;
        const float *q_src   = qkv_act + (size_t)k_h * d_k;
        const float *k_src   = qkv_act + (size_t)D_k + (size_t)k_h * d_k;
        const float *v_src   = qkv_act + (size_t)(2u * D_k) + (size_t)h * d_v;
        float q_ss = 0.0f, k_ss = 0.0f;
        for (uint32_t i = 0u; i < d_k; ++i) {
            q_ss = fmaf(q_src[i], q_src[i], q_ss);
            k_ss = fmaf(k_src[i], k_src[i], k_ss);
        }
        float inv_q = q_scale / sqrtf(q_ss + m->rms_eps);
        float inv_k = 1.0f / sqrtf(k_ss + m->rms_eps);
        for (uint32_t i = 0u; i < d_k; ++i) {
            qh_norm[i] = q_src[i] * inv_q;
            kh_norm[i] = k_src[i] * inv_k;
        }

        const float *a_row = sc->a_all + (size_t)b * n_h;
        const float *b_row = sc->b_all + (size_t)b * n_h;
        float a_in  = a_row[h] + (lw->ssm_a_bias ? lw->ssm_a_bias[h] : 0.0f);
        float alpha = lw->ssm_a_scale
            ? expf(lw->ssm_a_scale[h] * qwen35_softplus_f32(a_in))
            : ssm_det_sigmoid_f32(a_in);
        float beta  = ssm_det_sigmoid_f32(b_row[h]);

        deltanet_head_step_col_tiled(Sh, qh_norm, kh_norm, v_src, raw_o,
                                     d_k, d_v, alpha, beta, ctx->force_scalar);

        float o_ss = 0.0f;
        for (uint32_t j = 0u; j < d_v; ++j) o_ss = fmaf(raw_o[j], raw_o[j], o_ss);
        float inv_rms = 1.0f / sqrtf(o_ss / (float)d_v + m->rms_eps);
        const float *zh = sc->z_all + (size_t)b * D_v + (size_t)h * d_v;
        float       *oh = sc->o_all + (size_t)b * D_v + (size_t)h * d_v;
        for (uint32_t j = 0u; j < d_v; ++j) {
            oh[j] = raw_o[j] * inv_rms * lw->ssm_norm_w[j] * ssm_det_silu_f32(zh[j]);
        }

        float *rdst = ctx->ring_layer_base + (size_t)b * ctx->ring_row_stride_f32 + head_off_f32;
        memcpy(rdst, Sh, head_elems * sizeof(float));
    }
}

typedef struct {
    const kont_model_t                 *m;
    const kont_batch_ctx_t             *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            layer;
    const uint8_t                      *tree_kv_layer_base;
} ssm_tree_gqa_ctx_t;

static inline float tree_gqa_dot_slot(const uint8_t *sp, const float *qh,
                                      uint32_t kvh, uint32_t hd, uint32_t KV, uint32_t kv_dt) {
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        const int8_t   *k_qs = (const int8_t *)sp + (size_t)kvh * hd;
        const uint16_t *k_sc = (const uint16_t *)(sp + 2u * (size_t)KV) + (size_t)(kvh * (hd >> 5u));
        return kont_gqa_dot_q8_0_head_simd(qh, k_qs, k_sc, hd);
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        const uint16_t *kh = (const uint16_t *)sp + (size_t)kvh * hd;
        return kont_gqa_dot_f16_head_simd(qh, kh, hd);
    }
    const float *kh = (const float *)sp + (size_t)kvh * hd;
    return kont_gqa_dot_f32_head_simd(qh, kh, hd);
}

static inline void tree_gqa_axpy_slot(float *oh, const uint8_t *sp, float w,
                                      uint32_t kvh, uint32_t hd, uint32_t KV, uint32_t ng, uint32_t kv_dt) {
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        const int8_t   *v_qs = (const int8_t *)(sp + (size_t)KV) + (size_t)kvh * hd;
        const uint16_t *v_sc = (const uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)ng) + (size_t)(kvh * (hd >> 5u));
        kont_gqa_axpy_q8_0_head_simd(oh, v_qs, v_sc, w, hd);
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        const uint16_t *vh = (const uint16_t *)sp + KV + (size_t)kvh * hd;
        kont_gqa_axpy_f16_head_simd(oh, vh, w, hd);
    } else {
        const float *vh = (const float *)sp + KV + (size_t)kvh * hd;
        kont_gqa_axpy_f32_head_simd(oh, vh, w, hd);
    }
}

static void ssm_tree_gqa_attend_worker(void *raw, uint32_t worker_id, uint32_t t_lo, uint32_t t_hi) {
    const ssm_tree_gqa_ctx_t *ctx = (const ssm_tree_gqa_ctx_t *)raw;
    const kont_model_t *m = ctx->m;
    const kont_batch_ctx_t *bc = ctx->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = ctx->sc;

    const uint32_t qdim     = kont_model_q_dim(m);
    const uint32_t n_h      = m->n_heads;
    const uint32_t hd       = m->head_dim;
    const uint32_t kv_mul   = n_h / m->n_kv_heads;
    const uint32_t KV       = m->kv_dim;
    const uint32_t tpb      = m->tokens_per_block;
    const uint32_t kv_dt    = kont_model_kv_dtype(m);
    const size_t   slot_b   = (size_t)kont_kv_slot_bytes(KV, kv_dt);
    const uint32_t ng       = KV >> 5u;
    const uint32_t base_pos = bc->spec_tree_base_pos;
    const float    inv_sq   = 1.0f / sqrtf((float)hd);
    float *att_buf = sc->worker_att + (size_t)worker_id * sc->worker_att_stride;

    for (uint32_t tid = t_lo; tid < t_hi; ++tid) {
        uint32_t b = tid / n_h;
        uint32_t h = tid % n_h;
        const kont_seq_t *seq = bc->seqs[b];
        const float *qh = bc->Q + (size_t)b * qdim + (size_t)h * hd;
        uint32_t kvh = h / kv_mul;
        uint64_t amask = bc->spec_tree_ancestor_mask[b];

        uint32_t anc_nodes[64];
        uint32_t n_anc = 0u;
        float max_s = -FLT_MAX;

        /* 1. Read-only historical prefix KV `[0 .. base_pos - 1]` */
        for (uint32_t t = 0u; t < base_pos; ++t) {
            int32_t bid = seq->block_ids[t / tpb];
            uint32_t sl = t % tpb;
            const uint8_t *sp = hybrid_layer_slab_ptr(m, seq->arena, bid, ctx->layer) + (size_t)sl * slot_b;
            float s = tree_gqa_dot_slot(sp, qh, kvh, hd, KV, kv_dt) * inv_sq;
            att_buf[t] = s;
            if (s > max_s) max_s = s;
        }
        /* 2. Causal ancestor tree nodes `j` in strictly ascending topological order */
        for (uint32_t j = 0u; j <= b; ++j) {
            if (((amask >> j) & 1ULL) == 0ULL) continue;
            const uint8_t *sp = ctx->tree_kv_layer_base + (size_t)j * slot_b;
            float s = tree_gqa_dot_slot(sp, qh, kvh, hd, KV, kv_dt) * inv_sq;
            att_buf[base_pos + n_anc] = s;
            if (s > max_s) max_s = s;
            anc_nodes[n_anc++] = j;
        }

        const uint32_t total_t = base_pos + n_anc;
        float sum = 0.0f;
        for (uint32_t k = 0u; k < total_t; ++k) {
            att_buf[k] = expf(att_buf[k] - max_s);
            sum += att_buf[k];
        }
        float inv = 1.0f / sum;
        float *oh = bc->XB + (size_t)b * qdim + (size_t)h * hd;
        memset(oh, 0, (size_t)hd * sizeof(float));

        for (uint32_t t = 0u; t < base_pos; ++t) {
            float w = att_buf[t] * inv;
            int32_t bid = seq->block_ids[t / tpb];
            uint32_t sl = t % tpb;
            const uint8_t *sp = hybrid_layer_slab_ptr(m, seq->arena, bid, ctx->layer) + (size_t)sl * slot_b;
            tree_gqa_axpy_slot(oh, sp, w, kvh, hd, KV, ng, kv_dt);
        }
        for (uint32_t a = 0u; a < n_anc; ++a) {
            float w = att_buf[base_pos + a] * inv;
            const uint8_t *sp = ctx->tree_kv_layer_base + (size_t)anc_nodes[a] * slot_b;
            tree_gqa_axpy_slot(oh, sp, w, kvh, hd, KV, ng, kv_dt);
        }
    }
}

#endif /* KONTINUUM_HYBRID_SSM_TREE_WORKERS_H */

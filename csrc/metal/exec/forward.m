/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Transformer forward-pass Metal command buffer encoder (embed, 36L/24L
 * RMSNorm + QKV + RoPE + FlashGQA + FFN, LM-head, bitset sampling).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_helpers.h"
#include <string.h>

static const kont_metal_ticket_t invalid_ticket = { .slot_id = -1 };

static inline uint32_t kont_q4_splitk_count(uint32_t N, uint32_t K, uint32_t max_splitk_n) {
    uint32_t nb = K >> 5u;
    if (N == 0u || N > max_splitk_n || nb < 8u) return 1u;
    if ((uint64_t)K >= 4ULL * (uint64_t)N) return (nb >= 16u) ? KONT_Q4_MAX_SPLITK : 4u;
    if ((uint64_t)K >= (uint64_t)N && nb >= 16u) return 2u;
    return 1u;
}

kont_metal_ticket_t kont_metal_submit_locked(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                      int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !bc || bc->cur_batch == 0 || mc->submitted_epoch == UINT64_MAX) return invalid_ticket;
    const kont_model_t *m = mc->model;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = m->ffn_dim;
    const uint32_t V  = m->vocab_size;
    if (B > mc->max_batch) return invalid_ticket;

    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        if (!mc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) return invalid_ticket;

    kont_metal_cmd_slot_t *slot = &mc->slots[slot_id];

    @autoreleasepool {
        if (compute_logits) {
            if (!ensure_slot_mask_capacity(rt->device, mc, slot, B) ||
                !ensure_logits_capacity(rt->device, mc, B)) {
                return invalid_ticket;
            }
        }

        int32_t  *in_toks    = (int32_t  *)slot->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)slot->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)slot->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;

        const kont_metal_ticket_t ticket = { mc->queue_instance, slot_id, mc->submitted_epoch + 1 };
        const int32_t wake_fd = atomic_load_explicit(&mc->wake_fd, memory_order_acquire);
        KontMetalFence *fence = [[KontMetalFence alloc] initWithTicket:ticket wakeFd:wake_fd];
        /* All model, scratch, slab, and per-slot MTLBuffers outlive in-flight CBs
         * (`drain_all_inflight_slots` on destroy; Quint `invNoGpuUseAfterFree`). */
        id<MTLCommandBuffer> cb = [rt->queue commandBufferWithUnretainedReferences];
        if (!cb) cb = [rt->queue commandBuffer];
        if (!fence || !cb) return invalid_ticket;

        /* Pass 1: validate all batch rows and ensure writable/COW-isolated blocks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int32_t tid = bc->in_tokens[b];
            uint32_t pos = bc->positions[b];
            if (!seq || seq->arena != mc->arena || tid < 0 || (uint32_t)tid >= V) return invalid_ticket;
            uint32_t blk_idx = pos / m->tokens_per_block;
            if (blk_idx >= mc->max_blocks_per_seq) return invalid_ticket;
            if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return invalid_ticket;
        }

        /* Pass 1b (Quint `invNoGpuUseAfterFree`): retain COW pins for every unique seq
         * referenced by this in-flight GPU command buffer until fence retirement. */
        slot->pinned_count = 0u;
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int seen = 0;
            for (uint32_t k = 0; k < b; ++k) {
                if (bc->seqs[k] == seq) { seen = 1; break; }
            }
            if (!seen) {
                kont_seq_t *pin = kont_seq_fork(seq);
                if (!pin) {
                    for (uint32_t j = 0; j < slot->pinned_count; ++j) {
                        kont_seq_release_all(slot->pinned_seqs[j]);
                        slot->pinned_seqs[j] = NULL;
                    }
                    slot->pinned_count = 0u;
                    return invalid_ticket;
                }
                slot->pinned_seqs[slot->pinned_count++] = pin;
            }
        }

        int any_stochastic = 0;
        for (uint32_t b = 0; b < B; ++b) {
            if (bc->temperatures && bc->temperatures[b] > 0.0f) {
                any_stochastic = 1;
                break;
            }
        }
        const int use_sparse_lm = (compute_logits && !any_stochastic)
                                  ? kont_metal_try_prepare_sparse_lm_head(mc, bc, slot, B, V)
                                  : 0;

        host_sample_row_t *sample_rows = (host_sample_row_t *)slot->buf_sample_rows.contents;

        /* Pass 2: populate per-slot Metal input metadata, page tables, sampling params, and vocab masks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            uint32_t pos = bc->positions[b];
            uint32_t blk_idx = pos / m->tokens_per_block;
            in_toks[b]   = bc->in_tokens[b];
            positions[b] = pos;
            sample_rows[b].temperature = bc->temperatures ? bc->temperatures[b] : 0.0f;
            sample_rows[b].top_p       = bc->top_ps ? bc->top_ps[b] : 1.0f;
            sample_rows[b].top_k       = bc->top_ks ? bc->top_ks[b] : 0u;
            sample_rows[b].pos         = pos;
            sample_rows[b].seed        = bc->seeds ? bc->seeds[b] : 0ULL;
            memcpy(page_table + (size_t)b * mc->max_blocks_per_seq,
                   seq->block_ids,
                   (size_t)(blk_idx + 1u) * sizeof(int32_t));
            const kont_bitset_t *bs = bc->masks[b];
            if (compute_logits && !use_sparse_lm && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else {
                has_mask[b] = 0u;
            }
        }

        id<MTLComputeCommandEncoder> active_enc = nil;

        {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            [enc setBuffer:mc->tok_embed       offset:0 atIndex:0];
            [enc setBuffer:slot->buf_in_tokens offset:0 atIndex:1];
            [enc setBuffer:mc->buf_X           offset:0 atIndex:2];
            if (mc->weight_dtype == 2u) {
                [enc setComputePipelineState:rt->pso_embed_q4];
                host_q4_embed_params_t qep = {(uint64_t)kont_q4_qs_bytes(V, H), B, H};
                [enc setBytes:&qep length:sizeof(qep) atIndex:3];
            } else {
                [enc setComputePipelineState:(mc->weight_dtype == 1u ? rt->pso_embed_f16 : rt->pso_embed)];
                host_embed_params_t ep = {B, H};
                [enc setBytes:&ep length:sizeof(ep) atIndex:3];
            }
            [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        const int use_f16_kv = (mc->weight_dtype != 0u);
        const uint32_t block_stride_elems = mc->arena->bytes_per_block /
            (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float));
        const uint32_t bh_len = B * H;
        const uint32_t bf_len = B * F;
        bool uniform_pt = (B >= 3u);
        for (uint32_t b = 1u; uniform_pt && b < B; ++b) {
            if (bc->seqs[b] != bc->seqs[0] || bc->positions[b] < bc->positions[b - 1u]) {
                uniform_pt = false;
            }
        }

        const bool use_f16a_q4 = (mc->weight_dtype == 2u && (B <= 8u || B > 32u));
        bool final_rms_done = false;
        if (use_f16a_q4 && m->n_layers > 0u) {
            /* Layer 0 pre-norm writes clamped FP16 directly to buf_A_f16; subsequent
             * layers receive pre-populated buf_A_f16 from the previous layer's fused
             * `w_down` Split-K + residual + RMSNorm epilogue. */
            kont_metal_encode_rmsnorm_f16a(rt, cb, &active_enc, mc->buf_X, mc->layers[0].rms_att, mc->buf_A_f16, B, H, m->rms_eps);
        }

        for (uint32_t l = 0; l < m->n_layers; ++l) {
            kont_metal_layer_t *ml = &mc->layers[l];

            if (!use_f16a_q4) {
                kont_metal_encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_att, mc->buf_XB, B, H, m->rms_eps);
            }
            /* Only K/V survive the last layer of a headless prefill. */
            const bool kv_only = mc->strict_qwen_f16 && deterministic_gemm && !compute_logits &&
                                 use_kv_only_tail(B) && l + 1u == m->n_layers;
            if (!kv_only)
                kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, mc->buf_Q, B, H,  H, deterministic_gemm, !compute_logits, use_f16a_q4);
            kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, mc->buf_K, B, KV, H, deterministic_gemm, !compute_logits, use_f16a_q4);
            kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, mc->buf_V, B, KV, H, deterministic_gemm, !compute_logits, use_f16a_q4);

            bool attn_out_in_f16a = false;
            {
                host_rope_params_t rp = {
                    B, H, KV, kv_only ? 0u : m->n_heads, m->n_kv_heads, m->head_dim,
                    l, m->tokens_per_block, block_stride_elems, mc->max_blocks_per_seq,
                    m->has_qkv_bias, m->rope_neox, m->rope_theta
                };
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:(use_f16_kv ? rt->pso_rope_scatter_f16 : rt->pso_rope_scatter)];
                [enc setBuffer:mc->buf_Q            offset:0 atIndex:0];
                [enc setBuffer:mc->buf_K            offset:0 atIndex:1];
                [enc setBuffer:mc->buf_V            offset:0 atIndex:2];
                [enc setBuffer:mc->slab_buf         offset:0 atIndex:3];
                [enc setBuffer:slot->buf_page_table offset:0 atIndex:4];
                [enc setBuffer:slot->buf_positions  offset:0 atIndex:5];
                [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                [enc setBuffer:ml->bq               offset:0 atIndex:7];
                [enc setBuffer:ml->bk               offset:0 atIndex:8];
                [enc setBuffer:ml->bv               offset:0 atIndex:9];
                [enc dispatchThreads:MTLSizeMake((kv_only ? KV : H) / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

                /* With no logits, the last layer's persistent output ends at its KV scatter. */
                if (!compute_logits && l + 1u == m->n_layers)
                    break;

                const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
                const uint32_t flash_splits = mc->strict_qwen_f16 ? KONT_FLASH_STRICT_SPLITS : KONT_FLASH_FAST_SPLITS;
                if (use_f16_kv && m->tokens_per_block == 16u && kv_mul <= 8u &&
                    (m->head_dim == 128u || m->head_dim == 64u)) {
                    const bool use_h16_fast_d64  = (!mc->strict_qwen_f16 && m->head_dim == 64u);
                    const bool use_h16_fast_d128 = (!mc->strict_qwen_f16 && m->head_dim == 128u);
                    if (use_h16_fast_d128 && rt->seqfma_0ulp_verified &&
                        (B == 1u || (!uniform_pt && B == 3u))) {
                        /* Phase 13 4-SG Bank-Conflict-Free Zero-MMA SeqFMA D=128 (MaxThr=1024):
                         * 4.19x faster B=1, 1.63x faster B=3 with bit-exact 0-ULP parity. */
                        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_4sg_seqfma_d128];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, B, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else if (use_h16_fast_d128 && rt->seqfma_0ulp_verified &&
                               !uniform_pt && B >= 2u && B <= 16u) {
                        /* Phase 13 8-SG COW2 SeqFMA D=128 (2 peers/TG, 1 peer/thread):
                         * 3.38x B=2, 1.65x B=4, 1.72x B=8, 1.74x B=16 with bit-exact 0-ULP parity. */
                        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow2_8sg_seqfma_d128];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 1u) / 2u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (use_h16_fast_d64 && rt->seqfma_0ulp_verified &&
                               (B <= 2u || (!uniform_pt && B <= 16u))) {
                        /* Phase 13 4-SG Bank-Conflict-Free Zero-MMA SeqFMA D=64 (5.5 KB TG, MaxThr=1024):
                         * 2.92x B=1, 2.66x B=2, 1.93x B=4, 1.58x B=8, 1.34x B=16 with 0-ULP parity. */
                        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_4sg_seqfma_d64];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, B, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else if (B <= 2u) {
                        [enc setComputePipelineState:(use_h16_fast_d128
                                                      ? rt->pso_flash_gqa_h16_s32_1row_d128
                                                      : (m->head_dim == 128u
                                                         ? rt->pso_flash_gqa_f16_s32_1row_d128
                                                         : (mc->strict_qwen_f16
                                                            ? rt->pso_flash_strict_1row_d64
                                                            : rt->pso_flash_gqa_h16_s32_1row_d64)))];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, B, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else if (use_h16_fast_d128 && !uniform_pt && B > 4u) {
                        /* Phase 12 8-SG COW D=128 FlashGQA for B>4 multi-peer decode:
                         * loads shared COW KV cache ONCE across up to 8 peers (1.19x-1.37x). */
                        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow8_d128];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 7u) / 8u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (use_h16_fast_d128) {
                        /* Phase 8 4-SG overlaid-sP/sPh D=128 FlashGQA (10.88 KB TG, 1.27x prefill, 1.37x B=4 decode). */
                        [enc setComputePipelineState:(uniform_pt
                                                      ? rt->pso_flash_gqa_h16_s32_uni4_d128
                                                      : rt->pso_flash_gqa_h16_s32_cow4_d128)];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 3u) / 4u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else {
                        [enc setComputePipelineState:(m->head_dim == 128u
                                                      ? rt->pso_flash_gqa_f16_s32_d128
                                                      : (mc->strict_qwen_f16
                                                         ? rt->pso_flash_strict_d64
                                                         : (uniform_pt
                                                            ? rt->pso_flash_gqa_h16_s32_2slab_d64
                                                            : rt->pso_flash_gqa_h16_s32_cow8_d64)))];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 7u) / 8u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }

                    attn_out_in_f16a = (use_f16a_q4 && (use_h16_fast_d64 || use_h16_fast_d128));
                    if (attn_out_in_f16a) {
                        [enc setComputePipelineState:(use_h16_fast_d64
                                                      ? rt->pso_flash_gqa_h16_s32_merge_f16a_d64
                                                      : rt->pso_flash_gqa_h16_s32_merge_f16a_d128)];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                        [enc setBuffer:mc->buf_A_f16         offset:0 atIndex:2];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    } else {
                        [enc setComputePipelineState:(mc->strict_qwen_f16
                                                      ? rt->pso_flash_strict_merge
                                                      : (use_h16_fast_d64
                                                         ? rt->pso_flash_gqa_h16_s32_merge_d64
                                                         : (use_h16_fast_d128
                                                            ? rt->pso_flash_gqa_h16_s32_merge_d128
                                                            : rt->pso_flash_gqa_f16_s32_merge)))];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                        [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    }
                    [enc dispatchThreadgroups:MTLSizeMake(use_h16_fast_d64 ? ((m->n_heads + 1u) / 2u) : m->n_heads, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_f16_kv ? rt->pso_paged_gqa_f16 : rt->pso_paged_gqa)];
                    [enc setBuffer:mc->buf_Q            offset:0 atIndex:0];
                    [enc setBuffer:mc->slab_buf         offset:0 atIndex:1];
                    [enc setBuffer:slot->buf_page_table offset:0 atIndex:2];
                    [enc setBuffer:slot->buf_positions  offset:0 atIndex:3];
                    [enc setBuffer:mc->buf_XB           offset:0 atIndex:4];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:5];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
            }

            if (use_f16a_q4) {
                const uint32_t wo_splits = kont_q4_splitk_count(H, H, H);
                kont_metal_encode_gemm_ex(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2,
                               B, H, H, deterministic_gemm, !compute_logits, attn_out_in_f16a, nil, true);
                /* 4-in-1 fused wo Split-K reduce + residual add + FFN RMSNorm -> buf_A_f16. */
                kont_metal_encode_splitk_res_rmsnorm(rt, cb, &active_enc, mc->buf_X,
                                          (wo_splits > 1u ? mc->buf_splitk_partials : mc->buf_XB2),
                                          ml->rms_ffn, mc->buf_A_f16, B, H, wo_splits, m->rms_eps, true);

                /* Phase 12 direct-FP16IO fused gate+up+SwiGLU: reads buf_A_f16, writes clamped
                 * FP16 SwiGLU directly into buf_HB (consumed directly by w_down, zero f32_to_f16). */
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                host_q4_gemm_params_t qp = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 1u};
                if (B == 1u && rt->seqfma_0ulp_verified) {
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_seqfma_b1_f16io];
                    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate    offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up      offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB    offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreads:MTLSizeMake(F, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                } else if (B <= 8u) {
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_1sg_8x16_f16io];
                    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate    offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up      offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB    offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + 15u) / 16u, (B + 7u) / 8u, 1)
                        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                } else {
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_64x32_f16io];
                    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate    offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up      offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB    offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 63u) / 64u, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }

                const uint32_t wd_splits = kont_q4_splitk_count(H, F, H);
                kont_metal_encode_gemm_ex(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB,
                               B, H, F, deterministic_gemm, !compute_logits, true, mc->buf_HB, true);
                id<MTLBuffer> wd_src = (wd_splits > 1u) ? mc->buf_splitk_partials : mc->buf_XB;
                if (l + 1u < m->n_layers) {
                    /* Fuse w_down Split-K reduce + residual add + next layer rms_att -> buf_A_f16. */
                    kont_metal_encode_splitk_res_rmsnorm(rt, cb, &active_enc, mc->buf_X, wd_src,
                                              mc->layers[l + 1u].rms_att, mc->buf_A_f16,
                                              B, H, wd_splits, m->rms_eps, true);
                } else {
                    /* Final layer (compute_logits == 1): fuse into rms_final -> FP32 buf_XB for LM-head. */
                    kont_metal_encode_splitk_res_rmsnorm(rt, cb, &active_enc, mc->buf_X, wd_src,
                                              mc->rms_final, mc->buf_XB,
                                              B, H, wd_splits, m->rms_eps, false);
                    final_rms_done = true;
                }
            } else {
                kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2, B, H, H, deterministic_gemm, !compute_logits, false);

                {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    [enc setComputePipelineState:rt->pso_residual_add];
                    [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                    [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }

                kont_metal_encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_ffn, mc->buf_XB, B, H, m->rms_eps);
                const bool fuse_gate_up = mc->strict_qwen_f16 && deterministic_gemm && !compute_logits &&
                    B == 2047u && F == 4864u && H == 896u &&
                    rt->pso_pack_gate_up.maxTotalThreadsPerThreadgroup >= 128u &&
                    rt->pso_gate_up_strict.threadExecutionWidth == 32u &&
                    rt->pso_gate_up_strict.maxTotalThreadsPerThreadgroup >= 128u;
                if (fuse_gate_up) {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    host_gemm_params_t p = {B, F, H};
                    // HB2 is free until down and holds both packed FP16 matrices on this shape.
                    [enc setComputePipelineState:rt->pso_pack_gate_up];
                    [enc setBuffer:ml->w_gate offset:0 atIndex:0];
                    [enc setBuffer:ml->w_up offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_HB2 offset:0 atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(F * (H / 4u), 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    [enc setComputePipelineState:rt->pso_gate_up_strict];
                    [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_HB offset:0 atIndex:2];
                    [enc setBytes:&p length:sizeof(p) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake(F / 32u, (B + 1u) / 2u, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else if (mc->weight_dtype == 2u) {
                    /* B in [9..32] Q4_0 path: fused 32x64 gate+up+SwiGLU. */
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    host_q4_gemm_params_t qp = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 1u};
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_32x64];
                    [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up   offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + 63u) / 64u, (B + 31u) / 32u, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate, mc->buf_HB,  B, F, H, deterministic_gemm, !compute_logits, false);
                    kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_up,   mc->buf_HB2, B, F, H, deterministic_gemm, !compute_logits, false);

                    {
                        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                        [enc setComputePipelineState:rt->pso_swiglu];
                        [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                        [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                        [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }
                }

                kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB, B, H, F, deterministic_gemm, !compute_logits, false);

                {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    [enc setComputePipelineState:rt->pso_residual_add];
                    [enc setBuffer:mc->buf_X  offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_XB offset:0 atIndex:1];
                    [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
            }
        }

        if (compute_logits) {
            if (!final_rms_done) {
                kont_metal_encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final, mc->buf_XB, B, H, m->rms_eps);
            }
            if (use_sparse_lm) {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                host_sparse_lm_params_t sp = {
                    (mc->weight_dtype == 2u) ? (uint64_t)kont_q4_qs_bytes(V, H) : 0ULL,
                    B, H, KONT_SPARSE_LM_MAX_CANDS, 0u
                };
                [enc setComputePipelineState:(mc->weight_dtype == 2u
                                              ? rt->pso_lm_head_sparse_q4
                                              : rt->pso_lm_head_sparse_f16)];
                [enc setBuffer:mc->buf_XB              offset:0 atIndex:0];
                [enc setBuffer:mc->lm_head             offset:0 atIndex:1];
                [enc setBuffer:slot->buf_sparse_ids    offset:0 atIndex:2];
                [enc setBuffer:slot->buf_sparse_counts offset:0 atIndex:3];
                [enc setBuffer:slot->buf_out_tokens    offset:0 atIndex:4];
                [enc setBytes:&sp length:sizeof(sp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                if (mc->weight_dtype == 2u) {
                    /* Decode-only LM-head (`compute_logits == 1`): zero-TG-memory 8-lane
                     * 128B-coalesced Q4_0 GEMV (B==1 single-row or B>1 4-row weight-shared,
                     * bit-exact 0-ULP across ALL B=1..max_batch). */
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    host_q4_gemm_params_t qp = {(uint64_t)kont_q4_qs_bytes(V, H), B, V, H, 1u};
                    [enc setBuffer:mc->buf_XB     offset:0 atIndex:0];
                    [enc setBuffer:mc->lm_head    offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_logits offset:0 atIndex:2];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:3];
                    if (B <= 2u) {
                        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp];
                        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, B, 1)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else {
                        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp_b4];
                        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, (B + 3u) / 4u, 1)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    }
                } else {
                    kont_metal_encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, mc->lm_head, mc->buf_logits, B, V, H, deterministic_gemm, false, false);
                }

                host_argmax_params_t ap = {B, V, mc->mask_n_words};
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:mc->pso_bitset_sample];
                [enc setBuffer:mc->buf_logits         offset:0 atIndex:0];
                [enc setBuffer:slot->buf_mask_words   offset:0 atIndex:1];
                [enc setBuffer:slot->buf_has_mask     offset:0 atIndex:2];
                [enc setBuffer:slot->buf_sample_rows  offset:0 atIndex:3];
                [enc setBuffer:slot->buf_out_tokens   offset:0 atIndex:4];
                [enc setBuffer:slot->buf_out_logprobs offset:0 atIndex:5];
                [enc setBytes:&ap length:sizeof(ap) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }
        flush_enc(&active_enc);

        slot->cb = cb;
        slot->fence = fence;
        mc->submitted_epoch = ticket.submit_epoch;
        slot->batch_len = (int32_t)B;
        slot->compute_logits = compute_logits;
        slot->used_sparse_lm = use_sparse_lm;
        slot->in_flight = 1;

        dispatch_group_enter(fence.doneGroup);
        dispatch_group_t drain_grp = mc->cb_drain_group;
        if (drain_grp) dispatch_group_enter(drain_grp);
        if (rt->wake_event && rt->wake_listener) {
            uint64_t ev_val = atomic_fetch_add_explicit(&rt->wake_seq, 1ULL, memory_order_relaxed) + 1ULL;
            [rt->wake_event notifyListener:rt->wake_listener atValue:ev_val block:^(id<MTLSharedEvent> _ev, uint64_t _val) {
                (void)_ev; (void)_val;
                [fence signalDoneOnce];
            }];
            [cb encodeSignalEvent:rt->wake_event value:ev_val];
        }
        int32_t is_decode = compute_logits;
        [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCb) {
            if (completedCb && completedCb.status != MTLCommandBufferStatusError) {
                double g0 = completedCb.GPUStartTime;
                double g1 = completedCb.GPUEndTime;
                if (g1 > g0) {
                    uint64_t gpu_us = (uint64_t)llround((g1 - g0) * 1000000.0);
                    if (is_decode) {
                        atomic_fetch_add_explicit(&mc->gpu_decode_us, gpu_us, memory_order_relaxed);
                    } else {
                        atomic_fetch_add_explicit(&mc->gpu_prefill_us, gpu_us, memory_order_relaxed);
                    }
                }
            }
            [fence signalDoneOnce];
            if (drain_grp) dispatch_group_leave(drain_grp);
        }];
        [cb commit];
        return ticket;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */

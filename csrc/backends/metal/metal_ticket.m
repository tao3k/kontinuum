/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Unified Async Ticket/Slot FIFO & Architecture Router:
 *   - Quint-verified Double-Buffered Asynchronous GPU Completion Fence with
 *     Deferred COW KV Slab Reclamation (`async_metal_pipeline.qnt`).
 *   - Fail-closed `KONT_SLICE_KEEP_GPU_X` GPU-resident `buf_X` continuity.
 *   - Symmetric 3-architecture Plan-VM dispatch (MLA-MoE / Hybrid-SSM / GQA).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <stdatomic.h>
#include <pthread/qos.h>
#import <os/lock.h>

static const kont_exec_ticket_t invalid_ticket = {
    .backend_id = (int32_t)KONT_BACKEND_METAL,
    .slot_id    = -1
};

static inline id<MTLComputeCommandEncoder> ticket_ensure_enc(id<MTLCommandBuffer> cb,
                                                             id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (!*enc_ptr) *enc_ptr = [cb computeCommandEncoder];
    return *enc_ptr;
}

static inline void ticket_flush_enc(id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (*enc_ptr) {
        [*enc_ptr endEncoding];
        *enc_ptr = nil;
    }
}

static void release_slot_pins(kont_metal_cmd_slot_t *slot) {
    for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
        if (slot->pinned_seqs[j]) {
            kont_seq_release_all(slot->pinned_seqs[j]);
            slot->pinned_seqs[j] = NULL;
        }
    }
    slot->pinned_count = 0u;
}

static kont_exec_ticket_t submit_locked(kont_metal_ctx_t *mc, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                        int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !plan || !bc || bc->cur_batch == 0 || mc->submitted_epoch == UINT64_MAX) return invalid_ticket;
    const kont_model_t *m = mc->model;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t V  = m->vocab_size;
    if (B > mc->max_batch) return invalid_ticket;
    mc->active_dag = plan->dag;
    if (!m->qwen4_model && m->weight_mem_mode != 1u && m->weight_mem_mode != 3u) kont_metal_q2t_ensure_repacked(rt, mc);

    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        if (!mc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) return invalid_ticket;

    kont_metal_cmd_slot_t *slot = &mc->slots[slot_id];

    const uint8_t lstage = (m->loop_adapter && mc->looped_ext) ? bc->looped_stage_mode : 0u;
    const kont_slice_plan_t sp = (lstage == 0u)
        ? kont_resolve_slice_plan(bc, m->n_layers)
        : (kont_slice_plan_t){ 0u, m->n_layers, 0u, 0u, 0u, 1u, 0u };
    if (lstage != 0u) {
        if (!bc->looped_anchor_buf || !bc->looped_core0_buf || bc->looped_buf_cap_rows < B) return invalid_ticket;
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight) return invalid_ticket;
        }
    } else if (sp.is_sliced) {
        if (!bc->X) {
            bc->X = (float *)calloc((size_t)bc->max_batch * (size_t)m->hidden_dim, sizeof(float));
            if (!bc->X) return invalid_ticket;
        }
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight) return invalid_ticket;
        }
    }

    @autoreleasepool {
        if (lstage == 3u || !sp.exit_logits) compute_logits = 0;
        uint32_t sel_k = (compute_logits == 2) ? kont_metal_prepare_selective_rows(bc, slot, B) : 0u;
        const int eff_logits = (compute_logits == 2) ? (sel_k > 0u ? 2 : 0) : (compute_logits ? 1 : 0);
        const uint32_t logits_rows = (eff_logits == 2) ? sel_k : B;
        if (eff_logits) {
            if (!kont_metal_ensure_slot_mask_capacity(rt->device, mc, slot, logits_rows) ||
                !kont_metal_ensure_slot_logits_capacity(rt->device, mc, slot, logits_rows)) {
                return invalid_ticket;
            }
        }

        int32_t  *in_toks    = (int32_t  *)slot->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)slot->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)slot->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;

        static _Thread_local int s_metal_qos_elevated = 0;
        if (!s_metal_qos_elevated) {
            (void)pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
            s_metal_qos_elevated = 1;
        }
        const kont_exec_ticket_t ticket = {
            (int32_t)KONT_BACKEND_METAL, slot_id, mc->queue_instance, mc->submitted_epoch + 1, plan->plan_id
        };
        int32_t wfd = atomic_load_explicit(&mc->wake_fd, memory_order_acquire);
        KontMetalFence *fence = [[KontMetalFence alloc] initWithTicket:ticket wakeFd:wfd];
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        if (!fence || !cb) return invalid_ticket;

        /* Pass 1: validate all batch rows and ensure writable/COW-isolated blocks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int32_t tid = bc->in_tokens[b];
            uint32_t pos = bc->positions[b];
            if (!seq || seq->arena != mc->arena || tid < 0 || (uint32_t)tid >= V) return invalid_ticket;
            uint32_t blk_idx = pos / m->tokens_per_block;
            if (blk_idx >= mc->max_blocks_per_seq) return invalid_ticket;
            if (!bc->spec_tree_active) {
                if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return invalid_ticket;
                if (m->ssm_decoupled_pool && mc->arena->ssm_pool && !m->qwen4_model &&
                    !bc->ephemeral_ro_ssm &&
                    kont_seq_ensure_writable_ssm_slot(seq) < 0) return invalid_ticket;
            }
        }

        /* Pass 1b (Quint `invNoGpuUseAfterFree`): retain COW pins until fence retirement. */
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
                    release_slot_pins(slot);
                    return invalid_ticket;
                }
                slot->pinned_seqs[slot->pinned_count++] = pin;
            }
        }

        if (m->qwen4_model && mc->prim_exec) {
            kont_exec_ticket_t qt = kont_metal_prim_submit_slot(rt, mc, slot, slot_id, plan, bc,
                                                                ticket, fence, cb,
                                                                deterministic_gemm, eff_logits);
            if (qt.slot_id < 0) release_slot_pins(slot);
            return qt;
        }

        const int use_sparse_lm = (eff_logits == 1 && compute_logits != 3 && m->final_logit_softcap <= 0.0f)
            ? kont_metal_prepare_sparse_lm_head(mc, bc, slot, B, V) : 0;

        /* Pass 2: populate per-slot Metal input metadata, page tables, and vocab masks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            uint32_t pos = bc->positions[b];
            uint32_t blk_idx = pos / m->tokens_per_block;
            in_toks[b]   = bc->in_tokens[b];
            positions[b] = pos;
            memcpy(page_table + (size_t)b * mc->max_blocks_per_seq,
                   seq->block_ids,
                   (size_t)(blk_idx + 1u) * sizeof(int32_t));
            const kont_bitset_t *bs = bc->masks[b];
            if (eff_logits == 1 && !use_sparse_lm && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else if (eff_logits == 1) {
                has_mask[b] = 0u;
            }
        }
        if (eff_logits == 2) {
            kont_metal_populate_selective_masks(mc, bc, slot, sel_k);
        }

        const uint32_t kv_dt = kont_model_kv_dtype(m);
        const int use_q8_kv  = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0);
        const int use_f16_kv = (kv_dt == (uint32_t)KONT_DTYPE_F16);
        const uint32_t kv_mul_check = m->n_heads / m->n_kv_heads;
        kont_lineage_plan_t lineage_plan;
        memset(&lineage_plan, 0, sizeof(lineage_plan));
        const int use_lineage_gqa =
            ((mc->active_dag.flags & KONT_DAG_METAL_HYBRID_LINEAGE) != 0u &&
             mc->spec.state_kind == (uint32_t)KONT_STATE_PAGED_KV &&
             (use_f16_kv || use_q8_kv || m->head_dim == 256u) &&
             (m->head_dim == 256u ? (m->tokens_per_block >= 16u && (m->tokens_per_block & 15u) == 0u)
                                  : m->tokens_per_block == 16u) &&
             kv_mul_check <= 8u && (m->head_dim == 256u || m->head_dim == 128u || m->head_dim == 64u) &&
             (B >= 4u || (m->head_dim == 128u && B >= 3u)) &&
             kont_metal_build_lineage_plan(bc, m->tokens_per_block, m->head_dim,
                                           (uint32_t *)slot->buf_lineage_rows.contents,
                                           (uint32_t *)slot->buf_row_shared_blks.contents,
                                           &lineage_plan) &&
             (m->head_dim == 256u || (m->head_dim == 128u && B >= 4u) || B >= 5u || lineage_plan.total_slabs_saved >= 128u));
        if (use_lineage_gqa) {
            uint64_t per_layer_kv_bytes = (uint64_t)m->tokens_per_block * (uint64_t)kont_kv_slot_bytes(KV, kv_dt);
            mc->lineage_gqa_batches += 1ULL;
            mc->lineage_shared_slabs_saved += lineage_plan.total_slabs_saved * (uint64_t)m->n_layers;
            mc->lineage_kv_bytes_saved += lineage_plan.total_slabs_saved * (uint64_t)m->n_layers * per_layer_kv_bytes;
        }

        id<MTLComputeCommandEncoder> active_enc = nil;

        if (lstage == 2u) {
            id<MTLBuffer> buf_anchor = kont_metal_looped_buf(mc, 0);
            id<MTLBuffer> buf_m_prev = kont_metal_looped_buf(mc, 1);
            if (!buf_anchor || !buf_m_prev) {
                release_slot_pins(slot);
                return invalid_ticket;
            }
            size_t x_bytes = (size_t)B * H * sizeof(float);
            memcpy(buf_anchor.contents, bc->looped_anchor_buf, x_bytes);
            memcpy(buf_m_prev.contents, bc->looped_core0_buf,  x_bytes);
            memcpy(mc->buf_X.contents,  bc->looped_core0_buf,  x_bytes);
            mc->buf_x_resident = 0u;
        } else if (sp.entry_load_x) {
            if (!(sp.keep_gpu_x && mc->buf_x_resident &&
                  mc->buf_x_owner_bc == (const void *)bc && mc->buf_x_owner_b == B)) {
                memcpy(mc->buf_X.contents, bc->X, (size_t)B * H * sizeof(float));
            }
            mc->buf_x_resident = 0u;
        } else {
            mc->buf_x_resident = 0u;
            id<MTLComputeCommandEncoder> enc = ticket_ensure_enc(cb, &active_enc);
            kont_metal_encode_embed(rt, enc, mc, slot->buf_in_tokens, B, H, V);
            if (m->embed_scale > 0.0f) {
                kont_metal_encode_scale_inplace_f32(rt, enc, mc->buf_X, B * H, m->embed_scale);
            }
            if (m->hadamard_inv_embed && m->hadamard_block > 0u && mc->looped_ext) {
                kont_metal_looped_encode_fwht(mc, enc, mc->buf_X, mc->buf_X, B, H, m->hadamard_block, 1u);
            }
        }

        const uint32_t block_stride_elems = use_q8_kv
            ? mc->arena->bytes_per_block
            : (mc->arena->bytes_per_block / (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float)));

        /* Symmetric 3-architecture Plan-VM routing (MLA-MoE / Hybrid-SSM / GQA). */
        kont_model_spec_t eff_spec_buf = mc->spec;
        kont_model_spec_apply_dag(&eff_spec_buf, &mc->active_dag);
        const kont_model_spec_t *spec = &eff_spec_buf;
        bc->last_layer_op_count = spec->layer_op_count;
        bc->last_spec_topology_digest = spec->topology_digest_fnv64;
        int arch_ok = 0;
        if ((spec->attn_kind == KONT_ATTN_MLA_LATENT ||
             spec->attn_kind == KONT_ATTN_MLA_SPARSE_DSA) && mc->mla_moe_ext) {
            id<MTLComputeCommandEncoder> enc = ticket_ensure_enc(cb, &active_enc);
            arch_ok = kont_metal_encode_mla_moe_layers(rt, mc, bc, plan->plan_bytecode, slot, enc, B, deterministic_gemm, eff_logits);
        } else if (spec->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM && mc->hybrid_ssm_ext) {
            id<MTLComputeCommandEncoder> enc = ticket_ensure_enc(cb, &active_enc);
            arch_ok = kont_metal_encode_hybrid_ssm_layers(rt, mc, bc, plan->plan_bytecode, slot, (uint32_t)slot_id, enc, B, deterministic_gemm, eff_logits);
        } else {
            arch_ok = kont_metal_encode_gqa_layers(rt, mc, spec, plan->plan_bytecode, bc, slot, cb, &active_enc,
                                                   B, block_stride_elems, use_f16_kv, use_q8_kv, use_lineage_gqa,
                                                   &lineage_plan, deterministic_gemm, eff_logits, &sp);
        }
        if (!arch_ok) {
            if (active_enc) [active_enc endEncoding];
            release_slot_pins(slot);
            return invalid_ticket;
        }

        if (eff_logits) {
            kont_metal_encode_final_logits(rt, mc, slot, cb, &active_enc, B, sel_k, eff_logits, use_sparse_lm, deterministic_gemm);
        }
        ticket_flush_enc(&active_enc);

        if (mc->shared_event && mc->event_listener) {
            [cb encodeSignalEvent:mc->shared_event value:ticket.submit_epoch];
            [mc->shared_event notifyListener:mc->event_listener
                                     atValue:ticket.submit_epoch
                                       block:^(id<MTLSharedEvent> ev, uint64_t val) {
                (void)ev; (void)val;
                [fence signalDoneOnce];
            }];
        }
        [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCb) {
            (void)completedCb;
            [fence signalDoneOnce];
        }];

        kont_exec_plan_retain(plan);
        slot->pinned_plan = plan;
        slot->cb = cb;
        slot->fence = fence;
        mc->submitted_epoch = ticket.submit_epoch;
        slot->batch_len = (int32_t)B;
        slot->compute_logits = eff_logits;
        slot->looped_stage_mode = lstage;
        slot->moe_slice_ls = sp.ls;
        slot->moe_slice_le = sp.le;
        slot->in_flight = 1;
        [cb commit];
        return ticket;
    }
}

kont_exec_ticket_t kont_metal_plugin_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                                   int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || !plan) return invalid_ticket;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_exec_ticket_t ticket = submit_locked(mc, plan, bc, deterministic_gemm, compute_logits);
    os_unfair_lock_unlock(&mc->owner_lock);
    return ticket;
}

int32_t kont_metal_plugin_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || ticket.backend_id != (int32_t)KONT_BACKEND_METAL ||
        ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return 0;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    if (!slot->in_flight || slot->retiring || ticket.submit_epoch != slot->fence.ticket.submit_epoch ||
        ticket.submit_epoch != mc->retired_epoch + 1) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return 0;
    }
    slot->retiring = 1;
    KontMetalFence *wait_fence = slot->fence;
    id<MTLCommandBuffer> wait_cb = slot->cb;
    os_unfair_lock_unlock(&mc->owner_lock);

    @autoreleasepool {
        struct timespec tw0, tw1;
        clock_gettime(CLOCK_MONOTONIC, &tw0);
        if (wait_fence) {
            dispatch_semaphore_wait(wait_fence.done, DISPATCH_TIME_FOREVER);
        }
        [wait_cb waitUntilCompleted];
        clock_gettime(CLOCK_MONOTONIC, &tw1);
        double wait_ms = ((double)(tw1.tv_sec - tw0.tv_sec) * 1000.0) +
                         ((double)(tw1.tv_nsec - tw0.tv_nsec) * 1e-6);

        os_unfair_lock_lock(&mc->owner_lock);
        int32_t had_err = slot->cb.status == MTLCommandBufferStatusError;
        if (had_err) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    (slot->cb && slot->cb.error) ? [[slot->cb.error localizedDescription] UTF8String] : "unknown");
        } else {
            double gpu_start = (double)slot->cb.GPUStartTime;
            double gpu_end   = (double)slot->cb.GPUEndTime;
            if (gpu_end >= gpu_start && gpu_start > 0.0) {
                double active_ms = (gpu_end - gpu_start) * 1000.0;
                double union_add_ms = active_ms;
                double overlap_add_ms = 0.0;
                double gap_ms = 0.0;
                if (mc->gpu_cmd_count == 0ULL) {
                    mc->gpu_window_start_s = gpu_start;
                    mc->gpu_window_end_s   = gpu_end;
                    mc->gpu_merged_end_s   = gpu_end;
                } else {
                    if (gpu_start >= mc->gpu_merged_end_s) {
                        gap_ms = (gpu_start - mc->gpu_merged_end_s) * 1000.0;
                        mc->gpu_merged_end_s = gpu_end;
                    } else if (gpu_end > mc->gpu_merged_end_s) {
                        union_add_ms = (gpu_end - mc->gpu_merged_end_s) * 1000.0;
                        overlap_add_ms = active_ms - union_add_ms;
                        mc->gpu_merged_end_s = gpu_end;
                    } else {
                        union_add_ms = 0.0;
                        overlap_add_ms = active_ms;
                    }
                    if (gpu_start < mc->gpu_window_start_s) mc->gpu_window_start_s = gpu_start;
                    if (gpu_end > mc->gpu_window_end_s) mc->gpu_window_end_s = gpu_end;
                }
                mc->gpu_cmd_count += 1ULL;
                mc->gpu_active_ms_total += active_ms;
                mc->gpu_union_active_ms_total += union_add_ms;
                mc->gpu_overlap_ms_total += overlap_add_ms;
                mc->gpu_gap_ms_total += gap_ms;
                mc->host_wait_ms_total += wait_ms;
                mc->last_gpu_active_ms = active_ms;
                mc->last_gpu_gap_ms = gap_ms;
                mc->last_host_wait_ms = wait_ms;
                mc->prev_gpu_end_s = gpu_end;
            }
        }
        int32_t ran = had_err ? 0 : slot->batch_len;
        if (!had_err && (slot->looped_stage_mode == 1u || slot->looped_stage_mode == 3u) &&
            bc && bc->looped_anchor_buf && bc->looped_core0_buf &&
            ran > 0 && bc->looped_buf_cap_rows >= (uint32_t)ran) {
            id<MTLBuffer> buf_anchor = kont_metal_looped_buf(mc, 0);
            id<MTLBuffer> buf_m_prev = kont_metal_looped_buf(mc, 1);
            if (buf_anchor && buf_m_prev) {
                size_t x_bytes = (size_t)ran * mc->model->hidden_dim * sizeof(float);
                memcpy(bc->looped_anchor_buf, buf_anchor.contents, x_bytes);
                memcpy(bc->looped_core0_buf,  buf_m_prev.contents, x_bytes);
            }
        } else if (!had_err && bc && bc->X && ran > 0) {
            const kont_slice_plan_t sp_exit = kont_resolve_slice_plan(bc, mc->model->n_layers);
            if (sp_exit.exit_save_x) {
                if (sp_exit.keep_gpu_x) {
                    mc->buf_x_owner_bc = (const void *)bc;
                    mc->buf_x_owner_b  = (uint32_t)ran;
                    mc->buf_x_resident = 1u;
                } else {
                    memcpy(bc->X, mc->buf_X.contents, (size_t)ran * mc->model->hidden_dim * sizeof(float));
                    mc->buf_x_resident = 0u;
                }
            }
        }
        slot->looped_stage_mode = 0u;
        kont_metal_unpack_selective_results(mc, slot, ticket.slot_id, bc, ran);
        release_slot_pins(slot);
        kont_exec_plan_t *rel_plan = slot->pinned_plan;
        slot->pinned_plan = NULL;
        slot->cb = nil;
        const uint32_t moe_ls = slot->moe_slice_ls;
        const uint32_t moe_le = slot->moe_slice_le;
        mc->retired_epoch = ticket.submit_epoch;
        if (!had_err) {
            kont_metal_mla_moe_wave_retire(mc, mc->retired_epoch, moe_ls, moe_le);
        }
        slot->fence = nil;
        slot->retiring = 0;
        slot->in_flight = 0;
        os_unfair_lock_unlock(&mc->owner_lock);
        if (rel_plan) kont_exec_plan_release(rel_plan);
        return ran;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Non-Blocking Zero-Bubble 2-Bank Overlapped Async Super-Wave OOPP Metal 3
 * Dispatcher & Await Handle (`REQ-EMMU-58..61`, `ADR-0097`, `ADR-0104`,
 * `ADR-0106`, `csrc/backends/metal/metal_vpt_moe_hetero_cb.h`):
 *   - Routes each wave epoch to a strictly disjoint transient GPU scratch bank
 *     (`bank = kont_async_cb_pipeline_slot(gpu_dispatch_epoch, 2u)`), enabling
 *     back-to-back 2-CB GPU overlap (encoding & committing CB[w+1] BEFORE
 *     awaiting CB[w]) -> eliminates inter-wave host-encode GPU idle bubbles!
 *   - Pairs cleanly with TDP power-proportional E-Core (~1.2 W) Stage-0 pools
 *     so ALL performance CPU cores stay free for interactive desktop workloads.
 */

#ifndef KONT_METAL_VPT_MOE_HETERO_CB_H
#define KONT_METAL_VPT_MOE_HETERO_CB_H

#include "kont_emmu_superwave_hetero.h"
#include "kont_emmu_tdp_paced_pipeline.h"
#include "kont_emmu_epistemic_bypass_exfold.h"
#include "kont_emmu_online_exfold_slc.h"
#include "kont_emmu_megawave_slc_schedule.h"
#include "kont_emmu_megawave_pyramid_radix.h"
#include "kont_emmu_tiered_vpt_ring.h"
#include "kont_emmu_vpt_migration_dag.h"
#include "kont_emmu_parallel_coalesce_zerospill.h"
#include "kont_emmu_convergence_skip_compact_act.h"

typedef struct {
    uint32_t prev_tokens; uint32_t next_tokens; uint32_t hidden_dim;
    uint32_t sink_tokens; uint32_t local_tail_tokens; uint32_t use_epistemic_score;
    uint32_t spine_bit_count; uint32_t _pad;
} kont_vpt_radix_compact_params_t;

typedef struct {
    uint32_t layer_start; uint32_t layer_count; uint32_t n_experts; uint32_t pairs_per_layer;
    uint32_t max_slc_pinned; uint32_t decay_bps; uint32_t min_ema_promote_q8; uint32_t _pad;
} kont_vpt_slc_ema_params_t;

typedef struct {
    uint32_t layer_count; uint32_t n_experts; uint32_t hidden_dim; uint32_t max_slc_pinned;
    uint32_t min_cos_bps; uint32_t _pad0; uint32_t _pad1; uint32_t _pad2;
} kont_vpt_online_exfold_params_t;

typedef struct {
    uint32_t layer_idx; uint32_t n_experts; uint32_t batch_tokens; uint32_t top_k;
    uint32_t k_min; uint32_t k_min_protected; uint32_t mass_threshold_bps; uint32_t bypass_tau_bps;
    uint32_t hidden_dim; uint32_t ffn_dim; uint32_t act_kind; uint32_t group_cap;
    uint32_t cold_tail_max; uint32_t min_hot_tokens; uint32_t tau_fold_bps; uint32_t max_fold_fanin;
    uint32_t has_exfold; uint32_t has_epistemic_scores;
    uint32_t spine_bit_count; uint32_t wave_parity; uint32_t use_serpentine_slc; uint32_t n_buckets;
    uint32_t tg_x_gu[7]; uint32_t tg_x_dn[7];
} kont_vpt_epistemic_coalesce_params_t;

int kont_metal_vpt_dispatch_megawave_slc_async(kont_metal_vpt_moe_ctx_t *ctx,
                                               void *mtl_command_queue_opaque,
                                               uint32_t layer_start,
                                               uint32_t layer_count,
                                               const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                               const kont_metal_epistemic_bypass_desc_t *bypass_desc,
                                               const kont_metal_megawave_dispatch_cfg_t *megawave_cfg,
                                               uint32_t batch_tokens,
                                               uint32_t top_k,
                                               uint32_t k_min,
                                               uint32_t mass_threshold_bps,
                                               uint32_t hidden_dim,
                                               uint32_t sparse_ffn_dim,
                                               uint32_t shared_ffn_dim,
                                               uint32_t shared_dtype_code,
                                               uint32_t act_kind,
                                               uint32_t add_residual,
                                               uint64_t strata_mask,
                                               uint32_t hint_gu_dtype,
                                               uint32_t hint_dn_dtype,
                                               const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                               void *buf_x_ping_opaque,
                                               void *buf_y_pong_opaque,
                                               void *buf_ids_all_layers_opaque,
                                               void *buf_wts_all_layers_opaque,
                                               void *buf_mid_opaque,
                                               uint64_t gpu_dispatch_epoch,
                                               void **out_mtl_cb_opaque) {
    if (!ctx || !mtl_command_queue_opaque || !layer_descs || !out_mtl_cb_opaque ||
        !buf_x_ping_opaque || !buf_y_pong_opaque || !buf_ids_all_layers_opaque ||
        !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    *out_mtl_cb_opaque = NULL;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;
    kont_dyn_topk_policy_t dkpol = { k_min, top_k, mass_threshold_bps };
    if (!kont_dyn_topk_policy_ok(&dkpol)) return -1;

    uint32_t active_bank = 0u; const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;

    uint32_t eff_group_cap = KONT_APPLE_VPT_WS128_M;
    uint32_t n_buckets = 6u;
    uint32_t use_serpentine_slc = 0u;
    uint32_t use_ws_shuf = 0u;
    uint32_t use_decoupled_dag = 0u;
    uint32_t use_par_zs = 0u;
    uint32_t use_compact_act = 0u;
    uint32_t conv_tau_bps = 0u, conv_max_streak = 2u;
    uint32_t graded_ceil = 0u, graded_floor = 0u, dn_mass_bps = 0u, dn_min_blk = 1u, use_graded_sp = 0u, use_blk_sp_dn = 0u;
    uint32_t use_active_sh = 0u, use_spine_pure = 0u, use_req80 = 0u;
    if (megawave_cfg != NULL) {
        eff_group_cap = (megawave_cfg->group_cap == KONT_MEGAWAVE_BUCKET_CAP_MULTITILE)
                        ? KONT_MEGAWAVE_BUCKET_CAP_MULTITILE : KONT_MEGAWAVE_BUCKET_CAP_STANDARD;
        n_buckets = (eff_group_cap >= KONT_MEGAWAVE_BUCKET_CAP_MULTITILE) ? 7u : 6u;
        use_serpentine_slc = (megawave_cfg->enable_serpentine_slc != 0u) ? 1u : 0u;
        use_ws_shuf = (megawave_cfg->enable_ws_shuf != 0u) ? 1u : 0u;
        use_decoupled_dag = (megawave_cfg->enable_decoupled_shared_dag != 0u) ? 1u : 0u;
        use_par_zs = (megawave_cfg->enable_parallel_coalesce_zerospill != 0u &&
                      kont_zerospill_paired_eligible(hidden_dim, sparse_ffn_dim, batch_tokens)) ? 1u : 0u;
        use_compact_act = (use_par_zs != 0u && megawave_cfg->enable_compact_act_pipe != 0u) ? 1u : 0u;
        conv_tau_bps = (use_compact_act != 0u) ? megawave_cfg->conv_skip_tau_bps : 0u;
        conv_max_streak = (megawave_cfg->conv_max_skip_streak > 0u) ? megawave_cfg->conv_max_skip_streak : 2u;
        if (conv_tau_bps > 0u) {
            kont_conv_depth_skip_policy_t cpol = { conv_tau_bps, conv_max_streak, 0u, 1u };
            if (!kont_conv_depth_skip_policy_ok(&cpol)) return -1;
        }
        if (kont_vpt_validate_graded_blk_sparse_cfg(megawave_cfg, top_k, conv_tau_bps, sparse_ffn_dim, use_compact_act,
                &graded_ceil, &graded_floor, &dn_mass_bps, &dn_min_blk, &use_graded_sp, &use_blk_sp_dn) != 0) return -1;
        if (kont_vpt_validate_active_shared_cfg(megawave_cfg, batch_tokens, top_k, mass_threshold_bps,
                eff_group_cap, use_compact_act, &use_active_sh, &use_spine_pure) != 0) return -1;
        use_req80 = (use_active_sh != 0u || use_spine_pure != 0u) ? 1u : 0u;
        uint64_t tot_b = 0ULL, avail_b = 0ULL;
        uint32_t plvl = kont_apple_query_os_pressure_level(&tot_b, &avail_b);
        uint32_t live_avail_mib = (uint32_t)(avail_b >> 20u);
        uint32_t max_ws_mib = (megawave_cfg->max_workspace_mib > 0u) ? megawave_cfg->max_workspace_mib : 512u;
        uint32_t min_head_mib = (megawave_cfg->min_live_headroom_mib > 0u) ? megawave_cfg->min_live_headroom_mib : 4096u;
        kont_megawave_amortize_plan_t mwp = {
            (megawave_cfg->waves_fused > 0u) ? megawave_cfg->waves_fused : 1u,
            (megawave_cfg->base_wave_tokens > 0u) ? megawave_cfg->base_wave_tokens : batch_tokens,
            batch_tokens, top_k, st.n_experts, hidden_dim, sparse_ffn_dim,
            eff_group_cap, KONT_VPT_MAX_WAVE_GROUPS, max_ws_mib
        };
        if (!kont_megawave_amortize_plan_ok(&mwp, live_avail_mib, min_head_mib, plvl)) return -4;
        if (hidden_dim < 256u || (hidden_dim & 31u) != 0u || sparse_ffn_dim < 256u || (sparse_ffn_dim & 31u) != 0u) return -1;
        if (use_par_zs != 0u) {
            eff_group_cap = KONT_ZEROSPILL_TILE_CAP_STANDARD;
            n_buckets = 5u;
        }
    } else {
        if (!kont_superwave_plan_ok(batch_tokens, st.n_experts, top_k, hidden_dim, sparse_ffn_dim, KONT_APPLE_VPT_WS128_M)) return -1;
    }
    uint32_t bypass_tau_bps = (bypass_desc != NULL) ? bypass_desc->bypass_tau_bps : 0u;
    uint32_t k_min_prot     = (bypass_desc != NULL && bypass_desc->k_min_protected > 0u) ? bypass_desc->k_min_protected : k_min;
    uint32_t cold_tail_max  = (bypass_desc != NULL) ? bypass_desc->cold_tail_max : 0u;
    uint32_t min_hot_tokens = (bypass_desc != NULL) ? bypass_desc->min_hot_tokens : 0u;
    int has_epist_scores    = (bypass_desc != NULL && bypass_desc->token_epistemic_scores != NULL && bypass_desc->score_count >= batch_tokens) ? 1 : 0;
    uint32_t max_b_check    = (megawave_cfg != NULL) ? 4096u : KONT_SUPERWAVE_MAX_BATCH;
    if (bypass_desc != NULL &&
        !kont_epistemic_coalesce_plan_ok(batch_tokens, max_b_check, st.n_experts, top_k,
                                         bypass_tau_bps, (oopp_desc != NULL) ? oopp_desc->tau_fold_bps : 0u)) {
        return -1;
    }

    uint32_t l_toks[KONT_VPT_MAX_PIPE_LAYERS];
    uint32_t sink_toks = 0u, tail_toks = 0u, tau_fold_bps = 0u, max_fold_fanin = 4u;
    int has_exfold = 0;
    if (oopp_desc != NULL) {
        for (uint32_t l = 0u; l < layer_count; ++l) {
            uint32_t lt = oopp_desc->layer_tokens[l];
            if (lt == 0u || lt > batch_tokens) return -1;
            if (l > 0u && lt > l_toks[l - 1u]) return -1;
            if (l > 0u && lt < l_toks[l - 1u]) {
                int compact_ok = (megawave_cfg != NULL)
                    ? kont_megawave_pyramid_compact_ok(l_toks[l - 1u], lt, KONT_RADIX_PYRAMID_MAX_MEGA_BATCH,
                                                       oopp_desc->sink_tokens, oopp_desc->local_tail_tokens,
                                                       oopp_desc->spine_pinned_count)
                    : kont_superwave_oopp_compact_ok(l_toks[l - 1u], lt, KONT_SUPERWAVE_MAX_BATCH,
                                                     oopp_desc->sink_tokens, oopp_desc->local_tail_tokens,
                                                     oopp_desc->spine_pinned_count);
                if (!compact_ok) return -1;
            }
            l_toks[l] = lt;
        }
        sink_toks = oopp_desc->sink_tokens; tail_toks = oopp_desc->local_tail_tokens;
        tau_fold_bps = oopp_desc->tau_fold_bps;
        max_fold_fanin = (oopp_desc->max_fold_fanin > 0u) ? oopp_desc->max_fold_fanin : 4u;
        has_exfold = ((oopp_desc->exfold_table_all_layers != NULL ||
                       (ctx->online_exfold_ready != 0u && ctx->buf_online_exfold_tbl != nil)) &&
                      tau_fold_bps > 0u) ? 1 : 0;
    } else {
        for (uint32_t l = 0u; l < layer_count; ++l) l_toks[l] = batch_tokens;
    }

    uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;
    uint32_t eff_ring_banks = (megawave_cfg != NULL && megawave_cfg->ring_banks >= KONT_MEGAWAVE_RING_MIN_BANKS &&
                               megawave_cfg->ring_banks <= KONT_MEGAWAVE_RING_MAX_BANKS)
                              ? megawave_cfg->ring_banks : KONT_MEGAWAVE_RING_MIN_BANKS;
    uint32_t scratch_slot = kont_megawave_ring_slot(gpu_dispatch_epoch, eff_ring_banks);
    kont_vpt_async_scratch_bank_t *sb = &ctx->async_banks[scratch_slot];
    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        uint32_t pairs_max = batch_tokens * top_k;
        size_t need_out_bk  = (size_t)pairs_max * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_xnorm   = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(float);
        size_t need_xnorm_h = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shmid   = (size_t)batch_tokens * (size_t)(shared_ffn_dim > 0u ? shared_ffn_dim : 64u) * sizeof(uint16_t);
        size_t need_shout   = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shg     = (size_t)batch_tokens * sizeof(float);
        size_t need_logits  = (size_t)batch_tokens * (size_t)st.n_experts * sizeof(float);
        size_t need_exfold  = (size_t)layer_count * (size_t)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
        if (!sb->buf_out_bk || sb->out_bk_cap < need_out_bk) { sb->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared]; sb->out_bk_cap = need_out_bk; }
        if (!sb->buf_ffn_xnorm || sb->ffn_xnorm_cap < need_xnorm) { sb->buf_ffn_xnorm = [ctx->device newBufferWithLength:need_xnorm options:MTLResourceStorageModeShared]; sb->ffn_xnorm_cap = need_xnorm; }
        if (!sb->buf_ffn_xnorm_h || sb->ffn_xnorm_h_cap < need_xnorm_h) { sb->buf_ffn_xnorm_h = [ctx->device newBufferWithLength:need_xnorm_h options:MTLResourceStorageModeShared]; sb->ffn_xnorm_h_cap = need_xnorm_h; }
        if (!sb->buf_ffn_sh_mid || sb->ffn_sh_mid_cap < need_shmid) { sb->buf_ffn_sh_mid = [ctx->device newBufferWithLength:need_shmid options:MTLResourceStorageModeShared]; sb->ffn_sh_mid_cap = need_shmid; }
        if (!sb->buf_ffn_sh_out || sb->ffn_sh_out_cap < need_shout) { sb->buf_ffn_sh_out = [ctx->device newBufferWithLength:need_shout options:MTLResourceStorageModeShared]; sb->ffn_sh_out_cap = need_shout; }
        if (!sb->buf_ffn_sh_gate || sb->ffn_sh_gate_cap < need_shg) { sb->buf_ffn_sh_gate = [ctx->device newBufferWithLength:need_shg options:MTLResourceStorageModeShared]; sb->ffn_sh_gate_cap = need_shg; }
        if (!sb->buf_ffn_logits || sb->ffn_logits_cap < need_logits) { sb->buf_ffn_logits = [ctx->device newBufferWithLength:need_logits options:MTLResourceStorageModeShared]; sb->ffn_logits_cap = need_logits; }
        size_t need_sorted_pairs = (size_t)layer_count * (size_t)(pairs_max > KONT_VPT_MAX_WAVE_PAIRS ? pairs_max : KONT_VPT_MAX_WAVE_PAIRS);
        uint32_t need_oopp_toks  = (batch_tokens > 1024u) ? batch_tokens : 1024u;
        uint32_t need_spine_wds  = (need_oopp_toks + 31u) >> 5u;
        if (!sb->buf_sorted_tok || sb->sorted_pairs_cap < need_sorted_pairs) {
            sb->buf_sorted_tok = [ctx->device newBufferWithLength:(NSUInteger)(need_sorted_pairs * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            sb->buf_sorted_bk  = [ctx->device newBufferWithLength:(NSUInteger)(need_sorted_pairs * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            sb->sorted_pairs_cap = need_sorted_pairs;
        }
        if (!sb->buf_bucket6_groups || sb->bucket_slots_cap < KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX) {
            sb->buf_bucket6_groups   = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
            sb->buf_bucket6_indirect = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments)) options:MTLResourceStorageModeShared];
            sb->buf_bucket6_params   = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX * sizeof(kont_vpt_moe_params_t)) options:MTLResourceStorageModeShared];
            sb->bucket_slots_cap = KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX;
        }
        if (!sb->buf_oopp_epistemic || sb->oopp_tok_cap < need_oopp_toks) {
            sb->buf_oopp_epistemic   = [ctx->device newBufferWithLength:(NSUInteger)(need_oopp_toks * sizeof(float)) options:MTLResourceStorageModeShared];
            sb->buf_oopp_epistemic_b = [ctx->device newBufferWithLength:(NSUInteger)(need_oopp_toks * sizeof(float)) options:MTLResourceStorageModeShared];
            sb->buf_oopp_radix_bins  = [ctx->device newBufferWithLength:(NSUInteger)(need_oopp_toks * sizeof(uint8_t)) options:MTLResourceStorageModeShared];
            sb->buf_oopp_spine_bits  = [ctx->device newBufferWithLength:(NSUInteger)(need_spine_wds * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            sb->buf_oopp_orig_a      = [ctx->device newBufferWithLength:(NSUInteger)(need_oopp_toks * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            sb->buf_oopp_orig_b      = [ctx->device newBufferWithLength:(NSUInteger)(need_oopp_toks * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            sb->buf_oopp_kept_idx    = [ctx->device newBufferWithLength:(NSUInteger)(need_oopp_toks * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            sb->oopp_tok_cap = need_oopp_toks;
        }
        if (!ctx->buf_slc_zero_mask) {
            ctx->buf_slc_zero_mask = [ctx->device newBufferWithLength:(16u * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            memset(ctx->buf_slc_zero_mask.contents, 0, 16u * sizeof(uint32_t));
        }
        if (use_par_zs != 0u) kont_vpt_ensure_par_coalesce_scratch(ctx->device, sb);
        if (use_compact_act != 0u) kont_vpt_ensure_conv_compact_scratch(ctx->device, sb, batch_tokens);
        if (use_graded_sp != 0u) kont_vpt_ensure_blk_sparse_scratch(ctx->device, sb);
        if (use_req80 != 0u) {
            kont_vpt_ensure_active_sh_scratch(ctx->device, sb, batch_tokens);
            memset(sb->buf_active_sh_cnt.contents, 0, 16u * sizeof(uint32_t));
        }
        if (!sb->buf_oopp_exfold || sb->oopp_exfold_cap < need_exfold) { sb->buf_oopp_exfold = [ctx->device newBufferWithLength:need_exfold options:MTLResourceStorageModeShared]; sb->oopp_exfold_cap = need_exfold; }
        if (!sb->buf_ffn_layers) { sb->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared]; }
        memcpy(sb->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        uint32_t *orig_init = (uint32_t *)sb->buf_oopp_orig_a.contents;
        for (uint32_t b = 0u; b < batch_tokens; ++b) orig_init[b] = b;
        memset(sb->buf_oopp_epistemic.contents, 0, batch_tokens * sizeof(float));
        if (has_epist_scores) {
            memcpy(sb->buf_oopp_epistemic.contents, bypass_desc->token_epistemic_scores, batch_tokens * sizeof(float));
        }
        memset(sb->buf_oopp_spine_bits.contents, 0, (size_t)need_spine_wds * sizeof(uint32_t));
        uint32_t spine_bit_count = 0u;
        if (megawave_cfg != NULL && megawave_cfg->ext_spine_bits != NULL && megawave_cfg->ext_spine_bit_count > 0u) {
            uint32_t copy_bits = (megawave_cfg->ext_spine_bit_count <= need_oopp_toks) ? megawave_cfg->ext_spine_bit_count : need_oopp_toks;
            uint32_t copy_wds  = (copy_bits + 31u) >> 5u;
            memcpy(sb->buf_oopp_spine_bits.contents, megawave_cfg->ext_spine_bits, (size_t)copy_wds * sizeof(uint32_t));
            spine_bit_count = copy_bits;
        }
        if (oopp_desc != NULL) {
            if (spine_bit_count == 0u) {
                memcpy(sb->buf_oopp_spine_bits.contents, oopp_desc->protected_spine_bits, 16u * sizeof(uint32_t));
                spine_bit_count = 512u;
            }
            if (oopp_desc->exfold_table_all_layers != NULL && tau_fold_bps > 0u) {
                memcpy(sb->buf_oopp_exfold.contents, oopp_desc->exfold_table_all_layers, need_exfold);
            }
        }
        id<MTLBuffer> active_exfold_buf = (oopp_desc != NULL && oopp_desc->exfold_table_all_layers == NULL &&
                                           ctx->online_exfold_ready != 0u && ctx->buf_online_exfold_tbl != nil)
                                          ? ctx->buf_online_exfold_tbl : sb->buf_oopp_exfold;

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        int rc_s = (strata_mask != 0ULL)
            ? kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, strata_mask, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata)
            : kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata);
        if (rc_s != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        static const uint32_t kGuRows[7] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, KONT_APPLE_VPT_WS16_N_GU, 32u, KONT_APPLE_VPT_WS64_N_GU, KONT_APPLE_VPT_WS128_N_GU, KONT_APPLE_VPT_WS128_N_GU };
        static const uint32_t kDnRows[7] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, KONT_APPLE_VPT_WS16_N_DN, 64u, KONT_APPLE_VPT_WS64_N_DN, KONT_APPLE_VPT_WS128_N_DN, KONT_APPLE_VPT_WS128_N_DN };
        static const uint32_t kBktThr[7] = { 128u, 128u, 128u, 128u, 256u, 256u, 256u };
        id<MTLComputePipelineState> pso_gu[7] = {
            (use_compact_act != 0u) ? ctx->pso_gemv_compact_gu_small[gu_slot] : ctx->pso_gemv_fp16_gu_m4[gu_slot],
            (use_compact_act != 0u) ? ctx->pso_amx_compact_gu_medium[gu_slot] : ctx->pso_amx_fp16_k64_gu_m8[gu_slot],
            ctx->pso_ws16_2bar_gu_h[gu_slot],
            (use_req80 != 0u && use_blk_sp_dn != 0u) ? ctx->pso_zerospill_paired_m32_gu_energy_h[gu_slot] : ctx->pso_ws32_2bar_gu_h[gu_slot],
            (use_blk_sp_dn != 0u) ? ctx->pso_zerospill_paired_gu_energy_h[gu_slot]
                : ((use_par_zs != 0u) ? ctx->pso_zerospill_paired_gu_h[gu_slot] : ctx->pso_ws64_2bar_gu_h[gu_slot]),
            (use_ws_shuf != 0u && ctx->pso_ws_shuf_gu_h[gu_slot] != nil) ? ctx->pso_ws_shuf_gu_h[gu_slot] : ctx->pso_ws128_2bar_gu_h[gu_slot],
            ctx->pso_ws256_2bar_gu_h[gu_slot]
        };
        id<MTLComputePipelineState> pso_dn[7] = {
            ctx->pso_gemv_fp16_dn_m4[dn_slot], ctx->pso_amx_fp16_k64_dn_m8[dn_slot],
            ctx->pso_ws16_2bar_dn[dn_slot],
            (use_req80 != 0u && use_blk_sp_dn != 0u) ? ctx->pso_zerospill_paired_m32_dn_sparse[dn_slot] : ctx->pso_ws32_2bar_dn[dn_slot],
            (use_blk_sp_dn != 0u) ? ctx->pso_zerospill_paired_dn_sparse[dn_slot]
                : ((use_par_zs != 0u) ? ctx->pso_zerospill_paired_dn[dn_slot] : ctx->pso_ws64_2bar_dn[dn_slot]),
            (use_ws_shuf != 0u && ctx->pso_ws_shuf_dn[dn_slot] != nil) ? ctx->pso_ws_shuf_dn[dn_slot] : ctx->pso_ws128_2bar_dn[dn_slot],
            ctx->pso_ws256_2bar_dn[dn_slot]
        };
        uint32_t tg_x_gu[7], tg_x_dn[7];
        for (uint32_t b = 0u; b < 7u; ++b) {
            tg_x_gu[b] = (sparse_ffn_dim + kGuRows[b] - 1u) / kGuRows[b];
            tg_x_dn[b] = (hidden_dim + kDnRows[b] - 1u) / kDnRows[b];
        }

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        id<MTLBuffer> cur_in = bping, cur_out = bpong;
        id<MTLBuffer> orig_cur = sb->buf_oopp_orig_a, orig_nxt = sb->buf_oopp_orig_b;
        id<MTLBuffer> epist_cur = sb->buf_oopp_epistemic, epist_nxt = sb->buf_oopp_epistemic_b;
        uint32_t prev_B = batch_tokens;
        int stage1_fused_by_prev = 0;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            uint32_t cur_B = l_toks[li];
            if (li > 0u && cur_B < prev_B) {
                kont_vpt_oopp_compact_params_t ocp = { prev_B, cur_B, hidden_dim, sink_toks, tail_toks, (uint32_t)has_epist_scores };
                if (megawave_cfg != NULL || prev_B > KONT_SUPERWAVE_MAX_BATCH) {
                    kont_vpt_radix_compact_params_t rcp = {
                        prev_B, cur_B, hidden_dim, sink_toks, tail_toks, (uint32_t)has_epist_scores, spine_bit_count, 0u
                    };
                    [enc setComputePipelineState:ctx->pso_oopp_pyramid_radix_megawave];
                    [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:epist_cur offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:2]; [enc setBuffer:orig_cur offset:0 atIndex:3];
                    [enc setBuffer:sb->buf_oopp_kept_idx offset:0 atIndex:4]; [enc setBuffer:orig_nxt offset:0 atIndex:5];
                    [enc setBuffer:epist_nxt offset:0 atIndex:6]; [enc setBuffer:sb->buf_oopp_radix_bins offset:0 atIndex:7];
                    [enc setBytes:&rcp length:sizeof(rcp) atIndex:8];
                    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    id<MTLBuffer> te = epist_cur; epist_cur = epist_nxt; epist_nxt = te;
                } else {
                    [enc setComputePipelineState:ctx->pso_oopp_pyramid_select_superwave];
                    [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:epist_cur offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:2]; [enc setBuffer:orig_cur offset:0 atIndex:3];
                    [enc setBuffer:sb->buf_oopp_kept_idx offset:0 atIndex:4]; [enc setBuffer:orig_nxt offset:0 atIndex:5];
                    [enc setBytes:&ocp length:sizeof(ocp) atIndex:6];
                    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                }

                [enc setComputePipelineState:ctx->pso_oopp_pyramid_gather];
                [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:sb->buf_oopp_kept_idx offset:0 atIndex:1];
                [enc setBuffer:cur_out offset:0 atIndex:2]; [enc setBytes:&ocp length:sizeof(ocp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                id<MTLBuffer> tb = cur_in; cur_in = cur_out; cur_out = tb;
                id<MTLBuffer> to = orig_cur; orig_cur = orig_nxt; orig_nxt = to;
                prev_B = cur_B;
                stage1_fused_by_prev = 0;
            }

            uint32_t max_bkt = (use_par_zs != 0u) ? 4u : kont_megawave_adaptive_bucket_index(cur_B, eff_group_cap);
            size_t pair_stride = (pairs_max > KONT_VPT_MAX_WAVE_PAIRS) ? (size_t)pairs_max : (size_t)KONT_VPT_MAX_WAVE_PAIRS;
            NSUInteger pair_off = (NSUInteger)li * pair_stride * sizeof(uint32_t);
            NSUInteger ids_off  = (NSUInteger)li * (NSUInteger)pairs_max * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs_max * sizeof(float);
            kont_vpt_full_ffn_params_t fp = { cur_B, top_k, hidden_dim, shared_ffn_dim, act_kind, shared_dtype_code, li, (add_residual != 0u) ? 1u : 0u };
            kont_vpt_router_params_t rp = { cur_B, st.n_experts, top_k, hidden_dim };
            int use_sh_zsp   = (use_par_zs != 0u && shared_ffn_dim > 0u && kont_zerospill_paired_eligible(hidden_dim, shared_ffn_dim, cur_B)) ? 1 : 0;
            uint32_t eff_active_sh = (use_active_sh != 0u && use_decoupled_dag != 0u && use_sh_zsp != 0) ? 1u : 0u;
            int use_sh_mt    = (!use_sh_zsp && kont_shared_expert_multitile_ok(cur_B, shared_ffn_dim, hidden_dim)) ? 1 : 0;
            int use_sh_ws128 = (!use_sh_mt && cur_B >= 25u && (shared_ffn_dim & 31u) == 0u) ? 1 : 0;
            int use_sh_amx   = (!use_sh_mt && !use_sh_ws128 && cur_B > 4u && (shared_ffn_dim & 63u) == 0u) ? 1 : 0;

            if (!stage1_fused_by_prev) {
                [enc setComputePipelineState:ctx->pso_rmsnorm_shgate_fp16];
                [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:sb->buf_ffn_xnorm offset:0 atIndex:2]; [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:3];
                [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBytes:&fp length:sizeof(fp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            }

            /* Wave A (CONCURRENT): Weight-Stationary Router || Shared Expert GU */
            NSUInteger l_goff = (NSUInteger)li * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger l_ioff = (NSUInteger)li * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments);
            NSUInteger l_poff = (NSUInteger)li * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX * sizeof(kont_vpt_moe_params_t);
            int use_router_ws = ((cur_B >= KONT_SUPERWAVE_ROUTER_MIN_BATCH) &&
                                 kont_apple_router_ws_ok(hidden_dim, 128u, 32u, 32u, 40u, 8u)) ? 1 : 0;
            if (use_router_ws) {
                [enc setComputePipelineState:ctx->pso_router_logits_ws_h];
                [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (cur_B > 4u) {
                [enc setComputePipelineState:ctx->pso_router_logits_amx];
                [enc setBuffer:sb->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (cur_B + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else {
                [enc setComputePipelineState:ctx->pso_router_logits_sw8];
                [enc setBuffer:sb->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
            if (shared_ffn_dim > 0u && !use_decoupled_dag) {
                if (use_sh_zsp) {
                    kont_vpt_encode_shared_zerospill_gu(ctx, enc, sb, &fp, sizeof(fp), cur_B, shared_ffn_dim);
                } else if (use_sh_mt) {
                    [enc setComputePipelineState:ctx->pso_sh_gu_multitile];
                    [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 255u) / 256u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else if (use_sh_ws128) {
                    [enc setComputePipelineState:ctx->pso_sh_gu_ws128];
                    [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_gu_amx : ctx->pso_sh_gu_sw8)];
                    [enc setBuffer:sb->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 15u) / 16u, 1)
                                                          : MTLSizeMake((shared_ffn_dim + 15u) / 16u, cur_B, 1))
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Wave B (CONCURRENT): 1-TG Coalescer (Adaptive 7-Bucket + Serpentine SLC) || Shared Expert DN */
            NSUInteger exfold_off = (NSUInteger)li * (NSUInteger)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
            if (bypass_desc != NULL || megawave_cfg != NULL) {
                uint32_t eff_serp = (use_serpentine_slc != 0u && ctx->buf_slc_hot_mask != nil) ? 1u : 0u;
                id<MTLBuffer> slc_mask_buf = (eff_serp != 0u) ? ctx->buf_slc_hot_mask : ctx->buf_slc_zero_mask;
                NSUInteger slc_mask_off = (eff_serp != 0u) ? ((NSUInteger)(layer_start + li) * 16u * sizeof(uint32_t)) : 0u;
                kont_vpt_epistemic_coalesce_params_t ecp = {
                    layer_start + li, st.n_experts, cur_B, top_k,
                    k_min, k_min_prot, mass_threshold_bps, bypass_tau_bps,
                    hidden_dim, sparse_ffn_dim, act_kind, eff_group_cap,
                    cold_tail_max, min_hot_tokens, tau_fold_bps, max_fold_fanin,
                    (uint32_t)has_exfold, (uint32_t)has_epist_scores,
                    spine_bit_count, (uint32_t)(gpu_dispatch_epoch & 1ULL), eff_serp, n_buckets,
                    {0}, {0}
                };
                for (uint32_t b = 0u; b < 7u; ++b) { ecp.tg_x_gu[b] = tg_x_gu[b]; ecp.tg_x_dn[b] = tg_x_dn[b]; }
                if (use_req80 != 0u) {
                    kont_vpt_active_sh_extra_t ax = {
                        conv_tau_bps, conv_max_streak, 1u, li, graded_ceil, graded_floor,
                        sb->blk_energy_words, eff_active_sh, use_spine_pure, shared_ffn_dim, 0u, 0u
                    };
                    kont_vpt_encode_active_sh_coalesce_and_sh_gu(ctx, enc, sb, active_exfold_buf, exfold_off, orig_cur, epist_cur,
                        bids_all, ids_off, bwts_all, wts_off, l_goff, pair_off, l_ioff, l_poff, slc_mask_buf, slc_mask_off,
                        &ecp, sizeof(ecp), &ax, &fp, sizeof(fp), cur_B, top_k, shared_ffn_dim, eff_active_sh);
                } else if (use_graded_sp != 0u) {
                    kont_vpt_graded_coalesce_extra_t gx = { conv_tau_bps, conv_max_streak, 1u, li, graded_ceil, graded_floor, sb->blk_energy_words, 0u };
                    kont_vpt_encode_graded_par_coalesce_3phase(ctx, enc, sb, active_exfold_buf, exfold_off, orig_cur, epist_cur,
                        bids_all, ids_off, bwts_all, wts_off, l_goff, pair_off, l_ioff, l_poff, slc_mask_buf, slc_mask_off, &ecp, sizeof(ecp), &gx, cur_B, top_k);
                } else if (use_compact_act != 0u) {
                    kont_vpt_conv_coalesce_extra_t cx = { conv_tau_bps, conv_max_streak, 1u, li };
                    kont_vpt_encode_conv_par_coalesce_3phase(
                        ctx, enc, sb, active_exfold_buf, exfold_off, orig_cur, epist_cur,
                        bids_all, ids_off, bwts_all, wts_off, l_goff, pair_off, l_ioff, l_poff,
                        slc_mask_buf, slc_mask_off, &ecp, sizeof(ecp), &cx, cur_B, top_k);
                } else if (use_par_zs != 0u) {
                    kont_vpt_encode_par_coalesce_3phase(
                        ctx, enc, sb, active_exfold_buf, exfold_off, orig_cur, epist_cur,
                        bids_all, ids_off, bwts_all, wts_off, l_goff, pair_off, l_ioff, l_poff,
                        slc_mask_buf, slc_mask_off, &ecp, sizeof(ecp), cur_B, top_k);
                } else {
                    [enc setComputePipelineState:ctx->pso_router_epistemic_coalesce];
                    [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:0]; [enc setBuffer:active_exfold_buf offset:exfold_off atIndex:1];
                    [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:2]; [enc setBuffer:orig_cur offset:0 atIndex:3];
                    [enc setBuffer:epist_cur offset:0 atIndex:4];
                    [enc setBuffer:bids_all offset:ids_off atIndex:5]; [enc setBuffer:bwts_all offset:wts_off atIndex:6];
                    [enc setBuffer:sb->buf_bucket6_groups offset:l_goff atIndex:7];
                    [enc setBuffer:sb->buf_sorted_tok offset:pair_off atIndex:8]; [enc setBuffer:sb->buf_sorted_bk offset:pair_off atIndex:9];
                    [enc setBuffer:sb->buf_bucket6_indirect offset:l_ioff atIndex:10]; [enc setBuffer:sb->buf_bucket6_params offset:l_poff atIndex:11];
                    [enc setBytes:&ecp length:sizeof(ecp) atIndex:12];
                    [enc setBuffer:slc_mask_buf offset:slc_mask_off atIndex:13];
                    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
            } else {
                kont_vpt_fused_b512_coalesce_params_t fbp = {
                    layer_start + li, st.n_experts, cur_B, top_k, k_min, mass_threshold_bps,
                    hidden_dim, sparse_ffn_dim, act_kind, KONT_APPLE_VPT_WS128_M,
                    tau_fold_bps, max_fold_fanin, (uint32_t)has_exfold, {0}, {0}
                };
                for (uint32_t b = 0u; b < 6u; ++b) { fbp.tg_x_gu[b] = tg_x_gu[b]; fbp.tg_x_dn[b] = tg_x_dn[b]; }
                [enc setComputePipelineState:ctx->pso_router_dynk_exfold_b512];
                [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:0]; [enc setBuffer:active_exfold_buf offset:exfold_off atIndex:1];
                [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:2]; [enc setBuffer:orig_cur offset:0 atIndex:3];
                [enc setBuffer:bids_all offset:ids_off atIndex:4]; [enc setBuffer:bwts_all offset:wts_off atIndex:5];
                [enc setBuffer:sb->buf_bucket6_groups offset:l_goff atIndex:6];
                [enc setBuffer:sb->buf_sorted_tok offset:pair_off atIndex:7]; [enc setBuffer:sb->buf_sorted_bk offset:pair_off atIndex:8];
                [enc setBuffer:sb->buf_bucket6_indirect offset:l_ioff atIndex:9]; [enc setBuffer:sb->buf_bucket6_params offset:l_poff atIndex:10];
                [enc setBytes:&fbp length:sizeof(fbp) atIndex:11];
                [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
            if (shared_ffn_dim > 0u && eff_active_sh == 0u) {
                if (use_decoupled_dag) {
                    /* REQ-EMMU-73/75 Decoupled DAG Stage 2: Coalescer || Shared GU */
                    if (use_sh_zsp) {
                        kont_vpt_encode_shared_zerospill_gu(ctx, enc, sb, &fp, sizeof(fp), cur_B, shared_ffn_dim);
                    } else if (use_sh_mt) {
                        [enc setComputePipelineState:ctx->pso_sh_gu_multitile];
                        [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 255u) / 256u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (use_sh_ws128) {
                        [enc setComputePipelineState:ctx->pso_sh_gu_ws128];
                        [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else {
                        [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_gu_amx : ctx->pso_sh_gu_sw8)];
                        [enc setBuffer:sb->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                        [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 15u) / 16u, 1)
                                                              : MTLSizeMake((shared_ffn_dim + 15u) / 16u, cur_B, 1))
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    }
                } else {
                    if (use_sh_zsp) {
                        kont_vpt_encode_shared_zerospill_dn(ctx, enc, sb, &fp, sizeof(fp), cur_B, hidden_dim);
                    } else if (use_sh_mt) {
                        [enc setComputePipelineState:ctx->pso_sh_dn_multitile];
                        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                        [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (cur_B + 255u) / 256u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (use_sh_ws128) {
                        [enc setComputePipelineState:ctx->pso_sh_dn_ws128];
                        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                        [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else {
                        [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_dn_amx : ctx->pso_sh_dn_sw8)];
                        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                        [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                        [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((hidden_dim + 31u) / 32u, (cur_B + 15u) / 16u, 1)
                                                              : MTLSizeMake((hidden_dim + 15u) / 16u, cur_B, 1))
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    }
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX + b;
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0];
                [enc setBuffer:((use_compact_act != 0u || b >= 2u) ? sb->buf_ffn_xnorm_h : sb->buf_ffn_xnorm) offset:0 atIndex:1];
                [enc setBuffer:sb->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:sb->buf_sorted_tok offset:pair_off atIndex:3]; [enc setBuffer:sb->buf_sorted_bk offset:pair_off atIndex:4];
                [enc setBuffer:bmid offset:0 atIndex:5]; [enc setBuffer:sb->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:6];
                if (use_blk_sp_dn != 0u && (b == 4u || (use_req80 != 0u && b == 3u))) [enc setBuffer:sb->buf_blk_energy offset:0 atIndex:7];
                [enc dispatchThreadgroupsWithIndirectBuffer:sb->buf_bucket6_indirect indirectBufferOffset:(NSUInteger)(slot * 2u) * sizeof(MTLDispatchThreadgroupsIndirectArguments) threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            if (shared_ffn_dim > 0u && use_decoupled_dag) {
                /* REQ-EMMU-73/75/80 Decoupled DAG Stage 3: Sparse GU || Shared DN */
                if (eff_active_sh != 0u) {
                    kont_vpt_encode_shared_zerospill_active_dn(ctx, enc, sb, &fp, sizeof(fp));
                } else if (use_sh_zsp) {
                    kont_vpt_encode_shared_zerospill_dn(ctx, enc, sb, &fp, sizeof(fp), cur_B, hidden_dim);
                } else if (use_sh_mt) {
                    [enc setComputePipelineState:ctx->pso_sh_dn_multitile];
                    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (cur_B + 255u) / 256u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else if (use_sh_ws128) {
                    [enc setComputePipelineState:ctx->pso_sh_dn_ws128];
                    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_dn_amx : ctx->pso_sh_dn_sw8)];
                    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((hidden_dim + 31u) / 32u, (cur_B + 15u) / 16u, 1)
                                                          : MTLSizeMake((hidden_dim + 15u) / 16u, cur_B, 1))
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX + b;
                [enc setComputePipelineState:pso_dn[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0]; [enc setBuffer:bmid offset:0 atIndex:1];
                [enc setBuffer:sb->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:sb->buf_sorted_bk offset:pair_off atIndex:3]; [enc setBuffer:sb->buf_out_bk offset:0 atIndex:4];
                [enc setBuffer:sb->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:5];
                if (use_blk_sp_dn != 0u && (b == 4u || (use_req80 != 0u && b == 3u))) {
                    kont_vpt_dn_blk_sparse_params_t ds = { dn_mass_bps, dn_min_blk, 0u, KONT_BLK_SPARSE_MAX_BLOCKS };
                    [enc setBuffer:sb->buf_blk_energy offset:0 atIndex:6]; [enc setBytes:&ds length:sizeof(ds) atIndex:7];
                }
                [enc dispatchThreadgroupsWithIndirectBuffer:sb->buf_bucket6_indirect indirectBufferOffset:(NSUInteger)(slot * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments) threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            int can_fuse_next = ((li + 1u < layer_count) && cur_B == l_toks[li + 1u] && hidden_dim >= 256u && hidden_dim <= 4096u && (hidden_dim & 31u) == 0u) ? 1 : 0;
            if (can_fuse_next) {
                if (eff_active_sh != 0u) {
                    kont_vpt_encode_fused_reduce_active_sh_conv(ctx, enc, sb, bwts_all, wts_off, cur_in, cur_out, orig_cur, &fp, sizeof(fp), cur_B);
                } else if (use_compact_act != 0u) {
                    kont_vpt_encode_fused_reduce_compact_conv(ctx, enc, sb, bwts_all, wts_off, cur_in, cur_out, orig_cur, &fp, sizeof(fp), cur_B);
                } else {
                    [enc setComputePipelineState:ctx->pso_fused_reduce_next_rmsnorm_fp16];
                    [enc setBuffer:sb->buf_out_bk offset:0 atIndex:0]; [enc setBuffer:bwts_all offset:wts_off atIndex:1];
                    [enc setBuffer:cur_in offset:0 atIndex:2]; [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:3];
                    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBuffer:cur_out offset:0 atIndex:5];
                    [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:6]; [enc setBuffer:sb->buf_ffn_xnorm offset:0 atIndex:7];
                    [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:8]; [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:9];
                    [enc setBytes:&fp length:sizeof(fp) atIndex:10];
                    [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
                stage1_fused_by_prev = 1;
            } else {
                if (eff_active_sh != 0u) {
                    kont_vpt_encode_fused_reduce_active_sh_last(ctx, enc, sb, bwts_all, wts_off, cur_in, cur_out, &fp, sizeof(fp), cur_B, hidden_dim);
                } else {
                    [enc setComputePipelineState:ctx->pso_fused_ffn_reduce];
                    [enc setBuffer:sb->buf_out_bk offset:0 atIndex:0]; [enc setBuffer:bwts_all offset:wts_off atIndex:1];
                    [enc setBuffer:cur_in offset:0 atIndex:2]; [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:3];
                    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBuffer:cur_out offset:0 atIndex:5];
                    [enc setBytes:&fp length:sizeof(fp) atIndex:6];
                    [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, cur_B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                }
                stage1_fused_by_prev = 0;
            }
            if (li + 1u < layer_count) [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            id<MTLBuffer> sw = cur_in; cur_in = cur_out; cur_out = sw;
        }
        [enc endEncoding];
        [cb commit]; /* Disjoint scratch bank -> CB[w+1] can be encoded & committed BEFORE awaiting CB[w]! */
        *out_mtl_cb_opaque = (__bridge_retained void *)cb;
        return 0;
    }
}

int kont_metal_vpt_dispatch_epistemic_superwave_async(
    kont_metal_vpt_moe_ctx_t *ctx, void *mtl_command_queue_opaque, uint32_t layer_start, uint32_t layer_count,
    const kont_metal_oopp_pyramid_desc_t *oopp_desc, const kont_metal_epistemic_bypass_desc_t *bypass_desc,
    uint32_t batch_tokens, uint32_t top_k, uint32_t k_min, uint32_t mass_threshold_bps,
    uint32_t hidden_dim, uint32_t sparse_ffn_dim, uint32_t shared_ffn_dim, uint32_t shared_dtype_code,
    uint32_t act_kind, uint32_t add_residual, uint64_t strata_mask, uint32_t hint_gu_dtype, uint32_t hint_dn_dtype,
    const kont_metal_full_ffn_layer_desc_t *layer_descs, void *buf_x_ping_opaque, void *buf_y_pong_opaque,
    void *buf_ids_all_layers_opaque, void *buf_wts_all_layers_opaque, void *buf_mid_opaque,
    uint64_t gpu_dispatch_epoch, void **out_mtl_cb_opaque) {
    return kont_metal_vpt_dispatch_megawave_slc_async(
        ctx, mtl_command_queue_opaque, layer_start, layer_count, oopp_desc, bypass_desc, NULL,
        batch_tokens, top_k, k_min, mass_threshold_bps, hidden_dim, sparse_ffn_dim,
        shared_ffn_dim, shared_dtype_code, act_kind, add_residual, strata_mask,
        hint_gu_dtype, hint_dn_dtype, layer_descs, buf_x_ping_opaque, buf_y_pong_opaque,
        buf_ids_all_layers_opaque, buf_wts_all_layers_opaque, buf_mid_opaque,
        gpu_dispatch_epoch, out_mtl_cb_opaque);
}

int kont_metal_vpt_dispatch_oopp_superwave_async(
    kont_metal_vpt_moe_ctx_t *ctx, void *mtl_command_queue_opaque, uint32_t layer_start, uint32_t layer_count,
    const kont_metal_oopp_pyramid_desc_t *oopp_desc, uint32_t batch_tokens, uint32_t top_k, uint32_t k_min,
    uint32_t mass_threshold_bps, uint32_t hidden_dim, uint32_t sparse_ffn_dim, uint32_t shared_ffn_dim,
    uint32_t shared_dtype_code, uint32_t act_kind, uint32_t add_residual, uint64_t strata_mask,
    uint32_t hint_gu_dtype, uint32_t hint_dn_dtype, const kont_metal_full_ffn_layer_desc_t *layer_descs,
    void *buf_x_ping_opaque, void *buf_y_pong_opaque, void *buf_ids_all_layers_opaque,
    void *buf_wts_all_layers_opaque, void *buf_mid_opaque, uint64_t gpu_dispatch_epoch,
    void **out_mtl_cb_opaque) {
    return kont_metal_vpt_dispatch_epistemic_superwave_async(
        ctx, mtl_command_queue_opaque, layer_start, layer_count, oopp_desc, NULL,
        batch_tokens, top_k, k_min, mass_threshold_bps, hidden_dim, sparse_ffn_dim,
        shared_ffn_dim, shared_dtype_code, act_kind, add_residual, strata_mask,
        hint_gu_dtype, hint_dn_dtype, layer_descs, buf_x_ping_opaque, buf_y_pong_opaque,
        buf_ids_all_layers_opaque, buf_wts_all_layers_opaque, buf_mid_opaque,
        gpu_dispatch_epoch, out_mtl_cb_opaque);
}

int kont_metal_vpt_await_cb(void *mtl_cb_opaque, double *out_gpu_ms) {
    if (!mtl_cb_opaque) return -1;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = (__bridge_transfer id<MTLCommandBuffer>)mtl_cb_opaque;
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

int kont_metal_vpt_online_exfold_slc_update(kont_metal_vpt_moe_ctx_t *ctx,
                                            void *mtl_command_queue_opaque,
                                            uint32_t layer_start,
                                            uint32_t layer_count,
                                            uint32_t hidden_dim,
                                            uint32_t pairs_per_layer,
                                            const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                            void *buf_ids_all_layers_opaque,
                                            const kont_metal_online_exfold_slc_cfg_t *cfg,
                                            double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !layer_descs || !buf_ids_all_layers_opaque || !cfg) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS || hidden_dim == 0u || (hidden_dim & 3u) != 0u) return -1;
    if (!kont_slc_hot_set_budget_ok(cfg->max_slc_pinned, cfg->expert_bytes,
                                    cfg->slc_budget_bytes, cfg->slc_total_bytes, 1u)) return -1;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers || st.n_experts == 0u || st.n_experts > KONT_ONLINE_EXFOLD_MAX_EXPERTS) return -2;
    if (cfg->min_cos_bps == 0u || cfg->min_cos_bps > KONT_ONLINE_EXFOLD_BPS_SCALE) return -1;

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bids = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        size_t need_ema = (size_t)layer_count * (size_t)st.n_experts * sizeof(uint32_t);
        size_t need_exf = (size_t)layer_count * (size_t)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
        if (!ctx->buf_slc_ema_q8 || ctx->slc_ema_cap < need_ema) {
            ctx->buf_slc_ema_q8   = [ctx->device newBufferWithLength:need_ema options:MTLResourceStorageModeShared];
            ctx->buf_slc_hot_ids  = [ctx->device newBufferWithLength:(size_t)layer_count * 64u * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            ctx->buf_slc_hot_cnt  = [ctx->device newBufferWithLength:(size_t)layer_count * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            ctx->buf_slc_hot_mask = [ctx->device newBufferWithLength:(size_t)layer_count * 16u * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            memset(ctx->buf_slc_ema_q8.contents, 0, need_ema);
            memset(ctx->buf_slc_hot_cnt.contents, 0, (size_t)layer_count * sizeof(uint32_t));
            memset(ctx->buf_slc_hot_mask.contents, 0, (size_t)layer_count * 16u * sizeof(uint32_t));
            ctx->slc_ema_cap = need_ema;
        }
        if (!ctx->buf_online_exfold_tbl || ctx->online_exfold_cap < need_exf) {
            ctx->buf_online_exfold_tbl = [ctx->device newBufferWithLength:need_exf options:MTLResourceStorageModeShared];
            memset(ctx->buf_online_exfold_tbl.contents, 0, need_exf);
            ctx->online_exfold_cap = need_exf;
        }
        if (!ctx->buf_ffn_layers) {
            ctx->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared];
        }
        memcpy(ctx->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        if (kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!enc) return -4;
        [enc useResources:res_list count:n_strata usage:MTLResourceUsageRead];

        kont_vpt_slc_ema_params_t ep = {
            layer_start, layer_count, st.n_experts, pairs_per_layer,
            cfg->max_slc_pinned, cfg->decay_bps, cfg->min_ema_promote_q8, 0u
        };
        [enc setComputePipelineState:ctx->pso_slc_hot_ema_update];
        [enc setBuffer:bids offset:0 atIndex:0];
        [enc setBuffer:ctx->buf_slc_ema_q8 offset:0 atIndex:1];
        [enc setBuffer:ctx->buf_slc_hot_ids offset:0 atIndex:2];
        [enc setBuffer:ctx->buf_slc_hot_cnt offset:0 atIndex:3];
        [enc setBuffer:ctx->buf_slc_hot_mask offset:0 atIndex:4];
        [enc setBytes:&ep length:sizeof(ep) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(layer_count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        if (cfg->refresh_centroid != 0u) {
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            kont_vpt_online_exfold_params_t op = {
                layer_count, st.n_experts, hidden_dim, cfg->max_slc_pinned, cfg->min_cos_bps, 0u, 0u, 0u
            };
            [enc setComputePipelineState:ctx->pso_online_exfold_centroid];
            [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:0];
            [enc setBuffer:ctx->buf_slc_hot_ids offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_slc_hot_cnt offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_slc_hot_mask offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_online_exfold_tbl offset:0 atIndex:4];
            [enc setBytes:&op length:sizeof(op) atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(st.n_experts, layer_count, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (cfg->refresh_centroid != 0u) ctx->online_exfold_ready = 1u;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

#endif /* KONT_METAL_VPT_MOE_HETERO_CB_H */

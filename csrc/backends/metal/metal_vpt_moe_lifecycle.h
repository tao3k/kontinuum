/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal 3 VPT MoE Pipeline Lifecycle & Host Wave-Coalescing Helper
 * (`csrc/backends/metal/metal_vpt_moe_lifecycle.h`).
 */

#ifndef KONT_METAL_VPT_MOE_LIFECYCLE_H
#define KONT_METAL_VPT_MOE_LIFECYCLE_H

int kont_metal_vpt_moe_create(void *mtl_device_opaque,
                              kont_emmu_gpu_vpt_t *vpt,
                              uint32_t bank_count,
                              kont_metal_vpt_moe_ctx_t **out_ctx) {
    if (!mtl_device_opaque || !vpt || !out_ctx) return -1;
    if (bank_count < KONT_GPU_VPT_MIN_BANKS || bank_count > KONT_GPU_VPT_MAX_BANKS) return -1;

    @autoreleasepool {
        id<MTLDevice> dev = (__bridge id<MTLDevice>)mtl_device_opaque;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        opts.languageVersion = MTLLanguageVersion3_0;
        NSError *err = nil;
        NSString *msl_src = [NSString stringWithFormat:@"%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@\n%@",
            kKontMetalVptMslDecoders, kKontMetalVptMslK32,
            kKontMetalVptMslFp16SplitN, kKontMetalVptMslFp16SplitM,
            kKontMetalVptMslGemvM4, kKontMetalVptMslRouter,
            kKontMetalVptMslFullFfn, kKontMetalVptMslWs128,
            kKontMetalVptMslSuper32Attn, kKontMetalVptMslGdnWs64,
            kKontMetalVptMslGdnFusedWs16, kKontMetalVptMslOoppPyramid,
            kKontMetalVptMslSuperwave, kKontMetalVptMslWs256Fwht,
            kKontMetalVptMslFusedReduceR64, kKontMetalVptMslEpistemicCoalesce,
            kKontMetalVptMslOnlineExfold, kKontMetalVptMslMegawavePyramid,
            kKontMetalVptMslRequantQ2, kKontMetalVptMslSharedMultitile,
            kKontMetalVptMslParallelCoalesce, kKontMetalVptMslZeroSpillPaired,
            kKontMetalVptMslConvCompactAct, kKontMetalVptMslGradedKBlockSparse,
            kKontMetalVptMslActiveSharedSpinePure, kKontMetalVptMslConvPyramidGateCompact];
        id<MTLLibrary> lib = [dev newLibraryWithSource:msl_src options:opts error:&err];
        if (!lib) return -2;

        id<MTLFunction> fn_gu          = [lib newFunctionWithName:@"kont_msl_vpt_q4_gate_up_coalesced"];
        id<MTLFunction> fn_dn          = [lib newFunctionWithName:@"kont_msl_vpt_q4_down_coalesced"];
        id<MTLFunction> fn_m8_gu       = [lib newFunctionWithName:@"kont_msl_vpt_amx_gate_up_m8"];
        id<MTLFunction> fn_m8_dn       = [lib newFunctionWithName:@"kont_msl_vpt_amx_down_m8"];
        id<MTLFunction> fn_amx_gu      = [lib newFunctionWithName:@"kont_msl_vpt_amx_gate_up_mixed"];
        id<MTLFunction> fn_amx_dn      = [lib newFunctionWithName:@"kont_msl_vpt_amx_down_mixed"];
        id<MTLFunction> fn_red         = [lib newFunctionWithName:@"kont_msl_vpt_canonical_reduce"];
        id<MTLFunction> fn_red_v4      = [lib newFunctionWithName:@"kont_msl_vpt_canonical_reduce_vec4"];
        id<MTLFunction> fn_coal        = [lib newFunctionWithName:@"kont_msl_vpt_gpu_coalesce_groups"];
        id<MTLFunction> fn_coal_bkt    = [lib newFunctionWithName:@"kont_msl_vpt_gpu_coalesce_bucketed"];
        id<MTLFunction> fn_coal_bkt6   = [lib newFunctionWithName:@"kont_msl_vpt_gpu_coalesce_bucket6"];
        id<MTLFunction> fn_coal_bkt6p  = [lib newFunctionWithName:@"kont_msl_vpt_gpu_coalesce_bucket6_par"];
        id<MTLFunction> fn_router      = [lib newFunctionWithName:@"kont_msl_vpt_router_topk_softmax"];
        id<MTLFunction> fn_rlog_sw8    = [lib newFunctionWithName:@"kont_msl_vpt_router_logits_sw8"];
        id<MTLFunction> fn_rlog_amx    = [lib newFunctionWithName:@"kont_msl_vpt_router_logits_amx_f32"];
        id<MTLFunction> fn_rlog_m64h   = [lib newFunctionWithName:@"kont_msl_vpt_router_logits_amx_m64_h"];
        id<MTLFunction> fn_rlog_wsh    = [lib newFunctionWithName:@"kont_msl_vpt_router_logits_ws_h"];
        id<MTLFunction> fn_rtopk_log   = [lib newFunctionWithName:@"kont_msl_vpt_router_topk_softmax_logits"];
        id<MTLFunction> fn_rtopk_dynk  = [lib newFunctionWithName:@"kont_msl_vpt_router_topk_dynk_logits"];
        id<MTLFunction> fn_fused_dkc   = [lib newFunctionWithName:@"kont_msl_vpt_router_dynk_coalesce_fused"];
        id<MTLFunction> fn_fused_b512  = [lib newFunctionWithName:@"kont_msl_vpt_router_dynk_exfold_coalesce_b512"];
        id<MTLFunction> fn_epist_coal  = [lib newFunctionWithName:@"kont_msl_vpt_router_epistemic_coalesce"];
        id<MTLFunction> fn_par_topk    = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_topk_hist"];
        id<MTLFunction> fn_par_ctopk   = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_conv_topk_hist"];
        id<MTLFunction> fn_par_gtopk   = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_graded_topk_hist"];
        id<MTLFunction> fn_par_ash     = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_active_sh_topk_hist"];
        id<MTLFunction> fn_par_cgate   = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_conv_gate_topk_hist"];
        id<MTLFunction> fn_par_spemit  = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_spine_pure_emit"];
        id<MTLFunction> fn_par_semit   = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_spine_emit"];
        id<MTLFunction> fn_par_sscat   = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_spine_scatter"];
        id<MTLFunction> fn_par_emit    = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_exfold_emit"];
        id<MTLFunction> fn_par_scat    = [lib newFunctionWithName:@"kont_msl_vpt_par_coalesce_scatter"];
        id<MTLFunction> fn_slc_ema     = [lib newFunctionWithName:@"kont_msl_vpt_slc_hot_ema_update"];
        id<MTLFunction> fn_onl_exfold  = [lib newFunctionWithName:@"kont_msl_vpt_online_exfold_router_centroid"];
        id<MTLFunction> fn_rmsnorm     = [lib newFunctionWithName:@"kont_msl_vpt_rmsnorm_and_shgate_f32"];
        id<MTLFunction> fn_rmsnorm_h   = [lib newFunctionWithName:@"kont_msl_vpt_rmsnorm_shgate_fp16"];
        id<MTLFunction> fn_super32     = [lib newFunctionWithName:@"kont_msl_vpt_super32_flash_attn_f32"];
        id<MTLFunction> fn_super32_amx = [lib newFunctionWithName:@"kont_msl_vpt_super32_flash_attn_amx_b32"];
        id<MTLFunction> fn_s32_ep      = [lib newFunctionWithName:@"kont_msl_vpt_super32_epistemic_attn_amx"];
        id<MTLFunction> fn_oopp_sel    = [lib newFunctionWithName:@"kont_msl_vpt_oopp_pyramid_select"];
        id<MTLFunction> fn_oopp_selsw  = [lib newFunctionWithName:@"kont_msl_vpt_oopp_pyramid_select_superwave"];
        id<MTLFunction> fn_oopp_radix  = [lib newFunctionWithName:@"kont_msl_vpt_oopp_pyramid_radix_megawave"];
        id<MTLFunction> fn_oopp_cradix = [lib newFunctionWithName:@"kont_msl_vpt_oopp_pyramid_conv_radix"];
        id<MTLFunction> fn_req_q2      = [lib newFunctionWithName:@"kont_msl_vpt_requant_q4k_to_q2_emmu"];
        id<MTLFunction> fn_oopp_gat    = [lib newFunctionWithName:@"kont_msl_vpt_oopp_pyramid_gather"];
        id<MTLFunction> fn_gdn_wy      = [lib newFunctionWithName:@"kont_msl_vpt_gdn_chunked_wy_f32"];
        id<MTLFunction> fn_gdn_t1      = [lib newFunctionWithName:@"kont_msl_vpt_gdn_decode_t1_f32"];
        id<MTLFunction> fn_gdn_gram    = [lib newFunctionWithName:@"kont_msl_vpt_gdn_wy_gram_f32"];
        id<MTLFunction> fn_gdn_gram_a  = [lib newFunctionWithName:@"kont_msl_vpt_gdn_wy_gram_amx_f32"];
        id<MTLFunction> fn_gdn_hc      = [lib newFunctionWithName:@"kont_msl_vpt_gdn_wy_sweep_hc_f32"];
        id<MTLFunction> fn_fwht_1b     = [lib newFunctionWithName:@"kont_msl_vpt_fwht_1bit_attn_d256"];
        id<MTLFunction> fn_sp_lmh      = [lib newFunctionWithName:@"kont_msl_vpt_sparse_lm_head_q4"];
        id<MTLFunction> fn_sh_gu_sw8   = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_gu_sw8"];
        id<MTLFunction> fn_sh_dn_sw8   = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_dn_sw8"];
        id<MTLFunction> fn_sh_gu_amx   = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_gu_amx"];
        id<MTLFunction> fn_sh_dn_amx   = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_dn_amx"];
        id<MTLFunction> fn_sh_gu_ws128 = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_gu_ws128"];
        id<MTLFunction> fn_sh_dn_ws128 = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_dn_ws128"];
        id<MTLFunction> fn_sh_gu_mt    = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_gu_multitile"];
        id<MTLFunction> fn_sh_dn_mt    = [lib newFunctionWithName:@"kont_msl_vpt_shared_expert_dn_multitile"];
        id<MTLFunction> fn_sh_gu_zsp   = [lib newFunctionWithName:@"kont_msl_vpt_shared_zerospill_paired_gu"];
        id<MTLFunction> fn_sh_dn_zsp   = [lib newFunctionWithName:@"kont_msl_vpt_shared_zerospill_paired_dn"];
        id<MTLFunction> fn_sh_gu_act   = [lib newFunctionWithName:@"kont_msl_vpt_shared_zerospill_active_gu"];
        id<MTLFunction> fn_sh_dn_act   = [lib newFunctionWithName:@"kont_msl_vpt_shared_zerospill_active_dn"];
        id<MTLFunction> fn_ffn_red     = [lib newFunctionWithName:@"kont_msl_vpt_fused_ffn_reduce_residual"];
        id<MTLFunction> fn_ffn_red_ash = [lib newFunctionWithName:@"kont_msl_vpt_fused_ffn_reduce_active_sh"];
        id<MTLFunction> fn_ffn_red_rms = [lib newFunctionWithName:@"kont_msl_vpt_fused_reduce_next_rmsnorm_fp16"];
        id<MTLFunction> fn_ffn_red_cc  = [lib newFunctionWithName:@"kont_msl_vpt_fused_reduce_compact_conv_norm"];
        id<MTLFunction> fn_ffn_red_acc = [lib newFunctionWithName:@"kont_msl_vpt_fused_reduce_active_sh_conv"];
        id<MTLFunction> fn_ffn_red_gc  = [lib newFunctionWithName:@"kont_msl_vpt_fused_reduce_gate_conv"];
        id<MTLFunction> fn_ffn_red_gb  = [lib newFunctionWithName:@"kont_msl_vpt_fused_reduce_gate_boundary_conv"];
        if (!fn_gu || !fn_dn || !fn_m8_gu || !fn_m8_dn || !fn_amx_gu || !fn_amx_dn ||
            !fn_red || !fn_red_v4 || !fn_coal || !fn_coal_bkt || !fn_coal_bkt6 || !fn_coal_bkt6p || !fn_router ||
            !fn_rlog_sw8 || !fn_rlog_amx || !fn_rlog_m64h || !fn_rlog_wsh || !fn_rtopk_log || !fn_rtopk_dynk || !fn_fused_dkc || !fn_fused_b512 || !fn_rmsnorm || !fn_rmsnorm_h ||
            !fn_super32 || !fn_super32_amx || !fn_s32_ep || !fn_oopp_sel || !fn_oopp_selsw || !fn_oopp_radix || !fn_oopp_cradix || !fn_req_q2 || !fn_oopp_gat || !fn_gdn_wy || !fn_gdn_t1 || !fn_gdn_gram || !fn_gdn_gram_a || !fn_gdn_hc || !fn_fwht_1b || !fn_sp_lmh || !fn_sh_gu_sw8 || !fn_sh_dn_sw8 || !fn_sh_gu_amx || !fn_sh_dn_amx ||
            !fn_sh_gu_ws128 || !fn_sh_dn_ws128 || !fn_sh_gu_mt || !fn_sh_dn_mt || !fn_sh_gu_zsp || !fn_sh_dn_zsp || !fn_sh_gu_act || !fn_sh_dn_act || !fn_par_topk || !fn_par_ctopk || !fn_par_gtopk || !fn_par_ash || !fn_par_cgate || !fn_par_spemit || !fn_par_semit || !fn_par_sscat || !fn_par_emit || !fn_par_scat || !fn_ffn_red || !fn_ffn_red_ash || !fn_ffn_red_rms || !fn_ffn_red_cc || !fn_ffn_red_acc || !fn_ffn_red_gc || !fn_ffn_red_gb) return -3;

        id<MTLComputePipelineState> pso_gu          = [dev newComputePipelineStateWithFunction:fn_gu error:&err];
        id<MTLComputePipelineState> pso_dn          = [dev newComputePipelineStateWithFunction:fn_dn error:&err];
        id<MTLComputePipelineState> pso_m8_gu       = [dev newComputePipelineStateWithFunction:fn_m8_gu error:&err];
        id<MTLComputePipelineState> pso_m8_dn       = [dev newComputePipelineStateWithFunction:fn_m8_dn error:&err];
        id<MTLComputePipelineState> pso_amx_gu      = [dev newComputePipelineStateWithFunction:fn_amx_gu error:&err];
        id<MTLComputePipelineState> pso_amx_dn      = [dev newComputePipelineStateWithFunction:fn_amx_dn error:&err];
        id<MTLComputePipelineState> pso_red         = [dev newComputePipelineStateWithFunction:fn_red error:&err];
        id<MTLComputePipelineState> pso_red_v4      = [dev newComputePipelineStateWithFunction:fn_red_v4 error:&err];
        id<MTLComputePipelineState> pso_coal        = [dev newComputePipelineStateWithFunction:fn_coal error:&err];
        id<MTLComputePipelineState> pso_coal_bkt    = [dev newComputePipelineStateWithFunction:fn_coal_bkt error:&err];
        id<MTLComputePipelineState> pso_coal_bkt6   = [dev newComputePipelineStateWithFunction:fn_coal_bkt6 error:&err];
        id<MTLComputePipelineState> pso_coal_bkt6p  = [dev newComputePipelineStateWithFunction:fn_coal_bkt6p error:&err];
        id<MTLComputePipelineState> pso_router      = [dev newComputePipelineStateWithFunction:fn_router error:&err];
        id<MTLComputePipelineState> pso_rlog_sw8    = [dev newComputePipelineStateWithFunction:fn_rlog_sw8 error:&err];
        id<MTLComputePipelineState> pso_rlog_amx    = [dev newComputePipelineStateWithFunction:fn_rlog_amx error:&err];
        id<MTLComputePipelineState> pso_rlog_m64h   = [dev newComputePipelineStateWithFunction:fn_rlog_m64h error:&err];
        id<MTLComputePipelineState> pso_rlog_wsh    = [dev newComputePipelineStateWithFunction:fn_rlog_wsh error:&err];
        id<MTLComputePipelineState> pso_rtopk_log   = [dev newComputePipelineStateWithFunction:fn_rtopk_log error:&err];
        id<MTLComputePipelineState> pso_rtopk_dynk  = [dev newComputePipelineStateWithFunction:fn_rtopk_dynk error:&err];
        id<MTLComputePipelineState> pso_fused_dkc   = [dev newComputePipelineStateWithFunction:fn_fused_dkc error:&err];
        id<MTLComputePipelineState> pso_fused_b512  = [dev newComputePipelineStateWithFunction:fn_fused_b512 error:&err];
        id<MTLComputePipelineState> pso_epist_coal  = [dev newComputePipelineStateWithFunction:fn_epist_coal error:&err];
        id<MTLComputePipelineState> pso_par_topk    = [dev newComputePipelineStateWithFunction:fn_par_topk error:&err];
        id<MTLComputePipelineState> pso_par_ctopk   = [dev newComputePipelineStateWithFunction:fn_par_ctopk error:&err];
        id<MTLComputePipelineState> pso_par_gtopk   = [dev newComputePipelineStateWithFunction:fn_par_gtopk error:&err];
        id<MTLComputePipelineState> pso_par_ash     = [dev newComputePipelineStateWithFunction:fn_par_ash error:&err];
        id<MTLComputePipelineState> pso_par_cgate   = [dev newComputePipelineStateWithFunction:fn_par_cgate error:&err];
        id<MTLComputePipelineState> pso_par_spemit  = [dev newComputePipelineStateWithFunction:fn_par_spemit error:&err];
        id<MTLComputePipelineState> pso_par_semit   = [dev newComputePipelineStateWithFunction:fn_par_semit error:&err];
        id<MTLComputePipelineState> pso_par_sscat   = [dev newComputePipelineStateWithFunction:fn_par_sscat error:&err];
        id<MTLComputePipelineState> pso_par_emit    = [dev newComputePipelineStateWithFunction:fn_par_emit error:&err];
        id<MTLComputePipelineState> pso_par_scat    = [dev newComputePipelineStateWithFunction:fn_par_scat error:&err];
        id<MTLComputePipelineState> pso_slc_ema     = [dev newComputePipelineStateWithFunction:fn_slc_ema error:&err];
        id<MTLComputePipelineState> pso_onl_exfold  = [dev newComputePipelineStateWithFunction:fn_onl_exfold error:&err];
        id<MTLComputePipelineState> pso_rmsnorm     = [dev newComputePipelineStateWithFunction:fn_rmsnorm error:&err];
        id<MTLComputePipelineState> pso_rmsnorm_h   = [dev newComputePipelineStateWithFunction:fn_rmsnorm_h error:&err];
        id<MTLComputePipelineState> pso_super32     = [dev newComputePipelineStateWithFunction:fn_super32 error:&err];
        id<MTLComputePipelineState> pso_super32_amx = [dev newComputePipelineStateWithFunction:fn_super32_amx error:&err];
        id<MTLComputePipelineState> pso_s32_ep      = [dev newComputePipelineStateWithFunction:fn_s32_ep error:&err];
        id<MTLComputePipelineState> pso_oopp_sel    = [dev newComputePipelineStateWithFunction:fn_oopp_sel error:&err];
        id<MTLComputePipelineState> pso_oopp_selsw  = [dev newComputePipelineStateWithFunction:fn_oopp_selsw error:&err];
        id<MTLComputePipelineState> pso_oopp_radix  = [dev newComputePipelineStateWithFunction:fn_oopp_radix error:&err];
        id<MTLComputePipelineState> pso_oopp_cradix = [dev newComputePipelineStateWithFunction:fn_oopp_cradix error:&err];
        id<MTLComputePipelineState> pso_req_q2      = [dev newComputePipelineStateWithFunction:fn_req_q2 error:&err];
        id<MTLComputePipelineState> pso_oopp_gat    = [dev newComputePipelineStateWithFunction:fn_oopp_gat error:&err];
        id<MTLComputePipelineState> pso_gdn_wy      = [dev newComputePipelineStateWithFunction:fn_gdn_wy error:&err];
        id<MTLComputePipelineState> pso_gdn_t1      = [dev newComputePipelineStateWithFunction:fn_gdn_t1 error:&err];
        id<MTLComputePipelineState> pso_gdn_gram    = [dev newComputePipelineStateWithFunction:fn_gdn_gram error:&err];
        id<MTLComputePipelineState> pso_gdn_gram_a  = [dev newComputePipelineStateWithFunction:fn_gdn_gram_a error:&err];
        id<MTLComputePipelineState> pso_gdn_hc      = [dev newComputePipelineStateWithFunction:fn_gdn_hc error:&err];
        id<MTLComputePipelineState> pso_fwht_1b     = [dev newComputePipelineStateWithFunction:fn_fwht_1b error:&err];
        id<MTLComputePipelineState> pso_sp_lmh      = [dev newComputePipelineStateWithFunction:fn_sp_lmh error:&err];
        id<MTLComputePipelineState> pso_sh_gu_sw8   = [dev newComputePipelineStateWithFunction:fn_sh_gu_sw8 error:&err];
        id<MTLComputePipelineState> pso_sh_dn_sw8   = [dev newComputePipelineStateWithFunction:fn_sh_dn_sw8 error:&err];
        id<MTLComputePipelineState> pso_sh_gu_amx   = [dev newComputePipelineStateWithFunction:fn_sh_gu_amx error:&err];
        id<MTLComputePipelineState> pso_sh_dn_amx   = [dev newComputePipelineStateWithFunction:fn_sh_dn_amx error:&err];
        id<MTLComputePipelineState> pso_sh_gu_ws128 = [dev newComputePipelineStateWithFunction:fn_sh_gu_ws128 error:&err];
        id<MTLComputePipelineState> pso_sh_dn_ws128 = [dev newComputePipelineStateWithFunction:fn_sh_dn_ws128 error:&err];
        id<MTLComputePipelineState> pso_sh_gu_mt    = [dev newComputePipelineStateWithFunction:fn_sh_gu_mt error:&err];
        id<MTLComputePipelineState> pso_sh_dn_mt    = [dev newComputePipelineStateWithFunction:fn_sh_dn_mt error:&err];
        id<MTLComputePipelineState> pso_sh_gu_zsp   = [dev newComputePipelineStateWithFunction:fn_sh_gu_zsp error:&err];
        id<MTLComputePipelineState> pso_sh_dn_zsp   = [dev newComputePipelineStateWithFunction:fn_sh_dn_zsp error:&err];
        id<MTLComputePipelineState> pso_sh_gu_act   = [dev newComputePipelineStateWithFunction:fn_sh_gu_act error:&err];
        id<MTLComputePipelineState> pso_sh_dn_act   = [dev newComputePipelineStateWithFunction:fn_sh_dn_act error:&err];
        id<MTLComputePipelineState> pso_ffn_red     = [dev newComputePipelineStateWithFunction:fn_ffn_red error:&err];
        id<MTLComputePipelineState> pso_ffn_red_ash = [dev newComputePipelineStateWithFunction:fn_ffn_red_ash error:&err];
        id<MTLComputePipelineState> pso_ffn_red_rms = [dev newComputePipelineStateWithFunction:fn_ffn_red_rms error:&err];
        id<MTLComputePipelineState> pso_ffn_red_cc  = [dev newComputePipelineStateWithFunction:fn_ffn_red_cc error:&err];
        id<MTLComputePipelineState> pso_ffn_red_acc = [dev newComputePipelineStateWithFunction:fn_ffn_red_acc error:&err];
        id<MTLComputePipelineState> pso_ffn_red_gc  = [dev newComputePipelineStateWithFunction:fn_ffn_red_gc error:&err];
        id<MTLComputePipelineState> pso_ffn_red_gb  = [dev newComputePipelineStateWithFunction:fn_ffn_red_gb error:&err];
        if (!pso_gu || !pso_dn || !pso_m8_gu || !pso_m8_dn || !pso_amx_gu || !pso_amx_dn ||
            !pso_red || !pso_red_v4 || !pso_coal || !pso_coal_bkt || !pso_coal_bkt6 || !pso_coal_bkt6p || !pso_router ||
            !pso_rlog_sw8 || !pso_rlog_amx || !pso_rlog_m64h || !pso_rlog_wsh || !pso_rtopk_log || !pso_rtopk_dynk || !pso_fused_dkc || !pso_fused_b512 || !pso_epist_coal || !pso_slc_ema || !pso_onl_exfold || !pso_rmsnorm || !pso_rmsnorm_h ||
            !pso_super32 || !pso_super32_amx || !pso_s32_ep || !pso_oopp_sel || !pso_oopp_selsw || !pso_oopp_cradix || !pso_oopp_gat || !pso_gdn_wy || !pso_gdn_t1 || !pso_gdn_gram || !pso_gdn_gram_a || !pso_gdn_hc || !pso_fwht_1b || !pso_sp_lmh || !pso_sh_gu_sw8 || !pso_sh_dn_sw8 || !pso_sh_gu_amx || !pso_sh_dn_amx ||
            !pso_sh_gu_ws128 || !pso_sh_dn_ws128 || !pso_sh_gu_zsp || !pso_sh_dn_zsp || !pso_sh_gu_act || !pso_sh_dn_act || !pso_par_topk || !pso_par_ctopk || !pso_par_gtopk || !pso_par_ash || !pso_par_cgate || !pso_par_spemit || !pso_par_semit || !pso_par_sscat || !pso_par_emit || !pso_par_scat || !pso_ffn_red || !pso_ffn_red_ash || !pso_ffn_red_rms || !pso_ffn_red_cc || !pso_ffn_red_acc || !pso_ffn_red_gc || !pso_ffn_red_gb) return -4;

        kont_metal_vpt_moe_ctx_t *ctx = (kont_metal_vpt_moe_ctx_t *)calloc(1u, sizeof(*ctx));
        if (!ctx) return -5;
        ctx->device = dev;
        ctx->vpt = vpt;
        ctx->bank_count = bank_count;
        ctx->pso_gpu_coalesce = pso_coal;
        ctx->pso_gpu_coalesce_bucketed = pso_coal_bkt;
        ctx->pso_gpu_coalesce_bucket6 = pso_coal_bkt6;
        ctx->pso_gpu_coalesce_bucket6_par = pso_coal_bkt6p;
        ctx->pso_router_topk_softmax = pso_router;
        ctx->pso_router_logits_sw8 = pso_rlog_sw8;
        ctx->pso_router_logits_amx = pso_rlog_amx;
        ctx->pso_router_logits_amx_m64_h = pso_rlog_m64h;
        ctx->pso_router_logits_ws_h = pso_rlog_wsh;
        ctx->pso_router_topk_logits = pso_rtopk_log;
        ctx->pso_router_topk_dynk_logits = pso_rtopk_dynk;
        ctx->pso_router_dynk_coalesce_fused = pso_fused_dkc;
        ctx->pso_router_dynk_exfold_b512 = pso_fused_b512;
        ctx->pso_router_epistemic_coalesce = pso_epist_coal;
        ctx->pso_par_coalesce_topk_hist = pso_par_topk;
        ctx->pso_par_coalesce_conv_topk_hist = pso_par_ctopk;
        ctx->pso_par_coalesce_graded_topk_hist = pso_par_gtopk;
        ctx->pso_par_coalesce_active_sh_topk_hist = pso_par_ash;
        ctx->pso_par_coalesce_conv_gate_topk_hist = pso_par_cgate;
        ctx->pso_par_coalesce_spine_pure_emit = pso_par_spemit;
        ctx->pso_par_coalesce_spine_emit = pso_par_semit;
        ctx->pso_par_coalesce_spine_scatter = pso_par_sscat;
        ctx->pso_par_coalesce_exfold_emit = pso_par_emit;
        ctx->pso_par_coalesce_scatter = pso_par_scat;
        ctx->pso_slc_hot_ema_update = pso_slc_ema;
        ctx->pso_online_exfold_centroid = pso_onl_exfold;
        ctx->pso_requant_q4k_to_q2_emmu = pso_req_q2;
        ctx->pso_rmsnorm_shgate = pso_rmsnorm;
        ctx->pso_rmsnorm_shgate_fp16 = pso_rmsnorm_h;
        ctx->pso_super32_flash_attn = pso_super32;
        ctx->pso_super32_flash_attn_amx = pso_super32_amx;
        ctx->pso_super32_epistemic_attn_amx = pso_s32_ep;
        ctx->pso_oopp_pyramid_select = pso_oopp_sel;
        ctx->pso_oopp_pyramid_select_superwave = pso_oopp_selsw;
        ctx->pso_oopp_pyramid_radix_megawave = pso_oopp_radix;
        ctx->pso_oopp_pyramid_conv_radix = pso_oopp_cradix;
        ctx->pso_oopp_pyramid_gather = pso_oopp_gat;
        ctx->pso_gdn_chunked_wy = pso_gdn_wy;
        ctx->pso_gdn_decode_t1 = pso_gdn_t1;
        ctx->pso_gdn_wy_gram = pso_gdn_gram;
        ctx->pso_gdn_wy_gram_amx = pso_gdn_gram_a;
        ctx->pso_gdn_wy_sweep_hc = pso_gdn_hc;
        ctx->pso_fwht_1bit_attn_d256 = pso_fwht_1b;
        ctx->pso_sparse_lm_head_q4 = pso_sp_lmh;
        ctx->pso_sh_gu_sw8 = pso_sh_gu_sw8;
        ctx->pso_sh_dn_sw8 = pso_sh_dn_sw8;
        ctx->pso_sh_gu_amx = pso_sh_gu_amx;
        ctx->pso_sh_dn_amx = pso_sh_dn_amx;
        ctx->pso_sh_gu_ws128 = pso_sh_gu_ws128;
        ctx->pso_sh_dn_ws128 = pso_sh_dn_ws128;
        ctx->pso_sh_gu_multitile = pso_sh_gu_mt;
        ctx->pso_sh_dn_multitile = pso_sh_dn_mt;
        ctx->pso_sh_gu_zerospill_paired = pso_sh_gu_zsp;
        ctx->pso_sh_dn_zerospill_paired = pso_sh_dn_zsp;
        ctx->pso_sh_gu_zerospill_active = pso_sh_gu_act;
        ctx->pso_sh_dn_zerospill_active = pso_sh_dn_act;
        ctx->pso_fused_ffn_reduce = pso_ffn_red;
        ctx->pso_fused_ffn_reduce_active_sh = pso_ffn_red_ash;
        ctx->pso_fused_reduce_next_rmsnorm_fp16 = pso_ffn_red_rms;
        ctx->pso_fused_reduce_compact_conv_norm = pso_ffn_red_cc;
        ctx->pso_fused_reduce_active_sh_conv = pso_ffn_red_acc;
        ctx->pso_fused_reduce_gate_conv = pso_ffn_red_gc;
        ctx->pso_fused_reduce_gate_boundary_conv = pso_ffn_red_gb;
        ctx->pso_gate_up_coalesced = pso_gu;
        ctx->pso_down_coalesced = pso_dn;
        ctx->pso_amx_gate_up_m8 = pso_m8_gu;
        ctx->pso_amx_down_m8 = pso_m8_dn;
        ctx->pso_amx_gate_up_mixed = pso_amx_gu;
        ctx->pso_amx_down_mixed = pso_amx_dn;
        ctx->pso_canonical_reduce = pso_red;
        ctx->pso_canonical_reduce_vec4 = pso_red_v4;

        static const uint32_t kSpecDtypes[KONT_VPT_SPEC_SLOTS] = { 255u, 0u, 1u, 2u, 3u };
        for (uint32_t s = 0u; s < KONT_VPT_SPEC_SLOTS; ++s) {
            MTLFunctionConstantValues *cv = [MTLFunctionConstantValues new];
            uint32_t dt = kSpecDtypes[s];
            [cv setConstantValue:&dt type:MTLDataTypeUInt atIndex:0];
            [cv setConstantValue:&dt type:MTLDataTypeUInt atIndex:1];
            id<MTLFunction> fg8  = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_gu_m8"  constantValues:cv error:&err];
            id<MTLFunction> fg16 = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_gu_m16" constantValues:cv error:&err];
            id<MTLFunction> fg32 = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_gu_m32" constantValues:cv error:&err];
            id<MTLFunction> fg64 = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_gu_m64" constantValues:cv error:&err];
            id<MTLFunction> fd8  = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_dn_m8"  constantValues:cv error:&err];
            id<MTLFunction> fd16 = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_dn_m16" constantValues:cv error:&err];
            id<MTLFunction> fd32 = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_dn_m32" constantValues:cv error:&err];
            id<MTLFunction> fd64 = [lib newFunctionWithName:@"kont_msl_vpt_amx_fp16_k64_dn_m64" constantValues:cv error:&err];
            id<MTLFunction> fgv4 = [lib newFunctionWithName:@"kont_msl_vpt_gemv_fp16_gu_m4"     constantValues:cv error:&err];
            id<MTLFunction> fdv4 = [lib newFunctionWithName:@"kont_msl_vpt_gemv_fp16_dn_m4"     constantValues:cv error:&err];
            id<MTLFunction> fgw16 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws16_2bar_gu_h"  constantValues:cv error:&err];
            id<MTLFunction> fdw16 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws16_2bar_dn"    constantValues:cv error:&err];
            id<MTLFunction> fgw32 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws32_2bar_gu_h"  constantValues:cv error:&err];
            id<MTLFunction> fdw32 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws32_2bar_dn"    constantValues:cv error:&err];
            id<MTLFunction> fgw64 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws64_2bar_gu_h"  constantValues:cv error:&err];
            id<MTLFunction> fdw64 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws64_2bar_dn"    constantValues:cv error:&err];
            id<MTLFunction> fgws  = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws128_2bar_gu"   constantValues:cv error:&err];
            id<MTLFunction> fgwsh = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws128_2bar_gu_h" constantValues:cv error:&err];
            id<MTLFunction> fdws  = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws128_2bar_dn"   constantValues:cv error:&err];
            id<MTLFunction> fgwshs = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws_shuf_gu_h" constantValues:cv error:&err];
            id<MTLFunction> fdwss  = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws_shuf_dn"   constantValues:cv error:&err];
            id<MTLFunction> fgw256 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws256_2bar_gu_h" constantValues:cv error:&err];
            id<MTLFunction> fdw256 = [lib newFunctionWithName:@"kont_msl_vpt_amx_ws256_2bar_dn"   constantValues:cv error:&err];
            id<MTLFunction> fgzsp  = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_gu_h" constantValues:cv error:&err];
            id<MTLFunction> fdzsp  = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_dn"   constantValues:cv error:&err];
            id<MTLFunction> fgzspe = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_gu_energy_h" constantValues:cv error:&err];
            id<MTLFunction> fdzsps = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_dn_sparse"   constantValues:cv error:&err];
            id<MTLFunction> fgm32e = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_m32_gu_energy_h" constantValues:cv error:&err];
            id<MTLFunction> fdm32s = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_m32_dn_sparse"   constantValues:cv error:&err];
            id<MTLFunction> fgcme  = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_compact_gu_energy_h" constantValues:cv error:&err];
            id<MTLFunction> fdcms  = [lib newFunctionWithName:@"kont_msl_vpt_zerospill_paired_compact_dn_sparse"   constantValues:cv error:&err];
            id<MTLFunction> fgcsm  = [lib newFunctionWithName:@"kont_msl_vpt_gemv_compact_gu_small" constantValues:cv error:&err];
            id<MTLFunction> fgcmd  = [lib newFunctionWithName:@"kont_msl_vpt_amx_compact_gu_medium" constantValues:cv error:&err];
            if (!fg8 || !fg16 || !fg32 || !fg64 || !fd8 || !fd16 || !fd32 || !fd64 || !fgv4 || !fdv4 || !fgw16 || !fdw16 || !fgw32 || !fdw32 || !fgw64 || !fdw64 || !fgws || !fgwsh || !fdws || !fgwshs || !fdwss || !fgw256 || !fdw256 || !fgzsp || !fdzsp || !fgzspe || !fdzsps || !fgm32e || !fdm32s || !fgcme || !fdcms || !fgcsm || !fgcmd) {
                kont_metal_vpt_moe_destroy(ctx); return -3;
            }
            ctx->pso_amx_fp16_k64_gu_m8[s]  = [dev newComputePipelineStateWithFunction:fg8  error:&err];
            ctx->pso_amx_fp16_k64_gu_m16[s] = [dev newComputePipelineStateWithFunction:fg16 error:&err];
            ctx->pso_amx_fp16_k64_gu_m32[s] = [dev newComputePipelineStateWithFunction:fg32 error:&err];
            ctx->pso_amx_fp16_k64_gu_m64[s] = [dev newComputePipelineStateWithFunction:fg64 error:&err];
            ctx->pso_amx_fp16_k64_dn_m8[s]  = [dev newComputePipelineStateWithFunction:fd8  error:&err];
            ctx->pso_amx_fp16_k64_dn_m16[s] = [dev newComputePipelineStateWithFunction:fd16 error:&err];
            ctx->pso_amx_fp16_k64_dn_m32[s] = [dev newComputePipelineStateWithFunction:fd32 error:&err];
            ctx->pso_amx_fp16_k64_dn_m64[s] = [dev newComputePipelineStateWithFunction:fd64 error:&err];
            ctx->pso_gemv_fp16_gu_m4[s]     = [dev newComputePipelineStateWithFunction:fgv4 error:&err];
            ctx->pso_gemv_fp16_dn_m4[s]     = [dev newComputePipelineStateWithFunction:fdv4 error:&err];
            ctx->pso_ws16_2bar_gu_h[s]      = [dev newComputePipelineStateWithFunction:fgw16 error:&err];
            ctx->pso_ws16_2bar_dn[s]        = [dev newComputePipelineStateWithFunction:fdw16 error:&err];
            ctx->pso_ws32_2bar_gu_h[s]      = [dev newComputePipelineStateWithFunction:fgw32 error:&err];
            ctx->pso_ws32_2bar_dn[s]        = [dev newComputePipelineStateWithFunction:fdw32 error:&err];
            ctx->pso_ws64_2bar_gu_h[s]      = [dev newComputePipelineStateWithFunction:fgw64 error:&err];
            ctx->pso_ws64_2bar_dn[s]        = [dev newComputePipelineStateWithFunction:fdw64 error:&err];
            ctx->pso_ws128_2bar_gu[s]       = [dev newComputePipelineStateWithFunction:fgws  error:&err];
            ctx->pso_ws128_2bar_gu_h[s]     = [dev newComputePipelineStateWithFunction:fgwsh error:&err];
            ctx->pso_ws128_2bar_dn[s]       = [dev newComputePipelineStateWithFunction:fdws  error:&err];
            ctx->pso_ws_shuf_gu_h[s]        = [dev newComputePipelineStateWithFunction:fgwshs error:&err];
            ctx->pso_ws_shuf_dn[s]          = [dev newComputePipelineStateWithFunction:fdwss  error:&err];
            ctx->pso_ws256_2bar_gu_h[s]     = [dev newComputePipelineStateWithFunction:fgw256 error:&err];
            ctx->pso_ws256_2bar_dn[s]       = [dev newComputePipelineStateWithFunction:fdw256 error:&err];
            ctx->pso_zerospill_paired_gu_h[s] = [dev newComputePipelineStateWithFunction:fgzsp error:&err];
            ctx->pso_zerospill_paired_dn[s]   = [dev newComputePipelineStateWithFunction:fdzsp error:&err];
            ctx->pso_zerospill_paired_gu_energy_h[s] = [dev newComputePipelineStateWithFunction:fgzspe error:&err];
            ctx->pso_zerospill_paired_dn_sparse[s]   = [dev newComputePipelineStateWithFunction:fdzsps error:&err];
            ctx->pso_zerospill_paired_m32_gu_energy_h[s] = [dev newComputePipelineStateWithFunction:fgm32e error:&err];
            ctx->pso_zerospill_paired_m32_dn_sparse[s]   = [dev newComputePipelineStateWithFunction:fdm32s error:&err];
            ctx->pso_zerospill_paired_compact_gu_energy_h[s] = [dev newComputePipelineStateWithFunction:fgcme error:&err];
            ctx->pso_zerospill_paired_compact_dn_sparse[s]   = [dev newComputePipelineStateWithFunction:fdcms error:&err];
            ctx->pso_gemv_compact_gu_small[s] = [dev newComputePipelineStateWithFunction:fgcsm error:&err];
            ctx->pso_amx_compact_gu_medium[s] = [dev newComputePipelineStateWithFunction:fgcmd error:&err];
            if (!ctx->pso_amx_fp16_k64_gu_m8[s] || !ctx->pso_amx_fp16_k64_gu_m16[s] ||
                !ctx->pso_amx_fp16_k64_gu_m32[s] || !ctx->pso_amx_fp16_k64_gu_m64[s] ||
                !ctx->pso_amx_fp16_k64_dn_m8[s] || !ctx->pso_amx_fp16_k64_dn_m16[s] ||
                !ctx->pso_amx_fp16_k64_dn_m32[s] || !ctx->pso_amx_fp16_k64_dn_m64[s] ||
                !ctx->pso_gemv_fp16_gu_m4[s] || !ctx->pso_gemv_fp16_dn_m4[s] ||
                !ctx->pso_ws16_2bar_gu_h[s] || !ctx->pso_ws16_2bar_dn[s] ||
                !ctx->pso_ws32_2bar_gu_h[s] || !ctx->pso_ws32_2bar_dn[s] ||
                !ctx->pso_ws64_2bar_gu_h[s] || !ctx->pso_ws64_2bar_dn[s] ||
                !ctx->pso_ws128_2bar_gu[s] || !ctx->pso_ws128_2bar_gu_h[s] || !ctx->pso_ws128_2bar_dn[s]) {
                kont_metal_vpt_moe_destroy(ctx); return -4;
            }
        }

        ctx->buf_groups     = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
        ctx->buf_sorted_tok = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
        ctx->buf_sorted_bk  = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
        ctx->buf_indirect        = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments)) options:MTLResourceStorageModeShared];
        ctx->buf_params          = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_vpt_moe_params_t)) options:MTLResourceStorageModeShared];
        ctx->buf_bucket_groups   = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET_COUNT * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
        ctx->buf_bucket_indirect = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET_COUNT * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments)) options:MTLResourceStorageModeShared];
        ctx->buf_bucket_params   = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET_COUNT * sizeof(kont_vpt_moe_params_t)) options:MTLResourceStorageModeShared];
        ctx->buf_bucket6_groups   = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET6_COUNT * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
        ctx->buf_bucket6_indirect = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET6_COUNT * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments)) options:MTLResourceStorageModeShared];
        ctx->buf_bucket6_params   = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET6_COUNT * sizeof(kont_vpt_moe_params_t)) options:MTLResourceStorageModeShared];
        if (!ctx->buf_groups || !ctx->buf_sorted_tok || !ctx->buf_sorted_bk ||
            !ctx->buf_indirect || !ctx->buf_params ||
            !ctx->buf_bucket_groups || !ctx->buf_bucket_indirect || !ctx->buf_bucket_params ||
            !ctx->buf_bucket6_groups || !ctx->buf_bucket6_indirect || !ctx->buf_bucket6_params) {
            kont_metal_vpt_moe_destroy(ctx);
            return -5;
        }

        for (uint32_t b = 0u; b < bank_count; ++b) {
            void *base = NULL;
            size_t aligned_bytes = 0u;
            if (kont_emmu_gpu_vpt_bank_backing(vpt, b, &base, &aligned_bytes) != 0) {
                kont_metal_vpt_moe_destroy(ctx);
                return -6;
            }
            ctx->bank_bufs[b] = [dev newBufferWithBytesNoCopy:base
                                                       length:aligned_bytes
                                                      options:MTLResourceStorageModeShared
                                                  deallocator:nil];
            if (!ctx->bank_bufs[b]) {
                kont_metal_vpt_moe_destroy(ctx);
                return -7;
            }
        }
        *out_ctx = ctx;
        return 0;
    }
}

void kont_metal_vpt_moe_destroy(kont_metal_vpt_moe_ctx_t *ctx) {
    if (!ctx) return;
    @autoreleasepool {
        for (uint32_t b = 0u; b < KONT_GPU_VPT_MAX_BANKS; ++b) {
            ctx->bank_bufs[b] = nil;
        }
        ctx->buf_groups = nil;
        ctx->buf_sorted_tok = nil;
        ctx->buf_sorted_bk = nil;
        ctx->buf_out_bk = nil;
        ctx->buf_indirect = nil;
        ctx->buf_params = nil;
        ctx->buf_bucket_groups = nil;
        ctx->buf_bucket_indirect = nil;
        ctx->buf_bucket_params = nil;
        ctx->buf_bucket6_groups = nil;
        ctx->buf_bucket6_indirect = nil;
        ctx->buf_bucket6_params = nil;
        ctx->buf_ffn_xnorm = nil;
        ctx->buf_ffn_xnorm_h = nil;
        ctx->buf_ffn_sh_mid = nil;
        ctx->buf_ffn_sh_out = nil;
        ctx->buf_ffn_sh_gate = nil;
        ctx->buf_ffn_layers = nil;
        ctx->buf_ffn_logits = nil;
        ctx->buf_gdn_gram = nil;
        ctx->buf_oopp_epistemic = nil;
        ctx->buf_oopp_spine_bits = nil;
        ctx->buf_oopp_orig_a = nil;
        ctx->buf_oopp_orig_b = nil;
        ctx->buf_oopp_kept_idx = nil;
        ctx->buf_oopp_exfold = nil;
        ctx->pso_router_dynk_exfold_b512 = nil;
        ctx->pso_router_epistemic_coalesce = nil;
        ctx->pso_slc_hot_ema_update = nil;
        ctx->pso_online_exfold_centroid = nil;
        ctx->pso_requant_q4k_to_q2_emmu = nil;
        ctx->buf_slc_ema_q8 = nil;
        ctx->buf_slc_hot_ids = nil;
        ctx->buf_slc_hot_cnt = nil;
        ctx->buf_slc_hot_mask = nil;
        ctx->buf_slc_zero_mask = nil;
        ctx->buf_online_exfold_tbl = nil;
        ctx->pso_super32_epistemic_attn_amx = nil;
        ctx->pso_oopp_pyramid_select = nil;
        ctx->pso_oopp_pyramid_radix_megawave = nil;
        ctx->pso_oopp_pyramid_conv_radix = nil;
        ctx->pso_oopp_pyramid_gather = nil;
        ctx->pso_gpu_coalesce = nil;
        ctx->pso_gpu_coalesce_bucketed = nil;
        ctx->pso_gpu_coalesce_bucket6 = nil;
        ctx->pso_gpu_coalesce_bucket6_par = nil;
        ctx->pso_router_topk_softmax = nil;
        ctx->pso_router_logits_sw8 = nil;
        ctx->pso_router_logits_amx = nil;
        ctx->pso_router_topk_logits = nil;
        ctx->pso_router_topk_dynk_logits = nil;
        ctx->pso_router_dynk_coalesce_fused = nil;
        ctx->pso_rmsnorm_shgate = nil;
        ctx->pso_rmsnorm_shgate_fp16 = nil;
        ctx->pso_super32_flash_attn = nil;
        ctx->pso_super32_flash_attn_amx = nil;
        ctx->pso_gdn_chunked_wy = nil;
        ctx->pso_gdn_decode_t1 = nil;
        ctx->pso_gdn_wy_gram = nil;
        ctx->pso_gdn_wy_sweep_hc = nil;
        ctx->pso_sh_gu_sw8 = nil;
        ctx->pso_sh_dn_sw8 = nil;
        ctx->pso_sh_gu_amx = nil;
        ctx->pso_sh_dn_amx = nil;
        ctx->pso_sh_gu_ws128 = nil;
        ctx->pso_sh_dn_ws128 = nil;
        ctx->pso_sh_gu_multitile = nil;
        ctx->pso_sh_dn_multitile = nil;
        ctx->pso_sh_gu_zerospill_paired = nil;
        ctx->pso_sh_dn_zerospill_paired = nil;
        ctx->pso_sh_gu_zerospill_active = nil;
        ctx->pso_sh_dn_zerospill_active = nil;
        ctx->pso_par_coalesce_topk_hist = nil;
        ctx->pso_par_coalesce_conv_topk_hist = nil;
        ctx->pso_par_coalesce_graded_topk_hist = nil;
        ctx->pso_par_coalesce_active_sh_topk_hist = nil;
        ctx->pso_par_coalesce_conv_gate_topk_hist = nil;
        ctx->pso_par_coalesce_spine_pure_emit = nil;
        ctx->pso_par_coalesce_spine_emit = nil;
        ctx->pso_par_coalesce_spine_scatter = nil;
        ctx->pso_par_coalesce_exfold_emit = nil;
        ctx->pso_par_coalesce_scatter = nil;
        ctx->pso_fused_reduce_compact_conv_norm = nil;
        ctx->pso_fused_reduce_active_sh_conv = nil;
        ctx->pso_fused_reduce_gate_conv = nil;
        ctx->pso_fused_reduce_gate_boundary_conv = nil;
        ctx->pso_fused_ffn_reduce = nil;
        ctx->pso_fused_ffn_reduce_active_sh = nil;
        ctx->pso_gate_up_coalesced = nil;
        ctx->pso_down_coalesced = nil;
        ctx->pso_amx_gate_up_m8 = nil;
        ctx->pso_amx_down_m8 = nil;
        ctx->pso_amx_gate_up_mixed = nil;
        ctx->pso_amx_down_mixed = nil;
        for (uint32_t s = 0u; s < KONT_VPT_SPEC_SLOTS; ++s) {
            ctx->pso_amx_fp16_k64_gu_m8[s] = nil;
            ctx->pso_amx_fp16_k64_gu_m16[s] = nil;
            ctx->pso_amx_fp16_k64_gu_m32[s] = nil;
            ctx->pso_amx_fp16_k64_gu_m64[s] = nil;
            ctx->pso_amx_fp16_k64_dn_m8[s] = nil;
            ctx->pso_amx_fp16_k64_dn_m16[s] = nil;
            ctx->pso_amx_fp16_k64_dn_m32[s] = nil;
            ctx->pso_amx_fp16_k64_dn_m64[s] = nil;
            ctx->pso_gemv_fp16_gu_m4[s] = nil;
            ctx->pso_gemv_fp16_dn_m4[s] = nil;
            ctx->pso_ws16_2bar_gu_h[s] = nil;
            ctx->pso_ws16_2bar_dn[s] = nil;
            ctx->pso_ws32_2bar_gu_h[s] = nil;
            ctx->pso_ws32_2bar_dn[s] = nil;
            ctx->pso_ws64_2bar_gu_h[s] = nil;
            ctx->pso_ws64_2bar_dn[s] = nil;
            ctx->pso_ws128_2bar_gu[s] = nil;
            ctx->pso_ws128_2bar_gu_h[s] = nil;
            ctx->pso_ws128_2bar_dn[s] = nil;
            ctx->pso_ws256_2bar_gu_h[s] = nil;
            ctx->pso_ws256_2bar_dn[s] = nil;
            ctx->pso_zerospill_paired_gu_h[s] = nil;
            ctx->pso_zerospill_paired_dn[s] = nil;
            ctx->pso_zerospill_paired_gu_energy_h[s] = nil;
            ctx->pso_zerospill_paired_dn_sparse[s] = nil;
            ctx->pso_zerospill_paired_m32_gu_energy_h[s] = nil;
            ctx->pso_zerospill_paired_m32_dn_sparse[s] = nil;
            ctx->pso_zerospill_paired_compact_gu_energy_h[s] = nil;
            ctx->pso_zerospill_paired_compact_dn_sparse[s] = nil;
            ctx->pso_gemv_compact_gu_small[s] = nil;
            ctx->pso_amx_compact_gu_medium[s] = nil;
        }
        ctx->pso_gdn_wy_gram_amx = nil;
        ctx->pso_fwht_1bit_attn_d256 = nil;
        ctx->pso_sparse_lm_head_q4 = nil;
        ctx->pso_canonical_reduce = nil;
        ctx->pso_canonical_reduce_vec4 = nil;
        for (uint32_t ab = 0u; ab < KONT_MEGAWAVE_RING_MAX_BANKS; ++ab) {
            kont_vpt_async_scratch_bank_t *sb = &ctx->async_banks[ab];
            sb->buf_out_bk = nil; sb->buf_ffn_xnorm = nil; sb->buf_ffn_xnorm_h = nil;
            sb->buf_ffn_sh_mid = nil; sb->buf_ffn_sh_out = nil; sb->buf_ffn_sh_gate = nil;
            sb->buf_ffn_logits = nil; sb->buf_ffn_layers = nil; sb->buf_sorted_tok = nil;
            sb->buf_sorted_bk = nil; sb->buf_bucket6_groups = nil; sb->buf_bucket6_indirect = nil;
            sb->buf_bucket6_params = nil; sb->buf_oopp_epistemic = nil; sb->buf_oopp_epistemic_b = nil;
            sb->buf_par_counts = nil; sb->buf_par_prot_cnts = nil; sb->buf_par_cursors = nil;
            sb->buf_par_fold_dst = nil; sb->buf_par_fold_scale = nil;
            sb->buf_conv_scores = nil; sb->buf_conv_streak = nil; sb->buf_blk_energy = nil; sb->buf_par_prot_cursors = nil;
            sb->buf_active_sh_cnt = nil; sb->buf_active_sh_indirect = nil; sb->buf_active_sh_toks = nil; sb->buf_tok_active_flag = nil;
            sb->buf_oopp_radix_bins = nil; sb->buf_oopp_spine_bits = nil;
            sb->buf_oopp_orig_a = nil; sb->buf_oopp_orig_b = nil; sb->buf_oopp_kept_idx = nil;
            sb->buf_oopp_exfold = nil;
        }
        ctx->device = nil;
    }
    free(ctx);
}

static uint32_t vpt_build_coalesced_groups(const uint32_t *eids,
                                           uint32_t batch_tokens,
                                           uint32_t top_k,
                                           uint32_t n_experts,
                                           uint32_t max_group_toks,
                                           kont_vpt_group_desc_t *out_groups,
                                           uint32_t *out_sorted_tok,
                                           uint32_t *out_sorted_bk) {
    uint32_t pairs = batch_tokens * top_k;
    if (n_experts == 0u || n_experts > KONT_VPT_MAX_WAVE_GROUPS || pairs > KONT_VPT_MAX_WAVE_PAIRS ||
        max_group_toks == 0u) {
        return 0u;
    }
    uint32_t counts[KONT_VPT_MAX_WAVE_GROUPS];
    uint32_t offsets[KONT_VPT_MAX_WAVE_GROUPS];
    memset(counts, 0, n_experts * sizeof(uint32_t));
    for (uint32_t s = 0u; s < pairs; ++s) {
        uint32_t e = eids[s];
        if (e >= n_experts) return 0u;
        counts[e] += 1u;
    }
    uint32_t acc = 0u;
    for (uint32_t e = 0u; e < n_experts; ++e) {
        offsets[e] = acc;
        acc += counts[e];
    }
    uint32_t cursors[KONT_VPT_MAX_WAVE_GROUPS];
    memcpy(cursors, offsets, n_experts * sizeof(uint32_t));
    for (uint32_t s = 0u; s < pairs; ++s) {
        uint32_t e = eids[s];
        uint32_t dst = cursors[e]++;
        out_sorted_tok[dst] = s / top_k;
        out_sorted_bk[dst]  = s;
    }
    uint32_t n_groups = 0u;
    for (uint32_t e = 0u; e < n_experts; ++e) {
        uint32_t rem = counts[e];
        uint32_t off = offsets[e];
        while (rem > 0u && n_groups < KONT_VPT_MAX_WAVE_GROUPS) {
            uint32_t take = (rem > max_group_toks) ? max_group_toks : rem;
            out_groups[n_groups].expert_id = e;
            out_groups[n_groups].offset = off;
            out_groups[n_groups].count = take;
            out_groups[n_groups]._pad = 0u;
            n_groups += 1u;
            off += take;
            rem -= take;
        }
    }
    return n_groups;
}


#endif /* KONT_METAL_VPT_MOE_LIFECYCLE_H */

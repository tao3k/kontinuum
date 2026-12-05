/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Compute Encoders for Looped Recurrent Latent Depth
 * (`Looped-Qwen3.8-27B`) and Blockwise Signed FWHT Hadamard Rotation.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_looped_internal.h"

#include <string.h>

static void encode_matvec_0ulp(kont_metal_looped_ext_t *ext, id<MTLComputeCommandEncoder> enc,
                               id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                               uint32_t B, uint32_t N, uint32_t K, uint32_t add_mode) {
    host_loop_matvec_params_t mp = { B, N, K, add_mode };
    if (K >= 256u && ext->pso_matvec_kpar) {
        [enc setComputePipelineState:ext->pso_matvec_kpar];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&mp length:sizeof(mp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return;
    }
    [enc setComputePipelineState:ext->pso_matvec];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&mp length:sizeof(mp) atIndex:3];
    uint32_t tg_x = (N < 64u) ? N : 64u;
    if (tg_x == 0u) tg_x = 1u;
    [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tg_x, 1, 1)];
}

static void encode_matvec_bf16_0ulp(kont_metal_looped_ext_t *ext, id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufA, id<MTLBuffer> bufW_bf16, id<MTLBuffer> bufC,
                                    const float *gate_scale, uint32_t B, uint32_t N, uint32_t K,
                                    uint32_t add_mode) {
    float dummy_gate = 1.0f;
    const void *gs_ptr = gate_scale ? (const void *)gate_scale : (const void *)&dummy_gate;
    NSUInteger  gs_len = gate_scale ? ((NSUInteger)N * sizeof(float)) : sizeof(float);
    host_loop_matvec_bf16_params_t mp = { B, N, K, add_mode, gate_scale ? 1u : 0u, 0u, 0u, 0u };
    if (K >= 256u && ext->pso_matvec_kpar_bf16_gated) {
        [enc setComputePipelineState:ext->pso_matvec_kpar_bf16_gated];
        [enc setBuffer:bufA      offset:0 atIndex:0];
        [enc setBuffer:bufW_bf16 offset:0 atIndex:1];
        [enc setBuffer:bufC      offset:0 atIndex:2];
        [enc setBytes:&mp    length:sizeof(mp) atIndex:3];
        [enc setBytes:gs_ptr length:gs_len     atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return;
    }
    [enc setComputePipelineState:ext->pso_matvec_bf16];
    [enc setBuffer:bufA      offset:0 atIndex:0];
    [enc setBuffer:bufW_bf16 offset:0 atIndex:1];
    [enc setBuffer:bufC      offset:0 atIndex:2];
    [enc setBytes:&mp    length:sizeof(mp) atIndex:3];
    [enc setBytes:gs_ptr length:gs_len     atIndex:4];
    uint32_t tg_x = (N < 64u) ? N : 64u;
    if (tg_x == 0u) tg_x = 1u;
    [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tg_x, 1, 1)];
}

void kont_metal_looped_encode_copy(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> src, id<MTLBuffer> dst, uint32_t count) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || count == 0u) return;
    [enc setComputePipelineState:ext->pso_copy];
    [enc setBuffer:src offset:0 atIndex:0];
    [enc setBuffer:dst offset:0 atIndex:1];
    [enc setBytes:&count length:sizeof(count) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_looped_encode_fwht_kind(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                        int which_signs, id<MTLBuffer> src, id<MTLBuffer> dst,
                                        uint32_t B, uint32_t width, uint32_t block, uint32_t inverse) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || block == 0u || block > 1024u) return;
    id<MTLBuffer> signs = (which_signs == 1) ? ext->buf_hadamard_signs_qdim
                        : ((which_signs == 2) ? ext->buf_hadamard_signs_ffn : ext->buf_hadamard_signs);
    if (!signs) return;
    host_loop_fwht_params_t fp = { B, width, block, inverse };
    [enc setComputePipelineState:kont_metal_active_pso_fwht(kont_metal_rt_get(), ext->pso_fwht)];
    [enc setBuffer:src   offset:0 atIndex:0];
    [enc setBuffer:signs offset:0 atIndex:1];
    [enc setBuffer:dst   offset:0 atIndex:2];
    [enc setBytes:&fp length:sizeof(fp) atIndex:3];
    uint32_t tg = (block < 32u) ? 32u : ((block > 256u) ? 256u : block);
    [enc dispatchThreadgroups:MTLSizeMake(width / block, B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
}

void kont_metal_looped_encode_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> src, id<MTLBuffer> dst,
                                   uint32_t B, uint32_t width, uint32_t block, uint32_t inverse) {
    kont_metal_looped_encode_fwht_kind(mc, enc, 0, src, dst, B, width, block, inverse);
}

void kont_metal_looped_encode_split_qg(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> q_full, id<MTLBuffer> q_out, id<MTLBuffer> gate_out,
                                       uint32_t B, uint32_t n_heads, uint32_t hd) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_split_qg) return;
    host_qwen35_split_qg_params_t sp = { B, n_heads, hd, 0u };
    [enc setComputePipelineState:kont_metal_active_pso_qwen35_split_qg(kont_metal_rt_get(), ext->pso_split_qg)];
    [enc setBuffer:q_full   offset:0 atIndex:0];
    [enc setBuffer:q_out    offset:0 atIndex:1];
    [enc setBuffer:gate_out offset:0 atIndex:2];
    [enc setBytes:&sp length:sizeof(sp) atIndex:3];
    uint32_t grid_x = ((hd & 3u) == 0u) ? (hd >> 2u) : hd;
    uint32_t tgx = (grid_x < 64u) ? grid_x : 64u;
    if (tgx == 0u) tgx = 1u;
    [enc dispatchThreads:MTLSizeMake(grid_x, (size_t)B * n_heads, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

void kont_metal_looped_encode_sigmoid_gate(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> x_inout, id<MTLBuffer> gate, uint32_t count) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_sigmoid_gate || count == 0u) return;
    [enc setComputePipelineState:kont_metal_active_pso_qwen35_sigmoid_gate(kont_metal_rt_get(), ext->pso_sigmoid_gate)];
    [enc setBuffer:x_inout offset:0 atIndex:0];
    [enc setBuffer:gate    offset:0 atIndex:1];
    [enc setBytes:&count length:sizeof(count) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_looped_encode_gdn_v_perm(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                         uint32_t B, uint32_t n_k, uint32_t n_v, uint32_t d_v) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_gdn_v_perm) return;
    host_qwen35_gdn_perm_params_t gp = { B, n_k, n_v, d_v };
    [enc setComputePipelineState:kont_metal_active_pso_qwen35_gdn_v_perm(kont_metal_rt_get(), ext->pso_gdn_v_perm)];
    [enc setBuffer:src_tiled   offset:0 atIndex:0];
    [enc setBuffer:dst_grouped offset:0 atIndex:1];
    [enc setBytes:&gp length:sizeof(gp) atIndex:2];
    uint32_t tgx = (d_v < 64u) ? d_v : 64u;
    [enc dispatchThreads:MTLSizeMake(d_v, (size_t)B * n_v, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

int kont_metal_looped_encode_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                              id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                              uint32_t B, uint32_t H, float eps, uint32_t block) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_rmsnorm_fwht || !ext->buf_hadamard_signs ||
        !bufX || !bufW || !bufY || !bufYRot || bufY == bufYRot ||
        B == 0u || block == 0u || block > 1024u || (block & (block - 1u)) != 0u || (H % block) != 0u) return 0;
    host_qwen35_rms_fwht_params_t rp = { B, H, eps, block };
    [enc setComputePipelineState:kont_metal_active_pso_rmsnorm_fwht(kont_metal_rt_get(), ext->pso_rmsnorm_fwht)];
    [enc setBuffer:bufX                    offset:0 atIndex:0];
    [enc setBuffer:bufW                    offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:ext->buf_hadamard_signs offset:0 atIndex:2];
    [enc setBuffer:bufY                    offset:0 atIndex:3];
    [enc setBuffer:bufYRot                 offset:0 atIndex:4];
    [enc setBytes:&rp length:sizeof(rp) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return 1;
}

int kont_metal_looped_encode_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                          id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                          id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                          uint32_t B, uint32_t H, float eps, uint32_t block) {
    return kont_metal_looped_encode_rmsnorm_fwht_off(mc, enc, bufX, bufW, 0ULL, bufY, bufYRot, B, H, eps, block);
}

int kont_metal_looped_encode_residual_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                       id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                       id<MTLBuffer> bufW, uint64_t w_off,
                                                       id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                                       uint32_t B, uint32_t H, float eps, uint32_t block) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_residual_rmsnorm_fwht || !ext->buf_hadamard_signs ||
        !bufX || !bufAdd || !bufW || !bufY || !bufYRot || bufY == bufYRot ||
        B == 0u || block == 0u || block > 1024u || (block & (block - 1u)) != 0u || (H % block) != 0u) return 0;
    host_qwen35_rms_fwht_params_t rp = { B, H, eps, block };
    [enc setComputePipelineState:kont_metal_active_pso_residual_rmsnorm_fwht(kont_metal_rt_get(), ext->pso_residual_rmsnorm_fwht)];
    [enc setBuffer:bufX                    offset:0 atIndex:0];
    [enc setBuffer:bufAdd                  offset:0 atIndex:1];
    [enc setBuffer:bufW                    offset:(NSUInteger)w_off atIndex:2];
    [enc setBuffer:ext->buf_hadamard_signs offset:0 atIndex:3];
    [enc setBuffer:bufY                    offset:0 atIndex:4];
    [enc setBuffer:bufYRot                 offset:0 atIndex:5];
    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return 1;
}

int kont_metal_looped_encode_residual_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                   id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                   id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                                   id<MTLBuffer> bufYRot, uint32_t B, uint32_t H,
                                                   float eps, uint32_t block) {
    return kont_metal_looped_encode_residual_rmsnorm_fwht_off(mc, enc, bufX, bufAdd, bufW, 0ULL, bufY, bufYRot, B, H, eps, block);
}

int kont_metal_looped_encode_gdn_v_perm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                             id<MTLBuffer> dst_rot, uint32_t B, uint32_t n_k,
                                             uint32_t n_v, uint32_t d_v, uint32_t block) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    uint32_t width = n_v * d_v;
    if (!ext || !ext->pso_gdn_v_perm_fwht || !ext->buf_hadamard_signs_qdim ||
        !src_tiled || !dst_rot || src_tiled == dst_rot ||
        (dst_grouped && (src_tiled == dst_grouped || dst_grouped == dst_rot)) ||
        B == 0u || width == 0u || block == 0u || block > 1024u ||
        (block & (block - 1u)) != 0u || (width % block) != 0u) return 0;
    host_qwen35_gdn_perm_fwht_params_t gp = { B, n_k, n_v, d_v, block, (dst_grouped != nil) ? 1u : 0u };
    [enc setComputePipelineState:kont_metal_active_pso_gdn_v_perm_fwht(kont_metal_rt_get(), ext->pso_gdn_v_perm_fwht)];
    [enc setBuffer:src_tiled                         offset:0 atIndex:0];
    [enc setBuffer:ext->buf_hadamard_signs_qdim      offset:0 atIndex:1];
    [enc setBuffer:(dst_grouped ? dst_grouped : dst_rot) offset:0 atIndex:2];
    [enc setBuffer:dst_rot                           offset:0 atIndex:3];
    [enc setBytes:&gp length:sizeof(gp) atIndex:4];
    uint32_t tg = (block < 32u) ? 32u : ((block > 256u) ? 256u : block);
    [enc dispatchThreadgroups:MTLSizeMake(width / block, B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
    return 1;
}

int kont_metal_looped_encode_sigmoid_gate_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> x_inout, id<MTLBuffer> gate,
                                               id<MTLBuffer> dst_rot, uint32_t B, uint32_t width,
                                               uint32_t block, uint32_t write_unrot) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || !ext->pso_sigmoid_gate_fwht || !ext->buf_hadamard_signs_qdim ||
        !x_inout || !gate || !dst_rot || x_inout == dst_rot ||
        B == 0u || width == 0u || block == 0u || block > 1024u ||
        (block & (block - 1u)) != 0u || (width % block) != 0u) return 0;
    host_qwen35_sig_gate_fwht_params_t sp = { B, width, block, write_unrot ? 1u : 0u };
    [enc setComputePipelineState:kont_metal_active_pso_sigmoid_gate_fwht(kont_metal_rt_get(), ext->pso_sigmoid_gate_fwht)];
    [enc setBuffer:x_inout                      offset:0 atIndex:0];
    [enc setBuffer:gate                         offset:0 atIndex:1];
    [enc setBuffer:ext->buf_hadamard_signs_qdim offset:0 atIndex:2];
    [enc setBuffer:dst_rot                      offset:0 atIndex:3];
    [enc setBytes:&sp length:sizeof(sp) atIndex:4];
    uint32_t tg = (block < 32u) ? 32u : ((block > 256u) ? 256u : block);
    [enc dispatchThreadgroups:MTLSizeMake(width / block, B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
    return 1;
}

id<MTLBuffer> kont_metal_looped_buf(kont_metal_ctx_t *mc, int which) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return nil;
    if (which == 0) return ext->buf_anchor;
    if (which == 1) return ext->buf_m_prev;
    if (which == 2) return ext->buf_s_ref;
    if (which == 3) return ext->buf_x_rot;
    if (which == 4) return ext->buf_q_full;
    if (which == 5) return ext->buf_q_gate;
    if (which == 6) return ext->buf_x_rot_qdim;
    if (which == 7) return ext->buf_x_rot_ffn;
    return nil;
}

void kont_metal_looped_encode_workspace_entry(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                              uint32_t p_idx, uint32_t B, uint32_t H) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return;
    uint32_t has_delta = (ext->ws_rank > 0u && ext->ws_entry_a && ext->ws_entry_b) ? 1u : 0u;
    host_loop_ws_params_t wp = { B, H, has_delta, 0u };
    [enc setComputePipelineState:ext->pso_ws_prep];
    [enc setBuffer:ext->buf_anchor    offset:0 atIndex:0];
    [enc setBuffer:ext->buf_m_prev    offset:0 atIndex:1];
    [enc setBuffer:ext->ws_norm_s     offset:0 atIndex:2];
    [enc setBuffer:ext->ws_norm_a     offset:0 atIndex:3];
    [enc setBuffer:ext->buf_cat_2h    offset:0 atIndex:4];
    [enc setBuffer:ext->buf_ws_scales offset:0 atIndex:5];
    [enc setBytes:&wp length:sizeof(wp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

    if (has_delta) {
        encode_matvec_0ulp(ext, enc, ext->buf_cat_2h, ext->ws_entry_a, ext->buf_tmp_r,   B, ext->ws_rank, 2u * H, 0u);
        encode_matvec_0ulp(ext, enc, ext->buf_tmp_r,  ext->ws_entry_b, ext->buf_delta_h, B, H, ext->ws_rank, 0u);
    }
    [enc setComputePipelineState:ext->pso_ws_combine];
    [enc setBuffer:ext->buf_anchor       offset:0 atIndex:0];
    [enc setBuffer:ext->buf_cat_2h       offset:0 atIndex:1];
    [enc setBuffer:ext->buf_ws_scales    offset:0 atIndex:2];
    [enc setBuffer:ext->buf_delta_h      offset:0 atIndex:3];
    [enc setBuffer:ext->ws_gs_eff[p_idx] offset:0 atIndex:4];
    [enc setBuffer:ext->ws_gm_eff[p_idx] offset:0 atIndex:5];
    [enc setBuffer:mc->buf_X             offset:0 atIndex:6];
    [enc setBytes:&wp length:sizeof(wp) atIndex:7];
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void kont_metal_looped_encode_cross_mixer(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                          uint32_t core_j, uint32_t p_idx, uint32_t B, uint32_t H) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext || core_j >= ext->n_core) return;
    kont_metal_cross_mixer_t *mx = &ext->mixers[core_j];
    uint32_t has_delta = (mx->mixer_rank > 0u && mx->mix_a && mx->mix_b) ? 1u : 0u;
    host_loop_ws_params_t wp = { B, H, has_delta, 0u };
    if (has_delta) {
        [enc setComputePipelineState:ext->pso_mixer_prep];
        [enc setBuffer:ext->buf_m_prev offset:0 atIndex:0];
        [enc setBuffer:mx->norm        offset:0 atIndex:1];
        [enc setBuffer:ext->buf_cat_2h offset:0 atIndex:2];
        [enc setBytes:&wp length:sizeof(wp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        encode_matvec_0ulp(ext, enc, ext->buf_cat_2h, mx->mix_a, ext->buf_tmp_r,   B, mx->mixer_rank, H, 0u);
        encode_matvec_0ulp(ext, enc, ext->buf_tmp_r,  mx->mix_b, ext->buf_delta_h, B, H, mx->mixer_rank, 0u);
    }
    [enc setComputePipelineState:ext->pso_mixer_combine];
    [enc setBuffer:mc->buf_X                offset:0 atIndex:0];
    [enc setBuffer:ext->buf_delta_h         offset:0 atIndex:1];
    [enc setBuffer:mx->one_plus_dk[p_idx]   offset:0 atIndex:2];
    [enc setBuffer:mx->g_eff[p_idx]         offset:0 atIndex:3];
    [enc setBytes:&wp length:sizeof(wp) atIndex:4];
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void kont_metal_looped_encode_cd_hidden(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                        uint32_t B, uint32_t H, float omega, uint32_t rms_match) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return;
    host_loop_cd_params_t cp = { B, H, omega, rms_match };
    [enc setComputePipelineState:ext->pso_cd_hidden];
    [enc setBuffer:ext->buf_m_prev offset:0 atIndex:0];
    [enc setBuffer:ext->buf_s_ref  offset:0 atIndex:1];
    [enc setBuffer:mc->buf_X       offset:0 atIndex:2];
    [enc setBytes:&cp length:sizeof(cp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

/* target_id: 0=ssm_qkv, 1=ssm_a, 2=ssm_b, 3=ssm_o, 4=q, 5=k, 6=v, 7=o, 8=mlp_up, 9=mlp_down */
static int looped_encode_lora_common(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                     int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                     id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B, uint32_t add_mode) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return 0;
    kont_metal_layer_lora_t *ll = NULL;
    if (is_coda) {
        if (idx < ext->coda_lora_layers && ext->coda_lora) ll = &ext->coda_lora[idx];
    } else {
        if (idx < ext->n_core && ext->core_lora) ll = &ext->core_lora[idx];
    }
    if (!ll) return 0;
    kont_metal_lora_pair_t *lp = NULL;
    switch (target_id) {
        case 0: lp = &ll->ssm_qkv;  break;
        case 1: lp = &ll->ssm_a;    break;
        case 2: lp = &ll->ssm_b;    break;
        case 3: lp = &ll->ssm_o;    break;
        case 4: lp = &ll->q;        break;
        case 5: lp = &ll->k;        break;
        case 6: lp = &ll->v;        break;
        case 7: lp = &ll->o;        break;
        case 8: lp = &ll->mlp_up;   break;
        case 9: lp = &ll->mlp_down; break;
        default: return 0;
    }
    uint32_t slot = (p_idx >= 0) ? (uint32_t)p_idx : 0u;
    if (!lp->present || lp->rank == 0u || lp->rank > 1024u ||
        !lp->lora_a_bf16 || !lp->lora_b_bf16 ||
        slot >= KONT_LOOP_MAX_PASSES || !lp->gate_scale[slot]) return 0;
    encode_matvec_bf16_0ulp(ext, enc, bufX, lp->lora_a_bf16, ext->buf_tmp_r,
                            lp->gate_scale[slot], B, lp->rank, lp->in_dim, 0u);
    encode_matvec_bf16_0ulp(ext, enc, ext->buf_tmp_r, lp->lora_b_bf16, bufY,
                            NULL, B, lp->out_dim, lp->rank, add_mode);
    return 1;
}

int kont_metal_looped_encode_lora_add(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                      int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                      id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B) {
    return looped_encode_lora_common(mc, enc, is_coda, idx, p_idx, target_id, bufX, bufY, B, 1u);
}

int kont_metal_looped_encode_lora_write(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                        int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                        id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B) {
    return looped_encode_lora_common(mc, enc, is_coda, idx, p_idx, target_id, bufX, bufY, B, 0u);
}

int kont_metal_looped_has_mlp_up_lora(kont_metal_ctx_t *mc, int is_coda, uint32_t idx) {
    kont_metal_looped_ext_t *ext = (kont_metal_looped_ext_t *)mc->looped_ext;
    if (!ext) return 0;
    if (is_coda) return (idx < ext->coda_lora_layers && ext->coda_lora && ext->coda_lora[idx].mlp_up.present) ? 1 : 0;
    return (idx < ext->n_core && ext->core_lora && ext->core_lora[idx].mlp_up.present) ? 1 : 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */

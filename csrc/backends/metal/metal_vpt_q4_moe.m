/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 3 Backend Actuator (`csrc/backends/metal/metal_vpt_q4_moe.m`):
 *   - REQ-EMMU-29: Single-Pass Wave-Coalesced Multi-Strata GPU VPT MoE Dispatch
 *   - REQ-EMMU-30: Direct On-Chip Mixed-Precision (`Q4_0` + `Q2_0_EMMU`) Decoding
 *   - REQ-EMMU-31: Apple Silicon Metal 3 `simdgroup_matrix<float, 8, 8>` AMX
 *                  Tile-Shared Cooperative Multi-Strata MoE Kernels
 *   - REQ-EMMU-34: Apple Silicon Mixed-Precision `simdgroup_matrix<half, 8, 8>`
 *                  A/B + FP32-Accumulator K64 Double-Step Bank-Skewed AMX
 *   - REQ-EMMU-35: Single-Read Super-Block Pair Decoding & Pareto M8/M16/M32
 *                  Occupancy-Bounded Multi-Strata VPT MoE Dispatch
 *
 * Strictly scoped to Apple Silicon Metal (`#include "platform/apple_silicon.h"`).
 * Core VPT headers (`kont_emmu_gpu_vpt.h`) remain 100% platform-neutral.
 */

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "kont_metal_vpt_moe.h"
#include "platform/apple_silicon.h"

#include <stdlib.h>
#include <string.h>

#define KONT_VPT_MAX_WAVE_GROUPS  512u
#define KONT_VPT_MAX_WAVE_PAIRS   4096u
#define KONT_VPT_MAX_GROUP_TOKS   16u
#define KONT_VPT_MAX_PIPE_LAYERS  64u
#define KONT_VPT_SPEC_SLOTS       5u /* 0=dynamic(255), 1=Q4_0(0), 2=Q2(1), 3=IQ4_XS(2), 4=Q4_K(3) */

typedef struct {
    uint32_t expert_id;
    uint32_t offset;
    uint32_t count;
    uint32_t _pad;
} kont_vpt_group_desc_t;

struct kont_metal_vpt_moe_ctx {
    id<MTLDevice>                device;
    kont_emmu_gpu_vpt_t         *vpt;
    uint32_t                     bank_count;
    id<MTLBuffer>                bank_bufs[KONT_GPU_VPT_MAX_BANKS];
    id<MTLBuffer>                buf_groups;
    id<MTLBuffer>                buf_sorted_tok;
    id<MTLBuffer>                buf_sorted_bk;
    id<MTLBuffer>                buf_out_bk;
    size_t                       out_bk_cap;
    id<MTLComputePipelineState>  pso_gate_up_coalesced;
    id<MTLComputePipelineState>  pso_down_coalesced;
    id<MTLComputePipelineState>  pso_amx_gate_up_m8;
    id<MTLComputePipelineState>  pso_amx_down_m8;
    id<MTLComputePipelineState>  pso_amx_gate_up_mixed;
    id<MTLComputePipelineState>  pso_amx_down_mixed;
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m8[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m16[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m32[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m64[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m8[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m16[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m32[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m64[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_canonical_reduce;
    id<MTLComputePipelineState>  pso_canonical_reduce_vec4;
};

typedef struct {
    uint32_t layer_idx;
    uint32_t n_experts;
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t n_groups;
} kont_vpt_moe_params_t;

static NSString *const kKontMetalVptQ4MoeMSL = @
"#include <metal_stdlib>\n"
"#include <metal_simdgroup_matrix>\n"
"using namespace metal;\n"
"\n"
"/* Metal 3 function constants for compile-time zero-branch dtype specialization\n"
" * (255u = open dynamic mixed-dtype wave; 0..3 = specialized fast-path). */\n"
"constant uint kVptSpecDtype0 [[function_constant(0)]];\n"
"constant uint kVptSpecDtype1 [[function_constant(1)]];\n"
"\n"
"struct kont_gpu_expert_pte_t {\n"
"    const device uchar *gate_ptr;\n"
"    const device uchar *up_ptr;\n"
"    const device uchar *down_ptr;\n"
"    uint gate_bytes;\n"
"    uint up_bytes;\n"
"    uint down_bytes;\n"
"    uint stratum_id;\n"
"    uint dtype_flags;\n"
"    uint generation;\n"
"    uint _pad0;\n"
"    uint _pad1;\n"
"    uint _pad2;\n"
"    uint _pad3;\n"
"};\n"
"\n"
"struct kont_vpt_group_desc_t {\n"
"    uint expert_id;\n"
"    uint offset;\n"
"    uint count;\n"
"    uint _pad;\n"
"};\n"
"\n"
"struct kont_vpt_moe_params_t {\n"
"    uint layer_idx;\n"
"    uint n_experts;\n"
"    uint batch_tokens;\n"
"    uint top_k;\n"
"    uint hidden_dim;\n"
"    uint ffn_dim;\n"
"    uint act_kind;\n"
"    uint n_groups;\n"
"};\n"
"\n"
"/* Cooperative 4-thread-per-row on-chip weight block decoder into threadgroup\n"
" * SRAM (`32 rows x 32 cols`), supporting all open dtypes:\n"
" *   0 = Q4_0      ( 18 B /  32 weights)\n"
" *   1 = Q2_0_EMMU ( 10 B /  32 weights)\n"
" *   2 = IQ4_XS    (136 B / 256 weights, non-linear Gaussian codebook)\n"
" *   3 = Q4_K      (144 B / 256 weights, K-quant 6-bit scale/min) */\n"
"constant static const int8_t kKontIq4NlValues[16] = {\n"
"    -127, -104, -83, -65, -49, -35, -22, -10,\n"
"       1,   13,  25,  38,  53,  69,  89, 113\n"
"};\n"
"inline void decode_quarter_block_to_tg(\n"
"    const device uchar *mat_base,\n"
"    uint dtype,\n"
"    uint global_row,\n"
"    uint max_rows,\n"
"    uint blk_k,\n"
"    uint n_blocks,\n"
"    uint local_row,\n"
"    uint quarter,\n"
"    threadgroup float *dst_sh)\n"
"{\n"
"    uint dst_lo = local_row * 32u + quarter * 4u;\n"
"    uint dst_hi = dst_lo + 16u;\n"
"    if (global_row >= max_rows) {\n"
"        for (uint i = 0u; i < 4u; ++i) { dst_sh[dst_lo + i] = 0.0f; dst_sh[dst_hi + i] = 0.0f; }\n"
"        return;\n"
"    }\n"
"    if (dtype == 1u) {\n"
"        /* Direct on-chip Q2_0_EMMU (10 B/block): 2B fp16 d_q2 + 4B lo + 4B hi */\n"
"        const device uchar *blk = mat_base + (ulong(global_row) * ulong(n_blocks) + ulong(blk_k)) * 10ul;\n"
"        float d = float(as_type<half>(ushort(ushort(blk[0]) | (ushort(blk[1]) << 8))));\n"
"        uchar plo = blk[2u + quarter];\n"
"        uchar phi = blk[6u + quarter];\n"
"        dst_sh[dst_lo + 0u] = float((int( plo        & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_lo + 1u] = float((int((plo >> 2u) & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_lo + 2u] = float((int((plo >> 4u) & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_lo + 3u] = float((int((plo >> 6u) & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_hi + 0u] = float((int( phi        & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_hi + 1u] = float((int((phi >> 2u) & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_hi + 2u] = float((int((phi >> 4u) & 3u) << 1) - 3) * d;\n"
"        dst_sh[dst_hi + 3u] = float((int((phi >> 6u) & 3u) << 1) - 3) * d;\n"
"    } else if (dtype == 2u) {\n"
"        /* Native GGML IQ4_XS (136 B / 256 weights = 8 x 32-weight sub-blocks) */\n"
"        uint sb_idx = blk_k >> 3u;\n"
"        uint ib = blk_k & 7u;\n"
"        uint n_sb = n_blocks >> 3u;\n"
"        const device uchar *sb = mat_base + (ulong(global_row) * ulong(n_sb) + ulong(sb_idx)) * 136ul;\n"
"        float d = float(as_type<half>(ushort(ushort(sb[0]) | (ushort(sb[1]) << 8))));\n"
"        ushort sh = ushort(ushort(sb[2]) | (ushort(sb[3]) << 8));\n"
"        uchar sl = sb[4u + (ib >> 1u)];\n"
"        int ls = int(((sl >> ((ib & 1u) * 4u)) & 0x0Fu) | (((sh >> (2u * ib)) & 3u) << 4u));\n"
"        float dl = d * float(ls - 32);\n"
"        const device uchar *qs = sb + 8u + ib * 16u + quarter * 4u;\n"
"        uchar b0 = qs[0]; uchar b1 = qs[1]; uchar b2 = qs[2]; uchar b3 = qs[3];\n"
"        dst_sh[dst_lo + 0u] = dl * float(kKontIq4NlValues[b0 & 0x0Fu]);\n"
"        dst_sh[dst_lo + 1u] = dl * float(kKontIq4NlValues[b1 & 0x0Fu]);\n"
"        dst_sh[dst_lo + 2u] = dl * float(kKontIq4NlValues[b2 & 0x0Fu]);\n"
"        dst_sh[dst_lo + 3u] = dl * float(kKontIq4NlValues[b3 & 0x0Fu]);\n"
"        dst_sh[dst_hi + 0u] = dl * float(kKontIq4NlValues[b0 >> 4u]);\n"
"        dst_sh[dst_hi + 1u] = dl * float(kKontIq4NlValues[b1 >> 4u]);\n"
"        dst_sh[dst_hi + 2u] = dl * float(kKontIq4NlValues[b2 >> 4u]);\n"
"        dst_sh[dst_hi + 3u] = dl * float(kKontIq4NlValues[b3 >> 4u]);\n"
"    } else if (dtype == 3u) {\n"
"        /* Native GGML Q4_K (144 B / 256 weights = 8 x 32-weight sub-blocks) */\n"
"        uint sb_idx = blk_k >> 3u;\n"
"        uint ib = blk_k & 7u;\n"
"        uint n_sb = n_blocks >> 3u;\n"
"        const device uchar *sb = mat_base + (ulong(global_row) * ulong(n_sb) + ulong(sb_idx)) * 144ul;\n"
"        float d    = float(as_type<half>(ushort(ushort(sb[0]) | (ushort(sb[1]) << 8))));\n"
"        float dmin = float(as_type<half>(ushort(ushort(sb[2]) | (ushort(sb[3]) << 8))));\n"
"        const device uchar *sc = sb + 4u;\n"
"        uint sc_v, m_v;\n"
"        if (ib < 4u) {\n"
"            sc_v = sc[ib] & 63u;\n"
"            m_v  = sc[ib + 4u] & 63u;\n"
"        } else {\n"
"            sc_v = (sc[ib + 4u] & 0x0Fu) | ((sc[ib - 4u] >> 6u) << 4u);\n"
"            m_v  = (sc[ib + 4u] >> 4u)   | ((sc[ib]      >> 6u) << 4u);\n"
"        }\n"
"        float dl = d * float(sc_v);\n"
"        float ml = dmin * float(m_v);\n"
"        const device uchar *qchunk = sb + 16u + (ib >> 1u) * 32u;\n"
"        const device uchar *qlo = qchunk + quarter * 4u;\n"
"        const device uchar *qhi = qchunk + 16u + quarter * 4u;\n"
"        if ((ib & 1u) == 0u) {\n"
"            dst_sh[dst_lo + 0u] = fma(dl, float(qlo[0] & 0x0Fu), -ml);\n"
"            dst_sh[dst_lo + 1u] = fma(dl, float(qlo[1] & 0x0Fu), -ml);\n"
"            dst_sh[dst_lo + 2u] = fma(dl, float(qlo[2] & 0x0Fu), -ml);\n"
"            dst_sh[dst_lo + 3u] = fma(dl, float(qlo[3] & 0x0Fu), -ml);\n"
"            dst_sh[dst_hi + 0u] = fma(dl, float(qhi[0] & 0x0Fu), -ml);\n"
"            dst_sh[dst_hi + 1u] = fma(dl, float(qhi[1] & 0x0Fu), -ml);\n"
"            dst_sh[dst_hi + 2u] = fma(dl, float(qhi[2] & 0x0Fu), -ml);\n"
"            dst_sh[dst_hi + 3u] = fma(dl, float(qhi[3] & 0x0Fu), -ml);\n"
"        } else {\n"
"            dst_sh[dst_lo + 0u] = fma(dl, float(qlo[0] >> 4u), -ml);\n"
"            dst_sh[dst_lo + 1u] = fma(dl, float(qlo[1] >> 4u), -ml);\n"
"            dst_sh[dst_lo + 2u] = fma(dl, float(qlo[2] >> 4u), -ml);\n"
"            dst_sh[dst_lo + 3u] = fma(dl, float(qlo[3] >> 4u), -ml);\n"
"            dst_sh[dst_hi + 0u] = fma(dl, float(qhi[0] >> 4u), -ml);\n"
"            dst_sh[dst_hi + 1u] = fma(dl, float(qhi[1] >> 4u), -ml);\n"
"            dst_sh[dst_hi + 2u] = fma(dl, float(qhi[2] >> 4u), -ml);\n"
"            dst_sh[dst_hi + 3u] = fma(dl, float(qhi[3] >> 4u), -ml);\n"
"        }\n"
"    } else {\n"
"        /* Native Q4_0 (18 B/block): 2B fp16 d + 16B packed lo/hi nibbles */\n"
"        const device uchar *blk = mat_base + (ulong(global_row) * ulong(n_blocks) + ulong(blk_k)) * 18ul;\n"
"        float d = float(as_type<half>(ushort(ushort(blk[0]) | (ushort(blk[1]) << 8))));\n"
"        uint off = 2u + quarter * 4u;\n"
"        uchar b0 = blk[off + 0u]; uchar b1 = blk[off + 1u];\n"
"        uchar b2 = blk[off + 2u]; uchar b3 = blk[off + 3u];\n"
"        dst_sh[dst_lo + 0u] = float(int(b0 & 0x0Fu) - 8) * d;\n"
"        dst_sh[dst_lo + 1u] = float(int(b1 & 0x0Fu) - 8) * d;\n"
"        dst_sh[dst_lo + 2u] = float(int(b2 & 0x0Fu) - 8) * d;\n"
"        dst_sh[dst_lo + 3u] = float(int(b3 & 0x0Fu) - 8) * d;\n"
"        dst_sh[dst_hi + 0u] = float(int(b0 >> 4u)   - 8) * d;\n"
"        dst_sh[dst_hi + 1u] = float(int(b1 >> 4u)   - 8) * d;\n"
"        dst_sh[dst_hi + 2u] = float(int(b2 >> 4u)   - 8) * d;\n"
"        dst_sh[dst_hi + 3u] = float(int(b3 >> 4u)   - 8) * d;\n"
"    }\n"
"}\n"
"\n"
"/* Apple Silicon Metal 3 simdgroup_matrix<float,8,8> AMX M8 Fused Gate+Up+Act\n"
" * (100% occupancy for B<=16 waves; sub-21 ms full 40L MoE dispatch). */\n"
"kernel void kont_msl_vpt_amx_gate_up_m8(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.ffn_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_g = pte.dtype_flags & 0xFFu; uint dt_u = (pte.dtype_flags >> 8u) & 0xFFu;\n"
"    uint n_blocks = p.hidden_dim >> 5;\n"
"    threadgroup float x_sh[8 * 32]; threadgroup float wg_sh[32 * 32]; threadgroup float wu_sh[32 * 32];\n"
"    threadgroup float g_out_sh[4 * 64]; threadgroup float u_out_sh[4 * 64];\n"
"    threadgroup uint tok_sh[8]; threadgroup uint bk_sh[8];\n"
"    if (tid < 8u) { tok_sh[tid] = (tid < cnt) ? sorted_tok[base_off + tid] : 0u; bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u; }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    simdgroup_matrix<float, 8, 8> acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 2u; uint quarter = tid & 3u; uint global_row = row_base + local_row;\n"
"    for (uint blk_k = 0u; blk_k < n_blocks; ++blk_k) {\n"
"        uint x0 = tid; uint x1 = tid + 128u; uint k_off = blk_k << 5u;\n"
"        uint t0 = x0 >> 5u; uint c0 = x0 & 31u; uint t1 = x1 >> 5u; uint c1 = x1 & 31u;\n"
"        x_sh[x0] = (t0 < cnt) ? X_in[tok_sh[t0] * p.hidden_dim + k_off + c0] : 0.0f;\n"
"        x_sh[x1] = (t1 < cnt) ? X_in[tok_sh[t1] * p.hidden_dim + k_off + c1] : 0.0f;\n"
"        decode_quarter_block_to_tg(pte.gate_ptr, dt_g, global_row, p.ffn_dim, blk_k, n_blocks, local_row, quarter, wg_sh);\n"
"        decode_quarter_block_to_tg(pte.up_ptr,   dt_u, global_row, p.ffn_dim, blk_k, n_blocks, local_row, quarter, wu_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        for (uint kk = 0u; kk < 32u; kk += 8u) {\n"
"            simdgroup_matrix<float, 8, 8> a_mat, bg_mat, bu_mat;\n"
"            simdgroup_load(a_mat,  x_sh,  32, ulong2(kk, 0),          false);\n"
"            simdgroup_load(bg_mat, wg_sh, 32, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(bu_mat, wu_sh, 32, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_multiply_accumulate(acc_g, a_mat, bg_mat, acc_g);\n"
"            simdgroup_multiply_accumulate(acc_u, a_mat, bu_mat, acc_u);\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    simdgroup_store(acc_g, g_out_sh + sg_id * 64u, 8, ulong2(0, 0), false);\n"
"    simdgroup_store(acc_u, u_out_sh + sg_id * 64u, 8, ulong2(0, 0), false);\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (uint pass = 0u; pass < 2u; ++pass) {\n"
"        uint elem = tid + pass * 128u; uint sg = elem >> 6u; uint rem = elem & 63u;\n"
"        uint t_idx = rem >> 3u; uint r_loc = rem & 7u; uint out_row = row_base + sg * 8u + r_loc;\n"
"        if (t_idx < cnt && out_row < p.ffn_dim) {\n"
"            float g = g_out_sh[elem]; float u = u_out_sh[elem];\n"
"            float act = (p.act_kind == 1u)\n"
"                ? (0.5f * g * (1.0f + tanh(clamp(0.7978845608f * (g + 0.044715f * g * g * g), -10.0f, 10.0f))) * u)\n"
"                : ((g / (1.0f + exp(-g))) * u);\n"
"            mid[bk_sh[t_idx] * p.ffn_dim + out_row] = act;\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_amx_down_m8(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device float                       *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.hidden_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_d = (pte.dtype_flags >> 16u) & 0xFFu; uint n_blocks = p.ffn_dim >> 5;\n"
"    threadgroup float m_sh[8 * 32]; threadgroup float wd_sh[32 * 32]; threadgroup float d_out_sh[4 * 64]; threadgroup uint bk_sh[8];\n"
"    if (tid < 8u) bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u;\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    simdgroup_matrix<float, 8, 8> acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 2u; uint quarter = tid & 3u; uint global_row = row_base + local_row;\n"
"    for (uint blk_k = 0u; blk_k < n_blocks; ++blk_k) {\n"
"        uint m0 = tid; uint m1 = tid + 128u; uint k_off = blk_k << 5u;\n"
"        uint t0 = m0 >> 5u; uint c0 = m0 & 31u; uint t1 = m1 >> 5u; uint c1 = m1 & 31u;\n"
"        m_sh[m0] = (t0 < cnt) ? mid[bk_sh[t0] * p.ffn_dim + k_off + c0] : 0.0f;\n"
"        m_sh[m1] = (t1 < cnt) ? mid[bk_sh[t1] * p.ffn_dim + k_off + c1] : 0.0f;\n"
"        decode_quarter_block_to_tg(pte.down_ptr, dt_d, global_row, p.hidden_dim, blk_k, n_blocks, local_row, quarter, wd_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        for (uint kk = 0u; kk < 32u; kk += 8u) {\n"
"            simdgroup_matrix<float, 8, 8> a_mat, b_mat;\n"
"            simdgroup_load(a_mat, m_sh,  32, ulong2(kk, 0),          false);\n"
"            simdgroup_load(b_mat, wd_sh, 32, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_multiply_accumulate(acc, a_mat, b_mat, acc);\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    simdgroup_store(acc, d_out_sh + sg_id * 64u, 8, ulong2(0, 0), false);\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (uint pass = 0u; pass < 2u; ++pass) {\n"
"        uint elem = tid + pass * 128u; uint sg = elem >> 6u; uint rem = elem & 63u;\n"
"        uint t_idx = rem >> 3u; uint r_loc = rem & 7u; uint out_row = row_base + sg * 8u + r_loc;\n"
"        if (t_idx < cnt && out_row < p.hidden_dim) out_bk[bk_sh[t_idx] * p.hidden_dim + out_row] = d_out_sh[elem];\n"
"    }\n"
"}\n"
"\n"
"/* Apple Silicon Metal 3 simdgroup_matrix<float,8,8> AMX Fused Gate+Up+Act\n"
" * with M32 (4 x 8x8 strips) single-load weight reuse across up to 32 tokens!\n"
" * Loads & dequantizes each Q4_0 / Q2_0_EMMU / IQ4_XS / Q4_K weight block ONCE\n"
" * into 8 KiB SRAM and runs 4x hardware AMX strips (zero redundant DRAM loads!). */\n"
"kernel void kont_msl_vpt_amx_gate_up_mixed(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.ffn_dim) return;\n"
"\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count;\n"
"    uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_g = pte.dtype_flags & 0xFFu;\n"
"    uint dt_u = (pte.dtype_flags >> 8u) & 0xFFu;\n"
"    uint n_blocks = p.hidden_dim >> 5;\n"
"\n"
"    threadgroup float x_sh[32 * 32];\n"
"    threadgroup float wg_sh[32 * 32];\n"
"    threadgroup float wu_sh[32 * 32];\n"
"    threadgroup uint  tok_sh[32];\n"
"    threadgroup uint  bk_sh[32];\n"
"\n"
"    if (tid < 32u) {\n"
"        tok_sh[tid] = (tid < cnt) ? sorted_tok[base_off + tid] : 0u;\n"
"        bk_sh[tid]  = (tid < cnt) ? sorted_bk[base_off + tid]  : 0u;\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    simdgroup_matrix<float, 8, 8> acc_g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_g1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_g2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_g3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"\n"
"    uint local_row = tid >> 2u;\n"
"    uint quarter   = tid & 3u;\n"
"    uint global_row = row_base + local_row;\n"
"\n"
"    for (uint blk_k = 0u; blk_k < n_blocks; ++blk_k) {\n"
"        uint k_off = blk_k << 5u;\n"
"        /* 1. Cooperatively load active X_tile strips [<=32 tokens x 32 cols] into SRAM */\n"
"        uint x_iters = n_strips * 2u;\n"
"        for (uint p_it = 0u; p_it < x_iters; ++p_it) {\n"
"            uint xi = tid + p_it * 128u;\n"
"            uint ti = xi >> 5u; uint ci = xi & 31u;\n"
"            x_sh[xi] = (ti < cnt) ? X_in[tok_sh[ti] * p.hidden_dim + k_off + ci] : 0.0f;\n"
"        }\n"
"\n"
"        /* 2. Decode Gate & Up weight tile ONCE for all <=32 tokens! */\n"
"        decode_quarter_block_to_tg(pte.gate_ptr, dt_g, global_row, p.ffn_dim, blk_k, n_blocks, local_row, quarter, wg_sh);\n"
"        decode_quarter_block_to_tg(pte.up_ptr,   dt_u, global_row, p.ffn_dim, blk_k, n_blocks, local_row, quarter, wu_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"\n"
"        /* 3. Reuse bg_mat & bu_mat across all active 8-token AMX strips! */\n"
"        for (uint kk = 0u; kk < 32u; kk += 8u) {\n"
"            simdgroup_matrix<float, 8, 8> bg_mat, bu_mat, a_mat;\n"
"            simdgroup_load(bg_mat, wg_sh, 32, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(bu_mat, wu_sh, 32, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(a_mat, x_sh, 32, ulong2(kk, 0u), false);\n"
"            simdgroup_multiply_accumulate(acc_g0, a_mat, bg_mat, acc_g0);\n"
"            simdgroup_multiply_accumulate(acc_u0, a_mat, bu_mat, acc_u0);\n"
"            if (n_strips > 1u) {\n"
"                simdgroup_load(a_mat, x_sh, 32, ulong2(kk, 8u), false);\n"
"                simdgroup_multiply_accumulate(acc_g1, a_mat, bg_mat, acc_g1);\n"
"                simdgroup_multiply_accumulate(acc_u1, a_mat, bu_mat, acc_u1);\n"
"            }\n"
"            if (n_strips > 2u) {\n"
"                simdgroup_load(a_mat, x_sh, 32, ulong2(kk, 16u), false);\n"
"                simdgroup_multiply_accumulate(acc_g2, a_mat, bg_mat, acc_g2);\n"
"                simdgroup_multiply_accumulate(acc_u2, a_mat, bu_mat, acc_u2);\n"
"            }\n"
"            if (n_strips > 3u) {\n"
"                simdgroup_load(a_mat, x_sh, 32, ulong2(kk, 24u), false);\n"
"                simdgroup_multiply_accumulate(acc_g3, a_mat, bg_mat, acc_g3);\n"
"                simdgroup_multiply_accumulate(acc_u3, a_mat, bu_mat, acc_u3);\n"
"            }\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"\n"
"    /* Reuse wg_sh & wu_sh (4 KiB each) as output staging for all 4 strips (0 extra SRAM!) */\n"
"    simdgroup_store(acc_g0, wg_sh + (0u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    simdgroup_store(acc_u0, wu_sh + (0u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    if (n_strips > 1u) {\n"
"        simdgroup_store(acc_g1, wg_sh + (1u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(acc_u1, wu_sh + (1u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    if (n_strips > 2u) {\n"
"        simdgroup_store(acc_g2, wg_sh + (2u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(acc_u2, wu_sh + (2u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    if (n_strips > 3u) {\n"
"        simdgroup_store(acc_g3, wg_sh + (3u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(acc_u3, wu_sh + (3u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"\n"
"    for (uint s = 0u; s < n_strips; ++s) {\n"
"        for (uint pass = 0u; pass < 2u; ++pass) {\n"
"            uint elem = tid + pass * 128u;\n"
"            uint sg = elem >> 6u;\n"
"            uint rem = elem & 63u;\n"
"            uint t_idx = s * 8u + (rem >> 3u);\n"
"            uint r_loc = rem & 7u;\n"
"            uint out_row = row_base + sg * 8u + r_loc;\n"
"            if (t_idx < cnt && out_row < p.ffn_dim) {\n"
"                uint idx = s * 256u + elem;\n"
"                float g = wg_sh[idx];\n"
"                float u = wu_sh[idx];\n"
"                float act = (p.act_kind == 1u)\n"
"                    ? (0.5f * g * (1.0f + tanh(clamp(0.7978845608f * (g + 0.044715f * g * g * g), -10.0f, 10.0f))) * u)\n"
"                    : ((g / (1.0f + exp(-g))) * u);\n"
"                mid[bk_sh[t_idx] * p.ffn_dim + out_row] = act;\n"
"            }\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"/* Apple Silicon Metal 3 simdgroup_matrix<float,8,8> AMX M32 Down Projection\n"
" * with single-load weight reuse across up to 32 tokens! */\n"
"kernel void kont_msl_vpt_amx_down_mixed(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device float                       *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.hidden_dim) return;\n"
"\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count;\n"
"    uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_d = (pte.dtype_flags >> 16u) & 0xFFu;\n"
"    uint n_blocks = p.ffn_dim >> 5;\n"
"\n"
"    threadgroup float m_sh[32 * 32];\n"
"    threadgroup float wd_sh[32 * 32];\n"
"    threadgroup uint  bk_sh[32];\n"
"\n"
"    if (tid < 32u) {\n"
"        bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u;\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    simdgroup_matrix<float, 8, 8> acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"\n"
"    uint local_row = tid >> 2u;\n"
"    uint quarter   = tid & 3u;\n"
"    uint global_row = row_base + local_row;\n"
"\n"
"    for (uint blk_k = 0u; blk_k < n_blocks; ++blk_k) {\n"
"        uint k_off = blk_k << 5u;\n"
"        uint m_iters = n_strips * 2u;\n"
"        for (uint p_it = 0u; p_it < m_iters; ++p_it) {\n"
"            uint mi = tid + p_it * 128u;\n"
"            uint ti = mi >> 5u; uint ci = mi & 31u;\n"
"            m_sh[mi] = (ti < cnt) ? mid[bk_sh[ti] * p.ffn_dim + k_off + ci] : 0.0f;\n"
"        }\n"
"\n"
"        decode_quarter_block_to_tg(pte.down_ptr, dt_d, global_row, p.hidden_dim, blk_k, n_blocks, local_row, quarter, wd_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"\n"
"        for (uint kk = 0u; kk < 32u; kk += 8u) {\n"
"            simdgroup_matrix<float, 8, 8> b_mat, a_mat;\n"
"            simdgroup_load(b_mat, wd_sh, 32, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(a_mat, m_sh, 32, ulong2(kk, 0u), false);\n"
"            simdgroup_multiply_accumulate(acc0, a_mat, b_mat, acc0);\n"
"            if (n_strips > 1u) {\n"
"                simdgroup_load(a_mat, m_sh, 32, ulong2(kk, 8u), false);\n"
"                simdgroup_multiply_accumulate(acc1, a_mat, b_mat, acc1);\n"
"            }\n"
"            if (n_strips > 2u) {\n"
"                simdgroup_load(a_mat, m_sh, 32, ulong2(kk, 16u), false);\n"
"                simdgroup_multiply_accumulate(acc2, a_mat, b_mat, acc2);\n"
"            }\n"
"            if (n_strips > 3u) {\n"
"                simdgroup_load(a_mat, m_sh, 32, ulong2(kk, 24u), false);\n"
"                simdgroup_multiply_accumulate(acc3, a_mat, b_mat, acc3);\n"
"            }\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"\n"
"    simdgroup_store(acc0, wd_sh + (0u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    if (n_strips > 1u) simdgroup_store(acc1, wd_sh + (1u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    if (n_strips > 2u) simdgroup_store(acc2, wd_sh + (2u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    if (n_strips > 3u) simdgroup_store(acc3, wd_sh + (3u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"\n"
"    for (uint s = 0u; s < n_strips; ++s) {\n"
"        for (uint pass = 0u; pass < 2u; ++pass) {\n"
"            uint elem = tid + pass * 128u;\n"
"            uint sg = elem >> 6u;\n"
"            uint rem = elem & 63u;\n"
"            uint t_idx = s * 8u + (rem >> 3u);\n"
"            uint r_loc = rem & 7u;\n"
"            uint out_row = row_base + sg * 8u + r_loc;\n"
"            if (t_idx < cnt && out_row < p.hidden_dim) {\n"
"                out_bk[bk_sh[t_idx] * p.hidden_dim + out_row] = wd_sh[s * 256u + elem];\n"
"            }\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"/* Baseline scalar wave-coalesced Q4_0 kernels (retained for A/B validation) */\n"
"kernel void kont_msl_vpt_q4_gate_up_coalesced(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid [[threadgroup_position_in_grid]],\n"
"    uint lane  [[thread_index_in_simdgroup]],\n"
"    uint sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row = tgid.x * 4u + sg_id;\n"
"    if (gidx >= p.n_groups || row >= p.ffn_dim) return;\n"
"\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count;\n"
"    uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"\n"
"    uint n_blocks = p.hidden_dim >> 5;\n"
"    uint row_bytes = n_blocks * 18u;\n"
"    const device uchar *g_row = pte.gate_ptr + ulong(row) * ulong(row_bytes);\n"
"    const device uchar *u_row = pte.up_ptr   + ulong(row) * ulong(row_bytes);\n"
"\n"
"    float acc_g[16];\n"
"    float acc_u[16];\n"
"    uint  tok_ids[16];\n"
"    uint  bk_ids[16];\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        acc_g[c] = 0.0f; acc_u[c] = 0.0f;\n"
"        tok_ids[c] = sorted_tok[base_off + c];\n"
"        bk_ids[c]  = sorted_bk[base_off + c];\n"
"    }\n"
"\n"
"    for (uint b = lane; b < n_blocks; b += 32u) {\n"
"        const device uchar *gb = g_row + b * 18u;\n"
"        const device uchar *ub = u_row + b * 18u;\n"
"        float dg = float(as_type<half>(ushort(ushort(gb[0]) | (ushort(gb[1]) << 8))));\n"
"        float du = float(as_type<half>(ushort(ushort(ub[0]) | (ushort(ub[1]) << 8))));\n"
"        uchar gp[16]; uchar up[16];\n"
"        for (uint j = 0u; j < 16u; ++j) { gp[j] = gb[2u + j]; up[j] = ub[2u + j]; }\n"
"        uint x_blk_off = b << 5;\n"
"        for (uint c = 0u; c < cnt; ++c) {\n"
"            const device float *xb = X_in + tok_ids[c] * p.hidden_dim + x_blk_off;\n"
"            float sg = 0.0f; float su = 0.0f;\n"
"            for (uint j = 0u; j < 16u; ++j) {\n"
"                float x0 = xb[j]; float x1 = xb[j + 16u];\n"
"                sg = fma(float(int(gp[j] & 0x0Fu) - 8), x0, sg);\n"
"                sg = fma(float(int(gp[j] >> 4)    - 8), x1, sg);\n"
"                su = fma(float(int(up[j] & 0x0Fu) - 8), x0, su);\n"
"                su = fma(float(int(up[j] >> 4)    - 8), x1, su);\n"
"            }\n"
"            acc_g[c] = fma(dg, sg, acc_g[c]);\n"
"            acc_u[c] = fma(du, su, acc_u[c]);\n"
"        }\n"
"    }\n"
"\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        float g = simd_sum(acc_g[c]); float u = simd_sum(acc_u[c]);\n"
"        if (lane == 0u) {\n"
"            float act = (p.act_kind == 1u)\n"
"                ? (0.5f * g * (1.0f + tanh(clamp(0.7978845608f * (g + 0.044715f * g * g * g), -10.0f, 10.0f))) * u)\n"
"                : ((g / (1.0f + exp(-g))) * u);\n"
"            mid[bk_ids[c] * p.ffn_dim + row] = act;\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_q4_down_coalesced(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device float                       *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid [[threadgroup_position_in_grid]],\n"
"    uint lane  [[thread_index_in_simdgroup]],\n"
"    uint sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y;\n"
"    uint row = tgid.x * 4u + sg_id;\n"
"    if (gidx >= p.n_groups || row >= p.hidden_dim) return;\n"
"\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count;\n"
"    uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"\n"
"    uint n_blocks = p.ffn_dim >> 5;\n"
"    uint row_bytes = n_blocks * 18u;\n"
"    const device uchar *d_row = pte.down_ptr + ulong(row) * ulong(row_bytes);\n"
"\n"
"    float acc[16]; uint bk_ids[16];\n"
"    for (uint c = 0u; c < cnt; ++c) { acc[c] = 0.0f; bk_ids[c] = sorted_bk[base_off + c]; }\n"
"\n"
"    for (uint b = lane; b < n_blocks; b += 32u) {\n"
"        const device uchar *db = d_row + b * 18u;\n"
"        float dd = float(as_type<half>(ushort(ushort(db[0]) | (ushort(db[1]) << 8))));\n"
"        uchar dp[16];\n"
"        for (uint j = 0u; j < 16u; ++j) dp[j] = db[2u + j];\n"
"        uint m_blk_off = b << 5;\n"
"        for (uint c = 0u; c < cnt; ++c) {\n"
"            const device float *mb = mid + bk_ids[c] * p.ffn_dim + m_blk_off;\n"
"            float sd = 0.0f;\n"
"            for (uint j = 0u; j < 16u; ++j) {\n"
"                sd = fma(float(int(dp[j] & 0x0Fu) - 8), mb[j], sd);\n"
"                sd = fma(float(int(dp[j] >> 4)    - 8), mb[j + 16u], sd);\n"
"            }\n"
"            acc[c] = fma(dd, sd, acc[c]);\n"
"        }\n"
"    }\n"
"\n"
"    for (uint c = 0u; c < cnt; ++c) {\n"
"        float val = simd_sum(acc[c]);\n"
"        if (lane == 0u) out_bk[bk_ids[c] * p.hidden_dim + row] = val;\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_canonical_reduce(\n"
"    const device float             *out_bk [[buffer(0)]],\n"
"    const device float             *ewts   [[buffer(1)]],\n"
"    device float                   *Y_out  [[buffer(2)]],\n"
"    constant kont_vpt_moe_params_t &p      [[buffer(3)]],\n"
"    uint2 gid [[thread_position_in_grid]])\n"
"{\n"
"    uint row = gid.x;\n"
"    uint tok = gid.y;\n"
"    if (tok >= p.batch_tokens || row >= p.hidden_dim) return;\n"
"    float total = 0.0f;\n"
"    for (uint k = 0u; k < p.top_k; ++k) {\n"
"        uint bk = tok * p.top_k + k;\n"
"        total = fma(ewts[bk], out_bk[bk * p.hidden_dim + row], total);\n"
"    }\n"
"    Y_out[tok * p.hidden_dim + row] = total;\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_canonical_reduce_vec4(\n"
"    const device half4             *out_bk [[buffer(0)]],\n"
"    const device float             *ewts   [[buffer(1)]],\n"
"    device float4                  *Y_out  [[buffer(2)]],\n"
"    constant kont_vpt_moe_params_t &p      [[buffer(3)]],\n"
"    uint2 gid [[thread_position_in_grid]])\n"
"{\n"
"    uint h4 = p.hidden_dim >> 2u;\n"
"    uint col4 = gid.x;\n"
"    uint tok  = gid.y;\n"
"    if (tok >= p.batch_tokens || col4 >= h4) return;\n"
"    float4 total = float4(0.0f);\n"
"    for (uint k = 0u; k < p.top_k; ++k) {\n"
"        uint bk = tok * p.top_k + k;\n"
"        total = fma(float4(ewts[bk]), float4(out_bk[bk * h4 + col4]), total);\n"
"    }\n"
"    Y_out[tok * h4 + col4] = total;\n"
"}\n"
"\n"
"/* REQ-EMMU-34..35: Apple Silicon Mixed-Precision FP16-Input / FP32-Accumulator\n"
" * K=64 Double-Step Bank-Skewed (STRIDE=72 halves = 144 B) Cooperative Decoder.\n"
" *   - Reads Q4_K shared nibble chunk ONCE per 64-weight sub-block pair.\n"
" *   - Reads IQ4_XS super-block scale byte ONCE per sub-block pair using exact\n"
" *     pre-converted FP16 codebook `kKontIq4NlHalf`.\n"
" *   - Reads adjacent Q4_0 / Q2_0_EMMU block pairs in L1-coalesced order.\n"
" *   - Halves threadgroup_barrier count and SRAM traffic vs FP32 K32. */\n"
"constant static const half kKontIq4NlHalf[16] = {\n"
"    half(-127), half(-104), half(-83), half(-65), half(-49), half(-35), half(-22), half(-10),\n"
"    half(   1), half(  13), half( 25), half( 38), half( 53), half( 69), half( 89), half(113)\n"
"};\n"
"inline void decode_k64_pair_to_half_tg(\n"
"    const device uchar *mat_base,\n"
"    uint dtype,\n"
"    uint global_row,\n"
"    uint max_rows,\n"
"    uint kpair,\n"
"    uint n_k64,\n"
"    uint local_row,\n"
"    uint quarter,\n"
"    threadgroup half *dst_sh)\n"
"{\n"
"    uint row_off = local_row * 72u;\n"
"    uint d0_lo = row_off + quarter * 4u;\n"
"    uint d0_hi = d0_lo + 16u;\n"
"    uint d1_lo = d0_lo + 32u;\n"
"    uint d1_hi = d0_hi + 32u;\n"
"    if (global_row >= max_rows) {\n"
"        *(threadgroup half4 *)(dst_sh + d0_lo) = half4(0.0h);\n"
"        *(threadgroup half4 *)(dst_sh + d0_hi) = half4(0.0h);\n"
"        *(threadgroup half4 *)(dst_sh + d1_lo) = half4(0.0h);\n"
"        *(threadgroup half4 *)(dst_sh + d1_hi) = half4(0.0h);\n"
"        return;\n"
"    }\n"
"    if (dtype == 2u) {\n"
"        /* Native GGML IQ4_XS (136 B / 256 weights = 4 x 64-weight pairs) */\n"
"        uint sb_idx = kpair >> 2u;\n"
"        uint pair_in_sb = kpair & 3u;\n"
"        uint ib0 = pair_in_sb << 1u;\n"
"        uint n_sb = n_k64 >> 2u;\n"
"        const device uchar *sb = mat_base + (ulong(global_row) * ulong(n_sb) + ulong(sb_idx)) * 136ul;\n"
"        float d_f = float(as_type<half>(ushort(ushort(sb[0]) | (ushort(sb[1]) << 8))));\n"
"        ushort sh = ushort(ushort(sb[2]) | (ushort(sb[3]) << 8));\n"
"        uchar sl  = sb[4u + pair_in_sb];\n"
"        uint sh_shift = pair_in_sb << 2u;\n"
"        int ls0 = int((sl & 0x0Fu) | (((sh >> sh_shift)       & 3u) << 4u));\n"
"        int ls1 = int((sl >> 4u)   | (((sh >> (sh_shift + 2u)) & 3u) << 4u));\n"
"        half dl0 = half(d_f * float(ls0 - 32));\n"
"        half dl1 = half(d_f * float(ls1 - 32));\n"
"        const device uchar *qs0 = sb + 8u + ib0 * 16u + quarter * 4u;\n"
"        const device uchar *qs1 = qs0 + 16u;\n"
"        uint w0 = *(const device uint *)qs0;\n"
"        uint w1 = *(const device uint *)qs1;\n"
"        *(threadgroup half4 *)(dst_sh + d0_lo) = dl0 * half4(kKontIq4NlHalf[w0 & 0x0Fu], kKontIq4NlHalf[(w0 >> 8u) & 0x0Fu], kKontIq4NlHalf[(w0 >> 16u) & 0x0Fu], kKontIq4NlHalf[(w0 >> 24u) & 0x0Fu]);\n"
"        *(threadgroup half4 *)(dst_sh + d0_hi) = dl0 * half4(kKontIq4NlHalf[(w0 >> 4u) & 0x0Fu], kKontIq4NlHalf[(w0 >> 12u) & 0x0Fu], kKontIq4NlHalf[(w0 >> 20u) & 0x0Fu], kKontIq4NlHalf[(w0 >> 28u) & 0x0Fu]);\n"
"        *(threadgroup half4 *)(dst_sh + d1_lo) = dl1 * half4(kKontIq4NlHalf[w1 & 0x0Fu], kKontIq4NlHalf[(w1 >> 8u) & 0x0Fu], kKontIq4NlHalf[(w1 >> 16u) & 0x0Fu], kKontIq4NlHalf[(w1 >> 24u) & 0x0Fu]);\n"
"        *(threadgroup half4 *)(dst_sh + d1_hi) = dl1 * half4(kKontIq4NlHalf[(w1 >> 4u) & 0x0Fu], kKontIq4NlHalf[(w1 >> 12u) & 0x0Fu], kKontIq4NlHalf[(w1 >> 20u) & 0x0Fu], kKontIq4NlHalf[(w1 >> 28u) & 0x0Fu]);\n"
"    } else if (dtype == 3u) {\n"
"        /* Native GGML Q4_K (144 B / 256 weights): SINGLE-READ of shared 32B nibble chunk! */\n"
"        uint sb_idx = kpair >> 2u;\n"
"        uint pair_in_sb = kpair & 3u;\n"
"        uint ib0 = pair_in_sb << 1u;\n"
"        uint ib1 = ib0 + 1u;\n"
"        uint n_sb = n_k64 >> 2u;\n"
"        const device uchar *sb = mat_base + (ulong(global_row) * ulong(n_sb) + ulong(sb_idx)) * 144ul;\n"
"        float d_f    = float(as_type<half>(ushort(ushort(sb[0]) | (ushort(sb[1]) << 8))));\n"
"        float dmin_f = float(as_type<half>(ushort(ushort(sb[2]) | (ushort(sb[3]) << 8))));\n"
"        const device uchar *sc = sb + 4u;\n"
"        uint sc0, m0, sc1, m1;\n"
"        if (pair_in_sb < 2u) {\n"
"            sc0 = sc[ib0] & 63u; m0 = sc[ib0 + 4u] & 63u;\n"
"            sc1 = sc[ib1] & 63u; m1 = sc[ib1 + 4u] & 63u;\n"
"        } else {\n"
"            sc0 = (sc[ib0 + 4u] & 0x0Fu) | ((sc[ib0 - 4u] >> 6u) << 4u);\n"
"            m0  = (sc[ib0 + 4u] >> 4u)   | ((sc[ib0]      >> 6u) << 4u);\n"
"            sc1 = (sc[ib1 + 4u] & 0x0Fu) | ((sc[ib1 - 4u] >> 6u) << 4u);\n"
"            m1  = (sc[ib1 + 4u] >> 4u)   | ((sc[ib1]      >> 6u) << 4u);\n"
"        }\n"
"        half dl0 = half(d_f * float(sc0)); half nml0 = half(-dmin_f * float(m0));\n"
"        half dl1 = half(d_f * float(sc1)); half nml1 = half(-dmin_f * float(m1));\n"
"        const device uchar *qchunk = sb + 16u + pair_in_sb * 32u;\n"
"        uint wl = *(const device uint *)(qchunk + quarter * 4u);\n"
"        uint wh = *(const device uint *)(qchunk + 16u + quarter * 4u);\n"
"        *(threadgroup half4 *)(dst_sh + d0_lo) = fma(half4(dl0), half4(wl & 0x0Fu, (wl >> 8u) & 0x0Fu, (wl >> 16u) & 0x0Fu, (wl >> 24u) & 0x0Fu), half4(nml0));\n"
"        *(threadgroup half4 *)(dst_sh + d0_hi) = fma(half4(dl0), half4(wh & 0x0Fu, (wh >> 8u) & 0x0Fu, (wh >> 16u) & 0x0Fu, (wh >> 24u) & 0x0Fu), half4(nml0));\n"
"        *(threadgroup half4 *)(dst_sh + d1_lo) = fma(half4(dl1), half4((wl >> 4u) & 0x0Fu, (wl >> 12u) & 0x0Fu, (wl >> 20u) & 0x0Fu, (wl >> 28u) & 0x0Fu), half4(nml1));\n"
"        *(threadgroup half4 *)(dst_sh + d1_hi) = fma(half4(dl1), half4((wh >> 4u) & 0x0Fu, (wh >> 12u) & 0x0Fu, (wh >> 20u) & 0x0Fu, (wh >> 28u) & 0x0Fu), half4(nml1));\n"
"    } else if (dtype == 1u) {\n"
"        /* Direct on-chip Q2_0_EMMU (10 B / 32 weights, 2 adjacent blocks = 20 B) */\n"
"        uint blk0 = kpair << 1u;\n"
"        uint n_blocks = n_k64 << 1u;\n"
"        const device uchar *b0 = mat_base + (ulong(global_row) * ulong(n_blocks) + ulong(blk0)) * 10ul;\n"
"        const device uchar *b1 = b0 + 10u;\n"
"        half d0 = as_type<half>(ushort(ushort(b0[0]) | (ushort(b0[1]) << 8)));\n"
"        uchar p0l = b0[2u + quarter]; uchar p0h = b0[6u + quarter];\n"
"        *(threadgroup half4 *)(dst_sh + d0_lo) = d0 * half4(int(( p0l        & 3u) << 1) - 3, int(((p0l >> 2u) & 3u) << 1) - 3, int(((p0l >> 4u) & 3u) << 1) - 3, int(((p0l >> 6u) & 3u) << 1) - 3);\n"
"        *(threadgroup half4 *)(dst_sh + d0_hi) = d0 * half4(int(( p0h        & 3u) << 1) - 3, int(((p0h >> 2u) & 3u) << 1) - 3, int(((p0h >> 4u) & 3u) << 1) - 3, int(((p0h >> 6u) & 3u) << 1) - 3);\n"
"        half d1 = as_type<half>(ushort(ushort(b1[0]) | (ushort(b1[1]) << 8)));\n"
"        uchar p1l = b1[2u + quarter]; uchar p1h = b1[6u + quarter];\n"
"        *(threadgroup half4 *)(dst_sh + d1_lo) = d1 * half4(int(( p1l        & 3u) << 1) - 3, int(((p1l >> 2u) & 3u) << 1) - 3, int(((p1l >> 4u) & 3u) << 1) - 3, int(((p1l >> 6u) & 3u) << 1) - 3);\n"
"        *(threadgroup half4 *)(dst_sh + d1_hi) = d1 * half4(int(( p1h        & 3u) << 1) - 3, int(((p1h >> 2u) & 3u) << 1) - 3, int(((p1h >> 4u) & 3u) << 1) - 3, int(((p1h >> 6u) & 3u) << 1) - 3);\n"
"    } else {\n"
"        /* Native GGML Q4_0 (18 B / 32 weights, 2 adjacent blocks = 36 B) */\n"
"        uint blk0 = kpair << 1u;\n"
"        uint n_blocks = n_k64 << 1u;\n"
"        const device uchar *b0 = mat_base + (ulong(global_row) * ulong(n_blocks) + ulong(blk0)) * 18ul;\n"
"        const device uchar *b1 = b0 + 18u;\n"
"        half d0 = as_type<half>(ushort(ushort(b0[0]) | (ushort(b0[1]) << 8)));\n"
"        uint off = 2u + quarter * 4u;\n"
"        uchar x0 = b0[off + 0u]; uchar x1 = b0[off + 1u]; uchar x2 = b0[off + 2u]; uchar x3 = b0[off + 3u];\n"
"        *(threadgroup half4 *)(dst_sh + d0_lo) = d0 * half4(int(x0 & 0x0Fu) - 8, int(x1 & 0x0Fu) - 8, int(x2 & 0x0Fu) - 8, int(x3 & 0x0Fu) - 8);\n"
"        *(threadgroup half4 *)(dst_sh + d0_hi) = d0 * half4(int(x0 >> 4u)   - 8, int(x1 >> 4u)   - 8, int(x2 >> 4u)   - 8, int(x3 >> 4u)   - 8);\n"
"        half d1 = as_type<half>(ushort(ushort(b1[0]) | (ushort(b1[1]) << 8)));\n"
"        uchar y0 = b1[off + 0u]; uchar y1 = b1[off + 1u]; uchar y2 = b1[off + 2u]; uchar y3 = b1[off + 3u];\n"
"        *(threadgroup half4 *)(dst_sh + d1_lo) = d1 * half4(int(y0 & 0x0Fu) - 8, int(y1 & 0x0Fu) - 8, int(y2 & 0x0Fu) - 8, int(y3 & 0x0Fu) - 8);\n"
"        *(threadgroup half4 *)(dst_sh + d1_hi) = d1 * half4(int(y0 >> 4u)   - 8, int(y1 >> 4u)   - 8, int(y2 >> 4u)   - 8, int(y3 >> 4u)   - 8);\n"
"    }\n"
"}\n"
"\n"
"inline float4 apply_moe_act4(float4 g, float4 u, uint act_kind) {\n"
"    return (act_kind == 1u)\n"
"        ? (0.5f * g * (1.0f + tanh(clamp(0.7978845608f * (g + 0.044715f * g * g * g), -10.0f, 10.0f))) * u)\n"
"        : ((g / (1.0f + exp(-g))) * u);\n"
"}\n"
"inline float apply_moe_act(float g, float u, uint act_kind) {\n"
"    return (act_kind == 1u)\n"
"        ? (0.5f * g * (1.0f + tanh(clamp(0.7978845608f * (g + 0.044715f * g * g * g), -10.0f, 10.0f))) * u)\n"
"        : ((g / (1.0f + exp(-g))) * u);\n"
"}\n"
"\n"
"/* ---- Apple Silicon FP16-Input / FP32-Acc K64 Bank-Skewed AMX: M8 (10.2 KiB SRAM) ---- */\n"
"kernel void kont_msl_vpt_amx_fp16_k64_gu_m8(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.ffn_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_g = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : (pte.dtype_flags & 0xFFu);\n"
"    uint dt_u = (kVptSpecDtype1 < 255u) ? kVptSpecDtype1 : ((pte.dtype_flags >> 8u) & 0xFFu);\n"
"    uint n_k64 = p.hidden_dim >> 6u;\n"
"    threadgroup float4 x_raw[8 * 9]; threadgroup float4 wg_raw[32 * 9]; threadgroup float4 wu_raw[32 * 9];\n"
"    threadgroup uint tok_sh[8]; threadgroup uint bk_sh[8];\n"
"    threadgroup half *x_sh = (threadgroup half *)x_raw;\n"
"    threadgroup half *wg_sh = (threadgroup half *)wg_raw;\n"
"    threadgroup half *wu_sh = (threadgroup half *)wu_raw;\n"
"    if (tid < 8u) { tok_sh[tid] = (tid < cnt) ? sorted_tok[base_off + tid] : 0u; bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u; }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    simdgroup_matrix<float, 8, 8> acc_g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 2u; uint quarter = tid & 3u; uint global_row = row_base + local_row;\n"
"    uint xr = tid >> 4u; uint xc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        float4 xv = (xr < cnt) ? *(const device float4 *)(X_in + tok_sh[xr] * p.hidden_dim + k_off + xc4) : float4(0.0f);\n"
"        *(threadgroup half4 *)(x_sh + xr * 72u + xc4) = half4(xv);\n"
"        decode_k64_pair_to_half_tg(pte.gate_ptr, dt_g, global_row, p.ffn_dim, kp, n_k64, local_row, quarter, wg_sh);\n"
"        decode_k64_pair_to_half_tg(pte.up_ptr,   dt_u, global_row, p.ffn_dim, kp, n_k64, local_row, quarter, wu_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        #pragma unroll\n"
"        for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"            simdgroup_matrix<half, 8, 8> a_mat, bg_mat, bu_mat;\n"
"            simdgroup_load(a_mat,  x_sh,  72, ulong2(kk, 0u),         false);\n"
"            simdgroup_load(bg_mat, wg_sh, 72, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(bu_mat, wu_sh, 72, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_multiply_accumulate(acc_g0, a_mat, bg_mat, acc_g0);\n"
"            simdgroup_multiply_accumulate(acc_u0, a_mat, bu_mat, acc_u0);\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *g_out = (threadgroup float *)wg_raw;\n"
"    threadgroup float *u_out = (threadgroup float *)wu_raw;\n"
"    simdgroup_store(acc_g0, g_out + sg_id * 64u, 8, ulong2(0, 0), false);\n"
"    simdgroup_store(acc_u0, u_out + sg_id * 64u, 8, ulong2(0, 0), false);\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (uint pass = 0u; pass < 2u; ++pass) {\n"
"        uint elem = tid + pass * 128u; uint sg = elem >> 6u; uint rem = elem & 63u;\n"
"        uint t_idx = rem >> 3u; uint r_loc = rem & 7u; uint out_row = row_base + sg * 8u + r_loc;\n"
"        if (t_idx < cnt && out_row < p.ffn_dim) mid[bk_sh[t_idx] * p.ffn_dim + out_row] = apply_moe_act(g_out[elem], u_out[elem], p.act_kind);\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_amx_fp16_k64_dn_m8(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device half                        *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.hidden_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_d = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : ((pte.dtype_flags >> 16u) & 0xFFu);\n"
"    uint n_k64 = p.ffn_dim >> 6u;\n"
"    threadgroup float4 m_raw[8 * 9]; threadgroup float4 wd_raw[32 * 9]; threadgroup uint bk_sh[8];\n"
"    threadgroup half *m_sh = (threadgroup half *)m_raw;\n"
"    threadgroup half *wd_sh = (threadgroup half *)wd_raw;\n"
"    if (tid < 8u) bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u;\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    simdgroup_matrix<float, 8, 8> acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 2u; uint quarter = tid & 3u; uint global_row = row_base + local_row;\n"
"    uint mr = tid >> 4u; uint mc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        float4 mv = (mr < cnt) ? *(const device float4 *)(mid + bk_sh[mr] * p.ffn_dim + k_off + mc4) : float4(0.0f);\n"
"        *(threadgroup half4 *)(m_sh + mr * 72u + mc4) = half4(mv);\n"
"        decode_k64_pair_to_half_tg(pte.down_ptr, dt_d, global_row, p.hidden_dim, kp, n_k64, local_row, quarter, wd_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        #pragma unroll\n"
"        for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"            simdgroup_matrix<half, 8, 8> a_mat, b_mat;\n"
"            simdgroup_load(a_mat, m_sh,  72, ulong2(kk, 0u),         false);\n"
"            simdgroup_load(b_mat, wd_sh, 72, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_multiply_accumulate(acc0, a_mat, b_mat, acc0);\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *d_out = (threadgroup float *)wd_raw;\n"
"    simdgroup_store(acc0, d_out + sg_id * 64u, 8, ulong2(0, 0), false);\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (uint pass = 0u; pass < 2u; ++pass) {\n"
"        uint elem = tid + pass * 128u; uint sg = elem >> 6u; uint rem = elem & 63u;\n"
"        uint t_idx = rem >> 3u; uint r_loc = rem & 7u; uint out_row = row_base + sg * 8u + r_loc;\n"
"        if (t_idx < cnt && out_row < p.hidden_dim) out_bk[bk_sh[t_idx] * p.hidden_dim + out_row] = half(d_out[elem]);\n"
"    }\n"
"}\n"
"\n"
"/* ---- Apple Silicon FP16-Input / FP32-Acc K64 Bank-Skewed AMX: M16 (11.4 KiB SRAM) ---- */\n"
"kernel void kont_msl_vpt_amx_fp16_k64_gu_m16(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.ffn_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_g = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : (pte.dtype_flags & 0xFFu);\n"
"    uint dt_u = (kVptSpecDtype1 < 255u) ? kVptSpecDtype1 : ((pte.dtype_flags >> 8u) & 0xFFu);\n"
"    uint n_k64 = p.hidden_dim >> 6u;\n"
"    threadgroup float4 x_raw[16 * 9]; threadgroup float4 wg_raw[32 * 9]; threadgroup float4 wu_raw[32 * 9];\n"
"    threadgroup uint tok_sh[16]; threadgroup uint bk_sh[16];\n"
"    threadgroup half *x_sh = (threadgroup half *)x_raw;\n"
"    threadgroup half *wg_sh = (threadgroup half *)wg_raw;\n"
"    threadgroup half *wu_sh = (threadgroup half *)wu_raw;\n"
"    if (tid < 16u) { tok_sh[tid] = (tid < cnt) ? sorted_tok[base_off + tid] : 0u; bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u; }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    simdgroup_matrix<float, 8, 8> acc_g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_g1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc_u1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 2u; uint quarter = tid & 3u; uint global_row = row_base + local_row;\n"
"    uint xr0 = tid >> 4u; uint xc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        float4 xv0 = (xr0 < cnt) ? *(const device float4 *)(X_in + tok_sh[xr0] * p.hidden_dim + k_off + xc4) : float4(0.0f);\n"
"        *(threadgroup half4 *)(x_sh + xr0 * 72u + xc4) = half4(xv0);\n"
"        if (n_strips > 1u) {\n"
"            uint xr1 = xr0 + 8u;\n"
"            float4 xv1 = (xr1 < cnt) ? *(const device float4 *)(X_in + tok_sh[xr1] * p.hidden_dim + k_off + xc4) : float4(0.0f);\n"
"            *(threadgroup half4 *)(x_sh + xr1 * 72u + xc4) = half4(xv1);\n"
"        }\n"
"        decode_k64_pair_to_half_tg(pte.gate_ptr, dt_g, global_row, p.ffn_dim, kp, n_k64, local_row, quarter, wg_sh);\n"
"        decode_k64_pair_to_half_tg(pte.up_ptr,   dt_u, global_row, p.ffn_dim, kp, n_k64, local_row, quarter, wu_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        #pragma unroll\n"
"        for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"            simdgroup_matrix<half, 8, 8> bg_mat, bu_mat, a_mat;\n"
"            simdgroup_load(bg_mat, wg_sh, 72, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(bu_mat, wu_sh, 72, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(a_mat,  x_sh,  72, ulong2(kk, 0u), false);\n"
"            simdgroup_multiply_accumulate(acc_g0, a_mat, bg_mat, acc_g0);\n"
"            simdgroup_multiply_accumulate(acc_u0, a_mat, bu_mat, acc_u0);\n"
"            if (n_strips > 1u) {\n"
"                simdgroup_load(a_mat, x_sh, 72, ulong2(kk, 8u), false);\n"
"                simdgroup_multiply_accumulate(acc_g1, a_mat, bg_mat, acc_g1);\n"
"                simdgroup_multiply_accumulate(acc_u1, a_mat, bu_mat, acc_u1);\n"
"            }\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *g_out = (threadgroup float *)wg_raw;\n"
"    threadgroup float *u_out = (threadgroup float *)wu_raw;\n"
"    simdgroup_store(acc_g0, g_out + (0u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    simdgroup_store(acc_u0, u_out + (0u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    if (n_strips > 1u) {\n"
"        simdgroup_store(acc_g1, g_out + (1u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(acc_u1, u_out + (1u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (uint s = 0u; s < n_strips; ++s) {\n"
"        for (uint pass = 0u; pass < 2u; ++pass) {\n"
"            uint elem = tid + pass * 128u; uint sg = elem >> 6u; uint rem = elem & 63u;\n"
"            uint t_idx = s * 8u + (rem >> 3u); uint r_loc = rem & 7u; uint out_row = row_base + sg * 8u + r_loc;\n"
"            if (t_idx < cnt && out_row < p.ffn_dim) {\n"
"                uint idx = s * 256u + elem;\n"
"                mid[bk_sh[t_idx] * p.ffn_dim + out_row] = apply_moe_act(g_out[idx], u_out[idx], p.act_kind);\n"
"            }\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_amx_fp16_k64_dn_m16(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device half                        *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 32u;\n"
"    if (gidx >= p.n_groups || row_base >= p.hidden_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_d = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : ((pte.dtype_flags >> 16u) & 0xFFu);\n"
"    uint n_k64 = p.ffn_dim >> 6u;\n"
"    threadgroup float4 m_raw[16 * 9]; threadgroup float4 wd_raw[32 * 9]; threadgroup uint bk_sh[16];\n"
"    threadgroup half *m_sh = (threadgroup half *)m_raw;\n"
"    threadgroup half *wd_sh = (threadgroup half *)wd_raw;\n"
"    if (tid < 16u) bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u;\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    simdgroup_matrix<float, 8, 8> acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 2u; uint quarter = tid & 3u; uint global_row = row_base + local_row;\n"
"    uint mr0 = tid >> 4u; uint mc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        float4 mv0 = (mr0 < cnt) ? *(const device float4 *)(mid + bk_sh[mr0] * p.ffn_dim + k_off + mc4) : float4(0.0f);\n"
"        *(threadgroup half4 *)(m_sh + mr0 * 72u + mc4) = half4(mv0);\n"
"        if (n_strips > 1u) {\n"
"            uint mr1 = mr0 + 8u;\n"
"            float4 mv1 = (mr1 < cnt) ? *(const device float4 *)(mid + bk_sh[mr1] * p.ffn_dim + k_off + mc4) : float4(0.0f);\n"
"            *(threadgroup half4 *)(m_sh + mr1 * 72u + mc4) = half4(mv1);\n"
"        }\n"
"        decode_k64_pair_to_half_tg(pte.down_ptr, dt_d, global_row, p.hidden_dim, kp, n_k64, local_row, quarter, wd_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        #pragma unroll\n"
"        for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"            simdgroup_matrix<half, 8, 8> b_mat, a_mat;\n"
"            simdgroup_load(b_mat, wd_sh, 72, ulong2(kk, sg_id * 8u), true);\n"
"            simdgroup_load(a_mat, m_sh,  72, ulong2(kk, 0u), false);\n"
"            simdgroup_multiply_accumulate(acc0, a_mat, b_mat, acc0);\n"
"            if (n_strips > 1u) {\n"
"                simdgroup_load(a_mat, m_sh, 72, ulong2(kk, 8u), false);\n"
"                simdgroup_multiply_accumulate(acc1, a_mat, b_mat, acc1);\n"
"            }\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *d_out = (threadgroup float *)wd_raw;\n"
"    simdgroup_store(acc0, d_out + (0u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    if (n_strips > 1u) simdgroup_store(acc1, d_out + (1u * 4u + sg_id) * 64u, 8, ulong2(0, 0), false);\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    for (uint s = 0u; s < n_strips; ++s) {\n"
"        for (uint pass = 0u; pass < 2u; ++pass) {\n"
"            uint elem = tid + pass * 128u; uint sg = elem >> 6u; uint rem = elem & 63u;\n"
"            uint t_idx = s * 8u + (rem >> 3u); uint r_loc = rem & 7u; uint out_row = row_base + sg * 8u + r_loc;\n"
"            if (t_idx < cnt && out_row < p.hidden_dim) out_bk[bk_sh[t_idx] * p.hidden_dim + out_row] = half(d_out[s * 256u + elem]);\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"/* ---- Split-M 8-thread-per-row K64 Octant Decoder (`N=16` rows/TG) for M32 & M64 ---- */\n"
"inline void decode_k64_octant_to_half_tg(\n"
"    const device uchar *mat_base,\n"
"    uint dtype,\n"
"    uint global_row,\n"
"    uint max_rows,\n"
"    uint kpair,\n"
"    uint n_k64,\n"
"    uint local_row,\n"
"    uint oct,\n"
"    threadgroup half *dst_sh)\n"
"{\n"
"    uint half_sel = oct >> 2u;\n"
"    uint q = oct & 3u;\n"
"    uint d_lo = local_row * 72u + half_sel * 32u + q * 4u;\n"
"    uint d_hi = d_lo + 16u;\n"
"    if (global_row >= max_rows) {\n"
"        *(threadgroup half4 *)(dst_sh + d_lo) = half4(0.0h);\n"
"        *(threadgroup half4 *)(dst_sh + d_hi) = half4(0.0h);\n"
"        return;\n"
"    }\n"
"    if (dtype == 2u) {\n"
"        uint sb = kpair >> 2u; uint pis = kpair & 3u; uint ib = (pis << 1u) + half_sel; uint n_sb = n_k64 >> 2u;\n"
"        const device uchar *p = mat_base + (ulong(global_row) * ulong(n_sb) + ulong(sb)) * 136ul;\n"
"        uint hdr = *(const device uint *)p;\n"
"        float df = float(as_type<half>(ushort(hdr & 0xFFFFu)));\n"
"        ushort sh = ushort(hdr >> 16u); uchar sl = p[4u + pis];\n"
"        int ls = int(((sl >> (half_sel * 4u)) & 0x0Fu) | (((sh >> (ib * 2u)) & 3u) << 4u));\n"
"        half dl = half(df * float(ls - 32));\n"
"        uint w4 = *(const device uint *)(p + 8u + ib * 16u + q * 4u);\n"
"        *(threadgroup half4 *)(dst_sh + d_lo) = dl * half4(kKontIq4NlHalf[w4 & 0x0Fu], kKontIq4NlHalf[(w4 >> 8u) & 0x0Fu], kKontIq4NlHalf[(w4 >> 16u) & 0x0Fu], kKontIq4NlHalf[(w4 >> 24u) & 0x0Fu]);\n"
"        *(threadgroup half4 *)(dst_sh + d_hi) = dl * half4(kKontIq4NlHalf[(w4 >> 4u) & 0x0Fu], kKontIq4NlHalf[(w4 >> 12u) & 0x0Fu], kKontIq4NlHalf[(w4 >> 20u) & 0x0Fu], kKontIq4NlHalf[(w4 >> 28u) & 0x0Fu]);\n"
"    } else if (dtype == 3u) {\n"
"        uint sb = kpair >> 2u; uint pis = kpair & 3u; uint ib = (pis << 1u) + half_sel; uint n_sb = n_k64 >> 2u;\n"
"        const device uchar *p = mat_base + (ulong(global_row) * ulong(n_sb) + ulong(sb)) * 144ul;\n"
"        uint hdr = *(const device uint *)p;\n"
"        float df = float(as_type<half>(ushort(hdr & 0xFFFFu)));\n"
"        float dm = float(as_type<half>(ushort(hdr >> 16u)));\n"
"        const device uchar *sc = p + 4u;\n"
"        uint scv = (ib < 4u) ? (sc[ib] & 63u) : ((sc[ib + 4u] & 0x0Fu) | ((sc[ib - 4u] >> 6u) << 4u));\n"
"        uint mv  = (ib < 4u) ? (sc[ib + 4u] & 63u) : ((sc[ib + 4u] >> 4u) | ((sc[ib] >> 6u) << 4u));\n"
"        half dl = half(df * float(scv)); half nml = half(-dm * float(mv));\n"
"        uint wlo = *(const device uint *)(p + 16u + pis * 32u + q * 4u);\n"
"        uint whi = *(const device uint *)(p + 16u + pis * 32u + 16u + q * 4u);\n"
"        uint sh = half_sel * 4u;\n"
"        *(threadgroup half4 *)(dst_sh + d_lo) = fma(half4(dl), half4((wlo >> sh) & 0x0Fu, (wlo >> (sh + 8u)) & 0x0Fu, (wlo >> (sh + 16u)) & 0x0Fu, (wlo >> (sh + 24u)) & 0x0Fu), half4(nml));\n"
"        *(threadgroup half4 *)(dst_sh + d_hi) = fma(half4(dl), half4((whi >> sh) & 0x0Fu, (whi >> (sh + 8u)) & 0x0Fu, (whi >> (sh + 16u)) & 0x0Fu, (whi >> (sh + 24u)) & 0x0Fu), half4(nml));\n"
"    } else if (dtype == 1u) {\n"
"        uint blk = (kpair << 1u) + half_sel; uint n_blocks = n_k64 << 1u;\n"
"        const device uchar *p = mat_base + (ulong(global_row) * ulong(n_blocks) + ulong(blk)) * 10ul;\n"
"        half d = as_type<half>(ushort(ushort(p[0]) | (ushort(p[1]) << 8)));\n"
"        uchar pl = p[2u + q]; uchar ph = p[6u + q];\n"
"        *(threadgroup half4 *)(dst_sh + d_lo) = d * half4(int((pl & 3u) << 1) - 3, int(((pl >> 2u) & 3u) << 1) - 3, int(((pl >> 4u) & 3u) << 1) - 3, int(((pl >> 6u) & 3u) << 1) - 3);\n"
"        *(threadgroup half4 *)(dst_sh + d_hi) = d * half4(int((ph & 3u) << 1) - 3, int(((ph >> 2u) & 3u) << 1) - 3, int(((ph >> 4u) & 3u) << 1) - 3, int(((ph >> 6u) & 3u) << 1) - 3);\n"
"    } else {\n"
"        uint blk = (kpair << 1u) + half_sel; uint n_blocks = n_k64 << 1u;\n"
"        const device uchar *p = mat_base + (ulong(global_row) * ulong(n_blocks) + ulong(blk)) * 18ul;\n"
"        half d = as_type<half>(*(const device ushort *)p);\n"
"        ushort s0 = *(const device ushort *)(p + 2u + q * 4u);\n"
"        ushort s1 = *(const device ushort *)(p + 4u + q * 4u);\n"
"        *(threadgroup half4 *)(dst_sh + d_lo) = d * half4(int(s0 & 0x0Fu) - 8, int((s0 >> 8u) & 0x0Fu) - 8, int(s1 & 0x0Fu) - 8, int((s1 >> 8u) & 0x0Fu) - 8);\n"
"        *(threadgroup half4 *)(dst_sh + d_hi) = d * half4(int((s0 >> 4u) & 0x0Fu) - 8, int(s0 >> 12u) - 8, int((s1 >> 4u) & 0x0Fu) - 8, int(s1 >> 12u) - 8);\n"
"    }\n"
"}\n"
"\n"
"/* ---- Apple Silicon Split-M M32 x N16 x K64 AMX (9.25 KiB SRAM, 3 TGs/core, 0 inner branches!) ---- */\n"
"kernel void kont_msl_vpt_amx_fp16_k64_gu_m32(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 16u;\n"
"    if (gidx >= p.n_groups || row_base >= p.ffn_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_g = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : (pte.dtype_flags & 0xFFu);\n"
"    uint dt_u = (kVptSpecDtype1 < 255u) ? kVptSpecDtype1 : ((pte.dtype_flags >> 8u) & 0xFFu);\n"
"    uint n_k64 = p.hidden_dim >> 6u;\n"
"    threadgroup float4 x_raw[32 * 9]; threadgroup float4 wg_raw[16 * 9]; threadgroup float4 wu_raw[16 * 9];\n"
"    threadgroup uint tok_sh[32]; threadgroup uint bk_sh[32];\n"
"    threadgroup half *x_sh = (threadgroup half *)x_raw;\n"
"    threadgroup half *wg_sh = (threadgroup half *)wg_raw;\n"
"    threadgroup half *wu_sh = (threadgroup half *)wu_raw;\n"
"    if (tid < 32u) { tok_sh[tid] = (tid < cnt) ? (sorted_tok[base_off + tid] * p.hidden_dim) : 0u; bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u; }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    uint m_off = sg_id * 8u;\n"
"    bool sg_active = (m_off < cnt);\n"
"    simdgroup_matrix<float, 8, 8> ag0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> ag1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> au0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> au1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 3u; uint oct = tid & 7u; uint global_row = row_base + local_row;\n"
"    uint xr0 = tid >> 4u; uint xc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        for (uint s = 0u; s < n_strips; ++s) {\n"
"            uint xr = s * 8u + xr0;\n"
"            float4 xv = (xr < cnt) ? *(const device float4 *)(X_in + tok_sh[xr] + k_off + xc4) : float4(0.0f);\n"
"            *(threadgroup half4 *)(x_sh + xr * 72u + xc4) = half4(xv);\n"
"        }\n"
"        decode_k64_octant_to_half_tg(pte.gate_ptr, dt_g, global_row, p.ffn_dim, kp, n_k64, local_row, oct, wg_sh);\n"
"        decode_k64_octant_to_half_tg(pte.up_ptr,   dt_u, global_row, p.ffn_dim, kp, n_k64, local_row, oct, wu_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        if (sg_active) {\n"
"            #pragma unroll\n"
"            for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"                simdgroup_matrix<half, 8, 8> a, bg0, bg1, bu0, bu1;\n"
"                simdgroup_load(a,   x_sh,  72, ulong2(kk, m_off), false);\n"
"                simdgroup_load(bg0, wg_sh, 72, ulong2(kk, 0u),    true);\n"
"                simdgroup_load(bg1, wg_sh, 72, ulong2(kk, 8u),    true);\n"
"                simdgroup_load(bu0, wu_sh, 72, ulong2(kk, 0u),    true);\n"
"                simdgroup_load(bu1, wu_sh, 72, ulong2(kk, 8u),    true);\n"
"                simdgroup_multiply_accumulate(ag0, a, bg0, ag0);\n"
"                simdgroup_multiply_accumulate(ag1, a, bg1, ag1);\n"
"                simdgroup_multiply_accumulate(au0, a, bu0, au0);\n"
"                simdgroup_multiply_accumulate(au1, a, bu1, au1);\n"
"            }\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *g_out = (threadgroup float *)x_raw;\n"
"    threadgroup float *u_out = g_out + 512u;\n"
"    if (sg_active) {\n"
"        simdgroup_store(ag0, g_out + (sg_id * 2u + 0u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(ag1, g_out + (sg_id * 2u + 1u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(au0, u_out + (sg_id * 2u + 0u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(au1, u_out + (sg_id * 2u + 1u) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    /* Single-pass vectorized float4 epilogue: 128 threads x 4 floats = 512 outputs! */\n"
"    {\n"
"        uint elem = tid << 2u; uint sgi = elem >> 7u; uint tile = (elem >> 6u) & 1u; uint rem = elem & 63u;\n"
"        uint t_idx = sgi * 8u + (rem >> 3u); uint out_row = row_base + tile * 8u + (rem & 7u);\n"
"        if (t_idx < cnt && out_row < p.ffn_dim) {\n"
"            *(device float4 *)(mid + bk_sh[t_idx] * p.ffn_dim + out_row) = apply_moe_act4(*(threadgroup float4 *)(g_out + elem), *(threadgroup float4 *)(u_out + elem), p.act_kind);\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_amx_fp16_k64_dn_m32(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device half                        *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 16u;\n"
"    if (gidx >= p.n_groups || row_base >= p.hidden_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_d = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : ((pte.dtype_flags >> 16u) & 0xFFu);\n"
"    uint n_k64 = p.ffn_dim >> 6u;\n"
"    threadgroup float4 m_raw[32 * 9]; threadgroup float4 wd_raw[16 * 9]; threadgroup uint bk_sh[32];\n"
"    threadgroup half *m_sh = (threadgroup half *)m_raw;\n"
"    threadgroup half *wd_sh = (threadgroup half *)wd_raw;\n"
"    if (tid < 32u) bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u;\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    uint m_off = sg_id * 8u;\n"
"    bool sg_active = (m_off < cnt);\n"
"    simdgroup_matrix<float, 8, 8> a0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> a1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 3u; uint oct = tid & 7u; uint global_row = row_base + local_row;\n"
"    uint mr0 = tid >> 4u; uint mc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        for (uint s = 0u; s < n_strips; ++s) {\n"
"            uint mr = s * 8u + mr0;\n"
"            float4 mv = (mr < cnt) ? *(const device float4 *)(mid + bk_sh[mr] * p.ffn_dim + k_off + mc4) : float4(0.0f);\n"
"            *(threadgroup half4 *)(m_sh + mr * 72u + mc4) = half4(mv);\n"
"        }\n"
"        decode_k64_octant_to_half_tg(pte.down_ptr, dt_d, global_row, p.hidden_dim, kp, n_k64, local_row, oct, wd_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        if (sg_active) {\n"
"            #pragma unroll\n"
"            for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"                simdgroup_matrix<half, 8, 8> a, b0, b1;\n"
"                simdgroup_load(a,  m_sh,  72, ulong2(kk, m_off), false);\n"
"                simdgroup_load(b0, wd_sh, 72, ulong2(kk, 0u),    true);\n"
"                simdgroup_load(b1, wd_sh, 72, ulong2(kk, 8u),    true);\n"
"                simdgroup_multiply_accumulate(a0, a, b0, a0);\n"
"                simdgroup_multiply_accumulate(a1, a, b1, a1);\n"
"            }\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *d_out = (threadgroup float *)m_raw;\n"
"    if (sg_active) {\n"
"        simdgroup_store(a0, d_out + (sg_id * 2u + 0u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(a1, d_out + (sg_id * 2u + 1u) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    /* Single-pass vectorized half4 epilogue: 128 threads x 4 halves = 512 outputs! */\n"
"    {\n"
"        uint elem = tid << 2u; uint sgi = elem >> 7u; uint tile = (elem >> 6u) & 1u; uint rem = elem & 63u;\n"
"        uint t_idx = sgi * 8u + (rem >> 3u); uint out_row = row_base + tile * 8u + (rem & 7u);\n"
"        if (t_idx < cnt && out_row < p.hidden_dim) {\n"
"            *(device half4 *)(out_bk + bk_sh[t_idx] * p.hidden_dim + out_row) = half4(*(threadgroup float4 *)(d_out + elem));\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"/* ---- Apple Silicon Split-M M64 x N16 x K64 AMX (14.0 KiB SRAM, 2 TGs/core, 1 load / 64 toks!) ---- */\n"
"kernel void kont_msl_vpt_amx_fp16_k64_gu_m64(\n"
"    const device kont_gpu_expert_pte_t *vpt        [[buffer(0)]],\n"
"    const device float                 *X_in       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups     [[buffer(2)]],\n"
"    const device uint                  *sorted_tok [[buffer(3)]],\n"
"    const device uint                  *sorted_bk  [[buffer(4)]],\n"
"    device float                       *mid        [[buffer(5)]],\n"
"    constant kont_vpt_moe_params_t     &p          [[buffer(6)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 16u;\n"
"    if (gidx >= p.n_groups || row_base >= p.ffn_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_g = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : (pte.dtype_flags & 0xFFu);\n"
"    uint dt_u = (kVptSpecDtype1 < 255u) ? kVptSpecDtype1 : ((pte.dtype_flags >> 8u) & 0xFFu);\n"
"    uint n_k64 = p.hidden_dim >> 6u;\n"
"    threadgroup float4 x_raw[64 * 9]; threadgroup float4 wg_raw[16 * 9]; threadgroup float4 wu_raw[16 * 9];\n"
"    threadgroup uint tok_sh[64]; threadgroup uint bk_sh[64];\n"
"    threadgroup half *x_sh = (threadgroup half *)x_raw;\n"
"    threadgroup half *wg_sh = (threadgroup half *)wg_raw;\n"
"    threadgroup half *wu_sh = (threadgroup half *)wu_raw;\n"
"    if (tid < 64u) { tok_sh[tid] = (tid < cnt) ? (sorted_tok[base_off + tid] * p.hidden_dim) : 0u; bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u; }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    uint m0 = sg_id * 16u; uint m1 = m0 + 8u;\n"
"    bool s0_act = (m0 < cnt); bool s1_act = (m1 < cnt);\n"
"    simdgroup_matrix<float, 8, 8> ag00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> ag01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> ag10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> ag11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> au00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> au01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> au10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> au11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 3u; uint oct = tid & 7u; uint global_row = row_base + local_row;\n"
"    uint xr0 = tid >> 4u; uint xc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        #pragma unroll\n"
"        for (uint s = 0u; s < 8u; ++s) {\n"
"            uint xr = s * 8u + xr0;\n"
"            float4 xv = (xr < cnt) ? *(const device float4 *)(X_in + tok_sh[xr] + k_off + xc4) : float4(0.0f);\n"
"            *(threadgroup half4 *)(x_sh + xr * 72u + xc4) = half4(xv);\n"
"        }\n"
"        decode_k64_octant_to_half_tg(pte.gate_ptr, dt_g, global_row, p.ffn_dim, kp, n_k64, local_row, oct, wg_sh);\n"
"        decode_k64_octant_to_half_tg(pte.up_ptr,   dt_u, global_row, p.ffn_dim, kp, n_k64, local_row, oct, wu_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        #pragma unroll\n"
"        for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"            simdgroup_matrix<half, 8, 8> a0, a1, bg0, bg1, bu0, bu1;\n"
"            simdgroup_load(a0,  x_sh,  72, ulong2(kk, m0), false);\n"
"            simdgroup_load(a1,  x_sh,  72, ulong2(kk, m1), false);\n"
"            simdgroup_load(bg0, wg_sh, 72, ulong2(kk, 0u), true);\n"
"            simdgroup_load(bg1, wg_sh, 72, ulong2(kk, 8u), true);\n"
"            simdgroup_load(bu0, wu_sh, 72, ulong2(kk, 0u), true);\n"
"            simdgroup_load(bu1, wu_sh, 72, ulong2(kk, 8u), true);\n"
"            simdgroup_multiply_accumulate(ag00, a0, bg0, ag00);\n"
"            simdgroup_multiply_accumulate(ag01, a0, bg1, ag01);\n"
"            simdgroup_multiply_accumulate(ag10, a1, bg0, ag10);\n"
"            simdgroup_multiply_accumulate(ag11, a1, bg1, ag11);\n"
"            simdgroup_multiply_accumulate(au00, a0, bu0, au00);\n"
"            simdgroup_multiply_accumulate(au01, a0, bu1, au01);\n"
"            simdgroup_multiply_accumulate(au10, a1, bu0, au10);\n"
"            simdgroup_multiply_accumulate(au11, a1, bu1, au11);\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *g_out = (threadgroup float *)x_raw;\n"
"    threadgroup float *u_out = g_out + 1024u;\n"
"    if (s0_act) {\n"
"        simdgroup_store(ag00, g_out + (sg_id * 4u + 0u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(ag01, g_out + (sg_id * 4u + 1u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(au00, u_out + (sg_id * 4u + 0u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(au01, u_out + (sg_id * 4u + 1u) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    if (s1_act) {\n"
"        simdgroup_store(ag10, g_out + (sg_id * 4u + 2u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(ag11, g_out + (sg_id * 4u + 3u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(au10, u_out + (sg_id * 4u + 2u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(au11, u_out + (sg_id * 4u + 3u) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    /* 2-pass vectorized float4 epilogue: 2 x 128 threads x 4 floats = 1,024 outputs! */\n"
"    for (uint pass = 0u; pass < 2u; ++pass) {\n"
"        uint elem = (tid + pass * 128u) << 2u; uint sgi = elem >> 8u; uint blk = (elem >> 6u) & 3u; uint rem = elem & 63u;\n"
"        uint t_idx = sgi * 16u + (blk >> 1u) * 8u + (rem >> 3u); uint out_row = row_base + (blk & 1u) * 8u + (rem & 7u);\n"
"        if (t_idx < cnt && out_row < p.ffn_dim) {\n"
"            *(device float4 *)(mid + bk_sh[t_idx] * p.ffn_dim + out_row) = apply_moe_act4(*(threadgroup float4 *)(g_out + elem), *(threadgroup float4 *)(u_out + elem), p.act_kind);\n"
"        }\n"
"    }\n"
"}\n"
"\n"
"kernel void kont_msl_vpt_amx_fp16_k64_dn_m64(\n"
"    const device kont_gpu_expert_pte_t *vpt       [[buffer(0)]],\n"
"    const device float                 *mid       [[buffer(1)]],\n"
"    const device kont_vpt_group_desc_t *groups    [[buffer(2)]],\n"
"    const device uint                  *sorted_bk [[buffer(3)]],\n"
"    device half                        *out_bk    [[buffer(4)]],\n"
"    constant kont_vpt_moe_params_t     &p         [[buffer(5)]],\n"
"    uint2 tgid  [[threadgroup_position_in_grid]],\n"
"    uint  tid   [[thread_index_in_threadgroup]],\n"
"    uint  sg_id [[simdgroup_index_in_threadgroup]])\n"
"{\n"
"    uint gidx = tgid.y; uint row_base = tgid.x * 16u;\n"
"    if (gidx >= p.n_groups || row_base >= p.hidden_dim) return;\n"
"    kont_vpt_group_desc_t grp = groups[gidx];\n"
"    uint cnt = grp.count; uint base_off = grp.offset;\n"
"    kont_gpu_expert_pte_t pte = vpt[p.layer_idx * p.n_experts + grp.expert_id];\n"
"    uint dt_d = (kVptSpecDtype0 < 255u) ? kVptSpecDtype0 : ((pte.dtype_flags >> 16u) & 0xFFu);\n"
"    uint n_k64 = p.ffn_dim >> 6u;\n"
"    threadgroup float4 m_raw[64 * 9]; threadgroup float4 wd_raw[16 * 9]; threadgroup uint bk_sh[64];\n"
"    threadgroup half *m_sh = (threadgroup half *)m_raw;\n"
"    threadgroup half *wd_sh = (threadgroup half *)wd_raw;\n"
"    if (tid < 64u) bk_sh[tid] = (tid < cnt) ? sorted_bk[base_off + tid] : 0u;\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    uint n_strips = (cnt + 7u) >> 3u;\n"
"    uint m0 = sg_id * 16u; uint m1 = m0 + 8u;\n"
"    bool s0_act = (m0 < cnt); bool s1_act = (m1 < cnt);\n"
"    simdgroup_matrix<float, 8, 8> a00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> a01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> a10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    simdgroup_matrix<float, 8, 8> a11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);\n"
"    uint local_row = tid >> 3u; uint oct = tid & 7u; uint global_row = row_base + local_row;\n"
"    uint mr0 = tid >> 4u; uint mc4 = (tid & 15u) << 2u;\n"
"    for (uint kp = 0u; kp < n_k64; ++kp) {\n"
"        uint k_off = kp << 6u;\n"
"        #pragma unroll\n"
"        for (uint s = 0u; s < 8u; ++s) {\n"
"            uint mr = s * 8u + mr0;\n"
"            float4 mv = (mr < cnt) ? *(const device float4 *)(mid + bk_sh[mr] * p.ffn_dim + k_off + mc4) : float4(0.0f);\n"
"            *(threadgroup half4 *)(m_sh + mr * 72u + mc4) = half4(mv);\n"
"        }\n"
"        decode_k64_octant_to_half_tg(pte.down_ptr, dt_d, global_row, p.hidden_dim, kp, n_k64, local_row, oct, wd_sh);\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"        #pragma unroll\n"
"        for (uint kk = 0u; kk < 64u; kk += 8u) {\n"
"            simdgroup_matrix<half, 8, 8> a0, a1, b0, b1;\n"
"            simdgroup_load(a0, m_sh,  72, ulong2(kk, m0), false);\n"
"            simdgroup_load(a1, m_sh,  72, ulong2(kk, m1), false);\n"
"            simdgroup_load(b0, wd_sh, 72, ulong2(kk, 0u), true);\n"
"            simdgroup_load(b1, wd_sh, 72, ulong2(kk, 8u), true);\n"
"            simdgroup_multiply_accumulate(a00, a0, b0, a00);\n"
"            simdgroup_multiply_accumulate(a01, a0, b1, a01);\n"
"            simdgroup_multiply_accumulate(a10, a1, b0, a10);\n"
"            simdgroup_multiply_accumulate(a11, a1, b1, a11);\n"
"        }\n"
"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    }\n"
"    threadgroup float *d_out = (threadgroup float *)m_raw;\n"
"    if (s0_act) {\n"
"        simdgroup_store(a00, d_out + (sg_id * 4u + 0u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(a01, d_out + (sg_id * 4u + 1u) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    if (s1_act) {\n"
"        simdgroup_store(a10, d_out + (sg_id * 4u + 2u) * 64u, 8, ulong2(0, 0), false);\n"
"        simdgroup_store(a11, d_out + (sg_id * 4u + 3u) * 64u, 8, ulong2(0, 0), false);\n"
"    }\n"
"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
"    /* 2-pass vectorized half4 epilogue: 2 x 128 threads x 4 halves = 1,024 outputs! */\n"
"    for (uint pass = 0u; pass < 2u; ++pass) {\n"
"        uint elem = (tid + pass * 128u) << 2u; uint sgi = elem >> 8u; uint blk = (elem >> 6u) & 3u; uint rem = elem & 63u;\n"
"        uint t_idx = sgi * 16u + (blk >> 1u) * 8u + (rem >> 3u); uint out_row = row_base + (blk & 1u) * 8u + (rem & 7u);\n"
"        if (t_idx < cnt && out_row < p.hidden_dim) {\n"
"            *(device half4 *)(out_bk + bk_sh[t_idx] * p.hidden_dim + out_row) = half4(*(threadgroup float4 *)(d_out + elem));\n"
"        }\n"
"    }\n"
"}\n";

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
        id<MTLLibrary> lib = [dev newLibraryWithSource:kKontMetalVptQ4MoeMSL options:opts error:&err];
        if (!lib) return -2;

        id<MTLFunction> fn_gu     = [lib newFunctionWithName:@"kont_msl_vpt_q4_gate_up_coalesced"];
        id<MTLFunction> fn_dn     = [lib newFunctionWithName:@"kont_msl_vpt_q4_down_coalesced"];
        id<MTLFunction> fn_m8_gu  = [lib newFunctionWithName:@"kont_msl_vpt_amx_gate_up_m8"];
        id<MTLFunction> fn_m8_dn  = [lib newFunctionWithName:@"kont_msl_vpt_amx_down_m8"];
        id<MTLFunction> fn_amx_gu      = [lib newFunctionWithName:@"kont_msl_vpt_amx_gate_up_mixed"];
        id<MTLFunction> fn_amx_dn      = [lib newFunctionWithName:@"kont_msl_vpt_amx_down_mixed"];
        id<MTLFunction> fn_red         = [lib newFunctionWithName:@"kont_msl_vpt_canonical_reduce"];
        id<MTLFunction> fn_red_v4      = [lib newFunctionWithName:@"kont_msl_vpt_canonical_reduce_vec4"];
        if (!fn_gu || !fn_dn || !fn_m8_gu || !fn_m8_dn || !fn_amx_gu || !fn_amx_dn ||
            !fn_red || !fn_red_v4) return -3;

        id<MTLComputePipelineState> pso_gu          = [dev newComputePipelineStateWithFunction:fn_gu error:&err];
        id<MTLComputePipelineState> pso_dn          = [dev newComputePipelineStateWithFunction:fn_dn error:&err];
        id<MTLComputePipelineState> pso_m8_gu       = [dev newComputePipelineStateWithFunction:fn_m8_gu error:&err];
        id<MTLComputePipelineState> pso_m8_dn       = [dev newComputePipelineStateWithFunction:fn_m8_dn error:&err];
        id<MTLComputePipelineState> pso_amx_gu      = [dev newComputePipelineStateWithFunction:fn_amx_gu error:&err];
        id<MTLComputePipelineState> pso_amx_dn      = [dev newComputePipelineStateWithFunction:fn_amx_dn error:&err];
        id<MTLComputePipelineState> pso_red         = [dev newComputePipelineStateWithFunction:fn_red error:&err];
        id<MTLComputePipelineState> pso_red_v4      = [dev newComputePipelineStateWithFunction:fn_red_v4 error:&err];
        if (!pso_gu || !pso_dn || !pso_m8_gu || !pso_m8_dn || !pso_amx_gu || !pso_amx_dn ||
            !pso_red || !pso_red_v4) return -4;

        kont_metal_vpt_moe_ctx_t *ctx = (kont_metal_vpt_moe_ctx_t *)calloc(1u, sizeof(*ctx));
        if (!ctx) return -5;
        ctx->device = dev;
        ctx->vpt = vpt;
        ctx->bank_count = bank_count;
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
            if (!fg8 || !fg16 || !fg32 || !fg64 || !fd8 || !fd16 || !fd32 || !fd64) {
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
            if (!ctx->pso_amx_fp16_k64_gu_m8[s] || !ctx->pso_amx_fp16_k64_gu_m16[s] ||
                !ctx->pso_amx_fp16_k64_gu_m32[s] || !ctx->pso_amx_fp16_k64_gu_m64[s] ||
                !ctx->pso_amx_fp16_k64_dn_m8[s] || !ctx->pso_amx_fp16_k64_dn_m16[s] ||
                !ctx->pso_amx_fp16_k64_dn_m32[s] || !ctx->pso_amx_fp16_k64_dn_m64[s]) {
                kont_metal_vpt_moe_destroy(ctx); return -4;
            }
        }

        ctx->buf_groups     = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
        ctx->buf_sorted_tok = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
        ctx->buf_sorted_bk  = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
        if (!ctx->buf_groups || !ctx->buf_sorted_tok || !ctx->buf_sorted_bk) {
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
        }
        ctx->pso_canonical_reduce = nil;
        ctx->pso_canonical_reduce_vec4 = nil;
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

static int vpt_dispatch_internal(kont_metal_vpt_moe_ctx_t *ctx,
                                 void *mtl_command_queue_opaque,
                                 uint32_t layer_idx,
                                 uint32_t batch_tokens,
                                 uint32_t top_k,
                                 uint32_t hidden_dim,
                                 uint32_t ffn_dim,
                                 uint32_t act_kind,
                                 int use_apple_amx_mixed,
                                 void *buf_x_opaque,
                                 void *buf_expert_ids_opaque,
                                 void *buf_expert_weights_opaque,
                                 void *buf_mid_opaque,
                                 void *buf_y_opaque,
                                 uint64_t gpu_dispatch_epoch,
                                 double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_opaque ||
        !buf_expert_ids_opaque || !buf_expert_weights_opaque ||
        !buf_mid_opaque || !buf_y_opaque) return -1;
    if (batch_tokens == 0u || top_k == 0u || (hidden_dim & 31u) != 0u || (ffn_dim & 31u) != 0u) return -1;

    const uint32_t pareto_cap = kont_apple_vpt_amx_select_group_cap(batch_tokens);
    const int use_fp16_k64 = (use_apple_amx_mixed &&
                              kont_apple_vpt_amx_fp16_k64_ok(pareto_cap, hidden_dim, ffn_dim,
                                                             KONT_APPLE_AMX_MAX_SG_PER_TG)) ? 1 : 0;
    const int use_m32 = (use_apple_amx_mixed && batch_tokens > 16u) ? 1 : 0;
    uint32_t max_grp = use_apple_amx_mixed
                       ? (use_fp16_k64 ? pareto_cap
                                       : (use_m32 ? KONT_APPLE_AMX_WAVE_GROUP_MAX : KONT_APPLE_AMX_TILE_M))
                       : KONT_VPT_MAX_GROUP_TOKS;
    if (use_apple_amx_mixed &&
        !kont_apple_vpt_amx_tile_ok(KONT_APPLE_AMX_TILE_M, hidden_dim, ffn_dim, KONT_APPLE_AMX_MAX_SG_PER_TG)) {
        return -1;
    }

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;

    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bx   = (__bridge id<MTLBuffer>)buf_x_opaque;
        id<MTLBuffer> bids = (__bridge id<MTLBuffer>)buf_expert_ids_opaque;
        id<MTLBuffer> bwts = (__bridge id<MTLBuffer>)buf_expert_weights_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> by   = (__bridge id<MTLBuffer>)buf_y_opaque;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        size_t need_out_bk = (size_t)batch_tokens * (size_t)top_k * (size_t)hidden_dim * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) {
            ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!ctx->buf_out_bk) return -5;
            ctx->out_bk_cap = need_out_bk;
        }

        kont_vpt_group_desc_t *grp_ptr = (kont_vpt_group_desc_t *)ctx->buf_groups.contents;
        uint32_t n_groups = vpt_build_coalesced_groups(
            (const uint32_t *)bids.contents,
            batch_tokens, top_k, st.n_experts, max_grp,
            grp_ptr,
            (uint32_t *)ctx->buf_sorted_tok.contents,
            (uint32_t *)ctx->buf_sorted_bk.contents);
        if (n_groups == 0u) return -6;

        /* Build exact wave-scoped stratum bitmask & specialized dtype slot fail-closed. */
        uint64_t wave_strata_mask = 0ULL;
        uint32_t gu_dt_mask = 0u, dn_dt_mask = 0u;
        for (uint32_t g = 0u; g < n_groups; ++g) {
            uint64_t pte_idx = 0ULL;
            if (!kont_gpu_vpt_index(layer_idx, grp_ptr[g].expert_id, st.n_layers, st.n_experts, &pte_idx)) {
                return -7;
            }
            const kont_gpu_expert_pte_t *pe = &ptes[pte_idx];
            if (use_apple_amx_mixed && !kont_gpu_vpt_pte_dtype_covers(pe, hidden_dim, ffn_dim)) {
                return -7;
            }
            uint32_t dtg = pe->dtype_flags & 0xFFu;
            uint32_t dtu = (pe->dtype_flags >> 8u) & 0xFFu;
            uint32_t dtd = (pe->dtype_flags >> 16u) & 0xFFu;
            gu_dt_mask |= (dtg == dtu && dtg < 4u) ? (1u << dtg) : (1u << 7u);
            dn_dt_mask |= (dtd < 4u) ? (1u << dtd) : (1u << 7u);
            uint32_t gs = 0u, us = 0u, ds = 0u;
            kont_gpu_vpt_pte_strata(pe, &gs, &us, &ds);
            if (gs < 64u) wave_strata_mask |= (1ULL << gs);
            if (us < 64u) wave_strata_mask |= (1ULL << us);
            if (ds < 64u) wave_strata_mask |= (1ULL << ds);
        }
        uint32_t gu_slot = (gu_dt_mask == 1u) ? 1u : (gu_dt_mask == 2u) ? 2u : (gu_dt_mask == 4u) ? 3u : (gu_dt_mask == 8u) ? 4u : 0u;
        uint32_t dn_slot = (dn_dt_mask == 1u) ? 1u : (dn_dt_mask == 2u) ? 2u : (dn_dt_mask == 4u) ? 3u : (dn_dt_mask == 8u) ? 4u : 0u;

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA];
        uint32_t n_strata = 0u;
        if (kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, wave_strata_mask, raw_strata,
                                                      KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 ||
            n_strata == 0u) {
            return -3;
        }

        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) {
            res_list[i] = (__bridge id<MTLResource>)raw_strata[i];
        }

        kont_vpt_moe_params_t params = {
            layer_idx, st.n_experts, batch_tokens, top_k, hidden_dim, ffn_dim, act_kind, n_groups
        };

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        if (use_apple_amx_mixed) {
            uint32_t tg_rows = use_fp16_k64 ? kont_apple_vpt_amx_fp16_k64_tg_rows(pareto_cap) : 32u;
            id<MTLComputePipelineState> pso_gu_sel = use_fp16_k64
                ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_gu_m8[gu_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_gu_m16[gu_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_gu_m32[gu_slot]
                                                                   : ctx->pso_amx_fp16_k64_gu_m64[gu_slot])
                : (use_m32 ? ctx->pso_amx_gate_up_mixed : ctx->pso_amx_gate_up_m8);
            id<MTLComputePipelineState> pso_dn_sel = use_fp16_k64
                ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_dn_m8[dn_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_dn_m16[dn_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_dn_m32[dn_slot]
                                                                   : ctx->pso_amx_fp16_k64_dn_m64[dn_slot])
                : (use_m32 ? ctx->pso_amx_down_mixed : ctx->pso_amx_down_m8);

            [enc setComputePipelineState:pso_gu_sel];
            [enc setBuffer:bvpt                offset:0 atIndex:0];
            [enc setBuffer:bx                  offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:4];
            [enc setBuffer:bmid                offset:0 atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            uint32_t tg_x_gu = (ffn_dim + tg_rows - 1u) / tg_rows;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:pso_dn_sel];
            [enc setBuffer:bvpt               offset:0 atIndex:0];
            [enc setBuffer:bmid               offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            uint32_t tg_x_dn = (hidden_dim + tg_rows - 1u) / tg_rows;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:ctx->pso_gate_up_coalesced];
            [enc setBuffer:bvpt                offset:0 atIndex:0];
            [enc setBuffer:bx                  offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:4];
            [enc setBuffer:bmid                offset:0 atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            uint32_t tg_x_gu = (ffn_dim + 3u) / 4u;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:ctx->pso_down_coalesced];
            [enc setBuffer:bvpt               offset:0 atIndex:0];
            [enc setBuffer:bmid               offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            uint32_t tg_x_dn = (hidden_dim + 3u) / 4u;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }

        if (use_fp16_k64) {
            [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
            [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0];
            [enc setBuffer:bwts            offset:0 atIndex:1];
            [enc setBuffer:by              offset:0 atIndex:2];
            [enc setBytes:&params length:sizeof(params) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        } else {
            [enc setComputePipelineState:ctx->pso_canonical_reduce];
            [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0];
            [enc setBuffer:bwts            offset:0 atIndex:1];
            [enc setBuffer:by              offset:0 atIndex:2];
            [enc setBytes:&params length:sizeof(params) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim, batch_tokens, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        if (out_gpu_ms) {
            *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

int kont_metal_vpt_moe_dispatch_q4_0(kont_metal_vpt_moe_ctx_t *ctx,
                                     void *mtl_command_queue_opaque,
                                     uint32_t layer_idx,
                                     uint32_t batch_tokens,
                                     uint32_t top_k,
                                     uint32_t hidden_dim,
                                     uint32_t ffn_dim,
                                     uint32_t act_kind,
                                     void *buf_x_opaque,
                                     void *buf_expert_ids_opaque,
                                     void *buf_expert_weights_opaque,
                                     void *buf_mid_opaque,
                                     void *buf_y_opaque,
                                     uint64_t gpu_dispatch_epoch,
                                     double *out_gpu_ms) {
    return vpt_dispatch_internal(ctx, mtl_command_queue_opaque, layer_idx,
                                 batch_tokens, top_k, hidden_dim, ffn_dim,
                                 act_kind, 0,
                                 buf_x_opaque, buf_expert_ids_opaque,
                                 buf_expert_weights_opaque, buf_mid_opaque,
                                 buf_y_opaque, gpu_dispatch_epoch, out_gpu_ms);
}

int kont_metal_vpt_moe_dispatch_mixed_amx(kont_metal_vpt_moe_ctx_t *ctx,
                                          void *mtl_command_queue_opaque,
                                          uint32_t layer_idx,
                                          uint32_t batch_tokens,
                                          uint32_t top_k,
                                          uint32_t hidden_dim,
                                          uint32_t ffn_dim,
                                          uint32_t act_kind,
                                          void *buf_x_opaque,
                                          void *buf_expert_ids_opaque,
                                          void *buf_expert_weights_opaque,
                                          void *buf_mid_opaque,
                                          void *buf_y_opaque,
                                          uint64_t gpu_dispatch_epoch,
                                          double *out_gpu_ms) {
    return vpt_dispatch_internal(ctx, mtl_command_queue_opaque, layer_idx,
                                 batch_tokens, top_k, hidden_dim, ffn_dim,
                                 act_kind, 1,
                                 buf_x_opaque, buf_expert_ids_opaque,
                                 buf_expert_weights_opaque, buf_mid_opaque,
                                 buf_y_opaque, gpu_dispatch_epoch, out_gpu_ms);
}

int kont_metal_vpt_moe_dispatch_multilayer_amx(kont_metal_vpt_moe_ctx_t *ctx,
                                               void *mtl_command_queue_opaque,
                                               uint32_t layer_start,
                                               uint32_t layer_count,
                                               uint32_t batch_tokens,
                                               uint32_t top_k,
                                               uint32_t hidden_dim,
                                               uint32_t ffn_dim,
                                               uint32_t act_kind,
                                               void *buf_x_ping_opaque,
                                               void *buf_y_pong_opaque,
                                               void *buf_ids_all_layers_opaque,
                                               void *buf_wts_all_layers_opaque,
                                               void *buf_mid_opaque,
                                               uint64_t gpu_dispatch_epoch,
                                               double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_ping_opaque || !buf_y_pong_opaque ||
        !buf_ids_all_layers_opaque || !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;
    if (batch_tokens == 0u || top_k == 0u) return -1;
    if (!kont_apple_vpt_amx_tile_ok(KONT_APPLE_AMX_TILE_M, hidden_dim, ffn_dim,
                                    KONT_APPLE_AMX_MAX_SG_PER_TG)) return -1;

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;

    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -1;

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q  = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping    = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong    = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid     = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bvpt     = ctx->bank_bufs[active_bank];

        size_t need_out_bk = (size_t)batch_tokens * (size_t)top_k * (size_t)hidden_dim * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) {
            ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!ctx->buf_out_bk) return -5;
            ctx->out_bk_cap = need_out_bk;
        }

        const uint32_t pairs = batch_tokens * top_k;
        const uint32_t *all_ids = (const uint32_t *)bids_all.contents;
        kont_vpt_group_desc_t *all_grps = (kont_vpt_group_desc_t *)ctx->buf_groups.contents;
        uint32_t *all_stok = (uint32_t *)ctx->buf_sorted_tok.contents;
        uint32_t *all_sbk  = (uint32_t *)ctx->buf_sorted_bk.contents;

        uint32_t layer_ngroups[KONT_VPT_MAX_PIPE_LAYERS];
        uint64_t union_strata_mask = 0ULL;
        uint32_t gu_dt_mask = 0u, dn_dt_mask = 0u;

        const uint32_t pareto_cap = kont_apple_vpt_amx_select_group_cap(batch_tokens);
        const int use_fp16_k64 = kont_apple_vpt_amx_fp16_k64_ok(pareto_cap, hidden_dim, ffn_dim,
                                                                KONT_APPLE_AMX_MAX_SG_PER_TG);
        const int use_m32 = (batch_tokens > 16u) ? 1 : 0;
        const uint32_t amx_grp_max = use_fp16_k64 ? pareto_cap
                                                  : (use_m32 ? KONT_APPLE_AMX_WAVE_GROUP_MAX : KONT_APPLE_AMX_TILE_M);
        const uint32_t tg_rows = use_fp16_k64 ? kont_apple_vpt_amx_fp16_k64_tg_rows(pareto_cap) : 32u;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            uint32_t layer = layer_start + li;
            kont_vpt_group_desc_t *lgrps = all_grps + (size_t)li * KONT_VPT_MAX_WAVE_GROUPS;
            uint32_t *lstok = all_stok + (size_t)li * KONT_VPT_MAX_WAVE_PAIRS;
            uint32_t *lsbk  = all_sbk  + (size_t)li * KONT_VPT_MAX_WAVE_PAIRS;
            uint32_t ng = vpt_build_coalesced_groups(
                all_ids + (size_t)li * pairs,
                batch_tokens, top_k, st.n_experts, amx_grp_max,
                lgrps, lstok, lsbk);
            if (ng == 0u) return -6;
            layer_ngroups[li] = ng;

            for (uint32_t g = 0u; g < ng; ++g) {
                uint64_t pte_idx = 0ULL;
                if (!kont_gpu_vpt_index(layer, lgrps[g].expert_id, st.n_layers, st.n_experts, &pte_idx)) return -7;
                const kont_gpu_expert_pte_t *pe = &ptes[pte_idx];
                if (!kont_gpu_vpt_pte_dtype_covers(pe, hidden_dim, ffn_dim)) return -7;
                uint32_t dtg = pe->dtype_flags & 0xFFu;
                uint32_t dtu = (pe->dtype_flags >> 8u) & 0xFFu;
                uint32_t dtd = (pe->dtype_flags >> 16u) & 0xFFu;
                gu_dt_mask |= (dtg == dtu && dtg < 4u) ? (1u << dtg) : (1u << 7u);
                dn_dt_mask |= (dtd < 4u) ? (1u << dtd) : (1u << 7u);
                uint32_t gs = 0u, us = 0u, ds = 0u;
                kont_gpu_vpt_pte_strata(pe, &gs, &us, &ds);
                if (gs < 64u) union_strata_mask |= (1ULL << gs);
                if (us < 64u) union_strata_mask |= (1ULL << us);
                if (ds < 64u) union_strata_mask |= (1ULL << ds);
            }
        }
        uint32_t gu_slot = (gu_dt_mask == 1u) ? 1u : (gu_dt_mask == 2u) ? 2u : (gu_dt_mask == 4u) ? 3u : (gu_dt_mask == 8u) ? 4u : 0u;
        uint32_t dn_slot = (dn_dt_mask == 1u) ? 1u : (dn_dt_mask == 2u) ? 2u : (dn_dt_mask == 4u) ? 3u : (dn_dt_mask == 8u) ? 4u : 0u;
        id<MTLComputePipelineState> pso_gu_sel = use_fp16_k64
            ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_gu_m8[gu_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_gu_m16[gu_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_gu_m32[gu_slot]
                                                               : ctx->pso_amx_fp16_k64_gu_m64[gu_slot])
            : (use_m32 ? ctx->pso_amx_gate_up_mixed : ctx->pso_amx_gate_up_m8);
        id<MTLComputePipelineState> pso_dn_sel = use_fp16_k64
            ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_dn_m8[dn_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_dn_m16[dn_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_dn_m32[dn_slot]
                                                               : ctx->pso_amx_fp16_k64_dn_m64[dn_slot])
            : (use_m32 ? ctx->pso_amx_down_mixed : ctx->pso_amx_down_m8);

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA];
        uint32_t n_strata = 0u;
        if (kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, union_strata_mask, raw_strata,
                                                      KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 ||
            n_strata == 0u) {
            return -3;
        }
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) {
            res_list[i] = (__bridge id<MTLResource>)raw_strata[i];
        }

        /* ONE single command buffer & ONE compute encoder for ALL `layer_count` layers! */
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        uint32_t tg_x_gu = (ffn_dim + tg_rows - 1u) / tg_rows;
        uint32_t tg_x_dn = (hidden_dim + tg_rows - 1u) / tg_rows;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger grp_byte_off  = (NSUInteger)li * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger pair_byte_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger wts_byte_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);

            kont_vpt_moe_params_t params = {
                layer_start + li, st.n_experts, batch_tokens, top_k,
                hidden_dim, ffn_dim, act_kind, layer_ngroups[li]
            };

            [enc setComputePipelineState:pso_gu_sel];
            [enc setBuffer:bvpt                offset:0             atIndex:0];
            [enc setBuffer:cur_in              offset:0             atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:grp_byte_off  atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:pair_byte_off atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:pair_byte_off atIndex:4];
            [enc setBuffer:bmid                offset:0             atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, layer_ngroups[li], 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:pso_dn_sel];
            [enc setBuffer:bvpt               offset:0             atIndex:0];
            [enc setBuffer:bmid               offset:0             atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:grp_byte_off  atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:pair_byte_off atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0             atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, layer_ngroups[li], 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            if (use_fp16_k64) {
                [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
                [enc setBuffer:ctx->buf_out_bk offset:0            atIndex:0];
                [enc setBuffer:bwts_all        offset:wts_byte_off atIndex:1];
                [enc setBuffer:cur_out         offset:0            atIndex:2];
                [enc setBytes:&params length:sizeof(params) atIndex:3];
                [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            } else {
                [enc setComputePipelineState:ctx->pso_canonical_reduce];
                [enc setBuffer:ctx->buf_out_bk offset:0            atIndex:0];
                [enc setBuffer:bwts_all        offset:wts_byte_off atIndex:1];
                [enc setBuffer:cur_out         offset:0            atIndex:2];
                [enc setBytes:&params length:sizeof(params) atIndex:3];
                [enc dispatchThreads:MTLSizeMake(hidden_dim, batch_tokens, 1)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            }
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        if (out_gpu_ms) {
            *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

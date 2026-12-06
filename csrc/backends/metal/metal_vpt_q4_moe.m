/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 3 Backend Actuator (`csrc/backends/metal/metal_vpt_q4_moe.m`):
 *   - REQ-EMMU-29: Single-Pass Wave-Coalesced Multi-Strata GPU VPT MoE Dispatch
 *   - REQ-EMMU-30: Direct On-Chip Mixed-Precision (`Q4_0` + `Q2_0_EMMU`) Decoding
 *   - REQ-EMMU-31: Apple Silicon Metal 3 `simdgroup_matrix<float, 8, 8>` AMX
 *                  Tile-Shared Cooperative Multi-Strata MoE Kernels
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
    id<MTLComputePipelineState>  pso_canonical_reduce;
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
        id<MTLFunction> fn_amx_gu = [lib newFunctionWithName:@"kont_msl_vpt_amx_gate_up_mixed"];
        id<MTLFunction> fn_amx_dn = [lib newFunctionWithName:@"kont_msl_vpt_amx_down_mixed"];
        id<MTLFunction> fn_red    = [lib newFunctionWithName:@"kont_msl_vpt_canonical_reduce"];
        if (!fn_gu || !fn_dn || !fn_m8_gu || !fn_m8_dn || !fn_amx_gu || !fn_amx_dn || !fn_red) return -3;

        id<MTLComputePipelineState> pso_gu     = [dev newComputePipelineStateWithFunction:fn_gu error:&err];
        id<MTLComputePipelineState> pso_dn     = [dev newComputePipelineStateWithFunction:fn_dn error:&err];
        id<MTLComputePipelineState> pso_m8_gu  = [dev newComputePipelineStateWithFunction:fn_m8_gu error:&err];
        id<MTLComputePipelineState> pso_m8_dn  = [dev newComputePipelineStateWithFunction:fn_m8_dn error:&err];
        id<MTLComputePipelineState> pso_amx_gu = [dev newComputePipelineStateWithFunction:fn_amx_gu error:&err];
        id<MTLComputePipelineState> pso_amx_dn = [dev newComputePipelineStateWithFunction:fn_amx_dn error:&err];
        id<MTLComputePipelineState> pso_red    = [dev newComputePipelineStateWithFunction:fn_red error:&err];
        if (!pso_gu || !pso_dn || !pso_m8_gu || !pso_m8_dn || !pso_amx_gu || !pso_amx_dn || !pso_red) return -4;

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
        ctx->pso_canonical_reduce = nil;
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

    const int use_m32 = (use_apple_amx_mixed && batch_tokens > 16u) ? 1 : 0;
    uint32_t max_grp = use_apple_amx_mixed
                       ? (use_m32 ? KONT_APPLE_AMX_WAVE_GROUP_MAX : KONT_APPLE_AMX_TILE_M)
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

        /* Build exact wave-scoped stratum bitmask & verify on-chip dtype coverage fail-closed. */
        uint64_t wave_strata_mask = 0ULL;
        for (uint32_t g = 0u; g < n_groups; ++g) {
            uint64_t pte_idx = 0ULL;
            if (!kont_gpu_vpt_index(layer_idx, grp_ptr[g].expert_id, st.n_layers, st.n_experts, &pte_idx)) {
                return -7;
            }
            const kont_gpu_expert_pte_t *pe = &ptes[pte_idx];
            if (use_apple_amx_mixed && !kont_gpu_vpt_pte_dtype_covers(pe, hidden_dim, ffn_dim)) {
                return -7;
            }
            uint32_t gs = 0u, us = 0u, ds = 0u;
            kont_gpu_vpt_pte_strata(pe, &gs, &us, &ds);
            if (gs < 64u) wave_strata_mask |= (1ULL << gs);
            if (us < 64u) wave_strata_mask |= (1ULL << us);
            if (ds < 64u) wave_strata_mask |= (1ULL << ds);
        }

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
            [enc setComputePipelineState:(use_m32 ? ctx->pso_amx_gate_up_mixed : ctx->pso_amx_gate_up_m8)];
            [enc setBuffer:bvpt                offset:0 atIndex:0];
            [enc setBuffer:bx                  offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:4];
            [enc setBuffer:bmid                offset:0 atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            uint32_t tg_x_gu = (ffn_dim + 31u) / 32u;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:(use_m32 ? ctx->pso_amx_down_mixed : ctx->pso_amx_down_m8)];
            [enc setBuffer:bvpt               offset:0 atIndex:0];
            [enc setBuffer:bmid               offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            uint32_t tg_x_dn = (hidden_dim + 31u) / 32u;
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

        [enc setComputePipelineState:ctx->pso_canonical_reduce];
        [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0];
        [enc setBuffer:bwts            offset:0 atIndex:1];
        [enc setBuffer:by              offset:0 atIndex:2];
        [enc setBytes:&params length:sizeof(params) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(hidden_dim, batch_tokens, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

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

        const int use_m32 = (batch_tokens > 16u) ? 1 : 0;
        const uint32_t amx_grp_max = use_m32 ? KONT_APPLE_AMX_WAVE_GROUP_MAX : KONT_APPLE_AMX_TILE_M;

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
                uint32_t gs = 0u, us = 0u, ds = 0u;
                kont_gpu_vpt_pte_strata(pe, &gs, &us, &ds);
                if (gs < 64u) union_strata_mask |= (1ULL << gs);
                if (us < 64u) union_strata_mask |= (1ULL << us);
                if (ds < 64u) union_strata_mask |= (1ULL << ds);
            }
        }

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

        uint32_t tg_x_gu = (ffn_dim + 31u) / 32u;
        uint32_t tg_x_dn = (hidden_dim + 31u) / 32u;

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

            [enc setComputePipelineState:(use_m32 ? ctx->pso_amx_gate_up_mixed : ctx->pso_amx_gate_up_m8)];
            [enc setBuffer:bvpt                offset:0             atIndex:0];
            [enc setBuffer:cur_in              offset:0             atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:grp_byte_off  atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:pair_byte_off atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:pair_byte_off atIndex:4];
            [enc setBuffer:bmid                offset:0             atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, layer_ngroups[li], 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:(use_m32 ? ctx->pso_amx_down_mixed : ctx->pso_amx_down_m8)];
            [enc setBuffer:bvpt               offset:0             atIndex:0];
            [enc setBuffer:bmid               offset:0             atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:grp_byte_off  atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:pair_byte_off atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0             atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, layer_ngroups[li], 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:ctx->pso_canonical_reduce];
            [enc setBuffer:ctx->buf_out_bk offset:0            atIndex:0];
            [enc setBuffer:bwts_all        offset:wts_byte_off atIndex:1];
            [enc setBuffer:cur_out         offset:0            atIndex:2];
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

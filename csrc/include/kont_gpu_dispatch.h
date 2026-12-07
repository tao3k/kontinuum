/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * 6-Backend-Agnostic Blind GPU Dispatch Tape POD ABI (`ADR-0158`, `policy_bits == 0`).
 *
 * Replaces thick per-backend opcode switch encoders (such as the deleted 641-line
 * `csrc/backends/metal/metal_graph_op_encode.m`). ALL kernel selection (gemv_b1 vs
 * mv4 vs mv8 vs amx vs shortlist LM-head), tile cutoffs, grid/block sizing, buffer
 * bindings, and immediate constants live strictly in pure Gerbil Scheme
 * (`runtime/decode/graph-dispatch-encoder.ss`), parameterized by
 * `AcceleratorProfileContract` JSON across:
 *   Metal | CUDA | ROCm | Ascend CANN | Vulkan | CPU SIMD.
 *
 * Each hardware sidecar contains ONLY a stateless ~40-line blind replay loop over
 * packed 256-byte `kont_gpu_dispatch_t` records — zero opcodes, zero model knowledge,
 * zero policy branches (`policy_bits == 0`).
 */
#ifndef KONT_GPU_DISPATCH_H
#define KONT_GPU_DISPATCH_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Blind command kinds (no model/ML opcodes!). */
#define KONT_GPU_DISP_TG        0u /* 3D threadgroup/block grid launch */
#define KONT_GPU_DISP_THREADS   1u /* 3D total-thread launch */
#define KONT_GPU_DISP_INDIRECT  2u /* GPU-indirect threadgroup launch */
#define KONT_GPU_DISP_BLIT_COPY 3u /* GPU buffer-to-buffer copy */
#define KONT_GPU_DISP_SNAP_REC  4u /* In-band recurrent ring snapshot (ADR-0094) */

/* High 4-bit buffer handle namespace tags (lower 28 bits = index). */
#define KONT_GPU_BUF_TAG_MASK   0xF0000000u
#define KONT_GPU_BUF_IDX_MASK   0x0FFFFFFFu
#define KONT_GPU_BUF_SCRATCH    0x00000000u /* graph scratch/KV buffer idx (0x0FFFFFFF = dummy) */
#define KONT_GPU_BUF_WEIGHT     0x10000000u /* zero-copy weight ref idx (store chunk + base off) */
#define KONT_GPU_BUF_SPECIAL    0x20000000u /* 0=toks, 1=plan, 2=moe_buckets, 3=moe_tmp, 4=dummy */
#define KONT_GPU_BUF_REC_QKV    0x30000000u /* recurrent GDN QKV snapshot buffer idx */
#define KONT_GPU_BUF_REC_BA     0x40000000u /* recurrent GDN BA snapshot buffer idx */
#define KONT_GPU_BUF_REC_PLE    0x50000000u /* recurrent PLE snapshot: 0=h4, 1=k, 2=v */

#define KONT_GPU_SPEC_TOKS      0u
#define KONT_GPU_SPEC_PLAN      1u
#define KONT_GPU_SPEC_BUCKETS   2u
#define KONT_GPU_SPEC_MOE_TMP   3u
#define KONT_GPU_SPEC_DUMMY     4u

#define KONT_GPU_DISP_MAX_BUFS  12u
#define KONT_GPU_DISP_MAX_IMMS  8u
#define KONT_GPU_DISP_IMM_BYTES 64u
#define KONT_GPU_DISP_BYTES     256u
#define KONT_GPU_MAX_DYN_PSOS   512u

/* Exact 256-byte little-endian POD dispatch descriptor (stride = idx << 8).
 * For KONT_GPU_DISP_BLIT_COPY:
 *   buf_ids[0]=src, buf_off[0]=src_off, buf_ids[1]=dst, buf_off[1]=dst_off,
 *   grid[0]=size_bytes (clamped to min(src.len, dst.len) by sidecar). */
typedef struct kont_gpu_dispatch {
    uint32_t kind;                            /*   0..3   */
    uint32_t pso_id;                          /*   4..7   */
    uint32_t grid[3];                         /*   8..19  */
    uint32_t block[3];                        /*  20..31  */
    uint32_t indir_buf;                       /*  32..35  */
    uint32_t indir_off;                       /*  36..39  */
    uint8_t  n_bufs;                          /*  40      */
    uint8_t  n_imms;                          /*  41      */
    uint8_t  flags;                           /*  42      */
    uint8_t  _pad;                            /*  43      */
    uint32_t buf_ids[KONT_GPU_DISP_MAX_BUFS]; /*  44..91  */
    uint32_t buf_off[KONT_GPU_DISP_MAX_BUFS]; /*  92..139 */
    uint8_t  buf_slot[KONT_GPU_DISP_MAX_BUFS];/* 140..151 */
    uint8_t  imm_slot[KONT_GPU_DISP_MAX_IMMS];/* 152..159 */
    uint8_t  imm_off[KONT_GPU_DISP_MAX_IMMS]; /* 160..167 */
    uint8_t  imm_len[KONT_GPU_DISP_MAX_IMMS]; /* 168..175 */
    uint8_t  imm_data[KONT_GPU_DISP_IMM_BYTES];/* 176..239 */
    uint32_t reserved[4];                     /* 240..255 */
} kont_gpu_dispatch_t;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(kont_gpu_dispatch_t) == KONT_GPU_DISP_BYTES,
               "kont_gpu_dispatch_t must be exactly 256 bytes");
#endif

/* Pure Scheme op-metadata readback layout: 40 uint32 slots = 160 bytes.
 *   [0]      = kind
 *   [1..8]   = bufs[0..7]
 *   [9..16]  = weights[0..7] (cast to uint32; 0xFFFFFFFF if none)
 *   [17..24] = weight ggml_type[0..7] (0 if none)
 *   [25..32] = u[0..7]
 *   [33..36] = f[0..3] IEEE-754 raw bits
 *   [37..39] = buf_stride[bufs[0..2]] low 32 bits (bytes per batch slot) */
#define KONT_GPU_OP_META_U32S   40u

#ifdef __cplusplus
}
#endif

#endif /* KONT_GPU_DISPATCH_H */

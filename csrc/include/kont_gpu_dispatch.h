/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * 6-Backend-Agnostic Zero-Graph Blind GPU Dispatch Tape POD ABI (`policy_bits == 0`).
 *
 * Formal Feature Name:        `blind-device-tape-actuator`
 * Formal Implementation Name: `zero-graph-pod-dispatch-tape-abi`
 *
 * Architectural Boundary:
 *   - ZERO model/ML opcodes, ZERO graph state, ZERO wave/recurrent handles,
 *     ZERO kernel names, and ZERO dispatch policy in C!
 *   - ALL model graphs, op streams, tile selection, recurrent snapshot/replay
 *     tapes, KV compaction tapes, and sampling live strictly in pure Scheme.
 *   - Each hardware sidecar contains ONLY a stateless ~50-line blind replay
 *     loop over packed 256-byte `kont_gpu_dispatch_t` records.
 */
#ifndef KONT_GPU_DISPATCH_H
#define KONT_GPU_DISPATCH_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Pure hardware-blind command kinds (zero ML/graph semantics!). */
#define KONT_GPU_DISP_TG         0u /* 3D threadgroup/block grid launch */
#define KONT_GPU_DISP_THREADS    1u /* 3D total-thread launch */
#define KONT_GPU_DISP_INDIRECT   2u /* GPU-indirect threadgroup launch */
#define KONT_GPU_DISP_BLIT_COPY   3u /* GPU buffer-to-buffer copy */
#define KONT_GPU_DISP_BLIT_ZERO   4u /* GPU buffer zero-fill */
#define KONT_GPU_DISP_USE_WEIGHTS 5u /* Declare live dedicated read-only buffers resident on encoder */
#define KONT_GPU_DISP_BARRIER     6u /* Explicit device memory barrier inside concurrent encoder */

/* Hardware-blind per-record flags byte (offset 42; policy_bits == 0).
 *   - bit 0 (`0x01`): Request concurrent compute encoder dispatch mode (Metal/etc.)
 *   - bit 1 (`0x02`): Scheme-directed tape graph capture into slot `reserved[1]`
 *   - bit 2 (`0x04`): Scheme-directed tape graph replay of slot `reserved[1]`
 *   - bit 3 (`0x08`): Scheme-directed tape graph destroy of slot `reserved[1]`
 * Reserved POD words (offsets 240..255; zero ML semantics):
 *   - `reserved[0]`: dynamic shared-memory bytes passed verbatim to kernel launch
 *   - `reserved[1]`: explicit Scheme-owned graph slot index (`0..15`) */
#define KONT_GPU_FLAG_CONCURRENT     0x01u
#define KONT_GPU_FLAG_GRAPH_CAPTURE  0x02u
#define KONT_GPU_FLAG_GRAPH_REPLAY   0x04u
#define KONT_GPU_FLAG_GRAPH_DESTROY  0x08u

/* High 4-bit buffer handle namespace tags (lower 28 bits = index). */
#define KONT_GPU_BUF_TAG_MASK    0xF0000000u
#define KONT_GPU_BUF_IDX_MASK    0x0FFFFFFFu
#define KONT_GPU_BUF_DEVICE      0x00000000u /* device-allocated buffer idx (0x0FFFFFFF = dummy) */
#define KONT_GPU_BUF_WEIGHT      0x10000000u /* zero-copy mmap weight ref idx (chunk + base off) */
#define KONT_GPU_BUF_DUMMY       0x0FFFFFFFu /* sentinel resolving to zeroed dummy buffer */

#define KONT_GPU_DISP_MAX_BUFS   12u
#define KONT_GPU_DISP_MAX_IMMS   8u
#define KONT_GPU_DISP_IMM_BYTES  64u
#define KONT_GPU_DISP_BYTES      256u
#define KONT_GPU_MAX_LIB_SLOTS   8u

/* Exact 256-byte little-endian POD dispatch descriptor (stride = idx << 8).
 *   - KONT_GPU_DISP_BLIT_COPY:
 *       buf_ids[0]=src, buf_off[0]=src_off, buf_ids[1]=dst, buf_off[1]=dst_off,
 *       grid[0]=size_bytes (0 => full min(src.len - src_off, dst.len - dst_off)).
 *   - KONT_GPU_DISP_BLIT_ZERO:
 *       buf_ids[0]=dst, buf_off[0]=dst_off,
 *       grid[0]=size_bytes (0 => full dst.len - dst_off). */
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

#ifdef __cplusplus
}
#endif

#endif /* KONT_GPU_DISPATCH_H */

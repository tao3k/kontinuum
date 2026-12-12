/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon (macOS M-Series: M1 / M2 / M3 / M4) Platform Definitions
 * (`csrc/include/platform/apple_silicon.h`).
 *
 * Scope: All macOS ARM64 Apple M-series SoCs sharing 128-byte L1/L2 cachelines,
 * 16 KiB native Mach VM pages (required by `MTLBuffer(bytesNoCopy:)` &
 * `F_RDADVISE` / `MADV_DONTNEED`), coherent Unified Memory across CPU/GPU/AMX,
 * asymmetric Performance (`perflevel0`) + Efficiency (`perflevel1`) L2 clusters,
 * and Mach thread QoS scheduling (`pthread_set_qos_class_self_np`).
 *
 * Pure C11 + macOS libSystem (zero Metal / Accelerate / OpenSSL link deps).
 */

#ifndef KONT_PLATFORM_APPLE_SILICON_H
#define KONT_PLATFORM_APPLE_SILICON_H

#include <stdint.h>

#define KONT_PLATFORM_NAME                  "apple-silicon-macos"
#define KONT_PLATFORM_IS_APPLE_SILICON      1
#define KONT_PLATFORM_HAS_ASYMMETRIC_CORES  1
#define KONT_PLATFORM_HAS_MACH_QOS          1
#define KONT_PLATFORM_HAS_UNIFIED_MEMORY       1
#define KONT_PLATFORM_HAS_METAL_SIMDGROUP_AMX  1

/* Apple Silicon Metal 3 `simdgroup_matrix<float, 8, 8>` AMX tile contract (`REQ-EMMU-31`):
 * Strictly scoped to macOS Apple Silicon (`csrc/include/platform/apple_silicon.h`
 * & `profiles/platforms/macos-apple-silicon.ss`), keeping core VPT headers 100%
 * platform-neutral for CUDA / ROCm / Ascend / Vulkan / CPU backends. */
#define KONT_APPLE_AMX_TILE_M                  8u
#define KONT_APPLE_AMX_M_STRIP_MEDIUM          16u
#define KONT_APPLE_AMX_M_STRIP_LARGE           32u
#define KONT_APPLE_AMX_M_STRIPS_MAX            4u
#define KONT_APPLE_AMX_WAVE_GROUP_MAX          (KONT_APPLE_AMX_TILE_M * KONT_APPLE_AMX_M_STRIPS_MAX)
#define KONT_APPLE_AMX_SPLITM_GROUP_MAX        64u
#define KONT_APPLE_AMX_TILE_N_PER_SG           8u
#define KONT_APPLE_AMX_TILE_K                  32u
#define KONT_APPLE_AMX_MAX_SG_PER_TG           4u
#define KONT_APPLE_AMX_TG_ROWS                 (KONT_APPLE_AMX_TILE_N_PER_SG * KONT_APPLE_AMX_MAX_SG_PER_TG)
#define KONT_APPLE_AMX_SPLITM_TG_ROWS          16u

/* Apple Silicon Metal 3 mixed-precision `simdgroup_matrix<half, 8, 8>` A/B +
 * `simdgroup_matrix<float, 8, 8>` FP32-accumulator K64 double-step contract
 * (`REQ-EMMU-34..35`):
 *   - `K = 64` steps 2 sub-blocks per barrier (2x fewer barriers, single-read
 *     shared nibble bytes for K-quant super-blocks).
 *   - `SRAM_STRIDE = 72` halves (144 B = 128 B + 16 B bank skew) eliminates
 *     8-way threadgroup SRAM bank conflicts on transposed `simdgroup_load`.
 *   - Open Pareto M-strip regimes:
 *       * `M8` / `M16`: Split-N (`TG_ROWS = 32`), `<= 11.4 KiB` SRAM
 *       * `M32` / `M64`: Split-M (`TG_ROWS = 16`, 4 SGs split M with 8 threads/row
 *         coalesced weight decode and in-place `x_raw` output staging),
 *         `<= 14.0 KiB` SRAM (<= `HALF_SRAM_CAP = 16,384 B`, guaranteeing
 *         `>= 2` concurrent threadgroups per 32 KiB Apple GPU core!). */
#define KONT_APPLE_AMX_FP16_TILE_K             64u
#define KONT_APPLE_AMX_FP16_SRAM_STRIDE        72u
#define KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES     16384u

static inline int kont_apple_vpt_amx_tile_ok(uint32_t group_tokens,
                                             uint32_t hidden_dim,
                                             uint32_t ffn_dim,
                                             uint32_t simdgroups_per_tg) {
    if (group_tokens == 0u || group_tokens > KONT_APPLE_AMX_TILE_M) return 0;
    if (simdgroups_per_tg == 0u || simdgroups_per_tg > KONT_APPLE_AMX_MAX_SG_PER_TG) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_AMX_TILE_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_AMX_TILE_K - 1u)) != 0u) return 0;
    return 1;
}

static inline uint32_t kont_apple_vpt_amx_select_group_cap(uint32_t batch_tokens) {
    if (batch_tokens == 0u) return 0u;
    if (batch_tokens <= KONT_APPLE_AMX_TILE_M) return KONT_APPLE_AMX_TILE_M;
    if (batch_tokens <= KONT_APPLE_AMX_M_STRIP_MEDIUM) return KONT_APPLE_AMX_M_STRIP_MEDIUM;
    if (batch_tokens <= KONT_APPLE_AMX_M_STRIP_LARGE) return KONT_APPLE_AMX_M_STRIP_LARGE;
    return KONT_APPLE_AMX_SPLITM_GROUP_MAX;
}

static inline uint32_t kont_apple_vpt_amx_fp16_k64_tg_rows(uint32_t group_cap) {
    if (group_cap == KONT_APPLE_AMX_TILE_M || group_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) {
        return KONT_APPLE_AMX_TG_ROWS;
    }
    if (group_cap == KONT_APPLE_AMX_M_STRIP_LARGE || group_cap == KONT_APPLE_AMX_SPLITM_GROUP_MAX) {
        return KONT_APPLE_AMX_SPLITM_TG_ROWS;
    }
    return 0u;
}

static inline uint64_t kont_apple_vpt_amx_fp16_k64_sram_bytes(uint32_t group_cap) {
    uint32_t rows = kont_apple_vpt_amx_fp16_k64_tg_rows(group_cap);
    if (rows == 0u) rows = KONT_APPLE_AMX_SPLITM_TG_ROWS;
    return ((uint64_t)group_cap + 2ULL * (uint64_t)rows) *
           (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL +
           (uint64_t)group_cap * 8ULL;
}

static inline int kont_apple_vpt_amx_fp16_k64_ok(uint32_t group_cap,
                                                 uint32_t hidden_dim,
                                                 uint32_t ffn_dim,
                                                 uint32_t simdgroups_per_tg) {
    uint32_t rows = kont_apple_vpt_amx_fp16_k64_tg_rows(group_cap);
    if (rows == 0u) return 0;
    if (simdgroups_per_tg != KONT_APPLE_AMX_MAX_SG_PER_TG) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_AMX_FP16_TILE_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_AMX_FP16_TILE_K - 1u)) != 0u) return 0;
    if (kont_apple_vpt_amx_fp16_k64_sram_bytes(group_cap) > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    /* In-place FP32 output staging safety:
     *   - Split-N (M8/M16): each weight tile (`rows * 144 B`) stages one matrix (`cap * rows * 4 B`).
     *   - Split-M (M32/M64): `x_raw` (`cap * 144 B`) stages BOTH gate & up (`2 * cap * rows * 4 B`). */
    if (rows == KONT_APPLE_AMX_TG_ROWS) {
        uint64_t w_tile_bytes = (uint64_t)rows * (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL;
        uint64_t out_stage_bytes = (uint64_t)group_cap * (uint64_t)rows * 4ULL;
        if (w_tile_bytes < out_stage_bytes) return 0;
    } else {
        uint64_t x_tile_bytes = (uint64_t)group_cap * (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL;
        uint64_t both_stage_bytes = 2ULL * (uint64_t)group_cap * (uint64_t)rows * 4ULL;
        if (x_tile_bytes < both_stage_bytes) return 0;
    }
    return 1;
}

/* Apple Silicon Metal 3 256-thread (8-SG 4M x 2N 2D-Mesh) M64 x N32 x K64
 * super-wave contract (`REQ-EMMU-36`):
 *   - 8 simdgroups arranged as 4 M-groups (16 tokens/SG) x 2 N-groups (16 rows/SG)
 *     cut X_in & FP16 mid global memory traffic in half vs 128-thread M64 x N16.
 *   - Gate+Up SRAM = (64 + 64) * 72 * 2 + 512 = 18,944 B <= 32,768 B (8 SGs/core).
 *   - Down SRAM    = (64 + 32) * 72 * 2 + 256 = 14,080 B <= 16,384 B (16 SGs/core = 512 thr/core!).
 *   - Zero-extra-SRAM in-place FP32 staging: g_out/d_out (8,192 B) reuse x_raw/m_raw (9,216 B),
 *     u_out splits cleanly across wg_raw (4,096 B <= 4,608 B) and wu_raw (4,096 B <= 4,608 B). */
#define KONT_APPLE_AMX_MESH2D_SG_COUNT         8u
#define KONT_APPLE_AMX_MESH2D_THREADS          256u
#define KONT_APPLE_AMX_MESH2D_M                64u
#define KONT_APPLE_AMX_MESH2D_N                32u
#define KONT_APPLE_AMX_MESH2D_K                64u
#define KONT_APPLE_AMX_CORE_SRAM_BYTES         32768u

static inline uint64_t kont_apple_vpt_amx_mesh2d_gu_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_AMX_MESH2D_M + 2ULL * (uint64_t)KONT_APPLE_AMX_MESH2D_N) *
           (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL +
           (uint64_t)KONT_APPLE_AMX_MESH2D_M * 8ULL;
}

static inline uint64_t kont_apple_vpt_amx_mesh2d_dn_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_AMX_MESH2D_M + (uint64_t)KONT_APPLE_AMX_MESH2D_N) *
           (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL +
           (uint64_t)KONT_APPLE_AMX_MESH2D_M * 4ULL;
}

static inline int kont_apple_vpt_amx_mesh2d_m64_ok(uint32_t hidden_dim,
                                                   uint32_t ffn_dim,
                                                   uint32_t simdgroups_per_tg) {
    if (simdgroups_per_tg != KONT_APPLE_AMX_MESH2D_SG_COUNT) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_AMX_MESH2D_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_AMX_MESH2D_K - 1u)) != 0u) return 0;
    if (kont_apple_vpt_amx_mesh2d_gu_sram_bytes() > (uint64_t)KONT_APPLE_AMX_CORE_SRAM_BYTES) return 0;
    if (kont_apple_vpt_amx_mesh2d_dn_sram_bytes() * 2ULL > (uint64_t)KONT_APPLE_AMX_CORE_SRAM_BYTES) return 0;
    uint64_t x_tile_bytes = (uint64_t)KONT_APPLE_AMX_MESH2D_M * (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL;
    uint64_t w_tile_bytes = (uint64_t)KONT_APPLE_AMX_MESH2D_N * (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL;
    uint64_t full_out_bytes = (uint64_t)KONT_APPLE_AMX_MESH2D_M * (uint64_t)KONT_APPLE_AMX_MESH2D_N * 4ULL;
    if (x_tile_bytes < full_out_bytes) return 0;
    if (w_tile_bytes < full_out_bytes / 2ULL) return 0;
    return 1;
}

/* Apple Silicon Metal 3 5-bucket heterogeneous per-group indirect dispatch &
 * zero-staging streaming SIMD GEMV (`M1..4`) contract (`REQ-EMMU-38`):
 *   - Bucket 0 (`count in [1..4]`):  Zero-staging streaming SIMD GEMV (`M1..4`),
 *     4 SGs x 1 output row/SG, 0 B weight SRAM, 0 K-loop barriers, saturating
 *     unified DRAM bandwidth for B=1 decode and high-entropy sparse scatter.
 *   - Bucket 1 (`count in [5..8]`):  FP16-K64 Split-N AMX (`M8`)
 *   - Bucket 2 (`count in [9..16]`): FP16-K64 Split-N AMX (`M16`)
 *   - Bucket 3 (`count in [17..32]`):FP16-K64 Split-M AMX (`M32`)
 *   - Bucket 4 (`count in [33..64]`):256-thread 4M x 2N 2D-Mesh AMX (`M64`) */
#define KONT_APPLE_VPT_BUCKET_GEMV_M4          0u
#define KONT_APPLE_VPT_BUCKET_AMX_M8           1u
#define KONT_APPLE_VPT_BUCKET_AMX_M16          2u
#define KONT_APPLE_VPT_BUCKET_AMX_M32          3u
#define KONT_APPLE_VPT_BUCKET_AMX_M64          4u
#define KONT_APPLE_VPT_BUCKET_COUNT            5u
#define KONT_APPLE_VPT_GEMV_MAX_TOKS           4u
#define KONT_APPLE_VPT_GEMV_SG_PER_TG          4u
#define KONT_APPLE_VPT_GEMV_SUBWARPS_PER_SG    4u
#define KONT_APPLE_VPT_GEMV_SUBWARP_LANES      8u
#define KONT_APPLE_VPT_GEMV_BLOCK_WEIGHTS      32u
#define KONT_APPLE_VPT_GEMV_TG_ROWS            (KONT_APPLE_VPT_GEMV_SG_PER_TG * KONT_APPLE_VPT_GEMV_SUBWARPS_PER_SG)
#define KONT_APPLE_VPT_GEMV_SRAM_BYTES         64u

static inline uint32_t kont_apple_vpt_bucket_for_count(uint32_t group_count) {
    if (group_count == 0u || group_count > KONT_APPLE_AMX_MESH2D_M) {
        return KONT_APPLE_VPT_BUCKET_COUNT;
    }
    if (group_count <= KONT_APPLE_VPT_GEMV_MAX_TOKS)   return KONT_APPLE_VPT_BUCKET_GEMV_M4;
    if (group_count <= KONT_APPLE_AMX_TILE_M)          return KONT_APPLE_VPT_BUCKET_AMX_M8;
    if (group_count <= KONT_APPLE_AMX_M_STRIP_MEDIUM)  return KONT_APPLE_VPT_BUCKET_AMX_M16;
    if (group_count <= KONT_APPLE_AMX_M_STRIP_LARGE)   return KONT_APPLE_VPT_BUCKET_AMX_M32;
    return KONT_APPLE_VPT_BUCKET_AMX_M64;
}

static inline int kont_apple_vpt_gemv_m4_ok(uint32_t hidden_dim,
                                            uint32_t ffn_dim,
                                            uint32_t simdgroups_per_tg) {
    if (simdgroups_per_tg != KONT_APPLE_VPT_GEMV_SG_PER_TG) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_AMX_FP16_TILE_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_AMX_FP16_TILE_K - 1u)) != 0u) return 0;
    if (KONT_APPLE_VPT_GEMV_SRAM_BYTES > KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    return 1;
}

/* Sub-warp 8-lane x 1-full-32w-block-per-lane IEEE-754 bit-twiddle streaming GEMV
 * contract (`REQ-EMMU-40`):
 *   - 4 SGs x 4 sub-warps/SG = 16 output rows/TG (8 lanes/sub-warp = 256 weights/step).
 *   - 1x header decode per 32-weight sub-block (4x less header ALU than quarter-block). */
static inline int kont_apple_vpt_sw8_blk32_ok(uint32_t hidden_dim,
                                              uint32_t ffn_dim,
                                              uint32_t subwarp_lanes,
                                              uint32_t block_weights) {
    if (subwarp_lanes != KONT_APPLE_VPT_GEMV_SUBWARP_LANES) return 0;
    if (block_weights != KONT_APPLE_VPT_GEMV_BLOCK_WEIGHTS) return 0;
    if (subwarp_lanes * block_weights != 256u) return 0;
    return kont_apple_vpt_gemv_m4_ok(hidden_dim, ffn_dim, KONT_APPLE_VPT_GEMV_SG_PER_TG);
}

/* Apple Silicon 6-Bucket Weight-Stationary 2-Barrier M128 AMX & Concurrent
 * Encoder Contract (`REQ-EMMU-44`):
 *   - Bucket 5 (`count in [65..128]`): 256-thread (8-SG 4M x 2N) Weight-Stationary
 *     M128 x N32 x K32 (GU) and M128 x N64 x K32 (DN) with stride=40 halves:
 *       * GU SRAM = (128 + 32 + 32) * 40 * 2 = 15,360 B <= 16,384 B (2 TGs/core!)
 *       * DN SRAM = (128 + 64)      * 40 * 2 = 15,360 B <= 16,384 B (2 TGs/core!)
 *       * Exactly 2 threadgroup_barriers per K=32 step (2x weight dequant reuse!).
 *       * `maxTotalThreadsPerThreadgroup == 1024` (zero register spills!). */
#define KONT_APPLE_VPT_BUCKET_WS128            5u
#define KONT_APPLE_VPT_BUCKET6_COUNT           6u
#define KONT_APPLE_VPT_WS128_M                 128u
#define KONT_APPLE_VPT_WS128_N_GU              32u
#define KONT_APPLE_VPT_WS128_N_DN              64u
#define KONT_APPLE_VPT_WS128_K                 32u
#define KONT_APPLE_VPT_WS128_STRIDE            40u
#define KONT_APPLE_VPT_WS128_BARRIERS          2u
#define KONT_APPLE_VPT_CONCURRENT_MIN_BARRIERS 4u

static inline uint64_t kont_apple_vpt_ws128_gu_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_VPT_WS128_M + 2ULL * (uint64_t)KONT_APPLE_VPT_WS128_N_GU) *
           (uint64_t)KONT_APPLE_VPT_WS128_STRIDE * 2ULL;
}

static inline uint64_t kont_apple_vpt_ws128_dn_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_VPT_WS128_M + (uint64_t)KONT_APPLE_VPT_WS128_N_DN) *
           (uint64_t)KONT_APPLE_VPT_WS128_STRIDE * 2ULL;
}

static inline uint32_t kont_apple_vpt_bucket6_for_count(uint32_t group_count) {
    if (group_count == 0u || group_count > KONT_APPLE_VPT_WS128_M) {
        return KONT_APPLE_VPT_BUCKET6_COUNT;
    }
    if (group_count <= KONT_APPLE_AMX_MESH2D_M) {
        return kont_apple_vpt_bucket_for_count(group_count);
    }
    return KONT_APPLE_VPT_BUCKET_WS128;
}

static inline int kont_apple_vpt_ws128_2bar_ok(uint32_t hidden_dim,
                                               uint32_t ffn_dim,
                                               uint32_t m_tile,
                                               uint32_t barriers_per_k32) {
    if (m_tile != KONT_APPLE_VPT_WS128_M) return 0;
    if (barriers_per_k32 != KONT_APPLE_VPT_WS128_BARRIERS) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_VPT_WS128_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_VPT_WS128_K - 1u)) != 0u) return 0;
    if (kont_apple_vpt_ws128_gu_sram_bytes() > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    if (kont_apple_vpt_ws128_dn_sram_bytes() > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    return 1;
}

/* Apple Silicon Metal 3 Super32 Block-Sparse Flash-Attention & WS128 Shared-Expert
 * Contract (`REQ-EMMU-46..47`):
 *   - Super32 Flash-Attention: 4 simdgroups (128 threads/TG) cooperatively scan
 *     outward-rounded FP16 [K_min, K_max] boxes (0 Plane-B reads on pruned/dirty/
 *     cross-tenant blocks) and execute online-softmax Flash-Attention over surviving
 *     32-token blocks (`head_dim in {64, 128, 256}`).
 *   - WS128 Shared Expert (`Q8_0` & `Q4_0`): 256 threads (8 SGs, `15,360 B <= 16 KiB`
 *     half-core SRAM, 2 barriers/K32) reading FP16-direct `x_norm_h`! */
#define KONT_APPLE_SUPER32_ATTN_SG_PER_TG      4u
#define KONT_APPLE_SUPER32_ATTN_BLK_TOKS       32u
#define KONT_APPLE_SHARED_WS128_THREADS        256u

static inline int kont_apple_super32_flash_attn_ok(uint32_t head_dim,
                                                   uint32_t blk_tokens,
                                                   uint32_t sg_per_tg) {
    if (sg_per_tg != KONT_APPLE_SUPER32_ATTN_SG_PER_TG) return 0;
    if (blk_tokens != KONT_APPLE_SUPER32_ATTN_BLK_TOKS) return 0;
    if (head_dim != 64u && head_dim != 128u && head_dim != 256u) return 0;
    return 1;
}

static inline int kont_apple_shared_ws128_ok(uint32_t hidden_dim,
                                             uint32_t shared_ffn_dim,
                                             uint32_t shared_dtype_code) {
    if (shared_dtype_code != 0u && shared_dtype_code != 4u) return 0; /* Q4_0 or Q8_0 */
    return kont_apple_vpt_ws128_2bar_ok(hidden_dim, shared_ffn_dim,
                                        KONT_APPLE_VPT_WS128_M, KONT_APPLE_VPT_WS128_BARRIERS);
}

/* Apple Silicon Metal 3 Chunked-WY GDN & Half-Core WS64-2Bar (`REQ-EMMU-48..49`):
 *   - GPU Chunked-WY GDN: `32`-column strips (`4` TGs/head for `d_v=128`), `128` thr/TG
 *     (`4` SGs), FP32 AMX `simdgroup_matrix` single-pass eval + optional prefix commit.
 *   - Bucket-4 `WS64-2Bar`: `M64 x N32 x K32` GU & `M64 x N64 x K32` DN = `10,240 B`
 *     (`<= 16 KiB` half-core SRAM -> 3 TGs/core!), reading `half4 x_norm_h` directly! */
#define KONT_APPLE_GDN_WY_COL_STRIP            32u
#define KONT_APPLE_GDN_WY_THREADS              128u
#define KONT_APPLE_VPT_WS64_M                  64u
#define KONT_APPLE_VPT_WS64_N_GU               32u
#define KONT_APPLE_VPT_WS64_N_DN               64u
#define KONT_APPLE_VPT_WS64_K                  32u
#define KONT_APPLE_VPT_WS64_STRIDE             40u
#define KONT_APPLE_VPT_WS64_BARRIERS           2u

static inline uint64_t kont_apple_vpt_ws64_gu_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_VPT_WS64_M + 2ULL * (uint64_t)KONT_APPLE_VPT_WS64_N_GU) *
           (uint64_t)KONT_APPLE_VPT_WS64_STRIDE * 2ULL; /* 10,240 B <= 16,384 B */
}

static inline uint64_t kont_apple_vpt_ws64_dn_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_VPT_WS64_M + (uint64_t)KONT_APPLE_VPT_WS64_N_DN) *
           (uint64_t)KONT_APPLE_VPT_WS64_STRIDE * 2ULL; /* 10,240 B <= 16,384 B */
}

static inline int kont_apple_gpu_gdn_wy_ok(uint32_t d_k,
                                           uint32_t d_v,
                                           uint32_t chunk_tokens,
                                           uint32_t col_strip) {
    if (col_strip != KONT_APPLE_GDN_WY_COL_STRIP) return 0;
    if (chunk_tokens == 0u || chunk_tokens > 32u) return 0;
    if (d_k != 64u && d_k != 128u && d_k != 256u) return 0;
    if (d_v != 64u && d_v != 128u && d_v != 256u) return 0;
    if ((d_v % col_strip) != 0u) return 0;
    return 1;
}

static inline int kont_apple_vpt_ws64_2bar_ok(uint32_t hidden_dim,
                                              uint32_t ffn_dim,
                                              uint32_t m_tile,
                                              uint32_t barriers_per_k32) {
    if (m_tile != KONT_APPLE_VPT_WS64_M) return 0;
    if (barriers_per_k32 != KONT_APPLE_VPT_WS64_BARRIERS) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_VPT_WS64_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_VPT_WS64_K - 1u)) != 0u) return 0;
    if (kont_apple_vpt_ws64_gu_sram_bytes() > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    if (kont_apple_vpt_ws64_dn_sram_bytes() > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    return 1;
}

/* Apple Silicon Half-Core Split-Stage GDN & Quarter-Core WS16-2Bar (`REQ-EMMU-50..51`):
 *   - Split-Stage GDN Sweep: `12,800 B <= 16,384 B` half-core SRAM (2+ TGs/core!),
 *     reading shared L2-resident Gram `A`/`B` computed once per head.
 *   - Bucket-2 `WS16-2Bar`: `M16 x N32 x K32` GU & `M16 x N64 x K32` DN = `6,400 B`
 *     (`<= 16 KiB` -> 4 TGs/core!), reading `half4 x_norm_h` directly! */
#define KONT_APPLE_VPT_WS16_M                  16u
#define KONT_APPLE_VPT_WS16_N_GU               32u
#define KONT_APPLE_VPT_WS16_N_DN               64u
#define KONT_APPLE_VPT_WS16_K                  32u
#define KONT_APPLE_VPT_WS16_STRIDE             40u
#define KONT_APPLE_VPT_WS16_BARRIERS           2u

static inline uint64_t kont_apple_gdn_halfcore_sram_bytes(void) {
    /* P_sh[32*32] + D_sh[32*32] + tile_s[32*36] floats = 3,200 * 4 = 12,800 B <= 16,384 B */
    return (32ULL * 32ULL + 32ULL * 32ULL + 32ULL * 36ULL) * 4ULL;
}

static inline uint64_t kont_apple_vpt_ws16_gu_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_VPT_WS16_M + 2ULL * (uint64_t)KONT_APPLE_VPT_WS16_N_GU) *
           (uint64_t)KONT_APPLE_VPT_WS16_STRIDE * 2ULL; /* 6,400 B <= 16,384 B */
}

static inline uint64_t kont_apple_vpt_ws16_dn_sram_bytes(void) {
    return ((uint64_t)KONT_APPLE_VPT_WS16_M + (uint64_t)KONT_APPLE_VPT_WS16_N_DN) *
           (uint64_t)KONT_APPLE_VPT_WS16_STRIDE * 2ULL; /* 6,400 B <= 16,384 B */
}

static inline int kont_apple_vpt_ws16_2bar_ok(uint32_t hidden_dim,
                                              uint32_t ffn_dim,
                                              uint32_t m_tile,
                                              uint32_t barriers_per_k32) {
    if (m_tile != KONT_APPLE_VPT_WS16_M) return 0;
    if (barriers_per_k32 != KONT_APPLE_VPT_WS16_BARRIERS) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_VPT_WS16_K - 1u)) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & (KONT_APPLE_VPT_WS16_K - 1u)) != 0u) return 0;
    if (kont_apple_vpt_ws16_gu_sram_bytes() > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    if (kont_apple_vpt_ws16_dn_sram_bytes() > (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    return 1;
}

/* Apple Silicon Mach VM telemetry snapshot (`REQ-EMMU-39`). */
typedef struct kont_apple_vm_snapshot {
    uint64_t phys_footprint_bytes;
    uint64_t resident_bytes;
    uint64_t compressed_bytes;
    uint64_t host_pageins;
    uint64_t host_pageouts;
    uint64_t host_compressions;
    uint64_t proc_majflt;
    uint64_t proc_minflt;
} kont_apple_vm_snapshot_t;

#if defined(__APPLE__) && !defined(__CPROVER__)
#include <mach/mach.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/sysctl.h>

static inline int kont_apple_vm_probe(kont_apple_vm_snapshot_t *out) {
    if (!out) return -1;
    out->phys_footprint_bytes = 0ULL;
    out->resident_bytes = 0ULL;
    out->compressed_bytes = 0ULL;
    out->host_pageins = 0ULL;
    out->host_pageouts = 0ULL;
    out->host_compressions = 0ULL;
    out->proc_majflt = 0ULL;
    out->proc_minflt = 0ULL;

    task_vm_info_data_t vmi;
    mach_msg_type_number_t vcnt = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vmi, &vcnt) == KERN_SUCCESS) {
        out->phys_footprint_bytes = (uint64_t)vmi.phys_footprint;
        out->resident_bytes       = (uint64_t)vmi.resident_size;
        out->compressed_bytes     = (uint64_t)vmi.compressed;
    }
    vm_statistics64_data_t hvm;
    mach_msg_type_number_t hcnt = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&hvm, &hcnt) == KERN_SUCCESS) {
        out->host_pageins      = (uint64_t)hvm.pageins;
        out->host_pageouts     = (uint64_t)hvm.pageouts;
        out->host_compressions = (uint64_t)hvm.compressions;
    }
    struct rusage ru;
    if (getrusage(RUSAGE_SELF, &ru) == 0) {
        out->proc_majflt = (uint64_t)ru.ru_majflt;
        out->proc_minflt = (uint64_t)ru.ru_minflt;
    }
    return 0;
}

/* Cooperative 16 KiB page-aligned cold-range page-cache reclamation (`MADV_DONTNEED`). */
static inline int kont_apple_reclaim_cold_pages(void *addr, size_t byte_len) {
    if (!addr || byte_len < 16384u) return -1;
    uintptr_t p = (uintptr_t)addr;
    uintptr_t aligned_p = (p + 16383u) & ~(uintptr_t)16383u;
    if (aligned_p >= p + byte_len) return -1;
    size_t rem = (size_t)((p + byte_len) - aligned_p);
    size_t aligned_len = rem & ~(size_t)16383u;
    if (aligned_len == 0u) return -1;
    return madvise((void *)aligned_p, aligned_len, MADV_DONTNEED);
}

/* Native macOS live VM pressure oracle (`REQ-EMMU-57`, zero `getenv`):
 * Queries real physical RAM via `sysctl("hw.memsize")` and Mach VM free +
 * inactive + speculative + purgeable pages via `host_statistics64`.
 * Returns 0 (`NOMINAL`, >= 25% avail), 1 (`WARN`, 15..24%), or 2 (`CRITICAL`,
 * < 15% or syscall failure -> fail-closed!). */
static inline uint32_t kont_apple_query_os_pressure_level(uint64_t *out_total_bytes,
                                                          uint64_t *out_avail_bytes) {
    uint64_t memsize = 0ULL;
    size_t sz = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0u) != 0 || memsize == 0ULL) {
        if (out_total_bytes) *out_total_bytes = 0ULL;
        if (out_avail_bytes) *out_avail_bytes = 0ULL;
        return 2u; /* fail-closed CRITICAL */
    }
    vm_size_t page_sz = 16384u;
    host_page_size(mach_host_self(), &page_sz);
    vm_statistics64_data_t hvm;
    mach_msg_type_number_t hcnt = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&hvm, &hcnt) != KERN_SUCCESS) {
        if (out_total_bytes) *out_total_bytes = memsize;
        if (out_avail_bytes) *out_avail_bytes = 0ULL;
        return 2u; /* fail-closed CRITICAL */
    }
    uint64_t avail_pages = (uint64_t)hvm.free_count +
                           (uint64_t)hvm.inactive_count +
                           (uint64_t)hvm.speculative_count +
                           (uint64_t)hvm.purgeable_count;
    uint64_t avail_bytes = avail_pages * (uint64_t)page_sz;
    if (avail_bytes > memsize) avail_bytes = memsize;
    if (out_total_bytes) *out_total_bytes = memsize;
    if (out_avail_bytes) *out_avail_bytes = avail_bytes;
    uint32_t avail_pct = (uint32_t)((avail_bytes * 100ULL) / memsize);
    if (avail_pct >= 25u) return 0u;
    if (avail_pct >= 15u) return 1u;
    return 2u;
}
#endif /* defined(__APPLE__) && !defined(__CPROVER__) */

/* Apple Silicon OOPP-1 Quarter-Core Pyramidal Compactor & 4-SG GDN Delta Solve (`REQ-EMMU-52..53`):
 *   - Compactor SRAM: scores[512]*4 + idx[512]*4 + kept[512]*4 = 6,144 B <= 16,384 B (4 TGs/core!).
 *   - 4-SG Parallel GDN Delta Solve: 32 cols / 4 SGs = 8 cols/SG (zero cross-column dependency!). */
#define KONT_APPLE_OOPP_COMPACT_THREADS    256u
#define KONT_APPLE_GDN_DELTA_PARALLEL_SGS  4u

static inline uint32_t kont_apple_oopp_compact_sram_bytes(void) {
    return (512u * 4u) + (512u * 4u) + (512u * 4u); /* 6,144 B <= 16,384 B */
}

static inline int kont_apple_oopp_compact_ok(uint32_t batch_max, uint32_t tg_threads) {
    if (batch_max == 0u || batch_max > 512u) return 0;
    if (tg_threads != KONT_APPLE_OOPP_COMPACT_THREADS) return 0;
    return (kont_apple_oopp_compact_sram_bytes() <= 16384u) ? 1 : 0;
}

static inline int kont_apple_gdn_4sg_delta_ok(uint32_t col_strip, uint32_t n_sgs) {
    if (col_strip != 32u || n_sgs != KONT_APPLE_GDN_DELTA_PARALLEL_SGS) return 0;
    return ((col_strip % n_sgs) == 0u) ? 1 : 0;
}

/* Apple Silicon WS256 Weight-Pinned Multi-Tile Reuse & AMX GDN Gram (`REQ-EMMU-54..55`):
 *   - WS256 streams 2 x 128 sub-tiles against ONE pinned W tile -> exact 15,360 B <= 16,384 B!
 *   - AMX GDN Gram: Q_tile[32*32] + K_tile[32*32] + G_sh[32*32] = 12,288 B <= 16,384 B! */
#define KONT_APPLE_VPT_WS256_M              256u
#define KONT_APPLE_VPT_WS256_SUBTILE_M      128u
#define KONT_APPLE_FWHT_1BIT_U64_WORDS_D256 4u

static inline uint32_t kont_apple_vpt_ws256_sram_bytes(void) {
    return (128u * 40u * 2u) + (32u * 40u * 2u) + (32u * 40u * 2u); /* 15,360 B <= 16,384 B */
}

static inline int kont_apple_vpt_ws256_ok(uint32_t group_cap, uint32_t hidden_dim, uint32_t ffn_dim) {
    if (group_cap != KONT_APPLE_VPT_WS256_M) return 0;
    if (hidden_dim == 0u || (hidden_dim & 31u) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & 31u) != 0u) return 0;
    return (kont_apple_vpt_ws256_sram_bytes() <= 16384u) ? 1 : 0;
}

static inline uint32_t kont_apple_gdn_gram_amx_sram_bytes(void) {
    return (32u * 32u * 4u) * 3u; /* 12,288 B <= 16,384 B */
}

/* Apple Silicon Zero-Barrier Fused Reduce+Next-RMSNorm & M64 FP16-Input/FP32-Acc
 * AMX Router (`REQ-EMMU-56`):
 *   - Fused Reduce+RMSNorm SRAM: tg_red[8]*4 + active_bk[16]*4 + active_w[16]*4 = 160 B <= 16,384 B!
 *   - M64 x N32 x K64 FP16-Input AMX Router SRAM: (64 + 32) * 72 * 2 = 13,824 B <= 16,384 B (2 TGs/core!),
 *     in-place FP32 output staging: 64 * 32 * 4 = 8,192 B <= 9,216 B (`x_sh`)! */
#define KONT_APPLE_ROUTER_M64_THREADS       256u
#define KONT_APPLE_ROUTER_M64_M             64u
#define KONT_APPLE_ROUTER_M64_N             32u
#define KONT_APPLE_ROUTER_M64_K             64u
#define KONT_APPLE_ROUTER_M64_STRIDE        72u
#define KONT_APPLE_FUSED_REDUCE_THREADS     256u

static inline uint32_t kont_apple_fused_reduce_rmsnorm_sram_bytes(void) {
    return (8u * 4u) + (16u * 4u) + (16u * 4u); /* 160 B <= 16,384 B */
}

static inline uint32_t kont_apple_router_m64_fp16_sram_bytes(void) {
    return (KONT_APPLE_ROUTER_M64_M + KONT_APPLE_ROUTER_M64_N) *
           KONT_APPLE_ROUTER_M64_STRIDE * 2u; /* 13,824 B <= 16,384 B */
}

static inline int kont_apple_router_m64_fp16_ok(uint32_t hidden_dim, uint32_t n_sgs) {
    if (n_sgs != 8u) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_APPLE_ROUTER_M64_K - 1u)) != 0u) return 0;
    if (kont_apple_router_m64_fp16_sram_bytes() > KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    uint32_t x_bytes = KONT_APPLE_ROUTER_M64_M * KONT_APPLE_ROUTER_M64_STRIDE * 2u; /* 9,216 B */
    uint32_t out_bytes = KONT_APPLE_ROUTER_M64_M * KONT_APPLE_ROUTER_M64_N * 4u;    /* 8,192 B */
    return (x_bytes >= out_bytes) ? 1 : 0;
}

/* Apple Silicon Parameterized Super-Wave Weight-Stationary Router, Half-Core
 * Pyramidal Compactor & Heterogeneous P-Core QoS Contract (`REQ-EMMU-58..59`):
 *   - All SRAM & staging bounds are parameterized by `(tile_m, tile_n, tile_k, sram_stride)`
 *     and `max_batch` from the active Platform Profile (zero hardcoded magic sizes in API names). */
static inline uint32_t kont_apple_router_ws_sram_bytes(uint32_t tile_m,
                                                       uint32_t tile_n,
                                                       uint32_t sram_stride) {
    return (tile_m + tile_n) * sram_stride * 2u;
}

static inline int kont_apple_router_ws_ok(uint32_t hidden_dim,
                                          uint32_t tile_m,
                                          uint32_t tile_n,
                                          uint32_t tile_k,
                                          uint32_t sram_stride,
                                          uint32_t n_sgs) {
    if (n_sgs != 8u || tile_m == 0u || tile_n == 0u || tile_k == 0u || sram_stride < tile_k) return 0;
    if (hidden_dim == 0u || (hidden_dim & (tile_k - 1u)) != 0u) return 0;
    if (kont_apple_router_ws_sram_bytes(tile_m, tile_n, sram_stride) > KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES) return 0;
    uint32_t x_bytes = tile_m * sram_stride * 2u;
    uint32_t half_out_bytes = (tile_m / 2u) * tile_n * 4u;
    return (x_bytes >= half_out_bytes) ? 1 : 0;
}

static inline uint32_t kont_apple_oopp_compact_sram_bytes_for(uint32_t max_batch) {
    return max_batch * 4u * 3u;
}

static inline int kont_apple_hetero_pcore_workers_ok(uint32_t p_workers, uint32_t total_p_cores) {
    if (total_p_cores == 0u || total_p_cores > 32u) return 0;
    if (p_workers == 0u || p_workers > total_p_cores) return 0;
    return 1;
}

/* Apple Silicon Efficiency-Cluster TDP Pacing Guard (`REQ-EMMU-60`):
 *   - Runs background Stage-0 on E-Cores (`~1.2 W` on M2 Pro), keeping ALL P-Cores
 *     available for macOS desktop interactivity and ~96% of SoC TDP for Metal GPU! */
static inline int kont_apple_tdp_e_core_headroom_ok(uint32_t e_workers,
                                                    uint32_t total_e_cores,
                                                    uint32_t p_cores_reserved_for_os) {
    if (total_e_cores == 0u || total_e_cores > 16u) return 0;
    if (e_workers == 0u || e_workers > total_e_cores) return 0;
    if (p_cores_reserved_for_os == 0u) return 0;
    return 1;
}

/* Apple M-series hardware cacheline = 128 B (2x x86 64 B!). */
#define KONT_PLATFORM_CACHELINE_BYTES       128u
/* Apple M-series native Mach VM page = 16 KiB (`hw.pagesize = 16384`). */
#define KONT_PLATFORM_VM_PAGE_BYTES         16384u
/* Typical 4-core L2 cluster fallback when sysctl is unavailable. */
#define KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2 4u
#define KONT_PLATFORM_DEFAULT_P_L2_BYTES    16777216ULL /* 16 MiB (M2 Pro) */
#define KONT_PLATFORM_DEFAULT_E_L2_BYTES    4194304ULL  /* 4 MiB  (M2 Pro) */
#define KONT_PLATFORM_DEFAULT_P_L1D_BYTES   131072ULL   /* 128 KiB */
#define KONT_PLATFORM_DEFAULT_E_L1D_BYTES   65536ULL    /* 64 KiB */

/* Recommended reader telemetry stripe count (>= max M-series P+E core counts
 * for M1/M2/M3/M4 Pro/Max without power-of-2 modulo collision on <=16 cores). */
#define KONT_PLATFORM_STAT_STRIPES          16u
/* Adaptive bounded ARM64 `yield` spin count before parking on condvar (`M4`).
 * Short enough (~3-8 us) to waste negligible energy while eliminating ~20-50 us
 * Mach kernel wakeup traps across back-to-back single-host waves. */
#define KONT_PLATFORM_BARRIER_SPIN_ITERS    256u

/* Apple Silicon low-power spin-wait pause for bounded seqlock / SPSC / barrier
 * loops. On M1/M2/M3/M4, ARM64 `yield` executes as a 1-cycle NOP (~0.3 ns),
 * collapsing bounded spin windows to ~1 us and hammering coherency queues;
 * `isb` provides a ~10-15 ns pipeline pause (matching libdispatch & Rust std). */
static inline void kont_platform_cpu_pause(void) {
#if defined(__CPROVER__)
    /* Model-checker no-op (no inline assembly in CBMC). */
#else
    __asm__ __volatile__("isb" ::: "memory");
#endif
}

#endif /* KONT_PLATFORM_APPLE_SILICON_H */

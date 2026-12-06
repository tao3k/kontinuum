/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ARM64 NEON Dual-Tier
 * Cold-Expert Codec (`Q4_0 <-> Q2_0_EMMU`, `REQ-EMMU-22`):
 *   - Compresses cold long-tail GGML `Q4_0` blocks (`18 B / 32 weights = 4.50 bpw`)
 *     into symmetric 2-bit `Q2_0_EMMU` blocks (`10 B / 32 weights = 2.50 bpw`),
 *     achieving exact `1.80x` (`-44.44%`) storage and cold-NVMe DMA reduction.
 *   - Re-expands `Q2_0_EMMU -> Q4_0` directly in L1 cache via ARM64 NEON LUT
 *     so existing `Q4_0` CPU & Metal GEMM kernels run with ZERO new Metal shaders.
 *   - Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-metal-window-codec-c11`).
 */

#ifndef KONTINUUM_EMMU_Q2_CODEC_H
#define KONTINUUM_EMMU_Q2_CODEC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_Q4_0_BLOCK_ELEMS = 32u,
    KONT_EMMU_Q4_0_BLOCK_BYTES = 18u, /* uint16_t fp16 scale + 16B packed nibbles */
    KONT_EMMU_Q2_0_BLOCK_BYTES = 10u  /* uint16_t fp16 scale +  8B packed 2-bit quants */
};

static inline uint64_t kont_emmu_q4_0_bytes(uint64_t n_blocks) {
    if (n_blocks > UINT64_MAX / KONT_EMMU_Q4_0_BLOCK_BYTES) return 0u;
    return n_blocks * (uint64_t)KONT_EMMU_Q4_0_BLOCK_BYTES;
}

static inline uint64_t kont_emmu_q2_0_bytes(uint64_t n_blocks) {
    if (n_blocks > UINT64_MAX / KONT_EMMU_Q2_0_BLOCK_BYTES) return 0u;
#ifdef MUTANT_Q2_WRONG_BLOCK_SIZE
    return n_blocks * 18u; /* BUG: fails 1.80x compression invariant! */
#else
    return n_blocks * (uint64_t)KONT_EMMU_Q2_0_BLOCK_BYTES;
#endif
}

/* Pack 4 two-bit symbols (each in 0..3) into 1 byte (lossless bijection). */
static inline uint8_t kont_emmu_q2_pack4(uint8_t a, uint8_t b, uint8_t c, uint8_t d) {
#ifdef MUTANT_Q2_PACK_SHIFT_CORRUPT
    return (uint8_t)((a & 3u) | ((b & 3u) << 1u) | ((c & 3u) << 4u) | ((d & 3u) << 6u));
#else
    return (uint8_t)((a & 3u) | ((b & 3u) << 2u) | ((c & 3u) << 4u) | ((d & 3u) << 6u));
#endif
}

static inline uint8_t kont_emmu_q2_unpack_lane(uint8_t packed, uint32_t lane) {
    return (uint8_t)((packed >> ((lane & 3u) * 2u)) & 3u);
}

/* Symmetric 4-level 2-bit symbol `{0,1,2,3}` -> GGML `Q4_0` unsigned nibble `[0..15]`
 * representing signed values `{-7, -2, +2, +7}` (offset +8 -> `{1, 6, 10, 15}`). */
static inline uint8_t kont_emmu_q2_sym_to_q4_nibble(uint8_t sym) {
    static const uint8_t lut[4] = { 1u, 6u, 10u, 15u };
#ifdef MUTANT_Q2_NIBBLE_OOB
    return (uint8_t)(lut[sym & 3u] + 2u); /* BUG: emits nibble 17 > 15! */
#else
    return lut[sym & 3u];
#endif
}

/* Quantize a signed GGML Q4_0 weight `w in [-8..+7]` (given `abs_max in [1..8]`)
 * to Lloyd-Max near-optimal symmetric 2-bit symbol `{0:-7, 1:-2, 2:+2, 3:+7}`.
 * Decision boundary `|w| * 2 >= abs_max` matches Gaussian block statistics cleanly. */
static inline uint8_t kont_emmu_q4_signed_to_q2_sym(int32_t w, int32_t abs_max) {
    if (w < 0) {
        return ((-w) * 2 >= abs_max) ? 0u : 1u;
    }
    return (w * 2 >= abs_max) ? 3u : 2u;
}

/* Vectorized ARM64 NEON / portable C11 transcoders (`csrc/core/emmu_q2_codec.c`). */
int kont_emmu_q4_0_to_q2_0_neon(const uint8_t *src_q4,
                                uint8_t *dst_q2,
                                uint64_t n_blocks);

int kont_emmu_q2_0_to_q4_0_neon(const uint8_t *src_q2,
                                uint8_t *dst_q4,
                                uint64_t n_blocks);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_Q2_CODEC_H */

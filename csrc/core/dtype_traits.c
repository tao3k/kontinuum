/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Universal 11-Dtype Traits Table, Pack Helpers, and F32
 * Reference Dequantization Oracles (ADR-0006 & ADR-0009).
 */

#include "kont_internal.h"

#include <ctype.h>
#include <math.h>
#include <string.h>

static int dtype_str_eq_ci(const char *a, const char *b) {
    if (!a || !b) return 0;
    while (*a && *b) {
        if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) return 0;
        ++a;
        ++b;
    }
    return (*a == '\0' && *b == '\0');
}

float kont_fp8_e4m3_to_f32(uint8_t bits) {
    uint32_t sign = (bits >> 7u) & 1u;
    uint32_t exp  = (bits >> 3u) & 0xFu;
    uint32_t mant = bits & 0x7u;
    float v;
    if (exp == 0u) {
        v = ldexpf((float)mant, -9);
    } else if (exp == 15u && mant == 7u) {
        return NAN;
    } else {
        v = ldexpf(1.0f + (float)mant * 0.125f, (int)exp - 7);
    }
    return sign ? -v : v;
}

uint16_t kont_pack_bf16(float f) {
    uint32_t u = 0;
    memcpy(&u, &f, sizeof(uint32_t));
    if ((u & 0x7FFFFFFFu) > 0x7F800000u) return (uint16_t)((u >> 16u) | 0x0040u);
    uint32_t lsb = (u >> 16u) & 1u;
    u += 0x7FFFu + lsb;
    return (uint16_t)(u >> 16u);
}

uint8_t kont_pack_fp8_e4m3(float f) {
    uint32_t u = 0u;
    memcpy(&u, &f, sizeof(uint32_t));
    uint8_t sign = (uint8_t)((u >> 24u) & 0x80u);
    uint32_t au = u & 0x7FFFFFFFu;
    /* OCP FP8 E4M3FN: 1 sign, 4 exp (bias 7), 3 mant; no Inf, NaN=0x7F, max finite=448.0 (0x7E). */
    if (au > 0x7F800000u) return (uint8_t)(sign | 0x7Fu);
    if (au >= 0x43E00000u) return (uint8_t)(sign | 0x7Eu);
    if (au < 0x3C800000u) {
        /* Subnormal & subnormal->normal boundary: exact multiples of 2^-9 in [0..8]. */
        float a = fabsf(f);
        int q = (int)lrintf(a * 512.0f);
        if (q <= 0) return sign;
        if (q >= 8) return (uint8_t)(sign | 0x08u);
        return (uint8_t)(sign | (uint8_t)q);
    }
    uint32_t lsb = (au >> 20u) & 1u;
    uint32_t rounded = au + 0x7FFFFu + lsb;
    uint32_t exp_fp8 = ((rounded >> 23u) & 0xFFu) - 120u;
    uint32_t mant_fp8 = (rounded >> 20u) & 0x7u;
    uint32_t code = (exp_fp8 << 3u) | mant_fp8;
    if (code > 0x7Eu) code = 0x7Eu;
    return (uint8_t)(sign | (uint8_t)code);
}

static void dequant_f32_row(const void *src, float *dst, size_t n_elems) {
    memcpy(dst, src, n_elems * sizeof(float));
}

static void dequant_f16_row(const void *src, float *dst, size_t n_elems) {
    const uint16_t *s = (const uint16_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_f16_to_f32(s[i]);
}

static void dequant_bf16_row(const void *src, float *dst, size_t n_elems) {
    const uint16_t *s = (const uint16_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_bf16_to_f32(s[i]);
}

static void dequant_fp8_e4m3_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_fp8_e4m3_to_f32(s[i]);
}

static void dequant_fp8_e5m2_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n_elems; ++i) dst[i] = kont_f16_to_f32((uint16_t)((uint16_t)s[i] << 8u));
}

static void dequant_q8_0_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t n_blocks = n_elems / 32u;
    for (size_t b = 0; b < n_blocks; ++b) {
        uint16_t d_bits = 0;
        memcpy(&d_bits, p, sizeof(uint16_t));
        float d = kont_f16_to_f32(d_bits);
        const int8_t *qs = (const int8_t *)(p + 2u);
        for (size_t i = 0; i < 32u; ++i) dst[b * 32u + i] = (float)qs[i] * d;
        p += 34u;
    }
}

static void dequant_q4_0_row(const void *src, float *dst, size_t n_elems) {
    /* Single-row split-SoA Q4_0 layout: [qs (n_elems/2 bytes, 16B aligned)] [scales (n_elems/32 f16)]. */
    if (!src || !dst || n_elems == 0u || (n_elems & 31u) != 0u || n_elems > (size_t)UINT32_MAX) return;
    const uint8_t *base = (const uint8_t *)src;
    size_t qs_off = kont_q4_qs_bytes(1u, (uint32_t)n_elems);
    if (qs_off == 0u) return;
    const uint32_t *qs = (const uint32_t *)base;
    const uint16_t *sc = (const uint16_t *)(base + qs_off);
    size_t n_blocks = n_elems / 32u;
    for (size_t b = 0; b < n_blocks; ++b) {
        float d = kont_f16_to_f32(sc[b]);
        for (size_t wi = 0; wi < 4u; ++wi) {
            uint32_t w = qs[b * 4u + wi];
            for (size_t ni = 0; ni < 8u; ++ni) {
                int q = (int)((w >> (ni * 4u)) & 0xFu) - 8;
                dst[b * 32u + wi * 8u + ni] = (float)q * d;
            }
        }
    }
}

/* Exact GGML `block_q4_K` (144 bytes / 256 weights) reference dequantizer. */
void kont_dequant_q4_k_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t nb = n_elems / 256u;
    for (size_t b = 0; b < nb; ++b) {
        uint16_t d_bits = 0, dmin_bits = 0;
        memcpy(&d_bits, p, 2u);
        memcpy(&dmin_bits, p + 2u, 2u);
        float d    = kont_f16_to_f32(d_bits);
        float dmin = kont_f16_to_f32(dmin_bits);
        const uint8_t *sc_bytes = p + 4u;
        const uint8_t *qs       = p + 16u;
        float *y = dst + b * 256u;

        uint8_t sc[8], mn[8];
        for (uint32_t j = 0; j < 4u; ++j) {
            sc[j] = sc_bytes[j] & 63u;
            mn[j] = sc_bytes[j + 4u] & 63u;
        }
        for (uint32_t j = 4u; j < 8u; ++j) {
            sc[j] = (uint8_t)((sc_bytes[j + 4u] & 0xFu) | ((sc_bytes[j - 4u] >> 6u) << 4u));
            mn[j] = (uint8_t)((sc_bytes[j + 4u] >> 4u)  | ((sc_bytes[j] >> 6u) << 4u));
        }
        for (uint32_t g = 0; g < 4u; ++g) {
            const float d1 = d * (float)sc[2u * g];
            const float m1 = dmin * (float)mn[2u * g];
            const float d2 = d * (float)sc[2u * g + 1u];
            const float m2 = dmin * (float)mn[2u * g + 1u];
            const uint8_t *qg = qs + g * 32u;
            float *yg = y + g * 64u;
            for (uint32_t l = 0; l < 32u; ++l) {
                yg[l]       = d1 * (float)(qg[l] & 0xFu) - m1;
                yg[l + 32u] = d2 * (float)(qg[l] >> 4u)  - m2;
            }
        }
        p += 144u;
    }
}

/* Exact GGML `block_q6_K` (210 bytes / 256 weights) reference dequantizer. */
void kont_dequant_q6_k_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t nb = n_elems / 256u;
    for (size_t b = 0; b < nb; ++b) {
        const uint8_t *ql = p;
        const uint8_t *qh = p + 128u;
        const int8_t  *sc = (const int8_t *)(p + 192u);
        uint16_t d_bits = 0;
        memcpy(&d_bits, p + 208u, 2u);
        float d = kont_f16_to_f32(d_bits);
        float *y = dst + b * 256u;
        for (uint32_t half = 0; half < 2u; ++half) {
            const uint8_t *qlh = ql + half * 64u;
            const uint8_t *qhh = qh + half * 32u;
            const int8_t  *sch = sc + half * 8u;
            float *yh = y + half * 128u;
            for (uint32_t l = 0; l < 32u; ++l) {
                uint32_t is = l >> 4u;
                int q1 = (int)((qlh[l]       & 0xFu) | (((qhh[l] >> 0u) & 3u) << 4u)) - 32;
                int q2 = (int)((qlh[l + 32u] & 0xFu) | (((qhh[l] >> 2u) & 3u) << 4u)) - 32;
                int q3 = (int)((qlh[l]       >> 4u)  | (((qhh[l] >> 4u) & 3u) << 4u)) - 32;
                int q4 = (int)((qlh[l + 32u] >> 4u)  | (((qhh[l] >> 6u) & 3u) << 4u)) - 32;
                yh[l +  0u] = d * (float)sch[is + 0u] * (float)q1;
                yh[l + 32u] = d * (float)sch[is + 2u] * (float)q2;
                yh[l + 64u] = d * (float)sch[is + 4u] * (float)q3;
                yh[l + 96u] = d * (float)sch[is + 6u] * (float)q4;
            }
        }
        p += 210u;
    }
}

/* Exact OCP Microscaling MXFP4 (`E8M0` shared exponent + `FP4 E2M1`, ADR-0030):
 *   - `e == 0`:   2^-127 (IEEE-754 subnormal 0x00400000u)
 *   - `1..254`:   2^(e - 127) (exact normal power of two, `(uint32_t)e << 23u`)
 *   - `e == 255`: OCP NaN sentinel -> fail-closed deterministic 0.0f
 *   - `block_mxfp4` (17 bytes / 32 elements = 4.25 bpw, GGML_TYPE_MXFP4 = 39):
 *     byte 0 = `e`, bytes 1..16 = `qs[0..15]` (`lo = elem[0..15]`, `hi = elem[16..31]`). */
static const float k_kont_mxfp4_e2m1_lut[16] = {
     0.0f,  0.5f,  1.0f,  1.5f,  2.0f,  3.0f,  4.0f,  6.0f,
     0.0f, -0.5f, -1.0f, -1.5f, -2.0f, -3.0f, -4.0f, -6.0f
};

static inline float e8m0_to_f32_inline(uint8_t e) {
    if (e == 255u) return 0.0f;
    uint32_t bits = (e == 0u) ? 0x00400000u : ((uint32_t)e << 23u);
    float f = 0.0f;
    memcpy(&f, &bits, sizeof(float));
    return f;
}

float kont_e8m0_to_f32(uint8_t e) {
    return e8m0_to_f32_inline(e);
}

float kont_mxfp4_e2m1_to_f32(uint8_t nib) {
    return k_kont_mxfp4_e2m1_lut[nib & 0xFu];
}

static inline uint8_t pack_fp4_e2m1_inline(float v) {
    if (!isfinite(v)) return 0u;
    uint8_t sign = (v < 0.0f) ? 8u : 0u;
    float a = fabsf(v);
    uint8_t code;
    if      (a <= 0.25f) code = 0u;
    else if (a <  0.75f) code = 1u;
    else if (a <= 1.25f) code = 2u;
    else if (a <  1.75f) code = 3u;
    else if (a <= 2.50f) code = 4u;
    else if (a <  3.50f) code = 5u;
    else if (a <= 5.00f) code = 6u;
    else                 code = 7u;
    return (code == 0u) ? 0u : (uint8_t)(sign | code);
}

uint8_t kont_pack_fp4_e2m1(float v) {
    return pack_fp4_e2m1_inline(v);
}

static inline void quantize_f32_to_mxfp4_block_inline(const float *xb, uint8_t *dst17) {
    float amax = 0.0f;
    for (uint32_t i = 0u; i < 32u; ++i) {
        if (isfinite(xb[i])) {
            float a = fabsf(xb[i]);
            if (a > amax) amax = a;
        }
    }
    if (amax == 0.0f) {
        memset(dst17, 0, 17u);
        dst17[0] = 127u;
        return;
    }
    /* ADR-0050: exact bit-level IEEE-754 `ceil(log2(amax / 6.0f))` with
     * fail-closed subnormal handling — eliminates libm `log2f` overhead AND
     * avoids C11 UB `(int)ceilf(log2f(0.0f))` when `amax / 6.0f` flushes to 0. */
    float ratio = amax / 6.0f;
    int sh_exp = -127;
    if (ratio > 0.0f && isfinite(ratio)) {
        uint32_t rbits = 0u;
        memcpy(&rbits, &ratio, sizeof(uint32_t));
        uint32_t bexp = (rbits >> 23u) & 0xFFu;
        uint32_t mant = rbits & 0x7FFFFFu;
        if (bexp == 0u) {
            sh_exp = (mant > 0x400000u) ? -126 : -127;
        } else {
            sh_exp = ((int)bexp - 127) + (mant != 0u ? 1 : 0);
        }
    }
    if (sh_exp < -127) sh_exp = -127;
    if (sh_exp >  125) sh_exp =  125;
    uint8_t e = (uint8_t)(sh_exp + 127);
    float scale = e8m0_to_f32_inline(e);
    float inv_s = (scale > 0.0f) ? (1.0f / scale) : 0.0f;
    dst17[0] = e;
    for (uint32_t j = 0u; j < 16u; ++j) {
        uint8_t q0 = pack_fp4_e2m1_inline(xb[j]       * inv_s);
        uint8_t q1 = pack_fp4_e2m1_inline(xb[j + 16u] * inv_s);
        dst17[1u + j] = (uint8_t)((q0 & 0xFu) | ((q1 & 0xFu) << 4u));
    }
}

void kont_quantize_f32_to_mxfp4_block(const float *xb, uint8_t *dst17) {
    quantize_f32_to_mxfp4_block_inline(xb, dst17);
}

void kont_dequant_mxfp4_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t nb = n_elems / 32u;
    for (size_t b = 0u; b < nb; ++b) {
        float s = e8m0_to_f32_inline(p[0]);
        const uint8_t *qs = p + 1u;
        float *y = dst + b * 32u;
        for (uint32_t j = 0u; j < 16u; ++j) {
            uint8_t qb = qs[j];
            y[j]       = k_kont_mxfp4_e2m1_lut[qb & 0xFu] * s;
            y[j + 16u] = k_kont_mxfp4_e2m1_lut[qb >> 4u]  * s;
        }
        p += 17u;
    }
}

/* Exact PrismML Bonsai `PTQ1_0` ternary g128 codec (1.75 bpw = 28 B / 128 elems,
 * GGML_TYPE_PTQ1_0 = 143, bit-compatible with `Ternary-Bonsai-2.5-27B-PTQ1_0.gguf`):
 *   - bytes  0..15 (`qs[0..15]`): 16 B, 5 trits/byte -> elems   0..79 (`n*16 + m`)
 *   - bytes 16..23 (`qs[16..23]`): 8 B, 5 trits/byte -> elems  80..119 (`80 + n*8 + m`)
 *   - bytes 24..25 (`qh[0..1]`):   2 B, 4 trits/byte -> elems 120..127 (`120 + n*2 + h`)
 *   - bytes 26..27 (`d`): IEEE-754 FP16 shared block scale.
 * Trit decode: `q = (uint8_t)(byte * pow3[n]); trit = (((uint16_t)q * 3u) >> 8u) - 1` in {-1, 0, +1}. */
static const uint8_t k_kont_ptq1_pow3[5] = { 1u, 3u, 9u, 27u, 81u };

void kont_quantize_f32_to_ptq1_0_block(const float *xb, uint8_t *dst28) {
    float amax = 0.0f;
    for (uint32_t i = 0u; i < 128u; ++i) {
        if (isfinite(xb[i])) {
            float a = fabsf(xb[i]);
            if (a > amax) amax = a;
        }
    }
    uint16_t d_bits = kont_pack_f16(amax);
    float d = kont_f16_to_f32(d_bits);
    float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;

    /* Stage 1: c=16 -> qs[0..15] covers xb[0..79]. */
    for (uint32_t m = 0u; m < 16u; ++m) {
        uint32_t q = 0u;
        for (uint32_t n = 0u; n < 5u; ++n) {
            float v = isfinite(xb[m + n * 16u]) ? (xb[m + n * 16u] * inv_d) : 0.0f;
            int xi = (v > 0.5f) ? 2 : ((v < -0.5f) ? 0 : 1);
            q = q * 3u + (uint32_t)xi;
        }
        dst28[m] = (uint8_t)((q * 256u + 242u) / 243u);
    }
    /* Stage 2: c=8 -> qs[16..23] covers xb[80..119]. */
    for (uint32_t m = 0u; m < 8u; ++m) {
        uint32_t q = 0u;
        for (uint32_t n = 0u; n < 5u; ++n) {
            float v = isfinite(xb[80u + m + n * 8u]) ? (xb[80u + m + n * 8u] * inv_d) : 0.0f;
            int xi = (v > 0.5f) ? 2 : ((v < -0.5f) ? 0 : 1);
            q = q * 3u + (uint32_t)xi;
        }
        dst28[16u + m] = (uint8_t)((q * 256u + 242u) / 243u);
    }
    /* Tail: qh[0..1] covers xb[120..127] (4 trits per byte, shifted to MSB trit). */
    for (uint32_t h = 0u; h < 2u; ++h) {
        uint32_t q = 0u;
        for (uint32_t n = 0u; n < 4u; ++n) {
            float v = isfinite(xb[120u + h + n * 2u]) ? (xb[120u + h + n * 2u] * inv_d) : 0.0f;
            int xi = (v > 0.5f) ? 2 : ((v < -0.5f) ? 0 : 1);
            q = q * 3u + (uint32_t)xi;
        }
        q *= 3u;
        dst28[24u + h] = (uint8_t)((q * 256u + 242u) / 243u);
    }
    memcpy(dst28 + 26u, &d_bits, sizeof(uint16_t));
}

void kont_dequant_ptq1_0_row(const void *src, float *dst, size_t n_elems) {
    const uint8_t *p = (const uint8_t *)src;
    size_t nb = n_elems / 128u;
    for (size_t b = 0u; b < nb; ++b) {
        uint16_t d_bits = 0u;
        memcpy(&d_bits, p + 26u, sizeof(uint16_t));
        float d = kont_f16_to_f32(d_bits);
        float *y = dst + b * 128u;
        for (uint32_t n = 0u; n < 5u; ++n) {
            uint8_t p3 = k_kont_ptq1_pow3[n];
            for (uint32_t m = 0u; m < 16u; ++m) {
                uint8_t q = (uint8_t)(p[m] * p3);
                int32_t t = (int32_t)(((uint32_t)q * 3u) >> 8u) - 1;
                y[n * 16u + m] = (float)t * d;
            }
        }
        for (uint32_t n = 0u; n < 5u; ++n) {
            uint8_t p3 = k_kont_ptq1_pow3[n];
            for (uint32_t m = 0u; m < 8u; ++m) {
                uint8_t q = (uint8_t)(p[16u + m] * p3);
                int32_t t = (int32_t)(((uint32_t)q * 3u) >> 8u) - 1;
                y[80u + n * 8u + m] = (float)t * d;
            }
        }
        for (uint32_t n = 0u; n < 4u; ++n) {
            uint8_t p3 = k_kont_ptq1_pow3[n];
            for (uint32_t h = 0u; h < 2u; ++h) {
                uint8_t q = (uint8_t)(p[24u + h] * p3);
                int32_t t = (int32_t)(((uint32_t)q * 3u) >> 8u) - 1;
                y[120u + n * 2u + h] = (float)t * d;
            }
        }
        p += 28u;
    }
}

/* Exact deterministic blockwise signed Fast Walsh-Hadamard Transform (FWHT):
 *   forward (inverse=0): y = H_B(x * signs) / sqrt(B)
 *   inverse (inverse=1): y = H_B(x) / sqrt(B) * signs
 * Orthogonal involution matching PrismML Bonsai / `prism_hadamard_qwen35`. */
int32_t kont_fwht_f32(const float *x, const float *signs, float *out,
                      uint32_t B, uint32_t width, uint32_t block, int32_t inverse) {
    if (!x || !out || B == 0u || width == 0u || block == 0u) return 0;
    /* ADR-0050: cap `block <= 2^20` so `step = len << 1u` & `i += step` never wrap `uint32_t`. */
    if (block > (1u << 20) || (block & (block - 1u)) != 0u || (width % block) != 0u) return 0;
    const float inv_sqrt = 1.0f / sqrtf((float)block);
    const uint32_t n_blk = width / block;
    for (uint32_t r = 0u; r < B; ++r) {
        const float *xr = x + (size_t)r * width;
        float       *yr = out + (size_t)r * width;
        if (!inverse && signs) {
            for (uint32_t i = 0u; i < width; ++i) yr[i] = xr[i] * signs[i];
        } else if (yr != xr) {
            memcpy(yr, xr, (size_t)width * sizeof(float));
        }
        for (uint32_t blk = 0u; blk < n_blk; ++blk) {
            float *v = yr + (size_t)blk * block;
            for (uint32_t len = 1u; len < block; len <<= 1u) {
                const uint32_t step = len << 1u;
                for (uint32_t i = 0u; i < block; i += step) {
                    for (uint32_t j = 0u; j < len; ++j) {
                        float a = v[i + j];
                        float b = v[i + j + len];
                        v[i + j]       = a + b;
                        v[i + j + len] = a - b;
                    }
                }
            }
            for (uint32_t i = 0u; i < block; ++i) v[i] *= inv_sqrt;
        }
        if (inverse && signs) {
            for (uint32_t i = 0u; i < width; ++i) yr[i] *= signs[i];
        }
    }
    return 1;
}

static void dequant_unimplemented_row(const void *src, float *dst, size_t n_elems) {
    (void)src;
    memset(dst, 0, n_elems * sizeof(float));
}

static const kont_dtype_traits_t g_dtype_traits[KONT_DTYPE_COUNT] = {
    [KONT_DTYPE_F32]      = { KONT_DTYPE_F32,      "f32",      1u,   4u,  16u, 0u, 1u, dequant_f32_row },
    [KONT_DTYPE_F16]      = { KONT_DTYPE_F16,      "f16",      1u,   2u,  16u, 0u, 1u, dequant_f16_row },
    [KONT_DTYPE_Q4_0]     = { KONT_DTYPE_Q4_0,     "q4_0",    32u,  18u,  16u, 1u, 1u, dequant_q4_0_row },
    [KONT_DTYPE_BF16]     = { KONT_DTYPE_BF16,     "bf16",     1u,   2u,  16u, 0u, 1u, dequant_bf16_row },
    [KONT_DTYPE_FP8_E4M3] = { KONT_DTYPE_FP8_E4M3, "fp8_e4m3", 1u,   1u,  16u, 1u, 1u, dequant_fp8_e4m3_row },
    [KONT_DTYPE_FP8_E5M2] = { KONT_DTYPE_FP8_E5M2, "fp8_e5m2", 1u,   1u,  16u, 1u, 1u, dequant_fp8_e5m2_row },
    [KONT_DTYPE_Q8_0]     = { KONT_DTYPE_Q8_0,     "q8_0",    32u,  34u,  16u, 1u, 1u, dequant_q8_0_row },
    [KONT_DTYPE_Q4_K_M]   = { KONT_DTYPE_Q4_K_M,   "q4_k_m", 256u, 144u,  16u, 1u, 1u, kont_dequant_q4_k_row },
    [KONT_DTYPE_Q6_K]     = { KONT_DTYPE_Q6_K,     "q6_k",   256u, 210u,  16u, 1u, 1u, kont_dequant_q6_k_row },
    /* ADR-0050: fail-closed Audit0ULP custody — unimplemented dequantizer MUST NOT claim 0-ULP! */
    [KONT_DTYPE_AWQ_INT4] = { KONT_DTYPE_AWQ_INT4, "awq_int4", 128u, 72u, 16u, 1u, 0u, dequant_unimplemented_row },
    [KONT_DTYPE_MXFP4]    = { KONT_DTYPE_MXFP4,    "mxfp4",   32u,  17u,  16u, 1u, 1u, kont_dequant_mxfp4_row },
    [KONT_DTYPE_PTQ1_0]   = { KONT_DTYPE_PTQ1_0,   "ptq1_0", 128u,  28u,  16u, 1u, 1u, kont_dequant_ptq1_0_row }
};

size_t kont_dtype_matrix_bytes(kont_dtype_t dtype, uint32_t rows, uint32_t cols) {
    if (rows == 0u || cols == 0u) return 0u;
    if (dtype == KONT_DTYPE_Q4_0) return kont_q4_matrix_bytes(rows, cols);
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    if (!tr || tr->block_elems == 0u || tr->block_bytes == 0u || (cols % tr->block_elems) != 0u) return 0u;
    size_t blocks_per_row = (size_t)(cols / tr->block_elems);
    if (blocks_per_row > SIZE_MAX / (size_t)tr->block_bytes) return 0u;
    size_t row_bytes = blocks_per_row * (size_t)tr->block_bytes;
    if ((size_t)rows > SIZE_MAX / row_bytes) return 0u;
    return (size_t)rows * row_bytes;
}

uint64_t kont_dtype_matrix_bytes_u64(int32_t dtype_int, uint32_t rows, uint32_t cols) {
    if (dtype_int < 0 || dtype_int >= (int32_t)KONT_DTYPE_COUNT) return 0ULL;
    return (uint64_t)kont_dtype_matrix_bytes((kont_dtype_t)dtype_int, rows, cols);
}

/* Lock-free stateless multi-row FP32 -> OCP MXFP4 quantizer over `[row_lo, row_hi)`
 * for zero-allocation persistent-pool True-SMP weight packing (ADR-0050). */
int32_t kont_dtype_quant_mxfp4_rows_f32(const float *src_f32, uint8_t *dst_u8,
                                        uint32_t row_lo, uint32_t row_hi, uint32_t cols) {
    if (!src_f32 || !dst_u8 || row_lo > row_hi || cols == 0u || (cols & 31u) != 0u) return 0;
    const uint32_t nb = cols / 32u;
    const size_t row_bytes = (size_t)nb * 17u;
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        const float *xrow = src_f32 + (size_t)r * (size_t)cols;
        uint8_t     *drow = dst_u8 + (size_t)r * row_bytes;
        for (uint32_t b = 0u; b < nb; ++b) {
            quantize_f32_to_mxfp4_block_inline(xrow + (size_t)b * 32u, drow + (size_t)b * 17u);
        }
    }
    return 1;
}

/* Lock-free stateless multi-row universal dtype -> FP32 dequantizer over `[row_lo, row_hi)`
 * (ADR-0050): rejects unimplemented dtypes (`AWQ_INT4`) and `Q4_0` matrix-level split-SoA
 * fail-closed; safe for concurrent disjoint True-SMP row ranges. */
int32_t kont_dtype_dequant_rows_f32(int32_t dtype_int, const uint8_t *src_u8, float *dst_f32,
                                    uint32_t row_lo, uint32_t row_hi, uint32_t cols) {
    if (!src_u8 || !dst_f32 || row_lo > row_hi || cols == 0u) return 0;
    if (dtype_int < 0 || dtype_int >= (int32_t)KONT_DTYPE_COUNT) return 0;
    kont_dtype_t dt = (kont_dtype_t)dtype_int;
    if (dt == KONT_DTYPE_AWQ_INT4 || dt == KONT_DTYPE_Q4_0) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits(dt);
    if (!tr || !tr->dequant_row_f32 || tr->block_elems == 0u || (cols % tr->block_elems) != 0u) return 0;
    const size_t row_bytes = (size_t)(cols / tr->block_elems) * (size_t)tr->block_bytes;
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        tr->dequant_row_f32(src_u8 + (size_t)r * row_bytes, dst_f32 + (size_t)r * (size_t)cols, (size_t)cols);
    }
    return 1;
}

const kont_dtype_traits_t *kont_dtype_traits(kont_dtype_t dtype) {
    if ((uint32_t)dtype >= (uint32_t)KONT_DTYPE_COUNT) return NULL;
    return &g_dtype_traits[dtype];
}

const char *kont_dtype_name(kont_dtype_t dtype) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    return tr ? tr->name : "unknown";
}

int32_t kont_dtype_parse(const char *name) {
    if (!name || name[0] == '\0') return -1;
    if (dtype_str_eq_ci(name, "f32") || dtype_str_eq_ci(name, "fp32") || dtype_str_eq_ci(name, "float32")) return KONT_DTYPE_F32;
    if (dtype_str_eq_ci(name, "f16") || dtype_str_eq_ci(name, "fp16") || dtype_str_eq_ci(name, "float16")) return KONT_DTYPE_F16;
    if (dtype_str_eq_ci(name, "q4")  || dtype_str_eq_ci(name, "q4_0"))                                     return KONT_DTYPE_Q4_0;
    if (dtype_str_eq_ci(name, "bf16") || dtype_str_eq_ci(name, "bfloat16"))                                return KONT_DTYPE_BF16;
    if (dtype_str_eq_ci(name, "fp8") || dtype_str_eq_ci(name, "fp8_e4m3") || dtype_str_eq_ci(name, "e4m3")) return KONT_DTYPE_FP8_E4M3;
    if (dtype_str_eq_ci(name, "fp8_e5m2") || dtype_str_eq_ci(name, "e5m2"))                                return KONT_DTYPE_FP8_E5M2;
    if (dtype_str_eq_ci(name, "q8")  || dtype_str_eq_ci(name, "q8_0"))                                     return KONT_DTYPE_Q8_0;
    if (dtype_str_eq_ci(name, "q4_k_m") || dtype_str_eq_ci(name, "q4_k"))                                  return KONT_DTYPE_Q4_K_M;
    if (dtype_str_eq_ci(name, "q6_k"))                                                                     return KONT_DTYPE_Q6_K;
    if (dtype_str_eq_ci(name, "awq") || dtype_str_eq_ci(name, "awq_int4"))                                 return KONT_DTYPE_AWQ_INT4;
    if (dtype_str_eq_ci(name, "mxfp4"))                                                                    return KONT_DTYPE_MXFP4;
    if (dtype_str_eq_ci(name, "ptq1_0") || dtype_str_eq_ci(name, "ptq1") || dtype_str_eq_ci(name, "bonsai")) return KONT_DTYPE_PTQ1_0;
    return -1;
}

int32_t kont_dtype_is_quantized(kont_dtype_t dtype) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    return tr ? (int32_t)tr->is_quantized : 0;
}

int32_t kont_dtype_supports_0ulp(kont_dtype_t dtype) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(dtype);
    return tr ? (int32_t)tr->supports_0ulp_accum : 0;
}

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 + ARM64 NEON Implementation of EMMU Columnar Super32 Exact
 * Interval Upper-Bound Attention Pruner (`csrc/core/emmu_super32.c`, REQ-EMMU-10).
 * Strictly `< 340L`, zero external dependencies, zero env-var reads, `-Werror` clean.
 */

#include "kont_emmu_super32.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#endif

/* --- IEEE-754 Half-Precision Directed Outward Rounding Helpers --- */

static inline uint16_t s32_f32_to_f16_rn(float x) {
#if defined(__aarch64__) && defined(__ARM_FP16_FORMAT_IEEE)
    __fp16 h = (__fp16)x;
    uint16_t bits;
    memcpy(&bits, &h, 2u);
    return bits;
#else
    uint32_t u;
    memcpy(&u, &x, 4u);
    uint32_t sign = (u >> 16u) & 0x8000u;
    int32_t exp = (int32_t)((u >> 23u) & 0xFFu) - 127 + 15;
    uint32_t mant = u & 0x7FFFFFu;
    if (exp <= 0) return (uint16_t)sign;
    if (exp >= 31) return (uint16_t)(sign | 0x7BFFu);
    return (uint16_t)(sign | ((uint32_t)exp << 10u) | (mant >> 13u));
#endif
}

static inline float s32_f16_to_f32(uint16_t h) {
#if defined(__aarch64__) && defined(__ARM_FP16_FORMAT_IEEE)
    __fp16 hv;
    memcpy(&hv, &h, 2u);
    return (float)hv;
#else
    uint32_t sign = ((uint32_t)h & 0x8000u) << 16u;
    uint32_t exp = (h >> 10u) & 0x1Fu;
    uint32_t mant = h & 0x3FFu;
    uint32_t u = (exp == 0u) ? sign : (sign | ((exp + 112u) << 23u) | (mant << 13u));
    float f;
    memcpy(&f, &u, 4u);
    return f;
#endif
}

/* Guarantee: s32_f16_to_f32(res) <= x for all finite x within FP16 range. */
static inline uint16_t s32_f32_to_f16_down(float x) {
    uint16_t h = s32_f32_to_f16_rn(x);
    if (s32_f16_to_f32(h) > x) {
        if ((h & 0x7FFFu) == 0u) {
            h = 0x8001u; /* -min_subnormal */
        } else if (h & 0x8000u) {
            if ((h & 0x7FFFu) < 0x7BFFu) h = (uint16_t)(h + 1u);
        } else {
            h = (uint16_t)(h - 1u);
        }
    }
    return h;
}

/* Guarantee: s32_f16_to_f32(res) >= x for all finite x within FP16 range. */
static inline uint16_t s32_f32_to_f16_up(float x) {
    uint16_t h = s32_f32_to_f16_rn(x);
    if (s32_f16_to_f32(h) < x) {
        if ((h & 0x7FFFu) == 0u) {
            h = 0x0001u; /* +min_subnormal */
        } else if (h & 0x8000u) {
            h = (uint16_t)(h - 1u);
        } else {
            if ((h & 0x7FFFu) < 0x7BFFu) h = (uint16_t)(h + 1u);
        }
    }
    return h;
}

static void *s32_alloc_aligned(size_t bytes) {
    size_t sz = (bytes == 0u) ? 128u : ((bytes + 127u) & ~(size_t)127u);
    void *ptr = NULL;
    if (posix_memalign(&ptr, 128u, sz) != 0) return NULL;
    memset(ptr, 0, sz);
    return ptr;
}

kont_emmu_super32_slab_t *kont_emmu_super32_create(uint32_t capacity_blocks, uint32_t head_dim) {
    if (capacity_blocks == 0u || head_dim == 0u || (head_dim % 8u) != 0u) return NULL;
    kont_emmu_super32_slab_t *s = (kont_emmu_super32_slab_t *)calloc(1u, sizeof(*s));
    if (!s) return NULL;
    size_t box_elems = (size_t)capacity_blocks * (size_t)head_dim;
    s->capacity_blocks = capacity_blocks;
    s->head_dim = head_dim;
    s->k_min_fp16    = (uint16_t *)s32_alloc_aligned(box_elems * sizeof(uint16_t));
    s->k_max_fp16    = (uint16_t *)s32_alloc_aligned(box_elems * sizeof(uint16_t));
    s->block_domain  = (uint32_t *)s32_alloc_aligned((size_t)capacity_blocks * sizeof(uint32_t));
    s->block_seq_ver = (uint32_t *)s32_alloc_aligned((size_t)capacity_blocks * sizeof(uint32_t));
    if (!s->k_min_fp16 || !s->k_max_fp16 || !s->block_domain || !s->block_seq_ver) {
        kont_emmu_super32_free(s);
        return NULL;
    }
    return s;
}

void kont_emmu_super32_free(kont_emmu_super32_slab_t *slab) {
    if (!slab) return;
    free(slab->k_min_fp16);
    free(slab->k_max_fp16);
    free(slab->block_domain);
    free(slab->block_seq_ver);
    free(slab);
}

int32_t kont_emmu_super32_build_block_neon(kont_emmu_super32_slab_t *slab,
                                           uint32_t block_idx,
                                           const float *keys_f32,
                                           uint32_t n_tokens,
                                           uint32_t weaver_domain_tag,
                                           uint32_t seq_ver) {
    if (!slab || !keys_f32 || block_idx >= slab->capacity_blocks || n_tokens == 0u) return 0;
    const uint32_t d = slab->head_dim;
    uint16_t *dst_min = slab->k_min_fp16 + (size_t)block_idx * (size_t)d;
    uint16_t *dst_max = slab->k_max_fp16 + (size_t)block_idx * (size_t)d;

    float *tmp_min = (float *)malloc((size_t)d * sizeof(float));
    float *tmp_max = (float *)malloc((size_t)d * sizeof(float));
    if (!tmp_min || !tmp_max) {
        free(tmp_min);
        free(tmp_max);
        return 0;
    }
    memcpy(tmp_min, keys_f32, (size_t)d * sizeof(float));
    memcpy(tmp_max, keys_f32, (size_t)d * sizeof(float));

    for (uint32_t t = 1u; t < n_tokens; ++t) {
        const float *row = keys_f32 + (size_t)t * (size_t)d;
        uint32_t j = 0u;
#if defined(__aarch64__) || defined(__ARM_NEON)
        for (; j + 8u <= d; j += 8u) {
            float32x4_t r0 = vld1q_f32(row + j);
            float32x4_t r1 = vld1q_f32(row + j + 4u);
            vst1q_f32(tmp_min + j,      vminq_f32(vld1q_f32(tmp_min + j), r0));
            vst1q_f32(tmp_min + j + 4u, vminq_f32(vld1q_f32(tmp_min + j + 4u), r1));
            vst1q_f32(tmp_max + j,      vmaxq_f32(vld1q_f32(tmp_max + j), r0));
            vst1q_f32(tmp_max + j + 4u, vmaxq_f32(vld1q_f32(tmp_max + j + 4u), r1));
        }
#endif
        for (; j < d; ++j) {
            if (row[j] < tmp_min[j]) tmp_min[j] = row[j];
            if (row[j] > tmp_max[j]) tmp_max[j] = row[j];
        }
    }

    for (uint32_t j = 0u; j < d; ++j) {
        dst_min[j] = s32_f32_to_f16_down(tmp_min[j]);
        dst_max[j] = s32_f32_to_f16_up(tmp_max[j]);
    }
    free(tmp_min);
    free(tmp_max);

    slab->block_domain[block_idx] = weaver_domain_tag;
    slab->block_seq_ver[block_idx] = seq_ver;
    return 1;
}

static inline float s32_upper_bound_scalar(const float *q,
                                           const uint16_t *kmin,
                                           const uint16_t *kmax,
                                           uint32_t d) {
    float sum = 0.0f;
    float abs_sum = 0.0f;
    for (uint32_t j = 0u; j < d; ++j) {
        float qj = q[j];
        float p0 = qj * s32_f16_to_f32(kmin[j]);
        float p1 = qj * s32_f16_to_f32(kmax[j]);
        float mx = (p0 >= p1) ? p0 : p1;
        sum += mx;
        abs_sum += fabsf(mx);
    }
    return sum + 1e-5f * abs_sum;
}

static inline float s32_upper_bound_neon(const float *q,
                                         const uint16_t *kmin,
                                         const uint16_t *kmax,
                                         uint32_t d) {
#if defined(__aarch64__) && defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    float32x4_t abs0 = vdupq_n_f32(0.0f);
    float32x4_t abs1 = vdupq_n_f32(0.0f);
    uint32_t j = 0u;
    for (; j + 8u <= d; j += 8u) {
        float32x4_t q0 = vld1q_f32(q + j);
        float32x4_t q1 = vld1q_f32(q + j + 4u);
        float16x8_t hmin = vreinterpretq_f16_u16(vld1q_u16(kmin + j));
        float16x8_t hmax = vreinterpretq_f16_u16(vld1q_u16(kmax + j));
        float32x4_t lo0 = vcvt_f32_f16(vget_low_f16(hmin));
        float32x4_t lo1 = vcvt_f32_f16(vget_high_f16(hmin));
        float32x4_t hi0 = vcvt_f32_f16(vget_low_f16(hmax));
        float32x4_t hi1 = vcvt_f32_f16(vget_high_f16(hmax));
        float32x4_t m0 = vmaxq_f32(vmulq_f32(q0, lo0), vmulq_f32(q0, hi0));
        float32x4_t m1 = vmaxq_f32(vmulq_f32(q1, lo1), vmulq_f32(q1, hi1));
        acc0 = vaddq_f32(acc0, m0);
        acc1 = vaddq_f32(acc1, m1);
        abs0 = vaddq_f32(abs0, vabsq_f32(m0));
        abs1 = vaddq_f32(abs1, vabsq_f32(m1));
    }
    float sum = vaddvq_f32(vaddq_f32(acc0, acc1));
    float abs_sum = vaddvq_f32(vaddq_f32(abs0, abs1));
    for (; j < d; ++j) {
        float qj = q[j];
        float p0 = qj * s32_f16_to_f32(kmin[j]);
        float p1 = qj * s32_f16_to_f32(kmax[j]);
        float mx = (p0 >= p1) ? p0 : p1;
        sum += mx;
        abs_sum += fabsf(mx);
    }
    return sum + 1e-5f * abs_sum;
#else
    return s32_upper_bound_scalar(q, kmin, kmax, d);
#endif
}

static int32_t s32_prune_impl(const kont_emmu_super32_slab_t *slab,
                              const float *query_f32,
                              uint32_t n_blocks,
                              uint32_t req_weaver_domain,
                              uint32_t n_sink_blocks,
                              uint32_t n_local_blocks,
                              float threshold,
                              uint32_t *out_kept_indices,
                              kont_emmu_super32_prune_stats_t *out_stats,
                              int use_neon) {
    if (!slab || !query_f32 || !out_kept_indices || n_blocks == 0u ||
        n_blocks > slab->capacity_blocks || req_weaver_domain == 0u) {
        return 0;
    }
    const uint32_t d = slab->head_dim;
    uint32_t n_elig = 0u, n_kept = 0u, n_pruned = 0u, n_prot = 0u;
    int32_t thresh_milli = (int32_t)lrintf(threshold * 1000.0f);

    for (uint32_t b = 0u; b < n_blocks; ++b) {
        if (!kont_emmu_super32_block_eligible(slab->block_domain[b],
                                              req_weaver_domain,
                                              slab->block_seq_ver[b])) {
            continue;
        }
        n_elig++;
        /* Unconditional fast-path retention for sink & local window blocks. */
        if (b < n_sink_blocks || b + n_local_blocks >= n_blocks) {
            out_kept_indices[n_kept++] = b;
            n_prot++;
            continue;
        }
        const uint16_t *kmin = slab->k_min_fp16 + (size_t)b * (size_t)d;
        const uint16_t *kmax = slab->k_max_fp16 + (size_t)b * (size_t)d;
        float ub = use_neon ? s32_upper_bound_neon(query_f32, kmin, kmax, d)
                            : s32_upper_bound_scalar(query_f32, kmin, kmax, d);
        int32_t ub_milli = (int32_t)lrintf(ub * 1000.0f);
        if (kont_emmu_super32_block_prunable(b, n_blocks, n_sink_blocks, n_local_blocks,
                                             ub_milli, thresh_milli)) {
            n_pruned++;
        } else {
            out_kept_indices[n_kept++] = b;
        }
    }

    if (out_stats) {
        out_stats->n_blocks_scanned = n_blocks;
        out_stats->n_eligible = n_elig;
        out_stats->n_kept = n_kept;
        out_stats->n_pruned = n_pruned;
        out_stats->n_sink_or_local_kept = n_prot;
    }
    return 1;
}

int32_t kont_emmu_super32_prune_neon(const kont_emmu_super32_slab_t *slab,
                                     const float *query_f32,
                                     uint32_t n_blocks,
                                     uint32_t req_weaver_domain,
                                     uint32_t n_sink_blocks,
                                     uint32_t n_local_blocks,
                                     float threshold,
                                     uint32_t *out_kept_indices,
                                     kont_emmu_super32_prune_stats_t *out_stats) {
    return s32_prune_impl(slab, query_f32, n_blocks, req_weaver_domain,
                          n_sink_blocks, n_local_blocks, threshold,
                          out_kept_indices, out_stats, 1);
}

int32_t kont_emmu_super32_prune_scalar(const kont_emmu_super32_slab_t *slab,
                                       const float *query_f32,
                                       uint32_t n_blocks,
                                       uint32_t req_weaver_domain,
                                       uint32_t n_sink_blocks,
                                       uint32_t n_local_blocks,
                                       float threshold,
                                       uint32_t *out_kept_indices,
                                       kont_emmu_super32_prune_stats_t *out_stats) {
    return s32_prune_impl(slab, query_f32, n_blocks, req_weaver_domain,
                          n_sink_blocks, n_local_blocks, threshold,
                          out_kept_indices, out_stats, 0);
}

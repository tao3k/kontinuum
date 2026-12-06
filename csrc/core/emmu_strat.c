/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 + ARM64 NEON Implementation of EMMU Stratified CoW GDN & Ghost Scan
 * (`csrc/core/emmu_strat.c`, REQ-EMMU-6 & REQ-EMMU-7):
 *   1. Head-Stratified CoW GDN State Checkpoint Codec (FP16 / Q8_0 / Q4_0 / CoW / Elided)
 *   2. ARM64 NEON 128-bit Ghost-Resonance Scanner (`veorq_u8 + vcntq_u8 + vaddvq_u8`,
 *      strictly Plane A only — 0 Plane B touches — with Weaver tenant + 2-bit Seqlock/DRed guard)
 */

#include "kont_emmu_strat.h"

#include <math.h>
#include <stdatomic.h>
#include <string.h>

#if defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>
#define KONT_EMMU_HAS_NEON 1
#else
#define KONT_EMMU_HAS_NEON 0
#endif

/* Portable IEEE-754 binary16 <-> float32 converter (0 external deps) */
static inline uint16_t emmu_f32_to_f16(float x) {
    uint32_t u;
    memcpy(&u, &x, sizeof(u));
    uint32_t sign = (u >> 16) & 0x8000u;
    int32_t  exp  = (int32_t)((u >> 23) & 0xFFu) - 127 + 15;
    uint32_t mant = u & 0x007FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return (uint16_t)sign;
        mant = (mant | 0x00800000u) >> (uint32_t)(1 - exp);
        return (uint16_t)(sign | ((mant + 0x00001000u) >> 13));
    }
    if (exp >= 31) return (uint16_t)(sign | 0x7C00u);
    mant += 0x00001000u;
    if (mant & 0x00800000u) { mant = 0u; exp += 1; if (exp >= 31) return (uint16_t)(sign | 0x7C00u); }
    return (uint16_t)(sign | ((uint32_t)exp << 10) | (mant >> 13));
}

static inline float emmu_f16_to_f32(uint16_t h) {
    uint32_t sign = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t exp  = (h >> 10) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t u;
    if (exp == 0u) {
        if (mant == 0u) { u = sign; }
        else {
            exp = 1u;
            while ((mant & 0x0400u) == 0u) { mant <<= 1; exp--; }
            mant &= 0x03FFu;
            u = sign | ((exp + (127u - 15u)) << 23) | (mant << 13);
        }
    } else if (exp == 31u) {
        u = sign | 0x7F800000u | (mant << 13);
    } else {
        u = sign | ((exp + (127u - 15u)) << 23) | (mant << 13);
    }
    float out;
    memcpy(&out, &u, sizeof(out));
    return out;
}

int32_t kont_emmu_plan_gdn_strat(const uint32_t *rho_milli_arr,
                                 const uint32_t *delta_milli_arr,
                                 uint32_t n_heads, uint32_t chunk_len,
                                 uint32_t parent_immutable,
                                 uint8_t *out_tiers,
                                 kont_emmu_strat_summary_t *out_summary) {
    if (!rho_milli_arr || !out_summary || n_heads == 0u) return 0;
    memset(out_summary, 0, sizeof(*out_summary));
    out_summary->n_heads = n_heads;
    out_summary->raw_fp16_bytes = (uint64_t)n_heads * 32768ULL;

    for (uint32_t h = 0u; h < n_heads; ++h) {
        uint32_t dm = delta_milli_arr ? delta_milli_arr[h] : 1000u;
        uint32_t t = kont_emmu_classify_gdn_head(rho_milli_arr[h], dm, chunk_len, parent_immutable);
        if (out_tiers) out_tiers[h] = (uint8_t)t;
        out_summary->compressed_bytes += (uint64_t)kont_emmu_tier_bytes_128x128(t);
        switch (t) {
        case KONT_EMMU_HEAD_COW_PARENT:  out_summary->n_cow_parent++;  break;
        case KONT_EMMU_HEAD_FAST_ELIDED: out_summary->n_fast_elided++; break;
        case KONT_EMMU_HEAD_FAST_Q4:     out_summary->n_fast_q4++;     break;
        case KONT_EMMU_HEAD_MID_Q8:      out_summary->n_mid_q8++;      break;
        default:                         out_summary->n_slow_fp16++;   break;
        }
    }
    return 1;
}

size_t kont_emmu_gdn_pack_head_f32(const float *head_f32, uint32_t n_elems,
                                   uint32_t tier, uint8_t *out_buf, size_t out_cap) {
    if (tier == KONT_EMMU_HEAD_COW_PARENT || tier == KONT_EMMU_HEAD_FAST_ELIDED) {
        return 0u; /* Strictly 0 bytes written! */
    }
    if (!head_f32 || !out_buf || n_elems == 0u || (n_elems & 31u) != 0u) return 0u;
    uint32_t n_blocks = n_elems >> 5u;

    if (tier == KONT_EMMU_HEAD_SLOW_FP16) {
        size_t need = (size_t)n_elems * 2u;
        if (out_cap < need) return 0u;
        uint16_t *dst = (uint16_t *)out_buf;
        for (uint32_t i = 0u; i < n_elems; ++i) dst[i] = emmu_f32_to_f16(head_f32[i]);
        return need;
    }
    if (tier == KONT_EMMU_HEAD_MID_Q8) {
        size_t need = (size_t)n_blocks * 34u;
        if (out_cap < need) return 0u;
        uint8_t *p = out_buf;
        for (uint32_t b = 0u; b < n_blocks; ++b) {
            const float *src = head_f32 + (size_t)b * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float d = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
            float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
            uint16_t dh = emmu_f32_to_f16(d);
            memcpy(p, &dh, 2u);
            int8_t *qs = (int8_t *)(p + 2u);
            for (uint32_t i = 0u; i < 32u; ++i) {
                int32_t q = (int32_t)lrintf(src[i] * inv_d);
                if (q < -127) q = -127;
                if (q > 127)  q = 127;
                qs[i] = (int8_t)q;
            }
            p += 34u;
        }
        return need;
    }
    if (tier == KONT_EMMU_HEAD_FAST_Q4) {
        size_t need = (size_t)n_blocks * 18u;
        if (out_cap < need) return 0u;
        uint8_t *p = out_buf;
        for (uint32_t b = 0u; b < n_blocks; ++b) {
            const float *src = head_f32 + (size_t)b * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float d = (amax > 0.0f) ? (amax / 7.0f) : 0.0f;
            float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
            uint16_t dh = emmu_f32_to_f16(d);
            memcpy(p, &dh, 2u);
            uint8_t *qs = p + 2u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                int32_t q0 = (int32_t)lrintf(src[2u * i] * inv_d) + 8;
                int32_t q1 = (int32_t)lrintf(src[2u * i + 1u] * inv_d) + 8;
                if (q0 < 1) q0 = 1; if (q0 > 15) q0 = 15;
                if (q1 < 1) q1 = 1; if (q1 > 15) q1 = 15;
                qs[i] = (uint8_t)((uint32_t)q0 | ((uint32_t)q1 << 4u));
            }
            p += 18u;
        }
        return need;
    }
    return 0u;
}

int32_t kont_emmu_gdn_unpack_head_f32(const uint8_t *in_buf, size_t in_len,
                                      uint32_t tier, const float *parent_head_f32,
                                      float *out_f32, uint32_t n_elems) {
    if (!out_f32 || n_elems == 0u || (n_elems & 31u) != 0u) return 0;
    if (tier == KONT_EMMU_HEAD_COW_PARENT) {
        if (!parent_head_f32) return 0;
        memcpy(out_f32, parent_head_f32, (size_t)n_elems * sizeof(float));
        return 1;
    }
    if (tier == KONT_EMMU_HEAD_FAST_ELIDED) {
        memset(out_f32, 0, (size_t)n_elems * sizeof(float));
        return 1;
    }
    if (!in_buf) return 0;
    uint32_t n_blocks = n_elems >> 5u;

    if (tier == KONT_EMMU_HEAD_SLOW_FP16) {
        if (in_len < (size_t)n_elems * 2u) return 0;
        const uint16_t *src = (const uint16_t *)in_buf;
        for (uint32_t i = 0u; i < n_elems; ++i) out_f32[i] = emmu_f16_to_f32(src[i]);
        return 1;
    }
    if (tier == KONT_EMMU_HEAD_MID_Q8) {
        if (in_len < (size_t)n_blocks * 34u) return 0;
        const uint8_t *p = in_buf;
        for (uint32_t b = 0u; b < n_blocks; ++b) {
            uint16_t dh;
            memcpy(&dh, p, 2u);
            float d = emmu_f16_to_f32(dh);
            const int8_t *qs = (const int8_t *)(p + 2u);
            float *dst = out_f32 + (size_t)b * 32u;
            for (uint32_t i = 0u; i < 32u; ++i) dst[i] = (float)qs[i] * d;
            p += 34u;
        }
        return 1;
    }
    if (tier == KONT_EMMU_HEAD_FAST_Q4) {
        if (in_len < (size_t)n_blocks * 18u) return 0;
        const uint8_t *p = in_buf;
        for (uint32_t b = 0u; b < n_blocks; ++b) {
            uint16_t dh;
            memcpy(&dh, p, 2u);
            float d = emmu_f16_to_f32(dh);
            const uint8_t *qs = p + 2u;
            float *dst = out_f32 + (size_t)b * 32u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                int32_t q0 = (int32_t)(qs[i] & 0x0Fu) - 8;
                int32_t q1 = (int32_t)(qs[i] >> 4u) - 8;
                dst[2u * i]      = (float)q0 * d;
                dst[2u * i + 1u] = (float)q1 * d;
            }
            p += 18u;
        }
        return 1;
    }
    return 0;
}

static inline uint32_t hamming128_scalar(const uint8_t a[16], const uint8_t b[16]) {
    uint64_t a0, a1, b0, b1;
    memcpy(&a0, a, 8u); memcpy(&a1, a + 8u, 8u);
    memcpy(&b0, b, 8u); memcpy(&b1, b + 8u, 8u);
    return (uint32_t)(__builtin_popcountll(a0 ^ b0) + __builtin_popcountll(a1 ^ b1));
}

int32_t kont_emmu_ghost_scan_top1_scalar(const kont_emmu_arena_t *a,
                                         const uint8_t query_sig[16],
                                         uint32_t req_weaver_domain,
                                         uint32_t max_hamming,
                                         kont_emmu_ghost_hit_t *out_hit) {
    if (!a || !a->plane_a || !query_sig || req_weaver_domain == 0u ||
        max_hamming > KONT_EMMU_GHOST_MAX_HAMMING || !out_hit) {
        return 0;
    }
    memset(out_hit, 0, sizeof(*out_hit));
    out_hit->best_hamming = 129u;
    out_hit->scanned_slots = a->capacity;

    for (uint32_t i = 0u; i < a->capacity; ++i) {
        const kont_emmu_read_slot_t *ra = &a->plane_a[i];
        uint32_t s0 = atomic_load_explicit((const _Atomic uint32_t *)&ra->seq_ver, memory_order_acquire);
        if ((s0 & 3u) != 0u) continue;
        if (ra->weaver_domain_tag != req_weaver_domain || ra->epoch_gen == 0u) continue;
        uint32_t d = hamming128_scalar(ra->ghost_sig, query_sig);
        uint32_t gen = ra->epoch_gen;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s1 = atomic_load_explicit((const _Atomic uint32_t *)&ra->seq_ver, memory_order_acquire);
        if (s0 != s1) continue;
        if (kont_emmu_ghost_hit_admitted(ra->weaver_domain_tag, req_weaver_domain, s0, d, max_hamming) &&
            d < out_hit->best_hamming) {
            out_hit->found = 1u;
            out_hit->best_slot = i;
            out_hit->best_hamming = d;
            out_hit->best_epoch_gen = gen;
        }
    }
    return 1;
}

int32_t kont_emmu_ghost_scan_top1_neon(const kont_emmu_arena_t *a,
                                       const uint8_t query_sig[16],
                                       uint32_t req_weaver_domain,
                                       uint32_t max_hamming,
                                       kont_emmu_ghost_hit_t *out_hit) {
#if !KONT_EMMU_HAS_NEON
    return kont_emmu_ghost_scan_top1_scalar(a, query_sig, req_weaver_domain, max_hamming, out_hit);
#else
    if (!a || !a->plane_a || !query_sig || req_weaver_domain == 0u ||
        max_hamming > KONT_EMMU_GHOST_MAX_HAMMING || !out_hit) {
        return 0;
    }
    memset(out_hit, 0, sizeof(*out_hit));
    out_hit->best_hamming = 129u;
    out_hit->scanned_slots = a->capacity;

    const uint8x16_t qv = vld1q_u8(query_sig);
    const kont_emmu_read_slot_t *base = a->plane_a;
    const uint32_t cap = a->capacity;

    for (uint32_t i = 0u; i < cap; ++i) {
        const kont_emmu_read_slot_t *ra = &base[i];
        uint32_t s0 = atomic_load_explicit((const _Atomic uint32_t *)&ra->seq_ver, memory_order_acquire);
        if ((s0 & 3u) != 0u) continue;
        if (ra->weaver_domain_tag != req_weaver_domain || ra->epoch_gen == 0u) continue;
        uint8x16_t sv = vld1q_u8(ra->ghost_sig);
        uint32_t d = (uint32_t)vaddvq_u8(vcntq_u8(veorq_u8(sv, qv)));
        if (d <= max_hamming && d < out_hit->best_hamming) {
            uint32_t gen = ra->epoch_gen;
            atomic_thread_fence(memory_order_acquire);
            uint32_t s1 = atomic_load_explicit((const _Atomic uint32_t *)&ra->seq_ver, memory_order_acquire);
            if (s0 == s1) {
                out_hit->found = 1u;
                out_hit->best_slot = i;
                out_hit->best_hamming = d;
                out_hit->best_epoch_gen = gen;
            }
        }
    }
    return 1;
#endif
}

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 11 (Rebased to ADR-0081 EMMU): Zero-Copy Unified Memory GDN State Codec,
 * Real-Weight Spectral Rho Estimator & Tier-3 Atomic Cartridge Park/Recall
 * (`csrc/core/idwr_emmu_gdn_codec.c`, strictly `< 400L`).
 */

#include "kont_idwr_head.h"
#include "kont_internal.h"
#include "kont_backend.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

/* Internal shared views of `kont_idwr_emmu_scope` exposed by `idwr_openjev_session.c`. */
int32_t kont_idwr_emmu_scope_inspect_internal(const kont_idwr_emmu_scope_t *scope,
                                              const kont_model_t **out_model,
                                              kont_arena_t **out_arena,
                                              kont_seq_t **out_seq,
                                              kont_emmu_arena_t **out_emmu,
                                              uint32_t *out_slot,
                                              uint32_t *out_domain,
                                              uint32_t *out_len,
                                              uint32_t *out_published,
                                              uint8_t out_h_spine[32],
                                              uint8_t out_ghost_sig[16]);
int32_t kont_idwr_emmu_scope_refresh_cap_internal(kont_idwr_emmu_scope_t *scope);
int32_t kont_idwr_emmu_scope_exec_handles_internal(kont_idwr_emmu_scope_t *scope,
                                                   struct kont_engine **out_eng,
                                                   struct kont_batch_ctx **out_bc,
                                                   kont_metal_openjev_head_t **out_mhead,
                                                   const kont_openjev_head_t **out_cpu_head,
                                                   const float **out_last_h,
                                                   kont_emmu_virt_cap_t **out_cap,
                                                   int32_t *out_det);

static inline float codec_f16_to_f32(uint16_t h) {
#if defined(__aarch64__) || defined(__FLT16_MANT_DIG__)
    __fp16 v;
    memcpy(&v, &h, sizeof(v));
    return (float)v;
#else
    uint32_t s = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t e = (h >> 10) & 0x1Fu;
    uint32_t m = h & 0x3FFu;
    uint32_t f = (e == 0u) ? (m ? (s | ((127u - 14u) << 23)) : s)
                           : ((e == 31u) ? (s | 0x7F800000u | (m << 13))
                                         : (s | ((e + 112u) << 23) | (m << 13)));
    float out;
    memcpy(&out, &f, sizeof(out));
    return out;
#endif
}

static inline uint16_t codec_f32_to_f16(float x) {
#if defined(__aarch64__) || defined(__FLT16_MANT_DIG__)
    __fp16 v = (__fp16)x;
    uint16_t out;
    memcpy(&out, &v, sizeof(out));
    return out;
#else
    uint32_t f;
    memcpy(&f, &x, sizeof(f));
    uint32_t s = (f >> 16) & 0x8000u;
    int32_t  e = (int32_t)((f >> 23) & 0xFFu) - 112;
    uint32_t m = (f >> 13) & 0x3FFu;
    if (e <= 0) return (uint16_t)s;
    if (e >= 31) return (uint16_t)(s | 0x7C00u);
    return (uint16_t)(s | ((uint32_t)e << 10) | m);
#endif
}

/* Exact real-weight GDN contraction factor rho_milli in [0..1000] across all SSM heads. */
uint16_t kont_idwr_emmu_compute_weight_rho_milli(const kont_model_t *m, uint32_t chunk_len,
                                                 uint32_t *out_rho_milli_per_head) {
    if (!m || !m->layer_kinds) return 0u;
    const uint32_t n_h = m->ssm_n_heads;
    uint32_t max_rho = 0u;
    uint32_t idx = 0u;
    const double L = (chunk_len > 0u) ? (double)chunk_len : 1.0;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        const float *a_sc = m->layers[l].ssm_a_scale;
        const float *a_bi = m->layers[l].ssm_a_bias;
        for (uint32_t h = 0u; h < n_h; ++h) {
            double b = a_bi ? (double)a_bi[h] : 0.0;
            double alpha;
            if (a_sc) {
                double sp = (b > 20.0) ? b : ((b < -20.0) ? exp(b) : log1p(exp(b)));
                alpha = exp((double)a_sc[h] * sp);
            } else {
                alpha = 1.0 / (1.0 + exp(-b));
            }
            if (alpha < 0.0) alpha = 0.0;
            if (alpha > 0.999999) alpha = 0.999999;
            double rho = pow(alpha, L);
            uint32_t rm = (uint32_t)llround(rho * 1000.0);
            if (rm > 1000u) rm = 1000u;
            if (out_rho_milli_per_head) out_rho_milli_per_head[idx] = rm;
            if (rm > max_rho) max_rho = rm;
            ++idx;
        }
    }
    double q16 = ((double)max_rho / 1000.0) * 65535.0;
    if (q16 > 65535.0) q16 = 65535.0;
    return (uint16_t)llround(q16);
}

static int codec_gdn_pool_xfer(const kont_idwr_emmu_scope_t *scope, int is_write,
                               float *heads_f32, float *conv_f32) {
    const kont_model_t *m = NULL;
    kont_arena_t *arena = NULL;
    kont_seq_t *seq = NULL;
    if (!kont_idwr_emmu_scope_inspect_internal(scope, &m, &arena, &seq, NULL, NULL, NULL, NULL, NULL, NULL, NULL)) {
        return 0;
    }
    if (!m || !arena || !seq || !heads_f32 || !conv_f32) return 0;
    if (!m->ssm_decoupled_pool || !arena->ssm_pool || !m->ssm_slot_offsets) return 0;
    if (seq->ssm_slot_id < 0 || m->ssm_head_k_dim != 128u || m->ssm_head_v_dim != 128u) return 0;

    const uint32_t n_h = m->ssm_n_heads;
    const uint32_t n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t D_qkv = 2u * n_k * 128u + n_h * 128u;
    const uint32_t conv_elems = ((m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 0u) * D_qkv;
    const size_t conv_bytes = (size_t)conv_elems * sizeof(float);
    uint8_t *slot_base = arena->ssm_pool->slab_mem +
                         (size_t)seq->ssm_slot_id * (size_t)arena->ssm_pool->bytes_per_block;

    uint32_t ssm_l = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (!m->layer_kinds || m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        uint8_t *lbase = slot_base + m->ssm_slot_offsets[l];
        float *c_ptr = conv_f32 + (size_t)ssm_l * (size_t)conv_elems;
        if (is_write) memcpy(lbase, c_ptr, conv_bytes);
        else          memcpy(c_ptr, lbase, conv_bytes);

        uint8_t *s_reg = lbase + conv_bytes;
        float *h_base = heads_f32 + (size_t)ssm_l * (size_t)n_h * 16384u;
        if (m->ssm_state_mode == 2u) {
            int8_t *s_q8 = (int8_t *)s_reg;
            uint16_t *s_sc = (uint16_t *)(s_reg + (size_t)n_h * 16384u);
            for (uint32_t h = 0u; h < n_h; ++h) {
                int8_t *hq = s_q8 + (size_t)h * 16384u;
                uint16_t *hs = s_sc + (size_t)h * 256u;
                float *hf = h_base + (size_t)h * 16384u;
                if (!is_write) {
                    for (uint32_t q = 0u; q < 2u; ++q) {
                        for (uint32_t j = 0u; j < 128u; ++j) {
                            float sc = codec_f16_to_f32(hs[q * 128u + j]);
                            for (uint32_t ii = 0u; ii < 64u; ++ii) {
                                uint32_t off = (q * 64u + ii) * 128u + j;
                                hf[off] = (float)hq[off] * sc;
                            }
                        }
                    }
                } else {
                    for (uint32_t q = 0u; q < 2u; ++q) {
                        for (uint32_t j = 0u; j < 128u; ++j) {
                            float amax = 0.0f;
                            for (uint32_t ii = 0u; ii < 64u; ++ii) {
                                float a = fabsf(hf[(q * 64u + ii) * 128u + j]);
                                if (a > amax) amax = a;
                            }
                            float sc = amax * (1.0f / 127.0f);
                            float inv = (amax > 1e-12f) ? (127.0f / amax) : 0.0f;
                            hs[q * 128u + j] = codec_f32_to_f16(sc);
                            for (uint32_t ii = 0u; ii < 64u; ++ii) {
                                uint32_t off = (q * 64u + ii) * 128u + j;
                                float v = rintf(hf[off] * inv);
                                if (v > 127.0f) v = 127.0f;
                                if (v < -127.0f) v = -127.0f;
                                hq[off] = (int8_t)(int)v;
                            }
                        }
                    }
                }
            }
        } else if (m->ssm_state_mode == 1u) {
            uint16_t *s16 = (uint16_t *)s_reg;
            size_t tot = (size_t)n_h * 16384u;
            if (!is_write) {
                for (size_t i = 0u; i < tot; ++i) h_base[i] = codec_f16_to_f32(s16[i]);
            } else {
                for (size_t i = 0u; i < tot; ++i) s16[i] = codec_f32_to_f16(h_base[i]);
            }
        } else {
            size_t tot_b = (size_t)n_h * 16384u * sizeof(float);
            if (!is_write) memcpy(h_base, s_reg, tot_b);
            else           memcpy(s_reg, h_base, tot_b);
        }
        ++ssm_l;
    }
    return 1;
}

int32_t kont_idwr_emmu_scope_extract_gdn_f32(const kont_idwr_emmu_scope_t *scope,
                                             float *out_heads_f32,
                                             float *out_conv_f32) {
    return codec_gdn_pool_xfer(scope, 0, out_heads_f32, out_conv_f32);
}

int32_t kont_idwr_emmu_scope_park_cartridge(kont_idwr_emmu_scope_t *scope,
                                            const char *cart_path,
                                            uint32_t chunk_len,
                                            const float *parent_heads_f32,
                                            const uint8_t *parent_h_spine,
                                            uint32_t verify_and_escape,
                                            uint32_t nvme_block_id,
                                            kont_emmu_strat_summary_t *out_strat,
                                            kont_emmu_cart_stats_t *out_cart) {
    const kont_model_t *m = NULL;
    kont_emmu_arena_t *emmu = NULL;
    uint32_t slot = 0u, domain = 0u, slen = 0u, pub = 0u;
    uint8_t h_spine[32], ghost_sig[16];
    if (!cart_path || !kont_idwr_emmu_scope_inspect_internal(scope, &m, NULL, NULL, &emmu,
                                                             &slot, &domain, &slen, &pub, h_spine, ghost_sig) || !pub) {
        return 0;
    }
    const uint32_t n_ssm = m->ssm_n_layers;
    const uint32_t n_heads_tot = n_ssm * m->ssm_n_heads;
    const uint32_t D_qkv = 2u * kont_model_ssm_n_k_heads(m) * 128u + m->ssm_n_heads * 128u;
    const uint32_t conv_per_l = ((m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 0u) * D_qkv;
    const uint32_t conv_tot = n_ssm * conv_per_l;
    if (n_heads_tot == 0u || conv_tot == 0u) return 0;

    float *heads = (float *)malloc((size_t)n_heads_tot * 16384u * sizeof(float));
    float *conv  = (float *)malloc((size_t)conv_tot * sizeof(float));
    uint32_t *rho_milli   = (uint32_t *)calloc(n_heads_tot, sizeof(uint32_t));
    uint32_t *delta_milli = (uint32_t *)calloc(n_heads_tot, sizeof(uint32_t));
    uint8_t  *tiers       = (uint8_t *)calloc(n_heads_tot, sizeof(uint8_t));
    int ok = (heads && conv && rho_milli && delta_milli && tiers);

    if (ok) ok = codec_gdn_pool_xfer(scope, 0, heads, conv);
    if (ok) {
        uint32_t eff_chunk = (chunk_len > 0u) ? chunk_len : slen;
        (void)kont_idwr_emmu_compute_weight_rho_milli(m, eff_chunk, rho_milli);
        for (uint32_t i = 0u; i < n_heads_tot; ++i) {
            if (parent_heads_f32) {
                const float *cur = heads + (size_t)i * 16384u;
                const float *par = parent_heads_f32 + (size_t)i * 16384u;
                double d2 = 0.0, p2 = 0.0;
                for (uint32_t e = 0u; e < 16384u; ++e) {
                    double diff = (double)cur[e] - (double)par[e];
                    d2 += diff * diff;
                    p2 += (double)par[e] * (double)par[e];
                }
                double rel = sqrt(d2) / (sqrt(p2) + 1e-6);
                uint32_t dm = (uint32_t)llround(rel * 1000.0);
                delta_milli[i] = (dm > 1000u) ? 1000u : dm;
            } else {
                delta_milli[i] = 1000u;
            }
        }
        kont_emmu_strat_summary_t ssum;
        ok = kont_emmu_plan_gdn_strat(rho_milli, delta_milli, n_heads_tot, eff_chunk,
                                      (parent_heads_f32 && parent_h_spine) ? 1u : 0u,
                                      tiers, &ssum);
        if (ok && out_strat) *out_strat = ssum;
    }
    if (ok) {
        uint8_t zero32[32];
        memset(zero32, 0, sizeof(zero32));
        ok = kont_emmu_cart_save_atomic(cart_path, domain, h_spine,
                                        parent_h_spine ? parent_h_spine : zero32,
                                        ghost_sig, tiers, heads, n_heads_tot, 16384u,
                                        conv, conv_tot, out_cart);
    }
    if (ok && verify_and_escape) {
        ok = kont_emmu_ecore_verify_milestone(emmu, slot) &&
             kont_emmu_ecore_symbolic_escape(emmu, slot, 1u, nvme_block_id);
    }

    free(heads);
    free(conv);
    free(rho_milli);
    free(delta_milli);
    free(tiers);
    return ok ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_repark_symbolic(kont_idwr_emmu_scope_t *scope,
                                             uint32_t nvme_block_id) {
    kont_emmu_arena_t *emmu = NULL;
    uint32_t slot = 0u, pub = 0u;
    if (!kont_idwr_emmu_scope_inspect_internal(scope, NULL, NULL, NULL, &emmu,
                                               &slot, NULL, NULL, &pub, NULL, NULL) || !pub) {
        return 0;
    }
    return (kont_emmu_ecore_verify_milestone(emmu, slot) &&
            kont_emmu_ecore_symbolic_escape(emmu, slot, 1u, nvme_block_id)) ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_recall_cartridge(kont_idwr_emmu_scope_t *scope,
                                              uint32_t req_weaver_domain,
                                              const char *cart_path,
                                              const float *parent_heads_f32,
                                              const uint8_t *parent_h_spine,
                                              kont_emmu_cart_stats_t *out_cart) {
    const kont_model_t *m = NULL;
    kont_seq_t *seq = NULL;
    kont_emmu_arena_t *emmu = NULL;
    uint32_t slot = 0u, pub = 0u;
    uint8_t h_spine[32];
    if (!cart_path || !kont_idwr_emmu_scope_inspect_internal(scope, &m, NULL, &seq, &emmu,
                                                             &slot, NULL, NULL, &pub, h_spine, NULL) || !pub) {
        return 0;
    }
    const uint32_t n_ssm = m->ssm_n_layers;
    const uint32_t n_heads_tot = n_ssm * m->ssm_n_heads;
    const uint32_t D_qkv = 2u * kont_model_ssm_n_k_heads(m) * 128u + m->ssm_n_heads * 128u;
    const uint32_t conv_per_l = ((m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 0u) * D_qkv;
    const uint32_t conv_tot = n_ssm * conv_per_l;
    if (n_heads_tot == 0u || conv_tot == 0u) return 0;

    float *heads = (float *)malloc((size_t)n_heads_tot * 16384u * sizeof(float));
    float *conv  = (float *)malloc((size_t)conv_tot * sizeof(float));
    int ok = (heads && conv);
    if (ok) {
        uint8_t zero32[32];
        memset(zero32, 0, sizeof(zero32));
        ok = kont_emmu_cart_restore_mmap(cart_path, req_weaver_domain, h_spine,
                                         parent_h_spine ? parent_h_spine : zero32,
                                         parent_heads_f32, heads, n_heads_tot, 16384u,
                                         conv, conv_tot, out_cart);
    }
    if (ok) ok = codec_gdn_pool_xfer(scope, 1, heads, conv);
    if (ok) {
        uint32_t ssm_sid = (seq->ssm_slot_id >= 0) ? (uint32_t)seq->ssm_slot_id : 0u;
        ok = kont_emmu_ecore_deterministic_recall(emmu, slot, h_spine, ssm_sid);
    }
    if (ok) ok = kont_idwr_emmu_scope_refresh_cap_internal(scope);

    free(heads);
    free(conv);
    return ok ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_ghost_lookup(const kont_emmu_arena_t *emmu,
                                          const uint8_t query_sig[16],
                                          uint32_t req_weaver_domain,
                                          uint32_t max_hamming,
                                          kont_emmu_ghost_hit_t *out_hit) {
    if (!emmu || !query_sig || !out_hit) return 0;
    return kont_emmu_ghost_scan_top1_neon(emmu, query_sig, req_weaver_domain, max_hamming, out_hit);
}

int32_t kont_idwr_emmu_scope_park_pack(kont_idwr_emmu_scope_t *scope,
                                       kont_emmu_packstore_t *pack,
                                       uint32_t chunk_len,
                                       const float *parent_heads_f32,
                                       const uint8_t *parent_h_spine,
                                       uint32_t verify_and_escape,
                                       uint32_t nvme_block_id,
                                       kont_emmu_strat_summary_t *out_strat,
                                       kont_emmu_pack_stats_t *out_stats) {
    const kont_model_t *m = NULL;
    kont_emmu_arena_t *emmu = NULL;
    uint32_t slot = 0u, domain = 0u, slen = 0u, pub = 0u;
    uint8_t h_spine[32], ghost_sig[16];
    if (!pack || !kont_idwr_emmu_scope_inspect_internal(scope, &m, NULL, NULL, &emmu,
                                                        &slot, &domain, &slen, &pub, h_spine, ghost_sig) || !pub) {
        return 0;
    }
    const uint32_t n_ssm = m->ssm_n_layers;
    const uint32_t n_heads_tot = n_ssm * m->ssm_n_heads;
    const uint32_t D_qkv = 2u * kont_model_ssm_n_k_heads(m) * 128u + m->ssm_n_heads * 128u;
    const uint32_t conv_per_l = ((m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 0u) * D_qkv;
    const uint32_t conv_tot = n_ssm * conv_per_l;
    if (n_heads_tot == 0u || conv_tot == 0u) return 0;

    float *heads = (float *)malloc((size_t)n_heads_tot * 16384u * sizeof(float));
    float *conv  = (float *)malloc((size_t)conv_tot * sizeof(float));
    uint32_t *rho_milli   = (uint32_t *)calloc(n_heads_tot, sizeof(uint32_t));
    uint32_t *delta_milli = (uint32_t *)calloc(n_heads_tot, sizeof(uint32_t));
    uint8_t  *tiers       = (uint8_t *)calloc(n_heads_tot, sizeof(uint8_t));
    int ok = (heads && conv && rho_milli && delta_milli && tiers);

    if (ok) ok = codec_gdn_pool_xfer(scope, 0, heads, conv);
    if (ok) {
        uint32_t eff_chunk = (chunk_len > 0u) ? chunk_len : slen;
        (void)kont_idwr_emmu_compute_weight_rho_milli(m, eff_chunk, rho_milli);
        for (uint32_t i = 0u; i < n_heads_tot; ++i) {
            if (parent_heads_f32) {
                const float *cur = heads + (size_t)i * 16384u;
                const float *par = parent_heads_f32 + (size_t)i * 16384u;
                double d2 = 0.0, p2 = 0.0;
                for (uint32_t e = 0u; e < 16384u; ++e) {
                    double diff = (double)cur[e] - (double)par[e];
                    d2 += diff * diff;
                    p2 += (double)par[e] * (double)par[e];
                }
                uint32_t dm = (uint32_t)llround((sqrt(d2) / (sqrt(p2) + 1e-6)) * 1000.0);
                delta_milli[i] = (dm > 1000u) ? 1000u : dm;
            } else {
                delta_milli[i] = 1000u;
            }
        }
        kont_emmu_strat_summary_t ssum;
        ok = kont_emmu_plan_gdn_strat(rho_milli, delta_milli, n_heads_tot, eff_chunk,
                                      (parent_heads_f32 && parent_h_spine) ? 1u : 0u,
                                      tiers, &ssum);
        if (ok && out_strat) *out_strat = ssum;
    }
    if (ok) {
        uint8_t zero32[32];
        memset(zero32, 0, sizeof(zero32));
        ok = kont_emmu_pack_put(pack, domain, h_spine,
                                parent_h_spine ? parent_h_spine : zero32,
                                ghost_sig, tiers, heads, n_heads_tot, 16384u,
                                conv, conv_tot, out_stats);
    }
    if (ok && verify_and_escape) {
        ok = kont_emmu_ecore_verify_milestone(emmu, slot) &&
             kont_emmu_ecore_symbolic_escape(emmu, slot, 1u, nvme_block_id);
    }

    free(heads);
    free(conv);
    free(rho_milli);
    free(delta_milli);
    free(tiers);
    return ok ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_recall_pack(kont_idwr_emmu_scope_t *scope,
                                         kont_emmu_packstore_t *pack,
                                         uint32_t req_weaver_domain,
                                         const float *parent_heads_f32,
                                         const uint8_t *parent_h_spine,
                                         kont_emmu_pack_stats_t *out_stats) {
    const kont_model_t *m = NULL;
    kont_seq_t *seq = NULL;
    kont_emmu_arena_t *emmu = NULL;
    uint32_t slot = 0u, pub = 0u;
    uint8_t h_spine[32];
    if (!pack || !kont_idwr_emmu_scope_inspect_internal(scope, &m, NULL, &seq, &emmu,
                                                        &slot, NULL, NULL, &pub, h_spine, NULL) || !pub) {
        return 0;
    }
    const uint32_t n_ssm = m->ssm_n_layers;
    const uint32_t n_heads_tot = n_ssm * m->ssm_n_heads;
    const uint32_t D_qkv = 2u * kont_model_ssm_n_k_heads(m) * 128u + m->ssm_n_heads * 128u;
    const uint32_t conv_per_l = ((m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 0u) * D_qkv;
    const uint32_t conv_tot = n_ssm * conv_per_l;
    if (n_heads_tot == 0u || conv_tot == 0u) return 0;

    float *heads = (float *)malloc((size_t)n_heads_tot * 16384u * sizeof(float));
    float *conv  = (float *)malloc((size_t)conv_tot * sizeof(float));
    int ok = (heads && conv);
    if (ok) {
        uint8_t zero32[32];
        memset(zero32, 0, sizeof(zero32));
        ok = kont_emmu_pack_restore(pack, req_weaver_domain, h_spine,
                                    parent_h_spine ? parent_h_spine : zero32,
                                    parent_heads_f32, heads, n_heads_tot, 16384u,
                                    conv, conv_tot, out_stats);
    }
    if (ok) ok = codec_gdn_pool_xfer(scope, 1, heads, conv);
    if (ok) {
        uint32_t ssm_sid = (seq->ssm_slot_id >= 0) ? (uint32_t)seq->ssm_slot_id : 0u;
        ok = kont_emmu_ecore_deterministic_recall(emmu, slot, h_spine, ssm_sid);
    }
    if (ok) ok = kont_idwr_emmu_scope_refresh_cap_internal(scope);

    free(heads);
    free(conv);
    return ok ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_pack_retract_and_compact(kont_idwr_emmu_scope_t *scope,
                                                      kont_emmu_packstore_t *pack,
                                                      uint32_t req_weaver_domain,
                                                      kont_emmu_pack_stats_t *out_stats) {
    uint32_t domain = 0u, pub = 0u;
    uint8_t h_spine[32];
    if (!pack || req_weaver_domain == 0u ||
        !kont_idwr_emmu_scope_inspect_internal(scope, NULL, NULL, NULL, NULL,
                                               NULL, &domain, NULL, &pub, h_spine, NULL) ||
        !pub || domain != req_weaver_domain) {
        return 0;
    }
    if (!kont_emmu_pack_dred_retract(pack, req_weaver_domain, h_spine)) return 0;
    return kont_emmu_pack_compact_atomic(pack, out_stats) ? 1 : 0;
}

int32_t kont_idwr_emmu_scope_generate_tokens(kont_idwr_emmu_scope_t *scope,
                                             uint32_t req_weaver_domain,
                                             const int32_t *prompt_tokens,
                                             uint32_t n_prompt,
                                             uint32_t max_new_tokens,
                                             int32_t eos_token_id,
                                             int32_t *out_tokens,
                                             uint32_t *out_n_generated) {
    const kont_model_t *m = NULL;
    kont_seq_t *seq = NULL;
    kont_engine_t *eng = NULL;
    kont_batch_ctx_t *bc = NULL;
    uint32_t domain = 0u, slen = 0u, pub = 0u;
    int32_t det = 1;
    if (!prompt_tokens || n_prompt == 0u || !out_tokens || max_new_tokens == 0u ||
        max_new_tokens > 256u || !out_n_generated || req_weaver_domain == 0u) {
        return 0;
    }
    *out_n_generated = 0u;
    if (!kont_idwr_emmu_scope_inspect_internal(scope, &m, NULL, &seq, NULL,
                                               NULL, &domain, &slen, &pub, NULL, NULL) ||
        !pub || domain != req_weaver_domain || !m || !seq) {
        return 0;
    }
    if (!kont_idwr_emmu_scope_exec_handles_internal(scope, &eng, &bc, NULL, NULL, NULL, NULL, &det) ||
        !eng || !bc) {
        return 0;
    }
    kont_seq_t *gseq = kont_seq_fork(seq);
    if (!gseq) return 0;
    int ok = 1;
    uint32_t tpb = kont_model_tokens_per_block(m);
    uint32_t need = (slen + n_prompt + max_new_tokens + tpb - 1u) / tpb;
    if (need == 0u) need = 1u;
    while (kont_seq_block_count(gseq) < need) {
        if (kont_seq_append_new_block(gseq) < 0) { ok = 0; break; }
    }
    uint32_t cur_pos = slen;
    uint32_t off = 0u;
    uint32_t last_row = 0u;
    while (ok && off < n_prompt) {
        uint32_t chunk = n_prompt - off;
        if (chunk > bc->max_batch) chunk = bc->max_batch;
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < chunk; ++i) {
            int32_t want_l = ((off + i + 1u) == n_prompt) ? 1 : 0;
            if (kont_batch_push_ex(bc, gseq, cur_pos + i, prompt_tokens[off + i], NULL, want_l) < 0) {
                ok = 0;
                break;
            }
        }
        if (ok) {
            kont_batch_set_layer_slice_plan(bc, 0u, 0u, 0u);
            if (kont_engine_batch_exec(eng, bc, det, ((off + chunk) == n_prompt) ? 1 : 0) != (int32_t)chunk) ok = 0;
        }
        last_row = chunk - 1u;
        cur_pos += chunk;
        off += chunk;
    }
    uint32_t n_gen = 0u;
    if (ok) {
        int32_t tok = kont_batch_result_token(bc, last_row);
        out_tokens[n_gen++] = tok;
        for (uint32_t s = 1u; s < max_new_tokens; ++s) {
            if (eos_token_id >= 0 && tok == eos_token_id) break;
            kont_batch_reset(bc);
            if (kont_batch_push_ex(bc, gseq, cur_pos, tok, NULL, 1) < 0) { ok = 0; break; }
            kont_batch_set_layer_slice_plan(bc, 0u, 0u, 0u);
            if (kont_engine_batch_exec(eng, bc, det, 1) != 1) { ok = 0; break; }
            ++cur_pos;
            tok = kont_batch_result_token(bc, 0u);
            out_tokens[n_gen++] = tok;
        }
    }
    kont_seq_release_all(gseq);
    if (!ok) return 0;
    *out_n_generated = n_gen;
    return 1;
}

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Native Zero-Python Looped Recurrent Latent Depth Engine (`Looped-Qwen3.8-27B`)
 * (`csrc/core/looped_depth.c`):
 *   - Real HuggingFace `v3.1/ckpt_200.safetensors` overlay loader (zero base duplication)
 *   - Deterministic synthetic overlay constructor (step-0 zero-gate & perturbed active)
 *   - Pre-folded per-pass `WorkspaceEntry`, `CrossPassMixer`, Pass-Gated LoRA, Coda LoRA
 *   - Runtime pass switching (`T in 1..max_passes`) & `LoopCD-Hidden` contrastive exit
 *   - Optional blockwise signed FWHT Hadamard attachment (`hadamard_block`, `hadamard_signs`)
 */

#include "looped_depth.h"
#include "qwen35_ops.h"

#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static uint64_t lp_splitmix64(uint64_t *st) {
    uint64_t z = (*st += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

/* Page-aligned shared allocator for buffers >= 1 OS page so Apple Silicon Metal
 * wraps Looped T=3 overlay weights zero-copy via `newBufferWithBytesNoCopy`,
 * eliminating ~300-450 MB of duplicate anonymous `phys_footprint` on 27B. */
static float *lp_alloc_shared_f32(size_t n) {
    if (n == 0u) return NULL;
    size_t bytes = n * sizeof(float);
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    if (bytes >= psz) {
        size_t aligned = (bytes + psz - 1u) & ~(psz - 1u);
        void *p = NULL;
        if (posix_memalign(&p, psz, aligned) == 0 && p != NULL) {
            if (aligned > bytes) memset((uint8_t *)p + bytes, 0, aligned - bytes);
            return (float *)p;
        }
    }
    return kont_alloc_aligned_f32(n);
}

static float *lp_alloc_zero(size_t n) {
    if (n == 0u) return NULL;
    float *p = lp_alloc_shared_f32(n);
    if (p) memset(p, 0, n * sizeof(float));
    return p;
}

static float *lp_alloc_ones(size_t n) {
    float *p = lp_alloc_shared_f32(n);
    if (!p) return NULL;
    for (size_t i = 0u; i < n; ++i) p[i] = 1.0f;
    return p;
}

static float *lp_alloc_seeded(size_t n, float scale, uint64_t *rng) {
    if (n == 0u) return NULL;
    float *p = lp_alloc_shared_f32(n);
    if (!p) return NULL;
    for (size_t i = 0u; i < n; ++i) {
        uint32_t r = (uint32_t)(lp_splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = u * scale;
    }
    return p;
}

static uint16_t *lp_alloc_shared_u16(size_t n) {
    if (n == 0u) return NULL;
    size_t bytes = n * sizeof(uint16_t);
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    if (bytes >= psz) {
        size_t aligned = (bytes + psz - 1u) & ~(psz - 1u);
        void *p = NULL;
        if (posix_memalign(&p, psz, aligned) == 0 && p != NULL) {
            if (aligned > bytes) memset((uint8_t *)p + bytes, 0, aligned - bytes);
            return (uint16_t *)p;
        }
    }
    return (uint16_t *)kont_alloc_aligned_u8(bytes);
}

static uint16_t *lp_alloc_zero_bf16(size_t n) {
    if (n == 0u) return NULL;
    uint16_t *p = lp_alloc_shared_u16(n);
    if (p) memset(p, 0, n * sizeof(uint16_t));
    return p;
}

static uint16_t *lp_alloc_seeded_bf16(size_t n, float scale, uint64_t *rng) {
    if (n == 0u) return NULL;
    uint16_t *p = lp_alloc_shared_u16(n);
    if (!p) return NULL;
    for (size_t i = 0u; i < n; ++i) {
        uint32_t r = (uint32_t)(lp_splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = kont_pack_bf16(u * scale);
    }
    return p;
}

static void lora_pair_free(kont_lora_pair_t *lp) {
    if (!lp) return;
    free(lp->lora_a_bf16);
    free(lp->lora_b_bf16);
    free(lp->pass_delta);
    free(lp->rem_delta);
    for (uint32_t i = 0u; i < KONT_LOOP_MAX_PASSES; ++i) free(lp->gate_scale[i]);
    memset(lp, 0, sizeof(*lp));
}

static void layer_lora_free(kont_loop_layer_lora_t *ll) {
    if (!ll) return;
    lora_pair_free(&ll->ssm_qkv);
    lora_pair_free(&ll->ssm_a);
    lora_pair_free(&ll->ssm_b);
    lora_pair_free(&ll->ssm_o);
    lora_pair_free(&ll->q);
    lora_pair_free(&ll->k);
    lora_pair_free(&ll->v);
    lora_pair_free(&ll->o);
    lora_pair_free(&ll->mlp_up);
    lora_pair_free(&ll->mlp_down);
}

void kont_looped_adapter_destroy(struct kont_looped_adapter *ad) {
    if (!ad) return;
    free(ad->ws.norm_s);
    free(ad->ws.norm_a);
    free(ad->ws.entry_a);
    free(ad->ws.entry_b);
    free(ad->ws.g_state_base);
    free(ad->ws.g_state_pass);
    free(ad->ws.g_state_rem);
    free(ad->ws.g_mix_base);
    free(ad->ws.g_mix_pass);
    free(ad->ws.g_mix_rem);
    for (uint32_t p = 0u; p < KONT_LOOP_MAX_PASSES; ++p) {
        free(ad->ws.gs_eff[p]);
        free(ad->ws.gm_eff[p]);
    }
    if (ad->mixers) {
        for (uint32_t j = 0u; j < ad->n_core; ++j) {
            kont_cross_pass_mixer_t *mx = &ad->mixers[j];
            free(mx->norm);
            free(mx->mix_a);
            free(mx->mix_b);
            free(mx->delta_kappa);
            free(mx->dkappa_pass);
            free(mx->dkappa_rem);
            free(mx->gamma);
            free(mx->gamma_pass);
            free(mx->gamma_rem);
            for (uint32_t p = 0u; p < KONT_LOOP_MAX_PASSES; ++p) {
                free(mx->one_plus_dk[p]);
                free(mx->g_eff[p]);
            }
        }
        free(ad->mixers);
    }
    if (ad->core_lora) {
        for (uint32_t j = 0u; j < ad->n_core; ++j) layer_lora_free(&ad->core_lora[j]);
        free(ad->core_lora);
    }
    if (ad->coda_lora) {
        for (uint32_t k = 0u; k < ad->coda_lora_layers; ++k) layer_lora_free(&ad->coda_lora[k]);
        free(ad->coda_lora);
    }
    free(ad);
}

/* =========================================================================
 * Pre-Folding Pass/Remaining Gate Tables for Active Pass Count T
 * ========================================================================= */

static int32_t lora_pair_refold(kont_lora_pair_t *lp, uint32_t n_extra, int is_coda) {
    if (!lp || !lp->present || lp->rank == 0u || !lp->lora_b_bf16) return 1;
    const float scale = (lp->alpha > 0.0f) ? (lp->alpha / (float)lp->rank) : 1.0f;
    if (is_coda) {
        if (!lp->gate_scale[0]) {
            lp->gate_scale[0] = (float *)calloc(lp->rank, sizeof(float));
            if (!lp->gate_scale[0]) return 0;
        }
        for (uint32_t r = 0u; r < lp->rank; ++r) lp->gate_scale[0][r] = scale;
        return 1;
    }
    for (uint32_t p_idx = 0u; p_idx < n_extra; ++p_idx) {
        const uint32_t rem_idx = (n_extra - 1u) - p_idx;
        if (!lp->gate_scale[p_idx]) {
            lp->gate_scale[p_idx] = (float *)calloc(lp->rank, sizeof(float));
            if (!lp->gate_scale[p_idx]) return 0;
        }
        const int has_gate = (lp->pass_delta && lp->rem_delta &&
                              p_idx < lp->pass_rows && rem_idx < lp->pass_rows);
        for (uint32_t r = 0u; r < lp->rank; ++r) {
            float g = has_gate
                ? (1.0f + lp->pass_delta[(size_t)p_idx * lp->rank + r]
                        + lp->rem_delta[(size_t)rem_idx * lp->rank + r])
                : 1.0f;
            lp->gate_scale[p_idx][r] = scale * g;
        }
    }
    return 1;
}

static int32_t layer_lora_refold(kont_loop_layer_lora_t *ll, uint32_t n_extra, int is_coda) {
    return lora_pair_refold(&ll->ssm_qkv, n_extra, is_coda) &&
           lora_pair_refold(&ll->ssm_a,   n_extra, is_coda) &&
           lora_pair_refold(&ll->ssm_b,   n_extra, is_coda) &&
           lora_pair_refold(&ll->ssm_o,   n_extra, is_coda) &&
           lora_pair_refold(&ll->q,       n_extra, is_coda) &&
           lora_pair_refold(&ll->k,       n_extra, is_coda) &&
           lora_pair_refold(&ll->v,       n_extra, is_coda) &&
           lora_pair_refold(&ll->o,       n_extra, is_coda) &&
           lora_pair_refold(&ll->mlp_up,  n_extra, is_coda) &&
           lora_pair_refold(&ll->mlp_down,n_extra, is_coda);
}

int32_t kont_looped_adapter_refold(struct kont_looped_adapter *ad) {
    if (!ad || ad->active_passes < 1u || ad->active_passes > ad->max_passes) return 0;
    const uint32_t n_extra = ad->active_passes - 1u;
    const uint32_t H = ad->ws.hidden_dim;
    for (uint32_t p_idx = 0u; p_idx < n_extra; ++p_idx) {
        const uint32_t rem_idx = (n_extra - 1u) - p_idx;
        if (!ad->ws.gs_eff[p_idx]) ad->ws.gs_eff[p_idx] = lp_alloc_shared_f32(H);
        if (!ad->ws.gm_eff[p_idx]) ad->ws.gm_eff[p_idx] = lp_alloc_shared_f32(H);
        if (!ad->ws.gs_eff[p_idx] || !ad->ws.gm_eff[p_idx]) return 0;
        const uint32_t pi = (ad->ws.pass_rows > 0u && p_idx < ad->ws.pass_rows) ? p_idx : 0u;
        const uint32_t ri = (ad->ws.pass_rows > 0u && rem_idx < ad->ws.pass_rows) ? rem_idx : 0u;
        for (uint32_t i = 0u; i < H; ++i) {
            float gs = ad->ws.g_state_base[i]
                     + (ad->ws.g_state_pass ? ad->ws.g_state_pass[(size_t)pi * H + i] : 0.0f)
                     + (ad->ws.g_state_rem  ? ad->ws.g_state_rem[(size_t)ri * H + i]  : 0.0f);
            float gm = ad->ws.g_mix_base[i]
                     + (ad->ws.g_mix_pass ? ad->ws.g_mix_pass[(size_t)pi * H + i] : 0.0f)
                     + (ad->ws.g_mix_rem  ? ad->ws.g_mix_rem[(size_t)ri * H + i]  : 0.0f);
            ad->ws.gs_eff[p_idx][i] = tanhf(gs);
            ad->ws.gm_eff[p_idx][i] = gm;
        }
    }
    for (uint32_t j = 0u; j < ad->n_core; ++j) {
        kont_cross_pass_mixer_t *mx = &ad->mixers[j];
        for (uint32_t p_idx = 0u; p_idx < n_extra; ++p_idx) {
            const uint32_t rem_idx = (n_extra - 1u) - p_idx;
            if (!mx->one_plus_dk[p_idx]) mx->one_plus_dk[p_idx] = lp_alloc_shared_f32(H);
            if (!mx->g_eff[p_idx])       mx->g_eff[p_idx]       = lp_alloc_shared_f32(H);
            if (!mx->one_plus_dk[p_idx] || !mx->g_eff[p_idx]) return 0;
            const uint32_t pi = (mx->pass_rows > 0u && p_idx < mx->pass_rows) ? p_idx : 0u;
            const uint32_t ri = (mx->pass_rows > 0u && rem_idx < mx->pass_rows) ? rem_idx : 0u;
            for (uint32_t i = 0u; i < H; ++i) {
                float dk = mx->delta_kappa[i]
                         + (mx->dkappa_pass ? mx->dkappa_pass[(size_t)pi * H + i] : 0.0f)
                         + (mx->dkappa_rem  ? mx->dkappa_rem[(size_t)ri * H + i]  : 0.0f);
                float gm = mx->gamma[i]
                         + (mx->gamma_pass ? mx->gamma_pass[(size_t)pi * H + i] : 0.0f)
                         + (mx->gamma_rem  ? mx->gamma_rem[(size_t)ri * H + i]  : 0.0f);
                mx->one_plus_dk[p_idx][i] = 1.0f + dk;
                mx->g_eff[p_idx][i]       = gm;
            }
        }
        if (!layer_lora_refold(&ad->core_lora[j], n_extra, 0)) return 0;
    }
    for (uint32_t k = 0u; k < ad->coda_lora_layers; ++k) {
        if (!layer_lora_refold(&ad->coda_lora[k], n_extra, 1)) return 0;
    }
    if (ad->active_passes > 1u) {
        ad->folded_for_passes = ad->active_passes;
    }
    atomic_fetch_add_explicit(&ad->fold_epoch, 1ULL, memory_order_release);
    return 1;
}

/* =========================================================================
 * Exact CPU 0-ULP Looped Depth Operators
 * ========================================================================= */

static void lp_rms_norm_f32(const float *x, const float *w, float *out, uint32_t H, float eps) {
    float ssq = 0.0f;
    for (uint32_t i = 0u; i < H; ++i) ssq += x[i] * x[i];
    float inv = 1.0f / sqrtf(ssq / (float)H + eps);
    for (uint32_t i = 0u; i < H; ++i) out[i] = (x[i] * inv) * w[i];
}

static float lp_rms_f32(const float *x, uint32_t H, float eps) {
    float ssq = 0.0f;
    for (uint32_t i = 0u; i < H; ++i) ssq += x[i] * x[i];
    return sqrtf(ssq / (float)H + eps);
}

static void lp_matvec_f32(const float *x, const float *w, float *y, uint32_t rows, uint32_t cols) {
    for (uint32_t r = 0u; r < rows; ++r) {
        const float *wr = w + (size_t)r * cols;
        float acc = 0.0f;
        for (uint32_t c = 0u; c < cols; ++c) acc += x[c] * wr[c];
        y[r] = acc;
    }
}

void kont_looped_workspace_entry_f32(const kont_workspace_entry_t *ws, uint32_t p_idx,
                                     const float *anchor, const float *s_prev, float *out,
                                     uint32_t B, uint32_t H, float *tmp_2h, float *tmp_r) {
    const uint32_t R = ws->entry_rank;
    const float *gs = ws->gs_eff[p_idx];
    const float *gm = ws->gm_eff[p_idx];
    for (uint32_t b = 0u; b < B; ++b) {
        const float *ab = anchor + (size_t)b * H;
        const float *sb = s_prev + (size_t)b * H;
        float       *ob = out    + (size_t)b * H;
        float *ns = tmp_2h;
        float *na = tmp_2h + H;
        lp_rms_norm_f32(sb, ws->norm_s, ns, H, 1e-5f);
        lp_rms_norm_f32(ab, ws->norm_a, na, H, 1e-5f);
        float scale = lp_rms_f32(ab, H, 1e-6f) / lp_rms_f32(ns, H, 1e-6f);
        if (R > 0u && ws->entry_a && ws->entry_b) {
            lp_matvec_f32(tmp_2h, ws->entry_a, tmp_r, R, 2u * H);
            for (uint32_t i = 0u; i < H; ++i) {
                const float *eb = ws->entry_b + (size_t)i * R;
                float delta = 0.0f;
                for (uint32_t r = 0u; r < R; ++r) delta += tmp_r[r] * eb[r];
                float s_hat = ns[i] * scale;
                ob[i] = ab[i] + gs[i] * (s_hat - ab[i]) + gm[i] * delta;
            }
        } else {
            for (uint32_t i = 0u; i < H; ++i) {
                float s_hat = ns[i] * scale;
                ob[i] = ab[i] + gs[i] * (s_hat - ab[i]);
            }
        }
    }
}

void kont_looped_cross_pass_mixer_f32(const kont_cross_pass_mixer_t *mx, uint32_t p_idx,
                                      float *x_inout, const float *m_prev,
                                      uint32_t B, uint32_t H, float *tmp_h, float *tmp_r) {
    const uint32_t R = mx->mixer_rank;
    const float *odk = mx->one_plus_dk[p_idx];
    const float *ge  = mx->g_eff[p_idx];
    for (uint32_t b = 0u; b < B; ++b) {
        float       *xb = x_inout + (size_t)b * H;
        const float *mb = m_prev  + (size_t)b * H;
        lp_rms_norm_f32(mb, mx->norm, tmp_h, H, 1e-5f);
        if (R > 0u && mx->mix_a && mx->mix_b) {
            lp_matvec_f32(tmp_h, mx->mix_a, tmp_r, R, H);
            for (uint32_t i = 0u; i < H; ++i) {
                const float *mbi = mx->mix_b + (size_t)i * R;
                float delta = 0.0f;
                for (uint32_t r = 0u; r < R; ++r) delta += tmp_r[r] * mbi[r];
                xb[i] = xb[i] * odk[i] + ge[i] * delta;
            }
        } else {
            for (uint32_t i = 0u; i < H; ++i) xb[i] = xb[i] * odk[i];
        }
    }
}

void kont_looped_cd_hidden_f32(const float *s_final, const float *s_ref, float *out,
                               uint32_t B, uint32_t H, float omega, uint32_t rms_match) {
    for (uint32_t b = 0u; b < B; ++b) {
        const float *sf = s_final + (size_t)b * H;
        const float *sr = s_ref   + (size_t)b * H;
        float       *ob = out     + (size_t)b * H;
        for (uint32_t i = 0u; i < H; ++i) ob[i] = sf[i] + omega * (sf[i] - sr[i]);
        if (rms_match) {
            float sc = lp_rms_f32(sf, H, 1e-6f) / lp_rms_f32(ob, H, 1e-6f);
            for (uint32_t i = 0u; i < H; ++i) ob[i] *= sc;
        }
    }
}

void kont_looped_lora_add_f32(const kont_lora_pair_t *lp, int32_t p_idx,
                              const float *x, float *y_inout, uint32_t B, float *tmp_r) {
    if (!lp || !lp->present || lp->rank == 0u || !lp->lora_a_bf16 || !lp->lora_b_bf16) return;
    const uint32_t slot = (p_idx >= 0) ? (uint32_t)p_idx : 0u;
    if (slot >= KONT_LOOP_MAX_PASSES || !lp->gate_scale[slot]) return;
    const float *gs = lp->gate_scale[slot];
    const uint32_t R = lp->rank, in_d = lp->in_dim, out_d = lp->out_dim;
    for (uint32_t b = 0u; b < B; ++b) {
        const float *xb = x + (size_t)b * in_d;
        float       *yb = y_inout + (size_t)b * out_d;
        for (uint32_t r = 0u; r < R; ++r) {
            const uint16_t *ar = lp->lora_a_bf16 + (size_t)r * in_d;
            float acc = 0.0f;
            for (uint32_t c = 0u; c < in_d; ++c) acc += xb[c] * kont_bf16_to_f32(ar[c]);
            tmp_r[r] = acc * gs[r];
        }
        for (uint32_t o = 0u; o < out_d; ++o) {
            const uint16_t *bo = lp->lora_b_bf16 + (size_t)o * R;
            float delta = 0.0f;
            for (uint32_t r = 0u; r < R; ++r) delta += tmp_r[r] * kont_bf16_to_f32(bo[r]);
            yb[o] += delta;
        }
    }
}

/* =========================================================================
 * Synthetic Constructor (Step-0 Zero-Gate Identity & Perturbed Active Modes)
 * ========================================================================= */

static int32_t init_synth_lora(kont_lora_pair_t *lp, uint32_t in_d, uint32_t out_d,
                               uint32_t rank, float alpha, uint32_t pass_rows,
                               int32_t zero_init, uint64_t *rng) {
    if (rank == 0u || in_d == 0u || out_d == 0u) return 1;
    lp->in_dim      = in_d;
    lp->out_dim     = out_d;
    lp->rank        = rank;
    lp->pass_rows   = pass_rows;
    lp->alpha       = alpha;
    lp->present     = 1;
    lp->lora_a_bf16 = lp_alloc_seeded_bf16((size_t)rank * in_d, 0.05f, rng);
    lp->lora_b_bf16 = zero_init ? lp_alloc_zero_bf16((size_t)out_d * rank)
                                : lp_alloc_seeded_bf16((size_t)out_d * rank, 0.04f, rng);
    if (!lp->lora_a_bf16 || !lp->lora_b_bf16) return 0;
    if (pass_rows > 0u) {
        lp->pass_delta = zero_init ? lp_alloc_zero((size_t)pass_rows * rank)
                                   : lp_alloc_seeded((size_t)pass_rows * rank, 0.15f, rng);
        lp->rem_delta  = zero_init ? lp_alloc_zero((size_t)pass_rows * rank)
                                   : lp_alloc_seeded((size_t)pass_rows * rank, 0.15f, rng);
        if (!lp->pass_delta || !lp->rem_delta) return 0;
    }
    return 1;
}

int32_t kont_model_attach_synthetic_looped_adapter(kont_model_t *m,
                                                   uint32_t core_start, uint32_t core_end,
                                                   uint32_t max_passes, uint32_t active_passes,
                                                   uint32_t entry_rank, uint32_t mixer_rank,
                                                   uint32_t lora_rank, float lora_alpha,
                                                   uint32_t coda_lora_layers,
                                                   float loop_cd_omega,
                                                   int32_t zero_init, uint64_t seed) {
    if (!m || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return 0;
    if (core_end <= core_start || core_end > m->n_layers) return 0;
    if (max_passes < 1u || max_passes > KONT_LOOP_MAX_PASSES ||
        active_passes < 1u || active_passes > max_passes) return 0;

    struct kont_looped_adapter *ad = (struct kont_looped_adapter *)calloc(1u, sizeof(*ad));
    if (!ad) return 0;

    const uint32_t H = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F = m->ffn_dim;
    const uint32_t q_dim = kont_model_q_dim(m);
    const uint32_t q_rows = m->has_attn_q_gate ? (2u * q_dim) : q_dim;
    const uint32_t D_k = kont_model_ssm_n_k_heads(m) * m->ssm_head_k_dim;
    const uint32_t D_v = m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t n_core = core_end - core_start;
    const uint32_t n_coda = m->n_layers - core_end;
    const uint32_t eff_coda_lora = (coda_lora_layers > n_coda) ? n_coda : coda_lora_layers;
    const uint32_t pass_rows = (max_passes > 1u) ? (max_passes - 1u) : 1u;

    ad->core_start        = core_start;
    ad->core_end          = core_end;
    ad->n_core            = n_core;
    ad->max_passes        = max_passes;
    ad->active_passes     = active_passes;
    ad->entry_rank        = entry_rank;
    ad->mixer_rank        = mixer_rank;
    ad->lora_rank         = lora_rank;
    ad->lora_alpha        = lora_alpha;
    ad->coda_lora_layers  = eff_coda_lora;
    ad->loop_cd_omega     = loop_cd_omega;
    ad->loop_cd_ref_first = 0u;
    ad->loop_cd_rms_match = 1u;
    atomic_init(&ad->fold_epoch, 0ULL);

    uint64_t rng = seed ? seed : 0x517cc1b727220a95ULL;
    ad->ws.hidden_dim   = H;
    ad->ws.entry_rank   = entry_rank;
    ad->ws.pass_rows    = pass_rows;
    ad->ws.norm_s       = lp_alloc_ones(H);
    ad->ws.norm_a       = lp_alloc_ones(H);
    ad->ws.entry_a      = entry_rank ? lp_alloc_seeded((size_t)entry_rank * 2u * H, 0.04f, &rng) : NULL;
    ad->ws.entry_b      = entry_rank ? (zero_init ? lp_alloc_zero((size_t)H * entry_rank)
                                                  : lp_alloc_seeded((size_t)H * entry_rank, 0.04f, &rng)) : NULL;
    ad->ws.g_state_base = zero_init ? lp_alloc_zero(H) : lp_alloc_seeded(H, 0.25f, &rng);
    ad->ws.g_state_pass = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.12f, &rng);
    ad->ws.g_state_rem  = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.12f, &rng);
    ad->ws.g_mix_base   = zero_init ? lp_alloc_zero(H) : lp_alloc_seeded(H, 0.20f, &rng);
    ad->ws.g_mix_pass   = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.10f, &rng);
    ad->ws.g_mix_rem    = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.10f, &rng);

    ad->mixers    = (kont_cross_pass_mixer_t *)calloc(n_core, sizeof(*ad->mixers));
    ad->core_lora = (kont_loop_layer_lora_t *)calloc(n_core, sizeof(*ad->core_lora));
    ad->coda_lora = eff_coda_lora ? (kont_loop_layer_lora_t *)calloc(eff_coda_lora, sizeof(*ad->coda_lora)) : NULL;
    if (!ad->ws.norm_s || !ad->ws.norm_a || !ad->ws.g_state_base || !ad->ws.g_mix_base ||
        !ad->mixers || !ad->core_lora || (eff_coda_lora && !ad->coda_lora)) {
        kont_looped_adapter_destroy(ad);
        return 0;
    }

    int ok = 1;
    for (uint32_t j = 0u; ok && j < n_core; ++j) {
        kont_cross_pass_mixer_t *mx = &ad->mixers[j];
        mx->hidden_dim  = H;
        mx->mixer_rank  = mixer_rank;
        mx->pass_rows   = pass_rows;
        mx->norm        = lp_alloc_ones(H);
        mx->mix_a       = mixer_rank ? lp_alloc_seeded((size_t)mixer_rank * H, 0.04f, &rng) : NULL;
        mx->mix_b       = mixer_rank ? (zero_init ? lp_alloc_zero((size_t)H * mixer_rank)
                                                  : lp_alloc_seeded((size_t)H * mixer_rank, 0.04f, &rng)) : NULL;
        mx->delta_kappa = zero_init ? lp_alloc_zero(H) : lp_alloc_seeded(H, 0.08f, &rng);
        mx->dkappa_pass = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.05f, &rng);
        mx->dkappa_rem  = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.05f, &rng);
        mx->gamma       = zero_init ? lp_alloc_zero(H) : lp_alloc_seeded(H, 0.12f, &rng);
        mx->gamma_pass  = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.08f, &rng);
        mx->gamma_rem   = zero_init ? lp_alloc_zero((size_t)pass_rows * H) : lp_alloc_seeded((size_t)pass_rows * H, 0.08f, &rng);
        if (!mx->norm || !mx->delta_kappa || !mx->gamma) { ok = 0; break; }

        uint32_t phys = core_start + j;
        kont_loop_layer_lora_t *ll = &ad->core_lora[j];
        if (m->layer_kinds[phys] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            ok = init_synth_lora(&ll->ssm_qkv, H, D_qkv, lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->ssm_a,   H, m->ssm_n_heads, lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->ssm_b,   H, m->ssm_n_heads, lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->ssm_o,   D_v, H, lora_rank, lora_alpha, pass_rows, zero_init, &rng);
        } else {
            ok = init_synth_lora(&ll->q, H, q_rows, lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->k, H, KV,     lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->v, H, KV,     lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->o, q_dim, H,  lora_rank, lora_alpha, pass_rows, zero_init, &rng);
        }
        if (ok && m->n_routed_experts == 0u) {
            ok = init_synth_lora(&ll->mlp_up,   H, F, lora_rank, lora_alpha, pass_rows, zero_init, &rng) &&
                 init_synth_lora(&ll->mlp_down, F, H, lora_rank, lora_alpha, pass_rows, zero_init, &rng);
        }
    }
    for (uint32_t k = 0u; ok && k < eff_coda_lora; ++k) {
        uint32_t phys = core_end + k;
        kont_loop_layer_lora_t *ll = &ad->coda_lora[k];
        if (m->layer_kinds[phys] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            ok = init_synth_lora(&ll->ssm_qkv, H, D_qkv, lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->ssm_a,   H, m->ssm_n_heads, lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->ssm_b,   H, m->ssm_n_heads, lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->ssm_o,   D_v, H, lora_rank, lora_alpha, 0u, zero_init, &rng);
        } else {
            ok = init_synth_lora(&ll->q, H, q_rows, lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->k, H, KV,     lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->v, H, KV,     lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->o, q_dim, H,  lora_rank, lora_alpha, 0u, zero_init, &rng);
        }
        if (ok && m->n_routed_experts == 0u) {
            ok = init_synth_lora(&ll->mlp_up,   H, F, lora_rank, lora_alpha, 0u, zero_init, &rng) &&
                 init_synth_lora(&ll->mlp_down, F, H, lora_rank, lora_alpha, 0u, zero_init, &rng);
        }
    }
    if (!ok || !kont_looped_adapter_refold(ad)) {
        kont_looped_adapter_destroy(ad);
        return 0;
    }
    kont_looped_adapter_destroy(m->loop_adapter);
    m->loop_adapter = ad;
    return kont_hybrid_ssm_recompute_slab_layout(m);
}

/* =========================================================================
 * Real HuggingFace `v3.1/ckpt_200.safetensors` Overlay Loader
 * ========================================================================= */

typedef struct {
    void          *base;
    size_t         size;
    const char    *hdr;
    size_t         hdr_len;
    const uint8_t *data_base;
    size_t         data_size;
} st_single_file_t;

static int st_file_open(st_single_file_t *sf, const char *path) {
    memset(sf, 0, sizeof(*sf));
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 16) { close(fd); return 0; }
    void *mm = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mm == MAP_FAILED) return 0;
    uint64_t hlen = 0ULL;
    memcpy(&hlen, mm, sizeof(uint64_t));
    if (hlen == 0ULL || (size_t)(8ULL + hlen) > (size_t)st.st_size) {
        munmap(mm, (size_t)st.st_size);
        return 0;
    }
    sf->base      = mm;
    sf->size      = (size_t)st.st_size;
    sf->hdr       = (const char *)mm + 8u;
    sf->hdr_len   = (size_t)hlen;
    sf->data_base = (const uint8_t *)mm + 8u + (size_t)hlen;
    sf->data_size = (size_t)st.st_size - (8u + (size_t)hlen);
    return 1;
}

static void st_file_close(st_single_file_t *sf) {
    if (sf && sf->base && sf->size > 0u) munmap(sf->base, sf->size);
    if (sf) memset(sf, 0, sizeof(*sf));
}

static int st_file_find_tensor(const st_single_file_t *sf, const char *tname,
                               char *dtype_out, uint32_t *dims_out, uint32_t *ndims_out,
                               size_t *s0_out, size_t *s1_out) {
    char pat[256];
    int n = snprintf(pat, sizeof(pat), "\"%s\"", tname);
    if (n <= 0 || (size_t)n >= sizeof(pat)) return 0;
    const char *p = sf->hdr;
    const char *end = sf->hdr + sf->hdr_len;
    const char *hit = NULL;
    while (p < end) {
        const char *q = strstr(p, pat);
        if (!q || q >= end) return 0;
        const char *after = q + (size_t)n;
        while (after < end && (*after == ' ' || *after == '\t' || *after == '\n' || *after == '\r')) after++;
        if (after < end && *after == ':') { hit = after + 1; break; }
        p = q + 1;
    }
    if (!hit) return 0;
    const char *obj_end = strchr(hit, '}');
    if (!obj_end || obj_end > end) return 0;

    const char *dtp = strstr(hit, "\"dtype\"");
    if (!dtp || dtp >= obj_end) return 0;
    const char *q1 = strchr(dtp + 7, '"');
    const char *q2 = q1 ? strchr(q1 + 1, '"') : NULL;
    if (!q1 || !q2 || q2 >= obj_end || (size_t)(q2 - (q1 + 1)) >= 16u) return 0;
    memcpy(dtype_out, q1 + 1, (size_t)(q2 - (q1 + 1)));
    dtype_out[q2 - (q1 + 1)] = '\0';

    const char *shp = strstr(hit, "\"shape\"");
    if (!shp || shp >= obj_end) return 0;
    const char *sb = strchr(shp, '[');
    const char *se = sb ? strchr(sb, ']') : NULL;
    if (!sb || !se || se >= obj_end) return 0;
    uint32_t nd = 0u;
    const char *c = sb + 1;
    while (c < se && nd < 4u) {
        while (c < se && (*c == ' ' || *c == ',' || *c == '\t')) c++;
        if (c >= se) break;
        char *nxt = NULL;
        unsigned long v = strtoul(c, &nxt, 10);
        if (nxt == c) break;
        dims_out[nd++] = (uint32_t)v;
        c = nxt;
    }
    *ndims_out = nd;

    const char *ofp = strstr(hit, "\"data_offsets\"");
    if (!ofp || ofp >= obj_end) return 0;
    const char *ob = strchr(ofp, '[');
    if (!ob || ob >= obj_end) return 0;
    char *nxt1 = NULL, *nxt2 = NULL;
    size_t o0 = (size_t)strtoull(ob + 1, &nxt1, 10);
    if (!nxt1) return 0;
    while (nxt1 < obj_end && (*nxt1 == ' ' || *nxt1 == ',')) nxt1++;
    size_t o1 = (size_t)strtoull(nxt1, &nxt2, 10);
    if (!nxt2 || o1 < o0 || o1 > sf->data_size) return 0;
    *s0_out = o0;
    *s1_out = o1;
    return 1;
}

static float *st_file_load_f32(const st_single_file_t *sf, const char *tname,
                               size_t expected_elems, uint32_t *dims_out, uint32_t *ndims_out) {
    char dt[16];
    uint32_t dims[4] = {0, 0, 0, 0};
    uint32_t nd = 0u;
    size_t s0 = 0u, s1 = 0u;
    if (!st_file_find_tensor(sf, tname, dt, dims, &nd, &s0, &s1)) return NULL;
    size_t elems = 1u;
    for (uint32_t i = 0u; i < nd; ++i) elems *= (size_t)dims[i];
    if (expected_elems > 0u && elems != expected_elems) return NULL;
    if (dims_out) memcpy(dims_out, dims, sizeof(dims));
    if (ndims_out) *ndims_out = nd;
    float *buf = lp_alloc_shared_f32(elems);
    if (!buf) return NULL;
    if (!kont_load_tensor_f32_from_mmap(buf, elems, sf->data_base, sf->data_size, dt, s0, s1)) {
        free(buf);
        return NULL;
    }
    return buf;
}

static uint16_t *st_file_load_bf16(const st_single_file_t *sf, const char *tname,
                                   size_t expected_elems, uint32_t *dims_out, uint32_t *ndims_out) {
    char dt[16];
    uint32_t dims[4] = {0, 0, 0, 0};
    uint32_t nd = 0u;
    size_t s0 = 0u, s1 = 0u;
    if (!st_file_find_tensor(sf, tname, dt, dims, &nd, &s0, &s1)) return NULL;
    size_t elems = 1u;
    for (uint32_t i = 0u; i < nd; ++i) elems *= (size_t)dims[i];
    if (expected_elems > 0u && elems != expected_elems) return NULL;
    if (dims_out) memcpy(dims_out, dims, sizeof(dims));
    if (ndims_out) *ndims_out = nd;
    uint16_t *buf = lp_alloc_shared_u16(elems);
    if (!buf) return NULL;
    const size_t nbytes = s1 - s0;
    const uint8_t *src = sf->data_base + s0;
    if (strcmp(dt, "BF16") == 0) {
        if (nbytes != elems * sizeof(uint16_t)) { free(buf); return NULL; }
        memcpy(buf, src, nbytes);
        return buf;
    }
    if (strcmp(dt, "F32") == 0) {
        if (nbytes != elems * sizeof(float)) { free(buf); return NULL; }
        const float *f = (const float *)src;
        for (size_t i = 0u; i < elems; ++i) buf[i] = kont_pack_bf16(f[i]);
        return buf;
    }
    if (strcmp(dt, "F16") == 0) {
        if (nbytes != elems * sizeof(uint16_t)) { free(buf); return NULL; }
        const uint16_t *h = (const uint16_t *)src;
        for (size_t i = 0u; i < elems; ++i) buf[i] = kont_pack_bf16(kont_f16_to_f32(h[i]));
        return buf;
    }
    free(buf);
    return NULL;
}

static int st_load_lora_opt(const st_single_file_t *sf, const char *prefix,
                            float alpha, int is_coda, kont_lora_pair_t *lp) {
    char ka[256], kb[256], kp[256], kr[256];
    snprintf(ka, sizeof(ka), "%s.lora_a", prefix);
    uint32_t da[4] = {0}, db[4] = {0}, dp[4] = {0}, nda = 0u, ndb = 0u, ndp = 0u;
    uint16_t *a = st_file_load_bf16(sf, ka, 0u, da, &nda);
    if (!a) return 1; /* Optional target absent */
    if (nda != 2u || da[0] == 0u || da[1] == 0u) { free(a); return 0; }
    snprintf(kb, sizeof(kb), "%s.lora_b", prefix);
    uint16_t *b = st_file_load_bf16(sf, kb, 0u, db, &ndb);
    if (!b || ndb != 2u || db[1] != da[0]) { free(a); free(b); return 0; }

    lp->rank        = da[0];
    lp->in_dim      = da[1];
    lp->out_dim     = db[0];
    lp->alpha       = alpha;
    lp->lora_a_bf16 = a;
    lp->lora_b_bf16 = b;
    lp->present     = 1;
    if (!is_coda) {
        snprintf(kp, sizeof(kp), "%s.pass_delta", prefix);
        snprintf(kr, sizeof(kr), "%s.rem_delta", prefix);
        float *pd = st_file_load_f32(sf, kp, 0u, dp, &ndp);
        float *rd = st_file_load_f32(sf, kr, pd ? ((size_t)dp[0] * dp[1]) : 0u, NULL, NULL);
        if (pd && rd && ndp == 2u && dp[1] == lp->rank) {
            lp->pass_rows  = dp[0];
            lp->pass_delta = pd;
            lp->rem_delta  = rd;
        } else {
            free(pd);
            free(rd);
        }
    }
    return 1;
}

int32_t kont_model_load_looped_adapter(kont_model_t *m, const char *safetensors_path,
                                       uint32_t core_start, uint32_t core_end,
                                       uint32_t max_passes, uint32_t active_passes,
                                       float lora_alpha, uint32_t coda_lora_layers,
                                       float loop_cd_omega) {
    if (!m || !safetensors_path || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return 0;
    if (core_end <= core_start || core_end > m->n_layers) return 0;
    if (max_passes < 1u || max_passes > KONT_LOOP_MAX_PASSES ||
        active_passes < 1u || active_passes > max_passes) return 0;

    st_single_file_t sf;
    if (!st_file_open(&sf, safetensors_path)) return 0;

    struct kont_looped_adapter *ad = (struct kont_looped_adapter *)calloc(1u, sizeof(*ad));
    if (!ad) { st_file_close(&sf); return 0; }

    const uint32_t H = m->hidden_dim;
    const uint32_t n_core = core_end - core_start;
    const uint32_t n_coda = m->n_layers - core_end;
    const uint32_t eff_coda = (coda_lora_layers > n_coda) ? n_coda : coda_lora_layers;

    ad->core_start        = core_start;
    ad->core_end          = core_end;
    ad->n_core            = n_core;
    ad->max_passes        = max_passes;
    ad->active_passes     = active_passes;
    ad->lora_alpha        = (lora_alpha > 0.0f) ? lora_alpha : 32.0f;
    ad->coda_lora_layers  = eff_coda;
    ad->loop_cd_omega     = loop_cd_omega;
    ad->loop_cd_ref_first = 0u;
    ad->loop_cd_rms_match = 1u;
    atomic_init(&ad->fold_epoch, 0ULL);

    uint32_t dea[4] = {0}, dgp[4] = {0}, ndea = 0u, ndgp = 0u;
    ad->ws.hidden_dim   = H;
    ad->ws.norm_s       = st_file_load_f32(&sf, "workspace_entry.norm_s.weight", H, NULL, NULL);
    ad->ws.norm_a       = st_file_load_f32(&sf, "workspace_entry.norm_a.weight", H, NULL, NULL);
    ad->ws.entry_a      = st_file_load_f32(&sf, "workspace_entry.entry_a", 0u, dea, &ndea);
    ad->ws.entry_rank   = (ndea == 2u && dea[1] == 2u * H) ? dea[0] : 0u;
    ad->ws.entry_b      = ad->ws.entry_rank ? st_file_load_f32(&sf, "workspace_entry.entry_b", (size_t)H * ad->ws.entry_rank, NULL, NULL) : NULL;
    ad->ws.g_state_base = st_file_load_f32(&sf, "workspace_entry.g_state_base", H, NULL, NULL);
    ad->ws.g_state_pass = st_file_load_f32(&sf, "workspace_entry.g_state_pass", 0u, dgp, &ndgp);
    ad->ws.pass_rows    = (ndgp == 2u && dgp[1] == H) ? dgp[0] : 0u;
    ad->ws.g_state_rem  = ad->ws.pass_rows ? st_file_load_f32(&sf, "workspace_entry.g_state_rem", (size_t)ad->ws.pass_rows * H, NULL, NULL) : NULL;
    ad->ws.g_mix_base   = st_file_load_f32(&sf, "workspace_entry.g_mix_base", H, NULL, NULL);
    ad->ws.g_mix_pass   = ad->ws.pass_rows ? st_file_load_f32(&sf, "workspace_entry.g_mix_pass", (size_t)ad->ws.pass_rows * H, NULL, NULL) : NULL;
    ad->ws.g_mix_rem    = ad->ws.pass_rows ? st_file_load_f32(&sf, "workspace_entry.g_mix_rem",  (size_t)ad->ws.pass_rows * H, NULL, NULL) : NULL;
    ad->entry_rank      = ad->ws.entry_rank;

    ad->mixers    = (kont_cross_pass_mixer_t *)calloc(n_core, sizeof(*ad->mixers));
    ad->core_lora = (kont_loop_layer_lora_t *)calloc(n_core, sizeof(*ad->core_lora));
    ad->coda_lora = eff_coda ? (kont_loop_layer_lora_t *)calloc(eff_coda, sizeof(*ad->coda_lora)) : NULL;

    int ok = (ad->ws.norm_s && ad->ws.norm_a && ad->ws.entry_a && ad->ws.entry_b &&
              ad->ws.g_state_base && ad->ws.g_state_pass && ad->ws.g_state_rem &&
              ad->ws.g_mix_base && ad->ws.g_mix_pass && ad->ws.g_mix_rem &&
              ad->mixers && ad->core_lora && (!eff_coda || ad->coda_lora));

    char key[256];
    for (uint32_t j = 0u; ok && j < n_core; ++j) {
        kont_cross_pass_mixer_t *mx = &ad->mixers[j];
        uint32_t dma[4] = {0}, dmp[4] = {0}, ndma = 0u, ndmp = 0u;
        mx->hidden_dim = H;
        snprintf(key, sizeof(key), "core_steps.%u.mixer.norm.weight", j);
        mx->norm = st_file_load_f32(&sf, key, H, NULL, NULL);
        snprintf(key, sizeof(key), "core_steps.%u.mixer.mix_a", j);
        mx->mix_a = st_file_load_f32(&sf, key, 0u, dma, &ndma);
        mx->mixer_rank = (ndma == 2u && dma[1] == H) ? dma[0] : 0u;
        if (j == 0u) ad->mixer_rank = mx->mixer_rank;
        snprintf(key, sizeof(key), "core_steps.%u.mixer.mix_b", j);
        mx->mix_b = mx->mixer_rank ? st_file_load_f32(&sf, key, (size_t)H * mx->mixer_rank, NULL, NULL) : NULL;
        snprintf(key, sizeof(key), "core_steps.%u.mixer.delta_kappa", j);
        mx->delta_kappa = st_file_load_f32(&sf, key, H, NULL, NULL);
        snprintf(key, sizeof(key), "core_steps.%u.mixer.dkappa_pass", j);
        mx->dkappa_pass = st_file_load_f32(&sf, key, 0u, dmp, &ndmp);
        mx->pass_rows = (ndmp == 2u && dmp[1] == H) ? dmp[0] : 0u;
        snprintf(key, sizeof(key), "core_steps.%u.mixer.dkappa_rem", j);
        mx->dkappa_rem = mx->pass_rows ? st_file_load_f32(&sf, key, (size_t)mx->pass_rows * H, NULL, NULL) : NULL;
        snprintf(key, sizeof(key), "core_steps.%u.mixer.gamma", j);
        mx->gamma = st_file_load_f32(&sf, key, H, NULL, NULL);
        snprintf(key, sizeof(key), "core_steps.%u.mixer.gamma_pass", j);
        mx->gamma_pass = mx->pass_rows ? st_file_load_f32(&sf, key, (size_t)mx->pass_rows * H, NULL, NULL) : NULL;
        snprintf(key, sizeof(key), "core_steps.%u.mixer.gamma_rem", j);
        mx->gamma_rem = mx->pass_rows ? st_file_load_f32(&sf, key, (size_t)mx->pass_rows * H, NULL, NULL) : NULL;
        if (!mx->norm || !mx->mix_a || !mx->mix_b || !mx->delta_kappa || !mx->gamma) { ok = 0; break; }

        kont_loop_layer_lora_t *ll = &ad->core_lora[j];
        snprintf(key, sizeof(key), "core_steps.%u.layer.linear_attn.in_proj_qkv", j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->ssm_qkv);
        snprintf(key, sizeof(key), "core_steps.%u.layer.linear_attn.in_proj_a",   j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->ssm_a);
        snprintf(key, sizeof(key), "core_steps.%u.layer.linear_attn.in_proj_b",   j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->ssm_b);
        snprintf(key, sizeof(key), "core_steps.%u.layer.linear_attn.out_proj",    j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->ssm_o);
        snprintf(key, sizeof(key), "core_steps.%u.layer.self_attn.q_proj",        j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->q);
        snprintf(key, sizeof(key), "core_steps.%u.layer.self_attn.k_proj",        j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->k);
        snprintf(key, sizeof(key), "core_steps.%u.layer.self_attn.v_proj",        j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->v);
        snprintf(key, sizeof(key), "core_steps.%u.layer.self_attn.o_proj",        j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->o);
        snprintf(key, sizeof(key), "core_steps.%u.layer.mlp.up_proj",             j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->mlp_up);
        snprintf(key, sizeof(key), "core_steps.%u.layer.mlp.down_proj",           j); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 0, &ll->mlp_down);
        if (ad->lora_rank == 0u && ll->mlp_up.present) ad->lora_rank = ll->mlp_up.rank;
    }
    for (uint32_t k = 0u; ok && k < eff_coda; ++k) {
        kont_loop_layer_lora_t *ll = &ad->coda_lora[k];
        snprintf(key, sizeof(key), "coda.%u.linear_attn.in_proj_qkv", k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->ssm_qkv);
        snprintf(key, sizeof(key), "coda.%u.linear_attn.in_proj_a",   k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->ssm_a);
        snprintf(key, sizeof(key), "coda.%u.linear_attn.in_proj_b",   k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->ssm_b);
        snprintf(key, sizeof(key), "coda.%u.linear_attn.out_proj",    k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->ssm_o);
        snprintf(key, sizeof(key), "coda.%u.self_attn.q_proj",        k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->q);
        snprintf(key, sizeof(key), "coda.%u.self_attn.k_proj",        k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->k);
        snprintf(key, sizeof(key), "coda.%u.self_attn.v_proj",        k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->v);
        snprintf(key, sizeof(key), "coda.%u.self_attn.o_proj",        k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->o);
        snprintf(key, sizeof(key), "coda.%u.mlp.up_proj",             k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->mlp_up);
        snprintf(key, sizeof(key), "coda.%u.mlp.down_proj",           k); ok = ok && st_load_lora_opt(&sf, key, ad->lora_alpha, 1, &ll->mlp_down);
    }
    const int align_gguf_gdn = (strcmp(m->arch_name, "qwen35") == 0 &&
                                kont_model_ssm_n_k_heads(m) > 0u &&
                                kont_model_ssm_n_k_heads(m) < m->ssm_n_heads);
    const uint32_t gdn_nk = kont_model_ssm_n_k_heads(m);
    const uint32_t gdn_nv = m->ssm_n_heads;
    const uint32_t gdn_dk = gdn_nk * m->ssm_head_k_dim;
    const uint32_t gdn_dv_h = m->ssm_head_v_dim;

    for (uint32_t j = 0u; ok && align_gguf_gdn && j < n_core; ++j) {
        kont_loop_layer_lora_t *ll = &ad->core_lora[j];
        if (ll->ssm_qkv.present) ok = ok && qwen35_permute_lora_b_grouped_to_tiled_u16(ll->ssm_qkv.lora_b_bf16, 2u * gdn_dk, gdn_nk, gdn_nv, gdn_dv_h, ll->ssm_qkv.rank);
        if (ll->ssm_a.present)   ok = ok && qwen35_permute_lora_b_grouped_to_tiled_u16(ll->ssm_a.lora_b_bf16,   0u,          gdn_nk, gdn_nv, 1u,       ll->ssm_a.rank);
        if (ll->ssm_b.present)   ok = ok && qwen35_permute_lora_b_grouped_to_tiled_u16(ll->ssm_b.lora_b_bf16,   0u,          gdn_nk, gdn_nv, 1u,       ll->ssm_b.rank);
    }
    for (uint32_t k = 0u; ok && align_gguf_gdn && k < eff_coda; ++k) {
        kont_loop_layer_lora_t *ll = &ad->coda_lora[k];
        if (ll->ssm_qkv.present) ok = ok && qwen35_permute_lora_b_grouped_to_tiled_u16(ll->ssm_qkv.lora_b_bf16, 2u * gdn_dk, gdn_nk, gdn_nv, gdn_dv_h, ll->ssm_qkv.rank);
        if (ll->ssm_a.present)   ok = ok && qwen35_permute_lora_b_grouped_to_tiled_u16(ll->ssm_a.lora_b_bf16,   0u,          gdn_nk, gdn_nv, 1u,       ll->ssm_a.rank);
        if (ll->ssm_b.present)   ok = ok && qwen35_permute_lora_b_grouped_to_tiled_u16(ll->ssm_b.lora_b_bf16,   0u,          gdn_nk, gdn_nv, 1u,       ll->ssm_b.rank);
    }
    st_file_close(&sf);

    if (!ok || !kont_looped_adapter_refold(ad)) {
        kont_looped_adapter_destroy(ad);
        return 0;
    }
    kont_looped_adapter_destroy(m->loop_adapter);
    m->loop_adapter = ad;
    return kont_hybrid_ssm_recompute_slab_layout(m);
}

/* =========================================================================
 * Runtime Controls & Pass-Indexed Query ABI
 * ========================================================================= */

int32_t kont_model_set_loop_passes(kont_model_t *m, uint32_t active_passes) {
    if (!m || !m->loop_adapter) return 0;
    struct kont_looped_adapter *ad = m->loop_adapter;
    if (active_passes < 1u || active_passes > ad->max_passes) return 0;
    ad->active_passes = active_passes;
    /* O(1) zero-refold fast path: T=1 executes the frozen base trunk without touching
     * extra-pass gates/LoRA, and returning to `folded_for_passes` reuses the already
     * uploaded Metal/CPU folded tables in ~1 ns with zero GPU re-upload. */
    if (active_passes == 1u || active_passes == ad->folded_for_passes) {
        return 1;
    }
    return kont_looped_adapter_refold(ad);
}

int32_t kont_model_set_loop_cd(kont_model_t *m, float omega, uint32_t ref_first, uint32_t rms_match) {
    if (!m || !m->loop_adapter) return 0;
    m->loop_adapter->loop_cd_omega     = omega;
    m->loop_adapter->loop_cd_ref_first = ref_first ? 1u : 0u;
    m->loop_adapter->loop_cd_rms_match = rms_match ? 1u : 0u;
    atomic_fetch_add_explicit(&m->loop_adapter->fold_epoch, 1ULL, memory_order_release);
    return 1;
}

int32_t kont_model_set_hadamard(kont_model_t *m, uint32_t block_size, const float *signs) {
    if (!m) return 0;
    if (block_size == 0u) {
        free(m->hadamard_signs);
        m->hadamard_signs = NULL;
        m->hadamard_block = 0u;
        return 1;
    }
    if ((block_size & (block_size - 1u)) != 0u || (m->hidden_dim % block_size) != 0u) return 0;
    float *sbuf = lp_alloc_shared_f32(m->hidden_dim);
    if (!sbuf) return 0;
    if (signs) {
        memcpy(sbuf, signs, (size_t)m->hidden_dim * sizeof(float));
    } else {
        for (uint32_t i = 0u; i < m->hidden_dim; ++i) sbuf[i] = ((i & 1u) == 0u) ? 1.0f : -1.0f;
    }
    free(m->hadamard_signs);
    m->hadamard_signs = sbuf;
    m->hadamard_block = block_size;
    return 1;
}

uint32_t kont_model_logical_cache_slots(const kont_model_t *m) {
    if (!m) return 0u;
    return (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
}

uint32_t kont_model_loop_passes(const kont_model_t *m) {
    return (m && m->loop_adapter) ? m->loop_adapter->active_passes : 1u;
}

uint32_t kont_model_loop_max_passes(const kont_model_t *m) {
    return (m && m->loop_adapter) ? m->loop_adapter->max_passes : 1u;
}

uint32_t kont_model_loop_core_start(const kont_model_t *m) {
    return (m && m->loop_adapter) ? m->loop_adapter->core_start : 0u;
}

uint32_t kont_model_loop_core_end(const kont_model_t *m) {
    return (m && m->loop_adapter) ? m->loop_adapter->core_end : 0u;
}

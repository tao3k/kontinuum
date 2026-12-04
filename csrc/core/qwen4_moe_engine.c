/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3B: Portable POSIX C11 End-to-End Engine for
 * `Qwen/Qwen4-35B-A3B` (`qwen4_moe`, verified checkpoint SHA 849378c8).
 */

#include "kont_qwen4_engine.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---- Portable Math & Deterministic Single-Slab Initializer ---- */

static inline uint64_t q4_rng(uint64_t *st) {
    uint64_t z = (*st += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}
static inline float q4_rsym(uint64_t *st, float sc) {
    return (float)((2.0 * (double)(q4_rng(st) >> 11) * (1.0 / 9007199254740992.0) - 1.0) * (double)sc);
}
static inline uint16_t q4_f32_bf16(float f) { uint32_t u; memcpy(&u, &f, 4u); return (uint16_t)(u >> 16); }
static inline float q4_sig(float x)  { return 1.0f / (1.0f + expf(-x)); }
static inline float q4_silu(float x) { return x / (1.0f + expf(-x)); }
static inline float q4_sp(float x)   { return (x > 20.0f) ? x : log1pf(expf(x)); }
static inline float q4_dot(const float *a, const float *b, size_t n) {
    float s = 0.0f; for (size_t i = 0u; i < n; ++i) s += a[i] * b[i]; return s;
}
static void q4_gemv(const float *W, const float *x, float *y, uint32_t rows, uint32_t cols) {
    for (uint32_t r = 0u; r < rows; ++r) y[r] = q4_dot(W + (size_t)r * cols, x, cols);
}
static void q4_rope(float *v, uint32_t D, uint32_t rdim_in, uint32_t pos, float theta) {
    const uint32_t rdim = ((rdim_in <= D) ? rdim_in : D) & ~1u, half = rdim / 2u;
    if (!half || !(theta > 0.0f)) return;
    for (uint32_t p = 0u; p < half; ++p) {
        const float a = (float)((double)pos / pow((double)theta, (2.0 * (double)p) / (double)rdim));
        const float c = cosf(a), s = sinf(a), x0 = v[p], x1 = v[p + half];
        v[p] = x0 * c - x1 * s; v[p + half] = x0 * s + x1 * c;
    }
}
static int32_t q4_argmax(const float *x, uint32_t n) {
    if (!x || !n || isnan(x[0])) return -1;
    uint32_t b = 0u; float bv = x[0];
    for (uint32_t i = 1u; i < n; ++i) { if (isnan(x[i])) return -1; if (x[i] > bv) { bv = x[i]; b = i; } }
    return (int32_t)b;
}

/* ---- 1. Scoped Fail-Closed JSON Config Parser ---- */

static const char *js_ws(const char *p, const char *e) { while (p < e && isspace((unsigned char)*p)) ++p; return p; }
static const char *js_str(const char *p, const char *e) {
    if (p >= e || *p != '"') return NULL;
    for (++p; p < e; ++p) { if (*p == '\\') { if (++p >= e) return NULL; } else if (*p == '"') return p + 1; }
    return NULL;
}
static const char *js_val(const char *p, const char *e) {
    p = js_ws(p, e); if (p >= e) return NULL;
    if (*p == '"') return js_str(p, e);
    if (*p == '{' || *p == '[') {
        const char o = *p, cl = (*p == '{') ? '}' : ']';
        for (int d = 0; p < e; ++p) {
            if (*p == '"') { if (!(p = js_str(p, e))) return NULL; --p; }
            else if (*p == o) ++d; else if (*p == cl && --d == 0) return p + 1;
        }
        return NULL;
    }
    while (p < e && *p != ',' && *p != '}' && *p != ']' && !isspace((unsigned char)*p)) ++p;
    return p;
}
static int js_key(const char *os, const char *oe, const char *k, const char **vs, const char **ve) {
    const size_t kl = strlen(k); const char *p = js_ws(os, oe);
    if (p >= oe || *p != '{') return 0;
    for (p = js_ws(p + 1, oe); p < oe && *p != '}';) {
        const char *ks = p + 1, *ke = js_str(p, oe); if (!ke) return 0;
        p = js_ws(ke, oe); if (p >= oe || *p != ':') return 0;
        const char *v0 = js_ws(p + 1, oe), *v1 = js_val(v0, oe); if (!v1) return 0;
        if ((size_t)(ke - 1 - ks) == kl && !memcmp(ks, k, kl)) { *vs = v0; *ve = v1; return 1; }
        p = js_ws(v1, oe); if (p < oe && *p == ',') p = js_ws(p + 1, oe);
    }
    return 0;
}
static int js_eq(const char *vs, const char *ve, const char *lit) {
    const size_t n = strlen(lit);
    return (size_t)(ve - vs) == n + 2u && vs[0] == '"' && ve[-1] == '"' && !memcmp(vs + 1, lit, n);
}
static int js_num(const char *os, const char *oe, const char *k, int is_f, int64_t *oi, float *of) {
    const char *vs, *ve; char b[64], *ep = NULL;
    if (!js_key(os, oe, k, &vs, &ve) || vs >= ve || *vs == '"' || *vs == '[' || *vs == '{' || *vs == 'n') return 0;
    const size_t n = (size_t)(ve - vs); if (!n || n >= 64u) return 0;
    memcpy(b, vs, n); b[n] = '\0';
    if (is_f) { const float v = strtof(b, &ep); if (!ep || *ep || !isfinite(v)) return 0; *of = v; return 1; }
    const long long v = strtoll(b, &ep, 10); if (!ep || *ep) return 0;
    *oi = (int64_t)v; return 1;
}
static int js_u32(const char *os, const char *oe, const char *k, uint32_t *o) {
    int64_t v = 0; if (!js_num(os, oe, k, 0, &v, NULL) || v < 0 || v > (int64_t)UINT32_MAX) return 0;
    *o = (uint32_t)v; return 1;
}
static int q4_valid_cfg(const kont_qwen4_config_t *c) {
    return c && c->n_layers >= 1u && c->n_layers <= KONT_QWEN4_MAX_LAYERS &&
           c->hidden_dim && !(c->hidden_dim & 1u) && c->hc_count == KONT_QWEN4_HC_COUNT && c->hc_lowrank &&
           c->ple_layer_id >= -1 && c->ple_layer_id < (int32_t)c->n_layers && (c->ple_layer_id < 0 || c->ple_head_dim) &&
           c->n_q_heads && c->n_kv_heads && !(c->n_q_heads % c->n_kv_heads) && c->head_dim &&
           c->rotary_dim <= c->head_dim && !(c->rotary_dim & 1u) && c->qsa_compress_ratio == KONT_QWEN4_QSA_COMPRESS_RATIO &&
           c->qsa_idx_heads && c->qsa_idx_dim && c->rotary_dim <= c->qsa_idx_dim && c->qsa_budget >= c->qsa_compress_ratio &&
           c->gdn_n_k_heads && c->gdn_n_v_heads && !(c->gdn_n_v_heads % c->gdn_n_k_heads) && c->gdn_head_dim &&
           c->gdn_conv_kernel >= 1u && c->gdn_conv_kernel <= 16u && c->n_routed_experts && c->n_experts_per_tok &&
           c->n_experts_per_tok <= c->n_routed_experts && c->moe_ffn_dim && c->shared_ffn_dim && c->vocab_size &&
           c->rms_eps > 0.0f && c->rope_theta > 0.0f;
}

int32_t kont_qwen4_parse_config_json(const char *json, kont_qwen4_config_t *o) {
    if (!json || !o) return 0;
    memset(o, 0, sizeof(*o));
    const char *e = json + strlen(json), *s = js_ws(json, e), *oe = js_val(s, e), *vs = NULL, *ve = NULL;
    if (!oe || *s != '{' || !js_key(s, oe, "model_type", &vs, &ve) || !js_eq(vs, ve, "qwen4_moe")) return 0;
    const char *ts = s, *te = oe;
    if (js_key(s, oe, "text_config", &vs, &ve)) {
        const char *ms, *me; if (*vs != '{') return 0;
        ts = vs; te = ve;
        if (js_key(ts, te, "model_type", &ms, &me) && !js_eq(ms, me, "qwen4_moe_text") && !js_eq(ms, me, "qwen4_moe")) return 0;
    }
    o->hc_count = KONT_QWEN4_HC_COUNT; o->ple_layer_id = -1; o->ple_head_dim = KONT_QWEN4_PLE_HEAD_DIM;
    o->ple_seed = KONT_QWEN4_PLE_DEFAULT_SEED; o->qsa_compress_ratio = KONT_QWEN4_QSA_COMPRESS_RATIO;
    o->qsa_idx_heads = KONT_QWEN4_QSA_INDEXER_HEADS; o->qsa_idx_dim = KONT_QWEN4_QSA_INDEXER_HEAD_DIM;
    o->qsa_budget = KONT_QWEN4_QSA_DEFAULT_BUDGET * KONT_QWEN4_QSA_COMPRESS_RATIO;
    o->gdn_conv_kernel = 4u; o->eos_id = KONT_QWEN4_PLE_DEFAULT_EOS; o->rms_eps = 1e-6f; o->rope_theta = 1e7f;
    struct { const char *k; uint32_t *d; int req; } f[] = {
        {"num_hidden_layers",&o->n_layers,1},{"hidden_size",&o->hidden_dim,1},{"hc_lowrank",&o->hc_lowrank,1},
        {"num_attention_heads",&o->n_q_heads,1},{"num_key_value_heads",&o->n_kv_heads,1},{"head_dim",&o->head_dim,1},
        {"linear_num_key_heads",&o->gdn_n_k_heads,1},{"linear_num_value_heads",&o->gdn_n_v_heads,1},
        {"linear_key_head_dim",&o->gdn_head_dim,1},{"num_experts",&o->n_routed_experts,1},
        {"num_experts_per_tok",&o->n_experts_per_tok,1},{"moe_intermediate_size",&o->moe_ffn_dim,1},
        {"shared_expert_intermediate_size",&o->shared_ffn_dim,1},{"vocab_size",&o->vocab_size,1},
        {"linear_conv_kernel_dim",&o->gdn_conv_kernel,0},{"indexer_compress_ratio",&o->qsa_compress_ratio,0},
        {"indexer_n_heads",&o->qsa_idx_heads,0},{"indexer_head_dim",&o->qsa_idx_dim,0},
        {"indexer_budget",&o->qsa_budget,0},{"qsa_sink",&o->qsa_sink,0},{"qsa_local",&o->qsa_local,0}
    };
    for (size_t i = 0u; i < sizeof(f) / sizeof(f[0]); ++i) if (!js_u32(ts, te, f[i].k, f[i].d) && f[i].req) return 0;
    uint32_t vhd = 0u, pe = 0u, ml = 0u, fi = 4u; int64_t t64 = 0; float prf = 1.0f;
    if (js_key(ts, te, "hc_count", &vs, &ve) && !js_u32(ts, te, "hc_count", &o->hc_count)) return 0;
    if (js_u32(ts, te, "linear_value_head_dim", &vhd) && vhd != o->gdn_head_dim) return 0;
    (void)js_num(ts, te, "rms_norm_eps", 1, NULL, &o->rms_eps);
    (void)js_num(ts, te, "eos_token_id", 0, &o->eos_id, NULL);
    if (js_num(ts, te, "seed", 0, &t64, NULL) && t64 >= 0) o->ple_seed = (uint64_t)t64;
    if (js_u32(ts, te, "ple_embed_dim", &pe)) { if (!pe || (pe % KONT_QWEN4_PLE_TOTAL_HEADS)) return 0; o->ple_head_dim = pe / KONT_QWEN4_PLE_TOTAL_HEADS; }
    (void)js_u32(ts, te, "ple_head_dim", &o->ple_head_dim);
    const char *rs = NULL, *re = NULL; const int hrp = js_key(ts, te, "rope_parameters", &rs, &re) && *rs == '{';
    if (!js_num(ts, te, "partial_rotary_factor", 1, NULL, &prf) && hrp) (void)js_num(rs, re, "partial_rotary_factor", 1, NULL, &prf);
    if (!js_num(ts, te, "rope_theta", 1, NULL, &o->rope_theta) && hrp) (void)js_num(rs, re, "rope_theta", 1, NULL, &o->rope_theta);
    o->rotary_dim = (uint32_t)lrintf(prf * (float)o->head_dim); (void)js_u32(ts, te, "rotary_dim", &o->rotary_dim);
    if (js_key(ts, te, "ple_layer_ids", &vs, &ve)) {
        if (*vs != '[') return 0;
        const char *p = js_ws(vs + 1, ve);
        if (p < ve && *p != ']') {
            char *ep = NULL; const long long id1 = strtoll(p, &ep, 10);
            if (!ep || ep == p || id1 < 1 || id1 > (long long)o->n_layers) return 0;
            o->ple_layer_id = (int32_t)(id1 - 1);
        }
    }
    if (js_u32(ts, te, "mtp_num_hidden_layers", &ml) ||
        (js_key(ts, te, "mtp", &vs, &ve) && *vs == '{' && js_u32(vs, ve, "num_hidden_layers", &ml)))
        o->has_mtp = ml > 0u;
    if (js_key(ts, te, "layer_types", &vs, &ve)) {
        if (*vs != '[') return 0;
        uint32_t idx = 0u;
        for (const char *p = js_ws(vs + 1, ve); p < ve && *p != ']';) {
            const char *q = js_str(p, ve); if (!q || idx >= KONT_QWEN4_MAX_LAYERS) return 0;
            if (js_eq(p, q, "full_attention")) o->layer_is_qsa[idx++] = 1u;
            else if (js_eq(p, q, "linear_attention")) o->layer_is_qsa[idx++] = 0u;
            else return 0;
            p = js_ws(q, ve); if (p < ve && *p == ',') p = js_ws(p + 1, ve);
        }
        if (idx != o->n_layers) return 0;
    } else {
        (void)js_u32(ts, te, "full_attention_interval", &fi);
        if (!fi || o->n_layers > KONT_QWEN4_MAX_LAYERS) return 0;
        for (uint32_t l = 0u; l < o->n_layers; ++l) o->layer_is_qsa[l] = (((l + 1u) % fi) == 0u) ? 1u : 0u;
    }
    return q4_valid_cfg(o) ? 1 : 0;
}

/* ---- 2. Structured Model & O(1) COW Session Internals ---- */

typedef struct { float *base; size_t off; uint64_t rng; kont_qwen4_weight_visit_fn fn; void *ctx; int ok; } q4_bump_t;
typedef struct { float *hc_norm, *w_down, *w_up, *w_inject; } q4_hc_w_t;
typedef struct {
    uint8_t is_qsa; q4_hc_w_t attn_hc, mlp_hc;
    float *qkv_proj, *conv_w, *a_proj, *b_proj, *A_log, *dt_bias, *z_proj, *o_proj, *linear_norm_w;
    float *q_proj, *k_proj, *v_proj, *q_norm, *k_norm, *index_qk_proj, *index_q_ln, *index_k_ln;
    float *router, *w_gate, *w_up, *w_down, *sh_gate, *sh_up, *sh_down, *sh_gate_scalar;
} q4_layer_t;

struct kont_qwen4_model {
    kont_qwen4_config_t cfg; uint32_t n_gdn_layers, n_qsa_layers, layer_sub_idx[KONT_QWEN4_MAX_LAYERS];
    float *w_slab, *embed_tokens, *lm_head, *ple_proj, *mtp_norm_emb, *mtp_norm_hid, *mtp_fc_proj;
    kont_qwen4_ple_params_t ple_params; kont_qwen4_ple_strata_t *ple_strata;
    uint16_t *ple_bf16; uint64_t ple_backing_rows;
    q4_layer_t *layers, mtp_layer; q4_hc_w_t final_hc, mtp_final_hc;
    void *loader_owned; void (*loader_cleanup)(void *);
};

typedef struct {
    uint32_t refcnt, pos, max_seq_len, qsa_n_blocks; int64_t x_tm2, x_tm1;
    size_t buf_floats, gdn_s_stride, gdn_c_stride, gdn_total, qsa_kv_stride, qsa_kb_stride, qsa_kt_stride;
    float *buf; int32_t *tok_hist;
} q4_sess_state_t;

struct kont_qwen4_session { const kont_qwen4_model_t *model; q4_sess_state_t *st; };

static float *q4_take(q4_bump_t *b, const char *pfx, const char *suf,
                      uint32_t r, uint32_t d0, uint32_t d1, uint32_t d2, float sc, float bias) {
    const size_t n = (size_t)d0 * (r >= 2u ? (size_t)d1 : 1u) * (r >= 3u ? (size_t)d2 : 1u);
    float *p = b->base ? (b->base + b->off) : NULL; b->off += n;
    if (!p || !b->ok) return p;
    if (b->fn) {
        char nm[160]; const uint32_t sh[3] = { d0, d1, d2 };
        snprintf(nm, sizeof(nm), "%s%s", pfx, suf);
        if (!b->fn(b->ctx, nm, p, r, sh)) b->ok = 0;
    } else for (size_t i = 0u; i < n; ++i) p[i] = bias + q4_rsym(&b->rng, sc);
    return p;
}
static void bind_hc(q4_hc_w_t *hc, const char *p, uint32_t H, uint32_t lr, int inj, int fin, q4_bump_t *b) {
    const uint32_t CH = KONT_QWEN4_HC_COUNT * H;
    hc->hc_norm  = q4_take(b, p, fin ? "hc_norm.weight" : "norm.weight", 2u, KONT_QWEN4_HC_COUNT, H, 0u, 0.05f, 0.0f);
    hc->w_down   = q4_take(b, p, fin ? "w_down.weight"  : "down.weight", 2u, lr, CH, 0u, 0.08f, 0.0f);
    hc->w_up     = q4_take(b, p, fin ? "w_up.weight"    : "up.weight",   2u, CH, lr, 0u, 0.08f, 0.0f);
    hc->w_inject = inj ? q4_take(b, p, "inject.weight", 2u, KONT_QWEN4_HC_COUNT, CH, 0u, 0.05f, 0.0f) : NULL;
}
static void bind_layer(q4_layer_t *L, const char *p, const kont_qwen4_config_t *c, uint8_t is_qsa, q4_bump_t *b) {
    const uint32_t H = c->hidden_dim, E = c->n_routed_experts, MF = c->moe_ffn_dim, SF = c->shared_ffn_dim;
    char pa[96], pm[96]; snprintf(pa, sizeof(pa), "%shc_attn_", p); snprintf(pm, sizeof(pm), "%shc_moe_", p);
    L->is_qsa = is_qsa; bind_hc(&L->attn_hc, pa, H, c->hc_lowrank, 1, 0, b); bind_hc(&L->mlp_hc, pm, H, c->hc_lowrank, 1, 0, b);
    if (!is_qsa) {
        const uint32_t qkv = (2u * c->gdn_n_k_heads + c->gdn_n_v_heads) * c->gdn_head_dim, vd = c->gdn_n_v_heads * c->gdn_head_dim;
        L->qkv_proj = q4_take(b, p, "linear_attn.qkv_proj.weight", 2u, qkv, H, 0u, 0.08f, 0.0f); L->conv_w = q4_take(b, p, "linear_attn.conv1d.weight", 2u, qkv, c->gdn_conv_kernel, 0u, 0.2f, 0.05f);
        L->a_proj = q4_take(b, p, "linear_attn.a_proj.weight", 2u, c->gdn_n_v_heads, H, 0u, 0.08f, 0.0f); L->b_proj = q4_take(b, p, "linear_attn.b_proj.weight", 2u, c->gdn_n_v_heads, H, 0u, 0.08f, 0.0f);
        L->A_log = q4_take(b, p, "linear_attn.A_log", 1u, c->gdn_n_v_heads, 0u, 0u, 0.3f, -1.0f); L->dt_bias = q4_take(b, p, "linear_attn.dt_bias", 1u, c->gdn_n_v_heads, 0u, 0u, 0.2f, 0.0f);
        L->z_proj = q4_take(b, p, "linear_attn.z_proj.weight", 2u, vd, H, 0u, 0.08f, 0.0f); L->o_proj = q4_take(b, p, "linear_attn.o_proj.weight", 2u, H, vd, 0u, 0.08f, 0.0f);
        L->linear_norm_w = q4_take(b, p, "linear_attn.norm.weight", 1u, c->gdn_head_dim, 0u, 0u, 0.05f, 1.0f);
    } else {
        const uint32_t qd = c->n_q_heads * c->head_dim, kvd = c->n_kv_heads * c->head_dim, iqk = (c->qsa_idx_heads + 1u) * c->qsa_idx_dim;
        L->q_proj = q4_take(b, p, "self_attn.q_proj.weight", 2u, 2u * qd, H, 0u, 0.08f, 0.0f); L->k_proj = q4_take(b, p, "self_attn.k_proj.weight", 2u, kvd, H, 0u, 0.08f, 0.0f);
        L->v_proj = q4_take(b, p, "self_attn.v_proj.weight", 2u, kvd, H, 0u, 0.08f, 0.0f); L->o_proj = q4_take(b, p, "self_attn.o_proj.weight", 2u, H, qd, 0u, 0.08f, 0.0f);
        L->q_norm = q4_take(b, p, "self_attn.q_norm.weight", 1u, c->head_dim, 0u, 0u, 0.05f, 0.0f); L->k_norm = q4_take(b, p, "self_attn.k_norm.weight", 1u, c->head_dim, 0u, 0u, 0.05f, 0.0f);
        L->index_qk_proj = q4_take(b, p, "self_attn.index_qk_proj.weight", 2u, iqk, H, 0u, 0.08f, 0.0f);
        L->index_q_ln = q4_take(b, p, "self_attn.index_q_ln.weight", 1u, c->qsa_idx_dim, 0u, 0u, 0.05f, 0.0f); L->index_k_ln = q4_take(b, p, "self_attn.index_k_ln.weight", 1u, c->qsa_idx_dim, 0u, 0u, 0.05f, 0.0f);
    }
    L->router = q4_take(b, p, "mlp.router.weight", 2u, E, H, 0u, 0.1f, 0.0f); L->w_gate = q4_take(b, p, "mlp.experts.gate_proj.weight", 3u, E, MF, H, 0.08f, 0.0f);
    L->w_up = q4_take(b, p, "mlp.experts.up_proj.weight", 3u, E, MF, H, 0.08f, 0.0f); L->w_down = q4_take(b, p, "mlp.experts.down_proj.weight", 3u, E, H, MF, 0.08f, 0.0f);
    L->sh_gate = q4_take(b, p, "mlp.shared_expert.gate_proj.weight", 2u, SF, H, 0u, 0.08f, 0.0f); L->sh_up = q4_take(b, p, "mlp.shared_expert.up_proj.weight", 2u, SF, H, 0u, 0.08f, 0.0f);
    L->sh_down = q4_take(b, p, "mlp.shared_expert.down_proj.weight", 2u, H, SF, 0u, 0.08f, 0.0f); L->sh_gate_scalar = q4_take(b, p, "mlp.shared_expert_gate.weight", 1u, H, 0u, 0u, 0.08f, 0.0f);
}
static void bind_model(kont_qwen4_model_t *m, q4_bump_t *b) {
    const kont_qwen4_config_t *c = &m->cfg; const uint32_t V = c->vocab_size, H = c->hidden_dim;
    m->embed_tokens = q4_take(b, "", "model.embed_tokens.weight", 2u, V, H, 0u, 0.25f, 0.0f); m->lm_head = q4_take(b, "", "lm_head.weight", 2u, V, H, 0u, 0.15f, 0.0f);
    bind_hc(&m->final_hc, "model.hyper_connection_mixer.", H, c->hc_lowrank, 0, 1, b);
    for (uint32_t l = 0u; l < c->n_layers; ++l) { char pfx[48]; snprintf(pfx, sizeof(pfx), "model.layers.%u.", l); bind_layer(&m->layers[l], pfx, c, c->layer_is_qsa[l], b); }
    if (c->ple_layer_id >= 0) { char pfx[48]; snprintf(pfx, sizeof(pfx), "model.layers.%d.", c->ple_layer_id); m->ple_proj = q4_take(b, pfx, "ple.proj.weight", 2u, H, KONT_QWEN4_PLE_TOTAL_HEADS * c->ple_head_dim, 0u, 0.06f, 0.0f); }
    if (c->has_mtp) {
        m->mtp_norm_emb = q4_take(b, "mtp.", "norm_emb.weight", 1u, H, 0u, 0u, 0.05f, 0.0f); m->mtp_norm_hid = q4_take(b, "mtp.", "norm_hid.weight", 1u, H, 0u, 0u, 0.05f, 0.0f);
        m->mtp_fc_proj = q4_take(b, "mtp.", "fc.weight", 2u, H, 2u * H, 0u, 0.08f, 0.0f);
        bind_layer(&m->mtp_layer, "mtp.layers.0.", c, 1u, b); bind_hc(&m->mtp_final_hc, "mtp.hyper_connection_mixer.", H, c->hc_lowrank, 0, 1, b);
    }
}
static kont_qwen4_model_t *q4_model_alloc_slab(const kont_qwen4_config_t *cfg, q4_bump_t *b) {
    if (!q4_valid_cfg(cfg)) return NULL;
    kont_qwen4_model_t *m = (kont_qwen4_model_t *)calloc(1u, sizeof(*m)); if (!m) return NULL;
    m->cfg = *cfg; m->layers = (q4_layer_t *)calloc(cfg->n_layers, sizeof(*m->layers));
    if (!m->layers) { kont_qwen4_model_destroy(m); return NULL; }
    for (uint32_t l = 0u; l < cfg->n_layers; ++l) m->layer_sub_idx[l] = cfg->layer_is_qsa[l] ? m->n_qsa_layers++ : m->n_gdn_layers++;
    q4_bump_t cnt = { NULL, 0u, b->rng, NULL, NULL, 1 }; bind_model(m, &cnt);
    if (!(m->w_slab = (float *)calloc(cnt.off ? cnt.off : 1u, sizeof(float)))) { kont_qwen4_model_destroy(m); return NULL; }
    b->base = m->w_slab; b->off = 0u; b->ok = 1; bind_model(m, b);
    if (!b->ok) { kont_qwen4_model_destroy(m); return NULL; }
    return m;
}
kont_qwen4_model_t *kont_qwen4_model_create_synthetic(const kont_qwen4_config_t *cfg, uint64_t seed) {
    q4_bump_t b = { NULL, 0u, seed ? seed : 0x517CC1B727220A95ULL, NULL, NULL, 1 };
    kont_qwen4_model_t *m = q4_model_alloc_slab(cfg, &b); if (!m) return NULL;
    if (cfg->ple_layer_id >= 0) {
        const uint64_t rows = 512ULL; const size_t hd = cfg->ple_head_dim;
        if (!kont_qwen4_ple_init_params(&m->ple_params, cfg->ple_seed, cfg->vocab_size, 0u) ||
            !(m->ple_bf16 = (uint16_t *)malloc((size_t)rows * hd * sizeof(uint16_t)))) { kont_qwen4_model_destroy(m); return NULL; }
        m->ple_backing_rows = rows;
        for (size_t i = 0u; i < (size_t)rows * hd; ++i) m->ple_bf16[i] = q4_f32_bf16(q4_rsym(&b.rng, 0.25f));
        m->ple_strata = kont_qwen4_ple_strata_create(rows, cfg->ple_head_dim, 8ULL * (uint64_t)hd * 2ULL, m->ple_bf16, rows * (uint64_t)hd * 2ULL, -1);
        if (!m->ple_strata) { kont_qwen4_model_destroy(m); return NULL; }
        for (uint64_t r = 0ULL; r < 4ULL; ++r) (void)kont_qwen4_ple_strata_pin_hot_row(m->ple_strata, r, m->ple_bf16 + (size_t)r * hd);
    }
    return m;
}
int32_t kont_qwen4_model_visit_weights(kont_qwen4_model_t *m, kont_qwen4_weight_visit_fn fn, void *ctx) {
    if (!m || !fn || !m->w_slab) return 0;
    q4_bump_t b = { m->w_slab, 0u, 0ULL, fn, ctx, 1 }; bind_model(m, &b); return b.ok ? 1 : 0;
}
int32_t kont_qwen4_model_ple_backing(const kont_qwen4_model_t *m, const uint16_t **out_bf16, uint64_t *out_rows) {
    if (!m || !m->ple_bf16 || !out_bf16 || !out_rows) return 0;
    *out_bf16 = m->ple_bf16; *out_rows = m->ple_backing_rows; return 1;
}
kont_qwen4_model_t *kont_qwen4_model_create_from_loader(const kont_qwen4_config_t *cfg, kont_qwen4_weight_visit_fn fill_fn,
    void *ctx, const void *ple_mmap_base, uint64_t ple_mmap_bytes, uint64_t ple_rows, uint64_t ple_hot_cap_bytes,
    int ple_mmap_fd, void *loader_owned, void (*loader_cleanup)(void *)) {
    if (!fill_fn) return NULL;
    q4_bump_t b = { NULL, 0u, 0ULL, fill_fn, ctx, 1 };
    kont_qwen4_model_t *m = q4_model_alloc_slab(cfg, &b); if (!m) return NULL;
    if (cfg->ple_layer_id >= 0) {
        if (!ple_mmap_base || !ple_rows || !kont_qwen4_ple_init_params(&m->ple_params, cfg->ple_seed, cfg->vocab_size, 0u) ||
            !(m->ple_strata = kont_qwen4_ple_strata_create(ple_rows, cfg->ple_head_dim, ple_hot_cap_bytes, ple_mmap_base, ple_mmap_bytes, ple_mmap_fd))) {
            kont_qwen4_model_destroy(m); return NULL;
        }
        m->ple_backing_rows = ple_rows;
    }
    m->loader_owned = loader_owned; m->loader_cleanup = loader_cleanup; return m;
}
void kont_qwen4_model_destroy(kont_qwen4_model_t *m) {
    if (!m) return;
    kont_qwen4_ple_strata_destroy(m->ple_strata); if (m->loader_cleanup) m->loader_cleanup(m->loader_owned);
    free(m->ple_bf16); free(m->w_slab); free(m->layers); free(m);
}
const kont_qwen4_config_t *kont_qwen4_model_config(const kont_qwen4_model_t *m) { return m ? &m->cfg : NULL; }
kont_qwen4_ple_strata_t *kont_qwen4_model_ple_strata(kont_qwen4_model_t *m)     { return m ? m->ple_strata : NULL; }

/* ---- 3. O(1) Copy-On-Write Session State Management ---- */

static void sess_rel(q4_sess_state_t *st) { if (st && --st->refcnt == 0u) { free(st->tok_hist); free(st->buf); free(st); } }
static int sess_detach(kont_qwen4_session_t *s) {
    if (!s || !s->st) return 0;
    if (s->st->refcnt == 1u) return 1;
    q4_sess_state_t *ns = (q4_sess_state_t *)malloc(sizeof(*ns)); if (!ns) return 0;
    *ns = *s->st; ns->refcnt = 1u;
    ns->buf = (float *)malloc(ns->buf_floats * sizeof(float)); ns->tok_hist = (int32_t *)malloc((size_t)ns->max_seq_len * sizeof(int32_t));
    if (!ns->buf || !ns->tok_hist) { free(ns->buf); free(ns->tok_hist); free(ns); return 0; }
    memcpy(ns->buf, s->st->buf, ns->buf_floats * sizeof(float)); memcpy(ns->tok_hist, s->st->tok_hist, (size_t)ns->max_seq_len * sizeof(int32_t));
    sess_rel(s->st); s->st = ns; return 1;
}
kont_qwen4_session_t *kont_qwen4_session_create(const kont_qwen4_model_t *m, uint32_t max_seq_len) {
    if (!m || !max_seq_len) return NULL;
    const kont_qwen4_config_t *c = &m->cfg;
    q4_sess_state_t *st = (q4_sess_state_t *)calloc(1u, sizeof(*st));
    kont_qwen4_session_t *s = (kont_qwen4_session_t *)calloc(1u, sizeof(*s));
    if (!st || !s) { free(st); free(s); return NULL; }
    const size_t qkv_d = (size_t)(2u * c->gdn_n_k_heads + c->gdn_n_v_heads) * c->gdn_head_dim;
    st->refcnt = 1u; st->max_seq_len = max_seq_len; st->x_tm2 = c->eos_id; st->x_tm1 = c->eos_id;
    st->gdn_s_stride = (size_t)c->gdn_n_v_heads * c->gdn_head_dim * c->gdn_head_dim;
    st->gdn_c_stride = qkv_d * c->gdn_conv_kernel;
    st->gdn_total = (size_t)m->n_gdn_layers * (st->gdn_s_stride + st->gdn_c_stride);
    st->qsa_kv_stride = (size_t)max_seq_len * c->n_kv_heads * c->head_dim;
    st->qsa_kb_stride = (size_t)(max_seq_len / KONT_QWEN4_QSA_COMPRESS_RATIO + 1u) * c->qsa_idx_dim;
    st->qsa_kt_stride = (size_t)max_seq_len * c->qsa_idx_dim;
    st->buf_floats = st->gdn_total + (size_t)m->n_qsa_layers * (2u * st->qsa_kv_stride + st->qsa_kb_stride + st->qsa_kt_stride);
    st->buf = (float *)calloc(st->buf_floats ? st->buf_floats : 1u, sizeof(float));
    st->tok_hist = (int32_t *)calloc(max_seq_len, sizeof(int32_t));
    if (!st->buf || !st->tok_hist) { free(st->buf); free(st->tok_hist); free(st); free(s); return NULL; }
    s->model = m; s->st = st; return s;
}
void kont_qwen4_session_destroy(kont_qwen4_session_t *s) { if (s) { sess_rel(s->st); free(s); } }
kont_qwen4_session_t *kont_qwen4_session_clone(const kont_qwen4_session_t *src) {
    if (!src || !src->st) return NULL;
    kont_qwen4_session_t *d = (kont_qwen4_session_t *)malloc(sizeof(*d)); if (!d) return NULL;
    src->st->refcnt++; d->model = src->model; d->st = src->st; return d;
}
int32_t kont_qwen4_session_rewind(kont_qwen4_session_t *sess, const kont_qwen4_session_t *snap) {
    if (!sess || !snap || !snap->st || sess->model != snap->model) return 0;
    if (sess->st != snap->st) { snap->st->refcnt++; sess_rel(sess->st); sess->st = snap->st; }
    return 1;
}
int32_t kont_qwen4_session_rewind_to(kont_qwen4_session_t *s, const kont_qwen4_session_t *snap) { return kont_qwen4_session_rewind(s, snap); }
int32_t kont_qwen4_session_rewind_pos(kont_qwen4_session_t *sess, uint32_t p_min) {
    if (!sess || !sess->st || p_min > sess->st->pos || !sess_detach(sess)) return 0;
    q4_sess_state_t *st = sess->st; const kont_qwen4_model_t *m = sess->model;
    const uint32_t keep = p_min / KONT_QWEN4_QSA_COMPRESS_RATIO;
    const size_t max_b = st->max_seq_len / KONT_QWEN4_QSA_COMPRESS_RATIO + 1u, qo = 2u * st->qsa_kv_stride + st->qsa_kb_stride + st->qsa_kt_stride;
    for (uint32_t qi = 0u; qi < m->n_qsa_layers && keep < max_b; ++qi)
        memset(st->buf + st->gdn_total + (size_t)qi * qo + 2u * st->qsa_kv_stride + (size_t)keep * m->cfg.qsa_idx_dim, 0, (max_b - keep) * m->cfg.qsa_idx_dim * sizeof(float));
    st->pos = p_min; st->qsa_n_blocks = keep;
    st->x_tm1 = (p_min >= 1u) ? (int64_t)st->tok_hist[p_min - 1u] : m->cfg.eos_id;
    st->x_tm2 = (p_min >= 2u) ? (int64_t)st->tok_hist[p_min - 2u] : m->cfg.eos_id;
    return 1;
}
uint32_t kont_qwen4_session_pos(const kont_qwen4_session_t *s)        { return (s && s->st) ? s->st->pos : 0u; }
uint32_t kont_qwen4_session_qsa_blocks(const kont_qwen4_session_t *s) { return (s && s->st) ? s->st->qsa_n_blocks : 0u; }

/* ---- 4. Core Layer Kernels (GDN, QSA, Sparse MoE, PLE) ---- */

static int run_gdn(const kont_qwen4_config_t *c, const q4_layer_t *L, float *S_all, float *conv_buf, const float *x, float *out_H) {
    const uint32_t H = c->hidden_dim, nk = c->gdn_n_k_heads, nv = c->gdn_n_v_heads, dk = c->gdn_head_dim, ck = c->gdn_conv_kernel;
    const uint32_t rep = nv / nk, qkv_d = (2u * nk + nv) * dk, vd = nv * dk;
    float *tmp = (float *)malloc(((size_t)qkv_d + 2u * vd + dk) * sizeof(float)); if (!tmp) return 0;
    float *qkv = tmp, *z = qkv + qkv_d, *y = z + vd, *pred = y + vd;
    q4_gemv(L->qkv_proj, x, qkv, qkv_d, H);
    for (uint32_t ch = 0u; ch < qkv_d; ++ch) {
        float *cb = conv_buf + (size_t)ch * ck;
        for (uint32_t j = 0u; j + 1u < ck; ++j) cb[j] = cb[j + 1u];
        cb[ck - 1u] = qkv[ch]; qkv[ch] = q4_silu(q4_dot(cb, L->conv_w + (size_t)ch * ck, ck));
    }
    float *Q = qkv, *K = Q + (size_t)nk * dk, *V = K + (size_t)nk * dk; const float isdk = 1.0f / sqrtf((float)dk);
    for (uint32_t hk = 0u; hk < nk; ++hk) {
        float *qh = Q + (size_t)hk * dk, *kh = K + (size_t)hk * dk;
        const float iq = isdk / sqrtf(q4_dot(qh, qh, dk) + c->rms_eps), ik = 1.0f / sqrtf(q4_dot(kh, kh, dk) + c->rms_eps);
        for (uint32_t d = 0u; d < dk; ++d) { qh[d] *= iq; kh[d] *= ik; }
    }
    q4_gemv(L->z_proj, x, z, vd, H);
    for (uint32_t hv = 0u; hv < nv; ++hv) {
        const float *qh = Q + (size_t)(hv / rep) * dk, *kh = K + (size_t)(hv / rep) * dk, *vh = V + (size_t)hv * dk, *zh = z + (size_t)hv * dk;
        float *S = S_all + (size_t)hv * dk * dk, *yh = y + (size_t)hv * dk;
        const float g = expf(-expf(L->A_log[hv]) * q4_sp(q4_dot(L->a_proj + (size_t)hv * H, x, H) + L->dt_bias[hv]));
        const float beta = q4_sig(q4_dot(L->b_proj + (size_t)hv * H, x, H));
        for (uint32_t j = 0u; j < dk; ++j) { pred[j] = 0.0f; yh[j] = 0.0f; }
        for (uint32_t i = 0u; i < dk; ++i) {
            float *Si = S + (size_t)i * dk; const float ki = kh[i];
            for (uint32_t j = 0u; j < dk; ++j) { Si[j] *= g; pred[j] += Si[j] * ki; }
        }
        for (uint32_t i = 0u; i < dk; ++i) {
            float *Si = S + (size_t)i * dk; const float ki = kh[i], qi = qh[i];
            for (uint32_t j = 0u; j < dk; ++j) { Si[j] += ki * beta * (vh[j] - pred[j]); yh[j] += Si[j] * qi; }
        }
        const float ir = 1.0f / sqrtf(q4_dot(yh, yh, dk) / (float)dk + c->rms_eps);
        for (uint32_t j = 0u; j < dk; ++j) yh[j] = yh[j] * ir * L->linear_norm_w[j] * q4_silu(zh[j]);
    }
    q4_gemv(L->o_proj, y, out_H, H, vd); free(tmp); return 1;
}

typedef struct { float score; uint32_t idx; } q4_qc_t;
static int q4_qbet(q4_qc_t a, q4_qc_t b) {
    const int an = isnan(a.score), bn = isnan(b.score);
    return (an || bn) ? ((!an && bn) || (an && bn && a.idx < b.idx)) : (a.score > b.score || (a.score == b.score && a.idx < b.idx));
}
static int q4_u32cmp(const void *a, const void *b) { const uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b; return (x > y) - (x < y); }
static uint32_t q4_eblk(uint32_t g, uint32_t vl, uint32_t *o, uint32_t n) {
    for (uint32_t j = 0u, b = g * KONT_QWEN4_QSA_COMPRESS_RATIO; j < KONT_QWEN4_QSA_COMPRESS_RATIO; ++j) if (b + j < vl && n < vl) o[n++] = b + j;
    return n;
}
static int q4_rmsnorm(const kont_qwen4_accel_ops_t *ac, const float *x, const float *w, float *o, uint32_t ns, uint32_t H, float eps) {
    if (ac && ac->rmsnorm_zc) return ac->rmsnorm_zc(x, w, o, ns, H, eps) ? 1 : 0;
    kont_qwen4_rmsnorm_zero_centered_f32(x, w, o, ns, H, eps); return 1;
}
static int q4_qsa_sel(const kont_qwen4_config_t *c, const kont_qwen4_accel_ops_t *ac,
                      const float *iq, const float *kb, uint32_t vl, uint32_t *sel, uint32_t *out_n) {
    const uint32_t G = vl / KONT_QWEN4_QSA_COMPRESS_RATIO, bb = c->qsa_budget / c->qsa_compress_ratio, tl = vl - G * KONT_QWEN4_QSA_COMPRESS_RATIO;
    const uint32_t tb = tl ? (bb ? ((bb - 1u < 511u) ? (bb - 1u) : 511u) : 0u) : bb, eb = (tb < G) ? tb : G;
    if (!ac || !ac->qsa_score_blocks || (uint64_t)vl <= (uint64_t)bb * KONT_QWEN4_QSA_COMPRESS_RATIO || !eb || G <= eb) {
        *out_n = kont_qwen4_qsa_index_select(iq, kb, c->qsa_idx_heads, c->qsa_idx_dim, G, vl, c->qsa_sink, c->qsa_local, bb, sel, vl); return 1;
    }
    uint32_t se = (c->qsa_sink < eb) ? c->qsa_sink : eb; if (se > G) se = G;
    uint32_t lc = (c->qsa_local < eb - se) ? c->qsa_local : (eb - se); if (lc > G - se) lc = G - se;
    const uint32_t ls = G - lc, tk = eb - se - lc; uint32_t n = 0u;
    for (uint32_t g = 0u; g < se; ++g) n = q4_eblk(g, vl, sel, n);
    if (tk > 0u && ls > se) {
        float *gs = (float *)malloc((size_t)G * sizeof(float)); q4_qc_t *hp = (q4_qc_t *)malloc((size_t)tk * sizeof(*hp)); uint32_t *bs = (uint32_t *)malloc((size_t)tk * sizeof(*bs));
        if (!gs || !hp || !bs || !ac->qsa_score_blocks(iq, kb, c->qsa_idx_heads, c->qsa_idx_dim, G, gs)) { free(gs); free(hp); free(bs); return 0; }
        uint32_t hs = 0u;
        for (uint32_t g = se; g < ls; ++g) {
            const q4_qc_t cd = { gs[g], g };
            if (hs < tk) {
                uint32_t p = hs++; hp[p] = cd;
                while (p > 0u) { const uint32_t pa = (p - 1u) / 2u; if (!q4_qbet(hp[pa], hp[p])) break; const q4_qc_t t = hp[pa]; hp[pa] = hp[p]; hp[p] = t; p = pa; }
            } else if (q4_qbet(cd, hp[0])) {
                hp[0] = cd;
                for (uint32_t p = 0u;;) {
                    const uint32_t l = 2u * p + 1u, r = l + 1u; uint32_t w = p;
                    if (l < hs && q4_qbet(hp[w], hp[l])) w = l; if (r < hs && q4_qbet(hp[w], hp[r])) w = r;
                    if (w == p) break; const q4_qc_t t = hp[p]; hp[p] = hp[w]; hp[w] = t; p = w;
                }
            }
        }
        for (uint32_t i = 0u; i < hs; ++i) bs[i] = hp[i].idx;
        qsort(bs, (size_t)hs, sizeof(uint32_t), q4_u32cmp);
        for (uint32_t i = 0u; i < hs; ++i) n = q4_eblk(bs[i], vl, sel, n);
        free(gs); free(hp); free(bs);
    }
    for (uint32_t g = ls; g < G; ++g) n = q4_eblk(g, vl, sel, n);
    for (uint32_t tok = G * KONT_QWEN4_QSA_COMPRESS_RATIO; tok < vl && n < vl; ++tok) sel[n++] = tok;
    *out_n = n; return 1;
}

static int run_qsa(const kont_qwen4_config_t *c, const q4_layer_t *L, const kont_qwen4_accel_ops_t *ac,
                   float *kc, float *vc, float *kb, float *kt, uint32_t pos, const float *x, float *out_H) {
    const uint32_t H = c->hidden_dim, nq = c->n_q_heads, nkv = c->n_kv_heads, hd = c->head_dim, qd = nq * hd, kvd = nkv * hd;
    const uint32_t iqk = (c->qsa_idx_heads + 1u) * c->qsa_idx_dim, vlen = pos + 1u, grp = nq / nkv;
    float *tmp = (float *)malloc((3u * (size_t)qd + 2u * kvd + iqk + vlen) * sizeof(float));
    uint32_t *sel = (uint32_t *)malloc((size_t)vlen * sizeof(uint32_t));
    if (!tmp || !sel) { free(tmp); free(sel); return 0; }
    float *qg = tmp, *acc = qg + 2u * qd, *kvc = acc + qd, *iq = kvc + 2u * kvd, *sc = iq + iqk;
    q4_gemv(L->q_proj, x, qg, 2u * qd, H); q4_gemv(L->k_proj, x, kvc, kvd, H); q4_gemv(L->v_proj, x, kvc + kvd, kvd, H);
    for (uint32_t h = 0u; h < nq; ++h) { float *qh = qg + (size_t)(2u * h) * hd; if (!q4_rmsnorm(ac, qh, L->q_norm, qh, 1u, hd, c->rms_eps)) { free(sel); free(tmp); return 0; } q4_rope(qh, hd, c->rotary_dim, pos, c->rope_theta); }
    for (uint32_t kh = 0u; kh < nkv; ++kh) { float *kp = kvc + (size_t)kh * hd; if (!q4_rmsnorm(ac, kp, L->k_norm, kp, 1u, hd, c->rms_eps)) { free(sel); free(tmp); return 0; } q4_rope(kp, hd, c->rotary_dim, pos, c->rope_theta); }
    memcpy(kc + (size_t)pos * kvd, kvc, (size_t)kvd * sizeof(float)); memcpy(vc + (size_t)pos * kvd, kvc + kvd, (size_t)kvd * sizeof(float));
    q4_gemv(L->index_qk_proj, x, iq, iqk, H);
    for (uint32_t h = 0u; h < c->qsa_idx_heads; ++h) { float *qi = iq + (size_t)h * c->qsa_idx_dim; if (!q4_rmsnorm(ac, qi, L->index_q_ln, qi, 1u, c->qsa_idx_dim, c->rms_eps)) { free(sel); free(tmp); return 0; } q4_rope(qi, c->qsa_idx_dim, c->rotary_dim, pos, c->rope_theta); }
    memcpy(kt + (size_t)pos * c->qsa_idx_dim, iq + (size_t)c->qsa_idx_heads * c->qsa_idx_dim, (size_t)c->qsa_idx_dim * sizeof(float));
    if ((pos % KONT_QWEN4_QSA_COMPRESS_RATIO) == KONT_QWEN4_QSA_COMPRESS_RATIO - 1u) {
        const uint32_t blk = pos / KONT_QWEN4_QSA_COMPRESS_RATIO, bpos = blk * KONT_QWEN4_QSA_COMPRESS_RATIO;
        const float *k4 = kt + (size_t)bpos * c->qsa_idx_dim; float *kout = kb + (size_t)blk * c->qsa_idx_dim;
        if (ac && ac->qsa_compress_block) { if (!ac->qsa_compress_block(k4, L->index_k_ln, c->qsa_idx_dim, c->rotary_dim, bpos, c->rope_theta, c->rms_eps, kout)) { free(sel); free(tmp); return 0; } }
        else kont_qwen4_qsa_compress_block_f32(k4, L->index_k_ln, c->qsa_idx_dim, c->rotary_dim, bpos, c->rope_theta, c->rms_eps, kout);
    }
    uint32_t n_sel = 0u; if (!q4_qsa_sel(c, ac, iq, kb, vlen, sel, &n_sel)) { free(sel); free(tmp); return 0; }
    const float scale = 1.0f / sqrtf((float)hd);
    for (uint32_t h = 0u; h < nq; ++h) {
        const uint32_t kh = h / grp; const float *qh = qg + (size_t)(2u * h) * hd, *gh = qh + hd;
        float *ah = acc + (size_t)h * hd, mx = -INFINITY, sum = 0.0f;
        for (uint32_t m = 0u; m < n_sel; ++m) { sc[m] = q4_dot(qh, kc + (size_t)sel[m] * kvd + (size_t)kh * hd, hd) * scale; if (sc[m] > mx) mx = sc[m]; }
        for (uint32_t m = 0u; m < n_sel; ++m) { sc[m] = expf(sc[m] - mx); sum += sc[m]; }
        const float inv = (sum > 0.0f) ? (1.0f / sum) : 0.0f;
        for (uint32_t d = 0u; d < hd; ++d) ah[d] = 0.0f;
        for (uint32_t m = 0u; m < n_sel; ++m) {
            const float w = sc[m] * inv, *vt = vc + (size_t)sel[m] * kvd + (size_t)kh * hd;
            for (uint32_t d = 0u; d < hd; ++d) ah[d] += w * vt[d];
        }
        for (uint32_t d = 0u; d < hd; ++d) ah[d] *= q4_sig(gh[d]);
    }
    q4_gemv(L->o_proj, acc, out_H, H, qd); free(sel); free(tmp); return 1;
}

static int run_moe(const kont_qwen4_config_t *c, const q4_layer_t *L, const float *x, float *out_H) {
    const uint32_t H = c->hidden_dim, E = c->n_routed_experts, K = c->n_experts_per_tok, mf = c->moe_ffn_dim, sf = c->shared_ffn_dim, maxf = (mf > sf) ? mf : sf;
    float *tmp = (float *)malloc(((size_t)E + 2u * maxf + H) * sizeof(float));
    uint32_t *top = (uint32_t *)malloc((size_t)K * sizeof(uint32_t)); uint8_t *used = (uint8_t *)calloc(E, 1u);
    if (!tmp || !top || !used) { free(tmp); free(top); free(used); return 0; }
    float *pr = tmp, *gb = pr + E, *ub = gb + maxf, *ey = ub + maxf, mx, ps = 0.0f, ks = 0.0f;
    q4_gemv(L->router, x, pr, E, H); mx = pr[0];
    for (uint32_t e = 1u; e < E; ++e) if (pr[e] > mx) mx = pr[e];
    for (uint32_t e = 0u; e < E; ++e) { pr[e] = expf(pr[e] - mx); ps += pr[e]; }
    for (uint32_t e = 0u; e < E; ++e) pr[e] /= ps;
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t b = 0u; float bv = -1.0f;
        for (uint32_t e = 0u; e < E; ++e) if (!used[e] && pr[e] > bv) { bv = pr[e]; b = e; }
        used[b] = 1u; top[k] = b; ks += bv;
    }
    for (uint32_t i = 0u; i < H; ++i) out_H[i] = 0.0f;
    for (uint32_t k = 0u; k < K; ++k) {
        const uint32_t e = top[k]; const float w = (ks > 0.0f) ? (pr[e] / ks) : (1.0f / (float)K);
        q4_gemv(L->w_gate + (size_t)e * mf * H, x, gb, mf, H); q4_gemv(L->w_up + (size_t)e * mf * H, x, ub, mf, H);
        for (uint32_t j = 0u; j < mf; ++j) gb[j] = q4_silu(gb[j]) * ub[j];
        q4_gemv(L->w_down + (size_t)e * H * mf, gb, ey, H, mf);
        for (uint32_t i = 0u; i < H; ++i) out_H[i] += w * ey[i];
    }
    const float shg = q4_sig(q4_dot(L->sh_gate_scalar, x, H));
    q4_gemv(L->sh_gate, x, gb, sf, H); q4_gemv(L->sh_up, x, ub, sf, H);
    for (uint32_t j = 0u; j < sf; ++j) gb[j] = q4_silu(gb[j]) * ub[j];
    q4_gemv(L->sh_down, gb, ey, H, sf);
    for (uint32_t i = 0u; i < H; ++i) out_H[i] += shg * ey[i];
    free(used); free(top); free(tmp); return 1;
}

static int ple_rows(const kont_qwen4_model_t *m, int64_t x0, int64_t x1, int64_t x2, uint64_t rows[KONT_QWEN4_PLE_TOTAL_HEADS]) {
    if (!kont_qwen4_ple_hash_token(&m->ple_params, x0, x1, x2, m->cfg.eos_id, rows)) return 0;
    if (m->ple_backing_rows < m->ple_params.total_rows)
        for (uint32_t h = 0u; h < KONT_QWEN4_PLE_TOTAL_HEADS; ++h) rows[h] %= m->ple_backing_rows;
    return 1;
}
static int q4_hc_pre(const kont_qwen4_accel_ops_t *ac, const float *h4, const q4_hc_w_t *hc, const kont_qwen4_config_t *c, float *xH, float *a) {
    return (ac && ac->hc_pre_mix) ? (ac->hc_pre_mix(h4, hc->hc_norm, hc->w_down, hc->w_up, hc->w_inject, c->hidden_dim, c->hc_lowrank, c->rms_eps, xH, a) ? 1 : 0)
                                  : (kont_qwen4_hc_pre_mix_f32(h4, hc->hc_norm, hc->w_down, hc->w_up, hc->w_inject, c->hidden_dim, c->hc_lowrank, c->rms_eps, xH, a) ? 1 : 0);
}
static int q4_hc_post(const kont_qwen4_accel_ops_t *ac, float *h4, const float *yH, const float *a, uint32_t H) {
    if (ac && ac->hc_post_inject) return ac->hc_post_inject(h4, yH, a, H) ? 1 : 0;
    kont_qwen4_hc_post_inject_f32(h4, yH, a, H); return 1;
}
static int run_layer_hc(const kont_qwen4_config_t *c, const q4_layer_t *L, const kont_qwen4_accel_ops_t *ac,
                        float *p0, float *p1, float *p2, float *p3, uint32_t pos, float *h4, float *xH, float *yH) {
    float a[KONT_QWEN4_HC_COUNT];
    if (!q4_hc_pre(ac, h4, &L->attn_hc, c, xH, a)) return 0;
    if (!(L->is_qsa ? run_qsa(c, L, ac, p0, p1, p2, p3, pos, xH, yH) : run_gdn(c, L, p0, p1, xH, yH))) return 0;
    if (!q4_hc_post(ac, h4, yH, a, c->hidden_dim) || !q4_hc_pre(ac, h4, &L->mlp_hc, c, xH, a) || !run_moe(c, L, xH, yH)) return 0;
    return q4_hc_post(ac, h4, yH, a, c->hidden_dim);
}

/* ---- 5. Forward, Batched Decode, Native MTP + PLE Prefetch & Verify ---- */

int32_t kont_qwen4_forward_step_accel_f32(kont_qwen4_model_t *m, kont_qwen4_session_t *sess, int32_t token_id,
                                          const kont_qwen4_accel_ops_t *accel, float *out_hidden_H, float *out_logits_V) {
    if (!m || !sess || sess->model != m || !sess->st || token_id < 0 || (uint32_t)token_id >= m->cfg.vocab_size ||
        sess->st->pos >= sess->st->max_seq_len || !sess_detach(sess)) return -1;
    const kont_qwen4_config_t *c = &m->cfg; q4_sess_state_t *st = sess->st;
    const uint32_t H = c->hidden_dim, V = c->vocab_size, CH = KONT_QWEN4_HC_COUNT * H;
    const size_t ple_in = (c->ple_layer_id >= 0) ? ((size_t)KONT_QWEN4_PLE_TOTAL_HEADS * c->ple_head_dim) : 0u;
    float *work = (float *)malloc(((size_t)CH + 3u * H + ple_in + (out_logits_V ? 0u : (size_t)V)) * sizeof(float));
    if (!work) return -1;
    float *h4 = work, *xH = h4 + CH, *yH = xH + H, *hid = yH + H, *pbuf = hid + H, *logits = out_logits_V ? out_logits_V : (pbuf + ple_in);
    for (uint32_t s = 0u; s < KONT_QWEN4_HC_COUNT; ++s) memcpy(h4 + (size_t)s * H, m->embed_tokens + (size_t)token_id * H, (size_t)H * sizeof(float));
    int ok = 1;
    for (uint32_t l = 0u; l < c->n_layers && ok; ++l) {
        if ((int32_t)l == c->ple_layer_id && m->ple_strata) {
            uint64_t rows[KONT_QWEN4_PLE_TOTAL_HEADS]; const uint16_t *pbf16 = NULL; uint64_t prows = 0ULL;
            ok = ple_rows(m, (int64_t)token_id, st->x_tm1, st->x_tm2, rows) &&
                 ((accel && accel->ple_gather_bf16 && kont_qwen4_model_ple_backing(m, &pbf16, &prows) && pbf16)
                      ? accel->ple_gather_bf16(pbf16, prows, c->ple_head_dim, rows, pbuf)
                      : kont_qwen4_ple_strata_gather_f32(m->ple_strata, rows, pbuf));
            if (!ok) break;
            q4_gemv(m->ple_proj, pbuf, yH, H, (uint32_t)ple_in);
            for (uint32_t s = 0u; s < KONT_QWEN4_HC_COUNT; ++s) for (uint32_t i = 0u; i < H; ++i) h4[(size_t)s * H + i] += yH[i];
        }
        const q4_layer_t *L = &m->layers[l]; const uint32_t si = m->layer_sub_idx[l];
        if (!L->is_qsa) {
            float *gb = st->buf + (size_t)si * (st->gdn_s_stride + st->gdn_c_stride);
            ok = run_layer_hc(c, L, accel, gb, gb + st->gdn_s_stride, NULL, NULL, st->pos, h4, xH, yH);
        } else {
            const size_t qo = 2u * st->qsa_kv_stride + st->qsa_kb_stride + st->qsa_kt_stride;
            float *qb = st->buf + st->gdn_total + (size_t)si * qo;
            ok = run_layer_hc(c, L, accel, qb, qb + st->qsa_kv_stride, qb + 2u * st->qsa_kv_stride,
                              qb + 2u * st->qsa_kv_stride + st->qsa_kb_stride, st->pos, h4, xH, yH);
        }
    }
    int32_t nt = -1;
    if (ok && q4_hc_pre(accel, h4, &m->final_hc, c, hid, NULL)) {
        if (out_hidden_H) memcpy(out_hidden_H, hid, (size_t)H * sizeof(float));
        q4_gemv(m->lm_head, hid, logits, V, H); nt = q4_argmax(logits, V);
        st->tok_hist[st->pos] = token_id;
        st->x_tm2 = st->x_tm1; st->x_tm1 = (int64_t)token_id; st->pos++;
        st->qsa_n_blocks = st->pos / KONT_QWEN4_QSA_COMPRESS_RATIO;
    }
    free(work); return nt;
}
int32_t kont_qwen4_forward_step_f32(kont_qwen4_model_t *m, kont_qwen4_session_t *sess, int32_t token_id,
                                    float *out_hidden_H, float *out_logits_V) {
    return kont_qwen4_forward_step_accel_f32(m, sess, token_id, NULL, out_hidden_H, out_logits_V);
}

int32_t kont_qwen4_forward_batch_f32(kont_qwen4_model_t *m, kont_qwen4_session_t **sessions, const int32_t *tokens,
                                     uint32_t B, float *out_hidden_BxH, float *out_logits_BxV) {
    if (!m || !sessions || !tokens || !B) return 0;
    const size_t H = m->cfg.hidden_dim, V = m->cfg.vocab_size;
    for (uint32_t b = 0u; b < B; ++b)
        if (kont_qwen4_forward_step_f32(m, sessions[b], tokens[b], out_hidden_BxH ? (out_hidden_BxH + (size_t)b * H) : NULL,
                                        out_logits_BxV ? (out_logits_BxV + (size_t)b * V) : NULL) < 0) return 0;
    return 1;
}

int32_t kont_qwen4_mtp_draft_with_ple_prefetch(kont_qwen4_model_t *m, const kont_qwen4_session_t *sess,
                                               const float *last_hidden_H, int32_t last_tok, uint32_t K,
                                               int32_t *out_draft_toks, uint32_t *out_ple_prefetches) {
    if (!m || !sess || !sess->st || sess->model != m || !m->cfg.has_mtp || !last_hidden_H ||
        !out_draft_toks || !K || last_tok < 0 || (uint32_t)last_tok >= m->cfg.vocab_size) return -1;
    const kont_qwen4_config_t *c = &m->cfg; const uint32_t H = c->hidden_dim, V = c->vocab_size, CH = KONT_QWEN4_HC_COUNT * H;
    const size_t kvd = (size_t)c->n_kv_heads * c->head_dim, kbs = (size_t)(K / KONT_QWEN4_QSA_COMPRESS_RATIO + 1u) * c->qsa_idx_dim, kts = (size_t)K * c->qsa_idx_dim;
    float *buf = (float *)calloc((size_t)CH + 6u * H + V + 2u * K * kvd + kbs + kts, sizeof(float)); if (!buf) return -1;
    float *h4 = buf, *cur_h = h4 + CH, *cat = cur_h + H, *xH = cat + 2u * H, *yH = xH + H, *logits = yH + H;
    float *kc = logits + V, *vc = kc + (size_t)K * kvd, *kb = vc + (size_t)K * kvd, *kt = kb + kbs;
    memcpy(cur_h, last_hidden_H, (size_t)H * sizeof(float));
    uint32_t pref = 0u; int64_t p2 = sess->st->x_tm2, p1 = sess->st->x_tm1; uint64_t rows[KONT_QWEN4_PLE_TOTAL_HEADS];
    if (m->ple_strata && ple_rows(m, (int64_t)last_tok, p1, p2, rows)) pref += kont_qwen4_ple_strata_prefetch(m->ple_strata, rows, KONT_QWEN4_PLE_TOTAL_HEADS);
    p2 = p1; p1 = (int64_t)last_tok; int32_t cur_tok = last_tok; int ok = 1;
    for (uint32_t k = 0u; k < K && ok; ++k) {
        kont_qwen4_rmsnorm_zero_centered_f32(m->embed_tokens + (size_t)cur_tok * H, m->mtp_norm_emb, cat, 1u, H, c->rms_eps);
        kont_qwen4_rmsnorm_zero_centered_f32(cur_h, m->mtp_norm_hid, cat + H, 1u, H, c->rms_eps);
        q4_gemv(m->mtp_fc_proj, cat, yH, H, 2u * H);
        for (uint32_t s = 0u; s < KONT_QWEN4_HC_COUNT; ++s) memcpy(h4 + (size_t)s * H, yH, (size_t)H * sizeof(float));
        ok = run_layer_hc(c, &m->mtp_layer, NULL, kc, vc, kb, kt, k, h4, xH, yH) &&
             kont_qwen4_hc_final_collapse_f32(h4, m->mtp_final_hc.hc_norm, m->mtp_final_hc.w_down, m->mtp_final_hc.w_up, H, c->hc_lowrank, c->rms_eps, cur_h);
        if (!ok) break;
        q4_gemv(m->lm_head, cur_h, logits, V, H); const int32_t dt = q4_argmax(logits, V); if (dt < 0) { ok = 0; break; }
        out_draft_toks[k] = dt;
        if (m->ple_strata && ple_rows(m, (int64_t)dt, p1, p2, rows)) pref += kont_qwen4_ple_strata_prefetch(m->ple_strata, rows, KONT_QWEN4_PLE_TOTAL_HEADS);
        p2 = p1; p1 = (int64_t)dt; cur_tok = dt;
    }
    free(buf); if (!ok) return -1;
    if (out_ple_prefetches) *out_ple_prefetches = pref;
    return (int32_t)K;
}

int32_t kont_qwen4_spec_verify_wave(kont_qwen4_model_t *m, kont_qwen4_session_t *sess, int32_t anchor_tok,
                                    const int32_t *draft_toks, uint32_t W, int32_t *out_accepted_toks, float *out_logits_last_V) {
    if (!m || !sess || !sess->st || sess->model != m || !out_accepted_toks || (W && !draft_toks)) return -1;
    const uint32_t N = W + 1u, V = m->cfg.vocab_size; if (sess->st->pos + N > sess->st->max_seq_len) return -1;
    kont_qwen4_session_t *pre = kont_qwen4_session_clone(sess), **snaps = (kont_qwen4_session_t **)calloc(N, sizeof(*snaps));
    int32_t *preds = (int32_t *)malloc((size_t)N * sizeof(*preds));
    float *lbuf = out_logits_last_V ? (float *)malloc((size_t)N * V * sizeof(float)) : NULL;
    if (!pre || !snaps || !preds || (out_logits_last_V && !lbuf)) { kont_qwen4_session_destroy(pre); free(snaps); free(preds); free(lbuf); return -1; }
    int ok = 1;
    for (uint32_t k = 0u; k < N; ++k) {
        preds[k] = kont_qwen4_forward_step_f32(m, sess, k ? draft_toks[k - 1u] : anchor_tok, NULL, lbuf ? (lbuf + (size_t)k * V) : NULL);
        if (preds[k] < 0 || !(snaps[k] = kont_qwen4_session_clone(sess))) { ok = 0; break; }
    }
    int32_t ret = -1;
    if (ok) {
        uint32_t acc = 1u, last = 0u; out_accepted_toks[0] = preds[0];
        for (uint32_t k = 0u; k < W && preds[k] == draft_toks[k]; ++k) { out_accepted_toks[k + 1u] = preds[k + 1u]; acc = k + 2u; last = k + 1u; }
        if (kont_qwen4_session_rewind(sess, snaps[last])) {
            if (out_logits_last_V) memcpy(out_logits_last_V, lbuf + (size_t)last * V, (size_t)V * sizeof(float));
            ret = (int32_t)acc;
        }
    } else (void)kont_qwen4_session_rewind(sess, pre);
    for (uint32_t k = 0u; k < N; ++k) kont_qwen4_session_destroy(snaps[k]);
    kont_qwen4_session_destroy(pre); free(snaps); free(preds); free(lbuf); return ret;
}

/* ---- 6. Built-In End-to-End 0-ULP Self-Verifier ---- */

static int verify_config_0ulp(void) {
    static const char *off = "{\"architectures\":[\"Qwen4MoeForConditionalGeneration\"],\"model_type\":\"qwen4_moe\","
        "\"vision_config\":{\"model_type\":\"qwen4_moe_vision\",\"hidden_size\":1152,\"num_hidden_layers\":27},"
        "\"text_config\":{\"model_type\":\"qwen4_moe_text\",\"vocab_size\":248320,\"hidden_size\":2048,\"num_hidden_layers\":40,"
        "\"rms_norm_eps\":1e-06,\"eos_token_id\":248044,\"full_attention_interval\":4,\"num_attention_heads\":16,"
        "\"num_key_value_heads\":2,\"head_dim\":256,\"indexer_n_heads\":4,\"indexer_head_dim\":128,\"indexer_compress_ratio\":4,"
        "\"indexer_budget\":2048,\"linear_num_key_heads\":16,\"linear_key_head_dim\":128,\"linear_num_value_heads\":32,"
        "\"linear_value_head_dim\":128,\"linear_conv_kernel_dim\":4,\"num_experts\":256,\"num_experts_per_tok\":8,"
        "\"moe_intermediate_size\":512,\"shared_expert_intermediate_size\":512,\"hc_count\":4,\"hc_lowrank\":256,"
        "\"ple_layer_ids\":[2],\"ple_embed_dim\":2048,\"rope_parameters\":{\"rope_theta\":10000000,\"partial_rotary_factor\":0.25},"
        "\"mtp_num_hidden_layers\":1,\"mtp\":{\"num_hidden_layers\":1,\"layer_types\":[\"full_attention\"]}}}";
    static const char *elt = "{\"model_type\":\"qwen4_moe\",\"num_hidden_layers\":4,\"hidden_size\":64,\"hc_count\":4,\"hc_lowrank\":16,"
        "\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"partial_rotary_factor\":0.5,\"indexer_head_dim\":16,"
        "\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,\"linear_key_head_dim\":16,\"num_experts\":8,\"num_experts_per_tok\":2,"
        "\"moe_intermediate_size\":32,\"shared_expert_intermediate_size\":32,\"vocab_size\":128,"
        "\"layer_types\":[\"linear_attention\",\"linear_attention\",\"linear_attention\",\"full_attention\"]}";
    static const char *b1 = "{\"model_type\":\"qwen3_moe\",\"num_hidden_layers\":4,\"hidden_size\":64}";
    static const char *b2 = "{\"model_type\":\"qwen4_moe\",\"num_hidden_layers\":4,\"hidden_size\":64,\"hc_count\":2,\"hc_lowrank\":16,"
        "\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,"
        "\"linear_key_head_dim\":16,\"num_experts\":8,\"num_experts_per_tok\":2,\"moe_intermediate_size\":32,"
        "\"shared_expert_intermediate_size\":32,\"vocab_size\":128}";
    kont_qwen4_config_t c, c2; if (!kont_qwen4_parse_config_json(off, &c)) return 0;
    uint32_t qsa = 0u;
    for (uint32_t l = 0u; l < c.n_layers; ++l) { if (c.layer_is_qsa[l] != ((((l + 1u) % 4u) == 0u) ? 1u : 0u)) return 0; qsa += c.layer_is_qsa[l]; }
    return c.n_layers == 40u && c.hidden_dim == 2048u && c.hc_count == 4u && c.hc_lowrank == 256u && c.ple_layer_id == 1 &&
           c.ple_head_dim == 128u && c.ple_seed == 1234ULL && c.n_q_heads == 16u && c.n_kv_heads == 2u && c.head_dim == 256u &&
           c.rotary_dim == 64u && c.qsa_compress_ratio == 4u && c.qsa_idx_heads == 4u && c.qsa_idx_dim == 128u &&
           c.qsa_budget == 2048u && c.gdn_n_k_heads == 16u && c.gdn_n_v_heads == 32u && c.gdn_head_dim == 128u &&
           c.gdn_conv_kernel == 4u && c.n_routed_experts == 256u && c.n_experts_per_tok == 8u && c.moe_ffn_dim == 512u &&
           c.shared_ffn_dim == 512u && c.vocab_size == 248320u && c.eos_id == 248044LL && c.has_mtp == 1u && qsa == 10u &&
           kont_qwen4_parse_config_json(elt, &c2) && c2.layer_is_qsa[3] == 1u && c2.layer_is_qsa[0] == 0u &&
           !kont_qwen4_parse_config_json(b1, &c2) && !kont_qwen4_parse_config_json(b2, &c2);
}

int32_t kont_verify_qwen4_moe_e2e_0ulp(void) {
    if (!verify_config_0ulp()) return 0;
    kont_qwen4_config_t cfg = { 4u, 64u, 4u, 16u, 1, 8u, 1234ULL, 4u, 2u, 16u, 8u, 4u, 4u, 16u, 8u, 1u, 0u,
                                2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 128u, 127LL, 1e-6f, 1e7f, 1u, {0, 0, 0, 1} };
    kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0xA435B004ULL); if (!m) return 0;
    int ok = 1; kont_qwen4_session_t *ser[4] = {0}, *bat[4] = {0};
    for (uint32_t b = 0u; b < 4u; ++b) if (!(ser[b] = kont_qwen4_session_create(m, 32u)) || !(bat[b] = kont_qwen4_session_create(m, 32u))) ok = 0;
    float sh[4 * 64], bh[4 * 64], sl[4 * 128], bl[4 * 128]; int32_t last_tok = 0;
    for (uint32_t t = 0u; t < 12u && ok; ++t) {
        int32_t toks[4];
        for (uint32_t b = 0u; b < 4u; ++b) {
            toks[b] = (int32_t)((t * 7u + b * 19u + 3u) % 126u);
            const int32_t nt = kont_qwen4_forward_step_f32(m, ser[b], toks[b], sh + b * 64u, sl + b * 128u);
            if (nt < 0) ok = 0; else if (b == 0u) last_tok = nt;
        }
        if (!kont_qwen4_forward_batch_f32(m, bat, toks, 4u, bh, bl) || memcmp(sh, bh, sizeof(sh)) || memcmp(sl, bl, sizeof(sl))) ok = 0;
    }
    if (ok) {
        kont_qwen4_session_t *sr = kont_qwen4_session_clone(ser[0]), *sm = kont_qwen4_session_clone(ser[0]);
        kont_qwen4_session_t *sp = kont_qwen4_session_clone(ser[0]), *sb = kont_qwen4_session_clone(ser[0]);
        int32_t dm[4], rt[9], am[5], ap[5], ab[5]; float rl[9 * 128], wl[128], cl[128]; uint32_t pref = 0u;
        if (!sr || !sm || !sp || !sb || kont_qwen4_mtp_draft_with_ple_prefetch(m, sm, sh, last_tok, 4u, dm, &pref) != 4 ||
            !pref || kont_qwen4_session_pos(sm) != 12u) ok = 0;
        for (int32_t i = 0, cur = last_tok; i < 9 && ok; ++i) {
            if ((rt[i] = kont_qwen4_forward_step_f32(m, sr, cur, NULL, rl + (size_t)i * 128u)) < 0) ok = 0; else cur = rt[i];
        }
        const int32_t nm = ok ? kont_qwen4_spec_verify_wave(m, sm, last_tok, dm, 4u, am, wl) : -1;
        if (nm < 1 || nm > 5 || kont_qwen4_session_pos(sm) != 12u + (uint32_t)nm ||
            memcmp(am, rt, (size_t)nm * 4u) || memcmp(wl, rl + (size_t)(nm - 1) * 128u, 512u)) ok = 0;
        const int32_t np = ok ? kont_qwen4_spec_verify_wave(m, sp, last_tok, rt, 4u, ap, wl) : -1;
        if (np != 5 || kont_qwen4_session_pos(sp) != 17u || memcmp(ap, rt, 20u) || memcmp(wl, rl + 4u * 128u, 512u)) ok = 0;
        int32_t bd[4] = { rt[0], rt[1], (rt[2] + 1) % 128, rt[3] };
        const int32_t nb = ok ? kont_qwen4_spec_verify_wave(m, sb, last_tok, bd, 4u, ab, wl) : -1;
        if (nb != 3 || kont_qwen4_session_pos(sb) != 15u || memcmp(ab, rt, 12u) || memcmp(wl, rl + 2u * 128u, 512u)) ok = 0;
        for (int32_t i = 3, ct = ab[2]; i < 7 && ok; ++i) {
            const int32_t nt = kont_qwen4_forward_step_f32(m, sb, ct, NULL, cl);
            if (nt != rt[i] || memcmp(cl, rl + (size_t)i * 128u, 512u)) ok = 0; else ct = nt;
        }
        kont_qwen4_session_destroy(sr); kont_qwen4_session_destroy(sm);
        kont_qwen4_session_destroy(sp); kont_qwen4_session_destroy(sb);
    }
    /* C3 x C8 straddling-block rewind demotion (p_min % 4 != 0) + 0-ULP QSA re-compression parity. */
    if (ok) {
        if (kont_qwen4_session_rewind_pos(ser[0], 13u) || kont_qwen4_session_qsa_blocks(ser[0]) != 3u ||
            !kont_qwen4_session_rewind_pos(ser[0], 6u) || kont_qwen4_session_pos(ser[0]) != 6u || kont_qwen4_session_qsa_blocks(ser[0]) != 1u) ok = 0;
        kont_qwen4_config_t qcfg = cfg; qcfg.n_layers = 1u; qcfg.ple_layer_id = -1; qcfg.has_mtp = 0u; qcfg.layer_is_qsa[0] = 1u;
        kont_qwen4_model_t *qm = kont_qwen4_model_create_synthetic(&qcfg, 0xC3C80001ULL);
        kont_qwen4_session_t *qa = qm ? kont_qwen4_session_create(qm, 24u) : NULL, *qb = qm ? kont_qwen4_session_create(qm, 24u) : NULL;
        float la[128], lb[128]; if (!qm || !qa || !qb) ok = 0;
        for (uint32_t t = 0u; t < 10u && ok; ++t) if (kont_qwen4_forward_step_f32(qm, qa, (int32_t)(t + 1u), NULL, NULL) < 0) ok = 0;
        for (uint32_t t = 0u; t < 6u && ok; ++t) if (kont_qwen4_forward_step_f32(qm, qb, (int32_t)(t + 1u), NULL, NULL) < 0) ok = 0;
        if (ok && (!kont_qwen4_session_rewind_pos(qa, 6u) || kont_qwen4_session_qsa_blocks(qa) != 1u)) ok = 0;
        for (uint32_t t = 6u; t < 12u && ok; ++t)
            if (kont_qwen4_forward_step_f32(qm, qa, (int32_t)(t * 3u + 5u), NULL, la) != kont_qwen4_forward_step_f32(qm, qb, (int32_t)(t * 3u + 5u), NULL, lb) || memcmp(la, lb, sizeof(la))) ok = 0;
        kont_qwen4_session_destroy(qa); kont_qwen4_session_destroy(qb); kont_qwen4_model_destroy(qm);
    }
    for (uint32_t b = 0u; b < 4u; ++b) { kont_qwen4_session_destroy(ser[b]); kont_qwen4_session_destroy(bat[b]); }
    kont_qwen4_model_destroy(m); return ok ? 1 : 0;
}

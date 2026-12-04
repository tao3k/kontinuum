/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * HuggingFace `v3.1/ckpt_200.safetensors` Looped Recurrent Depth Overlay Loader
 * (`csrc/core/looped_depth_loader.c`, extracted from `looped_depth.c`).
 */

#include "looped_depth.h"
#include "qwen35_ops.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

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
    float *buf = kont_looped_alloc_shared_f32(elems);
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
    uint16_t *buf = kont_looped_alloc_shared_u16(elems);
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
    ad->alloc_passes      = active_passes;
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


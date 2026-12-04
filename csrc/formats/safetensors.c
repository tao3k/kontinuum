/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * C11 POSIX `mmap` HuggingFace `safetensors` v1 writer, single-file & multi-shard
 * FP32/FP16/BF16 loaders, `config.json` parser, and bit-exact roundtrip verifier.
 */

#include "kont_internal.h"
#include "kont_container_bounds.h"
#include "kont_weight_binding.h"
#include "safetensors_common.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

/* =========================================================================
 * 1. IEEE-754 FP16 / BF16 Conversion Helpers
 * ========================================================================= */

float kont_f16_to_f32(uint16_t h) {
    uint32_t sign = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t exp  = (h >> 10) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t bits;
    if (exp == 0) {
        if (mant == 0) {
            bits = sign;
        } else {
            exp = 127 - 14;
            while ((mant & 0x0400u) == 0) { mant <<= 1; exp--; }
            mant &= 0x03FFu;
            bits = sign | (exp << 23) | (mant << 13);
        }
    } else if (exp == 31) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + (127 - 15)) << 23) | (mant << 13);
    }
    float out;
    memcpy(&out, &bits, sizeof(float));
    return out;
}

float kont_bf16_to_f32(uint16_t b) {
    uint32_t bits = ((uint32_t)b) << 16;
    float out;
    memcpy(&out, &bits, sizeof(float));
    return out;
}

#if !(defined(__aarch64__) && defined(__APPLE__))
static uint16_t f32_to_f16_soft(float f) {
    uint32_t x;
    memcpy(&x, &f, sizeof(uint32_t));
    uint32_t sign = (x >> 16) & 0x8000u;
    int32_t  exp  = (int32_t)((x >> 23) & 0xFFu) - 127 + 15;
    uint32_t mant = x & 0x007FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return (uint16_t)sign;
        mant = (mant | 0x00800000u) >> (1 - exp);
        return (uint16_t)(sign | ((mant + 0x00001000u) >> 13));
    } else if (exp >= 31) {
        if (((x >> 23) & 0xFFu) == 0xFFu && mant != 0) return (uint16_t)(sign | 0x7E00u);
        return (uint16_t)(sign | 0x7BFFu);
    }
    uint32_t round_bit = 0x00001000u;
    if ((mant & 0x00003FFFu) == 0x00001000u) round_bit = 0u;
    mant += round_bit;
    if (mant & 0x00800000u) {
        mant = 0u;
        exp++;
        if (exp >= 31) return (uint16_t)(sign | 0x7BFFu);
    }
    return (uint16_t)(sign | ((uint32_t)exp << 10) | (mant >> 13));
}
#endif

uint16_t kont_pack_f16(float f) {
#if defined(__aarch64__) && defined(__APPLE__)
    __fp16 h = (__fp16)f;
    uint16_t u;
    memcpy(&u, &h, sizeof(uint16_t));
    return u;
#else
    return f32_to_f16_soft(f);
#endif
}

/* =========================================================================
 * 2. Minimal JSON Config & Safetensors Header Parsers (Delegated to Common)
 * ========================================================================= */

static int json_get_u32(const char *json, const char *key, uint32_t *out) {
    return kont_st_json_get_u32(json, key, out);
}

static int json_get_f32(const char *json, const char *key, float *out) {
    return kont_st_json_get_f32(json, key, out);
}

static int json_get_bool(const char *json, const char *key, uint32_t *out) {
    return kont_st_json_get_bool(json, key, out);
}

static int json_get_str(const char *json, const char *key, char *out, size_t out_cap) {
    return kont_st_json_get_str(json, key, out, out_cap);
}

static int json_get_first_array_str(const char *json, const char *key, char *out, size_t out_cap) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    const char *lb = strchr(c + 1, '[');
    if (!lb) return 0;
    const char *rb = strchr(lb + 1, ']');
    if (!rb) return 0;
    const char *q1 = strchr(lb + 1, '"');
    if (!q1 || q1 >= rb) return 0;
    const char *q2 = strchr(q1 + 1, '"');
    if (!q2 || q2 >= rb) return 0;
    size_t len = (size_t)(q2 - (q1 + 1));
    if (len == 0u || len >= out_cap) return 0;
    memcpy(out, q1 + 1, len);
    out[len] = '\0';
    return 1;
}

void kont_parse_hf_arch_name(const char *model_dir, char *arch_out, size_t arch_cap) {
    if (!model_dir || !arch_out || arch_cap < 8u) return;
    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", model_dir);
    FILE *fp = fopen(cfg_path, "rb");
    if (!fp) return;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > 1048576) { fclose(fp); return; }
    rewind(fp);
    char *cfg = (char *)malloc((size_t)sz + 1u);
    if (!cfg) { fclose(fp); return; }
    if (fread(cfg, 1, (size_t)sz, fp) == (size_t)sz) {
        cfg[sz] = '\0';
        (void)json_get_str(cfg, "model_type", arch_out, arch_cap);
    }
    free(cfg);
    fclose(fp);
}

/* ADR-0021 (Quint #29 & Lean Thm 103): Path-rename-invariant HF model identity.
 * Derives identity solely from container `config.json` metadata (`_name_or_path`
 * if non-path, else `architectures[0]` stem + structural dimensions, else
 * `arch_name` + dimensions) — NEVER from filesystem directory or filename strings. */
void kont_parse_hf_model_name(const char *model_dir, const char *arch_name,
                              uint32_t n_layers, uint32_t hidden_dim,
                              char *name_out, size_t name_cap) {
    if (!name_out || name_cap < 16u) return;
    const char *arch = (arch_name && arch_name[0]) ? arch_name : "transformer";
    snprintf(name_out, name_cap, "%s-%uL-%ud", arch, n_layers, hidden_dim);
    if (!model_dir || !model_dir[0]) return;

    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", model_dir);
    FILE *fp = fopen(cfg_path, "rb");
    if (!fp) return;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > 1048576) { fclose(fp); return; }
    rewind(fp);
    char *cfg = (char *)malloc((size_t)sz + 1u);
    if (!cfg) { fclose(fp); return; }
    if (fread(cfg, 1, (size_t)sz, fp) == (size_t)sz) {
        cfg[sz] = '\0';
        char tmp[128] = "";
        if (json_get_str(cfg, "_name_or_path", tmp, sizeof(tmp)) &&
            tmp[0] != '\0' && tmp[0] != '/' && tmp[0] != '.') {
            snprintf(name_out, name_cap, "%s", tmp);
        } else if (json_get_first_array_str(cfg, "architectures", tmp, sizeof(tmp)) && tmp[0] != '\0') {
            const char *suf = "ForCausalLM";
            size_t tlen = strlen(tmp), slen = strlen(suf);
            if (tlen > slen && strcmp(tmp + tlen - slen, suf) == 0) {
                tmp[tlen - slen] = '\0';
            }
            snprintf(name_out, name_cap, "%s-%uL-%ud", tmp, n_layers, hidden_dim);
        }
    }
    free(cfg);
    fclose(fp);
}

int kont_parse_hf_config(const char *model_dir,
                         uint32_t *n_layers, uint32_t *hidden_dim,
                         uint32_t *n_heads, uint32_t *n_kv_heads,
                         uint32_t *ffn_dim, uint32_t *vocab_size,
                         uint32_t *tie_emb, float *rms_eps, float *rope_theta) {
    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", model_dir);
    FILE *fp = fopen(cfg_path, "rb");
    if (!fp) return 0;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return 0; }
    long cfg_sz = ftell(fp);
    if (cfg_sz <= 0 || cfg_sz > 1048576) { fclose(fp); return 0; }
    rewind(fp);
    char *cfg = (char *)malloc((size_t)cfg_sz + 1u);
    if (!cfg) { fclose(fp); return 0; }
    if (fread(cfg, 1, (size_t)cfg_sz, fp) != (size_t)cfg_sz) { free(cfg); fclose(fp); return 0; }
    fclose(fp);
    cfg[cfg_sz] = '\0';

    *tie_emb = 0u;
    *rms_eps = 1e-6f;
    *rope_theta = 1000000.0f;
    int ok = json_get_u32(cfg, "num_hidden_layers", n_layers) &&
             json_get_u32(cfg, "hidden_size", hidden_dim) &&
             json_get_u32(cfg, "num_attention_heads", n_heads) &&
             json_get_u32(cfg, "intermediate_size", ffn_dim) &&
             json_get_u32(cfg, "vocab_size", vocab_size);
    if (ok) {
        if (!json_get_u32(cfg, "num_key_value_heads", n_kv_heads)) *n_kv_heads = *n_heads;
        json_get_f32(cfg, "rms_norm_eps", rms_eps);
        json_get_f32(cfg, "rope_theta", rope_theta);
        json_get_bool(cfg, "tie_word_embeddings", tie_emb);
    }
    free(cfg);
    return ok;
}

int32_t kont_st_hdr_bounds_valid(uint64_t file_size, uint64_t hdr_len, uint64_t max_hdr) {
    if (file_size < 16u || hdr_len == 0u || hdr_len > max_hdr) return 0;
    if (hdr_len > file_size - 8u) return 0;
    return 1;
}

int32_t kont_st_shard_filename_safe(const char *fname) {
    if (!fname || fname[0] == '\0' || fname[0] == '.') return 0;
    size_t len = 0u;
    for (; fname[len] != '\0'; ++len) {
        char ch = fname[len];
        if (ch == '/' || ch == '\\') return 0;
        if (ch == '.' && fname[len + 1u] == '.') return 0;
        if (len >= 250u) return 0;
    }
    return (len > 0u) ? 1 : 0;
}

int64_t kont_gguf_align_up_checked(uint64_t pos, uint64_t alignment, uint64_t file_size) {
    if (alignment == 0u || alignment > 4096u || (alignment & (alignment - 1u)) != 0u) return -1;
    uint64_t rem = alignment - 1u;
    if (pos > UINT64_MAX - rem) return -1;
    uint64_t aligned = (pos + rem) & ~rem;
    if (aligned > file_size || aligned > (uint64_t)INT64_MAX) return -1;
    return (int64_t)aligned;
}

uint64_t kont_format_fnv64_span(const uint8_t *buf, uint64_t buf_len,
                                uint64_t off, uint64_t len) {
    if (!buf || off > buf_len || len > buf_len - off) return 0ULL;
    uint64_t h = 14695981039346656037ULL;
    const uint8_t *p = buf + (size_t)off;
    for (uint64_t i = 0u; i < len; ++i) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h ? h : 1ULL;
}

static int parse_safetensors_tensor_meta(const char *json, size_t json_len,
                                         const char *tensor_name,
                                         char *dtype_out, size_t *off_start, size_t *off_end) {
    char needle[140];
    snprintf(needle, sizeof(needle), "\"%s\"", tensor_name);
    const char *p = strstr(json, needle);
    if (!p || (size_t)(p - json) >= json_len) return 0;
    const char *obj = strchr(p + strlen(needle), '{');
    if (!obj) return 0;
    const char *obj_end = strchr(obj, '}');
    if (!obj_end) return 0;

    const char *dt = strstr(obj, "\"dtype\"");
    if (!dt || dt > obj_end) return 0;
    const char *q1 = strchr(dt + 7, '"');
    if (!q1 || q1 > obj_end) return 0;
    const char *q2 = strchr(q1 + 1, '"');
    if (!q2 || q2 > obj_end) return 0;
    size_t dlen = (size_t)(q2 - (q1 + 1));
    if (dlen >= 15) return 0;
    memcpy(dtype_out, q1 + 1, dlen);
    dtype_out[dlen] = '\0';

    const char *offs = strstr(obj, "\"data_offsets\"");
    if (!offs || offs > obj_end) return 0;
    const char *lb = strchr(offs, '[');
    if (!lb || lb > obj_end) return 0;
    const char *rb = strchr(lb + 1, ']');
    if (!rb || rb > obj_end) return 0;
    for (const char *scan = lb + 1; scan < rb; ++scan) {
        if (*scan == '-') return 0;
    }
    unsigned long long s0 = 0, s1 = 0;
    if (sscanf(lb + 1, " %llu , %llu", &s0, &s1) != 2 || s1 < s0) return 0;
    *off_start = (size_t)s0;
    *off_end   = (size_t)s1;
    return 1;
}

/* =========================================================================
 * 3. Multi-Shard POSIX `mmap` Helpers & Tensor Decoders
 * ========================================================================= */

int kont_load_tensor_f32_from_mmap(float *dst, size_t count, const uint8_t *data_base,
                                   size_t data_size, const char *dtype,
                                   size_t off_start, size_t off_end) {
    if (!dst || !data_base || !dtype) return 0;
    if (off_end < off_start || off_end > data_size) return 0;
    size_t nbytes = off_end - off_start;
    const uint8_t *src = data_base + off_start;
    if (strcmp(dtype, "F32") == 0) {
        if (!kont_st_validate_tensor_span(off_start, off_end, data_size, count, sizeof(float))) return 0;
        memcpy(dst, src, nbytes);
        return 1;
    } else if (strcmp(dtype, "F16") == 0) {
        if (!kont_st_validate_tensor_span(off_start, off_end, data_size, count, sizeof(uint16_t))) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (size_t i = 0; i < count; ++i) dst[i] = kont_f16_to_f32(h[i]);
        return 1;
    } else if (strcmp(dtype, "BF16") == 0) {
        if (!kont_st_validate_tensor_span(off_start, off_end, data_size, count, sizeof(uint16_t))) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (size_t i = 0; i < count; ++i) dst[i] = kont_bf16_to_f32(b[i]);
        return 1;
    }
    return 0;
}

static int hf_shards_add_file(kont_hf_shards_t *hs, const char *path) {
    if (hs->n_shards >= KONT_MAX_SHARDS) return 0;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 16) { close(fd); return 0; }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return 0;
    const uint8_t *bytes = (const uint8_t *)mapped;
    uint64_t hdr_len = 0;
    memcpy(&hdr_len, bytes, sizeof(uint64_t));
    if (!kont_st_validate_header_bounds(hdr_len, file_size)) { munmap(mapped, file_size); return 0; }
    char *json = (char *)malloc((size_t)hdr_len + 1u);
    if (!json) { munmap(mapped, file_size); return 0; }
    memcpy(json, bytes + 8u, (size_t)hdr_len);
    json[hdr_len] = '\0';
    kont_st_shard_t *s = &hs->shards[hs->n_shards++];
    s->mapped    = mapped;
    s->file_size = file_size;
    s->json      = json;
    s->hdr_len   = (size_t)hdr_len;
    s->data_base = bytes + 8u + hdr_len;
    s->data_size = file_size - (8u + (size_t)hdr_len);
    return 1;
}

void kont_hf_shards_close(kont_hf_shards_t *hs) {
    for (uint32_t i = 0; i < hs->n_shards; ++i) {
        free(hs->shards[i].json);
        if (hs->shards[i].mapped) munmap(hs->shards[i].mapped, hs->shards[i].file_size);
    }
    hs->n_shards = 0;
}

int kont_hf_shards_open(kont_hf_shards_t *hs, const char *model_dir) {
    memset(hs, 0, sizeof(*hs));
    char path[1024];
    snprintf(path, sizeof(path), "%s/model.safetensors", model_dir);
    if (access(path, R_OK) == 0) {
        return hf_shards_add_file(hs, path);
    }
    snprintf(path, sizeof(path), "%s/model.safetensors.index.json", model_dir);
    FILE *fp = fopen(path, "rb");
    if (!fp) return 0;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return 0; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > 16 * 1024 * 1024) { fclose(fp); return 0; }
    rewind(fp);
    char *idx_json = (char *)malloc((size_t)sz + 1u);
    if (!idx_json) { fclose(fp); return 0; }
    if (fread(idx_json, 1, (size_t)sz, fp) != (size_t)sz) { free(idx_json); fclose(fp); return 0; }
    fclose(fp);
    idx_json[sz] = '\0';

    char seen[KONT_MAX_SHARDS][256];
    uint32_t n_seen = 0;
    const char *p = idx_json;
    while ((p = strstr(p, ".safetensors\"")) != NULL) {
        const char *q = p;
        while (q > idx_json && *q != '"') --q;
        if (*q == '"') {
            size_t len = (size_t)((p + 12) - (q + 1));
            if (len > 0 && len < 250) {
                char fname[256];
                memcpy(fname, q + 1, len);
                fname[len] = '\0';
                if (!kont_st_is_safe_shard_filename(fname)) {
                    free(idx_json);
                    kont_hf_shards_close(hs);
                    return 0;
                }
                int dup = 0;
                for (uint32_t i = 0; i < n_seen; ++i) {
                    if (strcmp(seen[i], fname) == 0) { dup = 1; break; }
                }
                if (!dup && n_seen < KONT_MAX_SHARDS) {
                    snprintf(seen[n_seen++], sizeof(seen[0]), "%s", fname);
                    snprintf(path, sizeof(path), "%s/%s", model_dir, fname);
                    if (!hf_shards_add_file(hs, path)) {
                        free(idx_json);
                        kont_hf_shards_close(hs);
                        return 0;
                    }
                }
            }
        }
        p += 13;
    }
    free(idx_json);
    return hs->n_shards > 0 ? 1 : 0;
}

int kont_hf_shards_find(const kont_hf_shards_t *hs, const char *tname,
                        uint32_t *shard_idx, char *dtype_out, size_t *s0, size_t *s1) {
    for (uint32_t i = 0; i < hs->n_shards; ++i) {
        if (parse_safetensors_tensor_meta(hs->shards[i].json, hs->shards[i].hdr_len,
                                          tname, dtype_out, s0, s1)) {
            *shard_idx = i;
            return 1;
        }
    }
    return 0;
}

/* =========================================================================
 * 4. Safetensors v1 Writer, Single-File Loader, HF FP16 Loader & Verifier
 * ========================================================================= */

typedef struct {
    char   name[128];
    float *ptr;
    size_t count;
    size_t d0;
    size_t d1;
} kont_tensor_entry_t;

static size_t collect_model_tensors(const kont_model_t *m, kont_tensor_entry_t *entries) {
    size_t k = 0;
    snprintf(entries[k].name, 128, "model.embed_tokens.weight");
    entries[k].ptr = m->tok_embed; entries[k].count = (size_t)m->vocab_size * m->hidden_dim;
    entries[k].d0 = m->vocab_size; entries[k].d1 = m->hidden_dim; k++;

    snprintf(entries[k].name, 128, "model.norm.weight");
    entries[k].ptr = m->rms_final; entries[k].count = m->hidden_dim;
    entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;

    snprintf(entries[k].name, 128, "lm_head.weight");
    entries[k].ptr = m->lm_head; entries[k].count = (size_t)m->vocab_size * m->hidden_dim;
    entries[k].d0 = m->vocab_size; entries[k].d1 = m->hidden_dim; k++;

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        snprintf(entries[k].name, 128, "model.layers.%u.input_layernorm.weight", l);
        entries[k].ptr = lw->rms_att; entries[k].count = m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.q_proj.weight", l);
        entries[k].ptr = lw->wq; entries[k].count = (size_t)m->hidden_dim * m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = m->hidden_dim; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.k_proj.weight", l);
        entries[k].ptr = lw->wk; entries[k].count = (size_t)m->kv_dim * m->hidden_dim; entries[k].d0 = m->kv_dim; entries[k].d1 = m->hidden_dim; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.v_proj.weight", l);
        entries[k].ptr = lw->wv; entries[k].count = (size_t)m->kv_dim * m->hidden_dim; entries[k].d0 = m->kv_dim; entries[k].d1 = m->hidden_dim; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.o_proj.weight", l);
        entries[k].ptr = lw->wo; entries[k].count = (size_t)m->hidden_dim * m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = m->hidden_dim; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.post_attention_layernorm.weight", l);
        entries[k].ptr = lw->rms_ffn; entries[k].count = m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.mlp.gate_proj.weight", l);
        entries[k].ptr = lw->w_gate; entries[k].count = (size_t)m->ffn_dim * m->hidden_dim; entries[k].d0 = m->ffn_dim; entries[k].d1 = m->hidden_dim; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.mlp.up_proj.weight", l);
        entries[k].ptr = lw->w_up; entries[k].count = (size_t)m->ffn_dim * m->hidden_dim; entries[k].d0 = m->ffn_dim; entries[k].d1 = m->hidden_dim; k++;
        snprintf(entries[k].name, 128, "model.layers.%u.mlp.down_proj.weight", l);
        entries[k].ptr = lw->w_down; entries[k].count = (size_t)m->hidden_dim * m->ffn_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = m->ffn_dim; k++;
        if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
            snprintf(entries[k].name, 128, "model.layers.%u.self_attn.q_proj.bias", l);
            entries[k].ptr = lw->bq; entries[k].count = m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;
            snprintf(entries[k].name, 128, "model.layers.%u.self_attn.k_proj.bias", l);
            entries[k].ptr = lw->bk; entries[k].count = m->kv_dim; entries[k].d0 = m->kv_dim; entries[k].d1 = 0; k++;
            snprintf(entries[k].name, 128, "model.layers.%u.self_attn.v_proj.bias", l);
            entries[k].ptr = lw->bv; entries[k].count = m->kv_dim; entries[k].d0 = m->kv_dim; entries[k].d1 = 0; k++;
        }
        if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
            snprintf(entries[k].name, 128, "model.layers.%u.self_attn.q_norm.weight", l);
            entries[k].ptr = lw->q_norm; entries[k].count = m->head_dim; entries[k].d0 = m->head_dim; entries[k].d1 = 0; k++;
            snprintf(entries[k].name, 128, "model.layers.%u.self_attn.k_norm.weight", l);
            entries[k].ptr = lw->k_norm; entries[k].count = m->head_dim; entries[k].d0 = m->head_dim; entries[k].d1 = 0; k++;
        }
    }
    return k;
}

int32_t kont_model_save_safetensors(const kont_model_t *m, const char *path) {
    if (!m || !path) return 0;
    size_t max_entries = 3u + (size_t)m->n_layers * 14u;
    kont_tensor_entry_t *entries = (kont_tensor_entry_t *)calloc(max_entries, sizeof(kont_tensor_entry_t));
    if (!entries) return 0;
    size_t n_entries = collect_model_tensors(m, entries);

    size_t hdr_cap = n_entries * 256u + 256u;
    char *hdr = (char *)malloc(hdr_cap);
    if (!hdr) { free(entries); return 0; }
    size_t pos = (size_t)snprintf(hdr, hdr_cap, "{");
    size_t data_off = 0;
    for (size_t i = 0; i < n_entries; ++i) {
        size_t nbytes = entries[i].count * sizeof(float);
        if (i > 0) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
        if (entries[i].d1 > 0) {
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                "\"%s\":{\"dtype\":\"F32\",\"shape\":[%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                entries[i].name, entries[i].d0, entries[i].d1, data_off, data_off + nbytes);
        } else {
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                "\"%s\":{\"dtype\":\"F32\",\"shape\":[%zu],\"data_offsets\":[%zu,%zu]}",
                entries[i].name, entries[i].d0, data_off, data_off + nbytes);
        }
        data_off += nbytes;
    }
    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "}");
    uint64_t hdr_len = (uint64_t)pos;

    FILE *fp = fopen(path, "wb");
    if (!fp) { free(hdr); free(entries); return 0; }
    int ok = (fwrite(&hdr_len, sizeof(uint64_t), 1, fp) == 1) &&
             (fwrite(hdr, 1, pos, fp) == pos);
    for (size_t i = 0; ok && i < n_entries; ++i) {
        if (fwrite(entries[i].ptr, sizeof(float), entries[i].count, fp) != entries[i].count) ok = 0;
    }
    fclose(fp);
    free(hdr);
    free(entries);
    return ok ? 1 : 0;
}

kont_model_t *kont_model_load_safetensors(const char *path,
                                          uint32_t n_layers, uint32_t hidden_dim,
                                          uint32_t n_heads, uint32_t n_kv_heads,
                                          uint32_t ffn_dim, uint32_t vocab_size,
                                          uint32_t tokens_per_block) {
    if (!path) return NULL;
    kont_hf_shards_t hs;
    memset(&hs, 0, sizeof(hs));
    if (!hf_shards_add_file(&hs, path)) return NULL;

    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                             ffn_dim, vocab_size, tokens_per_block);
    if (!m) { kont_hf_shards_close(&hs); return NULL; }
    m->tok_embed = kont_alloc_aligned_f32((size_t)vocab_size * hidden_dim);
    m->rms_final = kont_alloc_aligned_f32(hidden_dim);
    m->lm_head   = kont_alloc_aligned_f32((size_t)vocab_size * hidden_dim);
    for (uint32_t l = 0; l < n_layers; ++l) {
        m->layers[l].rms_att = kont_alloc_aligned_f32(hidden_dim);
        m->layers[l].wq      = kont_alloc_aligned_f32((size_t)hidden_dim * hidden_dim);
        m->layers[l].wk      = kont_alloc_aligned_f32((size_t)m->kv_dim * hidden_dim);
        m->layers[l].wv      = kont_alloc_aligned_f32((size_t)m->kv_dim * hidden_dim);
        m->layers[l].wo      = kont_alloc_aligned_f32((size_t)hidden_dim * hidden_dim);
        m->layers[l].rms_ffn = kont_alloc_aligned_f32(hidden_dim);
        m->layers[l].w_gate  = kont_alloc_aligned_f32((size_t)ffn_dim * hidden_dim);
        m->layers[l].w_up    = kont_alloc_aligned_f32((size_t)ffn_dim * hidden_dim);
        m->layers[l].w_down  = kont_alloc_aligned_f32((size_t)hidden_dim * ffn_dim);
    }

    size_t max_entries = 3u + (size_t)n_layers * 9u;
    kont_tensor_entry_t *entries = (kont_tensor_entry_t *)calloc(max_entries, sizeof(kont_tensor_entry_t));
    int ok = (entries != NULL);
    if (ok) {
        size_t n_entries = collect_model_tensors(m, entries);
        for (size_t i = 0; ok && i < n_entries; ++i) {
            uint32_t sh = 0;
            char dtype[16];
            size_t s0 = 0, s1 = 0;
            if (!kont_hf_shards_find(&hs, entries[i].name, &sh, dtype, &s0, &s1)) {
                if (strcmp(entries[i].name, "lm_head.weight") == 0) {
                    memcpy(m->lm_head, m->tok_embed, entries[i].count * sizeof(float));
                    continue;
                }
                ok = 0;
                break;
            }
            if (!kont_load_tensor_f32_from_mmap(entries[i].ptr, entries[i].count,
                                                hs.shards[sh].data_base, hs.shards[sh].data_size,
                                                dtype, s0, s1)) {
                ok = 0;
                break;
            }
        }
    }
    free(entries);
    kont_hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

kont_model_t *kont_load_hf_dir_f16(const char *model_dir, uint32_t tokens_per_block) {
    return kont_load_hf_dir_profile(model_dir, KONT_DTYPE_F16, tokens_per_block, 0u);
}

int32_t kont_verify_safetensors_roundtrip(const char *path) {
    if (!path) return 0;
    kont_model_t *m1 = kont_model_create(2, 64, 4, 2, 128, 64, 4, 9001ULL);
    if (!m1) return 0;
    if (!kont_model_save_safetensors(m1, path)) {
        kont_model_destroy(m1);
        return 0;
    }
    kont_model_t *m2 = kont_model_load_safetensors(path, 2, 64, 4, 2, 128, 64, 4);
    unlink(path);
    if (!m2) {
        kont_model_destroy(m1);
        return 0;
    }
    kont_arena_t *a1 = kont_arena_create(16, kont_model_kv_block_bytes(m1));
    kont_arena_t *a2 = kont_arena_create(16, kont_model_kv_block_bytes(m2));
    kont_decode_ctx_t *c1 = kont_decode_ctx_create(m1, 32);
    kont_decode_ctx_t *c2 = kont_decode_ctx_create(m2, 32);
    kont_seq_t *s1 = kont_seq_create(a1, 8);
    kont_seq_t *s2 = kont_seq_create(a2, 8);

    int ok = 1;
    int32_t t1 = 1, t2 = 1;
    for (uint32_t p = 0; p < 6; ++p) {
        t1 = kont_model_decode_step(m1, c1, s1, p, t1, 0ULL);
        t2 = kont_model_decode_step(m2, c2, s2, p, t2, 0ULL);
        if (t1 < 0 || t1 != t2) { ok = 0; break; }
    }
    if (ok && memcmp(c1->logits, c2->logits, 64u * sizeof(float)) != 0) ok = 0;

    kont_seq_release_all(s1);
    kont_seq_release_all(s2);
    kont_decode_ctx_destroy(c1);
    kont_decode_ctx_destroy(c2);
    kont_arena_destroy(a1);
    kont_arena_destroy(a2);
    kont_model_destroy(m1);
    kont_model_destroy(m2);
    return ok;
}

static int32_t safetensors_probe(const char *path) {
    if (!path || path[0] == '\0') return 0;
    size_t len = strlen(path);
    if (len >= 12u && strcmp(path + len - 12u, ".safetensors") == 0) {
        return access(path, R_OK) == 0 ? 100 : 0;
    }
    char probe_path[1024];
    snprintf(probe_path, sizeof(probe_path), "%s/model.safetensors", path);
    if (access(probe_path, R_OK) == 0) return 100;
    snprintf(probe_path, sizeof(probe_path), "%s/model.safetensors.index.json", path);
    if (access(probe_path, R_OK) == 0) return 100;
    snprintf(probe_path, sizeof(probe_path), "%s/config.json", path);
    if (access(probe_path, R_OK) == 0) return 50;
    return 0;
}

static kont_model_t *safetensors_load_model(const char *path, const kont_model_load_opts_t *opts) {
    if (!path || !opts) return NULL;
    if (kont_hf_dir_is_qwen4_moe(path)) {
        return kont_load_hf_dir_qwen4_moe(path, opts->target_dtype, opts->tokens_per_block);
    }
    if (kont_hf_dir_is_mxfp4(path)) {
        return kont_load_hf_dir_mxfp4(path, opts->tokens_per_block);
    }
    /* Preserve fast warm binary `kontinuum_q4_0.bin` cache on dense Q4_0 directories
     * when no custom Scheme weight-binding table is installed; cache misses delegate
     * straight into unified table-driven `kont_load_hf_dir_profile`. */
    if (opts->target_dtype == KONT_DTYPE_Q4_0 &&
        kont_weight_binding_active_generation() == 0u &&
        !kont_hf_dir_is_hybrid_ssm(path) &&
        !kont_hf_dir_is_mla_or_moe(path)) {
        return kont_load_hf_dir_q4(path, opts->tokens_per_block);
    }
    /* Unified model-blind table-driven loader backed by active or built-in default
     * `kont_weight_binding_table_t` across all standard dtypes & model families. */
    return kont_load_hf_dir_profile(path, opts->target_dtype, opts->tokens_per_block, 0u);
}

static const kont_format_ops_t g_safetensors_format_ops = {
    .kind       = KONT_FORMAT_SAFETENSORS,
    .name       = "safetensors",
    .probe      = safetensors_probe,
    .load_model = safetensors_load_model
};

void kont_safetensors_format_register(void) {
    kont_format_register(&g_safetensors_format_ops);
}

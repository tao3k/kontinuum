/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Zero-Copy POSIX `mmap` GGUF v2/v3 Reader, GGUF v3 Multi-Quant Writer,
 * Model-Family Metadata Decoder (`qwen2`, `qwen3`, `llama`, `deepseek2`),
 * Roundtrip Verifier, and Qwen3 QK-Norm Parity Verifier (ADR-0006 Step B).
 */

#include "kont_internal.h"

#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_GGUF_MAGIC 0x46554747u /* "GGUF" LE */

enum {
    GGUF_TYPE_UINT8   = 0,
    GGUF_TYPE_INT8    = 1,
    GGUF_TYPE_UINT16  = 2,
    GGUF_TYPE_INT16   = 3,
    GGUF_TYPE_UINT32  = 4,
    GGUF_TYPE_INT32   = 5,
    GGUF_TYPE_FLOAT32 = 6,
    GGUF_TYPE_BOOL    = 7,
    GGUF_TYPE_STRING  = 8,
    GGUF_TYPE_ARRAY   = 9,
    GGUF_TYPE_UINT64  = 10,
    GGUF_TYPE_INT64   = 11,
    GGUF_TYPE_FLOAT64 = 12
};

enum {
    GGML_TYPE_F32      = 0,
    GGML_TYPE_F16      = 1,
    GGML_TYPE_Q4_0     = 2,
    GGML_TYPE_Q8_0     = 8,
    GGML_TYPE_Q4_K     = 12,
    GGML_TYPE_Q6_K     = 14,
    GGML_TYPE_BF16     = 30,
    GGML_TYPE_FP8_E4M3 = 35 /* Kontinuum OCP FP8 E4M3 extension */
};

typedef struct {
    const uint8_t *base;
    size_t         size;
    size_t         pos;
} gguf_cursor_t;

static int rd_bytes(gguf_cursor_t *c, void *dst, size_t n) {
    if (c->pos + n > c->size) return 0;
    memcpy(dst, c->base + c->pos, n);
    c->pos += n;
    return 1;
}

static int rd_u32(gguf_cursor_t *c, uint32_t *out) { return rd_bytes(c, out, 4u); }
static int rd_u64(gguf_cursor_t *c, uint64_t *out) { return rd_bytes(c, out, 8u); }
static int rd_f32(gguf_cursor_t *c, float *out)    { return rd_bytes(c, out, 4u); }

static int rd_str(gguf_cursor_t *c, char *out, size_t cap) {
    uint64_t len = 0;
    if (!rd_u64(c, &len) || c->pos + (size_t)len > c->size) return 0;
    size_t copy = ((size_t)len < cap - 1u) ? (size_t)len : (cap - 1u);
    if (out && cap > 0u) {
        memcpy(out, c->base + c->pos, copy);
        out[copy] = '\0';
    }
    c->pos += (size_t)len;
    return 1;
}

static size_t gguf_scalar_size(uint32_t vtype) {
    switch (vtype) {
        case GGUF_TYPE_UINT8:
        case GGUF_TYPE_INT8:
        case GGUF_TYPE_BOOL:    return 1u;
        case GGUF_TYPE_UINT16:
        case GGUF_TYPE_INT16:   return 2u;
        case GGUF_TYPE_UINT32:
        case GGUF_TYPE_INT32:
        case GGUF_TYPE_FLOAT32: return 4u;
        case GGUF_TYPE_UINT64:
        case GGUF_TYPE_INT64:
        case GGUF_TYPE_FLOAT64: return 8u;
        default:                return 0u;
    }
}

static int skip_gguf_value(gguf_cursor_t *c, uint32_t vtype) {
    if (vtype == GGUF_TYPE_STRING) {
        uint64_t len = 0;
        if (!rd_u64(c, &len) || c->pos + (size_t)len > c->size) return 0;
        c->pos += (size_t)len;
        return 1;
    }
    if (vtype == GGUF_TYPE_ARRAY) {
        uint32_t elem_type = 0;
        uint64_t count = 0;
        if (!rd_u32(c, &elem_type) || !rd_u64(c, &count)) return 0;
        size_t ssz = gguf_scalar_size(elem_type);
        if (ssz > 0u) {
            if (count > (c->size - c->pos) / ssz) return 0;
            c->pos += (size_t)count * ssz;
            return 1;
        }
        for (uint64_t i = 0; i < count; ++i) {
            if (!skip_gguf_value(c, elem_type)) return 0;
        }
        return 1;
    }
    size_t sz = gguf_scalar_size(vtype);
    if (sz == 0u || c->pos + sz > c->size) return 0;
    c->pos += sz;
    return 1;
}

static int rd_gguf_uint_scalar(gguf_cursor_t *c, uint32_t vtype, uint64_t *out) {
    if (vtype == GGUF_TYPE_UINT32 || vtype == GGUF_TYPE_INT32) {
        uint32_t v = 0;
        if (!rd_u32(c, &v)) return 0;
        *out = (uint64_t)v;
        return 1;
    }
    if (vtype == GGUF_TYPE_UINT64 || vtype == GGUF_TYPE_INT64) return rd_u64(c, out);
    if (vtype == GGUF_TYPE_UINT16 || vtype == GGUF_TYPE_INT16) {
        uint16_t v = 0;
        if (!rd_bytes(c, &v, 2u)) return 0;
        *out = (uint64_t)v;
        return 1;
    }
    if (vtype == GGUF_TYPE_UINT8 || vtype == GGUF_TYPE_INT8 || vtype == GGUF_TYPE_BOOL) {
        uint8_t v = 0;
        if (!rd_bytes(c, &v, 1u)) return 0;
        *out = (uint64_t)v;
        return 1;
    }
    return 0;
}

static int ggml_type_to_kont_dtype(uint32_t ggml_t, kont_dtype_t *out) {
    switch (ggml_t) {
        case GGML_TYPE_F32:      *out = KONT_DTYPE_F32;      return 1;
        case GGML_TYPE_F16:      *out = KONT_DTYPE_F16;      return 1;
        case GGML_TYPE_Q4_0:     *out = KONT_DTYPE_Q4_0;     return 1;
        case GGML_TYPE_Q8_0:     *out = KONT_DTYPE_Q8_0;     return 1;
        case GGML_TYPE_Q4_K:     *out = KONT_DTYPE_Q4_K_M;   return 1;
        case GGML_TYPE_Q6_K:     *out = KONT_DTYPE_Q6_K;     return 1;
        case GGML_TYPE_BF16:     *out = KONT_DTYPE_BF16;     return 1;
        case GGML_TYPE_FP8_E4M3: *out = KONT_DTYPE_FP8_E4M3; return 1;
        default:                 return 0;
    }
}

static int kont_dtype_to_ggml_type(kont_dtype_t dt, uint32_t *out) {
    switch (dt) {
        case KONT_DTYPE_F32:      *out = GGML_TYPE_F32;      return 1;
        case KONT_DTYPE_F16:      *out = GGML_TYPE_F16;      return 1;
        case KONT_DTYPE_Q4_0:     *out = GGML_TYPE_Q4_0;     return 1;
        case KONT_DTYPE_Q8_0:     *out = GGML_TYPE_Q8_0;     return 1;
        case KONT_DTYPE_Q4_K_M:   *out = GGML_TYPE_Q4_K;     return 1;
        case KONT_DTYPE_Q6_K:     *out = GGML_TYPE_Q6_K;     return 1;
        case KONT_DTYPE_BF16:     *out = GGML_TYPE_BF16;     return 1;
        case KONT_DTYPE_FP8_E4M3: *out = GGML_TYPE_FP8_E4M3; return 1;
        default:                  return 0;
    }
}

typedef struct {
    char         name[128];
    uint32_t     n_dims;
    uint64_t     dims[4];
    uint32_t     ggml_type;
    kont_dtype_t kont_dtype;
    uint64_t     offset;
} gguf_tensor_desc_t;

static const gguf_tensor_desc_t *find_gguf_tensor(const gguf_tensor_desc_t *ts, uint64_t n, const char *name) {
    for (uint64_t i = 0; i < n; ++i) {
        if (strcmp(ts[i].name, name) == 0) return &ts[i];
    }
    return NULL;
}

static int load_gguf_vec_f32(float *dst, uint32_t count, const gguf_tensor_desc_t *td,
                             const uint8_t *data_base, size_t data_size) {
    if (!dst || !td) return 0;
    if (td->offset >= data_size) return 0;
    const uint8_t *src = data_base + td->offset;
    size_t rem = data_size - (size_t)td->offset;
    if (td->kont_dtype == KONT_DTYPE_F32) {
        if (rem < (size_t)count * 4u) return 0;
        memcpy(dst, src, (size_t)count * 4u);
        return 1;
    }
    if (td->kont_dtype == KONT_DTYPE_F16) {
        if (rem < (size_t)count * 2u) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (uint32_t i = 0; i < count; ++i) dst[i] = kont_f16_to_f32(h[i]);
        return 1;
    }
    if (td->kont_dtype == KONT_DTYPE_BF16) {
        if (rem < (size_t)count * 2u) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (uint32_t i = 0; i < count; ++i) dst[i] = kont_bf16_to_f32(b[i]);
        return 1;
    }
    return 0;
}

/* Convert standard GGML interleaved Q4_0 (18B/32: f16 d + 16B lo/hi nibbles) into
 * Kontinuum's 16B-aligned split-SoA Q4_0 layout for Metal 5-tile 0-ULP GEMM. */
static uint8_t *unpack_ggml_q4_0_to_soa(const uint8_t *src, size_t avail, uint32_t rows, uint32_t cols) {
    if ((cols & 31u) != 0u) return NULL;
    uint32_t nb = cols / 32u;
    size_t need = (size_t)rows * nb * 18u;
    if (avail < need) return NULL;
    size_t out_bytes = kont_q4_matrix_bytes(rows, cols);
    uint8_t *dst = kont_alloc_aligned_u8(out_bytes);
    if (!dst) return NULL;
    size_t qs_off = kont_q4_qs_bytes(rows, cols);
    uint32_t *qs_u32 = (uint32_t *)dst;
    uint16_t *scales = (uint16_t *)(dst + qs_off);

    for (uint32_t r = 0; r < rows; ++r) {
        for (uint32_t b = 0; b < nb; ++b) {
            const uint8_t *blk = src + ((size_t)r * nb + b) * 18u;
            uint16_t d16 = 0;
            memcpy(&d16, blk, 2u);
            scales[(size_t)r * nb + b] = d16;
            const uint8_t *q = blk + 2u;
            uint8_t nibs[32];
            for (uint32_t i = 0; i < 16u; ++i) {
                nibs[i]       = q[i] & 0xFu;
                nibs[i + 16u] = q[i] >> 4u;
            }
            uint32_t *out4 = qs_u32 + ((size_t)r * nb + b) * 4u;
            for (uint32_t w = 0; w < 4u; ++w) {
                uint32_t packed = 0u;
                for (uint32_t j = 0; j < 8u; ++j) {
                    packed |= ((uint32_t)(nibs[w * 8u + j] & 0xFu)) << (j * 4u);
                }
                out4[w] = packed;
            }
        }
    }
    return dst;
}

/* Bind one 2D matrix from zero-copy GGUF mmap into `kont_weight_tensor_t` (and
 * optionally populate legacy typed pointers if uniformly F32/F16/Q4_0). */
static int bind_gguf_matrix(kont_weight_tensor_t *wt, const gguf_tensor_desc_t *td,
                            uint32_t rows, uint32_t cols,
                            const uint8_t *data_base, size_t data_size) {
    if (!wt || !td || td->offset >= data_size) return 0;
    const uint8_t *src = data_base + td->offset;
    size_t rem = data_size - (size_t)td->offset;
    if (td->kont_dtype == KONT_DTYPE_Q4_0) {
        uint8_t *soa = unpack_ggml_q4_0_to_soa(src, rem, rows, cols);
        if (!soa) return 0;
        wt->data     = soa;
        wt->byte_len = kont_q4_matrix_bytes(rows, cols);
        wt->rows     = rows;
        wt->cols     = cols;
        wt->dtype    = KONT_DTYPE_Q4_0;
        wt->owned    = 1u;
        return 1;
    }
    size_t need = kont_dtype_matrix_bytes(td->kont_dtype, rows, cols);
    if (need == 0u || rem < need) return 0;
    /* True zero-copy view directly into POSIX mmap! */
    wt->data     = src;
    wt->byte_len = need;
    wt->rows     = rows;
    wt->cols     = cols;
    wt->dtype    = td->kont_dtype;
    wt->owned    = 0u;
    return 1;
}

static kont_model_t *gguf_load_model(const char *path, const kont_model_load_opts_t *opts) {
    if (!path || !opts || opts->tokens_per_block == 0u) return NULL;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 32) { close(fd); return NULL; }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return NULL;

    gguf_cursor_t cur = { (const uint8_t *)mapped, file_size, 0u };
    uint32_t magic = 0, version = 0;
    uint64_t tensor_count = 0, kv_count = 0;
    if (!rd_u32(&cur, &magic) || magic != KONT_GGUF_MAGIC ||
        !rd_u32(&cur, &version) || (version != 2u && version != 3u) ||
        !rd_u64(&cur, &tensor_count) || !rd_u64(&cur, &kv_count) ||
        tensor_count == 0u || tensor_count > 65536u) {
        munmap(mapped, file_size);
        return NULL;
    }

    char arch[32] = "llama";
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0;
    uint32_t alignment = 32u;
    float rms_eps = 1e-6f, rope_theta = 10000.0f;

    char key[160];
    for (uint64_t i = 0; i < kv_count; ++i) {
        uint32_t vtype = 0;
        if (!rd_str(&cur, key, sizeof(key)) || !rd_u32(&cur, &vtype)) {
            munmap(mapped, file_size);
            return NULL;
        }
        if (strcmp(key, "general.architecture") == 0 && vtype == GGUF_TYPE_STRING) {
            if (!rd_str(&cur, arch, sizeof(arch))) { munmap(mapped, file_size); return NULL; }
            continue;
        }
        if (strcmp(key, "general.alignment") == 0) {
            uint64_t v = 32u;
            if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
            if (v >= 1u && v <= 4096u) alignment = (uint32_t)v;
            continue;
        }
        if (strcmp(key, "tokenizer.ggml.tokens") == 0 && vtype == GGUF_TYPE_ARRAY) {
            uint32_t et = 0; uint64_t cnt = 0;
            if (!rd_u32(&cur, &et) || !rd_u64(&cur, &cnt)) { munmap(mapped, file_size); return NULL; }
            if (cnt > 0u) vocab_size = (uint32_t)cnt;
            for (uint64_t j = 0; j < cnt; ++j) {
                if (!skip_gguf_value(&cur, et)) { munmap(mapped, file_size); return NULL; }
            }
            continue;
        }
        const char *dot = strchr(key, '.');
        if (dot) {
            const char *suf = dot + 1;
            if (strcmp(suf, "block_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_layers = (uint32_t)v; continue;
            }
            if (strcmp(suf, "embedding_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                hidden_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.head_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.head_count_kv") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_kv_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "feed_forward_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                ffn_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "vocab_size") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                vocab_size = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.layer_norm_rms_epsilon") == 0 && vtype == GGUF_TYPE_FLOAT32) {
                if (!rd_f32(&cur, &rms_eps)) { munmap(mapped, file_size); return NULL; }
                continue;
            }
            if (strcmp(suf, "rope.freq_base") == 0 && vtype == GGUF_TYPE_FLOAT32) {
                if (!rd_f32(&cur, &rope_theta)) { munmap(mapped, file_size); return NULL; }
                continue;
            }
        }
        if (!skip_gguf_value(&cur, vtype)) { munmap(mapped, file_size); return NULL; }
    }

    gguf_tensor_desc_t *ts = (gguf_tensor_desc_t *)calloc((size_t)tensor_count, sizeof(gguf_tensor_desc_t));
    if (!ts) { munmap(mapped, file_size); return NULL; }
    for (uint64_t i = 0; i < tensor_count; ++i) {
        if (!rd_str(&cur, ts[i].name, sizeof(ts[i].name)) ||
            !rd_u32(&cur, &ts[i].n_dims) || ts[i].n_dims == 0u || ts[i].n_dims > 4u) {
            free(ts); munmap(mapped, file_size); return NULL;
        }
        for (uint32_t d = 0; d < ts[i].n_dims; ++d) {
            if (!rd_u64(&cur, &ts[i].dims[d])) { free(ts); munmap(mapped, file_size); return NULL; }
        }
        if (!rd_u32(&cur, &ts[i].ggml_type) || !rd_u64(&cur, &ts[i].offset) ||
            !ggml_type_to_kont_dtype(ts[i].ggml_type, &ts[i].kont_dtype)) {
            free(ts); munmap(mapped, file_size); return NULL;
        }
    }

    size_t data_off = (cur.pos + (size_t)alignment - 1u) & ~((size_t)alignment - 1u);
    if (data_off > file_size) { free(ts); munmap(mapped, file_size); return NULL; }
    const uint8_t *data_base = (const uint8_t *)mapped + data_off;
    size_t data_size = file_size - data_off;

    const gguf_tensor_desc_t *td_emb = find_gguf_tensor(ts, tensor_count, "token_embd.weight");
    if (vocab_size == 0u && td_emb && td_emb->n_dims >= 2u) vocab_size = (uint32_t)td_emb->dims[1];
    if (n_kv_heads == 0u) n_kv_heads = n_heads;

    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                             ffn_dim, vocab_size, opts->tokens_per_block);
    if (!m) { free(ts); munmap(mapped, file_size); return NULL; }
    m->mmap_base  = mapped;
    m->mmap_size  = file_size;
    m->rms_eps    = rms_eps;
    m->rope_theta = rope_theta;
    m->rope_neox  = (strcmp(arch, "qwen2") == 0 || strcmp(arch, "qwen3") == 0) ? 1u : 0u;
    snprintf(m->arch_name, sizeof(m->arch_name), "%s", arch);

    const gguf_tensor_desc_t *td_norm = find_gguf_tensor(ts, tensor_count, "output_norm.weight");
    const gguf_tensor_desc_t *td_out  = find_gguf_tensor(ts, tensor_count, "output.weight");
    m->rms_final = kont_alloc_aligned_f32(hidden_dim);

    int ok = (td_emb && td_norm && m->rms_final &&
              bind_gguf_matrix(&m->wt_tok_embed, td_emb, vocab_size, hidden_dim, data_base, data_size) &&
              load_gguf_vec_f32(m->rms_final, hidden_dim, td_norm, data_base, data_size));
    if (ok) {
        if (td_out) {
            ok = bind_gguf_matrix(&m->wt_lm_head, td_out, vocab_size, hidden_dim, data_base, data_size);
            m->tie_word_embeddings = 0u;
        } else {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
            m->tie_word_embeddings = 1u;
        }
    }

    kont_dtype_t primary_dtype = KONT_DTYPE_F16;
    char tname[128];
    for (uint32_t l = 0; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att = kont_alloc_aligned_f32(hidden_dim);
        lw->rms_ffn = kont_alloc_aligned_f32(hidden_dim);
        if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "blk.%u.attn_norm.weight", l);
        if (!load_gguf_vec_f32(lw->rms_att, hidden_dim, find_gguf_tensor(ts, tensor_count, tname), data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.ffn_norm.weight", l);
        if (!load_gguf_vec_f32(lw->rms_ffn, hidden_dim, find_gguf_tensor(ts, tensor_count, tname), data_base, data_size)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "blk.%u.attn_q.weight", l);
        const gguf_tensor_desc_t *tq = find_gguf_tensor(ts, tensor_count, tname);
        if (!bind_gguf_matrix(&lw->wt_q, tq, hidden_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
        if (l == 0u) primary_dtype = lw->wt_q.dtype;

        snprintf(tname, sizeof(tname), "blk.%u.attn_k.weight", l);
        if (!bind_gguf_matrix(&lw->wt_k, find_gguf_tensor(ts, tensor_count, tname), m->kv_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.attn_v.weight", l);
        if (!bind_gguf_matrix(&lw->wt_v, find_gguf_tensor(ts, tensor_count, tname), m->kv_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.attn_output.weight", l);
        if (!bind_gguf_matrix(&lw->wt_o, find_gguf_tensor(ts, tensor_count, tname), hidden_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.ffn_gate.weight", l);
        if (!bind_gguf_matrix(&lw->wt_gate, find_gguf_tensor(ts, tensor_count, tname), ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.ffn_up.weight", l);
        if (!bind_gguf_matrix(&lw->wt_up, find_gguf_tensor(ts, tensor_count, tname), ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.ffn_down.weight", l);
        if (!bind_gguf_matrix(&lw->wt_down, find_gguf_tensor(ts, tensor_count, tname), hidden_dim, ffn_dim, data_base, data_size)) { ok = 0; break; }

        /* Optional Qwen2 QKV bias */
        snprintf(tname, sizeof(tname), "blk.%u.attn_q.bias", l);
        const gguf_tensor_desc_t *tbq = find_gguf_tensor(ts, tensor_count, tname);
        if (tbq) {
            m->has_qkv_bias = 1u;
            lw->bq = kont_alloc_aligned_f32(hidden_dim);
            lw->bk = kont_alloc_aligned_f32(m->kv_dim);
            lw->bv = kont_alloc_aligned_f32(m->kv_dim);
            snprintf(tname, sizeof(tname), "blk.%u.attn_k.bias", l);
            const gguf_tensor_desc_t *tbk = find_gguf_tensor(ts, tensor_count, tname);
            snprintf(tname, sizeof(tname), "blk.%u.attn_v.bias", l);
            const gguf_tensor_desc_t *tbv = find_gguf_tensor(ts, tensor_count, tname);
            if (!lw->bq || !lw->bk || !lw->bv ||
                !load_gguf_vec_f32(lw->bq, hidden_dim, tbq, data_base, data_size) ||
                !load_gguf_vec_f32(lw->bk, m->kv_dim, tbk, data_base, data_size) ||
                !load_gguf_vec_f32(lw->bv, m->kv_dim, tbv, data_base, data_size)) { ok = 0; break; }
        }
        /* Optional Qwen3 QK-RMSNorm */
        snprintf(tname, sizeof(tname), "blk.%u.attn_q_norm.weight", l);
        const gguf_tensor_desc_t *tqn = find_gguf_tensor(ts, tensor_count, tname);
        if (tqn) {
            m->has_qk_norm = 1u;
            lw->q_norm = kont_alloc_aligned_f32(m->head_dim);
            lw->k_norm = kont_alloc_aligned_f32(m->head_dim);
            snprintf(tname, sizeof(tname), "blk.%u.attn_k_norm.weight", l);
            const gguf_tensor_desc_t *tkn = find_gguf_tensor(ts, tensor_count, tname);
            if (!lw->q_norm || !lw->k_norm ||
                !load_gguf_vec_f32(lw->q_norm, m->head_dim, tqn, data_base, data_size) ||
                !load_gguf_vec_f32(lw->k_norm, m->head_dim, tkn, data_base, data_size)) { ok = 0; break; }
        }
    }

    m->weight_dtype = (uint32_t)primary_dtype;
    free(ts);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

/* =========================================================================
 * GGUF v3 Multi-Quant Writer & Bit-Exact / Multi-Dtype Roundtrip Verifier
 * ========================================================================= */

static int wr_u32(FILE *fp, uint32_t v) { return fwrite(&v, 4u, 1u, fp) == 1u; }
static int wr_u64(FILE *fp, uint64_t v) { return fwrite(&v, 8u, 1u, fp) == 1u; }
static int wr_f32(FILE *fp, float v)    { return fwrite(&v, 4u, 1u, fp) == 1u; }
static int wr_str(FILE *fp, const char *s) {
    uint64_t len = (uint64_t)strlen(s);
    return wr_u64(fp, len) && (len == 0u || fwrite(s, 1u, (size_t)len, fp) == (size_t)len);
}
static int wr_kv_str(FILE *fp, const char *k, const char *v) {
    return wr_str(fp, k) && wr_u32(fp, GGUF_TYPE_STRING) && wr_str(fp, v);
}
static int wr_kv_u32(FILE *fp, const char *k, uint32_t v) {
    return wr_str(fp, k) && wr_u32(fp, GGUF_TYPE_UINT32) && wr_u32(fp, v);
}
static int wr_kv_f32(FILE *fp, const char *k, float v) {
    return wr_str(fp, k) && wr_u32(fp, GGUF_TYPE_FLOAT32) && wr_f32(fp, v);
}

typedef struct {
    char     name[128];
    uint32_t n_dims;
    uint64_t dims[2];
    uint32_t ggml_type;
    uint8_t *buf;
    size_t   nbytes;
    uint64_t offset;
} gguf_write_entry_t;

static int push_gguf_vec(gguf_write_entry_t *arr, size_t *idx, const char *name, const float *src, uint32_t len) {
    gguf_write_entry_t *e = &arr[*idx];
    snprintf(e->name, sizeof(e->name), "%s", name);
    e->n_dims = 1u; e->dims[0] = len; e->dims[1] = 0u;
    e->ggml_type = GGML_TYPE_F32;
    e->nbytes = (size_t)len * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*idx)++;
    return 1;
}

static int push_gguf_mat(gguf_write_entry_t *arr, size_t *idx, const char *name,
                         const float *src, uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    uint32_t gt = 0u;
    if (!kont_dtype_to_ggml_type(dt, &gt)) return 0;
    size_t nb = kont_dtype_matrix_bytes(dt, rows, cols);
    if (nb == 0u) return 0;
    gguf_write_entry_t *e = &arr[*idx];
    snprintf(e->name, sizeof(e->name), "%s", name);
    e->n_dims = 2u; e->dims[0] = cols; e->dims[1] = rows; /* GGML dims[0]=inner(K), dims[1]=outer(N) */
    e->ggml_type = gt;
    e->nbytes = nb;
    e->buf = (uint8_t *)malloc(nb);
    if (!e->buf) return 0;
    if (!kont_quantize_f32_to_dtype(src, rows, cols, dt, e->buf)) { free(e->buf); e->buf = NULL; return 0; }
    (*idx)++;
    return 1;
}

static int push_gguf_mat_or_wt(gguf_write_entry_t *arr, size_t *idx, const char *name,
                               const float *src, const kont_weight_tensor_t *wt,
                               uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    if (wt && wt->data && wt->byte_len > 0u) {
        uint32_t gt = 0u;
        if (!kont_dtype_to_ggml_type(wt->dtype, &gt)) return 0;
        gguf_write_entry_t *e = &arr[*idx];
        snprintf(e->name, sizeof(e->name), "%s", name);
        e->n_dims = 2u; e->dims[0] = cols; e->dims[1] = rows;
        e->ggml_type = gt;
        e->nbytes = wt->byte_len;
        e->buf = (uint8_t *)malloc(wt->byte_len);
        if (!e->buf) return 0;
        memcpy(e->buf, wt->data, wt->byte_len);
        (*idx)++;
        return 1;
    }
    return push_gguf_mat(arr, idx, name, src, rows, cols, dt);
}

int32_t kont_model_save_gguf_ex(const kont_model_t *m, const char *path, int32_t target_dtype,
                                const char *const *vocab_tokens, const int32_t *token_types,
                                uint32_t n_vocab, int32_t eos_id) {
    if (!m || !path || !m->rms_final) return 0;
    int has_f32 = (m->tok_embed != NULL && m->lm_head != NULL);
    int has_wt  = (m->wt_tok_embed.data != NULL);
    if (!has_f32 && !has_wt) return 0;
    kont_dtype_t dt = (kont_dtype_t)target_dtype;
    if ((uint32_t)dt >= (uint32_t)KONT_DTYPE_COUNT || dt == KONT_DTYPE_Q4_0) return 0;

    size_t max_e = 3u + (size_t)m->n_layers * 14u;
    gguf_write_entry_t *entries = (gguf_write_entry_t *)calloc(max_e, sizeof(gguf_write_entry_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;
    ok = ok && push_gguf_mat_or_wt(entries, &ne, "token_embd.weight", m->tok_embed, &m->wt_tok_embed, m->vocab_size, m->hidden_dim, dt);
    ok = ok && push_gguf_vec(entries, &ne, "output_norm.weight", m->rms_final, m->hidden_dim);
    if (!m->tie_word_embeddings || (has_f32 && m->lm_head != m->tok_embed) ||
        (has_wt && m->wt_lm_head.data && m->wt_lm_head.data != m->wt_tok_embed.data)) {
        ok = ok && push_gguf_mat_or_wt(entries, &ne, "output.weight", m->lm_head, &m->wt_lm_head, m->vocab_size, m->hidden_dim, dt);
    }

    char nm[128];
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        snprintf(nm, sizeof(nm), "blk.%u.attn_norm.weight", l);   ok = ok && push_gguf_vec(entries, &ne, nm, lw->rms_att, m->hidden_dim);
        snprintf(nm, sizeof(nm), "blk.%u.ffn_norm.weight", l);    ok = ok && push_gguf_vec(entries, &ne, nm, lw->rms_ffn, m->hidden_dim);
        snprintf(nm, sizeof(nm), "blk.%u.attn_q.weight", l);      ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wq,     &lw->wt_q,    m->hidden_dim, m->hidden_dim, dt);
        snprintf(nm, sizeof(nm), "blk.%u.attn_k.weight", l);      ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wk,     &lw->wt_k,    m->kv_dim,     m->hidden_dim, dt);
        snprintf(nm, sizeof(nm), "blk.%u.attn_v.weight", l);      ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wv,     &lw->wt_v,    m->kv_dim,     m->hidden_dim, dt);
        snprintf(nm, sizeof(nm), "blk.%u.attn_output.weight", l); ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wo,     &lw->wt_o,    m->hidden_dim, m->hidden_dim, dt);
        snprintf(nm, sizeof(nm), "blk.%u.ffn_gate.weight", l);    ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->w_gate, &lw->wt_gate, m->ffn_dim,    m->hidden_dim, dt);
        snprintf(nm, sizeof(nm), "blk.%u.ffn_up.weight", l);      ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->w_up,   &lw->wt_up,   m->ffn_dim,    m->hidden_dim, dt);
        snprintf(nm, sizeof(nm), "blk.%u.ffn_down.weight", l);    ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->w_down, &lw->wt_down, m->hidden_dim, m->ffn_dim,    dt);
        if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
            snprintf(nm, sizeof(nm), "blk.%u.attn_q.bias", l);    ok = ok && push_gguf_vec(entries, &ne, nm, lw->bq, m->hidden_dim);
            snprintf(nm, sizeof(nm), "blk.%u.attn_k.bias", l);    ok = ok && push_gguf_vec(entries, &ne, nm, lw->bk, m->kv_dim);
            snprintf(nm, sizeof(nm), "blk.%u.attn_v.bias", l);    ok = ok && push_gguf_vec(entries, &ne, nm, lw->bv, m->kv_dim);
        }
        if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
            snprintf(nm, sizeof(nm), "blk.%u.attn_q_norm.weight", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->q_norm, m->head_dim);
            snprintf(nm, sizeof(nm), "blk.%u.attn_k_norm.weight", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->k_norm, m->head_dim);
        }
    }

    uint64_t off = 0u;
    for (size_t i = 0; i < ne; ++i) {
        entries[i].offset = off;
        off = (off + (uint64_t)entries[i].nbytes + 31u) & ~31ULL;
    }

    const int has_vocab = (vocab_tokens != NULL && n_vocab > 0u);
    const int has_ttypes = (has_vocab && token_types != NULL);
    const int has_eos = (has_vocab && eos_id >= 0);
    uint64_t kv_count = 10u + (has_vocab ? 1u : 0u) + (has_ttypes ? 1u : 0u) + (has_eos ? 1u : 0u);

    const char *arch = m->arch_name[0] ? m->arch_name : "llama";
    FILE *fp = ok ? fopen(path, "wb") : NULL;
    if (!fp) ok = 0;
    if (ok) {
        char kbuf[96];
        ok = wr_u32(fp, KONT_GGUF_MAGIC) && wr_u32(fp, 3u) &&
             wr_u64(fp, (uint64_t)ne) && wr_u64(fp, kv_count) &&
             wr_kv_str(fp, "general.architecture", arch) &&
             wr_kv_u32(fp, "general.alignment", 32u);
        snprintf(kbuf, sizeof(kbuf), "%s.block_count", arch);                      ok = ok && wr_kv_u32(fp, kbuf, m->n_layers);
        snprintf(kbuf, sizeof(kbuf), "%s.embedding_length", arch);                 ok = ok && wr_kv_u32(fp, kbuf, m->hidden_dim);
        snprintf(kbuf, sizeof(kbuf), "%s.attention.head_count", arch);             ok = ok && wr_kv_u32(fp, kbuf, m->n_heads);
        snprintf(kbuf, sizeof(kbuf), "%s.attention.head_count_kv", arch);          ok = ok && wr_kv_u32(fp, kbuf, m->n_kv_heads);
        snprintf(kbuf, sizeof(kbuf), "%s.feed_forward_length", arch);              ok = ok && wr_kv_u32(fp, kbuf, m->ffn_dim);
        snprintf(kbuf, sizeof(kbuf), "%s.vocab_size", arch);                       ok = ok && wr_kv_u32(fp, kbuf, m->vocab_size);
        snprintf(kbuf, sizeof(kbuf), "%s.attention.layer_norm_rms_epsilon", arch); ok = ok && wr_kv_f32(fp, kbuf, m->rms_eps);
        snprintf(kbuf, sizeof(kbuf), "%s.rope.freq_base", arch);                   ok = ok && wr_kv_f32(fp, kbuf, m->rope_theta);
        if (ok && has_vocab) {
            ok = wr_str(fp, "tokenizer.ggml.tokens") && wr_u32(fp, GGUF_TYPE_ARRAY) &&
                 wr_u32(fp, GGUF_TYPE_STRING) && wr_u64(fp, (uint64_t)n_vocab);
            for (uint32_t v = 0; ok && v < n_vocab; ++v) {
                ok = wr_str(fp, vocab_tokens[v] ? vocab_tokens[v] : "");
            }
        }
        if (ok && has_ttypes) {
            ok = wr_str(fp, "tokenizer.ggml.token_type") && wr_u32(fp, GGUF_TYPE_ARRAY) &&
                 wr_u32(fp, GGUF_TYPE_INT32) && wr_u64(fp, (uint64_t)n_vocab);
            for (uint32_t v = 0; ok && v < n_vocab; ++v) {
                uint32_t tt = (uint32_t)token_types[v];
                ok = wr_u32(fp, tt);
            }
        }
        if (ok && has_eos) {
            ok = wr_kv_u32(fp, "tokenizer.ggml.eos_token_id", (uint32_t)eos_id);
        }

        for (size_t i = 0; ok && i < ne; ++i) {
            ok = wr_str(fp, entries[i].name) && wr_u32(fp, entries[i].n_dims);
            for (uint32_t d = 0; ok && d < entries[i].n_dims; ++d) ok = wr_u64(fp, entries[i].dims[d]);
            ok = ok && wr_u32(fp, entries[i].ggml_type) && wr_u64(fp, entries[i].offset);
        }
        if (ok) {
            long cur_pos = ftell(fp);
            size_t pad = ((size_t)cur_pos + 31u) & ~(size_t)31u;
            uint8_t zeros[32] = {0};
            if (pad > (size_t)cur_pos) ok = fwrite(zeros, 1u, pad - (size_t)cur_pos, fp) == (pad - (size_t)cur_pos);
            for (size_t i = 0; ok && i < ne; ++i) {
                ok = fwrite(entries[i].buf, 1u, entries[i].nbytes, fp) == entries[i].nbytes;
                size_t rem = (32u - (entries[i].nbytes & 31u)) & 31u;
                if (ok && rem > 0u) ok = fwrite(zeros, 1u, rem, fp) == rem;
            }
        }
        fclose(fp);
    }
    for (size_t i = 0; i < ne; ++i) free(entries[i].buf);
    free(entries);
    return ok ? 1 : 0;
}

int32_t kont_model_save_gguf(const kont_model_t *m, const char *path, int32_t target_dtype) {
    return kont_model_save_gguf_ex(m, path, target_dtype, NULL, NULL, 0u, -1);
}

int32_t kont_verify_gguf_roundtrip(const char *path, int32_t target_dtype) {
    if (!path) return 0;
    /* Use 256 hidden / 512 ffn so Q4_K_M / Q6_K (256-elem superblocks) and all other dtypes work identically! */
    kont_model_t *m_ref = kont_model_create(2, 256, 4, 2, 512, 64, 16, 4242ULL);
    if (!m_ref) return 0;
    snprintf(m_ref->arch_name, sizeof(m_ref->arch_name), "llama");
    if (!kont_model_save_gguf(m_ref, path, target_dtype)) {
        kont_model_destroy(m_ref);
        return 0;
    }
    kont_model_t *m_gguf = kont_model_load(path, "auto", "auto", 16);
    unlink(path);
    if (!m_gguf) {
        kont_model_destroy(m_ref);
        return 0;
    }
    int ok = (m_gguf->n_layers == 2u && m_gguf->hidden_dim == 256u &&
              m_gguf->weight_dtype == (uint32_t)target_dtype &&
              m_gguf->mmap_base != NULL && m_gguf->layers[0].wt_q.owned == 0u);
    if (ok) {
        /* Execute 4 tokens on CPU and verify B=1 vs B=4 0-ULP invariance! */
        kont_arena_t *a = kont_arena_create(16, kont_model_kv_block_bytes(m_gguf));
        kont_engine_t *cpu_eng = kont_engine_create("cpu", m_gguf, a, 4, 32);
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_gguf, 4, 32);
        kont_seq_t *s0 = kont_seq_create(a, 4);
        kont_seq_t *s1 = kont_seq_create(a, 4);
        kont_seq_t *s2 = kont_seq_create(a, 4);
        if (cpu_eng && bc && s0 && s1 && s2) {
            kont_batch_reset(bc);
            kont_batch_push(bc, s0, 0, 5, NULL);
            int32_t r1 = kont_engine_batch_exec(cpu_eng, bc, 1, 1);
            int32_t tok_cpu1 = kont_batch_result_token(bc, 0);
            uint64_t h_cpu1 = kont_engine_batch_logits_fnv64(cpu_eng, 0);

            kont_batch_reset(bc);
            kont_batch_push(bc, s1, 0, 5, NULL);
            kont_batch_push(bc, s2, 0, 17, NULL);
            int32_t r2 = kont_engine_batch_exec(cpu_eng, bc, 1, 1);
            int32_t tok_cpu2 = kont_batch_result_token(bc, 0);
            uint64_t h_cpu2 = kont_engine_batch_logits_fnv64(cpu_eng, 0);

            if (r1 != 1 || r2 != 2 || tok_cpu1 < 0 || tok_cpu1 != tok_cpu2 || h_cpu1 != h_cpu2) ok = 0;

            /* If Metal GPU is available, also verify Metal B=1 vs B=4 0-ULP AND argmax parity with CPU! */
            if (ok && kont_backend_available("metal")) {
                kont_engine_t *m_eng = kont_engine_create("metal", m_gguf, a, 4, 32);
                kont_seq_t *m0 = kont_seq_create(a, 4);
                kont_seq_t *m1 = kont_seq_create(a, 4);
                kont_seq_t *m2 = kont_seq_create(a, 4);
                if (!m_eng || !m0 || !m1 || !m2) {
                    ok = 0;
                } else {
                    kont_batch_reset(bc);
                    kont_batch_push(bc, m0, 0, 5, NULL);
                    int32_t mr1 = kont_engine_batch_exec(m_eng, bc, 1, 1);
                    int32_t tok_m1 = kont_batch_result_token(bc, 0);
                    uint64_t h_m1 = kont_engine_batch_logits_fnv64(m_eng, 0);

                    kont_batch_reset(bc);
                    kont_batch_push(bc, m1, 0, 5, NULL);
                    kont_batch_push(bc, m2, 0, 17, NULL);
                    int32_t mr2 = kont_engine_batch_exec(m_eng, bc, 1, 1);
                    int32_t tok_m2 = kont_batch_result_token(bc, 0);
                    uint64_t h_m2 = kont_engine_batch_logits_fnv64(m_eng, 0);

                    if (mr1 != 1 || mr2 != 2 || tok_m1 != tok_m2 || h_m1 != h_m2 || tok_m1 != tok_cpu1) {
                        ok = 0;
                    }
                }
                kont_seq_release_all(m0); kont_seq_release_all(m1); kont_seq_release_all(m2);
                kont_engine_destroy(m_eng);
            }
        } else {
            ok = 0;
        }
        kont_seq_release_all(s0); kont_seq_release_all(s1); kont_seq_release_all(s2);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(cpu_eng);
        if (ok && kont_arena_live_blocks(a) != 0u) ok = 0;
        kont_arena_destroy(a);
    }
    kont_model_destroy(m_gguf);
    kont_model_destroy(m_ref);
    return ok ? 1 : 0;
}

int32_t kont_verify_qwen3_qk_norm_parity(const char *backend_name) {
    kont_model_t *m = kont_model_create(2, 256, 4, 2, 512, 64, 16, 7777ULL);
    if (!m) return 0;
    snprintf(m->arch_name, sizeof(m->arch_name), "qwen3");
    m->has_qk_norm = 1u;
    m->rope_neox   = 1u;
    for (uint32_t l = 0; l < m->n_layers; ++l) {
        m->layers[l].q_norm = kont_alloc_aligned_f32(m->head_dim);
        m->layers[l].k_norm = kont_alloc_aligned_f32(m->head_dim);
        if (!m->layers[l].q_norm || !m->layers[l].k_norm) { kont_model_destroy(m); return 0; }
        for (uint32_t d = 0; d < m->head_dim; ++d) {
            m->layers[l].q_norm[d] = 0.85f + 0.01f * (float)(d % 13u);
            m->layers[l].k_norm[d] = 1.15f - 0.01f * (float)(d % 11u);
        }
    }
    const char *tmp = "/tmp/kontinuum_qwen3_qknorm_verify.gguf";
    if (!kont_model_save_gguf(m, tmp, (int32_t)KONT_DTYPE_BF16)) { kont_model_destroy(m); return 0; }
    kont_model_t *mg = kont_model_load(tmp, "gguf", "auto", 16);
    unlink(tmp);
    kont_model_destroy(m);
    if (!mg || !mg->has_qk_norm || strcmp(mg->arch_name, "qwen3") != 0) {
        kont_model_destroy(mg);
        return 0;
    }

    kont_arena_t *a = kont_arena_create(16, kont_model_kv_block_bytes(mg));
    kont_engine_t *cpu = kont_engine_create("cpu", mg, a, 2, 32);
    kont_engine_t *tgt = kont_engine_create(backend_name ? backend_name : "auto", mg, a, 2, 32);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(mg, 2, 32);
    kont_seq_t *sc = kont_seq_create(a, 4);
    kont_seq_t *st = kont_seq_create(a, 4);
    int ok = (a && cpu && tgt && bc && sc && st);
    int32_t tok_c = 3, tok_t = 3;
    for (uint32_t p = 0; ok && p < 4u; ++p) {
        kont_batch_reset(bc); kont_batch_push(bc, sc, p, tok_c, NULL);
        if (kont_engine_batch_exec(cpu, bc, 1, 1) != 1) { ok = 0; break; }
        tok_c = kont_batch_result_token(bc, 0);

        kont_batch_reset(bc); kont_batch_push(bc, st, p, tok_t, NULL);
        if (kont_engine_batch_exec(tgt, bc, 1, 1) != 1) { ok = 0; break; }
        tok_t = kont_batch_result_token(bc, 0);
        if (tok_c < 0 || tok_c != tok_t) ok = 0;
    }
    kont_seq_release_all(sc); kont_seq_release_all(st);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(cpu); kont_engine_destroy(tgt);
    if (ok && kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_arena_destroy(a);
    kont_model_destroy(mg);
    return ok ? 1 : 0;
}

static int32_t gguf_probe(const char *path) {
    if (!path || path[0] == '\0') return 0;
    FILE *fp = fopen(path, "rb");
    if (!fp) return 0;
    uint32_t magic = 0;
    int got = (fread(&magic, 4u, 1u, fp) == 1u);
    fclose(fp);
    return (got && magic == KONT_GGUF_MAGIC) ? 120 : 0;
}

static const kont_format_ops_t g_gguf_format_ops = {
    .kind       = KONT_FORMAT_GGUF,
    .name       = "gguf",
    .probe      = gguf_probe,
    .load_model = gguf_load_model
};

void kont_gguf_format_register(void) {
    kont_format_register(&g_gguf_format_ops);
}

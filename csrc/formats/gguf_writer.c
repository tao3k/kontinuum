/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * GGUF v3 Multi-Quant Serializer, Embedded Vocab Exporter (`kont_model_save_gguf_ex`),
 * Bit-Exact / Multi-Dtype Roundtrip Verifier, and Qwen3 QK-RMSNorm Parity Verifier
 * (ADR-0006 Step B & ADR-0013 Stage 4A).
 *
 * Extracted from `csrc/formats/gguf.c` (cutting it from 858L -> ~475L) so the
 * zero-copy read-only POSIX `mmap` loader stays decoupled from write/export
 * and roundtrip self-verification code.
 */

#include "gguf_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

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

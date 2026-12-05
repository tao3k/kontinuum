/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0031: Cross-Backend OCP Microscaling MXFP4 (`E2M1` + `UE8M0`) 0-ULP
 * End-to-End Oracle & Live HTTP/SSE E2E Fixture Emitter.
 */

#include "kont_abi.h"
#include "kont_internal.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int mxfp4_run_arch_parity(const char *backend_name, const kont_model_t *m_src,
                                 const char *tag, int test_spec) {
    char st_dir[256], gguf_path[256], st_file[300], cfg_file[300];
    snprintf(st_dir, sizeof(st_dir), "/tmp/kont_mxfp4_%s_%d", tag, (int)getpid());
    snprintf(gguf_path, sizeof(gguf_path), "/tmp/kont_mxfp4_%s_%d.gguf", tag, (int)getpid());
    snprintf(st_file, sizeof(st_file), "%s/model.safetensors", st_dir);
    snprintf(cfg_file, sizeof(cfg_file), "%s/config.json", st_dir);

    int ok = kont_model_save_mxfp4_safetensors_dir(m_src, st_dir) &&
             kont_model_save_gguf(m_src, gguf_path, (int32_t)KONT_DTYPE_MXFP4);
    kont_model_t *m_st = ok ? kont_model_load(st_dir, "auto", "mxfp4", 4u) : NULL;
    kont_model_t *m_gg = ok ? kont_model_load(gguf_path, "auto", "auto", 4u) : NULL;
    unlink(st_file); unlink(cfg_file); rmdir(st_dir); unlink(gguf_path);
    if (!m_st || !m_gg) { kont_model_destroy(m_st); kont_model_destroy(m_gg); return 0; }

    /* Verify native MXFP4 weights loaded in both paths. */
    if (m_st->wt_tok_embed.dtype != KONT_DTYPE_MXFP4 || m_gg->wt_tok_embed.dtype != KONT_DTYPE_MXFP4 ||
        m_st->layers[0].wt_o.dtype != KONT_DTYPE_MXFP4 || m_gg->layers[0].wt_o.dtype != KONT_DTYPE_MXFP4) {
        kont_model_destroy(m_st); kont_model_destroy(m_gg); return 0;
    }

    (void)kont_model_set_kv_dtype(m_st, (int32_t)KONT_DTYPE_Q8_0);
    (void)kont_model_set_kv_dtype(m_gg, (int32_t)KONT_DTYPE_Q8_0);
    const uint32_t V = m_st->vocab_size;
    const uint32_t blk_b = kont_model_kv_block_bytes(m_st);
    kont_arena_t *a_st = kont_arena_create(64u, blk_b);
    kont_arena_t *a_gg = kont_arena_create(64u, blk_b);
    kont_engine_t *e_st = a_st ? kont_engine_create(backend_name, m_st, a_st, 8u, 64u) : NULL;
    kont_engine_t *e_gg = a_gg ? kont_engine_create(backend_name, m_gg, a_gg, 4u, 64u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m_st, 8u, 64u);
    if (!e_st || !e_gg || !bc) {
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(e_st); kont_engine_destroy(e_gg);
        kont_arena_destroy(a_st); kont_arena_destroy(a_gg);
        kont_model_destroy(m_st); kont_model_destroy(m_gg);
        return 0;
    }

    kont_seq_t *s_st = kont_seq_create(a_st, 16u);
    kont_seq_t *s_gg = kont_seq_create(a_gg, 16u);
    float *l_st = (float *)malloc((size_t)V * sizeof(float));
    float *l_gg = (float *)malloc((size_t)V * sizeof(float));
    ok = (s_st && s_gg && l_st && l_gg);

    const uint32_t prefill_n = 7u; /* crosses block boundary 4 */
    int32_t t_st = -1, t_gg = -1;
    for (uint32_t p = 0u; ok && p < prefill_n; ++p) {
        int32_t tk = (int32_t)((p * 17u + 3u) % V);
        int32_t lg = (p + 1u == prefill_n) ? 1 : 0;
        kont_batch_reset(bc); kont_batch_push(bc, s_st, p, tk, NULL);
        if (kont_engine_batch_exec(e_st, bc, 1, lg) != 1) { ok = 0; break; }
        if (lg) t_st = kont_batch_result_token(bc, 0u);
        kont_batch_reset(bc); kont_batch_push(bc, s_gg, p, tk, NULL);
        if (kont_engine_batch_exec(e_gg, bc, 1, lg) != 1) { ok = 0; break; }
        if (lg) t_gg = kont_batch_result_token(bc, 0u);
    }

    if (ok) {
        const float *p_st = kont_engine_batch_logits_ptr(e_st, 0u);
        const float *p_gg = kont_engine_batch_logits_ptr(e_gg, 0u);
        if (!p_st || !p_gg) {
            ok = 0;
        } else {
            memcpy(l_st, p_st, (size_t)V * sizeof(float));
            memcpy(l_gg, p_gg, (size_t)V * sizeof(float));
            /* 1. Safetensors (*.blocks+*.scales) == GGUF (GGML_TYPE_MXFP4=39) bit-exact! */
            if (memcmp(l_st, l_gg, (size_t)V * sizeof(float)) != 0 || t_st != t_gg) ok = 0;
            for (uint32_t v = 0u; ok && v < V; ++v) if (!isfinite(l_st[v])) ok = 0;

            /* 2. B=1 == B=4 0-ULP batch invariance on Safetensors MXFP4. */
            kont_seq_t *sb1 = kont_seq_fork(s_st);
            kont_seq_t *sb4[4] = {
                kont_seq_fork(s_st), kont_seq_fork(s_st),
                kont_seq_fork(s_st), kont_seq_fork(s_st)
            };
            if (!sb1 || !sb4[0] || !sb4[1] || !sb4[2] || !sb4[3]) {
                ok = 0;
            } else {
                kont_batch_reset(bc); kont_batch_push(bc, sb1, prefill_n, t_st, NULL);
                if (kont_engine_batch_exec(e_st, bc, 1, 1) != 1) ok = 0;
                else {
                    memcpy(l_st, kont_engine_batch_logits_ptr(e_st, 0u), (size_t)V * sizeof(float));
                    kont_batch_reset(bc);
                    for (uint32_t b = 0u; b < 4u; ++b) {
                        int32_t btk = (b == 0u || b == 3u) ? t_st : (int32_t)((t_st + (int32_t)(b * 7u)) % (int32_t)V);
                        kont_batch_push(bc, sb4[b], prefill_n, btk, NULL);
                    }
                    if (kont_engine_batch_exec(e_st, bc, 1, 1) != 4 ||
                        memcmp(l_st, kont_engine_batch_logits_ptr(e_st, 0u), (size_t)V * sizeof(float)) != 0 ||
                        !kont_engine_batch_logits_equal(e_st, 0u, 3u)) {
                        ok = 0;
                    }
                }
            }
            if (sb1) kont_seq_release_all(sb1);
            for (int i = 0; i < 4; ++i) if (sb4[i]) kont_seq_release_all(sb4[i]);
        }
    }

    /* 3. Optional speculative Step-Snapshot Ring partial-accept parity on Hybrid SSM MXFP4. */
    if (ok && test_spec) {
        kont_seq_t *s_ser  = kont_seq_fork(s_st);
        kont_seq_t *s_spec = kont_seq_fork(s_st);
        if (!s_ser || !s_spec) {
            ok = 0;
        } else {
            int32_t ser_toks[5] = {0}, spec_out[5] = {0};
            int32_t cur_tok = t_st;
            for (uint32_t k = 0u; ok && k < 5u; ++k) {
                kont_batch_reset(bc); kont_batch_push(bc, s_ser, prefill_n + k, cur_tok, NULL);
                if (kont_engine_batch_exec(e_st, bc, 1, 1) != 1) { ok = 0; break; }
                cur_tok = kont_batch_result_token(bc, 0u);
                ser_toks[k] = cur_tok;
            }
            if (ok) {
                int32_t draft[4] = { ser_toks[0], ser_toks[1], (ser_toks[2] + 3) % (int32_t)V, ser_toks[3] };
                int32_t n_acc = kont_engine_spec_verify_step(e_st, bc, s_spec, prefill_n, t_st, draft, 4u, NULL, 1, spec_out);
                if (n_acc != 3 || spec_out[0] != ser_toks[0] || spec_out[1] != ser_toks[1] || spec_out[2] != ser_toks[2]) {
                    ok = 0;
                } else {
                    kont_batch_reset(bc); kont_batch_push(bc, s_spec, prefill_n + 3u, ser_toks[2], NULL);
                    if (kont_engine_batch_exec(e_st, bc, 1, 1) != 1 ||
                        kont_batch_result_token(bc, 0u) != ser_toks[3]) ok = 0;
                }
            }
            kont_seq_release_all(s_ser);
            kont_seq_release_all(s_spec);
        }
    }

    free(l_st); free(l_gg);
    if (s_st) kont_seq_release_all(s_st);
    if (s_gg) kont_seq_release_all(s_gg);
    if (kont_arena_live_blocks(a_st) != 0u || kont_arena_live_blocks(a_gg) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(e_st); kont_engine_destroy(e_gg);
    kont_arena_destroy(a_st); kont_arena_destroy(a_gg);
    kont_model_destroy(m_st); kont_model_destroy(m_gg);
    return ok ? 1 : 0;
}

int32_t kont_verify_mxfp4_e2e_0ulp(const char *backend_name) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;

    /* 1. OCP E8M0 + E2M1 bit-exact codec checks (subnormal e=0, unit e=127, NaN e=255 -> 0). */
    float e0 = kont_e8m0_to_f32(0u);
    uint32_t e0_bits = 0u;
    memcpy(&e0_bits, &e0, sizeof(uint32_t));
    if (e0_bits != 0x00400000u) return 0;
    if (kont_e8m0_to_f32(127u) != 1.0f) return 0;
    float e255 = kont_e8m0_to_f32(255u);
    if (isnan(e255) || e255 != 0.0f) return 0;
    if (kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, 8u, 16u) != 0u) return 0;
    if (kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, 8u, 32u) != 8u * 17u) return 0;

    static const float grid[32] = {
         0.0f,  0.5f,  1.0f,  1.5f,  2.0f,  3.0f,  4.0f,  6.0f,
         0.0f, -0.5f, -1.0f, -1.5f, -2.0f, -3.0f, -4.0f, -6.0f,
         0.0f,  0.5f,  1.0f,  1.5f,  2.0f,  3.0f,  4.0f,  6.0f,
         0.0f, -0.5f, -1.0f, -1.5f, -2.0f, -3.0f, -4.0f, -6.0f
    };
    uint8_t blk17[17], hf_b[16], hf_s[1], rt17[17];
    float deq[32];
    kont_quantize_f32_to_mxfp4_block(grid, blk17);
    if (!kont_mxfp4_unpack_canonical_to_hf(blk17, 1u, 32u, hf_b, hf_s) ||
        !kont_mxfp4_repack_hf_to_canonical(hf_b, hf_s, 1u, 32u, rt17) ||
        memcmp(blk17, rt17, 17u) != 0) return 0;
    kont_dequant_mxfp4_row(rt17, deq, 32u);
    for (uint32_t i = 0u; i < 32u; ++i) {
        if (deq[i] != grid[i]) return 0;
    }

    /* 2. Dense GQA MXFP4 Safetensors == GGUF parity. */
    kont_model_t *m_gqa = kont_model_create(2u, 128u, 4u, 2u, 256u, 128u, 4u, 3001ULL);
    if (!m_gqa) return 0;
    int ok = mxfp4_run_arch_parity(backend_name, m_gqa, "gqa", 0);
    kont_model_destroy(m_gqa);
    if (!ok) return 0;

    /* 3. MLA/DSA + Sigmoid-Bias Sparse MoE MXFP4 Safetensors == GGUF parity. */
    kont_model_t *m_mla = kont_model_create_mla_moe(2u, 128u, 4u, 64u, 32u, 32u, 8u, 2u, 96u, 64u, 128u, 4u, 3002ULL);
    if (!m_mla) return 0;
    (void)kont_model_set_moe_routing_kind(m_mla, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
    (void)kont_model_set_mla_sparse_topk_blocks(m_mla, 3u);
    ok = mxfp4_run_arch_parity(backend_name, m_mla, "mla", 0);
    kont_model_destroy(m_mla);
    if (!ok) return 0;

    /* 4. Hybrid Gated DeltaNet SSM + MoE MXFP4 Safetensors == GGUF + speculative w=4 parity. */
    kont_model_t *m_ssm = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSSA", 4u, 2u, 96u, 64u, 128u, 4u, 3003ULL);
    if (!m_ssm) return 0;
    ok = mxfp4_run_arch_parity(backend_name, m_ssm, "ssm", 1);
    kont_model_destroy(m_ssm);
    return ok ? 1 : 0;
}

static void mxfp4_write_json_escaped(FILE *fp, const char *s) {
    fputc('"', fp);
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
        if (*p == '"')       fputs("\\\"", fp);
        else if (*p == '\\') fputs("\\\\", fp);
        else if (*p == '\n') fputs("\\n", fp);
        else if (*p == '\r') fputs("\\r", fp);
        else if (*p == '\t') fputs("\\t", fp);
        else                 fputc((int)*p, fp);
    }
    fputc('"', fp);
}

static int mxfp4_write_tokenizer_json(const char *path, const char *const *toks, uint32_t V) {
    FILE *fp = fopen(path, "wb");
    if (!fp) return 0;
    fprintf(fp, "{\n  \"version\": \"1.0\",\n  \"added_tokens\": [{\"id\": 0, \"content\": \"<|endoftext|>\", \"special\": true}],\n"
                "  \"model\": {\n    \"type\": \"BPE\",\n    \"vocab\": {\n");
    for (uint32_t i = 0u; i < V; ++i) {
        fputs("      ", fp);
        mxfp4_write_json_escaped(fp, toks[i]);
        fprintf(fp, ": %u%s\n", i, (i + 1u < V) ? "," : "");
    }
    fprintf(fp, "    },\n    \"merges\": []\n  }\n}\n");
    fclose(fp);
    return 1;
}

int32_t kont_emit_mxfp4_e2e_fixture(const char *out_dir, int32_t emit_gguf) {
    if (!out_dir || out_dir[0] == '\0') return 0;
    const uint32_t V = 128u;
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSSA", 4u, 2u, 96u, 64u, V, 8u, 3030ULL);
    if (!m) return 0;
    (void)kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
    snprintf(m->arch_name, sizeof(m->arch_name), "hybrid-ssm");
    snprintf(m->model_name, sizeof(m->model_name), "mxfp4-hybrid-ssm-e2e");

    char tok_buf[128][32];
    const char *tok_ptrs[128];
    int32_t tok_types[128];
    snprintf(tok_buf[0], sizeof(tok_buf[0]), "<|endoftext|>");
    tok_ptrs[0] = tok_buf[0]; tok_types[0] = 3;
    snprintf(tok_buf[1], sizeof(tok_buf[1]), "\n");
    tok_ptrs[1] = tok_buf[1]; tok_types[1] = 1;
    uint32_t idx = 2u;
    for (uint32_t ch = 32u; ch <= 126u && idx < V; ++ch, ++idx) {
        tok_buf[idx][0] = (char)ch;
        tok_buf[idx][1] = '\0';
        tok_ptrs[idx] = tok_buf[idx];
        tok_types[idx] = 1;
    }
    for (; idx < V; ++idx) {
        snprintf(tok_buf[idx], sizeof(tok_buf[idx]), "tok%u", idx);
        tok_ptrs[idx] = tok_buf[idx];
        tok_types[idx] = 1;
    }

    int ok = 0;
    if (emit_gguf == 1) {
        ok = kont_model_save_gguf_ex(m, out_dir, (int32_t)KONT_DTYPE_MXFP4, tok_ptrs, tok_types, V, 0);
    } else if (emit_gguf == 2) {
        char tok_path[1024];
        snprintf(tok_path, sizeof(tok_path), "%s/tokenizer.json", out_dir);
        ok = kont_model_save_mixed_frontier_safetensors_dir(m, out_dir, 64u, 64u) &&
             mxfp4_write_tokenizer_json(tok_path, tok_ptrs, V);
    } else {
        char tok_path[1024];
        snprintf(tok_path, sizeof(tok_path), "%s/tokenizer.json", out_dir);
        ok = kont_model_save_mxfp4_safetensors_dir(m, out_dir) &&
             mxfp4_write_tokenizer_json(tok_path, tok_ptrs, V);
    }
    kont_model_destroy(m);
    return ok ? 1 : 0;
}

/* =========================================================================
 * ADR-0033: Zero-Inflation Per-Tensor Mixed-Precision Frontier Oracle & Bench
 *   (`BF16` Embed/LM-Head/Router + `2D-FP8[br,bc]` Attention + `MXFP4` MoE/FFN)
 * ========================================================================= */

static size_t sum_wt_bytes(const kont_weight_tensor_t *wt) {
    if (!wt || !wt->data) return 0u;
    size_t n = wt->byte_len;
    if (wt->scale_inv && wt->scale_block_r > 0u && wt->scale_cols > 0u) {
        uint32_t sr = (wt->rows + wt->scale_block_r - 1u) / wt->scale_block_r;
        n += (size_t)sr * (size_t)wt->scale_cols * sizeof(float);
    }
    return n;
}

static size_t sum_wt_f32_equiv(const kont_weight_tensor_t *wt) {
    if (!wt || !wt->data) return 0u;
    return (size_t)wt->rows * (size_t)wt->cols * sizeof(float);
}

static size_t model_loaded_wt_bytes(const kont_model_t *m, size_t *f32_equiv_out) {
    size_t act = 0u, eq = 0u;
    act += sum_wt_bytes(&m->wt_tok_embed); eq += sum_wt_f32_equiv(&m->wt_tok_embed);
    if (!m->tie_word_embeddings) {
        act += sum_wt_bytes(&m->wt_lm_head); eq += sum_wt_f32_equiv(&m->wt_lm_head);
    }
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const kont_weight_tensor_t *wts[] = {
            &lw->wt_q, &lw->wt_k, &lw->wt_v, &lw->wt_o,
            &lw->wt_gate, &lw->wt_up, &lw->wt_down,
            &lw->wt_mla_q, &lw->wt_mla_dkv, &lw->wt_mla_kr, &lw->wt_mla_uk, &lw->wt_mla_uv,
            &lw->wt_ssm_qkv, &lw->wt_ssm_z, &lw->wt_ssm_a, &lw->wt_ssm_b,
            &lw->wt_moe_router, &lw->wt_moe_gate, &lw->wt_moe_up, &lw->wt_moe_down,
            &lw->wt_moe_sh_gate, &lw->wt_moe_sh_up, &lw->wt_moe_sh_down
        };
        for (size_t i = 0u; i < sizeof(wts) / sizeof(wts[0]); ++i) {
            act += sum_wt_bytes(wts[i]);
            eq  += sum_wt_f32_equiv(wts[i]);
        }
    }
    if (f32_equiv_out) *f32_equiv_out = eq;
    return act;
}

static int mixed_run_arch_verify(const char *backend_name, const kont_model_t *m_src,
                                 const char *tag, uint32_t fp8_br, uint32_t fp8_bc, int test_spec) {
    char st_dir[256], st_file[300], cfg_file[300];
    snprintf(st_dir, sizeof(st_dir), "/tmp/kont_mixed_%s_%d", tag, (int)getpid());
    snprintf(st_file, sizeof(st_file), "%s/model.safetensors", st_dir);
    snprintf(cfg_file, sizeof(cfg_file), "%s/config.json", st_dir);

    int saved = kont_model_save_mixed_frontier_safetensors_dir(m_src, st_dir, fp8_br, fp8_bc);
    kont_model_t *m = saved ? kont_model_load(st_dir, "auto", "auto", 4u) : NULL;
    unlink(st_file); unlink(cfg_file); rmdir(st_dir);
    if (!m) return 0;

    /* 1. Strict Zero-Inflation Per-Tensor Dtype Assertions (Lean Thms 148 & 149). */
    int dt_ok = (m->wt_tok_embed.dtype == KONT_DTYPE_BF16) &&
                (m->wt_lm_head.dtype   == KONT_DTYPE_BF16) &&
                (m->layers[0].wt_o.dtype == KONT_DTYPE_FP8_E4M3) &&
                (m->layers[0].wt_o.scale_inv != NULL) &&
                (m->layers[0].wt_o.scale_block_r == fp8_br) &&
                (m->layers[0].wt_o.scale_block_c == fp8_bc);
    if (m->n_routed_experts > 0u) {
        dt_ok = dt_ok &&
                (m->layers[0].wt_moe_router.dtype == KONT_DTYPE_BF16) &&
                (m->layers[0].wt_moe_gate.dtype   == KONT_DTYPE_MXFP4) &&
                (m->layers[0].wt_moe_up.dtype     == KONT_DTYPE_MXFP4) &&
                (m->layers[0].wt_moe_down.dtype   == KONT_DTYPE_MXFP4);
    } else {
        dt_ok = dt_ok &&
                (m->layers[0].wt_gate.dtype == KONT_DTYPE_MXFP4) &&
                (m->layers[0].wt_up.dtype   == KONT_DTYPE_MXFP4) &&
                (m->layers[0].wt_down.dtype == KONT_DTYPE_MXFP4);
    }
    size_t f32_eq = 0u;
    size_t act_b  = model_loaded_wt_bytes(m, &f32_eq);
    if (!dt_ok || f32_eq == 0u || act_b * 2u >= f32_eq) {
        kont_model_destroy(m);
        return 0;
    }

    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);
    const uint32_t V = m->vocab_size;
    const uint32_t blk_b = kont_model_kv_block_bytes(m);
    kont_arena_t *a_be  = kont_arena_create(64u, blk_b);
    kont_arena_t *a_cpu = kont_arena_create(64u, blk_b);
    kont_engine_t *e_be  = a_be  ? kont_engine_create(backend_name, m, a_be, 8u, 64u) : NULL;
    kont_engine_t *e_cpu = a_cpu ? kont_engine_create("cpu", m, a_cpu, 4u, 64u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 8u, 64u);
    if (!e_be || !e_cpu || !bc) {
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(e_be); kont_engine_destroy(e_cpu);
        kont_arena_destroy(a_be); kont_arena_destroy(a_cpu);
        kont_model_destroy(m);
        return 0;
    }

    kont_seq_t *s_be  = kont_seq_create(a_be, 16u);
    kont_seq_t *s_cpu = kont_seq_create(a_cpu, 16u);
    float *l_be  = (float *)malloc((size_t)V * sizeof(float));
    float *l_cpu = (float *)malloc((size_t)V * sizeof(float));
    int ok = (s_be && s_cpu && l_be && l_cpu);

    const uint32_t prefill_n = 7u;
    int32_t t_be = -1, t_cpu = -1;
    for (uint32_t p = 0u; ok && p < prefill_n; ++p) {
        int32_t tk = (int32_t)((p * 19u + 5u) % V);
        int32_t lg = (p + 1u == prefill_n) ? 1 : 0;
        kont_batch_reset(bc); kont_batch_push(bc, s_be, p, tk, NULL);
        if (kont_engine_batch_exec(e_be, bc, 1, lg) != 1) { ok = 0; break; }
        if (lg) t_be = kont_batch_result_token(bc, 0u);
        kont_batch_reset(bc); kont_batch_push(bc, s_cpu, p, tk, NULL);
        if (kont_engine_batch_exec(e_cpu, bc, 1, lg) != 1) { ok = 0; break; }
        if (lg) t_cpu = kont_batch_result_token(bc, 0u);
    }

    if (ok) {
        const float *p_be  = kont_engine_batch_logits_ptr(e_be, 0u);
        const float *p_cpu = kont_engine_batch_logits_ptr(e_cpu, 0u);
        if (!p_be || !p_cpu || t_be != t_cpu) {
            ok = 0;
        } else {
            memcpy(l_be,  p_be,  (size_t)V * sizeof(float));
            memcpy(l_cpu, p_cpu, (size_t)V * sizeof(float));
            float max_diff = 0.0f;
            for (uint32_t v = 0u; v < V; ++v) {
                if (!isfinite(l_be[v]) || !isfinite(l_cpu[v])) { ok = 0; break; }
                float d = fabsf(l_be[v] - l_cpu[v]);
                if (d > max_diff) max_diff = d;
            }
            if (max_diff >= 5e-3f) ok = 0;

            /* 2. B=1 == B=4 literal memcmp==0 batch invariance on heterogeneous mixed-precision. */
            if (ok) {
                kont_seq_t *sb1 = kont_seq_fork(s_be);
                kont_seq_t *sb4[4] = {
                    kont_seq_fork(s_be), kont_seq_fork(s_be),
                    kont_seq_fork(s_be), kont_seq_fork(s_be)
                };
                if (!sb1 || !sb4[0] || !sb4[1] || !sb4[2] || !sb4[3]) {
                    ok = 0;
                } else {
                    kont_batch_reset(bc); kont_batch_push(bc, sb1, prefill_n, t_be, NULL);
                    if (kont_engine_batch_exec(e_be, bc, 1, 1) != 1) ok = 0;
                    else {
                        memcpy(l_be, kont_engine_batch_logits_ptr(e_be, 0u), (size_t)V * sizeof(float));
                        kont_batch_reset(bc);
                        for (uint32_t b = 0u; b < 4u; ++b) {
                            int32_t btk = (b == 0u || b == 3u) ? t_be : (int32_t)((t_be + (int32_t)(b * 11u)) % (int32_t)V);
                            kont_batch_push(bc, sb4[b], prefill_n, btk, NULL);
                        }
                        if (kont_engine_batch_exec(e_be, bc, 1, 1) != 4 ||
                            memcmp(l_be, kont_engine_batch_logits_ptr(e_be, 0u), (size_t)V * sizeof(float)) != 0 ||
                            !kont_engine_batch_logits_equal(e_be, 0u, 3u)) ok = 0;
                    }
                }
                if (sb1) kont_seq_release_all(sb1);
                for (int i = 0; i < 4; ++i) if (sb4[i]) kont_seq_release_all(sb4[i]);
            }
        }
    }

    /* 3. Speculative Step-Ring parity (w=4 == w=0) on Hybrid SSM Mixed-Precision. */
    if (ok && test_spec) {
        kont_seq_t *s_ser  = kont_seq_fork(s_be);
        kont_seq_t *s_spec = kont_seq_fork(s_be);
        if (!s_ser || !s_spec) ok = 0;
        else {
            int32_t ser_toks[5] = {0}, spec_out[5] = {0};
            int32_t cur = t_be;
            for (uint32_t k = 0u; ok && k < 5u; ++k) {
                kont_batch_reset(bc); kont_batch_push(bc, s_ser, prefill_n + k, cur, NULL);
                if (kont_engine_batch_exec(e_be, bc, 1, 1) != 1) { ok = 0; break; }
                cur = kont_batch_result_token(bc, 0u);
                ser_toks[k] = cur;
            }
            if (ok) {
                int32_t draft[4] = { ser_toks[0], ser_toks[1], (ser_toks[2] + 5) % (int32_t)V, ser_toks[3] };
                int32_t n_acc = kont_engine_spec_verify_step(e_be, bc, s_spec, prefill_n, t_be, draft, 4u, NULL, 1, spec_out);
                if (n_acc != 3 || spec_out[0] != ser_toks[0] || spec_out[1] != ser_toks[1] || spec_out[2] != ser_toks[2]) ok = 0;
                else {
                    kont_batch_reset(bc); kont_batch_push(bc, s_spec, prefill_n + 3u, ser_toks[2], NULL);
                    if (kont_engine_batch_exec(e_be, bc, 1, 1) != 1 ||
                        kont_batch_result_token(bc, 0u) != ser_toks[3]) ok = 0;
                }
            }
            kont_seq_release_all(s_ser);
            kont_seq_release_all(s_spec);
        }
    }

    free(l_be); free(l_cpu);
    if (s_be)  kont_seq_release_all(s_be);
    if (s_cpu) kont_seq_release_all(s_cpu);
    if (kont_arena_live_blocks(a_be) != 0u || kont_arena_live_blocks(a_cpu) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(e_be); kont_engine_destroy(e_cpu);
    kont_arena_destroy(a_be); kont_arena_destroy(a_cpu);
    kont_model_destroy(m);
    return ok ? 1 : 0;
}

int32_t kont_verify_mixed_precision_frontier_0ulp(const char *backend_name) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;

    /* 1. Dense GQA+QK-Norm: BF16 Embed/LM-Head + 2D-FP8[64,64] Attention + MXFP4 FFN. */
    kont_model_t *m_gqa = kont_model_create(2u, 128u, 4u, 2u, 256u, 128u, 4u, 3301ULL);
    if (!m_gqa) return 0;
    int ok = mixed_run_arch_verify(backend_name, m_gqa, "gqa", 64u, 64u, 0);
    kont_model_destroy(m_gqa);
    if (!ok) return 0;

    /* 2. MLA/DSA + Sigmoid-Bias Sparse MoE: BF16 Embed/LM-Head/Router + 2D-FP8[64,64] MLA + MXFP4 Experts. */
    kont_model_t *m_mla = kont_model_create_mla_moe(2u, 128u, 4u, 64u, 32u, 32u, 8u, 2u, 96u, 64u, 128u, 4u, 3302ULL);
    if (!m_mla) return 0;
    (void)kont_model_set_moe_routing_kind(m_mla, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
    (void)kont_model_set_mla_sparse_topk_blocks(m_mla, 3u);
    ok = mixed_run_arch_verify(backend_name, m_mla, "mla", 64u, 64u, 0);
    kont_model_destroy(m_mla);
    if (!ok) return 0;

    /* 3. Hybrid Gated DeltaNet SSM + MoE: BF16 Embed/LM-Head/Router/SSM-ab + 2D-FP8[128,128] Attn/SSM + MXFP4 MoE + spec w=4. */
    kont_model_t *m_ssm = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSSA", 4u, 2u, 96u, 64u, 128u, 4u, 3303ULL);
    if (!m_ssm) return 0;
    ok = mixed_run_arch_verify(backend_name, m_ssm, "ssm", 128u, 128u, 1);
    kont_model_destroy(m_ssm);
    return ok ? 1 : 0;
}

static double now_ms_mono(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec * 1e-6;
}

int32_t kont_bench_mixed_precision_frontier(const char *backend_name) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;
    /* Realistic frontier Hybrid SSM + Sparse MoE benchmark shape: 4L, H=512, E=8, K=2, F_exp=512, V=2048. */
    kont_model_t *m_f32 = kont_model_create_hybrid_ssm(
        4u, 512u, 8u, 2u, 1u, 8u, 64u, 64u, 4u, "SSSA", 8u, 2u, 512u, 256u, 2048u, 8u, 3333ULL);
    if (!m_f32) return 0;
    (void)kont_model_set_moe_routing_kind(m_f32, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);

    char st_dir[256], st_file[300], cfg_file[300];
    snprintf(st_dir, sizeof(st_dir), "/tmp/kont_bench_mixed_%d", (int)getpid());
    snprintf(st_file, sizeof(st_file), "%s/model.safetensors", st_dir);
    snprintf(cfg_file, sizeof(cfg_file), "%s/config.json", st_dir);
    int saved = kont_model_save_mixed_frontier_safetensors_dir(m_f32, st_dir, 64u, 64u);
    kont_model_t *m_mix = saved ? kont_model_load(st_dir, "auto", "auto", 8u) : NULL;
    unlink(st_file); unlink(cfg_file); rmdir(st_dir);
    if (!m_mix) { kont_model_destroy(m_f32); return 0; }

    size_t f32_eq = 0u;
    size_t mix_b  = model_loaded_wt_bytes(m_mix, &f32_eq);
    (void)kont_model_set_kv_dtype(m_f32, (int32_t)KONT_DTYPE_Q8_0);
    (void)kont_model_set_kv_dtype(m_mix, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t B_list[2] = { 1u, 16u };
    double ms_f32[2] = { 0.0, 0.0 }, ms_mix[2] = { 0.0, 0.0 };
    const int iters = 12;

    for (int mode = 0; mode < 2; ++mode) {
        kont_model_t *m = (mode == 0) ? m_f32 : m_mix;
        kont_arena_t *a = kont_arena_create(256u, kont_model_kv_block_bytes(m));
        kont_engine_t *eng = a ? kont_engine_create(backend_name, m, a, 16u, 64u) : NULL;
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 16u, 64u);
        if (!eng || !bc) {
            kont_batch_ctx_destroy(bc); kont_engine_destroy(eng); kont_arena_destroy(a);
            kont_model_destroy(m_f32); kont_model_destroy(m_mix);
            return 0;
        }
        for (int bi = 0; bi < 2; ++bi) {
            uint32_t B = B_list[bi];
            kont_seq_t *seqs[16];
            for (uint32_t b = 0u; b < B; ++b) seqs[b] = kont_seq_create(a, 16u);
            /* Warmup 2 steps */
            for (uint32_t w = 0u; w < 2u; ++w) {
                kont_batch_reset(bc);
                for (uint32_t b = 0u; b < B; ++b) kont_batch_push(bc, seqs[b], w, (int32_t)(b + w + 1u), NULL);
                (void)kont_engine_batch_exec(eng, bc, 1, 1);
            }
            double t0 = now_ms_mono();
            for (int it = 0; it < iters; ++it) {
                kont_batch_reset(bc);
                for (uint32_t b = 0u; b < B; ++b) kont_batch_push(bc, seqs[b], (uint32_t)(2 + it), (int32_t)((b * 3u + (uint32_t)it + 1u) % 2048u), NULL);
                (void)kont_engine_batch_exec(eng, bc, 1, 1);
            }
            double dt = (now_ms_mono() - t0) / (double)iters;
            if (mode == 0) ms_f32[bi] = dt; else ms_mix[bi] = dt;
            for (uint32_t b = 0u; b < B; ++b) kont_seq_release_all(seqs[b]);
        }
        kont_batch_ctx_destroy(bc); kont_engine_destroy(eng); kont_arena_destroy(a);
    }

    printf("MIXED_FRONTIER_BENCH backend=%s f32_kb=%.1f mixed_kb=%.1f mem_ratio=%.2fx "
           "b1_f32_ms=%.3f b1_mixed_ms=%.3f b1_speedup=%.2fx "
           "b16_f32_ms=%.3f b16_mixed_ms=%.3f b16_speedup=%.2fx b16_mixed_tok_s=%.1f\n",
           backend_name, (double)f32_eq / 1024.0, (double)mix_b / 1024.0,
           (double)f32_eq / (double)mix_b,
           ms_f32[0], ms_mix[0], ms_f32[0] / (ms_mix[0] > 1e-6 ? ms_mix[0] : 1e-6),
           ms_f32[1], ms_mix[1], ms_f32[1] / (ms_mix[1] > 1e-6 ? ms_mix[1] : 1e-6),
           16000.0 / (ms_mix[1] > 1e-6 ? ms_mix[1] : 1e-6));
    kont_model_destroy(m_f32);
    kont_model_destroy(m_mix);
    return 1;
}

/* ADR-0042 thin C-ABI bridges for pure-Scheme reference oracle cross-validation
 * (`models/oracles/core-oracles.ss` + official `:clan/poo/testing/property` PBT). */
int32_t kont_mxfp4_quantize_dequant_f32(const float *src, uint8_t *out_packed,
                                        float *out_dequant, uint32_t n_blocks) {
    if (!src || !out_packed || !out_dequant || n_blocks == 0u) return 0;
    for (uint32_t b = 0u; b < n_blocks; ++b) {
        kont_quantize_f32_to_mxfp4_block(src + (size_t)b * 32u,
                                         out_packed + (size_t)b * 17u);
    }
    kont_dequant_mxfp4_row(out_packed, out_dequant, (size_t)n_blocks * 32u);
    return 1;
}

int32_t kont_core_ops_eval_f32(uint32_t op_kind, const float *a, const float *b,
                               float *out, uint32_t n, uint32_t rope_dim,
                               uint32_t pos, float param) {
    if (!a || !out || n == 0u) return 0;
    switch (op_kind) {
    case 0u: { /* Canonical RMSNorm (`b` = weight, `param` = eps) */
        if (!b) return 0;
        double ssq = 0.0;
        for (uint32_t i = 0u; i < n; ++i) ssq += (double)a[i] * (double)a[i];
        float inv = (float)(1.0 / sqrt(ssq / (double)n + (double)param));
        for (uint32_t i = 0u; i < n; ++i) out[i] = a[i] * inv * b[i];
        return 1;
    }
    case 1u: { /* Exact SwiGLU (`a` = gate, `b` = up) */
        if (!b) return 0;
        for (uint32_t i = 0u; i < n; ++i) {
            float g = a[i];
            float sig = 1.0f / (1.0f + expf(-g));
            out[i] = (g * sig) * b[i];
        }
        return 1;
    }
    case 2u: { /* Max-shifted Softmax */
        float m = a[0];
        for (uint32_t i = 1u; i < n; ++i) if (a[i] > m) m = a[i];
        double sum = 0.0;
        for (uint32_t i = 0u; i < n; ++i) {
            float e = expf(a[i] - m);
            out[i] = e;
            sum += (double)e;
        }
        float inv = (sum > 0.0) ? (float)(1.0 / sum) : 0.0f;
        for (uint32_t i = 0u; i < n; ++i) out[i] *= inv;
        return 1;
    }
    case 3u: { /* NeoX split-half RoPE (`param` = theta) */
        if (rope_dim > n || (rope_dim & 1u) != 0u) return 0;
        uint32_t half = rope_dim / 2u;
        for (uint32_t i = 0u; i < half; ++i) {
            double ang = (double)pos * pow((double)param, -2.0 * (double)i / (double)rope_dim);
            float c = (float)cos(ang), s = (float)sin(ang);
            float x0 = a[i], x1 = a[i + half];
            out[i]        = x0 * c - x1 * s;
            out[i + half] = x0 * s + x1 * c;
        }
        for (uint32_t d = rope_dim; d < n; ++d) out[d] = a[d];
        return 1;
    }
    case 4u: { /* Interleaved adjacent-pair RoPE (`param` = theta) */
        if (rope_dim > n || (rope_dim & 1u) != 0u) return 0;
        for (uint32_t i = 0u; i < rope_dim; i += 2u) {
            double ang = (double)pos * pow((double)param, -(double)i / (double)rope_dim);
            float c = (float)cos(ang), s = (float)sin(ang);
            float x0 = a[i], x1 = a[i + 1u];
            out[i]      = x0 * c - x1 * s;
            out[i + 1u] = x0 * s + x1 * c;
        }
        for (uint32_t d = rope_dim; d < n; ++d) out[d] = a[d];
        return 1;
    }
    default:
        return 0;
    }
}

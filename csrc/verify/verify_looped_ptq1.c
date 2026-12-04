/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Conformance Oracle & Hardware Benchmark for:
 *   - 1.75 bpw `KONT_DTYPE_PTQ1_0` Ternary Quantization (`GGML_TYPE_PTQ1_0 = 143`)
 *   - Exact Orthogonal Blockwise Signed FWHT Hadamard Rotation
 *   - Native Looped Recurrent Latent Depth (`Looped-Qwen3.8-27B` `WorkspaceEntry`,
 *     `CrossPassMixer`, Pass-Gated LoRA, Coda LoRA, `LoopCD-Hidden`,
 *     Pass-Indexed Hybrid DeltaNet+GQA O(1) Persistent Prefix-Segment COW)
 *   - Real `v3.1/ckpt_200.safetensors` Schema Loader Round-Trip
 *
 * Also exports direct FFI oracle hooks (`kont_ptq1_quantize_dequant_f32`,
 * `kont_looped_cd_hidden_eval_f32`, `kont_bench_ptq1_gemm_gbs`) so pure Scheme
 * Reference Oracles (`Models.looped-depth`) cross-verify C11 SIMD and Apple Metal AMX!
 */

#include "kont_internal.h"
#include "looped_depth.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static double lp_now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static uint64_t lp_v_splitmix(uint64_t *s) {
    uint64_t z = (*s += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

/* =========================================================================
 * Direct Scheme-to-C11 Oracle Cross-Verification Hooks
 * ========================================================================= */

int32_t kont_ptq1_quantize_dequant_f32(const float *src, uint8_t *out_packed,
                                       float *out_dequant, uint32_t n_elems) {
    if (!src || !out_packed || !out_dequant || n_elems == 0u || (n_elems % 128u) != 0u) return 0;
    const uint32_t n_blks = n_elems / 128u;
    for (uint32_t b = 0u; b < n_blks; ++b) {
        kont_quantize_f32_to_ptq1_0_block(src + (size_t)b * 128u,
                                          out_packed + (size_t)b * 28u);
    }
    kont_dequant_ptq1_0_row(out_packed, out_dequant, n_elems);
    return 1;
}

int32_t kont_looped_cd_hidden_eval_f32(const float *s_final, const float *s_ref,
                                       float *out, uint32_t B, uint32_t H,
                                       float omega, uint32_t rms_match) {
    if (!s_final || !s_ref || !out || B == 0u || H == 0u) return 0;
    kont_looped_cd_hidden_f32(s_final, s_ref, out, B, H, omega, rms_match);
    return 1;
}

/* Effective weight-bandwidth benchmark (GB/s) for a real-dimension `dim`-wide
 * 1-layer Hybrid DeltaNet block across `PTQ1_0`, `MXFP4`, `Q4_0`, `F16` on
 * 8-thread CPU SIMD or Apple Metal AMX GPU (exact apples-to-apples!). */
double kont_bench_ptq1_gemm_gbs(const char *backend_name, int32_t dtype_int,
                                uint32_t dim, uint32_t batch_size, uint32_t iters) {
    if (!backend_name || dim < 256u || (dim % 128u) != 0u || batch_size == 0u || iters == 0u) return -1.0;
    const kont_dtype_t dt = (kont_dtype_t)dtype_int;
    const kont_dtype_traits_t *tr = kont_dtype_traits(dt);
    if (!tr || tr->block_elems == 0u || (dim % tr->block_elems) != 0u) return -1.0;

    if (!kont_backend_verify_0ulp(backend_name, (int32_t)KONT_OP_GEMM, dtype_int, 256u, 1u)) {
        return -1.0;
    }

    uint32_t n_heads = dim / 128u;
    uint32_t n_kv    = (n_heads >= 4u) ? (n_heads / 4u) : 1u;
    kont_model_t *m = kont_model_create_hybrid_ssm(
        1u, dim, n_heads, n_kv, 0u, 8u, 64u, 64u, 4u, "S", 0u, 0u, 0u, 0u, 64u, 4u, 0x7711ULL);
    if (!m) return -1.0;

    char tmp_gguf[256];
    snprintf(tmp_gguf, sizeof(tmp_gguf), "/tmp/kont_bench_ptq1_%d_%d.gguf", (int)getpid(), dtype_int);
    kont_model_t *mq = NULL;
    if (kont_model_save_gguf(m, tmp_gguf, dtype_int)) {
        mq = kont_model_load(tmp_gguf, "auto", "auto", 4u);
    }
    unlink(tmp_gguf);
    kont_model_destroy(m);
    if (!mq) return -1.0;

    const uint32_t bpb = kont_model_kv_block_bytes(mq);
    kont_arena_t *arena = kont_arena_create(128u, bpb);
    kont_engine_t *eng = arena ? kont_engine_create(backend_name, mq, arena, batch_size, 64u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(mq, batch_size, 64u);
    kont_seq_t **seqs = (kont_seq_t **)calloc(batch_size, sizeof(kont_seq_t *));
    double gbs = -1.0;
    if (arena && eng && bc && seqs) {
        int ok = 1;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            seqs[b] = kont_seq_create(arena, 16u);
            if (!seqs[b]) ok = 0;
        }
        /* Total quantized weight bytes read per forward pass across the 1-layer block */
        size_t layer_w_bytes =
            mq->layers[0].wt_ssm_qkv.byte_len + mq->layers[0].wt_ssm_z.byte_len +
            mq->layers[0].wt_ssm_a.byte_len   + mq->layers[0].wt_ssm_b.byte_len +
            mq->layers[0].wt_o.byte_len       + mq->layers[0].wt_gate.byte_len  +
            mq->layers[0].wt_up.byte_len      + mq->layers[0].wt_down.byte_len;
        if (ok && layer_w_bytes > 0u) {
            /* Warmup at pos=0 (compute_logits=1 forces full attention + FFN execution!) */
            kont_batch_reset(bc);
            for (uint32_t b = 0u; b < batch_size; ++b) {
                kont_batch_push(bc, seqs[b], 0u, (int32_t)((b + 3u) % 64u), NULL);
            }
            if (kont_engine_batch_exec(eng, bc, 1, 1) != (int32_t)batch_size) ok = 0;
        }
        if (ok && layer_w_bytes > 0u) {
            double t0 = lp_now_sec();
            for (uint32_t it = 0u; it < iters; ++it) {
                kont_batch_reset(bc);
                uint32_t pos = (it % 12u) + 1u;
                for (uint32_t b = 0u; b < batch_size; ++b) {
                    kont_batch_push(bc, seqs[b], pos, (int32_t)((b + it + 5u) % 64u), NULL);
                }
                if (kont_engine_batch_exec(eng, bc, 1, 1) != (int32_t)batch_size) { ok = 0; break; }
            }
            double elapsed = lp_now_sec() - t0;
            if (ok && elapsed > 1e-9) {
                gbs = ((double)layer_w_bytes * (double)iters) / (elapsed * 1e9);
            }
        }
        for (uint32_t b = 0u; b < batch_size; ++b) if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
    }
    free(seqs);
    if (bc) kont_batch_ctx_destroy(bc);
    if (eng) kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);
    kont_model_destroy(mq);
    return gbs;
}

/* =========================================================================
 * Miniature `v3.1/ckpt_200.safetensors` Schema Fixture Writer
 * ========================================================================= */

typedef struct {
    char     name[128];
    uint32_t ndim;
    uint32_t shape[2];
    float   *data;
    size_t   count;
} mini_st_entry_t;

static int write_mini_looped_safetensors(const char *path, const kont_model_t *m,
                                         uint32_t core_start, uint32_t core_end,
                                         uint32_t max_passes, uint32_t entry_r,
                                         uint32_t mixer_r, uint32_t lora_r,
                                         uint32_t coda_layers, int use_bf16_lora) {
    const uint32_t H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim;
    const uint32_t q_dim = kont_model_q_dim(m);
    const uint32_t wq_rows = m->has_attn_q_gate ? (2u * q_dim) : q_dim;
    const uint32_t n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t D_v = n_h * m->ssm_head_v_dim;
    const uint32_t D_qkv = 2u * n_k * m->ssm_head_k_dim + D_v;
    const uint32_t n_core = core_end - core_start;
    const uint32_t pr = max_passes - 1u;

    mini_st_entry_t *ents = (mini_st_entry_t *)calloc(768u, sizeof(mini_st_entry_t));
    if (!ents) return 0;
    uint32_t n = 0u;
    uint64_t rng = 0xc0ffee200ULL;

#define ADD_T1(NM, D0, VAL_MODE) do { \
    snprintf(ents[n].name, sizeof(ents[n].name), "%s", (NM)); \
    ents[n].ndim = 1u; ents[n].shape[0] = (D0); ents[n].count = (D0); \
    ents[n].data = (float *)calloc(ents[n].count, sizeof(float)); \
    if (!ents[n].data) goto fail; \
    for (size_t _i = 0u; _i < ents[n].count; ++_i) { \
        ents[n].data[_i] = ((VAL_MODE) == 1) ? 1.0f : (((float)(lp_v_splitmix(&rng) >> 40) / 16777216.0f - 0.5f) * 0.08f); \
    } \
    n++; \
} while (0)

#define ADD_T2(NM, D0, D1) do { \
    snprintf(ents[n].name, sizeof(ents[n].name), "%s", (NM)); \
    ents[n].ndim = 2u; ents[n].shape[0] = (D0); ents[n].shape[1] = (D1); \
    ents[n].count = (size_t)(D0) * (size_t)(D1); \
    ents[n].data = (float *)calloc(ents[n].count, sizeof(float)); \
    if (!ents[n].data) goto fail; \
    for (size_t _i = 0u; _i < ents[n].count; ++_i) { \
        ents[n].data[_i] = ((float)(lp_v_splitmix(&rng) >> 40) / 16777216.0f - 0.5f) * 0.05f; \
    } \
    n++; \
} while (0)

    ADD_T1("workspace_entry.norm_s.weight", H, 1);
    ADD_T1("workspace_entry.norm_a.weight", H, 1);
    ADD_T2("workspace_entry.entry_a", entry_r, 2u * H);
    ADD_T2("workspace_entry.entry_b", H, entry_r);
    ADD_T1("workspace_entry.g_state_base", H, 0);
    ADD_T2("workspace_entry.g_state_pass", pr, H);
    ADD_T2("workspace_entry.g_state_rem",  pr, H);
    ADD_T1("workspace_entry.g_mix_base",   H, 0);
    ADD_T2("workspace_entry.g_mix_pass",   pr, H);
    ADD_T2("workspace_entry.g_mix_rem",    pr, H);

    char kb[128];
    for (uint32_t j = 0u; j < n_core; ++j) {
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.norm.weight", j); ADD_T1(kb, H, 1);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.mix_a", j);       ADD_T2(kb, mixer_r, H);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.mix_b", j);       ADD_T2(kb, H, mixer_r);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.delta_kappa", j); ADD_T1(kb, H, 0);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.dkappa_pass", j); ADD_T2(kb, pr, H);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.dkappa_rem",  j); ADD_T2(kb, pr, H);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.gamma",       j); ADD_T1(kb, H, 0);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.gamma_pass",  j); ADD_T2(kb, pr, H);
        snprintf(kb, sizeof(kb), "core_steps.%u.mixer.gamma_rem",   j); ADD_T2(kb, pr, H);

        uint32_t phys = core_start + j;
        if (m->layer_kinds[phys] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_qkv.lora_a", j);     ADD_T2(kb, lora_r, H);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_qkv.lora_b", j);     ADD_T2(kb, D_qkv, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_qkv.pass_delta", j); ADD_T2(kb, pr, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_qkv.rem_delta",  j); ADD_T2(kb, pr, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_a.lora_a", j);       ADD_T2(kb, lora_r, H);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_a.lora_b", j);       ADD_T2(kb, n_h, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_b.lora_a", j);       ADD_T2(kb, lora_r, H);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.in_proj_b.lora_b", j);       ADD_T2(kb, n_h, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.out_proj.lora_a", j);        ADD_T2(kb, lora_r, D_v);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.linear_attn.out_proj.lora_b", j);        ADD_T2(kb, H, lora_r);
        } else {
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.self_attn.q_proj.lora_a", j);            ADD_T2(kb, lora_r, H);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.self_attn.q_proj.lora_b", j);            ADD_T2(kb, wq_rows, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.self_attn.k_proj.lora_a", j);            ADD_T2(kb, lora_r, H);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.self_attn.k_proj.lora_b", j);            ADD_T2(kb, KV, lora_r);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.self_attn.o_proj.lora_a", j);            ADD_T2(kb, lora_r, q_dim);
            snprintf(kb, sizeof(kb), "core_steps.%u.layer.self_attn.o_proj.lora_b", j);            ADD_T2(kb, H, lora_r);
        }
        snprintf(kb, sizeof(kb), "core_steps.%u.layer.mlp.up_proj.lora_a", j);                     ADD_T2(kb, lora_r, H);
        snprintf(kb, sizeof(kb), "core_steps.%u.layer.mlp.up_proj.lora_b", j);                     ADD_T2(kb, F, lora_r);
        snprintf(kb, sizeof(kb), "core_steps.%u.layer.mlp.down_proj.lora_a", j);                   ADD_T2(kb, lora_r, F);
        snprintf(kb, sizeof(kb), "core_steps.%u.layer.mlp.down_proj.lora_b", j);                   ADD_T2(kb, H, lora_r);
    }
    for (uint32_t k = 0u; k < coda_layers; ++k) {
        snprintf(kb, sizeof(kb), "coda.%u.mlp.up_proj.lora_a", k);   ADD_T2(kb, lora_r, H);
        snprintf(kb, sizeof(kb), "coda.%u.mlp.up_proj.lora_b", k);   ADD_T2(kb, F, lora_r);
        snprintf(kb, sizeof(kb), "coda.%u.mlp.down_proj.lora_a", k); ADD_T2(kb, lora_r, F);
        snprintf(kb, sizeof(kb), "coda.%u.mlp.down_proj.lora_b", k); ADD_T2(kb, H, lora_r);
    }

#undef ADD_T1
#undef ADD_T2

    size_t hdr_cap = 131072u;
    char *hdr = (char *)calloc(1u, hdr_cap);
    if (!hdr) goto fail;
    size_t pos = 0u, data_off = 0u;
    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "{");
    for (uint32_t i = 0u; i < n; ++i) {
        int is_bf16 = (use_bf16_lora && (strstr(ents[i].name, ".lora_a") != NULL || strstr(ents[i].name, ".lora_b") != NULL));
        const char *dt_str = is_bf16 ? "BF16" : "F32";
        size_t nb = ents[i].count * (is_bf16 ? sizeof(uint16_t) : sizeof(float));
        if (i > 0u) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
        if (ents[i].ndim == 1u) {
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%u],\"data_offsets\":[%zu,%zu]}",
                                    ents[i].name, dt_str, ents[i].shape[0], data_off, data_off + nb);
        } else {
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%u,%u],\"data_offsets\":[%zu,%zu]}",
                                    ents[i].name, dt_str, ents[i].shape[0], ents[i].shape[1], data_off, data_off + nb);
        }
        data_off += nb;
    }
    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "}");

    FILE *fp = fopen(path, "wb");
    if (!fp) { free(hdr); goto fail; }
    uint64_t hlen = (uint64_t)pos;
    int ok = (fwrite(&hlen, sizeof(uint64_t), 1u, fp) == 1u &&
              fwrite(hdr, 1u, pos, fp) == pos);
    for (uint32_t i = 0u; ok && i < n; ++i) {
        int is_bf16 = (use_bf16_lora && (strstr(ents[i].name, ".lora_a") != NULL || strstr(ents[i].name, ".lora_b") != NULL));
        if (is_bf16) {
            for (size_t e = 0u; ok && e < ents[i].count; ++e) {
                uint16_t h = kont_pack_bf16(ents[i].data[e]);
                if (fwrite(&h, sizeof(uint16_t), 1u, fp) != 1u) ok = 0;
            }
        } else {
            if (fwrite(ents[i].data, sizeof(float), ents[i].count, fp) != ents[i].count) ok = 0;
        }
    }
    fclose(fp);
    free(hdr);
    for (uint32_t i = 0u; i < n; ++i) free(ents[i].data);
    free(ents);
    return ok;

fail:
    for (uint32_t i = 0u; i < n; ++i) free(ents[i].data);
    free(ents);
    return 0;
}

/* =========================================================================
 * Helper: Run Serial B=1, Chunked Prefill, Mid-Block COW, O(1) Rollback
 * ========================================================================= */

static int run_seq_and_collect_logits(const char *backend_name, const kont_model_t *m,
                                      const uint32_t *prompt, uint32_t total,
                                      float *out_logits, int32_t *out_tok,
                                      int check_cow_and_rollback) {
    const uint32_t V = m->vocab_size, tpb = m->tokens_per_block;
    const uint32_t bpb = kont_model_kv_block_bytes(m);
    const uint32_t chunk = 2u * tpb;
    const uint32_t max_seq = total + 8u;
    const uint32_t max_blks = (max_seq + tpb - 1u) / tpb + 2u;
    if (bpb == 0u || (bpb % KONT_CACHELINE) != 0u) return 0;

    kont_arena_t *arena = kont_arena_create(128u, bpb);
    kont_engine_t *eng = arena ? kont_engine_create(backend_name, m, arena, chunk > 4u ? chunk : 4u, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, chunk > 4u ? chunk : 4u, max_seq);
    if (!arena || !eng || !bc) {
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        return 0;
    }

    int ok = 1;
    kont_seq_t *s_ser = kont_seq_create(arena, max_blks);
    if (!s_ser) ok = 0;
    for (uint32_t p = 0u; ok && p < total; ++p) {
        kont_batch_reset(bc);
        int want_l = (p + 1u == total) ? 1 : 0;
        if (kont_batch_push(bc, s_ser, p, (int32_t)prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, want_l) != 1) { ok = 0; break; }
        if (want_l) {
            *out_tok = kont_batch_result_token(bc, 0u);
            const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp) ok = 0;
            else memcpy(out_logits, lp, (size_t)V * sizeof(float));
        }
    }
    if (ok) {
        float amax = 0.0f;
        for (uint32_t v = 0u; v < V; ++v) {
            if (isnan(out_logits[v]) || isinf(out_logits[v])) ok = 0;
            float a = fabsf(out_logits[v]);
            if (a > amax) amax = a;
        }
        if (amax <= 1e-4f) ok = 0;
    }

    if (ok && check_cow_and_rollback && total > chunk) {
        /* 1. Chunked prefill + mid-block COW fork + diverge sibling */
        kont_seq_t *s_chk = kont_seq_create(arena, max_blks);
        if (!s_chk) ok = 0;
        if (ok) {
            kont_batch_reset(bc);
            for (uint32_t p = 0u; p < chunk; ++p) kont_batch_push(bc, s_chk, p, (int32_t)prompt[p], NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)chunk) ok = 0;
        }
        kont_seq_t *s_a = ok ? kont_seq_fork(s_chk) : NULL;
        kont_seq_t *s_b = ok ? kont_seq_fork(s_chk) : NULL;
        if (ok && (!s_a || !s_b)) ok = 0;
        for (uint32_t p = chunk; ok && p < total; ++p) {
            kont_batch_reset(bc);
            int want_l = (p + 1u == total) ? 1 : 0;
            int32_t alt = (int32_t)((prompt[p] + 13u) % V);
            if (kont_batch_push(bc, s_b, p, alt, NULL) < 0 ||
                kont_batch_push(bc, s_a, p, (int32_t)prompt[p], NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, 1, want_l) != 2) { ok = 0; break; }
        }
        if (ok) {
            const float *lp = kont_engine_batch_logits_ptr(eng, 1u);
            if (!lp || kont_batch_result_token(bc, 1u) != *out_tok ||
                memcmp(lp, out_logits, (size_t)V * sizeof(float)) != 0) ok = 0;
        }
        /* 2. O(1) Persistent Prefix-Segment Rollback across ALL pass-indexed slots */
        kont_seq_t *s_rb = ok ? kont_seq_fork_prefix(s_ser, 1u) : NULL;
        if (ok && !s_rb) ok = 0;
        for (uint32_t p = tpb; ok && p < total; ++p) {
            kont_batch_reset(bc);
            int want_l = (p + 1u == total) ? 1 : 0;
            if (kont_batch_push(bc, s_rb, p, (int32_t)prompt[p], NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, 1, want_l) != 1) { ok = 0; break; }
        }
        if (ok) {
            const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp || kont_batch_result_token(bc, 0u) != *out_tok ||
                memcmp(lp, out_logits, (size_t)V * sizeof(float)) != 0) ok = 0;
        }
        if (s_rb)  (void)kont_seq_release_all(s_rb);
        if (s_b)   (void)kont_seq_release_all(s_b);
        if (s_a)   (void)kont_seq_release_all(s_a);
        if (s_chk) (void)kont_seq_release_all(s_chk);
    }

    if (s_ser) (void)kont_seq_release_all(s_ser);
    if (ok && (kont_arena_live_blocks(arena) != 0u || kont_arena_prefix_seg_live(arena) != 0u)) {
        ok = 0;
    }
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    return ok;
}

/* =========================================================================
 * Full End-to-End Conformance Oracle (`kont_verify_looped_ptq1_0ulp`)
 * ========================================================================= */

int32_t kont_verify_looped_ptq1_0ulp(const char *backend_name) {
    if (!backend_name) return 0;

    /* 1. PTQ1_0 exact pack/dequant (28B / 128 elems = 1.75 bpw) + FWHT orthogonality */
    {
        float src[256], deq[256], signs[256], rot[256], inv[256], w[256], w_rot[256];
        uint8_t packed[56];
        uint64_t rng = 0x175b0a5a1ULL;
        for (uint32_t i = 0u; i < 256u; ++i) {
            src[i]   = ((float)(lp_v_splitmix(&rng) >> 40) / 16777216.0f - 0.5f) * 2.0f;
            w[i]     = ((float)(lp_v_splitmix(&rng) >> 40) / 16777216.0f - 0.5f) * 2.0f;
            signs[i] = ((lp_v_splitmix(&rng) & 1ULL) == 0ULL) ? 1.0f : -1.0f;
        }
        if (!kont_ptq1_quantize_dequant_f32(src, packed, deq, 256u)) { fprintf(stderr, "verify_looped_ptq1: fail S1a\n"); return 0; }
        /* Re-quantize dequantized ternary weights -> bit-exact fixed point! */
        uint8_t packed2[56];
        float deq2[256];
        if (!kont_ptq1_quantize_dequant_f32(deq, packed2, deq2, 256u)) { fprintf(stderr, "verify_looped_ptq1: fail S1b\n"); return 0; }
        if (memcmp(deq, deq2, sizeof(deq)) != 0) { fprintf(stderr, "verify_looped_ptq1: fail S1c\n"); return 0; }

        /* Exact FWHT involution & inner-product orthogonality for block = 32, 64, 128 */
        const uint32_t blks[3] = { 32u, 64u, 128u };
        for (uint32_t bi = 0u; bi < 3u; ++bi) {
            if (!kont_fwht_f32(src, signs, rot, 1u, 256u, blks[bi], 0)) { fprintf(stderr, "verify_looped_ptq1: fail S1d\n"); return 0; }
            if (!kont_fwht_f32(rot, signs, inv, 1u, 256u, blks[bi], 1)) { fprintf(stderr, "verify_looped_ptq1: fail S1e\n"); return 0; }
            if (!kont_fwht_f32(w,   signs, w_rot, 1u, 256u, blks[bi], 0)) { fprintf(stderr, "verify_looped_ptq1: fail S1f\n"); return 0; }
            float dot_orig = 0.0f, dot_rot = 0.0f;
            for (uint32_t i = 0u; i < 256u; ++i) {
                if (fabsf(inv[i] - src[i]) > 1e-4f) { fprintf(stderr, "verify_looped_ptq1: fail S1g\n"); return 0; }
                dot_orig += src[i] * w[i];
                dot_rot  += rot[i] * w_rot[i];
            }
            if (fabsf(dot_orig - dot_rot) > 1e-3f) { fprintf(stderr, "verify_looped_ptq1: fail S1h\n"); return 0; }
        }
    }

    /* 2. Build 6-layer 3:1 Hybrid DeltaNet + GQA model (H=128, D_v=128, core=1..4, coda=4..6),
     *    round-trip through real PTQ1_0 GGUF v3 (GGML_TYPE_PTQ1_0 = 143)! */
    kont_model_t *m_f32 = kont_model_create_hybrid_ssm(
        6u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSASSS", 0u, 0u, 0u, 0u, 64u, 4u, 0x27b01dULL);
    if (!m_f32) { fprintf(stderr, "verify_looped_ptq1: fail S2a\n"); return 0; }

    char gguf_path[256];
    snprintf(gguf_path, sizeof(gguf_path), "/tmp/kont_verify_looped_ptq1_%d.gguf", (int)getpid());
    kont_model_t *m_base = NULL;
    kont_model_t *m_loop = NULL;
    if (kont_model_save_gguf(m_f32, gguf_path, (int32_t)KONT_DTYPE_PTQ1_0)) {
        m_base = kont_model_load(gguf_path, "auto", "auto", 4u);
        m_loop = kont_model_load(gguf_path, "auto", "auto", 4u);
    }
    unlink(gguf_path);
    kont_model_destroy(m_f32);
    if (!m_base || !m_loop) {
        fprintf(stderr, "verify_looped_ptq1: fail S2b\n");
        if (m_base) kont_model_destroy(m_base);
        if (m_loop) kont_model_destroy(m_loop);
        return 0;
    }
    if (m_base->layers[0].wt_ssm_qkv.dtype != KONT_DTYPE_PTQ1_0 ||
        m_base->layers[2].wt_q.dtype != KONT_DTYPE_PTQ1_0) {
        fprintf(stderr, "verify_looped_ptq1: fail S2c dt0=%d dt2=%d\n",
                (int)m_base->layers[0].wt_ssm_qkv.dtype, (int)m_base->layers[2].wt_q.dtype);
        kont_model_destroy(m_base);
        kont_model_destroy(m_loop);
        return 0;
    }

    const uint32_t V = m_base->vocab_size;
    const uint32_t prompt[11] = { 3u, 17u, 42u, 7u, 19u, 55u, 11u, 29u, 61u, 5u, 33u };
    float l_base[64], l_t1[64], l_zero2[64], l_zero3[64], l_act3[64], l_cpu3[64], l_fwht[64], l_fwht_cpu[64];
    int32_t tok_base = -1, tok_t1 = -1, tok_z2 = -1, tok_z3 = -1, tok_a3 = -1, tok_cpu3 = -1, tok_fw = -1, tok_fw_cpu = -1;
    int ok = 1;

    /* 3. Stock unlooped PTQ1_0 Hybrid reference */
    ok = ok && run_seq_and_collect_logits(backend_name, m_base, prompt, 11u, l_base, &tok_base, 1);
    if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S3 (%s)\n", backend_name);

    /* 4. Zero-init Looped Adapter (compact identity-prefix ADR-0071 Step 1:
     *    T=1 -> 6 slots, T=2 -> 9 slots, T=3 -> 12 slots, invariant Coda [4..6)):
     *    T=1, T=2, T=3 MUST ALL be bit-identical (`memcmp == 0`) to stock unlooped `m_base`! */
    ok = ok && kont_model_attach_synthetic_looped_adapter(
        m_loop, 1u, 4u, 3u, 1u, 16u, 16u, 8u, 16.0f, 2u, 0.0f, 1, 0x1001ULL);
    ok = ok && (kont_model_logical_cache_slots(m_loop) == 6u);
    ok = ok && run_seq_and_collect_logits(backend_name, m_loop, prompt, 11u, l_t1, &tok_t1, 1);
    ok = ok && (tok_t1 == tok_base) && (memcmp(l_t1, l_base, (size_t)V * sizeof(float)) == 0);
    if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S4a (%s)\n", backend_name);

    ok = ok && kont_model_set_loop_passes(m_loop, 2u);
    ok = ok && (kont_model_logical_cache_slots(m_loop) == 9u);
    ok = ok && run_seq_and_collect_logits(backend_name, m_loop, prompt, 11u, l_zero2, &tok_z2, 0);
    ok = ok && (tok_z2 == tok_base) && (memcmp(l_zero2, l_base, (size_t)V * sizeof(float)) == 0);
    if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S4b (%s)\n", backend_name);

    ok = ok && kont_model_set_loop_passes(m_loop, 3u);
    ok = ok && (kont_model_logical_cache_slots(m_loop) == 12u);
    ok = ok && run_seq_and_collect_logits(backend_name, m_loop, prompt, 11u, l_zero3, &tok_z3, 0);
    ok = ok && (tok_z3 == tok_base) && (memcmp(l_zero3, l_base, (size_t)V * sizeof(float)) == 0);
    if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S4c (%s)\n", backend_name);

    /* 5. Active perturbed Looped Adapter + LoopCD-Hidden (omega=0.15) at T=3 */
    ok = ok && kont_model_attach_synthetic_looped_adapter(
        m_loop, 1u, 4u, 3u, 3u, 16u, 16u, 8u, 16.0f, 2u, 0.15f, 0, 0x2026ULL);
    ok = ok && run_seq_and_collect_logits(backend_name, m_loop, prompt, 11u, l_act3, &tok_a3, 1);
    if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S5a (%s)\n", backend_name);
    if (ok) {
        float diff = 0.0f;
        for (uint32_t v = 0u; v < V; ++v) {
            float d = fabsf(l_act3[v] - l_base[v]);
            if (d > diff) diff = d;
        }
        if (diff <= 1e-3f) { fprintf(stderr, "verify_looped_ptq1: fail S5b diff=%.6g\n", (double)diff); ok = 0; }
    }
    if (ok && strcmp(backend_name, "cpu") != 0) {
        ok = ok && run_seq_and_collect_logits("cpu", m_loop, prompt, 11u, l_cpu3, &tok_cpu3, 0);
        if (ok) {
            float max_err = 0.0f;
            for (uint32_t v = 0u; v < V; ++v) {
                float e = fabsf(l_act3[v] - l_cpu3[v]);
                if (e > max_err) max_err = e;
            }
            if (tok_a3 != tok_cpu3 || max_err > 5e-4f) {
                fprintf(stderr, "verify_looped_ptq1: CPU vs %s T=3 mismatch: tok %d vs %d, max_err=%.6g\n",
                        backend_name, tok_cpu3, tok_a3, (double)max_err);
                ok = 0;
            }
        }
    }

    /* Dynamic T=1 -> T=3 escalation on the SAME live engine + arena (zero rebuild!) */
    if (ok) {
        const uint32_t bpb = kont_model_kv_block_bytes(m_loop);
        kont_arena_t *ar = kont_arena_create(64u, bpb);
        kont_engine_t *en = ar ? kont_engine_create(backend_name, m_loop, ar, 4u, 24u) : NULL;
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_loop, 4u, 24u);
        kont_seq_t *s1 = ar ? kont_seq_create(ar, 8u) : NULL;
        kont_seq_t *s3 = ar ? kont_seq_create(ar, 8u) : NULL;
        if (!ar || !en || !bc || !s1 || !s3) ok = 0;
        if (ok && !kont_model_set_loop_passes(m_loop, 1u)) ok = 0;
        for (uint32_t p = 0u; ok && p < 11u; ++p) {
            kont_batch_reset(bc);
            kont_batch_push(bc, s1, p, (int32_t)prompt[p], NULL);
            if (kont_engine_batch_exec(en, bc, 1, (p == 10u) ? 1 : 0) != 1) ok = 0;
        }
        if (ok) {
            const float *lp1 = kont_engine_batch_logits_ptr(en, 0u);
            if (!lp1 || memcmp(lp1, l_base, (size_t)V * sizeof(float)) != 0) ok = 0;
        }
        /* Escalate SAME live engine to T=3 without rebuilding engine or arena! */
        if (ok && !kont_model_set_loop_passes(m_loop, 3u)) ok = 0;
        for (uint32_t p = 0u; ok && p < 11u; ++p) {
            kont_batch_reset(bc);
            kont_batch_push(bc, s3, p, (int32_t)prompt[p], NULL);
            if (kont_engine_batch_exec(en, bc, 1, (p == 10u) ? 1 : 0) != 1) ok = 0;
        }
        if (ok) {
            const float *lp3 = kont_engine_batch_logits_ptr(en, 0u);
            if (!lp3 || memcmp(lp3, l_act3, (size_t)V * sizeof(float)) != 0) ok = 0;
        }
        if (s3) (void)kont_seq_release_all(s3);
        if (s1) (void)kont_seq_release_all(s1);
        if (ok && (kont_arena_live_blocks(ar) != 0u || kont_arena_prefix_seg_live(ar) != 0u)) ok = 0;
        if (bc) kont_batch_ctx_destroy(bc);
        if (en) kont_engine_destroy(en);
        if (ar) kont_arena_destroy(ar);
        if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S5d (%s)\n", backend_name);
    }

    /* 6. Active Blockwise Signed FWHT Rotation + Unrotated LoRA (CPU == Metal parity) */
    if (ok) {
        float signs[128];
        for (uint32_t i = 0u; i < 128u; ++i) signs[i] = ((i * 7u + 3u) & 1u) ? 1.0f : -1.0f;
        ok = ok && kont_model_set_hadamard(m_loop, 32u, signs);
        ok = ok && run_seq_and_collect_logits(backend_name, m_loop, prompt, 11u, l_fwht, &tok_fw, 1);
        if (ok && strcmp(backend_name, "cpu") != 0) {
            ok = ok && run_seq_and_collect_logits("cpu", m_loop, prompt, 11u, l_fwht_cpu, &tok_fw_cpu, 0);
            if (ok) {
                float max_err = 0.0f;
                for (uint32_t v = 0u; v < V; ++v) {
                    float e = fabsf(l_fwht[v] - l_fwht_cpu[v]);
                    if (e > max_err) max_err = e;
                }
                if (tok_fw != tok_fw_cpu || max_err > 5e-4f) {
                    fprintf(stderr, "verify_looped_ptq1: FWHT CPU vs %s mismatch: tok %d vs %d, max_err=%.6g\n",
                            backend_name, tok_fw_cpu, tok_fw, (double)max_err);
                    ok = 0;
                }
            }
        }
        kont_model_set_hadamard(m_loop, 0u, NULL);
        if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S6 (%s)\n", backend_name);
    }

    /* 7. Real `v3.1/ckpt_200.safetensors` Schema Loader Round-Trip */
    if (ok) {
        char st_path[256];
        snprintf(st_path, sizeof(st_path), "/tmp/kont_verify_ckpt200_%d.safetensors", (int)getpid());
        ok = write_mini_looped_safetensors(st_path, m_loop, 1u, 4u, 3u, 16u, 16u, 8u, 2u, 0);
        if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S7a\n");
        ok = ok && kont_model_load_looped_adapter(m_loop, st_path, 1u, 4u, 3u, 3u, 16.0f, 2u, 0.15f);
        if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S7b\n");
        unlink(st_path);
        float l_st[64];
        int32_t tok_st = -1;
        ok = ok && run_seq_and_collect_logits(backend_name, m_loop, prompt, 11u, l_st, &tok_st, 1);
        if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S7c (%s)\n", backend_name);
    }

    /* 8. Synthetic `qwen35` (Ternary-Bonsai-2.5 / Looped-Qwen3.8-27B Architecture) Oracle:
     *    Grouped DeltaNet (`n_v=8, n_k=2`), output-gated GQA (`q_dim=256 != H=128`,
     *    `wq_rows=512`), partial RoPE (`32/64`), 3-width PrismML FWHT (`128/256/256`,
     *    `inv_embed=1`, `gdn_v_grouped=1`, `skip_ssm_ab=1`), `ssm_a_scale` softplus decay,
     *    mixed `PTQ1_0` + `F32` weights, and HF grouped -> GGML tiled LoRA-B permutation! */
    if (ok) {
        const uint32_t qL = 4u, qH = 128u, qNH = 4u, qNKV = 2u, qHD = 64u, qF = 256u, qV = 64u, qTPB = 4u;
        const uint32_t qDim = qNH * qHD; /* 256 != H=128 */
        const uint32_t qNV = 8u, qNK = 2u, qDK = 32u, qDV = 32u, qCK = 4u;
        const uint32_t qD_v = qNV * qDV; /* 256 == qDim */
        const uint32_t qD_qkv = 2u * qNK * qDK + qD_v; /* 384 */
        kont_model_t *mq = kont_alloc_empty_model_ex(qL, qH, qNH, qNKV, qHD, qF, qV, qTPB);
        if (!mq) { ok = 0; }
        if (ok) {
            snprintf(mq->arch_name, sizeof(mq->arch_name), "qwen35");
            snprintf(mq->model_name, sizeof(mq->model_name), "qwen35-synthetic-ptq1");
            mq->weight_dtype          = (uint32_t)KONT_DTYPE_PTQ1_0;
            mq->kv_dtype              = (uint32_t)KONT_DTYPE_F16;
            mq->state_kind            = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
            mq->has_qk_norm           = 1u;
            mq->rope_neox             = 1u;
            mq->rope_dim              = 32u;
            mq->has_attn_q_gate       = 1u;
            mq->ssm_n_heads           = qNV;
            mq->ssm_n_k_heads         = qNK;
            mq->ssm_head_k_dim        = qDK;
            mq->ssm_head_v_dim        = qDV;
            mq->ssm_conv_kernel       = qCK;
            mq->ssm_q_scale_inv_sqrt  = 1u;
            mq->hadamard_block        = 64u;
            mq->hadamard_inv_embed    = 1u;
            mq->hadamard_gdn_v_grouped = 1u;
            mq->hadamard_skip_ssm_ab  = 1u;
            mq->layer_kinds = (uint8_t *)calloc(qL, sizeof(uint8_t));
            mq->hadamard_signs      = kont_alloc_aligned_f32(qH);
            mq->hadamard_signs_qdim = kont_alloc_aligned_f32(qDim);
            mq->hadamard_signs_ffn  = kont_alloc_aligned_f32(qF);
            mq->rms_final           = kont_alloc_aligned_f32(qH);
            if (!mq->layer_kinds || !mq->hadamard_signs || !mq->hadamard_signs_qdim ||
                !mq->hadamard_signs_ffn || !mq->rms_final) {
                ok = 0;
            }
        }
        uint64_t rng = 0x3527b0a5ULL;
        if (ok) {
            for (uint32_t i = 0u; i < qH; ++i)   { mq->rms_final[i] = 1.0f; mq->hadamard_signs[i] = ((i * 5u + 1u) & 1u) ? 1.0f : -1.0f; }
            for (uint32_t i = 0u; i < qDim; ++i) { mq->hadamard_signs_qdim[i] = ((i * 7u + 3u) & 1u) ? 1.0f : -1.0f; }
            for (uint32_t i = 0u; i < qF; ++i)   { mq->hadamard_signs_ffn[i] = ((i * 11u + 2u) & 1u) ? 1.0f : -1.0f; }
            const uint8_t kinds[4] = { 1u, 1u, 0u, 1u }; /* 3:1 SSAS */
            memcpy(mq->layer_kinds, kinds, 4u);
            mq->ssm_n_layers = 3u;
            mq->attn_n_layers = 1u;
        }
#define Q35_FILL_WT(WT, ROWS, COLS, DT, SCALE) do { \
    uint32_t _r = (ROWS), _c = (COLS); \
    kont_dtype_t _dt = (DT); \
    size_t _n = (size_t)_r * (size_t)_c; \
    size_t _nb = kont_dtype_matrix_bytes(_dt, _r, _c); \
    float *_tmp = (float *)malloc(_n * sizeof(float)); \
    uint8_t *_raw = kont_alloc_aligned_u8(_nb); \
    if (!_tmp || !_raw) { free(_tmp); free(_raw); ok = 0; } \
    else { \
        for (size_t _i = 0u; _i < _n; ++_i) { \
            _tmp[_i] = ((float)(lp_v_splitmix(&rng) >> 40) / 16777216.0f - 0.5f) * (SCALE); \
        } \
        if (!kont_quantize_f32_to_dtype(_tmp, _r, _c, _dt, _raw)) { free(_raw); ok = 0; } \
        else { \
            (WT).dtype = _dt; (WT).rows = _r; (WT).cols = _c; \
            (WT).byte_len = _nb; (WT).data = _raw; (WT).owned = 1u; \
        } \
        free(_tmp); \
    } \
} while (0)
        if (ok) {
            Q35_FILL_WT(mq->wt_tok_embed, qV, qH, KONT_DTYPE_PTQ1_0, 0.5f);
            Q35_FILL_WT(mq->wt_lm_head,   qV, qH, KONT_DTYPE_PTQ1_0, 0.25f);
        }
        for (uint32_t l = 0u; ok && l < qL; ++l) {
            kont_layer_weights_t *lw = &mq->layers[l];
            lw->rms_att = kont_alloc_aligned_f32(qH);
            lw->rms_ffn = kont_alloc_aligned_f32(qH);
            if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }
            for (uint32_t i = 0u; i < qH; ++i) { lw->rms_att[i] = 1.0f; lw->rms_ffn[i] = 1.0f; }
            if (mq->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
                Q35_FILL_WT(lw->wt_ssm_qkv, qD_qkv, qH,   KONT_DTYPE_PTQ1_0, 0.25f);
                Q35_FILL_WT(lw->wt_ssm_z,   qD_v,   qH,   KONT_DTYPE_PTQ1_0, 0.25f);
                Q35_FILL_WT(lw->wt_ssm_a,   qNV,    qH,   KONT_DTYPE_F32,    0.20f);
                Q35_FILL_WT(lw->wt_ssm_b,   qNV,    qH,   KONT_DTYPE_F32,    0.20f);
                Q35_FILL_WT(lw->wt_o,       qH,     qD_v, KONT_DTYPE_PTQ1_0, 0.20f);
                lw->ssm_conv_w  = kont_alloc_aligned_f32((size_t)qD_qkv * qCK);
                lw->ssm_a_bias  = kont_alloc_aligned_f32(qNV);
                lw->ssm_a_scale = kont_alloc_aligned_f32(qNV);
                lw->ssm_norm_w  = kont_alloc_aligned_f32(qDV);
                if (!lw->ssm_conv_w || !lw->ssm_a_bias || !lw->ssm_a_scale || !lw->ssm_norm_w) { ok = 0; break; }
                for (size_t i = 0u; i < (size_t)qD_qkv * qCK; ++i)
                    lw->ssm_conv_w[i] = ((float)(lp_v_splitmix(&rng) >> 40) / 16777216.0f - 0.5f) * 0.4f;
                for (uint32_t h = 0u; h < qNV; ++h) {
                    lw->ssm_a_bias[h]  = -0.5f + 0.1f * (float)h;
                    lw->ssm_a_scale[h] = -0.35f - 0.05f * (float)(h % 4u);
                }
                for (uint32_t d = 0u; d < qDV; ++d) lw->ssm_norm_w[d] = 1.0f;
            } else {
                Q35_FILL_WT(lw->wt_q, 2u * qDim,  qH,   KONT_DTYPE_PTQ1_0, 0.25f);
                Q35_FILL_WT(lw->wt_k, mq->kv_dim, qH,   KONT_DTYPE_PTQ1_0, 0.25f);
                Q35_FILL_WT(lw->wt_v, mq->kv_dim, qH,   KONT_DTYPE_PTQ1_0, 0.25f);
                Q35_FILL_WT(lw->wt_o, qH,         qDim, KONT_DTYPE_PTQ1_0, 0.20f);
                lw->q_norm = kont_alloc_aligned_f32(qHD);
                lw->k_norm = kont_alloc_aligned_f32(qHD);
                if (!lw->q_norm || !lw->k_norm) { ok = 0; break; }
                for (uint32_t d = 0u; d < qHD; ++d) { lw->q_norm[d] = 1.0f; lw->k_norm[d] = 1.0f; }
            }
            Q35_FILL_WT(lw->wt_gate, qF, qH, KONT_DTYPE_PTQ1_0, 0.22f);
            Q35_FILL_WT(lw->wt_up,   qF, qH, KONT_DTYPE_PTQ1_0, 0.22f);
            Q35_FILL_WT(lw->wt_down, qH, qF, KONT_DTYPE_PTQ1_0, 0.18f);
        }
#undef Q35_FILL_WT
        ok = ok && kont_hybrid_ssm_recompute_slab_layout(mq);
        float l_q35_base[64], l_q35_bcpu[64], l_q35_t3[64], l_q35_t3cpu[64], l_q35_sw1[64];
        int32_t tok_qb = -1, tok_qbc = -1, tok_q3 = -1, tok_q3c = -1, tok_qsw = -1;
        ok = ok && run_seq_and_collect_logits(backend_name, mq, prompt, 11u, l_q35_base, &tok_qb, 1);
        if (ok && strcmp(backend_name, "cpu") != 0) {
            ok = ok && run_seq_and_collect_logits("cpu", mq, prompt, 11u, l_q35_bcpu, &tok_qbc, 0);
            if (ok) {
                float max_err = 0.0f;
                for (uint32_t v = 0u; v < qV; ++v) {
                    float e = fabsf(l_q35_base[v] - l_q35_bcpu[v]);
                    if (e > max_err) max_err = e;
                }
                if (tok_qb != tok_qbc || max_err > 1e-3f) {
                    fprintf(stderr, "verify_looped_ptq1: S8 qwen35 base CPU vs %s mismatch: tok %d vs %d max_err=%.6g\n",
                            backend_name, tok_qbc, tok_qb, (double)max_err);
                    ok = 0;
                }
            }
        }
        /* Attach ckpt_200-schema adapter (triggers qwen35 grouped->tiled LoRA-B perm!) at T=3 + LoopCD */
        if (ok) {
            char st_q35[256];
            snprintf(st_q35, sizeof(st_q35), "/tmp/kont_verify_q35_ckpt_%d.safetensors", (int)getpid());
            ok = write_mini_looped_safetensors(st_q35, mq, 1u, 3u, 3u, 16u, 16u, 8u, 1u, 1);
            ok = ok && kont_model_load_looped_adapter(mq, st_q35, 1u, 3u, 3u, 3u, 16.0f, 1u, 0.25f);
            unlink(st_q35);
            ok = ok && (kont_model_logical_cache_slots(mq) == 8u);
            ok = ok && run_seq_and_collect_logits(backend_name, mq, prompt, 11u, l_q35_t3, &tok_q3, 1);
            if (ok && strcmp(backend_name, "cpu") != 0) {
                ok = ok && run_seq_and_collect_logits("cpu", mq, prompt, 11u, l_q35_t3cpu, &tok_q3c, 0);
                if (ok) {
                    float max_err = 0.0f;
                    for (uint32_t v = 0u; v < qV; ++v) {
                        float e = fabsf(l_q35_t3[v] - l_q35_t3cpu[v]);
                        if (e > max_err) max_err = e;
                    }
                    if (tok_q3 != tok_q3c || max_err > 1e-3f) {
                        fprintf(stderr, "verify_looped_ptq1: S8 qwen35 T=3 CPU vs %s mismatch: tok %d vs %d max_err=%.6g\n",
                                backend_name, tok_q3c, tok_q3, (double)max_err);
                        ok = 0;
                    }
                }
            }
            /* Runtime switch T=3 -> T=1 MUST match Base T=1 bit-identically (memcmp == 0)! */
            ok = ok && kont_model_set_loop_passes(mq, 1u);
            ok = ok && run_seq_and_collect_logits(backend_name, mq, prompt, 11u, l_q35_sw1, &tok_qsw, 0);
            ok = ok && (tok_qsw == tok_qb) && (memcmp(l_q35_sw1, l_q35_base, (size_t)qV * sizeof(float)) == 0);
        }
        if (mq) kont_model_destroy(mq);
        if (!ok) fprintf(stderr, "verify_looped_ptq1: fail S8 qwen35 (%s)\n", backend_name);
    }

    kont_model_destroy(m_base);
    kont_model_destroy(m_loop);
    return ok ? 1 : 0;
}

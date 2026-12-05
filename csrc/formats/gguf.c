/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Zero-Copy POSIX `mmap` GGUF v2/v3 Reader, Orthogonal Frontier Metadata
 * Decoder (GQA / QK-Norm / MLA / DSA Sparse-MLA / Sparse MoE 3D Stacked
 * `[K, N, E]` Experts & Merged `attn_kv_b.weight`), and Format Registry
 * Plugin (ADR-0006, ADR-0020 & ADR-0023).
 */

#include "gguf_internal.h"
#include "kont_container_bounds.h"
#include "kont_weight_binding.h"

#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include "gguf_tensors.h"
#include "gguf_qwen35.h"

static int rd_gguf_float_scalar(gguf_cursor_t *c, uint32_t vtype, float *out) {
    if (vtype == GGUF_TYPE_FLOAT32) return rd_f32(c, out);
    if (vtype == GGUF_TYPE_FLOAT64) {
        double d = 0.0;
        if (!rd_bytes(c, &d, 8u)) return 0;
        *out = (float)d;
        return 1;
    }
    return 0;
}

/* Table-driven GGUF tensor resolver backed by Scheme POO `kont_weight_binding_table_t`.
 * Walks all priority-ordered bindings & aliases for `(role_id, lmask)` using CBMC-verified
 * `kont_weight_binding_format2` (zero hardcoded tensor name ladders). */
static const gguf_tensor_desc_t *gguf_resolve_role(const kont_weight_binding_table_t *wb,
                                                   uint16_t role_id,
                                                   uint32_t lmask,
                                                   uint32_t layer_idx,
                                                   const gguf_tensor_desc_t *ts,
                                                   uint64_t tensor_count) {
    char tname[128];
    for (uint32_t k = 0u; ; ++k) {
        const kont_weight_binding_entry_t *e =
            kont_weight_binding_nth_match(wb, role_id, lmask, 0, k);
        if (!e) return NULL;
        if (!kont_weight_binding_format2(e->gguf_pat, layer_idx, 0u, tname, sizeof(tname))) {
            continue;
        }
        const gguf_tensor_desc_t *td = find_gguf_tensor(ts, tensor_count, tname);
        if (td) return td;
    }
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
        tensor_count == 0u || tensor_count > KONT_GGUF_MAX_TENSOR_COUNT ||
        kv_count > KONT_GGUF_MAX_KV_COUNT) {
        munmap(mapped, file_size);
        return NULL;
    }

    char arch[32] = "llama";
    char gname[128] = "";
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0;
    uint32_t mla_kv_lora_rank = 0, mla_qk_nope_dim = 0, mla_qk_rope_dim = 0, mla_sparse_topk = 0;
    uint32_t ssm_n_heads = 0, ssm_n_k_heads = 0, ssm_head_k_dim = 0, ssm_head_v_dim = 0, ssm_conv_kernel = 0;
    uint32_t ssm_inner_size = 0, full_attn_interval = 0, explicit_head_dim = 0, rope_dim = 0;
    uint32_t sliding_window = 0, global_head_dim = 0, attn_k_eq_v = 0, swa_pattern = 0, global_rope_dim = 0;
    uint32_t ffn_act_kind = KONT_ACT_SWIGLU;
    int      has_k_eq_v = 0, has_ffn_act = 0;
    float    global_rope_theta = 0.0f, embed_scale = 0.0f, attn_logit_softcap = 0.0f, final_logit_softcap = 0.0f;
    char    *ssm_layer_kinds_str = NULL;
    gguf_prism_hadamard_meta_t hadamard_meta;
    memset(&hadamard_meta, 0, sizeof(hadamard_meta));
    uint32_t n_routed_experts = 0, n_experts_per_tok = 0, moe_ffn_dim = 0, shared_ffn_dim = 0, moe_routing_kind = 0;
    int      has_rope_neox = 0;
    uint32_t rope_neox_val = 0;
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
            if (!rd_str(&cur, arch, sizeof(arch))) {
                gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str);
                munmap(mapped, file_size); return NULL;
            }
            if (strcmp(arch, "qwen4moe") == 0 || strcmp(arch, "qwen4_moe") == 0) {
                gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str);
                munmap(mapped, file_size);
                return kont_gguf_load_qwen4_moe(path, opts);
            }
            continue;
        }
        if (strcmp(key, "general.name") == 0 && vtype == GGUF_TYPE_STRING) {
            if (!rd_str(&cur, gname, sizeof(gname))) { munmap(mapped, file_size); return NULL; }
            continue;
        }
        if (strcmp(key, "general.alignment") == 0) {
            uint64_t v = 32u;
            if (!rd_gguf_uint_scalar(&cur, vtype, &v) ||
                v == 0u || v > 4096u || (v & (v - 1u)) != 0u) {
                gguf_prism_meta_free(&hadamard_meta);
                free(ssm_layer_kinds_str);
                munmap(mapped, file_size);
                return NULL;
            }
            alignment = (uint32_t)v;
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
            if (strcmp(suf, "rope.neox") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                has_rope_neox = 1; rope_neox_val = v ? 1u : 0u; continue;
            }
            if (strcmp(suf, "attention.kv_lora_rank") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_kv_lora_rank = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.qk_nope_head_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_qk_nope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.qk_rope_head_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_qk_rope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.sparse_topk_blocks") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_sparse_topk = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_routed_experts = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_used_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_experts_per_tok = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_feed_forward_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                moe_ffn_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_shared_feed_forward_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                shared_ffn_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_routing_kind") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                moe_routing_kind = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.head_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_n_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.head_k_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_head_k_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.head_v_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_head_v_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.conv_kernel") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_conv_kernel = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.layer_kinds") == 0 && vtype == GGUF_TYPE_STRING) {
                free(ssm_layer_kinds_str);
                ssm_layer_kinds_str = rd_str_alloc(&cur);
                if (!ssm_layer_kinds_str) { gguf_prism_meta_free(&hadamard_meta); munmap(mapped, file_size); return NULL; }
                continue;
            }
            if (strcmp(suf, "attention.key_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                explicit_head_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "rope.dimension_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                rope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "full_attention_interval") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                full_attn_interval = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.group_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_n_k_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.time_step_rank") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                if (ssm_n_heads == 0u) ssm_n_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.state_size") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                if (ssm_head_k_dim == 0u) ssm_head_k_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.inner_size") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_inner_size = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.sliding_window") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                sliding_window = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.global_head_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                global_head_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.k_eq_v") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                has_k_eq_v = 1; attn_k_eq_v = v ? 1u : 0u; continue;
            }
            if (strcmp(suf, "attention.sliding_window_pattern") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                swa_pattern = (uint32_t)v; continue;
            }
            if (strcmp(suf, "rope.freq_base_global") == 0) {
                float v = 0.0f; if (!rd_gguf_float_scalar(&cur, vtype, &v) || !isfinite(v) || v < 0.0f) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                global_rope_theta = v; continue;
            }
            if (strcmp(suf, "rope.dimension_count_global") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                global_rope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ffn.activation") == 0 && vtype == GGUF_TYPE_STRING) {
                char act[32] = "";
                if (!rd_str(&cur, act, sizeof(act))) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                if (strcmp(act, "gelu") == 0 || strcmp(act, "geglu") == 0 || strcmp(act, "gelu_pytorch_tanh") == 0) {
                    has_ffn_act = 1; ffn_act_kind = KONT_ACT_GEGLU_TANH;
                } else if (strcmp(act, "silu") == 0 || strcmp(act, "swiglu") == 0) {
                    has_ffn_act = 1; ffn_act_kind = KONT_ACT_SWIGLU;
                }
                continue;
            }
            if (strcmp(suf, "embedding_scale") == 0) {
                float v = 0.0f; if (!rd_gguf_float_scalar(&cur, vtype, &v) || !isfinite(v) || v < 0.0f) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                embed_scale = v; continue;
            }
            if (strcmp(suf, "attn_logit_softcapping") == 0) {
                float v = 0.0f; if (!rd_gguf_float_scalar(&cur, vtype, &v) || !isfinite(v) || v < 0.0f) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                attn_logit_softcap = v; continue;
            }
            if (strcmp(suf, "final_logit_softcapping") == 0) {
                float v = 0.0f; if (!rd_gguf_float_scalar(&cur, vtype, &v) || !isfinite(v) || v < 0.0f) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                final_logit_softcap = v; continue;
            }
        }
        int hm_rc = gguf_try_parse_prism_hadamard_kv(&cur, key, vtype, &hadamard_meta);
        if (hm_rc < 0) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
        if (hm_rc > 0) continue;
        if (!skip_gguf_value(&cur, vtype)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
    }

    gguf_tensor_desc_t *ts = (gguf_tensor_desc_t *)calloc((size_t)tensor_count, sizeof(gguf_tensor_desc_t));
    if (!ts) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
    for (uint64_t i = 0; i < tensor_count; ++i) {
        if (!rd_str(&cur, ts[i].name, sizeof(ts[i].name)) ||
            !rd_u32(&cur, &ts[i].n_dims) || ts[i].n_dims == 0u || ts[i].n_dims > 4u) {
            gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
        }
        for (uint32_t d = 0; d < ts[i].n_dims; ++d) {
            if (!rd_u64(&cur, &ts[i].dims[d])) {
                gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
            }
        }
        if (!rd_u32(&cur, &ts[i].ggml_type) || !rd_u64(&cur, &ts[i].offset) ||
            !ggml_type_to_kont_dtype(ts[i].ggml_type, &ts[i].kont_dtype)) {
            gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
        }
    }

    size_t data_off = 0u;
    if (!kont_gguf_align_data_offset(cur.pos, (uint64_t)alignment, file_size, &data_off)) {
        gguf_prism_meta_free(&hadamard_meta);
        free(ssm_layer_kinds_str);
        free(ts);
        munmap(mapped, file_size);
        return NULL;
    }
    const uint8_t *data_base = (const uint8_t *)mapped + data_off;
    size_t data_size = file_size - data_off;

    const kont_weight_binding_table_t *wb = kont_weight_binding_active_get();
    const uint32_t wmf = wb ? wb->meta_flags : 0u;

    const gguf_tensor_desc_t *td_emb = gguf_resolve_role(wb, KONT_WROLE_TOK_EMBED, KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
    if (vocab_size == 0u && td_emb && td_emb->n_dims >= 2u) vocab_size = (uint32_t)td_emb->dims[1];
    if (n_kv_heads == 0u) n_kv_heads = n_heads;

    if (ssm_n_heads > 0u && ssm_head_v_dim == 0u && ssm_inner_size > 0u && (ssm_inner_size % ssm_n_heads) == 0u) {
        ssm_head_v_dim = ssm_inner_size / ssm_n_heads;
    }
    if (ssm_n_heads > 0u && !ssm_layer_kinds_str && full_attn_interval > 0u && n_layers > 0u) {
        ssm_layer_kinds_str = (char *)malloc((size_t)n_layers + 1u);
        if (ssm_layer_kinds_str) {
            for (uint32_t l = 0u; l < n_layers; ++l) {
                ssm_layer_kinds_str[l] = (((l + 1u) % full_attn_interval) == 0u) ? 'A' : 'S';
            }
            ssm_layer_kinds_str[n_layers] = '\0';
        }
    }

    const int is_mla = (mla_kv_lora_rank > 0u);
    const int is_ssm = (ssm_n_heads > 0u);
    const int is_moe = (n_routed_experts > 0u);
    const int is_qwen35 = (strcmp(arch, "qwen35") == 0);
    /* Fail-closed metadata soundness checks (Lean Thms 99 & 111; Quint Specs #28 & #31) */
    if (is_mla && is_ssm) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL; }
    if (mla_sparse_topk == 1u) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL; }
    if (is_mla && (mla_qk_nope_dim == 0u || mla_qk_rope_dim == 0u || (mla_qk_rope_dim % 2u) != 0u)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (is_ssm && (ssm_head_k_dim == 0u || ssm_head_v_dim == 0u || ssm_conv_kernel < 2u ||
                   !ssm_layer_kinds_str || strlen(ssm_layer_kinds_str) != (size_t)n_layers)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (is_moe && (n_experts_per_tok == 0u || n_experts_per_tok > n_routed_experts ||
                   moe_ffn_dim == 0u || moe_routing_kind > (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (global_head_dim > 512u || (global_head_dim > 0u && (global_head_dim & 31u) != 0u)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (global_rope_dim > 0u) {
        uint32_t eff_ghd = (global_head_dim > 0u) ? global_head_dim
            : (explicit_head_dim > 0u ? explicit_head_dim : (n_heads > 0u ? hidden_dim / n_heads : 0u));
        if ((global_rope_dim & 1u) != 0u || global_rope_dim > eff_ghd) {
            gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
        }
    }
    if (!has_ffn_act && (wmf & KONT_WBT_META_FFN_GEGLU)) ffn_act_kind = KONT_ACT_GEGLU_TANH;
    if (!has_k_eq_v  && (wmf & KONT_WBT_META_ATTN_K_EQ_V)) attn_k_eq_v = 1u;
    if (embed_scale == 0.0f && (wmf & KONT_WBT_META_EMBED_SQRT_H) && hidden_dim > 0u) {
        embed_scale = sqrtf((float)hidden_dim);
    }
    if (ffn_dim == 0u && is_moe) ffn_dim = moe_ffn_dim;

    kont_model_t *m = kont_alloc_empty_model_ex(n_layers, hidden_dim, n_heads, n_kv_heads,
                                                explicit_head_dim,
                                                ffn_dim, vocab_size, opts->tokens_per_block);
    if (!m) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL; }
    m->mmap_base   = mapped;
    m->mmap_size   = file_size;
    if (path && path[0]) {
        size_t plen = strlen(path) + 1u;
        m->source_path = (char *)malloc(plen);
        if (m->source_path) memcpy(m->source_path, path, plen);
    }
    m->rms_eps             = rms_eps;
    m->rope_theta          = rope_theta;
    m->rope_dim            = rope_dim;
    m->ffn_act_kind        = ffn_act_kind;
    m->sliding_window      = sliding_window;
    m->global_head_dim     = global_head_dim;
    m->attention_k_eq_v    = attn_k_eq_v ? 1u : 0u;
    m->global_rope_theta   = global_rope_theta;
    m->global_rope_dim     = global_rope_dim;
    m->embed_scale         = embed_scale;
    m->attn_logit_softcap  = attn_logit_softcap;
    m->final_logit_softcap = final_logit_softcap;
    if (!is_ssm && !is_mla && (sliding_window > 0u || global_head_dim > 0u || attn_k_eq_v > 0u)) {
        m->layer_attn_flags = (uint8_t *)calloc(n_layers, sizeof(uint8_t));
        if (!m->layer_attn_flags) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); kont_model_destroy(m); return NULL; }
        const uint32_t g_per = (swa_pattern > 0u) ? swa_pattern : full_attn_interval;
        for (uint32_t l = 0u; l < n_layers; ++l) {
            uint8_t f = 0u;
            if (g_per > 0u) {
                if (((l + 1u) % g_per) == 0u) {
                    if (global_head_dim > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
                    if (attn_k_eq_v)          f |= (uint8_t)KONT_ALAYER_K_EQ_V;
                } else if (sliding_window > 0u) {
                    f |= (uint8_t)KONT_ALAYER_SWA;
                }
            } else {
                if (sliding_window > 0u)  f |= (uint8_t)KONT_ALAYER_SWA;
                if (global_head_dim > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
                if (attn_k_eq_v)          f |= (uint8_t)KONT_ALAYER_K_EQ_V;
            }
            m->layer_attn_flags[l] = f;
        }
    }
    m->rope_neox  = has_rope_neox
        ? rope_neox_val
        : ((wmf & KONT_WBT_META_EXPLICIT_ROPE)
               ? ((wmf & KONT_WBT_META_ROPE_NEOX) ? 1u : 0u)
               : ((strcmp(arch, "qwen2") == 0 || strcmp(arch, "qwen3") == 0 || strcmp(arch, "qwen3next") == 0 || is_qwen35) ? 1u : 0u));
    snprintf(m->arch_name, sizeof(m->arch_name), "%s", arch);
    if (gname[0] != '\0') {
        snprintf(m->model_name, sizeof(m->model_name), "%s", gname);
    } else {
        snprintf(m->model_name, sizeof(m->model_name), "%s-%uL-%ud", arch, n_layers, hidden_dim);
    }
    if (is_mla) {
        m->state_kind             = (uint32_t)KONT_STATE_MLA_LATENT;
        m->mla_kv_lora_rank       = mla_kv_lora_rank;
        m->mla_qk_nope_dim        = mla_qk_nope_dim;
        m->mla_qk_rope_dim        = mla_qk_rope_dim;
        m->mla_v_head_dim         = hidden_dim / n_heads;
        m->mla_latent_dim         = mla_kv_lora_rank + mla_qk_rope_dim;
        m->mla_sparse_topk_blocks = mla_sparse_topk;
    }
    if (is_ssm) {
        m->state_kind           = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
        m->ssm_n_heads          = ssm_n_heads;
        m->ssm_n_k_heads        = (ssm_n_k_heads > 0u) ? ssm_n_k_heads : ssm_n_heads;
        m->ssm_head_k_dim       = ssm_head_k_dim;
        m->ssm_head_v_dim       = ssm_head_v_dim;
        m->ssm_conv_kernel      = ssm_conv_kernel;
        m->ssm_q_scale_inv_sqrt = (wmf & KONT_WBT_META_EXPLICIT_SSM_QS)
            ? ((wmf & KONT_WBT_META_SSM_Q_INV_SQRT) ? 1u : 0u)
            : (is_qwen35 ? 1u : 0u);
        m->layer_kinds     = (uint8_t *)calloc(n_layers, sizeof(uint8_t));
        uint32_t n_ssm_chk = 0u;
        int sched_ok = (m->layer_kinds != NULL);
        for (uint32_t l = 0u; sched_ok && l < n_layers; ++l) {
            char c = ssm_layer_kinds_str[l];
            if (c == 'S' || c == 's') {
                m->layer_kinds[l] = (uint8_t)KONT_LAYER_DELTANET_SSM;
                n_ssm_chk++;
            } else if (c == 'A' || c == 'a') {
                m->layer_kinds[l] = (uint8_t)KONT_LAYER_ATTN_GQA;
            } else {
                sched_ok = 0;
            }
        }
        free(ssm_layer_kinds_str);
        ssm_layer_kinds_str = NULL;
        if (!sched_ok || n_ssm_chk == 0u) {
            free(ts); kont_model_destroy(m); return NULL;
        }
    }
    free(ssm_layer_kinds_str);
    if (is_moe) {
        m->n_routed_experts   = n_routed_experts;
        m->n_experts_per_tok  = n_experts_per_tok;
        m->moe_ffn_dim        = moe_ffn_dim;
        m->shared_ffn_dim     = shared_ffn_dim;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind   = moe_routing_kind;
    }

    const gguf_tensor_desc_t *td_norm = gguf_resolve_role(wb, KONT_WROLE_RMS_FINAL, KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
    const gguf_tensor_desc_t *td_out  = gguf_resolve_role(wb, KONT_WROLE_LM_HEAD,   KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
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
    const uint32_t q_hd     = mla_qk_nope_dim + mla_qk_rope_dim;
    const uint32_t ssm_nk   = kont_model_ssm_n_k_heads(m);
    const uint32_t ssm_dk   = ssm_nk * ssm_head_k_dim;
    const uint32_t ssm_dv   = ssm_n_heads * ssm_head_v_dim;
    const uint32_t ssm_dqkv = 2u * ssm_dk + ssm_dv;
    for (uint32_t l = 0; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (is_ssm && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        const uint32_t lmask = (is_ssm_layer ? KONT_WLMASK_SSM : (is_mla ? KONT_WLMASK_MLA : KONT_WLMASK_GQA))
                             | (is_moe ? KONT_WLMASK_MOE : KONT_WLMASK_DENSE_FFN);
        const uint32_t hd_l     = kont_model_layer_head_dim(m, l);
        const uint32_t q_dim_l  = kont_model_layer_q_dim(m, l);
        const uint32_t kv_dim_l = kont_model_layer_kv_dim(m, l);
        const uint32_t k_eq_v_l = kont_model_layer_k_eq_v(m, l);
        lw->rms_att = kont_alloc_aligned_f32(hidden_dim);
        lw->rms_ffn = kont_alloc_aligned_f32(hidden_dim);
        if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }

        if (!load_gguf_vec_f32(lw->rms_att, hidden_dim,
                               gguf_resolve_role(wb, KONT_WROLE_RMS_ATT, lmask, l, ts, tensor_count),
                               data_base, data_size)) { ok = 0; break; }
        if (!load_gguf_vec_f32(lw->rms_ffn, hidden_dim,
                               gguf_resolve_role(wb, KONT_WROLE_RMS_FFN, lmask, l, ts, tensor_count),
                               data_base, data_size)) { ok = 0; break; }
        const gguf_tensor_desc_t *td_pan = gguf_resolve_role(wb, KONT_WROLE_POST_ATTN_NORM, lmask, l, ts, tensor_count);
        if (td_pan) {
            lw->post_att_norm = kont_alloc_aligned_f32(hidden_dim);
            if (!lw->post_att_norm || !load_gguf_vec_f32(lw->post_att_norm, hidden_dim, td_pan, data_base, data_size)) { ok = 0; break; }
        }
        const gguf_tensor_desc_t *td_pfn = gguf_resolve_role(wb, KONT_WROLE_POST_FFN_NORM, lmask, l, ts, tensor_count);
        if (td_pfn) {
            lw->post_ffn_norm = kont_alloc_aligned_f32(hidden_dim);
            if (!lw->post_ffn_norm || !load_gguf_vec_f32(lw->post_ffn_norm, hidden_dim, td_pfn, data_base, data_size)) { ok = 0; break; }
        }
        const gguf_tensor_desc_t *td_wo = gguf_resolve_role(
            wb, is_ssm_layer ? KONT_WROLE_SSM_OUT : KONT_WROLE_ATTN_O, lmask, l, ts, tensor_count);
        if (!bind_gguf_matrix(&lw->wt_o, td_wo, hidden_dim, is_ssm_layer ? ssm_dv : (is_mla ? hidden_dim : q_dim_l), data_base, data_size)) { ok = 0; break; }
        if (l == 0u) primary_dtype = lw->wt_o.dtype;

        if (is_ssm_layer) {
            lw->ssm_conv_w = kont_alloc_aligned_f32((size_t)ssm_dqkv * ssm_conv_kernel);
            lw->ssm_a_bias = kont_alloc_aligned_f32(ssm_n_heads);
            lw->ssm_norm_w = kont_alloc_aligned_f32(ssm_head_v_dim);
            if (!lw->ssm_conv_w || !lw->ssm_a_bias || !lw->ssm_norm_w) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_ssm_qkv, gguf_resolve_role(wb, KONT_WROLE_SSM_QKV, lmask, l, ts, tensor_count), ssm_dqkv, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_ssm_z,   gguf_resolve_role(wb, KONT_WROLE_SSM_Z,   lmask, l, ts, tensor_count), ssm_dv,   hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_ssm_a,   gguf_resolve_role(wb, KONT_WROLE_SSM_A,   lmask, l, ts, tensor_count), ssm_n_heads, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_ssm_b,   gguf_resolve_role(wb, KONT_WROLE_SSM_B,   lmask, l, ts, tensor_count), ssm_n_heads, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!load_gguf_vec_f32(lw->ssm_conv_w, ssm_dqkv * ssm_conv_kernel, gguf_resolve_role(wb, KONT_WROLE_SSM_CONV1D, lmask, l, ts, tensor_count), data_base, data_size)) { ok = 0; break; }
            if (!load_gguf_vec_f32(lw->ssm_a_bias, ssm_n_heads, gguf_resolve_role(wb, KONT_WROLE_SSM_A_BIAS, lmask, l, ts, tensor_count), data_base, data_size)) { ok = 0; break; }
            const gguf_tensor_desc_t *td_as = gguf_resolve_role(wb, KONT_WROLE_SSM_A_SCALE, lmask, l, ts, tensor_count);
            if (td_as) {
                lw->ssm_a_scale = kont_alloc_aligned_f32(ssm_n_heads);
                if (!lw->ssm_a_scale || !load_gguf_vec_f32(lw->ssm_a_scale, ssm_n_heads, td_as, data_base, data_size)) { ok = 0; break; }
            }
            if (!load_gguf_vec_f32(lw->ssm_norm_w, ssm_head_v_dim, gguf_resolve_role(wb, KONT_WROLE_SSM_NORM, lmask, l, ts, tensor_count), data_base, data_size)) { ok = 0; break; }
        } else if (is_mla) {
            lw->mla_kv_norm = kont_alloc_aligned_f32(mla_kv_lora_rank);
            if (!lw->mla_kv_norm) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_mla_q,   gguf_resolve_role(wb, KONT_WROLE_MLA_Q,    lmask, l, ts, tensor_count), n_heads * q_hd,   hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_mla_dkv, gguf_resolve_role(wb, KONT_WROLE_MLA_KV_A, lmask, l, ts, tensor_count), mla_kv_lora_rank, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!load_gguf_vec_f32(lw->mla_kv_norm, mla_kv_lora_rank, gguf_resolve_role(wb, KONT_WROLE_MLA_KV_A_NORM, lmask, l, ts, tensor_count), data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_mla_kr,  gguf_resolve_role(wb, KONT_WROLE_MLA_K_ROPE, lmask, l, ts, tensor_count), mla_qk_rope_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            const gguf_tensor_desc_t *td_kb = gguf_resolve_role(wb, KONT_WROLE_MLA_K_B, lmask, l, ts, tensor_count);
            const gguf_tensor_desc_t *td_vb = gguf_resolve_role(wb, KONT_WROLE_MLA_V_B, lmask, l, ts, tensor_count);
            if (td_kb && td_vb) {
                if (!bind_gguf_matrix(&lw->wt_mla_uk, td_kb, n_heads * mla_qk_nope_dim, mla_kv_lora_rank, data_base, data_size) ||
                    !bind_gguf_matrix(&lw->wt_mla_uv, td_vb, n_heads * m->mla_v_head_dim, mla_kv_lora_rank, data_base, data_size)) {
                    ok = 0; break;
                }
            } else {
                const gguf_tensor_desc_t *td_kvb = gguf_resolve_role(wb, KONT_WROLE_MLA_KV_B_MERGED, lmask, l, ts, tensor_count);
                if (!split_merged_kv_b_tensor(&lw->wt_mla_uk, &lw->wt_mla_uv, td_kvb,
                                              n_heads, mla_qk_nope_dim, m->mla_v_head_dim,
                                              mla_kv_lora_rank, data_base, data_size)) {
                    ok = 0; break;
                }
            }
        } else {
            const gguf_tensor_desc_t *td_q = gguf_resolve_role(wb, KONT_WROLE_ATTN_Q, lmask, l, ts, tensor_count);
            uint32_t q_rows = q_dim_l;
            if ((wmf & KONT_WBT_META_FORCE_Q_GATE) ||
                (td_q && td_q->n_dims == 2u && (uint32_t)td_q->dims[1] == 2u * q_dim_l)) {
                q_rows = 2u * q_dim_l;
                m->has_attn_q_gate = 1u;
            }
            if (!bind_gguf_matrix(&lw->wt_q, td_q, q_rows, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_k, gguf_resolve_role(wb, KONT_WROLE_ATTN_K, lmask, l, ts, tensor_count), kv_dim_l, hidden_dim, data_base, data_size)) { ok = 0; break; }
            const gguf_tensor_desc_t *td_v = gguf_resolve_role(wb, KONT_WROLE_ATTN_V, lmask, l, ts, tensor_count);
            if (!k_eq_v_l || td_v) {
                if (!bind_gguf_matrix(&lw->wt_v, td_v, kv_dim_l, hidden_dim, data_base, data_size)) { ok = 0; break; }
            }

            /* Optional QKV bias */
            const gguf_tensor_desc_t *tbq = gguf_resolve_role(wb, KONT_WROLE_ATTN_BQ, lmask, l, ts, tensor_count);
            if (tbq) {
                m->has_qkv_bias = 1u;
                lw->bq = kont_alloc_aligned_f32(q_dim_l);
                lw->bk = kont_alloc_aligned_f32(kv_dim_l);
                lw->bv = kont_alloc_aligned_f32(kv_dim_l);
                const gguf_tensor_desc_t *tbk = gguf_resolve_role(wb, KONT_WROLE_ATTN_BK, lmask, l, ts, tensor_count);
                const gguf_tensor_desc_t *tbv = gguf_resolve_role(wb, KONT_WROLE_ATTN_BV, lmask, l, ts, tensor_count);
                if (!lw->bq || !lw->bk || !lw->bv ||
                    !load_gguf_vec_f32(lw->bq, q_dim_l, tbq, data_base, data_size) ||
                    !load_gguf_vec_f32(lw->bk, kv_dim_l, tbk, data_base, data_size) ||
                    ((!k_eq_v_l || tbv) && !load_gguf_vec_f32(lw->bv, kv_dim_l, tbv, data_base, data_size))) { ok = 0; break; }
            }
            /* Optional per-head QK-RMSNorm & V-RMSNorm */
            const gguf_tensor_desc_t *tqn = gguf_resolve_role(wb, KONT_WROLE_ATTN_Q_NORM, lmask, l, ts, tensor_count);
            if (tqn) {
                m->has_qk_norm = 1u;
                lw->q_norm = kont_alloc_aligned_f32(hd_l);
                lw->k_norm = kont_alloc_aligned_f32(hd_l);
                const gguf_tensor_desc_t *tkn = gguf_resolve_role(wb, KONT_WROLE_ATTN_K_NORM, lmask, l, ts, tensor_count);
                if (!lw->q_norm || !lw->k_norm ||
                    !load_gguf_vec_f32(lw->q_norm, hd_l, tqn, data_base, data_size) ||
                    !load_gguf_vec_f32(lw->k_norm, hd_l, tkn, data_base, data_size)) { ok = 0; break; }
            }
            const gguf_tensor_desc_t *tvn = gguf_resolve_role(wb, KONT_WROLE_ATTN_V_NORM, lmask, l, ts, tensor_count);
            if (tvn) {
                m->has_qk_norm = 1u;
                lw->v_norm = kont_alloc_aligned_f32(hd_l);
                if (!lw->v_norm || !load_gguf_vec_f32(lw->v_norm, hd_l, tvn, data_base, data_size)) { ok = 0; break; }
            }
        }

        if (is_moe) {
            if (!bind_gguf_matrix(&lw->wt_moe_router, gguf_resolve_role(wb, KONT_WROLE_MOE_ROUTER, lmask, l, ts, tensor_count), n_routed_experts, hidden_dim, data_base, data_size)) { ok = 0; break; }
            const gguf_tensor_desc_t *tbias = gguf_resolve_role(wb, KONT_WROLE_MOE_ROUTER_BIAS, lmask, l, ts, tensor_count);
            if (tbias) {
                lw->moe_router_bias = kont_alloc_aligned_f32(n_routed_experts);
                if (!lw->moe_router_bias ||
                    !load_gguf_vec_f32(lw->moe_router_bias, n_routed_experts, tbias, data_base, data_size)) { ok = 0; break; }
            }
            const gguf_tensor_desc_t *td_mg = gguf_resolve_role(wb, KONT_WROLE_MOE_GATE, lmask, l, ts, tensor_count);
            const gguf_tensor_desc_t *td_mu = gguf_resolve_role(wb, KONT_WROLE_MOE_UP,   lmask, l, ts, tensor_count);
            if (td_mg && td_mu) {
                if (!bind_gguf_expert_tensor(&lw->wt_moe_gate, td_mg, n_routed_experts, moe_ffn_dim, hidden_dim, data_base, data_size) ||
                    !bind_gguf_expert_tensor(&lw->wt_moe_up,   td_mu, n_routed_experts, moe_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            } else {
                const gguf_tensor_desc_t *td_mgu = gguf_resolve_role(wb, KONT_WROLE_MOE_GATE_UP, lmask, l, ts, tensor_count);
                uint32_t two_f = 0u, tot_f = 0u;
                if (!td_mgu || !kont_mul_u32_checked(2u, moe_ffn_dim, &two_f) ||
                    !kont_mul_u32_checked(n_routed_experts, two_f, &tot_f) ||
                    !split_merged_kv_b_tensor(&lw->wt_moe_gate, &lw->wt_moe_up, td_mgu,
                                              n_routed_experts, moe_ffn_dim, moe_ffn_dim, hidden_dim,
                                              data_base, data_size)) { ok = 0; break; }
            }
            if (!bind_gguf_expert_tensor(&lw->wt_moe_down, gguf_resolve_role(wb, KONT_WROLE_MOE_DOWN, lmask, l, ts, tensor_count), n_routed_experts, hidden_dim, moe_ffn_dim, data_base, data_size)) { ok = 0; break; }
            if (shared_ffn_dim > 0u) {
                if (!bind_gguf_matrix(&lw->wt_moe_sh_gate, gguf_resolve_role(wb, KONT_WROLE_MOE_SH_GATE, lmask, l, ts, tensor_count), shared_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
                if (!bind_gguf_matrix(&lw->wt_moe_sh_up,   gguf_resolve_role(wb, KONT_WROLE_MOE_SH_UP,   lmask, l, ts, tensor_count), shared_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
                if (!bind_gguf_matrix(&lw->wt_moe_sh_down, gguf_resolve_role(wb, KONT_WROLE_MOE_SH_DOWN, lmask, l, ts, tensor_count), hidden_dim, shared_ffn_dim, data_base, data_size)) { ok = 0; break; }
            }
        } else {
            if (!bind_gguf_matrix(&lw->wt_gate, gguf_resolve_role(wb, KONT_WROLE_FFN_GATE, lmask, l, ts, tensor_count), ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_up,   gguf_resolve_role(wb, KONT_WROLE_FFN_UP,   lmask, l, ts, tensor_count), ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            if (!bind_gguf_matrix(&lw->wt_down, gguf_resolve_role(wb, KONT_WROLE_FFN_DOWN, lmask, l, ts, tensor_count), hidden_dim, ffn_dim, data_base, data_size)) { ok = 0; break; }
        }
    }

    m->weight_dtype = (uint32_t)primary_dtype;
    if (ok && hadamard_meta.block_size > 0u) {
        ok = gguf_install_prism_hadamard(m, &hadamard_meta);
        if (ok && is_ssm && m->layers[0].wt_ssm_a.dtype == KONT_DTYPE_F32) {
            m->hadamard_skip_ssm_ab = 1u;
        }
    }
    gguf_prism_meta_free(&hadamard_meta);
    if (ok) {
        /* Optional zero-copy MTP head detection via weight-binding table.
         * Leaves `m->mtp_head == NULL` cleanly when checkpoint carries no MTP tensors. */
        const gguf_tensor_desc_t *td_mtp_fc = gguf_resolve_role(wb, KONT_WROLE_MTP_FC, KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
        if (td_mtp_fc) {
            struct kont_mtp_head *mh = (struct kont_mtp_head *)calloc(1, sizeof(struct kont_mtp_head));
            if (mh) {
                mh->n_mtp_layers = 1u;
                mh->hidden_dim   = hidden_dim;
                const gguf_tensor_desc_t *td_ne = gguf_resolve_role(wb, KONT_WROLE_MTP_NORM_EMB,   KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
                const gguf_tensor_desc_t *td_nh = gguf_resolve_role(wb, KONT_WROLE_MTP_NORM_HID,   KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
                const gguf_tensor_desc_t *td_nf = gguf_resolve_role(wb, KONT_WROLE_MTP_NORM_FINAL, KONT_WLMASK_GLOBAL, 0u, ts, tensor_count);
                int mtp_ok = bind_gguf_matrix(&mh->wt_fc, td_mtp_fc, hidden_dim, 2u * hidden_dim, data_base, data_size);
                if (mtp_ok && td_ne) {
                    mh->pre_fc_norm_emb = kont_alloc_aligned_f32(hidden_dim);
                    mtp_ok = (mh->pre_fc_norm_emb && load_gguf_vec_f32(mh->pre_fc_norm_emb, hidden_dim, td_ne, data_base, data_size));
                }
                if (mtp_ok && td_nh) {
                    mh->pre_fc_norm_hid = kont_alloc_aligned_f32(hidden_dim);
                    mtp_ok = (mh->pre_fc_norm_hid && load_gguf_vec_f32(mh->pre_fc_norm_hid, hidden_dim, td_nh, data_base, data_size));
                }
                if (mtp_ok && td_nf) {
                    mh->final_norm = kont_alloc_aligned_f32(hidden_dim);
                    mtp_ok = (mh->final_norm && load_gguf_vec_f32(mh->final_norm, hidden_dim, td_nf, data_base, data_size));
                }
                if (mtp_ok) m->mtp_head = mh;
                else kont_mtp_head_destroy(mh);
            }
        }
    }
    if (ok && is_ssm && !kont_hybrid_ssm_recompute_slab_layout(m)) {
        ok = 0;
    }
    if (ok && !is_ssm && !is_mla && m->global_head_dim > 0u &&
        !kont_model_recompute_gqa_slab_layout(m)) {
        ok = 0;
    }
    free(ts);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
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

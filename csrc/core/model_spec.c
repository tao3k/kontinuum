/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Declarative `ModelSpec` Graph IR Compiler (`csrc/core/model_spec.c`).
 * Mirrors `dev/proofs/lean/ModelSpecDecoupling.lean` & `model_spec_and_provider.qnt`.
 */

#include "kont_model_spec.h"
#include "kont_internal.h"

#include <stdio.h>
#include <string.h>

static uint64_t fnv64_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)v;
    h *= 1099511628211ULL;
    return h;
}

const char *kont_model_spec_attn_name(kont_attn_topology_t kind) {
    switch (kind) {
        case KONT_ATTN_GQA:                 return "gqa";
        case KONT_ATTN_GQA_QKNORM:          return "gqa+qknorm";
        case KONT_ATTN_MLA_LATENT:          return "mla-latent";
        case KONT_ATTN_MLA_SPARSE_DSA:      return "mla-sparse-dsa";
        case KONT_ATTN_HYBRID_DELTANET_SSM: return "hybrid-deltanet-ssm";
        default:                            return "unknown";
    }
}

const char *kont_model_spec_ffn_name(kont_ffn_topology_t kind) {
    switch (kind) {
        case KONT_FFN_DENSE_SWIGLU: return "dense-swiglu";
        case KONT_FFN_SPARSE_MOE:   return "sparse-moe";
        default:                    return "unknown";
    }
}

uint64_t kont_model_spec_digest_fnv64(const kont_model_spec_t *spec) {
    if (!spec) return 0ULL;
    /* Structural topology digest strictly independent of arch_name / model_name! */
    uint64_t h = 14695981039346656037ULL;
    h = fnv64_mix_u32(h, (uint32_t)spec->attn_kind);
    h = fnv64_mix_u32(h, (uint32_t)spec->ffn_kind);
    h = fnv64_mix_u32(h, (uint32_t)spec->norm_kind);
    h = fnv64_mix_u32(h, (uint32_t)spec->rope_kind);
    h = fnv64_mix_u32(h, spec->state_kind);
    h = fnv64_mix_u32(h, (uint32_t)spec->weight_dtype);
    h = fnv64_mix_u32(h, (uint32_t)spec->kv_dtype);
    h = fnv64_mix_u32(h, spec->n_layers);
    h = fnv64_mix_u32(h, spec->hidden_dim);
    h = fnv64_mix_u32(h, spec->n_heads);
    h = fnv64_mix_u32(h, spec->n_kv_heads);
    h = fnv64_mix_u32(h, spec->head_dim);
    h = fnv64_mix_u32(h, spec->ffn_dim);
    h = fnv64_mix_u32(h, spec->tokens_per_block);
    h = fnv64_mix_u32(h, spec->mla_latent_dim);
    h = fnv64_mix_u32(h, spec->mla_sparse_topk_blocks);
    if (spec->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM) {
        h = fnv64_mix_u32(h, spec->ssm_n_heads);
        h = fnv64_mix_u32(h, spec->ssm_head_k_dim);
        h = fnv64_mix_u32(h, spec->ssm_head_v_dim);
        h = fnv64_mix_u32(h, spec->ssm_conv_kernel);
        h = fnv64_mix_u32(h, (uint32_t)(spec->ssm_schedule_fnv64 & 0xFFFFFFFFULL));
        h = fnv64_mix_u32(h, (uint32_t)(spec->ssm_schedule_fnv64 >> 32));
    }
    h = fnv64_mix_u32(h, spec->n_routed_experts);
    h = fnv64_mix_u32(h, spec->n_experts_per_tok);
    h = fnv64_mix_u32(h, spec->has_qkv_bias);
    h = fnv64_mix_u32(h, spec->has_qk_norm);
    h = fnv64_mix_u32(h, spec->layer_op_count);
    for (uint32_t i = 0u; i < spec->layer_op_count && i < KONT_MODEL_SPEC_MAX_LAYER_OPS; ++i) {
        h = fnv64_mix_u32(h, (uint32_t)spec->layer_ops[i]);
    }
    return h;
}

int32_t kont_model_spec_derive(const kont_model_t *m, kont_model_spec_t *out) {
    if (!m || !out) return 0;
    memset(out, 0, sizeof(*out));

    if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        out->attn_kind = KONT_ATTN_HYBRID_DELTANET_SSM;
    } else if (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT) {
        out->attn_kind = (m->mla_sparse_topk_blocks >= 2u)
                         ? KONT_ATTN_MLA_SPARSE_DSA
                         : KONT_ATTN_MLA_LATENT;
    } else {
        out->attn_kind = m->has_qk_norm ? KONT_ATTN_GQA_QKNORM : KONT_ATTN_GQA;
    }
    out->ffn_kind               = (m->n_routed_experts > 0u) ? KONT_FFN_SPARSE_MOE : KONT_FFN_DENSE_SWIGLU;
    out->norm_kind              = KONT_NORM_RMS;
    out->rope_kind              = m->rope_neox ? KONT_ROPE_NEOX : KONT_ROPE_INTERLEAVED;
    out->state_kind             = m->state_kind;
    out->weight_dtype           = (kont_dtype_t)m->weight_dtype;
    out->kv_dtype               = (kont_dtype_t)kont_model_kv_dtype(m);
    out->n_layers               = m->n_layers;
    out->hidden_dim             = m->hidden_dim;
    out->n_heads                = m->n_heads;
    out->n_kv_heads             = m->n_kv_heads;
    out->head_dim               = m->head_dim;
    out->ffn_dim                = m->ffn_dim;
    out->vocab_size             = m->vocab_size;
    out->tokens_per_block       = m->tokens_per_block;
    out->kv_block_bytes         = kont_model_kv_block_bytes(m);
    out->mla_latent_dim         = m->mla_latent_dim;
    out->mla_sparse_topk_blocks = m->mla_sparse_topk_blocks;
    out->ssm_n_heads            = m->ssm_n_heads;
    out->ssm_head_k_dim         = m->ssm_head_k_dim;
    out->ssm_head_v_dim         = m->ssm_head_v_dim;
    out->ssm_conv_kernel        = m->ssm_conv_kernel;
    if (out->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM) {
        uint64_t sh = 14695981039346656037ULL;
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            uint32_t lk = (m->layer_kinds != NULL) ? (uint32_t)m->layer_kinds[l] : (uint32_t)KONT_LAYER_ATTN_GQA;
            sh = fnv64_mix_u32(sh, lk);
        }
        out->ssm_schedule_fnv64 = sh;
    }
    out->n_routed_experts       = m->n_routed_experts;
    out->n_experts_per_tok      = m->n_experts_per_tok;
    out->has_qkv_bias           = m->has_qkv_bias;
    out->has_qk_norm            = m->has_qk_norm;

    /* Compile canonical per-layer dataflow op schedule matching `ModelSpecDecoupling.lean`. */
    uint32_t n = 0u;
    out->layer_ops[n++] = KONT_GRAPH_OP_RMSNORM_ATT;
    if (out->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM) {
        out->layer_ops[n++] = KONT_GRAPH_OP_SSM_DELTANET;
        out->layer_ops[n++] = KONT_GRAPH_OP_O_PROJ;
    } else if (out->attn_kind == KONT_ATTN_MLA_LATENT || out->attn_kind == KONT_ATTN_MLA_SPARSE_DSA) {
        out->layer_ops[n++] = KONT_GRAPH_OP_MLA_LATENT_PROJ;
        out->layer_ops[n++] = (out->attn_kind == KONT_ATTN_MLA_SPARSE_DSA)
                              ? KONT_GRAPH_OP_MLA_SPARSE_DSA
                              : KONT_GRAPH_OP_MLA_DENSE_ATTN;
        out->layer_ops[n++] = KONT_GRAPH_OP_O_PROJ;
    } else {
        out->layer_ops[n++] = KONT_GRAPH_OP_QKV_PROJ;
        if (out->attn_kind == KONT_ATTN_GQA_QKNORM) {
            out->layer_ops[n++] = KONT_GRAPH_OP_QK_NORM;
        }
        out->layer_ops[n++] = KONT_GRAPH_OP_ROPE_SCATTER;
        out->layer_ops[n++] = KONT_GRAPH_OP_GQA_ATTN;
        out->layer_ops[n++] = KONT_GRAPH_OP_O_PROJ;
    }
    out->layer_ops[n++] = KONT_GRAPH_OP_RESIDUAL_RMS_FFN;
    out->layer_ops[n++] = (out->ffn_kind == KONT_FFN_SPARSE_MOE)
                          ? KONT_GRAPH_OP_SPARSE_MOE_FFN
                          : KONT_GRAPH_OP_DENSE_SWIGLU_FFN;
    out->layer_ops[n++] = KONT_GRAPH_OP_RESIDUAL_ADD;
    out->layer_op_count = n;
    out->topology_digest_fnv64 = kont_model_spec_digest_fnv64(out);
    return 1;
}

int32_t kont_model_spec_apply_dag(kont_model_spec_t *spec, const kont_dag_desc_t *dag) {
    if (!spec) return 0;
    if (!dag) return 1;
    /* ADR-0051: Scheme controls whether GQA QKV runs as 1 fused op (`QKV_PROJ`)
     * or 3 explicit split ops (`Q_PROJ`, `K_PROJ`, `V_PROJ`) on BOTH CPU & Metal. */
    if ((dag->flags & KONT_DAG_METAL_FUSED_QKV) != 0u) return 1;
    kont_graph_op_kind_t next_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    uint32_t out_n = 0u;
    int changed = 0;
    for (uint32_t i = 0u; i < spec->layer_op_count; ++i) {
        if (spec->layer_ops[i] == KONT_GRAPH_OP_QKV_PROJ) {
            if (out_n + 3u > KONT_MODEL_SPEC_MAX_LAYER_OPS) return 0;
            next_ops[out_n++] = KONT_GRAPH_OP_Q_PROJ;
            next_ops[out_n++] = KONT_GRAPH_OP_K_PROJ;
            next_ops[out_n++] = KONT_GRAPH_OP_V_PROJ;
            changed = 1;
        } else {
            if (out_n + 1u > KONT_MODEL_SPEC_MAX_LAYER_OPS) return 0;
            next_ops[out_n++] = spec->layer_ops[i];
        }
    }
    if (changed) {
        for (uint32_t i = 0u; i < out_n; ++i) spec->layer_ops[i] = next_ops[i];
        spec->layer_op_count = out_n;
        spec->topology_digest_fnv64 = kont_model_spec_digest_fnv64(spec);
    }
    return 1;
}

uint32_t kont_batch_last_layer_op_count(const kont_batch_ctx_t *bc) {
    return bc ? bc->last_layer_op_count : 0u;
}

uint64_t kont_batch_spec_op_dispatches(const kont_batch_ctx_t *bc) {
    return bc ? bc->spec_op_dispatches : 0ULL;
}

uint64_t kont_batch_last_spec_topology_digest(const kont_batch_ctx_t *bc) {
    return bc ? bc->last_spec_topology_digest : 0ULL;
}

int32_t kont_model_spec_attn_kind(const kont_model_t *m) {
    kont_model_spec_t sp;
    if (!kont_model_spec_derive(m, &sp)) return -1;
    return (int32_t)sp.attn_kind;
}

int32_t kont_model_spec_ffn_kind(const kont_model_t *m) {
    kont_model_spec_t sp;
    if (!kont_model_spec_derive(m, &sp)) return -1;
    return (int32_t)sp.ffn_kind;
}

uint32_t kont_model_spec_layer_op_count(const kont_model_t *m) {
    kont_model_spec_t sp;
    if (!kont_model_spec_derive(m, &sp)) return 0u;
    return sp.layer_op_count;
}

uint64_t kont_model_spec_model_digest(const kont_model_t *m) {
    kont_model_spec_t sp;
    if (!kont_model_spec_derive(m, &sp)) return 0ULL;
    return sp.topology_digest_fnv64;
}

const char *kont_model_spec_model_summary(const kont_model_t *m) {
    static _Thread_local char s_buf[160];
    kont_model_spec_t sp;
    if (!kont_model_spec_derive(m, &sp)) return "invalid";
    snprintf(s_buf, sizeof(s_buf), "%s|%s|%s|ops=%u|kv=%uB",
             kont_model_spec_attn_name(sp.attn_kind),
             kont_model_spec_ffn_name(sp.ffn_kind),
             sp.rope_kind == KONT_ROPE_NEOX ? "neox" : "interleaved",
             sp.layer_op_count,
             sp.kv_block_bytes);
    return s_buf;
}

int32_t kont_model_spec_self_test(void) {
    /* 1. Dense GQA model + rename invariance proof. */
    kont_model_t *gqa = kont_model_create(2u, 64u, 4u, 2u, 128u, 256u, 16u, 42ULL);
    if (!gqa) return 0;
    kont_model_spec_t sp1, sp2;
    if (!kont_model_spec_derive(gqa, &sp1)) { kont_model_destroy(gqa); return 0; }
    snprintf(gqa->arch_name, sizeof(gqa->arch_name), "renamed-opaque");
    snprintf(gqa->model_name, sizeof(gqa->model_name), "sha256-9f2a77");
    if (!kont_model_spec_derive(gqa, &sp2)) { kont_model_destroy(gqa); return 0; }
    int ok = (sp1.attn_kind == KONT_ATTN_GQA) &&
             (sp1.ffn_kind == KONT_FFN_DENSE_SWIGLU) &&
             (sp1.layer_op_count == 8u) &&
             (sp1.kv_block_bytes > 0u) &&
             (sp1.topology_digest_fnv64 == sp2.topology_digest_fnv64) &&
             (sp1.layer_op_count == sp2.layer_op_count) &&
             (memcmp(sp1.layer_ops, sp2.layer_ops, sizeof(sp1.layer_ops)) == 0);

    /* 2. QK-Norm adds exactly 1 op (8 -> 9) and updates topology digest cleanly. */
    gqa->has_qk_norm = 1u;
    kont_model_spec_t sp_qk;
    if (!kont_model_spec_derive(gqa, &sp_qk)) ok = 0;
    if (ok && (sp_qk.attn_kind != KONT_ATTN_GQA_QKNORM || sp_qk.layer_op_count != 9u ||
               sp_qk.topology_digest_fnv64 == sp1.topology_digest_fnv64)) ok = 0;
    kont_model_destroy(gqa);

    /* 3. DeepSeek MLA + DSA Sparse-MLA + Sparse MoE topology. */
    kont_model_t *mla = kont_model_create_mla_moe(
        2u, 64u, 4u, 16u, 8u, 8u, 4u, 2u, 64u, 64u, 256u, 16u, 99ULL);
    if (!mla) return 0;
    kont_model_spec_t sp_mla, sp_dsa;
    if (!kont_model_spec_derive(mla, &sp_mla)) ok = 0;
    if (ok && (sp_mla.attn_kind != KONT_ATTN_MLA_LATENT ||
               sp_mla.ffn_kind != KONT_FFN_SPARSE_MOE ||
               sp_mla.layer_op_count != 7u ||
               sp_mla.kv_block_bytes == 0u)) ok = 0;
    kont_model_set_mla_sparse_topk_blocks(mla, 4u);
    if (!kont_model_spec_derive(mla, &sp_dsa)) ok = 0;
    if (ok && (sp_dsa.attn_kind != KONT_ATTN_MLA_SPARSE_DSA ||
               sp_dsa.layer_op_count != 7u ||
               sp_dsa.topology_digest_fnv64 == sp_mla.topology_digest_fnv64)) ok = 0;
    kont_model_destroy(mla);

    /* 4. GQA + QK-Norm + Sparse MoE orthogonal composition. */
    kont_model_t *gqa_moe = kont_model_create_gqa_moe(
        2u, 64u, 4u, 2u, 1u, 4u, 2u, 64u, 32u, 256u, 16u, 101ULL);
    if (!gqa_moe) return 0;
    kont_model_spec_t sp_gm;
    if (!kont_model_spec_derive(gqa_moe, &sp_gm)) ok = 0;
    if (ok && (sp_gm.attn_kind != KONT_ATTN_GQA_QKNORM ||
               sp_gm.ffn_kind != KONT_FFN_SPARSE_MOE ||
               sp_gm.layer_op_count != 9u)) ok = 0;
    kont_model_destroy(gqa_moe);

    /* 5. Hybrid Gated DeltaNet SSM + GQA + Sparse MoE rename invariance (ADR-0025). */
    kont_model_t *ssm = kont_model_create_hybrid_ssm(
        4u, 64u, 4u, 2u, 1u, 4u, 16u, 16u, 4u, "SSSA", 4u, 2u, 64u, 32u, 256u, 16u, 137ULL);
    if (!ssm) return 0;
    kont_model_spec_t sp_s1, sp_s2;
    if (!kont_model_spec_derive(ssm, &sp_s1)) ok = 0;
    snprintf(ssm->arch_name, sizeof(ssm->arch_name), "opaque-ssm-renamed");
    snprintf(ssm->model_name, sizeof(ssm->model_name), "sha256-hybrid-0024");
    if (!kont_model_spec_derive(ssm, &sp_s2)) ok = 0;
    if (ok && (sp_s1.attn_kind != KONT_ATTN_HYBRID_DELTANET_SSM ||
               sp_s1.ffn_kind != KONT_FFN_SPARSE_MOE ||
               sp_s1.layer_op_count != 6u ||
               sp_s1.kv_block_bytes == 0u ||
               sp_s1.topology_digest_fnv64 != sp_s2.topology_digest_fnv64 ||
               memcmp(sp_s1.layer_ops, sp_s2.layer_ops, sizeof(sp_s1.layer_ops)) != 0)) ok = 0;
    kont_model_destroy(ssm);

    return ok ? 1 : 0;
}

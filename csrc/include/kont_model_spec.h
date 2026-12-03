/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Declarative `ModelSpec` Graph IR (`csrc/include/kont_model_spec.h`).
 *
 * Derives a canonical per-layer execution graph (`kont_layer_graph_t`) strictly
 * from loaded weight/tensor geometry (`kont_model_t`), with ZERO hardcoded
 * model-family string branches in dispatch (`ModelSpecDecoupling.lean`).
 */

#ifndef KONT_MODEL_SPEC_H
#define KONT_MODEL_SPEC_H

#include "kont_tensor.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_ATTN_GQA                 = 0,
    KONT_ATTN_GQA_QKNORM          = 1,
    KONT_ATTN_MLA_LATENT          = 2,
    KONT_ATTN_MLA_SPARSE_DSA      = 3,
    KONT_ATTN_HYBRID_DELTANET_SSM = 4
} kont_attn_topology_t;

typedef enum {
    KONT_FFN_DENSE_SWIGLU = 0,
    KONT_FFN_SPARSE_MOE   = 1
} kont_ffn_topology_t;

typedef enum {
    KONT_NORM_RMS = 0
} kont_norm_kind_t;

typedef enum {
    KONT_ROPE_INTERLEAVED = 0,
    KONT_ROPE_NEOX        = 1
} kont_rope_kind_t;

typedef enum {
    KONT_GRAPH_OP_RMSNORM_ATT       = 0,
    KONT_GRAPH_OP_QKV_PROJ          = 1,
    KONT_GRAPH_OP_QK_NORM           = 2,
    KONT_GRAPH_OP_ROPE_SCATTER      = 3,
    KONT_GRAPH_OP_GQA_ATTN          = 4,
    KONT_GRAPH_OP_MLA_LATENT_PROJ   = 5,
    KONT_GRAPH_OP_MLA_DENSE_ATTN    = 6,
    KONT_GRAPH_OP_MLA_SPARSE_DSA    = 7,
    KONT_GRAPH_OP_O_PROJ            = 8,
    KONT_GRAPH_OP_RESIDUAL_RMS_FFN  = 9,
    KONT_GRAPH_OP_DENSE_SWIGLU_FFN  = 10,
    KONT_GRAPH_OP_SPARSE_MOE_FFN    = 11,
    KONT_GRAPH_OP_RESIDUAL_ADD      = 12,
    KONT_GRAPH_OP_SSM_DELTANET      = 13,
    KONT_GRAPH_OP_Q_PROJ            = 14,
    KONT_GRAPH_OP_K_PROJ            = 15,
    KONT_GRAPH_OP_V_PROJ            = 16
} kont_graph_op_kind_t;

#define KONT_MODEL_SPEC_MAX_LAYER_OPS 16u

typedef struct {
    kont_attn_topology_t attn_kind;
    kont_ffn_topology_t  ffn_kind;
    kont_norm_kind_t     norm_kind;
    kont_rope_kind_t     rope_kind;
    uint32_t             state_kind;
    kont_dtype_t         weight_dtype;
    kont_dtype_t         kv_dtype;
    uint32_t             n_layers;
    uint32_t             hidden_dim;
    uint32_t             n_heads;
    uint32_t             n_kv_heads;
    uint32_t             head_dim;
    uint32_t             ffn_dim;
    uint32_t             vocab_size;
    uint32_t             tokens_per_block;
    uint32_t             kv_block_bytes;
    uint32_t             mla_latent_dim;
    uint32_t             mla_sparse_topk_blocks;
    uint32_t             ssm_n_heads;
    uint32_t             ssm_head_k_dim;
    uint32_t             ssm_head_v_dim;
    uint32_t             ssm_conv_kernel;
    uint64_t             ssm_schedule_fnv64;
    uint32_t             n_routed_experts;
    uint32_t             n_experts_per_tok;
    uint32_t             has_qkv_bias;
    uint32_t             has_qk_norm;
    uint32_t             layer_op_count;
    kont_graph_op_kind_t layer_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    uint64_t             topology_digest_fnv64;
} kont_model_spec_t;

/* Derive declarative ModelSpec + canonical layer op schedule from loaded model.
 * Returns 1 on success, 0 on invalid model/out pointer. */
struct kont_dag_desc;
int32_t     kont_model_spec_derive(const kont_model_t *m, kont_model_spec_t *out);
/* Apply Scheme-lowered Compute DAG fusion decisions to `spec->layer_ops[]`
 * (ADR-0051: splits `KONT_GRAPH_OP_QKV_PROJ` -> `[Q_PROJ, K_PROJ, V_PROJ]`
 * when `KONT_DAG_METAL_FUSED_QKV` is cleared by Scheme). */
int32_t     kont_model_spec_apply_dag(kont_model_spec_t *spec, const struct kont_dag_desc *dag);
const char *kont_model_spec_attn_name(kont_attn_topology_t kind);
const char *kont_model_spec_ffn_name(kont_ffn_topology_t kind);
uint64_t    kont_model_spec_digest_fnv64(const kont_model_spec_t *spec);

/* Concise FFI query helpers on `kont_model_t*`. */
int32_t     kont_model_spec_attn_kind(const kont_model_t *m);
int32_t     kont_model_spec_ffn_kind(const kont_model_t *m);
uint32_t    kont_model_spec_layer_op_count(const kont_model_t *m);
uint64_t    kont_model_spec_model_digest(const kont_model_t *m);
const char *kont_model_spec_model_summary(const kont_model_t *m);

/* Native C11 self-test proving Dense GQA, QK-Norm, GQA+MoE, DeepSeek MLA + DSA
 * compile deterministically with exact family-name invariance. */
int32_t     kont_model_spec_self_test(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_MODEL_SPEC_H */

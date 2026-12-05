/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Declarative Weight Binding Table ABI
 * (`csrc/include/kont_weight_binding.h`):
 *   Single stable C11 wire contract lowered from Kontinuum's Scheme POO
 *   Model Profiles (`models/profile/binding-core.ss`, `models/profile/objects.ss`).
 *
 *   Mirrors `dev/proofs/lean/ProfileDrivenModelKernelFramework.lean` Theorems 1 & 6
 *   and `dev/proofs/quint/profile-driven-model-kernel-framework`:
 *     - Family-name & model-name invariance of compiled weight-binding digests.
 *     - Closed layout-transform vocabulary (9 pure transforms).
 *     - Fail-closed pattern safety (zero format-string UB, zero path traversal,
 *       bounded `%u` substitution verified by CBMC `weight-binding-table-c11`).
 *     - Lock-free double-buffered atomic active table installation.
 */

#ifndef KONT_WEIGHT_BINDING_H
#define KONT_WEIGHT_BINDING_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_WBT_MAGIC           0x4B574254u /* "KWBT" */
#define KONT_WBT_VERSION         1u
#define KONT_WBT_MAX_ENTRIES     128u
#define KONT_WBT_PAT_MAX         96u
#define KONT_WBT_WIRE_ENTRY_SIZE 200u /* 8B header + 96B gguf_pat + 96B st_pat */

/* Model-profile metadata default policy flags (replaces C `strcmp(arch, ...)`). */
#define KONT_WBT_META_ROPE_NEOX       (1u << 0)
#define KONT_WBT_META_SSM_Q_INV_SQRT  (1u << 1)
#define KONT_WBT_META_FORCE_Q_GATE    (1u << 2)
#define KONT_WBT_META_EXPLICIT_ROPE   (1u << 3)
#define KONT_WBT_META_EXPLICIT_SSM_QS (1u << 4)
#define KONT_WBT_META_FFN_GEGLU       (1u << 5)
#define KONT_WBT_META_ATTN_K_EQ_V     (1u << 6)
#define KONT_WBT_META_EMBED_SQRT_H    (1u << 7)

/* Canonical closed weight-role vocabulary covering all `kont_model_t` slots. */
typedef enum {
    /* Global tensors */
    KONT_WROLE_TOK_EMBED       = 0u,
    KONT_WROLE_RMS_FINAL       = 1u,
    KONT_WROLE_LM_HEAD         = 2u,
    KONT_WROLE_MTP_FC          = 3u,
    KONT_WROLE_MTP_NORM_EMB    = 4u,
    KONT_WROLE_MTP_NORM_HID    = 5u,
    KONT_WROLE_MTP_NORM_FINAL  = 6u,
    /* Common layer norms & output projection */
    KONT_WROLE_RMS_ATT         = 7u,
    KONT_WROLE_RMS_FFN         = 8u,
    KONT_WROLE_ATTN_O          = 9u,
    /* GQA attention + optional QKV bias & QK-RMSNorm */
    KONT_WROLE_ATTN_Q          = 10u,
    KONT_WROLE_ATTN_K          = 11u,
    KONT_WROLE_ATTN_V          = 12u,
    KONT_WROLE_ATTN_BQ         = 13u,
    KONT_WROLE_ATTN_BK         = 14u,
    KONT_WROLE_ATTN_BV         = 15u,
    KONT_WROLE_ATTN_Q_NORM     = 16u,
    KONT_WROLE_ATTN_K_NORM     = 17u,
    /* MLA / DSA latent attention */
    KONT_WROLE_MLA_Q           = 18u,
    KONT_WROLE_MLA_KV_A        = 19u,
    KONT_WROLE_MLA_KV_A_NORM   = 20u,
    KONT_WROLE_MLA_K_ROPE      = 21u,
    KONT_WROLE_MLA_K_B         = 22u,
    KONT_WROLE_MLA_V_B         = 23u,
    KONT_WROLE_MLA_KV_B_MERGED = 24u,
    KONT_WROLE_MLA_KV_A_MERGED = 25u,
    /* Hybrid Gated DeltaNet SSM */
    KONT_WROLE_SSM_OUT         = 26u,
    KONT_WROLE_SSM_QKV         = 27u,
    KONT_WROLE_SSM_Q           = 28u,
    KONT_WROLE_SSM_K           = 29u,
    KONT_WROLE_SSM_V           = 30u,
    KONT_WROLE_SSM_Z           = 31u,
    KONT_WROLE_SSM_A           = 32u,
    KONT_WROLE_SSM_B           = 33u,
    KONT_WROLE_SSM_CONV1D      = 34u,
    KONT_WROLE_SSM_A_BIAS      = 35u,
    KONT_WROLE_SSM_A_SCALE     = 36u,
    KONT_WROLE_SSM_NORM        = 37u,
    /* Dense SwiGLU FFN */
    KONT_WROLE_FFN_GATE        = 38u,
    KONT_WROLE_FFN_UP          = 39u,
    KONT_WROLE_FFN_DOWN        = 40u,
    /* Sparse MoE FFN */
    KONT_WROLE_MOE_ROUTER      = 41u,
    KONT_WROLE_MOE_ROUTER_BIAS = 42u,
    KONT_WROLE_MOE_GATE        = 43u,
    KONT_WROLE_MOE_UP          = 44u,
    KONT_WROLE_MOE_DOWN        = 45u,
    KONT_WROLE_MOE_SH_GATE     = 46u,
    KONT_WROLE_MOE_SH_UP       = 47u,
    KONT_WROLE_MOE_SH_DOWN     = 48u,
    /* 4-stream Hyper-Connections (HC) residual mixers */
    KONT_WROLE_HC_ATTN_NORM    = 49u,
    KONT_WROLE_HC_ATTN_DOWN    = 50u,
    KONT_WROLE_HC_ATTN_UP      = 51u,
    KONT_WROLE_HC_ATTN_INJECT  = 52u,
    KONT_WROLE_HC_MLP_NORM     = 53u,
    KONT_WROLE_HC_MLP_DOWN     = 54u,
    KONT_WROLE_HC_MLP_UP       = 55u,
    KONT_WROLE_HC_MLP_INJECT   = 56u,
    KONT_WROLE_HC_FINAL_NORM   = 57u,
    KONT_WROLE_HC_FINAL_DOWN   = 58u,
    KONT_WROLE_HC_FINAL_UP     = 59u,
    /* Query-Sparse Attention (QSA) 4-token compressed-key indexer */
    KONT_WROLE_QSA_INDEX_QK    = 60u,
    KONT_WROLE_QSA_INDEX_Q_LN  = 61u,
    KONT_WROLE_QSA_INDEX_K_LN  = 62u,
    /* Per-Layer Embedding (PLE) n-gram strata & projection */
    KONT_WROLE_PLE_TABLE       = 63u,
    KONT_WROLE_PLE_PROJ        = 64u,
    /* Gated MoE shared-expert scalar gate */
    KONT_WROLE_MOE_SH_GATE_SC  = 65u,
    /* Optional 4-RMSNorm sandwich & per-head V-RMSNorm */
    KONT_WROLE_POST_ATTN_NORM  = 66u,
    KONT_WROLE_POST_FFN_NORM   = 67u,
    KONT_WROLE_ATTN_V_NORM     = 68u,
    /* Fused 3D stacked MoE gate+up projection */
    KONT_WROLE_MOE_GATE_UP     = 69u,
    KONT_WROLE_COUNT           = 70u
} kont_weight_role_id_t;

/* Layer applicability filter attached to each binding entry. */
typedef enum {
    KONT_WFILTER_GLOBAL         = 0u,
    KONT_WFILTER_ALL_LAYERS     = 1u,
    KONT_WFILTER_GQA_ONLY       = 2u,
    KONT_WFILTER_MLA_ONLY       = 3u,
    KONT_WFILTER_SSM_ONLY       = 4u,
    KONT_WFILTER_MOE_ONLY       = 5u,
    KONT_WFILTER_DENSE_FFN_ONLY = 6u,
    KONT_WFILTER_COUNT          = 7u
} kont_weight_layer_filter_t;

/* Layer context bitmask passed by format loaders to `kont_weight_binding_nth_match`. */
#define KONT_WLMASK_GLOBAL    (1u << 0)
#define KONT_WLMASK_GQA       (1u << 1)
#define KONT_WLMASK_MLA       (1u << 2)
#define KONT_WLMASK_SSM       (1u << 3)
#define KONT_WLMASK_MOE       (1u << 4)
#define KONT_WLMASK_DENSE_FFN (1u << 5)

/* Closed vocabulary of 9 pure weight layout transforms. */
typedef enum {
    KONT_WTRANS_IDENTITY                = 0u,
    KONT_WTRANS_SPLIT_Q_GATE            = 1u,
    KONT_WTRANS_GDN_V_GROUPED_TO_TILED  = 2u,
    KONT_WTRANS_MERGED_KVA_SPLIT        = 3u,
    KONT_WTRANS_MERGED_KVB_SPLIT        = 4u,
    KONT_WTRANS_CONCAT_QKV_PARTS        = 5u,
    KONT_WTRANS_EXPERT_3D_OR_PER_EXP    = 6u,
    KONT_WTRANS_FP8_BLOCK_SCALE_PAIR    = 7u,
    KONT_WTRANS_MXFP4_BLOCK_SCALE_PAIR  = 8u,
    KONT_WTRANS_COUNT                   = 9u
} kont_weight_transform_t;

/* Entry attribute flags. */
#define KONT_WFLAG_REQUIRED  (1u << 0)
#define KONT_WFLAG_OPTIONAL  (1u << 1)
#define KONT_WFLAG_TIE_EMBED (1u << 2)
#define KONT_WFLAG_FORCE_F32 (1u << 3)
#define KONT_WFLAG_VECTOR    (1u << 4)
#define KONT_WFLAG_ALIAS     (1u << 5)

typedef struct {
    uint16_t role_id;
    uint8_t  layer_filter;
    uint8_t  transform_id;
    uint8_t  flags;
    uint8_t  _pad[3];
    char     gguf_pat[KONT_WBT_PAT_MAX];
    char     st_pat[KONT_WBT_PAT_MAX];
} kont_weight_binding_entry_t;

typedef struct {
    uint32_t                    magic;
    uint32_t                    version;
    uint32_t                    entry_count;
    uint32_t                    generation;
    uint32_t                    meta_flags;
    uint32_t                    _pad;
    uint64_t                    digest_fnv64;
    kont_weight_binding_entry_t entries[KONT_WBT_MAX_ENTRIES];
} kont_weight_binding_table_t;

/* Pattern safety gate (zero format-string UB, zero path traversal, bounded `%u`). */
int32_t kont_weight_binding_pattern_safe(const char *pat, uint32_t max_placeholders);

/* Safe manual `%u` formatter (never calls printf-family with untrusted format). */
int32_t kont_weight_binding_format2(const char *pat,
                                    uint32_t idx0,
                                    uint32_t idx1,
                                    char *out,
                                    size_t cap);

/* Canonical non-zero FNV-64 digest matching Scheme `weight-binding-table-digest-fnv64`. */
uint64_t kont_weight_binding_digest_fnv64(const kont_weight_binding_table_t *tbl);

/* Fail-closed table validation: returns 1 iff structurally valid and digest matches. */
int32_t kont_weight_binding_validate(const kont_weight_binding_table_t *tbl);

/* Check whether an entry's `layer_filter` applies to `layer_mask`. */
int32_t kont_weight_binding_entry_matches_layer(uint8_t filter, uint32_t layer_mask);

/* Find the k-th (0-indexed) matching binding entry for `(role_id, layer_mask)`
 * in GGUF (`is_st == 0`) or Safetensors (`is_st != 0`) format. */
const kont_weight_binding_entry_t *kont_weight_binding_nth_match(
    const kont_weight_binding_table_t *tbl,
    uint16_t role_id,
    uint32_t layer_mask,
    int is_st,
    uint32_t k);

/* Built-in canonical table covering Dense GQA, QK-Norm, MLA/DSA, Hybrid SSM, MoE, MTP. */
const kont_weight_binding_table_t *kont_weight_binding_default_table(void);

/* Process-wide lock-free double-buffered active table install / query. */
int32_t kont_weight_binding_install_u8(const uint8_t *buf,
                                       size_t buf_len,
                                       uint32_t entry_count,
                                       uint32_t meta_flags,
                                       uint32_t generation,
                                       uint64_t expected_digest);
const kont_weight_binding_table_t *kont_weight_binding_active_get(void);
uint64_t kont_weight_binding_active_digest(void);
uint32_t kont_weight_binding_active_generation(void);
uint32_t kont_weight_binding_active_entry_count(void);
uint32_t kont_weight_binding_active_meta_flags(void);
void     kont_weight_binding_reset(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_WEIGHT_BINDING_H */

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal structs and cross-module helpers shared across Kontinuum's
 * modular C11 core (`csrc/core/`), weight formats (`csrc/formats/`),
 * tokenizers (`csrc/tokenizers/`), and pluggable backends (`csrc/backends/`).
 */

#ifndef KONT_INTERNAL_H
#define KONT_INTERNAL_H

/* Expose POSIX.1-2008 (posix_memalign, sysconf, mmap, clock_gettime) on Linux
 * glibc/musl under strict `-std=c11` BEFORE any standard C header pulls in
 * `<features.h>`. Guarded to `__linux__` so macOS keeps Darwin sysctl/mach. */
#if defined(__linux__) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif
#if defined(__linux__) && !defined(_DEFAULT_SOURCE)
#define _DEFAULT_SOURCE
#endif

#include "kont_abi.h"
#include "kont_dag_desc.h"

#include <pthread.h>
#ifdef __cplusplus
#include <atomic>
#define KONT_ATOMIC(T) std::atomic<T>
extern "C" {
#else
#include <stdatomic.h>
#define KONT_ATOMIC(T) _Atomic T
#endif

#define KONT_CACHELINE             64
#define KONT_MAX_SHARDS            32
#define KONT_DRAM_POOL_CHUNK_SLABS 64u
#define KONT_DRAM_POOL_MAX_CHUNKS  256u

/* 16-byte-aligned split-SoA Q4_0 matrix layout (4.5 bits/weight, group_size=32):
 *   [0 .. qs_bytes-1]:      N * (K / 2) bytes of packed 4-bit nibbles (16B per 32-weight block)
 *   [qs_bytes .. total-1]:  N * (K / 32) IEEE-754 FP16 scales (2B per 32-weight block)
 * `K` must be a multiple of 32 for 128-bit coalesced GPU loads. */
static inline size_t kont_q4_qs_bytes(uint32_t N, uint32_t K) {
    if (N == 0u || K == 0u || (K & 31u) != 0u) return 0u;
    size_t half_k = (size_t)(K / 2u);
    if ((size_t)N > (SIZE_MAX - 15u) / half_k) return 0u;
    size_t raw = (size_t)N * half_k;
    return (raw + 15u) & ~(size_t)15u;
}
static inline size_t kont_q4_matrix_bytes(uint32_t N, uint32_t K) {
    size_t qs = kont_q4_qs_bytes(N, K);
    if (qs == 0u) return 0u;
    size_t nb = (size_t)(K / 32u);
    if ((size_t)N > (SIZE_MAX - qs) / (nb * sizeof(uint16_t))) return 0u;
    return qs + (size_t)N * nb * sizeof(uint16_t);
}

typedef struct {
    KONT_ATOMIC(uint32_t) refcount;
    KONT_ATOMIC(int32_t)  tier;
    KONT_ATOMIC(int32_t)  state_kind;
    uint32_t              slot_index;
    /* Phase Q (Quint Spec #21 & Lean Thm 69): ABA-safe generation & COW-DRAM mirror slot. */
    KONT_ATOMIC(uint64_t) gen;
    KONT_ATOMIC(int32_t)  dram_slot;
} kont_slab_meta_t;

struct kont_arena {
    uint32_t              max_blocks;
    uint32_t              bytes_per_block;
    size_t                slab_alloc_bytes;
    KONT_ATOMIC(uint32_t) live_blocks;
    KONT_ATOMIC(uint32_t) peak_live_blocks;
    KONT_ATOMIC(uint32_t) scan_cursor;
    KONT_ATOMIC(uint64_t) cow_copy_blocks;
    KONT_ATOMIC(uint64_t) cow_copy_bytes;
    KONT_ATOMIC(uint32_t) dram_live_blocks;
    KONT_ATOMIC(uint64_t) offloaded_blocks;
    KONT_ATOMIC(uint64_t) restored_blocks;
    kont_slab_meta_t     *meta;
    uint8_t              *slab_mem;
    /* Phase P1 (Quint Spec #20 & Lean Thms 66--67): Zero-Page-Fault Reusable Host-DRAM Slab Pool.
     * Pointer-stable 64-slab chunks allow lock-free concurrent Stage-2 SMP memcpy readers. */
    pthread_mutex_t       dram_pool_mu;
    int32_t               dram_pool_enabled;
    int32_t               dram_cow_dedup_enabled;
    uint32_t              dram_pool_cap;
    uint32_t              dram_pool_num_chunks;
    uint32_t              dram_pool_alloc_blocks;
    uint32_t              dram_pool_free_top;
    uint8_t              *dram_pool_chunks[KONT_DRAM_POOL_MAX_CHUNKS];
    int32_t              *dram_pool_free_stack;
    /* Phase Q1 (Quint Spec #21 & Lean Thms 69--70): Lazy per-DRAM-slot refcount & HBM mirror metadata. */
    uint32_t             *dram_slot_ref;
    int32_t              *dram_to_hbm_bid;
    uint64_t             *dram_to_hbm_gen;
    KONT_ATOMIC(uint64_t) dram_pool_hits;
    KONT_ATOMIC(uint64_t) dram_pool_misses;
    KONT_ATOMIC(uint64_t) dram_dedup_offload_hits;
    KONT_ATOMIC(uint64_t) dram_reconverge_restore_hits;
    KONT_ATOMIC(uint64_t) live_prefix_segs;
    uint8_t               slab_mem_is_mmap;
    /* Decoupled O(1) COW Hybrid-SSM State Pool (optional; NULL when coupled). */
    kont_arena_t         *ssm_pool;
};

/* Immutable persistent page-table prefix segment (`O(1)` logical COW fork &
 * `O(1)` non-final sibling discard). Once created, `block_ids[0..snap_blocks-1]`
 * is read-only forever until `refcount` reaches 0. Slabs `[0..parent_blocks-1]`
 * are owned by `parent_seg`; slabs `[parent_blocks..owned_blocks-1]` are owned
 * directly by this segment (1 slab refcount unit each) and released once when
 * the last owner's segment refcount drops to 0. */
typedef struct kont_pt_seg {
    KONT_ATOMIC(uint32_t) refcount;
    kont_arena_t         *arena;
    struct kont_pt_seg   *parent_seg;
    uint32_t              parent_blocks;
    uint32_t              owned_blocks;
    uint32_t              snap_blocks;
    uint32_t              capacity;
    int32_t              *block_ids;
} kont_pt_seg_t;

struct kont_offload_seq {
    kont_arena_t *arena;
    uint32_t      num_blocks;
    uint32_t      bytes_per_block;
    uint8_t      *dram_mem;
    int32_t      *pool_slot_ids;
    uint8_t       from_pool;
    /* ADR-0013 Stage 3A (Quint Spec #23 & Lean Thms 75--76):
     * Transient sliced-offload staging state (freed on commit/destroy). */
    uint8_t      *need_copy;
    uint64_t     *saved_gen;
    uint32_t      physical_new_dram;
    uint32_t      copied_cursor;
    uint8_t       staging;
};

struct kont_qwen4_session;
struct kont_qwen4_session *kont_qwen4_session_clone(const struct kont_qwen4_session *src);
int32_t kont_qwen4_session_rewind_pos(struct kont_qwen4_session *sess, uint32_t p_min);
void kont_qwen4_session_destroy(struct kont_qwen4_session *sess);

struct kont_seq {
    kont_arena_t  *arena;
    uint32_t       max_blocks;
    uint32_t       num_blocks;
    int32_t       *block_ids;
    kont_pt_seg_t *prefix_seg;
    uint32_t       prefix_blocks;
    uint8_t        block_ids_owned;
    uint8_t       *restore_reconverged;
    int32_t        ssm_slot_id;
    struct kont_qwen4_session *qwen4_sess;
};

int kont_seq_block_is_shared(const kont_seq_t *seq, uint32_t idx);
int kont_seq_adopt(kont_seq_t *dst_seq, kont_seq_t *committed);
int32_t kont_seq_ensure_writable_ssm_slot(kont_seq_t *seq);
uint32_t kont_arena_high_water_live_index(const kont_arena_t *arena);
uint64_t kont_mincore_page_aligned_extent(const void *base, size_t size);
uint64_t kont_mincore_resident_bytes_early_exit(const void *base, size_t size,
                                                uint64_t other_bytes, uint64_t reclaim_bytes,
                                                uint64_t soft_bytes, uint64_t hard_bytes,
                                                uint64_t crit_bytes,
                                                uint32_t *chunks_probed_out,
                                                uint32_t *chunks_total_out);
uint64_t kont_mincore_resident_bytes(const void *base, size_t size);
uint64_t kont_madvise_dontneed_range(const void *base, size_t size);
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
void kont_metal_reclaim_idle_gpu_mem(void *bctx);
uint64_t kont_metal_q2t_mmap_bytes(const void *bctx);
uint64_t kont_metal_mmap_resident_bytes(const void *bctx);
uint64_t kont_metal_mmap_extent_bytes(const void *bctx);
uint64_t kont_metal_mmap_resident_bytes_bounded(const void *bctx, uint64_t other_bytes,
                                                uint64_t reclaim_bytes, uint64_t soft_bytes,
                                                uint64_t hard_bytes, uint64_t crit_bytes);
uint64_t kont_metal_advise_cold_weights(void *bctx, int32_t level);
uint64_t kont_metal_looped_zero_copy_bytes(const void *bctx);
#endif

struct kont_bitset {
    uint32_t  vocab_size;
    uint32_t  n_words;
    uint64_t *words;
};

typedef struct {
    const void  *data;
    size_t       byte_len;
    uint32_t     rows;
    uint32_t     cols;
    kont_dtype_t dtype;
    uint8_t      owned;  /* 1 = heap allocated (free on destroy), 0 = zero-copy mmap */
    /* Parametric 2D block-wise FP8_E4M3 inverse scales `[ceil(rows/br), ceil(cols/bc)]` (ADR-0025). */
    const float *scale_inv;
    uint32_t     scale_block_r;
    uint32_t     scale_block_c;
    uint32_t     scale_cols;
    uint8_t      scale_owned;
} kont_weight_tensor_t;

typedef struct {
    float *rms_att;
    float *rms_ffn;
    float *q_norm;  /* Optional per-head QK-RMSNorm (Qwen3), length = head_dim */
    float *k_norm;  /* Optional per-head QK-RMSNorm (Qwen3), length = head_dim */
    float *v_norm;        /* Optional per-head V-RMSNorm, length = layer head_dim */
    float *post_att_norm; /* Optional post-attention RMSNorm [H] */
    float *post_ffn_norm; /* Optional post-FFN RMSNorm [H] */
    float *bq;
    float *bk;
    float *bv;
    /* 2D projections when weight_dtype == KONT_DTYPE_F32 */
    float *wq;
    float *wk;
    float *wv;
    float *wo;
    float *w_gate;
    float *w_up;
    float *w_down;
    /* 2D projections when weight_dtype == KONT_DTYPE_F16 */
    uint16_t *wq_f16;
    uint16_t *wk_f16;
    uint16_t *wv_f16;
    uint16_t *wo_f16;
    uint16_t *w_gate_f16;
    uint16_t *w_up_f16;
    uint16_t *w_down_f16;
    /* 2D projections when weight_dtype == KONT_DTYPE_Q4_0 (split-SoA) */
    uint8_t *wq_q4;
    uint8_t *wk_q4;
    uint8_t *wv_q4;
    uint8_t *wo_q4;
    uint8_t *w_gate_q4;
    uint8_t *w_up_q4;
    uint8_t *w_down_q4;
    /* Universal per-tensor typed projections (BF16 / FP8_E4M3 / Q8_0 / Q4_K_M / Q6_K / mixed GGUF) */
    kont_weight_tensor_t wt_q;
    kont_weight_tensor_t wt_k;
    kont_weight_tensor_t wt_v;
    kont_weight_tensor_t wt_o;
    kont_weight_tensor_t wt_gate;
    kont_weight_tensor_t wt_up;
    kont_weight_tensor_t wt_down;
    /* Orthogonal MLA weights (NULL for GQA layers) */
    float *mla_w_q;      /* [n_heads * (qk_nope_dim + qk_rope_dim), H] */
    float *mla_w_dkv;    /* [kv_lora_rank, H] */
    float *mla_kv_norm;  /* [kv_lora_rank] */
    float *mla_w_kr;     /* [qk_rope_dim, H] */
    float *mla_w_uk;     /* [n_heads * qk_nope_dim, kv_lora_rank] */
    float *mla_w_uv;     /* [n_heads * v_head_dim, kv_lora_rank] */
    /* Sparse MoE FFN weights (NULL for dense SwiGLU layers) */
    float *moe_router;      /* [n_routed_experts, H] */
    float *moe_router_bias; /* [n_routed_experts] (optional aux-free expert bias) */
    float *moe_w_gate;      /* [n_routed_experts, moe_ffn_dim, H] */
    float *moe_w_up;        /* [n_routed_experts, moe_ffn_dim, H] */
    float *moe_w_down;      /* [n_routed_experts, H, moe_ffn_dim] */
    float *moe_sh_gate;     /* [shared_ffn_dim, H] (optional) */
    float *moe_sh_up;       /* [shared_ffn_dim, H] (optional) */
    float *moe_sh_down;     /* [H, shared_ffn_dim] (optional) */
    /* Typed quantized weight tensors for zero-copy GGUF MLA & Sparse MoE (ADR-0020) */
    kont_weight_tensor_t wt_mla_q, wt_mla_dkv, wt_mla_kr, wt_mla_uk, wt_mla_uv;
    kont_weight_tensor_t wt_moe_router, wt_moe_gate, wt_moe_up, wt_moe_down;
    kont_weight_tensor_t wt_moe_sh_gate, wt_moe_sh_up, wt_moe_sh_down;
    /* Hybrid Gated DeltaNet SSM weights (ADR-0023; NULL on GQA layers) */
    float *ssm_w_qkv;    /* [2 * D_k + D_v, H] */
    float *ssm_w_z;      /* [D_v, H] output gate */
    float *ssm_w_a;      /* [ssm_n_heads, H] decay gate logit */
    float *ssm_w_b;      /* [ssm_n_heads, H] beta learning-rate logit */
    float *ssm_conv_w;   /* [D_qkv, ssm_conv_kernel] depthwise causal conv1d */
    float *ssm_a_bias;   /* [ssm_n_heads] decay gate bias (dt_bias) */
    float *ssm_a_scale;  /* Optional [ssm_n_heads] qwen35 ssm_a = -exp(A_log) */
    float *ssm_norm_w;   /* [ssm_head_v_dim] per-head output RMSNorm */
    kont_weight_tensor_t wt_ssm_qkv, wt_ssm_z, wt_ssm_a, wt_ssm_b;
} kont_layer_weights_t;

struct kont_mtp_head {
    uint32_t             n_mtp_layers;
    uint32_t             hidden_dim;
    float               *pre_fc_norm_emb; /* [H] */
    float               *pre_fc_norm_hid; /* [H] */
    float               *final_norm;      /* [H] */
    kont_weight_tensor_t wt_fc;           /* [H, 2*H] */
};
void kont_mtp_head_destroy(struct kont_mtp_head *mh);
struct kont_qwen4_model;
void kont_qwen4_model_destroy(struct kont_qwen4_model *model);

struct kont_model {
    uint32_t n_layers;
    uint32_t hidden_dim;
    uint32_t n_heads;
    uint32_t n_kv_heads;
    uint32_t head_dim;
    uint32_t kv_dim;
    uint32_t ffn_dim;
    uint32_t vocab_size;
    uint32_t tokens_per_block;
    uint32_t weight_dtype;        /* kont_dtype_t: F32=0, F16=1, Q4_0=2, BF16=3, FP8_E4M3=4, Q8_0=6, Q4_K_M=7, ... */
    uint32_t kv_dtype;            /* 0xFFFFFFFFu = auto (F32->F32, else F16), or explicit F32/F16/Q8_0 */
    uint32_t state_kind;          /* kont_state_kind_t: PagedKV=0, MLA=1, SSM=2 */
    /* MLA / Sparse-MLA (DSA) latent KV geometry (0 when state_kind != KONT_STATE_MLA_LATENT) */
    uint32_t mla_kv_lora_rank;
    uint32_t mla_qk_nope_dim;
    uint32_t mla_qk_rope_dim;
    uint32_t mla_v_head_dim;
    uint32_t mla_latent_dim;          /* mla_kv_lora_rank + mla_qk_rope_dim */
    uint32_t mla_sparse_topk_blocks;  /* 0 = dense MLA; >= 2 = DSA Top-K latent block attention */
    /* Hybrid Gated DeltaNet SSM geometry (ADR-0023; 0 when state_kind != KONT_STATE_SSM_SNAPSHOT) */
    uint32_t ssm_n_heads;
    uint32_t ssm_head_k_dim;
    uint32_t ssm_head_v_dim;
    uint32_t ssm_conv_kernel;
    uint32_t ssm_n_layers;
    uint32_t attn_n_layers;
    uint32_t logical_cache_slots;     /* n_layers + (alloc_passes - 1) * n_core: [Prelude|Core0|Coda|Core1..] */
    uint32_t live_engines;            /* Active engines bound to this model (fail-closed pass escalation guard) */
    uint8_t *layer_kinds;             /* [n_layers]: KONT_LAYER_ATTN_GQA(0) or KONT_LAYER_DELTANET_SSM(1) */
    uint8_t *slot_kinds;              /* [logical_cache_slots]: layer kind per logical cache slot */
    size_t  *layer_slab_offsets;      /* [logical_cache_slots]: 64B-aligned byte offset per logical slot */
    size_t   hybrid_slab_bytes;       /* Total 64B-aligned byte size of one hybrid slab (or GQA-only when decoupled) */
    size_t  *ssm_slot_offsets;        /* [logical_cache_slots]: byte offset per SSM layer inside decoupled SSM pool slot */
    size_t   ssm_pool_slot_bytes;     /* Total 64B-aligned byte size of one decoupled O(1) SSM pool slot */
    uint8_t  weight_mem_mode;         /* 0=auto, 1=zero-copy mmap (skip Q2T), 2=eager Q2T, 3=file-backed q2t-mmap */
    uint8_t  ssm_state_mode;          /* 0=F32 (Audit0ULP), 1=F16 (2x), 2=Q8_0 (4x) */
    uint8_t  ssm_decoupled_pool;      /* 0=coupled per-block slab, 1=decoupled O(1) SSM pool + compact GQA slabs */
    struct kont_looped_adapter *loop_adapter; /* Optional Looped-Qwen3.8 recurrent depth overlay */
    uint32_t hadamard_block;          /* Optional PrismML Bonsai blockwise FWHT block size (0 = off) */
    float   *hadamard_signs;          /* [hidden_dim] +-1.0f signs for FWHT or NULL */
    float   *hadamard_signs_qdim;     /* Optional [max(q_dim, D_v)] +-1.0f signs for attn_output & ssm_out */
    float   *hadamard_signs_ffn;      /* Optional [ffn_dim] +-1.0f signs for ffn_down */
    uint32_t hadamard_inv_embed;      /* 1: inverse FWHT after token_embd gather */
    uint32_t hadamard_gdn_v_grouped;  /* 1: permute tiled [r, k_h] -> grouped [k_h, r] before ssm_out FWHT */
    uint32_t hadamard_skip_ssm_ab;    /* 1: ssm_alpha/ssm_beta read unrotated x */
    uint32_t q_dim;                   /* n_heads * head_dim (6144 on Qwen3.8-27B; 0 -> hidden_dim) */
    uint32_t rope_dim;                /* Partial RoPE dims (64 on Qwen3.8-27B; 0 -> head_dim) */
    uint32_t has_attn_q_gate;         /* 1 when attn_q outputs interleaved [Q, gate] (2 * q_dim) */
    uint32_t ssm_n_k_heads;           /* Grouped DeltaNet Q/K heads (16 on Qwen3.8-27B; 0 -> ssm_n_heads) */
    uint32_t ssm_q_scale_inv_sqrt;    /* 1 on qwen35: scale q by 1/sqrt(d_k) & g=exp(ssm_a*softplus(a+b)) */
    /* Sparse MoE geometry (0 when dense SwiGLU FFN) */
    uint32_t n_routed_experts;
    uint32_t n_experts_per_tok;
    uint32_t moe_ffn_dim;
    uint32_t shared_ffn_dim;
    uint32_t moe_norm_topk_prob;
    uint32_t moe_routing_kind;        /* 0 = Softmax Top-K, 1 = Sigmoid + Aux-Free Expert-Bias Top-K */
    uint32_t tie_word_embeddings;
    uint32_t has_qkv_bias;
    uint32_t has_qk_norm;         /* 1 for Qwen3 per-head Q/K RMSNorm before RoPE */
    uint32_t fp8_block_r;         /* Parametric 2D FP8 block height from config.json (0 = unscaled) */
    uint32_t fp8_block_c;         /* Parametric 2D FP8 block width  from config.json (0 = unscaled) */
    uint32_t rope_neox;
    float    rms_eps;
    float    rope_theta;
    uint32_t ffn_act_kind;
    uint32_t sliding_window;
    uint32_t global_head_dim;
    uint32_t attention_k_eq_v;
    float    global_rope_theta;
    uint32_t global_rope_dim;
    uint8_t *layer_attn_flags;
    float    embed_scale;
    float    attn_logit_softcap;
    float    final_logit_softcap;
    char     arch_name[32];       /* "qwen2", "qwen3", "llama", "deepseek2", etc. */
    char     model_name[128];     /* Path-rename-invariant metadata model ID (ADR-0021, Lean Thm 103) */
    char    *source_path;         /* Optional container file path (for content-addressed .q2t mmap sidecar) */
    void    *mmap_base;           /* Optional zero-copy container mmap (munmap on destroy) */
    size_t   mmap_size;
    float    *tok_embed;
    float    *rms_final;
    float    *lm_head;
    uint16_t *tok_embed_f16;
    uint16_t *lm_head_f16;
    uint8_t  *tok_embed_q4;
    uint8_t  *lm_head_q4;
    kont_weight_tensor_t wt_tok_embed;
    kont_weight_tensor_t wt_lm_head;
    struct kont_mtp_head *mtp_head; /* Optional generic Qwen3.5/Bonsai MTP head (NULL when absent) */
    struct kont_moe_strata_cache *moe_strata; /* Optional Stage XVIII-2 Lookahead 3-Tier MoE Strata Cache */
    struct kont_lazy_overclock   *lazy_oc;    /* Optional ADR-0074 Physical-mmap C4 Lazy Expert Loader */
    void     *lazy_expert_extents;            /* [n_layers * n_slots] kont_lazy_expert_extents_t (gate/up/down) */
    void    **lazy_hot_pool_slabs;            /* Phase 19: [n_layers * n_slots] 16KiB-aligned contiguous Tier-1 slabs */
    uint64_t *lazy_hot_pool_slab_lens;        /* Phase 19: [n_layers * n_slots] byte len of each Tier-1 slab */
    uint64_t  lazy_expert_span;
    uint64_t  gpu_zero_copy_moe_bytes;        /* Phase 18: verified zero-copy Metal mmap MoE bytes */
    uint64_t  gpu_copied_moe_bytes;           /* Phase 18: fallback copied Metal MoE bytes (0 on zero-copy mmap) */
    int       lazy_mmap_fd;
    uint8_t   lazy_mmap_fd_open;
    struct kont_qwen4_model *qwen4_model; /* Optional ADR-0073 Qwen4-MoE native engine handle */
    kont_layer_weights_t *layers;
};

struct kont_decode_ctx {
    uint32_t max_seq_len;
    float   *x;
    float   *xb;
    float   *xb2;
    float   *q;
    float   *k;
    float   *v;
    float   *hb;
    float   *hb2;
    float   *att;
    float   *logits;
};

struct kont_batch_ctx {
    uint32_t max_batch;
    uint32_t max_seq_len;
    uint32_t cur_batch;
    kont_seq_t          **seqs;
    uint32_t             *positions;
    int32_t              *in_tokens;
    const kont_bitset_t **masks;
    uint8_t              *want_logits;
    int32_t              *out_tokens;
    float *X;
    float *XB;
    float *XB2;
    float *Q;
    float *K;
    float *V;
    float *HB;
    float *HB2;
    float *att;
    float *logits;
    /* ADR-0026: Lazy page-aligned in-wave speculative SSM step-snapshot ring
     * (0 bytes on PAGED_KV / MLA_LATENT or non-speculative waves; Lean Thm 122). */
    uint8_t *spec_ssm_ring;
    size_t   spec_ssm_ring_cap_bytes;
    int32_t  spec_ssm_capture;        /* low 8 bits: 0=off,1=full,2=tail-skip; high bits: stride S (0/1=dense,>=2=sparse) */
    uint8_t  spec_ssm_seq_mutated;    /* 1 iff last wave mutated live seq SSM slots in place (0 for read-only Spec-Tree) */
    /* Wave B3-B: 0-ULP Looped Prelude+Core0 Skip staging (0 bytes unless looped self-spec/dynamic).
     * looped_stage_mode: 0=full, 1=capture_core0, 2=resume_core1, 3=capture_core0_only. */
    uint8_t  looped_stage_mode;
    uint32_t looped_buf_cap_rows;
    float   *looped_anchor_buf;   /* [looped_buf_cap_rows * H] post-Prelude (Layer core_start-1) */
    float   *looped_core0_buf;    /* [looped_buf_cap_rows * H] post-Core0 (Layer core_end-1) */
    uint8_t *looped_coda_ssm_buf; /* Coda-only SSM backup (~10.9 MiB Q8_0 on 27B) for zero-fork w=1 dynamic depth */
    size_t   looped_coda_ssm_cap;
    uint64_t looped_prelude_skips;
    /* Lazy zero-churn CPU Hybrid SSM scratch (0 bytes on Metal/CUDA or non-SSM;
     * freed in `kont_batch_ctx_destroy`; Kontinuum.HybridSsm.SimdLineageRollback). */
    struct kont_hybrid_ssm_cpu_scratch *ssm_cpu_scratch;
    /* Lazy zero-churn CPU MLA/MoE scratch (0 bytes on Metal/CUDA;
     * freed in `kont_batch_ctx_destroy`; Kontinuum.Runtime.PortableStateMoeParallel). */
    struct kont_mla_moe_cpu_scratch    *mla_moe_cpu_scratch;
    /* Lazy zero-churn CPU parallel GQA per-worker att scratch (0 bytes on Metal/CUDA;
     * freed in `kont_batch_ctx_destroy`; Kontinuum.Compute.ParallelAttentionAndFusion). */
    float                              *gqa_worker_att;
    size_t                              gqa_worker_att_stride;
    uint32_t                            gqa_worker_att_workers;
    uint32_t                            gqa_worker_att_reallocs;
    /* Lowered 64-byte Scheme Compute DAG descriptor stamped on submit (zero getenv()). */
    kont_dag_desc_t                     active_dag;
    /* Scheme-driven per-batch executed layer op telemetry (ADR-0051). */
    uint32_t                            last_layer_op_count;
    uint64_t                            spec_op_dispatches;
    uint64_t                            last_spec_topology_digest;
    /* Active Scheme-compiled Plan Bytecode borrowed across synchronous CPU exec (NULL after return). */
    const kont_plan_program_t          *active_plan_bytecode;
    /* Stage X-2 (ADR-0059 §6): Pure declarative layer-slice bounds & explicit action bitmask. */
    uint32_t                            layer_slice_start;
    uint32_t                            layer_slice_end;
    uint32_t                            layer_slice_flags;
    /* Stage XIX-1B (ADR-0070): Parent-Indexed Zero-Clone Hybrid-SSM + GQA Spec-Tree mode. */
    int32_t                             spec_tree_active;
    uint32_t                            spec_tree_base_pos;
    uint32_t                            spec_tree_max_depth;
    int32_t                             spec_tree_parent[64];
    uint32_t                            spec_tree_depth[64];
    uint64_t                            spec_tree_ancestor_mask[64];
    uint8_t                            *spec_tree_kv_buf;
    size_t                              spec_tree_kv_cap_bytes;
    uint8_t                             ephemeral_ro_ssm; /* Phase 9 OptionForest: read-only shared SSM slot, 0 clones, 0 writeback */
    uint8_t                             fork_star_active; /* Phase 11/12 ForkStar/Multi-Fork: 1-weight-scan register-resident multi-tree */
    uint32_t                            fork_star_n_trees, fork_star_trunk_len, fork_star_n_branches;
    uint32_t                            fork_star_trunk_off[9], fork_star_branch_off[65];
    uint32_t                            fork_star_branch_tree[64];
};

#include "layer_slice_bounds.h"

static inline kont_slice_plan_t kont_resolve_slice_plan(const kont_batch_ctx_t *bc, uint32_t n_layers) {
    if (!bc) return kont_resolve_slice_plan_fields(0u, 0u, 0u, n_layers);
    return kont_resolve_slice_plan_fields(bc->layer_slice_start, bc->layer_slice_end,
                                          bc->layer_slice_flags, n_layers);
}

typedef struct {
    void          *mapped;
    size_t         file_size;
    char          *json;
    size_t         hdr_len;
    const uint8_t *data_base;
    size_t         data_size;
} kont_st_shard_t;

typedef struct {
    uint32_t        n_shards;
    kont_st_shard_t shards[KONT_MAX_SHARDS];
} kont_hf_shards_t;

/* Internal cross-module helpers */
void          kont_arena_dram_init(kont_arena_t *a);
void          kont_arena_dram_destroy(kont_arena_t *a);
void          kont_arena_clear_hbm_dram_link(kont_arena_t *a, int32_t bid);
int32_t       kont_slab_retain_if_live_gen(kont_arena_t *a, int32_t bid, uint64_t expected_gen);
int           kont_batch_ctx_ensure_cpu_scratch(kont_batch_ctx_t *bc, const kont_model_t *m, int need_logits);
int           kont_batch_ensure_looped_stage_bufs(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t rows);
int32_t       kont_hybrid_ssm_capture_prelude_core0_row(const kont_model_t *m, const kont_seq_t *seq,
                                                        uint32_t blk_idx, kont_batch_ctx_t *bc, uint32_t row_idx);
int32_t       kont_hybrid_ssm_restore_coda_from_seq(const kont_model_t *m, kont_seq_t *dst_seq,
                                                    const kont_seq_t *src_seq, uint32_t cur_pos);
int32_t       kont_hybrid_ssm_backup_coda_slot_at(const kont_model_t *m, const kont_seq_t *seq,
                                                  uint32_t cur_pos, kont_batch_ctx_t *bc,
                                                  uint32_t slot_idx, uint32_t total_slots_needed);
int32_t       kont_hybrid_ssm_restore_coda_slot_at(const kont_model_t *m, kont_seq_t *seq,
                                                   uint32_t cur_pos, const kont_batch_ctx_t *bc,
                                                   uint32_t slot_idx);
int32_t       kont_hybrid_ssm_backup_coda_slots(const kont_model_t *m, const kont_seq_t *seq,
                                                uint32_t cur_pos, kont_batch_ctx_t *bc);
int32_t       kont_hybrid_ssm_restore_coda_slots(const kont_model_t *m, kont_seq_t *seq,
                                                 uint32_t cur_pos, kont_batch_ctx_t *bc);
uint64_t      kont_batch_advise_looped_coda_idle(kont_batch_ctx_t *bc);
void          kont_mla_moe_free_layer_weights(kont_layer_weights_t *lw);
void          kont_cpu_dequant_wt_row(const kont_weight_tensor_t *wt, uint32_t row, float *dst, uint32_t cols);
void          kont_cpu_gemm_nt_weight_slice(float *y, const float *x, const float *w_f32,
                                            const kont_weight_tensor_t *wt, uint32_t row_off,
                                            uint32_t B, uint32_t N, uint32_t K);
float         kont_cpu_dot_f32_0ulp(const float *a, const float *b, uint32_t n);
void          kont_mla_det_rmsnorm_f32(const float *x, const float *w, float *out, uint32_t n, float eps);
void          kont_mla_apply_rope_single_head(float *v, uint32_t dim, uint32_t pos, float theta, uint32_t neox);
void          kont_mla_store_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                                         int32_t block_id, uint32_t layer, uint32_t slot,
                                         const float *latent_vec);
void          kont_mla_load_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                                        int32_t block_id, uint32_t layer, uint32_t slot,
                                        float *out_vec);
void          kont_mla_attend_row_absorbed(const kont_model_t *m, const kont_layer_weights_t *lw,
                                           const kont_seq_t *seq, uint32_t layer, uint32_t pos,
                                           const float *q_row, float *out_row,
                                           float *tmp_qabs, float *tmp_lat, float *tmp_olat,
                                           float *row_buf, float *blk_scores, uint8_t *blk_sel);
int32_t       kont_cpu_mla_moe_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                          int32_t deterministic_gemm, int32_t compute_logits);
int32_t       kont_cpu_moe_ffn_batch(const kont_model_t *m, const kont_layer_weights_t *lw,
                                     const float *X_in, float *Y_out, uint32_t B);
int32_t       kont_cpu_moe_ffn_batch_ctx(kont_batch_ctx_t *bc, const kont_model_t *m,
                                         const kont_layer_weights_t *lw,
                                         const float *X_in, float *Y_out, uint32_t B);
void          kont_mla_moe_cpu_scratch_destroy(struct kont_mla_moe_cpu_scratch *sc);
size_t        kont_batch_ctx_mla_moe_cpu_scratch_bytes(const kont_batch_ctx_t *bc);
uint32_t      kont_batch_ctx_mla_moe_cpu_scratch_reallocs(const kont_batch_ctx_t *bc);
size_t        kont_batch_ctx_gqa_worker_att_bytes(const kont_batch_ctx_t *bc);
uint32_t      kont_batch_ctx_gqa_worker_att_reallocs(const kont_batch_ctx_t *bc);
int32_t       kont_mla_verify_absorbed_vs_decompressed(const kont_model_t *m);
/* Hybrid Gated DeltaNet SSM internals (`hybrid_ssm.c` & `hybrid_ssm_cpu.c`) */
typedef void (*kont_cpu_task_fn_t)(void *arg, uint32_t worker_id, uint32_t task_lo, uint32_t task_hi);
void          kont_cpu_pool_parallel_for_tasks_ex(kont_cpu_task_fn_t fn, void *arg,
                                                  uint32_t total_tasks, uint64_t work_ops,
                                                  uint64_t min_work_ops,
                                                  uint32_t max_threads, int force_parallel);
void          kont_cpu_pool_parallel_for_tasks(kont_cpu_task_fn_t fn, void *arg,
                                               uint32_t total_tasks, uint64_t work_ops,
                                               uint32_t max_threads, int force_parallel);
uint32_t      kont_cpu_pool_thread_count(void);
void          kont_hybrid_ssm_free_layer_weights(kont_layer_weights_t *lw);
int32_t       kont_hybrid_ssm_recompute_slab_layout(kont_model_t *m);
uint32_t      kont_hybrid_build_causal_chains(const kont_batch_ctx_t *bc,
                                              uint32_t *chain_offsets,
                                              uint32_t *chain_rows);
int32_t       kont_batch_ensure_spec_ssm_ring(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t rows);
int32_t       kont_hybrid_ssm_commit_ring_slot(const kont_model_t *m, kont_seq_t *seq,
                                               uint32_t win_blk, const kont_batch_ctx_t *bc,
                                               uint32_t ring_slot, int allow_tail_fastpath,
                                               uint32_t win_row);
int32_t       kont_hybrid_ssm_commit_spec_row(const kont_model_t *m, kont_seq_t *seq,
                                              uint32_t win_blk, const kont_batch_ctx_t *bc,
                                              uint32_t win_row);
/* ADR-0071 Step 1 sparse SSM checkpoint helpers (Lean Step1SpecFrontierLayoutAndSparseRing Thms 2--5). */
static inline uint32_t kont_ssm_chain_n_ckpt(uint32_t len, uint32_t stride, int tail_skip) {
    uint32_t eff = (tail_skip && len > 0u) ? (len - 1u) : len;
    if (eff == 0u) return 0u;
    if (stride <= 1u) return eff;
    return (eff + stride - 1u) / stride;
}
static inline int32_t kont_ssm_pack_capture(int mode, uint32_t stride) {
    if (mode <= 0) return 0;
    uint32_t m = (mode == 2) ? 2u : 1u;
    return (int32_t)(m | ((stride >= 2u ? stride : 0u) << 8u));
}
static inline uint32_t kont_ssm_resolve_ring_capture(const kont_batch_ctx_t *bc,
                                                     const kont_model_t *m,
                                                     uint32_t *chain_offsets,
                                                     uint32_t n_chains,
                                                     uint32_t B,
                                                     size_t ring_row_b,
                                                     uint32_t *out_need_slots) {
    if (out_need_slots) *out_need_slots = 0u;
    if (!bc || !m || !bc->spec_ssm_capture || !bc->spec_ssm_ring || ring_row_b == 0u) return 0u;
    uint32_t raw = (uint32_t)bc->spec_ssm_capture;
    uint32_t mode = ((raw & 0xFFu) == 2u && m->ssm_decoupled_pool != 0u && !bc->spec_tree_active) ? 2u : 1u;
    uint32_t stride = bc->spec_tree_active ? 0u : (raw >> 8u);
    uint32_t fs_need = (bc->fork_star_n_trees > m->ssm_n_layers && m->ssm_n_layers > 0u)
                       ? ((bc->fork_star_n_trees + m->ssm_n_layers - 1u) / m->ssm_n_layers) : 1u;
    uint32_t need = bc->fork_star_active ? fs_need : B;
    if (stride >= 2u && chain_offsets) {
        uint32_t acc = 0u;
        const int tail_skip = (mode == 2u);
        for (uint32_t g = 0u; g < n_chains; ++g) {
            chain_offsets[n_chains + 1u + g] = acc;
            uint32_t len = (chain_offsets[g + 1u] > chain_offsets[g])
                ? (chain_offsets[g + 1u] - chain_offsets[g]) : 0u;
            acc += kont_ssm_chain_n_ckpt(len, stride, tail_skip);
        }
        need = acc;
        if (need == 0u) return 0u;
    }
    if ((size_t)need * ring_row_b > bc->spec_ssm_ring_cap_bytes) return 0u;
    if (out_need_slots) *out_need_slots = need;
    return (stride >= 2u) ? (mode | (stride << 8u)) : mode;
}
void          kont_hybrid_ssm_cpu_scratch_destroy(struct kont_hybrid_ssm_cpu_scratch *sc);
size_t        kont_batch_ctx_ssm_cpu_scratch_bytes(const kont_batch_ctx_t *bc);
uint32_t      kont_batch_ctx_ssm_cpu_scratch_reallocs(const kont_batch_ctx_t *bc);
int32_t       kont_cpu_hybrid_ssm_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                                int32_t deterministic_gemm, int32_t compute_logits,
                                                uint32_t max_threads, int force_scalar);
int32_t       kont_cpu_hybrid_ssm_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                             int32_t deterministic_gemm, int32_t compute_logits);
int           kont_hf_dir_is_hybrid_ssm(const char *model_dir);
kont_model_t *kont_load_hf_dir_hybrid_ssm(const char *model_dir, kont_dtype_t target_dtype,
                                          uint32_t tokens_per_block);
int32_t       kont_bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size);
float        *kont_alloc_aligned_f32(size_t count);
uint16_t     *kont_alloc_aligned_u16(size_t count);
uint8_t      *kont_alloc_aligned_u8(size_t nbytes);
static inline uint32_t kont_model_q_dim(const kont_model_t *m) {
    return (m && m->q_dim > 0u) ? m->q_dim : (m ? m->hidden_dim : 0u);
}

static inline uint32_t kont_model_ssm_n_k_heads(const kont_model_t *m) {
    return (m && m->ssm_n_k_heads > 0u) ? m->ssm_n_k_heads : (m ? m->ssm_n_heads : 0u);
}

uint32_t kont_model_layer_head_dim(const kont_model_t *m, uint32_t layer);
uint32_t kont_model_layer_q_dim(const kont_model_t *m, uint32_t layer);
uint32_t kont_model_layer_kv_dim(const kont_model_t *m, uint32_t layer);
uint32_t kont_model_max_head_dim(const kont_model_t *m);
uint32_t kont_model_max_q_dim(const kont_model_t *m);
uint32_t kont_model_max_kv_dim(const kont_model_t *m);
uint32_t kont_model_layer_swa_window(const kont_model_t *m, uint32_t layer);
uint32_t kont_model_layer_k_eq_v(const kont_model_t *m, uint32_t layer);
float    kont_model_layer_rope_theta(const kont_model_t *m, uint32_t layer);
uint32_t kont_model_layer_rope_dim(const kont_model_t *m, uint32_t layer);
int      kont_model_recompute_gqa_slab_layout(kont_model_t *m);
void     kont_model_free_ext_fields(kont_model_t *m);
void     kont_cpu_geglu_inplace_f32(float *hb, const float *hb2, size_t n);
void     kont_cpu_swiglu_inplace_f32(float *hb, const float *hb2, size_t n);
float    kont_softcap_f32(float x, float cap);
void     kont_cpu_scale_inplace_f32(float *x, size_t n, float scale);
void     kont_cpu_softcap_inplace_f32(float *x, size_t n, float cap);

kont_model_t *kont_alloc_empty_model(uint32_t n_layers, uint32_t hidden_dim,
                                     uint32_t n_heads, uint32_t n_kv_heads,
                                     uint32_t ffn_dim, uint32_t vocab_size,
                                     uint32_t tokens_per_block);
kont_model_t *kont_alloc_empty_model_ex(uint32_t n_layers, uint32_t hidden_dim,
                                        uint32_t n_heads, uint32_t n_kv_heads,
                                        uint32_t explicit_head_dim,
                                        uint32_t ffn_dim, uint32_t vocab_size,
                                        uint32_t tokens_per_block);

float    kont_f16_to_f32(uint16_t h);
float    kont_bf16_to_f32(uint16_t b);
uint16_t kont_pack_f16(float f);
uint16_t kont_pack_bf16(float f);
uint8_t  kont_pack_fp8_e4m3(float f);
float    kont_fp8_e4m3_to_f32(uint8_t bits);
float    kont_e8m0_to_f32(uint8_t e);
float    kont_mxfp4_e2m1_to_f32(uint8_t nib);
uint8_t  kont_pack_fp4_e2m1(float v);
void     kont_quantize_f32_to_mxfp4_block(const float *xb, uint8_t *dst17);
void     kont_quantize_f32_to_ptq1_0_block(const float *xb, uint8_t *dst28);
size_t   kont_dtype_matrix_bytes(kont_dtype_t dtype, uint32_t rows, uint32_t cols);
int      kont_quantize_f32_to_dtype(const float *src, uint32_t rows, uint32_t cols,
                                    kont_dtype_t dtype, uint8_t *dst_buf);
void     kont_dequant_q4_k_row(const void *src, float *dst, size_t n_elems);
void     kont_dequant_q6_k_row(const void *src, float *dst, size_t n_elems);
void     kont_dequant_mxfp4_row(const void *src, float *dst, size_t n_elems);
void     kont_dequant_ptq1_0_row(const void *src, float *dst, size_t n_elems);
int32_t  kont_fwht_f32(const float *x, const float *signs, float *out,
                       uint32_t B, uint32_t width, uint32_t block, int32_t inverse);
int           kont_hf_dir_is_mxfp4(const char *model_dir);
kont_model_t *kont_load_hf_dir_mxfp4(const char *model_dir, uint32_t tokens_per_block);
int           kont_mxfp4_repack_hf_to_canonical(const uint8_t *blocks, const uint8_t *scales,
                                                uint32_t rows, uint32_t cols, uint8_t *dst);
int           kont_mxfp4_unpack_canonical_to_hf(const uint8_t *src, uint32_t rows, uint32_t cols,
                                                uint8_t *blocks_out, uint8_t *scales_out);

void kont_parse_hf_arch_name(const char *model_dir, char *arch_out, size_t arch_cap);
void kont_parse_hf_model_name(const char *model_dir, const char *arch_name,
                              uint32_t n_layers, uint32_t hidden_dim,
                              char *name_out, size_t name_cap);
int  kont_parse_hf_config(const char *model_dir,
                          uint32_t *n_layers, uint32_t *hidden_dim,
                          uint32_t *n_heads, uint32_t *n_kv_heads,
                          uint32_t *ffn_dim, uint32_t *vocab_size,
                          uint32_t *tie_emb, float *rms_eps, float *rope_theta);
int  kont_hf_shards_open(kont_hf_shards_t *hs, const char *model_dir);
void kont_hf_shards_close(kont_hf_shards_t *hs);
int  kont_hf_shards_find(const kont_hf_shards_t *hs, const char *tname,
                         uint32_t *shard_idx, char *dtype_out, size_t *s0, size_t *s1);
int  kont_load_tensor_f32_from_mmap(float *dst, size_t count, const uint8_t *data_base,
                                    size_t data_size, const char *dtype,
                                    size_t off_start, size_t off_end);
kont_model_t *kont_load_hf_dir_f16(const char *model_dir, uint32_t tokens_per_block);
kont_model_t *kont_load_hf_dir_q4(const char *model_dir, uint32_t tokens_per_block);
kont_model_t *kont_load_hf_dir_typed(const char *model_dir, kont_dtype_t target_dtype, uint32_t tokens_per_block);
int           kont_hf_dir_is_mla_or_moe(const char *model_dir);
kont_model_t *kont_load_hf_dir_mla_moe(const char *model_dir, kont_dtype_t target_dtype, uint32_t tokens_per_block);
int32_t       kont_hf_dir_is_qwen4_moe(const char *path);
kont_model_t *kont_load_hf_dir_qwen4_moe(const char *path, kont_dtype_t target_dtype, uint32_t tokens_per_block);
kont_model_t *kont_gguf_load_qwen4_moe(const char *path, const kont_model_load_opts_t *opts);
int32_t       kont_model_save_gguf_ex(const kont_model_t *m, const char *path, int32_t target_dtype,
                                      const char *const *vocab_tokens, const int32_t *token_types,
                                      uint32_t n_vocab, int32_t eos_id);
kont_tokenizer_t *kont_tok_load_gguf(const char *gguf_path);

/* Refcounted execution plan helpers shared by core registry and backend plugins. */
void                kont_exec_plan_retain(kont_exec_plan_t *plan);
void                kont_exec_plan_release(kont_exec_plan_t *plan);
uint32_t            kont_exec_plan_refcount(const kont_exec_plan_t *plan);
const kont_model_t *kont_engine_model(const kont_engine_t *eng);
kont_model_t       *kont_build_spec_test_model(kont_dtype_t dt, uint32_t vocab_size, uint64_t seed);
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
int32_t             kont_metal_verify_fused_swiglu_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t F, uint32_t B);
int32_t             kont_metal_verify_fused_qkv_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t KV, uint32_t B);
int32_t             kont_metal_verify_q4_lm_head_vec4_0ulp(uint32_t V, uint32_t H, uint32_t B);
int32_t             kont_metal_verify_ext_quant_tiled_0ulp(void);
#endif

/* Parametric 2D block-scaled FP8 Safetensors helpers (`csrc/formats/safetensors_fp8_block.c`, ADR-0027/0029). */
void kont_st_parse_fp8_block_size(const char *cfg_json, uint32_t *br_out, uint32_t *bc_out);
int  kont_st_decode_fp8_scale_f32(const uint8_t *raw, size_t nbytes, const char *dstr,
                                  float *dst, size_t count);
int  kont_st_attach_single_fp8_scale(const kont_hf_shards_t *hs, const char *scale_tname,
                                     kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                                     uint32_t br, uint32_t bc);
int  kont_st_attach_moe_fp8_scales(const kont_hf_shards_t *hs, uint32_t layer,
                                   const char *proj, kont_weight_tensor_t *wt,
                                   uint32_t E, uint32_t exp_rows, uint32_t cols,
                                   uint32_t br, uint32_t bc);
int  kont_st_attach_model_fp8_scales(const kont_hf_shards_t *hs, kont_model_t *m,
                                     uint32_t br, uint32_t bc);
int  kont_st_attach_hybrid_ssm_fp8_scales(const kont_hf_shards_t *hs, kont_model_t *m,
                                          uint32_t br, uint32_t bc);

/* Built-in plugin initializers & internal registry helpers (`registry.c` <-> `engine_facade.c`). */
void kont_registry_ensure_init(void);
const kont_backend_ops_t *kont_registry_resolve_backend_ops(const char *backend_name,
                                                            kont_backend_info_t *info_out);
int32_t kont_qwen4_batch_exec_cpu(const kont_model_t *m, kont_batch_ctx_t *bc,
                                  int32_t deterministic_gemm, int32_t compute_logits);
void kont_safetensors_format_register(void);
void kont_gguf_format_register(void);
void kont_cpu_backend_register(void);
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
void kont_metal_backend_register(void);
#endif
#if defined(KONT_ENABLE_CUDA)
void kont_cuda_backend_register(void);
#endif
#if defined(KONT_ENABLE_ASCEND)
void kont_ascend_backend_register(void);
#endif
#if defined(KONT_ENABLE_ROCM)
void kont_rocm_backend_register(void);
#endif
#if defined(KONT_ENABLE_VULKAN)
void kont_vulkan_backend_register(void);
#endif

#ifdef __cplusplus
}
#endif

#endif /* KONT_INTERNAL_H */

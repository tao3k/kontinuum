/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal struct definitions and cross-module helpers shared across Kontinuum's
 * modular C11 substrate (`kontinuum_topology.c`, `kontinuum_arena.c`,
 * `kontinuum_scheduler.c`, `kontinuum_transformer.c`, `kontinuum_safetensors.c`,
 * `kontinuum_q4_loader.c`), Metal GPU backend (`csrc/metal/`), and BPE tokenizer.
 */

#ifndef KONTINUUM_INTERNAL_H
#define KONTINUUM_INTERNAL_H

#include "kontinuum_substrate.h"
#include <stdatomic.h>

#define KONT_CACHELINE 64
#define KONT_MAX_SHARDS 32

/* 16-byte-aligned split-SoA Q4_0 matrix layout (4.5 bits/weight, group_size=32):
 *   [0 .. qs_bytes-1]:      N * (K / 2) bytes of packed 4-bit nibbles (16B per 32-weight block)
 *   [qs_bytes .. total-1]:  N * (K / 32) IEEE-754 FP16 scales (2B per 32-weight block)
 * `K` must be a multiple of 32. Guarantees 128-bit `uint4` coalesced GPU loads with zero unaligned access. */
static inline size_t kont_q4_qs_bytes(uint32_t N, uint32_t K) {
    size_t raw = (size_t)N * ((size_t)K / 2u);
    return (raw + 15u) & ~(size_t)15u;
}
static inline size_t kont_q4_matrix_bytes(uint32_t N, uint32_t K) {
    return kont_q4_qs_bytes(N, K) + (size_t)N * ((size_t)K / 32u) * sizeof(uint16_t);
}

typedef struct {
    _Atomic uint32_t refcount;
    _Atomic int32_t  tier;
    _Atomic int32_t  state_kind;
    uint32_t         slot_index;
} kont_slab_meta_t;

struct kont_arena {
    uint32_t          max_blocks;
    uint32_t          bytes_per_block;
    size_t            slab_alloc_bytes;
    _Atomic uint32_t  live_blocks;
    _Atomic uint32_t  peak_live_blocks;
    _Atomic uint32_t  scan_cursor;
    _Atomic uint64_t  cow_copy_blocks;
    _Atomic uint64_t  cow_copy_bytes;
    _Atomic uint32_t  dram_live_blocks;
    _Atomic uint64_t  offloaded_blocks;
    _Atomic uint64_t  restored_blocks;
    kont_slab_meta_t *meta;
    uint8_t          *slab_mem;
};

struct kont_offload_seq {
    kont_arena_t *arena;
    uint32_t      num_blocks;
    uint32_t      bytes_per_block;
    uint8_t      *dram_mem;
};

struct kont_seq {
    kont_arena_t *arena;
    uint32_t      max_blocks;
    uint32_t      num_blocks;
    int32_t      *block_ids;
};

struct kont_bitset {
    uint32_t  vocab_size;
    uint32_t  n_words;
    uint64_t *words;
};

typedef struct {
    /* 1D RMSNorm weights & optional QKV biases (always FP32 for precision) */
    float *rms_att;
    float *rms_ffn;
    float *bq;
    float *bk;
    float *bv;
    /* 2D projections when weight_dtype == 0 (F32) */
    float *wq;
    float *wk;
    float *wv;
    float *wo;
    float *w_gate;
    float *w_up;
    float *w_down;
    /* 2D projections when weight_dtype == 1 (packed IEEE-754 F16) */
    uint16_t *wq_f16;
    uint16_t *wk_f16;
    uint16_t *wv_f16;
    uint16_t *wo_f16;
    uint16_t *w_gate_f16;
    uint16_t *w_up_f16;
    uint16_t *w_down_f16;
    /* 2D projections when weight_dtype == 2 (16B-aligned split-SoA Q4_0, group_size=32) */
    uint8_t *wq_q4;
    uint8_t *wk_q4;
    uint8_t *wv_q4;
    uint8_t *wo_q4;
    uint8_t *w_gate_q4;
    uint8_t *w_up_q4;
    uint8_t *w_down_q4;
} kont_layer_weights_t;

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
    uint32_t weight_dtype;        /* 0 = F32, 1 = F16, 2 = Q4_0 */
    uint32_t tie_word_embeddings; /* 1 => lm_head aliases tok_embed */
    uint32_t has_qkv_bias;        /* 1 => layers[l].bq/bk/bv populated */
    uint32_t rope_neox;           /* 0 = interleaved, 1 = NeoX half-split (Qwen2/Llama) */
    float    rms_eps;             /* default 1e-5f; Qwen2.5 = 1e-6f */
    float    rope_theta;          /* default 10000.0f; Qwen2.5 = 1000000.0f */
    float    *tok_embed;
    float    *rms_final;
    float    *lm_head;
    uint16_t *tok_embed_f16;
    uint16_t *lm_head_f16;
    uint8_t  *tok_embed_q4;
    uint8_t  *lm_head_q4;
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
    float                *temperatures;
    float                *top_ps;
    uint32_t             *top_ks;
    uint64_t             *seeds;
    int32_t              *out_tokens;
    float                *out_logprobs;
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
};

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
int32_t       kont_bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size);
float        *kont_alloc_aligned_f32(size_t count);
uint16_t     *kont_alloc_aligned_u16(size_t count);
uint8_t      *kont_alloc_aligned_u8(size_t nbytes);
kont_model_t *kont_alloc_empty_model(uint32_t n_layers, uint32_t hidden_dim,
                                     uint32_t n_heads, uint32_t n_kv_heads,
                                     uint32_t ffn_dim, uint32_t vocab_size,
                                     uint32_t tokens_per_block);

float    kont_f16_to_f32(uint16_t h);
float    kont_bf16_to_f32(uint16_t b);
uint16_t kont_pack_f16(float f);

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

#endif /* KONTINUUM_INTERNAL_H */

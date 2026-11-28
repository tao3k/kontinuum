/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal struct definitions shared between `kontinuum_substrate.c` (C11/AMX),
 * `kontinuum_metal.m` (Apple Silicon Metal Unified-Memory GPU backend), and
 * `kontinuum_tokenizer.c` (C11 Byte-Level BPE tokenizer).
 */

#ifndef KONTINUUM_INTERNAL_H
#define KONTINUUM_INTERNAL_H

#include "kontinuum_substrate.h"
#include <stdatomic.h>

#define KONT_CACHELINE 64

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
    _Atomic uint32_t  scan_cursor;
    kont_slab_meta_t *meta;
    uint8_t          *slab_mem;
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
    uint32_t weight_dtype;        /* 0 = F32, 1 = F16 */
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
    kont_layer_weights_t *layers;
};

struct kont_batch_ctx {
    uint32_t max_batch;
    uint32_t max_seq_len;
    uint32_t cur_batch;
    kont_seq_t          **seqs;
    uint32_t             *positions;
    int32_t              *in_tokens;
    const kont_bitset_t **masks;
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
};

#endif /* KONTINUUM_INTERNAL_H */

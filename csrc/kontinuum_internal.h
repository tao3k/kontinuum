/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal struct definitions shared between `kontinuum_substrate.c` (C11/AMX)
 * and `kontinuum_metal.m` (Apple Silicon Metal Unified-Memory GPU backend).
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
    float *rms_att;
    float *wq;
    float *wk;
    float *wv;
    float *wo;
    float *rms_ffn;
    float *w_gate;
    float *w_up;
    float *w_down;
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
    float   *tok_embed;
    float   *rms_final;
    float   *lm_head;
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

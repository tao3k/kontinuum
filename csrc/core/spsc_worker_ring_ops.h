/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal descriptor structs for wait-free 16 KiB SPSC worker-ring opcodes
 * (`csrc/core/spsc_worker_ring_ops.h`, keeps `spsc_worker_ring.c` < 800L).
 */

#ifndef KONT_SPSC_WORKER_RING_OPS_H
#define KONT_SPSC_WORKER_RING_OPS_H

#include "kont_spsc_worker_ring.h"

typedef struct {
    const int32_t  *all_toks;
    const uint32_t *req_offsets;
    const uint32_t *req_lens;
    const uint64_t *req_salts;
    uint32_t        tpb;
    uint32_t        blk_stride;
    uint64_t       *out_hashes;
    int32_t        *out_counts;
} spsc_prefix_hash_desc_t;

typedef struct {
    kont_smt_index_t *idx;
    uint64_t          model_digest;
    uint32_t          quant_mode;
    const uint32_t   *tails_4b;
    const uint32_t   *forced_toks;
    const uint32_t   *forced_lens;
    uint32_t          forced_stride;
    uint32_t          cap_w;
    uint32_t         *out_toks;
    uint32_t         *out_lens;
    uint64_t         *out_forced_masks;
} spsc_h21_desc_t;

typedef struct {
    const float    *all_logits;
    uint32_t        vocab_size;
    const double   *temps;
    const double   *top_ps;
    const double   *min_ps;
    const int32_t  *top_ks;
    const uint64_t *seeds;
    const uint32_t *steps;
    int32_t        *out_toks;
} spsc_sample_desc_t;

typedef struct {
    const float    *all_logits;
    uint32_t        vocab_size;
    const double   *params_f64;
    const int32_t  *top_ks;
    const uint64_t *seeds;
    const uint32_t *steps;
    const int32_t  *hist_ids;
    const int32_t  *bias_ids;
    const double   *bias_vals;
    const uint32_t *spans_u32;
    int32_t        *out_toks;
} spsc_sample_pen_desc_t;

typedef struct {
    kont_dfa_t             *dfa;
    const kont_tokenizer_t *tok;
    uint32_t                vocab_size;
    uint32_t                num_states;
    const int32_t          *states;
    uint32_t               *out_pop;
} spsc_dfa_states_desc_t;

typedef struct {
    const kont_tokenizer_t *tok;
    const uint8_t          *utf8_buf;
    uint64_t                buf_len;
    const uint32_t         *src_offs;
    const uint32_t         *src_lens;
    uint32_t                tok_stride;
    int32_t                *out_ids;
    int32_t                *out_lens;
} spsc_bpe_batch_desc_t;

#endif /* KONT_SPSC_WORKER_RING_OPS_H */

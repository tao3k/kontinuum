/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal definitions shared between `kontinuum_bpe_loader.c` and
 * `kontinuum_bpe_encode.c`.
 */

#ifndef KONTINUUM_BPE_INTERNAL_H
#define KONTINUUM_BPE_INTERNAL_H

#include "kontinuum_internal.h"

#define TOK_HASH_EMPTY 0xFFFFFFFFu

typedef struct {
    char    *key;
    uint32_t key_len;
    uint32_t id;
} tok_vocab_slot_t;

typedef struct {
    uint64_t pair_key;
    uint32_t rank;
    uint32_t merged_id;
} tok_merge_slot_t;

typedef struct {
    char    *content;
    uint32_t len;
    int32_t  id;
} tok_special_t;

struct kont_tokenizer {
    uint32_t          vocab_cap;
    uint32_t          num_tokens;
    int32_t           eos_id;

    char             *str_arena;
    size_t            str_arena_used;
    size_t            str_arena_cap;

    char            **id_to_utf8;
    uint32_t         *id_to_utf8_len;

    tok_vocab_slot_t *vocab_ht;
    uint32_t          vocab_ht_mask;

    tok_merge_slot_t *merge_ht;
    uint32_t          merge_ht_mask;

    tok_special_t    *specials;
    uint32_t          num_specials;

    char              byte_to_utf8[256][4];
    uint8_t           byte_to_utf8_len[256];
    int16_t           cp_to_byte[512];

    int32_t          *ffi_buf;
    int32_t           ffi_buf_cap;
    int32_t           ffi_buf_len;
};

uint32_t kont_bpe_decode_utf8_cp(const char *s, size_t len, size_t *consumed);
int32_t  kont_bpe_vocab_ht_get(const kont_tokenizer_t *t, const char *key, uint32_t key_len);
int      kont_bpe_merge_ht_get(const kont_tokenizer_t *t, uint32_t a, uint32_t b,
                               uint32_t *rank_out, uint32_t *merged_out);

#endif /* KONTINUUM_BPE_INTERNAL_H */

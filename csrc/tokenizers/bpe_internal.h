/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal definitions for the lock-free stateless HuggingFace Byte-Level BPE
 * tokenizer plugin (`csrc/tokenizers/`). Zero mutable encode buffers: all
 * encoding uses caller-supplied stack/thread-local output arrays.
 */

#ifndef KONT_BPE_INTERNAL_H
#define KONT_BPE_INTERNAL_H

#include "kont_internal.h"
#include <stdatomic.h>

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

/* Immutable after `kont_tok_load`: safely shared read-only across all SMP threads
 * with zero locks (`REQ-ZERO-MUTEX-SMP-PIPELINE`). */
struct kont_tokenizer {
    const kont_tok_ops_t *ops;
    uint32_t              vocab_cap;
    uint32_t              num_tokens;
    int32_t               eos_id;

    char                 *str_arena;
    size_t                str_arena_used;
    size_t                str_arena_cap;

    char                **id_to_utf8;
    uint32_t             *id_to_utf8_len;

    tok_vocab_slot_t     *vocab_ht;
    uint32_t              vocab_ht_mask;

    tok_merge_slot_t     *merge_ht;
    uint32_t              merge_ht_mask;

    tok_special_t        *specials;
    uint32_t              num_specials;
    uint64_t              special_first_byte[4]; /* 256-bit O(1) first-byte filter across all specials */

    char                  byte_to_utf8[256][4];
    uint8_t               byte_to_utf8_len[256];
    int16_t               cp_to_byte[512];

    /* M15a: Lazily-published immutable First-Byte CSR + 16B Inline-Suffix vocab index
     * shared lock-free across all Byte-DFA instances (`kont_dfa_vocab_csr_destroy`). */
    _Atomic(void *)       dfa_csr;
};

static inline void kont_bpe_mark_special_first_byte(kont_tokenizer_t *t, unsigned char b) {
    if (t) t->special_first_byte[b >> 6u] |= (1ULL << (b & 63u));
}

static inline int kont_bpe_has_special_first_byte(const kont_tokenizer_t *t, unsigned char b) {
    if (!t || t->num_specials == 0u) return 0;
    return (int)((t->special_first_byte[b >> 6u] >> (b & 63u)) & 1ULL);
}

uint32_t kont_bpe_decode_utf8_cp(const char *s, size_t len, size_t *consumed);
int32_t  kont_bpe_vocab_ht_get(const kont_tokenizer_t *t, const char *key, uint32_t key_len);
int      kont_bpe_merge_ht_get(const kont_tokenizer_t *t, uint32_t a, uint32_t b,
                               uint32_t *rank_out, uint32_t *merged_out);
kont_tokenizer_t *kont_bpe_alloc_empty(void);
void     kont_bpe_register_token(kont_tokenizer_t *t, uint32_t id, const char *tok_str, size_t len);
void     kont_bpe_register_merge(kont_tokenizer_t *t, const char *a, size_t alen,
                                 const char *b, size_t blen, uint32_t rank);
void     kont_dfa_vocab_csr_destroy(void *csr);

int32_t  kont_hf_bpe_encode_into(const kont_tokenizer_t *t, const char *text, size_t text_len,
                                 int32_t *out_ids, int32_t max_ids);
uint32_t kont_hf_bpe_filter_ban_substr(const kont_tokenizer_t *t, kont_bitset_t *bs, const char *substr);
uint32_t kont_hf_bpe_filter_allow_ascii_sql(const kont_tokenizer_t *t, kont_bitset_t *bs);

#endif /* KONT_BPE_INTERNAL_H */

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal definitions for the lock-free stateless HuggingFace Byte-Level BPE
 * tokenizer plugin (`csrc/tokenizers/`). Zero mutable encode buffers: all
 * encoding uses caller-supplied stack/thread-local output arrays.
 */

#ifndef KONT_BPE_INTERNAL_H
#define KONT_BPE_INTERNAL_H

#include "kont_abi.h"
#include <stdatomic.h>
#include <string.h>

static inline void kont_bitset_clear_all(kont_bitset_t *bs) {
    if (bs && bs->words && bs->n_words > 0u) {
        memset(bs->words, 0, (size_t)bs->n_words * sizeof(uint64_t));
    }
}
static inline void kont_bitset_allow(kont_bitset_t *bs, uint32_t token_id) {
    if (bs && bs->words && token_id < bs->vocab_size) {
        bs->words[token_id >> 6u] |= (1ULL << (token_id & 63u));
    }
}
static inline void kont_bitset_ban(kont_bitset_t *bs, uint32_t token_id) {
    if (bs && bs->words && token_id < bs->vocab_size) {
        bs->words[token_id >> 6u] &= ~(1ULL << (token_id & 63u));
    }
}
kont_tokenizer_t *kont_tok_load_gguf(const char *path);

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
    uint8_t               is_spm_utf8;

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

    /* Byte-DFA CSR lives in pure Scheme (`runtime/emmu-kv/byte-dfa.ss`, ADR-0189). */

    /* M16a: Lazily-published lock-free O(1) 256-byte -> token-ID cache (0 heap alloc,
     * keyed by `num_tokens` via `kont_m16_bpe_byte_cache_fresh`). */
    _Atomic uint32_t      byte_tok_ready_ntok;
    _Atomic int32_t       byte_to_tok_id[256];
};

static inline uint64_t kont_bpe_hash_u64(uint64_t x) {
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33;
    x *= 0xc4ceb9fe1a85ec53ULL;
    x ^= x >> 33;
    return x ? x : 1ULL;
}

static inline int kont_bpe_merge_ht_get_inline(const kont_tokenizer_t *t, uint32_t a, uint32_t b,
                                               uint32_t *rank_out, uint32_t *merged_out) {
    uint64_t pk = ((uint64_t)a << 32) | (uint64_t)b;
    uint32_t mask = t->merge_ht_mask;
    uint32_t idx = (uint32_t)kont_bpe_hash_u64(pk) & mask;
    for (uint32_t probe = 0u; probe <= mask; ++probe) {
        uint32_t r = t->merge_ht[idx].rank;
        if (r == TOK_HASH_EMPTY) return 0;
        if (t->merge_ht[idx].pair_key == pk) {
            *rank_out = r;
            *merged_out = t->merge_ht[idx].merged_id;
            return 1;
        }
        idx = (idx + 1u) & mask;
    }
    return 0;
}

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
/* Byte-DFA CSR retired into pure Scheme (ADR-0189). */

int32_t  kont_hf_bpe_encode_into(const kont_tokenizer_t *t, const char *text, size_t text_len,
                                 int32_t *out_ids, int32_t max_ids);
uint32_t kont_hf_bpe_filter_ban_substr(const kont_tokenizer_t *t, kont_bitset_t *bs, const char *substr);
uint32_t kont_hf_bpe_filter_allow_ascii_sql(const kont_tokenizer_t *t, kont_bitset_t *bs);

#endif /* KONT_BPE_INTERNAL_H */

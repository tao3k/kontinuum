/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal Hardware/OS Sidecar ABI (`csrc/include/kont_abi.h`, ADR-0198).
 *
 * All model, engine, batch, arena, format, plan-bytecode, WBT, KDT, and sampler
 * orchestration lives in pure Gerbil/Gambit Scheme (`std/` + `runtime/`).
 * This header exposes strictly:
 *   1. Vocab bitset POD view for stateless tokenizer substring filtering
 *   2. Stateless BPE tokenizer C codec (`csrc/tokenizers/`)
 *   3. Hardware Metal MSL evaluator & blind capability primitives (`kont_abi_eval_slice.h`)
 */

#ifndef KONT_ABI_H
#define KONT_ABI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_bitset {
    uint32_t  vocab_size;
    uint32_t  n_words;
    uint64_t *words;
} kont_bitset_t;

typedef struct kont_tokenizer kont_tokenizer_t;

typedef struct kont_tok_ops {
    const char *name;
    int32_t   (*encode_into)(const kont_tokenizer_t *tok, const char *text, size_t text_len,
                             int32_t *out_ids, int32_t max_ids);
    const char *(*decode_piece)(const kont_tokenizer_t *tok, int32_t token_id);
    uint32_t  (*vocab_size)(const kont_tokenizer_t *tok);
    int32_t   (*eos_id)(const kont_tokenizer_t *tok);
    uint32_t  (*filter_ban_substr)(const kont_tokenizer_t *tok, kont_bitset_t *bs, const char *substr);
    uint32_t  (*filter_allow_ascii_sql)(const kont_tokenizer_t *tok, kont_bitset_t *bs);
    void      (*destroy)(kont_tokenizer_t *tok);
} kont_tok_ops_t;

kont_tokenizer_t *kont_tok_load(const char *tokenizer_path);
kont_tokenizer_t *kont_tok_create_synthetic_bpe(void);
uint32_t          kont_bpe_decode_utf8_cp_packed(const uint8_t *buf, uint32_t len);
void              kont_tok_destroy(kont_tokenizer_t *tok);
uint32_t          kont_tok_vocab_size(const kont_tokenizer_t *tok);
int32_t           kont_tok_eos_id(const kont_tokenizer_t *tok);
int32_t           kont_tok_encode_into(const kont_tokenizer_t *tok, const char *text, size_t text_len,
                                       int32_t *out_ids, int32_t max_ids);
int32_t           kont_tok_encode(const kont_tokenizer_t *tok, const char *text,
                                  int32_t *out_ids, int32_t max_ids);
const char       *kont_tok_decode_piece(const kont_tokenizer_t *tok, int32_t token_id);
int32_t           kont_tok_special_ids(const kont_tokenizer_t *tok, int32_t *out_ids, uint32_t max_ids);
uint32_t          kont_tok_filter_bitset_ban_substr(const kont_tokenizer_t *tok,
                                                    kont_bitset_t *bs, const char *substr);
uint32_t          kont_tok_filter_bitset_allow_ascii_sql(const kont_tokenizer_t *tok,
                                                         kont_bitset_t *bs);

#ifdef __cplusplus
}
#endif

#endif /* KONT_ABI_H */

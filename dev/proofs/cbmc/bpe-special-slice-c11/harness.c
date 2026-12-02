/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Lock-Free Stateless BPE Tokenizer Core Invariants (`bpe_internal.h`,
 *   `hf_bpe_loader.c`, `gguf_vocab.c`, `hf_bpe_encode.c`):
 *     1. 256-bit `special_first_mask` O(1) filter covers non-'<' specials (`[INST]`, `[/INST]`, `[BOS]`).
 *     2. GGUF control-token classifier recognizes 3-byte `<s>`, `</s>`, `[INST]`, `[/INST]`.
 *     3. Strict RFC 3629 `kont_bpe_decode_utf8_cp` rejects empty/overlong/surrogate/bad-continuation
 *        sequences without ever advancing past 1 byte and swallowing an adjacent special token.
 *     4. Bounded BPE chunk capacity & `max_ids` guard prevent integer wraparound and OOB writes.
 *
 * CBMC_FLAGS: -I csrc/tokenizers --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 20
 * CBMC_MUTANTS: MUTANT_ONLY_LT_SPECIAL MUTANT_SKIP_3BYTE_BOS MUTANT_BAD_UTF8_SWALLOW MUTANT_SKIP_CAP_BOUND
 */

#include <assert.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "kont_abi.h"
#include "bpe_internal.h"

extern uint8_t  nondet_uint8(void);
extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);

/* Exact C11 copy of hardened `kont_bpe_decode_utf8_cp` (`csrc/tokenizers/hf_bpe_loader.c`). */
static uint32_t checked_decode_utf8_cp(const char *s, size_t len, size_t *consumed) {
    if (!s || len == 0u) {
        if (consumed) *consumed = 0u;
        return 0u;
    }
    unsigned char c0 = (unsigned char)s[0];
    if (c0 < 0x80u) { *consumed = 1u; return c0; }
#ifdef MUTANT_BAD_UTF8_SWALLOW
    if ((c0 & 0xE0u) == 0xC0u && len >= 2u) {
        *consumed = 2u;
        return ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)((unsigned char)s[1] & 0x3Fu);
    }
#else
    if ((c0 & 0xE0u) == 0xC0u && len >= 2u) {
        unsigned char c1 = (unsigned char)s[1];
        if ((c1 & 0xC0u) == 0x80u) {
            uint32_t cp = ((uint32_t)(c0 & 0x1Fu) << 6) | (uint32_t)(c1 & 0x3Fu);
            if (cp >= 0x80u) { *consumed = 2u; return cp; }
        }
    }
    if ((c0 & 0xF0u) == 0xE0u && len >= 3u) {
        unsigned char c1 = (unsigned char)s[1];
        unsigned char c2 = (unsigned char)s[2];
        if ((c1 & 0xC0u) == 0x80u && (c2 & 0xC0u) == 0x80u) {
            uint32_t cp = ((uint32_t)(c0 & 0x0Fu) << 12) |
                          ((uint32_t)(c1 & 0x3Fu) << 6) |
                          (uint32_t)(c2 & 0x3Fu);
            if (cp >= 0x800u && !(cp >= 0xD800u && cp <= 0xDFFFu)) {
                *consumed = 3u;
                return cp;
            }
        }
    }
    if ((c0 & 0xF8u) == 0xF0u && len >= 4u) {
        unsigned char c1 = (unsigned char)s[1];
        unsigned char c2 = (unsigned char)s[2];
        unsigned char c3 = (unsigned char)s[3];
        if ((c1 & 0xC0u) == 0x80u && (c2 & 0xC0u) == 0x80u && (c3 & 0xC0u) == 0x80u) {
            uint32_t cp = ((uint32_t)(c0 & 0x07u) << 18) |
                          ((uint32_t)(c1 & 0x3Fu) << 12) |
                          ((uint32_t)(c2 & 0x3Fu) << 6) |
                          (uint32_t)(c3 & 0x3Fu);
            if (cp >= 0x10000u && cp <= 0x10FFFFu) {
                *consumed = 4u;
                return cp;
            }
        }
    }
#endif
    *consumed = 1u;
    return c0;
}

/* Exact C11 copy of `gguf_looks_like_control_token` (`csrc/tokenizers/gguf_vocab.c`). */
static int checked_gguf_control_token(const char *s, size_t len) {
#ifdef MUTANT_SKIP_3BYTE_BOS
    if (!s || len < 4u) return 0;
#else
    if (!s || len < 3u) return 0;
#endif
    if (len >= 4u && s[0] == '<' && s[1] == '|' && s[len - 2u] == '|' && s[len - 1u] == '>') return 1;
    if ((len == 3u && memcmp(s, "<s>", 3u) == 0) ||
        (len == 4u && memcmp(s, "</s>", 4u) == 0)) return 1;
    if ((len == 6u && memcmp(s, "[INST]", 6u) == 0) ||
        (len == 7u && memcmp(s, "[/INST]", 7u) == 0) ||
        (len == 5u && (memcmp(s, "[BOS]", 5u) == 0 || memcmp(s, "[EOS]", 5u) == 0))) return 1;
    return 0;
}

/* Exact bounded output-cap emitter mirroring `bpe_encode_chunk` (`csrc/tokenizers/hf_bpe_encode.c`). */
static int32_t checked_emit_bounded(const int32_t *src, size_t len, int32_t *out_ids, int32_t max_ids) {
    if (len == 0u || max_ids <= 0) return 0;
    if (len > (size_t)INT32_MAX - 4u) return 0;
    int32_t emitted = (int32_t)len;
#ifndef MUTANT_SKIP_CAP_BOUND
    if (emitted > max_ids) emitted = max_ids;
#endif
    for (int32_t i = 0; i < emitted; ++i) {
        out_ids[i] = src[i];
    }
    return emitted;
}

int main(void) {
    /* 1. 256-bit `special_first_byte` covers arbitrary starting bytes including '[' and '<'. */
    kont_tokenizer_t tok;
    memset(&tok, 0, sizeof(tok));
    tok.num_specials = 2u;
    kont_bpe_mark_special_first_byte(&tok, (unsigned char)'<');
    kont_bpe_mark_special_first_byte(&tok, (unsigned char)'[');

    unsigned char sym_b = nondet_uint8();
#ifdef MUTANT_ONLY_LT_SPECIAL
    int has_inst = ('[' == '<') ? 1 : 0;
#else
    int has_inst = kont_bpe_has_special_first_byte(&tok, (unsigned char)'[');
#endif
    assert(has_inst == 1);
    assert(kont_bpe_has_special_first_byte(&tok, (unsigned char)'<') == 1);
    if (sym_b != (unsigned char)'<' && sym_b != (unsigned char)'[') {
        assert(kont_bpe_has_special_first_byte(&tok, sym_b) == 0);
    }

    /* 2. GGUF control-token classifier covers 3-byte `<s>` and `[INST]` / `[/INST]`. */
    assert(checked_gguf_control_token("<s>", 3u) == 1);
    assert(checked_gguf_control_token("</s>", 4u) == 1);
    assert(checked_gguf_control_token("[INST]", 6u) == 1);
    assert(checked_gguf_control_token("[/INST]", 7u) == 1);
    assert(checked_gguf_control_token("<|im_end|>", 10u) == 1);
    assert(checked_gguf_control_token("hi", 2u) == 0);

    /* 3. Strict RFC 3629 UTF-8 decoder: symbolic 4-byte buffer ALWAYS satisfies
     *    1 <= consumed <= len, rejects overlongs/surrogates/non-continuations,
     *    and never swallows `[INST]` following malformed `0xC0` or `0xC2`. */
    size_t empty_adv = 99u;
    assert(checked_decode_utf8_cp("", 0u, &empty_adv) == 0u && empty_adv == 0u);

    const char bad_seq[3] = { (char)0xC2u, '[', 'I' };
    size_t bad_adv = 0u;
    uint32_t bad_cp = checked_decode_utf8_cp(bad_seq, 3u, &bad_adv);
    assert(bad_adv == 1u && bad_cp == 0xC2u);

    const char overlong_seq[2] = { (char)0xC0u, (char)0x80u };
    size_t ol_adv = 0u;
    assert(checked_decode_utf8_cp(overlong_seq, 2u, &ol_adv) == 0xC0u && ol_adv == 1u);

    char sym_buf[4];
    sym_buf[0] = (char)nondet_uint8();
    sym_buf[1] = (char)nondet_uint8();
    sym_buf[2] = (char)nondet_uint8();
    sym_buf[3] = (char)nondet_uint8();
    size_t sym_len = (size_t)(1u + (nondet_uint32() & 3u));
    size_t sym_adv = 0u;
    uint32_t sym_cp = checked_decode_utf8_cp(sym_buf, sym_len, &sym_adv);
    assert(sym_adv >= 1u && sym_adv <= sym_len && sym_adv <= 4u);
    if (sym_adv > 1u) {
        assert(sym_cp <= 0x10FFFFu);
        assert(!(sym_cp >= 0xD800u && sym_cp <= 0xDFFFu));
    }

    /* 4. Bounded output-cap emission never overflows `out_ids[max_ids]`. */
    int32_t src_toks[8] = { 1, 2, 3, 4, 5, 6, 7, 8 };
    int32_t out_buf[4]  = { 0, 0, 0, 0 };
    size_t  n_in        = (size_t)(nondet_uint32() % 9u);
    int32_t cap         = (int32_t)(nondet_uint32() % 5u);
    int32_t emitted     = checked_emit_bounded(src_toks, n_in, out_buf, cap);
    assert(emitted >= 0 && emitted <= cap && (size_t)emitted <= n_in);
    return 0;
}

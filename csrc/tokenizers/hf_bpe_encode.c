/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lock-free stateless Byte-Level BPE pre-tokenizer, greedy rank-ordered BPE
 * encoder, and 151,936-token bitset contract filters (ADR-0006).
 * Safe for concurrent invocation across arbitrary True-SMP OS threads with
 * zero locks and zero mutable tokenizer state.
 */

#include "bpe_internal.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

static int is_qwen_letter(uint32_t cp) {
    if ((cp >= 'A' && cp <= 'Z') || (cp >= 'a' && cp <= 'z')) return 1;
    if (cp >= 0xC0u && cp != 0xD7u && cp != 0xF7u &&
        !(cp >= 0x2000u && cp <= 0x206Fu) &&
        !(cp >= 0x3000u && cp <= 0x303Fu) &&
        !(cp >= 0xFF00u && cp <= 0xFF0Fu) &&
        !(cp >= 0xFF1Au && cp <= 0xFF20u)) {
        return 1;
    }
    return 0;
}

static int is_qwen_digit(uint32_t cp) { return (cp >= '0' && cp <= '9'); }

static int is_qwen_space(uint32_t cp) {
    return (cp == ' ' || cp == '\t' || cp == '\n' || cp == '\r' || cp == '\v' || cp == '\f');
}

static int32_t bpe_encode_chunk(const kont_tokenizer_t *t, const char *chunk, size_t len,
                                int32_t *out_ids, int32_t max_ids) {
    if (len == 0u || max_ids <= 0 || len > (size_t)UINT32_MAX - 4u) return 0;
    uint32_t cap = (uint32_t)len + 4u;
    int32_t stack_ids[256];
    int32_t *ids = (cap <= 256u) ? stack_ids : (int32_t *)malloc((size_t)cap * sizeof(int32_t));
    if (!ids) return 0;

    uint32_t n = 0;
    for (size_t i = 0; i < len; ++i) {
        unsigned char b = (unsigned char)chunk[i];
        int32_t id = kont_bpe_vocab_ht_get(t, t->byte_to_utf8[b], t->byte_to_utf8_len[b]);
        if (id >= 0) ids[n++] = id;
    }

    while (n >= 2u) {
        uint32_t best_rank = TOK_HASH_EMPTY;
        uint32_t best_merged = 0;
        uint32_t best_pos = 0;
        for (uint32_t i = 0; i + 1u < n; ++i) {
            uint32_t r = 0, m = 0;
            if (kont_bpe_merge_ht_get(t, (uint32_t)ids[i], (uint32_t)ids[i + 1u], &r, &m)) {
                if (r < best_rank) {
                    best_rank = r;
                    best_merged = m;
                    best_pos = i;
                }
            }
        }
        if (best_rank == TOK_HASH_EMPTY) break;
        ids[best_pos] = (int32_t)best_merged;
        for (uint32_t j = best_pos + 1u; j + 1u < n; ++j) ids[j] = ids[j + 1u];
        n--;
    }

    int32_t emitted = (int32_t)n;
    if (emitted > max_ids) emitted = max_ids;
    for (int32_t i = 0; i < emitted; ++i) out_ids[i] = ids[i];
    if (ids != stack_ids) free(ids);
    return emitted;
}

static size_t match_contraction(const char *s, size_t rem) {
    if (rem < 2 || s[0] != '\'') return 0;
    char c1 = (char)tolower((unsigned char)s[1]);
    if (c1 == 's' || c1 == 't' || c1 == 'm' || c1 == 'd') return 2;
    if (rem >= 3) {
        char c2 = (char)tolower((unsigned char)s[2]);
        if ((c1 == 'r' && c2 == 'e') || (c1 == 'v' && c2 == 'e') || (c1 == 'l' && c2 == 'l')) return 3;
    }
    return 0;
}

static int32_t encode_plain_span(const kont_tokenizer_t *t, const char *s, size_t len,
                                 int32_t *out_ids, int32_t max_ids) {
    int32_t total = 0;
    size_t i = 0;
    while (i < len && total < max_ids) {
        size_t chunk_len = 0;
        size_t adv = 0;
        uint32_t cp = kont_bpe_decode_utf8_cp(s + i, len - i, &adv);

        size_t cl = match_contraction(s + i, len - i);
        if (cl > 0) {
            chunk_len = cl;
        } else if (is_qwen_letter(cp)) {
            size_t j = i + adv;
            while (j < len) {
                size_t a2 = 0;
                uint32_t cp2 = kont_bpe_decode_utf8_cp(s + j, len - j, &a2);
                if (!is_qwen_letter(cp2)) break;
                j += a2;
            }
            chunk_len = j - i;
        } else if (cp != '\r' && cp != '\n' && !is_qwen_digit(cp) && i + adv < len) {
            size_t a2 = 0;
            uint32_t cp2 = kont_bpe_decode_utf8_cp(s + i + adv, len - (i + adv), &a2);
            if (is_qwen_letter(cp2)) {
                size_t j = i + adv + a2;
                while (j < len) {
                    size_t a3 = 0;
                    uint32_t cp3 = kont_bpe_decode_utf8_cp(s + j, len - j, &a3);
                    if (!is_qwen_letter(cp3)) break;
                    j += a3;
                }
                chunk_len = j - i;
            }
        }

        if (chunk_len == 0 && is_qwen_digit(cp)) chunk_len = adv;

        if (chunk_len == 0) {
            size_t start_p = i;
            if (cp == ' ' && i + 1u < len) {
                size_t a2 = 0;
                uint32_t cp2 = kont_bpe_decode_utf8_cp(s + i + 1u, len - (i + 1u), &a2);
                if (!is_qwen_space(cp2) && !is_qwen_letter(cp2) && !is_qwen_digit(cp2)) start_p = i + 1u;
            }
            size_t a0 = 0;
            uint32_t cp0 = kont_bpe_decode_utf8_cp(s + start_p, len - start_p, &a0);
            if (!is_qwen_space(cp0) && !is_qwen_letter(cp0) && !is_qwen_digit(cp0)) {
                size_t j = start_p + a0;
                while (j < len) {
                    size_t a2 = 0;
                    uint32_t cp2 = kont_bpe_decode_utf8_cp(s + j, len - j, &a2);
                    if (is_qwen_space(cp2) || is_qwen_letter(cp2) || is_qwen_digit(cp2)) break;
                    j += a2;
                }
                while (j < len && (s[j] == '\r' || s[j] == '\n')) ++j;
                chunk_len = j - i;
            }
        }

        if (chunk_len == 0 && is_qwen_space(cp)) {
            size_t j = i;
            size_t last_nl = 0;
            int has_nl = 0;
            while (j < len && is_qwen_space((unsigned char)s[j])) {
                if (s[j] == '\r' || s[j] == '\n') { has_nl = 1; last_nl = j + 1u; }
                ++j;
            }
            if (has_nl) chunk_len = last_nl - i;
            else if (j < len && j - i > 1u) chunk_len = (j - i) - 1u;
            else chunk_len = j - i;
        }

        if (chunk_len == 0u) chunk_len = adv;
        if (chunk_len == 0u) break;
        total += bpe_encode_chunk(t, s + i, chunk_len, out_ids + total, max_ids - total);
        i += chunk_len;
    }
    return total;
}

int32_t kont_hf_bpe_encode_into(const kont_tokenizer_t *t, const char *text, size_t len,
                                int32_t *out_ids, int32_t max_ids) {
    if (!t || !text || !out_ids || max_ids <= 0) return 0;
    int32_t total = 0;
    size_t span_start = 0;
    size_t i = 0;
    while (i < len && total < max_ids) {
        int32_t matched_id = -1;
        uint32_t matched_len = 0;
        if (t->num_specials > 0u &&
            kont_bpe_has_special_first_byte(t, (unsigned char)text[i])) {
            for (uint32_t s = 0; s < t->num_specials; ++s) {
                uint32_t sl = t->specials[s].len;
                if (sl > matched_len && i + sl <= len &&
                    memcmp(text + i, t->specials[s].content, sl) == 0) {
                    matched_len = sl;
                    matched_id = t->specials[s].id;
                }
            }
        }
        if (matched_id >= 0) {
            if (i > span_start) {
                total += encode_plain_span(t, text + span_start, i - span_start,
                                           out_ids + total, max_ids - total);
            }
            if (total < max_ids) out_ids[total++] = matched_id;
            i += matched_len;
            span_start = i;
        } else {
            ++i;
        }
    }
    if (len > span_start && total < max_ids) {
        total += encode_plain_span(t, text + span_start, len - span_start,
                                   out_ids + total, max_ids - total);
    }
    return total;
}

uint32_t kont_hf_bpe_filter_ban_substr(const kont_tokenizer_t *t,
                                       kont_bitset_t *bs,
                                       const char *substr) {
    if (!t || !bs || !substr || substr[0] == '\0') return 0;
    uint32_t banned = 0;
    uint32_t lim = (t->num_tokens < bs->vocab_size) ? t->num_tokens : bs->vocab_size;
    for (uint32_t id = 0; id < lim; ++id) {
        const char *piece = t->id_to_utf8[id];
        if (piece && strstr(piece, substr) != NULL) {
            kont_bitset_ban(bs, id);
            banned++;
        }
    }
    return banned;
}

uint32_t kont_hf_bpe_filter_allow_ascii_sql(const kont_tokenizer_t *t, kont_bitset_t *bs) {
    if (!t || !bs) return 0;
    kont_bitset_clear_all(bs);
    uint32_t allowed = 0;
    uint32_t lim = (t->num_tokens < bs->vocab_size) ? t->num_tokens : bs->vocab_size;
    for (uint32_t id = 0; id < lim; ++id) {
        if ((int32_t)id == t->eos_id) {
            kont_bitset_allow(bs, id);
            allowed++;
            continue;
        }
        const char *piece = t->id_to_utf8[id];
        uint32_t plen = t->id_to_utf8_len[id];
        if (!piece || plen == 0) continue;
        int ok = 1;
        for (uint32_t j = 0; j < plen; ++j) {
            unsigned char c = (unsigned char)piece[j];
            if (!(isalnum(c) || c == ' ' || c == '\n' || c == '_' || c == ',' ||
                  c == '.' || c == ';' || c == '=' || c == '>' || c == '<' ||
                  c == '\'' || c == '(' || c == ')' || c == '*' || c == '-')) {
                ok = 0;
                break;
            }
        }
        if (ok) {
            kont_bitset_allow(bs, id);
            allowed++;
        }
    }
    return allowed;
}

int32_t kont_tok_encode_into(const kont_tokenizer_t *t, const char *text, size_t text_len,
                             int32_t *out_ids, int32_t max_ids) {
    if (!t || !t->ops || !t->ops->encode_into) return 0;
    return t->ops->encode_into(t, text, text_len, out_ids, max_ids);
}

int32_t kont_tok_encode(const kont_tokenizer_t *t, const char *text,
                        int32_t *out_ids, int32_t max_ids) {
    if (!text) return 0;
    return kont_tok_encode_into(t, text, strlen(text), out_ids, max_ids);
}

uint32_t kont_tok_filter_bitset_ban_substr(const kont_tokenizer_t *t,
                                           kont_bitset_t *bs,
                                           const char *substr) {
    if (!t || !t->ops || !t->ops->filter_ban_substr) return 0;
    return t->ops->filter_ban_substr(t, bs, substr);
}

uint32_t kont_tok_filter_bitset_allow_ascii_sql(const kont_tokenizer_t *t, kont_bitset_t *bs) {
    if (!t || !t->ops || !t->ops->filter_allow_ascii_sql) return 0;
    return t->ops->filter_allow_ascii_sql(t, bs);
}

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lock-free stateless Byte-Level BPE pre-tokenizer, greedy rank-ordered BPE
 * encoder, and 151,936-token bitset contract filters (ADR-0006).
 * Safe for concurrent invocation across arbitrary True-SMP OS threads with
 * zero locks and zero mutable tokenizer state.
 */

#include "bpe_internal.h"
#include "kont_hotpath_kernels.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int32_t  tok;
    int32_t  prev;
    int32_t  next;
    uint32_t ver;
} bpe_node_t;

typedef struct {
    uint32_t rank;
    uint32_t pos;
    int32_t  right;
    uint32_t ver_l;
    uint32_t ver_r;
    uint32_t merged_id;
} bpe_heap_entry_t;

static inline uint32_t decode_utf8_fast(const char *s, size_t len, size_t *consumed) {
    if (len > 0u && kont_m16_bpe_ascii_fast((uint8_t)s[0])) {
        *consumed = 1u;
        return (uint32_t)(uint8_t)s[0];
    }
    return kont_bpe_decode_utf8_cp(s, len, consumed);
}

/* M16a: Lazily populate the lock-free O(1) 256-byte -> token-ID table once per
 * tokenizer metadata version (`t->num_tokens`). Data-race-free under C11. */
static inline int ensure_byte_tok_cache(const kont_tokenizer_t *t) {
    uint32_t ntok = t->num_tokens;
    if (ntok == 0u) return 0;
    uint32_t ready = atomic_load_explicit(&t->byte_tok_ready_ntok, memory_order_acquire);
    if (kont_m16_bpe_byte_cache_fresh(ready, ntok)) return 1;
    kont_tokenizer_t *mt = (kont_tokenizer_t *)t;
    for (uint32_t b = 0u; b < 256u; ++b) {
        int32_t id = kont_bpe_vocab_ht_get(t, t->byte_to_utf8[b], t->byte_to_utf8_len[b]);
        atomic_store_explicit(&mt->byte_to_tok_id[b], id, memory_order_relaxed);
    }
    atomic_store_explicit(&mt->byte_tok_ready_ntok, ntok, memory_order_release);
    return 1;
}

static inline void bpe_heap_push(bpe_heap_entry_t *heap, uint32_t *heap_sz,
                                 uint32_t heap_cap, bpe_heap_entry_t e) {
    uint32_t idx = *heap_sz;
    if (idx >= heap_cap) return;
    *heap_sz = idx + 1u;
    while (idx > 0u) {
        uint32_t parent = (idx - 1u) >> 1u;
        if (!kont_m16_bpe_heap_entry_better(e.rank, e.pos, heap[parent].rank, heap[parent].pos)) {
            break;
        }
        heap[idx] = heap[parent];
        idx = parent;
    }
    heap[idx] = e;
}

static inline bpe_heap_entry_t bpe_heap_pop(bpe_heap_entry_t *heap, uint32_t *heap_sz) {
    bpe_heap_entry_t top = heap[0];
    uint32_t sz = *heap_sz - 1u;
    *heap_sz = sz;
    if (sz > 0u) {
        bpe_heap_entry_t last = heap[sz];
        uint32_t idx = 0u;
        for (;;) {
            uint32_t lc = (idx << 1u) + 1u;
            if (lc >= sz) break;
            uint32_t rc = lc + 1u;
            uint32_t best = lc;
            if (rc < sz &&
                kont_m16_bpe_heap_entry_better(heap[rc].rank, heap[rc].pos,
                                               heap[lc].rank, heap[lc].pos)) {
                best = rc;
            }
            if (!kont_m16_bpe_heap_entry_better(heap[best].rank, heap[best].pos,
                                                last.rank, last.pos)) {
                break;
            }
            heap[idx] = heap[best];
            idx = best;
        }
        heap[idx] = last;
    }
    return top;
}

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

/* M16a: Stack incremental pair-cache fast path for short chunks (`2 <= n <= 24`, 0 malloc). */
static int32_t bpe_encode_chunk_small(const kont_tokenizer_t *t, int32_t *ids, uint32_t n,
                                      int32_t *out_ids, int32_t max_ids) {
    uint32_t pair_rank[KONT_M16_SMALL_CHUNK_CAP];
    uint32_t pair_merged[KONT_M16_SMALL_CHUNK_CAP];
    for (uint32_t i = 0u; i + 1u < n; ++i) {
        uint32_t r = 0u, m = 0u;
        if (kont_bpe_merge_ht_get_inline(t, (uint32_t)ids[i], (uint32_t)ids[i + 1u], &r, &m)) {
            pair_rank[i] = r;
            pair_merged[i] = m;
        } else {
            pair_rank[i] = TOK_HASH_EMPTY;
            pair_merged[i] = 0u;
        }
    }
    while (n >= 2u) {
        uint32_t best_rank = TOK_HASH_EMPTY;
        uint32_t best_pos = 0u;
        uint32_t n_pairs = n - 1u;
        for (uint32_t i = 0u; i < n_pairs; ++i) {
            uint32_t r = pair_rank[i];
            if (r < best_rank) {
                best_rank = r;
                best_pos = i;
            }
        }
        if (best_rank == TOK_HASH_EMPTY) break;
        ids[best_pos] = (int32_t)pair_merged[best_pos];
        for (uint32_t j = best_pos + 1u; j + 1u < n; ++j) {
            ids[j] = ids[j + 1u];
        }
        for (uint32_t j = best_pos + 1u; j + 1u < n_pairs; ++j) {
            pair_rank[j] = pair_rank[j + 1u];
            pair_merged[j] = pair_merged[j + 1u];
        }
        n--;
        if (best_pos > 0u) {
            uint32_t r = 0u, m = 0u;
            if (kont_bpe_merge_ht_get_inline(t, (uint32_t)ids[best_pos - 1u],
                                             (uint32_t)ids[best_pos], &r, &m)) {
                pair_rank[best_pos - 1u] = r;
                pair_merged[best_pos - 1u] = m;
            } else {
                pair_rank[best_pos - 1u] = TOK_HASH_EMPTY;
                pair_merged[best_pos - 1u] = 0u;
            }
        }
        if (best_pos + 1u < n) {
            uint32_t r = 0u, m = 0u;
            if (kont_bpe_merge_ht_get_inline(t, (uint32_t)ids[best_pos],
                                             (uint32_t)ids[best_pos + 1u], &r, &m)) {
                pair_rank[best_pos] = r;
                pair_merged[best_pos] = m;
            } else {
                pair_rank[best_pos] = TOK_HASH_EMPTY;
                pair_merged[best_pos] = 0u;
            }
        }
    }
    int32_t emitted = (int32_t)n;
    if (emitted > max_ids) emitted = max_ids;
    for (int32_t i = 0; i < emitted; ++i) out_ids[i] = ids[i];
    return emitted;
}

/* M16a: Exact O(N log N) doubly-linked-list + lazy-versioned binary min-heap encoder
 * for long chunks (`n > 24`, e.g. CJK paragraphs, code, Base64, hex, URLs).
 * Bit-for-bit identical to the naive left-to-right O(N^2) scan (`REQ-SHHK-9`). */
static int32_t bpe_merge_nodes_heap(const kont_tokenizer_t *t, bpe_node_t *nodes, uint32_t n,
                                    int32_t *out_ids, int32_t max_ids) {
    if (n == 0u || max_ids <= 0) return 0;
    nodes[n - 1u].next = -1;
    if (n == 1u) {
        out_ids[0] = nodes[0].tok;
        return 1;
    }
    bpe_heap_entry_t stack_heap[KONT_M16_STACK_NODES_CAP * KONT_M16_HEAP_PUSH_FACTOR];
    uint32_t heap_cap = KONT_M16_HEAP_PUSH_FACTOR * (n - 1u);
    if (!kont_m16_bpe_heap_cap_sufficient(n, heap_cap)) return 0;
    bpe_heap_entry_t *heap = (heap_cap <= KONT_M16_STACK_NODES_CAP * KONT_M16_HEAP_PUSH_FACTOR)
        ? stack_heap
        : (bpe_heap_entry_t *)malloc((size_t)heap_cap * sizeof(bpe_heap_entry_t));
    if (!heap) return 0;

    uint32_t heap_sz = 0u;
    for (uint32_t i = 0u; i + 1u < n; ++i) {
        uint32_t r = 0u, m = 0u;
        if (kont_bpe_merge_ht_get_inline(t, (uint32_t)nodes[i].tok,
                                         (uint32_t)nodes[i + 1u].tok, &r, &m)) {
            bpe_heap_entry_t e = { r, i, (int32_t)(i + 1u), 0u, 0u, m };
            bpe_heap_push(heap, &heap_sz, heap_cap, e);
        }
    }

    while (heap_sz > 0u) {
        bpe_heap_entry_t e = bpe_heap_pop(heap, &heap_sz);
        uint32_t pos = e.pos;
        int32_t right = e.right;
        if (right < 0 || (uint32_t)right >= n) continue;
        if (!kont_m16_bpe_pair_live(nodes[pos].ver, e.ver_l, nodes[pos].next,
                                    right, nodes[right].ver, e.ver_r)) {
            continue;
        }
        int32_t left_nb = nodes[pos].prev;
        int32_t right_nb = nodes[right].next;
        nodes[pos].tok = (int32_t)e.merged_id;
        nodes[pos].ver++;
        nodes[pos].next = right_nb;
        nodes[right].ver++;
        nodes[right].prev = -1;
        nodes[right].next = -1;
        if (right_nb >= 0) nodes[right_nb].prev = (int32_t)pos;

        if (left_nb >= 0) {
            uint32_t r = 0u, m = 0u;
            if (kont_bpe_merge_ht_get_inline(t, (uint32_t)nodes[left_nb].tok,
                                             (uint32_t)nodes[pos].tok, &r, &m)) {
                bpe_heap_entry_t ne = {
                    r, (uint32_t)left_nb, (int32_t)pos,
                    nodes[left_nb].ver, nodes[pos].ver, m
                };
                bpe_heap_push(heap, &heap_sz, heap_cap, ne);
            }
        }
        if (right_nb >= 0) {
            uint32_t r = 0u, m = 0u;
            if (kont_bpe_merge_ht_get_inline(t, (uint32_t)nodes[pos].tok,
                                             (uint32_t)nodes[right_nb].tok, &r, &m)) {
                bpe_heap_entry_t ne = {
                    r, pos, right_nb,
                    nodes[pos].ver, nodes[right_nb].ver, m
                };
                bpe_heap_push(heap, &heap_sz, heap_cap, ne);
            }
        }
    }

    int32_t emitted = 0;
    int32_t cur = 0;
    while (cur >= 0 && emitted < max_ids) {
        out_ids[emitted++] = nodes[cur].tok;
        cur = nodes[cur].next;
    }
    if (heap != stack_heap) free(heap);
    return emitted;
}

static int32_t bpe_encode_chunk_heap(const kont_tokenizer_t *t, const char *chunk, size_t len,
                                     int use_byte_cache, int32_t *out_ids, int32_t max_ids) {
    if (len > (size_t)(INT32_MAX / KONT_M16_HEAP_PUSH_FACTOR) - 4u) return 0;
    bpe_node_t stack_nodes[KONT_M16_STACK_NODES_CAP];
    bpe_node_t *nodes = (len <= KONT_M16_STACK_NODES_CAP)
        ? stack_nodes
        : (bpe_node_t *)malloc(len * sizeof(bpe_node_t));
    if (!nodes) return 0;

    uint32_t n = 0u;
    for (size_t i = 0u; i < len; ++i) {
        unsigned char b = (unsigned char)chunk[i];
        int32_t id = use_byte_cache
            ? atomic_load_explicit(&t->byte_to_tok_id[b], memory_order_relaxed)
            : kont_bpe_vocab_ht_get(t, t->byte_to_utf8[b], t->byte_to_utf8_len[b]);
        if (id >= 0) {
            nodes[n].tok = id;
            nodes[n].prev = (int32_t)n - 1;
            nodes[n].next = (int32_t)n + 1;
            nodes[n].ver = 0u;
            n++;
        }
    }
    int32_t emitted = bpe_merge_nodes_heap(t, nodes, n, out_ids, max_ids);
    if (nodes != stack_nodes) free(nodes);
    return emitted;
}

/* SentencePiece / literal-UTF-8 BPE encoder (e.g., Gemma-4, Llama-2 SPM):
 * seeds initial symbols from literal UTF-8 codepoints with <0xNN> byte fallback,
 * then applies the GGUF BPE merge table in rank order. */
static int32_t encode_spm_utf8_span(const kont_tokenizer_t *t, const char *s, size_t len,
                                    int32_t *out_ids, int32_t max_ids) {
    if (!t || !s || len == 0u || max_ids <= 0) return 0;
    if (len > (size_t)(INT32_MAX / KONT_M16_HEAP_PUSH_FACTOR) - 4u) return 0;
    static const char hex[] = "0123456789ABCDEF";
    bpe_node_t stack_nodes[KONT_M16_STACK_NODES_CAP];
    bpe_node_t *nodes = (len <= KONT_M16_STACK_NODES_CAP)
        ? stack_nodes
        : (bpe_node_t *)malloc(len * sizeof(bpe_node_t));
    if (!nodes) return 0;

    uint32_t n = 0u;
    size_t i = 0u;
    while (i < len) {
        size_t adv = 0u;
        (void)decode_utf8_fast(s + i, len - i, &adv);
        if (adv == 0u) adv = 1u;
        int32_t id = kont_bpe_vocab_ht_get(t, s + i, (uint32_t)adv);
        if (id >= 0) {
            nodes[n].tok = id;
            nodes[n].prev = (int32_t)n - 1;
            nodes[n].next = (int32_t)n + 1;
            nodes[n].ver = 0u;
            n++;
        } else {
            for (size_t b = 0u; b < adv; ++b) {
                unsigned char ub = (unsigned char)s[i + b];
                char btok[6] = { '<', '0', 'x', hex[ub >> 4], hex[ub & 0xFu], '>' };
                int32_t bid = kont_bpe_vocab_ht_get(t, btok, 6u);
                if (bid >= 0) {
                    nodes[n].tok = bid;
                    nodes[n].prev = (int32_t)n - 1;
                    nodes[n].next = (int32_t)n + 1;
                    nodes[n].ver = 0u;
                    n++;
                }
            }
        }
        i += adv;
    }
    int32_t emitted = bpe_merge_nodes_heap(t, nodes, n, out_ids, max_ids);
    if (nodes != stack_nodes) free(nodes);
    return emitted;
}

static int32_t bpe_encode_chunk(const kont_tokenizer_t *t, const char *chunk, size_t len,
                                int use_byte_cache, int32_t *out_ids, int32_t max_ids) {
    if (len == 0u || max_ids <= 0 || len > (size_t)INT32_MAX - 4u) return 0;
    if (len <= KONT_M16_SMALL_CHUNK_CAP) {
        int32_t ids[KONT_M16_SMALL_CHUNK_CAP];
        uint32_t n = 0u;
        for (size_t i = 0u; i < len; ++i) {
            unsigned char b = (unsigned char)chunk[i];
            int32_t id = use_byte_cache
                ? atomic_load_explicit(&t->byte_to_tok_id[b], memory_order_relaxed)
                : kont_bpe_vocab_ht_get(t, t->byte_to_utf8[b], t->byte_to_utf8_len[b]);
            if (id >= 0) ids[n++] = id;
        }
        if (n == 0u) return 0;
        if (n == 1u) {
            out_ids[0] = ids[0];
            return 1;
        }
        return bpe_encode_chunk_small(t, ids, n, out_ids, max_ids);
    }
    return bpe_encode_chunk_heap(t, chunk, len, use_byte_cache, out_ids, max_ids);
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
                                 int use_byte_cache, int32_t *out_ids, int32_t max_ids) {
    int32_t total = 0;
    size_t i = 0;
    while (i < len && total < max_ids) {
        size_t chunk_len = 0;
        size_t adv = 0;
        uint32_t cp = decode_utf8_fast(s + i, len - i, &adv);

        size_t cl = match_contraction(s + i, len - i);
        if (cl > 0) {
            chunk_len = cl;
        } else if (is_qwen_letter(cp)) {
            size_t j = i + adv;
            while (j < len) {
                size_t a2 = 0;
                uint32_t cp2 = decode_utf8_fast(s + j, len - j, &a2);
                if (!is_qwen_letter(cp2)) break;
                j += a2;
            }
            chunk_len = j - i;
        } else if (cp != '\r' && cp != '\n' && !is_qwen_digit(cp) && i + adv < len) {
            size_t a2 = 0;
            uint32_t cp2 = decode_utf8_fast(s + i + adv, len - (i + adv), &a2);
            if (is_qwen_letter(cp2)) {
                size_t j = i + adv + a2;
                while (j < len) {
                    size_t a3 = 0;
                    uint32_t cp3 = decode_utf8_fast(s + j, len - j, &a3);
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
                uint32_t cp2 = decode_utf8_fast(s + i + 1u, len - (i + 1u), &a2);
                if (!is_qwen_space(cp2) && !is_qwen_letter(cp2) && !is_qwen_digit(cp2)) start_p = i + 1u;
            }
            size_t a0 = 0;
            uint32_t cp0 = decode_utf8_fast(s + start_p, len - start_p, &a0);
            if (!is_qwen_space(cp0) && !is_qwen_letter(cp0) && !is_qwen_digit(cp0)) {
                size_t j = start_p + a0;
                while (j < len) {
                    size_t a2 = 0;
                    uint32_t cp2 = decode_utf8_fast(s + j, len - j, &a2);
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

        if (chunk_len == 0u) chunk_len = (adv > 0u) ? adv : 1u;
        total += bpe_encode_chunk(t, s + i, chunk_len, use_byte_cache,
                                  out_ids + total, max_ids - total);
        i += chunk_len;
    }
    return total;
}

int32_t kont_hf_bpe_encode_into(const kont_tokenizer_t *t, const char *text, size_t len,
                                int32_t *out_ids, int32_t max_ids) {
    if (!t || !text || !out_ids || max_ids <= 0) return 0;
    int use_byte_cache = ensure_byte_tok_cache(t);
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
                total += t->is_spm_utf8
                    ? encode_spm_utf8_span(t, text + span_start, i - span_start,
                                           out_ids + total, max_ids - total)
                    : encode_plain_span(t, text + span_start, i - span_start,
                                        use_byte_cache, out_ids + total, max_ids - total);
            }
            if (total < max_ids) out_ids[total++] = matched_id;
            i += matched_len;
            span_start = i;
        } else {
            ++i;
        }
    }
    if (len > span_start && total < max_ids) {
        total += t->is_spm_utf8
            ? encode_spm_utf8_span(t, text + span_start, len - span_start,
                                   out_ids + total, max_ids - total)
            : encode_plain_span(t, text + span_start, len - span_start,
                                use_byte_cache, out_ids + total, max_ids - total);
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

/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Byte-Level DFA Constrained Decoding Engine & Lock-Free CAS
 * Per-State Vocabulary Bitset Cache.
 *
 * Concurrency & Fail-Closed Security Invariants:
 *   1. `num_states` is strictly bounded by `KONT_DFA_MAX_STATES` (65,536) with
 *      checked allocation sizes so malformed grammars cannot trigger wraparound.
 *   2. The non-EOS special-token bitmap `is_special` and `vocab_size` are pinned
 *      immortal and read-only on first mask compilation under `mu`; OOM fails
 *      closed (returning NULL rather than permitting non-EOS special tokens) and
 *      subsequent mismatched `vocab_size` calls fail closed (returning NULL).
 *   3. Cold per-state 152k/248k-token vocabulary scans execute completely lock-free
 *      into a thread-local `kont_bitset_t` and publish via C11 Release-Acquire
 *      `atomic_compare_exchange_strong_explicit`; losing threads deterministically
 *      destroy their local candidate (zero leak, zero UAF) and return the winner.
 *   4. `kont_dfa_step_token` explicitly bans non-EOS special tokens to maintain
 *      exact 1-to-1 semantic parity with `kont_dfa_get_state_mask`.
 */

#include "bpe_internal.h"
#include "kont_dfa.h"
#include "kont_hotpath_kernels.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/* M15a: 16-byte cacheline-aligned First-Byte CSR entry (8 entries / 128B line!). */
typedef struct {
    uint32_t tok_id;
    uint8_t  suf_len;     /* plen - 1; 0..7 inline, 8..254 in ext_bytes, 255 => raw tok ptr */
    uint8_t  inline_b[7]; /* piece[1..7] inline: 0 pointer chases for ~96%+ of BPE vocab! */
    uint32_t ext_off;     /* offset in `ext_bytes` when `8 <= suf_len <= 254` */
} kont_dfa_csr_entry_t;

_Static_assert(sizeof(kont_dfa_csr_entry_t) == 16u, "M15a CSR entry must be 16 B");

typedef struct {
    uint32_t              num_tokens;
    int32_t               eos_id;
    uint32_t              num_specials;
    uint32_t              n_entries;
    uint32_t              byte_offs[257];
    kont_dfa_csr_entry_t *entries;
    uint8_t              *ext_bytes;
} kont_dfa_vocab_csr_t;

void kont_dfa_vocab_csr_destroy(void *p) {
    kont_dfa_vocab_csr_t *csr = (kont_dfa_vocab_csr_t *)p;
    if (!csr) return;
    free(csr->entries);
    free(csr->ext_bytes);
    free(csr);
}

static const kont_dfa_vocab_csr_t *dfa_get_or_build_vocab_csr(const kont_tokenizer_t *tok) {
    /* Only attach immutable CSR onto real heap-managed tokenizers (`ops->destroy != NULL`)
     * so stack-allocated mock `kont_tokenizer_t` instances in C tests never leak! */
    if (!tok || !tok->ops || !tok->ops->destroy || tok->num_tokens == 0u ||
        !tok->id_to_utf8 || !tok->id_to_utf8_len) {
        return NULL;
    }
    kont_tokenizer_t *mtok = (kont_tokenizer_t *)tok;
    kont_dfa_vocab_csr_t *cur = (kont_dfa_vocab_csr_t *)atomic_load_explicit(&mtok->dfa_csr, memory_order_acquire);
    if (cur) {
        return kont_m15_dfa_csr_matches_tok(cur->num_tokens, tok->num_tokens,
                                            cur->eos_id, tok->eos_id,
                                            cur->num_specials, tok->num_specials)
            ? cur : NULL;
    }

    const uint32_t ntok = tok->num_tokens;
    const int32_t eos = tok->eos_id;
    uint8_t *sp_map = (uint8_t *)calloc((size_t)ntok, sizeof(uint8_t));
    if (!sp_map) return NULL;
    if (tok->specials) {
        for (uint32_t i = 0u; i < tok->num_specials; ++i) {
            int32_t sid = tok->specials[i].id;
            if (sid >= 0 && (uint32_t)sid < ntok && sid != eos) sp_map[sid] = 1u;
        }
    }

    uint32_t counts[256];
    memset(counts, 0, sizeof(counts));
    size_t ext_total = 0u;
    uint32_t total_entries = 0u;
    for (uint32_t id = 0u; id < ntok; ++id) {
        if ((int32_t)id == eos || sp_map[id]) continue;
        const char *piece = tok->id_to_utf8[id];
        uint32_t plen = tok->id_to_utf8_len[id];
        if (!piece || plen == 0u) continue;
        counts[(uint8_t)piece[0]]++;
        total_entries++;
        uint32_t slen = plen - 1u;
        if (!kont_m15_dfa_use_inline_suffix(slen) && slen < 255u) {
            ext_total += (size_t)slen;
        }
    }

    kont_dfa_vocab_csr_t *csr = (kont_dfa_vocab_csr_t *)calloc(1u, sizeof(*csr));
    if (!csr) { free(sp_map); return NULL; }
    csr->num_tokens = ntok;
    csr->eos_id = eos;
    csr->num_specials = tok->num_specials;
    csr->n_entries = total_entries;
    csr->entries = (total_entries > 0u)
        ? (kont_dfa_csr_entry_t *)malloc((size_t)total_entries * sizeof(kont_dfa_csr_entry_t))
        : NULL;
    csr->ext_bytes = (ext_total > 0u) ? (uint8_t *)malloc(ext_total) : NULL;
    if ((total_entries > 0u && !csr->entries) || (ext_total > 0u && !csr->ext_bytes)) {
        free(sp_map);
        kont_dfa_vocab_csr_destroy(csr);
        return NULL;
    }

    uint32_t cursor[256];
    uint32_t acc = 0u;
    for (uint32_t b = 0u; b < 256u; ++b) {
        csr->byte_offs[b] = acc;
        cursor[b] = acc;
        acc += counts[b];
    }
    csr->byte_offs[256] = acc;

    size_t ext_pos = 0u;
    for (uint32_t id = 0u; id < ntok; ++id) {
        if ((int32_t)id == eos || sp_map[id]) continue;
        const char *piece = tok->id_to_utf8[id];
        uint32_t plen = tok->id_to_utf8_len[id];
        if (!piece || plen == 0u) continue;
        uint8_t b0 = (uint8_t)piece[0];
        kont_dfa_csr_entry_t *e = &csr->entries[cursor[b0]++];
        e->tok_id = id;
        uint32_t slen = plen - 1u;
        if (kont_m15_dfa_use_inline_suffix(slen)) {
            e->suf_len = (uint8_t)slen;
            for (uint32_t j = 0u; j < slen; ++j) e->inline_b[j] = (uint8_t)piece[j + 1u];
            for (uint32_t j = slen; j < 7u; ++j) e->inline_b[j] = 0u;
            e->ext_off = 0u;
        } else if (slen < 255u) {
            e->suf_len = (uint8_t)slen;
            memset(e->inline_b, 0, sizeof(e->inline_b));
            e->ext_off = (uint32_t)ext_pos;
            memcpy(csr->ext_bytes + ext_pos, piece + 1u, (size_t)slen);
            ext_pos += (size_t)slen;
        } else {
            e->suf_len = 255u;
            memset(e->inline_b, 0, sizeof(e->inline_b));
            e->ext_off = 0u;
        }
    }
    free(sp_map);

    void *expected = NULL;
    if (atomic_compare_exchange_strong_explicit(
            &mtok->dfa_csr, &expected, csr,
            memory_order_release, memory_order_acquire)) {
        return csr;
    }
    kont_dfa_vocab_csr_destroy(csr);
    kont_dfa_vocab_csr_t *win = (kont_dfa_vocab_csr_t *)expected;
    return (win && kont_m15_dfa_csr_matches_tok(win->num_tokens, tok->num_tokens,
                                                win->eos_id, tok->eos_id,
                                                win->num_specials, tok->num_specials))
        ? win : NULL;
}

struct kont_dfa {
    uint32_t                        num_states;
    int32_t                         start_state;
    int32_t                        *trans;             /* num_states * 256, -1 = dead */
    uint8_t                        *accept;            /* num_states */
    _Atomic(const uint8_t *)        is_special;        /* immutable pinned vocab_size bitmap */
    _Atomic uint32_t                vocab_size;        /* 0 until pinned; immutable thereafter */
    _Atomic(kont_bitset_t *)       *state_masks;       /* num_states lazy bitsets (lock-free CAS) */
    _Atomic uint32_t                cached_masks;
    _Atomic uint32_t                cas_race_losses;
    pthread_mutex_t                 mu;                /* guards one-time specials pinning ONLY */
};

kont_dfa_t *kont_dfa_create(uint32_t num_states, int32_t start_state) {
    if (num_states == 0u || num_states > KONT_DFA_MAX_STATES ||
        start_state < 0 || (uint32_t)start_state >= num_states) {
        return NULL;
    }
    kont_dfa_t *dfa = (kont_dfa_t *)calloc(1u, sizeof(kont_dfa_t));
    if (!dfa) return NULL;
    size_t tcount = (size_t)num_states * 256u;
    dfa->trans = (int32_t *)malloc(tcount * sizeof(int32_t));
    dfa->accept = (uint8_t *)calloc(num_states, sizeof(uint8_t));
    dfa->state_masks = (_Atomic(kont_bitset_t *) *)calloc(num_states, sizeof(_Atomic(kont_bitset_t *)));
    if (!dfa->trans || !dfa->accept || !dfa->state_masks) {
        free(dfa->trans);
        free(dfa->accept);
        free(dfa->state_masks);
        free(dfa);
        return NULL;
    }
    for (size_t i = 0u; i < tcount; ++i) dfa->trans[i] = -1;
    for (uint32_t i = 0u; i < num_states; ++i) atomic_init(&dfa->state_masks[i], NULL);
    atomic_init(&dfa->is_special, NULL);
    atomic_init(&dfa->vocab_size, 0u);
    atomic_init(&dfa->cached_masks, 0u);
    atomic_init(&dfa->cas_race_losses, 0u);
    pthread_mutex_init(&dfa->mu, NULL);
    dfa->num_states = num_states;
    dfa->start_state = start_state;
    return dfa;
}

void kont_dfa_destroy(kont_dfa_t *dfa) {
    if (!dfa) return;
    if (dfa->state_masks) {
        for (uint32_t i = 0u; i < dfa->num_states; ++i) {
            kont_bitset_t *m = atomic_load_explicit(&dfa->state_masks[i], memory_order_relaxed);
            if (m) kont_bitset_destroy(m);
        }
        free(dfa->state_masks);
    }
    pthread_mutex_destroy(&dfa->mu);
    free((void *)atomic_load_explicit(&dfa->is_special, memory_order_relaxed));
    free(dfa->accept);
    free(dfa->trans);
    free(dfa);
}

uint32_t kont_dfa_num_states(const kont_dfa_t *dfa) {
    return dfa ? dfa->num_states : 0u;
}

int32_t kont_dfa_start_state(const kont_dfa_t *dfa) {
    return dfa ? dfa->start_state : -1;
}

uint32_t kont_dfa_cached_masks(const kont_dfa_t *dfa) {
    return dfa ? atomic_load_explicit(&dfa->cached_masks, memory_order_acquire) : 0u;
}

uint32_t kont_dfa_vocab_size(const kont_dfa_t *dfa) {
    return dfa ? atomic_load_explicit(&dfa->vocab_size, memory_order_acquire) : 0u;
}

uint32_t kont_dfa_cas_race_losses(const kont_dfa_t *dfa) {
    return dfa ? atomic_load_explicit(&dfa->cas_race_losses, memory_order_acquire) : 0u;
}

void kont_dfa_set_accept(kont_dfa_t *dfa, int32_t state, int32_t is_accept) {
    if (!dfa || state < 0 || (uint32_t)state >= dfa->num_states) return;
    dfa->accept[state] = is_accept ? 1u : 0u;
}

void kont_dfa_set_trans(kont_dfa_t *dfa, int32_t from_state,
                        uint32_t byte_val, int32_t to_state) {
    if (!dfa || from_state < 0 || (uint32_t)from_state >= dfa->num_states) return;
    if (byte_val > 255u) return;
    if (to_state >= 0 && (uint32_t)to_state >= dfa->num_states) return;
    dfa->trans[(size_t)from_state * 256u + byte_val] = to_state;
}

void kont_dfa_set_trans_range(kont_dfa_t *dfa, int32_t from_state,
                              uint32_t lo_byte, uint32_t hi_byte,
                              int32_t to_state) {
    if (!dfa || from_state < 0 || (uint32_t)from_state >= dfa->num_states) return;
    if (lo_byte > 255u || hi_byte > 255u || lo_byte > hi_byte) return;
    if (to_state >= 0 && (uint32_t)to_state >= dfa->num_states) return;
    int32_t *row = dfa->trans + (size_t)from_state * 256u;
    for (uint32_t b = lo_byte; b <= hi_byte; ++b) {
        row[b] = to_state;
    }
}

int32_t kont_dfa_is_accept(const kont_dfa_t *dfa, int32_t state) {
    if (!dfa || state < 0 || (uint32_t)state >= dfa->num_states) return 0;
    return (int32_t)dfa->accept[state];
}

int32_t kont_dfa_match_utf8(const kont_dfa_t *dfa, const char *utf8) {
    if (!dfa || !utf8 || dfa->start_state < 0) return 0;
    int32_t s = dfa->start_state;
    const int32_t *trans = dfa->trans;
    for (const unsigned char *p = (const unsigned char *)utf8; *p != 0u; ++p) {
        s = trans[(size_t)s * 256u + (size_t)(*p)];
        if (s < 0) return 0;
    }
    return (int32_t)dfa->accept[s];
}

/* Pin the immutable non-EOS special-token bitmap & `vocab_size` once for the
 * lifetime of `dfa`. Fails closed (returns NULL) on OOM or any subsequent
 * call with a mismatched `vocab_size`, preventing silent special-token bypass
 * and use-after-free during lock-free concurrent vocab scans. */
static const uint8_t *dfa_pin_specials(kont_dfa_t *dfa,
                                       const kont_tokenizer_t *tok,
                                       uint32_t vocab_size) {
    uint32_t pinned_v = atomic_load_explicit(&dfa->vocab_size, memory_order_acquire);
    if (pinned_v != 0u) {
        if (pinned_v != vocab_size) return NULL;
        return atomic_load_explicit(&dfa->is_special, memory_order_relaxed);
    }

    pthread_mutex_lock(&dfa->mu);
    pinned_v = atomic_load_explicit(&dfa->vocab_size, memory_order_relaxed);
    if (pinned_v != 0u) {
        const uint8_t *sp = (pinned_v == vocab_size)
            ? atomic_load_explicit(&dfa->is_special, memory_order_relaxed)
            : NULL;
        pthread_mutex_unlock(&dfa->mu);
        return sp;
    }

    uint8_t *sp = (uint8_t *)calloc((size_t)vocab_size, sizeof(uint8_t));
    if (!sp) {
        pthread_mutex_unlock(&dfa->mu);
        return NULL;
    }
    if (tok && tok->specials) {
        for (uint32_t i = 0u; i < tok->num_specials; ++i) {
            int32_t sid = tok->specials[i].id;
            if (sid >= 0 && (uint32_t)sid < vocab_size && sid != tok->eos_id) {
                sp[sid] = 1u;
            }
        }
    }
    atomic_store_explicit(&dfa->is_special, sp, memory_order_relaxed);
    /* Release store publishes `sp` contents + pointer before `vocab_size != 0`. */
    atomic_store_explicit(&dfa->vocab_size, vocab_size, memory_order_release);
    pthread_mutex_unlock(&dfa->mu);
    return sp;
}

int32_t kont_dfa_step_token(const kont_dfa_t *dfa,
                            const kont_tokenizer_t *tok,
                            int32_t state,
                            int32_t token_id) {
    if (!dfa || !tok || state < 0 || (uint32_t)state >= dfa->num_states) return -1;
    if (token_id == tok->eos_id) {
        return dfa->accept[state] ? state : -1;
    }
    if (token_id < 0 || (uint32_t)token_id >= tok->num_tokens) return -1;
    /* Reject non-EOS special tokens to maintain 1-to-1 parity with `kont_dfa_get_state_mask`. */
    if (tok->specials && tok->num_specials > 0u) {
        for (uint32_t i = 0u; i < tok->num_specials; ++i) {
            if (tok->specials[i].id == token_id) return -1;
        }
    }
    const char *piece = tok->id_to_utf8[token_id];
    uint32_t plen = tok->id_to_utf8_len[token_id];
    if (!piece || plen == 0u) return -1;
    int32_t s = state;
    const int32_t *trans = dfa->trans;
    for (uint32_t j = 0u; j < plen; ++j) {
        uint8_t b = (uint8_t)piece[j];
        s = trans[(size_t)s * 256u + b];
        if (s < 0) return -1;
    }
    return s;
}

kont_bitset_t *kont_dfa_get_state_mask(kont_dfa_t *dfa,
                                       const kont_tokenizer_t *tok,
                                       uint32_t vocab_size,
                                       int32_t state) {
    if (!dfa || !tok || vocab_size == 0u) return NULL;
    if (state < 0 || (uint32_t)state >= dfa->num_states) return NULL;

    /* Lock-free fast path on cache hit: validate pinned `vocab_size` fail-closed. */
    kont_bitset_t *cached = atomic_load_explicit(&dfa->state_masks[state], memory_order_acquire);
    if (cached != NULL) {
        uint32_t pinned_v = atomic_load_explicit(&dfa->vocab_size, memory_order_acquire);
        if (pinned_v != vocab_size || cached->vocab_size != vocab_size) return NULL;
        return cached;
    }

    /* One-time immutable specials pinning (lock-free after the first call on `dfa`). */
    const uint8_t *specials = dfa_pin_specials(dfa, tok, vocab_size);
    if (!specials) return NULL;

    /* Re-check after specials pin in case another worker already published `state`. */
    cached = atomic_load_explicit(&dfa->state_masks[state], memory_order_acquire);
    if (cached != NULL) {
        return (cached->vocab_size == vocab_size) ? cached : NULL;
    }

    /* Completely lock-free vocab scan into thread-local `kont_bitset_t`:
     * multiple True-SMP cores compile distinct cold states simultaneously! */
    kont_bitset_t *bs = kont_bitset_create(vocab_size);
    if (!bs) return NULL;
    kont_bitset_clear_all(bs);

    const int32_t *trans = dfa->trans;
    const int32_t *row0 = trans + (size_t)state * 256u;
    const uint32_t lim = (tok->num_tokens < vocab_size) ? tok->num_tokens : vocab_size;
    const int32_t eos = tok->eos_id;

    if (dfa->accept[state] && eos >= 0 && (uint32_t)eos < vocab_size) {
        kont_bitset_allow(bs, (uint32_t)eos);
    }

    const kont_dfa_vocab_csr_t *csr = dfa_get_or_build_vocab_csr(tok);
    if (csr) {
        /* M15a: First-Byte CSR + 16B Inline-Suffix scan (skips 95%-99.6% dead buckets!). */
        const kont_dfa_csr_entry_t *entries = csr->entries;
        const uint8_t *ext_bytes = csr->ext_bytes;
        for (uint32_t b = 0u; b < 256u; ++b) {
            int32_t s1 = row0[b];
            if (!kont_m15_dfa_bucket_active(s1)) continue;
            uint32_t lo = csr->byte_offs[b];
            uint32_t hi = csr->byte_offs[b + 1u];
            for (uint32_t i = lo; i < hi; ++i) {
                const kont_dfa_csr_entry_t *e = &entries[i];
                if (!kont_m15_dfa_entry_in_vocab(e->tok_id, lim)) continue;
                int32_t s = s1;
                uint8_t slen = e->suf_len;
                if (slen > 0u) {
                    if (kont_m15_dfa_use_inline_suffix(slen)) {
                        const uint8_t *sb = e->inline_b;
                        for (uint32_t j = 0u; j < slen; ++j) {
                            s = trans[(size_t)s * 256u + sb[j]];
                            if (s < 0) break;
                        }
                    } else if (slen < 255u) {
                        const uint8_t *sb = ext_bytes + e->ext_off;
                        for (uint32_t j = 0u; j < slen; ++j) {
                            s = trans[(size_t)s * 256u + sb[j]];
                            if (s < 0) break;
                        }
                    } else {
                        const char *piece = tok->id_to_utf8[e->tok_id];
                        uint32_t plen = tok->id_to_utf8_len[e->tok_id];
                        for (uint32_t j = 1u; j < plen; ++j) {
                            s = trans[(size_t)s * 256u + (uint8_t)piece[j]];
                            if (s < 0) break;
                        }
                    }
                }
                if (s >= 0) kont_bitset_allow(bs, e->tok_id);
            }
        }
    } else {
        for (uint32_t id = 0u; id < lim; ++id) {
            if ((int32_t)id == eos) continue;
            if (specials[id]) continue;
            const char *piece = tok->id_to_utf8[id];
            uint32_t plen = tok->id_to_utf8_len[id];
            if (!piece || plen == 0u) continue;
            int32_t s = row0[(uint8_t)piece[0]];
            if (s < 0) continue;
            for (uint32_t j = 1u; j < plen; ++j) {
                s = trans[(size_t)s * 256u + (uint8_t)piece[j]];
                if (s < 0) break;
            }
            if (s >= 0) kont_bitset_allow(bs, id);
        }
    }

    /* Lock-free Release-Acquire CAS publication: exactly one winner installs its
     * bitset into `state_masks[state]`; any concurrent loser destroys its local
     * candidate deterministically (zero leak, zero UAF) and returns the winner. */
    kont_bitset_t *expected = NULL;
    if (atomic_compare_exchange_strong_explicit(
            &dfa->state_masks[state], &expected, bs,
            memory_order_release, memory_order_acquire)) {
        atomic_fetch_add_explicit(&dfa->cached_masks, 1u, memory_order_release);
        return bs;
    }

    kont_bitset_destroy(bs);
    atomic_fetch_add_explicit(&dfa->cas_race_losses, 1u, memory_order_relaxed);
    return (expected && expected->vocab_size == vocab_size) ? expected : NULL;
}

static inline uint32_t dfa_ctz64(uint64_t w) {
#if defined(__GNUC__) || defined(__clang__)
    return (uint32_t)__builtin_ctzll(w);
#else
    uint32_t n = 0u;
    while ((w & 1ULL) == 0ULL) { w >>= 1u; ++n; }
    return n;
#endif
}

int32_t kont_dfa_state_allowed_tokens(kont_dfa_t *dfa,
                                      const kont_tokenizer_t *tok,
                                      uint32_t vocab_size,
                                      int32_t state,
                                      uint32_t max_k,
                                      int32_t *out_tokens) {
    if (!dfa || !tok || vocab_size == 0u || (max_k > 0u && !out_tokens)) return -1;
    kont_bitset_t *bs = kont_dfa_get_state_mask(dfa, tok, vocab_size, state);
    if (!bs) return -1;
    uint32_t total = 0u;
    uint32_t written = 0u;
    const uint32_t n_words = bs->n_words;
    const uint64_t *words = bs->words;
    for (uint32_t wi = 0u; wi < n_words; ++wi) {
        uint64_t w = words[wi];
        while (w != 0ULL) {
            uint32_t bit = dfa_ctz64(w);
            uint32_t tid = (wi << 6u) + bit;
            if (tid < vocab_size) {
                if (written < max_k) {
                    out_tokens[written++] = (int32_t)tid;
                }
                ++total;
            }
            w &= (w - 1ULL);
        }
    }
    return (int32_t)total;
}

int32_t kont_dfa_jump_forward_forced_span(kont_dfa_t *dfa,
                                          const kont_tokenizer_t *tok,
                                          uint32_t vocab_size,
                                          int32_t state,
                                          uint32_t max_len,
                                          int32_t *out_tokens,
                                          int32_t *out_end_state,
                                          int32_t *out_hit_eos) {
    if (out_end_state) *out_end_state = state;
    if (out_hit_eos) *out_hit_eos = 0;
    if (!dfa || !tok || !out_tokens || vocab_size == 0u || max_len == 0u) return 0;
    if (state < 0 || (uint32_t)state >= dfa->num_states) return 0;
    uint32_t cap = (max_len > 63u) ? 63u : max_len;
    int32_t cur = state;
    uint32_t count = 0u;
    while (count < cap) {
        int32_t tok_id = -1;
        int32_t deg = kont_dfa_state_allowed_tokens(dfa, tok, vocab_size, cur, 1u, &tok_id);
        if (deg != 1 || tok_id < 0) break;
        out_tokens[count++] = tok_id;
        if (tok_id == tok->eos_id) {
            if (out_hit_eos) *out_hit_eos = 1;
            break;
        }
        int32_t next_s = kont_dfa_step_token(dfa, tok, cur, tok_id);
        if (next_s < 0) break;
        cur = next_s;
    }
    if (out_end_state) *out_end_state = cur;
    return (int32_t)count;
}

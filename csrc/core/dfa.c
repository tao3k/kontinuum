/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Byte-Level DFA Constrained Decoding Engine & Lazy Per-State
 * 152k-Token Bitset Cache.
 */

#include "bpe_internal.h"
#include "kont_dfa.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct kont_dfa {
    uint32_t                        num_states;
    int32_t                         start_state;
    int32_t                        *trans;             /* num_states * 256, -1 = dead */
    uint8_t                        *accept;            /* num_states */
    uint8_t                        *is_special;        /* vocab_size bitmap of non-EOS specials */
    uint32_t                        special_vocab_cap;
    _Atomic(kont_bitset_t *)       *state_masks;       /* num_states lazy bitsets (SMP-safe) */
    _Atomic uint32_t                cached_masks;
    uint32_t                        vocab_size;
    pthread_mutex_t                 mu;
};

kont_dfa_t *kont_dfa_create(uint32_t num_states, int32_t start_state) {
    if (num_states == 0 || start_state < 0 || (uint32_t)start_state >= num_states) {
        return NULL;
    }
    kont_dfa_t *dfa = (kont_dfa_t *)calloc(1, sizeof(kont_dfa_t));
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
    for (size_t i = 0; i < tcount; ++i) dfa->trans[i] = -1;
    for (uint32_t i = 0; i < num_states; ++i) atomic_init(&dfa->state_masks[i], NULL);
    atomic_init(&dfa->cached_masks, 0u);
    pthread_mutex_init(&dfa->mu, NULL);
    dfa->num_states = num_states;
    dfa->start_state = start_state;
    return dfa;
}

void kont_dfa_destroy(kont_dfa_t *dfa) {
    if (!dfa) return;
    if (dfa->state_masks) {
        for (uint32_t i = 0; i < dfa->num_states; ++i) {
            kont_bitset_t *m = atomic_load_explicit(&dfa->state_masks[i], memory_order_relaxed);
            if (m) kont_bitset_destroy(m);
        }
        free(dfa->state_masks);
    }
    pthread_mutex_destroy(&dfa->mu);
    free(dfa->is_special);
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

static void dfa_ensure_specials(kont_dfa_t *dfa, const kont_tokenizer_t *tok, uint32_t vocab_size) {
    if (dfa->is_special && dfa->special_vocab_cap >= vocab_size) return;
    free(dfa->is_special);
    dfa->is_special = (uint8_t *)calloc(vocab_size, sizeof(uint8_t));
    if (!dfa->is_special) {
        dfa->special_vocab_cap = 0;
        return;
    }
    dfa->special_vocab_cap = vocab_size;
    if (tok && tok->specials) {
        for (uint32_t i = 0; i < tok->num_specials; ++i) {
            int32_t sid = tok->specials[i].id;
            if (sid >= 0 && (uint32_t)sid < vocab_size && sid != tok->eos_id) {
                dfa->is_special[sid] = 1u;
            }
        }
    }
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
    const char *piece = tok->id_to_utf8[token_id];
    uint32_t plen = tok->id_to_utf8_len[token_id];
    if (!piece || plen == 0u) return -1;
    int32_t s = state;
    const int32_t *trans = dfa->trans;
    for (uint32_t j = 0; j < plen; ++j) {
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

    /* Lock-free fast path on cache hit (acquire pairs with release store below). */
    kont_bitset_t *cached = atomic_load_explicit(&dfa->state_masks[state], memory_order_acquire);
    if (cached != NULL) {
        return cached;
    }

    pthread_mutex_lock(&dfa->mu);
    cached = atomic_load_explicit(&dfa->state_masks[state], memory_order_relaxed);
    if (cached != NULL) {
        pthread_mutex_unlock(&dfa->mu);
        return cached;
    }

    kont_bitset_t *bs = kont_bitset_create(vocab_size);
    if (!bs) {
        pthread_mutex_unlock(&dfa->mu);
        return NULL;
    }
    kont_bitset_clear_all(bs);

    dfa_ensure_specials(dfa, tok, vocab_size);
    const uint8_t *specials = dfa->is_special;
    const int32_t *trans = dfa->trans;
    const int32_t *row0 = trans + (size_t)state * 256u;
    const uint32_t lim = (tok->num_tokens < vocab_size) ? tok->num_tokens : vocab_size;
    const int32_t eos = tok->eos_id;

    if (dfa->accept[state] && eos >= 0 && (uint32_t)eos < vocab_size) {
        kont_bitset_allow(bs, (uint32_t)eos);
    }

    for (uint32_t id = 0; id < lim; ++id) {
        if ((int32_t)id == eos) continue;
        if (specials && specials[id]) continue;
        const char *piece = tok->id_to_utf8[id];
        uint32_t plen = tok->id_to_utf8_len[id];
        if (!piece || plen == 0u) continue;

        /* Fast reject on byte 0 (eliminates >90% of 152k vocab in 1 load). */
        int32_t s = row0[(uint8_t)piece[0]];
        if (s < 0) continue;

        for (uint32_t j = 1u; j < plen; ++j) {
            s = trans[(size_t)s * 256u + (uint8_t)piece[j]];
            if (s < 0) break;
        }
        if (s >= 0) {
            kont_bitset_allow(bs, id);
        }
    }

    /* Fail-closed: if no token transitions cleanly and `state` is non-accepting,
     * return the honestly empty bitset (`popcount == 0`) so callers terminate
     * with `constraint_unsat` rather than falsely accepting EOS. */
    dfa->vocab_size = vocab_size;
    atomic_store_explicit(&dfa->state_masks[state], bs, memory_order_release);
    atomic_fetch_add_explicit(&dfa->cached_masks, 1u, memory_order_release);
    pthread_mutex_unlock(&dfa->mu);
    return bs;
}

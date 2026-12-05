/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H15: Wait-Free C11 Atomic Branch Lease Table for Cross-Process
 * Speculative Branch Stealing (`csrc/core/branch_steal_ops.c`).
 *
 * Every state transition executes a single hardware `acq_rel` CAS on the
 * slot's 64-bit atomic lease word using the exact CBMC-verified pure next-state
 * calculators from `csrc/include/kont_branch_steal.h`.
 */

#include "kont_branch_steal.h"
#include "platform/platform.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KONT_BS_MAX_SLOTS 65536u

typedef struct {
    KONT_ALIGN_CACHELINE _Atomic uint64_t word;
    uint64_t         branch_id;
    uint64_t         park_kt;
    _Atomic uint64_t deadline_ns;
    uint32_t         min_cut_pos;
    uint32_t         block_count;
    uint32_t         result_val;
    uint64_t         result_digest64;
    uint8_t          merkle_root[32];
} kont_bs_slot_t;

_Static_assert((sizeof(kont_bs_slot_t) % KONT_PLATFORM_CACHELINE_BYTES) == 0u,
               "kont_bs_slot_t must be a whole multiple of platform cacheline");

struct kont_bs_table {
    uint32_t         n_slots;
    kont_bs_slot_t  *slots;
    KONT_ALIGN_CACHELINE _Atomic uint64_t local_qsbr_pins;
    KONT_ALIGN_CACHELINE _Atomic uint64_t parked_total;
    _Atomic uint64_t steals_ok;
    _Atomic uint64_t steals_rejected;
    _Atomic uint64_t results_ok;
    _Atomic uint64_t reclaimed_expired;
};

static void *bs_alloc_aligned_zero(size_t bytes) {
    size_t align = KONT_PLATFORM_CACHELINE_BYTES;
    size_t sz = (bytes == 0u) ? align : ((bytes + align - 1u) & ~(align - 1u));
    void *p = NULL;
    if (posix_memalign(&p, align, sz) != 0 || !p) {
        return NULL;
    }
    memset(p, 0, sz);
    return p;
}

kont_bs_table_t *kont_bs_table_create(uint32_t n_slots) {
    if (n_slots == 0u || n_slots > KONT_BS_MAX_SLOTS) {
        return NULL;
    }
    kont_bs_table_t *t = (kont_bs_table_t *)bs_alloc_aligned_zero(sizeof(*t));
    if (!t) {
        return NULL;
    }
    t->slots = (kont_bs_slot_t *)bs_alloc_aligned_zero((size_t)n_slots * sizeof(kont_bs_slot_t));
    if (!t->slots) {
        free(t);
        return NULL;
    }
    t->n_slots = n_slots;
    return t;
}

void kont_bs_table_destroy(kont_bs_table_t *t) {
    if (!t) {
        return;
    }
    free(t->slots);
    free(t);
}

uint32_t kont_bs_table_n_slots(const kont_bs_table_t *t) {
    return t ? t->n_slots : 0u;
}

int32_t kont_bs_slot_park(kont_bs_table_t *t, uint32_t slot, uint64_t branch_id,
                          uint64_t race_epoch, uint64_t park_kt, uint32_t min_cut_pos,
                          uint32_t block_count, const uint8_t root32[32], uint64_t *out_word) {
    if (!t || slot >= t->n_slots || !root32) {
        return KONT_BS_ST_NOT_FOUND;
    }
    kont_bs_slot_t *s = &t->slots[slot];
    uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
    uint32_t st = kont_bs_word_state(cur);
    if (st != KONT_BS_FREE && st != KONT_BS_COMPLETED && st != KONT_BS_ABORTED) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
    uint32_t gen = kont_bs_word_gen(cur);
    if (st != KONT_BS_FREE) {
        if (gen >= KONT_BS_MAX_GEN) {
            return KONT_BS_ST_GEN_EXHAUSTED;
        }
        gen += 1u;
    }
    /* Publish immutable metadata BEFORE release-CAS transitions slot to PARKED. */
    s->branch_id = branch_id;
    s->park_kt = park_kt;
    atomic_store_explicit(&s->deadline_ns, UINT64_MAX, memory_order_relaxed);
    s->min_cut_pos = min_cut_pos;
    s->block_count = block_count;
    s->result_val = 0u;
    s->result_digest64 = 0ULL;
    memcpy(s->merkle_root, root32, 32u);

    uint64_t nxt = kont_bs_pack_word(KONT_BS_PARKED, 0u, gen, race_epoch);
    if (!atomic_compare_exchange_strong_explicit(&s->word, &cur, nxt,
                                                 memory_order_acq_rel, memory_order_acquire)) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
    atomic_fetch_add_explicit(&t->local_qsbr_pins, 1ULL, memory_order_relaxed);
    atomic_fetch_add_explicit(&t->parked_total, 1ULL, memory_order_relaxed);
    if (out_word) {
        *out_word = nxt;
    }
    return KONT_BS_ST_OK;
}

int32_t kont_bs_slot_mark_dirty(kont_bs_table_t *t, uint32_t slot) {
    if (!t || slot >= t->n_slots) {
        return KONT_BS_ST_NOT_FOUND;
    }
    kont_bs_slot_t *s = &t->slots[slot];
    uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
    for (;;) {
        uint32_t st = kont_bs_word_state(cur);
        if (st == KONT_BS_FREE || st == KONT_BS_COMPLETED || st == KONT_BS_ABORTED) {
            return KONT_BS_ST_ALREADY_CLAIMED;
        }
        if (kont_bs_word_dirty(cur)) {
            return KONT_BS_ST_OK;
        }
        uint64_t nxt = cur | KONT_BS_DIRTY_BIT;
        if (atomic_compare_exchange_weak_explicit(&s->word, &cur, nxt,
                                                  memory_order_acq_rel, memory_order_acquire)) {
            return KONT_BS_ST_OK;
        }
    }
}

int32_t kont_bs_slot_try_local_resume(kont_bs_table_t *t, uint32_t slot,
                                      uint64_t cur_race_epoch, uint64_t *out_word) {
    if (!t || slot >= t->n_slots) {
        return KONT_BS_ST_NOT_FOUND;
    }
    kont_bs_slot_t *s = &t->slots[slot];
    uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
    for (;;) {
        uint64_t nxt = 0ULL;
        int32_t rc = kont_bs_next_local_resume(cur, cur_race_epoch, &nxt);
        if (rc != KONT_BS_ST_OK) {
            return rc;
        }
        if (atomic_compare_exchange_strong_explicit(&s->word, &cur, nxt,
                                                    memory_order_acq_rel, memory_order_acquire)) {
            atomic_fetch_sub_explicit(&t->local_qsbr_pins, 1ULL, memory_order_relaxed);
            if (out_word) {
                *out_word = nxt;
            }
            return KONT_BS_ST_OK;
        }
    }
}

int32_t kont_bs_slot_try_steal(kont_bs_table_t *t, uint32_t slot, uint64_t cur_race_epoch,
                               uint64_t deadline_ns, uint64_t *out_word, uint64_t out_meta4[4],
                               uint8_t out_root32[32]) {
    if (!t || slot >= t->n_slots) {
        return KONT_BS_ST_NOT_FOUND;
    }
    kont_bs_slot_t *s = &t->slots[slot];
    uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
    for (;;) {
        uint64_t nxt = 0ULL;
        int32_t rc = kont_bs_next_steal(cur, cur_race_epoch, &nxt);
        if (rc != KONT_BS_ST_OK) {
            atomic_fetch_add_explicit(&t->steals_rejected, 1ULL, memory_order_relaxed);
            return rc;
        }
        if (atomic_compare_exchange_strong_explicit(&s->word, &cur, nxt,
                                                    memory_order_acq_rel, memory_order_acquire)) {
            /* Single-winner: detach local 4-domain QSBR pin immediately! */
            atomic_fetch_sub_explicit(&t->local_qsbr_pins, 1ULL, memory_order_relaxed);
            atomic_store_explicit(&s->deadline_ns, deadline_ns, memory_order_release);
            atomic_fetch_add_explicit(&t->steals_ok, 1ULL, memory_order_relaxed);
            if (out_word) {
                *out_word = nxt;
            }
            if (out_meta4) {
                out_meta4[0] = s->branch_id;
                out_meta4[1] = s->park_kt;
                out_meta4[2] = (uint64_t)s->min_cut_pos;
                out_meta4[3] = (uint64_t)s->block_count;
            }
            if (out_root32) {
                memcpy(out_root32, s->merkle_root, 32u);
            }
            return KONT_BS_ST_OK;
        }
    }
}

int32_t kont_bs_slot_accept_result(kont_bs_table_t *t, uint32_t slot, uint32_t claim_gen,
                                   uint64_t claim_epoch, uint64_t cur_race_epoch,
                                   uint32_t result_val, uint64_t result_digest64,
                                   uint64_t *out_word) {
    if (!t || slot >= t->n_slots) {
        return KONT_BS_ST_NOT_FOUND;
    }
    kont_bs_slot_t *s = &t->slots[slot];
    uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
    for (;;) {
        uint64_t nxt = 0ULL;
        int32_t rc = kont_bs_next_accept_result(cur, claim_gen, claim_epoch, cur_race_epoch, &nxt);
        if (rc != KONT_BS_ST_OK) {
            return rc;
        }
        if (atomic_compare_exchange_strong_explicit(&s->word, &cur, nxt,
                                                    memory_order_acq_rel, memory_order_acquire)) {
            s->result_val = result_val;
            s->result_digest64 = result_digest64;
            atomic_fetch_add_explicit(&t->results_ok, 1ULL, memory_order_relaxed);
            if (out_word) {
                *out_word = nxt;
            }
            return KONT_BS_ST_OK;
        }
    }
}

int32_t kont_bs_slot_cancel_race(kont_bs_table_t *t, uint32_t slot, uint64_t fence_epoch) {
    if (!t || slot >= t->n_slots) {
        return KONT_BS_ST_NOT_FOUND;
    }
    kont_bs_slot_t *s = &t->slots[slot];
    uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
    for (;;) {
        uint64_t nxt = 0ULL;
        int32_t rc = kont_bs_next_cancel(cur, fence_epoch, &nxt);
        if (rc != KONT_BS_ST_OK) {
            return rc;
        }
        int32_t was_pinned = kont_bs_holds_local_qsbr_pin(cur);
        if (atomic_compare_exchange_strong_explicit(&s->word, &cur, nxt,
                                                    memory_order_acq_rel, memory_order_acquire)) {
            if (was_pinned) {
                atomic_fetch_sub_explicit(&t->local_qsbr_pins, 1ULL, memory_order_relaxed);
            }
            return KONT_BS_ST_OK;
        }
    }
}

uint32_t kont_bs_table_reclaim_expired(kont_bs_table_t *t, uint64_t now_ns) {
    if (!t) {
        return 0u;
    }
    uint32_t count = 0u;
    for (uint32_t i = 0u; i < t->n_slots; ++i) {
        kont_bs_slot_t *s = &t->slots[i];
        uint64_t cur = atomic_load_explicit(&s->word, memory_order_acquire);
        if (kont_bs_word_state(cur) != KONT_BS_STOLEN_REMOTE) {
            continue;
        }
        uint64_t dl = atomic_load_explicit(&s->deadline_ns, memory_order_acquire);
        uint64_t nxt = 0ULL;
        if (kont_bs_next_reclaim(cur, now_ns, dl, &nxt) == KONT_BS_ST_OK) {
            if (atomic_compare_exchange_strong_explicit(&s->word, &cur, nxt,
                                                        memory_order_acq_rel, memory_order_acquire)) {
                ++count;
            }
        }
    }
    if (count > 0u) {
        atomic_fetch_add_explicit(&t->reclaimed_expired, (uint64_t)count, memory_order_relaxed);
    }
    return count;
}

uint64_t kont_bs_slot_word(const kont_bs_table_t *t, uint32_t slot) {
    if (!t || slot >= t->n_slots) {
        return 0ULL;
    }
    return atomic_load_explicit(&t->slots[slot].word, memory_order_acquire);
}

int32_t kont_bs_table_stats(const kont_bs_table_t *t, uint64_t out6[6]) {
    if (!t || !out6) {
        return 0;
    }
    out6[0] = atomic_load_explicit(&t->local_qsbr_pins, memory_order_relaxed);
    out6[1] = atomic_load_explicit(&t->parked_total, memory_order_relaxed);
    out6[2] = atomic_load_explicit(&t->steals_ok, memory_order_relaxed);
    out6[3] = atomic_load_explicit(&t->steals_rejected, memory_order_relaxed);
    out6[4] = atomic_load_explicit(&t->results_ok, memory_order_relaxed);
    out6[5] = atomic_load_explicit(&t->reclaimed_expired, memory_order_relaxed);
    return 1;
}

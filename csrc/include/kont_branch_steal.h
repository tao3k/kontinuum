/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H15 (Cross-Process `WSDeque` Speculative Branch Stealing — 64-bit
 * Atomic Lease Word & Single-Winner CAS Transitions) & Lever H14b (Automatic
 * Merkle Suffix-Only Transfer Planning & Prefix-Affinity Peer Selector)
 * (`csrc/include/kont_branch_steal.h`).
 *
 * Pure POSIX C11 — zero `-lcrypto` link dependency (`verify-portable-c11`).
 * Grounded in `ActorBranchStealAndPrefixHandoffSafety.lean` (10/10, 0 sorryAx)
 * and CBMC `dev/proofs/cbmc/branch-steal-and-prefix-handoff-c11/harness.c` (8/8).
 */

#ifndef KONT_BRANCH_STEAL_H
#define KONT_BRANCH_STEAL_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 3-bit branch lease states packed at bits [63:61]. */
#define KONT_BS_FREE            0u
#define KONT_BS_PARKED          1u /* holds local 4-domain QSBR pin */
#define KONT_BS_RUNNING_LOCAL   2u
#define KONT_BS_STOLEN_REMOTE   3u /* WATCH-ONLY detached from local QSBR pin */
#define KONT_BS_COMPLETED       4u /* terminal */
#define KONT_BS_ABORTED         5u /* terminal: cancelled or lease expired */

/* 64-bit lease word layout: [state:3 | dirty:1 | gen:16 | race_epoch:44]. */
#define KONT_BS_STATE_SHIFT     61u
#define KONT_BS_STATE_MASK      0x7ULL
#define KONT_BS_DIRTY_BIT       (1ULL << 60)
#define KONT_BS_GEN_SHIFT       44u
#define KONT_BS_GEN_MASK        0xFFFFULL
#define KONT_BS_MAX_GEN         0xFFFFu
#define KONT_BS_EPOCH_MASK      0x00000FFFFFFFFFFFULL

/* Uniform opcode-13 (STEAL_BRANCH) payload size in bytes. */
#define KONT_BS_WIRE_BYTES      96u

/* Wire verbs (opcode 13). */
#define KONT_BS_VERB_STEAL      0u
#define KONT_BS_VERB_RESULT     1u
#define KONT_BS_VERB_CANCEL     2u

/* Wire / transition status codes. */
#define KONT_BS_ST_OK               0
#define KONT_BS_ST_ALREADY_CLAIMED  1
#define KONT_BS_ST_STALE_EPOCH      2
#define KONT_BS_ST_DIRTY            3
#define KONT_BS_ST_NOT_FOUND        4
#define KONT_BS_ST_LEASE_EXPIRED    5
#define KONT_BS_ST_GEN_EXHAUSTED    6

static inline uint64_t kont_bs_pack_word(uint32_t state, uint32_t dirty,
                                         uint32_t gen, uint64_t race_epoch) {
    return (((uint64_t)(state & 0x7u)) << KONT_BS_STATE_SHIFT)
         | (dirty ? KONT_BS_DIRTY_BIT : 0ULL)
         | (((uint64_t)(gen & 0xFFFFu)) << KONT_BS_GEN_SHIFT)
         | (race_epoch & KONT_BS_EPOCH_MASK);
}

static inline uint32_t kont_bs_word_state(uint64_t w) {
    return (uint32_t)((w >> KONT_BS_STATE_SHIFT) & KONT_BS_STATE_MASK);
}

static inline uint32_t kont_bs_word_dirty(uint64_t w) {
    return ((w & KONT_BS_DIRTY_BIT) != 0ULL) ? 1u : 0u;
}

static inline uint32_t kont_bs_word_gen(uint64_t w) {
    return (uint32_t)((w >> KONT_BS_GEN_SHIFT) & KONT_BS_GEN_MASK);
}

static inline uint64_t kont_bs_word_epoch(uint64_t w) {
    return w & KONT_BS_EPOCH_MASK;
}

static inline int32_t kont_bs_holds_local_qsbr_pin(uint64_t w) {
    uint32_t st = kont_bs_word_state(w);
#ifdef MUTANT_KEEP_QSBR_PIN_ON_STOLEN
    return (st == KONT_BS_PARKED || st == KONT_BS_STOLEN_REMOTE) ? 1 : 0;
#else
    return (st == KONT_BS_PARKED) ? 1 : 0;
#endif
}

/* Pure deterministic CAS next-state calculators (shared between C11 table & CBMC). */

static inline int32_t kont_bs_next_steal(uint64_t cur, uint64_t cur_race_epoch,
                                         uint64_t *out_next) {
    uint32_t st = kont_bs_word_state(cur);
    uint32_t gen = kont_bs_word_gen(cur);
    uint32_t dirty = kont_bs_word_dirty(cur);
    uint64_t ep = kont_bs_word_epoch(cur);
#ifdef MUTANT_ALLOW_DOUBLE_STEAL
    if (st != KONT_BS_PARKED && st != KONT_BS_STOLEN_REMOTE) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
#else
    if (st != KONT_BS_PARKED) {
        return (st == KONT_BS_ABORTED) ? KONT_BS_ST_LEASE_EXPIRED : KONT_BS_ST_ALREADY_CLAIMED;
    }
#endif
#ifndef MUTANT_STEAL_DIRTY_BRANCH
    if (dirty) {
        return KONT_BS_ST_DIRTY;
    }
#endif
#ifndef MUTANT_ALLOW_STALE_EPOCH
    if (ep < (cur_race_epoch & KONT_BS_EPOCH_MASK)) {
        return KONT_BS_ST_STALE_EPOCH;
    }
#endif
    if (gen >= KONT_BS_MAX_GEN) {
        return KONT_BS_ST_GEN_EXHAUSTED;
    }
#ifdef MUTANT_SKIP_GEN_INC
    uint32_t ngen = gen;
#else
    uint32_t ngen = gen + 1u;
#endif
    if (out_next) {
        *out_next = kont_bs_pack_word(KONT_BS_STOLEN_REMOTE, dirty, ngen, ep);
    }
    return KONT_BS_ST_OK;
}

static inline int32_t kont_bs_next_local_resume(uint64_t cur, uint64_t cur_race_epoch,
                                                uint64_t *out_next) {
    uint32_t st = kont_bs_word_state(cur);
    uint32_t gen = kont_bs_word_gen(cur);
    uint32_t dirty = kont_bs_word_dirty(cur);
    uint64_t ep = kont_bs_word_epoch(cur);
    if (st != KONT_BS_PARKED) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
    if (dirty) {
        return KONT_BS_ST_DIRTY;
    }
    if (ep < (cur_race_epoch & KONT_BS_EPOCH_MASK)) {
        return KONT_BS_ST_STALE_EPOCH;
    }
    if (gen >= KONT_BS_MAX_GEN) {
        return KONT_BS_ST_GEN_EXHAUSTED;
    }
    if (out_next) {
        *out_next = kont_bs_pack_word(KONT_BS_RUNNING_LOCAL, 0u, gen + 1u, ep);
    }
    return KONT_BS_ST_OK;
}

static inline int32_t kont_bs_next_reclaim(uint64_t cur, uint64_t now_ns,
                                           uint64_t deadline_ns, uint64_t *out_next) {
    uint32_t st = kont_bs_word_state(cur);
    uint32_t gen = kont_bs_word_gen(cur);
    if (st != KONT_BS_STOLEN_REMOTE || now_ns < deadline_ns) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
    if (gen >= KONT_BS_MAX_GEN) {
        return KONT_BS_ST_GEN_EXHAUSTED;
    }
    if (out_next) {
        *out_next = kont_bs_pack_word(KONT_BS_ABORTED, kont_bs_word_dirty(cur),
                                      gen + 1u, kont_bs_word_epoch(cur));
    }
    return KONT_BS_ST_OK;
}

static inline int32_t kont_bs_next_cancel(uint64_t cur, uint64_t fence_epoch,
                                          uint64_t *out_next) {
    uint32_t st = kont_bs_word_state(cur);
    uint32_t gen = kont_bs_word_gen(cur);
    uint64_t ep = kont_bs_word_epoch(cur);
    if (st != KONT_BS_PARKED && st != KONT_BS_STOLEN_REMOTE && st != KONT_BS_RUNNING_LOCAL) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
    if (ep >= (fence_epoch & KONT_BS_EPOCH_MASK)) {
        return KONT_BS_ST_STALE_EPOCH;
    }
    if (gen >= KONT_BS_MAX_GEN) {
        return KONT_BS_ST_GEN_EXHAUSTED;
    }
    if (out_next) {
        *out_next = kont_bs_pack_word(KONT_BS_ABORTED, kont_bs_word_dirty(cur), gen + 1u, ep);
    }
    return KONT_BS_ST_OK;
}

static inline int32_t kont_bs_next_accept_result(uint64_t cur, uint32_t claim_gen,
                                                 uint64_t claim_epoch, uint64_t cur_race_epoch,
                                                 uint64_t *out_next) {
    uint32_t st = kont_bs_word_state(cur);
    uint32_t gen = kont_bs_word_gen(cur);
    uint32_t dirty = kont_bs_word_dirty(cur);
    uint64_t ep = kont_bs_word_epoch(cur);
#ifdef MUTANT_ACCEPT_LATE_AFTER_RECLAIM
    if (st != KONT_BS_STOLEN_REMOTE && st != KONT_BS_ABORTED) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
#else
    if (st == KONT_BS_ABORTED) {
        return KONT_BS_ST_LEASE_EXPIRED;
    }
    if (st != KONT_BS_STOLEN_REMOTE) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
    if (gen != claim_gen) {
        return KONT_BS_ST_ALREADY_CLAIMED;
    }
#endif
    if (dirty) {
        return KONT_BS_ST_DIRTY;
    }
    if (ep != (claim_epoch & KONT_BS_EPOCH_MASK) || ep < (cur_race_epoch & KONT_BS_EPOCH_MASK)) {
        return KONT_BS_ST_STALE_EPOCH;
    }
    if (gen >= KONT_BS_MAX_GEN) {
        return KONT_BS_ST_GEN_EXHAUSTED;
    }
    if (out_next) {
        *out_next = kont_bs_pack_word(KONT_BS_COMPLETED, 0u, gen + 1u, ep);
    }
    return KONT_BS_ST_OK;
}

/* --- Lever H14b: Suffix transfer planning & prefix-affinity peer selector --- */

static inline void kont_bs_plan_suffix_transfer(uint32_t total_blocks, uint32_t match_len,
                                                uint32_t *out_start, uint32_t *out_missing) {
    uint32_t clamped = (match_len < total_blocks) ? match_len : total_blocks;
    uint32_t miss = total_blocks - clamped;
#ifdef MUTANT_SUFFIX_DROP_ONE_BLOCK
    if (miss > 0u) {
        miss -= 1u;
    }
#endif
    if (out_start) *out_start = clamped;
    if (out_missing) *out_missing = miss;
}

/* Returns best eligible peer index `[0..n-1]`, or `-1` if no live non-retracted peer. */
static inline int32_t kont_bs_select_best_peer(uint32_t n_peers, const uint8_t *live,
                                               const uint8_t *retracted,
                                               const uint32_t *match_lens) {
    if (!live || !retracted || !match_lens || n_peers == 0u) {
        return -1;
    }
    int32_t best = -1;
    uint32_t best_m = 0u;
    for (uint32_t i = 0u; i < n_peers; ++i) {
#ifdef MUTANT_PICK_DEAD_PEER
        int32_t elig = (retracted[i] == 0u) ? 1 : 0;
#else
        int32_t elig = (live[i] != 0u && retracted[i] == 0u) ? 1 : 0;
#endif
        if (elig && (best < 0 || match_lens[i] > best_m)) {
            best = (int32_t)i;
            best_m = match_lens[i];
        }
    }
    return best;
}

/* --- Wait-free C11 Atomic Branch Lease Table (`csrc/core/branch_steal_ops.c`) --- */

typedef struct kont_bs_table kont_bs_table_t;

kont_bs_table_t *kont_bs_table_create(uint32_t n_slots);
void             kont_bs_table_destroy(kont_bs_table_t *t);
uint32_t         kont_bs_table_n_slots(const kont_bs_table_t *t);

int32_t  kont_bs_slot_park(kont_bs_table_t *t, uint32_t slot, uint64_t branch_id,
                           uint64_t race_epoch, uint64_t park_kt, uint32_t min_cut_pos,
                           uint32_t block_count, const uint8_t root32[32], uint64_t *out_word);
int32_t  kont_bs_slot_mark_dirty(kont_bs_table_t *t, uint32_t slot);
int32_t  kont_bs_slot_try_local_resume(kont_bs_table_t *t, uint32_t slot,
                                       uint64_t cur_race_epoch, uint64_t *out_word);
int32_t  kont_bs_slot_try_steal(kont_bs_table_t *t, uint32_t slot, uint64_t cur_race_epoch,
                                uint64_t deadline_ns, uint64_t *out_word, uint64_t out_meta4[4],
                                uint8_t out_root32[32]);
int32_t  kont_bs_slot_accept_result(kont_bs_table_t *t, uint32_t slot, uint32_t claim_gen,
                                    uint64_t claim_epoch, uint64_t cur_race_epoch,
                                    uint32_t result_val, uint64_t result_digest64,
                                    uint64_t *out_word);
int32_t  kont_bs_slot_cancel_race(kont_bs_table_t *t, uint32_t slot, uint64_t fence_epoch);
uint32_t kont_bs_table_reclaim_expired(kont_bs_table_t *t, uint64_t now_ns);
uint64_t kont_bs_slot_word(const kont_bs_table_t *t, uint32_t slot);
/* out6 = [local_qsbr_pins, parked_total, steals_ok, steals_rejected, results_ok, reclaimed_expired]. */
int32_t  kont_bs_table_stats(const kont_bs_table_t *t, uint64_t out6[6]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_BRANCH_STEAL_H */

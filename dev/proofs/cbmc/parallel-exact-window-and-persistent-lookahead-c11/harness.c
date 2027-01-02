/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded Model Check (CBMC) for:
 *   1. Pin-protected exact-window victim selection & zero-race SMP read immutability;
 *   2. Two-pass hit-priority pinning preventing intra-layer resident-hit self-eviction;
 *   3. Layer-aware stale-layer streaming victim preference & finally pin-count drain;
 *   4. Persistent zero-spawn async lookahead worker epoch & fail-closed seal gating;
 *   5. Shannon transfer-cost gate skipping below-threshold cold payloads;
 *   6. Bounded Space-Saving cross-layer co-activation tracker bounds & cardinality cap.
 *
 * Red-team mutation targets (MUTANT_1..MUTANT_6) must all fail verification
 * with rc = 10.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t nondet_int(void);
extern bool nondet_bool(void);

#define WCAP 4u
#define COACT_K 4u
#define N_EXPERTS 8u

typedef struct {
    bool     valid;
    uint32_t layer;
    uint32_t eid;
    uint32_t gen;
    uint32_t seal;
    uint32_t lru_tick;
    uint32_t access_count;
    uint32_t pin_count;
} window_slot_t;

static bool better_victim(uint32_t cur_layer, bool allow_stale,
                          const window_slot_t *cand, const window_slot_t *best) {
    bool cs = allow_stale && (cand->layer != cur_layer);
    bool bs = allow_stale && (best->layer != cur_layer);
#ifdef MUTANT_3
    /* Bug: prefer same-layer slot over stale-layer slot, breaking streaming rotation. */
    if (!cs && bs) return true;
    if (cs && !bs) return false;
#else
    if (cs && !bs) return true;
    if (!cs && bs) return false;
#endif
    if (cs && bs) return cand->lru_tick < best->lru_tick;
    return (cand->access_count < best->access_count) ||
           (cand->access_count == best->access_count && cand->lru_tick < best->lru_tick);
}

static int32_t select_victim(const window_slot_t slots[WCAP], uint32_t cur_layer,
                             bool allow_stale, bool stale_tie_only, uint32_t cand_freq) {
    int32_t best = -1;
    for (uint32_t i = 0; i < WCAP; i++) {
        if (!slots[i].valid) {
#ifndef MUTANT_1
            if (slots[i].pin_count == 0u) return (int32_t)i;
            continue;
#else
            return (int32_t)i;
#endif
        }
#ifndef MUTANT_1
        /* Pin protection: never evict an active pinned SMP slot. */
        if (slots[i].pin_count > 0u) continue;
#endif
        if (best < 0 || better_victim(cur_layer, allow_stale, &slots[i], &slots[best])) {
            best = (int32_t)i;
        }
    }
    if (best < 0) return -1;
    bool stale = allow_stale && (slots[best].layer != cur_layer);
    if ((stale && (!stale_tie_only || cand_freq >= slots[best].access_count)) ||
        (cand_freq > slots[best].access_count)) {
        return best;
    }
    return -1;
}

/* 1. Pin-protected victim selection never evicts any pinned slot. */
static void check_pin_protected_victim_selection(void) {
    window_slot_t slots[WCAP];
    for (uint32_t i = 0; i < WCAP; i++) {
        slots[i].valid        = nondet_bool();
        slots[i].layer        = nondet_uint() & 3u;
        slots[i].eid          = nondet_uint() & 7u;
        slots[i].gen          = 1u;
        slots[i].seal         = 0xAAu + i;
        slots[i].lru_tick     = nondet_uint() & 15u;
        slots[i].access_count = (nondet_uint() & 7u) + 1u;
        slots[i].pin_count    = nondet_uint() & 3u;
    }
    uint32_t cur_layer  = nondet_uint() & 3u;
    bool     allow_st   = nondet_bool();
    bool     tie_only   = nondet_bool();
    uint32_t cand_freq  = (nondet_uint() & 7u) + 1u;

    int32_t vic = select_victim(slots, cur_layer, allow_st, tie_only, cand_freq);
    if (vic >= 0) {
        assert((uint32_t)vic < WCAP);
        assert(slots[vic].pin_count == 0u);
        if (slots[vic].valid && tie_only) {
            assert(cand_freq >= slots[vic].access_count);
        }
    }
}

/* 2. Two-pass hit-priority pinning prevents same-layer hit self-eviction & restores pinCount. */
static void check_two_pass_hit_priority_and_unpin(void) {
    window_slot_t slots[WCAP];
    for (uint32_t i = 0; i < WCAP; i++) {
        slots[i].valid        = true;
        slots[i].layer        = 2u;
        slots[i].eid          = i;
        slots[i].gen          = 1u;
        slots[i].seal         = 100u + i;
        slots[i].lru_tick     = i + 1u;
        slots[i].access_count = 1u;
        slots[i].pin_count    = 0u;
    }

    /* Layer 2 has two groups: group 0 is a cold miss (eid=5), group 1 is a resident hit (eid=0). */
    int32_t hit_idx = 0;
#ifndef MUTANT_2
    /* Pass 1: pin resident hit BEFORE admitting cold miss. */
    slots[hit_idx].pin_count += 1u;
#endif
    int32_t vic = select_victim(slots, 2u, false, false, 4u);
    assert(vic != hit_idx);

    if (vic >= 0) {
        slots[vic].pin_count += 1u;
    }
#ifndef MUTANT_2
    slots[hit_idx].pin_count -= 1u;
#endif
    if (vic >= 0) {
        slots[vic].pin_count -= 1u;
    }
    for (uint32_t i = 0; i < WCAP; i++) {
        assert(slots[i].pin_count == 0u);
    }
}

/* 3. Layer-aware streaming selects stale-layer unpinned slot over same-layer slot. */
static void check_stale_layer_streaming_order(void) {
    window_slot_t slots[WCAP];
    slots[0] = (window_slot_t){ true, 2u, 1u, 1u, 11u, 1u, 1u, 0u }; /* same layer, low freq */
    slots[1] = (window_slot_t){ true, 0u, 2u, 1u, 12u, 9u, 9u, 0u }; /* stale layer 0 */
    slots[2] = (window_slot_t){ true, 1u, 3u, 1u, 13u, 5u, 8u, 0u }; /* stale layer 1, older lru */
    slots[3] = (window_slot_t){ true, 0u, 4u, 1u, 14u, 2u, 7u, 1u }; /* stale layer 0, PINNED */

    int32_t vic = select_victim(slots, 2u, true, false, 1u);
    assert(vic == 2);
}

/* 4. Persistent async worker monotonic epoch + fail-closed seal + generation guard. */
static bool async_commit_ok(uint32_t reply_ep, uint32_t expect_ep,
                            uint32_t snap_gen, uint32_t live_gen,
                            uint32_t snap_seal, uint32_t live_seal,
                            bool cold_ok, bool valid_seal, bool nominal, bool exact_or_forced) {
#ifdef MUTANT_4
    /* Bug: ignore reply_ep mismatch, admitting stale worker reply. */
    (void)reply_ep; (void)expect_ep;
    return cold_ok && valid_seal && nominal && exact_or_forced &&
           (snap_gen == live_gen) && (snap_seal == live_seal);
#else
    return (reply_ep == expect_ep) &&
           cold_ok && valid_seal && nominal && exact_or_forced &&
           (snap_gen == live_gen) && (snap_seal == live_seal);
#endif
}

static void check_persistent_worker_epoch_and_seals(void) {
    uint32_t rep_ep   = nondet_uint() & 7u;
    uint32_t exp_ep   = nondet_uint() & 7u;
    uint32_t s_gen    = nondet_uint() & 3u;
    uint32_t l_gen    = nondet_uint() & 3u;
    uint32_t s_seal   = nondet_uint() & 3u;
    uint32_t l_seal   = nondet_uint() & 3u;
    bool     cold_ok  = nondet_bool();
    bool     v_seal   = nondet_bool();
    bool     nominal  = nondet_bool();
    bool     ex_f     = nondet_bool();

    bool ok = async_commit_ok(rep_ep, exp_ep, s_gen, l_gen, s_seal, l_seal,
                              cold_ok, v_seal, nominal, ex_f);
    if (rep_ep != exp_ep || s_gen != l_gen || s_seal != l_seal ||
        !cold_ok || !v_seal || !nominal || !ex_f) {
        assert(!ok);
    }
}

/* 5. Shannon transfer-cost gate skips below-threshold tiny payloads when unforced. */
static bool shannon_cost_admit(uint32_t payload_bytes, uint32_t min_async_bytes, bool force_async) {
#ifdef MUTANT_5
    /* Bug: always admit even when payload < min_async_bytes. */
    (void)payload_bytes; (void)min_async_bytes; (void)force_async;
    return true;
#else
    return force_async || (min_async_bytes == 0u) || (payload_bytes >= min_async_bytes);
#endif
}

static void check_shannon_transfer_cost_gate(void) {
    uint32_t payload = nondet_uint() & 0xFFFFFu;
    uint32_t min_b   = nondet_uint() & 0xFFFFFu;
    bool     force   = nondet_bool();
    bool     admit   = shannon_cost_admit(payload, min_b, force);
    if (!force && min_b > 0u && payload < min_b) {
        assert(!admit);
    }
}

/* 6. Bounded K=4 Space-Saving cross-layer co-activation tracker bounds & maxPreds cap. */
static void check_coactivation_tracker_bounds(void) {
    int32_t  eids[COACT_K]   = { -1, -1, -1, -1 };
    uint32_t counts[COACT_K] = { 0u, 0u, 0u, 0u };

    for (uint32_t step = 0; step < 3u; step++) {
        int32_t ne = nondet_int() & 15;
#ifndef MUTANT_6
        if (ne < 0 || (uint32_t)ne >= N_EXPERTS) continue;
#endif
        int32_t hit = -1;
        int32_t emp = -1;
        uint32_t min_i = 0u;
        for (uint32_t j = 0; j < COACT_K; j++) {
            if (eids[j] == ne) { hit = (int32_t)j; break; }
            if (emp < 0 && eids[j] < 0) emp = (int32_t)j;
            if (counts[j] < counts[min_i]) min_i = j;
        }
        if (hit >= 0) {
            counts[hit] += 1u;
        } else if (emp >= 0) {
            eids[emp] = ne;
            counts[emp] = 1u;
        } else if (counts[min_i] <= 1u) {
            eids[min_i] = ne;
            counts[min_i] = 1u;
        } else {
            counts[min_i] -= 1u;
        }
    }

    uint32_t out_n = 0u;
    uint32_t max_preds = 2u;
    for (uint32_t j = 0; j < COACT_K && out_n < max_preds; j++) {
        if (counts[j] > 0u && eids[j] >= 0) {
            assert((uint32_t)eids[j] < N_EXPERTS);
            out_n += 1u;
        }
    }
    assert(out_n <= max_preds);
}

int main(void) {
    check_pin_protected_victim_selection();
    check_two_pass_hit_priority_and_unpin();
    check_stale_layer_streaming_order();
    check_persistent_worker_epoch_and_seals();
    check_shannon_transfer_cost_gate();
    check_coactivation_tracker_bounds();
    return 0;
}

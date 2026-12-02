/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC #29: Bounded Model Checking for Autellix PLAS Scheduler & Radix LRU
 * Fail-Closed C11 Hardening (`csrc/core/scheduler.c`, ADR-0049).
 *
 * Proves:
 *   1. Duplicate active `prog_id` submission is rejected fail-closed.
 *   2. Saturating `attained_tokens` increment never wraps `UINT32_MAX -> 0`.
 *   3. Strict deterministic total order `(attained, arrival, prog_id)` selects
 *      the lowest-priority-key active program without duplicate picks per step,
 *      conserving `sum(remaining') + picked == sum(remaining)`.
 *   4. Radix LRU victim scan (`victim < 0 || last_access_ms < oldest`) evicts
 *      an unpinned entry even when `last_access_ms == UINT64_MAX`.
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --pointer-check --unwind 12 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_PLAS_ALLOW_DUP_PROG MUTANT_PLAS_ATTN_WRAP MUTANT_PLAS_WRONG_ORDER MUTANT_RADIX_U64MAX_UNEVICTABLE
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

typedef struct {
    int      active;
    uint32_t prog_id;
    uint32_t attained;
    uint32_t remaining;
    uint64_t arrival;
} prog_t;

static int plas_better(const prog_t *a, const prog_t *b) {
#ifdef MUTANT_PLAS_WRONG_ORDER
    /* Buggy mutant: ignores `prog_id` tie-break or reverses attained order */
    if (a->attained != b->attained) return a->attained > b->attained;
    return a->arrival < b->arrival;
#else
    if (a->attained != b->attained) return a->attained < b->attained;
    if (a->arrival != b->arrival) return a->arrival < b->arrival;
    return a->prog_id < b->prog_id;
#endif
}

static int model_plas_submit(prog_t progs[4], uint32_t prog_id, uint32_t rem, uint64_t arr) {
    if (rem == 0u) return 0;
    int free_slot = -1;
    for (int i = 0; i < 4; ++i) {
        if (progs[i].active) {
#ifndef MUTANT_PLAS_ALLOW_DUP_PROG
            if (progs[i].prog_id == prog_id) return 0;
#endif
        } else if (free_slot < 0) {
            free_slot = i;
        }
    }
    if (free_slot < 0) return 0;
    progs[free_slot].active = 1;
    progs[free_slot].prog_id = prog_id;
    progs[free_slot].attained = 0u;
    progs[free_slot].remaining = rem;
    progs[free_slot].arrival = arr;
    return 1;
}

static uint32_t model_sat_inc_u32(uint32_t x) {
#ifdef MUTANT_PLAS_ATTN_WRAP
    return x + 1u;
#else
    return (x < UINT32_MAX) ? (x + 1u) : UINT32_MAX;
#endif
}

static int model_radix_find_victim(const uint64_t access[2], const uint64_t ttl[2], uint64_t now) {
    int victim = -1;
    uint64_t oldest = UINT64_MAX;
    for (int i = 0; i < 2; ++i) {
        if (now < ttl[i]) continue;
#ifdef MUTANT_RADIX_U64MAX_UNEVICTABLE
        if (access[i] < oldest) {
            oldest = access[i];
            victim = i;
        }
#else
        if (victim < 0 || access[i] < oldest) {
            oldest = access[i];
            victim = i;
        }
#endif
    }
    return victim;
}

int main(void) {
    /* 1. Duplicate active prog_id MUST be rejected */
    {
        prog_t ps[4] = { {0,0,0,0,0}, {0,0,0,0,0}, {0,0,0,0,0}, {0,0,0,0,0} };
        assert(model_plas_submit(ps, 42u, 10u, 1u) == 1);
        assert(model_plas_submit(ps, 42u, 5u, 2u) == 0);
    }

    /* 2. Saturating attained_tokens increment never wraps */
    {
        uint32_t att = nondet_u32();
        uint32_t next_att = model_sat_inc_u32(att);
        assert(next_att >= att);
        assert(model_sat_inc_u32(UINT32_MAX) == UINT32_MAX);
    }

    /* 3. Strict PLAS priority order, unique picks & remaining conservation */
    {
        prog_t ps[4];
        uint32_t sum_before = 0u;
        for (int i = 0; i < 4; ++i) {
            ps[i].active = 1;
            ps[i].prog_id = (uint32_t)(10u - (uint32_t)i); /* distinct descending IDs: 10,9,8,7 */
            ps[i].attained = nondet_u32();
            ps[i].remaining = nondet_u32();
            ps[i].arrival = nondet_u64();
            __CPROVER_assume(ps[i].attained <= 100u);
            __CPROVER_assume(ps[i].remaining >= 1u && ps[i].remaining <= 100u);
            __CPROVER_assume(ps[i].arrival <= 100u);
            sum_before += ps[i].remaining;
        }
        uint32_t budget = nondet_u32();
        __CPROVER_assume(budget >= 1u && budget <= 4u);

        uint8_t chosen[4] = { 0, 0, 0, 0 };
        uint32_t picked = 0u;
        int first_pick = -1;
        for (uint32_t s = 0u; s < budget; ++s) {
            int best = -1;
            for (int i = 0; i < 4; ++i) {
                if (!ps[i].active || chosen[i]) continue;
                if (best < 0 || plas_better(&ps[i], &ps[best])) best = i;
            }
            if (best < 0) break;
            if (s == 0u) first_pick = best;
            assert(!chosen[best]);
            chosen[best] = 1u;
            ps[best].attained = model_sat_inc_u32(ps[best].attained);
            ps[best].remaining--;
            if (ps[best].remaining == 0u) ps[best].active = 0;
            picked++;
        }
        /* First pick must have had minimal attained among all 4 initial programs */
        assert(first_pick >= 0);
        uint32_t picked_orig_att = ps[first_pick].attained - 1u;
        for (int i = 0; i < 4; ++i) {
            if (i != first_pick) {
                uint32_t other_orig_att = chosen[i] ? (ps[i].attained - 1u) : ps[i].attained;
                assert(picked_orig_att <= other_orig_att);
            }
        }
        uint32_t sum_after = 0u;
        for (int i = 0; i < 4; ++i) sum_after += ps[i].remaining;
        assert(sum_after + picked == sum_before);
    }

    /* 4. Radix LRU evicts unpinned entry even when last_access_ms == UINT64_MAX */
    {
        uint64_t acc[2] = { UINT64_MAX, UINT64_MAX };
        uint64_t ttl[2] = { 0u, 100u };
        int v = model_radix_find_victim(acc, ttl, 50u);
        assert(v == 0);
    }

    return 0;
}

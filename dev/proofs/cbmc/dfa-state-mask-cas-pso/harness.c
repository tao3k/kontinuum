/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_DROP_CAS_LOSER_FREE MUTANT_SKIP_VOCAB_MISMATCH_CHECK MUTANT_ALLOW_SPECIAL_ON_OOM MUTANT_UNBOUNDED_DFA_STATES
 *
 * Weak-Memory PSO CBMC Proof of Lock-Free CAS Byte-DFA State-Mask Publication
 * & Fail-Closed Security Guards (`csrc/core/dfa.c`):
 *   - Models two concurrent SMP threads (`T0`, `T1`) racing to compile the same
 *     cold state mask on ONE shared `kont_dfa_t` under Partial Store Order (`--mm pso`):
 *       1. Each worker allocates a thread-local bitset (`slot 1` for T0, `slot 2`
 *          for T1), populates its payload + `vocab_size`, and executes a
 *          Release-Acquire CAS on `g_state_mask_ptr` (`0 -> slot`).
 *       2. Exactly ONE winner publishes its slot and increments `g_cached_masks`;
 *          the loser deterministically destroys its local slot (`g_live_bitsets--`)
 *          and returns the canonical winner slot, observing the fully populated
 *          payload across PSO store buffers!
 *   - Also proves fail-closed enforcement of:
 *       3. `KONT_DFA_MAX_STATES = 65536` upper cap in `kont_dfa_create`.
 *       4. Pinned `vocab_size` mismatch rejection on fast-path cache hit.
 *       5. Fail-closed specials OOM rejection (never silently permitting non-EOS
 *          special tokens when `is_special` allocation fails) + `step_token`
 *          non-EOS special-token exclusion.
 */

#include <assert.h>
#include <stdint.h>

#define KONT_DFA_MAX_STATES 65536u
#define MASK_PAYLOAD_VALID  0x5A3Cu
#define PINNED_VOCAB        128u

extern uint32_t nondet_uint(void);

static void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

/* Explicit scalar slots for CBMC --mm pso precision (0 = NULL, 1 = T0 bitset, 2 = T1 bitset). */
static uint32_t g_pinned_vocab   = PINNED_VOCAB;
static uint32_t g_state_mask_ptr = 0u;
static uint32_t g_cached_masks   = 0u;
static uint32_t g_live_bitsets   = 0u;
static uint32_t g_cas_losses     = 0u;

static uint32_t g_bs1_vocab   = 0u;
static uint32_t g_bs1_payload = 0u;
static uint32_t g_bs1_alive   = 0u;

static uint32_t g_bs2_vocab   = 0u;
static uint32_t g_bs2_payload = 0u;
static uint32_t g_bs2_alive   = 0u;

static uint32_t g_t0_ret = 0u;
static uint32_t g_t1_ret = 0u;
static uint32_t g_t0_done = 0u;
static uint32_t g_t1_done = 0u;

static int dfa_create_valid(uint32_t num_states, int32_t start_state) {
    if (num_states == 0u || start_state < 0 || (uint32_t)start_state >= num_states) return 0;
#ifndef MUTANT_UNBOUNDED_DFA_STATES
    if (num_states > KONT_DFA_MAX_STATES) return 0;
#endif
    return 1;
}

static uint32_t dfa_fast_path_lookup(uint32_t req_vocab) {
    uint32_t cached = g_state_mask_ptr;
    fence_acquire();
    if (cached == 0u) return 0u;
#ifndef MUTANT_SKIP_VOCAB_MISMATCH_CHECK
    if (g_pinned_vocab != req_vocab) return 0u;
    uint32_t cv = (cached == 1u) ? g_bs1_vocab : g_bs2_vocab;
    if (cv != req_vocab) return 0u;
#else
    (void)req_vocab;
#endif
    return cached;
}

static uint32_t dfa_compile_and_cas_slot(uint32_t my_slot, uint32_t req_vocab) {
    /* Allocate & initialize thread-local bitset outside any lock. */
    if (my_slot == 1u) {
        g_bs1_vocab   = req_vocab;
        g_bs1_payload = MASK_PAYLOAD_VALID;
        g_bs1_alive   = 1u;
    } else {
        g_bs2_vocab   = req_vocab;
        g_bs2_payload = MASK_PAYLOAD_VALID;
        g_bs2_alive   = 1u;
    }
    __CPROVER_atomic_begin();
    g_live_bitsets += 1u;
    __CPROVER_atomic_end();

    /* Release-Acquire CAS publication into `state_masks[state]`. */
    fence_release();
    uint32_t winner = 0u;
    int won = 0;
    __CPROVER_atomic_begin();
    if (g_state_mask_ptr == 0u) {
        g_state_mask_ptr = my_slot;
        winner = my_slot;
        g_cached_masks += 1u;
        won = 1;
    } else {
        winner = g_state_mask_ptr;
        g_cas_losses += 1u;
        won = 0;
    }
    __CPROVER_atomic_end();
    fence_acquire();

    if (won) {
        return my_slot;
    }

    /* Losing thread destroys its thread-local bitset deterministically -> 0 leaks! */
#ifndef MUTANT_DROP_CAS_LOSER_FREE
    if (my_slot == 1u) g_bs1_alive = 0u;
    else               g_bs2_alive = 0u;
    __CPROVER_atomic_begin();
    assert(g_live_bitsets > 0u);
    g_live_bitsets -= 1u;
    __CPROVER_atomic_end();
#endif

    /* Winner bitset MUST be alive and fully visible under PSO! */
    if (winner == 1u) {
        assert(g_bs1_alive == 1u);
        assert(g_bs1_vocab == req_vocab);
        assert(g_bs1_payload == MASK_PAYLOAD_VALID);
    } else {
        assert(winner == 2u);
        assert(g_bs2_alive == 1u);
        assert(g_bs2_vocab == req_vocab);
        assert(g_bs2_payload == MASK_PAYLOAD_VALID);
    }
    return winner;
}

static void worker_t0(void) {
    g_t0_ret = dfa_compile_and_cas_slot(1u, PINNED_VOCAB);
    fence_release();
    g_t0_done = 1u;
}

static void worker_t1(void) {
    g_t1_ret = dfa_compile_and_cas_slot(2u, PINNED_VOCAB);
    fence_release();
    g_t1_done = 1u;
}

/* Fail-closed specials OOM check: when specials allocation fails, mask compilation
 * MUST return 0 (NULL) rather than permitting non-EOS special token `tok_is_special`. */
static int dfa_mask_allows_under_oom(int specials_oom, int tok_is_non_eos_special) {
    int has_specials = specials_oom ? 0 : 1;
#ifndef MUTANT_ALLOW_SPECIAL_ON_OOM
    if (!has_specials) return -1; /* fail closed -> NULL mask returned to caller */
#endif
    if (has_specials && tok_is_non_eos_special) return 0;
    return 1;
}

int main(void) {
    /* 1. State cap check (`KONT_DFA_MAX_STATES = 65536`). */
    assert(dfa_create_valid(0u, 0) == 0);
    assert(dfa_create_valid(KONT_DFA_MAX_STATES, 0) == 1);
    assert(dfa_create_valid(KONT_DFA_MAX_STATES + 1u, 0) == 0);
    uint32_t sym_st = nondet_uint();
    if (sym_st > KONT_DFA_MAX_STATES) {
        assert(dfa_create_valid(sym_st, 0) == 0);
    }

    /* 2. Concurrent PSO lock-free CAS race on the same cold DFA state. */
    __CPROVER_ASYNC_1: worker_t1();
    worker_t0();
    __CPROVER_assume(g_t0_done == 1u && g_t1_done == 1u);
    fence_acquire();

    /* Single canonical winner, zero leaked candidate bitsets, exact cached count = 1. */
    assert(g_state_mask_ptr == 1u || g_state_mask_ptr == 2u);
    assert(g_t0_ret == g_state_mask_ptr);
    assert(g_t1_ret == g_state_mask_ptr);
    assert(g_cached_masks == 1u);
    assert(g_cas_losses == 1u);
    assert(g_live_bitsets == 1u);

    /* 3. Fast-path cache hit MUST enforce pinned `vocab_size` equality fail-closed. */
    assert(dfa_fast_path_lookup(PINNED_VOCAB) == g_state_mask_ptr);
    assert(dfa_fast_path_lookup(PINNED_VOCAB + 16u) == 0u);
    assert(dfa_fast_path_lookup(PINNED_VOCAB - 1u) == 0u);

    /* 4. Specials OOM MUST fail closed (never silently allow non-EOS special tokens). */
    assert(dfa_mask_allows_under_oom(0, 1) == 0);
    assert(dfa_mask_allows_under_oom(1, 1) == -1);

    /* 5. Clean DFA destroy frees the single installed winner bitset -> live == 0. */
    g_live_bitsets -= 1u;
    assert(g_live_bitsets == 0u);
    return 0;
}

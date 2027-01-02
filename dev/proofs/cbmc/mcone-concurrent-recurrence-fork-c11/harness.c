/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded CBMC C11 Verification & Red-Team Mutation Harness for:
 *   1. Demand-Driven Adaptive Dyadic Concurrent GDN Recurrence Replay
 *      (zero hardcoded scratch width): derives `eff_cap = min(plat_cap,
 *      byte_budget / (n_gdn * row_bytes))`, grows dyadically on demand,
 *      verifies `total_bytes <= byte_budget`, pairwise disjoint per-layer
 *      `y_out` byte spans, and mandatory cached replay-tape eviction on
 *      buffer growth before freeing the previous device buffer.
 *   2. Post-Spine Dark-Slot Neural Top-2 Fork Grafting, verifying `K >= 2`
 *      competing root reservation, distinct sibling tokens, zero cross-tree
 *      ancestor mask leakage, leading-spine zero-compaction, and exact
 *      compaction triggering on rescued fork hits.
 *
 * Red-team mutants (`-DMUTANT=1..6`):
 *   1: Ignore memory byte budget (`eff_cap = plat_cap`), overflowing budget.
 *   2: Skip replay-tape cache eviction when growing & freeing `old_bid`.
 *   3: Allow fork budget to consume the final competing root slot (`K = 1`).
 *   4: Allow duplicate sibling fork token (`alt_tok == primary_child_tok`).
 *   5: Skip compaction on a rescued neural fork hit (`acc = [0, fork_slot]`).
 *   6: Tag fork node with competing root id `1` instead of `0` (cross-tree leak).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);
extern int32_t nondet_i32(void);

static uint32_t next_pow2_u32(uint32_t x) {
  uint32_t p = 1U;
  for (uint32_t i = 0U; i < 6U; i++) {
    if (p >= x) return p;
    p <<= 1U;
  }
  return p;
}

static uint32_t adaptive_scratch_width(uint32_t cur_w, uint32_t n_acc,
                                       uint32_t plat_cap, uint32_t n_gdn,
                                       uint32_t row_bytes, uint64_t byte_budget) {
  if (n_acc == 0U || plat_cap == 0U || n_gdn == 0U || row_bytes == 0U || byte_budget == 0ULL) {
    return 0U;
  }
  uint64_t per_step = (uint64_t)n_gdn * (uint64_t)row_bytes;
  uint64_t mem_cap64 = byte_budget / per_step;
  uint32_t mem_cap = (mem_cap64 > 64ULL) ? 64U : (uint32_t)mem_cap64;
#if MUTANT == 1
  uint32_t eff_cap = plat_cap;
#else
  uint32_t eff_cap = (plat_cap < mem_cap) ? plat_cap : mem_cap;
#endif
  if (n_acc > eff_cap) return 0U;
  if (cur_w >= n_acc && cur_w <= eff_cap) return cur_w;
  uint32_t p2 = next_pow2_u32(n_acc);
  return (p2 < eff_cap) ? p2 : eff_cap;
}

static uint32_t dark_slot_fork_budget(uint32_t cap, uint32_t p_depth,
                                      uint32_t max_forks) {
#if MUTANT == 3
  uint32_t spare = (p_depth < cap) ? (cap - p_depth) : 0U;
#else
  uint32_t spare = (p_depth + 1U < cap) ? (cap - p_depth - 1U) : 0U;
#endif
  return (spare < max_forks) ? spare : max_forks;
}

static bool fork_candidate_ok(uint32_t par, uint32_t p_depth,
                              int32_t prim_tok, int32_t alt_tok,
                              uint32_t p2_bps, uint32_t min_p2_bps) {
#if MUTANT == 4
  return (par + 1U < p_depth) && (alt_tok >= 0) && (p2_bps >= min_p2_bps);
#else
  return (par + 1U < p_depth) && (alt_tok >= 0) && (alt_tok != prim_tok) &&
         (p2_bps >= min_p2_bps);
#endif
}

static bool needs_compact_for_path(const uint32_t *acc, uint32_t n_acc) {
#if MUTANT == 5
  (void)acc;
  (void)n_acc;
  return false;
#else
  for (uint32_t i = 0U; i < n_acc; i++) {
    if (acc[i] != i) return true;
  }
  return false;
#endif
}

int main(void) {
  /* 1. Demand-driven adaptive dyadic recurrent scratch width & cache coherency. */
  uint32_t n_gdn    = nondet_u32();
  uint32_t plat_cap = nondet_u32();
  uint32_t cur_w    = nondet_u32();
  uint32_t n_acc    = nondet_u32();
  uint32_t row_bytes = 32U * 128U * 4U; /* 16 KiB per-layer row */
  uint64_t budget    = 4ULL * 1024ULL * 1024ULL;
  __CPROVER_assume(n_gdn == 24U || n_gdn == 30U || n_gdn == 64U);
  __CPROVER_assume(plat_cap == 4U || plat_cap == 8U || plat_cap == 16U);
  __CPROVER_assume(cur_w == 0U || cur_w == 2U || cur_w == 4U || cur_w == 8U);
  __CPROVER_assume(n_acc >= 1U && n_acc <= 10U);

  uint32_t new_w = adaptive_scratch_width(cur_w, n_acc, plat_cap, n_gdn, row_bytes, budget);
  if (new_w > 0U) {
    assert(new_w >= n_acc);
    assert(new_w <= plat_cap);
    uint64_t y_stride = (uint64_t)row_bytes * (uint64_t)new_w;
    uint64_t total_b  = (uint64_t)n_gdn * y_stride;
    assert(total_b <= budget);

    /* Pairwise disjoint per-layer y_out byte spans. */
    uint32_t gi = nondet_u32();
    uint32_t gj = nondet_u32();
    __CPROVER_assume(gi < n_gdn && gj < n_gdn && gi != gj);
    uint64_t a0 = (uint64_t)gi * y_stride;
    uint64_t a1 = a0 + y_stride;
    uint64_t b0 = (uint64_t)gj * y_stride;
    uint64_t b1 = b0 + y_stride;
    assert(a1 <= b0 || b1 <= a0);

    /* Cache coherency: reallocating a live buffer must evict stale cached tapes. */
    bool reallocated = (cur_w > 0U && new_w != cur_w);
    uint32_t active_buf_id = 1U;
    uint32_t cached_tape_buf_id = (cur_w > 0U) ? 1U : 0U;
    if (reallocated) {
      active_buf_id = 2U;
#if MUTANT == 2
      /* Bug: forgot to evict cached replay tapes pointing at freed buffer 1 */
#else
      cached_tape_buf_id = 0U;
#endif
    }
    if (cached_tape_buf_id != 0U) {
      assert(cached_tape_buf_id == active_buf_id);
    }
  } else {
    uint64_t per_step = (uint64_t)n_gdn * (uint64_t)row_bytes;
    uint64_t mem_cap  = budget / per_step;
    uint64_t eff_cap  = ((uint64_t)plat_cap < mem_cap) ? (uint64_t)plat_cap : mem_cap;
    assert((uint64_t)n_acc > eff_cap);
  }

  /* 2. Post-spine dark-slot neural fork grafting topology & isolation. */
  uint32_t cap = 8U;
  uint32_t p_depth = nondet_u32();
  __CPROVER_assume(p_depth >= 2U && p_depth <= 7U);

  uint32_t budget_f = dark_slot_fork_budget(cap, p_depth, 2U);
  assert(p_depth + budget_f + 1U <= cap);

  int32_t prim_c1 = 101;
  int32_t alt_c1  = nondet_i32();
  __CPROVER_assume(alt_c1 >= 100 && alt_c1 <= 105);
  bool f1_ok = fork_candidate_ok(0U, p_depth, prim_c1, alt_c1, 2000U, 1200U);
  if (alt_c1 == prim_c1) {
    assert(!f1_ok);
  }

  uint32_t n_forks = (budget_f >= 1U && f1_ok) ? 1U : 0U;
  uint32_t rem_after_forks = cap - p_depth - n_forks;
  assert(rem_after_forks >= 1U);
  uint32_t k_roots = 1U + rem_after_forks;
  if (k_roots > 4U) k_roots = 4U;
  assert(k_roots >= 2U);

  uint64_t am[8] = {0};
  uint32_t root_of[8] = {0};
  int32_t  parent[8] = {0};
  uint32_t idx = 0U;

  for (uint32_t d = 0U; d < p_depth; d++) {
    parent[idx]  = (d == 0U) ? -1 : (int32_t)(d - 1U);
    am[idx]      = (d == 0U) ? 1ULL : (am[d - 1U] | (1ULL << idx));
    root_of[idx] = 0U;
    idx++;
  }

  for (uint32_t r = 1U; r < k_roots; r++) {
    parent[idx]  = -1;
    am[idx]      = (1ULL << idx);
    root_of[idx] = r;
    idx++;
  }

  uint32_t fork_slot = 0U;
  if (n_forks == 1U && idx < cap) {
    fork_slot = idx;
    assert(fork_slot >= p_depth);
    parent[fork_slot]  = 0;
    am[fork_slot]      = am[0] | (1ULL << fork_slot);
#if MUTANT == 6
    root_of[fork_slot] = 1U;
#else
    root_of[fork_slot] = 0U;
#endif
    idx++;
  } else {
    n_forks = 0U;
  }
  assert(idx <= cap);

  uint64_t rmask[4] = {0, 0, 0, 0};
  for (uint32_t i = 0U; i < idx; i++) {
    assert(root_of[i] < k_roots);
    assert(parent[i] < (int32_t)i);
    rmask[root_of[i]] |= am[i];
  }
  for (uint32_t r1 = 0U; r1 < k_roots; r1++) {
    for (uint32_t r2 = r1 + 1U; r2 < k_roots; r2++) {
      assert((rmask[r1] & rmask[r2]) == 0ULL);
    }
  }

  uint32_t lead_acc[8];
  for (uint32_t i = 0U; i < p_depth; i++) lead_acc[i] = i;
  assert(!needs_compact_for_path(lead_acc, p_depth));

  if (n_forks == 1U) {
    uint32_t fork_acc[2] = {0U, fork_slot};
    assert(needs_compact_for_path(fork_acc, 2U));
  }

  return 0;
}

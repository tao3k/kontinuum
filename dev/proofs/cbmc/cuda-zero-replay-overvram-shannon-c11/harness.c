/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Zero-Replay Multi-Slot `GDN` Rollback Ring slot indexing & zero replay
 *      dispatch (`k < nslots => replay = 0, slot == k`: `REQ-EDVM-69`),
 *   2. Zero-Hardcoding Over-VRAM Residency Planner (`peak_vram <= usable_vram`
 *      across pure 2-slab and dynamic auto-pin modes: `REQ-EDVM-70`),
 *   3. Race-Free Alternating 2-Slab Double-Buffer (`cur != nxt`, previous layer
 *      ticket awaited before overwriting `nxt`: `REQ-EDVM-70`),
 *   4. Pure-KV `0.000 ms` Speculative Cursor Rollback (`new_pos == pos0 + k + 1`:
 *      `REQ-EDVM-70`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

typedef struct {
  uint32_t slot_used;
  uint32_t replay_tokens;
} zrr_outcome_t;

/* 1. Multi-slot GDN zero-replay rollback selector */
static zrr_outcome_t zrr_select_rollback(uint32_t k, uint32_t nslots) {
  zrr_outcome_t out;
#ifdef MUTANT_1
  /* Adversarial: still trigger full k+1 token replay even when k < nslots */
  out.slot_used = 0u;
  out.replay_tokens = k + 1u;
  return out;
#else
  if (k < nslots) {
#ifdef MUTANT_2
    /* Adversarial: restore slot 0 (post-tok-0) instead of post-tok-k -> GDN state corruption */
    out.slot_used = 0u;
#else
    out.slot_used = k;
#endif
    out.replay_tokens = 0u;
    return out;
  }
  out.slot_used = nslots - 1u;
  out.replay_tokens = k - (nslots - 1u);
  return out;
#endif
}

/* 2. Zero-hardcoding over-VRAM dynamic residency planner (MiB units) */
static uint32_t overvram_plan_pinned(uint32_t vram_mib, uint32_t fixed_mib,
                                     uint32_t n_layers, uint32_t layer_mib,
                                     int auto_pin) {
  uint32_t usable = (vram_mib * 800u) / 1000u;
  if (!auto_pin) return 0u;
#ifdef MUTANT_3
  /* Adversarial: ignore usable VRAM cap and pin all layers -> OOM crash */
  (void)usable; (void)fixed_mib; (void)layer_mib;
  return n_layers;
#else
  if (usable <= fixed_mib || layer_mib == 0u) return 0u;
  uint32_t avail = usable - fixed_mib;
  uint32_t max_pin = avail / layer_mib;
  return (max_pin < n_layers) ? max_pin : n_layers;
#endif
}

/* 3. Race-free double-buffer slab alternation (`cur` compute slab vs `nxt` DMA slab) */
static uint32_t double_buf_next_slab(uint32_t cur_slab) {
#ifdef MUTANT_4
  /* Adversarial: stream layer l+1 into active compute slab -> GPU data race */
  return cur_slab;
#else
  return 1u - (cur_slab & 1u);
#endif
}

/* 4. Pure-KV speculative verify cursor commit (`0.000 ms` rollback) */
static uint32_t kv_spec_next_pos(uint32_t pos0, uint32_t M, uint32_t k, int rejected) {
  if (!rejected) return pos0 + M;
#ifdef MUTANT_5
  /* Adversarial: leave cursor at pos0 + M after partial reject -> KV corruption */
  (void)k;
  return pos0 + M;
#else
  return pos0 + k + 1u;
#endif
}

int main(void) {
  /* 1. Multi-slot GDN ring: all k < 7 restore exact slot k with 0 replay! */
  for (uint32_t k = 0u; k < 7u; ++k) {
    zrr_outcome_t r = zrr_select_rollback(k, 7u);
    assert(r.slot_used == k);
    assert(r.replay_tokens == 0u);
  }
  /* Tail fallback when k >= nslots replays only (k - (nslots - 1)) tokens */
  zrr_outcome_t rf = zrr_select_rollback(5u, 3u);
  assert(rf.slot_used == 2u);
  assert(rf.replay_tokens == 3u);

  /* 2. Over-VRAM planner never exceeds usable VRAM on 24 GiB GPU running 80L 39 GiB model */
  uint32_t vram = 22563u, fixed = 4581u, nl = 80u, lsz = 486u;
  uint32_t usable = (vram * 800u) / 1000u;
  uint32_t pin_auto = overvram_plan_pinned(vram, fixed, nl, lsz, 1);
  uint32_t pin_pure = overvram_plan_pinned(vram, fixed, nl, lsz, 0);
  assert(pin_pure == 0u);
  assert(pin_auto > 0u && pin_auto < nl);
  assert(fixed + pin_auto * lsz <= usable);

  /* 3. Double-buffer ping-pong slab alternation is strictly disjoint */
  assert(double_buf_next_slab(0u) == 1u);
  assert(double_buf_next_slab(1u) == 0u);

  /* 4. Pure-KV speculative cursor rollback */
  assert(kv_spec_next_pos(5u, 8u, 7u, 0) == 13u);
  assert(kv_spec_next_pos(5u, 4u, 1u, 1) == 7u);

  return 0;
}

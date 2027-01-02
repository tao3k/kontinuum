/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking & Red-Team Mutation Harness for:
 *   OS-Coexistent Ultra-Low-Memory Elastic Precision MoE Governor (`OCM-1..4`).
 *
 * Baseline verification:
 *   cbmc --bounds-check --signed-overflow-check --unwind 16 --unwinding-assertions harness.c
 *
 * Adversarial mutant kill matrix (all 6 mutants MUST fail with exit code 10):
 *   -DMUTANT_1 : Ignore `avail_burn_mib_per_s` proactive yield trigger (`OCM-1`)
 *   -DMUTANT_2 : Exceed foreground-safe budget ceiling under UMA pressure (`OCM-1`)
 *   -DMUTANT_3 : Allow in-place Q2 demotion of Base-Core or pinned slot (`OCM-2`)
 *   -DMUTANT_4 : Permit lossy Q2 execution under `exact_lossless` mode (`OCM-2`)
 *   -DMUTANT_5 : Pollute OS page cache (`file_backed_delta > 0`) under direct stream (`OCM-3`)
 *   -DMUTANT_6 : Invert semantic priority by demoting active clause during background trim (`OCM-4`)
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool     nondet_bool(void);

enum {
  N_EXPERTS     = 8,
  BASE_CORE_CAP = 2,
  Q4_BYTES      = 18,
  Q2_EORA_BYTES = 12,
  Q2_WARM_BYTES = 10,
  RING_CAP_MIB  = 32
};

enum {
  REGIME_NOMINAL           = 0,
  REGIME_COEXIST_TRIM      = 1,
  REGIME_PRESSURE_CONTRACT = 2,
  REGIME_CRITICAL_SURVIVAL = 3
};

enum {
  TIER_BASE_CORE     = 0,
  TIER_Q4_HOT        = 1,
  TIER_Q2_EORA       = 2,
  TIER_Q2_WARM       = 3,
  TIER_COLD_UNLOADED = 4
};

typedef struct {
  uint32_t eid;
  uint32_t tier;
  uint32_t owner_intent;
  uint32_t owner_clause;
  uint32_t inflight_pins;
  bool     deferred_demote;
  bool     deferred_unload;
} elastic_slot_t;

static uint32_t tier_bytes(uint32_t tier) {
  if (tier == TIER_BASE_CORE || tier == TIER_Q4_HOT) return Q4_BYTES;
  if (tier == TIER_Q2_EORA) return Q2_EORA_BYTES;
  if (tier == TIER_Q2_WARM) return Q2_WARM_BYTES;
  return 0;
}

static uint32_t demote_one_step(uint32_t tier) {
  if (tier == TIER_Q4_HOT)  return TIER_Q2_EORA;
  if (tier == TIER_Q2_EORA) return TIER_Q2_WARM;
  if (tier == TIER_Q2_WARM) return TIER_COLD_UNLOADED;
  return tier;
}

static uint32_t classify_coexist_regime(
    uint32_t fg_reserve, uint32_t cushion, uint32_t decomp_warn, uint32_t decomp_crit,
    uint32_t comp_warn, uint32_t avail_mib, uint32_t comp_mib, uint32_t swapout_ps,
    uint32_t decomp_ps, uint32_t avail_burn, uint32_t pressure) {
  if (pressure >= 2 || swapout_ps > 0 || avail_mib * 2 <= fg_reserve) {
    return REGIME_CRITICAL_SURVIVAL;
  }
  if (pressure == 1 || avail_mib < fg_reserve || decomp_ps >= decomp_crit) {
    return REGIME_PRESSURE_CONTRACT;
  }
#ifdef MUTANT_1
  (void)avail_burn;
  if (decomp_ps >= decomp_warn || comp_mib >= comp_warn || avail_mib < fg_reserve + cushion) {
    return REGIME_COEXIST_TRIM;
  }
#else
  if (avail_burn > 0 || decomp_ps >= decomp_warn || comp_mib >= comp_warn ||
      avail_mib < fg_reserve + cushion) {
    return REGIME_COEXIST_TRIM;
  }
#endif
  return REGIME_NOMINAL;
}

static uint32_t compute_target_budget(
    uint32_t base_core_mib, uint32_t cur_moe_mib, uint32_t max_moe_mib,
    uint32_t fg_reserve_mib, uint32_t avail_mib, uint32_t regime) {
  uint32_t total_pool = avail_mib + cur_moe_mib;
  uint32_t fg_safe    = (total_pool >= fg_reserve_mib) ? (total_pool - fg_reserve_mib) : 0;
  uint32_t capped     = (fg_safe < max_moe_mib) ? fg_safe : max_moe_mib;
#ifdef MUTANT_2
  uint32_t clamped    = max_moe_mib;
#else
  uint32_t clamped    = (capped > base_core_mib) ? capped : base_core_mib;
#endif
  if (regime == REGIME_NOMINAL) return clamped;
  if (regime == REGIME_COEXIST_TRIM) {
    uint32_t q = (clamped * 3) / 4;
    return (q > base_core_mib) ? q : base_core_mib;
  }
  if (regime == REGIME_PRESSURE_CONTRACT) {
    uint32_t h = clamped / 2;
    return (h > base_core_mib) ? h : base_core_mib;
  }
  return base_core_mib;
}

static void step_demote_slot(elastic_slot_t *s) {
#ifdef MUTANT_3
  s->tier = demote_one_step(s->tier);
  s->deferred_demote = false;
#else
  if (s->eid >= BASE_CORE_CAP && s->tier != TIER_BASE_CORE) {
    if (s->inflight_pins == 0) {
      s->tier = demote_one_step(s->tier);
      s->deferred_demote = false;
    } else {
      s->deferred_demote = true;
    }
  }
#endif
}

static void unpin_slot(elastic_slot_t *s) {
  if (s->inflight_pins > 0) {
    s->inflight_pins -= 1;
  }
  if (s->inflight_pins == 0 && s->eid >= BASE_CORE_CAP && s->tier != TIER_BASE_CORE) {
    if (s->deferred_unload) {
      s->tier = TIER_COLD_UNLOADED;
      s->deferred_unload = false;
      s->deferred_demote = false;
    } else if (s->deferred_demote) {
      s->tier = demote_one_step(s->tier);
      s->deferred_demote = false;
    }
  }
}

static bool admit_lossy_q2_execution(bool exact_lossless, bool grammar_constrained, uint32_t tier) {
  if (tier == TIER_Q2_EORA || tier == TIER_Q2_WARM) {
#ifdef MUTANT_4
    (void)exact_lossless;
    return !grammar_constrained;
#else
    return (!exact_lossless) && (!grammar_constrained);
#endif
  }
  return true;
}

static uint32_t contraction_priority(uint32_t active_intent, uint32_t active_clause,
                                     const elastic_slot_t *s) {
  if (s->eid < BASE_CORE_CAP || s->tier == TIER_BASE_CORE || s->inflight_pins > 0) {
    return 3;
  }
  if (s->owner_intent != active_intent) {
    return 0;
  }
#ifdef MUTANT_6
  (void)active_clause;
  return 1;
#else
  if (active_clause > 0 && s->owner_clause == active_clause) {
    return 2;
  }
  return 1;
#endif
}

static uint32_t layer_resident_bytes(const elastic_slot_t slots[N_EXPERTS]) {
  uint32_t total = 0;
  for (uint32_t i = 0; i < N_EXPERTS; ++i) {
    total += tier_bytes(slots[i].tier);
  }
  return total;
}

int main(void) {
  /* ── OCM-1: Proactive Foreground Headroom Conservation & Early Yield ── */
  uint32_t fg_reserve = 4096;
  uint32_t cushion    = 1024;
  uint32_t base_mib   = 1024;
  uint32_t max_mib    = 16384;
  uint32_t cur_mib    = nondet_uint();
  uint32_t avail_mib  = nondet_uint();
  uint32_t burn_mib   = nondet_uint();
  __CPROVER_assume(cur_mib >= base_mib && cur_mib <= max_mib);
  __CPROVER_assume(avail_mib <= 32768);
  __CPROVER_assume(avail_mib + cur_mib >= fg_reserve + base_mib);
  __CPROVER_assume(burn_mib >= 1 && burn_mib <= 4096);

  /* Browser burn starts while pressure=0 and swapout=0 -> MUST yield proactively! */
  uint32_t reg_burn = classify_coexist_regime(
      fg_reserve, cushion, 200, 1000, 3072, avail_mib, 512, 0, 0, burn_mib, 0);
  assert(reg_burn >= REGIME_COEXIST_TRIM);

  /* Target budget must preserve foreground reserve floor AND base-core floor. */
  uint32_t target_mib = compute_target_budget(
      base_mib, cur_mib, max_mib, fg_reserve, avail_mib, reg_burn);
  assert(target_mib >= base_mib);
  assert(target_mib + fg_reserve <= avail_mib + cur_mib);

  /* ── OCM-2: Four-Tier Elastic Lattice, Pin Safety & 0-ULP Guard ── */
  assert(Q2_WARM_BYTES > 0 && Q2_WARM_BYTES < Q2_EORA_BYTES && Q2_EORA_BYTES < Q4_BYTES);

  elastic_slot_t base_slot = { 0, TIER_BASE_CORE, 0, 0, 0, false, false };
  step_demote_slot(&base_slot);
  assert(base_slot.tier == TIER_BASE_CORE);

  elastic_slot_t pinned_slot = { 3, TIER_Q4_HOT, 1, 10, 1, false, false };
  step_demote_slot(&pinned_slot);
  assert(pinned_slot.tier == TIER_Q4_HOT);
  assert(pinned_slot.deferred_demote == true);
  unpin_slot(&pinned_slot);
  assert(pinned_slot.inflight_pins == 0);
  assert(pinned_slot.tier == TIER_Q2_EORA);
  assert(pinned_slot.deferred_demote == false);

  bool exact_lossless = nondet_bool();
  bool grammar_constr = nondet_bool();
  if (exact_lossless || grammar_constr) {
    assert(!admit_lossy_q2_execution(exact_lossless, grammar_constr, TIER_Q2_EORA));
    assert(!admit_lossy_q2_execution(exact_lossless, grammar_constr, TIER_Q2_WARM));
  }

  /* ── OCM-3: Page-Cache-Neutral Bounded Direct Streaming (`F_NOCACHE`) ── */
  uint32_t file_backed_delta = 0;
  uint32_t active_ring_mib   = 0;
  uint32_t n_streams         = nondet_uint();
  __CPROVER_assume(n_streams <= 12);
  for (uint32_t i = 0; i < n_streams; ++i) {
    uint32_t chunk = Q4_BYTES;
    active_ring_mib = (chunk <= RING_CAP_MIB) ? chunk : RING_CAP_MIB;
#ifdef MUTANT_5
    file_backed_delta += chunk;
#else
    file_backed_delta += 0;
#endif
  }
  assert(file_backed_delta == 0);
  assert(active_ring_mib <= RING_CAP_MIB);

  /* ── OCM-4: Semantic Priority Contraction & Monotonic Byte Reduction ── */
  elastic_slot_t slots[N_EXPERTS];
  for (uint32_t i = 0; i < N_EXPERTS; ++i) {
    slots[i].eid             = i;
    slots[i].tier            = (i < BASE_CORE_CAP) ? TIER_BASE_CORE : TIER_Q4_HOT;
    slots[i].owner_intent    = (i == 2 || i == 3) ? 1 : 2;
    slots[i].owner_clause    = (i == 4 || i == 5) ? 20 : 10;
    slots[i].inflight_pins   = (i == 7) ? 1 : 0;
    slots[i].deferred_demote = false;
    slots[i].deferred_unload = false;
  }

  uint32_t bytes_before = layer_resident_bytes(slots);
  /* Trim pass with max_prio = 1 (active intent = 2, active clause = 20). */
  for (uint32_t i = 0; i < N_EXPERTS; ++i) {
    uint32_t pr = contraction_priority(2, 20, &slots[i]);
    if (pr <= 1) {
      step_demote_slot(&slots[i]);
    }
  }
  uint32_t bytes_after = layer_resident_bytes(slots);
  assert(bytes_after < bytes_before);

  /* Base-Core (0, 1), Active Clause (4, 5), and Pinned (7) MUST stay Q4_HOT / BASE_CORE. */
  assert(slots[0].tier == TIER_BASE_CORE);
  assert(slots[1].tier == TIER_BASE_CORE);
  assert(slots[4].tier == TIER_Q4_HOT);
  assert(slots[5].tier == TIER_Q4_HOT);
  assert(slots[7].tier == TIER_Q4_HOT);
  /* Inactive intent (2, 3) and background (6) demoted in-place to Q2_EORA (0 SSD stall). */
  assert(slots[2].tier == TIER_Q2_EORA);
  assert(slots[3].tier == TIER_Q2_EORA);
  assert(slots[6].tier == TIER_Q2_EORA);

  return 0;
}

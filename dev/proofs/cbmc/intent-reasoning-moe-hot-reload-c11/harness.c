/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking & Red-Team Mutation Harness for:
 *   Intent- & Reasoning-Driven Demand-Paged MoE Hot-Reload / Causal Unload
 *   and Shannon Adaptive-K Routing (`IRM-1..4`).
 *
 * Baseline verification:
 *   cbmc --bounds-check --signed-overflow-check --unwind 16 --unwinding-assertions harness.c
 *
 * Adversarial mutant kill matrix (all 6 mutants MUST fail with exit code 10):
 *   -DMUTANT_1 : Prune cold expert even under `exact_lossless` mode (`IRM-1`)
 *   -DMUTANT_2 : Allow eviction of Base-Core expert `< BASE_CORE_CAP` (`IRM-2`)
 *   -DMUTANT_3 : Allow unload of inflight-pinned expert `pins > 0` (`IRM-2`)
 *   -DMUTANT_4 : Skip causal unload on `DReD` retracted clause -> zombie leak (`IRM-3`)
 *   -DMUTANT_5 : Corrupt surviving active clause during causal unload -> frame break (`IRM-3`)
 *   -DMUTANT_6 : Bypass hysteresis gate on unpredicted single-token cold spike (`IRM-4`)
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool     nondet_bool(void);

enum {
  N_EXPERTS      = 8,
  BASE_CORE_CAP  = 2,
  CAP_PER_LAYER  = 4,
  PROMOTE_THRESH = 2
};

enum {
  TIER_BASE_CORE     = 0,
  TIER_HOT_RESIDENT  = 1,
  TIER_COLD_UNLOADED = 2
};

typedef struct {
  uint32_t eid;
  uint32_t tier;
  uint32_t owner_intent;
  uint32_t owner_clause;
  uint32_t inflight_pins;
  bool     deferred_unload;
} expert_slot_t;

static uint32_t count_live_slots(const expert_slot_t slots[N_EXPERTS]) {
  uint32_t c = 0;
  for (uint32_t i = 0; i < N_EXPERTS; ++i) {
    if (slots[i].tier != TIER_COLD_UNLOADED) {
      ++c;
    }
  }
  return c;
}

static bool admit_tail_prune(bool exact_lossless, bool grammar_constrained,
                             bool has_hot, uint32_t mass_bps, uint32_t rem_budget_bps) {
#ifdef MUTANT_1
  (void)exact_lossless;
  return (!grammar_constrained) && has_hot && (mass_bps <= rem_budget_bps);
#else
  return (!exact_lossless) && (!grammar_constrained) && has_hot && (mass_bps <= rem_budget_bps);
#endif
}

static bool can_evict_or_unload(const expert_slot_t *s) {
#ifdef MUTANT_2
  bool dyn_ok = true;
#else
  bool dyn_ok = (s->eid >= BASE_CORE_CAP);
#endif
#ifdef MUTANT_3
  bool pin_ok = true;
#else
  bool pin_ok = (s->inflight_pins == 0);
#endif
  return dyn_ok && (s->tier == TIER_HOT_RESIDENT) && pin_ok;
}

static bool admit_demand_hot_reload(uint32_t miss_streak, bool reasoning_predicted) {
#ifdef MUTANT_6
  (void)miss_streak;
  (void)reasoning_predicted;
  return true;
#else
  return reasoning_predicted || (miss_streak >= PROMOTE_THRESH);
#endif
}

static void causal_unload_clause(expert_slot_t slots[N_EXPERTS], uint32_t dead_clause) {
#ifdef MUTANT_4
  (void)slots;
  (void)dead_clause;
  return;
#else
  for (uint32_t i = 0; i < N_EXPERTS; ++i) {
    expert_slot_t *s = &slots[i];
#ifdef MUTANT_5
    if (can_evict_or_unload(s)) {
      s->tier = TIER_COLD_UNLOADED;
      s->owner_intent = 0;
      s->owner_clause = 0;
      s->deferred_unload = false;
    }
#else
    if (s->eid >= BASE_CORE_CAP && s->tier == TIER_HOT_RESIDENT && s->owner_clause == dead_clause) {
      if (can_evict_or_unload(s)) {
        s->tier = TIER_COLD_UNLOADED;
        s->owner_intent = 0;
        s->owner_clause = 0;
        s->deferred_unload = false;
      } else {
        s->deferred_unload = true;
      }
    }
#endif
  }
#endif
}

static void unpin_slot(expert_slot_t *s) {
  if (s->inflight_pins > 0) {
    s->inflight_pins -= 1;
  }
  if (s->inflight_pins == 0 && s->deferred_unload &&
      s->eid >= BASE_CORE_CAP && s->tier == TIER_HOT_RESIDENT) {
    s->tier = TIER_COLD_UNLOADED;
    s->owner_intent = 0;
    s->owner_clause = 0;
    s->deferred_unload = false;
  }
}

static bool hot_reload_expert(expert_slot_t slots[N_EXPERTS], uint32_t target_eid,
                              uint32_t intent_id, uint32_t clause_id) {
  if (target_eid >= N_EXPERTS) return false;
  if (slots[target_eid].tier != TIER_COLD_UNLOADED) {
    return true;
  }
  uint32_t live = count_live_slots(slots);
  if (live >= CAP_PER_LAYER) {
    /* Find a quiescent non-Base-Core victim */
    int victim = -1;
    for (uint32_t i = 0; i < N_EXPERTS; ++i) {
      if (can_evict_or_unload(&slots[i])) {
        victim = (int)i;
        break;
      }
    }
    if (victim < 0) return false;
    slots[victim].tier = TIER_COLD_UNLOADED;
    slots[victim].owner_intent = 0;
    slots[victim].owner_clause = 0;
    slots[victim].deferred_unload = false;
  }
  slots[target_eid].tier = TIER_HOT_RESIDENT;
  slots[target_eid].owner_intent = intent_id;
  slots[target_eid].owner_clause = clause_id;
  slots[target_eid].deferred_unload = false;
  return true;
}

int main(void) {
  expert_slot_t slots[N_EXPERTS];
  for (uint32_t i = 0; i < N_EXPERTS; ++i) {
    slots[i].eid = i;
    slots[i].tier = (i < BASE_CORE_CAP) ? TIER_BASE_CORE : TIER_COLD_UNLOADED;
    slots[i].owner_intent = 0;
    slots[i].owner_clause = 0;
    slots[i].inflight_pins = 0;
    slots[i].deferred_unload = false;
  }

  /* 1. IRM-1: Shannon adaptive-K tail pruning gate & strict lossless/grammar fail-closed */
  bool exact_lossless = nondet_bool();
  bool grammar_const  = nondet_bool();
  bool has_hot        = nondet_bool();
  uint32_t mass_bps   = nondet_uint() % 10001u;
  uint32_t rem_bps    = nondet_uint() % 2001u;
  bool pruned = admit_tail_prune(exact_lossless, grammar_const, has_hot, mass_bps, rem_bps);
  if (exact_lossless || grammar_const || !has_hot) {
    assert(!pruned);
  }
  if (pruned) {
    assert(mass_bps <= rem_bps);
    uint32_t next_rem = rem_bps - mass_bps;
    assert(next_rem + mass_bps == rem_bps);
  }

  /* 2. IRM-2: Base-Core immutability & capacity-bounded intent/reasoning hot-reload */
  assert(!can_evict_or_unload(&slots[0]));
  assert(!can_evict_or_unload(&slots[1]));
  /* Even if a corrupted caller checks a Base-Core eid marked hotResident, it is blocked. */
  expert_slot_t forged_base = {0, TIER_HOT_RESIDENT, 1, 1, 0, false};
  assert(!can_evict_or_unload(&forged_base));

  /* Mount intent 1 / clause 10 on expert 2, intent 2 / clause 20 on expert 3 */
  assert(hot_reload_expert(slots, 2, 1, 10));
  assert(hot_reload_expert(slots, 3, 2, 20));
  assert(count_live_slots(slots) == CAP_PER_LAYER);

  /* Pin expert 2 (in-flight forward wave) and verify unload is deferred, NEVER immediate */
  slots[2].inflight_pins = 1;
  assert(!can_evict_or_unload(&slots[2]));

  /* 3. IRM-3: DReD retraction of clause 10 while clause 20 survives */
  /* Add an unpinned expert 4 for clause 10 by swapping out expert 3 first? No, test both:
   * - expert 2 (pinned, clause 10) must stay hot with deferred_unload == true;
   * - expert 3 (unpinned, clause 20) must be bitwise untouched (frame invariance!). */
  causal_unload_clause(slots, 10);
  assert(slots[2].tier == TIER_HOT_RESIDENT);
  assert(slots[2].deferred_unload == true);
  assert(slots[3].tier == TIER_HOT_RESIDENT);
  assert(slots[3].owner_clause == 20);

  /* Unpin expert 2 -> deferred unload completes deterministically to coldUnloaded */
  unpin_slot(&slots[2]);
  assert(slots[2].tier == TIER_COLD_UNLOADED);
  assert(slots[2].inflight_pins == 0);
  assert(slots[2].deferred_unload == false);

  /* Mount unpinned expert 4 for clause 30, then retract clause 30 -> zero zombies */
  assert(hot_reload_expert(slots, 4, 3, 30));
  causal_unload_clause(slots, 30);
  for (uint32_t i = BASE_CORE_CAP; i < N_EXPERTS; ++i) {
    bool zombie = (slots[i].tier == TIER_HOT_RESIDENT &&
                   slots[i].owner_clause == 30 &&
                   slots[i].inflight_pins == 0);
    assert(!zombie);
  }
  assert(slots[3].tier == TIER_HOT_RESIDENT && slots[3].owner_clause == 20);

  /* Capacity bound strictly respected across symbolic hot-reload */
  uint32_t sym_eid = BASE_CORE_CAP + (nondet_uint() % (N_EXPERTS - BASE_CORE_CAP));
  (void)hot_reload_expert(slots, sym_eid, 4, 40);
  assert(count_live_slots(slots) <= CAP_PER_LAYER);
  assert(slots[0].tier == TIER_BASE_CORE);
  assert(slots[1].tier == TIER_BASE_CORE);

  /* 4. IRM-4: Anti-thrash hysteresis blocks single-token unpredicted cold spike */
  assert(!admit_demand_hot_reload(1, false));
  assert(admit_demand_hot_reload(PROMOTE_THRESH, false));
  assert(admit_demand_hot_reload(0, true));

  return 0;
}

/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Down-dispatched `(emmu-kv +dual-view-isolation)` causal-clause filtered `Split-Merkle`
 *      progressive bitplane migration (`REQ-EDVM-43`: `8B` tombstone-elided dead-branch /
 *      folded-`<think>` stubs strictly dominating unfiltered progressive wire bytes, `0`
 *      Turn-Next body re-prefill waves, and `0` resurrected dead/write-ahead-tombstoned clauses),
 *   2. Down-dispatched `(oopp +block-isolated-attention)` `Zone-0`-anchored outward-interval
 *      `Super32` `SGPT x CEGAR` progressive bitplane prefetch (`REQ-EDVM-43`: `0` delayed-needle
 *      drops across positive and negative query coordinates, `0` `DRed` zombie mounts, and
 *      `0`-flip narrow-margin `MSB -> LSB` escalation),
 *   3. `Router.causal-clause-bitplane-governor` & `Server.HttpPlane` hardware-counter closed-loop
 *      quiescent 4D Pareto `S-Tile-Lang` Super-Wave promotion (`REQ-EDVM-44`: `0` mid-turn active
 *      snapshot tearing, strict 4D Pareto dominance, and parity/NaN circuit-breaker permanent
 *      digest quarantine).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 65 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t  nondet_int(void);
extern void     __CPROVER_assume(int);

/* 1. Causal-clause filtered Split-Merkle cut wire bytes & anti-resurrection tombstone fence */
static uint32_t clause_filtered_wire_bytes(uint32_t live_blocks, uint32_t elided_blocks,
                                           uint32_t msb_bytes) {
  return (live_blocks * msb_bytes) + (elided_blocks * 8u);
}

static int hydrate_clause_block_mounted(int retracted_in_cut, int write_ahead_tombstoned) {
#ifdef MUTANT_1
  /* Adversarial Mutant: resurrect write-ahead tombstoned clause on filtered cut hydration */
  (void)write_ahead_tombstoned;
  return retracted_in_cut ? 0 : 1;
#else
  if (retracted_in_cut || write_ahead_tombstoned) return 0;
  return 1;
#endif
}

/* 2. Outward-interval Super32 SGPT signed directional upper bound & DRed liveness gate */
static int32_t outward_super32_channel_upper(int32_t q, int32_t k_min, int32_t k_max) {
#ifdef MUTANT_2
  /* Adversarial Mutant: naive positive-only upper bound drops negative-coordinate needles */
  (void)k_min;
  return q * k_max;
#else
  int32_t p1 = q * k_min;
  int32_t p2 = q * k_max;
  return (p1 >= p2) ? p1 : p2;
#endif
}

static int super32_page_mount_admitted(int dred_live, int tenant_match) {
  return (dred_live && tenant_match) ? 1 : 0;
}

/* 3. CEGAR progressive MSB -> LSB narrow-margin escalation vs static 4-bit flip */
static int32_t cegar_effective_score(int32_t msb_best, int32_t msb_runner_up,
                                     int32_t rem_err, int32_t msb_score, int32_t exact_score) {
#ifdef MUTANT_3
  /* Adversarial Mutant: static 4-bit MSB truncation without 2*rem_err dominance guard */
  (void)msb_best;
  (void)msb_runner_up;
  (void)rem_err;
  (void)exact_score;
  return msb_score;
#else
  if ((msb_runner_up + (2 * rem_err)) < msb_best) {
    return msb_score;
  }
  return exact_score;
#endif
}

/* 4. Active-wave zero-tear hardware-counter champion staging */
static uint32_t visible_turn_champion(int turn_active, uint32_t active_champ,
                                      uint32_t staged_champ) {
#ifdef MUTANT_4
  /* Adversarial Mutant: mutate active superwave snapshot mid-turn causing torn reads */
  (void)turn_active;
  (void)active_champ;
  return staged_champ;
#else
  return turn_active ? active_champ : staged_champ;
#endif
}

/* 5. Hardware-counter anomaly circuit-breaker & permanent digest quarantine */
static int admit_counter_pareto_promotion(int quarantined, int parity_ok, uint32_t nan_inf_cnt,
                                          uint32_t cand_wait, uint32_t base_wait,
                                          uint32_t cand_risk, uint32_t tau_cert) {
#ifdef MUTANT_5
  /* Adversarial Mutant: allow quarantined or ULP-faulted candidate to re-promote on speed win */
  (void)quarantined;
  (void)parity_ok;
  (void)nan_inf_cnt;
  return ((cand_wait < base_wait) && (cand_risk <= tau_cert)) ? 1 : 0;
#else
  if (quarantined) return 0;
  if (!parity_ok || (nan_inf_cnt > 0u)) return 0;
  if (cand_risk > tau_cert) return 0;
  return (cand_wait < base_wait) ? 1 : 0;
#endif
}

int main(void) {
  /* 1. Clause-filtered Split-Merkle cut strictly dominates unfiltered & blocks resurrection */
  uint32_t live_b   = nondet_uint();
  uint32_t elided_b = nondet_uint();
  uint32_t msb_b    = nondet_uint();
  __CPROVER_assume(live_b >= 1u && live_b <= 64u);
  __CPROVER_assume(elided_b >= 1u && elided_b <= 64u);
  __CPROVER_assume(msb_b >= 64u && msb_b <= 4096u);
  uint32_t w_clause = clause_filtered_wire_bytes(live_b, elided_b, msb_b);
  uint32_t w_unfilt = (live_b + elided_b) * msb_b;
  assert(w_clause < w_unfilt);
  assert(hydrate_clause_block_mounted(0, 1) == 0);
  assert(hydrate_clause_block_mounted(1, 0) == 0);

  /* 2. Outward Super32 SGPT bound recalls negative-coordinate delayed needles; DRed blocks zombies */
  int32_t q     = nondet_int();
  int32_t k     = nondet_int();
  int32_t k_min = nondet_int();
  int32_t k_max = nondet_int();
  __CPROVER_assume(q >= -64 && q <= 64);
  __CPROVER_assume(k_min >= -64 && k_max <= 64 && k_min <= k && k <= k_max);
  assert(outward_super32_channel_upper(q, k_min, k_max) >= (q * k));
  assert(super32_page_mount_admitted(0, 1) == 0);

  /* 3. Narrow-margin CEGAR escalation preserves exact 0-ULP winner where static 4-bit flips */
  int32_t msb_best    = 10;
  int32_t msb_runner  = 11;
  int32_t rem_err     = 2;
  int32_t exact_best  = 12;
  int32_t exact_run   = 11;
  int32_t eff_best    = cegar_effective_score(msb_best, msb_runner, rem_err, msb_best, exact_best);
  int32_t eff_runner  = cegar_effective_score(msb_best, msb_runner, rem_err, msb_runner, exact_run);
  assert(eff_best > eff_runner);

  /* 4. Mid-turn counter Pareto staging never tears active turn snapshot */
  uint32_t cur_c = nondet_uint();
  uint32_t stg_c = nondet_uint();
  __CPROVER_assume(cur_c <= 100u && stg_c <= 100u && cur_c != stg_c);
  assert(visible_turn_champion(1, cur_c, stg_c) == cur_c);
  assert(visible_turn_champion(0, cur_c, stg_c) == stg_c);

  /* 5. Hardware-counter parity/NaN fault or quarantined digest cannot promote */
  uint32_t cw = nondet_uint();
  uint32_t bw = nondet_uint();
  __CPROVER_assume(cw >= 100u && bw > cw && bw <= 2000u);
  assert(admit_counter_pareto_promotion(1, 1, 0u, cw, bw, 50u, 105u) == 0);
  assert(admit_counter_pareto_promotion(0, 0, 0u, cw, bw, 50u, 105u) == 0);
  assert(admit_counter_pareto_promotion(0, 1, 1u, cw, bw, 50u, 105u) == 0);
  assert(admit_counter_pareto_promotion(0, 1, 0u, cw, bw, 50u, 105u) == 1);

  return 0;
}

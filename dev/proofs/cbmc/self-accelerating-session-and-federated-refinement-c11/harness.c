/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Model Checking Harness for Kontinuum's Self-Accelerating
 * Multi-Turn Epistemic Session & Concurrent ABA-Fenced Federated Refinement Mesh
 * (`runtime/edvm/self-accelerating-session.ss`, `runtime/edvm/federated-async-refinement-mesh.ss`):
 *   1. Per-Subgoal `rms_anchor` Sphere Isolation (`cross_subgoal_false_drift == 0`,
 *      preventing session-global RMS anchor contamination across distinct subgoals),
 *   2. Multi-Turn Monotonic Crystallization & Fail-Closed De-Crystallization on
 *      `DRed` retraction, multi-hop taint, or grammar mask (`stale_l0_hits == 0`,
 *      `tainted_crystallizations == 0`),
 *   3. Shannon `Q4`-Dominance Matrix Dimension Preflight + ABA Generation- & Cold-Seal-
 *      Fenced Concurrent Async `EoRA` Commit (`aba_stale_overwrites == 0`),
 *   4. Dual-Track `Split-Merkle` `EMUU-KV` Wire Dominance + `[-2*eps_hw, 2*eps_hw]`
 *      Cross-Silicon Byzantine Adjudication (`honest_false_slashes == 0`,
 *      `byzantine_mounts == 0`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint8_t  nondet_uchar(void);
extern void     __CPROVER_assume(int);

enum {
  TIER_COLD_UNLOADED = 0,
  TIER_HOT_RESIDENT  = 1,
  TIER_Q2_EORA       = 2,
  TIER_Q2_WARM       = 3
};

enum {
  VERDICT_MOUNT_ZERO_GPU = 0,
  VERDICT_TIE_REANCHOR   = 1,
  VERDICT_SLASH_BYZ      = 2
};

static int sphere_safe_pct(uint32_t rms_cur, uint32_t anchor, uint32_t ratio_pct) {
  if (rms_cur == 0u || anchor == 0u || ratio_pct < 100u) return 0;
  return (100u * rms_cur <= anchor * ratio_pct) &&
         (100u * anchor  <= rms_cur * ratio_pct);
}

static uint32_t select_subgoal_anchor(uint32_t subgoal_own_anchor,
                                      uint32_t prev_other_subgoal_anchor) {
#ifdef MUTANT_1
  /* Adversarial Mutant: session-global shared RMS anchor leaks across subgoals */
  (void)subgoal_own_anchor;
  return prev_other_subgoal_anchor;
#else
  (void)prev_other_subgoal_anchor;
  return subgoal_own_anchor;
#endif
}

static int can_crystallize_into_l0(uint32_t confirm_count, uint32_t min_confirms,
                                   int transitive_taint, int clause_retracted,
                                   int ledger_conserved) {
  if (!ledger_conserved || clause_retracted || confirm_count < min_confirms) {
    return 0;
  }
#ifdef MUTANT_2
  /* Adversarial Mutant: allow laundered tainted subgoal to crystallize into L0 */
  (void)transitive_taint;
  return 1;
#else
  return !transitive_taint;
#endif
}

static int lookup_crystallized_l0(uint32_t crystal_dred_ep, uint32_t live_dred_ep,
                                  uint32_t premise_bit, uint32_t retracted_mask,
                                  int exact_or_grammar) {
  if (exact_or_grammar) return 0;
#ifdef MUTANT_3
  /* Adversarial Mutant: ignore DRed epoch bump and retracted-clause bitmap */
  (void)crystal_dred_ep;
  (void)live_dred_ep;
  (void)premise_bit;
  (void)retracted_mask;
  return 1;
#else
  return (crystal_dred_ep == live_dred_ep) && ((retracted_mask & premise_bit) == 0u);
#endif
}

static int eora_q4_admissible(uint32_t rows, uint32_t cols, uint32_t rank) {
  uint32_t n_blocks = (rows * cols) / 32u;
  uint32_t q2_b     = n_blocks * 10u;
  uint32_t q4_b     = n_blocks * 18u;
  uint32_t eora_b   = rank * (rows + cols) * 4u;
  return (rank > 0u) && (q2_b + eora_b < q4_b);
}

static int commit_async_eora_refinement(uint32_t job_target_gen, uint32_t live_gen,
                                        uint32_t job_seal, uint32_t live_seal,
                                        uint8_t live_tier, int seal_valid) {
  if (!seal_valid || live_tier != TIER_Q2_EORA || live_seal != job_seal) {
    return 0;
  }
#ifdef MUTANT_4
  /* Adversarial Mutant: omit generation equality check -> ABA stale overwrite! */
  (void)job_target_gen;
  (void)live_gen;
  return 1;
#else
  return live_gen == job_target_gen;
#endif
}

static int adjudicate_cross_silicon(uint32_t eps_hw, uint32_t obs_diff, uint32_t margin) {
  uint32_t band = 2u * eps_hw;
#ifdef MUTANT_5
  /* Adversarial Mutant: slash honest peers inside the [-2*eps_hw, 2*eps_hw] tie band */
  (void)margin;
  if (obs_diff >= eps_hw) return VERDICT_SLASH_BYZ;
  return VERDICT_MOUNT_ZERO_GPU;
#else
  if (obs_diff > band) return VERDICT_SLASH_BYZ;
  if (margin > band)   return VERDICT_MOUNT_ZERO_GPU;
  return VERDICT_TIE_REANCHOR;
#endif
}

int main(void) {
  /* 1. Per-Subgoal `rms_anchor` Isolation Law */
  uint32_t norm_a = nondet_uint();
  uint32_t norm_b = nondet_uint();
  uint32_t ratio  = nondet_uint();
  __CPROVER_assume(norm_a >= 10u && norm_a <= 30u);
  __CPROVER_assume(norm_b >= 45u && norm_b <= 90u);
  __CPROVER_assume(ratio >= 110u && ratio <= 130u);
  uint32_t eff_anchor = select_subgoal_anchor(norm_b, norm_a);
  assert(sphere_safe_pct(norm_b, eff_anchor, ratio) == 1);

  /* 2. Taint-Safe Crystallization & Fail-Closed De-Crystallization Law */
  uint32_t ep     = nondet_uint();
  uint8_t  clause = nondet_uchar();
  __CPROVER_assume(ep <= 1000u);
  __CPROVER_assume(clause >= 1u && clause <= 15u);
  uint32_t pbit = 1u << clause;
  assert(can_crystallize_into_l0(2u, 2u, 1, 0, 1) == 0);
  assert(can_crystallize_into_l0(2u, 2u, 0, 0, 1) == 1);
  assert(lookup_crystallized_l0(ep, ep + 1u, pbit, pbit, 0) == 0);
  assert(lookup_crystallized_l0(ep, ep, pbit, 0u, 1) == 0);

  /* 3. Shannon Q4 Crossover & ABA Generation-Fenced Async EoRA Commit Law */
  assert(eora_q4_admissible(32u, 32u, 1u) == 0);
  assert(eora_q4_admissible(64u, 128u, 2u) == 1);
  uint32_t g0   = nondet_uint();
  uint32_t seal = nondet_uint();
  __CPROVER_assume(g0 >= 1u && g0 <= 10000u);
  /* Mid-flight eviction + reload bumps generation to g0 + 2 while returning to TIER_Q2_EORA */
  assert(commit_async_eora_refinement(g0, g0 + 2u, seal, seal, TIER_Q2_EORA, 1) == 0);
  assert(commit_async_eora_refinement(g0, g0, seal, seal, TIER_Q2_EORA, 1) == 1);

  /* 4. Split-Merkle Wire Dominance & Cross-Silicon Byzantine Adjudication Law */
  uint32_t shared_blks = nondet_uint();
  uint32_t delta_blks  = nondet_uint();
  __CPROVER_assume(shared_blks >= 1u && shared_blks <= 32u);
  __CPROVER_assume(delta_blks <= 32u);
  uint32_t wire_b = shared_blks * 32u + delta_blks * 1024u;
  uint32_t mono_b = (shared_blks + delta_blks) * 1024u;
  assert(wire_b < mono_b);

  uint32_t eps_hw = nondet_uint();
  uint32_t h_diff = nondet_uint();
  uint32_t b_diff = nondet_uint();
  uint32_t margin = nondet_uint();
  __CPROVER_assume(eps_hw >= 5u && eps_hw <= 25u);
  __CPROVER_assume(h_diff <= 2u * eps_hw);
  __CPROVER_assume(b_diff > 2u * eps_hw && b_diff <= 500u);
  __CPROVER_assume(margin <= 500u);
  assert(adjudicate_cross_silicon(eps_hw, h_diff, margin) != VERDICT_SLASH_BYZ);
  assert(adjudicate_cross_silicon(eps_hw, b_diff, margin) == VERDICT_SLASH_BYZ);

  return 0;
}

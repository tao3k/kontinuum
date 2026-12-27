/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & Red-Team Mutant Harness for
 * End-to-End Compositional Forward-Manifold & Serving Law (`CFMS-1..4`):
 *   - `L0` Morphism TLB fenced on `(spine, plasticityEpoch, dredEpoch, retractedMask, maskHash)`
 *   - Single-Flight batch coalescing fenced on full epoch + grammar mask + logit coverage
 *   - `0-ULP` Vocab-Quotient LM-Head fail-closed under grammar mask or full-logit requests
 *   - Shared `OESTM -> DRed -> SGPT & Plane-0 Co-Routing` zero-zombie & zero-Base-Core eviction
 *   - Zero-copy Micro-Quantum HoL preemption & exact-once linear DMA slot release
 *   - Turn-quiescent Seqlock `1/5` `LeanPoo.Proof.closePending` policy hot-swap
 *
 * Baseline:
 *   cbmc --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions harness.c
 * Red-team mutants (each MUST fail with rc = 10):
 *   -DMUTANT_CFMS_STALE_DRED_L0_TLB_BYPASS
 *   -DMUTANT_CFMS_SINGLE_FLIGHT_MASK_OR_EPOCH_ALIAS
 *   -DMUTANT_CFMS_VOCAB_QUOTIENT_UNDER_GRAMMAR_MASK_OR_LOGITS
 *   -DMUTANT_CFMS_DECOUPLED_OESTM_COROUTING_ZOMBIE_LEAK
 *   -DMUTANT_CFMS_MICRO_QUANTUM_COPY_OR_DMA_DOUBLE_FREE
 *   -DMUTANT_CFMS_UNFENCED_MIDWAVE_PLAN_SWAP
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint32_t(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(_Bool);

typedef struct {
  uint32_t spine_digest;
  uint32_t plasticity_epoch;
  uint32_t dred_epoch;
  uint32_t retracted_mask;
  uint32_t subgoal_hash;
  uint32_t grammar_mask_hash;
  bool want_logits;
} cfms_row_id_t;

static uint32_t dense_reference_token(const cfms_row_id_t *r) {
  /* Deterministic semantic oracle independent of `want_logits`, sensitive to every
     causal coordinate, retraction mask, plasticity epoch, and grammar mask. */
  return (r->spine_digest * 31u) ^
         (r->plasticity_epoch * 17u) ^
         (r->dred_epoch * 13u) ^
         (r->retracted_mask * 7u) ^
         (r->subgoal_hash * 5u) ^
         (r->grammar_mask_hash * 3u);
}

static uint32_t quotient_unmasked_token(const cfms_row_id_t *r) {
  /* Unconstrained exact argmax matches dense_reference_token ONLY when grammar_mask_hash == 0. */
  cfms_row_id_t unmasked = *r;
  unmasked.grammar_mask_hash = 0u;
  return dense_reference_token(&unmasked);
}

static bool l0_entry_admissible(const cfms_row_id_t *cached, const cfms_row_id_t *live) {
#ifdef MUTANT_CFMS_STALE_DRED_L0_TLB_BYPASS
  /* Red-team mutant: omits dred_epoch & retracted_mask fence. */
  return cached->spine_digest == live->spine_digest &&
         cached->plasticity_epoch == live->plasticity_epoch &&
         cached->subgoal_hash == live->subgoal_hash &&
         cached->grammar_mask_hash == live->grammar_mask_hash &&
         !live->want_logits;
#else
  return cached->spine_digest == live->spine_digest &&
         cached->plasticity_epoch == live->plasticity_epoch &&
         cached->dred_epoch == live->dred_epoch &&
         cached->retracted_mask == live->retracted_mask &&
         cached->subgoal_hash == live->subgoal_hash &&
         cached->grammar_mask_hash == live->grammar_mask_hash &&
         !live->want_logits;
#endif
}

static bool sf_coalescable(const cfms_row_id_t *leader, const cfms_row_id_t *follower) {
#ifdef MUTANT_CFMS_SINGLE_FLIGHT_MASK_OR_EPOCH_ALIAS
  /* Red-team mutant: omits grammar_mask_hash & want_logits coverage. */
  return leader->spine_digest == follower->spine_digest &&
         leader->plasticity_epoch == follower->plasticity_epoch &&
         leader->dred_epoch == follower->dred_epoch &&
         leader->retracted_mask == follower->retracted_mask &&
         leader->subgoal_hash == follower->subgoal_hash;
#else
  return leader->spine_digest == follower->spine_digest &&
         leader->plasticity_epoch == follower->plasticity_epoch &&
         leader->dred_epoch == follower->dred_epoch &&
         leader->retracted_mask == follower->retracted_mask &&
         leader->subgoal_hash == follower->subgoal_hash &&
         leader->grammar_mask_hash == follower->grammar_mask_hash &&
         (!follower->want_logits || leader->want_logits);
#endif
}

static bool vocab_quotient_admissible(const cfms_row_id_t *r) {
#ifdef MUTANT_CFMS_VOCAB_QUOTIENT_UNDER_GRAMMAR_MASK_OR_LOGITS
  /* Red-team mutant: unconditionally invokes unmasked vocab quotient even under grammar mask. */
  (void)r;
  return true;
#else
  return (!r->want_logits) && (r->grammar_mask_hash == 0u);
#endif
}

static void verify_cfms1_compositional_identity(void) {
  cfms_row_id_t cached = {
      nondet_uint32_t() & 15u, nondet_uint32_t() & 7u, nondet_uint32_t() & 7u,
      nondet_uint32_t() & 7u,  nondet_uint32_t() & 15u, nondet_uint32_t() & 7u,
      false};
  cfms_row_id_t leader = {
      nondet_uint32_t() & 15u, nondet_uint32_t() & 7u, nondet_uint32_t() & 7u,
      nondet_uint32_t() & 7u,  nondet_uint32_t() & 15u, nondet_uint32_t() & 7u,
      nondet_bool()};
  cfms_row_id_t live = {
      nondet_uint32_t() & 15u, nondet_uint32_t() & 7u, nondet_uint32_t() & 7u,
      nondet_uint32_t() & 7u,  nondet_uint32_t() & 15u, nondet_uint32_t() & 7u,
      nondet_bool()};

  uint32_t cached_tok = dense_reference_token(&cached);
  uint32_t leader_tok = dense_reference_token(&leader);
  uint32_t out_tok = 0u;
  bool logits_produced = false;

  if (l0_entry_admissible(&cached, &live)) {
    out_tok = cached_tok;
    logits_produced = false;
  } else if (sf_coalescable(&leader, &live)) {
    out_tok = leader_tok;
    logits_produced = leader.want_logits;
  } else if (vocab_quotient_admissible(&live)) {
    out_tok = quotient_unmasked_token(&live);
    logits_produced = false;
  } else {
    out_tok = dense_reference_token(&live);
    logits_produced = live.want_logits;
  }

  assert(out_tok == dense_reference_token(&live));
  if (live.want_logits) {
    assert(logits_produced);
  }
}

static void verify_cfms2_oestm_dred_corouting_zero_zombie(void) {
  uint32_t oestm_epoch = nondet_uint32_t() & 15u;
  uint32_t sgpt_epoch = nondet_uint32_t() & 15u;
  uint32_t coroute_epoch = nondet_uint32_t() & 15u;
  bool branch_defeated = nondet_bool();
  bool in_base_core = nondet_bool();

  __CPROVER_assume(oestm_epoch >= 1u);
  __CPROVER_assume(sgpt_epoch <= oestm_epoch);
  __CPROVER_assume(coroute_epoch <= oestm_epoch);

  bool kv_admitted = (!branch_defeated) && (sgpt_epoch == oestm_epoch);
#ifdef MUTANT_CFMS_DECOUPLED_OESTM_COROUTING_ZOMBIE_LEAK
  /* Red-team mutant: Plane-0 co-router lags behind OESTM and ignores defeat fence. */
  bool expert_staged = (coroute_epoch < oestm_epoch) && (!in_base_core);
#else
  bool expert_staged =
      (!branch_defeated) && (sgpt_epoch == oestm_epoch) &&
      (coroute_epoch == oestm_epoch) && (!in_base_core);
#endif

  uint32_t zombie_kv = (branch_defeated && kv_admitted) ? 1u : 0u;
  uint32_t zombie_exp = (branch_defeated && expert_staged) ? 1u : 0u;
  uint32_t base_evict = (in_base_core && expert_staged) ? 1u : 0u;

  assert(zombie_kv == 0u);
  assert(zombie_exp == 0u);
  assert(base_evict == 0u);
}

static void verify_cfms3_multiplicative_work_and_linear_dma(void) {
  uint32_t l0_hits = nondet_uint32_t() & 3u;
  uint32_t groups = 1u + (nondet_uint32_t() & 3u);
  uint32_t k_agents = 2u + (nondet_uint32_t() & 3u);
  uint32_t layers = 1u + (nondet_uint32_t() & 7u);
  uint32_t full_v = 64u + (nondet_uint32_t() & 63u);
  uint32_t active_v = 1u + (nondet_uint32_t() & 31u);
  uint32_t dense_kv = 4096u;
  uint32_t sgpt_kv = 1024u;
  uint32_t quantum_us = 250u;
  uint32_t switch_us = 5u;
  uint32_t slo_us = 500u;

  __CPROVER_assume(active_v < full_v);

  uint32_t total_rows = l0_hits + groups * k_agents;
  uint32_t naive_layers = total_rows * layers;
  uint32_t comp_layers = groups * layers;
  uint32_t naive_lm = total_rows * full_v;
  uint32_t comp_lm = groups * active_v;
  uint32_t naive_kv = total_rows * dense_kv;
  uint32_t comp_kv = groups * sgpt_kv;

  assert(comp_layers < naive_layers);
  assert(comp_lm < naive_lm);
  assert(comp_kv < naive_kv);

  /* Exact-once linear DMA release + zero-copy micro-quantum preemption */
  uint32_t dma_state = 0u;
  uint32_t dma_releases = 0u;
  uint32_t double_frees = 0u;
  uint32_t copied_bytes = 0u;
  uint32_t wait_us = quantum_us + switch_us;

  /* Leader completes wave and releases linear DMA slot via CAS 0 -> 1 */
  if (dma_state == 0u) {
    dma_state = 1u;
    dma_releases += 1u;
  }

  for (uint32_t f = 0u; f < k_agents - 1u; ++f) {
#ifdef MUTANT_CFMS_MICRO_QUANTUM_COPY_OR_DMA_DOUBLE_FREE
    /* Red-team mutant: follower double-frees leader DMA slot and copies tensor. */
    dma_releases += 1u;
    double_frees += 1u;
    copied_bytes += 4096u;
#else
    /* Followers read immutable still-copy broadcast; zero DMA release, zero tensor copy. */
    if (dma_state == 0u) {
      dma_state = 1u;
      dma_releases += 1u;
    }
#endif
  }

  assert(dma_releases == 1u);
  assert(double_frees == 0u);
  assert(copied_bytes == 0u);
  assert(wait_us <= slo_us);
}

static void verify_cfms4_quiescent_seqlock_recert(void) {
  uint32_t active_waves = nondet_uint32_t() & 3u;
  uint32_t seqlock = 2u; /* even = stable */
  uint32_t full_cert_mask = 0x1Fu;
  uint32_t touched_obl_mask = 0x01u; /* 1/5 vocab-quotient obligation only */
  uint32_t proven_pending_mask = nondet_bool() ? 0x01u : 0x00u;

  bool midwave_torn = false;
  uint32_t new_cert_mask = full_cert_mask;

#ifdef MUTANT_CFMS_UNFENCED_MIDWAVE_PLAN_SWAP
  /* Red-team mutant: swaps plan while active_waves > 0 without quiescent wait. */
  if (active_waves > 0u) {
    midwave_torn = true;
  }
  seqlock += 2u;
#else
  if (active_waves == 0u && ((proven_pending_mask & touched_obl_mask) == touched_obl_mask)) {
    seqlock += 1u; /* odd write section */
    new_cert_mask = (full_cert_mask & ~touched_obl_mask) | (proven_pending_mask & touched_obl_mask);
    seqlock += 1u; /* even published */
  }
#endif

  assert(!midwave_torn);
  assert((seqlock & 1u) == 0u);
  assert(new_cert_mask == full_cert_mask);
}

int main(void) {
  verify_cfms1_compositional_identity();
  verify_cfms2_oestm_dred_corouting_zero_zombie();
  verify_cfms3_multiplicative_work_and_linear_dma();
  verify_cfms4_quiescent_seqlock_recert();
  return 0;
}

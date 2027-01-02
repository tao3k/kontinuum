/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking Harness:
 * EMUU-KV x S2 Holographic Lookahead Co-Routing, Zero-Serialization In-Process
 * Proof-Carrying Online Super-Wave Self-Evolution, Selective closePending
 * Recertification, and CEGAR Bitplane Compound Shannon Coding Gain.
 *
 * Formally mirrors:
 *   - dev/proofs/lean/BeyondTransformerEdvm/HolographicCoRoutingAndProofCarryingAdmission.lean
 *   - dev/proofs/lean/BeyondTransformerEdvm/CrossArchFederationAndSelfEvolution.lean
 *   - dev/proofs/lean/BeyondTransformerEdvm/ProgressiveBitplanePagingAndCompoundShannonGain.lean
 *
 * Red-Team Mutants (each MUST fail CBMC with exit code 10):
 *   1. MUTANT_HCPA1A_SERIALIZED_REACTIVE_DMA
 *   2. MUTANT_HCPA1B_BASE_CORE_EVICT_OR_ZOMBIE_DMA
 *   3. MUTANT_HCPA2A_TOCTOU_DIGEST_DRIFT_OR_IPC_BYTES
 *   4. MUTANT_HCPA2B_MIDWAVE_TEARING_SWAP
 *   5. MUTANT_DIMV_SUPERWAVE_REGRESSION_OR_FULL_RECERT
 *   6. MUTANT_TMBP_CEGAR_FLIP_OR_ROOFLINE_BREACH
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

extern uint32_t nondet_uint(void);
extern int32_t  nondet_int(void);
extern uint64_t nondet_uint64(void);
extern bool     nondet_bool(void);
extern void __CPROVER_assume(bool);

enum {
  PLANE0_HOLOGRAM_MAX_BYTES = 128u,
  TAU_CERT_MAX_MNATS        = 105u,
  OBL_BIT_COROUTE_ENV       = (1u << 0),
  OBL_BIT_BASE_CORE         = (1u << 1),
  OBL_BIT_PLANE0_CAP        = (1u << 2),
  OBL_BIT_QUIESCENT_SWAP    = (1u << 3),
  OBL_BIT_SHADOW_RISK       = (1u << 4),
  OBL_FULL_MASK             = 0x1Fu
};

/* ---------- 1. HCPA-1a: Holographic Co-Routing Overlap Dominance ---------- */

static uint64_t divorced_reactive_moe_wall_us(uint64_t compute_us,
                                              uint64_t prefetched_dma_us,
                                              uint64_t residual_dma_us) {
  return compute_us + prefetched_dma_us + residual_dma_us;
}

static uint64_t holographic_corouted_wall_us(uint64_t compute_us,
                                             uint64_t prefetched_dma_us,
                                             uint64_t residual_dma_us) {
#ifdef MUTANT_HCPA1A_SERIALIZED_REACTIVE_DMA
  /* Buggy reactive paging: waits for attention/router before starting DMA. */
  return compute_us + prefetched_dma_us + residual_dma_us;
#else
  uint64_t overlap = (compute_us >= prefetched_dma_us) ? compute_us : prefetched_dma_us;
  return overlap + residual_dma_us;
#endif
}

static void verify_hcpa1a_overlap_dominance(void) {
  uint64_t compute_us        = nondet_uint64();
  uint64_t prefetched_dma_us = nondet_uint64();
  uint64_t residual_dma_us   = nondet_uint64();

  __CPROVER_assume(compute_us >= 1u && compute_us <= 1000000u);
  __CPROVER_assume(prefetched_dma_us >= 1u && prefetched_dma_us <= 1000000u);
  __CPROVER_assume(residual_dma_us <= 1000000u);

  uint64_t divorced = divorced_reactive_moe_wall_us(compute_us, prefetched_dma_us, residual_dma_us);
  uint64_t corouted = holographic_corouted_wall_us(compute_us, prefetched_dma_us, residual_dma_us);

  assert(corouted < divorced);
  uint64_t saved = divorced - corouted;
  uint64_t expected_min = (compute_us <= prefetched_dma_us) ? compute_us : prefetched_dma_us;
  assert(saved == expected_min);
  assert(saved >= 1u);
}

/* ---------- 2. HCPA-1b: DRed, Dual-Epoch & Base-Core Partition Fence ---------- */

typedef struct {
  uint32_t active_model_epoch;
  uint32_t active_plasticity_epoch;
  uint32_t base_core_cap;
  uint32_t total_s2_slots;
} HoloEpochEnvelope;

typedef struct {
  bool     dred_live;
  uint32_t hint_model_epoch;
  uint32_t hint_plasticity_epoch;
  uint32_t target_s2_slot;
  uint32_t hologram_bytes;
  uint32_t staged_expert_bytes;
} HoloClauseHint;

static bool admit_holographic_prefetch(const HoloEpochEnvelope *env,
                                       const HoloClauseHint *h) {
#ifdef MUTANT_HCPA1B_BASE_CORE_EVICT_OR_ZOMBIE_DMA
  /* Buggy unfenced prefetcher: skips DRed liveness and Base-Core boundary. */
  return (h->staged_expert_bytes > 0u) && (h->target_s2_slot < env->total_s2_slots);
#else
  return h->dred_live &&
         (h->hint_model_epoch == env->active_model_epoch) &&
         (h->hint_plasticity_epoch == env->active_plasticity_epoch) &&
         (h->hologram_bytes > 0u) &&
         (h->hologram_bytes <= PLANE0_HOLOGRAM_MAX_BYTES) &&
         (h->staged_expert_bytes > 0u) &&
         (h->target_s2_slot >= env->base_core_cap) &&
         (h->target_s2_slot < env->total_s2_slots);
#endif
}

static void verify_hcpa1b_dred_and_base_core_safety(void) {
  HoloEpochEnvelope env;
  env.active_model_epoch      = nondet_uint();
  env.active_plasticity_epoch = nondet_uint();
  env.base_core_cap           = nondet_uint();
  env.total_s2_slots          = nondet_uint();

  __CPROVER_assume(env.base_core_cap >= 1u && env.base_core_cap <= 64u);
  __CPROVER_assume(env.total_s2_slots > env.base_core_cap && env.total_s2_slots <= 256u);

  HoloClauseHint h;
  h.dred_live             = nondet_bool();
  h.hint_model_epoch      = nondet_uint();
  h.hint_plasticity_epoch = nondet_uint();
  h.target_s2_slot        = nondet_uint();
  h.hologram_bytes        = nondet_uint();
  h.staged_expert_bytes   = nondet_uint();
  __CPROVER_assume(h.target_s2_slot < 512u);
  __CPROVER_assume(h.hologram_bytes <= 512u);
  __CPROVER_assume(h.staged_expert_bytes <= (1u << 24));

  bool ok = admit_holographic_prefetch(&env, &h);
  if (ok) {
    assert(h.dred_live);
    assert(h.hint_model_epoch == env.active_model_epoch);
    assert(h.hint_plasticity_epoch == env.active_plasticity_epoch);
    assert(h.hologram_bytes > 0u && h.hologram_bytes <= PLANE0_HOLOGRAM_MAX_BYTES);
    assert(h.target_s2_slot >= env.base_core_cap);
    assert(h.target_s2_slot < env.total_s2_slots);
  }
  /* Constructive red-team rejection checks */
  HoloClauseHint retracted = { false, env.active_model_epoch, env.active_plasticity_epoch,
                               env.base_core_cap, 64u, 262144u };
  assert(!admit_holographic_prefetch(&env, &retracted));

  HoloClauseHint base_evict = { true, env.active_model_epoch, env.active_plasticity_epoch,
                                0u, 64u, 262144u };
  assert(!admit_holographic_prefetch(&env, &base_evict));

  HoloClauseHint stale_plasticity = { true, env.active_model_epoch,
                                      env.active_plasticity_epoch ^ 1u,
                                      env.base_core_cap, 64u, 262144u };
  assert(!admit_holographic_prefetch(&env, &stale_plasticity));
}

/* ---------- 3 & 4. HCPA-2a/2b: Zero-Ser Proof Admission & Quiescent Seqlock Swap ---------- */

typedef struct {
  uint32_t cert_mask;
  uint32_t full_mask;
  uint64_t verified_digest;
  uint64_t candidate_digest;
  uint32_t in_flight_gpu_waves;
  bool     ordered_spine_0ulp;
  uint32_t shadow_risk_mnats;
  uint32_t tau_cert_mnats;
  uint32_t serialized_ipc_bytes;
} OnlineMixinSwapProposal;

typedef struct {
  uint32_t seqlock_version; /* even = stable, odd = writer active */
  uint64_t active_digest;
  uint32_t active_waves;
} QuiescentCatalog;

static bool admit_proof_carrying_quiescent_swap(const OnlineMixinSwapProposal *p) {
#if defined(MUTANT_HCPA2A_TOCTOU_DIGEST_DRIFT_OR_IPC_BYTES)
  /* Buggy text-receipt check: ignores verified_digest == candidate_digest TOCTOU binding. */
  return (p->cert_mask == p->full_mask) &&
         (p->in_flight_gpu_waves == 0u) &&
         p->ordered_spine_0ulp &&
         (p->shadow_risk_mnats <= p->tau_cert_mnats);
#elif defined(MUTANT_HCPA2B_MIDWAVE_TEARING_SWAP)
  /* Buggy non-quiescent hot-swap: allows catalog swap while GPU waves are in flight. */
  return (p->cert_mask == p->full_mask) &&
         (p->verified_digest == p->candidate_digest) &&
         (p->serialized_ipc_bytes == 0u) &&
         p->ordered_spine_0ulp &&
         (p->shadow_risk_mnats <= p->tau_cert_mnats);
#else
  return (p->cert_mask == p->full_mask) &&
         (p->full_mask == OBL_FULL_MASK) &&
         (p->verified_digest == p->candidate_digest) &&
         (p->serialized_ipc_bytes == 0u) &&
         (p->in_flight_gpu_waves == 0u) &&
         p->ordered_spine_0ulp &&
         (p->shadow_risk_mnats <= p->tau_cert_mnats) &&
         (p->tau_cert_mnats <= TAU_CERT_MAX_MNATS);
#endif
}

static bool try_seqlock_swap(QuiescentCatalog *cat,
                             const OnlineMixinSwapProposal *p,
                             uint32_t candidate_waves) {
  if (!admit_proof_carrying_quiescent_swap(p)) {
    return false;
  }
  assert((cat->seqlock_version & 1u) == 0u);
  cat->seqlock_version += 1u; /* enter odd write section */
  assert((cat->seqlock_version & 1u) == 1u);
  cat->active_digest = p->candidate_digest;
  cat->active_waves  = candidate_waves;
  cat->seqlock_version += 1u; /* publish even stable generation */
  assert((cat->seqlock_version & 1u) == 0u);
  return true;
}

static void verify_hcpa2_proof_admission_and_quiescent_swap(void) {
  OnlineMixinSwapProposal p;
  p.cert_mask            = nondet_uint();
  p.full_mask            = OBL_FULL_MASK;
  p.verified_digest      = nondet_uint64();
  p.candidate_digest     = nondet_uint64();
  p.in_flight_gpu_waves  = nondet_uint();
  p.ordered_spine_0ulp   = nondet_bool();
  p.shadow_risk_mnats    = nondet_uint();
  p.tau_cert_mnats       = TAU_CERT_MAX_MNATS;
  p.serialized_ipc_bytes = nondet_uint();

  __CPROVER_assume(p.in_flight_gpu_waves <= 64u);
  __CPROVER_assume(p.shadow_risk_mnats <= 500u);
  __CPROVER_assume(p.serialized_ipc_bytes <= 65536u);

  QuiescentCatalog cat = { 2u, 0xAAAAu, 12u };
  bool swapped = try_seqlock_swap(&cat, &p, 8u);
  if (swapped) {
    assert(p.cert_mask == OBL_FULL_MASK);
    assert(p.verified_digest == p.candidate_digest);
    assert(p.serialized_ipc_bytes == 0u);
    assert(p.in_flight_gpu_waves == 0u);
    assert(p.ordered_spine_0ulp);
    assert(p.shadow_risk_mnats <= TAU_CERT_MAX_MNATS);
    assert(cat.active_digest == p.verified_digest);
    assert(cat.seqlock_version == 4u);
  } else {
    assert(cat.seqlock_version == 2u);
    assert(cat.active_digest == 0xAAAAu);
  }

  /* Constructive TOCTOU & mid-wave red-team witnesses */
  OnlineMixinSwapProposal toctou = {
    OBL_FULL_MASK, OBL_FULL_MASK, 1001u, 9999u, 0u, true, 40u, TAU_CERT_MAX_MNATS, 0u
  };
  assert(!admit_proof_carrying_quiescent_swap(&toctou));

  OnlineMixinSwapProposal midwave = {
    OBL_FULL_MASK, OBL_FULL_MASK, 1001u, 1001u, 2u, true, 40u, TAU_CERT_MAX_MNATS, 0u
  };
  assert(!admit_proof_carrying_quiescent_swap(&midwave));
}

/* ---------- 5. Dim V: Super-Wave Evolution & O(1) 1/5 closePending ---------- */

static bool admit_superwave_evolution(bool ordered_spine_0ulp,
                                      uint32_t candidate_waves,
                                      uint32_t baseline_waves,
                                      uint32_t candidate_sram,
                                      uint32_t sram_cap) {
#ifdef MUTANT_DIMV_SUPERWAVE_REGRESSION_OR_FULL_RECERT
  /* Buggy evolution gate: permits non-reducing wave count or SRAM overflow. */
  return ordered_spine_0ulp && (candidate_waves <= baseline_waves);
#else
  return ordered_spine_0ulp &&
         (candidate_waves > 0u) &&
         (candidate_waves < baseline_waves) &&
         (candidate_sram <= sram_cap);
#endif
}

static uint32_t compute_pending_mask_for_coroute_patch(uint32_t full_mask) {
#ifdef MUTANT_DIMV_SUPERWAVE_REGRESSION_OR_FULL_RECERT
  return full_mask; /* Buggy: forces full 5/5 recertification instead of 1/5. */
#else
  return full_mask & OBL_BIT_COROUTE_ENV;
#endif
}

static uint32_t close_pending_mask(uint32_t cert_mask,
                                   uint32_t pending_mask,
                                   uint32_t closed_mask) {
  return (cert_mask & (~pending_mask)) | (pending_mask & closed_mask);
}

static void verify_dimv_superwave_and_selective_close_pending(void) {
  bool     zero_ulp        = nondet_bool();
  uint32_t candidate_waves = nondet_uint();
  uint32_t baseline_waves  = nondet_uint();
  uint32_t candidate_sram  = nondet_uint();
  uint32_t sram_cap        = nondet_uint();

  __CPROVER_assume(baseline_waves >= 1u && baseline_waves <= 128u);
  __CPROVER_assume(candidate_waves <= 128u);
  __CPROVER_assume(sram_cap >= 1024u && sram_cap <= (1u << 20));
  __CPROVER_assume(candidate_sram <= (1u << 21));

  bool ok = admit_superwave_evolution(zero_ulp, candidate_waves, baseline_waves,
                                      candidate_sram, sram_cap);
  if (ok) {
    assert(zero_ulp);
    assert(candidate_waves > 0u);
    assert(candidate_waves < baseline_waves);
    assert(candidate_sram <= sram_cap);
  }
  /* Witness: equal wave count MUST be rejected (strict improvement only). */
  assert(!admit_superwave_evolution(true, 8u, 8u, 65536u, 180224u));
  /* Witness: SRAM ceiling overflow MUST be rejected. */
  assert(!admit_superwave_evolution(true, 4u, 8u, 200000u, 180224u));

  /* O(1) 1/5 selective closePending recertification */
  uint32_t pending = compute_pending_mask_for_coroute_patch(OBL_FULL_MASK);
  assert(pending == OBL_BIT_COROUTE_ENV);
  uint32_t preserved = OBL_FULL_MASK & (~pending);
  assert(preserved == (OBL_FULL_MASK ^ OBL_BIT_COROUTE_ENV));
  uint32_t recertified = close_pending_mask(OBL_FULL_MASK, pending, OBL_BIT_COROUTE_ENV);
  assert(recertified == OBL_FULL_MASK);
}

/* ---------- 6. TMBP-1..2: CEGAR Bitplane Exactness & 4-Axis Compound Roofline ---------- */

static uint32_t cegar_progressive_winner(uint32_t best_id,
                                         uint32_t runner_id,
                                         int32_t msb_best,
                                         int32_t msb_runner,
                                         int32_t lsb_best,
                                         int32_t lsb_runner,
                                         int32_t eps_rem) {
#ifdef MUTANT_TMBP_CEGAR_FLIP_OR_ROOFLINE_BREACH
  /* Buggy static INT2/INT4 quantization: omits LSB escalation on narrow margins. */
  return (msb_runner < msb_best) ? best_id : runner_id;
#else
  int64_t margin = (int64_t)msb_best - (int64_t)msb_runner;
  if (margin > 2LL * (int64_t)eps_rem) {
    return best_id; /* Certified MSB-only fast hit (0 LSB bytes read) */
  }
  int64_t full_best   = (int64_t)msb_best + (int64_t)lsb_best;
  int64_t full_runner = (int64_t)msb_runner + (int64_t)lsb_runner;
  return (full_runner < full_best) ? best_id : runner_id;
#endif
}

static void verify_tmbp_cegar_and_compound_roofline(void) {
  int32_t msb_best   = nondet_int();
  int32_t msb_runner = nondet_int();
  int32_t lsb_best   = nondet_int();
  int32_t lsb_runner = nondet_int();
  int32_t eps_rem    = nondet_int();

  __CPROVER_assume(msb_best >= -10000 && msb_best <= 10000);
  __CPROVER_assume(msb_runner >= -10000 && msb_runner <= 10000);
  __CPROVER_assume(eps_rem >= 0 && eps_rem <= 100);
  __CPROVER_assume(lsb_best >= -eps_rem && lsb_best <= eps_rem);
  __CPROVER_assume(lsb_runner >= -eps_rem && lsb_runner <= eps_rem);

  uint32_t prog = cegar_progressive_winner(10u, 99u, msb_best, msb_runner,
                                           lsb_best, lsb_runner, eps_rem);
  int64_t full_best   = (int64_t)msb_best + (int64_t)lsb_best;
  int64_t full_runner = (int64_t)msb_runner + (int64_t)lsb_runner;
  uint32_t exact = (full_runner < full_best) ? 10u : 99u;
  assert(prog == exact);

  /* Compound 4-axis multiplicative roofline dominance */
  uint32_t k_agents   = nondet_uint();
  uint32_t s_span     = nondet_uint();
  uint32_t p_total    = nondet_uint();
  uint32_t p_mount    = nondet_uint();
  uint32_t b_full     = nondet_uint();
  uint32_t b_eff      = nondet_uint();

  __CPROVER_assume(k_agents >= 1u && k_agents <= 16u);
  __CPROVER_assume(s_span   >= 1u && s_span   <= 16u);
  __CPROVER_assume(p_total  >= 1u && p_total  <= 64u);
  __CPROVER_assume(p_mount  >= 1u && p_mount  <= p_total);
  __CPROVER_assume(b_full   >= 2u && b_full   <= 64u);
  __CPROVER_assume(b_eff    >= 1u && b_eff    <= b_full);
  __CPROVER_assume(k_agents > 1u || s_span > 1u || p_mount < p_total || b_eff < b_full);

  uint32_t ks          = k_agents * s_span;
  uint32_t dense_bytes = ks * p_total * b_full;
  uint32_t edvm_bytes  = p_mount * b_eff;
  assert(edvm_bytes < dense_bytes);
}

int main(void) {
  verify_hcpa1a_overlap_dominance();
  verify_hcpa1b_dred_and_base_core_safety();
  verify_hcpa2_proof_admission_and_quiescent_swap();
  verify_dimv_superwave_and_selective_close_pending();
  verify_tmbp_cegar_and_compound_roofline();
  return 0;
}

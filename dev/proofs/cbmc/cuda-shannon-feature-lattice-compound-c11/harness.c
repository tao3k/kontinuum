/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Strict Yuanxu `(inference-engine +cuda-shannon)` Feature Lattice
 *      encapsulation (`interface.ss` exports ONLY `Feature`, `0` C/FFI edits,
 *      `EXPLICIT_GPU_FFI_CAP <= 13`, `0` duplicate KV/Attention wrappers,
 *      `REQ-EDVM-73`),
 *   2. `1/5` `LeanPoo.Proof.closePending` selective policy recertification
 *      fail-closed guard (`max_tree <= 8`, `max_overvram <= 16`, `c_ffi <= 13`,
 *      `replay_cap == 0`, `REQ-EDVM-73`),
 *   3. Compound multi-turn `1-CB BLIT_COPY` prefix reuse + `DRed` epoch
 *      firewall (`saved_epoch < active_epoch => mandatory invalidation & 0
 *      retracted leakage`, `REQ-EDVM-74`),
 *   4. Multiplicative compound E2E serving dominance (`warm_tree_ms <
 *      warm_sc_ms < cold_m1_ms`, `0` replay dispatches, `0-ULP` parity).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 10 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* 1. Yuanxu `+cuda-shannon` feature contract admission */
static int feature_contract_admit(uint32_t csrc_edits, uint32_t ffi_cap,
                                  uint32_t iface_reexports, uint32_t dup_wrappers) {
#ifdef MUTANT_1
  /* Adversarial: allow interface re-exports and FFI cap expansion */
  (void)iface_reexports;
  return (csrc_edits == 0u && ffi_cap <= 32u && dup_wrappers == 0u) ? 1 : 0;
#else
  return (csrc_edits == 0u && ffi_cap >= 1u && ffi_cap <= 13u &&
          iface_reexports == 0u && dup_wrappers == 0u) ? 1 : 0;
#endif
}

/* 2. 1/5 LeanPoo.Proof.closePending selective policy recertification */
static int recertify_policy(uint32_t max_tree, uint32_t max_ovm,
                            uint32_t ffi_cap, uint32_t replay_cap,
                            uint32_t *pending_out, uint32_t *cached_out) {
#ifdef MUTANT_2
  /* Adversarial: admit unsafe tree node cap > 8 or nonzero replay cap */
  (void)max_tree;
  (void)replay_cap;
  if (max_ovm < 1u || max_ovm > 16u || ffi_cap > 13u) return 0;
#else
  if (max_tree < 1u || max_tree > 8u || max_ovm < 1u || max_ovm > 16u ||
      ffi_cap < 1u || ffi_cap > 13u || replay_cap != 0u) {
    *pending_out = 0u;
    *cached_out = 0u;
    return 0;
  }
#endif
  *pending_out = 0x02u; /* #b00010 */
  *cached_out = 4u;     /* 4/5 cached obligations preserved */
  return 1;
}

/* 3. DRed prefix checkpoint firewall state machine */
typedef struct {
  int valid;
  uint32_t saved_epoch;
  uint32_t active_epoch;
  uint32_t invalidations;
} PrefixBank;

static int prefix_bank_try_hit(PrefixBank *b, uint32_t req_epoch, int exact_match) {
  if (req_epoch > b->active_epoch) {
#ifdef MUTANT_3
    /* Adversarial: bump active_epoch without invalidating stale snapshot! */
    b->active_epoch = req_epoch;
#else
    if (b->valid && b->saved_epoch < req_epoch) {
      b->valid = 0;
      b->invalidations += 1u;
    }
    b->active_epoch = req_epoch;
#endif
  }
  if (b->valid && b->saved_epoch == req_epoch && exact_match) return 1;
  return 0;
}

/* 4. Compound E2E serving receipt verifier */
static int compound_serve_verify(uint32_t cold_m1_ms, uint32_t warm_sc_ms,
                                 uint32_t warm_tree_ms, uint32_t replay_fb,
                                 int zero_ulp) {
#ifdef MUTANT_4
  /* Adversarial: allow replay fallback dispatches during tree verification */
  (void)replay_fb;
  return (warm_tree_ms < warm_sc_ms && warm_sc_ms < cold_m1_ms && zero_ulp) ? 1 : 0;
#elif defined(MUTANT_5)
  /* Adversarial: allow warm tree latency to regress above warm single-chain */
  return (warm_tree_ms < cold_m1_ms && replay_fb == 0u && zero_ulp) ? 1 : 0;
#else
  return (warm_tree_ms < warm_sc_ms && warm_sc_ms < cold_m1_ms &&
          3u * warm_tree_ms < cold_m1_ms && replay_fb == 0u && zero_ulp) ? 1 : 0;
#endif
}

int main(void) {
  /* Property 1: Feature contract boundary */
  assert(feature_contract_admit(0u, 13u, 0u, 0u) == 1);
  assert(feature_contract_admit(0u, 13u, 1u, 0u) == 0);
  assert(feature_contract_admit(0u, 14u, 0u, 0u) == 0);
  assert(feature_contract_admit(1u, 13u, 0u, 0u) == 0);
  assert(feature_contract_admit(0u, 13u, 0u, 1u) == 0);

  /* Property 2: 1/5 selective policy recertification */
  uint32_t pend = 0u, cached = 0u;
  assert(recertify_policy(8u, 16u, 13u, 0u, &pend, &cached) == 1);
  assert(pend == 0x02u && cached == 4u);
  assert(recertify_policy(9u, 16u, 13u, 0u, &pend, &cached) == 0);
  assert(recertify_policy(8u, 17u, 13u, 0u, &pend, &cached) == 0);
  assert(recertify_policy(8u, 16u, 14u, 0u, &pend, &cached) == 0);
  assert(recertify_policy(8u, 16u, 13u, 1u, &pend, &cached) == 0);

  /* Property 3: DRed epoch firewall zero-leakage */
  PrefixBank bank = { 1, 1u, 1u, 0u };
  assert(prefix_bank_try_hit(&bank, 1u, 1) == 1);
  assert(prefix_bank_try_hit(&bank, 2u, 1) == 0);
  assert(bank.valid == 0 && bank.invalidations == 1u);
  /* Subsequent call at retracted epoch 1 MUST NOT revive invalidated snapshot */
  assert(prefix_bank_try_hit(&bank, 1u, 1) == 0);

  /* Property 4: Compound E2E dominance & zero replay */
  assert(compound_serve_verify(3158u, 739u, 580u, 0u, 1) == 1);
  assert(compound_serve_verify(3158u, 739u, 580u, 1u, 1) == 0);
  assert(compound_serve_verify(3158u, 739u, 850u, 0u, 1) == 0);
  assert(compound_serve_verify(3158u, 739u, 580u, 0u, 0) == 0);

  /* Bounded nondeterministic check over arbitrary valid epochs */
  uint32_t e0 = nondet_uint();
  uint32_t e1 = nondet_uint();
  if (e0 >= 1u && e0 < 1000u && e1 > e0 && e1 <= 1000u) {
    PrefixBank b2 = { 1, e0, e0, 0u };
    int hit = prefix_bank_try_hit(&b2, e1, 1);
    assert(hit == 0);
    assert(b2.valid == 0 && b2.invalidations == 1u);
  }
  return 0;
}

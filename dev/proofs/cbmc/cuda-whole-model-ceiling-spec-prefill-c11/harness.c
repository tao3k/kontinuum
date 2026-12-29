/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Whole-Model GPU-Resident Q8_0 Embed & 128-bit uint4 16B Alignment Guard
 *      (`REQ-EDVM-65`),
 *   2. Exact M-Way Speculative Verification Acceptance Prefix, GDN/KV Rollback
 *      State Equivalence, Shannon Wall-Shatter Bandwidth Inequality, and
 *      OOPP Block-Sparse Prefill DRed Poison-Zero Isolation (`REQ-EDVM-66`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

static int q80_u4_aligned(uint64_t boff, uint32_t rem) {
#ifdef MUTANT_1
  /* Adversarial: allow 128-bit uint4 load on misaligned or partial rem<8 tile */
  (void)boff; (void)rem;
  return 1;
#else
  return (rem == 8u && ((boff & 15ULL) == 0ULL)) ? 1 : 0;
#endif
}

static uint32_t spec_accept_prefix(const uint32_t *preds, const uint32_t *drafts, uint32_t M) {
  for (uint32_t k = 0u; k + 1u < M; ++k) {
    if (preds[k] != drafts[k + 1u]) {
#ifdef MUTANT_2
      /* Adversarial: off-by-one accept count skips correction token */
      return k;
#else
      return k + 1u;
#endif
    }
  }
  return M;
}

static uint32_t gdn_state_after_rollback(uint32_t snap_state, uint32_t wave_final,
                                         uint32_t nacc, uint32_t M, uint32_t replay_delta) {
  if (nacc == M) return wave_final;
#ifdef MUTANT_3
  /* Adversarial: fail to restore snapshot before replay on partial reject */
  (void)snap_state;
  return wave_final + replay_delta;
#else
  return snap_state + replay_delta;
#endif
}

static int shatters_dram_wall(uint64_t acc_toks, uint64_t model_mb,
                              uint64_t dram_gbs, uint64_t wave_us) {
#ifdef MUTANT_4
  /* Adversarial: claim breakthrough even when M=1 is trapped under DRAM wall */
  (void)acc_toks; (void)model_mb; (void)dram_gbs; (void)wave_us;
  return 1;
#else
  return (acc_toks * model_mb * 1000ULL > dram_gbs * wave_us) ? 1 : 0;
#endif
}

static uint32_t oopp_prefill_accum(uint32_t active_score, uint32_t poison_score,
                                   uint32_t bmask_active, uint32_t bmask_dred) {
  uint32_t s = 0u;
  if (bmask_active != 0u) s += active_score;
#ifdef MUTANT_5
  /* Adversarial: leak DRed-retracted KV block during chunked prefill */
  (void)bmask_dred;
  s += poison_score;
#else
  if (bmask_dred != 0u) s += poison_score;
#endif
  return s;
}

int main(void) {
  /* 1. 128-bit uint4 Q8_0 alignment & full-tile guard */
  uint32_t rem = nondet_uint() & 15u;
  uint64_t boff = (uint64_t)(nondet_uint() & 255u);
  if (q80_u4_aligned(boff, rem)) {
    assert(rem == 8u);
    assert((boff & 15ULL) == 0ULL);
  }

  /* 2. Exact speculative acceptance count on mismatch at k=1 (`nacc = 2`) */
  uint32_t drafts[4] = { 760u, 6511u, 99999u, 88888u };
  uint32_t preds[4]  = { 6511u, 314u, 9338u, 369u };
  uint32_t nacc = spec_accept_prefix(preds, drafts, 4u);
  assert(nacc == 2u);

  /* 3. Exact GDN state snapshot rollback equivalence vs sequential M=1 */
  uint32_t snap = 1000u;
  uint32_t wave_final = 1999u;
  uint32_t replay_2 = 250u;
  assert(gdn_state_after_rollback(snap, wave_final, nacc, 4u, replay_2) == snap + replay_2);

  /* 4. Shannon DRAM wall-shatter check: M=1 trapped, M=4/M=8 shatters 300 GB/s */
  assert(shatters_dram_wall(1ULL, 2732ULL, 300ULL, 14237ULL) == 0);
  assert(shatters_dram_wall(4ULL, 2732ULL, 300ULL, 22131ULL) == 1);
  assert(shatters_dram_wall(8ULL, 2732ULL, 300ULL, 38638ULL) == 1);

  /* 5. Native OOPP x EMMU-KV chunked prefill DRed poison-zero isolation */
  assert(oopp_prefill_accum(420u, 8888u, 1u, 0u) == 420u);

  return 0;
}

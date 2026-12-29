/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+multi-layer-superblock-stitcher`) `256B` (`32 x uint64_t`)
 *      GF(2) `rotl60`-sealed descriptor & `(2*L + 1) * 256B` binary `GpuTapeOps.`
 *      `1-CB` zero-bounce slice-exit-flushed multi-layer superblock command tape
 *      (`REQ-EDVM-57`: `command_buffers == 1`, `interlayer_host_bounces == 0`,
 *      `slice_exit_flush == 1`, tape digest & 1-bit descriptor tamper rejection),
 *   2. `Router.declarative-policy-pipeline` Rank-Ordered Declarative Policy Pipeline
 *      with Monotone Post-Wave Residual-Error Feedback Calibration (`REQ-EDVM-58`:
 *      strict stage-rank monotonicity, monotone residual bitplane tightening
 *      `cal_planes >= raw_planes` escalating to `32` when `drift >= guard`, and
 *      conformal risk conservation `admitted + remaining == tau_cert`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

static uint64_t mls_rotl60_mix(uint64_t acc, uint64_t word, uint32_t idx) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint32_t k = 1u + (idx % 19u);
  uint64_t v = acc & mask60;
  uint64_t rot = ((v << k) | (v >> (60u - k))) & mask60;
  uint64_t cst = ((uint64_t)(idx + 11u) * 2654435761ULL) & mask60;
  return (rot ^ (word & mask60) ^ cst) & mask60;
}

static uint64_t compute_mls_seal(const uint64_t d[32]) {
  uint64_t acc = 0x04D4C5354544150ULL;
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    acc = mls_rotl60_mix(acc, d[b + 0u], b + 0u);
    acc = mls_rotl60_mix(acc, d[b + 1u], b + 1u);
    acc = mls_rotl60_mix(acc, d[b + 2u], b + 2u);
    acc = mls_rotl60_mix(acc, d[b + 3u], b + 3u);
    acc = mls_rotl60_mix(acc, d[b + 4u], b + 4u);
    acc = mls_rotl60_mix(acc, d[b + 5u], b + 5u);
    acc = mls_rotl60_mix(acc, d[b + 6u], b + 6u);
    if (b + 7u < 31u) {
      acc = mls_rotl60_mix(acc, d[b + 7u], b + 7u);
    }
  }
  return acc & 0x0FFFFFFFFFFFFFFFULL;
}

static void copy_frame32(uint64_t dst[32], const uint64_t src[32]) {
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    dst[b + 0u] = src[b + 0u]; dst[b + 1u] = src[b + 1u];
    dst[b + 2u] = src[b + 2u]; dst[b + 3u] = src[b + 3u];
    dst[b + 4u] = src[b + 4u]; dst[b + 5u] = src[b + 5u];
    dst[b + 6u] = src[b + 6u]; dst[b + 7u] = src[b + 7u];
  }
}

static int admit_multilayer_tape(const uint64_t d[32], uint64_t actual_tape_digest,
                                 uint32_t expected_dom, uint32_t cur_ring_ep,
                                 uint32_t min_dred_ep, uint32_t min_headroom) {
  if (d[0] != 0x4D4C5354ULL) return 0;
  if (d[2] != (uint64_t)expected_dom) return 0;
  if (d[3] != (uint64_t)cur_ring_ep) return 0;
  if (d[4] < (uint64_t)min_dred_ep) return 0;
  if (d[5] < 2ULL) return 0;
  if (d[7] != 1ULL) return 0;
#ifdef MUTANT_1
  /* Adversarial: allow inter-layer host bounces inside stitched superblock tape */
#else
  if (d[8] != 0ULL) return 0;
#endif
  if (d[9] != 0ULL || d[10] != 0ULL) return 0;
#ifdef MUTANT_2
  /* Adversarial: omit mandatory terminal slice-exit epilogue flush record */
#else
  if (d[11] != 1ULL) return 0;
#endif
  if (d[12] != (2ULL * d[5]) + 1ULL) return 0;
  if (d[14] + (uint64_t)min_headroom > d[15]) return 0;
  if (d[17] != actual_tape_digest) return 0;
#ifdef MUTANT_3
  /* Adversarial: bypass GF(2) rotl60 descriptor integrity seal */
  return 1;
#else
  return (d[31] == compute_mls_seal(d)) ? 1 : 0;
#endif
}

typedef struct {
  uint32_t calibrated_planes;
  uint32_t admitted_risk;
  uint32_t remaining_risk;
} PipelineResult;

static int execute_policy_pipeline(const uint32_t ranks[4], uint32_t raw_planes,
                                   uint32_t drift_ppm, uint32_t guard_ppm,
                                   uint32_t tau_cert, uint32_t forest_spent,
                                   PipelineResult *out) {
#ifdef MUTANT_4
  /* Adversarial: skip stage-rank monotonicity gate */
  (void)ranks;
#else
  if (!(ranks[0] < ranks[1] && ranks[1] < ranks[2] && ranks[2] < ranks[3])) {
    return 0;
  }
#endif
  if (guard_ppm < 100u || raw_planes > 32u || tau_cert == 0u || forest_spent > tau_cert) {
    return 0;
  }
  uint32_t cal = raw_planes;
#ifdef MUTANT_5
  /* Adversarial: keep aggressive 8-bit CEGAR despite guard-breaching post-wave residual */
  cal = 8u;
#else
  if (drift_ppm >= guard_ppm) {
    cal = 32u;
  } else if (2u * drift_ppm >= guard_ppm && cal < 16u) {
    cal = 16u;
  }
#endif
  uint32_t bp_risk = 0u;
  if (cal == 8u && forest_spent + 8u <= tau_cert) {
    bp_risk = 8u;
  } else if (cal == 16u && forest_spent + 3u <= tau_cert) {
    bp_risk = 3u;
  } else {
    cal = 32u;
    bp_risk = 0u;
  }
  out->calibrated_planes = cal;
  out->admitted_risk = forest_spent + bp_risk;
  out->remaining_risk = tau_cert - out->admitted_risk;
  return 1;
}

int main(void) {
  uint64_t frame[32];
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    frame[b + 0u] = 0ULL; frame[b + 1u] = 0ULL; frame[b + 2u] = 0ULL; frame[b + 3u] = 0ULL;
    frame[b + 4u] = 0ULL; frame[b + 5u] = 0ULL; frame[b + 6u] = 0ULL; frame[b + 7u] = 0ULL;
  }
  const uint64_t digest = 0x027182818284590ULL;
  frame[0] = 0x4D4C5354ULL;
  frame[1] = 1ULL;
  frame[2] = 17ULL;
  frame[3] = 3ULL;
  frame[4] = 5ULL;
  frame[5] = 4ULL;
  frame[6] = 3ULL;
  frame[7] = 1ULL;
  frame[8] = 0ULL;
  frame[9] = 0ULL;
  frame[10] = 0ULL;
  frame[11] = 1ULL;
  frame[12] = 9ULL;
  frame[13] = 2304ULL;
  frame[14] = 40960ULL;
  frame[15] = 262144ULL;
  frame[17] = digest;
  frame[18] = 126ULL;
  frame[19] = 1600ULL;
  frame[20] = 1ULL;
  frame[31] = compute_mls_seal(frame);

  assert(admit_multilayer_tape(frame, digest, 17u, 3u, 5u, 4096u) == 1);

  /* Inter-layer host bounce (>0 bounces) must fail closed */
  uint64_t bad_bnc[32];
  copy_frame32(bad_bnc, frame);
  bad_bnc[8] = 2ULL;
  bad_bnc[31] = compute_mls_seal(bad_bnc);
  assert(admit_multilayer_tape(bad_bnc, digest, 17u, 3u, 5u, 4096u) == 0);

  /* Missing terminal slice-exit flush (d[11] == 0) must fail closed */
  uint64_t bad_fls[32];
  copy_frame32(bad_fls, frame);
  bad_fls[11] = 0ULL;
  bad_fls[31] = compute_mls_seal(bad_fls);
  assert(admit_multilayer_tape(bad_fls, digest, 17u, 3u, 5u, 4096u) == 0);

  /* 1-bit tamper on descriptor word without seal recomputation must fail closed */
  uint64_t tampered[32];
  copy_frame32(tampered, frame);
  tampered[6] ^= 1ULL;
  assert(admit_multilayer_tape(tampered, digest, 17u, 3u, 5u, 4096u) == 0);

  /* Non-monotone stage ranks must fail closed */
  const uint32_t bad_ranks[4] = { 40u, 20u, 30u, 10u };
  PipelineResult pres;
  assert(execute_policy_pipeline(bad_ranks, 8u, 20u, 200u, 120u, 85u, &pres) == 0);

  /* Monotone residual feedback tightening & conformal risk conservation */
  const uint32_t ok_ranks[4] = { 10u, 20u, 30u, 40u };
  uint32_t drift = nondet_uint() % 500u;
  int ok = execute_policy_pipeline(ok_ranks, 8u, drift, 200u, 120u, 85u, &pres);
  assert(ok == 1);
  assert(pres.calibrated_planes >= 8u);
  if (drift >= 200u) {
    assert(pres.calibrated_planes == 32u);
  }
  assert(pres.admitted_risk <= 120u);
  assert(pres.admitted_risk + pres.remaining_risk == 120u);
  return 0;
}

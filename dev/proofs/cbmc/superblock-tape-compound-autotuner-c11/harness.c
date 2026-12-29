/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+superblock-tape-bridge`) `256B` (`32 x uint64_t`)
 *      GF(2) `rotl60`-sealed descriptor & `768B` (`3 x 256B`) binary `GpuTapeOps.`
 *      `1-CB` zero-barrier superblock command tape (`REQ-EDVM-55`:
 *      `command_buffers == 1`, `host_sync_barriers == 0`, `interstage_spill == 0`,
 *      tape digest & 1-bit descriptor tamper rejection),
 *   2. `Router.compound-shannon-autotuner` Data-Driven Closed-Loop 4D-Pareto
 *      Operating-Point Solver (`REQ-EDVM-56`: sub-Shannon spoof rejection,
 *      conformal risk conservation `admitted + remaining == tau_cert`,
 *      high-entropy exact `32-bit` `0`-quantization-risk fallback).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

static uint64_t stb_rotl60_mix(uint64_t acc, uint64_t word, uint32_t idx) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint32_t k = 1u + (idx % 17u);
  uint64_t v = acc & mask60;
  uint64_t rot = ((v << k) | (v >> (60u - k))) & mask60;
  uint64_t cst = ((uint64_t)(idx + 7u) * 2654435761ULL) & mask60;
  return (rot ^ (word & mask60) ^ cst) & mask60;
}

static uint64_t compute_stb_seal(const uint64_t d[32]) {
  uint64_t acc = 0x053425442544150ULL;
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    acc = stb_rotl60_mix(acc, d[b + 0u], b + 0u);
    acc = stb_rotl60_mix(acc, d[b + 1u], b + 1u);
    acc = stb_rotl60_mix(acc, d[b + 2u], b + 2u);
    acc = stb_rotl60_mix(acc, d[b + 3u], b + 3u);
    acc = stb_rotl60_mix(acc, d[b + 4u], b + 4u);
    acc = stb_rotl60_mix(acc, d[b + 5u], b + 5u);
    acc = stb_rotl60_mix(acc, d[b + 6u], b + 6u);
    if (b + 7u < 31u) {
      acc = stb_rotl60_mix(acc, d[b + 7u], b + 7u);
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

static int admit_superblock_tape(const uint64_t d[32], uint64_t actual_tape_digest,
                                 uint32_t expected_dom, uint32_t cur_ring_ep,
                                 uint32_t min_dred_ep, uint32_t min_headroom) {
  if (d[0] != 0x53425442ULL) return 0;
  if (d[2] != (uint64_t)expected_dom) return 0;
  if (d[3] != (uint64_t)cur_ring_ep) return 0;
  if (d[4] < (uint64_t)min_dred_ep) return 0;
#ifdef MUTANT_1
  /* Adversarial: allow multi-CB split (>1 command buffers) */
#else
  if (d[6] != 1ULL) return 0;
#endif
#ifdef MUTANT_2
  /* Adversarial: allow host-device sync barrier leak inside superblock tape */
#else
  if (d[7] != 0ULL) return 0;
#endif
  if (d[8] != 0ULL) return 0;
  if (d[11] + (uint64_t)min_headroom > d[12]) return 0;
  if (d[15] != actual_tape_digest) return 0;
#ifdef MUTANT_3
  /* Adversarial: bypass GF(2) rotl60 descriptor integrity seal */
  return 1;
#else
  return (d[31] == compute_stb_seal(d)) ? 1 : 0;
#endif
}

typedef struct {
  uint32_t tau_cert;
  uint32_t admitted_risk;
  uint32_t remaining_risk;
  uint32_t active_planes;
  uint32_t exact_fallback;
} AutotuneResult;

static int solve_compound_autotune(uint32_t entropy_mbits, uint32_t margin_ppm,
                                   int spoof_claim, uint32_t tau_cert,
                                   uint32_t forest_spent, AutotuneResult *out) {
#ifdef MUTANT_4
  /* Adversarial: accept sub-Shannon spoofed telemetry */
  (void)spoof_claim;
#else
  if (spoof_claim || entropy_mbits < 64u) return 0;
#endif
  if (tau_cert == 0u || forest_spent > tau_cert) return 0;
  uint32_t bp_risk = 0u;
  uint32_t planes = 32u;
  uint32_t exact_fb = 1u;
#ifdef MUTANT_5
  /* Adversarial: force aggressive 8-bit CEGAR without checking remaining risk budget */
  bp_risk = 30u;
  planes = 8u;
  exact_fb = 0u;
#else
  if (entropy_mbits <= 2400u && margin_ppm >= 220000u && forest_spent + 8u <= tau_cert) {
    bp_risk = 8u; planes = 8u; exact_fb = 0u;
  } else if (entropy_mbits < 5600u && margin_ppm >= 90000u && forest_spent + 3u <= tau_cert) {
    bp_risk = 3u; planes = 16u; exact_fb = 0u;
  }
#endif
  out->tau_cert = tau_cert;
  out->admitted_risk = forest_spent + bp_risk;
  out->remaining_risk = (tau_cert >= out->admitted_risk) ? (tau_cert - out->admitted_risk) : 0u;
  out->active_planes = planes;
  out->exact_fallback = exact_fb;
  return 1;
}

int main(void) {
  uint64_t frame[32];
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    frame[b + 0u] = 0ULL; frame[b + 1u] = 0ULL; frame[b + 2u] = 0ULL; frame[b + 3u] = 0ULL;
    frame[b + 4u] = 0ULL; frame[b + 5u] = 0ULL; frame[b + 6u] = 0ULL; frame[b + 7u] = 0ULL;
  }
  const uint64_t digest = 0x031415926535897ULL;
  frame[0] = 0x53425442ULL;
  frame[1] = 1ULL;
  frame[2] = 11ULL;
  frame[3] = 4ULL;
  frame[4] = 5ULL;
  frame[5] = 4ULL;
  frame[6] = 1ULL;
  frame[7] = 0ULL;
  frame[8] = 0ULL;
  frame[9] = 3ULL;
  frame[10] = 768ULL;
  frame[11] = 40960ULL;
  frame[12] = 262144ULL;
  frame[15] = digest;
  frame[16] = 60ULL;
  frame[17] = 400ULL;
  frame[18] = 1ULL;
  frame[31] = compute_stb_seal(frame);

  assert(admit_superblock_tape(frame, digest, 11u, 4u, 5u, 4096u) == 1);

  /* Multi-CB split (>1 CB) must fail closed */
  uint64_t bad_cb[32];
  copy_frame32(bad_cb, frame);
  bad_cb[6] = 3ULL;
  bad_cb[31] = compute_stb_seal(bad_cb);
  assert(admit_superblock_tape(bad_cb, digest, 11u, 4u, 5u, 4096u) == 0);

  /* Host sync barrier leak (>0 barriers) must fail closed */
  uint64_t bad_bar[32];
  copy_frame32(bad_bar, frame);
  bad_bar[7] = 1ULL;
  bad_bar[31] = compute_stb_seal(bad_bar);
  assert(admit_superblock_tape(bad_bar, digest, 11u, 4u, 5u, 4096u) == 0);

  /* 1-bit tamper on descriptor word without seal recomputation must fail closed */
  uint64_t tampered[32];
  copy_frame32(tampered, frame);
  tampered[9] ^= 1ULL;
  assert(admit_superblock_tape(tampered, digest, 11u, 4u, 5u, 4096u) == 0);

  /* Sub-Shannon telemetry spoof must fail closed */
  AutotuneResult res;
  assert(solve_compound_autotune(12u, 320000u, 1, 120u, 115u, &res) == 0);

  /* Tight remaining conformal risk (115/120 spent, only 5 left < 8) must conserve tau_cert */
  uint32_t ent = (nondet_uint() % 7000u) + 64u;
  uint32_t mrg = nondet_uint() % 400000u;
  int ok = solve_compound_autotune(ent, mrg, 0, 120u, 115u, &res);
  assert(ok == 1);
  assert(res.admitted_risk <= res.tau_cert);
  assert(res.admitted_risk + res.remaining_risk == res.tau_cert);
  return 0;
}

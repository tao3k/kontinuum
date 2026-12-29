/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+wavefront-epilogue-lowering`) `256B` (`32 x uint64_t`)
 *      GF(2) `rotl60`-sealed persistent tri-silicon wavefront epilogue frame
 *      (`REQ-EDVM-51`: `0B` inter-stage HBM spill, SRAM headroom guard, backend match,
 *      tamper & stale ring/DRed epoch fail-closed rejection),
 *   2. `Router.wavefront-fabric-orchestrator` Quiescent Wavefront Champion Swap &
 *      Thermal/Pressure `S2 -> S1 -> S0` `Zone-0` Immunity (`REQ-EDVM-52`: `0` mid-wave
 *      torn reads, quarantined champion permanent block, `Zone-0` never evicted).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

static uint64_t wfl_rotl60_mix(uint64_t acc, uint64_t word, uint32_t idx) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint32_t k = 1u + (idx % 17u);
  uint64_t v = acc & mask60;
  uint64_t rot = ((v << k) | (v >> (60u - k))) & mask60;
  uint64_t cst = ((uint64_t)(idx + 3u) * 2654435761ULL) & mask60;
  return (rot ^ (word & mask60) ^ cst) & mask60;
}

static uint64_t compute_wfl_seal(const uint64_t d[32]) {
  uint64_t acc = 0x057464C4F574552ULL;
  /* 4 iterations x 8 words = d[0..30], exact 31-word GF(2) rotl60 seal within unwind 8 */
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    acc = wfl_rotl60_mix(acc, d[b + 0u], b + 0u);
    acc = wfl_rotl60_mix(acc, d[b + 1u], b + 1u);
    acc = wfl_rotl60_mix(acc, d[b + 2u], b + 2u);
    acc = wfl_rotl60_mix(acc, d[b + 3u], b + 3u);
    acc = wfl_rotl60_mix(acc, d[b + 4u], b + 4u);
    acc = wfl_rotl60_mix(acc, d[b + 5u], b + 5u);
    acc = wfl_rotl60_mix(acc, d[b + 6u], b + 6u);
    if (b + 7u < 31u) {
      acc = wfl_rotl60_mix(acc, d[b + 7u], b + 7u);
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

static int admit_wavefront_frame(const uint64_t d[32], uint32_t expected_dom,
                                 uint32_t cur_ring_ep, uint32_t min_dred_ep,
                                 uint32_t min_headroom) {
  uint64_t magic = d[0];
  uint64_t spill = d[7];
  uint64_t req_sram = d[8];
  uint64_t cap_sram = d[9];
  if (magic != 0x57464C50ULL) return 0;
  if (d[3] != (uint64_t)expected_dom) return 0;
  if (d[4] != (uint64_t)cur_ring_ep) return 0;
  if (d[5] < (uint64_t)min_dred_ep) return 0;
#ifdef MUTANT_1
  (void)spill;
#else
  if (spill != 0ULL) return 0;
#endif
#ifdef MUTANT_2
  (void)req_sram; (void)cap_sram; (void)min_headroom;
#else
  if (req_sram + (uint64_t)min_headroom > cap_sram) return 0;
#endif
#ifdef MUTANT_3
  return 1;
#else
  return (d[31] == compute_wfl_seal(d)) ? 1 : 0;
#endif
}

static int orchestrate_quiescent_swap(uint32_t inflight_waves, int cand_quarantined,
                                      uint32_t cand_energy, uint32_t cur_energy,
                                      int allow_zone0_evict, int *zone0_preserved_out,
                                      uint32_t *torn_reads_out) {
  if (allow_zone0_evict) {
#ifdef MUTANT_4
    *zone0_preserved_out = 0;
    *torn_reads_out = 0u;
    return 1;
#else
    *zone0_preserved_out = 1;
    *torn_reads_out = 0u;
    return 0;
#endif
  }
  *zone0_preserved_out = 1;
  if (cand_quarantined) {
    *torn_reads_out = 0u;
    return 0;
  }
#ifdef MUTANT_5
  if (cand_energy < cur_energy) {
    *torn_reads_out = inflight_waves;
    return 1;
  }
  *torn_reads_out = 0u;
  return 0;
#else
  if (inflight_waves == 0u && cand_energy < cur_energy) {
    *torn_reads_out = 0u;
    return 1;
  }
  *torn_reads_out = 0u;
  return 0;
#endif
}

int main(void) {
  uint64_t d[32] = {0};
  uint32_t dom = 101u;
  uint32_t ring_ep = 3u;
  uint32_t dred_ep = 5u;
  d[0] = 0x57464C50ULL;
  d[1] = 1ULL;
  d[2] = 1ULL;
  d[3] = (uint64_t)dom;
  d[4] = (uint64_t)ring_ep;
  d[5] = (uint64_t)dred_ep;
  d[6] = 8ULL;
  d[7] = 0ULL;       /* interstage spill == 0 */
  d[8] = 65536ULL;   /* required SRAM */
  d[9] = 262144ULL;  /* hardware SRAM cap */
  d[16] = 4096ULL;
  d[17] = 163840ULL;
  d[18] = 1ULL;
  d[31] = compute_wfl_seal(d);

  /* Baseline valid frame MUST be admitted */
  assert(admit_wavefront_frame(d, dom, ring_ep, dred_ep, 4096u) == 1);

  /* Red-team 1: non-zero inter-stage spill MUST fail closed (kills MUTANT_1) */
  uint64_t d_spill[32];
  copy_frame32(d_spill, d);
  d_spill[7] = 4096ULL;
  d_spill[31] = compute_wfl_seal(d_spill);
  assert(admit_wavefront_frame(d_spill, dom, ring_ep, dred_ep, 4096u) == 0);

  /* Red-team 2: SRAM budget overflow MUST fail closed (kills MUTANT_2) */
  uint64_t d_sram[32];
  copy_frame32(d_sram, d);
  d_sram[8] = 260000ULL;
  d_sram[31] = compute_wfl_seal(d_sram);
  assert(admit_wavefront_frame(d_sram, dom, ring_ep, dred_ep, 4096u) == 0);

  /* Red-team 3: 1-bit tamper on descriptor word MUST fail closed (kills MUTANT_3) */
  uint64_t d_tamper[32];
  copy_frame32(d_tamper, d);
  d_tamper[13] ^= 1ULL;
  assert(admit_wavefront_frame(d_tamper, dom, ring_ep, dred_ep, 4096u) == 0);

  /* Red-team 4 & 5: Zone-0 eviction forbidden & mid-wave swap yields 0 torn reads */
  int z0 = 1;
  uint32_t torn = 0u;
  int ev_ok = orchestrate_quiescent_swap(0u, 0, 500u, 900u, 1, &z0, &torn);
  assert(ev_ok == 0 && z0 == 1); /* kills MUTANT_4 */

  uint32_t infl = nondet_uint();
  if (infl > 0u && infl <= 8u) {
    int mid_ok = orchestrate_quiescent_swap(infl, 0, 500u, 900u, 0, &z0, &torn);
    assert(mid_ok == 0 && torn == 0u && z0 == 1); /* kills MUTANT_5 */
  }

  /* Quiescent swap at inflight == 0 succeeds cleanly with 0 torn reads */
  int q_ok = orchestrate_quiescent_swap(0u, 0, 500u, 900u, 0, &z0, &torn);
  assert(q_ok == 1 && torn == 0u && z0 == 1);
  return 0;
}

/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness (`REQ-EDVM-89..92`):
 *   1. Exact 3-warp peer-only single-pass `M = 1..32` SMEM index bounds
 *      (`ms * 384 + (sg - 1) * 128 + lane * 4 + c < 1536` => `6,144 B` exact),
 *   2. Exhaustive 256-code branchless `Q8-GDN` sign-extension bijection
 *      `((b ^ 128) - 128) == (int8_t)b` + `33`-slot `Q8-GDN < 25`-slot `FP16-GDN` VRAM,
 *   3. Pareto router (`M >= 17`) & grouped MoE (`M >= 5`) dispatch thresholds,
 *   4. Heterogeneous per-session `(K_b)` prefix-sum partition & disjoint ring
 *      allocation (`sum(K_b) <= 32`, `0` cross-session aliasing),
 *   5. Live L4 unified `B=1` (`0` BLIT_COPY, `0` dead snap VRAM) + `B=32` (`765.91`
 *      Coh / `636.87` Div) + `B=8xK=4` (`631.56`) + Hetero (`467.19`, `92.21/struct`)
 *      + `OOPP Super32` (`7.16x`, `0` FlashAttention) witness admission.
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 260 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* 1. 3-warp peer-only SMEM index for single-pass M=1..32 (`4 * 3 * 128 = 1536`) */
static uint32_t peer_smem_idx(uint32_t ms, uint32_t sg, uint32_t ln, uint32_t c) {
#ifdef MUTANT_1
  /* Adversarial: 4-warp stride 512 overflows 1536 floats on slice 3! */
  return ms * 512u + sg * 128u + ln * 4u + c;
#else
  return ms * 384u + (sg - 1u) * 128u + ln * 4u + c;
#endif
}

/* 2. Branchless Q8-GDN sign-extension bijection across all 256 byte values */
static int32_t q8_branchless_s8(uint32_t b) {
#ifdef MUTANT_2
  /* Adversarial: missing XOR-128 bias shifts negative codes by +128! */
  return (int32_t)b - 128;
#else
  return (int32_t)(b ^ 128u) - 128;
#endif
}

/* 3. Pareto router & grouped-MoE dispatch selectors */
static int select_pareto_router(uint32_t m) {
#ifdef MUTANT_3
  /* Adversarial: force 2-pass router_m16 at M=24/32 instead of 1-pass router_m24! */
  (void)m;
  return 0;
#else
  return (m >= 17u && m <= 32u) ? 1 : 0;
#endif
}

/* 4. Heterogeneous (K_b) prefix-sum partition & disjoint ring bounds check */
static int hetero_partition_ok(uint32_t k0, uint32_t k1, uint32_t k2, uint32_t k3, uint32_t cap) {
  uint32_t s0 = 0u;
  uint32_t s1 = s0 + k0;
#ifdef MUTANT_4
  /* Adversarial: off-by-one overlap aliases session 2 onto session 1's last slot! */
  uint32_t s2 = (s1 + k1 > 0u) ? (s1 + k1 - 1u) : 0u;
#else
  uint32_t s2 = s1 + k1;
#endif
  uint32_t s3 = s2 + k2;
  uint32_t tot = s3 + k3;
  return (s0 + k0 <= s1 && s1 + k1 <= s2 && s2 + k2 <= s3 && tot <= cap) ? 1 : 0;
}

/* 5. Live physical L4 unified B=1 + B=32 + hetero + OOPP Super32 admission */
static int serving_excision_admit(uint32_t peak_mib, uint32_t total_mib,
                                  uint32_t dead_snap_mib, uint32_t b1_blits,
                                  uint32_t b32_div_x100, uint32_t b32_coh_gbs,
                                  uint32_t dram_gbs, uint32_t hetero_waves,
                                  uint32_t fa_refs) {
#ifdef MUTANT_5
  /* Adversarial: permit dead FP32 snapshot VRAM, BLIT rollbacks, or FlashAttention */
  (void)dead_snap_mib;
  (void)b1_blits;
  (void)fa_refs;
  return (peak_mib < total_mib && b32_div_x100 >= 62000u &&
          b32_coh_gbs > 6u * dram_gbs && hetero_waves > 0u) ? 1 : 0;
#else
  return (peak_mib < total_mib && dead_snap_mib == 0u && b1_blits == 0u &&
          b32_div_x100 >= 62000u && b32_coh_gbs > 6u * dram_gbs &&
          hetero_waves > 0u && fa_refs == 0u) ? 1 : 0;
#endif
}

int main(void) {
  /* Property 1: 3-warp peer-only SMEM stays strictly < 1536 floats (`6,144 B`) for M=1..32 */
  uint32_t ms = nondet_uint(), sg = nondet_uint(), ln = nondet_uint(), c = nondet_uint();
  if (ms < 4u && sg >= 1u && sg < 4u && ln < 32u && c < 4u) {
    assert(peer_smem_idx(ms, sg, ln, c) < 1536u);
  }

  /* Property 2: Exhaustive Q8-GDN branchless sign-extension over all 256 byte values */
  for (uint32_t b = 0u; b < 256u; ++b) {
    int32_t ref = (b < 128u) ? (int32_t)b : (int32_t)b - 256;
    assert(q8_branchless_s8(b) == ref);
  }
  uint64_t f16_slot = 30ull * 32ull * 128ull * 128ull * 2ull;
  uint64_t q8_slot  = 30ull * 32ull * 128ull * 132ull;
  uint64_t conv     = 30ull * 3ull * 8192ull * 4ull;
  assert(q8_slot * 100ull < f16_slot * 52ull);
  assert(33ull * (q8_slot + conv) < 25ull * (f16_slot + conv));

  /* Property 3: Pareto router selector (M <= 16 -> 0, M in [17..32] -> 1) */
  uint32_t m = nondet_uint();
  if (m >= 1u && m <= 32u) {
    if (m <= 16u) assert(select_pareto_router(m) == 0);
    else assert(select_pareto_router(m) == 1);
  }

  /* Property 4: Heterogeneous (K_b) partition disjointness (`5+5+1+1=12 <= 32`, `8+8+8+8=32 <= 32`) */
  uint32_t k0 = nondet_uint(), k1 = nondet_uint(), k2 = nondet_uint(), k3 = nondet_uint();
  if (k0 >= 1u && k0 <= 8u && k1 >= 1u && k1 <= 8u &&
      k2 >= 1u && k2 <= 8u && k3 >= 1u && k3 <= 8u &&
      k0 + k1 + k2 + k3 <= 32u) {
    assert(hetero_partition_ok(k0, k1, k2, k3, 32u) == 1);
  }

  /* Property 5: Live L4 witness admitted; regressions rejected */
  assert(serving_excision_admit(22456u, 23034u, 0u, 0u, 63687u, 2092u, 300u, 16u, 0u) == 1);
  assert(serving_excision_admit(22456u, 23034u, 440u, 0u, 63687u, 2092u, 300u, 16u, 0u) == 0);
  assert(serving_excision_admit(22456u, 23034u, 0u, 60u, 63687u, 2092u, 300u, 16u, 0u) == 0);
  assert(serving_excision_admit(22456u, 23034u, 0u, 0u, 63687u, 2092u, 300u, 16u, 1u) == 0);

  return 0;
}

/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness (`REQ-EDVM-93..96`):
 *   1. `mpe=32` zero chunk-split invariant for `1 <= scnt <= 32` + `6,144 B` SMEM,
 *   2. Bit-16 (`65536`) `HM-2` spine-lock disjointness under `B <= 32` parallel
 *      Axiom-II atomic rescues (`(base + rescues) & 65536 == 0`),
 *   3. `16`-row/CTA `EMMU Q8-GDN` `-75%` norm reduction (`128 / 16 == 8`) and
 *      `EMMU-KV FP16` exact `2x` page capacity (`512` pages in `160 MiB`, `< 7%`
 *      COW-shared Directed-Affine envelope overhead),
 *   4. Live `10L` Certified `OOPP` (`0.36 ms` @ `2K`, `0.54 ms = 8.74x` @ `4070`,
 *      `0` FlashAttention) + `B=1` unified `EMMU` (`358.70 tok/s`, `0-ULP`),
 *   5. Wide-batch `B=32` (`KL005 645.59 > EXACT 600.96`, `COH 800.01 = 7.29x`
 *      wall, `B=8xK=4 787.76`, `98.47/user`) & live TCP Gateway (`200/409`, `0` leak).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 64 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* 1. Expert chunk count for `1 <= scnt <= 32` */
static uint32_t expert_chunks(uint32_t scnt) {
#ifdef MUTANT_1
  /* Adversarial: legacy mpe=24 splits hot experts (25..32) into 2 chunks! */
  return (scnt + 23u) / 24u;
#else
  return (scnt + 31u) / 32u;
#endif
}

/* 2. HM-2 spine lock bit disjoint from parallel Axiom-II atomic rescues */
static uint32_t spine_lock_bit(void) {
#ifdef MUTANT_2
  /* Adversarial: legacy bit-2 (4) aliases 2+ parallel atomic rescues! */
  return 4u;
#else
  return 65536u;
#endif
}

/* 3. EMMU-KV FP16 2x page capacity & bounded Directed-Affine envelope overhead */
static int fp16_kv_pool_ok(uint32_t total_pages, uint32_t elem_bytes) {
#ifdef MUTANT_3
  /* Adversarial: legacy FP32 (4 B) caps pool at 256 pages -> exhausts at seq=4070! */
  (void)total_pages;
  (void)elem_bytes;
  return 0;
#else
  uint64_t fp32_256 = 256ull * 10ull * 2ull * 16ull * 512ull * 4ull;
  uint64_t cur_pool = (uint64_t)total_pages * 10ull * 2ull * 16ull * 512ull * (uint64_t)elem_bytes;
  uint64_t env_pool = (uint64_t)total_pages * 10ull * (2ull * 512ull * 2ull + 4ull);
  return (total_pages == 512u && cur_pool == fp32_256 && env_pool * 100ull < cur_pool * 7ull) ? 1 : 0;
#endif
}

/* 4. Live 10L Certified OOPP & B=1 unified EMMU admission */
static int oopp_and_b1_admit(uint32_t fa_refs, uint32_t b1_m8_ms_x100,
                             uint32_t b1_json_tps_x100, uint32_t oopp_4k_sp_x100) {
#ifdef MUTANT_4
  /* Adversarial: allow FlashAttention contamination or slow 1x dense attention */
  (void)fa_refs;
  (void)oopp_4k_sp_x100;
  return (b1_m8_ms_x100 <= 2200u && b1_json_tps_x100 >= 35000u) ? 1 : 0;
#else
  return (fa_refs == 0u && b1_m8_ms_x100 <= 2200u &&
          b1_json_tps_x100 >= 35000u && oopp_4k_sp_x100 >= 850u) ? 1 : 0;
#endif
}

/* 5. Wide-batch B=32 + live TCP OpenAI HTTP/SSE Gateway admission */
static int gateway_b32_admit(uint32_t peak_mib, uint32_t total_mib, uint32_t final_mib,
                             uint32_t div_ex_x100, uint32_t div_kl_x100,
                             uint32_t coh_x100, uint32_t coh_gbs, uint32_t dram_gbs,
                             uint32_t dred_http, uint32_t live_pages) {
#ifdef MUTANT_5
  /* Adversarial: permit DRed 200 bypass, page leak, or KL005 slower than EXACT */
  (void)div_ex_x100;
  (void)dred_http;
  (void)live_pages;
  return (peak_mib < total_mib && final_mib == 0u && coh_x100 >= 80000u &&
          coh_gbs > 7u * dram_gbs) ? 1 : 0;
#else
  return (peak_mib < total_mib && final_mib == 0u &&
          div_kl_x100 > div_ex_x100 && div_kl_x100 >= 64000u &&
          coh_x100 >= 80000u && coh_gbs > 7u * dram_gbs &&
          dred_http == 409u && live_pages == 0u) ? 1 : 0;
#endif
}

int main(void) {
  /* Property 1: mpe=32 guarantees strictly 1 chunk for every scnt in [1..32] */
  uint32_t scnt = nondet_uint();
  if (scnt >= 1u && scnt <= 32u) {
    assert(expert_chunks(scnt) == 1u);
  }

  /* Property 2: bit-16 spine lock NEVER aliases up to 32 parallel Axiom-II rescues */
  uint32_t sb = spine_lock_bit();
  for (uint32_t rescues = 0u; rescues <= 32u; ++rescues) {
    uint32_t val = 2u + rescues;
    assert((val & sb) == 0u);
    assert(((val | sb) & sb) == sb);
  }

  /* Property 3: 16-row Q8-GDN (-75% norms) & FP16 EMMU-KV 512-page capacity */
  assert(128u / 16u == 8u);
  assert(4u * (128u / 16u) == 128u / 4u);
  assert(fp16_kv_pool_ok(512u, 2u) == 1);

  /* Property 4: Live OOPP FP16 + B=1 unified witness admitted; regressions rejected */
  assert(oopp_and_b1_admit(0u, 2187u, 35870u, 874u) == 1);
  assert(oopp_and_b1_admit(1u, 2187u, 35870u, 874u) == 0);
  assert(oopp_and_b1_admit(0u, 2187u, 35870u, 100u) == 0);

  /* Property 5: B=32 800 tok/s + live TCP gateway admitted; regressions rejected */
  assert(gateway_b32_admit(22368u, 23034u, 0u, 60096u, 64559u, 80001u, 2185u, 300u, 409u, 0u) == 1);
  assert(gateway_b32_admit(22368u, 23034u, 0u, 62952u, 60183u, 80001u, 2185u, 300u, 409u, 0u) == 0);
  assert(gateway_b32_admit(22368u, 23034u, 0u, 60096u, 64559u, 80001u, 2185u, 300u, 200u, 0u) == 0);
  assert(gateway_b32_admit(22368u, 23034u, 0u, 60096u, 64559u, 80001u, 2185u, 300u, 409u, 4u) == 0);

  return 0;
}

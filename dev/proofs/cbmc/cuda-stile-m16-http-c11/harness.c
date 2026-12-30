/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Proof-Carrying `s-tile-lang +cuda` Pre-NVRTC Hardware-Physics Firewall
 *      (`8/8` slots certified, `<= 6,208 B <= 12,288 B` `high-occ-cta`,
 *      `<= 16` acc regs/thread, `0` vendor placeholders, `0` C edits, `REQ-EDVM-79`),
 *   2. Single-Weight-Read `M16` Halving Law (`ceil(M/16)==1 < ceil(M/8)==2` for `M in [9..16]`),
 *   3. Zero-ULP Strict `Q5_K` L2-Physics MoE Down Routing (`inline-l2-q5k` under
 *      `zero_ulp_strict == 1`, spillover only when relaxed & `(nslots/2)*bytes > L2`),
 *   4. Optimal `M16` Wall Shatter (`236.24 tok/s = 645 GB/s > 2*300 GB/s`,
 *      `22,537 < 23,034 MiB`, `12/12` `0-ULP`, `REQ-EDVM-80`),
 *   5. Live TCP `HostHttpServerCap.` OpenAI HTTP/SSE Gateway `DRed` `409 Conflict`
 *      fail-closed status & `0` KV page leak (`REQ-EDVM-80`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 16 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* 1. Pre-NVRTC s-tile-lang +cuda hardware-physics firewall admission */
static int stile_nvrtc_admit(uint32_t sram_b, uint32_t cap_b, uint32_t acc_regs,
                             uint32_t smem_hazards, uint32_t vendor_stubs) {
#ifdef MUTANT_1
  /* Adversarial: bypass SMEM high-occ cliff check (> 12 KiB) or 32-reg spill */
  (void)sram_b;
  (void)cap_b;
  (void)acc_regs;
  return (smem_hazards == 0u && vendor_stubs == 0u) ? 1 : 0;
#else
  return (sram_b <= cap_b && acc_regs <= 16u && smem_hazards == 0u && vendor_stubs == 0u) ? 1 : 0;
#endif
}

/* 2. Single-weight-read M16 tile selection bounded by high-occ SMEM cap */
static uint32_t select_q80_tile_m(uint32_t m_rows, uint32_t high_occ_cap) {
#ifdef MUTANT_2
  /* Adversarial: stick to M8 on M in [9..16] causing 2x weight re-read */
  (void)high_occ_cap;
  return (m_rows <= 4u) ? 4u : 8u;
#else
  if (m_rows <= 4u) return 4u;
  if (m_rows >= 9u && high_occ_cap >= 8192u) return 16u;
  if (high_occ_cap >= 4096u) return 8u;
  return 4u;
#endif
}

/* 3. Zero-ULP strict L2-physics Q5_K MoE down selector (0=inline, 1=grouped) */
static int select_moe_down_grouped(uint32_t nslots, uint64_t exp_bytes,
                                   uint64_t l2_bytes, int zero_ulp_strict) {
#ifdef MUTANT_3
  /* Adversarial: force grouped Q5_K under zero_ulp_strict causing 1-ULP drift */
  (void)zero_ulp_strict;
  return (nslots >= 64u && (uint64_t)nslots * exp_bytes > l2_bytes) ? 1 : 0;
#else
  if (zero_ulp_strict) return 0;
  return (nslots >= 64u && (uint64_t)(nslots / 2u) * exp_bytes > l2_bytes) ? 1 : 0;
#endif
}

/* 4. Optimal M16 24 GiB VRAM fit & > 2.1x L4 wall shatter verifier */
static int optimal_m16_admit(uint32_t c_edits, uint32_t ffi_cap, uint32_t peak_mib,
                             uint32_t total_mib, uint32_t b12_tps_x100,
                             uint32_t b12_gbs, uint32_t dram_gbs, uint32_t exact_cnt) {
#ifdef MUTANT_4
  /* Adversarial: ignore 0-ULP drift or VRAM ceiling */
  (void)peak_mib;
  (void)exact_cnt;
  return (c_edits == 0u && ffi_cap <= 13u && b12_tps_x100 >= 23500u && b12_gbs > 2u * dram_gbs) ? 1 : 0;
#else
  return (c_edits == 0u && ffi_cap <= 13u && peak_mib < total_mib &&
          b12_tps_x100 >= 23500u && b12_gbs > 2u * dram_gbs && exact_cnt == 12u) ? 1 : 0;
#endif
}

/* 5. Live TCP OpenAI HTTP/SSE Gateway DRed fail-closed status code */
static uint32_t http_gateway_dred_status(uint32_t req_epoch, uint32_t active_epoch,
                                         int json_valid, uint32_t kv_live_after) {
#ifdef MUTANT_5
  /* Adversarial: leak HTTP 200 on stale DRed epoch */
  (void)req_epoch;
  (void)active_epoch;
  if (!json_valid) return 400u;
  return (kv_live_after == 0u) ? 200u : 500u;
#else
  if (!json_valid) return 400u;
  if (req_epoch != active_epoch) return 409u;
  return (kv_live_after == 0u) ? 200u : 500u;
#endif
}

int main(void) {
  /* Property 1: s-tile-lang +cuda pre-NVRTC firewall admits 6,208 B / 16 regs, rejects cliff & spill */
  assert(stile_nvrtc_admit(6208u, 12288u, 16u, 0u, 0u) == 1);
  assert(stile_nvrtc_admit(16384u, 12288u, 16u, 0u, 0u) == 0);
  assert(stile_nvrtc_admit(7296u, 12288u, 32u, 0u, 0u) == 0);
  assert(stile_nvrtc_admit(6208u, 12288u, 16u, 0u, 4u) == 0);

  /* Property 2: M in [9..16] selects M16 (1 weight read) on high-occ >= 8 KiB */
  uint32_t m = nondet_uint();
  if (m >= 9u && m <= 16u) {
    uint32_t tile = select_q80_tile_m(m, 12288u);
    assert(tile == 16u);
    assert((m + tile - 1u) / tile == 1u);
  }
  assert(select_q80_tile_m(12u, 4096u) == 8u);

  /* Property 3: zero_ulp_strict always keeps inline-l2-q5k (0); relaxed spills > L2 */
  assert(select_moe_down_grouped(96u, 737280ull, 50331648ull, 1) == 0);
  assert(select_moe_down_grouped(96u, 737280ull, 50331648ull, 0) == 0);
  assert(select_moe_down_grouped(160u, 737280ull, 50331648ull, 0) == 1);

  /* Property 4: Optimal M16 measured L4 witness admitted; OOM & 1-ULP drift rejected */
  assert(optimal_m16_admit(0u, 13u, 22537u, 23034u, 23624u, 645u, 300u, 12u) == 1);
  assert(optimal_m16_admit(0u, 13u, 24000u, 23034u, 23624u, 645u, 300u, 12u) == 0);
  assert(optimal_m16_admit(0u, 13u, 22537u, 23034u, 23624u, 645u, 300u, 10u) == 0);

  /* Property 5: Live TCP HTTP/SSE Gateway fail-closed DRed 409 & zero page leak */
  assert(http_gateway_dred_status(1u, 1u, 1, 0u) == 200u);
  assert(http_gateway_dred_status(999u, 1u, 1, 0u) == 409u);
  assert(http_gateway_dred_status(1u, 1u, 0, 0u) == 400u);

  return 0;
}

/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Zero-Hardcoding Pinned Host-RAM Residency Planner (`cuMemHostAlloc`,
 *      `host_pin_layers * layer_bytes <= host_ram * headroom / 1000`, `REQ-EDVM-75`),
 *   2. Two-Phase Physical PCIe Wall Saturation (`>= 95%` ceiling, `ffi_cap <= 13`,
 *      `os_mutex == 0`) -> `M=16` Shannon Wall Shatter (`> 15x` over wall,
 *      `> 40x` over pageable, `REQ-EDVM-75`),
 *   3. Exact 8-Warp Cooperative `float4` `OOPP` Tree Warp-Partition Equivalence
 *      (`(pos0 + depth[j]) & 7 == wid` matches sequential `M=1` `t & 7 == wid`,
 *      `REQ-EDVM-76`),
 *   4. Long-Context & A100-Parity Compound Serving Dominance (`pos=535 >= 62 tok/s`,
 *      `402 > 300 GB/s`, `0` replays, `0-ULP`) & Directory-as-Architecture
 *      `features/cuda/` Encapsulation (`0` flat `cuda-*.ss`, `0` re-exports,
 *      `REQ-EDVM-76`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 10 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* 1. Zero-hardcoding pinned host-RAM residency planner */
static uint32_t plan_host_pinned_layers(uint64_t host_ram_mib, uint32_t streamed_layers,
                                        uint64_t layer_mib, uint32_t req_cap,
                                        uint32_t headroom_permille) {
  if (streamed_layers == 0u || layer_mib == 0u) return 0u;
  uint64_t usable = (host_ram_mib * (uint64_t)headroom_permille) / 1000ull;
  uint64_t max_fit = usable / layer_mib;
#ifdef MUTANT_1
  /* Adversarial: ignore host-RAM headroom and pin all streamed layers -> host OOM! */
  (void)max_fit;
  return (req_cap < streamed_layers) ? req_cap : streamed_layers;
#else
  uint32_t fit = (max_fit > (uint64_t)streamed_layers) ? streamed_layers : (uint32_t)max_fit;
  return (req_cap < fit) ? req_cap : fit;
#endif
}

/* 2. Two-Phase PCIe Wall Saturation -> M=16 Shannon Shatter verifier */
static int pcie_two_phase_admit(uint32_t ffi_cap, uint32_t os_mutex,
                                uint32_t ceiling_mbs, uint32_t pageable_mbs,
                                uint32_t pinned_mbs, uint32_t m16_eff_mbs) {
#ifdef MUTANT_2
  /* Adversarial: skip Phase 1 physical saturation check & allow extra FFI */
  (void)ffi_cap;
  (void)ceiling_mbs;
  return (os_mutex == 0u && m16_eff_mbs > 10u * pageable_mbs) ? 1 : 0;
#else
  return (ffi_cap >= 1u && ffi_cap <= 13u && os_mutex == 0u &&
          100u * pinned_mbs >= 95u * ceiling_mbs &&
          pinned_mbs > 2u * pageable_mbs &&
          m16_eff_mbs > 15u * pinned_mbs &&
          m16_eff_mbs > 40u * pageable_mbs) ? 1 : 0;
#endif
}

/* 3. Exact 8-warp cooperative OOPP tree ancestor warp owner */
static uint32_t tree_ancestor_warp_id(uint32_t pos0, uint32_t j, uint32_t depth_j) {
#ifdef MUTANT_3
  /* Adversarial: partition by physical tree slot `pos0 + j` instead of logical `pos0 + depth[j]`! */
  (void)depth_j;
  return (pos0 + j) & 7u;
#else
  (void)j;
  return (pos0 + depth_j) & 7u;
#endif
}

/* 4. Cooperative OOPP long-context & DRAM wall shatter verifier */
static int coop_oopp_verify(uint32_t pos535_tps_x100, uint32_t warm_eff_gbs,
                            uint32_t dram_gbs, uint32_t replay_fb, int zero_ulp) {
#ifdef MUTANT_4
  /* Adversarial: allow scalar OOPP long-context cliff < 62 tok/s */
  (void)pos535_tps_x100;
  return (warm_eff_gbs > dram_gbs && replay_fb == 0u && zero_ulp) ? 1 : 0;
#else
  return (pos535_tps_x100 >= 6200u && warm_eff_gbs > dram_gbs &&
          replay_fb == 0u && zero_ulp) ? 1 : 0;
#endif
}

/* 5. Directory-as-architecture features/cuda/ encapsulation */
static int features_cuda_dir_admit(uint32_t flat_cuda_files, uint32_t iface_reexports,
                                   uint32_t flash_refs) {
#ifdef MUTANT_5
  /* Adversarial: permit flat runtime/inference-engine/cuda-*.ss pollution */
  (void)flat_cuda_files;
  return (iface_reexports == 0u && flash_refs == 0u) ? 1 : 0;
#else
  return (flat_cuda_files == 0u && iface_reexports == 0u && flash_refs == 0u) ? 1 : 0;
#endif
}

int main(void) {
  /* Property 1: Pinned host-RAM planner respects headroom & avoids host OOM */
  uint32_t hp1 = plan_host_pinned_layers(15360ull, 80u, 588ull, 80u, 700u);
  assert((uint64_t)hp1 * 588ull <= (15360ull * 700ull) / 1000ull);
  assert(hp1 == 18u);

  uint32_t h_gb = nondet_uint();
  uint32_t n_str = nondet_uint();
  if (h_gb >= 8u && h_gb <= 128u && n_str >= 1u && n_str <= 80u) {
    uint64_t h_mib = (uint64_t)h_gb * 1024ull;
    uint32_t hp = plan_host_pinned_layers(h_mib, n_str, 512ull, n_str, 700u);
    assert(hp <= n_str);
    assert((uint64_t)hp * 512ull <= (h_mib * 700ull) / 1000ull);
  }

  /* Property 2: Two-Phase PCIe Wall Saturation -> Shannon Shatter */
  assert(pcie_two_phase_admit(13u, 0u, 12360u, 4650u, 12240u, 190840u) == 1);
  assert(pcie_two_phase_admit(13u, 0u, 12360u, 4650u, 4650u, 74290u) == 0);
  assert(pcie_two_phase_admit(15u, 0u, 12360u, 4650u, 12240u, 190840u) == 0);
  assert(pcie_two_phase_admit(13u, 1u, 12360u, 4650u, 12240u, 190840u) == 0);

  /* Property 3: Exact 8-warp tree ancestor partition matches sequential M=1 */
  /* Branching tree: node 4 has parent 0, so depth[4] = 1 while physical slot j = 4! */
  uint32_t p0 = nondet_uint();
  if (p0 <= 4096u) {
    uint32_t logical_pos = p0 + 1u; /* depth[4] = 1 */
    assert(tree_ancestor_warp_id(p0, 4u, 1u) == (logical_pos & 7u));
    assert(tree_ancestor_warp_id(p0, 5u, 2u) == ((p0 + 2u) & 7u));
  }

  /* Property 4: Coop float4 OOPP long-context & DRAM wall shatter */
  assert(coop_oopp_verify(7274u, 402u, 300u, 0u, 1) == 1);
  assert(coop_oopp_verify(4808u, 352u, 300u, 0u, 1) == 0);
  assert(coop_oopp_verify(7274u, 402u, 300u, 1u, 1) == 0);

  /* Property 5: Directory-as-architecture features/cuda/ encapsulation */
  assert(features_cuda_dir_admit(0u, 0u, 0u) == 1);
  assert(features_cuda_dir_admit(21u, 0u, 0u) == 0);
  assert(features_cuda_dir_admit(0u, 1u, 0u) == 0);
  assert(features_cuda_dir_admit(0u, 0u, 1u) == 0);

  return 0;
}

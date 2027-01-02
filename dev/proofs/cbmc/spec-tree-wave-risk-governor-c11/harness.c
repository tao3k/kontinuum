/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+spec-tree-wave-lowering`) `256B` (`32 x uint64_t`)
 *      GF(2) `rotl60`-sealed persistent multi-branch speculative tree wavefront frame
 *      (`REQ-EDVM-53`: topological parent-before-child ordering, pre-emission `DRed`
 *      pruning, `0B` inter-stage HBM spill, SRAM headroom, 1-bit tamper rejection),
 *   2. `Router.spec-forest-risk-governor` Conformal Risk-Ledger Conservation &
 *      Multi-Tenant Isolation (`REQ-EDVM-54`: `admitted + remaining == tau_cert`,
 *      exact `0`-risk deterministic fallback, zero cross-tenant branch leakage).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

static uint64_t stw_rotl60_mix(uint64_t acc, uint64_t word, uint32_t idx) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint32_t k = 1u + (idx % 17u);
  uint64_t v = acc & mask60;
  uint64_t rot = ((v << k) | (v >> (60u - k))) & mask60;
  uint64_t cst = ((uint64_t)(idx + 5u) * 2654435761ULL) & mask60;
  return (rot ^ (word & mask60) ^ cst) & mask60;
}

static uint64_t compute_stw_seal(const uint64_t d[32]) {
  uint64_t acc = 0x05354574C4F5745ULL;
  /* 4 iterations x 8 words = d[0..30], exact 31-word GF(2) rotl60 seal within unwind 8 */
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    acc = stw_rotl60_mix(acc, d[b + 0u], b + 0u);
    acc = stw_rotl60_mix(acc, d[b + 1u], b + 1u);
    acc = stw_rotl60_mix(acc, d[b + 2u], b + 2u);
    acc = stw_rotl60_mix(acc, d[b + 3u], b + 3u);
    acc = stw_rotl60_mix(acc, d[b + 4u], b + 4u);
    acc = stw_rotl60_mix(acc, d[b + 5u], b + 5u);
    acc = stw_rotl60_mix(acc, d[b + 6u], b + 6u);
    if (b + 7u < 31u) {
      acc = stw_rotl60_mix(acc, d[b + 7u], b + 7u);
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

static int admit_spec_tree_frame(const uint64_t d[32], uint32_t expected_dom,
                                 uint32_t cur_ring_ep, uint32_t min_dred_ep,
                                 uint32_t min_headroom) {
  if (d[0] != 0x5354574CULL) return 0;
  if (d[3] != (uint64_t)expected_dom) return 0;
  if (d[4] != (uint64_t)cur_ring_ep) return 0;
  if (d[5] < (uint64_t)min_dred_ep) return 0;
  if (d[7] == 0ULL) return 0;
#ifdef MUTANT_1
  /* Adversarial: allow DRed-refuted branch wave emission */
#else
  if (d[9] != 0ULL) return 0;
#endif
#ifdef MUTANT_2
  /* Adversarial: ignore topological parent-after-child violations */
#else
  if (d[10] != 0ULL) return 0;
#endif
  if (d[11] != 0ULL) return 0;
  if (d[12] + (uint64_t)min_headroom > d[13]) return 0;
#ifdef MUTANT_3
  /* Adversarial: skip GF(2) rotl60 descriptor integrity seal */
  return 1;
#else
  return (d[31] == compute_stw_seal(d)) ? 1 : 0;
#endif
}

typedef struct {
  uint32_t tau_cert;
  uint32_t admitted_risk;
  uint32_t remaining_risk;
  uint32_t exact_fallbacks;
} RiskLedger;

static void risk_ledger_step(RiskLedger *rl, int is_refuted, uint32_t branch_risk) {
  if (is_refuted) return;
#ifdef MUTANT_4
  /* Adversarial: allow risk budget overdraft without exact 0-risk fallback */
  rl->admitted_risk += branch_risk;
  rl->remaining_risk = (rl->remaining_risk >= branch_risk) ? (rl->remaining_risk - branch_risk) : 0u;
#else
  if (branch_risk <= rl->remaining_risk) {
    rl->admitted_risk += branch_risk;
    rl->remaining_risk -= branch_risk;
  } else {
    rl->exact_fallbacks += 1u;
  }
#endif
}

static int admit_tenant_branch(uint32_t req_tenant, uint32_t target_tenant,
                               uint32_t req_dom, uint32_t target_dom) {
#ifdef MUTANT_5
  /* Adversarial: leak cross-tenant branch into shared speculative wave */
  (void)req_tenant; (void)target_tenant; (void)req_dom; (void)target_dom;
  return 1;
#else
  return (req_tenant == target_tenant && req_dom == target_dom) ? 1 : 0;
#endif
}

int main(void) {
  uint64_t frame[32];
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    frame[b + 0u] = 0ULL; frame[b + 1u] = 0ULL; frame[b + 2u] = 0ULL; frame[b + 3u] = 0ULL;
    frame[b + 4u] = 0ULL; frame[b + 5u] = 0ULL; frame[b + 6u] = 0ULL; frame[b + 7u] = 0ULL;
  }
  frame[0]  = 0x5354574CULL; /* 'STWL' */
  frame[1]  = 1ULL;          /* Metal */
  frame[2]  = 1ULL;          /* asymmetric-vector-or-amx */
  frame[3]  = 1ULL;          /* wave_domain */
  frame[4]  = 3ULL;          /* ring_epoch */
  frame[5]  = 5ULL;          /* dred_epoch */
  frame[6]  = 6ULL;          /* total_branches */
  frame[7]  = 4ULL;          /* emitted_branches */
  frame[8]  = 2ULL;          /* pruned_refuted_branches */
  frame[9]  = 0ULL;          /* refuted_branch_waves_emitted == 0 */
  frame[10] = 0ULL;          /* topo_order_violations == 0 */
  frame[11] = 0ULL;          /* interstage_hbm_spill_bytes == 0 */
  frame[12] = 40960ULL;      /* required_sram */
  frame[13] = 262144ULL;     /* hardware_sram_cap */
  frame[16] = 86016ULL;      /* shared_wave_dram_bytes */
  frame[17] = 581632ULL;     /* unshared_branch_dram_bytes */
  frame[18] = 1ULL;          /* zero_ulp_lse_certified */
  frame[31] = compute_stw_seal(frame);

  /* 1. Positive admission */
  assert(admit_spec_tree_frame(frame, 1u, 3u, 5u, 4096u) == 1);
  assert(frame[16] < frame[17]);

  /* 2. Refuted branch emission must fail closed (kills MUTANT_1) */
  uint64_t bad_ref[32];
  copy_frame32(bad_ref, frame);
  bad_ref[9] = 1ULL;
  bad_ref[31] = compute_stw_seal(bad_ref);
  assert(admit_spec_tree_frame(bad_ref, 1u, 3u, 5u, 4096u) == 0);

  /* 3. Topological violation must fail closed (kills MUTANT_2) */
  uint64_t bad_topo[32];
  copy_frame32(bad_topo, frame);
  bad_topo[10] = 1ULL;
  bad_topo[31] = compute_stw_seal(bad_topo);
  assert(admit_spec_tree_frame(bad_topo, 1u, 3u, 5u, 4096u) == 0);

  /* 4. 1-bit descriptor tamper must fail closed (kills MUTANT_3) */
  uint64_t tampered[32];
  copy_frame32(tampered, frame);
  tampered[7] ^= 1ULL;
  assert(admit_spec_tree_frame(tampered, 1u, 3u, 5u, 4096u) == 0);

  /* 5. Conformal risk-ledger conservation & exact 0-risk fallback (kills MUTANT_4) */
  uint32_t r0 = nondet_uint() % 50u;
  uint32_t r1 = nondet_uint() % 60u;
  uint32_t r2 = 40u + (nondet_uint() % 80u);
  RiskLedger rl = { 105u, 0u, 105u, 0u };
  risk_ledger_step(&rl, 0, r0);
  risk_ledger_step(&rl, 1, 99u); /* DRed-refuted branch spends 0 risk */
  risk_ledger_step(&rl, 0, r1);
  risk_ledger_step(&rl, 0, r2);
  assert(rl.admitted_risk + rl.remaining_risk == rl.tau_cert);
  assert(rl.admitted_risk <= rl.tau_cert);

  /* 6. Multi-tenant cryptographic isolation (kills MUTANT_5) */
  uint32_t rogue_tenant = 2u + (nondet_uint() % 16u);
  assert(admit_tenant_branch(1u, 1u, 1u, 1u) == 1);
  assert(admit_tenant_branch(rogue_tenant, 1u, 1u, 1u) == 0);
  assert(admit_tenant_branch(1u, 1u, 99u, 1u) == 0);

  return 0;
}

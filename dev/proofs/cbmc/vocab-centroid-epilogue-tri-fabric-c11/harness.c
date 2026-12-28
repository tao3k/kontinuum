/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+vocab-centroid-epilogue`) `256B` (`32 x uint64_t`) GF(2)
 *      `rotl60` Sealed Outward-Rounded Cauchy-Schwarz Persistent `LM-Head` Tile Epilogue
 *      (`REQ-EDVM-49`: `0-ULP` rare cold winner preservation, outward rounding guard
 *      certification `>= 100 ppm`, tamper & stale ring-epoch fail-closed rejection),
 *   2. `Router.epistemic-fabric-scheduler` Multi-Host Apple `TB5` (`<= 10` UC QP idempotent
 *      overflow deflection) / Linux `RoCEv2` / Ascend `HIXL` Dual-Track Epistemic Scheduler
 *      (`REQ-EDVM-50`: `tb5_active_qps <= 10`, QP conservation, `[-2*eps_hw, 2*eps_hw]`
 *      honest cross-silicon zero false slashing, Byzantine slashing & tenant/epoch fence).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

static uint64_t rotl60_mix_word(uint64_t acc, uint64_t word, uint32_t idx) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint64_t rot = ((acc << 7u) | (acc >> 53u)) & mask60;
  uint64_t cst = ((uint64_t)(idx + 1u) * 0x9E3779B1ULL) & mask60;
  return (rot ^ (word & mask60) ^ cst) & mask60;
}

static uint64_t compute_rotl60_seal(const uint64_t words[32]) {
  uint64_t acc = 0x0CBF29CE4842223ULL;
  /* 4 iterations x 8 words = words[0..30], exact 31-word GF(2) rotl60 seal within unwind 8 */
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    acc = rotl60_mix_word(acc, words[b + 0u], b + 0u);
    acc = rotl60_mix_word(acc, words[b + 1u], b + 1u);
    acc = rotl60_mix_word(acc, words[b + 2u], b + 2u);
    acc = rotl60_mix_word(acc, words[b + 3u], b + 3u);
    acc = rotl60_mix_word(acc, words[b + 4u], b + 4u);
    acc = rotl60_mix_word(acc, words[b + 5u], b + 5u);
    acc = rotl60_mix_word(acc, words[b + 6u], b + 6u);
    if (b + 7u < 31u) {
      acc = rotl60_mix_word(acc, words[b + 7u], b + 7u);
    }
  }
  return (acc == 0ULL) ? 1ULL : acc;
}

static void copy_desc32(uint64_t dst[32], const uint64_t src[32]) {
  for (uint32_t g = 0u; g < 4u; ++g) {
    uint32_t b = g * 8u;
    dst[b + 0u] = src[b + 0u]; dst[b + 1u] = src[b + 1u];
    dst[b + 2u] = src[b + 2u]; dst[b + 3u] = src[b + 3u];
    dst[b + 4u] = src[b + 4u]; dst[b + 5u] = src[b + 5u];
    dst[b + 6u] = src[b + 6u]; dst[b + 7u] = src[b + 7u];
  }
}

static int outward_prunes_cluster(uint32_t best_hot, uint32_t centroid_score,
                                  uint32_t radius_norm, uint32_t outward_guard) {
#ifdef MUTANT_1
  (void)outward_guard;
  return (centroid_score + radius_norm < best_hot) ? 1 : 0;
#else
  return (centroid_score + radius_norm + outward_guard < best_hot) ? 1 : 0;
#endif
}

static int verify_vce_descriptor(const uint64_t d[32], uint32_t cur_ring_ep,
                                 uint32_t expected_dom, uint32_t min_ppm) {
#ifdef MUTANT_2
  (void)min_ppm;
  if ((uint32_t)(d[1] & 0xFFFFULL) != cur_ring_ep) return 0;
  return (d[2] == (uint64_t)expected_dom) ? 1 : 0;
#else
  if ((uint32_t)(d[1] & 0xFFFFULL) != cur_ring_ep) return 0;
  if (((d[1] >> 32u) & 1ULL) != 1ULL) return 0;
  if (d[2] != (uint64_t)expected_dom) return 0;
  if (d[15] < (uint64_t)min_ppm) return 0;
  return (d[31] == compute_rotl60_seal(d)) ? 1 : 0;
#endif
}

static void schedule_tb5_qps(uint32_t req_qps, uint32_t *active_out, uint32_t *deflected_out) {
  const uint32_t cap = 10u;
#ifdef MUTANT_3
  (void)cap;
  *active_out = req_qps;
  *deflected_out = 0u;
#else
  uint32_t take = (req_qps <= cap) ? req_qps : cap;
  *active_out = take;
  *deflected_out = req_qps - take;
#endif
}

static int classify_peer(int same_tenant, uint32_t peer_ep, uint32_t min_ep,
                         int mac_ok, int equivocating, uint32_t margin_diff,
                         uint32_t eps_hw) {
#ifdef MUTANT_4
  (void)eps_hw;
  if (!same_tenant || peer_ep < min_ep) return 3;
  if (!mac_ok || equivocating || margin_diff > 0u) return 0;
  return 2;
#elif defined(MUTANT_5)
  (void)same_tenant;
  (void)mac_ok;
  if (peer_ep < min_ep) return 3;
  if (equivocating) return 0;
  if (margin_diff == 0u) return 2;
  return (margin_diff <= 2u * eps_hw) ? 1 : 0;
#else
  if (!same_tenant || peer_ep < min_ep) return 3;
  if (!mac_ok || equivocating) return 0;
  if (margin_diff == 0u) return 2;
  return (margin_diff <= 2u * eps_hw) ? 1 : 0;
#endif
}

int main(void) {
  /* 1. Outward Cauchy-Schwarz 0-ULP preservation on rare cold winner */
  uint32_t best_hot = nondet_uint();
  uint32_t cs = nondet_uint();
  uint32_t rn = nondet_uint();
  uint32_t guard = nondet_uint();
  uint32_t true_cold = nondet_uint();
  __CPROVER_assume(best_hot <= 100000u && cs <= 100000u && rn <= 100000u && guard <= 1000u);
  __CPROVER_assume(true_cold <= cs + rn + guard);
  if (true_cold >= best_hot) {
    assert(outward_prunes_cluster(best_hot, cs, rn, guard) == 0);
  }

  /* 2. 256B GF(2) rotl60 descriptor verification + tamper fail-closed */
  uint64_t desc[32] = {0};
  uint32_t ring_ep = 7u;
  uint32_t dom = 401u;
  desc[0] = (0x56434550ULL << 32u) | 1ULL;
  desc[1] = (uint64_t)ring_ep | (1ULL << 32u);
  desc[2] = (uint64_t)dom;
  desc[11] = (uint64_t)(nondet_uint() & 255u);
  desc[15] = 100ULL;
  desc[31] = compute_rotl60_seal(desc);
  assert(verify_vce_descriptor(desc, ring_ep, dom, 100u) == 1);

  uint64_t tampered[32];
  copy_desc32(tampered, desc);
  tampered[11] ^= 1ULL;
  assert(verify_vce_descriptor(tampered, ring_ep, dom, 100u) == 0);

  uint64_t uncert[32];
  copy_desc32(uncert, desc);
  uncert[1] &= ~(1ULL << 32u);
  uncert[31] = compute_rotl60_seal(uncert);
  assert(verify_vce_descriptor(uncert, ring_ep, dom, 100u) == 0);

  /* 3. Apple TB5 <= 10 UC QP cap + exact QP conservation */
  uint32_t req_qps = nondet_uint();
  __CPROVER_assume(req_qps >= 1u && req_qps <= 32u);
  uint32_t active_qps = 0u, deflected_qps = 0u;
  schedule_tb5_qps(req_qps, &active_qps, &deflected_qps);
  assert(active_qps <= 10u);
  assert(active_qps + deflected_qps == req_qps);

  /* 4. Honest cross-silicon [-2*eps_hw, 2*eps_hw] zero false slashing & Byzantine/tenant fence */
  uint32_t eps_hw = 15u;
  uint32_t mdiff = nondet_uint();
  __CPROVER_assume(mdiff >= 1u && mdiff <= 2u * eps_hw);
  assert(classify_peer(1, 5u, 5u, 1, 0, mdiff, eps_hw) == 1);
  assert(classify_peer(1, 5u, 5u, 0, 0, 0u, eps_hw) == 0);
  assert(classify_peer(0, 5u, 5u, 1, 0, 0u, eps_hw) == 3);
  return 0;
}

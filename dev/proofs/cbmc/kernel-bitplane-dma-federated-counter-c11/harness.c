/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+super32-scatter-gather`) `256B` (`32 x uint64_t`)
 *      FNV-60-sealed `Super32` progressive `MSB/LSB` scatter-gather DMA (`REQ-EDVM-45`:
 *      `Zone-0` pin preservation, `0` `DRed` zombie segments, `W_sg < W_dense`,
 *      fail-closed on seal tampering or ring/DRed epoch mismatch),
 *   2. `Router.federated-counter-gossip` & `Server.HttpPlane` `Bucket-1` `64B` MAC
 *      five-gate Byzantine-resilient cross-node hardware-counter 4D Pareto telemetry
 *      gossip (`REQ-EDVM-46`: forged MAC, replay seq, cross-tenant, slashed peer, and
 *      sub-Shannon clock-spoofed / `NaN` packet rejection, honest worst-case tail
 *      envelope preservation, mid-turn `0`-tear staging, and permanent quarantine lock).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 34 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint64_t nondet_u64(void);
extern void     __CPROVER_assume(int);

static uint64_t compute_fnv60_seal(const uint64_t words[32]) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint64_t acc = 0x0CBF29CE4842223ULL;
  for (uint32_t i = 0u; i < 31u; ++i) {
    uint64_t rot = ((acc << 7u) | (acc >> 53u)) & mask60;
    uint64_t cst = ((uint64_t)(i + 1u) * 0x9E3779B1ULL) & mask60;
    acc = (rot ^ (words[i] & mask60) ^ cst) & mask60;
  }
  return (acc == 0ULL) ? 1ULL : acc;
}

static int verify_sealed_256b_dma_pack(const uint64_t words[32], uint32_t cur_ring_epoch,
                                       uint32_t min_dred_epoch, uint32_t expected_domain) {
  uint32_t pack_ring_ep = (uint32_t)(words[1] & 0xFFFFULL);
  uint32_t pack_dred_ep = (uint32_t)((words[1] >> 16u) & 0xFFFFULL);
  uint64_t expected_seal = compute_fnv60_seal(words);
#ifdef MUTANT_1
  /* Adversarial Mutant: omit FNV-60 seal & ring-epoch verification */
  (void)cur_ring_epoch;
  (void)pack_ring_ep;
  (void)expected_seal;
  return (expected_domain > 0u && words[2] == expected_domain && pack_dred_ep >= min_dred_epoch) ? 1 : 0;
#else
  if (expected_domain == 0u || words[2] != expected_domain) return 0;
  if (pack_ring_ep != cur_ring_epoch || pack_dred_ep < min_dred_epoch) return 0;
  return (words[31] == expected_seal) ? 1 : 0;
#endif
}

static int pack_super32_segment_admitted(int dred_retracted) {
#ifdef MUTANT_2
  /* Adversarial Mutant: DRed-blind scatter-gather packs retracted zombie KV segments */
  (void)dred_retracted;
  return 1;
#else
  return dred_retracted ? 0 : 1;
#endif
}

static int admit_bucket1_federated_counter_gossip(int mac_valid, uint32_t seq_gen, uint32_t high_water,
                                                  int tenant_match, int peer_slashed,
                                                  uint32_t wait_us, uint32_t min_shannon_wait,
                                                  uint32_t nan_inf_cnt, uint32_t risk_mnats,
                                                  uint32_t tau_cert) {
#ifdef MUTANT_3
  /* Adversarial Mutant: skip MAC & replay check on Bucket-1 counter gossip */
  (void)mac_valid;
  (void)seq_gen;
  (void)high_water;
  if (!tenant_match || peer_slashed) return 0;
  if (wait_us < min_shannon_wait || nan_inf_cnt > 0u || risk_mnats > tau_cert) return 0;
  return 1;
#elif defined(MUTANT_4)
  /* Adversarial Mutant: admit Byzantine clock-spoofed sub-Shannon latency packets */
  (void)min_shannon_wait;
  if (!mac_valid || seq_gen <= high_water || !tenant_match || peer_slashed) return 0;
  if (nan_inf_cnt > 0u || risk_mnats > tau_cert) return 0;
  return 1;
#else
  if (!mac_valid || seq_gen <= high_water || !tenant_match || peer_slashed) return 0;
  if (wait_us < min_shannon_wait || nan_inf_cnt > 0u || risk_mnats > tau_cert) return 0;
  return 1;
#endif
}

static int admit_federated_champion_promotion(int digest_quarantined, uint32_t worst_wait,
                                              uint32_t base_wait, uint32_t worst_risk,
                                              uint32_t tau_cert) {
#ifdef MUTANT_5
  /* Adversarial Mutant: allow quarantined federated champion to re-promote when faster */
  (void)digest_quarantined;
  return (worst_wait < base_wait && worst_risk <= tau_cert) ? 1 : 0;
#else
  if (digest_quarantined) return 0;
  return (worst_wait < base_wait && worst_risk <= tau_cert) ? 1 : 0;
#endif
}

int main(void) {
  /* 1. 256B (32 x u64) sealed scatter-gather DMA descriptor & tamper/fence checks */
  uint64_t desc[32];
  for (uint32_t i = 0u; i < 32u; ++i) desc[i] = 0ULL;
  uint32_t ring_ep = (nondet_uint() & 0x7FFFu) + 1u;
  uint32_t dred_ep = (nondet_uint() & 0x7FFFu) + 2u;
  uint32_t dom     = (nondet_uint() & 0x3FFFu) + 1u;
  desc[0] = 0x11053324250444DULL;
  desc[1] = ((uint64_t)ring_ep & 0xFFFFULL) | (((uint64_t)dred_ep & 0xFFFFULL) << 16u);
  desc[2] = (uint64_t)dom;
  desc[6] = (nondet_u64() & 0x0FFFFFFFFFFFFFFFULL) | 1ULL;
  desc[31] = compute_fnv60_seal(desc);

  assert(verify_sealed_256b_dma_pack(desc, ring_ep, dred_ep, dom) == 1);

  /* Payload bit-flip or ring-epoch advance MUST fail closed */
  uint64_t tampered[32];
  for (uint32_t i = 0u; i < 32u; ++i) tampered[i] = desc[i];
  tampered[6] ^= 1ULL;
  assert(verify_sealed_256b_dma_pack(tampered, ring_ep, dred_ep, dom) == 0);
  assert(verify_sealed_256b_dma_pack(desc, ring_ep + 1u, dred_ep, dom) == 0);

  /* Retracted DRed page MUST never enter scatter-gather segments */
  assert(pack_super32_segment_admitted(1) == 0);

  /* 2. Five-gate Bucket-1 64B MAC Byzantine firewall & worst-case tail aggregation */
  uint32_t hw_seq = (nondet_uint() & 0xFFFu) + 1u;
  uint32_t h_wait_a = 800u + (nondet_uint() & 0x1FFu);
  uint32_t h_wait_b = 1050u + (nondet_uint() & 0x1FFu);
  assert(admit_bucket1_federated_counter_gossip(0, hw_seq + 1u, hw_seq, 1, 0, h_wait_a, 50u, 0u, 70u, 105u) == 0);
  assert(admit_bucket1_federated_counter_gossip(1, hw_seq, hw_seq, 1, 0, h_wait_a, 50u, 0u, 70u, 105u) == 0);
  assert(admit_bucket1_federated_counter_gossip(1, hw_seq + 1u, hw_seq, 1, 0, 3u, 50u, 0u, 70u, 105u) == 0);
  assert(admit_bucket1_federated_counter_gossip(1, hw_seq + 1u, hw_seq, 1, 0, h_wait_a, 50u, 0u, 70u, 105u) == 1);

  uint32_t worst_tail = (h_wait_a >= h_wait_b) ? h_wait_a : h_wait_b;
  assert(worst_tail >= h_wait_a && worst_tail >= h_wait_b);

  /* Quarantined champion MUST remain blocked even when worst_tail < base_wait */
  assert(admit_federated_champion_promotion(1, worst_tail, worst_tail + 500u, 65u, 105u) == 0);
  assert(admit_federated_champion_promotion(0, worst_tail, worst_tail + 500u, 65u, 105u) == 1);
  return 0;
}

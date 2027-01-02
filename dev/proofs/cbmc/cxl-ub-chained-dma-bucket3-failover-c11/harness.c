/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Kernel.bitplane-dma` (`+cxl-ub-chained-dma`) Multi-Switch Optical CXL/UnifiedBus
 *      GF(2) `rotl60` Hash-Chained `256B` (`32 x uint64_t`) `Super32` Scatter-Gather DMA
 *      (`REQ-EDVM-47`: `prev_seal_u60 -> next_seal_u60` chain linkage, `Zone-0` local pin
 *      immunity, `BER` degradation local `S0/S1` fallback, stale pool epoch rejection),
 *   2. `Router.disaggregated-failover` & `Server.HttpPlane` `Bucket-3` Ping-Pong Zero-Tear
 *      `SIGKILL` Zero-Re-Prefill Takeover (`REQ-EDVM-48`: inactive slot staging,
 *      `re_prefill_tokens == 0`, `tail_tokens < 16`, monotonic write-ahead causal tombstone
 *      join with `0` resurrection leaks).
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

static uint64_t compute_rotl60_seal(const uint64_t words[32]) {
  const uint64_t mask60 = 0x0FFFFFFFFFFFFFFFULL;
  uint64_t acc = 0x0CBF29CE4842223ULL;
  for (uint32_t i = 0u; i < 31u; ++i) {
    uint64_t rot = ((acc << 7u) | (acc >> 53u)) & mask60;
    uint64_t cst = ((uint64_t)(i + 1u) * 0x9E3779B1ULL) & mask60;
    acc = (rot ^ (words[i] & mask60) ^ cst) & mask60;
  }
  return (acc == 0ULL) ? 1ULL : acc;
}

static int verify_two_hop_optical_chain(const uint64_t hop0[32], const uint64_t hop1[32],
                                        uint64_t genesis_seal, uint32_t cur_ring_ep,
                                        uint32_t min_pool1_ep, uint32_t hop1_pool_ep,
                                        int zone0_on_remote, uint32_t ber_exp_neg,
                                        uint32_t min_ber_exp_neg) {
#ifdef MUTANT_1
  /* Adversarial Mutant: omit prev_seal_u60 chain-link check between hop0 and hop1 */
  (void)genesis_seal;
  if (zone0_on_remote || ber_exp_neg < min_ber_exp_neg || hop1_pool_ep < min_pool1_ep) return 0;
  if ((uint32_t)(hop1[1] & 0xFFFFULL) != cur_ring_ep) return 0;
  return (hop1[31] == compute_rotl60_seal(hop1)) ? 1 : 0;
#elif defined(MUTANT_2)
  /* Adversarial Mutant: allow Zone-0 pinned anchor to migrate to remote optical switch */
  (void)zone0_on_remote;
  if (ber_exp_neg < min_ber_exp_neg || hop1_pool_ep < min_pool1_ep) return 0;
  if ((uint32_t)(hop0[1] & 0xFFFFULL) != cur_ring_ep || (uint32_t)(hop1[1] & 0xFFFFULL) != cur_ring_ep) return 0;
  if (hop0[29] != genesis_seal || hop1[29] != hop0[31]) return 0;
  return (hop0[31] == compute_rotl60_seal(hop0) && hop1[31] == compute_rotl60_seal(hop1)) ? 1 : 0;
#elif defined(MUTANT_3)
  /* Adversarial Mutant: ignore optical link BER degradation and stale remote pool epoch */
  (void)ber_exp_neg;
  (void)min_ber_exp_neg;
  (void)min_pool1_ep;
  (void)hop1_pool_ep;
  if (zone0_on_remote) return 0;
  if (hop0[29] != genesis_seal || hop1[29] != hop0[31]) return 0;
  return (hop0[31] == compute_rotl60_seal(hop0) && hop1[31] == compute_rotl60_seal(hop1)) ? 1 : 0;
#else
  if (zone0_on_remote || ber_exp_neg < min_ber_exp_neg || hop1_pool_ep < min_pool1_ep) return 0;
  if ((uint32_t)(hop0[1] & 0xFFFFULL) != cur_ring_ep || (uint32_t)(hop1[1] & 0xFFFFULL) != cur_ring_ep) return 0;
  if (hop0[29] != genesis_seal || hop1[29] != hop0[31]) return 0;
  return (hop0[31] == compute_rotl60_seal(hop0) && hop1[31] == compute_rotl60_seal(hop1)) ? 1 : 0;
#endif
}

static int admit_bucket3_sigkill_takeover(uint32_t active_slot, uint32_t staged_slot,
                                          int chain_or_fb_ok, uint32_t re_prefill_toks,
                                          uint32_t tail_toks, uint32_t snap_ep,
                                          uint32_t tomb_ep, uint32_t rec_ep,
                                          uint32_t tomb_leaks) {
  uint32_t inactive = (active_slot & 1u) ? 0u : 1u;
  uint32_t eff_min  = (snap_ep >= tomb_ep) ? snap_ep : tomb_ep;
#ifdef MUTANT_4
  /* Adversarial Mutant: allow staging into active slot or tail_toks >= 16 */
  (void)inactive;
  (void)staged_slot;
  (void)tail_toks;
  if (!chain_or_fb_ok || re_prefill_toks != 0u) return 0;
  return (rec_ep >= eff_min && tomb_leaks == 0u) ? 1 : 0;
#elif defined(MUTANT_5)
  /* Adversarial Mutant: skip write-ahead causal tombstone monotonic join check */
  (void)eff_min;
  (void)rec_ep;
  (void)tomb_leaks;
  if (staged_slot != inactive || !chain_or_fb_ok || re_prefill_toks != 0u || tail_toks >= 16u) return 0;
  return 1;
#else
  if (staged_slot != inactive || !chain_or_fb_ok || re_prefill_toks != 0u || tail_toks >= 16u) return 0;
  if (rec_ep < eff_min || tomb_leaks != 0u) return 0;
  return 1;
#endif
}

int main(void) {
  uint64_t h0[32], h1[32], h1_broken[32];
  for (uint32_t i = 0u; i < 32u; ++i) { h0[i] = 0ULL; h1[i] = 0ULL; }

  uint32_t ring_ep = (nondet_uint() & 0x7FFFu) + 1u;
  uint32_t pool_ep = (nondet_uint() & 0x7FFFu) + 5u;
  uint64_t genesis = (nondet_u64() & 0x0FFFFFFFFFFFFFFFULL) | 1ULL;

  h0[1] = (uint64_t)ring_ep;
  h0[6] = (nondet_u64() & 0x0FFFFFFFFFFFFFFFULL) | 1ULL;
  h0[29] = genesis;
  h0[31] = compute_rotl60_seal(h0);

  h1[1] = (uint64_t)ring_ep;
  h1[6] = (nondet_u64() & 0x0FFFFFFFFFFFFFFFULL) | 1ULL;
  h1[29] = h0[31];
  h1[31] = compute_rotl60_seal(h1);

  /* Valid 2-hop optical chain verifies */
  assert(verify_two_hop_optical_chain(h0, h1, genesis, ring_ep, pool_ep, pool_ep, 0, 15u, 12u) == 1);

  /* Broken prev_seal linkage (even if re-sealed independently!) MUST fail closed */
  for (uint32_t i = 0u; i < 32u; ++i) h1_broken[i] = h1[i];
  h1_broken[29] ^= 1ULL;
  h1_broken[31] = compute_rotl60_seal(h1_broken);
  assert(verify_two_hop_optical_chain(h0, h1_broken, genesis, ring_ep, pool_ep, pool_ep, 0, 15u, 12u) == 0);

  /* Remote Zone-0 violation, degraded BER (7 < 12), and stale remote pool epoch MUST fail closed */
  assert(verify_two_hop_optical_chain(h0, h1, genesis, ring_ep, pool_ep, pool_ep, 1, 15u, 12u) == 0);
  assert(verify_two_hop_optical_chain(h0, h1, genesis, ring_ep, pool_ep, pool_ep, 0, 7u, 12u) == 0);
  assert(verify_two_hop_optical_chain(h0, h1, genesis, ring_ep, pool_ep + 1u, pool_ep, 0, 15u, 12u) == 0);

  /* Bucket-3 Ping-Pong SIGKILL zero-re-prefill takeover + write-ahead tombstone monotonicity */
  uint32_t act = nondet_uint() & 1u;
  uint32_t inact = act ^ 1u;
  assert(admit_bucket3_sigkill_takeover(act, inact, 1, 0u, 5u, 3u, 9u, 9u, 0u) == 1);
  assert(admit_bucket3_sigkill_takeover(act, act, 1, 0u, 5u, 3u, 9u, 9u, 0u) == 0);
  assert(admit_bucket3_sigkill_takeover(act, inact, 1, 0u, 16u, 3u, 9u, 9u, 0u) == 0);
  assert(admit_bucket3_sigkill_takeover(act, inact, 1, 0u, 5u, 3u, 9u, 3u, 1u) == 0);
  return 0;
}

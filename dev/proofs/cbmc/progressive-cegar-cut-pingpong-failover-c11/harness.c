/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Router.progressive-cut-failover` (`REQ-EDVM-39`: Cauchy-Schwarz `CEGAR` progressive
 *      `BF16-MSB -> Mantissa-LSB` margin escalation `cegar_winner_flips == 0` and outward-rounded
 *      `VocabQuotient` cold-cluster escape `argmax` soundness),
 *   2. `WEAVE x Server` `Bucket-3` Ping-Pong Quaternary Cut `SIGKILL` Failover (`REQ-EDVM-40`:
 *      inactive-slot Ping-Pong staging `torn_active_reads == 0`, fail-closed `< 16` tail-token &
 *      cross-architecture `E_iso` rejection, and write-ahead session eviction causal tombstone
 *      monotonic epoch join `tombstone_resurrection_leaks == 0`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t  nondet_int(void);
extern void     __CPROVER_assume(int);

/* 1. CEGAR MSB-only certification gate: requires margin > 2 * err_bound */
static int cegar_certify_msb_only(int32_t score_best, int32_t score_runner, int32_t err_bound) {
#ifdef MUTANT_1
  /* Adversarial Mutant: certify MSB-only without 2x Cauchy-Schwarz residual guard */
  (void)err_bound;
  return (score_best > score_runner) ? 1 : 0;
#else
  return ((score_best - score_runner) > (2 * err_bound)) ? 1 : 0;
#endif
}

/* 2. VocabQuotient Maxwell's Demon cold-cluster prune gate */
static int vocab_quotient_prune_cold_cluster(int32_t centroid_dot, int32_t radius_bound,
                                             int32_t win_hot) {
#ifdef MUTANT_2
  /* Adversarial Mutant: prune cold cluster using centroid dot alone, dropping radius bound */
  (void)radius_bound;
  return (centroid_dot < win_hot) ? 1 : 0;
#else
  return ((centroid_dot + radius_bound) < win_hot) ? 1 : 0;
#endif
}

/* 3. Bucket-3 Ping-Pong snapshot writes ONLY into inactive slot `1 - (active & 1)` */
static void snapshot_pingpong_bucket3(uint32_t *slots2, uint32_t *active_slot,
                                      uint32_t *gen, uint32_t new_digest) {
  uint32_t cur = (*active_slot) & 1u;
#ifdef MUTANT_3
  /* Adversarial Mutant: overwrite active slot in place before atomic commit (torn read!) */
  slots2[cur] = new_digest;
#else
  uint32_t nxt = 1u - cur;
  slots2[nxt] = new_digest;
  *active_slot = nxt;
#endif
  *gen += 1u;
}

/* 4. SIGKILL hot-takeover admission gate: MAC valid, isomorphic arch, tail_tokens < 16 */
static int admit_sigkill_takeover(int mac_ok, uint32_t src_arch, uint32_t dst_arch,
                                  uint32_t tail_tokens) {
#ifdef MUTANT_4
  /* Adversarial Mutant: admit stale >= 16 tail-token replay or cross-arch E_iso cut */
  (void)src_arch;
  (void)dst_arch;
  (void)tail_tokens;
  return mac_ok ? 1 : 0;
#else
  if (!mac_ok) return 0;
  if (src_arch != dst_arch) return 0;
  if (tail_tokens >= 16u) return 0;
  return 1;
#endif
}

/* 5. Write-ahead causal tombstone monotonic epoch fence */
static int admit_standby_worker_tombstone_fenced(uint32_t worker_epoch,
                                                 uint32_t cut_epoch,
                                                 uint32_t tombstone_epoch,
                                                 uint32_t *effective_epoch_out) {
#ifdef MUTANT_5
  /* Adversarial Mutant: ignore post-eviction write-ahead tombstone, rolling back to cut_epoch */
  (void)tombstone_epoch;
  *effective_epoch_out = cut_epoch;
  return (worker_epoch >= cut_epoch) ? 1 : 0;
#else
  uint32_t eff = (cut_epoch >= tombstone_epoch) ? cut_epoch : tombstone_epoch;
  *effective_epoch_out = eff;
  return (worker_epoch >= eff) ? 1 : 0;
#endif
}

int main(void) {
  /* 1. CEGAR MSB-only certification guarantees 0 argmax winner flips */
  int32_t s_best   = nondet_int();
  int32_t s_runner = nondet_int();
  int32_t e_bound  = nondet_int();
  int32_t e_best   = nondet_int();
  int32_t e_runner = nondet_int();
  __CPROVER_assume(s_best >= -10000 && s_best <= 10000);
  __CPROVER_assume(s_runner >= -10000 && s_runner < s_best);
  __CPROVER_assume(e_bound >= 1 && e_bound <= 1000);
  __CPROVER_assume(e_best >= -e_bound && e_best <= e_bound);
  __CPROVER_assume(e_runner >= -e_bound && e_runner <= e_bound);
  if (cegar_certify_msb_only(s_best, s_runner, e_bound)) {
    assert((s_best + e_best) > (s_runner + e_runner));
  }

  /* 2. VocabQuotient pruned cold cluster can NEVER contain a strictly higher logit than win_hot */
  int32_t c_dot  = nondet_int();
  int32_t r_bnd  = nondet_int();
  int32_t w_hot  = nondet_int();
  int32_t c_true = nondet_int();
  __CPROVER_assume(c_dot >= -10000 && c_dot <= 10000);
  __CPROVER_assume(r_bnd >= 1 && r_bnd <= 2000);
  __CPROVER_assume(w_hot >= -10000 && w_hot <= 10000);
  __CPROVER_assume(c_true <= (c_dot + r_bnd));
  if (vocab_quotient_prune_cold_cluster(c_dot, r_bnd, w_hot)) {
    assert(c_true < w_hot);
  }

  /* 3. Bucket-3 Ping-Pong staging MUST preserve prior active slot intact (`0` torn reads) */
  uint32_t slots[2] = { 111u, 222u };
  uint32_t act      = nondet_uint() & 1u;
  uint32_t prev_act = act;
  uint32_t prev_dig = slots[prev_act];
  uint32_t gen      = 5u;
  snapshot_pingpong_bucket3(slots, &act, &gen, 999u);
  assert(slots[prev_act] == prev_dig);
  assert(gen == 6u);

  /* 4. SIGKILL hot-takeover MUST fail closed on tail_tokens >= 16 or arch mismatch */
  uint32_t stale_tail = nondet_uint();
  __CPROVER_assume(stale_tail >= 16u && stale_tail <= 1024u);
  assert(admit_sigkill_takeover(1, 101u, 101u, stale_tail) == 0);
  assert(admit_sigkill_takeover(1, 101u, 202u, 4u) == 0);

  /* 5. Write-ahead tombstone fence MUST block zombie workers (`worker_epoch < tombstone_epoch`) */
  uint32_t cut_ep  = nondet_uint();
  uint32_t tomb_ep = nondet_uint();
  uint32_t wrk_ep  = nondet_uint();
  uint32_t eff_ep  = 0u;
  __CPROVER_assume(cut_ep <= 100u);
  __CPROVER_assume(tomb_ep > cut_ep && tomb_ep <= 200u);
  __CPROVER_assume(wrk_ep >= cut_ep && wrk_ep < tomb_ep);
  assert(admit_standby_worker_tombstone_fenced(wrk_ep, cut_ep, tomb_ep, &eff_ep) == 0);
  assert(eff_ep >= tomb_ep);

  return 0;
}

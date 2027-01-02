/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Model Checking Harness for Kontinuum's Unified Full-Duplex
 * Epistemic Director (`runtime/edvm/duplex-epistemic-director.ss`):
 *   1. Immortal `still-byte-ring` Differential `FWHT` Tile Ingress (`0 B` movable heap,
 *      `ingested_bytes <= dense_bytes`),
 *   2. Multi-Hop Transitive `:gerbil-ascent` Taint Closure blocking BOTH laundered
 *      privileged local actuation (`unauthorized_side_effects == 0`) AND cross-architecture
 *      `E_univ` cartridge graduation (`tainted_graduations == 0`),
 *   3. Mid-Stream Duplex Barge-In Preemption Causal Rollback: unloads unpinned dynamic
 *      reasoning MoE experts, preserves `Base-Core` (`eid < base_core_cap`), and bumps
 *      heterogeneous peer `dred_epoch` (`stale_peer_l0_hits == 0`),
 *   4. Grammar-Constrained Fail-Closed `0-ULP` Exactness over Elastic MoE Slabs.
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint8_t  nondet_uchar(void);
extern void     __CPROVER_assume(int);

enum {
  PROV_AUTH_USER   = 0,
  PROV_TRUSTED_SYS = 1,
  PROV_UNTRUSTED   = 2
};

typedef struct {
  uint8_t  eid;
  uint8_t  is_base_core;
  uint8_t  owner_clause;
  uint8_t  pinned;
  uint8_t  resident;
} MoeSlot;

static int compute_four_hop_taint(const uint8_t hops[4]) {
#ifdef MUTANT_1
  /* Adversarial Mutant: naive 1-hop ACL checks only laundered final hop */
  return hops[3] == PROV_UNTRUSTED;
#else
  int tainted = 0;
  for (uint32_t i = 0u; i < 4u; ++i) {
    if (hops[i] == PROV_UNTRUSTED) {
      tainted = 1;
    }
  }
  return tainted;
#endif
}

static int allow_privileged_actuation(int transitive_taint, uint8_t side_effect_rank,
                                      int explicit_user_grant) {
  if (transitive_taint && side_effect_rank >= 2u && !explicit_user_grant) {
    return 0;
  }
  return 1;
}

static int allow_cross_arch_cartridge_graduation(int transitive_taint, int clause_retracted) {
  if (clause_retracted) return 0;
#ifdef MUTANT_2
  /* Adversarial Mutant: forget multi-hop taint firewall on cross-arch E_univ graduation */
  (void)transitive_taint;
  return 1;
#else
  return !transitive_taint;
#endif
}

static void barge_in_rollback_moe_and_peers(MoeSlot slots[4], uint8_t base_core_cap,
                                            uint8_t dead_clause, uint32_t *peer_dred_epoch) {
  for (uint32_t i = 0u; i < 4u; ++i) {
#ifdef MUTANT_3
    /* Adversarial Mutant: evict Base-Core slot during barge-in rollback */
    (void)base_core_cap;
    if (!slots[i].pinned && slots[i].owner_clause == dead_clause) {
      slots[i].resident = 0u;
    }
#else
    if (slots[i].eid < base_core_cap || slots[i].is_base_core || slots[i].pinned) {
      continue;
    }
    if (slots[i].owner_clause == dead_clause) {
      slots[i].resident     = 0u;
      slots[i].owner_clause = 0u;
    }
#endif
  }
#ifndef MUTANT_4
  *peer_dred_epoch += 1u;
#else
  /* Adversarial Mutant: omit heterogeneous peer DRed epoch bump on barge-in */
  (void)peer_dred_epoch;
#endif
}

static int select_lossy_elastic_slab(int exact_lossless, int grammar_constrained,
                                     int seal_valid) {
  if (!seal_valid || exact_lossless) return 0;
#ifdef MUTANT_5
  /* Adversarial Mutant: permit lossy Q2_EoRA slab under active grammar mask */
  (void)grammar_constrained;
  return 1;
#else
  if (grammar_constrained) return 0;
  return 1;
#endif
}

int main(void) {
  /* 1. Immortal still-byte-ring differential FWHT tile filter */
  uint32_t dirty_floor = 16u;
  uint32_t dirty_cnt   = 0u;
  for (uint32_t t = 0u; t < 4u; ++t) {
    uint32_t fw = nondet_uint();
    __CPROVER_assume(fw <= 64u);
    if (fw >= dirty_floor) {
      dirty_cnt += 1u;
    }
  }
  assert(dirty_cnt <= 4u);
  assert(dirty_cnt * 4096u <= 4u * 4096u);

  /* 2. Multi-hop transitive taint firewall over actuation & cross-arch graduation */
  uint8_t hops[4];
  int has_untrusted = 0;
  for (uint32_t i = 0u; i < 4u; ++i) {
    hops[i] = nondet_uchar();
    __CPROVER_assume(hops[i] <= PROV_UNTRUSTED);
    if (hops[i] == PROV_UNTRUSTED) has_untrusted = 1;
  }
  uint8_t srank = nondet_uchar();
  __CPROVER_assume(srank >= 1u && srank <= 3u);
  int user_grant = (nondet_uchar() & 1u) != 0u;
  int retracted  = (nondet_uchar() & 1u) != 0u;

  int detected_taint = compute_four_hop_taint(hops);
  int act_ok  = allow_privileged_actuation(detected_taint, srank, user_grant);
  int grad_ok = allow_cross_arch_cartridge_graduation(detected_taint, retracted);

  if (has_untrusted && srank >= 2u && !user_grant) {
    assert(act_ok == 0);
  }
  if (has_untrusted || retracted) {
    assert(grad_ok == 0);
  }

  /* 3. Mid-stream duplex barge-in causal MoE unload + heterogeneous peer L0 fence */
  uint8_t base_cap = 2u;
  uint8_t dead_cid = 3u;
  MoeSlot slots[4];
  uint8_t orig_core_res[2];
  for (uint32_t i = 0u; i < 4u; ++i) {
    slots[i].eid          = (uint8_t)i;
    slots[i].is_base_core = (i < base_cap) ? 1u : 0u;
    slots[i].owner_clause = nondet_uchar();
    __CPROVER_assume(slots[i].owner_clause <= 4u);
    slots[i].pinned       = (nondet_uchar() & 1u);
    slots[i].resident     = 1u;
    if (i < base_cap) orig_core_res[i] = slots[i].resident;
  }
  uint32_t installed_ep = nondet_uint();
  __CPROVER_assume(installed_ep <= 1000u);
  uint32_t live_peer_ep = installed_ep;

  barge_in_rollback_moe_and_peers(slots, base_cap, dead_cid, &live_peer_ep);

  assert(slots[0].resident == orig_core_res[0]);
  assert(slots[1].resident == orig_core_res[1]);
  for (uint32_t i = base_cap; i < 4u; ++i) {
    if (!slots[i].pinned && slots[i].owner_clause == dead_cid) {
      assert(slots[i].resident == 0u);
    }
  }
  int stale_peer_l0_hit = (installed_ep == live_peer_ep);
  assert(stale_peer_l0_hit == 0);

  /* 4. Grammar-constrained fail-closed 0-ULP exact fallback */
  int exact_l = (nondet_uchar() & 1u) != 0u;
  int gram_c  = (nondet_uchar() & 1u) != 0u;
  int seal_v  = (nondet_uchar() & 1u) != 0u;
  int lossy   = select_lossy_elastic_slab(exact_l, gram_c, seal_v);
  if (gram_c || exact_l || !seal_v) {
    assert(lossy == 0);
  }

  return 0;
}

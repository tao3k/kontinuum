/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Router.weave-handoff` (`REQ-EDVM-35`: Non-prefix `Split-Merkle` + decoupled `SSM`
 *      sub-turn physical state migration wire dominance, `SRFI-226` zero-copy micro-quantum
 *      preemption `copied_bytes == 0` & `wait_us <= slo_cap_us < monolithic_wait_us`, and
 *      cross-architecture `E_iso` fail-closed rejection `cross_arch_iso_leaks == 0`),
 *   2. `WEAVE x Server` Multi-Agent Quotient Speculative Forest & Quiescent 4D Pareto
 *      Self-Tuner (`REQ-EDVM-36`: strict `(tenant, domain, plasticity_epoch, dred_epoch)`
 *      single-flight non-aliasing, exact-once linear DMA release `double_frees == 0`,
 *      and turn-quiescent 4D Pareto evolution `midwave_tearing == 0`, `regressions == 0`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern void     __CPROVER_assume(int);

static int admit_cross_arch_e_iso_cut(uint32_t src_arch, uint32_t dst_arch,
                                      uint32_t src_epoch, uint32_t dst_epoch) {
#ifdef MUTANT_1
  /* Adversarial Mutant: allow raw E_iso KV transfer across heterogeneous architectures */
  (void)src_arch;
  (void)dst_arch;
  return src_epoch == dst_epoch;
#else
  return (src_arch == dst_arch) && (src_epoch == dst_epoch);
#endif
}

static uint32_t subturn_srfi226_wait_us(uint32_t quantum_cap_us, uint32_t arrival_us,
                                        uint32_t srfi226_switch_us, uint32_t total_hydration_us) {
#ifdef MUTANT_2
  /* Adversarial Mutant: stall interactive decode until monolithic hydration finishes */
  (void)quantum_cap_us;
  (void)srfi226_switch_us;
  return total_hydration_us - arrival_us;
#else
  (void)total_hydration_us;
  return (quantum_cap_us - arrival_us) + srfi226_switch_us;
#endif
}

static int can_coalesce_forest_agents(uint32_t t1, uint32_t t2,
                                      uint32_t d1, uint32_t d2,
                                      uint32_t pep1, uint32_t pep2,
                                      uint32_t dep1, uint32_t dep2,
                                      uint32_t sgh1, uint32_t sgh2) {
#ifdef MUTANT_3
  /* Adversarial Mutant: coalesce single-flight speculative tree across tenant boundary */
  (void)t1;
  (void)t2;
#else
  if (t1 != t2 || d1 != d2) return 0;
#endif
  if (pep1 != pep2 || dep1 != dep2 || sgh1 != sgh2) return 0;
  return 1;
}

static int linear_dma_release_once(uint32_t *slot_state, uint32_t *double_free_faults) {
#ifdef MUTANT_4
  /* Adversarial Mutant: silently allow duplicate linear DMA slot release without fault */
  *slot_state = 0u;
  (void)double_free_faults;
  return 1;
#else
  if (*slot_state == 1u) {
    *slot_state = 0u;
    return 1;
  }
  *double_free_faults += 1u;
  return 0;
#endif
}

static int admit_quiescent_pareto_self_tune(uint32_t inflight_waves,
                                            uint32_t marshaled_bytes,
                                            uint32_t cand_wait, uint32_t curr_wait,
                                            uint32_t cand_risk, uint32_t curr_risk,
                                            uint32_t tau_cert) {
#ifdef MUTANT_5
  /* Adversarial Mutant: commit policy swap mid-wave while inflight_waves > 0 */
  (void)inflight_waves;
#else
  if (inflight_waves != 0u) return 0;
#endif
  if (marshaled_bytes != 0u || cand_risk > tau_cert) return 0;
  if (cand_wait > curr_wait || cand_risk > curr_risk) return 0;
  if (cand_wait < curr_wait || cand_risk < curr_risk) return 1;
  return 0;
}

int main(void) {
  /* 1. Cross-architecture raw E_iso KV transfer MUST fail closed */
  uint32_t sa = nondet_uint(), da = nondet_uint(), ep = nondet_uint();
  __CPROVER_assume(sa != da && ep >= 1u && ep <= 16u);
  assert(admit_cross_arch_e_iso_cut(sa, da, ep, ep) == 0);

  /* 2. SRFI-226 zero-copy micro-quantum wait MUST stay within interactive SLO & beat monolithic */
  uint32_t qcap = 250u, arr = nondet_uint(), sw = 4u, tot = 1200u, slo = 350u;
  __CPROVER_assume(arr <= qcap);
  uint32_t w_us = subturn_srfi226_wait_us(qcap, arr, sw, tot);
  assert(w_us <= slo);
  assert(w_us < (tot - arr));

  /* 3. Cross-tenant or cross-epoch forest agents MUST NEVER coalesce */
  uint32_t t1 = nondet_uint(), t2 = nondet_uint();
  uint32_t d1 = nondet_uint(), d2 = nondet_uint();
  uint32_t p1 = nondet_uint(), p2 = nondet_uint();
  uint32_t sg = nondet_uint();
  if (t1 != t2) {
    assert(can_coalesce_forest_agents(t1, t2, d1, d1, p1, p1, 1u, 1u, sg, sg) == 0);
  }
  if (p1 != p2) {
    assert(can_coalesce_forest_agents(t1, t1, d1, d1, p1, p2, 1u, 1u, sg, sg) == 0);
  }

  /* 4. Exact-once linear DMA slot custody MUST detect any duplicate release */
  uint32_t slot = 1u, dfrees = 0u;
  int r1 = linear_dma_release_once(&slot, &dfrees);
  assert(r1 == 1 && dfrees == 0u);
  int r2 = linear_dma_release_once(&slot, &dfrees);
  assert(r2 == 0 && dfrees == 1u);

  /* 5. Mid-wave non-quiescent or risk-regressing 4D Pareto self-tune MUST be rejected */
  uint32_t inf = nondet_uint();
  __CPROVER_assume(inf >= 1u && inf <= 16u);
  assert(admit_quiescent_pareto_self_tune(inf, 0u, 700u, 900u, 50u, 60u, 100u) == 0);
  assert(admit_quiescent_pareto_self_tune(0u, 0u, 700u, 900u, 75u, 60u, 100u) == 0);
  assert(admit_quiescent_pareto_self_tune(0u, 0u, 700u, 900u, 50u, 60u, 100u) == 1);
  return 0;
}

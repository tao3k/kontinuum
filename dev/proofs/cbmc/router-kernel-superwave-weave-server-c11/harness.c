/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Router.kernel-superwave` (`REQ-EDVM-33`: Post-Shannon narrow Vector/AMX vs wide
 *      Ping-Pong Matrix/Cube zero-HBM-spill co-scheduling, atomic `0`-record fail-closed
 *      `256B` tape gate on corrupted slab seal, and zero-copy `Split-Merkle` `WEAVE`
 *      sub-turn `<think>` drift peer handoff),
 *   2. `WEAVE x Server` Zero-Trust Self-Sharpening Epistemic Gateway (`REQ-EDVM-34`:
 *      instantaneous Byzantine slash quarantine `routed_to_quarantined == 0`, strict
 *      tenant/domain zero-leak firewall, 4-hop taint + `DRed` de-crystallization safety
 *      `stale_l0_hits == 0`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern void     __CPROVER_assume(int);

static uint32_t pack_superwave_256b_records(int stile_0ulp_clean,
                                            int pingpong_sram_fits,
                                            int all_slabs_sealed,
                                            uint32_t planned_records) {
#ifdef MUTANT_1
  /* Adversarial Mutant: emit 256B indirect GPU tape records despite corrupted slab seal */
  (void)all_slabs_sealed;
  if (stile_0ulp_clean && pingpong_sram_fits) return planned_records;
  return 0u;
#else
  if (stile_0ulp_clean && pingpong_sram_fits && all_slabs_sealed) {
    return planned_records;
  }
  return 0u;
#endif
}

static uint32_t pingpong_interstage_hbm_spill(uint32_t stages, uint32_t act_bytes,
                                              int pingpong_double_buffered) {
#ifdef MUTANT_2
  /* Adversarial Mutant: spill inter-stage activations to HBM even under Ping-Pong SRAM schedule */
  (void)pingpong_double_buffered;
  return 2u * (stages - 1u) * act_bytes;
#else
  if (pingpong_double_buffered) return 0u;
  return 2u * (stages - 1u) * act_bytes;
#endif
}

static int admit_subturn_weave_handoff(uint32_t req_tenant, uint32_t peer_tenant,
                                       uint32_t req_domain, uint32_t peer_domain,
                                       uint32_t drift_pct,  uint32_t drift_thr,
                                       uint32_t handoff_cost, uint32_t local_cold_cost) {
#ifdef MUTANT_3
  /* Adversarial Mutant: hand off mid-turn <think> state across tenant boundary for warm peer */
  (void)req_tenant;
  (void)peer_tenant;
#else
  if (req_tenant != peer_tenant || req_domain != peer_domain) return 0;
#endif
  if (drift_pct >= drift_thr && handoff_cost < local_cold_cost) return 1;
  return 0;
}

static int gateway_select_worker_admitted(int worker_quarantined_byzantine,
                                          uint32_t req_tenant, uint32_t wrk_tenant,
                                          uint32_t req_domain, uint32_t wrk_domain) {
#ifdef MUTANT_4
  /* Adversarial Mutant: route tail traffic to Byzantine-quarantined worker */
  (void)worker_quarantined_byzantine;
#else
  if (worker_quarantined_byzantine) return 0;
#endif
  if (req_tenant != wrk_tenant || req_domain != wrk_domain) return 0;
  return 1;
}

static int gateway_admit_l0_crystal_hit(int crystallized, int multi_hop_tainted, int dred_retracted) {
#ifdef MUTANT_5
  /* Adversarial Mutant: serve stale L0 crystal short-circuit after DRed premise retraction */
  (void)dred_retracted;
  return crystallized && !multi_hop_tainted;
#else
  return crystallized && !multi_hop_tainted && !dred_retracted;
#endif
}

int main(void) {
  uint32_t planned = nondet_uint();
  uint32_t stages  = nondet_uint();
  uint32_t act_b   = nondet_uint();
  __CPROVER_assume(planned >= 1u && planned <= 32u);
  __CPROVER_assume(stages >= 2u && stages <= 8u);
  __CPROVER_assume(act_b >= 64u && act_b <= 65536u);

  /* 1. Corrupted slab seal MUST emit 0 256B superwave tape records */
  uint32_t bad_emit = pack_superwave_256b_records(1, 1, 0, planned);
  assert(bad_emit == 0u);
  uint32_t ok_emit  = pack_superwave_256b_records(1, 1, 1, planned);
  assert(ok_emit == planned);

  /* 2. Interval-colored Ping-Pong superwave MUST incur 0 inter-stage HBM spill */
  uint32_t spill = pingpong_interstage_hbm_spill(stages, act_b, 1);
  uint32_t unf   = pingpong_interstage_hbm_spill(stages, act_b, 0);
  assert(spill == 0u);
  assert(spill < unf);

  /* 3. Sub-turn <think> WEAVE handoff MUST enforce strict tenant/domain isolation & cost dominance */
  uint32_t rt = nondet_uint(), pt = nondet_uint();
  uint32_t rd = nondet_uint(), pd = nondet_uint();
  uint32_t dp = nondet_uint(), dt = nondet_uint();
  uint32_t hc = nondet_uint(), lc = nondet_uint();
  __CPROVER_assume(dt >= 15u && dt <= 80u && dp <= 100u);
  __CPROVER_assume(hc <= 1048576u && lc <= 1048576u);
  int ho = admit_subturn_weave_handoff(rt, pt, rd, pd, dp, dt, hc, lc);
  if (rt != pt || rd != pd) {
    assert(ho == 0);
  }
  if (ho) {
    assert(rt == pt && rd == pd);
    assert(hc < lc);
  }

  /* 4. Byzantine-quarantined worker MUST receive 0 routed requests */
  int byz_adm = gateway_select_worker_admitted(1, rt, rt, rd, rd);
  assert(byz_adm == 0);

  /* 5. Retracted or 4-hop tainted subgoal MUST NEVER hit L0 crystal short-circuit */
  int cryst = (nondet_uint() & 1u) ? 1 : 0;
  assert(gateway_admit_l0_crystal_hit(cryst, 0, 1) == 0);
  assert(gateway_admit_l0_crystal_hit(cryst, 1, 0) == 0);

  return 0;
}

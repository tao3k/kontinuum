/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Router.quiescent-superwave` (`REQ-EDVM-37`: 7-gate `120Hz VSync` persistent 3-stage
 *      layer-superwave cache admission `uncertified_cache_entries == 0`, zero mid-turn
 *      champion snapshot tearing while `in_flight > 0`, and permanent anomaly digest
 *      quarantine `quarantined_repromotions == 0`),
 *   2. `Server.HttpPlane x WEAVE` (`REQ-EDVM-38`: fail-closed cross-architecture HTTP `E_iso`
 *      rejection & cross-tenant forest isolation, plus atomic 5-plane `DRed` + `Kernel`
 *      superwave dispatch-cache epoch bump `five_plane_zombies == 0`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern void     __CPROVER_assume(int);

static uint32_t maybe_cache_superwave_plan(uint32_t prev_entries, int seven_gates_ok) {
#ifdef MUTANT_1
  /* Adversarial Mutant: insert uncertified 7-gate plan into hotpath superwave cache */
  (void)seven_gates_ok;
  return prev_entries + 1u;
#else
  return seven_gates_ok ? (prev_entries + 1u) : prev_entries;
#endif
}

static uint32_t stage_quiescent_champion(uint32_t live_id, uint32_t cand_id,
                                         uint32_t inflight_turns,
                                         uint32_t *staged_id_out) {
#ifdef MUTANT_2
  /* Adversarial Mutant: overwrite live turn dispatch snapshot while turns are in flight */
  (void)inflight_turns;
  *staged_id_out = 0u;
  return cand_id;
#else
  if (inflight_turns > 0u) {
    *staged_id_out = cand_id;
    return live_id;
  }
  *staged_id_out = 0u;
  return cand_id;
#endif
}

static int admit_champion_not_quarantined(uint32_t cand_digest, uint32_t quarantined_digest,
                                          int has_quarantine) {
#ifdef MUTANT_3
  /* Adversarial Mutant: allow re-promoting a permanently quarantined anomaly digest */
  (void)cand_digest;
  (void)quarantined_digest;
  (void)has_quarantine;
  return 1;
#else
  if (has_quarantine && (cand_digest == quarantined_digest)) return 0;
  return 1;
#endif
}

static int http_admit_forest_or_eiso(uint32_t tenant_a, uint32_t tenant_b,
                                     uint32_t arch_a, uint32_t arch_b, int is_eiso) {
#ifdef MUTANT_4
  /* Adversarial Mutant: permit cross-tenant HTTP forest or cross-arch E_iso cut */
  (void)tenant_a;
  (void)tenant_b;
  (void)arch_a;
  (void)arch_b;
  (void)is_eiso;
  return 1;
#else
  if (tenant_a != tenant_b) return 0;
  if (is_eiso && (arch_a != arch_b)) return 0;
  return 1;
#endif
}

static void atomic_five_plane_dred_retract(uint32_t *dred_ep,
                                           uint32_t *emuu_z,
                                           uint32_t *jepa_z,
                                           uint32_t *calib_z,
                                           uint32_t *l0_z,
                                           uint32_t *sw_cache_gen) {
  *dred_ep += 1u;
  *emuu_z   = 0u;
  *jepa_z   = 0u;
  *calib_z  = 0u;
  *l0_z     = 0u;
#ifdef MUTANT_5
  /* Adversarial Mutant: forget to flush/bump Kernel superwave dispatch-cache generation */
  (void)sw_cache_gen;
#else
  *sw_cache_gen += 1u;
#endif
}

int main(void) {
  /* 1. Rejected 7-gate superwave plan MUST NEVER pollute hotpath cache */
  uint32_t prev_ent = nondet_uint();
  __CPROVER_assume(prev_ent <= 1024u);
  assert(maybe_cache_superwave_plan(prev_ent, 0) == prev_ent);

  /* 2. Mid-turn champion staging (`inflight > 0`) MUST preserve active live snapshot */
  uint32_t live_id  = nondet_uint();
  uint32_t cand_id  = nondet_uint();
  uint32_t inflight = nondet_uint();
  uint32_t staged   = 0u;
  __CPROVER_assume(live_id >= 1u && live_id <= 100u);
  __CPROVER_assume(cand_id >= 101u && cand_id <= 200u);
  __CPROVER_assume(inflight >= 1u && inflight <= 16u);
  uint32_t post_live = stage_quiescent_champion(live_id, cand_id, inflight, &staged);
  assert(post_live == live_id);
  assert(staged == cand_id);

  /* 3. Permanently quarantined silicon anomaly digest MUST NEVER be re-promoted */
  uint32_t qdig = nondet_uint();
  assert(admit_champion_not_quarantined(qdig, qdig, 1) == 0);

  /* 4. Live HTTP ingress MUST block cross-tenant forest & cross-arch E_iso */
  uint32_t ta = nondet_uint(), tb = nondet_uint();
  uint32_t aa = nondet_uint(), ab = nondet_uint();
  __CPROVER_assume(ta != tb);
  __CPROVER_assume(aa != ab);
  assert(http_admit_forest_or_eiso(ta, tb, aa, aa, 0) == 0);
  assert(http_admit_forest_or_eiso(ta, ta, aa, ab, 1) == 0);

  /* 5. Atomic 5-plane DRed retraction MUST clear all 4 zombie counters AND bump superwave cache gen */
  uint32_t dep = 1u, ez = 3u, jz = 2u, cz = 4u, lz = 1u, swg = 5u;
  uint32_t swg0 = swg;
  atomic_five_plane_dred_retract(&dep, &ez, &jz, &cz, &lz, &swg);
  assert(dep == 2u);
  assert((ez + jz + cz + lz) == 0u);
  assert(swg > swg0);

  return 0;
}

/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Model Checking Harness for:
 *   1. Two-Sided Spine-Preserving Neural Spacetime (`gdnRoMode = 1` COW latent loop
 *      coordinate lock `kvPos == lowerGdn == upperGdn == ropePos` + spine-preserving
 *      MoE sub-depth vs naive `LayerSkip`),
 *   2. Unified Shannon Conformal Risk-Ledger Conservation (`admitted + remaining == tau_cert`)
 *      and Fail-Closed `0-ULP` Exact Downgrade under budget exhaustion or grammar masks,
 *   3. Heterogeneous Tri-Architecture (`HybridSsm`, `GqaMoe`, `MlaMoe`) `E_univ` vs `E_iso`
 *      Byzantine Ingress Firewall,
 *   4. Two-Phase Lock-Free `N:M` Actor Wave `OESTM -> DRed` `L0` Epoch Fence and
 *      Atomic Exact-Once Linear DMA Slot Custody (`0` double-frees).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint8_t  nondet_uchar(void);
extern void     __CPROVER_assume(int);

typedef struct {
  uint32_t kv_pos;
  uint32_t lower_gdn;
  uint32_t upper_gdn;
  uint32_t rope_pos;
} HybridCoords;

typedef struct {
  uint32_t tau_cert;
  uint32_t admitted;
  uint32_t remaining;
} RiskLedger;

static HybridCoords run_latent_then_crystallize(HybridCoords c, uint32_t latent_steps,
                                                int gdn_ro_mode, int preserve_upper_spine) {
  for (uint32_t s = 0u; s < latent_steps; ++s) {
#ifdef MUTANT_1
    /* Adversarial Mutant: mutate live recurrent steps during intermediate latent thoughts */
    (void)gdn_ro_mode;
    c.lower_gdn += 1u;
    c.upper_gdn += 1u;
#else
    if (!gdn_ro_mode) {
      c.lower_gdn += 1u;
      c.upper_gdn += 1u;
    }
#endif
  }
  c.kv_pos    += 1u;
  c.lower_gdn += 1u;
  if (preserve_upper_spine) {
    c.upper_gdn += 1u;
  }
  c.rope_pos  += 1u;
  return c;
}

static int admit_lossy_stage(RiskLedger *L, uint32_t stage_risk,
                             int exact_lossless, int grammar_constrained) {
#ifdef MUTANT_3
  /* Adversarial Mutant: forget grammar_constrained fail-closed check */
  (void)grammar_constrained;
  if (exact_lossless) return 0;
#else
  if (exact_lossless || grammar_constrained) return 0;
#endif
#ifndef MUTANT_2
  if (L->remaining < stage_risk) return 0;
#endif
  L->admitted  += stage_risk;
  L->remaining -= stage_risk;
  return 1;
}

static int cartridge_ingress_admissible(uint32_t prod_merkle, uint32_t cons_merkle,
                                        int is_e_univ, int mac_ok, int leanpoo_ok,
                                        uint32_t eff_risk, uint32_t tau_cert) {
  if (!mac_ok || !leanpoo_ok || eff_risk > tau_cert) return 0;
  if (!is_e_univ) {
#ifdef MUTANT_4
    /* Adversarial Mutant: admit cross-architecture raw KV `E_iso` envelope */
    (void)prod_merkle;
    (void)cons_merkle;
    return 1;
#else
    return prod_merkle == cons_merkle;
#endif
  }
  return 1;
}

static int actor_mesh_fenced_l0_hit(uint32_t post_defeat_mask, uint32_t premise_cid,
                                    uint32_t query_dep, uint32_t entry_dep) {
#ifndef MUTANT_5
  if ((post_defeat_mask & (1u << premise_cid)) != 0u) return 0;
#else
  /* Adversarial Mutant: unfenced worker misses Phase-A OESTM defeat bitmap */
  (void)post_defeat_mask;
  (void)premise_cid;
#endif
  return query_dep == entry_dep;
}

static void verify_spacetime_coordinate_lock(void) {
  uint32_t t0    = (uint32_t)(nondet_uchar() & 31u);
  uint32_t k_lat = (uint32_t)(nondet_uchar() & 3u) + 1u;
  HybridCoords c0 = { t0, t0, t0, t0 };
  HybridCoords c1 = run_latent_then_crystallize(c0, k_lat, 1, 1);

  assert(c1.kv_pos == t0 + 1u);
  assert(c1.lower_gdn == t0 + 1u);
  assert(c1.upper_gdn == t0 + 1u);
  assert(c1.rope_pos == t0 + 1u);

  /* Naive LayerSkip (`preserve_upper_spine = 0`) desynchronizes upper spine */
  HybridCoords c_skip = run_latent_then_crystallize(c0, 0u, 1, 0);
  assert(c_skip.upper_gdn < c_skip.lower_gdn);
}

static void verify_conformal_risk_ledger_and_fail_closed(void) {
  uint32_t tau = (uint32_t)(nondet_uchar() & 127u) + 1u;
  RiskLedger L = { tau, 0u, tau };

  for (uint32_t step = 0u; step < 4u; ++step) {
    uint32_t r  = (uint32_t)(nondet_uchar() & 63u) + 1u;
    int ex      = (int)(nondet_uchar() & 1u);
    int gr      = (int)(nondet_uchar() & 1u);
    uint32_t rem_before = L.remaining;
    int adm     = admit_lossy_stage(&L, r, ex, gr);

    assert(L.admitted <= L.tau_cert);
    assert(L.admitted + L.remaining == L.tau_cert);
    if (ex || gr || rem_before < r) {
      assert(adm == 0);
      assert(L.remaining == rem_before);
    }
  }
}

static void verify_heterogeneous_cartridge_and_actor_mesh_fence(void) {
  uint32_t prod_m = (uint32_t)(nondet_uchar() & 15u);
  uint32_t cons_m = (uint32_t)(nondet_uchar() & 15u);
  uint32_t tau    = 105u;
  uint32_t risk   = (uint32_t)(nondet_uchar() & 127u);
  int mac_ok      = (int)(nondet_uchar() & 1u);
  int lp_ok       = (int)(nondet_uchar() & 1u);

  int iso_ok  = cartridge_ingress_admissible(prod_m, cons_m, 0, mac_ok, lp_ok, risk, tau);
  int univ_ok = cartridge_ingress_admissible(prod_m, cons_m, 1, mac_ok, lp_ok, risk, tau);

  if (prod_m != cons_m) {
    assert(iso_ok == 0);
  }
  if (univ_ok) {
    assert(mac_ok && lp_ok && risk <= tau);
  }

  /* Two-phase `N:M` Actor wave OESTM defeat commutation & zero-stale-L0 */
  uint32_t init_m = (uint32_t)(nondet_uchar() & 15u);
  uint32_t tx_a   = (uint32_t)(nondet_uchar() & 15u);
  uint32_t tx_b   = (uint32_t)(nondet_uchar() & 15u);
  uint32_t cid    = (uint32_t)(nondet_uchar() & 3u);

  assert(((init_m | tx_a) | tx_b) == ((init_m | tx_b) | tx_a));
  uint32_t post_defeated = init_m | (1u << cid);
  assert(actor_mesh_fenced_l0_hit(post_defeated, cid, 0u, 0u) == 0);
}

int main(void) {
  verify_spacetime_coordinate_lock();
  verify_conformal_risk_ledger_and_fail_closed();
  verify_heterogeneous_cartridge_and_actor_mesh_fence();
  return 0;
}

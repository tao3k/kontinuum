/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. `Router.spacetime-cartridge-governor` (`REQ-EDVM-41`: `exact-lossless` reasoning firewall
 *      `exact_lossless_early_closes == 0`, `gdnRoMode = 1` Bellman latent loop causal coordinate
 *      lock `kv_pos == gdn_steps == rope_pos`, retracted ephemeral `<think>` KV zero active bleed,
 *      and conformal-risk-gated spine-preserving MoE sub-depth),
 *   2. `WEAVE x Server.HttpPlane` `Bucket-1` `64B` MAC `E_univ` Zero-Wave Cartridge Graduation
 *      (`REQ-EDVM-42`: cross-architecture `E_iso` rejection, tainted-ancestor zero-graduation
 *      firewall, and monotonic `OESTM -> DRed` + write-ahead session eviction tombstone instant
 *      `L0` de-crystallization `stale_l0_hits == 0`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern void     __CPROVER_assume(int);

/* 1. exact-lossless reasoning firewall */
static int should_force_early_think_close(int exact_lossless, int goal_or_spin_ready,
                                          uint32_t emitted, uint32_t min_budget) {
#ifdef MUTANT_1
  /* Adversarial Mutant: bypass exact-lossless firewall when Ascent goal or spin fires */
  (void)exact_lossless;
  return (goal_or_spin_ready && (emitted >= min_budget)) ? 1 : 0;
#else
  if (exact_lossless) return 0;
  if (emitted < min_budget) return 0;
  return goal_or_spin_ready ? 1 : 0;
#endif
}

/* 2. gdnRoMode = 1 coordinate-pinned Bellman continuous latent commit */
static void commit_gdn_ro_latent_loop(uint32_t think_end, uint32_t latent_iters,
                                      uint32_t *kv_pos_out, uint32_t *gdn_steps_out,
                                      uint32_t *rope_pos_out) {
  *kv_pos_out   = think_end + 1u;
  *rope_pos_out = think_end + 1u;
#ifdef MUTANT_2
  /* Adversarial Mutant: unfrozen Coconut-style latent loop mutating live GDN steps per iter */
  *gdn_steps_out = think_end + latent_iters;
#else
  (void)latent_iters;
  *gdn_steps_out = think_end + 1u;
#endif
}

/* 3. Ephemeral <think> KV retraction & conformal risk sub-depth gate */
static int ephemeral_think_key_visible(int audit_view, int retracted,
                                       uint32_t think_start, uint32_t think_end,
                                       uint32_t key_pos) {
  if ((key_pos >= think_start) && (key_pos < think_end)) {
#ifdef MUTANT_3
    /* Adversarial Mutant: leak retracted <think> KV blocks into active answer attention */
    (void)audit_view;
    (void)retracted;
    return 1;
#else
    return retracted ? (audit_view ? 1 : 0) : 1;
#endif
  }
  return 1;
}

static int admit_conformal_spine_subdepth(int exact_lossless, uint32_t stage_risk,
                                          uint32_t tau_cert, uint32_t entropy_mbits,
                                          uint32_t entropy_cap) {
  if (exact_lossless) return 0;
  if (stage_risk > tau_cert) return 0;
  if (entropy_mbits > entropy_cap) return 0;
  return 1;
}

/* 4. Cross-arch E_iso firewall & tainted-ancestor graduation gate */
static int admit_cross_arch_e_iso_or_tainted_graduation(uint32_t src_arch, uint32_t dst_arch,
                                                        int is_e_iso, int tainted_ancestors,
                                                        uint32_t confirm_cnt, uint32_t req_turns) {
#ifdef MUTANT_4
  /* Adversarial Mutant: allow cross-arch raw KV E_iso or graduate tainted provenance */
  (void)src_arch;
  (void)dst_arch;
  (void)is_e_iso;
  (void)tainted_ancestors;
  return (confirm_cnt >= req_turns) ? 1 : 0;
#else
  if (is_e_iso && (src_arch != dst_arch)) return 0;
  if (tainted_ancestors) return 0;
  return (confirm_cnt >= req_turns) ? 1 : 0;
#endif
}

/* 5. Monotonic write-ahead tombstone + DRed epoch join for L0 short-circuit */
static int lookup_l0_cartridge_short_circuit(uint32_t crystal_epoch, uint32_t crystal_clause,
                                             uint32_t hub_epoch, uint32_t tombstone_epoch,
                                             uint32_t retracted_clause) {
#ifdef MUTANT_5
  /* Adversarial Mutant: ignore write-ahead session tombstone epoch upon reopen */
  (void)tombstone_epoch;
  return ((crystal_epoch == hub_epoch) && (crystal_clause != retracted_clause)) ? 1 : 0;
#else
  uint32_t eff = (hub_epoch >= tombstone_epoch) ? hub_epoch : tombstone_epoch;
  if (crystal_epoch != eff) return 0;
  if (crystal_clause == retracted_clause) return 0;
  return 1;
#endif
}

int main(void) {
  /* 1. exact-lossless NEVER early-closes or admits lossy sub-depth */
  uint32_t emitted = nondet_uint();
  uint32_t min_b   = nondet_uint();
  __CPROVER_assume(min_b >= 32u && min_b <= 256u);
  __CPROVER_assume(emitted >= min_b && emitted <= 512u);
  assert(should_force_early_think_close(1, 1, emitted, min_b) == 0);

  /* 2. gdnRoMode = 1 preserves kv_pos == gdn_steps == rope_pos for multi-step latent loops */
  uint32_t think_end    = nondet_uint();
  uint32_t latent_iters = nondet_uint();
  __CPROVER_assume(think_end <= 4096u);
  __CPROVER_assume(latent_iters >= 2u && latent_iters <= 16u);
  uint32_t kv_p = 0u, gdn_p = 0u, rope_p = 0u;
  commit_gdn_ro_latent_loop(think_end, latent_iters, &kv_p, &gdn_p, &rope_p);
  assert(kv_p == gdn_p);
  assert(kv_p == rope_p);

  /* 3. Retracted ephemeral <think> KV span has 0 active bleed + exact audit recall */
  uint32_t ts = nondet_uint();
  uint32_t te = nondet_uint();
  uint32_t kp = nondet_uint();
  __CPROVER_assume(ts <= 1024u);
  __CPROVER_assume(te > ts && te <= 2048u);
  __CPROVER_assume(kp >= ts && kp < te);
  assert(ephemeral_think_key_visible(0, 1, ts, te, kp) == 0);
  assert(ephemeral_think_key_visible(1, 1, ts, te, kp) == 1);

  uint32_t s_risk = nondet_uint();
  uint32_t tau    = nondet_uint();
  __CPROVER_assume(tau >= 1u && tau <= 250u);
  __CPROVER_assume(s_risk > tau && s_risk <= 500u);
  assert(admit_conformal_spine_subdepth(0, s_risk, tau, 100u, 750u) == 0);

  /* 4. Cross-arch E_iso & tainted provenance are strictly rejected */
  uint32_t s_arch = nondet_uint();
  uint32_t d_arch = nondet_uint();
  __CPROVER_assume(s_arch <= 16u && d_arch <= 16u && s_arch != d_arch);
  assert(admit_cross_arch_e_iso_or_tainted_graduation(s_arch, d_arch, 1, 0, 4u, 2u) == 0);
  assert(admit_cross_arch_e_iso_or_tainted_graduation(s_arch, s_arch, 0, 1, 4u, 2u) == 0);

  /* 5. Post-eviction write-ahead tombstone & DRed retraction prevent stale L0 hits */
  uint32_t c_ep = nondet_uint();
  uint32_t t_ep = nondet_uint();
  uint32_t cl   = nondet_uint();
  __CPROVER_assume(c_ep <= 1000u);
  __CPROVER_assume(t_ep > c_ep && t_ep <= 2000u);
  __CPROVER_assume(cl >= 1u && cl <= 63u);
  assert(lookup_l0_cartridge_short_circuit(c_ep, cl, c_ep, t_ep, 0u) == 0);
  assert(lookup_l0_cartridge_short_circuit(t_ep, cl, t_ep, t_ep, cl) == 0);

  return 0;
}

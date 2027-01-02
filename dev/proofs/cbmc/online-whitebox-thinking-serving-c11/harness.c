/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC Model-Checking & 6-Mutant Red-Team Suite for Online
 * White-Box Thinking Serving, Single-Wave M-Cone Probing, Bounded Repulsion
 * Escape, and UMA Task-Circuit Serving Admission.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

#define MAX_CONFORMAL_RISK_MNATS 105U
#define MAX_REPULSION_RETRIES    4U
#define MAX_MCONE_BATCH_WIDTH    16U

static bool admit_l0_shortcircuit(uint32_t live_ep, uint32_t cert_ep,
                                  uint32_t res_abs, bool dfa_bound,
                                  uint32_t gpu_wakes, uint32_t risk_mnats) {
#ifdef MUTANT_1
  /* Red-team mutant: omits monotonic DRed anti-zombie epoch fence. */
  (void)live_ep;
  (void)cert_ep;
  return (res_abs == 0U) && dfa_bound && (gpu_wakes == 0U) && (risk_mnats == 0U);
#else
  return (cert_ep >= live_ep) && (res_abs == 0U) && dfa_bound &&
         (gpu_wakes == 0U) && (risk_mnats == 0U);
#endif
}

static bool admit_bounded_repulsion(uint32_t retries_used, uint32_t max_retries,
                                    uint32_t extra_toks, uint32_t restored_pos,
                                    uint32_t final_pos, uint32_t alpha_milli,
                                    bool renormalized) {
#ifdef MUTANT_2
  /* Red-team mutant: permits unbounded retries above max_retries. */
  (void)retries_used;
  return (max_retries <= MAX_REPULSION_RETRIES) && (extra_toks == 0U) &&
         (final_pos == restored_pos) && (alpha_milli >= 1000U) &&
         (alpha_milli <= 2500U) && renormalized;
#elif defined(MUTANT_3)
  /* Red-team mutant: permits appending extra prompt tokens on rewind. */
  (void)extra_toks;
  return (max_retries <= MAX_REPULSION_RETRIES) && (retries_used <= max_retries) &&
         (final_pos == restored_pos) && (alpha_milli >= 1000U) &&
         (alpha_milli <= 2500U) && renormalized;
#else
  return (max_retries <= MAX_REPULSION_RETRIES) && (retries_used <= max_retries) &&
         (extra_toks == 0U) && (final_pos == restored_pos) &&
         (alpha_milli >= 1000U) && (alpha_milli <= 2500U) && renormalized;
#endif
}

static bool admit_mcone_single_wave_probe(uint32_t batch_width, uint32_t gpu_waves,
                                          uint32_t t_wave, uint32_t t_unit,
                                          uint32_t pre_pos, uint32_t post_pos) {
#ifdef MUTANT_4
  /* Red-team mutant: omits committed lineage restoration check. */
  (void)pre_pos;
  (void)post_pos;
  return (batch_width >= 2U) && (batch_width <= MAX_MCONE_BATCH_WIDTH) &&
         (gpu_waves == 1U) && (t_wave < batch_width * t_unit);
#else
  return (batch_width >= 2U) && (batch_width <= MAX_MCONE_BATCH_WIDTH) &&
         (gpu_waves == 1U) && (post_pos == pre_pos) &&
         (t_wave < batch_width * t_unit);
#endif
}

static bool admit_uma_serving_decision(uint32_t active_mib, uint32_t budget_mib,
                                       uint32_t base_evicted, uint32_t risk_mnats,
                                       bool dfa_bound, bool natural_close) {
#ifdef MUTANT_5
  /* Red-team mutant: bypasses host UMA memory budget envelope. */
  (void)active_mib;
  (void)budget_mib;
  return (base_evicted == 0U) && (risk_mnats <= MAX_CONFORMAL_RISK_MNATS) &&
         (dfa_bound || natural_close);
#elif defined(MUTANT_6)
  /* Red-team mutant: bypasses 105 mnat conformal risk ceiling. */
  (void)risk_mnats;
  return (active_mib <= budget_mib) && (base_evicted == 0U) &&
         (dfa_bound || natural_close);
#else
  return (active_mib <= budget_mib) && (base_evicted == 0U) &&
         (risk_mnats <= MAX_CONFORMAL_RISK_MNATS) &&
         (dfa_bound || natural_close);
#endif
}

int main(void) {
  /* 1. L0 Short-Circuit DRed Anti-Zombie & Zero-GPU Invariant */
  uint32_t live_ep    = nondet_uint();
  uint32_t cert_ep    = nondet_uint();
  uint32_t res_abs    = nondet_uint();
  bool     dfa_bound  = nondet_bool();
  uint32_t gpu_wakes  = nondet_uint();
  uint32_t risk_l0    = nondet_uint();
  __CPROVER_assume(live_ep >= 1U && live_ep <= 16U);
  __CPROVER_assume(cert_ep <= 16U);
  __CPROVER_assume(res_abs <= 4U);
  __CPROVER_assume(gpu_wakes <= 4U);
  __CPROVER_assume(risk_l0 <= 200U);
  if (admit_l0_shortcircuit(live_ep, cert_ep, res_abs, dfa_bound, gpu_wakes, risk_l0)) {
    assert(cert_ep >= live_ep);
    assert(res_abs == 0U);
    assert(dfa_bound);
    assert(gpu_wakes == 0U);
    assert(risk_l0 <= MAX_CONFORMAL_RISK_MNATS);
  }

  /* 2. Bounded Orthogonal Repulsion Escape Loop */
  uint32_t retries_used = nondet_uint();
  uint32_t max_retries  = nondet_uint();
  uint32_t extra_toks   = nondet_uint();
  uint32_t restored_pos = nondet_uint();
  uint32_t final_pos    = nondet_uint();
  uint32_t alpha_milli  = nondet_uint();
  bool     renorm       = nondet_bool();
  __CPROVER_assume(retries_used <= 8U);
  __CPROVER_assume(max_retries <= 8U);
  __CPROVER_assume(extra_toks <= 64U);
  __CPROVER_assume(restored_pos <= 4096U);
  __CPROVER_assume(final_pos <= 4096U);
  __CPROVER_assume(alpha_milli <= 4000U);
  if (admit_bounded_repulsion(retries_used, max_retries, extra_toks,
                              restored_pos, final_pos, alpha_milli, renorm)) {
    assert(retries_used <= MAX_REPULSION_RETRIES);
    assert(retries_used <= max_retries);
    assert(extra_toks == 0U);
    assert(final_pos == restored_pos);
    assert(renorm);
  }

  /* 3. Single-Wave M-Cone Multi-Branch Probe & Lineage Conservation */
  uint32_t bw       = nondet_uint();
  uint32_t waves    = nondet_uint();
  uint32_t t_wave   = nondet_uint();
  uint32_t t_unit   = nondet_uint();
  uint32_t pre_pos  = nondet_uint();
  uint32_t post_pos = nondet_uint();
  __CPROVER_assume(bw <= 20U);
  __CPROVER_assume(waves <= 4U);
  __CPROVER_assume(t_unit >= 1U && t_unit <= 64U);
  __CPROVER_assume(t_wave <= 1024U);
  __CPROVER_assume(pre_pos <= 4096U);
  __CPROVER_assume(post_pos <= 4096U);
  if (admit_mcone_single_wave_probe(bw, waves, t_wave, t_unit, pre_pos, post_pos)) {
    assert(waves == 1U);
    assert(waves < bw);
    assert(post_pos == pre_pos);
    assert(t_wave < bw * t_unit);
  }

  /* 4. Online UMA Task-Circuit Admission & Compound Risk Ceiling */
  uint32_t active_mib   = nondet_uint();
  uint32_t budget_mib   = nondet_uint();
  uint32_t base_evicted = nondet_uint();
  uint32_t risk_srv     = nondet_uint();
  bool     dfa_ok       = nondet_bool();
  bool     nat_close    = nondet_bool();
  __CPROVER_assume(active_mib <= 32768U);
  __CPROVER_assume(budget_mib <= 16384U);
  __CPROVER_assume(base_evicted <= 4U);
  __CPROVER_assume(risk_srv <= 512U);
  if (admit_uma_serving_decision(active_mib, budget_mib, base_evicted,
                                 risk_srv, dfa_ok, nat_close)) {
    assert(active_mib <= budget_mib);
    assert(base_evicted == 0U);
    assert(risk_srv <= MAX_CONFORMAL_RISK_MNATS);
    assert(dfa_ok || nat_close);
  }
  return 0;
}

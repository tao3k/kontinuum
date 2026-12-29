/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Bounded Model Checking Harness for:
 *   1. Conformal `VCE-2` Concentration Barrier In-Kernel Fail-Closed Guard
 *      (`0` silent survivor truncation: `REQ-EDVM-67`),
 *   2. Zero-Oracle Autonomous Speculative Wave-Width Adaptation (`M=1` on cold
 *      zero-match entropy, `M=4/8` on suffix match: `REQ-EDVM-67`),
 *   3. Multi-Turn `EMMU-KV`/`GDN` Prefix Checkpoint Exact Token Match + `DRed`
 *      Monotonic Epoch Retraction Firewall (`0` stale leakage: `REQ-EDVM-68`),
 *   4. Zero-Hardcoding Dynamic `"KCUD"` Register-Derived `dp4a`/`TC-MMA+OOPP`
 *      Adaptive Prefill Routing (`cc_major < 8` never dispatched to TC: `REQ-EDVM-68`).
 *
 * Baseline: 0 assertion failures (`VERIFICATION SUCCESSFUL`).
 * Adversarial Mutants (`-DMUTANT_1` .. `-DMUTANT_5`): 5/5 killed (`rc = 10`).
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_1 MUTANT_2 MUTANT_3 MUTANT_4 MUTANT_5
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* 1. VCE-2 in-kernel concentration barrier fail-closed decision */
static uint32_t vce2_verified_rows(uint32_t n_surv, uint32_t cap, uint32_t V) {
#ifdef MUTANT_1
  /* Adversarial: silently truncate survivors at `cap` instead of failing closed to full `V` */
  return (n_surv > cap) ? cap : n_surv;
#else
  if (cap > 0u && n_surv > cap) return V;
  return n_surv;
#endif
}

/* 2. Zero-oracle autonomous wave width policy `M in {1, 4, 8}` */
static uint32_t select_autonomous_wave_m(uint32_t match_len, uint32_t avail, uint32_t ema_x10) {
#ifdef MUTANT_2
  /* Adversarial: waste M=8 speculative wave even when match_len == 0 (cold entropy) */
  (void)match_len; (void)avail; (void)ema_x10;
  return 8u;
#else
  if (match_len >= 3u && avail >= 7u && ema_x10 >= 20u) return 8u;
  if (match_len >= 2u && avail >= 3u) return 4u;
  return 1u;
#endif
}

/* 3. Multi-turn prefix checkpoint admissibility with DRed epoch & exact token match */
static int prefix_checkpoint_admitted(int valid, uint32_t saved_epoch, uint32_t cur_epoch,
                                      const uint32_t *saved, const uint32_t *prompt, uint32_t plen) {
  if (!valid) return 0;
#ifdef MUTANT_3
  /* Adversarial: ignore DRed epoch retraction advance -> stale branch leakage */
  (void)saved_epoch; (void)cur_epoch;
#else
  if (saved_epoch != cur_epoch) return 0;
#endif
  for (uint32_t i = 0u; i < plen; ++i) {
#ifdef MUTANT_4
    /* Adversarial: check only first token instead of exact prefix sequence */
    if (i > 0u) break;
#endif
    if (saved[i] != prompt[i]) return 0;
  }
  return 1;
}

/* 4. Zero-hardcoding KCUD dynamic adaptive prefill router (`0 = dp4a-oopp`, `1 = tc-mma-oopp`) */
static int adaptive_prefill_use_tc(uint32_t cc_major, uint32_t sm_count, uint32_t H, uint32_t M) {
#ifdef MUTANT_5
  /* Adversarial: dispatch TC-MMA on legacy cc_major < 8 GPU without capability check */
  (void)cc_major; (void)sm_count; (void)H;
  return (M >= 64u) ? 1 : 0;
#else
  if (cc_major < 8u) return 0;
  uint32_t sms = (sm_count < 16u) ? 16u : sm_count;
  uint32_t hd = (H / 64u < 16u) ? 16u : (H / 64u);
  uint32_t raw = (32u * sms) / hd;
  uint32_t r16 = ((raw + 15u) / 16u) * 16u;
  uint32_t mc = (r16 < 32u) ? 32u : ((r16 > 128u) ? 128u : r16);
  return (M >= mc) ? 1 : 0;
#endif
}

int main(void) {
  /* 1. VCE-2 concentration barrier: overflow must fail closed to full `V` (`0` silent truncation) */
  uint32_t V = 248320u;
  uint32_t cap = 4096u;
  assert(vce2_verified_rows(1200u, cap, V) == 1200u);
  assert(vce2_verified_rows(248320u, cap, V) == V);

  /* 2. Autonomous drafter stays at M=1 on cold zero-match entropy, shifts to M=4/M=8 on suffix match */
  assert(select_autonomous_wave_m(0u, 0u, 20u) == 1u);
  assert(select_autonomous_wave_m(2u, 4u, 20u) == 4u);
  assert(select_autonomous_wave_m(4u, 10u, 25u) == 8u);

  /* 3. Multi-turn prefix reuse: exact match at same epoch admitted; DRed advance or mid-prefix mutation rejected */
  uint32_t saved[4]   = { 151644u, 8948u, 198u, 2610u };
  uint32_t same[4]    = { 151644u, 8948u, 198u, 2610u };
  uint32_t mutated[4] = { 151644u, 8948u, 999u, 2610u };
  assert(prefix_checkpoint_admitted(1, 2u, 2u, saved, same, 4u) == 1);
  assert(prefix_checkpoint_admitted(1, 2u, 3u, saved, same, 4u) == 0);
  assert(prefix_checkpoint_admitted(1, 2u, 2u, saved, mutated, 4u) == 0);

  /* 4. Zero-hardcoding KCUD adaptive prefill router */
  assert(adaptive_prefill_use_tc(7u, 40u, 2048u, 64u) == 0);
  assert(adaptive_prefill_use_tc(8u, 58u, 2048u, 32u) == 0);
  assert(adaptive_prefill_use_tc(8u, 58u, 2048u, 64u) == 1);

  return 0;
}

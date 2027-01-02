/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC IEEE-754 (`--floatbv`) & Integer Formal Proof Harness for Campaign B:
 * On-Chip Continuous Latent Loop (`gdnRoMode = 1`), Two-Sided Adaptive Depth
 * (`BEL-1`), Division-Free Bellman Stopping (`BEL-2`), Period-p (p <= 3)
 * Residual-Tap Limit-Cycle `M-Cone` Bifurcation (`01.18`), and Lossless
 * `Latent -> DFlash` Tri-Epoch + Incremental `SGPT` Drift Handoff (`FLFS-4a`).
 *
 * Verification & 6 Red-Team Mutation Kill Targets:
 *   Baseline: cbmc --floatbv harness.c                           -> VERIFICATION SUCCESSFUL
 *   M1: -DMUTANT_GDN_RO_ADVANCE_COORDS                           -> VERIFICATION FAILED (rc=10)
 *   M2: -DMUTANT_NAIVE_LAYERSKIP_DROP_SPINE                      -> VERIFICATION FAILED (rc=10)
 *   M3: -DMUTANT_OVERLOOP_PAST_BELLMAN_KNEE                      -> VERIFICATION FAILED (rc=10)
 *   M4: -DMUTANT_IGNORE_PERIOD3_LIMIT_CYCLE                      -> VERIFICATION FAILED (rc=10)
 *   M5: -DMUTANT_ALLOW_UNGUARDED_MODEB_SPHERE_DRIFT              -> VERIFICATION FAILED (rc=10)
 *   M6: -DMUTANT_RISA_STATIC_SEED_PLAN_DRIFT                     -> VERIFICATION FAILED (rc=10)
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>

extern uint32_t nondet_uint(void);
extern int32_t nondet_int(void);
extern bool nondet_bool(void);
extern float nondet_float(void);

#define KONT_LATENT_VERDICT_CONTINUE   0u
#define KONT_LATENT_VERDICT_DFLASH     1u
#define KONT_LATENT_VERDICT_MCONE      2u
#define KONT_LATENT_VERDICT_FALLBACK   3u

/* ── 1. Two-Sided Adaptive Depth & `gdnRoMode = 1` Coordinate Conservation ─ */

typedef struct {
  uint32_t lower_rec_steps;
  uint32_t upper_rec_steps;
  uint32_t kv_pos;
  uint32_t rope_pos;
  uint32_t moe_bytes_read;
} kont_causal_coords_t;

static kont_causal_coords_t kont_step_two_sided_hybrid(
    uint32_t base_coord,
    uint32_t total_layers,
    uint32_t exit_layer,
    uint32_t latent_iters,
    uint32_t moe_layer_bytes,
    bool preserve_upper_spine,
    bool gdn_ro_mode_during_latent) {
  uint32_t eff_exit = (exit_layer < total_layers) ? exit_layer : total_layers;
  uint32_t iters = (latent_iters > 0u) ? latent_iters : 1u;
  uint32_t rec_delta;
#ifdef MUTANT_GDN_RO_ADVANCE_COORDS
  /* RED-TEAM M1: Naive in-place recurrence mutates gdnSteps on every latent step. */
  (void)gdn_ro_mode_during_latent;
  rec_delta = iters;
#else
  rec_delta = gdn_ro_mode_during_latent ? 1u : iters;
#endif

  uint32_t upper_delta;
#ifdef MUTANT_NAIVE_LAYERSKIP_DROP_SPINE
  /* RED-TEAM M2: Naive LayerSkip drops upper GDN/Conv1D spine when exit_layer < total_layers. */
  (void)preserve_upper_spine;
  upper_delta = (eff_exit < total_layers) ? 0u : rec_delta;
#else
  upper_delta = (eff_exit < total_layers && !preserve_upper_spine) ? 0u : rec_delta;
#endif

  kont_causal_coords_t out;
  out.lower_rec_steps = base_coord + rec_delta;
  out.upper_rec_steps = base_coord + upper_delta;
  out.kv_pos          = base_coord + 1u;
  out.rope_pos        = base_coord + 1u;
  out.moe_bytes_read  = eff_exit * moe_layer_bytes;
  return out;
}

/* ── 2. Exact Division-Free Bellman Stopping Criterion (`BEL-2`) ────────── */

static bool kont_bellman_latent_step_admissible(
    uint32_t verify_wave_cost,
    uint32_t current_latent_cost,
    uint32_t sram_step_cost,
    uint32_t current_accepted,
    uint32_t marginal_gain,
    uint32_t block_width) {
  if (current_accepted == 0u) return false;
  if (current_accepted + marginal_gain > block_width) return false;
#ifdef MUTANT_OVERLOOP_PAST_BELLMAN_KNEE
  /* RED-TEAM M3: Always continue whenever marginal_gain >= 0, ignoring Bellman knee! */
  (void)verify_wave_cost;
  (void)current_latent_cost;
  (void)sram_step_cost;
  return true;
#else
  uint32_t total_cost = verify_wave_cost + current_latent_cost;
  return (sram_step_cost * current_accepted) < (marginal_gain * total_cost);
#endif
}

/* ── 3. Mode-A/B RMS-Sphere Guard & Period-p (p <= 3) IEEE-754 Tap Guard ── */

static bool kont_latent_sphere_safe_f32(
    bool trained_adapter,
    float rms_cur,
    float rms_anchor,
    float max_drift_ratio) {
#ifdef MUTANT_ALLOW_UNGUARDED_MODEB_SPHERE_DRIFT
  /* RED-TEAM M5: Skip Mode-B RMS sphere drift check for untrained backbones. */
  (void)trained_adapter;
  (void)rms_cur;
  (void)rms_anchor;
  (void)max_drift_ratio;
  return true;
#else
  if (trained_adapter) return true;
  if (!(rms_cur > 0.0f) || !(rms_anchor > 0.0f) || !(max_drift_ratio >= 1.0f)) {
    return false;
  }
  /* Division-free IEEE-754 sphere envelope: rms_anchor <= rms_cur * max_drift_ratio
     AND rms_cur <= rms_anchor * max_drift_ratio. */
  return (rms_cur <= rms_anchor * max_drift_ratio) &&
         (rms_anchor <= rms_cur * max_drift_ratio);
#endif
}

static float kont_l2_sq2_f32(float a0, float a1, float b0, float b1) {
  float d0 = a0 - b0;
  float d1 = a1 - b1;
  return (d0 * d0) + (d1 * d1);
}

static uint32_t kont_latent_loop_verdict_f32(
    bool trained_adapter,
    float rms_cur,
    float rms_anchor,
    float max_drift_ratio,
    uint32_t step_idx,
    uint32_t max_steps,
    float cur0, float cur1,
    float p1_0, float p1_1,
    float p2_0, float p2_1,
    float p3_0, float p3_1,
    float cycle_eps_sq,
    uint32_t live_entropy_mbits,
    uint32_t calm_floor_mbits,
    bool bellman_admissible) {
  if (!kont_latent_sphere_safe_f32(trained_adapter, rms_cur, rms_anchor, max_drift_ratio)) {
    return KONT_LATENT_VERDICT_FALLBACK;
  }
  if (live_entropy_mbits <= calm_floor_mbits) {
    return KONT_LATENT_VERDICT_DFLASH;
  }
  bool cyc1 = (step_idx >= 1u) && (kont_l2_sq2_f32(cur0, cur1, p1_0, p1_1) <= cycle_eps_sq);
#ifdef MUTANT_IGNORE_PERIOD3_LIMIT_CYCLE
  /* RED-TEAM M4: Only checks period-1 fixed point, blind to period-2/3 limit cycles! */
  (void)p2_0; (void)p2_1; (void)p3_0; (void)p3_1;
  bool cyc2 = false;
  bool cyc3 = false;
#else
  bool cyc2 = (step_idx >= 2u) && (kont_l2_sq2_f32(cur0, cur1, p2_0, p2_1) <= cycle_eps_sq);
  bool cyc3 = (step_idx >= 3u) && (kont_l2_sq2_f32(cur0, cur1, p3_0, p3_1) <= cycle_eps_sq);
#endif
  if (cyc1 || cyc2 || cyc3 || (step_idx + 1u >= max_steps)) {
    return KONT_LATENT_VERDICT_MCONE;
  }
  if (!bellman_admissible) {
    return KONT_LATENT_VERDICT_DFLASH;
  }
  return KONT_LATENT_VERDICT_CONTINUE;
}

/* ── 4. Tri-Epoch Handoff & `RFC-0023 FLFS-4a` Mid-Denoising Delta Fault ── */

typedef struct {
  uint32_t kv_epoch;
  uint32_t gdn_epoch;
  uint32_t dflash_epoch;
  uint32_t mounted_blocks;
  uint32_t unmask_misses;
} kont_dflash_handoff_t;

static kont_dflash_handoff_t kont_dflash_tri_epoch_and_drift_handoff(
    uint32_t kv_epoch,
    uint32_t gdn_epoch,
    uint32_t dflash_epoch,
    uint32_t accepted_toks,
    uint32_t step_query_drift_milli,
    uint32_t seed_plan_radius_milli,
    uint32_t seed_mounted_blocks,
    uint32_t required_delta_blocks,
    uint32_t total_prefix_blocks) {
  assert(kv_epoch == gdn_epoch && gdn_epoch == dflash_epoch);
  kont_dflash_handoff_t out;
  out.kv_epoch     = kv_epoch + accepted_toks;
  out.gdn_epoch    = gdn_epoch + accepted_toks;
  out.dflash_epoch = dflash_epoch + accepted_toks;
  if (step_query_drift_milli > seed_plan_radius_milli) {
#ifdef MUTANT_RISA_STATIC_SEED_PLAN_DRIFT
    /* RED-TEAM M6: RISA static step-0 seed plan refuses incremental delta fault! */
    (void)total_prefix_blocks;
    out.mounted_blocks = seed_mounted_blocks;
    out.unmask_misses  = required_delta_blocks;
#else
    uint32_t tot = seed_mounted_blocks + required_delta_blocks;
    out.mounted_blocks = (tot <= total_prefix_blocks) ? tot : total_prefix_blocks;
    out.unmask_misses  = 0u;
#endif
  } else {
    out.mounted_blocks = seed_mounted_blocks;
    out.unmask_misses  = 0u;
  }
  return out;
}

int main(void) {
  /* Proof 1: Two-sided adaptive depth + `gdnRoMode = 1` exact coordinate lockstep. */
  {
    uint32_t base   = nondet_uint();
    uint32_t layers = nondet_uint();
    uint32_t exit_l = nondet_uint();
    uint32_t iters  = nondet_uint();
    uint32_t mbytes = 1024u;
    __CPROVER_assume(base <= 1000000u);
    __CPROVER_assume(layers >= 2u && layers <= 128u);
    __CPROVER_assume(exit_l >= 1u && exit_l <= layers);
    __CPROVER_assume(iters >= 2u && iters <= 16u);

    kont_causal_coords_t c = kont_step_two_sided_hybrid(
        base, layers, exit_l, iters, mbytes, true, true);
    assert(c.lower_rec_steps == base + 1u);
    assert(c.upper_rec_steps == base + 1u);
    assert(c.kv_pos          == base + 1u);
    assert(c.rope_pos        == base + 1u);
    if (exit_l < layers) {
      assert(c.moe_bytes_read < layers * mbytes);
    }
  }

  /* Proof 2: Division-free Bellman stopping criterion soundness & strict cost reduction. */
  {
    uint32_t verify_c = nondet_uint();
    uint32_t latent_c = nondet_uint();
    uint32_t step_c   = nondet_uint();
    uint32_t cur_acc  = nondet_uint();
    uint32_t gain     = nondet_uint();
    uint32_t width    = 16u;
    __CPROVER_assume(verify_c >= 16u && verify_c <= 255u);
    __CPROVER_assume(latent_c <= 127u);
    __CPROVER_assume(step_c >= 1u && step_c <= 63u);
    __CPROVER_assume(cur_acc >= 1u && cur_acc <= width);
    __CPROVER_assume(gain <= width - cur_acc);

    bool adm = kont_bellman_latent_step_admissible(
        verify_c, latent_c, step_c, cur_acc, gain, width);
    if (adm) {
      assert(gain > 0u);
      assert(cur_acc + gain <= width);
      assert((verify_c + latent_c + step_c) * cur_acc <
             (verify_c + latent_c) * (cur_acc + gain));
    } else if (gain == 0u) {
      assert((verify_c + latent_c + step_c) * cur_acc >
             (verify_c + latent_c) * cur_acc);
    }
  }

  /* Proof 3: Mode-B RMS sphere drift fail-closed & period-2/3 limit-cycle bifurcation. */
  {
    /* Mode-B upper sphere drift breach (1.35x > 1.15x) MUST fail closed to discrete token. */
    uint32_t v_drift_hi = kont_latent_loop_verdict_f32(
        false, 1.35f, 1.00f, 1.15f,
        1u, 6u,
        0.5f, 0.25f, 0.1f, 0.9f, 0.2f, 0.8f, 0.3f, 0.7f,
        1.0e-4f, 1800u, 900u, true);
    assert(v_drift_hi == KONT_LATENT_VERDICT_FALLBACK);

    /* Mode-B lower sphere collapse (0.80f < 1.00f / 1.15f) MUST fail closed to discrete token. */
    uint32_t v_drift_lo = kont_latent_loop_verdict_f32(
        false, 0.80f, 1.00f, 1.15f,
        1u, 6u,
        0.5f, 0.25f, 0.1f, 0.9f, 0.2f, 0.8f, 0.3f, 0.7f,
        1.0e-4f, 1800u, 900u, true);
    assert(v_drift_lo == KONT_LATENT_VERDICT_FALLBACK);

    /* Mode-A trained adapter may safely evolve across RMS shift (`trained_adapter = true`). */
    uint32_t v_mode_a = kont_latent_loop_verdict_f32(
        true, 1.35f, 1.00f, 1.15f,
        1u, 6u,
        0.5f, 0.25f, 0.1f, 0.9f, 0.2f, 0.8f, 0.3f, 0.7f,
        1.0e-4f, 1800u, 900u, true);
    assert(v_mode_a == KONT_LATENT_VERDICT_CONTINUE);

    /* Concrete period-3 float32 limit cycle: h_3 == h_0 while h_3 != h_2 and h_3 != h_1. */
    uint32_t v_p3 = kont_latent_loop_verdict_f32(
        false, 1.05f, 1.00f, 1.15f,
        3u, 6u,
        1.0f, 0.0f,       /* cur (step 3) */
        -0.5f, 0.866f,    /* prev1 (step 2) */
        -0.5f, -0.866f,   /* prev2 (step 1) */
        1.0001f, -0.0001f,/* prev3 (step 0) -> dist^2 = 2e-8 <= 1e-4 */
        1.0e-4f, 1800u, 900u, true);
    assert(v_p3 == KONT_LATENT_VERDICT_MCONE);
  }

  /* Proof 4: Atomic Tri-Epoch `Latent -> DFlash` handoff + `RFC-0023 FLFS-4a` delta fault. */
  {
    uint32_t ep       = nondet_uint();
    uint32_t acc_toks = nondet_uint();
    uint32_t drift    = nondet_uint();
    uint32_t radius   = 16u;
    uint32_t seed_blk = 16u;
    uint32_t delta_b  = nondet_uint();
    uint32_t tot_blk  = 1024u;
    __CPROVER_assume(ep <= 1000000u);
    __CPROVER_assume(acc_toks >= 1u && acc_toks <= 32u);
    __CPROVER_assume(drift <= 200u);
    __CPROVER_assume(delta_b >= 1u && delta_b <= 32u);

    kont_dflash_handoff_t h = kont_dflash_tri_epoch_and_drift_handoff(
        ep, ep, ep, acc_toks, drift, radius, seed_blk, delta_b, tot_blk);
    assert(h.kv_epoch == ep + acc_toks);
    assert(h.gdn_epoch == h.kv_epoch);
    assert(h.dflash_epoch == h.kv_epoch);
    assert(h.unmask_misses == 0u);
    assert(h.mounted_blocks < tot_blk);
    if (drift > radius) {
      assert(h.mounted_blocks == seed_blk + delta_b);
    } else {
      assert(h.mounted_blocks == seed_blk);
    }
  }

  return 0;
}

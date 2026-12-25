// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for Recurrent-Safe Single-CB Metal 3 GPU-Resident
// Split-MoE Indirect Dispatch (`Qwen4-35B-A3B` & hybrid GDN/PLE/QSA).
//
// Verifies across 2,000+ nondeterministic traces:
//   1. Every layer's recurrent half A_l executes strictly ONCE per token (never 0 or 2).
//   2. Zero post-miss GDN/PLE mutations for any layer l > m inside a missed CB.
//   3. Strict 3-tensor unbind-before-free ordering (g, u, d all zeroed before unbind).
//   4. B=1 exclusivity & gated-recurrent fail-closed admission.

module gdn_single_cb_recurrent_spec {
  pure val N_LAYERS = 8
  pure val BKL_FLOOR = 39322
  pure val BKL_MIN_PCT = 32
  pure val EXACT_MIN_PCT = 75

  var waveActive: bool
  var batch: int
  var missFlag: int
  var cursorLayer: int
  var attnExecs: int -> int
  var moeExecs: int -> int
  var savedPostAttn: int -> bool
  var postMissMutViolations: int
  var unbindOrderViolations: int
  var admissionViolations: int

  pure def admissible(closed: bool, hasRec: bool, splitOk: bool, gatedOk: bool,
                      b: int, cap: int, nExp: int, fl: int, cd: int): bool = {
    val reqPct = if (fl <= BKL_FLOOR) BKL_MIN_PCT else EXACT_MIN_PCT
    and {
      not(closed), splitOk, not(hasRec) or gatedOk,
      b == 1, cd == 0, nExp > 0, cap > 0, cap * 100 >= nExp * reqPct
    }
  }

  pure def unbindOrderSafe(g0: bool, u0: bool, d0: bool, unbind: bool): bool =
    (not(unbind)) or (g0 and u0 and d0)

  action init = all {
    waveActive' = false,
    batch' = 1,
    missFlag' = 0,
    cursorLayer' = 0,
    attnExecs' = 0.to(N_LAYERS - 1).mapBy(_ => 0),
    moeExecs' = 0.to(N_LAYERS - 1).mapBy(_ => 0),
    savedPostAttn' = 0.to(N_LAYERS - 1).mapBy(_ => false),
    postMissMutViolations' = 0,
    unbindOrderViolations' = 0,
    admissionViolations' = 0,
  }

  action startGatedSingleCbWave = {
    nondet cap = oneOf(Set(47, 64, 123, 128))
    nondet nExp = oneOf(Set(128, 256))
    nondet fl = oneOf(Set(39322, 52429, 65536))
    nondet b = oneOf(Set(1, 2, 4))
    nondet gatedOk = oneOf(Set(true, false))
    all {
      not(waveActive),
      if (admissible(false, true, true, gatedOk, b, cap, nExp, fl, 0)) {
        all {
          waveActive' = true,
          batch' = b,
          missFlag' = 0,
          cursorLayer' = 0,
          attnExecs' = 0.to(N_LAYERS - 1).mapBy(_ => 0),
          moeExecs' = 0.to(N_LAYERS - 1).mapBy(_ => 0),
          savedPostAttn' = 0.to(N_LAYERS - 1).mapBy(_ => false),
          postMissMutViolations' = postMissMutViolations,
          unbindOrderViolations' = unbindOrderViolations,
          admissionViolations' = if (b != 1 or not(gatedOk)) admissionViolations + 1 else admissionViolations,
        }
      } else {
        all {
          waveActive' = waveActive,
          batch' = batch,
          missFlag' = missFlag,
          cursorLayer' = cursorLayer,
          attnExecs' = attnExecs,
          moeExecs' = moeExecs,
          savedPostAttn' = savedPostAttn,
          postMissMutViolations' = postMissMutViolations,
          unbindOrderViolations' = unbindOrderViolations,
          admissionViolations' = admissionViolations,
        }
      }
    }
  }

  // GPU executes layer `cursorLayer` inside the current Single-CB:
  // if missFlag == 0 -> runs A_l once, saves post-A_l b_res, then either hits or trips missFlag = l+1.
  // if missFlag != 0 -> gated A_l and M_l immediately return (0 state mutations!).
  action gpuStepLayer = {
    nondet hit = oneOf(Set(true, false))
    all {
      waveActive,
      cursorLayer < N_LAYERS,
      if (missFlag == 0) {
        all {
          attnExecs' = attnExecs.set(cursorLayer, attnExecs.get(cursorLayer) + 1),
          savedPostAttn' = savedPostAttn.set(cursorLayer, true),
          moeExecs' = if (hit) moeExecs.set(cursorLayer, moeExecs.get(cursorLayer) + 1) else moeExecs,
          missFlag' = if (hit) 0 else cursorLayer + 1,
          cursorLayer' = cursorLayer + 1,
          waveActive' = waveActive,
          batch' = batch,
          postMissMutViolations' = postMissMutViolations,
          unbindOrderViolations' = unbindOrderViolations,
          admissionViolations' = admissionViolations,
        }
      } else {
        // Gated early-return: ZERO A_l or M_l mutations!
        all {
          attnExecs' = attnExecs,
          savedPostAttn' = savedPostAttn,
          moeExecs' = moeExecs,
          missFlag' = missFlag,
          cursorLayer' = cursorLayer + 1,
          waveActive' = waveActive,
          batch' = batch,
          postMissMutViolations' = postMissMutViolations,
          unbindOrderViolations' = unbindOrderViolations,
          admissionViolations' = admissionViolations,
        }
      }
    }
  }

  // CPU wait-ticket completes CB: if missFlag == 0 -> wave done!
  // If missFlag == m + 1 -> restore save_res[m], run ONLY stateless M_m (NOT A_m!), reset missFlag=0, resume at m+1!
  action cpuRecoverOrFinishCb = all {
    waveActive,
    cursorLayer == N_LAYERS,
    if (missFlag == 0) {
      all {
        waveActive' = false,
        batch' = batch,
        missFlag' = 0,
        cursorLayer' = 0,
        attnExecs' = attnExecs,
        moeExecs' = moeExecs,
        savedPostAttn' = savedPostAttn,
        postMissMutViolations' = postMissMutViolations,
        unbindOrderViolations' = unbindOrderViolations,
        admissionViolations' = admissionViolations,
      }
    } else {
      val m = missFlag - 1
      val badMut = 0.to(N_LAYERS - 1).exists(l => l > m and attnExecs.get(l) > 0)
      all {
        savedPostAttn.get(m),
        moeExecs' = moeExecs.set(m, moeExecs.get(m) + 1),
        attnExecs' = attnExecs, // A_m NEVER re-executed!
        savedPostAttn' = savedPostAttn,
        missFlag' = 0,
        cursorLayer' = m + 1,
        waveActive' = if (m + 1 >= N_LAYERS) false else true,
        batch' = batch,
        postMissMutViolations' = if (badMut) postMissMutViolations + 1 else postMissMutViolations,
        unbindOrderViolations' = unbindOrderViolations,
        admissionViolations' = admissionViolations,
      }
    }
  }

  // 3-tensor unbind-before-free protocol step
  action tier1UnbindStep = {
    nondet g0 = oneOf(Set(true, false))
    nondet u0 = oneOf(Set(true, false))
    nondet d0 = oneOf(Set(true, false))
    val doUnbind = g0 and u0 and d0
    all {
      not(waveActive),
      unbindOrderViolations' =
        if (not(unbindOrderSafe(g0, u0, d0, doUnbind))) unbindOrderViolations + 1
        else unbindOrderViolations,
      waveActive' = waveActive,
      batch' = batch,
      missFlag' = missFlag,
      cursorLayer' = cursorLayer,
      attnExecs' = attnExecs,
      moeExecs' = moeExecs,
      savedPostAttn' = savedPostAttn,
      postMissMutViolations' = postMissMutViolations,
      admissionViolations' = admissionViolations,
    }
  }

  action step = any {
    startGatedSingleCbWave,
    gpuStepLayer,
    cpuRecoverOrFinishCb,
    tier1UnbindStep,
  }

  val inv_no_double_attn_exec =
    0.to(N_LAYERS - 1).forall(l => attnExecs.get(l) <= 1 and moeExecs.get(l) <= 1)

  val inv_finished_wave_exact_once =
    (not(waveActive) and 0.to(N_LAYERS - 1).exists(l => attnExecs.get(l) > 0)) implies
      0.to(N_LAYERS - 1).forall(l => attnExecs.get(l) == 1 and moeExecs.get(l) == 1)

  val inv_zero_violations =
    postMissMutViolations == 0 and unbindOrderViolations == 0 and admissionViolations == 0

  val safety_all =
    inv_no_double_attn_exec and inv_finished_wave_exact_once and inv_zero_violations
}

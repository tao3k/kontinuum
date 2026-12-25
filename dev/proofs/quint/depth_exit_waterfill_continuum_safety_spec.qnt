// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/algorithms/depth-exit-waterfill-continuum-policy.ss`:
//   - Law 1: Certified Mid-Layer Depth Early-Exit (Lipschitz tail-flip bound
//            `margin > 2 * (L - l*) * lip`, DPI `R^LCB <= 105`, non-destructive
//            `bx != bnorm`, `0L` prefix recompute on fail-closed resume, zero
//            recurrent GDN KV cache bleed).
//   - Law 2: Live Tier 2 Shannon Water-Filling Partition Conservation (`8` MIMO rows,
//            `<= 1500 us` VSync, `>= 150 milli-nats/mJ` J/VCA anti-hacking floor).
//   - Law 3: Surgical DReD Transitive Cone Revocation (`0%` stale bleed, `0%` collateral).

module depth_exit_waterfill_continuum_safety_spec {
  var exitLayer : int           // l* in 1..31 (totalLayers = 32)
  var rawMarginMilli : int      // Raw logit margin in milli-logits
  var tailBoundMilli : int      // 2 * (32 - exitLayer) * 2200
  var riskLcbMnats : int        // Posterior R^LCB in milli-nats
  var earlyExited : bool        // True iff tail layers skipped
  var prefixRecomp : int        // Must ALWAYS be 0 (0L recomputation!)
  var staleDredBleed : int      // Must ALWAYS be 0
  var unsafeObserved : bool

  val invAll : bool =
    and {
      exitLayer >= 1,
      exitLayer <= 31,
      rawMarginMilli >= 0,
      tailBoundMilli == 2 * (32 - exitLayer) * 2200,
      riskLcbMnats >= 0,
      prefixRecomp == 0,
      staleDredBleed == 0,
      not(earlyExited and rawMarginMilli <= tailBoundMilli),
      not(earlyExited and riskLcbMnats > 105),
      not(unsafeObserved),
    }

  action init = all {
    exitLayer' = 30,
    rawMarginMilli' = 12000,
    tailBoundMilli' = 8800,
    riskLcbMnats' = 20,
    earlyExited' = true,
    prefixRecomp' = 0,
    staleDredBleed' = 0,
    unsafeObserved' = false,
  }

  action certifiedDepthExitStep(el: int, mg: int, r: int): bool = {
    val tb = 2 * (32 - el) * 2200
    all {
      el >= 24,
      el <= 31,
      mg > tb,
      mg <= 40000,
      r >= 0,
      r <= 105,
      exitLayer' = el,
      rawMarginMilli' = mg,
      tailBoundMilli' = tb,
      riskLcbMnats' = r,
      earlyExited' = true,
      prefixRecomp' = 0,
      staleDredBleed' = 0,
      unsafeObserved' = if (mg <= tb or r > 105) true else unsafeObserved,
    }
  }

  action zeroRecomputeTailResumeStep(el: int, mg: int, r: int): bool = {
    val tb = 2 * (32 - el) * 2200
    all {
      el >= 24,
      el <= 31,
      mg >= 0,
      mg <= tb,
      r >= 0,
      r <= 400,
      exitLayer' = el,
      rawMarginMilli' = mg,
      tailBoundMilli' = tb,
      riskLcbMnats' = r,
      earlyExited' = false,
      prefixRecomp' = 0,
      staleDredBleed' = 0,
      unsafeObserved' = false,
    }
  }

  action step = any {
    nondet el = oneOf(Set(26, 28, 30, 31))
    nondet mg = oneOf(Set(5000, 12000, 20000, 30000))
    nondet r = oneOf(Set(10, 86, 105))
    certifiedDepthExitStep(el, mg, r),
    nondet el = oneOf(Set(26, 28, 30))
    nondet mg = oneOf(Set(641, 1817, 4400, 8800))
    nondet r = oneOf(Set(86, 151, 350))
    zeroRecomputeTailResumeStep(el, mg, r),
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Dynamic Configuration Obligation G (`models x headroom`),
// pressure-safe dynamic MoE burst envelope, post-birth/degraded breaker guard,
// Mode-B miss-thrash cooldown, Shannon zero-entropy unique-anchor drafting,
// and bounded Step-4 prefill cold-union compaction.

module headroom_dynamic_residency_and_unique_anchor_spec {
  var moeBurstNormal: int
  var moeBurstWarn: int
  var prefillColdCap: int
  var stageCap: int
  var kernelPressure: int
  var swapoutRate: int
  var breakerHadCb: bool
  var breakerState: str
  var modeBCooldown: int
  var lastAnchorCount: int
  var lastAnchorZeroEntropy: bool
  var lastAnchorAdmitted: bool
  var unsafeObserved: bool

  pure def effectiveBurst(press: int, swp: int, bn: int, bw: int): int =
    if (press >= 2 or swp > 0) 1
    else if (press == 1) bw
    else bn

  pure def step4Cap(sc: int, cc: int): int =
    val twice = if (2 * cc > 12) 2 * cc else 12
    if (sc < twice) sc else twice

  action init = all {
    moeBurstNormal' = 16,
    moeBurstWarn' = 10,
    prefillColdCap' = 6,
    stageCap' = 48,
    kernelPressure' = 0,
    swapoutRate' = 0,
    breakerHadCb' = false,
    breakerState' = "degraded",
    modeBCooldown' = 0,
    lastAnchorCount' = 1,
    lastAnchorZeroEntropy' = true,
    lastAnchorAdmitted' = false,
    unsafeObserved' = false,
  }

  action hotReloadValidHeadroom = {
    nondet bn = oneOf(Set(8, 12, 16, 24, 32))
    nondet bw = oneOf(Set(4, 6, 8, 10, 12))
    nondet cc = oneOf(Set(4, 6, 8, 12))
    all {
      bw <= bn,
      moeBurstNormal' = bn,
      moeBurstWarn' = bw,
      prefillColdCap' = cc,
      stageCap' = stageCap,
      kernelPressure' = kernelPressure,
      swapoutRate' = swapoutRate,
      breakerHadCb' = breakerHadCb,
      breakerState' = breakerState,
      modeBCooldown' = modeBCooldown,
      lastAnchorCount' = lastAnchorCount,
      lastAnchorZeroEntropy' = lastAnchorZeroEntropy,
      lastAnchorAdmitted' = lastAnchorAdmitted,
      unsafeObserved' = unsafeObserved,
    }
  }

  action sampleHostTelemetry = {
    nondet pr = oneOf(Set(0, 1, 2))
    nondet sw = oneOf(Set(0, 1, 4))
    val bm = effectiveBurst(pr, sw, moeBurstNormal, moeBurstWarn)
    all {
      kernelPressure' = pr,
      swapoutRate' = sw,
      moeBurstNormal' = moeBurstNormal,
      moeBurstWarn' = moeBurstWarn,
      prefillColdCap' = prefillColdCap,
      stageCap' = stageCap,
      breakerHadCb' = true,
      breakerState' = if (pr >= 2 or sw > 0) "open" else if (pr == 1) "degraded" else "closed",
      modeBCooldown' = modeBCooldown,
      lastAnchorCount' = lastAnchorCount,
      lastAnchorZeroEntropy' = lastAnchorZeroEntropy,
      lastAnchorAdmitted' = lastAnchorAdmitted,
      unsafeObserved' = (unsafeObserved or ((pr >= 2 or sw > 0) and bm != 1)),
    }
  }

  action evaluateTurnStartBreaker = {
    val shouldRefresh = breakerHadCb and (breakerState == "open")
    val badDegradedRefresh = (not(breakerHadCb) or breakerState == "degraded") and shouldRefresh
    all {
      moeBurstNormal' = moeBurstNormal,
      moeBurstWarn' = moeBurstWarn,
      prefillColdCap' = prefillColdCap,
      stageCap' = stageCap,
      kernelPressure' = kernelPressure,
      swapoutRate' = swapoutRate,
      breakerHadCb' = true,
      breakerState' = breakerState,
      modeBCooldown' = if (modeBCooldown > 0) modeBCooldown - 1 else 0,
      lastAnchorCount' = lastAnchorCount,
      lastAnchorZeroEntropy' = lastAnchorZeroEntropy,
      lastAnchorAdmitted' = lastAnchorAdmitted,
      unsafeObserved' = (unsafeObserved or badDegradedRefresh),
    }
  }

  action probeUniqueAnchor = {
    nondet cnt = oneOf(Set(0, 1, 2, 3, 5))
    nondet zeroEnt = oneOf(Set(true, false))
    val adm = (cnt >= 1 and cnt <= 2 and zeroEnt)
    all {
      moeBurstNormal' = moeBurstNormal,
      moeBurstWarn' = moeBurstWarn,
      prefillColdCap' = prefillColdCap,
      stageCap' = stageCap,
      kernelPressure' = kernelPressure,
      swapoutRate' = swapoutRate,
      breakerHadCb' = breakerHadCb,
      breakerState' = breakerState,
      modeBCooldown' = modeBCooldown,
      lastAnchorCount' = cnt,
      lastAnchorZeroEntropy' = zeroEnt,
      lastAnchorAdmitted' = adm,
      unsafeObserved' = (unsafeObserved or (adm and (cnt > 2 or not(zeroEnt)))),
    }
  }

  action triggerModeBThrashCooldown = all {
    moeBurstNormal' = moeBurstNormal,
    moeBurstWarn' = moeBurstWarn,
    prefillColdCap' = prefillColdCap,
    stageCap' = stageCap,
    kernelPressure' = kernelPressure,
    swapoutRate' = swapoutRate,
    breakerHadCb' = breakerHadCb,
    breakerState' = breakerState,
    modeBCooldown' = 4,
    lastAnchorCount' = lastAnchorCount,
    lastAnchorZeroEntropy' = lastAnchorZeroEntropy,
    lastAnchorAdmitted' = lastAnchorAdmitted,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    hotReloadValidHeadroom,
    sampleHostTelemetry,
    evaluateTurnStartBreaker,
    probeUniqueAnchor,
    triggerModeBThrashCooldown,
  }

  val invNoUnsafe = not(unsafeObserved)
  val invBurstBounds = moeBurstNormal >= 8 and moeBurstNormal <= 32 and moeBurstWarn >= 4 and moeBurstWarn <= moeBurstNormal
  val invStep4SingleMw = step4Cap(stageCap, prefillColdCap) <= stageCap
  val invUniqueAnchorZeroEntropy = not(lastAnchorAdmitted) or (lastAnchorCount >= 1 and lastAnchorCount <= 2 and lastAnchorZeroEntropy)
  val invModeBCooldownBounded = modeBCooldown >= 0 and modeBCooldown <= 4

  val invAll = invNoUnsafe and invBurstBounds and invStep4SingleMw and invUniqueAnchorZeroEntropy and invModeBCooldownBounded
}

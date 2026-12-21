// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `SMH-1`:
//   - Shannon Renewal-Reward Adaptive MTP Horizon (`shannonMtpAdaptiveWidth`)
//   - Split-Ind Over-RAM Adaptive ROI Policy Selection
//   - 3-Tensor Disjoint-Slice N:M Actor Staging & `cnt >= 1` Async Evict Decoupling
//   - Zero-Extra-RAM Cross-Layer Tier-2 Pre-Wired Staging Ring L2 Victim Cache
//
// Run: `quint run --max-samples=2000 --max-steps=80 --invariant=invAll \
//        dev/proofs/quint/shannon-entropy-bpat/shannon_mtp_horizon_and_staging_ring_spec.qnt`

module shannon_mtp_horizon_and_staging_ring_spec {
  pure val STAGE_CAP = 8
  pure val N_LAYERS = 4
  pure val N_EXPERTS = 16
  pure val HW_CAP = 4
  pure val MAX_ROLLOUT = 3

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def renewalGain(pStep: int, cPrev: int, deltaBp: int, ePrev: int): bool =
    pStep * cPrev > deltaBp * ePrev

  pure def adaptiveMtpWidth(pBp: int, deltaBp: int, hwCap: int, maxRollout: int): int = {
    val effP = min2(10000, max2(0, pBp))
    val maxW = min2(maxRollout, max2(1, hwCap) - 1)
    // Unrolled exact loop for maxW <= 4
    val ok1 = (maxW >= 1) and renewalGain(effP, 10000, deltaBp, 10000)
    val e1 = 10000 + effP
    val c1 = 10000 + deltaBp
    val p2 = (effP * effP) / 10000
    val ok2 = ok1 and (maxW >= 2) and renewalGain(p2, c1, deltaBp, e1)
    val e2 = e1 + p2
    val c2 = c1 + deltaBp
    val p3 = (p2 * effP) / 10000
    val ok3 = ok2 and (maxW >= 3) and renewalGain(p3, c2, deltaBp, e2)
    if (ok3) 4 else if (ok2) 3 else if (ok1) 2 else 1
  }

  pure def threeTensorFanout(missCnt: int, hostProcs: int, copyEvict: bool): int =
    if (missCnt <= 0) 0
    else if (copyEvict) 1
    else min2(3 * missCnt, max2(1, hostProcs))

  var waveEp: int
  var completedEp: int
  var pBp: int
  var deltaBp: int
  var curWidth: int
  var splitIndReady: bool
  var hasEvictActor: bool
  var lastFanout: int
  var lastCopyEvict: bool
  var extraWiredBytes: int
  var ringLayer: int -> int
  var ringEid: int -> int
  var ringEp: int -> int
  var clockHand: int
  var ringHits: int
  var ringMisses: int
  var warViolations: int
  var censoredViolations: int

  action init = all {
    waveEp' = 0,
    completedEp' = 0,
    pBp' = 5000,
    deltaBp' = 4000,
    curWidth' = 2,
    splitIndReady' = true,
    hasEvictActor' = true,
    lastFanout' = 0,
    lastCopyEvict' = false,
    extraWiredBytes' = 0,
    ringLayer' = 0.to(STAGE_CAP - 1).mapBy(_ => -1),
    ringEid' = 0.to(STAGE_CAP - 1).mapBy(_ => -1),
    ringEp' = 0.to(STAGE_CAP - 1).mapBy(_ => 0),
    clockHand' = 0,
    ringHits' = 0,
    ringMisses' = 0,
    warViolations' = 0,
    censoredViolations' = 0
  }

  action stepObserveMtpWave = {
    nondet nextP = oneOf(Set(1500, 2500, 5000, 6500, 8000, 9500, 10000))
    nondet nextD = oneOf(Set(1800, 2800, 3800, 4900))
    nondet dr = oneOf(Set(1, 2, 3))
    nondet nAcc = oneOf(1.to(dr + 1))
    val passed = min2(dr, nAcc - 1)
    val tested = min2(dr, max2(1, nAcc))
    val badCensored = not (0 <= passed and passed <= tested and tested <= dr and tested >= 1)
    val w = adaptiveMtpWidth(nextP, nextD, HW_CAP, MAX_ROLLOUT)
    all {
      pBp' = nextP,
      deltaBp' = nextD,
      curWidth' = w,
      censoredViolations' = if (badCensored) censoredViolations + 1 else censoredViolations,
      waveEp' = waveEp,
      completedEp' = completedEp,
      splitIndReady' = splitIndReady,
      hasEvictActor' = hasEvictActor,
      lastFanout' = lastFanout,
      lastCopyEvict' = lastCopyEvict,
      extraWiredBytes' = extraWiredBytes,
      ringLayer' = ringLayer,
      ringEid' = ringEid,
      ringEp' = ringEp,
      clockHand' = clockHand,
      ringHits' = ringHits,
      ringMisses' = ringMisses,
      warViolations' = warViolations
    }
  }

  action stepCompleteGpu = all {
    completedEp' = waveEp,
    waveEp' = waveEp,
    pBp' = pBp,
    deltaBp' = deltaBp,
    curWidth' = curWidth,
    splitIndReady' = splitIndReady,
    hasEvictActor' = hasEvictActor,
    lastFanout' = lastFanout,
    lastCopyEvict' = lastCopyEvict,
    extraWiredBytes' = extraWiredBytes,
    ringLayer' = ringLayer,
    ringEid' = ringEid,
    ringEp' = ringEp,
    clockHand' = clockHand,
    ringHits' = ringHits,
    ringMisses' = ringMisses,
    warViolations' = warViolations,
    censoredViolations' = censoredViolations
  }

  action stepStageRingAccess = {
    nondet li = oneOf(0.to(N_LAYERS - 1))
    nondet eid = oneOf(0.to(N_EXPERTS - 1))
    nondet procs = oneOf(Set(1, 4, 8, 12))
    nondet evActor = oneOf(Set(true, false))
    val hitSlots = 0.to(STAGE_CAP - 1).filter(s => ringLayer.get(s) == li and ringEid.get(s) == eid)
    val isHit = hitSlots.size() > 0
    val nextEp = waveEp + 1
    if (isHit) {
      all {
        waveEp' = nextEp,
        completedEp' = completedEp,
        ringHits' = ringHits + 1,
        ringMisses' = ringMisses,
        lastFanout' = 0,
        lastCopyEvict' = false,
        hasEvictActor' = evActor,
        ringLayer' = ringLayer,
        ringEid' = ringEid,
        ringEp' = ringEp,
        clockHand' = clockHand,
        pBp' = pBp,
        deltaBp' = deltaBp,
        curWidth' = curWidth,
        splitIndReady' = splitIndReady,
        extraWiredBytes' = extraWiredBytes,
        warViolations' = warViolations,
        censoredViolations' = censoredViolations
      }
    } else {
      val safeSlots = 0.to(STAGE_CAP - 1).filter(s => ringEp.get(s) <= completedEp)
      if (safeSlots.size() == 0) {
        // Must wait for GPU completion before overwriting any in-flight slot (fail-closed!)
        stepCompleteGpu
      } else {
        nondet vic = oneOf(safeSlots)
        val copyEv = not(evActor)
        val fan = threeTensorFanout(1, procs, copyEv)
        val warBad = ringEp.get(vic) > completedEp
        all {
          waveEp' = nextEp,
          completedEp' = completedEp,
          ringLayer' = ringLayer.set(vic, li),
          ringEid' = ringEid.set(vic, eid),
          ringEp' = ringEp.set(vic, nextEp),
          clockHand' = (vic + 1) % STAGE_CAP,
          ringHits' = ringHits,
          ringMisses' = ringMisses + 1,
          hasEvictActor' = evActor,
          lastCopyEvict' = copyEv,
          lastFanout' = fan,
          warViolations' = if (warBad) warViolations + 1 else warViolations,
          pBp' = pBp,
          deltaBp' = deltaBp,
          curWidth' = curWidth,
          splitIndReady' = splitIndReady,
          extraWiredBytes' = extraWiredBytes,
          censoredViolations' = censoredViolations
        }
      }
    }
  }

  action step = any {
    stepObserveMtpWave,
    stepStageRingAccess,
    stepCompleteGpu
  }

  val invWidthBounded =
    curWidth >= 1 and curWidth <= HW_CAP and curWidth <= 1 + MAX_ROLLOUT

  val invHighEntropyContracts =
    (pBp <= deltaBp) implies (curWidth == 1)

  val invZeroExtraWiredRam =
    extraWiredBytes == 0

  val invZeroWarViolations =
    warViolations == 0 and censoredViolations == 0

  val invCe8SerializedWhenCopyEvict =
    lastCopyEvict implies (lastFanout <= 1)

  val invClockHandBounded =
    clockHand >= 0 and clockHand < STAGE_CAP

  val invAll =
    invWidthBounded and
    invHighEntropyContracts and
    invZeroExtraWiredRam and
    invZeroWarViolations and
    invCe8SerializedWhenCopyEvict and
    invClockHandBounded
}

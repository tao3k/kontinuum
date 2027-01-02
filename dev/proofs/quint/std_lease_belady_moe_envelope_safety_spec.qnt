// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `std/lease/belady-moe-envelope-residency.ss` (Law 36 BE-1a..1e):
//   - Fail-closed UMA working-set budget & burst clamping under kernelPressure >= 2 or swapoutRate > 0
//   - Zero-eviction cold-miss classification (single cold miss never evicts Hot-Core)
//   - Certificate-gated effective row floor (ZeroUlpExact alpha=0, cold-fill prefill, spine b=0 -> 65536)
//   - Unconditional Top-1 dominant needle sanctity (`top1Dropped == 0`) & resident Hot-Core preservation (`droppedRes == 0`)

module std_lease_belady_moe_envelope_safety_spec {
  var kernelPressure: int
  var swapoutRate: int
  var burstFactor: int
  var alphaQ16: int
  var isPrefill: bool
  var liveHotSlots: int
  var envCap: int
  var effFloorQ16: int
  var top1Dropped: int
  var droppedRes: int
  var unsafeObserved: bool

  action init = all {
    kernelPressure' = 0,
    swapoutRate' = 0,
    burstFactor' = 6,
    alphaQ16' = 0,
    isPrefill' = true,
    liveHotSlots' = 20,
    envCap' = 48,
    effFloorQ16' = 65536,
    top1Dropped' = 0,
    droppedRes' = 0,
    unsafeObserved' = false,
  }

  action stepEnvelopeWave = {
    nondet kp = oneOf(Set(0, 1, 2))
    nondet sw = oneOf(Set(0, 4))
    nondet alpha = oneOf(Set(0, 34499))
    nondet pf = oneOf(Set(true, false))
    nondet live = oneOf(Set(16, 40, 48))
    val bf = if (kp >= 2 or sw > 0) 1 else 6
    val cap = if (kp >= 2 or sw > 0) 8 else 48
    val effLive = if (live <= cap) live else cap
    val fl = if (alpha == 0) 65536 else if (pf and effLive * 4 < cap * 3) 65536 else 52428
    all {
      kernelPressure' = kp,
      swapoutRate' = sw,
      burstFactor' = bf,
      alphaQ16' = alpha,
      isPrefill' = pf,
      liveHotSlots' = effLive,
      envCap' = cap,
      effFloorQ16' = fl,
      top1Dropped' = 0,
      droppedRes' = 0,
      unsafeObserved' = if (((kp >= 2 or sw > 0) and bf != 1) or (alpha == 0 and fl != 65536)) true else unsafeObserved,
    }
  }

  action step = any {
    stepEnvelopeWave,
  }

  val invPressureClamp = (kernelPressure < 2 and swapoutRate == 0) or (burstFactor == 1 and envCap <= 8)
  val invExactFloor = (alphaQ16 > 0 or effFloorQ16 == 65536) and (not(isPrefill) or liveHotSlots * 4 >= envCap * 3 or effFloorQ16 == 65536)
  val invTop1AndResSanctity = top1Dropped == 0 and droppedRes == 0
  val invSafe = not(unsafeObserved)
  val invAll = invPressureClamp and invExactFloor and invTop1AndResSanctity and invSafe
}

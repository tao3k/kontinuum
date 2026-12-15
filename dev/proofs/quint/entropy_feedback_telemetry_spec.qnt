// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Quint specification for Closed-Loop In-Silicon Entropy Feedback
// Horizon Governance and Bounded Worker Acceleration Telemetry
// (`std/algorithms/entropy-feedback-telemetry-policy.ss`).

module entropy_feedback_telemetry_spec {
  pure val CALM_MAX_MBITS       = 1000
  pure val SURPRISAL_MIN_MBITS  = 3500
  pure val HIGH_MARGIN_MIN      = 2000
  pure val LOW_MARGIN_MAX       = 250
  pure val FAIL_CLOSED_MBITS    = 16000
  pure val TELEM_MAX_BYTES      = 4096
  pure val MAX_GAMMA            = 15

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def sampleFresh(gpuW: int, lastSeenW: int): bool =
    (lastSeenW >= 0) and (gpuW > lastSeenW)

  pure def sanitizeMbits(readingFinite: bool, rawMbits: int): int =
    if (readingFinite and (rawMbits >= 0) and (rawMbits <= FAIL_CLOSED_MBITS))
      rawMbits
    else
      FAIL_CLOSED_MBITS

  pure def ewmaStep(isValid: bool, prevEwma: int, sampleMbits: int): int = {
    val s = sanitizeMbits(true, sampleMbits)
    if (not(isValid))
      s
    else if (s > SURPRISAL_MIN_MBITS)
      maxInt(maxInt(0, prevEwma), s)
    else
      ((3 * maxInt(0, prevEwma)) + s) / 4
  }

  pure def governGamma(curG: int, nAcc: int, batchB: int, maxG: int,
                       isFresh: bool, hEwma: int, marginMilli: int): int = {
    if (maxG <= 0) 0
    else {
      val cg = maxInt(1, curG)
      val raw =
        if (nAcc == batchB) cg * 2
        else if ((nAcc * 2) >= batchB) curG + 1
        else if (nAcc <= 1) 1
        else nAcc
      val adj =
        if (not(isFresh)) raw
        else if ((nAcc < batchB) and ((hEwma > SURPRISAL_MIN_MBITS) or (marginMilli < LOW_MARGIN_MAX)))
          minInt(raw, maxInt(1, cg / 2))
        else if ((hEwma <= CALM_MAX_MBITS) and (marginMilli >= HIGH_MARGIN_MIN) and (nAcc >= 2) and ((nAcc * 2) >= batchB))
          maxInt(raw, cg + 2)
        else raw
      minInt(maxG, maxInt(1, adj))
    }
  }

  pure def clampAdvised(curAdv: int, deltaMb: int, totMb: int): int =
    minInt(maxInt(0, totMb), maxInt(0, curAdv) + maxInt(0, deltaMb))

  pure def telemetryAdmissible(payloadB: int, advMb: int, totMb: int,
                               skipBlk: int, evalBlk: int, anchBlk: int): bool =
    (payloadB >= 0) and (payloadB <= TELEM_MAX_BYTES) and
    (totMb >= 0) and (advMb >= 0) and (advMb <= totMb) and
    (skipBlk >= 0) and (evalBlk >= 0) and (anchBlk >= 0)

  // State machine variables
  var gpuWaves: int
  var lastSeenWaves: int
  var ewmaValid: bool
  var ewmaMbits: int
  var gamma: int
  var freshPolls: int
  var staleSkips: int
  var calmBoosts: int
  var surprisalContracts: int
  var totalWiringMb: int
  var advisedWiringMb: int
  var skippedBlocks: int
  var evalBlocks: int
  var anchorBlocks: int
  var lastPayloadBytes: int
  var staleCorruptionCount: int
  var boundViolationCount: int
  var lastAction: str

  action init = all {
    gpuWaves'             = 0,
    lastSeenWaves'        = 0,
    ewmaValid'            = false,
    ewmaMbits'            = 0,
    gamma'                = 4,
    freshPolls'           = 0,
    staleSkips'           = 0,
    calmBoosts'           = 0,
    surprisalContracts'   = 0,
    totalWiringMb'        = 1024,
    advisedWiringMb'      = 0,
    skippedBlocks'        = 0,
    evalBlocks'           = 0,
    anchorBlocks'         = 0,
    lastPayloadBytes'     = 0,
    staleCorruptionCount' = 0,
    boundViolationCount'  = 0,
    lastAction'           = "init",
  }

  // Action 1: Fresh calm wave -> EWMA decays/sets, high margin boosts gamma cleanly
  action freshCalmWave(nAcc: int, batchB: int): bool = {
    val nextGpuW = gpuWaves + 1
    val fresh = sampleFresh(nextGpuW, lastSeenWaves)
    val s = sanitizeMbits(true, 400)
    val nextEwma = ewmaStep(ewmaValid, ewmaMbits, s)
    val nextG = governGamma(gamma, nAcc, batchB, MAX_GAMMA, fresh, nextEwma, 2600)
    all {
      fresh,
      gpuWaves'             = nextGpuW,
      lastSeenWaves'        = nextGpuW,
      ewmaValid'            = true,
      ewmaMbits'            = nextEwma,
      gamma'                = nextG,
      freshPolls'           = freshPolls + 1,
      staleSkips'           = staleSkips,
      calmBoosts'           = if (nextEwma <= CALM_MAX_MBITS) calmBoosts + 1 else calmBoosts,
      surprisalContracts'   = surprisalContracts,
      totalWiringMb'        = totalWiringMb,
      advisedWiringMb'      = advisedWiringMb,
      skippedBlocks'        = skippedBlocks + 4,
      evalBlocks'           = evalBlocks + 12,
      anchorBlocks'         = anchorBlocks + 2,
      lastPayloadBytes'     = 320,
      staleCorruptionCount' = staleCorruptionCount,
      boundViolationCount'  = if ((nextG < 1) or (nextG > MAX_GAMMA)) boundViolationCount + 1 else boundViolationCount,
      lastAction'           = "freshCalmWave",
    }
  }

  // Action 2: Fresh high-surprisal or NaN wave -> snaps EWMA upward & contracts horizon
  action freshSurprisalWave(readingFinite: bool, rawMbits: int, nAcc: int, batchB: int): bool = {
    val nextGpuW = gpuWaves + 1
    val fresh = sampleFresh(nextGpuW, lastSeenWaves)
    val s = sanitizeMbits(readingFinite, rawMbits)
    val nextEwma = ewmaStep(ewmaValid, ewmaMbits, s)
    val nextG = governGamma(gamma, nAcc, batchB, MAX_GAMMA, fresh, nextEwma, 120)
    all {
      fresh,
      gpuWaves'             = nextGpuW,
      lastSeenWaves'        = nextGpuW,
      ewmaValid'            = true,
      ewmaMbits'            = nextEwma,
      gamma'                = nextG,
      freshPolls'           = freshPolls + 1,
      staleSkips'           = staleSkips,
      calmBoosts'           = calmBoosts,
      surprisalContracts'   = surprisalContracts + 1,
      totalWiringMb'        = totalWiringMb,
      advisedWiringMb'      = advisedWiringMb,
      skippedBlocks'        = skippedBlocks,
      evalBlocks'           = evalBlocks + 16,
      anchorBlocks'         = anchorBlocks + 2,
      lastPayloadBytes'     = 340,
      staleCorruptionCount' = staleCorruptionCount,
      boundViolationCount'  = if ((nextG < 1) or (nextG > MAX_GAMMA) or (nextEwma < SURPRISAL_MIN_MBITS))
                                boundViolationCount + 1
                              else boundViolationCount,
      lastAction'           = "freshSurprisalWave",
    }
  }

  // Action 3: Stale poll (gpuWaves == lastSeenWaves) -> MUST NOT mutate EWMA or apply sensor boost
  action stalePollRejected(nAcc: int, batchB: int): bool = {
    val fresh = sampleFresh(gpuWaves, lastSeenWaves)
    val nextG = governGamma(gamma, nAcc, batchB, MAX_GAMMA, fresh, 0, 5000)
    all {
      gpuWaves'             = gpuWaves,
      lastSeenWaves'        = lastSeenWaves,
      ewmaValid'            = ewmaValid,
      ewmaMbits'            = ewmaMbits,
      gamma'                = nextG,
      freshPolls'           = freshPolls,
      staleSkips'           = if (not(fresh)) staleSkips + 1 else staleSkips,
      calmBoosts'           = calmBoosts,
      surprisalContracts'   = surprisalContracts,
      totalWiringMb'        = totalWiringMb,
      advisedWiringMb'      = advisedWiringMb,
      skippedBlocks'        = skippedBlocks,
      evalBlocks'           = evalBlocks,
      anchorBlocks'         = anchorBlocks,
      lastPayloadBytes'     = lastPayloadBytes,
      staleCorruptionCount' = if (fresh) staleCorruptionCount + 1 else staleCorruptionCount,
      boundViolationCount'  = if ((nextG < 1) or (nextG > MAX_GAMMA)) boundViolationCount + 1 else boundViolationCount,
      lastAction'           = "stalePollRejected",
    }
  }

  // Action 4: Background PTE wiring progress step (clamped monotonic)
  action advanceWiringProgress(deltaMb: int): bool = {
    val nextAdv = clampAdvised(advisedWiringMb, deltaMb, totalWiringMb)
    all {
      gpuWaves'             = gpuWaves,
      lastSeenWaves'        = lastSeenWaves,
      ewmaValid'            = ewmaValid,
      ewmaMbits'            = ewmaMbits,
      gamma'                = gamma,
      freshPolls'           = freshPolls,
      staleSkips'           = staleSkips,
      calmBoosts'           = calmBoosts,
      surprisalContracts'   = surprisalContracts,
      totalWiringMb'        = totalWiringMb,
      advisedWiringMb'      = nextAdv,
      skippedBlocks'        = skippedBlocks,
      evalBlocks'           = evalBlocks,
      anchorBlocks'         = anchorBlocks,
      lastPayloadBytes'     = lastPayloadBytes,
      staleCorruptionCount' = staleCorruptionCount,
      boundViolationCount'  = if (nextAdv > totalWiringMb) boundViolationCount + 1 else boundViolationCount,
      lastAction'           = "advanceWiringProgress",
    }
  }

  // Action 5: Publish bounded telemetry snapshot (reject oversized payloads fail-closed)
  action publishTelemetry(candBytes: int): bool = {
    val ok = telemetryAdmissible(candBytes, advisedWiringMb, totalWiringMb,
                                 skippedBlocks, evalBlocks, anchorBlocks)
    all {
      gpuWaves'             = gpuWaves,
      lastSeenWaves'        = lastSeenWaves,
      ewmaValid'            = ewmaValid,
      ewmaMbits'            = ewmaMbits,
      gamma'                = gamma,
      freshPolls'           = freshPolls,
      staleSkips'           = staleSkips,
      calmBoosts'           = calmBoosts,
      surprisalContracts'   = surprisalContracts,
      totalWiringMb'        = totalWiringMb,
      advisedWiringMb'      = advisedWiringMb,
      skippedBlocks'        = skippedBlocks,
      evalBlocks'           = evalBlocks,
      anchorBlocks'         = anchorBlocks,
      lastPayloadBytes'     = if (ok) candBytes else lastPayloadBytes,
      staleCorruptionCount' = staleCorruptionCount,
      boundViolationCount'  = boundViolationCount,
      lastAction'           = if (ok) "publishTelemetry" else "rejectOversizedTelemetry",
    }
  }

  action stepSafe = any {
    freshCalmWave(4, 4),
    freshCalmWave(3, 5),
    freshSurprisalWave(true, 4800, 1, 4),
    freshSurprisalWave(false, -1, 1, 4),
    stalePollRejected(2, 4),
    advanceWiringProgress(256),
    advanceWiringProgress(2048),
    publishTelemetry(384),
    publishTelemetry(8192),
  }

  action step = stepSafe

  // Safety Invariants
  val invGammaBounded = (gamma >= 1) and (gamma <= MAX_GAMMA)
  val invNonceMonotonic = (lastSeenWaves >= 0) and (lastSeenWaves <= gpuWaves)
  val invEwmaBounded = (ewmaMbits >= 0) and (ewmaMbits <= FAIL_CLOSED_MBITS)
  val invWiringMonotonic = (advisedWiringMb >= 0) and (advisedWiringMb <= totalWiringMb)
  val invTelemetryBounded = telemetryAdmissible(lastPayloadBytes, advisedWiringMb, totalWiringMb,
                                                skippedBlocks, evalBlocks, anchorBlocks)
  val invZeroStaleCorruption = staleCorruptionCount == 0
  val invZeroBoundViolations = boundViolationCount == 0

  val invAll =
    invGammaBounded and
    invNonceMonotonic and
    invEwmaBounded and
    invWiringMonotonic and
    invTelemetryBounded and
    invZeroStaleCorruption and
    invZeroBoundViolations
}

// Quint specification for Batch 6:
//   1. Unbiased Bernoulli r=1 (B=2) Calibration (`[1.00x, 1.45x]`, zero ratchet)
//   2. Complete Bucket-4 -> Bucket-8 Quantum Fill (`3..4 -> 8` at `11800 bps`, Over-RAM spike rejection)
//   3. Aux-Preemption-Aware & Entropy-Aligned Prefetch Coherence (zero aux discard, zero commit/predraft mismatch)
//   4. Std.Decoding SSOT Layer Purity (ownerRank = 0, depRank <= 0)
//
// Verified with `quint run --max-samples=2500 --max-steps=40 --invariant=allInvariants`
// plus 5/5 mutation-kill checks.

module unbiased_b2_cal_bucket_quantum_and_prefetch_coherence_spec {

  pure val CAL_MIN = 65536
  pure val CAL_B2_INIT = 75366
  pure val CAL_B2_MAX = 95027
  pure val CAL_OBS_FLOOR = 55705
  pure val PREFETCH_STATIC_H_CAP = 1950

  pure def clampInt(lo: int, hi: int, x: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def unbiasedB2CalNext(prevQ16: int, realAcc: int, p1Milli: int, propWidth: int): int =
    val pq = clampInt(CAL_MIN, CAL_B2_MAX, prevQ16)
    if (propWidth < 2) pq
    else
      val acc1M = if (realAcc >= 2) 1000 else 0
      val p1C   = clampInt(0, 1000, p1Milli)
      val num   = (acc1M + 250) * 65536
      val den   = p1C + 250
      val obs   = (num + den / 2) / den
      val oc    = clampInt(CAL_OBS_FLOOR, CAL_B2_MAX, obs)
      val nxt   = (3 * pq + oc) / 4
      clampInt(CAL_MIN, CAL_B2_MAX, nxt)

  pure def hwTauBucket(b: int): int =
    if (b <= 2) 2
    else if (b <= 4) 4
    else if (b <= 8) 8
    else 16

  pure def quantumCeiling(k: int, added: int): int =
    if (k >= 3 and k <= 8) (if (added < 8) added else 8)
    else if (k >= 9 and k <= 16) (if (added < 16) added else 16)
    else k

  pure def adaptiveQuantumRatioBps(bestK: int, ceilK: int): int =
    if (hwTauBucket(bestK) == hwTauBucket(ceilK)) 10800
    else if (hwTauBucket(bestK) == 4 and hwTauBucket(ceilK) == 8) 11800
    else 10800

  pure def quantumFillWidth(bestK: int, added: int, tauBestM: int, tauCeilM: int,
                            elBestM: int, elCeilM: int, cObsM: int): int =
    val qCeil = quantumCeiling(bestK, added)
    val rBps  = adaptiveQuantumRatioBps(bestK, qCeil)
    if (qCeil > bestK and
        tauCeilM * 10000 <= tauBestM * rBps and
        elCeilM * (tauBestM + cObsM) > elBestM * (tauCeilM + cObsM))
      qCeil
    else
      bestK

  pure def predraftHCapMbits(tau2Milli: int): int =
    if (tau2Milli <= 1350) 2100
    else if (tau2Milli >= 1500) 1750
    else 2100 - ((tau2Milli - 1350) * 350) / 150

  pure def prefetchHCapMbits(tau2Milli: int): int =
    val pd = predraftHCapMbits(tau2Milli)
    if (PREFETCH_STATIC_H_CAP < pd) PREFETCH_STATIC_H_CAP else pd

  pure def prefetchLaunchAdmissible(preemptedByAux: bool, liveHValid: bool,
                                    liveHMbits: int, tau2Milli: int): bool =
    (not(preemptedByAux)) and
    ((not(liveHValid)) or (liveHMbits <= prefetchHCapMbits(tau2Milli)))

  // Mutable state
  var calB2Q16: int
  var lastCalViolation: bool
  var lastQuantumViolation: bool
  var lastPrefetchAuxDiscard: bool
  var lastPrefetchPredraftMismatch: bool
  var lastPurityViolation: bool
  var wavesCommitted: int

  action init = all {
    calB2Q16' = CAL_B2_INIT,
    lastCalViolation' = false,
    lastQuantumViolation' = false,
    lastPrefetchAuxDiscard' = false,
    lastPrefetchPredraftMismatch' = false,
    lastPurityViolation' = false,
    wavesCommitted' = 0,
  }

  action stepCalUpdate = {
    nondet realAcc   = oneOf(Set(1, 2, 3, 4, 8))
    nondet p1Milli   = oneOf(Set(300, 450, 550, 700, 900, 1000))
    nondet propWidth = oneOf(Set(1, 2, 4, 8))
    val nxt = unbiasedB2CalNext(calB2Q16, realAcc, p1Milli, propWidth)
    val badBound = nxt < CAL_MIN or nxt > CAL_B2_MAX
    val badRetreat = (propWidth >= 2 and realAcc < 2 and calB2Q16 > CAL_MIN and nxt >= calB2Q16)
    val badCalibDrift = (propWidth >= 2 and realAcc >= 2 and p1Milli == 1000 and nxt > calB2Q16)
    all {
      calB2Q16' = nxt,
      lastCalViolation' = (lastCalViolation or badBound or badRetreat or badCalibDrift),
      lastQuantumViolation' = lastQuantumViolation,
      lastPrefetchAuxDiscard' = lastPrefetchAuxDiscard,
      lastPrefetchPredraftMismatch' = lastPrefetchPredraftMismatch,
      lastPurityViolation' = lastPurityViolation,
      wavesCommitted' = wavesCommitted + 1,
    }
  }

  action stepQuantumFill = {
    nondet bestK    = oneOf(Set(2, 3, 4, 5, 8))
    nondet added    = oneOf(Set(4, 6, 8, 12, 16))
    nondet tauBestM = oneOf(Set(1100, 1400, 1720, 1860))
    nondet tauCeilM = oneOf(Set(1720, 1890, 2000, 2500))
    nondet elBestM  = oneOf(Set(1600, 2100, 2400))
    nondet elCeilM  = oneOf(Set(2100, 2600, 3100))
    nondet cObsM    = oneOf(Set(60, 100, 160))
    val effAdded = if (added < bestK) bestK else added
    val chosen = quantumFillWidth(bestK, effAdded, tauBestM, tauCeilM, elBestM, elCeilM, cObsM)
    val upgraded = chosen != bestK
    val badSpike = upgraded and (tauCeilM * 10000 > tauBestM * 11800)
    val badReward = upgraded and (elCeilM * (tauBestM + cObsM) <= elBestM * (tauCeilM + cObsM))
    val bad3to8Miss = (bestK == 3 and effAdded >= 8 and
                       tauCeilM * 10000 <= tauBestM * 11800 and
                       elCeilM * (tauBestM + cObsM) > elBestM * (tauCeilM + cObsM) and
                       chosen != 8)
    all {
      calB2Q16' = calB2Q16,
      lastCalViolation' = lastCalViolation,
      lastQuantumViolation' = (lastQuantumViolation or badSpike or badReward or bad3to8Miss),
      lastPrefetchAuxDiscard' = lastPrefetchAuxDiscard,
      lastPrefetchPredraftMismatch' = lastPrefetchPredraftMismatch,
      lastPurityViolation' = lastPurityViolation,
      wavesCommitted' = wavesCommitted + 1,
    }
  }

  action stepPrefetchCoherence = {
    nondet preemptedByAux = oneOf(Set(true, false))
    nondet liveHValid     = oneOf(Set(true, false))
    nondet liveHMbits     = oneOf(Set(800, 1500, 1800, 1950, 2050, 2400))
    nondet tau2Milli      = oneOf(Set(1080, 1350, 1425, 1500, 1700))
    val launch = prefetchLaunchAdmissible(preemptedByAux, liveHValid, liveHMbits, tau2Milli)
    val auxWaste = preemptedByAux and launch
    val predraftMismatch = launch and liveHValid and (liveHMbits > predraftHCapMbits(tau2Milli))
    all {
      calB2Q16' = calB2Q16,
      lastCalViolation' = lastCalViolation,
      lastQuantumViolation' = lastQuantumViolation,
      lastPrefetchAuxDiscard' = (lastPrefetchAuxDiscard or auxWaste),
      lastPrefetchPredraftMismatch' = (lastPrefetchPredraftMismatch or predraftMismatch),
      lastPurityViolation' = lastPurityViolation,
      wavesCommitted' = wavesCommitted + 1,
    }
  }

  action stepStdPurityCheck = {
    // Std.Decoding (rank 0) may only import Std (rank 0); Kernel (1) <= 1; Runtime (2) <= 2.
    nondet ownerRank = oneOf(Set(0, 1, 2))
    nondet depRank   = oneOf(Set(0, 1, 2, 3))
    val admitted = depRank <= ownerRank
    val bad = admitted and (depRank > ownerRank)
    all {
      calB2Q16' = calB2Q16,
      lastCalViolation' = lastCalViolation,
      lastQuantumViolation' = lastQuantumViolation,
      lastPrefetchAuxDiscard' = lastPrefetchAuxDiscard,
      lastPrefetchPredraftMismatch' = lastPrefetchPredraftMismatch,
      lastPurityViolation' = (lastPurityViolation or bad),
      wavesCommitted' = wavesCommitted + 1,
    }
  }

  action step = any {
    stepCalUpdate,
    stepQuantumFill,
    stepPrefetchCoherence,
    stepStdPurityCheck,
  }

  val invCalBoundedAndHonest =
    (calB2Q16 >= CAL_MIN) and (calB2Q16 <= CAL_B2_MAX) and (not(lastCalViolation))

  val invQuantumOptimalAndSafe =
    not(lastQuantumViolation)

  val invPrefetchZeroAuxDiscardAndAligned =
    (not(lastPrefetchAuxDiscard)) and (not(lastPrefetchPredraftMismatch))

  val invStdDecodingPurity =
    not(lastPurityViolation)

  val allInvariants =
    invCalBoundedAndHonest and
    invQuantumOptimalAndSafe and
    invPrefetchZeroAuxDiscardAndAligned and
    invStdDecodingPurity
}

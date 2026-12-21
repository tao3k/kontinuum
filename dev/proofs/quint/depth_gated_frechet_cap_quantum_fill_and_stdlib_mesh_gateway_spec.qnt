// Quint state-machine specification for:
//   1. Depth-Gated Non-Compounding Frechet Calibration Cap (`k <= 2` preserves 2.25x, `k >= 3` caps 1.35x)
//   2. Tier-Aware Quantum Dark-Slot Fill (same-tier free fill + bounded cross-tier 4->8 <= 1.15x)
//   3. Native Gerbil-Stdlib Mesh Gateway HTTP 4-State CAS Lifecycle & Exact-Once SSE Sink
//
// Target: >= 2,500 random traces x 40 steps, 0 invariant violations, >= 5 adversarial mutants caught.

module depth_gated_frechet_cap_quantum_fill_and_stdlib_mesh_gateway_spec {
  pure val CAL_MIN: int = 65536
  pure val CAL_FRECHET_MAX: int = 88474
  pure val CAL_RC_MAX: int = 147456
  pure val MAX_CONNS: int = 2

  pure def clampInt(lo: int, hi: int, x: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def frechetStepMilli(piPrev: int, pSlot: int, empP: int): int = {
    val pp = clampInt(0, 1000, piPrev)
    val ps = clampInt(0, 1000, pSlot)
    val ep = clampInt(250, 920, empP)
    val ind = (pp * ps) / 1000
    val cnd = minInt((pp * ep) / 1000, ps)
    minInt(pp, maxInt(ind, cnd))
  }

  pure def widthAwareCalQ16Cap(k: int, empMilli: int): int =
    if (k >= 3 and empMilli > 0) CAL_FRECHET_MAX else CAL_RC_MAX

  pure def hwTauBucket(b: int): int =
    if (b <= 2) 2 else if (b <= 4) 4 else if (b <= 8) 8 else 16

  pure def quantumCeiling(k: int, added: int): int =
    if (k >= 3 and k <= 8) minInt(added, 8)
    else if (k >= 9 and k <= 16) minInt(added, 16)
    else k

  pure def exactTileCeiling(k: int, added: int): int =
    if (k == 3) minInt(added, 4)
    else if (k >= 4 and k <= 8) minInt(added, 8)
    else if (k >= 9 and k <= 16) minInt(added, 16)
    else k

  pure def adaptiveQuantumRatioBps(bestK: int, ceilK: int): int =
    if (hwTauBucket(bestK) == hwTauBucket(ceilK)) 10800
    else if (bestK == 4 and ceilK == 8) 11500
    else 10800

  pure def tierAwareQuantumFillWidth(
    bestK: int, added: int, tauBestM: int, tauCeilM: int,
    elBestM: int, elCeilM: int, cObsM: int
  ): int = {
    val qCeil = quantumCeiling(bestK, added)
    val ratioBps = adaptiveQuantumRatioBps(bestK, qCeil)
    if (qCeil > bestK and
        tauCeilM * 10000 <= tauBestM * ratioBps and
        elCeilM * (tauBestM + cObsM) > elBestM * (tauCeilM + cObsM))
      qCeil
    else {
      val eqCeil = exactTileCeiling(bestK, added)
      if (eqCeil > bestK and eqCeil < qCeil and
          tauCeilM * 10000 <= tauBestM * 10800 and
          elCeilM * (tauBestM + cObsM) > elBestM * (tauCeilM + cObsM))
        eqCeil
      else
        bestK
    }
  }

  // State variables
  var gwPhase: int          // 0=Idle, 1=Starting, 2=Running, 3=Stopping, 4=Stopped
  var listenerLive: bool
  var activeConns: int
  var sseHeaderSent: bool
  var sseHeaderEmits: int
  var lastCalCap: int
  var lastWidth: int
  var lastBestK: int
  var lastAdded: int
  var lastElBest: int
  var lastElCeil: int
  var lastTauBest: int
  var lastTauCeil: int
  var lastCObs: int
  var lastP0: int
  var lastEmpP: int
  var lastFrechetR1: int

  action init = all {
    gwPhase' = 0,
    listenerLive' = false,
    activeConns' = 0,
    sseHeaderSent' = false,
    sseHeaderEmits' = 0,
    lastCalCap' = CAL_RC_MAX,
    lastWidth' = 2,
    lastBestK' = 2,
    lastAdded' = 8,
    lastElBest' = 1500,
    lastElCeil' = 1500,
    lastTauBest' = 1200,
    lastTauCeil' = 1200,
    lastCObs' = 150,
    lastP0' = 700,
    lastEmpP' = 720,
    lastFrechetR1' = 700,
  }

  action stepCalProbe = {
    nondet k = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 12, 16))
    nondet p0 = oneOf(Set(250, 450, 680, 820, 950))
    nondet emp = oneOf(Set(0, 300, 650, 820, 920))
    all {
      lastBestK' = k,
      lastWidth' = k,
      lastAdded' = maxInt(k, 8),
      lastP0' = p0,
      lastEmpP' = emp,
      lastCalCap' = widthAwareCalQ16Cap(k, emp),
      lastFrechetR1' = frechetStepMilli(1000, p0, emp),
      lastElBest' = 2000,
      lastElCeil' = 2000,
      lastTauBest' = 1800,
      lastTauCeil' = 1800,
      lastCObs' = 150,
      gwPhase' = gwPhase,
      listenerLive' = listenerLive,
      activeConns' = activeConns,
      sseHeaderSent' = sseHeaderSent,
      sseHeaderEmits' = sseHeaderEmits,
    }
  }

  action stepQuantumFill = {
    nondet bk = oneOf(Set(2, 3, 4, 5, 6, 7, 8))
    nondet added = oneOf(Set(4, 6, 8, 12))
    nondet tb = oneOf(Set(1200, 1800, 2000, 2200))
    nondet tc = oneOf(Set(1800, 2000, 2200, 2280, 3500))
    nondet eb = oneOf(Set(1800, 2400, 2800))
    nondet ec = oneOf(Set(1800, 2500, 3400, 4200))
    nondet co = oneOf(Set(100, 200, 350))
    val addCl = maxInt(bk, added)
    val tcMono = maxInt(tb, tc)
    val ecMono = maxInt(eb, ec)
    val w = tierAwareQuantumFillWidth(bk, addCl, tb, tcMono, eb, ecMono, co)
    all {
      lastBestK' = bk,
      lastAdded' = addCl,
      lastTauBest' = tb,
      lastTauCeil' = tcMono,
      lastElBest' = eb,
      lastElCeil' = ecMono,
      lastCObs' = co,
      lastWidth' = w,
      lastCalCap' = widthAwareCalQ16Cap(w, lastEmpP),
      lastP0' = lastP0,
      lastEmpP' = lastEmpP,
      lastFrechetR1' = lastFrechetR1,
      gwPhase' = gwPhase,
      listenerLive' = listenerLive,
      activeConns' = activeConns,
      sseHeaderSent' = sseHeaderSent,
      sseHeaderEmits' = sseHeaderEmits,
    }
  }

  action stepGwBeginStart = all {
    gwPhase == 0,
    gwPhase' = 1,
    listenerLive' = false,
    activeConns' = 0,
    sseHeaderSent' = sseHeaderSent,
    sseHeaderEmits' = sseHeaderEmits,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwAbortStart = all {
    gwPhase == 1,
    gwPhase' = 0,
    listenerLive' = false,
    activeConns' = 0,
    sseHeaderSent' = sseHeaderSent,
    sseHeaderEmits' = sseHeaderEmits,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwFinishStart = all {
    gwPhase == 1,
    gwPhase' = 2,
    listenerLive' = true,
    activeConns' = 0,
    sseHeaderSent' = false,
    sseHeaderEmits' = 0,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwEnterConn = all {
    gwPhase == 2,
    activeConns < MAX_CONNS,
    gwPhase' = 2,
    listenerLive' = listenerLive,
    activeConns' = activeConns + 1,
    sseHeaderSent' = sseHeaderSent,
    sseHeaderEmits' = sseHeaderEmits,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwLeaveConn = all {
    activeConns > 0,
    gwPhase' = gwPhase,
    listenerLive' = listenerLive,
    activeConns' = activeConns - 1,
    sseHeaderSent' = sseHeaderSent,
    sseHeaderEmits' = sseHeaderEmits,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwEmitSseHeader = all {
    gwPhase == 2,
    gwPhase' = 2,
    listenerLive' = listenerLive,
    activeConns' = activeConns,
    sseHeaderSent' = true,
    sseHeaderEmits' = if (sseHeaderSent) sseHeaderEmits else sseHeaderEmits + 1,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwBeginStop = all {
    gwPhase == 2,
    gwPhase' = 3,
    listenerLive' = false,
    activeConns' = activeConns,
    sseHeaderSent' = sseHeaderSent,
    sseHeaderEmits' = sseHeaderEmits,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action stepGwFinishStop = all {
    gwPhase == 3,
    activeConns == 0,
    gwPhase' = 4,
    listenerLive' = false,
    activeConns' = 0,
    sseHeaderSent' = sseHeaderSent,
    sseHeaderEmits' = sseHeaderEmits,
    lastCalCap' = lastCalCap,
    lastWidth' = lastWidth,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastElBest' = lastElBest,
    lastElCeil' = lastElCeil,
    lastTauBest' = lastTauBest,
    lastTauCeil' = lastTauCeil,
    lastCObs' = lastCObs,
    lastP0' = lastP0,
    lastEmpP' = lastEmpP,
    lastFrechetR1' = lastFrechetR1,
  }

  action step = any {
    stepCalProbe,
    stepQuantumFill,
    stepGwBeginStart,
    stepGwAbortStart,
    stepGwFinishStart,
    stepGwEnterConn,
    stepGwLeaveConn,
    stepGwEmitSseHeader,
    stepGwBeginStop,
    stepGwFinishStop,
  }

  // Invariants
  val invFrechetZeroBoostAtR1 = lastFrechetR1 == lastP0
  val invWidthAwareCapSound =
    (lastWidth <= 2 implies lastCalCap == CAL_RC_MAX) and
    ((lastWidth >= 3 and lastEmpP > 0) implies lastCalCap == CAL_FRECHET_MAX) and
    (lastCalCap > CAL_MIN and lastCalCap <= CAL_RC_MAX)
  val invQuantumFillSound =
    lastWidth >= lastBestK and
    lastWidth <= maxInt(lastBestK, lastAdded) and
    (lastWidth > lastBestK implies
      lastElCeil * (lastTauBest + lastCObs) > lastElBest * (lastTauCeil + lastCObs))
  val invGwLifecycleNoLeak =
    gwPhase >= 0 and gwPhase <= 4 and
    activeConns >= 0 and activeConns <= MAX_CONNS and
    ((gwPhase == 0 or gwPhase == 1 or gwPhase == 3 or gwPhase == 4) implies not(listenerLive)) and
    ((gwPhase == 0 or gwPhase == 1 or gwPhase == 4) implies activeConns == 0)
  val invSseHeaderExactOnce =
    (sseHeaderSent implies sseHeaderEmits == 1) and
    (not(sseHeaderSent) implies sseHeaderEmits == 0)

  val invAll =
    invFrechetZeroBoostAtR1 and
    invWidthAwareCapSound and
    invQuantumFillSound and
    invGwLifecycleNoLeak and
    invSseHeaderExactOnce
}

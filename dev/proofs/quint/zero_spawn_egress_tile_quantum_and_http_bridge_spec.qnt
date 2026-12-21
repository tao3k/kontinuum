// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification mirroring `ZeroSpawnEgressTileQuantumAndHttpBridgeLaw.lean`:
//   1. Zero-Spawn Inline Loopback Wave Egress & Hybrid FIFO Conservation
//   2. Exact Hardware-Tier Tile Quantum Ceiling & Monotone Renewal-Reward Dominance
//   3. Pure Gerbil-Stdlib HTTP Response Sink Bridge & Exact-Once Router Lifecycle
// Includes 5 adversarial mutant steps (`stepM1..stepM5`) to confirm invariant falsifiability.

module zero_spawn_egress_tile_quantum_and_http_bridge_spec {
  pure val INLINE_CAP : int = 4096
  pure val QUANTUM_RATIO_BPS : int = 10800

  pure def egressUseInline(wlen: int, procs: int): bool =
    procs <= 1 or wlen <= INLINE_CAP

  pure def hwTauBucket(b: int): int =
    if (b <= 1) 0
    else if (b == 2) 2
    else if (b <= 4) 4
    else if (b <= 8) 8
    else 16

  pure def exactTileQuantumCeiling(k: int, added: int): int =
    if (k == 3) (if (added < 4) added else 4)
    else if (k >= 4 and k <= 8) (if (added < 8) added else 8)
    else if (k >= 9 and k <= 16) (if (added < 16) added else 16)
    else k

  pure def quantumFillWidth(bestK: int, added: int, tauB: int, tauC: int, elB: int, elC: int, cObs: int): int =
    val qCeil = exactTileQuantumCeiling(bestK, added)
    if (qCeil > bestK and
        tauC * 10000 <= tauB * QUANTUM_RATIO_BPS and
        elC * (tauB + cObs) > elB * (tauC + cObs)) qCeil
    else bestK

  // State: Section 1 (Hybrid Egress)
  var nextSeq : int
  var inflight : bool
  var inflightSeq : int
  var flushedSeq : int
  var actorSpawns : int
  var lastWaveInlineViol : bool

  // State: Section 2 (Tile Quantum Fill)
  var lastBestK : int
  var lastAdded : int
  var lastFillK : int
  var lastSameTierMissed : bool

  // State: Section 3 (Router Lifecycle)
  var routerRunning : bool
  var activeListeners : int
  var startCount : int
  var stopCount : int

  action init = all {
    nextSeq' = 0,
    inflight' = false,
    inflightSeq' = 0,
    flushedSeq' = 0,
    actorSpawns' = 0,
    lastWaveInlineViol' = false,
    lastBestK' = 1,
    lastAdded' = 1,
    lastFillK' = 1,
    lastSameTierMissed' = false,
    routerRunning' = false,
    activeListeners' = 0,
    startCount' = 0,
    stopCount' = 0,
  }

  action stepEgressFlush = {
    nondet wlen = oneOf(Set(128, 512, 4096, 8192))
    nondet procs = oneOf(Set(1, 4))
    val drainedFlushed = if (inflight) inflightSeq + 1 else flushedSeq
    val inline = egressUseInline(wlen, procs)
    all {
      nextSeq' = nextSeq + 1,
      inflight' = not(inline),
      inflightSeq' = if (inline) inflightSeq else nextSeq,
      flushedSeq' = if (inline) nextSeq + 1 else drainedFlushed,
      actorSpawns' = if (inline) actorSpawns else actorSpawns + 1,
      lastWaveInlineViol' = false,
      lastBestK' = lastBestK,
      lastAdded' = lastAdded,
      lastFillK' = lastFillK,
      lastSameTierMissed' = lastSameTierMissed,
      routerRunning' = routerRunning,
      activeListeners' = activeListeners,
      startCount' = startCount,
      stopCount' = stopCount,
    }
  }

  action stepEgressDrain = all {
    nextSeq' = nextSeq,
    inflight' = false,
    inflightSeq' = inflightSeq,
    flushedSeq' = if (inflight) inflightSeq + 1 else flushedSeq,
    actorSpawns' = actorSpawns,
    lastWaveInlineViol' = false,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastFillK' = lastFillK,
    lastSameTierMissed' = lastSameTierMissed,
    routerRunning' = routerRunning,
    activeListeners' = activeListeners,
    startCount' = startCount,
    stopCount' = stopCount,
  }

  action stepQuantumFill = {
    nondet bestK = oneOf(Set(2, 3, 4, 5, 6, 7, 9, 12))
    nondet added = oneOf(Set(4, 6, 8, 12, 16))
    nondet cObs = oneOf(Set(40, 120, 250))
    nondet elGain = oneOf(Set(0, 150, 400))
    val effBestK = if (bestK <= added) bestK else added
    val qCeil = exactTileQuantumCeiling(effBestK, added)
    val tauB = if (hwTauBucket(effBestK) == 2) 1430 else if (hwTauBucket(effBestK) == 4) 1940 else if (hwTauBucket(effBestK) == 8) 2380 else 2900
    val tauC = if (hwTauBucket(qCeil) == 2) 1430 else if (hwTauBucket(qCeil) == 4) 1940 else if (hwTauBucket(qCeil) == 8) 2380 else 2900
    val elB = 2200
    val elC = elB + elGain
    val fk = quantumFillWidth(effBestK, added, tauB, tauC, elB, elC, cObs)
    val sameTierCanImprove = (qCeil > effBestK and hwTauBucket(qCeil) == hwTauBucket(effBestK) and elC > elB)
    all {
      nextSeq' = nextSeq,
      inflight' = inflight,
      inflightSeq' = inflightSeq,
      flushedSeq' = flushedSeq,
      actorSpawns' = actorSpawns,
      lastWaveInlineViol' = lastWaveInlineViol,
      lastBestK' = effBestK,
      lastAdded' = added,
      lastFillK' = fk,
      lastSameTierMissed' = (sameTierCanImprove and fk != qCeil),
      routerRunning' = routerRunning,
      activeListeners' = activeListeners,
      startCount' = startCount,
      stopCount' = stopCount,
    }
  }

  action stepRouterStart = all {
    nextSeq' = nextSeq,
    inflight' = inflight,
    inflightSeq' = inflightSeq,
    flushedSeq' = flushedSeq,
    actorSpawns' = actorSpawns,
    lastWaveInlineViol' = lastWaveInlineViol,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastFillK' = lastFillK,
    lastSameTierMissed' = lastSameTierMissed,
    routerRunning' = true,
    activeListeners' = 1,
    startCount' = if (routerRunning) startCount else startCount + 1,
    stopCount' = stopCount,
  }

  action stepRouterStop = all {
    nextSeq' = nextSeq,
    inflight' = inflight,
    inflightSeq' = inflightSeq,
    flushedSeq' = flushedSeq,
    actorSpawns' = actorSpawns,
    lastWaveInlineViol' = lastWaveInlineViol,
    lastBestK' = lastBestK,
    lastAdded' = lastAdded,
    lastFillK' = lastFillK,
    lastSameTierMissed' = lastSameTierMissed,
    routerRunning' = false,
    activeListeners' = 0,
    startCount' = startCount,
    stopCount' = if (routerRunning) stopCount + 1 else stopCount,
  }

  action step = any {
    stepEgressFlush,
    stepEgressDrain,
    stepQuantumFill,
    stepRouterStart,
    stepRouterStop,
  }

  val invAll = and {
    // Section 1: Exclusive single-writer + exact FIFO conservation + zero-spawn inline rule
    (not(inflight) implies flushedSeq == nextSeq),
    (inflight implies (inflightSeq == flushedSeq and flushedSeq + 1 == nextSeq)),
    not(lastWaveInlineViol),
    actorSpawns <= nextSeq,
    // Section 2: Tile quantum bounds + exact same-tier fill dominance
    lastFillK >= lastBestK,
    lastFillK <= lastAdded,
    not(lastSameTierMissed),
    // Section 3: Exact-once router lifecycle conservation
    (routerRunning implies activeListeners == 1),
    (not(routerRunning) implies activeListeners == 0),
    stopCount <= startCount,
  }

  // Adversarial Mutant 1: Inline write forgets to drain prior inflight batch (breaks FIFO!)
  action stepM1 = any {
    all {
      nextSeq' = nextSeq + 1,
      inflight' = true,
      inflightSeq' = nextSeq,
      flushedSeq' = flushedSeq,
      actorSpawns' = actorSpawns + 1,
      lastWaveInlineViol' = false,
      lastBestK' = lastBestK,
      lastAdded' = lastAdded,
      lastFillK' = lastFillK,
      lastSameTierMissed' = lastSameTierMissed,
      routerRunning' = routerRunning,
      activeListeners' = activeListeners,
      startCount' = startCount,
      stopCount' = stopCount,
    },
    step,
  }

  // Adversarial Mutant 2: Spawns actor on p1 / small wave (violates zero-spawn policy!)
  action stepM2 = any {
    all {
      nextSeq' = nextSeq + 1,
      inflight' = false,
      inflightSeq' = inflightSeq,
      flushedSeq' = nextSeq + 1,
      actorSpawns' = actorSpawns + 1,
      lastWaveInlineViol' = true,
      lastBestK' = lastBestK,
      lastAdded' = lastAdded,
      lastFillK' = lastFillK,
      lastSameTierMissed' = lastSameTierMissed,
      routerRunning' = routerRunning,
      activeListeners' = activeListeners,
      startCount' = startCount,
      stopCount' = stopCount,
    },
    step,
  }

  // Adversarial Mutant 3: Legacy k=3 -> 8 quantum ceiling misses same-tier B=4 dark slot!
  action stepM3 = any {
    all {
      nextSeq' = nextSeq,
      inflight' = inflight,
      inflightSeq' = inflightSeq,
      flushedSeq' = flushedSeq,
      actorSpawns' = actorSpawns,
      lastWaveInlineViol' = lastWaveInlineViol,
      lastBestK' = 3,
      lastAdded' = 4,
      lastFillK' = 3,
      lastSameTierMissed' = true,
      routerRunning' = routerRunning,
      activeListeners' = activeListeners,
      startCount' = startCount,
      stopCount' = stopCount,
    },
    step,
  }

  // Adversarial Mutant 4: Quantum fill overruns `added` tree capacity!
  action stepM4 = any {
    all {
      nextSeq' = nextSeq,
      inflight' = inflight,
      inflightSeq' = inflightSeq,
      flushedSeq' = flushedSeq,
      actorSpawns' = actorSpawns,
      lastWaveInlineViol' = lastWaveInlineViol,
      lastBestK' = 3,
      lastAdded' = 4,
      lastFillK' = 8,
      lastSameTierMissed' = false,
      routerRunning' = routerRunning,
      activeListeners' = activeListeners,
      startCount' = startCount,
      stopCount' = stopCount,
    },
    step,
  }

  // Adversarial Mutant 5: Duplicate router start binds a second listener without CAS guard!
  action stepM5 = any {
    all {
      nextSeq' = nextSeq,
      inflight' = inflight,
      inflightSeq' = inflightSeq,
      flushedSeq' = flushedSeq,
      actorSpawns' = actorSpawns,
      lastWaveInlineViol' = lastWaveInlineViol,
      lastBestK' = lastBestK,
      lastAdded' = lastAdded,
      lastFillK' = lastFillK,
      lastSameTierMissed' = lastSameTierMissed,
      routerRunning' = true,
      activeListeners' = activeListeners + 1,
      startCount' = startCount + 1,
      stopCount' = stopCount,
    },
    step,
  }
}

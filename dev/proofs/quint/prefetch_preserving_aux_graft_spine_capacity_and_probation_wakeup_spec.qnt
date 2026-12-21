// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model: Prefetch-Preserving Multi-Aux Graft Arbitration,
// Topological Tree Spine-Capacity Right-Censoring, Spine-Preserving Fork
// Allocation, Probation-Preserving Adaptive Eblk Wakeup, and BF16 V4
// Ground Max-Chunk-4 Striping.

module prefetch_preserving_aux_graft_spine_capacity_and_probation_wakeup_spec {

  // 1. Prefetch-Preserving Multi-Aux Graft Arbitration
  pure def auxPreemptDflashAdmissible(
    auxN: int, dfCap: int, dfOn: bool, dfPfHit: bool, dfNotInCd: bool, auxCand: bool
  ): bool =
    if (not(auxCand)) false
    else if (dfOn and dfPfHit and dfNotInCd and auxN < dfCap) false
    else true

  // 2. Topological Tree Spine Capacity & Spine-Preserving Fork Budget
  pure def treeSpineCapacity(propN: int, brCnt: int): int =
    if (propN <= 1) propN
    else {
      val rem = propN - brCnt
      if (rem >= 2) rem else 2
    }

  pure def spinePreservingMaxForks(p01Milli: int, allowBranch: bool): int =
    if (not(allowBranch)) 0
    else if (p01Milli >= 850) 0
    else if (p01Milli >= 650) 1
    else 2

  // 3. Probation-Preserving Adaptive In-RAM Eblk Backoff Wakeup
  pure def wakeupHCap(backoffCur: int): int =
    if (backoffCur >= 6) 650 else 900

  pure def probationWakeupAdmissible(
    pauseRem: int, backoffCur: int, liveHValid: bool, liveHMbits: int
  ): bool =
    pauseRem > 0 and liveHValid and liveHMbits <= wakeupHCap(backoffCur)

  pure def nextPauseOnFail(backoffCur: int): int = {
    val raw = if (backoffCur == 0) 3 else backoffCur * 2
    if (raw > 12) 12 else raw
  }

  // 4. Vectorized BF16 V4 Ground Max-Chunk-4 Striping
  pure def bf16GroundMaxChunk(v4Ready: bool, kDim: int): int =
    if (v4Ready and kDim > 0 and kDim % 4 == 0) 4 else 8

  // State machine variables
  var dfOn: bool
  var dfPfHit: bool
  var dfCap: int
  var auxN: int
  var auxCand: bool
  var lastPreempted: bool
  var pfDiscardsSubcap: int

  var propN: int
  var brCnt: int
  var spineCap: int
  var p01Milli: int
  var allowBranch: bool
  var maxForks: int

  var consecBlocks: int
  var pauseRem: int
  var backoffCur: int
  var onProbation: bool
  var doubleEblkAfterWakeup: bool

  var v4Ready: bool
  var kDim: int
  var maxChunk: int

  action init = all {
    dfOn' = true,
    dfPfHit' = false,
    dfCap' = 8,
    auxN' = 0,
    auxCand' = false,
    lastPreempted' = false,
    pfDiscardsSubcap' = 0,

    propN' = 8,
    brCnt' = 0,
    spineCap' = 8,
    p01Milli' = 900,
    allowBranch' = true,
    maxForks' = 0,

    consecBlocks' = 0,
    pauseRem' = 0,
    backoffCur' = 0,
    onProbation' = false,
    doubleEblkAfterWakeup' = false,

    v4Ready' = true,
    kDim' = 16896,
    maxChunk' = 4,
  }

  action stepAuxArbitration = {
    nondet on = oneOf(Set(true, false))
    nondet pf = oneOf(Set(true, false))
    nondet cap = oneOf(Set(8, 16))
    nondet an = oneOf(Set(2, 4, 6, 8, 12, 16))
    nondet cand = oneOf(Set(true, false))
    val notCd = pauseRem == 0
    val pre = auxPreemptDflashAdmissible(an, cap, on, pf, notCd, cand)
    all {
      dfOn' = on,
      dfPfHit' = pf,
      dfCap' = cap,
      auxN' = an,
      auxCand' = cand,
      lastPreempted' = pre,
      pfDiscardsSubcap' = if (pre and on and pf and notCd and an < cap) pfDiscardsSubcap + 1 else pfDiscardsSubcap,
      propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
      p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
      consecBlocks' = consecBlocks, pauseRem' = pauseRem, backoffCur' = backoffCur,
      onProbation' = onProbation, doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
      v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
    }
  }

  action stepTreeBuild = {
    nondet p01 = oneOf(Set(400, 649, 650, 750, 849, 850, 920, 980))
    nondet ab = oneOf(Set(true, false))
    nondet pn = oneOf(Set(2, 4, 6, 8, 16))
    val mf = spinePreservingMaxForks(p01, ab)
    val maxBr = if (pn > 2) (if (mf < pn - 2) mf else pn - 2) else 0
    val sc = treeSpineCapacity(pn, maxBr)
    all {
      p01Milli' = p01,
      allowBranch' = ab,
      maxForks' = mf,
      propN' = pn,
      brCnt' = maxBr,
      spineCap' = sc,
      dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
      auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
      consecBlocks' = consecBlocks, pauseRem' = pauseRem, backoffCur' = backoffCur,
      onProbation' = onProbation, doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
      v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
    }
  }

  action stepEblkWave = {
    nondet blocked = oneOf(Set(true, false))
    if (pauseRem > 0) {
      all {
        pauseRem' = pauseRem - 1,
        consecBlocks' = consecBlocks,
        backoffCur' = backoffCur,
        onProbation' = false,
        doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
        dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
        auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
        propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
        p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
        v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
      }
    } else if (not(blocked)) {
      all {
        consecBlocks' = 0,
        pauseRem' = 0,
        backoffCur' = 0,
        onProbation' = false,
        doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
        dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
        auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
        propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
        p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
        v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
      }
    } else {
      val nc = consecBlocks + 1
      if (nc >= 2) {
        val np = nextPauseOnFail(backoffCur)
        all {
          consecBlocks' = 0,
          pauseRem' = np,
          backoffCur' = np,
          onProbation' = false,
          doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
          dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
          auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
          propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
          p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
          v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
        }
      } else {
        all {
          consecBlocks' = nc,
          pauseRem' = 0,
          backoffCur' = backoffCur,
          onProbation' = false,
          // A probation canary that fails MUST pause immediately, never stay at pauseRem=0!
          doubleEblkAfterWakeup' = (doubleEblkAfterWakeup or onProbation),
          dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
          auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
          propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
          p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
          v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
        }
      }
    }
  }

  action stepProbationWakeup = {
    nondet hValid = oneOf(Set(true, false))
    nondet hMbits = oneOf(Set(300, 650, 700, 900, 1200))
    val wake = probationWakeupAdmissible(pauseRem, backoffCur, hValid, hMbits)
    if (wake) {
      val nc = if (consecBlocks >= 1) consecBlocks else 1
      all {
        pauseRem' = 0,
        consecBlocks' = nc,
        backoffCur' = backoffCur,
        onProbation' = true,
        doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
        dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
        auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
        propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
        p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
        v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
      }
    } else {
      all {
        pauseRem' = pauseRem, consecBlocks' = consecBlocks, backoffCur' = backoffCur,
        onProbation' = onProbation, doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
        dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
        auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
        propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
        p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
        v4Ready' = v4Ready, kDim' = kDim, maxChunk' = maxChunk,
      }
    }
  }

  action stepBf16GroundChunk = {
    nondet rdy = oneOf(Set(true, false))
    nondet k = oneOf(Set(0, 63, 2816, 16896))
    val mc = bf16GroundMaxChunk(rdy, k)
    all {
      v4Ready' = rdy,
      kDim' = k,
      maxChunk' = mc,
      dfOn' = dfOn, dfPfHit' = dfPfHit, dfCap' = dfCap,
      auxN' = auxN, auxCand' = auxCand, lastPreempted' = lastPreempted, pfDiscardsSubcap' = pfDiscardsSubcap,
      propN' = propN, brCnt' = brCnt, spineCap' = spineCap,
      p01Milli' = p01Milli, allowBranch' = allowBranch, maxForks' = maxForks,
      consecBlocks' = consecBlocks, pauseRem' = pauseRem, backoffCur' = backoffCur,
      onProbation' = onProbation, doubleEblkAfterWakeup' = doubleEblkAfterWakeup,
    }
  }

  action step = any {
    stepAuxArbitration,
    stepTreeBuild,
    stepEblkWave,
    stepProbationWakeup,
    stepBf16GroundChunk,
  }

  // Invariants
  val invZeroSubcapPrefetchDiscard: bool =
    pfDiscardsSubcap == 0

  val invSpineCapacityExactAndBounded: bool =
    spineCap >= 2 and spineCap <= propN and spineCap == propN - brCnt

  val invLockinZeroForksAndBounded: bool =
    maxForks <= 2 and (p01Milli >= 850 implies maxForks == 0)

  val invProbationNoDoubleEblkAndBoundedPause: bool =
    not(doubleEblkAfterWakeup) and
    pauseRem >= 0 and pauseRem <= 12 and
    backoffCur >= 0 and backoffCur <= 12 and
    (onProbation implies (pauseRem == 0 and consecBlocks >= 1))

  val invBf16ChunkSound: bool =
    (maxChunk == 4 or maxChunk == 8) and
    ((v4Ready and kDim > 0 and kDim % 4 == 0) implies maxChunk == 4) and
    ((not(v4Ready) or kDim == 0 or kDim % 4 != 0) implies maxChunk == 8)

  val allInvariants: bool =
    invZeroSubcapPrefetchDiscard and
    invSpineCapacityExactAndBounded and
    invLockinZeroForksAndBounded and
    invProbationNoDoubleEblkAndBoundedPause and
    invBf16ChunkSound
}

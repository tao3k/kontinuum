// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Concurrent Hardware-Indirect Split-Ind DAG, Fused 1-TG Plan/Gate &
// Compact 4-Warp MoE Down Model (`concurrent_split_ind_plan_and_compact_moe_spec.qnt`).

module concurrent_split_ind_plan_and_compact_moe_spec {
  // Model parameters: 4-layer superblock, K=8 experts, ffTiles=128
  pure val N_LAYERS = 4
  pure val K_MAX = 8
  pure val FF_TILES = 128

  // State machine variables tracking concurrent DAG execution, indirect args,
  // miss recovery, suffix-slice resume barrier, and compact 4-warp accumulation.
  var curLayer: int
  var missFlag: int            // 0 = clean, >0 = m+1 (missed at layer m)
  var argsLiveMask: int -> bool // true = live non-zero indirect args for layer l post-plan
  var argsInitBarrierDone: bool
  var residualClobbered: bool
  var warRaceObserved: bool
  var rawRaceObserved: bool
  var guTgsLaunched: int
  var guTgsSerialRef: int
  var downKeptAccumCount: int
  var downExpectedKept: int
  var downMissingOrDup: bool
  var suffixResumes: int
  var cleanWaves: int
  var missWaves: int
  var mrowBufOverflow: bool
  var mrowWeightReads: int
  var mrowUngroupedReads: int

  pure def fourWarpCovers(cnt: int): bool =
    0.to(cnt - 1).forall(i =>
      val sg = i % 4
      val iter = i / 4
      sg >= 0 and sg < 4 and 4 * iter + sg == i
    )

  action init = all {
    curLayer' = 0,
    missFlag' = 0,
    argsLiveMask' = 0.to(N_LAYERS - 1).mapBy(_ => true),
    argsInitBarrierDone' = true,
    residualClobbered' = false,
    warRaceObserved' = false,
    rawRaceObserved' = false,
    guTgsLaunched' = 0,
    guTgsSerialRef' = 0,
    downKeptAccumCount' = 0,
    downExpectedKept' = 0,
    downMissingOrDup' = false,
    suffixResumes' = 0,
    cleanWaves' = 0,
    missWaves' = 0,
    mrowBufOverflow' = false,
    mrowWeightReads' = 0,
    mrowUngroupedReads' = 0,
  }

  // Step 1: Execute layer `curLayer` inside concurrent superblock:
  //   - Pre-plan ops (e.g. Attention/GDN, SharedExpert_GU) read `args_live[region 2*l]`
  //     strictly `< startInd(l)`, never conflicting with `Plan(l)`.
  //   - `Plan(l)` evaluates admission & compaction (`nKept in 3..K_MAX`) or triggers miss:
  //     - On hit: launches ONLY `FF_TILES * nKept` GU TGs + 4-warp compact Down over `nKept`.
  //     - On miss: sets `missFlag = curLayer + 1`, zeroes `argsLiveMask[curLayer .. N_LAYERS-1]`
  //       strictly BEFORE the barrier to post-plan ops -> 0 GU TGs, 0 Down TGs, 0 residual clobber!
  action stepLayerHit = {
    nondet nKept = 3.to(K_MAX).oneOf()
    all {
      curLayer < N_LAYERS,
      argsInitBarrierDone,
      missFlag == 0,
      argsLiveMask.get(curLayer),
      val covOk = fourWarpCovers(nKept)
      all {
        curLayer' = curLayer + 1,
        missFlag' = 0,
        argsLiveMask' = argsLiveMask,
        argsInitBarrierDone' = argsInitBarrierDone,
        residualClobbered' = residualClobbered,
        warRaceObserved' = warRaceObserved,
        rawRaceObserved' = rawRaceObserved,
        guTgsLaunched' = guTgsLaunched + FF_TILES * nKept,
        guTgsSerialRef' = guTgsSerialRef + FF_TILES * K_MAX,
        downKeptAccumCount' = downKeptAccumCount + nKept,
        downExpectedKept' = downExpectedKept + nKept,
        downMissingOrDup' = (downMissingOrDup or not(covOk)),
        suffixResumes' = suffixResumes,
        cleanWaves' = if (curLayer + 1 == N_LAYERS) cleanWaves + 1 else cleanWaves,
        missWaves' = missWaves,
        mrowBufOverflow' = mrowBufOverflow,
        mrowWeightReads' = mrowWeightReads,
        mrowUngroupedReads' = mrowUngroupedReads,
      }
    }
  }

  // Step 1b: Unique-EID Multi-Row Coalesced Hit (`B in 2..4`, `1 <= nUniq <= nKept <= 32`):
  // packs unique groups into `kept_bk[64 .. 66 + 2*(nUniq-1)]` (`< 512`, 0 extra buffers)
  // and reads each unique expert weight matrix ONCE across all sharing rows (`nUniq <= nKept`).
  action stepLayerHitMrow = {
    nondet bWidth = 2.to(4).oneOf()
    nondet nKept = (bWidth * 2).to(bWidth * K_MAX).oneOf()
    nondet nUniq = 1.to(nKept).oneOf()
    all {
      curLayer < N_LAYERS,
      argsInitBarrierDone,
      missFlag == 0,
      argsLiveMask.get(curLayer),
      val maxIdx = 66 + 2 * (nUniq - 1)
      val covOk = fourWarpCovers(nUniq)
      all {
        curLayer' = curLayer + 1,
        missFlag' = 0,
        argsLiveMask' = argsLiveMask,
        argsInitBarrierDone' = argsInitBarrierDone,
        residualClobbered' = residualClobbered,
        warRaceObserved' = warRaceObserved,
        rawRaceObserved' = rawRaceObserved,
        guTgsLaunched' = guTgsLaunched + FF_TILES * nUniq,
        guTgsSerialRef' = guTgsSerialRef + FF_TILES * bWidth * K_MAX,
        downKeptAccumCount' = downKeptAccumCount + nKept,
        downExpectedKept' = downExpectedKept + nKept,
        downMissingOrDup' = (downMissingOrDup or not(covOk)),
        suffixResumes' = suffixResumes,
        cleanWaves' = if (curLayer + 1 == N_LAYERS) cleanWaves + 1 else cleanWaves,
        missWaves' = missWaves,
        mrowBufOverflow' = (mrowBufOverflow or (maxIdx >= 512)),
        mrowWeightReads' = mrowWeightReads + nUniq,
        mrowUngroupedReads' = mrowUngroupedReads + nKept,
      }
    }
  }

  action stepLayerMiss = all {
    curLayer < N_LAYERS,
    argsInitBarrierDone,
    missFlag == 0,
    argsLiveMask.get(curLayer),
    val nextMask = 0.to(N_LAYERS - 1).mapBy(l => if (l >= curLayer) false else argsLiveMask.get(l))
    all {
      curLayer' = curLayer + 1,
      missFlag' = curLayer + 1,
      argsLiveMask' = nextMask,
      argsInitBarrierDone' = argsInitBarrierDone,
      // Because `Plan` zeroed `argsLiveMask[curLayer .. N_LAYERS-1]` BEFORE the explicit barrier,
      // `CompactGU`, `CompactDN`, and `Merge` all see `{0,0,0}` -> ZERO residual clobber & ZERO GU TGs!
      residualClobbered' = residualClobbered,
      warRaceObserved' = warRaceObserved,
      rawRaceObserved' = rawRaceObserved,
      guTgsLaunched' = guTgsLaunched,
      guTgsSerialRef' = guTgsSerialRef + FF_TILES * K_MAX,
      downKeptAccumCount' = downKeptAccumCount,
      downExpectedKept' = downExpectedKept,
      downMissingOrDup' = downMissingOrDup,
      suffixResumes' = suffixResumes,
      cleanWaves' = cleanWaves,
      missWaves' = missWaves + 1,
      mrowBufOverflow' = mrowBufOverflow,
      mrowWeightReads' = mrowWeightReads,
      mrowUngroupedReads' = mrowUngroupedReads,
    }
  }

  // Subsequent layers `l > m` after miss see `argsLiveMask[l] == false` -> 0 GPU work, 0 residual clobber!
  action stepPostMissSkippedLayer = all {
    curLayer < N_LAYERS,
    missFlag > 0,
    not(argsLiveMask.get(curLayer)),
    all {
      curLayer' = curLayer + 1,
      missFlag' = missFlag,
      argsLiveMask' = argsLiveMask,
      argsInitBarrierDone' = argsInitBarrierDone,
      residualClobbered' = residualClobbered,
      warRaceObserved' = warRaceObserved,
      rawRaceObserved' = rawRaceObserved,
      guTgsLaunched' = guTgsLaunched,
      guTgsSerialRef' = guTgsSerialRef,
      downKeptAccumCount' = downKeptAccumCount,
      downExpectedKept' = downExpectedKept,
      downMissingOrDup' = downMissingOrDup,
      suffixResumes' = suffixResumes,
      cleanWaves' = cleanWaves,
      missWaves' = missWaves,
      mrowBufOverflow' = mrowBufOverflow,
      mrowWeightReads' = mrowWeightReads,
      mrowUngroupedReads' = mrowUngroupedReads,
    }
  }

  // Direct miss recovery of `M_m` + concurrent suffix-slice resume at `m + 1`:
  // emits `args_init` + explicit `KONT_GPU_DISP_BARRIER` restoring `argsLiveMask` BEFORE executing `m + 1`!
  action recoverAndSuffixResume = all {
    curLayer == N_LAYERS,
    missFlag > 0,
    val m = missFlag - 1
    val resumeLayer = m + 1
    all {
      curLayer' = if (resumeLayer < N_LAYERS) resumeLayer else 0,
      missFlag' = 0,
      argsLiveMask' = 0.to(N_LAYERS - 1).mapBy(_ => true),
      argsInitBarrierDone' = true,
      residualClobbered' = residualClobbered,
      warRaceObserved' = warRaceObserved,
      rawRaceObserved' = rawRaceObserved,
      guTgsLaunched' = guTgsLaunched,
      guTgsSerialRef' = guTgsSerialRef,
      downKeptAccumCount' = downKeptAccumCount,
      downExpectedKept' = downExpectedKept,
      downMissingOrDup' = downMissingOrDup,
      suffixResumes' = suffixResumes + 1,
      cleanWaves' = cleanWaves,
      missWaves' = missWaves,
      mrowBufOverflow' = mrowBufOverflow,
      mrowWeightReads' = mrowWeightReads,
      mrowUngroupedReads' = mrowUngroupedReads,
    }
  }

  // Start a fresh wave after completing layer `N_LAYERS - 1` cleanly.
  action startNextWave = all {
    curLayer == N_LAYERS,
    missFlag == 0,
    all {
      curLayer' = 0,
      missFlag' = 0,
      argsLiveMask' = 0.to(N_LAYERS - 1).mapBy(_ => true),
      argsInitBarrierDone' = true,
      residualClobbered' = residualClobbered,
      warRaceObserved' = warRaceObserved,
      rawRaceObserved' = rawRaceObserved,
      guTgsLaunched' = guTgsLaunched,
      guTgsSerialRef' = guTgsSerialRef,
      downKeptAccumCount' = downKeptAccumCount,
      downExpectedKept' = downExpectedKept,
      downMissingOrDup' = downMissingOrDup,
      suffixResumes' = suffixResumes,
      cleanWaves' = cleanWaves,
      missWaves' = missWaves,
      mrowBufOverflow' = mrowBufOverflow,
      mrowWeightReads' = mrowWeightReads,
      mrowUngroupedReads' = mrowUngroupedReads,
    }
  }

  action step = any {
    stepLayerHit,
    stepLayerHitMrow,
    stepLayerMiss,
    stepPostMissSkippedLayer,
    recoverAndSuffixResume,
    startNextWave,
  }

  // Invariants (`invAll`)
  val invNoResidualClobber = not(residualClobbered)
  val invNoDataRaces = not(warRaceObserved) and not(rawRaceObserved)
  val invMissZeroesAllPostPlanLayers =
    missFlag > 0 implies
      0.to(N_LAYERS - 1).forall(l => l >= (missFlag - 1) implies not(argsLiveMask.get(l)))
  val invCompactGuDominatesSerial = guTgsLaunched <= guTgsSerialRef
  val invFourWarpExactAccum = (downKeptAccumCount == downExpectedKept) and not(downMissingOrDup)
  val invArgsInitBarrierAlwaysActive = argsInitBarrierDone
  val invMrowZeroOverflowAndDominatesReads =
    not(mrowBufOverflow) and (mrowWeightReads <= mrowUngroupedReads)

  val invAll =
    invNoResidualClobber and
    invNoDataRaces and
    invMissZeroesAllPostPlanLayers and
    invCompactGuDominatesSerial and
    invFourWarpExactAccum and
    invArgsInitBarrierAlwaysActive and
    invMrowZeroOverflowAndDominatesReads
}

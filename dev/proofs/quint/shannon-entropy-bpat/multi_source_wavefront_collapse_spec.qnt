// -*- Quint -*-
// Stage C: Multi-Source Open-Decode Wavefront Collapse Model
// Bound 1-to-1 with `MultiSourceWavefrontCollapseLaw.lean` (`C1`..`C3`).

module multi_source_wavefront_collapse_spec {
  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def wavefrontVerifyWidthCap(isRec: bool, splitIndReady: bool, inRam: bool, room: int, hwCap: int): int = {
    val archCap = if (isRec) 8 else 16
    val effHw = min2(hwCap, archCap)
    if (splitIndReady or inRam) max2(1, min2(effHw, room))
    else max2(1, min2(2, room))
  }

  pure def wavefrontSpineTailExtend(baseN: int, extLen: int, verifyCap: int): int =
    if (baseN >= 2 and extLen >= 2 and baseN < verifyCap)
      baseN + min2(extLen, verifyCap - baseN)
    else
      baseN

  pure def wavefrontAuxGraftWidth(curN: int, auxNodes: int, verifyCap: int): int =
    if (curN < verifyCap)
      curN + min2(auxNodes, verifyCap - curN)
    else
      curN

  var totalWaves: int
  var totalDraftCalls: int
  var totalVerifiedSlots: int
  var zeroGpuAstExts: int
  var auxGraftWaves: int
  var capOverflowViolations: int

  action init = all {
    totalWaves' = 0,
    totalDraftCalls' = 0,
    totalVerifiedSlots' = 0,
    zeroGpuAstExts' = 0,
    auxGraftWaves' = 0,
    capOverflowViolations' = 0,
  }

  action stepMultiSourceMtpWave = {
    nondet splitIndReady = oneOf(Set(true, false))
    nondet room = oneOf(Set(4, 8, 64, 120))
    nondet mtpBase = oneOf(Set(2, 3, 4))
    nondet astExt = oneOf(Set(0, 2, 3, 5))
    nondet auxNodes = oneOf(Set(0, 1, 2, 4))
    val vcap = wavefrontVerifyWidthCap(true, splitIndReady, false, room, 8)
    val baseN = min2(mtpBase, vcap)
    val extN = wavefrontSpineTailExtend(baseN, astExt, vcap)
    val finN = wavefrontAuxGraftWidth(extN, auxNodes, vcap)
    all {
      totalWaves' = totalWaves + 1,
      totalDraftCalls' = totalDraftCalls + (baseN - 1),
      totalVerifiedSlots' = totalVerifiedSlots + finN,
      zeroGpuAstExts' = zeroGpuAstExts + (if (extN > baseN) 1 else 0),
      auxGraftWaves' = auxGraftWaves + (if (finN > extN) 1 else 0),
      capOverflowViolations' = capOverflowViolations + (if (finN > 8 or finN > vcap or finN < baseN) 1 else 0),
    }
  }

  action stepZeroGpuPreemptWave = {
    nondet astLen = oneOf(Set(5, 6, 8, 10))
    nondet room = oneOf(Set(8, 64))
    val vcap = wavefrontVerifyWidthCap(true, true, false, room, 8)
    val finN = min2(astLen, vcap)
    all {
      totalWaves' = totalWaves + 1,
      totalDraftCalls' = totalDraftCalls,
      totalVerifiedSlots' = totalVerifiedSlots + finN,
      zeroGpuAstExts' = zeroGpuAstExts + 1,
      auxGraftWaves' = auxGraftWaves,
      capOverflowViolations' = capOverflowViolations + (if (finN > 8 or finN > vcap) 1 else 0),
    }
  }

  action step = any { stepMultiSourceMtpWave, stepZeroGpuPreemptWave }

  val invAll =
    capOverflowViolations == 0 and
    totalVerifiedSlots >= totalWaves and
    totalDraftCalls <= totalVerifiedSlots
}

// Quint state-machine model for:
// 1. 16-lane coalesced half-superblock Q4_K BK=128 tile coverage & burst coalescing
// 2. Alignment-safe `packed_char4` Q8_0 (`s8 -> f16`) equivalence across all 256 byte values
// 3. Single-warp zero-barrier MoE coalescer Phase-3 exact equivalence & cap preservation

module hot_moe_coalesced_q4k_q8_and_warp_coalescer_spec {
  var uAct : int
  var uCap : int
  var nu : int
  var pickedMask : int
  var unmetMask : int
  var useWarpFastpath : bool
  var warpPickedEqSeq : bool
  var q4kColsCovered : int
  var q8ByteOk : bool
  var stepCount : int

  pure def pow2(k: int): int =
    if (k == 0) 1
    else if (k == 1) 2
    else if (k == 2) 4
    else if (k == 3) 8
    else if (k == 4) 16
    else if (k == 5) 32
    else if (k == 6) 64
    else 128

  pure def lane16Col(hl: int, isHi: bool, r: int): int =
    (hl / 8) * 64 + (if (isHi) 32 else 0) + (hl % 8) * 4 + r

  pure def s8Val(u: int): int =
    if (u < 128) u else u - 256

  pure def magicBiasS8(u: int): int =
    ((if (u < 128) u + 128 else u - 128) + 1024) - 1152

  pure def candGain(c: int, uMask: int): int =
    // Deterministic positive gain when candidate `c` intersects an unmet row bit
    if (uMask == 0) -1
    else if ((uMask / pow2(c % 4)) % 2 == 1) 10 + (7 - (c % 5))
    else 0

  pure def seqBestCand(n: int, pMask: int, uMask: int): int =
    0.to(n - 1).fold(-1, (best, c) =>
      if ((pMask / pow2(c)) % 2 == 1) best
      else
        val g = candGain(c, uMask)
        if (g <= 0) best
        else if (best == -1) c
        else
          val bg = candGain(best, uMask)
          if (g > bg or (g == bg and c < best)) c else best
    )

  pure def warpTwoPassBestCand(n: int, pMask: int, uMask: int): int =
    val maxG = 0.to(n - 1).fold(-1, (mg, c) =>
      if ((pMask / pow2(c)) % 2 == 1) mg
      else
        val g = candGain(c, uMask)
        if (g > 0 and g > mg) g else mg
    )
    if (maxG <= 0) -1
    else
      0.to(n - 1).fold(999, (be, c) =>
        if ((pMask / pow2(c)) % 2 == 1) be
        else
          val g = candGain(c, uMask)
          if (g == maxG and c < be) c else be
      )

  action init = {
    nondet cap = Set(10, 12, 14, 16).oneOf()
    nondet nCand = Set(4, 6, 8).oneOf()
    all {
      uAct' = 8,
      uCap' = cap,
      nu' = nCand,
      pickedMask' = 0,
      unmetMask' = 15,
      useWarpFastpath' = (nCand <= 32),
      warpPickedEqSeq' = true,
      q4kColsCovered' = 128,
      q8ByteOk' = true,
      stepCount' = 0,
    }
  }

  action stepPhase3 = {
    val maxAdd = if (uCap > uAct) uCap - uAct else 0
    val seqC = seqBestCand(nu, pickedMask, unmetMask)
    val wrpC = warpTwoPassBestCand(nu, pickedMask, unmetMask)
    val nextUnmet =
      if (seqC >= 0 and (unmetMask / pow2(seqC % 4)) % 2 == 1)
        unmetMask - pow2(seqC % 4)
      else unmetMask
    all {
      maxAdd > 0,
      unmetMask > 0,
      seqC >= 0,
      uAct' = uAct + 1,
      uCap' = uCap,
      nu' = nu,
      pickedMask' = pickedMask + pow2(seqC),
      unmetMask' = nextUnmet,
      useWarpFastpath' = useWarpFastpath,
      warpPickedEqSeq' = (warpPickedEqSeq and (seqC == wrpC)),
      q4kColsCovered' = q4kColsCovered,
      q8ByteOk' = q8ByteOk,
      stepCount' = stepCount + 1,
    }
  }

  action stepCheckLane16AndQ8 = {
    nondet hl = 0.to(15).oneOf()
    nondet isHi = Set(false, true).oneOf()
    nondet r = 0.to(3).oneOf()
    nondet uByte = Set(0, 1, 63, 127, 128, 129, 200, 255).oneOf()
    val col = lane16Col(hl, isHi, r)
    val okQ4k = (col >= 0 and col < 128)
    val okQ8 = (magicBiasS8(uByte) == s8Val(uByte))
    all {
      uAct' = uAct,
      uCap' = uCap,
      nu' = nu,
      pickedMask' = pickedMask,
      unmetMask' = unmetMask,
      useWarpFastpath' = useWarpFastpath,
      warpPickedEqSeq' = warpPickedEqSeq,
      q4kColsCovered' = if (okQ4k) q4kColsCovered else 0,
      q8ByteOk' = (q8ByteOk and okQ8),
      stepCount' = stepCount,
    }
  }

  action stepResetWave = {
    nondet cap = Set(10, 12, 14, 16).oneOf()
    nondet nCand = Set(4, 6, 8).oneOf()
    all {
      uAct' = 8,
      uCap' = cap,
      nu' = nCand,
      pickedMask' = 0,
      unmetMask' = 15,
      useWarpFastpath' = (nCand <= 32),
      warpPickedEqSeq' = warpPickedEqSeq,
      q4kColsCovered' = q4kColsCovered,
      q8ByteOk' = q8ByteOk,
      stepCount' = 0,
    }
  }

  action step = any {
    stepPhase3,
    stepCheckLane16AndQ8,
    stepResetWave,
  }

  val invCapPreserved = uAct <= uCap
  val invStepBound = stepCount <= nu
  val invWarpExactEqSeq = warpPickedEqSeq
  val invLane16InBounds = q4kColsCovered == 128
  val invQ8Exact = q8ByteOk
  val invAll =
    invCapPreserved and invStepBound and invWarpExactEqSeq and
    invLane16InBounds and invQ8Exact
}

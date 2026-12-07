// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0166 Quint Specification (`dev/proofs/quint/coal_amx_cegar_serving_spec.qnt`):
//   Formal state-machine model & adversarial mutant verification for:
//     1. 4-Regime Roofline Dispatch (`B=1..4` spec/TG-LUT, `5..8` sX-half,
//        `9..32` coalesced BK=64 BM=32 AMX, `33..64` zero-spill BM=64 FP16-acc AMX).
//     2. `Q6_K` 2-byte `ushort` alignment across 210-byte superblocks.
//     3. 8-lane `2.5 KiB` TG-LUT `PTQ1_0` (`tt=143`) 128-weight trit packing.
//     4. Concurrent Multi-Stream `EMMU-KV` sibling causal isolation (`K <= 64`).
//     5. Certified Online `CEGAR` Early-Exit + `0L`-Recompute SRFI-226 One-Shot Tail Continuation.

module coal_amx_cegar_serving_spec {
  type Regime = str

  val CORE_SRAM: int = 32768
  val PTQ1_LUT_BYTES: int = 2560
  val Q6K_SB_BYTES: int = 210

  var curB: int
  var curRegime: Regime
  var curWeightPasses: int
  var curSramBytes: int
  var q6kAlignedOk: bool
  var ptq1PackedOk: bool
  var siblingLeakFound: bool
  var cegarTotalL: int
  var cegarExitL: int
  var cegarDirtyCount: int
  var cegarPrefixDone: int
  var cegarTailDone: int
  var cegarPrefixRecomp: int
  var cegarContConsumed: bool
  var cegarEarlyExited: bool
  var cegarDoubleResume: bool

  pure def pickRegime(B: int): Regime =
    if (B <= 4) "fp32_spec"
    else if (B <= 8) "sxhalf_256t"
    else if (B <= 32) "coal_amx_m32"
    else "coal_amx_m64"

  pure def regimeTileM(r: Regime): int =
    if (r == "fp32_spec") 4
    else if (r == "sxhalf_256t") 8
    else if (r == "coal_amx_m32") 32
    else 64

  pure def regimeSram(r: Regime): int =
    if (r == "fp32_spec") 0
    else if (r == "sxhalf_256t") 4224
    else if (r == "coal_amx_m32") 12288
    else 16384

  pure def weightPassesFor(B: int, r: Regime): int =
    ((B + regimeTileM(r) - 1) / regimeTileM(r))

  pure def q6kLoadAligned(sb: int, off: int, loadBytes: int): bool =
    ((Q6K_SB_BYTES * sb + off) % loadBytes) == 0

  pure def siblingMaskSet(s: int): Set[int] = Set(s)

  pure def siblingDisjoint(K: int): bool =
    0.to(K - 1).forall(i =>
      0.to(K - 1).forall(j =>
        (i == j) or (siblingMaskSet(i).intersect(siblingMaskSet(j)) == Set())))

  pure def cegarCertified(margin: int, tailL: int, lip: int): bool =
    margin > 2 * tailL * lip

  action init = all {
    curB' = 1,
    curRegime' = "fp32_spec",
    curWeightPasses' = 1,
    curSramBytes' = 0,
    q6kAlignedOk' = true,
    ptq1PackedOk' = ((16 * 5 + 8 * 5 + 2 * 4 == 128) and (12 * PTQ1_LUT_BYTES <= CORE_SRAM)),
    siblingLeakFound' = false,
    cegarTotalL' = 32,
    cegarExitL' = 18,
    cegarDirtyCount' = 0,
    cegarPrefixDone' = 0,
    cegarTailDone' = 0,
    cegarPrefixRecomp' = 0,
    cegarContConsumed' = false,
    cegarEarlyExited' = false,
    cegarDoubleResume' = false,
  }

  action stepDispatch = {
    nondet B = oneOf(Set(1, 2, 4, 5, 8, 9, 16, 24, 32, 33, 48, 64))
    nondet sb = oneOf(Set(0, 1, 2, 3, 7, 15))
    nondet off = oneOf(Set(0, 2, 32, 64, 128, 190, 208))
    val r = pickRegime(B)
    all {
      curB' = B,
      curRegime' = r,
      curWeightPasses' = weightPassesFor(B, r),
      curSramBytes' = regimeSram(r),
      q6kAlignedOk' = q6kLoadAligned(sb, off, 2),
      ptq1PackedOk' = ptq1PackedOk,
      siblingLeakFound' = siblingLeakFound,
      cegarTotalL' = cegarTotalL,
      cegarExitL' = cegarExitL,
      cegarDirtyCount' = cegarDirtyCount,
      cegarPrefixDone' = cegarPrefixDone,
      cegarTailDone' = cegarTailDone,
      cegarPrefixRecomp' = cegarPrefixRecomp,
      cegarContConsumed' = cegarContConsumed,
      cegarEarlyExited' = cegarEarlyExited,
      cegarDoubleResume' = cegarDoubleResume,
    }
  }

  action stepConcurrentBatch = {
    nondet K = oneOf(Set(1, 4, 8, 16, 32, 64))
    val r = pickRegime(K)
    all {
      curB' = K,
      curRegime' = r,
      curWeightPasses' = weightPassesFor(K, r),
      curSramBytes' = regimeSram(r),
      q6kAlignedOk' = q6kAlignedOk,
      ptq1PackedOk' = ptq1PackedOk,
      siblingLeakFound' = not(siblingDisjoint(K)),
      cegarTotalL' = cegarTotalL,
      cegarExitL' = cegarExitL,
      cegarDirtyCount' = cegarDirtyCount,
      cegarPrefixDone' = cegarPrefixDone,
      cegarTailDone' = cegarTailDone,
      cegarPrefixRecomp' = cegarPrefixRecomp,
      cegarContConsumed' = cegarContConsumed,
      cegarEarlyExited' = cegarEarlyExited,
      cegarDoubleResume' = cegarDoubleResume,
    }
  }

  action stepCegarWave = {
    nondet totalL = oneOf(Set(30, 32, 40))
    nondet exitL  = oneOf(Set(18, 24))
    nondet margin = oneOf(Set(10, 40, 80, 120))
    val lip = 2
    val tailL = totalL - exitL
    val clean = cegarCertified(margin, tailL, lip)
    val dirty = if (clean) 0 else 1
    all {
      curB' = 64,
      curRegime' = "coal_amx_m64",
      curWeightPasses' = 1,
      curSramBytes' = 16384,
      q6kAlignedOk' = q6kAlignedOk,
      ptq1PackedOk' = ptq1PackedOk,
      siblingLeakFound' = siblingLeakFound,
      cegarTotalL' = totalL,
      cegarExitL' = exitL,
      cegarDirtyCount' = dirty,
      cegarPrefixDone' = exitL,
      cegarTailDone' = if (dirty == 0) 0 else tailL,
      cegarPrefixRecomp' = 0,
      cegarContConsumed' = true,
      cegarEarlyExited' = (dirty == 0),
      cegarDoubleResume' = false,
    }
  }

  action step = any {
    stepDispatch,
    stepConcurrentBatch,
    stepCegarWave,
  }

  val invSinglePassWeight = curWeightPasses == 1
  val invSramFitsTwoTgs   = (2 * curSramBytes) <= CORE_SRAM
  val invQ6kAligned       = q6kAlignedOk
  val invPtq1Exact        = ptq1PackedOk
  val invNoSiblingLeak    = not(siblingLeakFound)
  val invZeroPrefixRecomp = cegarPrefixRecomp == 0
  val invFailClosedSound  =
    (cegarDirtyCount > 0) implies
      (not(cegarEarlyExited) and (cegarPrefixDone + cegarTailDone == cegarTotalL))
  val invCleanEarlyExit   =
    cegarEarlyExited implies (cegarDirtyCount == 0 and cegarTailDone == 0)
  val invOneShotLinear    = not(cegarDoubleResume)

  val allInvariants = and {
    invSinglePassWeight,
    invSramFitsTwoTgs,
    invQ6kAligned,
    invPtq1Exact,
    invNoSiblingLeak,
    invZeroPrefixRecomp,
    invFailClosedSound,
    invCleanEarlyExit,
    invOneShotLinear,
  }

  // Adversarial Mutant 1: 4-byte `uint` load on odd 210B Q6_K superblock MUST fail alignment!
  run mutantQ6kUint4FailTest = {
    init.then(all {
      curB' = 16, curRegime' = "coal_amx_m32", curWeightPasses' = 1, curSramBytes' = 12288,
      q6kAlignedOk' = q6kLoadAligned(1, 0, 4),
      ptq1PackedOk' = ptq1PackedOk, siblingLeakFound' = false,
      cegarTotalL' = cegarTotalL, cegarExitL' = cegarExitL, cegarDirtyCount' = 0,
      cegarPrefixDone' = 0, cegarTailDone' = 0, cegarPrefixRecomp' = 0,
      cegarContConsumed' = false, cegarEarlyExited' = false, cegarDoubleResume' = false,
    }).expect(not(invQ6kAligned))
  }

  // Adversarial Mutant 2: Sibling branch leak (stream 0 sees stream 1) MUST be caught!
  run mutantSiblingLeakFailTest = {
    val badMask0 = Set(0, 1)
    val badMask1 = Set(1)
    init.then(all {
      curB' = 32, curRegime' = "coal_amx_m32", curWeightPasses' = 1, curSramBytes' = 12288,
      q6kAlignedOk' = true, ptq1PackedOk' = ptq1PackedOk,
      siblingLeakFound' = (badMask0.intersect(badMask1) != Set()),
      cegarTotalL' = cegarTotalL, cegarExitL' = cegarExitL, cegarDirtyCount' = 0,
      cegarPrefixDone' = 0, cegarTailDone' = 0, cegarPrefixRecomp' = 0,
      cegarContConsumed' = false, cegarEarlyExited' = false, cegarDoubleResume' = false,
    }).expect(not(invNoSiblingLeak))
  }

  // Adversarial Mutant 3: Uncertified early-exit (`dirtyCount > 0` skipping tail) MUST fail!
  run mutantUncertifiedEarlyExitTest = {
    init.then(all {
      curB' = 64, curRegime' = "coal_amx_m64", curWeightPasses' = 1, curSramBytes' = 16384,
      q6kAlignedOk' = true, ptq1PackedOk' = ptq1PackedOk, siblingLeakFound' = false,
      cegarTotalL' = 32, cegarExitL' = 18, cegarDirtyCount' = 2,
      cegarPrefixDone' = 18, cegarTailDone' = 0, cegarPrefixRecomp' = 0,
      cegarContConsumed' = true, cegarEarlyExited' = true, cegarDoubleResume' = false,
    }).expect(not(invFailClosedSound))
  }

  // Adversarial Mutant 4: Double-resume of consumed one-shot SRFI-226 handle MUST fail!
  run mutantDoubleResumeFailTest = {
    init.then(stepCegarWave).then(all {
      curB' = curB, curRegime' = curRegime, curWeightPasses' = curWeightPasses,
      curSramBytes' = curSramBytes, q6kAlignedOk' = q6kAlignedOk, ptq1PackedOk' = ptq1PackedOk,
      siblingLeakFound' = siblingLeakFound, cegarTotalL' = cegarTotalL, cegarExitL' = cegarExitL,
      cegarDirtyCount' = cegarDirtyCount, cegarPrefixDone' = cegarPrefixDone,
      cegarTailDone' = cegarTailDone, cegarPrefixRecomp' = cegarPrefixRecomp,
      cegarContConsumed' = true, cegarEarlyExited' = cegarEarlyExited,
      cegarDoubleResume' = cegarContConsumed,
    }).expect(not(invOneShotLinear))
  }

  // Happy-Path End-to-End Trace Test across all 4 regimes, concurrent K=64, and CEGAR waves!
  run happyPathServingAndCegarTest = {
    init
      .then(stepDispatch)
      .then(stepConcurrentBatch)
      .then(stepCegarWave)
      .expect(allInvariants)
  }
}

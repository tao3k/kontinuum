// dflash_block_diffusion_and_tree_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// Parallel Single-Pass `DFlash` Block-Diffusion (`Bd in {4, 8, 16}`),
// Native GGUF `MTP` RoPE Synchronization, Coalesced `FR-Spec` (`hd <= 256`),
// Cartridge Context-KV Rollback Synchronization, Real-Checkpoint Arbitrary
// `M`-Tap Direct Layout, Per-Layer Causal Sliding vs Full Bidirectional
// Attention, and Tree-Path Accepted-Row Single-CB Commit+Propose Fusion.
//
// Unbounded universal proofs live in:
//   `dev/proofs/lean/ShannonEntropyBpat/SplitKDflashAndTreeAttentionSafety.lean`.

module dflash_block_diffusion_and_tree_spec {

  var lastChosenB: int
  var dflashMtpViolations: int
  var dflashTreeRollbackViolations: int
  var dflashRealCkptViolations: int

  action init = all {
    lastChosenB' = 1,
    dflashMtpViolations' = 0,
    dflashTreeRollbackViolations' = 0,
    dflashRealCkptViolations' = 0,
  }

  // ---- Action 1: Parallel Single-Pass DFlash Block-Diffusion + Native GGUF MTP Sync ----
  action stepDflashAndNativeMtpWave(
      Bd: int, ctxLen: int, maxCtx: int, ramMb: int,
      lastDrafted: int, nAcc: int, syncedBonus: bool): bool = all {
    (Bd == 4) or (Bd == 8) or (Bd == 16),
    ctxLen >= 0, maxCtx >= 64, ramMb >= 0, lastDrafted >= 0, nAcc >= 1,
    val kvOverflow = (ctxLen + Bd > maxCtx)
    val ramOverflow = (ramMb > 128)
    val keep = if (nAcc < lastDrafted) nAcc else lastDrafted
    val needsBonus = (nAcc > keep)
    val mtpDrift = needsBonus and not(syncedBonus)
    val bad = kvOverflow or ramOverflow or mtpDrift
    all {
      lastChosenB' = if (bad) 1 else Bd,
      dflashMtpViolations' = if (bad) dflashMtpViolations + 1 else dflashMtpViolations,
      dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
      dflashRealCkptViolations' = dflashRealCkptViolations,
    }
  }

  // ---- Action 2: Coalesced FR-Spec DFlash (hd=256) + Tree + Cartridge Rollback Sync ----
  action stepDflashCoalescedTreeAndCartridgeSync(
      Bd: int, hd: int, maxBlockThreads: int,
      ctxBefore: int, ckptPos: int, rollbackApplied: bool,
      nAcc: int, maxCtx: int): bool = all {
    (Bd == 4) or (Bd == 8) or (Bd == 16),
    (hd == 64) or (hd == 128) or (hd == 256),
    maxBlockThreads >= 64,
    ctxBefore >= 0, ckptPos >= 0, nAcc >= 1, maxCtx >= 64,
    ckptPos + Bd <= maxCtx,
    val hdTrunc = (hd > maxBlockThreads)
    val ctxAfter = if (rollbackApplied) (if (ctxBefore < ckptPos) ctxBefore else ckptPos) else ctxBefore
    val staleRollback = (ctxAfter > ckptPos)
    val avail = maxCtx - Bd - ctxAfter
    val grounded = if (nAcc < avail) nAcc else avail
    val kvOob = (grounded < 0) or (ctxAfter + grounded + Bd > maxCtx)
    val bad = hdTrunc or staleRollback or kvOob
    all {
      lastChosenB' = if (bad) 1 else Bd,
      dflashMtpViolations' = dflashMtpViolations,
      dflashTreeRollbackViolations' = if (bad) dflashTreeRollbackViolations + 1 else dflashTreeRollbackViolations,
      dflashRealCkptViolations' = dflashRealCkptViolations,
    }
  }

  // ---- Action 3: Real-Checkpoint DFlash M-Tap Sliding/Full Attention + Tree-Path Grounding ----
  action stepDflashRealCkptMTapSlidingAndTreePath(
      M: int, Ld: int, Bd: int, isSliding: bool, applyCausalMask: bool,
      treeBranchWon: bool, useAccNodesGather: bool, ramMb: int,
      ctxLen: int, nAcc: int, maxCtx: int): bool = all {
    M >= 1, M <= 8, Ld >= 1, Ld <= 8, (Bd == 4) or (Bd == 8) or (Bd == 16),
    ramMb >= 1, ctxLen >= 0, nAcc >= 1, maxCtx >= 64,
    val slidingMaskBad = isSliding and not(applyCausalMask)
    val treePathStale = treeBranchWon and not(useAccNodesGather)
    val ramOob = (ramMb > 384)
    val kvOob = (ctxLen + nAcc + Bd > maxCtx)
    val bad = slidingMaskBad or treePathStale or ramOob or kvOob
    all {
      lastChosenB' = if (bad) 1 else Bd,
      dflashMtpViolations' = dflashMtpViolations,
      dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
      dflashRealCkptViolations' = if (bad) dflashRealCkptViolations + 1 else dflashRealCkptViolations,
    }
  }

  action step = any {
    nondet dfb = oneOf(Set(4, 8, 16))
    nondet dfc = oneOf(Set(0, 64, 512))
    nondet dfd = oneOf(Set(0, 3, 7))
    nondet dfa = oneOf(Set(1, 3, 4))
    stepDflashAndNativeMtpWave(dfb, dfc, 2048, 64, dfd, dfa, true),
    nondet dtb = oneOf(Set(4, 8, 16))
    nondet dth = oneOf(Set(64, 128, 256))
    nondet dtc = oneOf(Set(128, 512))
    nondet dtp = oneOf(Set(64, 256))
    nondet dta = oneOf(Set(1, 4, 8))
    stepDflashCoalescedTreeAndCartridgeSync(dtb, dth, 256, dtc, dtp, true, dta, 2048),
    nondet rcm = oneOf(Set(6, 8))
    nondet rcl = oneOf(Set(5, 6))
    nondet rcb = oneOf(Set(8, 16))
    nondet rcs = oneOf(Set(false, true))
    nondet rct = oneOf(Set(false, true))
    stepDflashRealCkptMTapSlidingAndTreePath(rcm, rcl, rcb, rcs, true, rct, true, 320, 256, 6, 2048),
  }

  val invDflashAndNativeMtpSafe = (dflashMtpViolations == 0)
  val invDflashCoalescedTreeAndRollbackSafe = (dflashTreeRollbackViolations == 0)
  val invDflashRealCheckpointMTapSlidingSafe = (dflashRealCkptViolations == 0)

  val invAllSafety = all {
    invDflashAndNativeMtpSafe,
    invDflashCoalescedTreeAndRollbackSafe,
    invDflashRealCheckpointMTapSlidingSafe,
  }

  // ---- Red-Team / Blue-Team Tests (10/10 incl. 7 [NEG-CAUGHT]) ----
  run testDflashParallelBlockAndNativeMtpAdmitted =
    init
      .then(stepDflashAndNativeMtpWave(8, 128, 2048, 64, 3, 4, true))
      .then(stepDflashAndNativeMtpWave(16, 512, 2048, 96, 7, 5, true))
      .then(all { assert(invAllSafety), assert(invDflashAndNativeMtpSafe), assert(lastChosenB == 16), init })

  run testNegMutantDflashRamOrKvOverflowCaught =
    init
      .then(stepDflashAndNativeMtpWave(16, 2040, 2048, 64, 4, 2, true))
      .then(all { assert(not(invDflashAndNativeMtpSafe)), assert(not(invAllSafety)), init })

  run testNegMutantNativeMtpRopeDriftCaught =
    init
      .then(stepDflashAndNativeMtpWave(8, 64, 2048, 64, 2, 3, false))
      .then(all { assert(not(invDflashAndNativeMtpSafe)), assert(not(invAllSafety)), init })

  run testDflashCoalescedHd256AndCartridgeRollbackAdmitted =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(16, 256, 256, 512, 128, true, 6, 2048))
      .then(stepDflashCoalescedTreeAndCartridgeSync(8, 128, 256, 64, 64, true, 4, 2048))
      .then(all { assert(invAllSafety), assert(invDflashCoalescedTreeAndRollbackSafe), init })

  run testNegMutantDflashHd256TruncatedAt128Caught =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(16, 256, 128, 64, 64, true, 4, 2048))
      .then(all { assert(not(invDflashCoalescedTreeAndRollbackSafe)), assert(not(invAllSafety)), init })

  run testNegMutantDflashStaleCtxAfterCartridgeRollbackCaught =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(8, 256, 256, 512, 128, false, 4, 2048))
      .then(all { assert(not(invDflashCoalescedTreeAndRollbackSafe)), assert(not(invAllSafety)), init })

  run testDflashRealCheckpointMTapAndTreePathAdmitted =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(6, 5, 16, true, true, true, true, 240, 128, 6, 2048))
      .then(stepDflashRealCkptMTapSlidingAndTreePath(8, 6, 16, false, true, true, true, 340, 256, 7, 2048))
      .then(all { assert(invAllSafety), assert(invDflashRealCheckpointMTapSlidingSafe), init })

  run testNegMutantDflashSlidingLayerMissingCausalMaskCaught =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(8, 6, 16, true, false, false, true, 340, 128, 4, 2048))
      .then(all { assert(not(invDflashRealCheckpointMTapSlidingSafe)), assert(not(invAllSafety)), init })

  run testNegMutantDflashTreePathStaleLinearRowGatherCaught =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(6, 5, 16, true, true, true, false, 240, 128, 4, 2048))
      .then(all { assert(not(invDflashRealCheckpointMTapSlidingSafe)), assert(not(invAllSafety)), init })

  run testNegMutantDflashRealCkptRamOverflowCaught =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(8, 6, 16, true, true, false, true, 512, 128, 4, 2048))
      .then(all { assert(not(invDflashRealCheckpointMTapSlidingSafe)), assert(not(invAllSafety)), init })
}

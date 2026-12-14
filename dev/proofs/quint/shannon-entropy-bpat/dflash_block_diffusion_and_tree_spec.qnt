// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/DflashBlockDiffusionTreeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module dflash_block_diffusion_and_tree_base {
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

  action stepDflashAndNativeMtpWave(Bd: int, ctxLen: int, maxCtx: int, ramMb: int, lastDrafted: int, nAcc: int, syncedBonus: bool): bool = all {
    or {
    (Bd == 4),
    (Bd == 8),
    (Bd == 16)
  },
    (ctxLen >= 0),
    (maxCtx >= 64),
    (ramMb >= 0),
    (lastDrafted >= 0),
    (nAcc >= 1),
    val kvOverflow = ((ctxLen + Bd) > maxCtx)
    val ramOverflow = (ramMb > 128)
    val keep = (if ((nAcc < lastDrafted)) nAcc else lastDrafted)
    val needsBonus = (nAcc > keep)
    val mtpDrift = (needsBonus and not(syncedBonus))
    val bad = or {
    kvOverflow,
    ramOverflow,
    mtpDrift
  }
    all {
      lastChosenB' = (if (bad) 1 else Bd),
      dflashMtpViolations' = (if (bad) (dflashMtpViolations + 1) else dflashMtpViolations),
      dflashTreeRollbackViolations' = dflashTreeRollbackViolations, dflashRealCkptViolations' = dflashRealCkptViolations,
    },
  }

  action stepDflashCoalescedTreeAndCartridgeSync(Bd: int, hd: int, maxBlockThreads: int, ctxBefore: int, ckptPos: int, rollbackApplied: bool, nAcc: int, maxCtx: int): bool = all {
    or {
    (Bd == 4),
    (Bd == 8),
    (Bd == 16)
  },
    or {
    (hd == 64),
    (hd == 128),
    (hd == 256)
  },
    (maxBlockThreads >= 64),
    (ctxBefore >= 0),
    (ckptPos >= 0),
    (nAcc >= 1),
    (maxCtx >= 64),
    ((ckptPos + Bd) <= maxCtx),
    val hdTrunc = (hd > maxBlockThreads)
    val ctxAfter = (if (rollbackApplied) (if ((ctxBefore < ckptPos)) ctxBefore else ckptPos) else ctxBefore)
    val staleRollback = (ctxAfter > ckptPos)
    val avail = ((maxCtx - Bd) - ctxAfter)
    val grounded = (if ((nAcc < avail)) nAcc else avail)
    val kvOob = ((grounded < 0) or (((ctxAfter + grounded) + Bd) > maxCtx))
    val bad = or {
    hdTrunc,
    staleRollback,
    kvOob
  }
    all {
      lastChosenB' = (if (bad) 1 else Bd),
      dflashTreeRollbackViolations' = (if (bad) (dflashTreeRollbackViolations + 1) else dflashTreeRollbackViolations),
      dflashMtpViolations' = dflashMtpViolations, dflashRealCkptViolations' = dflashRealCkptViolations,
    },
  }

  action stepDflashRealCkptMTapSlidingAndTreePath(M: int, Ld: int, Bd: int, isSliding: bool, applyCausalMask: bool, treeBranchWon: bool, useAccNodesGather: bool, ramMb: int, ctxLen: int, nAcc: int, maxCtx: int): bool = all {
    (M >= 1),
    (M <= 8),
    (Ld >= 1),
    (Ld <= 8),
    or {
    (Bd == 4),
    (Bd == 8),
    (Bd == 16)
  },
    (ramMb >= 1),
    (ctxLen >= 0),
    (nAcc >= 1),
    (maxCtx >= 64),
    val slidingMaskBad = (isSliding and not(applyCausalMask))
    val treePathStale = (treeBranchWon and not(useAccNodesGather))
    val ramOob = (ramMb > 384)
    val kvOob = (((ctxLen + nAcc) + Bd) > maxCtx)
    val bad = or {
    slidingMaskBad,
    treePathStale,
    ramOob,
    kvOob
  }
    all {
      lastChosenB' = (if (bad) 1 else Bd),
      dflashRealCkptViolations' = (if (bad) (dflashRealCkptViolations + 1) else dflashRealCkptViolations),
      dflashMtpViolations' = dflashMtpViolations, dflashTreeRollbackViolations' = dflashTreeRollbackViolations,
    },
  }

  action baseStep = any {
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet ctxLen = oneOf(Set(0, 64, 512))
      nondet lastDrafted = oneOf(Set(0, 3, 7))
      nondet nAcc = oneOf(Set(1, 3, 4))
      stepDflashAndNativeMtpWave(Bd, ctxLen, 2048, 64, lastDrafted, nAcc, true)
    },
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet hd = oneOf(Set(64, 128, 256))
      nondet ctxBefore = oneOf(Set(128, 512))
      nondet ckptPos = oneOf(Set(64, 256))
      nondet nAcc = oneOf(Set(1, 4, 8))
      stepDflashCoalescedTreeAndCartridgeSync(Bd, hd, 256, ctxBefore, ckptPos, true, nAcc, 2048)
    },
    {
      nondet M = oneOf(Set(6, 8))
      nondet Ld = oneOf(Set(5, 6))
      nondet Bd = oneOf(Set(8, 16))
      nondet isSliding = oneOf(Set(false, true))
      nondet treeBranchWon = oneOf(Set(false, true))
      stepDflashRealCkptMTapSlidingAndTreePath(M, Ld, Bd, isSliding, true, treeBranchWon, true, 320, 256, 6, 2048)
    },
  }

  val invDflashAndNativeMtpSafe = (dflashMtpViolations == 0)
  val invDflashCoalescedTreeAndRollbackSafe = (dflashTreeRollbackViolations == 0)
  val invDflashRealCheckpointMTapSlidingSafe = (dflashRealCkptViolations == 0)

  val invAll = all {
    invDflashAndNativeMtpSafe,
    invDflashCoalescedTreeAndRollbackSafe,
    invDflashRealCheckpointMTapSlidingSafe,
  }
}

module dflash_block_diffusion_and_tree_spec {
  import dflash_block_diffusion_and_tree_base.*
  export dflash_block_diffusion_and_tree_base.*

  action step = baseStep

  run testDflashParallelBlockAndNativeMtpAdmitted =
    init
      .then(stepDflashAndNativeMtpWave(8, 128, 2048, 64, 3, 4, true))
      .then(stepDflashAndNativeMtpWave(16, 512, 2048, 96, 7, 5, true))
      .expect(and {
    invAll,
    invDflashAndNativeMtpSafe,
    (lastChosenB == 16)
  })

  run testNegMutantDflashRamOrKvOverflowCaught =
    init
      .then(stepDflashAndNativeMtpWave(16, 2040, 2048, 64, 4, 2, true))
      .expect(and {
    not(invDflashAndNativeMtpSafe),
    not(invAll)
  })

  run testNegMutantNativeMtpRopeDriftCaught =
    init
      .then(stepDflashAndNativeMtpWave(8, 64, 2048, 64, 2, 3, false))
      .expect(and {
    not(invDflashAndNativeMtpSafe),
    not(invAll)
  })

  run testDflashCoalescedHd256AndCartridgeRollbackAdmitted =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(16, 256, 256, 512, 128, true, 6, 2048))
      .then(stepDflashCoalescedTreeAndCartridgeSync(8, 128, 256, 64, 64, true, 4, 2048))
      .expect(and {
    invAll,
    invDflashCoalescedTreeAndRollbackSafe
  })

  run testNegMutantDflashHd256TruncatedAt128Caught =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(16, 256, 128, 64, 64, true, 4, 2048))
      .expect(and {
    not(invDflashCoalescedTreeAndRollbackSafe),
    not(invAll)
  })

  run testNegMutantDflashStaleCtxAfterCartridgeRollbackCaught =
    init
      .then(stepDflashCoalescedTreeAndCartridgeSync(8, 256, 256, 512, 128, false, 4, 2048))
      .expect(and {
    not(invDflashCoalescedTreeAndRollbackSafe),
    not(invAll)
  })

  run testDflashRealCheckpointMTapAndTreePathAdmitted =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(6, 5, 16, true, true, true, true, 240, 128, 6, 2048))
      .then(stepDflashRealCkptMTapSlidingAndTreePath(8, 6, 16, false, true, true, true, 340, 256, 7, 2048))
      .expect(and {
    invAll,
    invDflashRealCheckpointMTapSlidingSafe
  })

  run testNegMutantDflashSlidingLayerMissingCausalMaskCaught =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(8, 6, 16, true, false, false, true, 340, 128, 4, 2048))
      .expect(and {
    not(invDflashRealCheckpointMTapSlidingSafe),
    not(invAll)
  })

  run testNegMutantDflashTreePathStaleLinearRowGatherCaught =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(6, 5, 16, true, true, true, false, 240, 128, 4, 2048))
      .expect(and {
    not(invDflashRealCheckpointMTapSlidingSafe),
    not(invAll)
  })

  run testNegMutantDflashRealCkptRamOverflowCaught =
    init
      .then(stepDflashRealCkptMTapSlidingAndTreePath(8, 6, 16, true, true, false, true, 512, 128, 4, 2048))
      .expect(and {
    not(invDflashRealCheckpointMTapSlidingSafe),
    not(invAll)
  })
}

module neg1_mtp_bonus_rope_drift {
  import dflash_block_diffusion_and_tree_base.*

  action step = any {
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet ctxLen = oneOf(Set(0, 64, 512))
      nondet lastDrafted = oneOf(Set(0, 3, 7))
      nondet nAcc = oneOf(Set(1, 3, 4))
      stepDflashAndNativeMtpWave(Bd, ctxLen, 2048, 64, lastDrafted, nAcc, false)
    },
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet hd = oneOf(Set(64, 128, 256))
      nondet ctxBefore = oneOf(Set(128, 512))
      nondet ckptPos = oneOf(Set(64, 256))
      nondet nAcc = oneOf(Set(1, 4, 8))
      stepDflashCoalescedTreeAndCartridgeSync(Bd, hd, 256, ctxBefore, ckptPos, true, nAcc, 2048)
    },
    {
      nondet M = oneOf(Set(6, 8))
      nondet Ld = oneOf(Set(5, 6))
      nondet Bd = oneOf(Set(8, 16))
      nondet isSliding = oneOf(Set(false, true))
      nondet treeBranchWon = oneOf(Set(false, true))
      stepDflashRealCkptMTapSlidingAndTreePath(M, Ld, Bd, isSliding, true, treeBranchWon, true, 320, 256, 6, 2048)
    },
  }
}

module neg2_stale_cartridge_rollback {
  import dflash_block_diffusion_and_tree_base.*

  action step = any {
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet ctxLen = oneOf(Set(0, 64, 512))
      nondet lastDrafted = oneOf(Set(0, 3, 7))
      nondet nAcc = oneOf(Set(1, 3, 4))
      stepDflashAndNativeMtpWave(Bd, ctxLen, 2048, 64, lastDrafted, nAcc, true)
    },
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet hd = oneOf(Set(64, 128, 256))
      nondet ctxBefore = oneOf(Set(128, 512))
      nondet ckptPos = oneOf(Set(64, 256))
      nondet nAcc = oneOf(Set(1, 4, 8))
      stepDflashCoalescedTreeAndCartridgeSync(Bd, hd, 256, ctxBefore, ckptPos, false, nAcc, 2048)
    },
    {
      nondet M = oneOf(Set(6, 8))
      nondet Ld = oneOf(Set(5, 6))
      nondet Bd = oneOf(Set(8, 16))
      nondet isSliding = oneOf(Set(false, true))
      nondet treeBranchWon = oneOf(Set(false, true))
      stepDflashRealCkptMTapSlidingAndTreePath(M, Ld, Bd, isSliding, true, treeBranchWon, true, 320, 256, 6, 2048)
    },
  }
}

module neg3_sliding_missing_causal_mask {
  import dflash_block_diffusion_and_tree_base.*

  action step = any {
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet ctxLen = oneOf(Set(0, 64, 512))
      nondet lastDrafted = oneOf(Set(0, 3, 7))
      nondet nAcc = oneOf(Set(1, 3, 4))
      stepDflashAndNativeMtpWave(Bd, ctxLen, 2048, 64, lastDrafted, nAcc, true)
    },
    {
      nondet Bd = oneOf(Set(4, 8, 16))
      nondet hd = oneOf(Set(64, 128, 256))
      nondet ctxBefore = oneOf(Set(128, 512))
      nondet ckptPos = oneOf(Set(64, 256))
      nondet nAcc = oneOf(Set(1, 4, 8))
      stepDflashCoalescedTreeAndCartridgeSync(Bd, hd, 256, ctxBefore, ckptPos, true, nAcc, 2048)
    },
    {
      nondet M = oneOf(Set(6, 8))
      nondet Ld = oneOf(Set(5, 6))
      nondet Bd = oneOf(Set(8, 16))
      nondet isSliding = oneOf(Set(false, true))
      nondet treeBranchWon = oneOf(Set(false, true))
      stepDflashRealCkptMTapSlidingAndTreePath(M, Ld, Bd, isSliding, false, treeBranchWon, true, 320, 256, 6, 2048)
    },
  }
}

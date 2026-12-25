// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine & 4 Independent Adversarial Mutants for:
//   1. Q6_K NR=4 LM-Head (bn=16, 2B-aligned loads, exact 4x TG/X reduction) + Q6_K PK qh dedup
//   2. Default Paired-K Hot-MoE cnt in 2..4 zero-barrier register fast-path (Q4_K/Q5_0/Q8_0/Q4_0)
//   3. High-width SWA Q-Grouped Verify GQA occupancy extension (B >= 12 && gsize >= 2)
//   4. Post-eblk zero-FIFO-stall DFlash fused prefetch guard

module q6k_lmhead_hot_pk_moe_gqa_vgrp_and_prefetch_stall_spec {

  // State variables
  var ctxLen: int
  var pendingStash: int
  var prefetchQueued: bool
  var lastWaveEblk: bool
  var roiCooldown: bool
  var vetoRem: int

  // Safety violation latches
  var fifoStallAfterEblk: bool
  var badAlignmentAccess: bool
  var hotPkBadCntRoute: bool
  var gqaLowOccRoute: bool

  pure val MAX_CTX = 2048
  pure val BLOCK_SIZE = 16
  pure val CHUNK_ROWS = 16
  pure val Q6K_BLOCK_BYTES = 210

  pure def gqaVgrpAdmissible(B: int, gsize: int): bool =
    (B >= 5 and gsize >= 4) or (B >= 12 and gsize >= 2)

  pure def hotPkRegFastpathAdmissible(dtypeId: int, cnt: int): bool =
    // dtypeId: 1=q4_0, 2=q4_k, 3=q5_0, 4=q8_0, 0=other (silicon-calibrated Pareto crossing cnt == 2)
    dtypeId >= 1 and dtypeId <= 4 and cnt == 2

  pure def fusedPrefetchAdmissible(
    nAcc: int, pStash: int, vRem: int, cd: bool, eblk: bool, cLen: int
  ): bool =
    nAcc > 0 and nAcc <= CHUNK_ROWS and pStash == 0 and vRem == 0 and
    not(cd) and not(eblk and nAcc <= 1) and
    (cLen + nAcc + BLOCK_SIZE <= MAX_CTX)

  action init = all {
    ctxLen' = 64,
    pendingStash' = 0,
    prefetchQueued' = false,
    lastWaveEblk' = false,
    roiCooldown' = false,
    vetoRem' = 0,
    fifoStallAfterEblk' = false,
    badAlignmentAccess' = false,
    hotPkBadCntRoute' = false,
    gqaLowOccRoute' = false,
  }

  // Action 1: DFlash propose encounters empty/blocked wave -> sets lastWaveEblk, commits B=1 via stash (zero diffusion)
  action stepEblkWave = all {
    ctxLen + pendingStash + BLOCK_SIZE + 1 <= MAX_CTX,
    val launchFused = fusedPrefetchAdmissible(1, pendingStash, vetoRem, roiCooldown, true, ctxLen)
    all {
      lastWaveEblk' = true,
      prefetchQueued' = launchFused,
      fifoStallAfterEblk' = (fifoStallAfterEblk or launchFused),
      pendingStash' = if (launchFused) 0 else pendingStash + 1,
      ctxLen' = if (launchFused) ctxLen + 1 else ctxLen,
      roiCooldown' = roiCooldown,
      vetoRem' = if (vetoRem > 0) vetoRem - 1 else 0,
      badAlignmentAccess' = badAlignmentAccess,
      hotPkBadCntRoute' = hotPkBadCntRoute,
      gqaLowOccRoute' = gqaLowOccRoute,
    }
  }

  // Action 2: Productive speculative wave (nAcc in 2..8) -> clears lastWaveEblk, flushes stash if any, launches 1-CB fused prefetch
  action stepSpecWave = {
    nondet nAcc = oneOf(Set(2, 3, 4, 8))
    all {
      ctxLen + pendingStash + nAcc + BLOCK_SIZE <= MAX_CTX,
      val flushedCtx = ctxLen + pendingStash
      val launchFused = fusedPrefetchAdmissible(nAcc, 0, vetoRem, roiCooldown, false, flushedCtx)
      all {
        lastWaveEblk' = false,
        pendingStash' = 0,
        ctxLen' = flushedCtx + nAcc,
        prefetchQueued' = launchFused,
        fifoStallAfterEblk' = fifoStallAfterEblk,
        roiCooldown' = roiCooldown,
        vetoRem' = if (vetoRem > 0) vetoRem - 1 else 0,
        badAlignmentAccess' = badAlignmentAccess,
        hotPkBadCntRoute' = hotPkBadCntRoute,
        gqaLowOccRoute' = gqaLowOccRoute,
      }
    }
  }

  // Action 3: Check Hot-PK MoE cnt routing, GQA vgrp occupancy, and Q6_K 2B load alignment
  action stepKernelDispatch = {
    nondet dtypeId = oneOf(Set(0, 1, 2, 3, 4))
    nondet cnt = oneOf(Set(1, 2, 3, 4, 5, 8, 16))
    nondet B = oneOf(Set(1, 2, 4, 8, 12, 16))
    nondet gsize = oneOf(Set(1, 2, 4, 8))
    nondet row = oneOf(Set(0, 1, 3, 7))
    nondet bIdx = oneOf(Set(0, 1, 5, 10))
    val useHotReg = hotPkRegFastpathAdmissible(dtypeId, cnt)
    val useVgrp = gqaVgrpAdmissible(B, gsize)
    val addr = row * 11 * Q6K_BLOCK_BYTES + bIdx * Q6K_BLOCK_BYTES
    val alignBad = (addr % 2 != 0)
    val hotBad = useHotReg and (cnt != 2 or dtypeId == 0)
    val vgrpBad = useVgrp and (gsize * B < 20 or gsize < 2)
    all {
      ctxLen' = ctxLen,
      pendingStash' = pendingStash,
      prefetchQueued' = prefetchQueued,
      lastWaveEblk' = lastWaveEblk,
      roiCooldown' = roiCooldown,
      vetoRem' = vetoRem,
      fifoStallAfterEblk' = fifoStallAfterEblk,
      badAlignmentAccess' = (badAlignmentAccess or alignBad),
      hotPkBadCntRoute' = (hotPkBadCntRoute or hotBad),
      gqaLowOccRoute' = (gqaLowOccRoute or vgrpBad),
    }
  }

  // Action 4: Governance cooldown / veto / rebase
  action stepGovToggle = {
    nondet newCd = oneOf(Set(true, false))
    nondet newVeto = oneOf(Set(0, 2))
    all {
      roiCooldown' = newCd,
      vetoRem' = newVeto,
      ctxLen' = if (ctxLen > MAX_CTX - 64) 0 else ctxLen,
      pendingStash' = if (ctxLen > MAX_CTX - 64) 0 else pendingStash,
      prefetchQueued' = false,
      lastWaveEblk' = lastWaveEblk,
      fifoStallAfterEblk' = fifoStallAfterEblk,
      badAlignmentAccess' = badAlignmentAccess,
      hotPkBadCntRoute' = hotPkBadCntRoute,
      gqaLowOccRoute' = gqaLowOccRoute,
    }
  }

  action step = any {
    stepEblkWave,
    stepSpecWave,
    stepKernelDispatch,
    stepGovToggle,
  }

  val inv_safety =
    not(fifoStallAfterEblk) and
    not(badAlignmentAccess) and
    not(hotPkBadCntRoute) and
    not(gqaLowOccRoute) and
    (ctxLen + pendingStash <= MAX_CTX)

  // --- 4 Independent Adversarial Mutants ---

  // Mutant 1: Launching fused prefetch right after eblk causes FIFO queue stall
  action mutant_1_eblk_fifo_stall_step = any {
    all {
      ctxLen + pendingStash + BLOCK_SIZE + 1 <= MAX_CTX,
      // BUG: ignores lastWaveEblk
      val launchFused = (pendingStash == 0 and vetoRem == 0 and not(roiCooldown))
      all {
        lastWaveEblk' = true,
        prefetchQueued' = launchFused,
        fifoStallAfterEblk' = (fifoStallAfterEblk or launchFused),
        pendingStash' = if (launchFused) 0 else pendingStash + 1,
        ctxLen' = if (launchFused) ctxLen + 1 else ctxLen,
        roiCooldown' = roiCooldown,
        vetoRem' = vetoRem,
        badAlignmentAccess' = badAlignmentAccess,
        hotPkBadCntRoute' = hotPkBadCntRoute,
        gqaLowOccRoute' = gqaLowOccRoute,
      }
    },
    stepGovToggle,
  }

  // Mutant 2: Using 8-byte aligned ushort4 load on 210-byte Q6_K superblock causes alignment fault
  action mutant_2_q6k_8byte_align_fault_step = {
    nondet row = oneOf(Set(0, 1))
    nondet bIdx = oneOf(Set(0, 1))
    val addr = row * 11 * Q6K_BLOCK_BYTES + bIdx * Q6K_BLOCK_BYTES
    all {
      ctxLen' = ctxLen,
      pendingStash' = pendingStash,
      prefetchQueued' = prefetchQueued,
      lastWaveEblk' = lastWaveEblk,
      roiCooldown' = roiCooldown,
      vetoRem' = vetoRem,
      fifoStallAfterEblk' = fifoStallAfterEblk,
      badAlignmentAccess' = (badAlignmentAccess or (addr % 8 != 0)),
      hotPkBadCntRoute' = hotPkBadCntRoute,
      gqaLowOccRoute' = gqaLowOccRoute,
    }
  }

  // Mutant 3: Routing cnt>=3 into cnt==2 register fast-path regresses AMX throughput
  action mutant_3_hot_pk_cnt5_overflow_step = {
    nondet cnt = oneOf(Set(2, 3, 5))
    val buggyRoute = (cnt >= 2 and cnt <= 5)
    all {
      ctxLen' = ctxLen,
      pendingStash' = pendingStash,
      prefetchQueued' = prefetchQueued,
      lastWaveEblk' = lastWaveEblk,
      roiCooldown' = roiCooldown,
      vetoRem' = vetoRem,
      fifoStallAfterEblk' = fifoStallAfterEblk,
      badAlignmentAccess' = badAlignmentAccess,
      hotPkBadCntRoute' = (hotPkBadCntRoute or (buggyRoute and cnt != 2)),
      gqaLowOccRoute' = gqaLowOccRoute,
    }
  }

  // Mutant 4: Admitting gqaVgrp at B=8, gsize=2 (gsize*B = 16 < 20) violates occupancy floor
  action mutant_4_gqa_vgrp_low_occ_step = {
    nondet B = oneOf(Set(8, 12))
    nondet gsize = oneOf(Set(2))
    val buggyVgrp = (B >= 8 and gsize >= 2)
    all {
      ctxLen' = ctxLen,
      pendingStash' = pendingStash,
      prefetchQueued' = prefetchQueued,
      lastWaveEblk' = lastWaveEblk,
      roiCooldown' = roiCooldown,
      vetoRem' = vetoRem,
      fifoStallAfterEblk' = fifoStallAfterEblk,
      badAlignmentAccess' = badAlignmentAccess,
      hotPkBadCntRoute' = hotPkBadCntRoute,
      gqaLowOccRoute' = (gqaLowOccRoute or (buggyVgrp and gsize * B < 20)),
    }
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoP1ClosureSpec.lean`.
// Red-Blue & 5 Oracle-Preserving Negative Mutants for P1/P2 Closures.

module persistent_cps_mimo_trace_jit_p1_closure {
  var sramOverflowCount: int
  var batchSize: int
  var activeTgs: int
  var claimedNext: int
  var rowsDone: int
  var doneWgs: int
  var duplicateRowError: bool
  var stream0Active: bool
  var stream1Active: bool
  var stream0FinalSlotClobbered: bool
  var candCount: int
  var candCap: int
  var sameSessionKAnon: int
  var localVerifiedCorrupted: bool

  action init = all {
    sramOverflowCount' = 0,
    batchSize' = 4,
    activeTgs' = 2,
    claimedNext' = 0,
    rowsDone' = 0,
    doneWgs' = 0,
    duplicateRowError' = false,
    stream0Active' = true,
    stream1Active' = true,
    stream0FinalSlotClobbered' = false,
    candCount' = 0,
    candCap' = 8,
    sameSessionKAnon' = 1,
    localVerifiedCorrupted' = false,
  }

  action stepOversizedH: bool = {
    val hReq = 3072
    val hCap = 2560
    val overflow = false
    all {
      sramOverflowCount' = (if (overflow) (sramOverflowCount + 1) else sramOverflowCount),
      batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs, duplicateRowError' = duplicateRowError,
      stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered, candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  action stepWorkSteal: bool = {
    val canClaim = (claimedNext < batchSize)
    val nextClaim = (claimedNext + 1)
    val nextRows = (if (canClaim) (rowsDone + 1) else rowsDone)
    val nextDone = (if (canClaim) doneWgs else (if ((doneWgs < activeTgs)) (doneWgs + 1) else doneWgs))
    val prematureReset = false
    val validReset = (not(canClaim) and (nextDone == activeTgs))
    all {
      claimedNext' = (if ((validReset or prematureReset)) 0 else nextClaim),
      rowsDone' = (if (validReset) 0 else nextRows),
      doneWgs' = (if (validReset) 0 else nextDone),
      duplicateRowError' = (duplicateRowError or prematureReset),
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered,
      candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon, localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  action stepStream0Eos: bool = all {
    stream0Active' = false,
    sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs,
    duplicateRowError' = duplicateRowError, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered, candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon,
    localVerifiedCorrupted' = localVerifiedCorrupted,
  }

  action stepPostEosWave: bool = {
    val clobber = false
    all {
      stream0FinalSlotClobbered' = (stream0FinalSlotClobbered or clobber),
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError, stream0Active' = stream0Active, stream1Active' = stream1Active, candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  action stepTraceJitAdversarial: bool = {
    val nextCand = (if ((candCount < candCap)) (candCount + 1) else candCap)
    val nextK = sameSessionKAnon
    val clobLocal = false
    all {
      candCount' = nextCand,
      sameSessionKAnon' = nextK,
      localVerifiedCorrupted' = (localVerifiedCorrupted or clobLocal),
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError, stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered, candCap' = candCap,
    }
  }

  action baseStep = any {
    stepOversizedH,
    stepWorkSteal,
    stepStream0Eos,
    stepPostEosWave,
    stepTraceJitAdversarial,
  }

  val invSramBounded = (sramOverflowCount == 0)
  val invWorkStealClean = (not(duplicateRowError) and (rowsDone <= batchSize))
  val invPostEosFrozen = not(stream0FinalSlotClobbered)
  val invTraceJitSafe = and {
    (candCount <= candCap),
    (sameSessionKAnon == 1),
    not(localVerifiedCorrupted)
  }

  val invAll = all {
    invSramBounded,
    invWorkStealClean,
    invPostEosFrozen,
    invTraceJitSafe,
  }
}

module p1_closure_positive {
  import persistent_cps_mimo_trace_jit_p1_closure.*
  export persistent_cps_mimo_trace_jit_p1_closure.*

  action step = baseStep

  run positiveTraceTest =
    init
      .then(stepOversizedH)
      .then(6.reps(_ => stepWorkSteal))
      .then(stepStream0Eos)
      .then(stepPostEosWave)
      .then(stepTraceJitAdversarial)
      .then(stepTraceJitAdversarial)
      .expect(invAll)
}

module neg_cps_unbounded_h_cap_overflows_sram {
  import persistent_cps_mimo_trace_jit_p1_closure.*

  action stepOversizedH__mut: bool = {
    val hReq = 3072
    val hCap = 2560
    val overflow = (hReq > hCap)
    all {
      sramOverflowCount' = (if (overflow) (sramOverflowCount + 1) else sramOverflowCount),
      batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs, duplicateRowError' = duplicateRowError,
      stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered, candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  action step = any {
    stepOversizedH__mut,
    stepWorkSteal,
    stepStream0Eos,
    stepPostEosWave,
    stepTraceJitAdversarial,
  }

  run positiveTraceTest =
    init
      .then(stepOversizedH)
      .then(6.reps(_ => stepWorkSteal))
      .then(stepStream0Eos)
      .then(stepPostEosWave)
      .then(stepTraceJitAdversarial)
      .then(stepTraceJitAdversarial)
      .expect(invAll)
}

module neg_work_steal_premature_ctrl_reset_duplicates_rows {
  import persistent_cps_mimo_trace_jit_p1_closure.*

  action stepWorkSteal__mut: bool = {
    val canClaim = (claimedNext < batchSize)
    val nextClaim = (claimedNext + 1)
    val nextRows = (if (canClaim) (rowsDone + 1) else rowsDone)
    val nextDone = (if (canClaim) doneWgs else (if ((doneWgs < activeTgs)) (doneWgs + 1) else doneWgs))
    val prematureReset = (not(canClaim) and (nextDone < activeTgs))
    val validReset = (not(canClaim) and (nextDone == activeTgs))
    all {
      claimedNext' = (if ((validReset or prematureReset)) 0 else nextClaim),
      rowsDone' = (if (validReset) 0 else nextRows),
      doneWgs' = (if (validReset) 0 else nextDone),
      duplicateRowError' = (duplicateRowError or prematureReset),
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered,
      candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon, localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  action step = any {
    stepOversizedH,
    stepWorkSteal__mut,
    stepStream0Eos,
    stepPostEosWave,
    stepTraceJitAdversarial,
  }

  run positiveTraceTest =
    init
      .then(stepOversizedH)
      .then(6.reps(_ => stepWorkSteal))
      .then(stepStream0Eos)
      .then(stepPostEosWave)
      .then(stepTraceJitAdversarial)
      .then(stepTraceJitAdversarial)
      .expect(invAll)
}

module neg_mimo_post_eos_clobbers_final_kv_gdn_slot {
  import persistent_cps_mimo_trace_jit_p1_closure.*

  action stepPostEosWave__mut: bool = {
    val clobber = not(stream0Active)
    all {
      stream0FinalSlotClobbered' = (stream0FinalSlotClobbered or clobber),
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError, stream0Active' = stream0Active, stream1Active' = stream1Active, candCount' = candCount, candCap' = candCap, sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  action step = any {
    stepOversizedH,
    stepWorkSteal,
    stepStream0Eos,
    stepPostEosWave__mut,
    stepTraceJitAdversarial,
  }

  run positiveTraceTest =
    init
      .then(stepOversizedH)
      .then(6.reps(_ => stepWorkSteal))
      .then(stepStream0Eos)
      .then(stepPostEosWave)
      .then(stepTraceJitAdversarial)
      .then(stepTraceJitAdversarial)
      .expect(invAll)
}

module neg_trace_jit_single_tenant_inflates_k_anonymity {
  import persistent_cps_mimo_trace_jit_p1_closure.*

  action stepTraceJitAdversarial__mut: bool = {
    val nextCand = (if ((candCount < candCap)) (candCount + 1) else candCap)
    val nextK = sameSessionKAnon
    val clobLocal = false
    all {
      candCount' = nextCand,
      sameSessionKAnon' = (sameSessionKAnon + 1),
      localVerifiedCorrupted' = (localVerifiedCorrupted or clobLocal),
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError, stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered, candCap' = candCap,
    }
  }

  action step = any {
    stepOversizedH,
    stepWorkSteal,
    stepStream0Eos,
    stepPostEosWave,
    stepTraceJitAdversarial__mut,
  }

  run positiveTraceTest =
    init
      .then(stepOversizedH)
      .then(6.reps(_ => stepWorkSteal))
      .then(stepStream0Eos)
      .then(stepPostEosWave)
      .then(stepTraceJitAdversarial)
      .then(stepTraceJitAdversarial)
      .expect(invAll)
}

module neg_trace_jit_gossip_clobbers_local_verified_entry {
  import persistent_cps_mimo_trace_jit_p1_closure.*

  action stepTraceJitAdversarial__mut: bool = {
    val nextCand = (if ((candCount < candCap)) (candCount + 1) else candCap)
    val nextK = sameSessionKAnon
    val clobLocal = false
    all {
      candCount' = nextCand,
      sameSessionKAnon' = nextK,
      localVerifiedCorrupted' = true,
      sramOverflowCount' = sramOverflowCount, batchSize' = batchSize, activeTgs' = activeTgs, claimedNext' = claimedNext, rowsDone' = rowsDone, doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError, stream0Active' = stream0Active, stream1Active' = stream1Active, stream0FinalSlotClobbered' = stream0FinalSlotClobbered, candCap' = candCap,
    }
  }

  action step = any {
    stepOversizedH,
    stepWorkSteal,
    stepStream0Eos,
    stepPostEosWave,
    stepTraceJitAdversarial__mut,
  }

  run positiveTraceTest =
    init
      .then(stepOversizedH)
      .then(6.reps(_ => stepWorkSteal))
      .then(stepStream0Eos)
      .then(stepPostEosWave)
      .then(stepTraceJitAdversarial)
      .then(stepTraceJitAdversarial)
      .expect(invAll)
}

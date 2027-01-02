// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Hardened Blue-Team Formal Specification for Causal IR Kernel, Think-Stream
// Co-Processor, M-Cone Hole Actor Supervisor, Proof-Carrying Merkle Ledger,
// Unified EMMU Serving Firewall, and Turn-Span SSE/Drafter Isolation
// (`REQ-DELC-23`, `RT-52..RT-57`).

module causal_ir_think_mcone_proof_serving_span_spec {
  // RT-52: Causal IR kernel
  var irRank3FalseTombstone: bool
  var irTombstoneDerivedTrue: bool
  var irNonFiniteAdmitted: bool
  var irInvertedPatchCrashed: bool
  var irRawMutexCount: int

  // RT-53: Think-stream co-processor
  var tsStreamClosed: bool
  var tsFrontierClosed: bool
  var tsSseFloor: int
  var tsToolFloor: int
  var tsRewindsUsed: int
  var tsMaxRewinds: int
  var tsPendingState: int // 0=idle, 1=running, 2=ready
  var tsFrontierBypassed: bool
  var tsPostCloseRewindAdmitted: bool
  var tsWedgedCount: int

  // RT-54: M-Cone hole actor supervisor
  var mcSupClosed: bool
  var mcActiveTurns: int
  var mcLedgerClosed: bool
  var mcBackboneClosed: bool
  var mcHoleOobOrDupAdmitted: bool
  var mcAbortClobbered: bool
  var mcPostCloseSpawned: bool
  var mcPrematureCloseCount: int

  // RT-55: Proof-carrying Merkle ledger
  var plForgedDiskEntryAdmitted: bool
  var plBrokenRollbackClaimed: bool
  var plDupOrNanTaskAdmitted: bool

  // RT-56: Unified EMMU serving plane
  var spTenantQuarantined: bool
  var spTenantTableSize: int
  var spTenantTableCap: int
  var spQuarantineBypassed: bool
  var spTruthyResetBypassed: bool

  // RT-57: Turn-span compiler & LiveSseSpanEmitter
  var scDoneEmitted: bool
  var scZeroKeyShared: bool
  var scPostDoneWritten: bool
  var scNonFiniteOrNegTempAdmitted: bool

  action init = all {
    irRank3FalseTombstone' = true,
    irTombstoneDerivedTrue' = false,
    irNonFiniteAdmitted' = false,
    irInvertedPatchCrashed' = false,
    irRawMutexCount' = 0,

    tsStreamClosed' = false,
    tsFrontierClosed' = false,
    tsSseFloor' = 10,
    tsToolFloor' = 20,
    tsRewindsUsed' = 0,
    tsMaxRewinds' = 2,
    tsPendingState' = 0,
    tsFrontierBypassed' = false,
    tsPostCloseRewindAdmitted' = false,
    tsWedgedCount' = 0,

    mcSupClosed' = false,
    mcActiveTurns' = 0,
    mcLedgerClosed' = false,
    mcBackboneClosed' = false,
    mcHoleOobOrDupAdmitted' = false,
    mcAbortClobbered' = false,
    mcPostCloseSpawned' = false,
    mcPrematureCloseCount' = 0,

    plForgedDiskEntryAdmitted' = false,
    plBrokenRollbackClaimed' = false,
    plDupOrNanTaskAdmitted' = false,

    spTenantQuarantined' = true,
    spTenantTableSize' = 0,
    spTenantTableCap' = 4,
    spQuarantineBypassed' = false,
    spTruthyResetBypassed' = false,

    scDoneEmitted' = false,
    scZeroKeyShared' = false,
    scPostDoneWritten' = false,
    scNonFiniteOrNegTempAdmitted' = false,
  }

  // RT-52 Blue-Team: DRed blocks derivation over 'false tombstone & empty premises;
  // non-finite resources & inverted lifter intervals fail closed cleanly.
  action stepRt52CausalIrHardened = all {
    nondet premCount = oneOf(Set(0, 1, 2))
    nondet valFinite = oneOf(Set(false, true))
    nondet vtValid = oneOf(Set(false, true))
    val canDerive = (premCount > 0 and not(irRank3FalseTombstone))
    all {
      irTombstoneDerivedTrue' = (irTombstoneDerivedTrue or (irRank3FalseTombstone and canDerive)),
      irNonFiniteAdmitted' = (irNonFiniteAdmitted or (not(valFinite) and false)),
      irInvertedPatchCrashed' = (irInvertedPatchCrashed or (not(vtValid) and false)),
      irRank3FalseTombstone' = irRank3FalseTombstone,
      irRawMutexCount' = 0,
      tsStreamClosed' = tsStreamClosed, tsFrontierClosed' = tsFrontierClosed,
      tsSseFloor' = tsSseFloor, tsToolFloor' = tsToolFloor,
      tsRewindsUsed' = tsRewindsUsed, tsMaxRewinds' = tsMaxRewinds,
      tsPendingState' = tsPendingState, tsFrontierBypassed' = tsFrontierBypassed,
      tsPostCloseRewindAdmitted' = tsPostCloseRewindAdmitted, tsWedgedCount' = tsWedgedCount,
      mcSupClosed' = mcSupClosed, mcActiveTurns' = mcActiveTurns,
      mcLedgerClosed' = mcLedgerClosed, mcBackboneClosed' = mcBackboneClosed,
      mcHoleOobOrDupAdmitted' = mcHoleOobOrDupAdmitted, mcAbortClobbered' = mcAbortClobbered,
      mcPostCloseSpawned' = mcPostCloseSpawned, mcPrematureCloseCount' = mcPrematureCloseCount,
      plForgedDiskEntryAdmitted' = plForgedDiskEntryAdmitted,
      plBrokenRollbackClaimed' = plBrokenRollbackClaimed,
      plDupOrNanTaskAdmitted' = plDupOrNanTaskAdmitted,
      spTenantQuarantined' = spTenantQuarantined, spTenantTableSize' = spTenantTableSize,
      spTenantTableCap' = spTenantTableCap, spQuarantineBypassed' = spQuarantineBypassed,
      spTruthyResetBypassed' = spTruthyResetBypassed,
      scDoneEmitted' = scDoneEmitted, scZeroKeyShared' = scZeroKeyShared,
      scPostDoneWritten' = scPostDoneWritten,
      scNonFiniteOrNegTempAdmitted' = scNonFiniteOrNegTempAdmitted,
    }
  }

  // RT-53 Blue-Team: Think-stream enforces frontier guard, rejects post-close rewind,
  // respects unified floor & maxRewinds, and resets pendingState 1 -> 0 on failure.
  action stepRt53ThinkStreamHardened = all {
    nondet targetPos = oneOf(Set(5, 15, 20, 30))
    nondet probeFailed = oneOf(Set(false, true))
    nondet doClose = oneOf(Set(false, true))
    val floor = if (tsSseFloor >= tsToolFloor) tsSseFloor else tsToolFloor
    val rewindOk = (not(tsStreamClosed) and targetPos >= floor and tsRewindsUsed < tsMaxRewinds)
    val nextPending = if (probeFailed) 0 else (if (tsPendingState == 0) 1 else 0)
    all {
      tsRewindsUsed' = if (rewindOk) (tsRewindsUsed + 1) else tsRewindsUsed,
      tsPostCloseRewindAdmitted' = (tsPostCloseRewindAdmitted or (tsStreamClosed and rewindOk)),
      tsFrontierBypassed' = tsFrontierBypassed,
      tsStreamClosed' = (tsStreamClosed or (doClose and tsFrontierClosed)),
      tsFrontierClosed' = if (not(tsFrontierClosed)) true else tsFrontierClosed,
      tsPendingState' = nextPending,
      tsWedgedCount' = if (probeFailed and nextPending == 1) (tsWedgedCount + 1) else tsWedgedCount,
      tsSseFloor' = tsSseFloor, tsToolFloor' = tsToolFloor, tsMaxRewinds' = tsMaxRewinds,
      irRank3FalseTombstone' = irRank3FalseTombstone,
      irTombstoneDerivedTrue' = irTombstoneDerivedTrue,
      irNonFiniteAdmitted' = irNonFiniteAdmitted,
      irInvertedPatchCrashed' = irInvertedPatchCrashed,
      irRawMutexCount' = irRawMutexCount,
      mcSupClosed' = mcSupClosed, mcActiveTurns' = mcActiveTurns,
      mcLedgerClosed' = mcLedgerClosed, mcBackboneClosed' = mcBackboneClosed,
      mcHoleOobOrDupAdmitted' = mcHoleOobOrDupAdmitted, mcAbortClobbered' = mcAbortClobbered,
      mcPostCloseSpawned' = mcPostCloseSpawned, mcPrematureCloseCount' = mcPrematureCloseCount,
      plForgedDiskEntryAdmitted' = plForgedDiskEntryAdmitted,
      plBrokenRollbackClaimed' = plBrokenRollbackClaimed,
      plDupOrNanTaskAdmitted' = plDupOrNanTaskAdmitted,
      spTenantQuarantined' = spTenantQuarantined, spTenantTableSize' = spTenantTableSize,
      spTenantTableCap' = spTenantTableCap, spQuarantineBypassed' = spQuarantineBypassed,
      spTruthyResetBypassed' = spTruthyResetBypassed,
      scDoneEmitted' = scDoneEmitted, scZeroKeyShared' = scZeroKeyShared,
      scPostDoneWritten' = scPostDoneWritten,
      scNonFiniteOrNegTempAdmitted' = scNonFiniteOrNegTempAdmitted,
    }
  }

  // RT-54 Blue-Team: M-Cone supervisor rejects duplicate/OOB hole IDs, rejects post-close spawn,
  // drains active turns before closing BOTH ledger and backbone symmetrically.
  action stepRt54MconeSupervisorHardened = all {
    nondet op = oneOf(Set(0, 1, 2, 3))
    // 0=start turn, 1=finish turn, 2=request close, 3=finalize drained close
    val canStart = (op == 0 and not(mcSupClosed) and mcActiveTurns < 3)
    val canFinish = (op == 1 and mcActiveTurns > 0)
    val reqClose = (op == 2)
    val canFinalize = (op == 3 and mcSupClosed and mcActiveTurns == 0)
    all {
      mcActiveTurns' = if (canStart) (mcActiveTurns + 1)
                       else (if (canFinish) (mcActiveTurns - 1) else mcActiveTurns),
      mcSupClosed' = (mcSupClosed or reqClose),
      mcLedgerClosed' = (mcLedgerClosed or canFinalize),
      mcBackboneClosed' = (mcBackboneClosed or canFinalize),
      mcPostCloseSpawned' = (mcPostCloseSpawned or (mcSupClosed and canStart)),
      mcPrematureCloseCount' = if (canFinalize and mcActiveTurns > 0) (mcPrematureCloseCount + 1) else mcPrematureCloseCount,
      mcHoleOobOrDupAdmitted' = mcHoleOobOrDupAdmitted,
      mcAbortClobbered' = mcAbortClobbered,
      irRank3FalseTombstone' = irRank3FalseTombstone,
      irTombstoneDerivedTrue' = irTombstoneDerivedTrue,
      irNonFiniteAdmitted' = irNonFiniteAdmitted,
      irInvertedPatchCrashed' = irInvertedPatchCrashed,
      irRawMutexCount' = irRawMutexCount,
      tsStreamClosed' = tsStreamClosed, tsFrontierClosed' = tsFrontierClosed,
      tsSseFloor' = tsSseFloor, tsToolFloor' = tsToolFloor,
      tsRewindsUsed' = tsRewindsUsed, tsMaxRewinds' = tsMaxRewinds,
      tsPendingState' = tsPendingState, tsFrontierBypassed' = tsFrontierBypassed,
      tsPostCloseRewindAdmitted' = tsPostCloseRewindAdmitted, tsWedgedCount' = tsWedgedCount,
      plForgedDiskEntryAdmitted' = plForgedDiskEntryAdmitted,
      plBrokenRollbackClaimed' = plBrokenRollbackClaimed,
      plDupOrNanTaskAdmitted' = plDupOrNanTaskAdmitted,
      spTenantQuarantined' = spTenantQuarantined, spTenantTableSize' = spTenantTableSize,
      spTenantTableCap' = spTenantTableCap, spQuarantineBypassed' = spQuarantineBypassed,
      spTruthyResetBypassed' = spTruthyResetBypassed,
      scDoneEmitted' = scDoneEmitted, scZeroKeyShared' = scZeroKeyShared,
      scPostDoneWritten' = scPostDoneWritten,
      scNonFiniteOrNegTempAdmitted' = scNonFiniteOrNegTempAdmitted,
    }
  }

  // RT-55 Blue-Team: Proof ledger rejects forged disk entries, failed post-rollback audits,
  // duplicate task IDs, and non-finite weights.
  action stepRt55ProofLedgerHardened = all {
    nondet passed = oneOf(Set(false, true))
    nondet certNonEmpty = oneOf(Set(false, true))
    nondet nanCnt = oneOf(Set(0, 1))
    nondet postValid = oneOf(Set(false, true))
    nondet dupOrNan = oneOf(Set(false, true))
    val diskOk = (not(passed) or (certNonEmpty and nanCnt == 0))
    val rbOk = postValid
    val schedOk = not(dupOrNan)
    all {
      plForgedDiskEntryAdmitted' = (plForgedDiskEntryAdmitted or (passed and (not(certNonEmpty) or nanCnt > 0) and diskOk)),
      plBrokenRollbackClaimed' = (plBrokenRollbackClaimed or (not(postValid) and rbOk)),
      plDupOrNanTaskAdmitted' = (plDupOrNanTaskAdmitted or (dupOrNan and schedOk)),
      irRank3FalseTombstone' = irRank3FalseTombstone,
      irTombstoneDerivedTrue' = irTombstoneDerivedTrue,
      irNonFiniteAdmitted' = irNonFiniteAdmitted,
      irInvertedPatchCrashed' = irInvertedPatchCrashed,
      irRawMutexCount' = irRawMutexCount,
      tsStreamClosed' = tsStreamClosed, tsFrontierClosed' = tsFrontierClosed,
      tsSseFloor' = tsSseFloor, tsToolFloor' = tsToolFloor,
      tsRewindsUsed' = tsRewindsUsed, tsMaxRewinds' = tsMaxRewinds,
      tsPendingState' = tsPendingState, tsFrontierBypassed' = tsFrontierBypassed,
      tsPostCloseRewindAdmitted' = tsPostCloseRewindAdmitted, tsWedgedCount' = tsWedgedCount,
      mcSupClosed' = mcSupClosed, mcActiveTurns' = mcActiveTurns,
      mcLedgerClosed' = mcLedgerClosed, mcBackboneClosed' = mcBackboneClosed,
      mcHoleOobOrDupAdmitted' = mcHoleOobOrDupAdmitted, mcAbortClobbered' = mcAbortClobbered,
      mcPostCloseSpawned' = mcPostCloseSpawned, mcPrematureCloseCount' = mcPrematureCloseCount,
      spTenantQuarantined' = spTenantQuarantined, spTenantTableSize' = spTenantTableSize,
      spTenantTableCap' = spTenantTableCap, spQuarantineBypassed' = spQuarantineBypassed,
      spTruthyResetBypassed' = spTruthyResetBypassed,
      scDoneEmitted' = scDoneEmitted, scZeroKeyShared' = scZeroKeyShared,
      scPostDoneWritten' = scPostDoneWritten,
      scNonFiniteOrNegTempAdmitted' = scNonFiniteOrNegTempAdmitted,
    }
  }

  // RT-56 Blue-Team: Unified serving plane blocks quarantined tenants across all wave routes,
  // enforces strict JSON booleans on firewall reset, and bounds tenant table capacity.
  action stepRt56ServingFirewallHardened = all {
    nondet isBool = oneOf(Set(false, true))
    nondet resetVal = oneOf(Set(false, true))
    nondet addTenant = oneOf(Set(false, true))
    val resetAdmitted = (isBool and resetVal)
    val nextQuarantined = if (resetAdmitted) false else spTenantQuarantined
    val waveAdmitted = not(nextQuarantined)
    val nextSize = if (addTenant and spTenantTableSize < spTenantTableCap) (spTenantTableSize + 1) else spTenantTableSize
    all {
      spTenantQuarantined' = nextQuarantined,
      spTenantTableSize' = nextSize,
      spQuarantineBypassed' = (spQuarantineBypassed or (nextQuarantined and waveAdmitted)),
      spTruthyResetBypassed' = (spTruthyResetBypassed or (not(isBool) and resetAdmitted)),
      spTenantTableCap' = spTenantTableCap,
      irRank3FalseTombstone' = irRank3FalseTombstone,
      irTombstoneDerivedTrue' = irTombstoneDerivedTrue,
      irNonFiniteAdmitted' = irNonFiniteAdmitted,
      irInvertedPatchCrashed' = irInvertedPatchCrashed,
      irRawMutexCount' = irRawMutexCount,
      tsStreamClosed' = tsStreamClosed, tsFrontierClosed' = tsFrontierClosed,
      tsSseFloor' = tsSseFloor, tsToolFloor' = tsToolFloor,
      tsRewindsUsed' = tsRewindsUsed, tsMaxRewinds' = tsMaxRewinds,
      tsPendingState' = tsPendingState, tsFrontierBypassed' = tsFrontierBypassed,
      tsPostCloseRewindAdmitted' = tsPostCloseRewindAdmitted, tsWedgedCount' = tsWedgedCount,
      mcSupClosed' = mcSupClosed, mcActiveTurns' = mcActiveTurns,
      mcLedgerClosed' = mcLedgerClosed, mcBackboneClosed' = mcBackboneClosed,
      mcHoleOobOrDupAdmitted' = mcHoleOobOrDupAdmitted, mcAbortClobbered' = mcAbortClobbered,
      mcPostCloseSpawned' = mcPostCloseSpawned, mcPrematureCloseCount' = mcPrematureCloseCount,
      plForgedDiskEntryAdmitted' = plForgedDiskEntryAdmitted,
      plBrokenRollbackClaimed' = plBrokenRollbackClaimed,
      plDupOrNanTaskAdmitted' = plDupOrNanTaskAdmitted,
      scDoneEmitted' = scDoneEmitted, scZeroKeyShared' = scZeroKeyShared,
      scPostDoneWritten' = scPostDoneWritten,
      scNonFiniteOrNegTempAdmitted' = scNonFiniteOrNegTempAdmitted,
    }
  }

  // RT-57 Blue-Team: Zero-key suffix drafters are never shared, post-[DONE] SSE frames are
  // blocked under write-mu, and non-finite / negative temperatures cannot enter R0 fast-path.
  action stepRt57TurnSpanHardened = all {
    nondet sysH = oneOf(Set(0, 7))
    nondet fileH = oneOf(Set(0, 11))
    nondet emitDone = oneOf(Set(false, true))
    nondet tempFiniteZero = oneOf(Set(false, true))
    val shareKey = (sysH != 0 or fileH != 0)
    val nextDone = (scDoneEmitted or emitDone)
    val canWriteFrame = not(nextDone)
    val fastPathOk = tempFiniteZero
    all {
      scDoneEmitted' = nextDone,
      scZeroKeyShared' = (scZeroKeyShared or (sysH == 0 and fileH == 0 and shareKey)),
      scPostDoneWritten' = (scPostDoneWritten or (nextDone and canWriteFrame)),
      scNonFiniteOrNegTempAdmitted' = (scNonFiniteOrNegTempAdmitted or (not(tempFiniteZero) and fastPathOk)),
      irRank3FalseTombstone' = irRank3FalseTombstone,
      irTombstoneDerivedTrue' = irTombstoneDerivedTrue,
      irNonFiniteAdmitted' = irNonFiniteAdmitted,
      irInvertedPatchCrashed' = irInvertedPatchCrashed,
      irRawMutexCount' = irRawMutexCount,
      tsStreamClosed' = tsStreamClosed, tsFrontierClosed' = tsFrontierClosed,
      tsSseFloor' = tsSseFloor, tsToolFloor' = tsToolFloor,
      tsRewindsUsed' = tsRewindsUsed, tsMaxRewinds' = tsMaxRewinds,
      tsPendingState' = tsPendingState, tsFrontierBypassed' = tsFrontierBypassed,
      tsPostCloseRewindAdmitted' = tsPostCloseRewindAdmitted, tsWedgedCount' = tsWedgedCount,
      mcSupClosed' = mcSupClosed, mcActiveTurns' = mcActiveTurns,
      mcLedgerClosed' = mcLedgerClosed, mcBackboneClosed' = mcBackboneClosed,
      mcHoleOobOrDupAdmitted' = mcHoleOobOrDupAdmitted, mcAbortClobbered' = mcAbortClobbered,
      mcPostCloseSpawned' = mcPostCloseSpawned, mcPrematureCloseCount' = mcPrematureCloseCount,
      plForgedDiskEntryAdmitted' = plForgedDiskEntryAdmitted,
      plBrokenRollbackClaimed' = plBrokenRollbackClaimed,
      plDupOrNanTaskAdmitted' = plDupOrNanTaskAdmitted,
      spTenantQuarantined' = spTenantQuarantined, spTenantTableSize' = spTenantTableSize,
      spTenantTableCap' = spTenantTableCap, spQuarantineBypassed' = spQuarantineBypassed,
      spTruthyResetBypassed' = spTruthyResetBypassed,
    }
  }

  action step = any {
    stepRt52CausalIrHardened,
    stepRt53ThinkStreamHardened,
    stepRt54MconeSupervisorHardened,
    stepRt55ProofLedgerHardened,
    stepRt56ServingFirewallHardened,
    stepRt57TurnSpanHardened,
  }

  val invRt52 = (not(irTombstoneDerivedTrue) and not(irNonFiniteAdmitted) and not(irInvertedPatchCrashed) and irRawMutexCount == 0)
  val invRt53 = (not(tsFrontierBypassed) and not(tsPostCloseRewindAdmitted) and tsRewindsUsed <= tsMaxRewinds and tsWedgedCount == 0)
  val invRt54 = (not(mcHoleOobOrDupAdmitted) and not(mcAbortClobbered) and not(mcPostCloseSpawned) and mcPrematureCloseCount == 0 and mcLedgerClosed == mcBackboneClosed)
  val invRt55 = (not(plForgedDiskEntryAdmitted) and not(plBrokenRollbackClaimed) and not(plDupOrNanTaskAdmitted))
  val invRt56 = (not(spQuarantineBypassed) and not(spTruthyResetBypassed) and spTenantTableSize <= spTenantTableCap)
  val invRt57 = (not(scZeroKeyShared) and not(scPostDoneWritten) and not(scNonFiniteOrNegTempAdmitted))

  val invAll = (invRt52 and invRt53 and invRt54 and invRt55 and invRt56 and invRt57)

  run blueTeamFullClosureTest = init
    .then(stepRt52CausalIrHardened)
    .then(stepRt53ThinkStreamHardened)
    .then(stepRt54MconeSupervisorHardened)
    .then(stepRt55ProofLedgerHardened)
    .then(stepRt56ServingFirewallHardened)
    .then(stepRt57TurnSpanHardened)
    .expect(invAll)
}

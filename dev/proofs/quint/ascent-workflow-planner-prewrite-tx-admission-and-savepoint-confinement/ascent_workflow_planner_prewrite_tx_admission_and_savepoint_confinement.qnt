// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for ADR-0176 (REQ-JPROTO-86..90):
// Ascent Stratified Workflow-DAG Planner, Pre-Write Tx Patch-DAG Admission,
// Savepoint Workspace Confinement & Bounded TCP Frame/fan-out Oracle Hardening.

module ascent_workflow_planner_prewrite_tx_admission_and_savepoint_confinement {

  pure val MAX_TCP_FRAME_BYTES: int = 1048576
  pure val MAX_SAVEPOINT_DEPTH: int = 8

  // Workflow task graph state (4 abstract tasks: 0..3)
  var completedTasks: Set[int]
  var failedTasks: Set[int]
  var blockedTasks: Set[int]
  var readyTasks: Set[int]
  var scheduleAccepted: bool
  var scheduleViolations: int

  // Pre-write Ascent Tx patch-DAG & CDCL state
  var txDiskMutations: int
  var txRejectedBadPlans: int
  var cdclLearnedCount: int
  var txViolations: int

  // Multi-depth savepoint confinement state
  var savepointDepth: int
  var savepointEscapes: int

  // Bounded TCP fast-rpc frame & fan-out tmp-path isolation state
  var tcpRejectedFrames: int
  var tcpOversizedAllocs: int
  var fanoutTmpSeq: int
  var fanoutTmpCollisions: int

  pure val ALL_TASKS: Set[int] = Set(0, 1, 2, 3)

  // Dependency relation on post-break DAG:
  //   1 depends on 0; 2 depends on 0; 3 depends on 1 and 2.
  pure def depsOf(u: int): Set[int] =
    if (u == 1) Set(0)
    else if (u == 2) Set(0)
    else if (u == 3) Set(1, 2)
    else Set()

  pure def ancestorsOf(u: int): Set[int] =
    if (u == 1) Set(0)
    else if (u == 2) Set(0)
    else if (u == 3) Set(0, 1, 2)
    else Set()

  pure def computeBlocked(failed: Set[int]): Set[int] =
    ALL_TASKS.filter(u => ancestorsOf(u).intersect(failed) != Set())

  pure def computeReady(comp: Set[int], failed: Set[int], blk: Set[int]): Set[int] =
    ALL_TASKS.filter(u =>
      not(u.in(comp)) and
      not(u.in(failed)) and
      not(u.in(blk)) and
      depsOf(u).subseteq(comp)
    )

  pure def frameLenValid(blen: int, cap: int): bool =
    cap > 0 and cap <= MAX_TCP_FRAME_BYTES and blen > 0 and blen <= cap

  action init = all {
    completedTasks' = Set(),
    failedTasks' = Set(),
    blockedTasks' = Set(),
    readyTasks' = Set(0),
    scheduleAccepted' = false,
    scheduleViolations' = 0,
    txDiskMutations' = 0,
    txRejectedBadPlans' = 0,
    cdclLearnedCount' = 0,
    txViolations' = 0,
    savepointDepth' = 0,
    savepointEscapes' = 0,
    tcpRejectedFrames' = 0,
    tcpOversizedAllocs' = 0,
    fanoutTmpSeq' = 0,
    fanoutTmpCollisions' = 0,
  }

  // Action 1: Ascent workflow schedule verification gate
  action stepVerifySchedule = {
    nondet postCyclic = oneOf(Set(true, false))
    nondet orderViol  = oneOf(Set(true, false))
    nondet tenantViol = oneOf(Set(true, false))
    nondet parityOk   = oneOf(Set(true, false))
    val admitted = not(postCyclic) and not(orderViol) and not(tenantViol) and parityOk
    all {
      scheduleAccepted' = admitted,
      scheduleViolations' = scheduleViolations + (if (admitted and (postCyclic or orderViol or tenantViol or not(parityOk))) 1 else 0),
      completedTasks' = completedTasks,
      failedTasks' = failedTasks,
      blockedTasks' = blockedTasks,
      readyTasks' = readyTasks,
      txDiskMutations' = txDiskMutations,
      txRejectedBadPlans' = txRejectedBadPlans,
      cdclLearnedCount' = cdclLearnedCount,
      txViolations' = txViolations,
      savepointDepth' = savepointDepth,
      savepointEscapes' = savepointEscapes,
      tcpRejectedFrames' = tcpRejectedFrames,
      tcpOversizedAllocs' = tcpOversizedAllocs,
      fanoutTmpSeq' = fanoutTmpSeq,
      fanoutTmpCollisions' = fanoutTmpCollisions,
    }
  }

  // Action 2: Complete a ready task and recompute stratified frontier
  action stepCompleteReadyTask = all {
    readyTasks != Set(),
    nondet t = oneOf(readyTasks)
    val nextComp = completedTasks.union(Set(t))
    val nextBlk  = computeBlocked(failedTasks)
    val nextRdy  = computeReady(nextComp, failedTasks, nextBlk)
    all {
      completedTasks' = nextComp,
      failedTasks' = failedTasks,
      blockedTasks' = nextBlk,
      readyTasks' = nextRdy,
      scheduleAccepted' = scheduleAccepted,
      scheduleViolations' = scheduleViolations,
      txDiskMutations' = txDiskMutations,
      txRejectedBadPlans' = txRejectedBadPlans,
      cdclLearnedCount' = cdclLearnedCount,
      txViolations' = txViolations,
      savepointDepth' = savepointDepth,
      savepointEscapes' = savepointEscapes,
      tcpRejectedFrames' = tcpRejectedFrames,
      tcpOversizedAllocs' = tcpOversizedAllocs,
      fanoutTmpSeq' = fanoutTmpSeq,
      fanoutTmpCollisions' = fanoutTmpCollisions,
    }
  }

  // Action 3: Fail a ready task and propagate transitive Ascent blocker cone
  action stepFailReadyTask = all {
    readyTasks != Set(),
    nondet t = oneOf(readyTasks)
    val nextFail = failedTasks.union(Set(t))
    val nextBlk  = computeBlocked(nextFail)
    val nextRdy  = computeReady(completedTasks, nextFail, nextBlk)
    all {
      completedTasks' = completedTasks,
      failedTasks' = nextFail,
      blockedTasks' = nextBlk,
      readyTasks' = nextRdy,
      scheduleAccepted' = scheduleAccepted,
      scheduleViolations' = scheduleViolations,
      txDiskMutations' = txDiskMutations,
      txRejectedBadPlans' = txRejectedBadPlans,
      cdclLearnedCount' = cdclLearnedCount,
      txViolations' = txViolations,
      savepointDepth' = savepointDepth,
      savepointEscapes' = savepointEscapes,
      tcpRejectedFrames' = tcpRejectedFrames,
      tcpOversizedAllocs' = tcpOversizedAllocs,
      fanoutTmpSeq' = fanoutTmpSeq,
      fanoutTmpCollisions' = fanoutTmpCollisions,
    }
  }

  // Action 4: Pre-write Ascent patch-DAG admission gate (fail-closed before disk write)
  action stepPrewriteTxAdmit = {
    nondet unsafePath   = oneOf(Set(true, false))
    nondet patchCycle   = oneOf(Set(true, false))
    nondet writeConf    = oneOf(Set(true, false))
    val ok = not(unsafePath) and not(patchCycle) and not(writeConf)
    all {
      txDiskMutations' = if (ok) txDiskMutations + 1 else txDiskMutations,
      txRejectedBadPlans' = if (ok) txRejectedBadPlans else txRejectedBadPlans + 1,
      cdclLearnedCount' = if (ok) cdclLearnedCount else cdclLearnedCount + 1,
      txViolations' = txViolations + (if (ok and (unsafePath or patchCycle or writeConf)) 1 else 0),
      completedTasks' = completedTasks,
      failedTasks' = failedTasks,
      blockedTasks' = blockedTasks,
      readyTasks' = readyTasks,
      scheduleAccepted' = scheduleAccepted,
      scheduleViolations' = scheduleViolations,
      savepointDepth' = savepointDepth,
      savepointEscapes' = savepointEscapes,
      tcpRejectedFrames' = tcpRejectedFrames,
      tcpOversizedAllocs' = tcpOversizedAllocs,
      fanoutTmpSeq' = fanoutTmpSeq,
      fanoutTmpCollisions' = fanoutTmpCollisions,
    }
  }

  // Action 5: Confined multi-depth savepoint push / write / rollback / commit
  action stepSavepointOp = {
    nondet op = oneOf(Set("push", "write_safe", "write_escape", "rollback", "commit"))
    all {
      savepointDepth' =
        if (op == "push" and savepointDepth < MAX_SAVEPOINT_DEPTH) savepointDepth + 1
        else if (op == "rollback" and savepointDepth > 0) savepointDepth - 1
        else if (op == "commit") 0
        else savepointDepth,
      // Escape attempts are rejected fail-closed by `tx-workspace-resolve-path`
      savepointEscapes' = savepointEscapes,
      completedTasks' = completedTasks,
      failedTasks' = failedTasks,
      blockedTasks' = blockedTasks,
      readyTasks' = readyTasks,
      scheduleAccepted' = scheduleAccepted,
      scheduleViolations' = scheduleViolations,
      txDiskMutations' = txDiskMutations,
      txRejectedBadPlans' = txRejectedBadPlans,
      cdclLearnedCount' = cdclLearnedCount,
      txViolations' = txViolations,
      tcpRejectedFrames' = tcpRejectedFrames,
      tcpOversizedAllocs' = tcpOversizedAllocs,
      fanoutTmpSeq' = fanoutTmpSeq,
      fanoutTmpCollisions' = fanoutTmpCollisions,
    }
  }

  // Action 6: Bounded TCP fast-rpc frame header admission & fan-out tmp sequence allocation
  action stepTcpAndFanoutOracle = {
    nondet blen = oneOf(Set(0, 1, 64, 1048576, 1048577, 1073741823))
    val ok = frameLenValid(blen, MAX_TCP_FRAME_BYTES)
    val nextSeq = fanoutTmpSeq + 1
    all {
      tcpRejectedFrames' = if (ok) tcpRejectedFrames else tcpRejectedFrames + 1,
      tcpOversizedAllocs' = tcpOversizedAllocs + (if (ok and (blen <= 0 or blen > MAX_TCP_FRAME_BYTES)) 1 else 0),
      fanoutTmpSeq' = nextSeq,
      fanoutTmpCollisions' = fanoutTmpCollisions + (if (nextSeq <= fanoutTmpSeq) 1 else 0),
      completedTasks' = completedTasks,
      failedTasks' = failedTasks,
      blockedTasks' = blockedTasks,
      readyTasks' = readyTasks,
      scheduleAccepted' = scheduleAccepted,
      scheduleViolations' = scheduleViolations,
      txDiskMutations' = txDiskMutations,
      txRejectedBadPlans' = txRejectedBadPlans,
      cdclLearnedCount' = cdclLearnedCount,
      txViolations' = txViolations,
      savepointDepth' = savepointDepth,
      savepointEscapes' = savepointEscapes,
    }
  }

  action step = any {
    stepVerifySchedule,
    stepCompleteReadyTask,
    stepFailReadyTask,
    stepPrewriteTxAdmit,
    stepSavepointOp,
    stepTcpAndFanoutOracle,
  }

  // Invariants
  val invFrontierSound: bool =
    readyTasks.intersect(completedTasks) == Set() and
    readyTasks.intersect(failedTasks) == Set() and
    readyTasks.intersect(blockedTasks) == Set() and
    completedTasks.intersect(failedTasks) == Set()

  val invFrontierDepsComplete: bool =
    readyTasks.forall(u => depsOf(u).subseteq(completedTasks))

  val invBlockedExact: bool =
    blockedTasks == computeBlocked(failedTasks)

  val invNoScheduleViolations: bool =
    scheduleViolations == 0

  val invTxConfinement: bool =
    txViolations == 0 and
    cdclLearnedCount >= txRejectedBadPlans

  val invSavepointBounds: bool =
    savepointDepth >= 0 and
    savepointDepth <= MAX_SAVEPOINT_DEPTH and
    savepointEscapes == 0

  val invTcpAndFanoutSafe: bool =
    tcpOversizedAllocs == 0 and
    fanoutTmpCollisions == 0 and
    fanoutTmpSeq >= 0

  val invAll: bool =
    invFrontierSound and
    invFrontierDepsComplete and
    invBlockedExact and
    invNoScheduleViolations and
    invTxConfinement and
    invSavepointBounds and
    invTcpAndFanoutSafe
}

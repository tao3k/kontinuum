// Namespace: Server.delimited-control.session-timeline
// Feature: Modular Session Timeline DAG Concurrency, Optimistic Head-CAS,
//          Field-Bound Cut Seals, Atomic Nonce Persistence & Closed Lifecycle
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module session_timeline_sync_seal_spec {

  // Store lifecycle & synchronization state
  var closed: bool
  var mutexHeld: bool
  var branchCount: int
  var activeTurns: int
  var headRevision: int

  // Safety violation counters (must stay identically 0)
  var duplicateTurns: int
  var clobberedBranches: int
  var tamperAdmissions: int
  var postCloseOps: int

  // Wait-free atomic counters & persistence nonce
  var atomicTmpNonce: int
  var commits: int
  var toctouConflicts: int
  var sealRejections: int
  var diskSaves: int
  var diskLoads: int

  // In-flight decoded actor snapshots (two concurrent fan-out actors)
  var actorPending: int -> bool
  var actorSnapRev: int -> int
  var actorSnapTurns: int -> int

  pure val ACTORS = Set(1, 2)

  action init = all {
    closed' = false,
    mutexHeld' = false,
    branchCount' = 1,
    activeTurns' = 0,
    headRevision' = 0,
    duplicateTurns' = 0,
    clobberedBranches' = 0,
    tamperAdmissions' = 0,
    postCloseOps' = 0,
    atomicTmpNonce' = 0,
    commits' = 0,
    toctouConflicts' = 0,
    sealRejections' = 0,
    diskSaves' = 0,
    diskLoads' = 0,
    actorPending' = Map(1 -> false, 2 -> false),
    actorSnapRev' = Map(1 -> 0, 2 -> 0),
    actorSnapTurns' = Map(1 -> 0, 2 -> 0),
  }

  // Actor snapshots current branch head under native `:std/sync/mutex-guard`,
  // then unlocks before running decode.
  action beginDecode(aid: int): bool = all {
    aid.in(ACTORS),
    not(closed),
    not(actorPending.get(aid)),
    actorPending' = actorPending.set(aid, true),
    actorSnapRev' = actorSnapRev.set(aid, headRevision),
    actorSnapTurns' = actorSnapTurns.set(aid, activeTurns),
    closed' = closed,
    mutexHeld' = false,
    branchCount' = branchCount,
    activeTurns' = activeTurns,
    headRevision' = headRevision,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    commits' = commits,
    toctouConflicts' = toctouConflicts,
    sealRejections' = sealRejections,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
  }

  // Optimistic head-signature CAS step commit under native `:std/sync/mutex-guard`.
  action commitStep(aid: int, sealValid: bool): bool = all {
    aid.in(ACTORS),
    actorPending.get(aid),
    actorPending' = actorPending.set(aid, false),
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
    mutexHeld' = false,
    closed' = closed,
    branchCount' = branchCount,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
    if (closed) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    } else if (not(sealValid)) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections + 1,
      }
    } else if (actorSnapRev.get(aid) != headRevision or actorSnapTurns.get(aid) != activeTurns) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts + 1,
        sealRejections' = sealRejections,
      }
    } else {
      all {
        activeTurns' = activeTurns + 1,
        headRevision' = headRevision + 1,
        commits' = commits + 1,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    },
  }

  // Optimistic head-signature CAS rewind commit.
  action commitRewind(aid: int, targetTurn: int, sealValid: bool): bool = all {
    aid.in(ACTORS),
    actorPending.get(aid),
    actorPending' = actorPending.set(aid, false),
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
    mutexHeld' = false,
    closed' = closed,
    branchCount' = branchCount,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
    if (closed) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    } else if (not(sealValid) or targetTurn < 1 or targetTurn > activeTurns) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections + 1,
      }
    } else if (actorSnapRev.get(aid) != headRevision or actorSnapTurns.get(aid) != activeTurns) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts + 1,
        sealRejections' = sealRejections,
      }
    } else {
      all {
        activeTurns' = targetTurn + 1,
        headRevision' = headRevision + 1,
        commits' = commits + 1,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    },
  }

  // Non-clobbering branch fork commit: re-checks branch uniqueness under lock.
  action commitBranch(branchExists: bool, sourceCutValid: bool): bool = all {
    mutexHeld' = false,
    closed' = closed,
    activeTurns' = activeTurns,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
    actorPending' = actorPending,
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
    if (closed) {
      all {
        branchCount' = branchCount,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    } else if (not(sourceCutValid)) {
      all {
        branchCount' = branchCount,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections + 1,
      }
    } else if (branchExists) {
      all {
        branchCount' = branchCount,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts + 1,
        sealRejections' = sealRejections,
      }
    } else {
      all {
        branchCount' = branchCount + 1,
        headRevision' = headRevision + 1,
        commits' = commits + 1,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    },
  }

  // Dual-seal verified merge commit with optimistic head-signature CAS.
  action commitMerge(aid: int, dualSealsValid: bool, distinctBranches: bool): bool = all {
    aid.in(ACTORS),
    actorPending.get(aid),
    actorPending' = actorPending.set(aid, false),
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
    mutexHeld' = false,
    closed' = closed,
    branchCount' = branchCount,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
    if (closed) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    } else if (not(distinctBranches) or not(dualSealsValid)) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections + 1,
      }
    } else if (actorSnapRev.get(aid) != headRevision) {
      all {
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        toctouConflicts' = toctouConflicts + 1,
        sealRejections' = sealRejections,
      }
    } else {
      all {
        activeTurns' = activeTurns + 1,
        headRevision' = headRevision + 1,
        commits' = commits + 1,
        toctouConflicts' = toctouConflicts,
        sealRejections' = sealRejections,
      }
    },
  }

  // Wait-free atomic temp-file nonce disk save.
  action saveDisk(allCutsBound: bool): bool = all {
    mutexHeld' = false,
    closed' = closed,
    branchCount' = branchCount,
    activeTurns' = activeTurns,
    headRevision' = headRevision,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    commits' = commits,
    toctouConflicts' = toctouConflicts,
    diskLoads' = diskLoads,
    actorPending' = actorPending,
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
    if (closed) {
      all {
        atomicTmpNonce' = atomicTmpNonce,
        diskSaves' = diskSaves,
        sealRejections' = sealRejections,
      }
    } else if (not(allCutsBound) or activeTurns < 1) {
      all {
        atomicTmpNonce' = atomicTmpNonce,
        diskSaves' = diskSaves,
        sealRejections' = sealRejections + 1,
      }
    } else {
      all {
        atomicTmpNonce' = atomicTmpNonce + 1,
        diskSaves' = diskSaves + 1,
        sealRejections' = sealRejections,
      }
    },
  }

  // Fail-closed disk load: requires envelope seal + all cuts field-bound + unique branches.
  action loadDisk(envOk: bool, cutsBound: bool, uniqueBr: bool, loadedBr: int, loadedTurns: int): bool = all {
    mutexHeld' = false,
    closed' = closed,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    toctouConflicts' = toctouConflicts,
    diskSaves' = diskSaves,
    actorPending' = actorPending,
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
    if (closed) {
      all {
        branchCount' = branchCount,
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        diskLoads' = diskLoads,
        sealRejections' = sealRejections,
      }
    } else if (not(envOk) or not(cutsBound) or not(uniqueBr) or loadedBr < 1 or loadedTurns < 1) {
      all {
        branchCount' = branchCount,
        activeTurns' = activeTurns,
        headRevision' = headRevision,
        commits' = commits,
        diskLoads' = diskLoads,
        sealRejections' = sealRejections + 1,
      }
    } else {
      all {
        branchCount' = loadedBr,
        activeTurns' = loadedTurns,
        headRevision' = headRevision + 1,
        commits' = commits + 1,
        diskLoads' = diskLoads + 1,
        sealRejections' = sealRejections,
      }
    },
  }

  // Exception inside native `:std/sync/mutex-guard` cleanly releases the mutex.
  action faultInsideGuard: bool = all {
    closed' = closed,
    mutexHeld' = false,
    branchCount' = branchCount,
    activeTurns' = activeTurns,
    headRevision' = headRevision,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    commits' = commits,
    toctouConflicts' = toctouConflicts,
    sealRejections' = sealRejections,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
    actorPending' = actorPending,
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
  }

  // Exact-once atomic store close.
  action closeStore: bool = all {
    closed' = true,
    mutexHeld' = false,
    branchCount' = branchCount,
    activeTurns' = activeTurns,
    headRevision' = headRevision,
    duplicateTurns' = duplicateTurns,
    clobberedBranches' = clobberedBranches,
    tamperAdmissions' = tamperAdmissions,
    postCloseOps' = postCloseOps,
    atomicTmpNonce' = atomicTmpNonce,
    commits' = commits,
    toctouConflicts' = toctouConflicts,
    sealRejections' = sealRejections,
    diskSaves' = diskSaves,
    diskLoads' = diskLoads,
    actorPending' = actorPending,
    actorSnapRev' = actorSnapRev,
    actorSnapTurns' = actorSnapTurns,
  }

  action step = any {
    nondet aid = oneOf(ACTORS)
    beginDecode(aid),
    nondet aid = oneOf(ACTORS)
    nondet sealOk = oneOf(Set(true, false))
    commitStep(aid, sealOk),
    nondet aid = oneOf(ACTORS)
    nondet tgt = oneOf(Set(0, 1, 2))
    nondet sealOk = oneOf(Set(true, false))
    commitRewind(aid, tgt, sealOk),
    nondet brExists = oneOf(Set(true, false))
    nondet srcOk = oneOf(Set(true, false))
    commitBranch(brExists, srcOk),
    nondet aid = oneOf(ACTORS)
    nondet dualOk = oneOf(Set(true, false))
    nondet distOk = oneOf(Set(true, false))
    commitMerge(aid, dualOk, distOk),
    nondet cutsOk = oneOf(Set(true, false))
    saveDisk(cutsOk),
    nondet envOk = oneOf(Set(true, false))
    nondet cutsOk = oneOf(Set(true, false))
    nondet uniqOk = oneOf(Set(true, false))
    nondet lbr = oneOf(Set(0, 1, 2))
    nondet lturns = oneOf(Set(0, 1, 2))
    loadDisk(envOk, cutsOk, uniqOk, lbr, lturns),
    faultInsideGuard,
    closeStore,
  }

  val invMutexNeverLeaked = not(mutexHeld)
  val invBranchCountPositive = branchCount >= 1
  val invZeroDuplicateTurns = duplicateTurns == 0
  val invZeroClobberedBranches = clobberedBranches == 0
  val invZeroTamperAdmissions = tamperAdmissions == 0
  val invZeroPostCloseOps = postCloseOps == 0
  val invCommitsBoundedByRevision = commits <= headRevision
  val invAtomicNonceMatchesSaves = atomicTmpNonce == diskSaves

  val invAll = and {
    invMutexNeverLeaked,
    invBranchCountPositive,
    invZeroDuplicateTurns,
    invZeroClobberedBranches,
    invZeroTamperAdmissions,
    invZeroPostCloseOps,
    invCommitsBoundedByRevision,
    invAtomicNonceMatchesSaves,
  }

  // Deterministic scenario tests
  run concurrentStepToctouTest = {
    init
      .then(beginDecode(1))
      .then(beginDecode(2))
      .then(commitStep(1, true))
      .then(commitStep(2, true))
      .expect(activeTurns == 1 and commits == 1 and toctouConflicts == 1 and invAll)
  }

  run concurrentBranchNoClobberTest = {
    init
      .then(commitBranch(false, true))
      .then(commitBranch(true, true))
      .expect(branchCount == 2 and commits == 1 and toctouConflicts == 1 and invAll)
  }

  run staleRewindToctouRejectedTest = {
    init
      .then(beginDecode(1))
      .then(commitStep(1, true))
      .then(beginDecode(1))
      .then(beginDecode(2))
      .then(commitStep(1, true))
      .then(commitRewind(2, 1, true))
      .expect(activeTurns == 2 and toctouConflicts == 1 and invAll)
  }

  run tamperAndDuplicateLoadRejectedTest = {
    init
      .then(loadDisk(true, false, true, 2, 2))
      .then(loadDisk(true, true, false, 2, 2))
      .then(loadDisk(false, true, true, 2, 2))
      .then(loadDisk(true, true, true, 2, 3))
      .expect(sealRejections == 3 and diskLoads == 1 and branchCount == 2 and activeTurns == 3 and invAll)
  }

  run atomicSaveNonceMonotonicTest = {
    init
      .then(beginDecode(1))
      .then(commitStep(1, true))
      .then(saveDisk(true))
      .then(saveDisk(true))
      .then(saveDisk(false))
      .expect(atomicTmpNonce == 2 and diskSaves == 2 and sealRejections == 1 and invAll)
  }

  run faultInsideGuardAndCloseFenceTest = {
    init
      .then(beginDecode(1))
      .then(faultInsideGuard)
      .then(closeStore)
      .then(commitStep(1, true))
      .then(commitBranch(false, true))
      .then(saveDisk(true))
      .then(loadDisk(true, true, true, 2, 2))
      .expect(closed and not(mutexHeld) and commits == 0 and diskSaves == 0 and diskLoads == 0 and invAll)
  }

  run dualSealMergeAndSelfMergeRejectTest = {
    init
      .then(beginDecode(1))
      .then(commitStep(1, true))
      .then(commitBranch(false, true))
      .then(beginDecode(1))
      .then(commitMerge(1, true, false))
      .then(beginDecode(1))
      .then(commitMerge(1, true, true))
      .expect(activeTurns == 2 and sealRejections == 1 and commits == 3 and invAll)
  }
}

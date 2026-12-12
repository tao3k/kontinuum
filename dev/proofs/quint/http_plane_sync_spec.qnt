// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane
// Feature:   http-plane-sync-convergence
//
// Bounded multi-actor concurrent interleaving specification for Kontinuum's
// `Server.http-plane` zero-raw-mutex convergence across all 12 residual files:
//   - Group A: 2-Actor SRFI-226 continuation-escape & exception unwind under
//     `with-owned-mutex-wait` (`causal-abduction-bridge.ss`,
//     `decision-collapse-coordinator.ss`, and all 10 EMMU serving adapters).
//   - Group B: 2-Actor paired-snapshot atomic reset (`emmu-resumable-silicon-serving`,
//     `emmu-distributed-protocol-serving`, `emmu-durable-checkpoint-serving`)
//     interleaved with wait-free `acquire` readers and strictly out-of-lock drain.
//   - Group C: 2-Actor cross-adapter dependency cold-start/reset interleaving
//     (`topology-governor`/`bloom`/`reconciler`/`handoff` -> `bridge`/`audit`)
//     verifying strict flat lock depth `<= 1` (zero AB-BA lock-order inversion).
//
// Unbounded algebraic proofs (C3 sync precedence, RecordDescription, Patch.frame,
// SharedCellRefinement, ComponentPublication, unbounded paired-snapshot coherence,
// flat lock-depth theorem, qdig injectivity, and 12-module closure) live strictly
// in `dev/proofs/lean/HttpPlaneSyncSafety.lean` on `tao3k/lean-poo`.

module http_plane_sync_spec {

  pure val ACTORS: Set[int] = Set(1, 2)
  pure val NONE: int = 0

  // =========================================================================
  // Group A: Owned Mutex Guard vs. SRFI-226 Continuation Escape & Exception
  // =========================================================================
  var guardOwner: int             // 0 = free, 1 or 2 = owning Actor
  var actorPcA: int -> str        // "idle" | "in_cs" | "done"
  var qdigSeq: int                // strictly monotonic under guard
  var escapeCount: int
  var exceptionCount: int
  var completedCountA: int

  // =========================================================================
  // Group B: Paired Atomic-Box Snapshot vs. Wait-Free Readers + Out-of-Lock Drain
  // =========================================================================
  var pairMuOwner: int            // 0 = free, 1 or 2 = owning Actor
  var pubLeftGen: int             // atomic-box left gen (0 = uninitialized)
  var pubRightGen: int            // atomic-box right gen (must always equal pubLeftGen)
  var nextPairGen: int
  var pendingOldGen: int -> int   // retired bank generation captured to drain outside lock
  var drainedTotal: int
  var retiredTotal: int
  var tornReadCount: int
  var readerLastLeft: int -> int
  var readerLastRight: int -> int

  // =========================================================================
  // Group C: Cross-Adapter Dependency Resolution (Flat Lock Depth <= 1)
  // =========================================================================
  var bridgeMuOwner: int          // upstream adapter mutex (0 = free, 1/2 = owner)
  var topoMuOwner: int            // downstream adapter mutex (0 = free, 1/2 = owner)
  var bridgeReady: bool
  var topoReady: bool
  var actorPcC: int -> str        // "idle" | "resolve_bridge" | "build_topo" | "done"
  var nestedLockViolations: int

  action init = all {
    guardOwner' = NONE,
    actorPcA' = Map(1 -> "idle", 2 -> "idle"),
    qdigSeq' = 0,
    escapeCount' = 0,
    exceptionCount' = 0,
    completedCountA' = 0,

    pairMuOwner' = NONE,
    pubLeftGen' = 0,
    pubRightGen' = 0,
    nextPairGen' = 0,
    pendingOldGen' = Map(1 -> 0, 2 -> 0),
    drainedTotal' = 0,
    retiredTotal' = 0,
    tornReadCount' = 0,
    readerLastLeft' = Map(1 -> 0, 2 -> 0),
    readerLastRight' = Map(1 -> 0, 2 -> 0),

    bridgeMuOwner' = NONE,
    topoMuOwner' = NONE,
    bridgeReady' = false,
    topoReady' = false,
    actorPcC' = Map(1 -> "idle", 2 -> "idle"),
    nestedLockViolations' = 0,
  }

  // ---- Group A actions ----
  action actorAcquireGuardA(a: int): bool = all {
    actorPcA.get(a) == "idle",
    guardOwner == NONE,
    guardOwner' = a,
    actorPcA' = actorPcA.set(a, "in_cs"),
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  action actorCommitAndReleaseA(a: int): bool = all {
    actorPcA.get(a) == "in_cs",
    guardOwner == a,
    guardOwner' = NONE,
    actorPcA' = actorPcA.set(a, "idle"),
    qdigSeq' = qdigSeq + 1,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA + 1,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  // SRFI-226 delimited continuation escape inside `with-owned-mutex-wait`:
  // dynamic-wind after-thunk unconditionally releases ownership.
  action actorEscapeUnwindA(a: int): bool = all {
    actorPcA.get(a) == "in_cs",
    guardOwner == a,
    guardOwner' = NONE,
    actorPcA' = actorPcA.set(a, "idle"),
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount + 1,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  // Exception raised inside `with-owned-mutex-wait`: owned guard releases.
  action actorExceptionUnwindA(a: int): bool = all {
    actorPcA.get(a) == "in_cs",
    guardOwner == a,
    guardOwner' = NONE,
    actorPcA' = actorPcA.set(a, "idle"),
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount + 1,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  // ---- Group B actions ----
  // Wait-free `atomic-box-get` (acquire) reader: never acquires `pairMuOwner`.
  action actorWaitFreeReadPairedB(a: int): bool = all {
    pubLeftGen > 0,
    readerLastLeft' = readerLastLeft.set(a, pubLeftGen),
    readerLastRight' = readerLastRight.set(a, pubRightGen),
    tornReadCount' = if (pubLeftGen != pubRightGen) tornReadCount + 1 else tornReadCount,
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  // Atomic paired reset under `with-owned-mutex-wait`: captures old bank for
  // strictly out-of-lock drain, publishes immutable `(newLeft . newRight)` pair
  // in ONE release store, and releases `pairMuOwner`.
  action actorAcquirePairMuB(a: int): bool = all {
    pairMuOwner == NONE,
    pendingOldGen.get(a) == 0,
    pairMuOwner' = a,
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  action actorPublishPairedAndReleaseB(a: int): bool = all {
    pairMuOwner == a,
    val g = nextPairGen + 1
    val oldG = pubLeftGen
    all {
      pairMuOwner' = NONE,
      pubLeftGen' = g,
      pubRightGen' = g,
      nextPairGen' = g,
      pendingOldGen' = pendingOldGen.set(a, oldG),
      retiredTotal' = if (oldG > 0) retiredTotal + 1 else retiredTotal,
      drainedTotal' = drainedTotal,
      tornReadCount' = tornReadCount,
      readerLastLeft' = readerLastLeft,
      readerLastRight' = readerLastRight,
      guardOwner' = guardOwner,
      actorPcA' = actorPcA,
      qdigSeq' = qdigSeq,
      escapeCount' = escapeCount,
      exceptionCount' = exceptionCount,
      completedCountA' = completedCountA,
      bridgeMuOwner' = bridgeMuOwner,
      topoMuOwner' = topoMuOwner,
      bridgeReady' = bridgeReady,
      topoReady' = topoReady,
      actorPcC' = actorPcC,
      nestedLockViolations' = nestedLockViolations,
    }
  }

  // Strictly outside `pairMuOwner`: drains retired old bank.
  action actorDrainOldBankOutsideLockB(a: int): bool = all {
    pendingOldGen.get(a) > 0,
    pairMuOwner != a,
    pendingOldGen' = pendingOldGen.set(a, 0),
    drainedTotal' = drainedTotal + 1,
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
    bridgeMuOwner' = bridgeMuOwner,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC,
    nestedLockViolations' = nestedLockViolations,
  }

  // ---- Group C actions (Flat Lock-Depth Cross-Adapter Init/Reset) ----
  // Step 1: Resolve upstream `bridge` BEFORE acquiring `topoMuOwner`.
  action actorResolveUpstreamBridgeStartC(a: int): bool = all {
    actorPcC.get(a) == "idle",
    topoMuOwner != a,
    bridgeMuOwner == NONE,
    bridgeMuOwner' = a,
    actorPcC' = actorPcC.set(a, "resolve_bridge"),
    nestedLockViolations' = if (topoMuOwner == a) nestedLockViolations + 1 else nestedLockViolations,
    topoMuOwner' = topoMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
  }

  action actorResolveUpstreamBridgeFinishC(a: int): bool = all {
    actorPcC.get(a) == "resolve_bridge",
    bridgeMuOwner == a,
    bridgeMuOwner' = NONE,
    bridgeReady' = true,
    actorPcC' = actorPcC.set(a, "build_topo"),
    topoMuOwner' = topoMuOwner,
    topoReady' = topoReady,
    nestedLockViolations' = nestedLockViolations,
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
  }

  // Step 2: Acquire `topoMuOwner` strictly AFTER `bridgeMuOwner` is released.
  action actorAcquireTopoAndPublishC(a: int): bool = all {
    actorPcC.get(a) == "build_topo",
    bridgeMuOwner != a,
    topoMuOwner == NONE,
    topoMuOwner' = a,
    nestedLockViolations' = if (bridgeMuOwner == a) nestedLockViolations + 1 else nestedLockViolations,
    bridgeMuOwner' = bridgeMuOwner,
    bridgeReady' = bridgeReady,
    topoReady' = topoReady,
    actorPcC' = actorPcC.set(a, "done"),
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
  }

  action actorReleaseTopoC(a: int): bool = all {
    actorPcC.get(a) == "done",
    topoMuOwner == a,
    topoMuOwner' = NONE,
    topoReady' = true,
    actorPcC' = actorPcC.set(a, "idle"),
    bridgeMuOwner' = bridgeMuOwner,
    bridgeReady' = bridgeReady,
    nestedLockViolations' = nestedLockViolations,
    guardOwner' = guardOwner,
    actorPcA' = actorPcA,
    qdigSeq' = qdigSeq,
    escapeCount' = escapeCount,
    exceptionCount' = exceptionCount,
    completedCountA' = completedCountA,
    pairMuOwner' = pairMuOwner,
    pubLeftGen' = pubLeftGen,
    pubRightGen' = pubRightGen,
    nextPairGen' = nextPairGen,
    pendingOldGen' = pendingOldGen,
    drainedTotal' = drainedTotal,
    retiredTotal' = retiredTotal,
    tornReadCount' = tornReadCount,
    readerLastLeft' = readerLastLeft,
    readerLastRight' = readerLastRight,
  }

  action step = {
    nondet a = ACTORS.oneOf()
    any {
      actorAcquireGuardA(a),
      actorCommitAndReleaseA(a),
      actorEscapeUnwindA(a),
      actorExceptionUnwindA(a),
      actorWaitFreeReadPairedB(a),
      actorAcquirePairMuB(a),
      actorPublishPairedAndReleaseB(a),
      actorDrainOldBankOutsideLockB(a),
      actorResolveUpstreamBridgeStartC(a),
      actorResolveUpstreamBridgeFinishC(a),
      actorAcquireTopoAndPublishC(a),
      actorReleaseTopoC(a),
    }
  }

  // =========================================================================
  // Safety Invariants
  // =========================================================================
  val invMutualExclusionA =
    (actorPcA.get(1) == "in_cs" implies (guardOwner == 1 and actorPcA.get(2) != "in_cs")) and
    (actorPcA.get(2) == "in_cs" implies (guardOwner == 2 and actorPcA.get(1) != "in_cs")) and
    ((actorPcA.get(1) != "in_cs" and actorPcA.get(2) != "in_cs") implies guardOwner == NONE)

  val invQdigMatchesCompletions =
    qdigSeq == completedCountA

  val invPairedSnapshotNoTornRead =
    pubLeftGen == pubRightGen and
    tornReadCount == 0 and
    readerLastLeft.get(1) == readerLastRight.get(1) and
    readerLastLeft.get(2) == readerLastRight.get(2)

  val invOutOfLockDrainConservation =
    drainedTotal <= retiredTotal and
    (drainedTotal +
      (if (pendingOldGen.get(1) > 0) 1 else 0) +
      (if (pendingOldGen.get(2) > 0) 1 else 0)) == retiredTotal

  val invFlatLockDepthAtMostOne =
    nestedLockViolations == 0 and
    (bridgeMuOwner == NONE or bridgeMuOwner != topoMuOwner)

  val invAll = all {
    invMutualExclusionA,
    invQdigMatchesCompletions,
    invPairedSnapshotNoTornRead,
    invOutOfLockDrainConservation,
    invFlatLockDepthAtMostOne,
  }

  // =========================================================================
  // Deterministic Adversarial Interleaving Tests
  // =========================================================================
  run escapeUnwindAllowsPeerProgressTest = {
    init
      .then(actorAcquireGuardA(1))
      .then(actorEscapeUnwindA(1))
      .then(actorAcquireGuardA(2))
      .then(actorCommitAndReleaseA(2))
      .expect(invAll and guardOwner == NONE and escapeCount == 1 and qdigSeq == 1)
  }

  run exceptionUnwindAllowsPeerProgressTest = {
    init
      .then(actorAcquireGuardA(2))
      .then(actorExceptionUnwindA(2))
      .then(actorAcquireGuardA(1))
      .then(actorCommitAndReleaseA(1))
      .expect(invAll and guardOwner == NONE and exceptionCount == 1 and qdigSeq == 1)
  }

  run pairedSnapshotResetAndOutOfLockDrainTest = {
    init
      .then(actorAcquirePairMuB(1))
      .then(actorPublishPairedAndReleaseB(1))
      .then(actorWaitFreeReadPairedB(2))
      .then(actorAcquirePairMuB(1))
      .then(actorPublishPairedAndReleaseB(1))
      .then(actorWaitFreeReadPairedB(2))
      .then(actorDrainOldBankOutsideLockB(1))
      .expect(invAll and pubLeftGen == 2 and pubRightGen == 2 and drainedTotal == 1 and retiredTotal == 1 and tornReadCount == 0)
  }

  run crossAdapterFlatLockInterleavingTest = {
    init
      .then(actorResolveUpstreamBridgeStartC(1))
      .then(actorResolveUpstreamBridgeFinishC(1))
      .then(actorResolveUpstreamBridgeStartC(2))
      .then(actorAcquireTopoAndPublishC(1))
      .then(actorReleaseTopoC(1))
      .then(actorResolveUpstreamBridgeFinishC(2))
      .then(actorAcquireTopoAndPublishC(2))
      .then(actorReleaseTopoC(2))
      .expect(invAll and bridgeReady and topoReady and nestedLockViolations == 0)
  }
}

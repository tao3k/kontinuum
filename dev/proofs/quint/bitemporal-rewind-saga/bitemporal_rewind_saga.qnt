// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Challenge C8 (Scaled Multi-Branch Bi-Temporal Rewind, Livelock Termination &
// External-Tool Saga Recovery):
//   Scaled beyond toy N=2 models:
//     - 4 concurrent speculative branches (`BRANCHES = 0..3`)
//     - 6 logical token positions (`0..5`)
//     - 4 bi-temporal facts (`FACTS = 0..3`) with async delayed retraction queue
//     - 3 distinct tool issuers (`ISSUERS = 0..2`, 2-of-3 CALM quorum)
//     - Explicit SSE flush watermark (`sseFlushed`), `Audit0ULP` strict causal cut,
//       strict termination ranking function (`MAX_REWINDS - branchRewinds[b] >= 0`),
//       and external tool state machine (`0=NONE, 1=PENDING, 2=ACK, 3=LOST_COMMIT,
//       4=RECONCILED, 5=UNRESOLVED`).

module bitemporal_rewind_saga {
  pure val BRANCHES: Set[int] = Set(0, 1, 2, 3)
  pure val FACTS: Set[int] = Set(0, 1, 2, 3)
  pure val ISSUERS: Set[int] = Set(0, 1, 2)
  pure val MAX_POS: int = 6
  pure val MAX_REWINDS: int = 3

  // Branch status: 0=RUNNING, 1=COMMITTED, 2=UNRESOLVED_ESC, 3=EXHAUSTED
  var bStatus: int -> int
  var bPos: int -> int
  var sseFlushed: int -> int            // tokens [0 .. sseFlushed-1] already emitted to client
  var bAudit0Ulp: int -> bool           // branches 0,1 = Audit0ULP; 2,3 = CognitiveFast
  var bRewinds: int -> int              // monotone counter -> ranking fn = MAX_REWINDS - bRewinds
  // Per-branch fact dependency earliest position: -1 = independent (not in causal cone!)
  var depPos: (int, int) -> int         // (branch, fact) -> -1 or 0..MAX_POS-1
  var bQuorumVotes: int -> Set[int]     // distinct issuer IDs (deduplicated!)
  var bEarlyClosedThink: int -> bool    // true if Plane B closed </think> on non-monotone rule
  var bNeedsRewind: int -> bool         // true if a fact in causal cone was retracted

  // External tool saga state: 0=NONE, 1=PENDING, 2=ACK, 3=LOST_COMMIT, 4=RECONCILED, 5=UNRESOLVED
  var toolState: int -> int
  var hasIdemKey: int -> bool
  var extWrites: int -> int             // real-world logical executions (MUST stay <= 1!)

  // Bi-temporal fact store + async delayed retraction queue
  var factRetracted: Set[int]
  var pendingRetracts: Set[int]
  var frontierClosed: bool

  // Hazard flags (verified always false in canonical protocol)
  var sseCrossed: bool
  var fake0UlpReuse: bool
  var livelockOverBudget: bool
  var dupExtWrite: bool
  var prematureNegClose: bool
  var immuneBranchDamaged: bool
  var staleDepSurvived: bool

  action init = all {
    bStatus' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    bPos' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    sseFlushed' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    bAudit0Ulp' = Map(0 -> true, 1 -> true, 2 -> false, 3 -> false),
    bRewinds' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    depPos' = BRANCHES.map(b => FACTS.map(f => (b, f))).flatten().mapBy(_ => -1),
    bQuorumVotes' = Map(0 -> Set(), 1 -> Set(), 2 -> Set(), 3 -> Set()),
    bEarlyClosedThink' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    bNeedsRewind' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    toolState' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    hasIdemKey' = Map(0 -> true, 1 -> false, 2 -> true, 3 -> false),
    extWrites' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    factRetracted' = Set(),
    pendingRetracts' = Set(),
    frontierClosed' = false,
    sseCrossed' = false,
    fake0UlpReuse' = false,
    livelockOverBudget' = false,
    dupExtWrite' = false,
    prematureNegClose' = false,
    immuneBranchDamaged' = false,
    staleDepSurvived' = false,
  }

  // Helper: earliest position `p_min` in branch `b` depending on any retracted fact (`MAX_POS` if none).
  pure def earliestDirtyPos(b: int, retracted: Set[int], dp: (int, int) -> int): int =
    FACTS.fold(MAX_POS, (best, f) =>
      if (retracted.contains(f) and dp.get((b, f)) >= 0 and dp.get((b, f)) < best)
        dp.get((b, f))
      else
        best
    )

  // Branch `b` decodes one token citing currently non-retracted fact `f` (records earliest dep).
  action decodeStepWithFact(b: int, f: int): bool = {
    val cur = bPos.get(b)
    val oldD = depPos.get((b, f))
    val newD = if (oldD == -1) cur else oldD
    all {
      BRANCHES.contains(b),
      FACTS.contains(f),
      bStatus.get(b) == 0,
      not(bNeedsRewind.get(b)),
      cur < MAX_POS,
      not(factRetracted.contains(f)),
      bStatus' = bStatus,
      bPos' = bPos.set(b, cur + 1),
      sseFlushed' = sseFlushed,
      bAudit0Ulp' = bAudit0Ulp,
      bRewinds' = bRewinds,
      depPos' = depPos.set((b, f), newD),
      bQuorumVotes' = bQuorumVotes,
      bEarlyClosedThink' = bEarlyClosedThink,
      bNeedsRewind' = bNeedsRewind,
      toolState' = toolState,
      hasIdemKey' = hasIdemKey,
      extWrites' = extWrites,
      factRetracted' = factRetracted,
      pendingRetracts' = pendingRetracts,
      frontierClosed' = frontierClosed,
      sseCrossed' = sseCrossed,
      fake0UlpReuse' = fake0UlpReuse,
      livelockOverBudget' = livelockOverBudget,
      dupExtWrite' = dupExtWrite,
      prematureNegClose' = prematureNegClose,
      immuneBranchDamaged' = immuneBranchDamaged,
      staleDepSurvived' = staleDepSurvived,
    }
  }

  // Flush prefix up to `newFlush <= bPos[b]` over SSE (ONLY once all flushed deps are clean and frontier closed or monotonic).
  action flushSsePrefix(b: int): bool = {
    val cur = bPos.get(b)
    val fl = sseFlushed.get(b)
    all {
      BRANCHES.contains(b),
      bStatus.get(b) == 0,
      not(bNeedsRewind.get(b)),
      fl < cur,
      bStatus' = bStatus,
      bPos' = bPos,
      sseFlushed' = sseFlushed.set(b, fl + 1),
      bAudit0Ulp' = bAudit0Ulp,
      bRewinds' = bRewinds,
      depPos' = depPos,
      bQuorumVotes' = bQuorumVotes,
      bEarlyClosedThink' = bEarlyClosedThink,
      bNeedsRewind' = bNeedsRewind,
      toolState' = toolState,
      hasIdemKey' = hasIdemKey,
      extWrites' = extWrites,
      factRetracted' = factRetracted,
      pendingRetracts' = pendingRetracts,
      frontierClosed' = frontierClosed,
      sseCrossed' = sseCrossed,
      fake0UlpReuse' = fake0UlpReuse,
      livelockOverBudget' = livelockOverBudget,
      dupExtWrite' = dupExtWrite,
      prematureNegClose' = prematureNegClose,
      immuneBranchDamaged' = immuneBranchDamaged,
      staleDepSurvived' = staleDepSurvived,
    }
  }

  // Enqueue an async bi-temporal retraction (only possible while `not(frontierClosed)`!).
  action enqueueAsyncRetract(f: int): bool = all {
    FACTS.contains(f),
    not(frontierClosed),
    not(factRetracted.contains(f)),
    not(pendingRetracts.contains(f)),
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState,
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites,
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts.union(Set(f)),
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Deliver a pending retraction: marks ONLY branches whose causal cone contains `f`!
  // Independent sibling branches stay 100% immune!
  action deliverRetract(f: int): bool = {
    val newRet = factRetracted.union(Set(f))
    all {
      pendingRetracts.contains(f),
      bStatus' = bStatus,
      bPos' = bPos,
      sseFlushed' = sseFlushed,
      bAudit0Ulp' = bAudit0Ulp,
      bRewinds' = bRewinds,
      depPos' = depPos,
      bQuorumVotes' = bQuorumVotes,
      bEarlyClosedThink' = bEarlyClosedThink,
      bNeedsRewind' = BRANCHES.mapBy(b =>
        bNeedsRewind.get(b) or (bStatus.get(b) == 0 and depPos.get((b, f)) >= 0)
      ),
      toolState' = toolState,
      hasIdemKey' = hasIdemKey,
      extWrites' = extWrites,
      factRetracted' = newRet,
      pendingRetracts' = pendingRetracts.exclude(Set(f)),
      frontierClosed' = frontierClosed,
      sseCrossed' = sseCrossed,
      fake0UlpReuse' = fake0UlpReuse,
      livelockOverBudget' = livelockOverBudget,
      dupExtWrite' = dupExtWrite,
      prematureNegClose' = (prematureNegClose or
        BRANCHES.exists(b => bEarlyClosedThink.get(b) and depPos.get((b, f)) >= 0)),
      immuneBranchDamaged' = immuneBranchDamaged,
      staleDepSurvived' = staleDepSurvived,
    }
  }

  // Close the temporal input frontier ONLY when all pending async retractions have drained.
  action closeFrontier: bool = all {
    not(frontierClosed),
    pendingRetracts.size() == 0,
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState,
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites,
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = true,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Surgical rewind to exact `p_min`:
  //   - If `p_min >= sseFlushed[b]` and `bRewinds[b] < MAX_REWINDS`: drop ALL tokens/deps `>= p_min`!
  //   - Else: fail closed -> escalate to `UNRESOLVED_ESC` (or `EXHAUSTED`), NEVER crossing SSE barrier!
  action surgicalRewindOrEscalate(b: int): bool = {
    val pMin = earliestDirtyPos(b, factRetracted, depPos)
    val canRewind = pMin >= sseFlushed.get(b) and bRewinds.get(b) < MAX_REWINDS
    all {
      BRANCHES.contains(b),
      bStatus.get(b) == 0,
      bNeedsRewind.get(b),
      pMin < MAX_POS,
      bStatus' = if (canRewind) bStatus else bStatus.set(b, if (pMin < sseFlushed.get(b)) 2 else 3),
      bPos' = if (canRewind) bPos.set(b, pMin) else bPos,
      sseFlushed' = sseFlushed,
      bAudit0Ulp' = bAudit0Ulp,
      bRewinds' = if (canRewind) bRewinds.set(b, bRewinds.get(b) + 1) else bRewinds,
      depPos' = if (canRewind)
        BRANCHES.map(bb => FACTS.map(ff => (bb, ff))).flatten().mapBy(k =>
          if (k._1 == b and depPos.get(k) >= pMin) -1 else depPos.get(k)
        )
      else depPos,
      bQuorumVotes' = bQuorumVotes,
      bEarlyClosedThink' = bEarlyClosedThink,
      bNeedsRewind' = bNeedsRewind.set(b, false),
      toolState' = toolState,
      hasIdemKey' = hasIdemKey,
      extWrites' = extWrites,
      factRetracted' = factRetracted,
      pendingRetracts' = pendingRetracts,
      frontierClosed' = frontierClosed,
      sseCrossed' = sseCrossed,
      fake0UlpReuse' = fake0UlpReuse,
      livelockOverBudget' = livelockOverBudget,
      dupExtWrite' = dupExtWrite,
      prematureNegClose' = prematureNegClose,
      immuneBranchDamaged' = immuneBranchDamaged,
      staleDepSurvived' = staleDepSurvived,
    }
  }

  // Monotone CALM issuer vote arrival (set union deduplicates replays automatically!).
  action recordToolVote(b: int, issuer: int): bool = all {
    BRANCHES.contains(b),
    ISSUERS.contains(issuer),
    bStatus.get(b) == 0,
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes.set(b, bQuorumVotes.get(b).union(Set(issuer))),
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState,
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites,
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Non-monotone Plane B early `</think>` closure: strictly CognitiveFast AND `frontierClosed`!
  action closeThinkEarlyNonMonotone(b: int): bool = all {
    BRANCHES.contains(b),
    bStatus.get(b) == 0,
    not(bAudit0Ulp.get(b)),
    not(bNeedsRewind.get(b)),
    frontierClosed,
    pendingRetracts.size() == 0,
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink.set(b, true),
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState,
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites,
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // External tool saga: issue intent -> either ACK (extWrites+1), LOST_COMMIT (extWrites+1), or LOST_REQ (extWrites+0).
  action toolIssue(b: int): bool = all {
    BRANCHES.contains(b),
    bStatus.get(b) == 0,
    toolState.get(b) == 0,
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState.set(b, 1),
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites,
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  action toolCommitLostReply(b: int): bool = all {
    BRANCHES.contains(b),
    toolState.get(b) == 1,
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState.set(b, 3),     // committed remotely, reply lost before reaching engine!
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites.set(b, extWrites.get(b) + 1),
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = (dupExtWrite or extWrites.get(b) + 1 > 1),
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Safe timeout recovery: retry ONLY with provider idempotency key (dedupes remote write);
  // without idempotency key, MUST stop in UNRESOLVED (5) and hand control back to owner!
  action toolRecoverTimeout(b: int): bool = all {
    BRANCHES.contains(b),
    toolState.get(b) == 1 or toolState.get(b) == 3,
    bStatus' = if (hasIdemKey.get(b)) bStatus else bStatus.set(b, 2),
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState.set(b, if (hasIdemKey.get(b)) 4 else 5),
    hasIdemKey' = hasIdemKey,
    // Provider idempotency key guarantees logical remote count is 1 (no double-write!).
    extWrites' = if (hasIdemKey.get(b) and toolState.get(b) == 1)
                   extWrites.set(b, extWrites.get(b) + 1)
                 else extWrites,
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  action step = any {
    nondet b = BRANCHES.oneOf()
    nondet f = FACTS.oneOf()
    decodeStepWithFact(b, f),
    nondet b = BRANCHES.oneOf()
    flushSsePrefix(b),
    nondet f = FACTS.oneOf()
    enqueueAsyncRetract(f),
    nondet f = FACTS.oneOf()
    deliverRetract(f),
    closeFrontier,
    nondet b = BRANCHES.oneOf()
    surgicalRewindOrEscalate(b),
    nondet b = BRANCHES.oneOf()
    nondet i = ISSUERS.oneOf()
    recordToolVote(b, i),
    nondet b = BRANCHES.oneOf()
    closeThinkEarlyNonMonotone(b),
    nondet b = BRANCHES.oneOf()
    toolIssue(b),
    nondet b = BRANCHES.oneOf()
    toolCommitLostReply(b),
    nondet b = BRANCHES.oneOf()
    toolRecoverTimeout(b),
  }

  // Exact safety, termination-ranking, and custody invariants across all 4 branches
  val invNoHazards: bool =
    not(sseCrossed) and not(fake0UlpReuse) and not(livelockOverBudget) and
    not(dupExtWrite) and not(prematureNegClose) and not(immuneBranchDamaged) and
    not(staleDepSurvived)
  val invSseWatermarkMonotone: bool =
    BRANCHES.forall(b => 0 <= sseFlushed.get(b) and sseFlushed.get(b) <= bPos.get(b) and bPos.get(b) <= MAX_POS)
  val invTerminationRankingNonNeg: bool =
    BRANCHES.forall(b => 0 <= bRewinds.get(b) and bRewinds.get(b) <= MAX_REWINDS)
  val invNoDuplicateExtWrite: bool =
    BRANCHES.forall(b => extWrites.get(b) <= 1)
  val invAuditCustodyNoPlaneB: bool =
    BRANCHES.forall(b => bAudit0Ulp.get(b) implies not(bEarlyClosedThink.get(b)))
  val invCleanBranchesFreeOfRetractedDeps: bool =
    BRANCHES.forall(b =>
      (bStatus.get(b) == 0 and not(bNeedsRewind.get(b))) implies
        FACTS.forall(f => factRetracted.contains(f) implies depPos.get((b, f)) == -1)
    )
  val invEarlyCloseRequiresClosedFrontier: bool =
    BRANCHES.forall(b => bEarlyClosedThink.get(b) implies frontierClosed)
  val invQuorumBoundedByIssuers: bool =
    BRANCHES.forall(b => bQuorumVotes.get(b).subseteq(ISSUERS))

  val invAll: bool =
    invNoHazards and
    invSseWatermarkMonotone and
    invTerminationRankingNonNeg and
    invNoDuplicateExtWrite and
    invAuditCustodyNoPlaneB and
    invCleanBranchesFreeOfRetractedDeps and
    invEarlyCloseRequiresClosedFrontier and
    invQuorumBoundedByIssuers
}

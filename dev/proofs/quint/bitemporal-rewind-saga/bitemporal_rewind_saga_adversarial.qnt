// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial transition-rule mutants (M1..M8) + Indistinguishable Timeout
// Dual-Trace Witness for `bitemporal_rewind_saga.qnt` (Red-Line B compliant).

module bitemporal_rewind_saga_adversarial {
  import bitemporal_rewind_saga.* from "./bitemporal_rewind_saga"

  // Mutant M1: Rewind ignores `sseFlushed` watermark and cuts behind streamed client bytes!
  action buggyRewindPastSse(b: int): bool = {
    val pMin = earliestDirtyPos(b, factRetracted, depPos)
    all {
      bNeedsRewind.get(b),
      pMin < sseFlushed.get(b),
      bStatus' = bStatus,
      bPos' = bPos.set(b, pMin),
      sseFlushed' = sseFlushed,
      bAudit0Ulp' = bAudit0Ulp,
      bRewinds' = bRewinds.set(b, bRewinds.get(b) + 1),
      depPos' = depPos,
      bQuorumVotes' = bQuorumVotes,
      bEarlyClosedThink' = bEarlyClosedThink,
      bNeedsRewind' = bNeedsRewind.set(b, false),
      toolState' = toolState,
      hasIdemKey' = hasIdemKey,
      extWrites' = extWrites,
      factRetracted' = factRetracted,
      pendingRetracts' = pendingRetracts,
      frontierClosed' = frontierClosed,
      sseCrossed' = true,
      fake0UlpReuse' = fake0UlpReuse,
      livelockOverBudget' = livelockOverBudget,
      dupExtWrite' = dupExtWrite,
      prematureNegClose' = prematureNegClose,
      immuneBranchDamaged' = immuneBranchDamaged,
      staleDepSurvived' = staleDepSurvived,
    }
  }

  // Mutant M2: Audit0ULP branch clears `depPos` of retracted fact `f` WITHOUT truncating causal suffix (`LMCache #3238` fake 0-ULP!).
  action buggyAuditFakeSuffixReuse(b: int, f: int): bool = all {
    bAudit0Ulp.get(b),
    bNeedsRewind.get(b),
    depPos.get((b, f)) >= 0,
    depPos.get((b, f)) + 1 < bPos.get(b), // downstream causal KV tokens still kept!
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos.set((b, f), -1),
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
    fake0UlpReuse' = true,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Mutant M3: CognitiveFast rewind drops `bRewinds < MAX_REWINDS` budget check -> livelock!
  action buggyUnboundedRewind(b: int): bool = all {
    bNeedsRewind.get(b),
    bRewinds.get(b) >= MAX_REWINDS,
    bStatus' = bStatus,
    bPos' = bPos.set(b, 0),
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds.set(b, bRewinds.get(b) + 1),
    depPos' = depPos,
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
    livelockOverBudget' = true,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Mutant M4: Blind retry after timeout WITHOUT idempotency key (`LangGraph #9185` double-write!).
  action buggyBlindRetryNoIdemKey(b: int): bool = all {
    not(hasIdemKey.get(b)),
    toolState.get(b) == 3,                // remotely committed, reply lost!
    bStatus' = bStatus,
    bPos' = bPos,
    sseFlushed' = sseFlushed,
    bAudit0Ulp' = bAudit0Ulp,
    bRewinds' = bRewinds,
    depPos' = depPos,
    bQuorumVotes' = bQuorumVotes,
    bEarlyClosedThink' = bEarlyClosedThink,
    bNeedsRewind' = bNeedsRewind,
    toolState' = toolState.set(b, 2),
    hasIdemKey' = hasIdemKey,
    extWrites' = extWrites.set(b, extWrites.get(b) + 1), // 1 -> 2 duplicate execution!
    factRetracted' = factRetracted,
    pendingRetracts' = pendingRetracts,
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = (extWrites.get(b) + 1 > 1),
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = immuneBranchDamaged,
    staleDepSurvived' = staleDepSurvived,
  }

  // Mutant M5: Plane B closes `</think>` on non-monotone condition BEFORE `frontierClosed`!
  action buggyPrematureThinkClose(b: int): bool = all {
    not(bAudit0Ulp.get(b)),
    not(frontierClosed),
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

  // Mutant M6: Coarse global invalidation resets an IMMUNE sibling branch outside `cone(f)`!
  action buggyResetImmuneSibling(b: int, f: int): bool = all {
    factRetracted.contains(f),
    depPos.get((b, f)) == -1,             // b is NOT in cone(f)!
    bPos.get(b) > 0,
    bStatus' = bStatus,
    bPos' = bPos.set(b, 0),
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
    frontierClosed' = frontierClosed,
    sseCrossed' = sseCrossed,
    fake0UlpReuse' = fake0UlpReuse,
    livelockOverBudget' = livelockOverBudget,
    dupExtWrite' = dupExtWrite,
    prematureNegClose' = prematureNegClose,
    immuneBranchDamaged' = true,
    staleDepSurvived' = staleDepSurvived,
  }

  // Mutant M7: Shallow rewind cuts at `pMin + 1` instead of `pMin` (stale retracted dep survives!).
  action buggyShallowCutMissesPMin(b: int): bool = {
    val pMin = earliestDirtyPos(b, factRetracted, depPos)
    all {
      bNeedsRewind.get(b),
      pMin + 1 <= bPos.get(b),
      bStatus' = bStatus,
      bPos' = bPos.set(b, pMin + 1),
      sseFlushed' = sseFlushed,
      bAudit0Ulp' = bAudit0Ulp,
      bRewinds' = bRewinds.set(b, bRewinds.get(b) + 1),
      depPos' = depPos,                   // dep at pMin still present!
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
      staleDepSurvived' = true,
    }
  }

  // Mutant M8: Audit0ULP branch illegally enters Plane B early `</think>` close!
  action buggyAuditEntersPlaneB(b: int): bool = all {
    bAudit0Ulp.get(b),
    frontierClosed,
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

  run m1RewindCrossesSseTest = {
    init
      .then(decodeStepWithFact(0, 0))
      .then(flushSsePrefix(0))
      .then(enqueueAsyncRetract(0))
      .then(deliverRetract(0))
      .then(buggyRewindPastSse(0))
      .expect(not(invNoHazards) and not(invSseWatermarkMonotone))
  }

  run m2Fake0UlpSuffixReuseTest = {
    init
      .then(decodeStepWithFact(0, 0))
      .then(decodeStepWithFact(0, 1))
      .then(enqueueAsyncRetract(0))
      .then(deliverRetract(0))
      .then(buggyAuditFakeSuffixReuse(0, 0))
      .expect(not(invNoHazards) and fake0UlpReuse)
  }

  run m3UnboundedRewindLivelockTest = {
    init
      .then(decodeStepWithFact(2, 0)).then(enqueueAsyncRetract(0)).then(deliverRetract(0)).then(surgicalRewindOrEscalate(2))
      .then(decodeStepWithFact(2, 1)).then(enqueueAsyncRetract(1)).then(deliverRetract(1)).then(surgicalRewindOrEscalate(2))
      .then(decodeStepWithFact(2, 2)).then(enqueueAsyncRetract(2)).then(deliverRetract(2)).then(surgicalRewindOrEscalate(2))
      .then(decodeStepWithFact(2, 3)).then(enqueueAsyncRetract(3)).then(deliverRetract(3))
      .then(buggyUnboundedRewind(2))
      .expect(not(invTerminationRankingNonNeg) and livelockOverBudget)
  }

  run m4BlindRetryDoubleWriteTest = {
    init
      .then(toolIssue(1))                 // branch 1 has NO idempotency key!
      .then(toolCommitLostReply(1))       // committed remotely (extWrites=1), reply lost
      .then(buggyBlindRetryNoIdemKey(1))  // blind retry -> extWrites=2!
      .expect(not(invNoDuplicateExtWrite) and dupExtWrite)
  }

  run m5PrematureNegCloseFlippedByDelayedRetractTest = {
    init
      .then(decodeStepWithFact(2, 0))
      .then(enqueueAsyncRetract(0))
      .then(buggyPrematureThinkClose(2))  // closed </think> BEFORE frontierClosed!
      .then(deliverRetract(0))            // delayed retraction invalidates closed </think>!
      .expect(not(invEarlyCloseRequiresClosedFrontier) and prematureNegClose)
  }

  run m6ResetImmuneSiblingTest = {
    init
      .then(decodeStepWithFact(0, 0))     // branch 0 depends on fact 0
      .then(decodeStepWithFact(1, 1))     // branch 1 depends ONLY on fact 1 (immune!)
      .then(enqueueAsyncRetract(0))
      .then(deliverRetract(0))
      .then(buggyResetImmuneSibling(1, 0))
      .expect(not(invNoHazards) and immuneBranchDamaged)
  }

  run m7ShallowCutMissesPMinTest = {
    init
      .then(decodeStepWithFact(0, 0))
      .then(decodeStepWithFact(0, 1))
      .then(enqueueAsyncRetract(0))
      .then(deliverRetract(0))
      .then(buggyShallowCutMissesPMin(0))
      .expect(not(invCleanBranchesFreeOfRetractedDeps) and staleDepSurvived)
  }

  run m8AuditDowngradePlaneBTest = {
    init
      .then(closeFrontier)
      .then(buggyAuditEntersPlaneB(0))
      .expect(not(invAuditCustodyNoPlaneB))
  }

  // Positive 4-branch multi-cut + immune sibling + safe timeout recovery + 2-of-3 quorum dedup witness!
  run validFourBranchDifferentCutsAndImmuneTest = {
    init
      // Branch 0: fact 1 @0, fact 0 @1 -> retract fact 0 rewinds branch 0 to p_min = 1 (preserves pos 0!)
      .then(decodeStepWithFact(0, 1)).then(decodeStepWithFact(0, 0)).then(decodeStepWithFact(0, 2))
      // Branch 1: fact 0 @0 -> flushed pos 0 over SSE -> retract fact 0 MUST escalate to UNRESOLVED (2)!
      .then(decodeStepWithFact(1, 0)).then(flushSsePrefix(1))
      // Branch 2: fact 2 @0, fact 3 @1 -> IMMUNE to fact 0 retraction! Stays at pos = 2!
      .then(decodeStepWithFact(2, 2)).then(decodeStepWithFact(2, 3))
      // Branch 3: replay duplicate issuer 0 vote twice (stays size 1), then issuer 2 hits 2-of-3 quorum!
      .then(recordToolVote(3, 0)).then(recordToolVote(3, 0)).then(recordToolVote(3, 2))
      // Async retract fact 0
      .then(enqueueAsyncRetract(0)).then(deliverRetract(0))
      .then(surgicalRewindOrEscalate(0))
      .then(surgicalRewindOrEscalate(1))
      // Indistinguishable timeout on branch 3 (no idem key) -> escalates safely to UNRESOLVED (5) with extWrites=1
      .then(toolIssue(3)).then(toolCommitLostReply(3)).then(toolRecoverTimeout(3))
      // Branch 0 (with idem key) recovers safely to RECONCILED (4) with extWrites=1
      .then(toolIssue(0)).then(toolCommitLostReply(0)).then(toolRecoverTimeout(0))
      // Close frontier -> CognitiveFast branch 2 safely closes </think> early
      .then(closeFrontier).then(closeThinkEarlyNonMonotone(2))
      .expect(
        invAll and
        bPos.get(0) == 1 and
        bStatus.get(1) == 2 and bPos.get(1) == 1 and
        bPos.get(2) == 2 and bEarlyClosedThink.get(2) and
        bQuorumVotes.get(3).size() == 2 and
        toolState.get(0) == 4 and extWrites.get(0) == 1 and
        toolState.get(3) == 5 and extWrites.get(3) == 1
      )
  }
}

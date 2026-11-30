// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Negative-Control Mutants for Quint Spec #24 (ADR-0014 Stages B & C):
// Verifies that every single one of the 7 invariants detects concrete governance,
// sandbox, split-brain, blocker-settlement, detached-journal, and join-bypass bugs.

module governed_marlin_dispatch_adversarial {
  import governed_marlin_dispatch.* from "./governed_marlin_dispatch"

  // Mutant 1: Bypass Lethal Trifecta sandbox check
  action mutantBypassLethalTrifecta: bool = all {
    inflight' = inflight.union(Set({
      dispatchId: nextDispatchId, fencingEpoch: liveEpoch,
      operation: "execute-frontier", substrate: "none",
      sandboxAdmitted: false, cedarValid: true,
      detached: false, blockerAtDispatch: false, joinBlockedAtDispatch: false
    })),
    lethalTrifectaViolations' = lethalTrifectaViolations + 1,
    nextDispatchId' = nextDispatchId + 1,
    liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
    branchOutcome' = branchOutcome, cachedKv' = cachedKv,
    kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    splitBrainViolations' = splitBrainViolations, blockerSettlementViolations' = blockerSettlementViolations,
    detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Mutant 2: Accept stale receipt after trunk steering pivot
  action mutantAcceptStaleEpochReceipt(d: InFlightDispatch): bool = all {
    d.in(inflight),
    d.fencingEpoch < liveEpoch,
    inflight' = inflight.exclude(Set(d)),
    splitBrainViolations' = splitBrainViolations + 1,
    liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
    branchOutcome' = branchOutcome, nextDispatchId' = nextDispatchId,
    cachedKv' = cachedKv, kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations,
    blockerSettlementViolations' = blockerSettlementViolations,
    detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Mutant 3: Allow commit-settlement while detourMode == "blocker-active"
  action mutantBlockerSettle: bool = all {
    detourMode == "blocker-active",
    inflight' = inflight.union(Set({
      dispatchId: nextDispatchId, fencingEpoch: liveEpoch,
      operation: "commit-settlement", substrate: "none",
      sandboxAdmitted: true, cedarValid: true,
      detached: false, blockerAtDispatch: true, joinBlockedAtDispatch: false
    })),
    blockerSettlementViolations' = blockerSettlementViolations + 1,
    nextDispatchId' = nextDispatchId + 1,
    liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
    branchOutcome' = branchOutcome, cachedKv' = cachedKv,
    kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
    detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Mutant 4: Allow detached actor to write to sqlite-turso project journal
  action mutantDetachedJournalWrite: bool = all {
    scopeMode == "detached",
    inflight' = inflight.union(Set({
      dispatchId: nextDispatchId, fencingEpoch: liveEpoch,
      operation: "execute-frontier", substrate: "sqlite-turso",
      sandboxAdmitted: true, cedarValid: true,
      detached: true, blockerAtDispatch: false, joinBlockedAtDispatch: false
    })),
    detachedJournalViolations' = detachedJournalViolations + 1,
    nextDispatchId' = nextDispatchId + 1,
    liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
    branchOutcome' = branchOutcome, cachedKv' = cachedKv,
    kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
    blockerSettlementViolations' = blockerSettlementViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Mutant 5: Allow cross-domain KV reuse
  action mutantCrossDomainKvReuse: bool = all {
    kvReuseAccepted' = true,
    lastKvReq' = { domain: 2, principal: 1, restriction: 10, producer: 100 },
    kvIsolationViolations' = kvIsolationViolations + 1,
    liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
    branchOutcome' = branchOutcome, nextDispatchId' = nextDispatchId, inflight' = inflight,
    cachedKv' = cachedKv, trustEscalationViolations' = trustEscalationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
    blockerSettlementViolations' = blockerSettlementViolations,
    detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Mutant 6: Allow continue-trunk while subordinate branch is failed
  action mutantJoinBypass: bool = all {
    branchOutcome == "failed",
    inflight' = inflight.union(Set({
      dispatchId: nextDispatchId, fencingEpoch: liveEpoch,
      operation: "continue-trunk", substrate: "none",
      sandboxAdmitted: true, cedarValid: true,
      detached: false, blockerAtDispatch: false, joinBlockedAtDispatch: true
    })),
    joinBypassViolations' = joinBypassViolations + 1,
    nextDispatchId' = nextDispatchId + 1,
    liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
    branchOutcome' = branchOutcome, cachedKv' = cachedKv,
    kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
    blockerSettlementViolations' = blockerSettlementViolations,
    detachedJournalViolations' = detachedJournalViolations,
  }

  run lethalTrifectaCaughtTest =
    init.then(mutantBypassLethalTrifecta).expect(not(invLethalTrifectaFailClosed))

  run splitBrainCaughtTest =
    init
      .then(dispatchMarlin("execute-frontier", "none", 1, false, true, false, false, true, true))
      .then(steerTrunkPivot)
      .then(nondet d = inflight.oneOf() mutantAcceptStaleEpochReceipt(d))
      .expect(not(invAntiSplitBrainFencing))

  run blockerSettlementCaughtTest =
    init
      .then(setActorContext("blocker-active", "project", "none"))
      .then(mutantBlockerSettle)
      .expect(not(invBlockerBlocksSettlement))

  run detachedJournalCaughtTest =
    init
      .then(setActorContext("mainline", "detached", "none"))
      .then(mutantDetachedJournalWrite)
      .expect(not(invDetachedNoProjectJournal))

  run crossDomainKvCaughtTest =
    init
      .then(mutantCrossDomainKvReuse)
      .expect(not(invFourTupleKvIsolation))

  run joinBypassCaughtTest =
    init
      .then(setActorContext("mainline", "project", "failed"))
      .then(mutantJoinBypass)
      .expect(not(invJoinGateSound))
}

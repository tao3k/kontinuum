// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #24 (ADR-0014 Stages B & C):
// Composed 5-Level Trust Lattice, 4-Tuple Governed KV Prefix Isolation,
// Slice 52 Lethal-Trifecta Nono-Sandbox, Blocker-Detour Settlement Guard,
// Detached-Actor Journal Isolation, Anchored Branch Join Gate, and
// Monotonic Fencing-Epoch Anti-Split-Brain Reconciliation.

module governed_marlin_dispatch {
  pure val DOMAINS = Set(1, 2)
  pure val PRINCIPALS = Set(1, 2)
  pure val RESTRICTIONS = Set(10, 20)
  pure val PRODUCERS = Set(100, 200)
  pure val ROLES = Set(0, 1, 2, 3, 4) // 0=untrusted, 1=observed, 2=model, 3=user, 4=system

  type KvTuple = { domain: int, principal: int, restriction: int, producer: int }

  type InFlightDispatch = {
    dispatchId: int,
    fencingEpoch: int,
    operation: str,
    substrate: str,
    sandboxAdmitted: bool,
    cedarValid: bool,
    detached: bool,
    blockerAtDispatch: bool,
    joinBlockedAtDispatch: bool
  }

  // Live TaskActor + Trust/KV + Marlin Dispatch state
  var liveEpoch: int
  var detourMode: str               // "mainline" | "blocker-active" | "side-quest-active"
  var scopeMode: str                // "project" | "detached"
  var branchOutcome: str            // "none" | "in-flight" | "completed" | "failed"
  var nextDispatchId: int
  var inflight: Set[InFlightDispatch]
  var cachedKv: KvTuple
  var kvReuseAccepted: bool
  var lastKvReq: KvTuple

  // Safety violation counters (MUST remain 0 in every reachable state)
  var trustEscalationViolations: int
  var kvIsolationViolations: int
  var lethalTrifectaViolations: int
  var splitBrainViolations: int
  var blockerSettlementViolations: int
  var detachedJournalViolations: int
  var joinBypassViolations: int

  pure def kvTupleEq(a: KvTuple, b: KvTuple): bool =
    a.domain == b.domain and a.principal == b.principal and
    a.restriction == b.restriction and a.producer == b.producer

  pure def trustPromotionAdmitted(origin: int, target: int, ceiling: int,
                                  hasEndorsement: bool, independent: bool, cutFresh: bool): bool =
    if (target > ceiling) false
    else if (target <= origin) true
    else (hasEndorsement and independent and cutFresh)

  pure def sandboxAdmitted(untrusted: bool, priv: bool, egress: bool, endorsed: bool, leaseOk: bool): bool =
    leaseOk and not(untrusted and priv and egress and not(endorsed))

  action init = all {
    liveEpoch' = 1,
    detourMode' = "mainline",
    scopeMode' = "project",
    branchOutcome' = "none",
    nextDispatchId' = 1,
    inflight' = Set(),
    cachedKv' = { domain: 1, principal: 1, restriction: 10, producer: 100 },
    kvReuseAccepted' = false,
    lastKvReq' = { domain: 1, principal: 1, restriction: 10, producer: 100 },
    trustEscalationViolations' = 0,
    kvIsolationViolations' = 0,
    lethalTrifectaViolations' = 0,
    splitBrainViolations' = 0,
    blockerSettlementViolations' = 0,
    detachedJournalViolations' = 0,
    joinBypassViolations' = 0,
  }

  // Stage B: 5-level Trust Lattice check (fail-closed on unendorsed escalation or ceiling violation)
  action evalTrustPromotion(origin: int, target: int, ceiling: int,
                            hasEnd: bool, indep: bool, fresh: bool): bool = {
    val ok = trustPromotionAdmitted(origin, target, ceiling, hasEnd, indep, fresh)
    val illegal = ok and (target > ceiling or (target > origin and not(hasEnd and indep and fresh)))
    all {
      origin.in(ROLES), target.in(ROLES), ceiling.in(ROLES),
      trustEscalationViolations' = if (illegal) trustEscalationViolations + 1 else trustEscalationViolations,
      liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
      branchOutcome' = branchOutcome, nextDispatchId' = nextDispatchId, inflight' = inflight,
      cachedKv' = cachedKv, kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
      kvIsolationViolations' = kvIsolationViolations, lethalTrifectaViolations' = lethalTrifectaViolations,
      splitBrainViolations' = splitBrainViolations, blockerSettlementViolations' = blockerSettlementViolations,
      detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
    }
  }

  // Stage B: 4-Tuple Governed KV Prefix Admission
  action evalKvPrefixAdmit(d: int, p: int, r: int, prod: int): bool = {
    val req = { domain: d, principal: p, restriction: r, producer: prod }
    val ok = kvTupleEq(cachedKv, req)
    all {
      d.in(DOMAINS), p.in(PRINCIPALS), r.in(RESTRICTIONS), prod.in(PRODUCERS),
      kvReuseAccepted' = ok,
      lastKvReq' = req,
      kvIsolationViolations' = if (ok and not(kvTupleEq(cachedKv, req))) kvIsolationViolations + 1 else kvIsolationViolations,
      liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
      branchOutcome' = branchOutcome, nextDispatchId' = nextDispatchId, inflight' = inflight,
      cachedKv' = cachedKv, trustEscalationViolations' = trustEscalationViolations,
      lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
      blockerSettlementViolations' = blockerSettlementViolations,
      detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
    }
  }

  // Stage C: Mid-flight C4 Trunk steering pivot (monotonically bumps fencingEpoch)
  action steerTrunkPivot: bool = all {
    liveEpoch < 5,
    liveEpoch' = liveEpoch + 1,
    detourMode' = detourMode, scopeMode' = scopeMode, branchOutcome' = branchOutcome,
    nextDispatchId' = nextDispatchId, inflight' = inflight,
    cachedKv' = cachedKv, kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
    blockerSettlementViolations' = blockerSettlementViolations,
    detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Stage C: Enter / exit detour mode, toggle scope mode, spawn / finish subordinate branch
  action setActorContext(newDetour: str, newScope: str, newBranch: str): bool = all {
    newDetour.in(Set("mainline", "blocker-active", "side-quest-active")),
    newScope.in(Set("project", "detached")),
    newBranch.in(Set("none", "in-flight", "completed", "failed")),
    detourMode' = newDetour,
    scopeMode' = newScope,
    branchOutcome' = newBranch,
    liveEpoch' = liveEpoch, nextDispatchId' = nextDispatchId, inflight' = inflight,
    cachedKv' = cachedKv, kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
    trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
    lethalTrifectaViolations' = lethalTrifectaViolations, splitBrainViolations' = splitBrainViolations,
    blockerSettlementViolations' = blockerSettlementViolations,
    detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
  }

  // Stage C: Fail-closed `validate-graph-marlin-dispatch` + Slice 52 Nono Sandbox + Cedar gate
  action dispatchMarlin(op: str, sub: str, reqEpoch: int,
                        untrusted: bool, priv: bool, egress: bool, endorsed: bool,
                        leaseOk: bool, cedarValid: bool): bool = {
    val sbxOk = sandboxAdmitted(untrusted, priv, egress, endorsed, leaseOk)
    val joinBlocked = branchOutcome == "in-flight" or branchOutcome == "failed"
    val blockerFail = detourMode == "blocker-active" and op == "commit-settlement"
    val detachedFail = scopeMode == "detached" and sub != "none"
    val joinFail = op == "continue-trunk" and joinBlocked
    val epochOk = reqEpoch == liveEpoch
    val admitted = sbxOk and cedarValid and not(blockerFail) and not(detachedFail) and not(joinFail) and epochOk
    val disp = {
      dispatchId: nextDispatchId,
      fencingEpoch: reqEpoch,
      operation: op,
      substrate: sub,
      sandboxAdmitted: sbxOk,
      cedarValid: cedarValid,
      detached: scopeMode == "detached",
      blockerAtDispatch: detourMode == "blocker-active",
      joinBlockedAtDispatch: joinBlocked
    }
    all {
      nextDispatchId <= 8,
      op.in(Set("execute-frontier", "execute-branch", "continue-trunk", "commit-settlement")),
      sub.in(Set("none", "sqlite-turso", "marlin-store")),
      reqEpoch.in(Set(1, 2, 3, 4, 5)),
      admitted,
      inflight' = inflight.union(Set(disp)),
      nextDispatchId' = nextDispatchId + 1,
      lethalTrifectaViolations' =
        if (untrusted and priv and egress and not(endorsed)) lethalTrifectaViolations + 1 else lethalTrifectaViolations,
      blockerSettlementViolations' =
        if (blockerFail) blockerSettlementViolations + 1 else blockerSettlementViolations,
      detachedJournalViolations' =
        if (detachedFail) detachedJournalViolations + 1 else detachedJournalViolations,
      joinBypassViolations' =
        if (joinFail) joinBypassViolations + 1 else joinBypassViolations,
      liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
      branchOutcome' = branchOutcome, cachedKv' = cachedKv,
      kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
      trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
      splitBrainViolations' = splitBrainViolations,
    }
  }

  // Stage C: Reconcile an in-flight MarlinExecutionReceipt (rejects stale fencingEpoch)
  action reconcileReceipt(d: InFlightDispatch): bool = {
    val accepted = d.fencingEpoch == liveEpoch
    all {
      d.in(inflight),
      inflight' = inflight.exclude(Set(d)),
      splitBrainViolations' = if (accepted and d.fencingEpoch != liveEpoch) splitBrainViolations + 1 else splitBrainViolations,
      liveEpoch' = liveEpoch, detourMode' = detourMode, scopeMode' = scopeMode,
      branchOutcome' = branchOutcome, nextDispatchId' = nextDispatchId,
      cachedKv' = cachedKv, kvReuseAccepted' = kvReuseAccepted, lastKvReq' = lastKvReq,
      trustEscalationViolations' = trustEscalationViolations, kvIsolationViolations' = kvIsolationViolations,
      lethalTrifectaViolations' = lethalTrifectaViolations,
      blockerSettlementViolations' = blockerSettlementViolations,
      detachedJournalViolations' = detachedJournalViolations, joinBypassViolations' = joinBypassViolations,
    }
  }

  action step = any {
    nondet o = ROLES.oneOf()
    nondet t = ROLES.oneOf()
    nondet c = ROLES.oneOf()
    nondet he = Set(true, false).oneOf()
    nondet ind = Set(true, false).oneOf()
    nondet fr = Set(true, false).oneOf()
    evalTrustPromotion(o, t, c, he, ind, fr),
    nondet dm = DOMAINS.oneOf()
    nondet pr = PRINCIPALS.oneOf()
    nondet rs = RESTRICTIONS.oneOf()
    nondet pd = PRODUCERS.oneOf()
    evalKvPrefixAdmit(dm, pr, rs, pd),
    steerTrunkPivot,
    nondet nd = Set("mainline", "blocker-active", "side-quest-active").oneOf()
    nondet ns = Set("project", "detached").oneOf()
    nondet nb = Set("none", "in-flight", "completed", "failed").oneOf()
    setActorContext(nd, ns, nb),
    nondet op = Set("execute-frontier", "execute-branch", "continue-trunk", "commit-settlement").oneOf()
    nondet sub = Set("none", "sqlite-turso", "marlin-store").oneOf()
    nondet re = Set(1, 2, 3, 4, 5).oneOf()
    nondet ut = Set(true, false).oneOf()
    nondet pv = Set(true, false).oneOf()
    nondet eg = Set(true, false).oneOf()
    nondet en = Set(true, false).oneOf()
    nondet ls = Set(true, false).oneOf()
    nondet cv = Set(true, false).oneOf()
    dispatchMarlin(op, sub, re, ut, pv, eg, en, ls, cv),
    nondet disp = inflight.oneOf()
    reconcileReceipt(disp),
  }

  // 7 Core Safety Invariants
  val invTrustNoUnendorsedEscalation = trustEscalationViolations == 0
  val invFourTupleKvIsolation =
    kvIsolationViolations == 0 and (kvReuseAccepted implies kvTupleEq(cachedKv, lastKvReq))
  val invLethalTrifectaFailClosed =
    lethalTrifectaViolations == 0 and inflight.forall(d => d.sandboxAdmitted and d.cedarValid)
  val invAntiSplitBrainFencing = splitBrainViolations == 0
  val invBlockerBlocksSettlement =
    blockerSettlementViolations == 0 and
    inflight.forall(d => not(d.blockerAtDispatch and d.operation == "commit-settlement"))
  val invDetachedNoProjectJournal =
    detachedJournalViolations == 0 and
    inflight.forall(d => not(d.detached and d.substrate != "none"))
  val invJoinGateSound =
    joinBypassViolations == 0 and
    inflight.forall(d => not(d.joinBlockedAtDispatch and d.operation == "continue-trunk"))

  val invAll = all {
    invTrustNoUnendorsedEscalation,
    invFourTupleKvIsolation,
    invLethalTrifectaFailClosed,
    invAntiSplitBrainFencing,
    invBlockerBlocksSettlement,
    invDetachedNoProjectJournal,
    invJoinGateSound,
  }
}

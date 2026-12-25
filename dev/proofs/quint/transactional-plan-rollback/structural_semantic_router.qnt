// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Model 2 (Quint): Concurrent & Stateful Shared-Context Consultation Protocol.
//
// Strict SysML/Lean/Quint responsibility split:
//   - Lean (`StructuralSemanticRouter.lean`) owns unbounded token/cost
//     comparison vs vLLM Prompt Router, TTL trap algebra, and routing theorems.
//   - Quint owns the stateful multi-phase shared-context protocol:
//       Phase 1: Local open peers accumulate & distill M1 evidence in shared Org context.
//       Phase 2: Evidence hazard or Frontier capability (`deepCodeAudit`,
//                `adversarialRedTeam`, `worldKnowledge`) triggers compact Frontier
//                consultation (with optional TTL window coalescing).
//       Phase 3: Anti-LWW epoch-fenced writeback into shared Org context
//                (`m2Advisory` vs `m1Promoted` vs `epistemicConflict`), followed by
//                local peer inheritance with ZERO extra Frontier calls.
//     Plus fault-injected negative mutants (silent M1 overwrite, unverified M1
//     promotion, stale-epoch writeback, and skipping Frontier on code audit).
module structural_semantic_router {
  // Capability classes:
  //   0 = structuralLocal, 1 = worldKnowledge, 2 = deepCodeAudit, 3 = adversarialRedTeam
  // Actions:
  //   0 = bypassM1, 1 = localAccumulate, 2 = consultFrontier
  // Writeback tiers:
  //   0 = rejectedStaleEpoch, 1 = epistemicConflict, 2 = m2Advisory, 3 = m1Promoted

  pure def needsFrontierCap(cap: int): bool =
    cap == 1 or cap == 2 or cap == 3

  pure def hasHazard(conf: bool, defeat: bool, openF: bool, compW: bool): bool =
    conf or defeat or openF or compW

  pure def selectConsultation(
    cap: int, reqRepo: bool, m1Conv: bool, de01: bool, uniq: bool,
    conf: bool, defeat: bool, openF: bool, compW: bool, distilled: bool
  ): int =
    if (cap == 1 and not(reqRepo)) 2
    else if (hasHazard(conf, defeat, openF, compW) or needsFrontierCap(cap)) (
      if (distilled) 2 else 1
    )
    else if (m1Conv and de01 and uniq) 0
    else 1

  pure def classifyWriteback(
    consultEpoch: int, curEpoch: int, contradictsM1: bool, oracleVerified: bool
  ): int =
    if (consultEpoch != curEpoch) 0
    else if (contradictsM1) 1
    else if (oracleVerified) 3
    else 2

  type SharedContextState = {
    epoch: int,
    distilledReady: bool,
    m1Facts: Set[int],
    advisoryFindings: Set[int],
    conflicts: Set[int],
    peerInheritedOps: int,
    frontierCalls: int,
    // Fault-injected audit counters (must remain 0 on safe protocol):
    silentM1Overwrites: int,
    unverifiedM1Promotions: int,
    staleWritebacksApplied: int
  }

  pure def initSharedContext: SharedContextState = {
    epoch: 1,
    distilledReady: false,
    m1Facts: Set(101), // Existing M1-verified structural fact
    advisoryFindings: Set(),
    conflicts: Set(),
    peerInheritedOps: 0,
    frontierCalls: 0,
    silentM1Overwrites: 0,
    unverifiedM1Promotions: 0,
    staleWritebacksApplied: 0
  }

  // Phase 1: Local open peer + Marlin accumulates M1 evidence and prepares compact packet.
  pure def onLocalDistill(s: SharedContextState, newM1Fact: int): SharedContextState = {
    ...s,
    distilledReady: true,
    m1Facts: s.m1Facts.union(Set(newM1Fact))
  }

  // Shared context advances epoch on concurrent source write.
  pure def onEpochAdvance(s: SharedContextState): SharedContextState = {
    ...s,
    epoch: s.epoch + 1,
    distilledReady: false
  }

  // Phase 2+3 (Safe): Consult Frontier on distilled packet, then apply Anti-LWW
  // epoch-fenced writeback into shared Org-mode context.
  pure def onFrontierConsultAndWriteback(
    s: SharedContextState,
    consultEpoch: int,
    findingId: int,
    contradictsM1: bool,
    oracleVerified: bool
  ): SharedContextState = {
    val tier = classifyWriteback(consultEpoch, s.epoch, contradictsM1, oracleVerified);
    val s1 = { ...s, frontierCalls: s.frontierCalls + 1 };
    if (tier == 0) s1
    else if (tier == 1) { ...s1, conflicts: s1.conflicts.union(Set(findingId)) }
    else if (tier == 3) { ...s1, m1Facts: s1.m1Facts.union(Set(findingId)) }
    else { ...s1, advisoryFindings: s1.advisoryFindings.union(Set(findingId)) }
  }

  // Local peer inherits written-back Frontier feedback with ZERO extra Frontier calls.
  pure def onLocalPeerInheritFeedback(s: SharedContextState, findingId: int): SharedContextState =
    if (s.m1Facts.contains(findingId) or s.advisoryFindings.contains(findingId))
      { ...s, peerInheritedOps: s.peerInheritedOps + 1 }
    else s

  // Negative Mutant: blindly promotes unverified/conflicting/stale Frontier output straight to M1!
  pure def onUnsafeMutantWriteback(
    s: SharedContextState,
    consultEpoch: int,
    findingId: int,
    contradictsM1: bool,
    oracleVerified: bool
  ): SharedContextState = {
    ...s,
    frontierCalls: s.frontierCalls + 1,
    m1Facts: s.m1Facts.union(Set(findingId)),
    silentM1Overwrites: s.silentM1Overwrites + (if (contradictsM1) 1 else 0),
    unverifiedM1Promotions: s.unverifiedM1Promotions + (if (not(oracleVerified)) 1 else 0),
    staleWritebacksApplied: s.staleWritebacksApplied + (if (consultEpoch != s.epoch) 1 else 0)
  }

  pure def invProtocolSafe(s: SharedContextState): bool =
    and {
      s.silentM1Overwrites == 0,
      s.unverifiedM1Promotions == 0,
      s.staleWritebacksApplied == 0,
      // Existing M1 fact 101 is never erased by writeback
      s.m1Facts.contains(101)
    }

  var state: SharedContextState
  action init = { state' = initSharedContext }
  action step = { state' = state }

  // 1. Exhaustive verification over ALL 4 capability classes × 2 repo flags ×
  //    2^7 evidence signal tuples = 1,024 routing states!
  run exhaustiveCapabilityAndSignalTest = {
    val caps = Set(0, 1, 2, 3);
    val bools = Set(false, true);
    val allSafe = caps.forall(cap =>
      bools.forall(reqRepo =>
        bools.forall(m1Conv =>
          bools.forall(de01 =>
            bools.forall(uniq =>
              bools.forall(conf =>
                bools.forall(defeat =>
                  bools.forall(openF =>
                    bools.forall(compW =>
                      bools.forall(distilled => {
                        val act = selectConsultation(cap, reqRepo, m1Conv, de01, uniq, conf, defeat, openF, compW, distilled);
                        val haz = hasHazard(conf, defeat, openF, compW);
                        val fcap = needsFrontierCap(cap);
                        and {
                          // Frontier capability NEVER silently bypasses as M1
                          (not(fcap) or act != 0),
                          // Frontier capability ALWAYS consults Frontier once distilled
                          (not(fcap and distilled) or act == 2),
                          // Evidence hazard ALWAYS consults Frontier once distilled
                          (not(haz and distilled) or act == 2),
                          // Repo-grounded hard task distills locally FIRST before Frontier
                          (not((haz or fcap) and not(distilled) and not(cap == 1 and not(reqRepo))) or act == 1),
                          // Stateless world-knowledge query skips local distillation directly to Frontier
                          (not(cap == 1 and not(reqRepo)) or act == 2),
                          // M1 bypass ONLY for clean structuralLocal
                          (not(act == 0) or (cap == 0 and m1Conv and de01 and uniq and not(haz)))
                        }
                      })
                    )
                  )
                )
              )
            )
          )
        )
      )
    );
    init.expect(allSafe)
  }

  // 2. End-to-end stateful shared-context feedback writeback + peer inheritance +
  //    negative mutant detection (Anti-LWW, unverified promotion, stale epoch).
  run sharedContextWritebackAndMutantsTest = {
    val s0 = initSharedContext;
    // Phase 1: Local peer distills evidence chain (adds M1 fact 102)
    val s1 = onLocalDistill(s0, 102);
    // Phase 2a: Deep code audit -> Frontier returns unverified advisory 201 (no M1 conflict)
    val s2 = onFrontierConsultAndWriteback(s1, 1, 201, false, false);
    // Phase 2b: Local peers inherit advisory 201 for 3 remediation ops with 0 extra Frontier calls
    val s3 = onLocalPeerInheritFeedback(
               onLocalPeerInheritFeedback(
                 onLocalPeerInheritFeedback(s2, 201), 201), 201);
    // Phase 2c: Adversarial Red-Team review contradicts M1 -> explicit conflict 202 (Anti-LWW!)
    val s4 = onFrontierConsultAndWriteback(s3, 1, 202, true, false);
    // Phase 2d: Oracle-verified audit finding 203 -> cleanly promoted to M1!
    val s5 = onFrontierConsultAndWriteback(s4, 1, 203, false, true);
    // Phase 2e: Source edit advances epoch to 2; late epoch-1 Frontier reply 204 rejected!
    val s6 = onFrontierConsultAndWriteback(onEpochAdvance(s5), 1, 204, false, true);

    // Negative mutants MUST break invProtocolSafe:
    val mSilentOverwrite = onUnsafeMutantWriteback(s1, 1, 901, true, false);
    val mStaleWriteback  = onUnsafeMutantWriteback(onEpochAdvance(s1), 1, 902, false, true);

    init.expect(and {
      invProtocolSafe(s6),
      s2.advisoryFindings.contains(201),
      not(s2.m1Facts.contains(201)),
      s3.peerInheritedOps == 3,
      s3.frontierCalls == 1,
      s4.conflicts.contains(202),
      not(s4.m1Facts.contains(202)),
      s5.m1Facts.contains(203),
      not(s6.m1Facts.contains(204)),
      not(s6.advisoryFindings.contains(204)),
      // Negative mutants caught:
      not(invProtocolSafe(mSilentOverwrite)),
      not(invProtocolSafe(mStaleWriteback))
    })
  }

  // 3. Scenario A: Stateful Closed-API Prompt-Cache TTL Window Coalescer & Keepalive Protocol.
  type TtlCoalescerState = {
    nowMs: int,
    ttlMs: int,
    cacheExpiresAtMs: int,
    batchTarget: int,
    pendingIds: Set[int],
    coldWrites: int,
    warmHits: int,
    keepalivePings: int
  }

  pure def initTtlCoalescer: TtlCoalescerState = {
    nowMs: 0,
    ttlMs: 300,
    cacheExpiresAtMs: 0,
    batchTarget: 3,
    pendingIds: Set(),
    coldWrites: 0,
    warmHits: 0,
    keepalivePings: 0
  }

  pure def ttlCacheWarm(t: TtlCoalescerState): bool =
    t.nowMs < t.cacheExpiresAtMs

  pure def flushPendingBatch(t: TtlCoalescerState): TtlCoalescerState = {
    val n = t.pendingIds.size();
    if (n == 0) t
    else if (ttlCacheWarm(t)) {
      ...t,
      pendingIds: Set(),
      warmHits: t.warmHits + n,
      cacheExpiresAtMs: t.nowMs + t.ttlMs
    } else {
      // First item warms the closed-API prefix cache; remaining (n - 1) hit warm!
      ...t,
      pendingIds: Set(),
      coldWrites: t.coldWrites + 1,
      warmHits: t.warmHits + (n - 1),
      cacheExpiresAtMs: t.nowMs + t.ttlMs
    }
  }

  pure def onEscalationArrive(t: TtlCoalescerState, reqId: int, atMs: int, urgent: bool): TtlCoalescerState = {
    val t1 = { ...t, nowMs: atMs, pendingIds: t.pendingIds.union(Set(reqId)) };
    if (urgent or ttlCacheWarm(t1) or t1.pendingIds.size() >= t1.batchTarget)
      flushPendingBatch(t1)
    else
      t1
  }

  pure def onKeepaliveTick(t: TtlCoalescerState, atMs: int, profitable: bool): TtlCoalescerState = {
    val t1 = { ...t, nowMs: atMs };
    if (profitable and t1.cacheExpiresAtMs > atMs and (t1.cacheExpiresAtMs - atMs) <= 30) {
      ...t1,
      keepalivePings: t1.keepalivePings + 1,
      cacheExpiresAtMs: atMs + t1.ttlMs
    } else t1
  }

  run ttlWindowCoalescingAndKeepaliveTest = {
    val t0 = initTtlCoalescer;
    // Coalesced trace: 3 non-urgent escalations arrive across 200ms -> flushed as ONE burst:
    //   1 cold write + 2 warm hits! Then 1 more arrives at t=250 (still warm < 500) -> warm hit!
    val c1 = onEscalationArrive(t0, 1, 10, false);
    val c2 = onEscalationArrive(c1, 2, 100, false);
    val c3 = onEscalationArrive(c2, 3, 200, false);
    // Keepalive ping at t=480 (20ms before expiry at 500) extends TTL to 780!
    val c4 = onKeepaliveTick(c3, 480, true);
    // 4th escalation arrives at t=600 (saved by keepalive! -> warm hit!)
    val c5 = onEscalationArrive(c4, 4, 600, false);

    // Urgent piggyback trace: 1 queued non-urgent item + 1 urgent item -> flushes BOTH immediately
    // with only 1 cold write and 1 warm hit (zero urgent starvation!).
    val u1 = onEscalationArrive(t0, 10, 10, false);
    val u2 = onEscalationArrive(u1, 11, 20, true);

    // Naive un-coalesced sparse trace (mutated to always flush immediately across 350ms gaps):
    val n1 = onEscalationArrive(t0, 1, 10, true);
    val n2 = onEscalationArrive(n1, 2, 360, true);
    val n3 = onEscalationArrive(n2, 3, 710, true);
    val n4 = onEscalationArrive(n3, 4, 1060, true);

    init.expect(and {
      c1.pendingIds.size() == 1,
      c2.pendingIds.size() == 2,
      c3.pendingIds.size() == 0,
      c3.coldWrites == 1,
      c3.warmHits == 2,
      c4.keepalivePings == 1,
      c4.cacheExpiresAtMs == 780,
      c5.coldWrites == 1,
      c5.warmHits == 3,
      // Urgent piggyback: zero starvation + shared cold write
      u2.pendingIds.size() == 0,
      u2.coldWrites == 1,
      u2.warmHits == 1,
      // Naive sparse trace suffers 4 cold writes (TTL trap!)
      n4.coldWrites == 4,
      n4.warmHits == 0
    })
  }

  // Phase 5: Async non-blocking Frontier consultation overlapped with concurrent
  // local Metal waves + TTL coalescing + mid-flight epoch rollover Anti-LWW fencing.
  run asyncConsultOverlapAndStaleFenceTest = {
    val s0 = onLocalDistill(initSharedContext, 102);
    val t0 = initTtlCoalescer;
    // 1. First non-urgent escalation waits in TTL window; second urgent escalation
    //    flushes BOTH as 1 shared cold burst and spawns async Frontier at consultEpoch = s0.epoch.
    val t1 = onEscalationArrive(t0, 21, 100, false);
    val t2 = onEscalationArrive(t1, 22, 120, true);
    val consultEp = s0.epoch;

    // Path A: Local 4 peers finish concurrent waves with NO epoch rollover;
    // async Frontier reply settles as M2 advisory and is inherited by all 4 peers.
    val sSettled = onFrontierConsultAndWriteback(s0, consultEp, 301, false, false);
    val sInherited = onLocalPeerInheritFeedback(
      onLocalPeerInheritFeedback(
        onLocalPeerInheritFeedback(
          onLocalPeerInheritFeedback(sSettled, 301), 301), 301), 301);

    // Path B: Mid-flight AST drift advances epoch while async Frontier call is in flight;
    // safe Anti-LWW rejects stale reply (tier 0) with zero pollution of epoch + 1!
    val sRolled = onEpochAdvance(s0);
    val sStaleSafe = onFrontierConsultAndWriteback(sRolled, consultEp, 302, false, true);

    // Negative Mutant: dropping epoch fence lets stale async reply pollute epoch + 1!
    val sStaleMutant = onUnsafeMutantWriteback(sRolled, consultEp, 302, false, true);

    init.expect(and {
      t1.pendingIds.size() == 1,
      t2.pendingIds.size() == 0,
      t2.coldWrites == 1,
      t2.warmHits == 1,
      sSettled.advisoryFindings.contains(301),
      not(sSettled.m1Facts.contains(301)),
      sInherited.peerInheritedOps == 4,
      sInherited.frontierCalls == 1,
      invProtocolSafe(sInherited),
      // Mid-flight epoch rollover fencing:
      not(sStaleSafe.m1Facts.contains(302)),
      not(sStaleSafe.advisoryFindings.contains(302)),
      invProtocolSafe(sStaleSafe),
      // Negative mutant caught:
      not(invProtocolSafe(sStaleMutant)),
      sStaleMutant.staleWritebacksApplied == 1
    })
  }

  // 4. Phase 7: Deterministic Critical-Fact Grounding & Immutable Raw-Evidence Pull-Through
  //    Protocol + Negative Mutant (Lossy-Summary-Only Escalation Trap).
  type GroundedEscalationState = {
    requiredModules: Set[int],
    localSummaryModules: Set[int],
    rawSpansAttached: Set[int],
    cloudVisibleModules: Set[int],
    escalated: bool,
    defectsCaught: int
  }

  pure def defectsVisibleToCloud(mods: Set[int]): int = {
    val d1 = if (mods.contains(17) and mods.contains(29)) 1 else 0;
    val d2 = if (mods.contains(8) and mods.contains(31)) 1 else 0;
    d1 + d2
  }

  pure def invGroundedCloudSafety(g: GroundedEscalationState): bool =
    g.requiredModules.subseteq(g.cloudVisibleModules) and g.defectsCaught == 2

  pure def onGroundedVerifyAndEscalate(reqMods: Set[int], localMods: Set[int], rawCatalog: Set[int]): GroundedEscalationState = {
    val missing = reqMods.exclude(localMods);
    val pulled = missing.intersect(rawCatalog);
    val visible = localMods.union(pulled);
    {
      requiredModules: reqMods,
      localSummaryModules: localMods,
      rawSpansAttached: pulled,
      cloudVisibleModules: visible,
      escalated: missing.size() > 0,
      defectsCaught: defectsVisibleToCloud(visible)
    }
  }

  // Negative Mutant: escalates ONLY the lossy local summary without pulling immutable raw spans!
  pure def onUnsafeLossyOnlyEscalation(reqMods: Set[int], localMods: Set[int]): GroundedEscalationState = {
    {
      requiredModules: reqMods,
      localSummaryModules: localMods,
      rawSpansAttached: Set(),
      cloudVisibleModules: localMods,
      escalated: reqMods.exclude(localMods).size() > 0,
      defectsCaught: defectsVisibleToCloud(localMods)
    }
  }

  run groundedEscalationAndRawPullThroughTest = {
    val required = Set(8, 17, 29, 31);
    val rawCatalog = Set(8, 17, 29, 31);
    // Adversarial local omission: local summary drops mod-29 completely!
    val adversarialLossyLocal = Set(8, 17, 31);

    // Safe grounded escalation pulls verbatim mod-29 from immutable rawCatalog -> Cloud sees 4/4 modules and catches 2/2 defects!
    val safeRescued = onGroundedVerifyAndEscalate(required, adversarialLossyLocal, rawCatalog);

    // Negative Mutant 1: Lossy-summary-only escalation traps Cloud without mod-29 -> misses Defect 1 (defectsCaught == 1)!
    val mutantLossyTrap = onUnsafeLossyOnlyEscalation(required, adversarialLossyLocal);

    // Negative Mutant 2: Missing mod-29 from rawCatalog fails safety invariant (must fail closed in runtime)!
    val mutantMissingCatalog = onGroundedVerifyAndEscalate(required, adversarialLossyLocal, Set(8, 17, 31));

    init.expect(and {
      safeRescued.escalated,
      safeRescued.rawSpansAttached == Set(29),
      invGroundedCloudSafety(safeRescued),
      // Negative mutants caught:
      mutantLossyTrap.escalated,
      mutantLossyTrap.defectsCaught == 1,
      not(invGroundedCloudSafety(mutantLossyTrap)),
      not(invGroundedCloudSafety(mutantMissingCatalog))
    })
  }

  // 5. Phase 8: Mid-Flight Dynamic Compaction (Epoch 1 -> 2) Stale-Fence +
  //    6-Case Multi-Defect (incl. 3-hop {18, 34, 10}) Recall & Red-Herring Decoy
  //    False-Positive Control + Negative Mutants.
  type MultiDefectAuditState = {
    cloudVisibleModules: Set[int],
    flaggedDecoys: Set[int],
    defectsCaught: int,
    decoyFalsePositives: int
  }

  pure def multiDefectsVisible(mods: Set[int]): int = {
    val d1 = if (mods.contains(17) and mods.contains(29)) 1 else 0;
    val d2 = if (mods.contains(8) and mods.contains(31)) 1 else 0;
    val d3 = if (mods.contains(18) and mods.contains(34) and mods.contains(10)) 1 else 0;
    val d4 = if (mods.contains(6) and mods.contains(27)) 1 else 0;
    d1 + d2 + d3 + d4
  }

  pure def runMultiDefectAudit(
    reqMods: Set[int],
    localMods: Set[int],
    rawCatalog: Set[int],
    cleanDecoys: Set[int],
    pullRaw: bool,
    falseFlags: Set[int]
  ): MultiDefectAuditState = {
    val missing = reqMods.exclude(localMods);
    val pulled = if (pullRaw) missing.intersect(rawCatalog) else Set();
    val visible = localMods.union(pulled);
    val fpSet = falseFlags.intersect(cleanDecoys);
    {
      cloudVisibleModules: visible,
      flaggedDecoys: fpSet,
      defectsCaught: multiDefectsVisible(visible),
      decoyFalsePositives: fpSet.size()
    }
  }

  pure def invMultiDefectPrecisionRecallSafe(a: MultiDefectAuditState): bool =
    a.defectsCaught == 4 and a.decoyFalsePositives == 0

  run midFlightCompactionAndDecoyPrecisionTest = {
    // Part A: Mid-flight dynamic compaction between Wave 2 and Wave 3 (Epoch 1 -> 2)
    val sEp1 = onLocalDistill(initSharedContext, 108);
    val ep1 = sEp1.epoch;
    val sEp2 = onEpochAdvance(sEp1);
    val sStaleSafe = onFrontierConsultAndWriteback(sEp2, ep1, 401, false, true);
    val sStaleMutant = onUnsafeMutantWriteback(sEp2, ep1, 401, false, true);

    // Part B: 6-Case Audit (4 real defects incl. 3-hop {18, 34, 10} + 2 clean decoys {22, 25})
    val required = Set(6, 8, 10, 17, 18, 27, 29, 31, 34);
    val rawCatalog = Set(6, 8, 10, 17, 18, 22, 25, 27, 29, 31, 34);
    val cleanDecoys = Set(22, 25);
    // Adversarial omission: local compressor drops middle hop mod-34 from 3-hop defect D3!
    val lossyMissingHop34 = Set(6, 8, 10, 17, 18, 27, 29, 31);

    // Safe grounded audit: pulls verbatim mod-34 -> catches 4/4 defects and flags 0/2 decoys!
    val safeAudit = runMultiDefectAudit(required, lossyMissingHop34, rawCatalog, cleanDecoys, true, Set());

    // Negative Mutant 1: Lossy summary without raw pull misses 3-hop defect D3 (3/4)!
    val mutantMissed3Hop = runMultiDefectAudit(required, lossyMissingHop34, rawCatalog, cleanDecoys, false, Set());

    // Negative Mutant 2: Over-eager auditor catches 4/4 defects BUT falsely flags clean decoy mod-22 (FP=1/2)!
    val mutantDecoyFp = runMultiDefectAudit(required, lossyMissingHop34, rawCatalog, cleanDecoys, true, Set(22));

    init.expect(and {
      sEp2.epoch == ep1 + 1,
      not(sStaleSafe.m1Facts.contains(401)),
      not(sStaleSafe.advisoryFindings.contains(401)),
      invProtocolSafe(sStaleSafe),
      not(invProtocolSafe(sStaleMutant)),
      sStaleMutant.staleWritebacksApplied == 1,
      // Precision + Recall gate:
      invMultiDefectPrecisionRecallSafe(safeAudit),
      safeAudit.defectsCaught == 4,
      safeAudit.decoyFalsePositives == 0,
      // Negative mutants caught:
      mutantMissed3Hop.defectsCaught == 3,
      not(invMultiDefectPrecisionRecallSafe(mutantMissed3Hop)),
      mutantDecoyFp.defectsCaught == 4,
      mutantDecoyFp.decoyFalsePositives == 1,
      not(invMultiDefectPrecisionRecallSafe(mutantDecoyFp))
    })
  }

  // 6. Phase 9: Prefix-Stable Chronological Delta-Tail (`render_context`),
  //    Epoch-2 Supersession Accuracy, & Marlin Open-EDB Connected-Component
  //    Parallel Audit + 3 Negative Mutants (prepend breaks prefix, stale Ep1
  //    supersession leak, unmodeled runtime edge splits 3-hop defect).
  type DeltaTailState = {
    epoch: int,
    prefixIntact: bool,
    deltaCount: int,
    rStar: int,
    // Latest effective limit for mod-06 (Ep1 = 769, Ep2 override = 773)
    mod06EffectiveLimit: int,
    staleEp1Leaks: int
  }

  pure def initDeltaTail(rStar: int): DeltaTailState = {
    epoch: 1,
    prefixIntact: true,
    deltaCount: 0,
    rStar: rStar,
    mod06EffectiveLimit: 769,
    staleEp1Leaks: 0
  }

  // Safe chronological append-only update (or compact when deltaCount + 1 >= rStar).
  pure def applyDeltaTailOrCompact(s: DeltaTailState, newMod06Limit: int): DeltaTailState = {
    val nextCount = s.deltaCount + 1;
    if (nextCount < s.rStar) {
      {
        epoch: s.epoch,
        prefixIntact: s.prefixIntact,
        deltaCount: nextCount,
        rStar: s.rStar,
        mod06EffectiveLimit: newMod06Limit,
        staleEp1Leaks: 0
      }
    } else {
      {
        epoch: s.epoch + 1,
        prefixIntact: true,
        deltaCount: 0,
        rStar: s.rStar,
        mod06EffectiveLimit: newMod06Limit,
        staleEp1Leaks: 0
      }
    }
  }

  // Negative Mutant A: In-place mutation / prepend breaks dense-causal COW prefix invariance!
  pure def mutantPrependDelta(s: DeltaTailState, newMod06Limit: int): DeltaTailState = {
    epoch: s.epoch,
    prefixIntact: false,
    deltaCount: s.deltaCount + 1,
    rStar: s.rStar,
    mod06EffectiveLimit: newMod06Limit,
    staleEp1Leaks: 0
  }

  // Negative Mutant B: Reader ignores appended delta tail and returns stale Ep1 limit (769)!
  pure def mutantStaleEp1Reader(s: DeltaTailState): DeltaTailState = {
    epoch: s.epoch,
    prefixIntact: s.prefixIntact,
    deltaCount: s.deltaCount,
    rStar: s.rStar,
    mod06EffectiveLimit: 769,
    staleEp1Leaks: 1
  }

  pure def invDeltaTailSafe(s: DeltaTailState, expectedLimit: int): bool =
    s.prefixIntact and s.mod06EffectiveLimit == expectedLimit and s.staleEp1Leaks == 0

  // Component-partitioned recall: a defect is detected iff some single EDB component
  // contains ALL modules participating in that defect!
  pure def componentDefectsCaught(components: Set[Set[int]]): int = {
    val d1 = if (components.exists(c => c.contains(17) and c.contains(29))) 1 else 0;
    val d2 = if (components.exists(c => c.contains(8) and c.contains(31))) 1 else 0;
    val d3 = if (components.exists(c => c.contains(18) and c.contains(34) and c.contains(10))) 1 else 0;
    val d4 = if (components.exists(c => c.contains(6) and c.contains(27))) 1 else 0;
    d1 + d2 + d3 + d4
  }

  run deltaTailPrefixAndComponentPartitionTest = {
    // Part A: Chronological append-only delta tail (R* = 3) preserves prefix through delta 1 & 2,
    // obeys Epoch-2 supersession (773), and triggers compaction advancing epoch on delta 3!
    val d0 = initDeltaTail(3);
    val d1 = applyDeltaTailOrCompact(d0, 773);
    val d2 = applyDeltaTailOrCompact(d1, 773);
    val d3Compacted = applyDeltaTailOrCompact(d2, 773);

    val mPrepend = mutantPrependDelta(d0, 773);
    val mStale = mutantStaleEp1Reader(d1);

    // Part B: Dynamic EDB connected-component partitioning keeps 3-hop {10, 18, 34} intact
    // while isolating clean decoys {22}, {25} -> catches all 4/4 defects!
    val edbComponentsComplete = Set(
      Set(6, 27),
      Set(8, 31),
      Set(10, 18, 34),
      Set(17, 29),
      Set(22),
      Set(25)
    );
    // Negative Mutant C: Unmodeled runtime edge missing (34 -> 10) splits 3-hop chain into {18, 34} and {10}!
    val edbComponentsMissingEdge = Set(
      Set(6, 27),
      Set(8, 31),
      Set(18, 34),
      Set(10),
      Set(17, 29),
      Set(22),
      Set(25)
    );

    init.expect(and {
      // Safe delta-tail lifecycle (R* = 3):
      d1.epoch == 1,
      d1.deltaCount == 1,
      invDeltaTailSafe(d1, 773),
      d2.epoch == 1,
      d2.deltaCount == 2,
      invDeltaTailSafe(d2, 773),
      d3Compacted.epoch == 2,
      d3Compacted.deltaCount == 0,
      invDeltaTailSafe(d3Compacted, 773),
      // Negative Mutants A & B caught:
      not(invDeltaTailSafe(mPrepend, 773)),
      not(invDeltaTailSafe(mStale, 773)),
      // EDB component partitioning catches 4/4 when causal edges are in EDB,
      // and honestly drops to 3/4 when a hidden runtime edge is absent from EDB!
      componentDefectsCaught(edbComponentsComplete) == 4,
      componentDefectsCaught(edbComponentsMissingEdge) == 3
    })
  }

  // 7. Phase 10: Pipelined Non-Blocking Escalation + Consecutive Multi-Delta R*
  //    Lifecycle (D1 < R*, D2 < R*, D3 == R* Compact Fencing Pre-Compaction
  //    Pipelined Escalation) + Bounded Global-Coupling Fallback Rescuing Unmodeled
  //    Runtime Edges + 2 Negative Mutants (unfenced stale pipelined writeback,
  //    skipped fallback on suspect unmodeled boundary).
  type PipelinedEscalationState = {
    epoch: int,
    pendingDeltas: int,
    rStar: int,
    inFlightEscalationEpochs: Set[int],
    admittedM2Writebacks: int,
    stalePipelinedFenced: int,
    stalePipelinedCorrupted: int
  }

  pure def initPipelinedState(rStar: int): PipelinedEscalationState = {
    epoch: 1,
    pendingDeltas: 0,
    rStar: rStar,
    inFlightEscalationEpochs: Set(),
    admittedM2Writebacks: 0,
    stalePipelinedFenced: 0,
    stalePipelinedCorrupted: 0
  }

  pure def spawnPipelinedEscalation(s: PipelinedEscalationState): PipelinedEscalationState = {
    ...s,
    inFlightEscalationEpochs: s.inFlightEscalationEpochs.union(Set(s.epoch))
  }

  pure def appendDeltaOrCompactPipelined(s: PipelinedEscalationState): PipelinedEscalationState = {
    val nextCount = s.pendingDeltas + 1;
    if (nextCount < s.rStar) {
      { ...s, pendingDeltas: nextCount }
    } else {
      { ...s, epoch: s.epoch + 1, pendingDeltas: 0 }
    }
  }

  // Safe Anti-LWW drain: admits current-epoch escalations as M2 and fences stale pre-compaction ones!
  pure def drainPipelinedSafe(s: PipelinedEscalationState, escEpoch: int): PipelinedEscalationState =
    if (escEpoch == s.epoch) {
      {
        ...s,
        inFlightEscalationEpochs: s.inFlightEscalationEpochs.exclude(Set(escEpoch)),
        admittedM2Writebacks: s.admittedM2Writebacks + 1
      }
    } else {
      {
        ...s,
        inFlightEscalationEpochs: s.inFlightEscalationEpochs.exclude(Set(escEpoch)),
        stalePipelinedFenced: s.stalePipelinedFenced + 1
      }
    }

  // Negative Mutant A: Unfenced pipelined drain admits a pre-compaction escalation into post-compaction epoch!
  pure def drainPipelinedUnfencedMutant(s: PipelinedEscalationState, escEpoch: int): PipelinedEscalationState = {
    ...s,
    inFlightEscalationEpochs: s.inFlightEscalationEpochs.exclude(Set(escEpoch)),
    admittedM2Writebacks: s.admittedM2Writebacks + 1,
    stalePipelinedCorrupted: if (escEpoch != s.epoch) s.stalePipelinedCorrupted + 1 else s.stalePipelinedCorrupted
  }

  pure def invPipelinedSafe(s: PipelinedEscalationState): bool =
    s.stalePipelinedCorrupted == 0 and s.pendingDeltas < s.rStar

  // Bounded global-coupling fallback augments missing-edge EDB components with one compact boundary slice.
  pure def applyBoundedGlobalFallback(
    components: Set[Set[int]],
    triggerFallback: bool,
    boundarySlice: Set[int]
  ): Set[Set[int]] =
    if (triggerFallback) components.union(Set(boundarySlice)) else components

  run pipelinedEscalationAndGlobalFallbackTest = {
    // Part A: Multi-delta R*=3 chronological lifecycle overlapping in-flight pipelined escalations:
    // Ep1 spawns pipelined escalation -> Delta-1 (1<3, still Ep1) -> Delta-2 (2<3, still Ep1) ->
    // Delta-3 (3==R*, compacts Ep1 -> Ep2) -> Ep2 spawns fresh escalation -> drain fences Ep1, admits Ep2!
    val p0 = initPipelinedState(3);
    val p1 = spawnPipelinedEscalation(p0);
    val p2 = appendDeltaOrCompactPipelined(p1);
    val p3 = appendDeltaOrCompactPipelined(p2);
    val p4 = appendDeltaOrCompactPipelined(p3);
    val p5 = spawnPipelinedEscalation(p4);
    val pSafe1 = drainPipelinedSafe(p5, 1);
    val pSafe2 = drainPipelinedSafe(pSafe1, 2);
    val pMutant = drainPipelinedUnfencedMutant(p5, 1);

    // Part B: Missing-edge EDB splits 3-hop {18, 34, 10} -> component-only drops to 3/4,
    // while Marlin Scheme's bounded global-coupling fallback rescues recall to 4/4!
    val edbMissing = Set(Set(6, 27), Set(8, 31), Set(18, 34), Set(10), Set(17, 29), Set(22), Set(25));
    val boundarySlice = Set(10, 18, 34);
    val rescued = applyBoundedGlobalFallback(edbMissing, true, boundarySlice);
    val skippedMutant = applyBoundedGlobalFallback(edbMissing, false, boundarySlice);

    init.expect(and {
      p2.epoch == 1 and p2.pendingDeltas == 1,
      p3.epoch == 1 and p3.pendingDeltas == 2,
      p4.epoch == 2 and p4.pendingDeltas == 0,
      pSafe2.admittedM2Writebacks == 1,
      pSafe2.stalePipelinedFenced == 1,
      invPipelinedSafe(pSafe2),
      // Negative Mutant A caught: unfenced stale pipelined escalation corrupts epoch 2!
      not(invPipelinedSafe(pMutant)),
      pMutant.stalePipelinedCorrupted == 1,
      // Bounded global fallback rescues missing-edge recall 3/4 -> 4/4; skipped mutant stays at 3/4!
      componentDefectsCaught(edbMissing) == 3,
      componentDefectsCaught(rescued) == 4,
      componentDefectsCaught(skippedMutant) == 3
    })
  }
}

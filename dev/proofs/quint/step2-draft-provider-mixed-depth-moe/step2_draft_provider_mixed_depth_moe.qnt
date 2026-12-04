// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0071 Step 2 (Stage XXI-2): Stateful Adversarial Protocol Model for:
//   1. Pluggable DraftProvider precedence (Lineage -> External/MTP -> SelfSpecTopKTree)
//      and exact draft telemetry accounting (BUG E closure)
//   2. Coalesced Mixed-Depth T=1 <-> T=3 Wave with per-request Coda-only backup/restore,
//      RESUME_CORE1 packing, and fail-closed -1/-2 custody (BUG F closure)
//   3. Live MoE Strata Cache pinning, un-evictable pins, actor error-reply survival
//      (BUG G closure), and zero-leak dynamic-wind unwind.

module step2_draft_provider_mixed_depth_moe {
  pure val N_REQS: int = 3
  pure val MAX_TREE_NODES: int = 16
  pure val HOT_CAP: int = 4

  // Phase: "idle" | "t1_done" | "coda_restored" | "done" | "fault"
  var phase: str
  var mutatedSsm: bool
  var anyCommitted: bool
  var codaBufDirty: bool
  var lastRc: int                // 0=ok, -1=retryable, -2=fatal

  // Per-request state (0..N_REQS-1)
  var reqHard: int -> bool
  // Coda epoch: 0=pre_t, 1=post_t1, 2=post_t3, 99=corrupt
  var reqCodaEpoch: int -> int
  var reqUsedPass: int -> int    // 0=none, 1=T1, 3=T3

  // DraftProvider state
  var lastProvider: str          // "none" | "lineage" | "external" | "topk_tree" | "root_only"
  var lastTreeNodes: int
  var lastReportedDrafts: int

  // Live MoE Strata Cache & actor supervision state
  var moeHotCount: int
  var moePinnedCount: int
  var moeActorAlive: bool
  var moeEvictedPinned: bool

  action init = all {
    phase' = "idle",
    mutatedSsm' = false,
    anyCommitted' = false,
    codaBufDirty' = false,
    lastRc' = 0,
    reqHard' = Map(0 -> false, 1 -> false, 2 -> false),
    reqCodaEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    reqUsedPass' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    lastProvider' = "none",
    lastTreeNodes' = 1,
    lastReportedDrafts' = 0,
    moeHotCount' = 0,
    moePinnedCount' = 0,
    moeActorAlive' = true,
    moeEvictedPinned' = false,
  }

  // ── 1. Pluggable DraftProvider selection (exact draft count, closes BUG E) ─
  action actProposeDraft(linN: int, extN: int, treeN: int): bool = all {
    linN >= 1, linN <= MAX_TREE_NODES,
    extN >= 1, extN <= MAX_TREE_NODES,
    treeN >= 1, treeN <= MAX_TREE_NODES,
    if (linN > 1) all {
      lastProvider' = "lineage",
      lastTreeNodes' = linN,
      lastReportedDrafts' = linN - 1,
    } else if (extN > 1) all {
      lastProvider' = "external",
      lastTreeNodes' = extN,
      lastReportedDrafts' = extN - 1,
    } else if (treeN > 1) all {
      lastProvider' = "topk_tree",
      lastTreeNodes' = treeN,
      lastReportedDrafts' = treeN - 1,
    } else all {
      lastProvider' = "root_only",
      lastTreeNodes' = 1,
      lastReportedDrafts' = 0,
    },
    phase' = phase,
    mutatedSsm' = mutatedSsm,
    anyCommitted' = anyCommitted,
    codaBufDirty' = codaBufDirty,
    lastRc' = lastRc,
    reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch,
    reqUsedPass' = reqUsedPass,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // ── 2. Coalesced Mixed-Depth T=1 <-> T=3 Wave ──────────────────────────────
  action actRunT1Capture(h0: bool, h1: bool, h2: bool): bool = all {
    phase == "idle",
    phase' = "t1_done",
    mutatedSsm' = true,
    anyCommitted' = false,
    codaBufDirty' = true,
    lastRc' = 0,
    reqHard' = Map(0 -> h0, 1 -> h1, 2 -> h2),
    reqCodaEpoch' = Map(0 -> 1, 1 -> 1, 2 -> 1),
    reqUsedPass' = Map(0 -> 1, 1 -> 1, 2 -> 1),
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // Fast exit when ALL requests are easy (zero RESUME_CORE1 pass, advise coda buf idle!)
  action actFinishAllEasy = all {
    phase == "t1_done",
    not(reqHard.get(0)), not(reqHard.get(1)), not(reqHard.get(2)),
    phase' = "done",
    anyCommitted' = true,
    codaBufDirty' = false,
    lastRc' = 0,
    mutatedSsm' = mutatedSsm,
    reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch,
    reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // Restore pre-step Coda SSM STRICTLY for hard requests, advise backup buffer idle!
  action actRestoreHardCoda = all {
    phase == "t1_done",
    reqHard.get(0) or reqHard.get(1) or reqHard.get(2),
    phase' = "coda_restored",
    codaBufDirty' = false,
    reqCodaEpoch' = Map(
      0 -> (if (reqHard.get(0)) 0 else reqCodaEpoch.get(0)),
      1 -> (if (reqHard.get(1)) 0 else reqCodaEpoch.get(1)),
      2 -> (if (reqHard.get(2)) 0 else reqCodaEpoch.get(2))
    ),
    mutatedSsm' = mutatedSsm,
    anyCommitted' = anyCommitted,
    lastRc' = lastRc,
    reqHard' = reqHard,
    reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // Execute ONE coalesced RESUME_CORE1 pass STRICTLY over hard requests.
  action actResumeCore1Hard = all {
    phase == "coda_restored",
    phase' = "done",
    anyCommitted' = true,
    lastRc' = 0,
    reqCodaEpoch' = Map(
      0 -> (if (reqHard.get(0)) (if (reqCodaEpoch.get(0) == 0) 2 else 99) else reqCodaEpoch.get(0)),
      1 -> (if (reqHard.get(1)) (if (reqCodaEpoch.get(1) == 0) 2 else 99) else reqCodaEpoch.get(1)),
      2 -> (if (reqHard.get(2)) (if (reqCodaEpoch.get(2) == 0) 2 else 99) else reqCodaEpoch.get(2))
    ),
    reqUsedPass' = Map(
      0 -> (if (reqHard.get(0)) 3 else 1),
      1 -> (if (reqHard.get(1)) 3 else 1),
      2 -> (if (reqHard.get(2)) 3 else 1)
    ),
    mutatedSsm' = mutatedSsm,
    codaBufDirty' = codaBufDirty,
    reqHard' = reqHard,
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // Pre-mutation failure -> safe retryable -1
  action actFailPreMutation = all {
    phase == "idle",
    not(mutatedSsm),
    phase' = "fault",
    codaBufDirty' = false,
    lastRc' = -1,
    mutatedSsm' = false,
    anyCommitted' = false,
    reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch,
    reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // Post-mutation failure -> MUST advise coda buf idle AND return fatal -2 (closes BUG F)
  action actFailPostMutation = all {
    phase == "t1_done" or phase == "coda_restored",
    mutatedSsm,
    phase' = "fault",
    codaBufDirty' = false,
    lastRc' = -2,
    mutatedSsm' = mutatedSsm,
    anyCommitted' = anyCommitted,
    reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch,
    reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  action actResetWave = all {
    phase == "done" or phase == "fault",
    phase' = "idle",
    mutatedSsm' = false,
    anyCommitted' = false,
    codaBufDirty' = false,
    lastRc' = 0,
    reqHard' = Map(0 -> false, 1 -> false, 2 -> false),
    reqCodaEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    reqUsedPass' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    lastProvider' = lastProvider,
    lastTreeNodes' = lastTreeNodes,
    lastReportedDrafts' = lastReportedDrafts,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
  }

  // ── 3. Live MoE Strata Cache pin / evict / actor error-reply (BUG G) ───────
  action actMoePin(k: int): bool = all {
    k >= 1, k <= HOT_CAP,
    moePinnedCount + k <= HOT_CAP,
    moePinnedCount' = moePinnedCount + k,
    moeHotCount' = if (moeHotCount + k <= HOT_CAP) moeHotCount + k else HOT_CAP,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
    phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
    codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
  }

  action actMoeUnpinAll = all {
    moePinnedCount > 0,
    moePinnedCount' = 0,
    moeHotCount' = moeHotCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = moeEvictedPinned,
    phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
    codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
  }

  action actMoeReclaimUnpinned = all {
    moeHotCount > moePinnedCount,
    moeHotCount' = moePinnedCount,
    moePinnedCount' = moePinnedCount,
    moeActorAlive' = moeActorAlive,
    moeEvictedPinned' = false,
    phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
    codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
  }

  // Actor handles invalid message with with-catch error reply and STAYS alive (closes BUG G).
  action actMoeActorBadCall = all {
    moeActorAlive,
    moeActorAlive' = true,
    moeHotCount' = moeHotCount,
    moePinnedCount' = moePinnedCount,
    moeEvictedPinned' = moeEvictedPinned,
    phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
    codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
    reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
    lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
  }

  action step = any {
    nondet l = Set(1, 4).oneOf()
    nondet e = Set(1, 5).oneOf()
    nondet t = Set(1, 7).oneOf()
    actProposeDraft(l, e, t),
    nondet h0 = Bool.oneOf()
    nondet h1 = Bool.oneOf()
    nondet h2 = Bool.oneOf()
    actRunT1Capture(h0, h1, h2),
    actFinishAllEasy,
    actRestoreHardCoda,
    actResumeCore1Hard,
    actFailPreMutation,
    actFailPostMutation,
    actResetWave,
    nondet k = Set(1, 2).oneOf()
    actMoePin(k),
    actMoeUnpinAll,
    actMoeReclaimUnpinned,
    actMoeActorBadCall,
  }

  // ── Safety Invariants ──────────────────────────────────────────────────────
  val invExactDraftAccounting: bool =
    lastTreeNodes >= 1 and lastTreeNodes <= MAX_TREE_NODES and
    lastReportedDrafts == lastTreeNodes - 1 and
    (lastProvider == "root_only" implies lastReportedDrafts == 0)

  val invMixedDepthCodaExact: bool =
    (phase == "done") implies (
      Set(0, 1, 2).forall(r =>
        if (reqHard.get(r)) (reqCodaEpoch.get(r) == 2 and reqUsedPass.get(r) == 3)
        else                (reqCodaEpoch.get(r) == 1 and reqUsedPass.get(r) == 1)
      )
    )

  val invNoCodaCorruption: bool =
    Set(0, 1, 2).forall(r => reqCodaEpoch.get(r) != 99)

  val invCodaBufCleanedAtExit: bool =
    (phase == "done" or phase == "fault" or phase == "idle") implies not(codaBufDirty)

  val invFailClosedCustody: bool =
    ((phase == "fault" and (mutatedSsm or anyCommitted)) implies lastRc == -2) and
    ((lastRc == -1) implies (not(mutatedSsm) and not(anyCommitted)))

  val invMoeStrataBoundedAndSafe: bool =
    moePinnedCount >= 0 and
    moeHotCount >= moePinnedCount and
    moeHotCount <= HOT_CAP and
    not(moeEvictedPinned) and
    moeActorAlive

  val invAll: bool = and {
    invExactDraftAccounting,
    invMixedDepthCodaExact,
    invNoCodaCorruption,
    invCodaBufCleanedAtExit,
    invFailClosedCustody,
    invMoeStrataBoundedAndSafe,
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unbounded Inductive Verification (`Apalache SMT` + 1M-step `quint run`) for
// Theorems 103-105:
//   - Ordered Contiguous DOM Control-Group Preservation (zero mid-group clipping)
//   - Blind Declarative Clause Completeness & Strict Zero oopp_comp=1 Org Budget
//   - Closed-World Observed-UI Inventory & Comparative Dual-View Abstention Soundness

module dom_control_inventory_spec {

  val CTRL_UNIVERSE: Set[int] = Set(1, 2, 3, 4, 5, 6)
  val ENT_UNIVERSE: Set[int] = Set(10, 11, 12)
  val OOPP_LIMIT: int = 1280

  // --------------------------------------------------------------------------
  // State Variables
  // --------------------------------------------------------------------------

  // Theorem 103: Matched DOM control group and projected sibling controls
  var groupControls: Set[int]
  var projectedControls: Set[int]
  var groupMatched: bool

  // Theorem 104: Blind declarative stream + Org-framed ingest & reader budgets
  var evidenceEntities: Set[int]
  var extractedEntities: Set[int]
  var fillerSessions: int
  var ingestHasOrg: bool
  var readerHasOrg: bool
  var ingestSectionToks: int
  var readerSectionToks: int
  var serverOoppCompCount: int

  // Theorem 105: Closed-world observed UI inventories (single + comparative pair)
  var invA: Set[int]
  var invB: Set[int]
  var lastQueryCtrl: int
  var lastAbstained: bool
  var lastCompExtraEmpty: bool

  // Reachability witnesses for 5 adversarial corners
  var sawFullGroupPreserved: bool
  var sawFiller128kStress: bool
  var sawClosedWorldAbstain: bool
  var sawComparativeNoExtra: bool
  var sawComparativeFoundExtra: bool

  // --------------------------------------------------------------------------
  // Pure Helpers
  // --------------------------------------------------------------------------

  pure def triggersOopp(hasOrg: bool, toks: int): bool =
    (not(hasOrg) and toks > OOPP_LIMIT) or (toks > OOPP_LIMIT)

  // --------------------------------------------------------------------------
  // Initialization
  // --------------------------------------------------------------------------

  action init = all {
    groupControls' = Set(1, 2, 3),
    projectedControls' = Set(1, 2, 3),
    groupMatched' = true,
    evidenceEntities' = Set(10),
    extractedEntities' = Set(10),
    fillerSessions' = 0,
    ingestHasOrg' = true,
    readerHasOrg' = true,
    ingestSectionToks' = 420,
    readerSectionToks' = 780,
    serverOoppCompCount' = 0,
    invA' = Set(1, 2, 3),
    invB' = Set(1, 2, 3),
    lastQueryCtrl' = 1,
    lastAbstained' = false,
    lastCompExtraEmpty' = true,
    sawFullGroupPreserved' = false,
    sawFiller128kStress' = false,
    sawClosedWorldAbstain' = false,
    sawComparativeNoExtra' = false,
    sawComparativeFoundExtra' = false,
  }

  // --------------------------------------------------------------------------
  // Transitions
  // --------------------------------------------------------------------------

  // Action 1: Match a DOM container (toolbar/combobox/dialog) and project ALL
  // contiguous sibling controls without mid-group clipping (Theorem 103).
  action projectMatchedDomGroup = {
    nondet added = CTRL_UNIVERSE.oneOf()
    val nextGroup = groupControls.union(Set(added))
    all {
      groupControls' = nextGroup,
      projectedControls' = nextGroup,
      groupMatched' = true,
      evidenceEntities' = evidenceEntities,
      extractedEntities' = extractedEntities,
      fillerSessions' = fillerSessions,
      ingestHasOrg' = true,
      readerHasOrg' = true,
      ingestSectionToks' = 480,
      readerSectionToks' = 960,
      serverOoppCompCount' = serverOoppCompCount,
      invA' = nextGroup,
      invB' = invB,
      lastQueryCtrl' = lastQueryCtrl,
      lastAbstained' = not(nextGroup.contains(lastQueryCtrl)),
      lastCompExtraEmpty' = (nextGroup.exclude(invB) == Set()),
      sawFullGroupPreserved' = true,
      sawFiller128kStress' = sawFiller128kStress,
      sawClosedWorldAbstain' = sawClosedWorldAbstain,
      sawComparativeNoExtra' = sawComparativeNoExtra,
      sawComparativeFoundExtra' = sawComparativeFoundExtra,
    }
  }

  // Action 2: Blindly ingest an evidence declarative turn + heavy filler128k batch
  // under Org-framed ingest & reader budgets strictly <= OOPP_LIMIT (Theorem 104).
  action blindIngestWithFillerStress = {
    nondet ent = ENT_UNIVERSE.oneOf()
    val nextEv = evidenceEntities.union(Set(ent))
    val nextExt = extractedEntities.union(Set(ent))
    val nextFiller = if (fillerSessions + 20 <= 120) fillerSessions + 20 else 120
    val ingTok = 640
    val rdrTok = 1120
    val compDelta =
      (if (triggersOopp(true, ingTok)) 1 else 0) +
      (if (triggersOopp(true, rdrTok)) 1 else 0)
    all {
      groupControls' = groupControls,
      projectedControls' = projectedControls,
      groupMatched' = groupMatched,
      evidenceEntities' = nextEv,
      extractedEntities' = nextExt,
      fillerSessions' = nextFiller,
      ingestHasOrg' = true,
      readerHasOrg' = true,
      ingestSectionToks' = ingTok,
      readerSectionToks' = rdrTok,
      serverOoppCompCount' = serverOoppCompCount + compDelta,
      invA' = invA,
      invB' = invB,
      lastQueryCtrl' = lastQueryCtrl,
      lastAbstained' = lastAbstained,
      lastCompExtraEmpty' = lastCompExtraEmpty,
      sawFullGroupPreserved' = sawFullGroupPreserved,
      sawFiller128kStress' = ((nextFiller >= 60) or sawFiller128kStress),
      sawClosedWorldAbstain' = sawClosedWorldAbstain,
      sawComparativeNoExtra' = sawComparativeNoExtra,
      sawComparativeFoundExtra' = sawComparativeFoundExtra,
    }
  }

  // Action 3: Closed-world observed-UI inventory query (Theorem 105a).
  // Abstains iff queried control is absent from invA.
  action queryClosedWorldInventory = {
    nondet q = CTRL_UNIVERSE.oneOf()
    val absent = not(invA.contains(q))
    all {
      groupControls' = groupControls,
      projectedControls' = projectedControls,
      groupMatched' = groupMatched,
      evidenceEntities' = evidenceEntities,
      extractedEntities' = extractedEntities,
      fillerSessions' = fillerSessions,
      ingestHasOrg' = true,
      readerHasOrg' = true,
      ingestSectionToks' = ingestSectionToks,
      readerSectionToks' = readerSectionToks,
      serverOoppCompCount' = serverOoppCompCount,
      invA' = invA,
      invB' = invB,
      lastQueryCtrl' = q,
      lastAbstained' = absent,
      lastCompExtraEmpty' = lastCompExtraEmpty,
      sawFullGroupPreserved' = sawFullGroupPreserved,
      sawFiller128kStress' = sawFiller128kStress,
      sawClosedWorldAbstain' = (absent or sawClosedWorldAbstain),
      sawComparativeNoExtra' = sawComparativeNoExtra,
      sawComparativeFoundExtra' = sawComparativeFoundExtra,
    }
  }

  // Action 4: Comparative dual-view check `invA \ invB` (Theorem 105b).
  action compareDualFormInventories = {
    nondet nextB = CTRL_UNIVERSE.powerset().oneOf()
    val diffEmpty = (invA.exclude(nextB) == Set())
    all {
      groupControls' = groupControls,
      projectedControls' = projectedControls,
      groupMatched' = groupMatched,
      evidenceEntities' = evidenceEntities,
      extractedEntities' = extractedEntities,
      fillerSessions' = fillerSessions,
      ingestHasOrg' = true,
      readerHasOrg' = true,
      ingestSectionToks' = ingestSectionToks,
      readerSectionToks' = readerSectionToks,
      serverOoppCompCount' = serverOoppCompCount,
      invA' = invA,
      invB' = nextB,
      lastQueryCtrl' = lastQueryCtrl,
      lastAbstained' = lastAbstained,
      lastCompExtraEmpty' = diffEmpty,
      sawFullGroupPreserved' = sawFullGroupPreserved,
      sawFiller128kStress' = sawFiller128kStress,
      sawClosedWorldAbstain' = sawClosedWorldAbstain,
      sawComparativeNoExtra' = (diffEmpty or sawComparativeNoExtra),
      sawComparativeFoundExtra' = ((not(diffEmpty)) or sawComparativeFoundExtra),
    }
  }

  action step = any {
    projectMatchedDomGroup,
    blindIngestWithFillerStress,
    queryClosedWorldInventory,
    compareDualFormInventories,
  }

  // --------------------------------------------------------------------------
  // Safety Invariants (Theorems 103-105)
  // --------------------------------------------------------------------------

  val inv_103_zero_mid_group_clipping: bool =
    groupMatched implies groupControls.subseteq(projectedControls)

  val inv_104a_blind_agg_complete: bool =
    evidenceEntities.subseteq(extractedEntities)

  val inv_104b_strict_zero_oopp_comp: bool =
    ingestHasOrg and readerHasOrg and
    ingestSectionToks <= OOPP_LIMIT and
    readerSectionToks <= OOPP_LIMIT and
    serverOoppCompCount == 0

  val inv_105a_closed_world_abstention_sound: bool =
    lastAbstained == not(invA.contains(lastQueryCtrl))

  val inv_105b_comparative_dual_view_sound: bool =
    lastCompExtraEmpty == invA.subseteq(invB)

  val safetyInv: bool =
    inv_103_zero_mid_group_clipping and
    inv_104a_blind_agg_complete and
    inv_104b_strict_zero_oopp_comp and
    inv_105a_closed_world_abstention_sound and
    inv_105b_comparative_dual_view_sound

  // --------------------------------------------------------------------------
  // Inductive Invariant for Apalache Unbounded SMT
  // --------------------------------------------------------------------------

  val inductiveInv: bool = and {
    groupControls.in(CTRL_UNIVERSE.powerset()),
    projectedControls.in(CTRL_UNIVERSE.powerset()),
    groupMatched.in(Set(true, false)),
    evidenceEntities.in(ENT_UNIVERSE.powerset()),
    extractedEntities.in(ENT_UNIVERSE.powerset()),
    fillerSessions.in(0.to(120)),
    ingestHasOrg.in(Set(true)),
    readerHasOrg.in(Set(true)),
    ingestSectionToks.in(0.to(OOPP_LIMIT)),
    readerSectionToks.in(0.to(OOPP_LIMIT)),
    serverOoppCompCount == 0,
    invA.in(CTRL_UNIVERSE.powerset()),
    invB.in(CTRL_UNIVERSE.powerset()),
    lastQueryCtrl.in(CTRL_UNIVERSE),
    lastAbstained.in(Set(true, false)),
    lastCompExtraEmpty.in(Set(true, false)),
    sawFullGroupPreserved.in(Set(true, false)),
    sawFiller128kStress.in(Set(true, false)),
    sawClosedWorldAbstain.in(Set(true, false)),
    sawComparativeNoExtra.in(Set(true, false)),
    sawComparativeFoundExtra.in(Set(true, false)),
    invA == groupControls,
    safetyInv,
  }

  // Adversarial corner reachability witnesses (negated for quint run --invariant)
  val corner1_not_full_group: bool = not(sawFullGroupPreserved)
  val corner2_not_filler128k: bool = not(sawFiller128kStress)
  val corner3_not_abstain: bool = not(sawClosedWorldAbstain)
  val corner4_not_comp_empty: bool = not(sawComparativeNoExtra)
  val corner5_not_comp_extra: bool = not(sawComparativeFoundExtra)
}

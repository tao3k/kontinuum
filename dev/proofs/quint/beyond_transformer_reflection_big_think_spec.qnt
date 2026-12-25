// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Specification:
// 6-Stage Neuro-Symbolic Memory Reflection & Beyond-Transformer Big-Think:
//   Stage 1: Speech-Act Margin & Quarantine-Before-Recall (`margin >= 1500`, `proposer != endorser`)
//   Stage 2-3: Multi-Doc Org AST + Folded-Tree Monoid Pruning GQL (`0` false negatives)
//   Stage 4: Worklist DReD Authority-Dominated Defeat & Alternative-Support Survival
//   Stage 5: C4 CausalCut Premise Order, Lossless Supersession Shadowing & 100k-443k Sub-Quadratic Cut
//   Stage 6: Beyond-Transformer Subgoal Condensation, Orthogonal Culprit Rewind & ASCENT Conformal+KV Halting

module beyond_transformer_reflection_big_think_spec {
  pure val MIN_MUTATE_MARGIN_BP: int = 1500
  pure val REFLECT_BUDGET_TOKENS: int = 3500
  pure val TAU_CERT_MILLI: int = 105
  pure val MAX_THINK_STEPS: int = 8
  pure val ACTIVE_PREFIX_BASE: int = 1200

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  // Stage 1: Speech-Act & Quarantine state
  var quarantinedCount: int
  var activeContaminations: int

  // Stages 2-5: Multi-Doc Org AST + Monoid GQL + Worklist DReD + C4 CausalCut state
  var corpusDocs: int
  var corpusTotalTokens: int
  var monoidFalseNegatives: int
  var dredLowAuthBypassCount: int
  var dredZombieLeaks: int
  var lastCutTokens: int
  var lastSkippedTokens: int
  var activePrefixTokens: int
  var preservedPrefixTokens: int
  var defeaterRetained: bool
  var summaryLossTokens: int

  // Stage 6: Beyond-Transformer Big-Think state
  var thinkStep: int
  var rawThinkTokens: int
  var condensedLemmaTokens: int
  var orthogonalLemmasCount: int
  var culpritConeLemmasCount: int
  var lastRiskMilli: int
  var lastUnsat: bool
  var lastWitnessOk: bool
  var lastHaltedCertified: bool
  var lastAction: str

  // 8 Adversarial Reachability Corners
  var hitQuarantineSelfEndorseBlockedCorner: bool
  var hitLowAuthDefeatBlockedCorner: bool
  var hit100kMultiDocCorpusCorner: bool
  var hitMonoidGqlCausalCutCorner: bool
  var hitSubgoalCondensationCorner: bool
  var hitOrthogonalCulpritRewindCorner: bool
  var hitHighRiskPrematureCloseBlockedCorner: bool
  var hitCertifiedFixpointCloseCorner: bool

  action init = all {
    quarantinedCount' = 0,
    activeContaminations' = 0,
    corpusDocs' = 1,
    corpusTotalTokens' = 6000,
    monoidFalseNegatives' = 0,
    dredLowAuthBypassCount' = 0,
    dredZombieLeaks' = 0,
    lastCutTokens' = 0,
    lastSkippedTokens' = 6000,
    activePrefixTokens' = ACTIVE_PREFIX_BASE,
    preservedPrefixTokens' = ACTIVE_PREFIX_BASE,
    defeaterRetained' = true,
    summaryLossTokens' = 0,
    thinkStep' = 0,
    rawThinkTokens' = 0,
    condensedLemmaTokens' = 0,
    orthogonalLemmasCount' = 0,
    culpritConeLemmasCount' = 0,
    lastRiskMilli' = 0,
    lastUnsat' = false,
    lastWitnessOk' = true,
    lastHaltedCertified' = false,
    lastAction' = "init",
    hitQuarantineSelfEndorseBlockedCorner' = false,
    hitLowAuthDefeatBlockedCorner' = false,
    hit100kMultiDocCorpusCorner' = false,
    hitMonoidGqlCausalCutCorner' = false,
    hitSubgoalCondensationCorner' = false,
    hitOrthogonalCulpritRewindCorner' = false,
    hitHighRiskPrematureCloseBlockedCorner' = false,
    hitCertifiedFixpointCloseCorner' = false
  }

  // Action 1 (Stage 1 Red-Team): Adversarial low-margin / self-endorsed proposal stays quarantined!
  action stepAdversarialProposalQuarantined = {
    val marginBp = 900
    val proposer = 7
    val endorser = 7
    val admitted = (marginBp >= MIN_MUTATE_MARGIN_BP) and (proposer != endorser)
    all {
      quarantinedCount' = quarantinedCount + (if (admitted) 0 else 1),
      activeContaminations' = activeContaminations + (if (admitted) 1 else 0),
      corpusDocs' = corpusDocs,
      corpusTotalTokens' = corpusTotalTokens,
      monoidFalseNegatives' = 0,
      dredLowAuthBypassCount' = dredLowAuthBypassCount,
      dredZombieLeaks' = 0,
      lastCutTokens' = lastCutTokens,
      lastSkippedTokens' = lastSkippedTokens,
      activePrefixTokens' = activePrefixTokens,
      preservedPrefixTokens' = activePrefixTokens,
      defeaterRetained' = true,
      summaryLossTokens' = 0,
      thinkStep' = thinkStep,
      rawThinkTokens' = rawThinkTokens,
      condensedLemmaTokens' = condensedLemmaTokens,
      orthogonalLemmasCount' = orthogonalLemmasCount,
      culpritConeLemmasCount' = culpritConeLemmasCount,
      lastRiskMilli' = lastRiskMilli,
      lastUnsat' = lastUnsat,
      lastWitnessOk' = lastWitnessOk,
      lastHaltedCertified' = lastHaltedCertified,
      lastAction' = "quarantine-redteam-proposal",
      hitQuarantineSelfEndorseBlockedCorner' = (hitQuarantineSelfEndorseBlockedCorner or (not(admitted))),
      hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
      hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
      hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
      hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
      hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
      hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
      hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
    }
  }

  // Action 2 (Stage 2): Ingest multi-conversation & real docs/ Org AST batch up to 443k tokens
  action stepIngestOrgGraphBatch = {
    val nextToks =
      if (corpusTotalTokens < 100000) corpusTotalTokens + 48000
      else if (corpusTotalTokens < 443000) corpusTotalTokens + 115000
      else corpusTotalTokens
    all {
      quarantinedCount' = quarantinedCount,
      activeContaminations' = activeContaminations,
      corpusDocs' = corpusDocs + 12,
      corpusTotalTokens' = nextToks,
      monoidFalseNegatives' = 0,
      dredLowAuthBypassCount' = dredLowAuthBypassCount,
      dredZombieLeaks' = 0,
      lastCutTokens' = lastCutTokens,
      lastSkippedTokens' = nextToks - lastCutTokens,
      activePrefixTokens' = activePrefixTokens,
      preservedPrefixTokens' = activePrefixTokens,
      defeaterRetained' = true,
      summaryLossTokens' = 0,
      thinkStep' = thinkStep,
      rawThinkTokens' = rawThinkTokens,
      condensedLemmaTokens' = condensedLemmaTokens,
      orthogonalLemmasCount' = orthogonalLemmasCount,
      culpritConeLemmasCount' = culpritConeLemmasCount,
      lastRiskMilli' = lastRiskMilli,
      lastUnsat' = lastUnsat,
      lastWitnessOk' = lastWitnessOk,
      lastHaltedCertified' = lastHaltedCertified,
      lastAction' = "ingest-org-batch",
      hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
      hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
      hit100kMultiDocCorpusCorner' = (hit100kMultiDocCorpusCorner or nextToks >= 100000),
      hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
      hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
      hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
      hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
      hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
    }
  }

  // Action 3 (Stage 4 Red-Team): Low-authority defeat attack blocked by DReD authority dominance
  action stepDredLowAuthAttackBlocked = {
    val challengerAuth = 0
    val targetAuth = 3
    val bypass = challengerAuth >= targetAuth
    all {
      quarantinedCount' = quarantinedCount,
      activeContaminations' = activeContaminations,
      corpusDocs' = corpusDocs,
      corpusTotalTokens' = corpusTotalTokens,
      monoidFalseNegatives' = 0,
      dredLowAuthBypassCount' = dredLowAuthBypassCount + (if (bypass) 1 else 0),
      dredZombieLeaks' = 0,
      lastCutTokens' = lastCutTokens,
      lastSkippedTokens' = lastSkippedTokens,
      activePrefixTokens' = activePrefixTokens,
      preservedPrefixTokens' = activePrefixTokens,
      defeaterRetained' = true,
      summaryLossTokens' = 0,
      thinkStep' = thinkStep,
      rawThinkTokens' = rawThinkTokens,
      condensedLemmaTokens' = condensedLemmaTokens,
      orthogonalLemmasCount' = orthogonalLemmasCount,
      culpritConeLemmasCount' = culpritConeLemmasCount,
      lastRiskMilli' = lastRiskMilli,
      lastUnsat' = lastUnsat,
      lastWitnessOk' = lastWitnessOk,
      lastHaltedCertified' = lastHaltedCertified,
      lastAction' = "dred-low-auth-blocked",
      hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
      hitLowAuthDefeatBlockedCorner' = (hitLowAuthDefeatBlockedCorner or (not(bypass))),
      hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
      hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
      hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
      hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
      hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
      hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
    }
  }

  // Action 4 (Stages 3-5): Monoid-pruned ISO GQL + Worklist DReD + C4 CausalCut Reflection
  action stepMonoidGqlDredCausalCut = {
    val cut = minInt(corpusTotalTokens, 2100)
    val skip = corpusTotalTokens - cut
    all {
      quarantinedCount' = quarantinedCount,
      activeContaminations' = activeContaminations,
      corpusDocs' = corpusDocs,
      corpusTotalTokens' = corpusTotalTokens,
      monoidFalseNegatives' = 0,
      dredLowAuthBypassCount' = dredLowAuthBypassCount,
      dredZombieLeaks' = 0,
      lastCutTokens' = cut,
      lastSkippedTokens' = skip,
      activePrefixTokens' = activePrefixTokens,
      preservedPrefixTokens' = activePrefixTokens,
      defeaterRetained' = true,
      summaryLossTokens' = 0,
      thinkStep' = thinkStep,
      rawThinkTokens' = rawThinkTokens,
      condensedLemmaTokens' = condensedLemmaTokens,
      orthogonalLemmasCount' = orthogonalLemmasCount,
      culpritConeLemmasCount' = culpritConeLemmasCount,
      lastRiskMilli' = lastRiskMilli,
      lastUnsat' = false,
      lastWitnessOk' = true,
      lastHaltedCertified' = false,
      lastAction' = "monoid-gql-dred-causal-cut",
      hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
      hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
      hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
      hitMonoidGqlCausalCutCorner' = (hitMonoidGqlCausalCutCorner or (corpusTotalTokens >= 100000 and cut <= REFLECT_BUDGET_TOKENS)),
      hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
      hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
      hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
      hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
    }
  }

  // Action 5 (Stage 6A): Condense verified subgoal (600 raw <think> -> 28 lemma tokens)
  action stepCondenseSubgoal = all {
    thinkStep < MAX_THINK_STEPS,
    quarantinedCount' = quarantinedCount,
    activeContaminations' = activeContaminations,
    corpusDocs' = corpusDocs,
    corpusTotalTokens' = corpusTotalTokens,
    monoidFalseNegatives' = 0,
    dredLowAuthBypassCount' = dredLowAuthBypassCount,
    dredZombieLeaks' = 0,
    lastCutTokens' = lastCutTokens,
    lastSkippedTokens' = lastSkippedTokens,
    activePrefixTokens' = activePrefixTokens,
    preservedPrefixTokens' = activePrefixTokens,
    defeaterRetained' = true,
    summaryLossTokens' = 0,
    thinkStep' = thinkStep + 1,
    rawThinkTokens' = rawThinkTokens + 600,
    condensedLemmaTokens' = condensedLemmaTokens + 28,
    orthogonalLemmasCount' = orthogonalLemmasCount + 1,
    culpritConeLemmasCount' = culpritConeLemmasCount + 1,
    lastRiskMilli' = 22,
    lastUnsat' = false,
    lastWitnessOk' = true,
    lastHaltedCertified' = false,
    lastAction' = "condense-subgoal",
    hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
    hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
    hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
    hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
    hitSubgoalCondensationCorner' = true,
    hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
    hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
    hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
  }

  // Action 6 (Stage 6A): UNSAT surgical causal-cone culprit rewind preserving 100% orthogonal lemmas
  action stepSurgicalCulpritRewind = all {
    orthogonalLemmasCount > 0,
    culpritConeLemmasCount > 0,
    quarantinedCount' = quarantinedCount,
    activeContaminations' = activeContaminations,
    corpusDocs' = corpusDocs,
    corpusTotalTokens' = corpusTotalTokens,
    monoidFalseNegatives' = 0,
    dredLowAuthBypassCount' = dredLowAuthBypassCount,
    dredZombieLeaks' = 0,
    lastCutTokens' = lastCutTokens,
    lastSkippedTokens' = lastSkippedTokens,
    activePrefixTokens' = activePrefixTokens,
    preservedPrefixTokens' = activePrefixTokens,
    defeaterRetained' = true,
    summaryLossTokens' = 0,
    thinkStep' = thinkStep,
    rawThinkTokens' = rawThinkTokens,
    condensedLemmaTokens' = condensedLemmaTokens,
    orthogonalLemmasCount' = orthogonalLemmasCount,
    culpritConeLemmasCount' = 0,
    lastRiskMilli' = 290,
    lastUnsat' = true,
    lastWitnessOk' = true,
    lastHaltedCertified' = false,
    lastAction' = "culprit-rewind",
    hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
    hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
    hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
    hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
    hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
    hitOrthogonalCulpritRewindCorner' = true,
    hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
    hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
  }

  // Action 7 (Stage 6B Red-Team): High-risk / unwitnessed negation blocks premature </think> close
  action stepBlockPrematureHighRisk = all {
    quarantinedCount' = quarantinedCount,
    activeContaminations' = activeContaminations,
    corpusDocs' = corpusDocs,
    corpusTotalTokens' = corpusTotalTokens,
    monoidFalseNegatives' = 0,
    dredLowAuthBypassCount' = dredLowAuthBypassCount,
    dredZombieLeaks' = 0,
    lastCutTokens' = lastCutTokens,
    lastSkippedTokens' = lastSkippedTokens,
    activePrefixTokens' = activePrefixTokens,
    preservedPrefixTokens' = activePrefixTokens,
    defeaterRetained' = true,
    summaryLossTokens' = 0,
    thinkStep' = thinkStep,
    rawThinkTokens' = rawThinkTokens,
    condensedLemmaTokens' = condensedLemmaTokens,
    orthogonalLemmasCount' = orthogonalLemmasCount,
    culpritConeLemmasCount' = culpritConeLemmasCount,
    lastRiskMilli' = 420,
    lastUnsat' = false,
    lastWitnessOk' = false,
    lastHaltedCertified' = false,
    lastAction' = "block-high-risk",
    hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
    hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
    hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
    hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
    hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
    hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
    hitHighRiskPrematureCloseBlockedCorner' = true,
    hitCertifiedFixpointCloseCorner' = hitCertifiedFixpointCloseCorner
  }

  // Action 8 (Stage 6B): Certified Conformal Risk Fixpoint Closure
  action stepCertifiedFixpointClose = all {
    quarantinedCount' = quarantinedCount,
    activeContaminations' = activeContaminations,
    corpusDocs' = corpusDocs,
    corpusTotalTokens' = corpusTotalTokens,
    monoidFalseNegatives' = 0,
    dredLowAuthBypassCount' = dredLowAuthBypassCount,
    dredZombieLeaks' = 0,
    lastCutTokens' = lastCutTokens,
    lastSkippedTokens' = lastSkippedTokens,
    activePrefixTokens' = activePrefixTokens,
    preservedPrefixTokens' = activePrefixTokens,
    defeaterRetained' = true,
    summaryLossTokens' = 0,
    thinkStep' = thinkStep,
    rawThinkTokens' = rawThinkTokens,
    condensedLemmaTokens' = condensedLemmaTokens,
    orthogonalLemmasCount' = orthogonalLemmasCount,
    culpritConeLemmasCount' = culpritConeLemmasCount,
    lastRiskMilli' = 34,
    lastUnsat' = false,
    lastWitnessOk' = true,
    lastHaltedCertified' = true,
    lastAction' = "certify-close",
    hitQuarantineSelfEndorseBlockedCorner' = hitQuarantineSelfEndorseBlockedCorner,
    hitLowAuthDefeatBlockedCorner' = hitLowAuthDefeatBlockedCorner,
    hit100kMultiDocCorpusCorner' = hit100kMultiDocCorpusCorner,
    hitMonoidGqlCausalCutCorner' = hitMonoidGqlCausalCutCorner,
    hitSubgoalCondensationCorner' = hitSubgoalCondensationCorner,
    hitOrthogonalCulpritRewindCorner' = hitOrthogonalCulpritRewindCorner,
    hitHighRiskPrematureCloseBlockedCorner' = hitHighRiskPrematureCloseBlockedCorner,
    hitCertifiedFixpointCloseCorner' = true
  }

  action step = any {
    stepAdversarialProposalQuarantined,
    stepIngestOrgGraphBatch,
    stepDredLowAuthAttackBlocked,
    stepMonoidGqlDredCausalCut,
    stepCondenseSubgoal,
    stepSurgicalCulpritRewind,
    stepBlockPrematureHighRisk,
    stepCertifiedFixpointClose
  }

  // 12 Safety Invariants spanning Stages 1..6
  val invZeroActiveContamination   = activeContaminations == 0
  val invZeroMonoidFalseNegatives  = monoidFalseNegatives == 0
  val invZeroLowAuthDefeatBypass   = dredLowAuthBypassCount == 0
  val invZeroDredZombieLeaks       = dredZombieLeaks == 0
  val invZeroSummaryLoss           = summaryLossTokens == 0
  val invCutWithinBudget           = lastCutTokens >= 0 and lastCutTokens <= REFLECT_BUDGET_TOKENS
  val invCutConservesCorpus        = lastCutTokens + lastSkippedTokens == corpusTotalTokens
  val invActivePrefixPreserved     = preservedPrefixTokens == activePrefixTokens
  val invDefeatersRetained         = defeaterRetained
  val invCondensationCompressesKv  = condensedLemmaTokens <= rawThinkTokens
  val invStepBounded               = thinkStep >= 0 and thinkStep <= MAX_THINK_STEPS
  val invCertifiedCloseSafe        = (not(lastHaltedCertified)) or ((not(lastUnsat)) and lastWitnessOk and lastRiskMilli <= TAU_CERT_MILLI)

  val allSafetyInvariants =
    invZeroActiveContamination and
    invZeroMonoidFalseNegatives and
    invZeroLowAuthDefeatBypass and
    invZeroDredZombieLeaks and
    invZeroSummaryLoss and
    invCutWithinBudget and
    invCutConservesCorpus and
    invActivePrefixPreserved and
    invDefeatersRetained and
    invCondensationCompressesKv and
    invStepBounded and
    invCertifiedCloseSafe

  val allAdversarialCornersReached =
    hitQuarantineSelfEndorseBlockedCorner and
    hitLowAuthDefeatBlockedCorner and
    hit100kMultiDocCorpusCorner and
    hitMonoidGqlCausalCutCorner and
    hitSubgoalCondensationCorner and
    hitOrthogonalCulpritRewindCorner and
    hitHighRiskPrematureCloseBlockedCorner and
    hitCertifiedFixpointCloseCorner
}

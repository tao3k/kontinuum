// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the sequential fail-closed
// control-plane pipeline, epistemic projection & security branch admission,
// 3-way SoD quotient consolidation with live premise retraction, and
// DeterministicAuditCapsule cold/hot replay verification.

module control_pipeline_epistemic_consolidation {
  var liveEpoch: int
  var retractedPremises: Set[str]
  var downstreamMutations: int
  var lastPipelineDenied: bool
  var downstreamMutatedOnDeny: bool

  var projAdmitted: bool
  var projExhaustive: bool
  var lastBranchKind: str
  var lastBranchAdmitted: bool

  var quotientAdmitted: bool
  var quotientProposer: str
  var quotientOwner: str
  var quotientApprover: str
  var quotientRawCost: int
  var quotientCompCost: int
  var quotientCited: Set[str]
  var quotientSurvives: bool
  var historicalAuditRetained: bool

  var capsuleBoundEpoch: int
  var capsuleDigestMatches: bool
  var capsuleColdVerified: bool
  var capsuleHotApplicable: bool

  action init = all {
    liveEpoch' = 1,
    retractedPremises' = Set(),
    downstreamMutations' = 0,
    lastPipelineDenied' = false,
    downstreamMutatedOnDeny' = false,
    projAdmitted' = false,
    projExhaustive' = false,
    lastBranchKind' = "none",
    lastBranchAdmitted' = false,
    quotientAdmitted' = false,
    quotientProposer' = "none",
    quotientOwner' = "none",
    quotientApprover' = "none",
    quotientRawCost' = 0,
    quotientCompCost' = 0,
    quotientCited' = Set(),
    quotientSurvives' = false,
    historicalAuditRetained' = true,
    capsuleBoundEpoch' = 1,
    capsuleDigestMatches' = true,
    capsuleColdVerified' = true,
    capsuleHotApplicable' = true,
  }

  action runCompoundPipeline(gateOk: bool): bool = all {
    downstreamMutations' = if (gateOk) downstreamMutations + 1 else downstreamMutations,
    lastPipelineDenied' = not(gateOk),
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    liveEpoch' = liveEpoch,
    retractedPremises' = retractedPremises,
    projAdmitted' = projAdmitted,
    projExhaustive' = projExhaustive,
    lastBranchKind' = lastBranchKind,
    lastBranchAdmitted' = lastBranchAdmitted,
    quotientAdmitted' = quotientAdmitted,
    quotientProposer' = quotientProposer,
    quotientOwner' = quotientOwner,
    quotientApprover' = quotientApprover,
    quotientRawCost' = quotientRawCost,
    quotientCompCost' = quotientCompCost,
    quotientCited' = quotientCited,
    quotientSurvives' = quotientSurvives,
    historicalAuditRetained' = historicalAuditRetained,
    capsuleBoundEpoch' = capsuleBoundEpoch,
    capsuleDigestMatches' = capsuleDigestMatches,
    capsuleColdVerified' = capsuleColdVerified,
    capsuleHotApplicable' = capsuleHotApplicable,
  }

  action projectAndEvaluateBranch(exhaustive: bool, kind: str, grantOk: bool): bool = all {
    projAdmitted' = true,
    projExhaustive' = exhaustive,
    lastBranchKind' = kind,
    lastBranchAdmitted' = (grantOk and (kind == "read-discriminator" or exhaustive)),
    liveEpoch' = liveEpoch,
    retractedPremises' = retractedPremises,
    downstreamMutations' = downstreamMutations,
    lastPipelineDenied' = lastPipelineDenied,
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    quotientAdmitted' = quotientAdmitted,
    quotientProposer' = quotientProposer,
    quotientOwner' = quotientOwner,
    quotientApprover' = quotientApprover,
    quotientRawCost' = quotientRawCost,
    quotientCompCost' = quotientCompCost,
    quotientCited' = quotientCited,
    quotientSurvives' = quotientSurvives,
    historicalAuditRetained' = historicalAuditRetained,
    capsuleBoundEpoch' = capsuleBoundEpoch,
    capsuleDigestMatches' = capsuleDigestMatches,
    capsuleColdVerified' = capsuleColdVerified,
    capsuleHotApplicable' = capsuleHotApplicable,
  }

  action attemptConsolidation(p: str, e: str, a: str, rawC: int, qC: int, cited: Set[str]): bool =
    val sodOk = (p != e) and (p != a) and (e != a)
    val compOk = (qC > 0) and (qC < rawC)
    val ok = sodOk and compOk and cited.size() > 0
    val activeOk = cited.intersect(retractedPremises).size() == 0
    all {
      quotientAdmitted' = ok,
      quotientProposer' = p,
      quotientOwner' = e,
      quotientApprover' = a,
      quotientRawCost' = rawC,
      quotientCompCost' = qC,
      quotientCited' = cited,
      quotientSurvives' = (ok and activeOk),
      historicalAuditRetained' = true,
      liveEpoch' = liveEpoch,
      retractedPremises' = retractedPremises,
      downstreamMutations' = downstreamMutations,
      lastPipelineDenied' = lastPipelineDenied,
      downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
      projAdmitted' = projAdmitted,
      projExhaustive' = projExhaustive,
      lastBranchKind' = lastBranchKind,
      lastBranchAdmitted' = lastBranchAdmitted,
      capsuleBoundEpoch' = capsuleBoundEpoch,
      capsuleDigestMatches' = capsuleDigestMatches,
      capsuleColdVerified' = capsuleColdVerified,
      capsuleHotApplicable' = capsuleHotApplicable,
    }

  action retractPremise(pid: str): bool =
    val nextRetr = retractedPremises.union(Set(pid))
    all {
      retractedPremises' = nextRetr,
      quotientSurvives' = (quotientAdmitted and quotientCited.intersect(nextRetr).size() == 0),
      historicalAuditRetained' = true,
      liveEpoch' = liveEpoch,
      downstreamMutations' = downstreamMutations,
      lastPipelineDenied' = lastPipelineDenied,
      downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
      projAdmitted' = projAdmitted,
      projExhaustive' = projExhaustive,
      lastBranchKind' = lastBranchKind,
      lastBranchAdmitted' = lastBranchAdmitted,
      quotientAdmitted' = quotientAdmitted,
      quotientProposer' = quotientProposer,
      quotientOwner' = quotientOwner,
      quotientApprover' = quotientApprover,
      quotientRawCost' = quotientRawCost,
      quotientCompCost' = quotientCompCost,
      quotientCited' = quotientCited,
      capsuleBoundEpoch' = capsuleBoundEpoch,
      capsuleDigestMatches' = capsuleDigestMatches,
      capsuleColdVerified' = capsuleColdVerified,
      capsuleHotApplicable' = capsuleHotApplicable,
    }

  action bumpEvolutionEpoch =
    val nextEp = liveEpoch + 1
    all {
      liveEpoch' = nextEp,
      capsuleHotApplicable' = (capsuleColdVerified and (capsuleBoundEpoch == nextEp)),
      retractedPremises' = retractedPremises,
      downstreamMutations' = downstreamMutations,
      lastPipelineDenied' = lastPipelineDenied,
      downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
      projAdmitted' = projAdmitted,
      projExhaustive' = projExhaustive,
      lastBranchKind' = lastBranchKind,
      lastBranchAdmitted' = lastBranchAdmitted,
      quotientAdmitted' = quotientAdmitted,
      quotientProposer' = quotientProposer,
      quotientOwner' = quotientOwner,
      quotientApprover' = quotientApprover,
      quotientRawCost' = quotientRawCost,
      quotientCompCost' = quotientCompCost,
      quotientCited' = quotientCited,
      quotientSurvives' = quotientSurvives,
      historicalAuditRetained' = historicalAuditRetained,
      capsuleBoundEpoch' = capsuleBoundEpoch,
      capsuleDigestMatches' = capsuleDigestMatches,
      capsuleColdVerified' = capsuleColdVerified,
    }

  action replayCapsule(boundEp: int, digestOk: bool): bool = all {
    capsuleBoundEpoch' = boundEp,
    capsuleDigestMatches' = digestOk,
    capsuleColdVerified' = digestOk,
    capsuleHotApplicable' = (digestOk and (boundEp == liveEpoch)),
    liveEpoch' = liveEpoch,
    retractedPremises' = retractedPremises,
    downstreamMutations' = downstreamMutations,
    lastPipelineDenied' = lastPipelineDenied,
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    projAdmitted' = projAdmitted,
    projExhaustive' = projExhaustive,
    lastBranchKind' = lastBranchKind,
    lastBranchAdmitted' = lastBranchAdmitted,
    quotientAdmitted' = quotientAdmitted,
    quotientProposer' = quotientProposer,
    quotientOwner' = quotientOwner,
    quotientApprover' = quotientApprover,
    quotientRawCost' = quotientRawCost,
    quotientCompCost' = quotientCompCost,
    quotientCited' = quotientCited,
    quotientSurvives' = quotientSurvives,
    historicalAuditRetained' = historicalAuditRetained,
  }

  action step = any {
    nondet g = oneOf(Set(true, false))
    runCompoundPipeline(g),
    nondet ex = oneOf(Set(true, false))
    nondet bk = oneOf(Set("read-discriminator", "destructive-remediation"))
    nondet gr = oneOf(Set(true, false))
    projectAndEvaluateBranch(ex, bk, gr),
    nondet p = oneOf(Set("a", "b"))
    nondet e = oneOf(Set("a", "b", "c"))
    nondet a = oneOf(Set("b", "c"))
    nondet qC = oneOf(Set(0, 3, 10))
    attemptConsolidation(p, e, a, 10, qC, Set("prem-1")),
    retractPremise("prem-1"),
    bumpEvolutionEpoch,
    nondet be = oneOf(Set(1, liveEpoch))
    nondet dk = oneOf(Set(true, false))
    replayCapsule(be, dk),
  }

  val invNoDownstreamMutationOnDeny = not(downstreamMutatedOnDeny)

  val invDestructiveRequiresExhaustive =
    (lastBranchAdmitted and lastBranchKind == "destructive-remediation") implies projExhaustive

  val invConsolidationSoDAndCompression =
    quotientAdmitted implies (
      quotientProposer != quotientOwner and
      quotientProposer != quotientApprover and
      quotientOwner != quotientApprover and
      quotientCompCost > 0 and
      quotientCompCost < quotientRawCost
    )

  val invRetractedPremiseInvalidatesSurvival =
    (quotientCited.intersect(retractedPremises).size() > 0) implies
      (not(quotientSurvives) and historicalAuditRetained)

  val invHotCapsuleRequiresLiveCutAndDigest =
    capsuleHotApplicable implies (capsuleDigestMatches and capsuleBoundEpoch == liveEpoch)

  val invAll =
    invNoDownstreamMutationOnDeny and
    invDestructiveRequiresExhaustive and
    invConsolidationSoDAndCompression and
    invRetractedPremiseInvalidatesSurvival and
    invHotCapsuleRequiresLiveCutAndDigest
}

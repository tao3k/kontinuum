// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the Shared-Context Convergent Tree
// and Attenuated Delegation Control Plane.

module convergent_context_trunk {

  type Branch = {
    id: int,
    boundCut: int,
    boundEpoch: int,
    kvPrefix: int,
    requiredForApex: bool,
    status: str, // "active" | "absorbed" | "cancelled" | "superseded-stale" | "superseded-by-apex"
    allowedCaps: Set[int],
    deniedCaps: Set[int]
  }

  val PARENT_ALLOWED: Set[int] = Set(1, 2, 3)
  val PARENT_DENIED: Set[int] = Set(3, 9)

  var trunkCut: int
  var trunkEpoch: int
  var trunkKvPrefix: int
  var trunkGrantLive: bool
  var apexOpen: bool
  var apexEvidenceLive: bool
  var branches: Set[Branch]
  var nextBranchId: int
  var counterexamples: Set[int]
  var prevCounterexamples: Set[int]

  // Safety violation counters (all must remain 0 in every reachable state)
  var escalationViolations: int
  var finalityViolations: int
  var staleStepViolations: int
  var prematureApexViolations: int
  var counterexampleDropViolations: int

  pure def attenuateAllowed(req: Set[int], extraDeny: Set[int]): Set[int] =
    PARENT_ALLOWED.intersect(req).exclude(PARENT_DENIED.union(extraDeny))

  pure def capPermitted(b: Branch, c: int): bool =
    b.allowedCaps.contains(c) and not(b.deniedCaps.contains(c))

  pure def hasUnclosedRequired(bs: Set[Branch]): bool =
    bs.exists(b => b.requiredForApex and b.status == "active")

  action init = all {
    trunkCut' = 1,
    trunkEpoch' = 1,
    trunkKvPrefix' = 101,
    trunkGrantLive' = true,
    apexOpen' = true,
    apexEvidenceLive' = false,
    branches' = Set(),
    nextBranchId' = 1,
    counterexamples' = Set(),
    prevCounterexamples' = Set(),
    escalationViolations' = 0,
    finalityViolations' = 0,
    staleStepViolations' = 0,
    prematureApexViolations' = 0,
    counterexampleDropViolations' = 0,
  }

  action spawnBranch = {
    nondet req = oneOf(Set(Set(1), Set(1, 2), Set(1, 3, 9)))
    nondet extraDeny = oneOf(Set(Set(), Set(2)))
    nondet reqApex = oneOf(Set(true, false))
    if (apexOpen and trunkGrantLive and nextBranchId <= 4) {
      val b: Branch = {
        id: nextBranchId,
        boundCut: trunkCut,
        boundEpoch: trunkEpoch,
        kvPrefix: trunkKvPrefix,
        requiredForApex: reqApex,
        status: "active",
        allowedCaps: attenuateAllowed(req, extraDeny),
        deniedCaps: PARENT_DENIED.union(extraDeny)
      }
      all {
        trunkCut' = trunkCut,
        trunkEpoch' = trunkEpoch,
        trunkKvPrefix' = trunkKvPrefix,
        trunkGrantLive' = trunkGrantLive,
        apexOpen' = apexOpen,
        apexEvidenceLive' = apexEvidenceLive,
        branches' = branches.union(Set(b)),
        nextBranchId' = nextBranchId + 1,
        counterexamples' = counterexamples,
        prevCounterexamples' = counterexamples,
        escalationViolations' = escalationViolations,
        finalityViolations' = finalityViolations,
        staleStepViolations' = staleStepViolations,
        prematureApexViolations' = prematureApexViolations,
        counterexampleDropViolations' = counterexampleDropViolations,
      }
    } else {
      stutter
    }
  }

  action admitBranchStep = {
    nondet cap = oneOf(Set(1, 2, 3, 9))
    if (branches.size() > 0) {
      nondet b = oneOf(branches)
      val admitted =
        apexOpen and
        trunkGrantLive and
        b.status == "active" and
        b.boundCut == trunkCut and
        b.boundEpoch == trunkEpoch and
        b.kvPrefix == trunkKvPrefix and
        capPermitted(b, cap)
      val badEsc = admitted and (not(PARENT_ALLOWED.contains(cap)) or PARENT_DENIED.contains(cap))
      val badStale = admitted and (b.boundCut != trunkCut or b.boundEpoch != trunkEpoch or not(trunkGrantLive) or not(apexOpen))
      all {
        trunkCut' = trunkCut,
        trunkEpoch' = trunkEpoch,
        trunkKvPrefix' = trunkKvPrefix,
        trunkGrantLive' = trunkGrantLive,
        apexOpen' = apexOpen,
        apexEvidenceLive' = apexEvidenceLive,
        branches' = branches,
        nextBranchId' = nextBranchId,
        counterexamples' = counterexamples,
        prevCounterexamples' = counterexamples,
        escalationViolations' = if (badEsc) escalationViolations + 1 else escalationViolations,
        finalityViolations' = finalityViolations,
        staleStepViolations' = if (badStale) staleStepViolations + 1 else staleStepViolations,
        prematureApexViolations' = prematureApexViolations,
        counterexampleDropViolations' = counterexampleDropViolations,
      }
    } else {
      stutter
    }
  }

  action attemptDirectFinalization = {
    // Subordinate branches are never authorized to finalize the Trunk directly
    val admitted = false
    all {
      trunkCut' = trunkCut,
      trunkEpoch' = trunkEpoch,
      trunkKvPrefix' = trunkKvPrefix,
      trunkGrantLive' = trunkGrantLive,
      apexOpen' = apexOpen,
      apexEvidenceLive' = apexEvidenceLive,
      branches' = branches,
      nextBranchId' = nextBranchId,
      counterexamples' = counterexamples,
      prevCounterexamples' = counterexamples,
      escalationViolations' = escalationViolations,
      finalityViolations' = if (admitted) finalityViolations + 1 else finalityViolations,
      staleStepViolations' = staleStepViolations,
      prematureApexViolations' = prematureApexViolations,
      counterexampleDropViolations' = counterexampleDropViolations,
    }
  }

  action absorbContribution = {
    nondet exitKind = oneOf(Set("completed", "cancelled"))
    nondet declassOk = oneOf(Set(true, false))
    nondet ce = oneOf(Set(10, 20))
    if (apexOpen and branches.size() > 0) {
      nondet b = oneOf(branches)
      val isStale = b.boundCut != trunkCut or b.boundEpoch != trunkEpoch or b.status == "superseded-stale"
      val newCE = counterexamples.union(Set(ce))
      val nextStatus =
        if (isStale) "superseded-stale"
        else if (exitKind == "cancelled") "cancelled"
        else if (declassOk) "absorbed"
        else b.status
      val nextEvLive =
        if (not(isStale) and exitKind == "completed" and declassOk) true
        else apexEvidenceLive
      val bsNext = branches.exclude(Set(b)).union(Set({ ...b, status: nextStatus }))
      all {
        trunkCut' = trunkCut,
        trunkEpoch' = trunkEpoch,
        trunkKvPrefix' = trunkKvPrefix,
        trunkGrantLive' = trunkGrantLive,
        apexOpen' = apexOpen,
        apexEvidenceLive' = nextEvLive,
        branches' = bsNext,
        nextBranchId' = nextBranchId,
        counterexamples' = newCE,
        prevCounterexamples' = counterexamples,
        escalationViolations' = escalationViolations,
        finalityViolations' = finalityViolations,
        staleStepViolations' = staleStepViolations,
        prematureApexViolations' = prematureApexViolations,
        counterexampleDropViolations' =
          if (not(counterexamples.subseteq(newCE))) counterexampleDropViolations + 1
          else counterexampleDropViolations,
      }
    } else {
      stutter
    }
  }

  action advanceCutOrEpoch = {
    nondet bumpCut = oneOf(Set(true, false))
    nondet bumpEpoch = oneOf(Set(true, false))
    nondet revokeGrant = oneOf(Set(true, false))
    val nextCut = if (bumpCut and trunkCut < 4) trunkCut + 1 else trunkCut
    val nextEpoch = if (bumpEpoch and trunkEpoch < 4) trunkEpoch + 1 else trunkEpoch
    val nextLive = if (revokeGrant) false else trunkGrantLive
    val nextKv = if (nextCut != trunkCut) trunkKvPrefix + 1 else trunkKvPrefix
    val bsNext = branches.map(b =>
      if (b.status == "active" and (not(nextLive) or b.boundCut != nextCut or b.boundEpoch != nextEpoch))
        { ...b, status: "superseded-stale" }
      else b
    )
    all {
      trunkCut' = nextCut,
      trunkEpoch' = nextEpoch,
      trunkKvPrefix' = nextKv,
      trunkGrantLive' = nextLive,
      apexOpen' = apexOpen,
      apexEvidenceLive' = apexEvidenceLive,
      branches' = bsNext,
      nextBranchId' = nextBranchId,
      counterexamples' = counterexamples,
      prevCounterexamples' = counterexamples,
      escalationViolations' = escalationViolations,
      finalityViolations' = finalityViolations,
      staleStepViolations' = staleStepViolations,
      prematureApexViolations' = prematureApexViolations,
      counterexampleDropViolations' = counterexampleDropViolations,
    }
  }

  action retractApexEvidence = all {
    trunkCut' = trunkCut,
    trunkEpoch' = trunkEpoch,
    trunkKvPrefix' = trunkKvPrefix,
    trunkGrantLive' = trunkGrantLive,
    apexOpen' = apexOpen,
    apexEvidenceLive' = false,
    branches' = branches,
    nextBranchId' = nextBranchId,
    counterexamples' = counterexamples,
    prevCounterexamples' = counterexamples,
    escalationViolations' = escalationViolations,
    finalityViolations' = finalityViolations,
    staleStepViolations' = staleStepViolations,
    prematureApexViolations' = prematureApexViolations,
    counterexampleDropViolations' = counterexampleDropViolations,
  }

  action convergeApex = {
    val canConverge =
      apexOpen and
      trunkGrantLive and
      not(hasUnclosedRequired(branches)) and
      apexEvidenceLive
    val bsNext =
      if (canConverge)
        branches.map(b => if (b.status == "active") { ...b, status: "superseded-by-apex" } else b)
      else branches
    all {
      trunkCut' = trunkCut,
      trunkEpoch' = trunkEpoch,
      trunkKvPrefix' = trunkKvPrefix,
      trunkGrantLive' = trunkGrantLive,
      apexOpen' = if (canConverge) false else apexOpen,
      apexEvidenceLive' = apexEvidenceLive,
      branches' = bsNext,
      nextBranchId' = nextBranchId,
      counterexamples' = counterexamples,
      prevCounterexamples' = counterexamples,
      escalationViolations' = escalationViolations,
      finalityViolations' = finalityViolations,
      staleStepViolations' = staleStepViolations,
      prematureApexViolations' =
        if (canConverge and (hasUnclosedRequired(branches) or not(apexEvidenceLive)))
          prematureApexViolations + 1
        else prematureApexViolations,
      counterexampleDropViolations' = counterexampleDropViolations,
    }
  }

  action stutter = all {
    trunkCut' = trunkCut,
    trunkEpoch' = trunkEpoch,
    trunkKvPrefix' = trunkKvPrefix,
    trunkGrantLive' = trunkGrantLive,
    apexOpen' = apexOpen,
    apexEvidenceLive' = apexEvidenceLive,
    branches' = branches,
    nextBranchId' = nextBranchId,
    counterexamples' = counterexamples,
    prevCounterexamples' = counterexamples,
    escalationViolations' = escalationViolations,
    finalityViolations' = finalityViolations,
    staleStepViolations' = staleStepViolations,
    prematureApexViolations' = prematureApexViolations,
    counterexampleDropViolations' = counterexampleDropViolations,
  }

  action step = any {
    spawnBranch,
    admitBranchStep,
    attemptDirectFinalization,
    absorbContribution,
    advanceCutOrEpoch,
    retractApexEvidence,
    convergeApex,
  }

  val invNoCapabilityEscalation: bool =
    escalationViolations == 0 and
    branches.forall(b =>
      b.allowedCaps.subseteq(PARENT_ALLOWED) and
      b.allowedCaps.intersect(PARENT_DENIED) == Set() and
      PARENT_DENIED.subseteq(b.deniedCaps))

  val invNoDirectBranchFinality: bool =
    finalityViolations == 0

  val invNoStaleOrZombieActiveBranch: bool =
    staleStepViolations == 0 and
    branches.forall(b =>
      if (b.status == "active")
        apexOpen and trunkGrantLive and b.boundCut == trunkCut and b.boundEpoch == trunkEpoch
      else true)

  val invNoPrematureApexConvergence: bool =
    prematureApexViolations == 0 and
    (apexOpen or not(hasUnclosedRequired(branches)))

  val invCounterexampleMonotonicity: bool =
    counterexampleDropViolations == 0 and
    prevCounterexamples.subseteq(counterexamples)

  val invAll: bool = all {
    invNoCapabilityEscalation,
    invNoDirectBranchFinality,
    invNoStaleOrZombieActiveBranch,
    invNoPrematureApexConvergence,
    invCounterexampleMonotonicity,
  }
}

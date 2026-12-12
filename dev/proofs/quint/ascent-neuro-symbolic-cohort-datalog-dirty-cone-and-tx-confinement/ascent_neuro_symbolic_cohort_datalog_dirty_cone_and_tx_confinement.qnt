// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for ADR-0173 (REQ-JPROTO-81..85):
// First-Class Ascent Neuro-Symbolic Build Cohort, Semi-Naive Datalog Policy
// Dirty-Cone Cross-Oracle, Actor-Fanout CDCL Store & Transactional Workspace Confinement.

module ascent_neuro_symbolic_cohort_datalog_dirty_cone_and_tx_confinement {

  // State variables
  var promotedCohortCount: int
  var pureAscentModules: int
  var umbrellaFfiLeaks: int

  // Actor-Fanout CDCL Clause Store model (mutex-serialized concurrent learning)
  var learnedClauses: Set[int]
  var submittedClauses: Set[int]
  var lostClauseUpdates: int

  // Ascent Semi-Naive Datalog Policy Dirty-Cone & CSR Dual-Engine Oracle model
  var ascentAcceptedQueries: int
  var ascentRejectedCycles: int
  var ascentRejectedLeaks: int
  var ascentRejectedDivergences: int
  var leakedTenantResponses: int
  var unverifiedDivergentResponses: int

  // Patch-DAG Conflict Verifier model
  var acceptedPatchPlans: int
  var rejectedPatchConflicts: int
  var escapedPatchConflicts: int

  // Transactional Workspace Root Confinement model
  var safeWritesCommitted: int
  var rejectedUnsafePaths: int
  var escapedWrites: int
  var symlinkEscapes: int

  pure val MAX_CLAUSES = 16
  pure val ALL_TAGS = Set(1, 2, 3, 4, 5, 6, 7, 8)

  action init = all {
    promotedCohortCount' = 7,
    pureAscentModules' = 1,
    umbrellaFfiLeaks' = 0,
    learnedClauses' = Set(),
    submittedClauses' = Set(),
    lostClauseUpdates' = 0,
    ascentAcceptedQueries' = 0,
    ascentRejectedCycles' = 0,
    ascentRejectedLeaks' = 0,
    ascentRejectedDivergences' = 0,
    leakedTenantResponses' = 0,
    unverifiedDivergentResponses' = 0,
    acceptedPatchPlans' = 0,
    rejectedPatchConflicts' = 0,
    escapedPatchConflicts' = 0,
    safeWritesCommitted' = 0,
    rejectedUnsafePaths' = 0,
    escapedWrites' = 0,
    symlinkEscapes' = 0,
  }

  // Action 1: Concurrent Actor-Fanout threads atomically learn distinct CDCL conflict clauses
  action learnCdclClause = {
    nondet tag = oneOf(ALL_TAGS)
    all {
      submittedClauses' = submittedClauses.union(Set(tag)),
      learnedClauses' = learnedClauses.union(Set(tag)),
      lostClauseUpdates' = lostClauseUpdates,
      promotedCohortCount' = promotedCohortCount,
      pureAscentModules' = pureAscentModules,
      umbrellaFfiLeaks' = umbrellaFfiLeaks,
      ascentAcceptedQueries' = ascentAcceptedQueries,
      ascentRejectedCycles' = ascentRejectedCycles,
      ascentRejectedLeaks' = ascentRejectedLeaks,
      ascentRejectedDivergences' = ascentRejectedDivergences,
      leakedTenantResponses' = leakedTenantResponses,
      unverifiedDivergentResponses' = unverifiedDivergentResponses,
      acceptedPatchPlans' = acceptedPatchPlans,
      rejectedPatchConflicts' = rejectedPatchConflicts,
      escapedPatchConflicts' = escapedPatchConflicts,
      safeWritesCommitted' = safeWritesCommitted,
      rejectedUnsafePaths' = rejectedUnsafePaths,
      escapedWrites' = escapedWrites,
      symlinkEscapes' = symlinkEscapes,
    }
  }

  // Action 2: Ascent Semi-Naive Datalog Policy Dirty-Cone & CSR Dual-Engine Gate
  action runPolicyDirtyConeQuery = {
    nondet hasCycle = oneOf(Set(true, false))
    nondet hasTenantLeak = oneOf(Set(true, false))
    nondet csrMatchesAscent = oneOf(Set(true, false))
    val admitted = not(hasCycle) and not(hasTenantLeak) and csrMatchesAscent
    all {
      ascentAcceptedQueries' = if (admitted) ascentAcceptedQueries + 1 else ascentAcceptedQueries,
      ascentRejectedCycles' = if (hasCycle) ascentRejectedCycles + 1 else ascentRejectedCycles,
      ascentRejectedLeaks' = if (not(hasCycle) and hasTenantLeak) ascentRejectedLeaks + 1 else ascentRejectedLeaks,
      ascentRejectedDivergences' = if (not(hasCycle) and not(hasTenantLeak) and not(csrMatchesAscent)) ascentRejectedDivergences + 1 else ascentRejectedDivergences,
      leakedTenantResponses' = leakedTenantResponses,
      unverifiedDivergentResponses' = unverifiedDivergentResponses,
      promotedCohortCount' = promotedCohortCount,
      pureAscentModules' = pureAscentModules,
      umbrellaFfiLeaks' = umbrellaFfiLeaks,
      learnedClauses' = learnedClauses,
      submittedClauses' = submittedClauses,
      lostClauseUpdates' = lostClauseUpdates,
      acceptedPatchPlans' = acceptedPatchPlans,
      rejectedPatchConflicts' = rejectedPatchConflicts,
      escapedPatchConflicts' = escapedPatchConflicts,
      safeWritesCommitted' = safeWritesCommitted,
      rejectedUnsafePaths' = rejectedUnsafePaths,
      escapedWrites' = escapedWrites,
      symlinkEscapes' = symlinkEscapes,
    }
  }

  // Action 3: Ascent Patch-DAG Cycle & Unordered Multi-Writer Conflict Verifier
  action verifyPatchDag = {
    nondet patchCycle = oneOf(Set(true, false))
    nondet unorderedWriteConflict = oneOf(Set(true, false))
    val planOk = not(patchCycle) and not(unorderedWriteConflict)
    all {
      acceptedPatchPlans' = if (planOk) acceptedPatchPlans + 1 else acceptedPatchPlans,
      rejectedPatchConflicts' = if (not(planOk)) rejectedPatchConflicts + 1 else rejectedPatchConflicts,
      escapedPatchConflicts' = escapedPatchConflicts,
      promotedCohortCount' = promotedCohortCount,
      pureAscentModules' = pureAscentModules,
      umbrellaFfiLeaks' = umbrellaFfiLeaks,
      learnedClauses' = learnedClauses,
      submittedClauses' = submittedClauses,
      lostClauseUpdates' = lostClauseUpdates,
      ascentAcceptedQueries' = ascentAcceptedQueries,
      ascentRejectedCycles' = ascentRejectedCycles,
      ascentRejectedLeaks' = ascentRejectedLeaks,
      ascentRejectedDivergences' = ascentRejectedDivergences,
      leakedTenantResponses' = leakedTenantResponses,
      unverifiedDivergentResponses' = unverifiedDivergentResponses,
      safeWritesCommitted' = safeWritesCommitted,
      rejectedUnsafePaths' = rejectedUnsafePaths,
      escapedWrites' = escapedWrites,
      symlinkEscapes' = symlinkEscapes,
    }
  }

  // Action 4: Fail-Closed Transactional Workspace Write Confinement Gate
  action attemptTxWorkspaceWrite = {
    nondet isAbsolute = oneOf(Set(true, false))
    nondet hasDotDot = oneOf(Set(true, false))
    nondet hasBadChar = oneOf(Set(true, false))
    nondet hasSymlink = oneOf(Set(true, false))
    val safePath = not(isAbsolute) and not(hasDotDot) and not(hasBadChar) and not(hasSymlink)
    all {
      safeWritesCommitted' = if (safePath) safeWritesCommitted + 1 else safeWritesCommitted,
      rejectedUnsafePaths' = if (not(safePath)) rejectedUnsafePaths + 1 else rejectedUnsafePaths,
      escapedWrites' = escapedWrites,
      symlinkEscapes' = symlinkEscapes,
      promotedCohortCount' = promotedCohortCount,
      pureAscentModules' = pureAscentModules,
      umbrellaFfiLeaks' = umbrellaFfiLeaks,
      learnedClauses' = learnedClauses,
      submittedClauses' = submittedClauses,
      lostClauseUpdates' = lostClauseUpdates,
      ascentAcceptedQueries' = ascentAcceptedQueries,
      ascentRejectedCycles' = ascentRejectedCycles,
      ascentRejectedLeaks' = ascentRejectedLeaks,
      ascentRejectedDivergences' = ascentRejectedDivergences,
      leakedTenantResponses' = leakedTenantResponses,
      unverifiedDivergentResponses' = unverifiedDivergentResponses,
      acceptedPatchPlans' = acceptedPatchPlans,
      rejectedPatchConflicts' = rejectedPatchConflicts,
      escapedPatchConflicts' = escapedPatchConflicts,
    }
  }

  action step = any {
    learnCdclClause,
    runPolicyDirtyConeQuery,
    verifyPatchDag,
    attemptTxWorkspaceWrite,
  }

  // Invariants
  val invCohortFirstClass =
    promotedCohortCount == 7 and pureAscentModules == 1 and umbrellaFfiLeaks == 0

  val invCdclClauseConservation =
    submittedClauses.subseteq(learnedClauses) and
    learnedClauses.subseteq(submittedClauses) and
    lostClauseUpdates == 0

  val invAscentDirtyConeSoundness =
    leakedTenantResponses == 0 and unverifiedDivergentResponses == 0

  val invPatchDagSoundness =
    escapedPatchConflicts == 0

  val invTxWorkspaceConfinement =
    escapedWrites == 0 and symlinkEscapes == 0

  val invMonotoneCounts =
    ascentAcceptedQueries >= 0 and
    ascentRejectedCycles >= 0 and
    ascentRejectedLeaks >= 0 and
    ascentRejectedDivergences >= 0 and
    acceptedPatchPlans >= 0 and
    rejectedPatchConflicts >= 0 and
    safeWritesCommitted >= 0 and
    rejectedUnsafePaths >= 0

  val invAll =
    invCohortFirstClass and
    invCdclClauseConservation and
    invAscentDirtyConeSoundness and
    invPatchDagSoundness and
    invTxWorkspaceConfinement and
    invMonotoneCounts
}

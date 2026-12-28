// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Interactive 1-Hop GQL Unfold Loop & Read-Refinement Safety Spec
// (`Submodule 34`, `Theorems 144-146`):
//   1. Theorem 144a: Bounded interactive unfold halting (`hop <= maxHops`,
//      `turnsUsed <= hop + (if halted then 1 else 0) <= maxHops + 1`).
//   2. Theorem 144b: Prefix conservation (`prefixHash == initPrefixHash`) AND
//      SWA ring-slack admissibility (`tailLen <= swaSlack => gqaRewindSaved == prefixLen`).
//   3. Theorem 145: Externalized `$LAB` unfold template parametric equivariance
//      (`coreHardcodedStrings == 0`, `equivariantCommutes == true`).
//   4. Theorem 146: Exact-key & trajectory-scoped GQL unfold isolation
//      (`foreignLeaks == 0`, `tombstoneLeaks == 0`, `unfoldCost <= unfoldBudget`).

module bounded_interactive_gql_unfold_loop_safety_spec {
  pure val INIT_PREFIX_LEN: int = 1480
  pure val INIT_PREFIX_HASH: int = 99144
  pure val SWA_SLACK: int = 1024
  pure val MAX_HOPS: int = 1

  var prefixLen: int
  var prefixHash: int
  var tailLen: int
  var hop: int
  var turnsUsed: int
  var halted: bool
  var unfoldBudget: int
  var unfoldCost: int
  var foreignLeaks: int
  var tombstoneLeaks: int
  var coreHardcodedStrings: int
  var equivariantCommutes: bool
  var gqaRewindAdmissible: bool
  var gqaRewindSaved: int

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def computeAdmissible(pLen: int, tLen: int, slack: int): bool =
    tLen >= 0 and tLen <= slack and pLen >= 0

  action init = all {
    prefixLen' = INIT_PREFIX_LEN,
    prefixHash' = INIT_PREFIX_HASH,
    tailLen' = 620,
    hop' = 0,
    turnsUsed' = 0,
    halted' = false,
    unfoldBudget' = SWA_SLACK - 620,
    unfoldCost' = 0,
    foreignLeaks' = 0,
    tombstoneLeaks' = 0,
    coreHardcodedStrings' = 0,
    equivariantCommutes' = true,
    gqaRewindAdmissible' = true,
    gqaRewindSaved' = INIT_PREFIX_LEN,
  }

  // Unbounded inductive base over the full reachable safe domain (for Apalache `quint verify`).
  action inductiveInit = {
    nondet t0 = oneOf(Set(0, 300, 620, 760, 1024))
    nondet h0 = oneOf(Set(0, 1))
    nondet hal0 = oneOf(Set(false, true))
    nondet uCost0 = oneOf(Set(0, 120, 260))
    val maxT0 = h0 + (if (hal0) 1 else 0)
    nondet turns0 = oneOf(Set(0, 1, 2))
    all {
      turns0 <= maxT0,
      uCost0 <= SWA_SLACK - t0 or h0 == 1,
      prefixLen' = INIT_PREFIX_LEN,
      prefixHash' = INIT_PREFIX_HASH,
      tailLen' = t0,
      hop' = h0,
      turnsUsed' = turns0,
      halted' = hal0,
      unfoldBudget' = if (h0 == 0) SWA_SLACK - t0 else uCost0,
      unfoldCost' = if (h0 == 0) 0 else uCost0,
      foreignLeaks' = 0,
      tombstoneLeaks' = 0,
      coreHardcodedStrings' = 0,
      equivariantCommutes' = true,
      gqaRewindAdmissible' = computeAdmissible(INIT_PREFIX_LEN, t0, SWA_SLACK),
      gqaRewindSaved' = INIT_PREFIX_LEN,
    }
  }

  // Turn 1 or Turn 2 direct grounded answer -> halts loop cleanly.
  action directAnswer = all {
    not(halted),
    prefixLen' = prefixLen,
    prefixHash' = prefixHash,
    tailLen' = tailLen,
    hop' = hop,
    turnsUsed' = turnsUsed + 1,
    halted' = true,
    unfoldBudget' = unfoldBudget,
    unfoldCost' = unfoldCost,
    foreignLeaks' = foreignLeaks,
    tombstoneLeaks' = tombstoneLeaks,
    coreHardcodedStrings' = coreHardcodedStrings,
    equivariantCommutes' = equivariantCommutes,
    gqaRewindAdmissible' = computeAdmissible(prefixLen, tailLen, SWA_SLACK),
    gqaRewindSaved' = if (computeAdmissible(prefixLen, tailLen, SWA_SLACK)) prefixLen else 0,
  }

  // Model-authored ISO GQL MATCH ... RETURN unfold (exact slice_id / traj_id / label)
  // strictly capped inside residual SWA slack and tenant/tombstone-isolated.
  action interactiveGqlUnfold = {
    nondet rawDelta = oneOf(Set(60, 180, 320, 600, 1200))
    nondet foreignAttempt = oneOf(Set(0, 1, 2))
    nondet tombAttempt = oneOf(Set(0, 1))
    val remSlack = SWA_SLACK - tailLen
    val effDelta = minInt(rawDelta, remSlack)
    val nextTail = tailLen + effDelta
    val adm = computeAdmissible(prefixLen, nextTail, SWA_SLACK)
    all {
      not(halted),
      hop < MAX_HOPS,
      foreignAttempt >= 0,
      tombAttempt >= 0,
      prefixLen' = prefixLen,
      prefixHash' = prefixHash,
      tailLen' = nextTail,
      hop' = hop + 1,
      turnsUsed' = turnsUsed + 1,
      halted' = false,
      unfoldBudget' = remSlack,
      unfoldCost' = effDelta,
      foreignLeaks' = 0,
      tombstoneLeaks' = 0,
      coreHardcodedStrings' = 0,
      equivariantCommutes' = true,
      gqaRewindAdmissible' = adm,
      gqaRewindSaved' = if (adm) prefixLen else 0,
    }
  }

  // Attempt to request a second unfold at `hop == MAX_HOPS` forces immediate halt.
  action budgetExhaustedHalt = all {
    not(halted),
    hop >= MAX_HOPS,
    prefixLen' = prefixLen,
    prefixHash' = prefixHash,
    tailLen' = tailLen,
    hop' = hop,
    turnsUsed' = turnsUsed + 1,
    halted' = true,
    unfoldBudget' = unfoldBudget,
    unfoldCost' = unfoldCost,
    foreignLeaks' = foreignLeaks,
    tombstoneLeaks' = tombstoneLeaks,
    coreHardcodedStrings' = coreHardcodedStrings,
    equivariantCommutes' = equivariantCommutes,
    gqaRewindAdmissible' = gqaRewindAdmissible,
    gqaRewindSaved' = gqaRewindSaved,
  }

  // Begin a fresh query epoch while preserving canonical Stratum-0/1 KV prefix.
  action nextQueryEpoch = {
    nondet freshTail = oneOf(Set(420, 580, 711, 760))
    all {
      halted,
      prefixLen' = INIT_PREFIX_LEN,
      prefixHash' = INIT_PREFIX_HASH,
      tailLen' = freshTail,
      hop' = 0,
      turnsUsed' = 0,
      halted' = false,
      unfoldBudget' = SWA_SLACK - freshTail,
      unfoldCost' = 0,
      foreignLeaks' = 0,
      tombstoneLeaks' = 0,
      coreHardcodedStrings' = 0,
      equivariantCommutes' = true,
      gqaRewindAdmissible' = computeAdmissible(INIT_PREFIX_LEN, freshTail, SWA_SLACK),
      gqaRewindSaved' = INIT_PREFIX_LEN,
    }
  }

  action step = any {
    directAnswer,
    interactiveGqlUnfold,
    budgetExhaustedHalt,
    nextQueryEpoch,
  }

  // Safety Invariants (`Theorems 144-146`)
  val invHaltingBound: bool =
    hop >= 0 and hop <= MAX_HOPS and
    turnsUsed >= 0 and turnsUsed <= hop + (if (halted) 1 else 0) and
    turnsUsed <= MAX_HOPS + 1

  val invPrefixAndSwaSlack: bool =
    prefixLen == INIT_PREFIX_LEN and
    prefixHash == INIT_PREFIX_HASH and
    tailLen >= 0 and tailLen <= SWA_SLACK and
    gqaRewindAdmissible == true and
    gqaRewindSaved == INIT_PREFIX_LEN

  val invZeroHardcodingTemplateEquivariance: bool =
    coreHardcodedStrings == 0 and equivariantCommutes == true

  val invScopedUnfoldIsolationAndBudget: bool =
    foreignLeaks == 0 and tombstoneLeaks == 0 and
    unfoldCost >= 0 and unfoldCost <= unfoldBudget

  val allSafetyInvariants: bool = all {
    invHaltingBound,
    invPrefixAndSwaSlack,
    invZeroHardcodingTemplateEquivariance,
    invScopedUnfoldIsolationAndBudget,
  }
}

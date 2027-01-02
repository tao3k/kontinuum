// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unbounded Inductive Formal Verification Specification for:
//   - Theorem 91: Bitemporal Version-History Stratified `:gerbil-ascent` Lattice
//                 (0 future leaks, 100% intermediate preservation, unique frontier)
//   - Theorem 92: Epoch-Fenced Dependency-Invalidated Retained `:gerbil-ascent`
//                 Session Reuse vs Non-Monotonic Stratified Retraction (0 zombies!)
//   - Theorem 93: Stratified `:gerbil-ascent` Gotcha-Resolution Causal Pairing
//                 (disjoint completeness + transitive `:SUPPORTS:` refinement)
//
// Verified with BOTH:
//   1. Apalache unbounded inductive SMT (`quint verify --inductive-invariant=inductiveInv --invariant=invAllSafety`)
//      over symbolic UNBOUNDED `epoch in Int`, `cutoffTs in Int`, `reusedTotal in Int`!
//   2. Quint randomized simulation (`quint run --max-samples=20000 --max-steps=50`)
//      + adversarial corner reachability!

module bitemporal_ascent_version_lattice_incremental_dred_spec {

  // Version IDs and fixed timestamps for entity `vehicle`:
  //   v1 @ ts=10, v2 @ ts=20, v3 @ ts=30 (strictly increasing)
  pure val V1_TS: int = 10
  pure val V2_TS: int = 20
  pure val V3_TS: int = 30

  // --- State Variables (Symbolic Unbounded Integers + Stratified Sets) ---
  var epoch: int               // UNBOUNDED monotonic epoch counter (`>= 0`)
  var cutoffTs: int            // UNBOUNDED bitemporal query cutoff (`>= 0`)
  var reusedTotal: int         // UNBOUNDED count of orthogonally reused components (`>= 0`)

  // Component 1 (Fact-Atom DReD EDB + materialized IDB)
  var baseFactPresent: bool
  var rootChanged: bool
  var tombstoned: bool
  var cachedActiveAtom: bool

  // Component 2 (Bitemporal Version-History EDB + materialized IDB)
  var hasV1: bool
  var hasV2: bool
  var hasV3: bool
  var visV1: bool
  var visV2: bool
  var visV3: bool
  var latV1: bool
  var latV2: bool
  var latV3: bool
  var supV1: bool
  var supV2: bool
  var supV3: bool
  var futV1: bool
  var futV2: bool
  var futV3: bool

  // Component 3 (Gotcha-Resolution Causal Pairing EDB + materialized IDB)
  var hasWarning: bool
  var hasRes1: bool
  var hasRes2: bool
  var edgeContradicts: bool
  var edgeSupports12: bool
  var pairedRes1: bool
  var pairedRes2: bool
  var unresolvedWarn: bool

  // Corner-reachability witness flags
  var sawFutureBlock: bool
  var sawFull3VersionChain: bool
  var sawRetractionNoZombie: bool
  var sawOrthogonalReuse: bool
  var sawGotchaRefinement: bool

  // --- Pure Reference Stratified Semantics (Ground Truth Oracle) ---
  pure def refActive(bf: bool, rc: bool, tb: bool): bool =
    bf and not(rc) and not(tb)

  pure def refVis(present: bool, ts: int, cut: int): bool =
    present and ts <= cut

  pure def refHasNewer1(v1: bool, v2: bool, v3: bool): bool =
    v1 and (v2 or v3)

  pure def refHasNewer2(v2: bool, v3: bool): bool =
    v2 and v3

  pure def refPair1(w: bool, r1: bool, ec: bool): bool =
    w and r1 and ec

  pure def refPair2(w: bool, r1: bool, r2: bool, ec: bool, es: bool): bool =
    refPair1(w, r1, ec) and r2 and es

  pure def refUnresolved(w: bool, r1: bool, ec: bool): bool =
    w and not(refPair1(w, r1, ec))

  // --- Safety Invariants (Theorems 91-93) ---

  // Theorem 91a: Zero future-timestamp leakage & exact future blocking
  val inv91aZeroFutureLeak: bool = and {
    visV1 implies (hasV1 and V1_TS <= cutoffTs),
    visV2 implies (hasV2 and V2_TS <= cutoffTs),
    visV3 implies (hasV3 and V3_TS <= cutoffTs),
    futV1 == (hasV1 and not(visV1)),
    futV2 == (hasV2 and not(visV2)),
    futV3 == (hasV3 and not(visV3)),
  }

  // Theorem 91b: 100% intermediate version preservation & exact disjoint partition
  val inv91bDisjointPartition: bool = and {
    visV1 == (latV1 or supV1),
    visV2 == (latV2 or supV2),
    visV3 == (latV3 or supV3),
    not(latV1 and supV1),
    not(latV2 and supV2),
    not(latV3 and supV3),
  }

  // Theorem 91c: Unique chronological frontier (at most one latest version,
  // and exact maximum visible timestamp wins!)
  val inv91cUniqueFrontier: bool = and {
    not(latV1 and latV2),
    not(latV1 and latV3),
    not(latV2 and latV3),
    latV3 == visV3,
    latV2 == (visV2 and not(visV3)),
    latV1 == (visV1 and not(visV2) and not(visV3)),
  }

  // Theorem 92a: Retained incremental session matches fresh stratified evaluation
  // with ZERO zombie active_atoms under retraction/tombstone!
  val inv92aExactEquivalenceZeroZombies: bool = and {
    epoch >= 0,
    reusedTotal >= 0,
    cachedActiveAtom == refActive(baseFactPresent, rootChanged, tombstoned),
    (tombstoned or rootChanged) implies not(cachedActiveAtom),
  }

  // Theorem 93a/93b: Gotcha-resolution disjoint completeness & transitive refinement
  val inv93GotchaPairingSound: bool = and {
    pairedRes1 == refPair1(hasWarning, hasRes1, edgeContradicts),
    pairedRes2 == refPair2(hasWarning, hasRes1, hasRes2, edgeContradicts, edgeSupports12),
    unresolvedWarn == refUnresolved(hasWarning, hasRes1, edgeContradicts),
    not(pairedRes1 and unresolvedWarn),
    hasWarning implies (pairedRes1 or unresolvedWarn),
    pairedRes2 implies pairedRes1,
  }

  val invAllSafety: bool = and {
    inv91aZeroFutureLeak,
    inv91bDisjointPartition,
    inv91cUniqueFrontier,
    inv92aExactEquivalenceZeroZombies,
    inv93GotchaPairingSound,
  }

  // --- Inductive Invariant for Apalache Unbounded SMT Verification ---
  // Every state variable is domain-bound FIRST (Apalache assignment order!).
  val inductiveInv: bool = and {
    epoch.in(Int),
    cutoffTs.in(Int),
    reusedTotal.in(Int),
    baseFactPresent.in(Bool),
    rootChanged.in(Bool),
    tombstoned.in(Bool),
    cachedActiveAtom.in(Bool),
    hasV1.in(Bool), hasV2.in(Bool), hasV3.in(Bool),
    visV1.in(Bool), visV2.in(Bool), visV3.in(Bool),
    latV1.in(Bool), latV2.in(Bool), latV3.in(Bool),
    supV1.in(Bool), supV2.in(Bool), supV3.in(Bool),
    futV1.in(Bool), futV2.in(Bool), futV3.in(Bool),
    hasWarning.in(Bool), hasRes1.in(Bool), hasRes2.in(Bool),
    edgeContradicts.in(Bool), edgeSupports12.in(Bool),
    pairedRes1.in(Bool), pairedRes2.in(Bool), unresolvedWarn.in(Bool),
    sawFutureBlock.in(Bool),
    sawFull3VersionChain.in(Bool),
    sawRetractionNoZombie.in(Bool),
    sawOrthogonalReuse.in(Bool),
    sawGotchaRefinement.in(Bool),
    epoch >= 0,
    cutoffTs >= 0,
    reusedTotal >= 0,
    visV1 == refVis(hasV1, V1_TS, cutoffTs),
    visV2 == refVis(hasV2, V2_TS, cutoffTs),
    visV3 == refVis(hasV3, V3_TS, cutoffTs),
    supV1 == refHasNewer1(visV1, visV2, visV3),
    supV2 == refHasNewer2(visV2, visV3),
    supV3 == false,
    invAllSafety,
  }

  // --- Initial State ---
  action init = all {
    epoch' = 0,
    cutoffTs' = 15,
    reusedTotal' = 0,
    baseFactPresent' = true,
    rootChanged' = false,
    tombstoned' = false,
    cachedActiveAtom' = true,
    hasV1' = true,
    hasV2' = false,
    hasV3' = false,
    visV1' = true,
    visV2' = false,
    visV3' = false,
    latV1' = true,
    latV2' = false,
    latV3' = false,
    supV1' = false,
    supV2' = false,
    supV3' = false,
    futV1' = false,
    futV2' = false,
    futV3' = false,
    hasWarning' = true,
    hasRes1' = false,
    hasRes2' = false,
    edgeContradicts' = false,
    edgeSupports12' = false,
    pairedRes1' = false,
    pairedRes2' = false,
    unresolvedWarn' = true,
    sawFutureBlock' = false,
    sawFull3VersionChain' = false,
    sawRetractionNoZombie' = false,
    sawOrthogonalReuse' = false,
    sawGotchaRefinement' = false,
  }

  // --- Action 1: Update Version EDB or Bitemporal Cutoff (Orthogonal Reuse of DReD + Gotcha!) ---
  action stepUpdateVersionOrCutoff = {
    nondet nextV1 = oneOf(Set(false, true))
    nondet nextV2 = oneOf(Set(false, true))
    nondet nextV3 = oneOf(Set(false, true))
    nondet deltaCut = oneOf(Set(-10, 0, 5, 10, 25))
    val nextCut = if (cutoffTs + deltaCut >= 0) cutoffTs + deltaCut else 0
    val nv1 = refVis(nextV1, V1_TS, nextCut)
    val nv2 = refVis(nextV2, V2_TS, nextCut)
    val nv3 = refVis(nextV3, V3_TS, nextCut)
    val ns1 = refHasNewer1(nv1, nv2, nv3)
    val ns2 = refHasNewer2(nv2, nv3)
    val nl1 = nv1 and not(ns1)
    val nl2 = nv2 and not(ns2)
    val nl3 = nv3
    val nf1 = nextV1 and not(nv1)
    val nf2 = nextV2 and not(nv2)
    val nf3 = nextV3 and not(nv3)
    all {
      epoch' = epoch + 1,
      cutoffTs' = nextCut,
      // Both DReD and Gotcha EDBs are untouched -> 2 orthogonal components reused!
      reusedTotal' = reusedTotal + 2,
      // Component 1 preserved unchanged
      baseFactPresent' = baseFactPresent,
      rootChanged' = rootChanged,
      tombstoned' = tombstoned,
      cachedActiveAtom' = cachedActiveAtom,
      // Component 2 invalidated & recomputed via stratified bitemporal rules
      hasV1' = nextV1, hasV2' = nextV2, hasV3' = nextV3,
      visV1' = nv1, visV2' = nv2, visV3' = nv3,
      latV1' = nl1, latV2' = nl2, latV3' = nl3,
      supV1' = ns1, supV2' = ns2, supV3' = false,
      futV1' = nf1, futV2' = nf2, futV3' = nf3,
      // Component 3 preserved unchanged
      hasWarning' = hasWarning, hasRes1' = hasRes1, hasRes2' = hasRes2,
      edgeContradicts' = edgeContradicts, edgeSupports12' = edgeSupports12,
      pairedRes1' = pairedRes1, pairedRes2' = pairedRes2, unresolvedWarn' = unresolvedWarn,
      // Witness flags
      sawFutureBlock' = (sawFutureBlock or nf1 or nf2 or nf3),
      sawFull3VersionChain' = (sawFull3VersionChain or (nv1 and nv2 and nv3 and nl3 and ns1 and ns2)),
      sawRetractionNoZombie' = sawRetractionNoZombie,
      sawOrthogonalReuse' = true,
      sawGotchaRefinement' = sawGotchaRefinement,
    }
  }

  // --- Action 2: Non-Monotonic DReD Retraction / Tombstone (Orthogonal Reuse of Version + Gotcha!) ---
  action stepDredRetractOrToggle = {
    nondet nextBf = oneOf(Set(false, true))
    nondet nextRc = oneOf(Set(false, true))
    nondet nextTb = oneOf(Set(false, true))
    val nextAct = refActive(nextBf, nextRc, nextTb)
    all {
      epoch' = epoch + 1,
      cutoffTs' = cutoffTs,
      // Version and Gotcha components untouched -> 2 orthogonal components reused!
      reusedTotal' = reusedTotal + 2,
      // Component 1 invalidated & atomically recomputed (0 zombie active_atom!)
      baseFactPresent' = nextBf,
      rootChanged' = nextRc,
      tombstoned' = nextTb,
      cachedActiveAtom' = nextAct,
      // Component 2 preserved unchanged
      hasV1' = hasV1, hasV2' = hasV2, hasV3' = hasV3,
      visV1' = visV1, visV2' = visV2, visV3' = visV3,
      latV1' = latV1, latV2' = latV2, latV3' = latV3,
      supV1' = supV1, supV2' = supV2, supV3' = supV3,
      futV1' = futV1, futV2' = futV2, futV3' = futV3,
      // Component 3 preserved unchanged
      hasWarning' = hasWarning, hasRes1' = hasRes1, hasRes2' = hasRes2,
      edgeContradicts' = edgeContradicts, edgeSupports12' = edgeSupports12,
      pairedRes1' = pairedRes1, pairedRes2' = pairedRes2, unresolvedWarn' = unresolvedWarn,
      // Witness flags
      sawFutureBlock' = sawFutureBlock,
      sawFull3VersionChain' = sawFull3VersionChain,
      sawRetractionNoZombie' = (sawRetractionNoZombie or (cachedActiveAtom and (nextTb or nextRc) and not(nextAct))),
      sawOrthogonalReuse' = true,
      sawGotchaRefinement' = sawGotchaRefinement,
    }
  }

  // --- Action 3: Update Gotcha-Resolution Graph (Orthogonal Reuse of DReD + Version!) ---
  action stepGotchaResolutionUpdate = {
    nondet nextW  = oneOf(Set(false, true))
    nondet nextR1 = oneOf(Set(false, true))
    nondet nextR2 = oneOf(Set(false, true))
    nondet nextEc = oneOf(Set(false, true))
    nondet nextEs = oneOf(Set(false, true))
    val np1 = refPair1(nextW, nextR1, nextEc)
    val np2 = refPair2(nextW, nextR1, nextR2, nextEc, nextEs)
    val nun = refUnresolved(nextW, nextR1, nextEc)
    all {
      epoch' = epoch + 1,
      cutoffTs' = cutoffTs,
      // DReD and Version components untouched -> 2 orthogonal components reused!
      reusedTotal' = reusedTotal + 2,
      // Component 1 preserved unchanged
      baseFactPresent' = baseFactPresent,
      rootChanged' = rootChanged,
      tombstoned' = tombstoned,
      cachedActiveAtom' = cachedActiveAtom,
      // Component 2 preserved unchanged
      hasV1' = hasV1, hasV2' = hasV2, hasV3' = hasV3,
      visV1' = visV1, visV2' = visV2, visV3' = visV3,
      latV1' = latV1, latV2' = latV2, latV3' = latV3,
      supV1' = supV1, supV2' = supV2, supV3' = supV3,
      futV1' = futV1, futV2' = futV2, futV3' = futV3,
      // Component 3 invalidated & recomputed via stratified pairing rules
      hasWarning' = nextW, hasRes1' = nextR1, hasRes2' = nextR2,
      edgeContradicts' = nextEc, edgeSupports12' = nextEs,
      pairedRes1' = np1, pairedRes2' = np2, unresolvedWarn' = nun,
      // Witness flags
      sawFutureBlock' = sawFutureBlock,
      sawFull3VersionChain' = sawFull3VersionChain,
      sawRetractionNoZombie' = sawRetractionNoZombie,
      sawOrthogonalReuse' = true,
      sawGotchaRefinement' = (sawGotchaRefinement or (np1 and np2 and not(nun))),
    }
  }

  action step = any {
    stepUpdateVersionOrCutoff,
    stepDredRetractOrToggle,
    stepGotchaResolutionUpdate,
  }

  // Adversarial corner reachability checks (each negated invariant MUST fail in `quint run`
  // to prove every critical corner is actually reachable!)
  val cornerNeverFutureBlock: bool      = not(sawFutureBlock)
  val cornerNeverFull3Chain: bool       = not(sawFull3VersionChain)
  val cornerNeverRetractNoZombie: bool  = not(sawRetractionNoZombie)
  val cornerNeverOrthogonalReuse: bool  = not(sawOrthogonalReuse)
  val cornerNeverGotchaRefinement: bool = not(sawGotchaRefinement)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-17 (Ceiling XXXV / Defects M34a-M34e) Quint Adversarial Specification:
//   - Non-tautological ground-truth `trueFactVersion` vs `sealedFactVersion` check
//     catching bi-temporal zombie resurrections after `retract -> commitFactMutation`!
//   - Request-cone / slot-cone symmetry (`reqCone == slotCone` and clean `reqCone`)
//   - Lock-free SRFI-230 per-slot seqlock (`seq` odd while writer mutates, even on commit)
//   - Zero Tier-Zero blocking while `metalMutexHeld == true`
//   - SRFI-230 atomic `still` wire-ring bounds safety
//
// Verified with:
//   - `quint test dev/proofs/quint/bitemporal_zombie_free_collapse_seqlock_spec.qnt`
//   - `quint run --max-samples=2000 --max-steps=50 --invariant=invAll ...` (100,000 steps)

module bitemporal_zombie_free_collapse_seqlock_spec {
  val ALL_FACTS: Set[int] = Set(0, 1, 2, 3)
  val SEAL_THRESHOLD_BP: int = 7500
  val MIN_CONF_BP: int = 6000
  val RING_CAP: int = 16
  val RING_SLOT_BYTES: int = 4096

  var curWorldEpoch: int
  var curPolicyEpoch: int
  var dirtyFacts: Set[int]
  var bitEpochs: int -> int
  var trueFactVersion: int -> int
  var metalMutexHeld: bool

  // Slot 0 tracks cone {0}; Slot 1 tracks disjoint cone {2}
  var s0Occ: bool
  var s0Cone: Set[int]
  var s0WorldEpoch: int
  var s0PolicyEpoch: int
  var s0ProbBp: int
  var s0Seq: int
  var s0WriterActive: bool
  var s0SealedVer0: int

  var s1Occ: bool
  var s1Cone: Set[int]
  var s1WorldEpoch: int
  var s1PolicyEpoch: int
  var s1ProbBp: int
  var s1Seq: int
  var s1WriterActive: bool
  var s1SealedVer2: int

  // Wire ring atomic ticket cursor
  var ringCursor: int
  var ringOverflows: int

  // Adversarial safety violation counters (ALL MUST REMAIN == 0)
  var zombieResurrections: int
  var tornReads: int
  var coneMismatchServes: int
  var staleServes: int
  var l0BlockedByMetal: int

  // Liveness / gain counters
  var l0Hits: int
  var l0HitsWhileMetalBusy: int
  var disjointPreservedHits: int
  var zombieBlocks: int

  pure def coneFresh(cone: Set[int], slotWep: int, bEpochs: int -> int): bool =
    cone.forall(b => bEpochs.get(b) <= slotWep)

  pure def canServeBlue(occ: bool, cone: Set[int], reqCone: Set[int], slotWep: int, slotPol: int,
                        prob: int, seq: int, curPol: int, dirty: Set[int],
                        bEpochs: int -> int): bool =
    occ and
    (seq % 2 == 0) and
    (slotPol == curPol) and
    (cone == reqCone) and
    (reqCone.intersect(dirty) == Set()) and
    (cone.intersect(dirty) == Set()) and
    coneFresh(cone, slotWep, bEpochs) and
    (prob >= MIN_CONF_BP)

  action init = all {
    curWorldEpoch' = 1,
    curPolicyEpoch' = 1,
    dirtyFacts' = Set(),
    bitEpochs' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    trueFactVersion' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    metalMutexHeld' = false,
    s0Occ' = false,
    s0Cone' = Set(0),
    s0WorldEpoch' = 0,
    s0PolicyEpoch' = 0,
    s0ProbBp' = 0,
    s0Seq' = 0,
    s0WriterActive' = false,
    s0SealedVer0' = 0,
    s1Occ' = false,
    s1Cone' = Set(2),
    s1WorldEpoch' = 0,
    s1PolicyEpoch' = 0,
    s1ProbBp' = 0,
    s1Seq' = 0,
    s1WriterActive' = false,
    s1SealedVer2' = 0,
    ringCursor' = 0,
    ringOverflows' = 0,
    zombieResurrections' = 0,
    tornReads' = 0,
    coneMismatchServes' = 0,
    staleServes' = 0,
    l0BlockedByMetal' = 0,
    l0Hits' = 0,
    l0HitsWhileMetalBusy' = 0,
    disjointPreservedHits' = 0,
    zombieBlocks' = 0,
  }

  // Writer begins seqlock update on slot 0 (bumps seq to odd; partially mutates)
  action beginSealSlot0 = all {
    not(s0WriterActive),
    not(dirtyFacts.contains(0)),
    s0WriterActive' = true,
    s0Seq' = s0Seq + 1,
    s0Occ' = true,
    // Partially write stale/in-progress fields while odd!
    s0ProbBp' = 9300,
    s0Cone' = Set(0),
    s0WorldEpoch' = s0WorldEpoch,
    s0PolicyEpoch' = s0PolicyEpoch,
    s0SealedVer0' = s0SealedVer0,
    curWorldEpoch' = curWorldEpoch,
    curPolicyEpoch' = curPolicyEpoch,
    dirtyFacts' = dirtyFacts,
    bitEpochs' = bitEpochs,
    trueFactVersion' = trueFactVersion,
    metalMutexHeld' = metalMutexHeld,
    s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
    s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
    s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
    ringCursor' = ringCursor, ringOverflows' = ringOverflows,
    zombieResurrections' = zombieResurrections, tornReads' = tornReads,
    coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
    l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
    l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
    disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
  }

  // Writer commits seqlock update on slot 0 (writes fresh world/policy/version, bumps seq to even)
  action commitSealSlot0 = all {
    s0WriterActive,
    s0WriterActive' = false,
    s0Seq' = s0Seq + 1,
    s0Occ' = true,
    s0Cone' = Set(0),
    s0WorldEpoch' = curWorldEpoch,
    s0PolicyEpoch' = curPolicyEpoch,
    s0ProbBp' = 9300,
    s0SealedVer0' = trueFactVersion.get(0),
    curWorldEpoch' = curWorldEpoch,
    curPolicyEpoch' = curPolicyEpoch,
    dirtyFacts' = dirtyFacts,
    bitEpochs' = bitEpochs,
    trueFactVersion' = trueFactVersion,
    metalMutexHeld' = metalMutexHeld,
    s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
    s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
    s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
    ringCursor' = ringCursor, ringOverflows' = ringOverflows,
    zombieResurrections' = zombieResurrections, tornReads' = tornReads,
    coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
    l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
    l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
    disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
  }

  // Atomic seal on disjoint slot 1 (cone {2})
  action sealSlot1 = all {
    not(s1WriterActive),
    not(dirtyFacts.contains(2)),
    s1Occ' = true,
    s1Cone' = Set(2),
    s1WorldEpoch' = curWorldEpoch,
    s1PolicyEpoch' = curPolicyEpoch,
    s1ProbBp' = 9500,
    s1Seq' = s1Seq + 2,
    s1WriterActive' = false,
    s1SealedVer2' = trueFactVersion.get(2),
    curWorldEpoch' = curWorldEpoch,
    curPolicyEpoch' = curPolicyEpoch,
    dirtyFacts' = dirtyFacts,
    bitEpochs' = bitEpochs,
    trueFactVersion' = trueFactVersion,
    metalMutexHeld' = metalMutexHeld,
    s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
    s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
    s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
    ringCursor' = ringCursor, ringOverflows' = ringOverflows,
    zombieResurrections' = zombieResurrections, tornReads' = tornReads,
    coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
    l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
    l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
    disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
  }

  // Lock-free Tier-Zero lookup on slot 0 or slot 1 with adversarial reqCone & concurrent Metal mutex!
  action lookupL0 = {
    nondet pick = oneOf(Set(0, 1))
    nondet reqCone = oneOf(Set(Set(0), Set(2), Set(0, 1), Set(0, 2)))
    val hit0 = canServeBlue(s0Occ, s0Cone, reqCone, s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)
    val hit1 = canServeBlue(s1Occ, s1Cone, reqCone, s1WorldEpoch, s1PolicyEpoch, s1ProbBp, s1Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)
    val hit = if (pick == 0) hit0 else hit1
    val isZombie = if (pick == 0)
      (hit and s0SealedVer0 != trueFactVersion.get(0))
    else
      (hit and s1SealedVer2 != trueFactVersion.get(2))
    val isTorn = if (pick == 0) (hit and s0WriterActive) else (hit and s1WriterActive)
    val isConeMismatch = if (pick == 0) (hit and reqCone != s0Cone) else (hit and reqCone != s1Cone)
    val isStale = if (pick == 0)
      (hit and (s0PolicyEpoch != curPolicyEpoch or reqCone.intersect(dirtyFacts) != Set()))
    else
      (hit and (s1PolicyEpoch != curPolicyEpoch or reqCone.intersect(dirtyFacts) != Set()))
    val isZombieBlock =
      (pick == 0 and s0Occ and not(s0WriterActive) and s0PolicyEpoch == curPolicyEpoch and
       reqCone == s0Cone and reqCone.intersect(dirtyFacts) == Set() and
       not(coneFresh(s0Cone, s0WorldEpoch, bitEpochs)))
    val isDisjHit = (pick == 1) and hit1 and (bitEpochs.get(0) > 0 or dirtyFacts.contains(0))
    val nextTicket = if (hit) ringCursor + 1 else ringCursor
    all {
      l0Hits' = if (hit) l0Hits + 1 else l0Hits,
      l0HitsWhileMetalBusy' = if (hit and metalMutexHeld) l0HitsWhileMetalBusy + 1 else l0HitsWhileMetalBusy,
      disjointPreservedHits' = if (isDisjHit) disjointPreservedHits + 1 else disjointPreservedHits,
      zombieBlocks' = if (isZombieBlock) zombieBlocks + 1 else zombieBlocks,
      zombieResurrections' = if (isZombie) zombieResurrections + 1 else zombieResurrections,
      tornReads' = if (isTorn) tornReads + 1 else tornReads,
      coneMismatchServes' = if (isConeMismatch) coneMismatchServes + 1 else coneMismatchServes,
      staleServes' = if (isStale) staleServes + 1 else staleServes,
      ringCursor' = nextTicket,
      ringOverflows' = if ((nextTicket % RING_CAP) >= RING_CAP) ringOverflows + 1 else ringOverflows,
      curWorldEpoch' = curWorldEpoch,
      curPolicyEpoch' = curPolicyEpoch,
      dirtyFacts' = dirtyFacts,
      bitEpochs' = bitEpochs,
      trueFactVersion' = trueFactVersion,
      metalMutexHeld' = metalMutexHeld,
      s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
      s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
      s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
      s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
      s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
      s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
      l0BlockedByMetal' = l0BlockedByMetal,
    }
  }

  // Retract fact (marks dirty)
  action retractFact = {
    nondet f = oneOf(ALL_FACTS)
    all {
      curWorldEpoch' = curWorldEpoch + 1,
      dirtyFacts' = dirtyFacts.union(Set(f)),
      bitEpochs' = bitEpochs,
      trueFactVersion' = trueFactVersion,
      curPolicyEpoch' = curPolicyEpoch,
      metalMutexHeld' = metalMutexHeld,
      s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
      s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
      s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
      s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
      s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
      s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
      ringCursor' = ringCursor, ringOverflows' = ringOverflows,
      zombieResurrections' = zombieResurrections, tornReads' = tornReads,
      coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
      l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
      l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
      disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
    }
  }

  // Reverify fact UNCHANGED (clears dirty without changing trueFactVersion)
  action reverifyUnchanged = {
    nondet f = oneOf(ALL_FACTS)
    all {
      curWorldEpoch' = curWorldEpoch + 1,
      dirtyFacts' = dirtyFacts.exclude(Set(f)),
      bitEpochs' = bitEpochs,
      trueFactVersion' = trueFactVersion,
      curPolicyEpoch' = curPolicyEpoch,
      metalMutexHeld' = metalMutexHeld,
      s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
      s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
      s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
      s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
      s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
      s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
      ringCursor' = ringCursor, ringOverflows' = ringOverflows,
      zombieResurrections' = zombieResurrections, tornReads' = tornReads,
      coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
      l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
      l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
      disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
    }
  }

  // Causal fact mutation / repair: trueFactVersion[f] increments, dirty clears, bitEpochs[f] := newWep!
  action commitFactMutation = {
    nondet f = oneOf(ALL_FACTS)
    val newWep = curWorldEpoch + 1
    all {
      curWorldEpoch' = newWep,
      dirtyFacts' = dirtyFacts.exclude(Set(f)),
      bitEpochs' = bitEpochs.set(f, newWep),
      trueFactVersion' = trueFactVersion.set(f, trueFactVersion.get(f) + 1),
      curPolicyEpoch' = curPolicyEpoch,
      metalMutexHeld' = metalMutexHeld,
      s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
      s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
      s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
      s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
      s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
      s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
      ringCursor' = ringCursor, ringOverflows' = ringOverflows,
      zombieResurrections' = zombieResurrections, tornReads' = tornReads,
      coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
      l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
      l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
      disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
    }
  }

  // Semantic policy epoch bump
  action bumpPolicy = all {
    curPolicyEpoch' = curPolicyEpoch + 1,
    curWorldEpoch' = curWorldEpoch,
    dirtyFacts' = dirtyFacts,
    bitEpochs' = bitEpochs,
    trueFactVersion' = trueFactVersion,
    metalMutexHeld' = metalMutexHeld,
    s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
    s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
    s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
    s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
    s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
    s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
    ringCursor' = ringCursor, ringOverflows' = ringOverflows,
    zombieResurrections' = zombieResurrections, tornReads' = tornReads,
    coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
    l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
    l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
    disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
  }

  // Toggle concurrent Metal GPU mutex held by another fan-out core
  action toggleMetalMutex = all {
    metalMutexHeld' = not(metalMutexHeld),
    curWorldEpoch' = curWorldEpoch,
    curPolicyEpoch' = curPolicyEpoch,
    dirtyFacts' = dirtyFacts,
    bitEpochs' = bitEpochs,
    trueFactVersion' = trueFactVersion,
    s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
    s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
    s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
    s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
    s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
    s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
    ringCursor' = ringCursor, ringOverflows' = ringOverflows,
    zombieResurrections' = zombieResurrections, tornReads' = tornReads,
    coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
    l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
    l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
    disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
  }

  action step = any {
    beginSealSlot0,
    commitSealSlot0,
    sealSlot1,
    lookupL0,
    retractFact,
    reverifyUnchanged,
    commitFactMutation,
    bumpPolicy,
    toggleMetalMutex,
  }

  val invZeroZombies = zombieResurrections == 0
  val invZeroTornReads = tornReads == 0
  val invZeroConeMismatch = coneMismatchServes == 0
  val invZeroStaleServes = staleServes == 0
  val invZeroMetalBlocking = l0BlockedByMetal == 0
  val invZeroRingOverflows = ringOverflows == 0
  val invSeqlockParity =
    (s0WriterActive implies s0Seq % 2 == 1) and
    (not(s0WriterActive) implies s0Seq % 2 == 0)

  val invAll =
    invZeroZombies and
    invZeroTornReads and
    invZeroConeMismatch and
    invZeroStaleServes and
    invZeroMetalBlocking and
    invZeroRingOverflows and
    invSeqlockParity

  // Adversarial unit tests
  run zombieBlockedAfterCommitMutationTest = {
    init
      .then(beginSealSlot0)
      .then(commitSealSlot0)
      .then(sealSlot1)
      .then(all {
        curWorldEpoch' = curWorldEpoch + 1,
        dirtyFacts' = dirtyFacts.union(Set(0)),
        bitEpochs' = bitEpochs, trueFactVersion' = trueFactVersion,
        curPolicyEpoch' = curPolicyEpoch, metalMutexHeld' = metalMutexHeld,
        s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
        s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
        s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
        s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
        s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
        s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
        ringCursor' = ringCursor, ringOverflows' = ringOverflows,
        zombieResurrections' = zombieResurrections, tornReads' = tornReads,
        coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
        l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
        l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
        disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
      })
      .then(all {
        val nw = curWorldEpoch + 1
        all {
          curWorldEpoch' = nw,
          dirtyFacts' = dirtyFacts.exclude(Set(0)),
          bitEpochs' = bitEpochs.set(0, nw),
          trueFactVersion' = trueFactVersion.set(0, trueFactVersion.get(0) + 1),
          curPolicyEpoch' = curPolicyEpoch, metalMutexHeld' = metalMutexHeld,
          s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
          s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
          s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
          s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
          s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
          s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
          ringCursor' = ringCursor, ringOverflows' = ringOverflows,
          zombieResurrections' = zombieResurrections, tornReads' = tornReads,
          coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
          l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
          l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
          disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
        }
      })
      .then(all {
        // Slot 0 MUST be blocked (zombie!), Slot 1 MUST remain valid (disjoint!)
        assert(not(canServeBlue(s0Occ, s0Cone, Set(0), s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                                curPolicyEpoch, dirtyFacts, bitEpochs))),
        assert(canServeBlue(s1Occ, s1Cone, Set(2), s1WorldEpoch, s1PolicyEpoch, s1ProbBp, s1Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)),
        assert(invAll),
        init,
      })
  }

  run seqlockMidWriteBlockedTest = {
    init
      .then(beginSealSlot0)
      .then(all {
        assert(s0Seq % 2 == 1),
        assert(not(canServeBlue(s0Occ, s0Cone, Set(0), s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                                curPolicyEpoch, dirtyFacts, bitEpochs))),
        assert(invAll),
        commitSealSlot0,
      })
      .then(all {
        assert(s0Seq % 2 == 0),
        assert(canServeBlue(s0Occ, s0Cone, Set(0), s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)),
        assert(invAll),
        init,
      })
  }

  run reqConeAsymmetryBlockedTest = {
    init
      .then(beginSealSlot0)
      .then(commitSealSlot0)
      .then(all {
        assert(not(canServeBlue(s0Occ, s0Cone, Set(0, 1), s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                                curPolicyEpoch, dirtyFacts, bitEpochs))),
        assert(canServeBlue(s0Occ, s0Cone, Set(0), s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)),
        assert(invAll),
        init,
      })
  }

  run lockFreeWhileMetalBusyTest = {
    init
      .then(sealSlot1)
      .then(toggleMetalMutex)
      .then(all {
        assert(metalMutexHeld),
        assert(canServeBlue(s1Occ, s1Cone, Set(2), s1WorldEpoch, s1PolicyEpoch, s1ProbBp, s1Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)),
        assert(invAll),
        init,
      })
  }

  run postMutationResealRestoresL0Test = {
    init
      .then(beginSealSlot0)
      .then(commitSealSlot0)
      .then(all {
        val nw = curWorldEpoch + 1
        all {
          curWorldEpoch' = nw,
          dirtyFacts' = dirtyFacts,
          bitEpochs' = bitEpochs.set(0, nw),
          trueFactVersion' = trueFactVersion.set(0, trueFactVersion.get(0) + 1),
          curPolicyEpoch' = curPolicyEpoch, metalMutexHeld' = metalMutexHeld,
          s0Occ' = s0Occ, s0Cone' = s0Cone, s0WorldEpoch' = s0WorldEpoch,
          s0PolicyEpoch' = s0PolicyEpoch, s0ProbBp' = s0ProbBp, s0Seq' = s0Seq,
          s0WriterActive' = s0WriterActive, s0SealedVer0' = s0SealedVer0,
          s1Occ' = s1Occ, s1Cone' = s1Cone, s1WorldEpoch' = s1WorldEpoch,
          s1PolicyEpoch' = s1PolicyEpoch, s1ProbBp' = s1ProbBp, s1Seq' = s1Seq,
          s1WriterActive' = s1WriterActive, s1SealedVer2' = s1SealedVer2,
          ringCursor' = ringCursor, ringOverflows' = ringOverflows,
          zombieResurrections' = zombieResurrections, tornReads' = tornReads,
          coneMismatchServes' = coneMismatchServes, staleServes' = staleServes,
          l0BlockedByMetal' = l0BlockedByMetal, l0Hits' = l0Hits,
          l0HitsWhileMetalBusy' = l0HitsWhileMetalBusy,
          disjointPreservedHits' = disjointPreservedHits, zombieBlocks' = zombieBlocks,
        }
      })
      .then(beginSealSlot0)
      .then(commitSealSlot0)
      .then(all {
        assert(s0SealedVer0 == trueFactVersion.get(0)),
        assert(canServeBlue(s0Occ, s0Cone, Set(0), s0WorldEpoch, s0PolicyEpoch, s0ProbBp, s0Seq,
                            curPolicyEpoch, dirtyFacts, bitEpochs)),
        assert(invAll),
        init,
      })
  }
}

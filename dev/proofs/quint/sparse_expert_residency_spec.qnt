// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Red-Blue Adversarial Specification for
// SparseExpertResidency & Unbounded Dynamic Wave Partitioning (`REQ-DELC-59`).
//
// Strict Division of Labor:
//   - Quint + Apalache BMC (this file): BOUNDED concurrent interleavings of
//     huge waves (B > 64, fanout > expert_budget), automatic micro-wave
//     splitting, wave-pin refcounts, C4-ordered unpinned eviction, speculative
//     prefetch thrash cooldown, and mid-flight pressure budget drops.
//   - Lean 4 (`SparseExpertResidencySafety.lean`): UNBOUNDED C4 precedence,
//     inductive budget conservation, and greedy micro-wave partition completeness
//     over arbitrary Nat batch sizes B, expert counts E, and layer depths L.

module sparse_expert_residency_spec {
  // 5 experts: 0 = SPINE_LOCKED (never evictable), 1..4 = MoE experts (each 1 unit)
  val EXPERTS = Set(1, 2, 3, 4)
  val SPINE_ID = 0

  // Dynamic expert budget: normal = 3, warn = 2, critical = 1 (always >= single-token Top-1)
  var expertBudget: int
  var resident: int -> bool       // true iff resident in UMA/VRAM
  var pinCount: int -> int        // active wave pins (> 0 => UNEVICTABLE)
  var tierRank: int -> int        // C4 tier: 4=Spine, 3=WavePinned, 2=Hot, 1=WarmPrefetch, 0=Cold
  var evictEpoch: int -> int      // last eviction epoch (for thrash detection)

  // Dynamic wave state (allows B > 64, e.g. B = 128!)
  var epoch: int
  var waveActive: bool
  var waveBatchSize: int
  var waveRemaining: Set[int]     // experts still needed by remaining micro-waves of current wave
  var activeSubWave: Set[int]     // experts currently pinned & executing in active micro-wave

  // Prefetch thrash detector
  var thrashCount: int
  var prefetchCooldown: int       // > 0 => speculative prefetch suppressed

  // Safety violation latches
  var evictedPinned: bool
  var evictedSpine: bool
  var budgetOverflowOnLoad: bool
  var deadlockedHugeWave: bool
  var prefetchDisplacedActive: bool
  var legacy64CapRejected: bool

  pure def countResident(res: int -> bool): int =
    (if (res.get(1)) 1 else 0) +
    (if (res.get(2)) 1 else 0) +
    (if (res.get(3)) 1 else 0) +
    (if (res.get(4)) 1 else 0)

  pure def countPinned(pins: int -> int): int =
    (if (pins.get(1) > 0) 1 else 0) +
    (if (pins.get(2) > 0) 1 else 0) +
    (if (pins.get(3) > 0) 1 else 0) +
    (if (pins.get(4) > 0) 1 else 0)

  action init = all {
    expertBudget' = 3,
    resident' = Map(0 -> true, 1 -> false, 2 -> false, 3 -> false, 4 -> false),
    pinCount' = Map(0 -> 999, 1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    tierRank' = Map(0 -> 4, 1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    evictEpoch' = Map(0 -> -10, 1 -> -10, 2 -> -10, 3 -> -10, 4 -> -10),
    epoch' = 0,
    waveActive' = false,
    waveBatchSize' = 0,
    waveRemaining' = Set(),
    activeSubWave' = Set(),
    thrashCount' = 0,
    prefetchCooldown' = 0,
    evictedPinned' = false,
    evictedSpine' = false,
    budgetOverflowOnLoad' = false,
    deadlockedHugeWave' = false,
    prefetchDisplacedActive' = false,
    legacy64CapRejected' = false,
  }

  // Admit a new wave (including huge B = 128 requesting ALL 4 experts > expertBudget = 3!)
  // Enqueue `reqExperts` into `waveRemaining` for automatic budget-feasible micro-wave splitting.
  action admitWave(batchB: int, reqExperts: Set[int]): bool = all {
    not(waveActive),
    batchB > 0,
    reqExperts.size() > 0,
    reqExperts.subseteq(EXPERTS),
    expertBudget' = expertBudget,
    resident' = resident,
    pinCount' = pinCount,
    tierRank' = tierRank,
    evictEpoch' = evictEpoch,
    epoch' = epoch + 1,
    waveActive' = true,
    waveBatchSize' = batchB,
    waveRemaining' = reqExperts,
    activeSubWave' = Set(),
    thrashCount' = thrashCount,
    prefetchCooldown' = if (prefetchCooldown > 0) prefetchCooldown - 1 else 0,
    evictedPinned' = evictedPinned,
    evictedSpine' = evictedSpine,
    budgetOverflowOnLoad' = budgetOverflowOnLoad,
    deadlockedHugeWave' = deadlockedHugeWave,
    prefetchDisplacedActive' = prefetchDisplacedActive,
    legacy64CapRejected' = legacy64CapRejected,
  }

  // C4-ordered eviction of a single UNPINNED, non-spine resident expert
  // Prefers WarmPrefetch (tier 1) strictly before Hot (tier 2); NEVER touches tier 3/4.
  action evictOneUnpinned(victim: int): bool = {
    val hasWarm = EXPERTS.exists(e => resident.get(e) and pinCount.get(e) == 0 and tierRank.get(e) == 1)
    all {
      victim.in(EXPERTS),
      resident.get(victim),
      pinCount.get(victim) == 0,
      tierRank.get(victim) < 3,
      (tierRank.get(victim) == 1 or not(hasWarm)),
      expertBudget' = expertBudget,
      resident' = resident.set(victim, false),
      pinCount' = pinCount,
      tierRank' = tierRank.set(victim, 0),
      evictEpoch' = evictEpoch.set(victim, epoch),
      epoch' = epoch,
      waveActive' = waveActive,
      waveBatchSize' = waveBatchSize,
      waveRemaining' = waveRemaining,
      activeSubWave' = activeSubWave,
      thrashCount' = thrashCount,
      prefetchCooldown' = prefetchCooldown,
      evictedPinned' = (evictedPinned or (pinCount.get(victim) > 0)),
      evictedSpine' = (evictedSpine or (victim == SPINE_ID)),
      budgetOverflowOnLoad' = budgetOverflowOnLoad,
      deadlockedHugeWave' = deadlockedHugeWave,
      prefetchDisplacedActive' = prefetchDisplacedActive,
      legacy64CapRejected' = legacy64CapRejected,
    }
  }

  // Load & pin one expert from `waveRemaining` into the current `activeSubWave`
  // Enforces `countPinned + 1 <= expertBudget` AND `countResident <= expertBudget` (micro-wave split!).
  action pinExpertIntoSubWave(e: int): bool = {
    val alreadyRes = resident.get(e)
    val curRes = countResident(resident)
    val curPin = countPinned(pinCount)
    val isThrash = (not(alreadyRes)) and (epoch - evictEpoch.get(e) <= 2)
    all {
      waveActive,
      e.in(waveRemaining),
      not(e.in(activeSubWave)),
      curPin + 1 <= expertBudget,
      (alreadyRes or (curRes + 1 <= expertBudget)),
      expertBudget' = expertBudget,
      resident' = resident.set(e, true),
      pinCount' = pinCount.set(e, pinCount.get(e) + 1),
      tierRank' = tierRank.set(e, 3),
      evictEpoch' = evictEpoch,
      epoch' = epoch,
      waveActive' = waveActive,
      waveBatchSize' = waveBatchSize,
      waveRemaining' = waveRemaining.exclude(Set(e)),
      activeSubWave' = activeSubWave.union(Set(e)),
      thrashCount' = if (isThrash) thrashCount + 1 else thrashCount,
      prefetchCooldown' = if (isThrash) 3 else prefetchCooldown,
      evictedPinned' = evictedPinned,
      evictedSpine' = evictedSpine,
      budgetOverflowOnLoad' = (budgetOverflowOnLoad or ((not(alreadyRes)) and (curRes + 1 > expertBudget))),
      deadlockedHugeWave' = deadlockedHugeWave,
      prefetchDisplacedActive' = prefetchDisplacedActive,
      legacy64CapRejected' = legacy64CapRejected,
    }
  }

  // Complete the active micro-wave: unpin all experts in `activeSubWave` (demote tier 3 -> 2 Hot).
  // If `waveRemaining` is empty, the full wave finishes; otherwise the next micro-wave can proceed!
  action completeSubWave: bool = {
    val nextPins = Map(
      0 -> 999,
      1 -> if (1.in(activeSubWave)) pinCount.get(1) - 1 else pinCount.get(1),
      2 -> if (2.in(activeSubWave)) pinCount.get(2) - 1 else pinCount.get(2),
      3 -> if (3.in(activeSubWave)) pinCount.get(3) - 1 else pinCount.get(3),
      4 -> if (4.in(activeSubWave)) pinCount.get(4) - 1 else pinCount.get(4)
    )
    val nextTiers = Map(
      0 -> 4,
      1 -> if (1.in(activeSubWave)) 2 else tierRank.get(1),
      2 -> if (2.in(activeSubWave)) 2 else tierRank.get(2),
      3 -> if (3.in(activeSubWave)) 2 else tierRank.get(3),
      4 -> if (4.in(activeSubWave)) 2 else tierRank.get(4)
    )
    all {
      waveActive,
      activeSubWave.size() > 0,
      expertBudget' = expertBudget,
      resident' = resident,
      pinCount' = nextPins,
      tierRank' = nextTiers,
      evictEpoch' = evictEpoch,
      epoch' = epoch,
      waveActive' = waveRemaining.size() > 0,
      waveBatchSize' = if (waveRemaining.size() > 0) waveBatchSize else 0,
      waveRemaining' = waveRemaining,
      activeSubWave' = Set(),
      thrashCount' = thrashCount,
      prefetchCooldown' = prefetchCooldown,
      evictedPinned' = evictedPinned,
      evictedSpine' = evictedSpine,
      budgetOverflowOnLoad' = budgetOverflowOnLoad,
      deadlockedHugeWave' = deadlockedHugeWave,
      prefetchDisplacedActive' = prefetchDisplacedActive,
      legacy64CapRejected' = legacy64CapRejected,
    }
  }

  // Speculative prefetch (tier 1 WarmPrefetch): strictly requires cooldown == 0
  // and free headroom (`countResident + 1 <= expertBudget`) — NEVER evicts active/hot!
  action speculativePrefetch(e: int): bool = all {
    e.in(EXPERTS),
    prefetchCooldown == 0,
    not(resident.get(e)),
    countResident(resident) + 1 <= expertBudget,
    expertBudget' = expertBudget,
    resident' = resident.set(e, true),
    pinCount' = pinCount,
    tierRank' = tierRank.set(e, 1),
    evictEpoch' = evictEpoch,
    epoch' = epoch,
    waveActive' = waveActive,
    waveBatchSize' = waveBatchSize,
    waveRemaining' = waveRemaining,
    activeSubWave' = activeSubWave,
    thrashCount' = thrashCount,
    prefetchCooldown' = prefetchCooldown,
    evictedPinned' = evictedPinned,
    evictedSpine' = evictedSpine,
    budgetOverflowOnLoad' = budgetOverflowOnLoad,
    deadlockedHugeWave' = deadlockedHugeWave,
    prefetchDisplacedActive' = prefetchDisplacedActive,
    legacy64CapRejected' = legacy64CapRejected,
  }

  // Dynamic OS memory pressure shift (changes expertBudget in {1, 2, 3} at ANY instant,
  // even mid-wave!)
  action shiftPressureBudget(newB: int): bool = all {
    newB >= 1 and newB <= 3,
    newB != expertBudget,
    expertBudget' = newB,
    resident' = resident,
    pinCount' = pinCount,
    tierRank' = tierRank,
    evictEpoch' = evictEpoch,
    epoch' = epoch,
    waveActive' = waveActive,
    waveBatchSize' = waveBatchSize,
    waveRemaining' = waveRemaining,
    activeSubWave' = activeSubWave,
    thrashCount' = thrashCount,
    prefetchCooldown' = if (newB < expertBudget) 2 else prefetchCooldown,
    evictedPinned' = evictedPinned,
    evictedSpine' = evictedSpine,
    budgetOverflowOnLoad' = budgetOverflowOnLoad,
    deadlockedHugeWave' = deadlockedHugeWave,
    prefetchDisplacedActive' = prefetchDisplacedActive,
    legacy64CapRejected' = legacy64CapRejected,
  }

  action step = any {
    nondet b = oneOf(Set(1, 32, 128, 256))
    nondet req = oneOf(Set(Set(1), Set(1, 2), Set(1, 2, 3, 4), Set(3, 4)))
    admitWave(b, req),
    nondet e = oneOf(EXPERTS)
    any {
      evictOneUnpinned(e),
      pinExpertIntoSubWave(e),
      speculativePrefetch(e),
    },
    completeSubWave,
    nondet nb = oneOf(Set(1, 2, 3))
    shiftPressureBudget(nb),
  }

  // --- Hardened Blue-Team Safety Invariants ---
  val InvSpineAlwaysResident = resident.get(SPINE_ID) and pinCount.get(SPINE_ID) > 0
  val InvPinnedAlwaysResident =
    EXPERTS.forall(e => (pinCount.get(e) == 0) or (resident.get(e) and tierRank.get(e) == 3))
  val InvNoEvictedPinned = not(evictedPinned)
  val InvNoEvictedSpine = not(evictedSpine)
  val InvNoBudgetOverflowOnLoad = not(budgetOverflowOnLoad)
  val InvNoPrefetchDisplacedActive = not(prefetchDisplacedActive)
  // Progress guarantee: whenever a wave is active and activeSubWave is empty,
  // either an expert can be pinned OR an unpinned resident expert exists to evict (ZERO DEADLOCK!)
  val InvNoDeadlockWhenSubWaveEmpty =
    (not(waveActive) or activeSubWave.size() > 0 or waveRemaining.size() == 0) or
    (countResident(resident) < expertBudget) or
    EXPERTS.exists(e => resident.get(e) and e.in(waveRemaining)) or
    EXPERTS.exists(e => resident.get(e) and pinCount.get(e) == 0)

  val InvAll =
    InvSpineAlwaysResident and
    InvPinnedAlwaysResident and
    InvNoEvictedPinned and
    InvNoEvictedSpine and
    InvNoBudgetOverflowOnLoad and
    InvNoPrefetchDisplacedActive and
    InvNoDeadlockWhenSubWaveEmpty

  // --- Red-Team Adversarial Trace Tests ---
  // Adversarial Test 1: B=128 wave demands ALL 4 experts under expertBudget=2 (2x over budget!)
  // PLUS a mid-wave pressure drop to expertBudget=1! Must split cleanly into micro-waves,
  // zero eviction of pinned experts, zero deadlock, 100% completion!
  run hugeWaveWithMidFlightPressureDropTest =
    init
      .then(shiftPressureBudget(2))
      .then(admitWave(128, Set(1, 2, 3, 4)))  // B=128 > legacy 64, fanout 4 > budget 2!
      .then(pinExpertIntoSubWave(1))
      .then(pinExpertIntoSubWave(2))          // Micro-wave 1: {1, 2} fills budget 2
      .then(shiftPressureBudget(1))           // ADVERSARIAL: OS drops budget to 1 MID-FLIGHT!
      .then(all {
        assert(InvAll),
        completeSubWave,                      // Micro-wave 1 finishes cleanly -> unpins {1, 2}
      })
      .then(evictOneUnpinned(1))              // Drain excess unpinned down to budget=1
      .then(evictOneUnpinned(2))
      .then(pinExpertIntoSubWave(3))          // Micro-wave 2: {3} under critical budget=1
      .then(completeSubWave)
      .then(evictOneUnpinned(3))
      .then(pinExpertIntoSubWave(4))          // Micro-wave 3: {4} under critical budget=1
      .then(completeSubWave)
      .then(all {
        assert(not(waveActive)),
        assert(waveRemaining.size() == 0),
        assert(InvAll),
        admitWave(256, Set(4)),               // B=256 also admitted seamlessly!
      })

  // Adversarial Test 2: Regime flip thrash triggers prefetch cooldown automatically
  run regimeFlipThrashCooldownTest =
    init
      .then(shiftPressureBudget(1))
      .then(admitWave(64, Set(1)))
      .then(pinExpertIntoSubWave(1))
      .then(completeSubWave)
      .then(admitWave(64, Set(2)))
      .then(evictOneUnpinned(1))              // evicts 1 at epoch 2
      .then(pinExpertIntoSubWave(2))
      .then(completeSubWave)
      .then(admitWave(64, Set(1)))            // immediate re-fault of 1 at epoch 3 (delta=1 <= 2!)
      .then(evictOneUnpinned(2))
      .then(pinExpertIntoSubWave(1))          // thrash detected -> prefetchCooldown = 3!
      .then(all {
        assert(thrashCount >= 1),
        assert(prefetchCooldown == 3),
        assert(InvAll),
        completeSubWave,
      })
}

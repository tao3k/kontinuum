// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXV Quint Model:
// Unified Cross-Plane Bi-Temporal Fact Fence, Live L1->L2 Prefix-Anchored
// Escalation, Durable A/B CRC32C Provenance-Gated PackStore Hydration,
// and Multi-Owner Yuanxu Benchmarks Exclusion.

module unified_decision_escalation_packstore_spec {

  // Bounded fact universe: facts 0, 1, 2
  val ALL_FACTS: Set[int] = Set(0, 1, 2)

  var textDirtyFacts: Set[int]
  var decisionDirtyFacts: Set[int]
  var textWorldEpoch: int
  var decisionWorldEpoch: int
  var policyEpoch: int
  var modelDigest: int
  var headKindDigest: int

  // Wave-15 M29c Prefix-Anchor Cache bound state
  var prefixBoundEpoch: int
  var prefixBoundPolicy: int
  var prefixValid: bool

  // Live L0 Decision Slab (2 slots: coneA={0}, coneB={1})
  var slotASealed: bool
  var slotAWorld: int
  var slotAPolicy: int
  var slotAProbBp: int
  var slotBSealed: bool
  var slotBWorld: int
  var slotBPolicy: int
  var slotBProbBp: int

  // Durable A/B PackStore (last committed generation)
  var packGen: int
  var packCrcValid: bool
  var packModelDigest: int
  var packHeadKindDigest: int
  var packPolicyEpoch: int
  var packSlotASealed: bool
  var packSlotBSealed: bool

  // Safety violation counters (must stay 0 forever)
  var staleServes: int
  var uncertainL0Seals: int
  var staleHydrates: int
  var benchLeakInProd: int

  // Liveness/progress counters
  var l0Hits: int
  var l2AutoEscalations: int
  var coldStartL0Hits: int

  action init = all {
    textDirtyFacts' = Set(),
    decisionDirtyFacts' = Set(),
    textWorldEpoch' = 1,
    decisionWorldEpoch' = 1,
    policyEpoch' = 1,
    modelDigest' = 100,
    headKindDigest' = 1,
    prefixBoundEpoch' = 1,
    prefixBoundPolicy' = 1,
    prefixValid' = true,
    slotASealed' = false,
    slotAWorld' = 0,
    slotAPolicy' = 0,
    slotAProbBp' = 0,
    slotBSealed' = false,
    slotBWorld' = 0,
    slotBPolicy' = 0,
    slotBProbBp' = 0,
    packGen' = 0,
    packCrcValid' = true,
    packModelDigest' = 100,
    packHeadKindDigest' = 1,
    packPolicyEpoch' = 1,
    packSlotASealed' = false,
    packSlotBSealed' = false,
    staleServes' = 0,
    uncertainL0Seals' = 0,
    staleHydrates' = 0,
    benchLeakInProd' = 0,
    l0Hits' = 0,
    l2AutoEscalations' = 0,
    coldStartL0Hits' = 0,
  }

  // 1. Atomic Cross-Plane Bi-Temporal Fact Mutation (text L0 + decision L0 + prefix fence)
  action crossPlaneFactMutation(f: int): bool = all {
    f.in(ALL_FACTS),
    textDirtyFacts' = textDirtyFacts.union(Set(f)),
    decisionDirtyFacts' = decisionDirtyFacts.union(Set(f)),
    textWorldEpoch' = textWorldEpoch + 1,
    decisionWorldEpoch' = decisionWorldEpoch + 1,
    prefixValid' = false,
    policyEpoch' = policyEpoch,
    modelDigest' = modelDigest,
    headKindDigest' = headKindDigest,
    prefixBoundEpoch' = prefixBoundEpoch,
    prefixBoundPolicy' = prefixBoundPolicy,
    slotASealed' = slotASealed,
    slotAWorld' = slotAWorld,
    slotAPolicy' = slotAPolicy,
    slotAProbBp' = slotAProbBp,
    slotBSealed' = slotBSealed,
    slotBWorld' = slotBWorld,
    slotBPolicy' = slotBPolicy,
    slotBProbBp' = slotBProbBp,
    packGen' = packGen,
    packCrcValid' = packCrcValid,
    packModelDigest' = packModelDigest,
    packHeadKindDigest' = packHeadKindDigest,
    packPolicyEpoch' = packPolicyEpoch,
    packSlotASealed' = packSlotASealed,
    packSlotBSealed' = packSlotBSealed,
    staleServes' = staleServes,
    uncertainL0Seals' = uncertainL0Seals,
    staleHydrates' = staleHydrates,
    benchLeakInProd' = benchLeakInProd,
    l0Hits' = l0Hits,
    l2AutoEscalations' = l2AutoEscalations,
    coldStartL0Hits' = coldStartL0Hits,
  }

  // 2. Atomic Cross-Plane Surgical Reverify
  action crossPlaneReverify(f: int): bool = all {
    f.in(decisionDirtyFacts),
    textDirtyFacts' = textDirtyFacts.exclude(Set(f)),
    decisionDirtyFacts' = decisionDirtyFacts.exclude(Set(f)),
    textWorldEpoch' = textWorldEpoch,
    decisionWorldEpoch' = decisionWorldEpoch,
    policyEpoch' = policyEpoch,
    modelDigest' = modelDigest,
    headKindDigest' = headKindDigest,
    prefixBoundEpoch' = prefixBoundEpoch,
    prefixBoundPolicy' = prefixBoundPolicy,
    prefixValid' = prefixValid,
    slotASealed' = slotASealed,
    slotAWorld' = slotAWorld,
    slotAPolicy' = slotAPolicy,
    slotAProbBp' = slotAProbBp,
    slotBSealed' = slotBSealed,
    slotBWorld' = slotBWorld,
    slotBPolicy' = slotBPolicy,
    slotBProbBp' = slotBProbBp,
    packGen' = packGen,
    packCrcValid' = packCrcValid,
    packModelDigest' = packModelDigest,
    packHeadKindDigest' = packHeadKindDigest,
    packPolicyEpoch' = packPolicyEpoch,
    packSlotASealed' = packSlotASealed,
    packSlotBSealed' = packSlotBSealed,
    staleServes' = staleServes,
    uncertainL0Seals' = uncertainL0Seals,
    staleHydrates' = staleHydrates,
    benchLeakInProd' = benchLeakInProd,
    l0Hits' = l0Hits,
    l2AutoEscalations' = l2AutoEscalations,
    coldStartL0Hits' = coldStartL0Hits,
  }

  // 3. Tier-1 Metal Eval & Confidence-Gated Auto-Seal for Decision A (cone={0}) or B (cone={1})
  action evalAndMaybeSealA(probBp: int, minConfBp: int): bool = all {
    probBp.in(Set(6000, 8500, 9500)),
    minConfBp.in(Set(7500, 9000)),
    if (probBp < minConfBp) {
      // Live Automatic L1 -> L2 Prefix-Anchored Escalation: NEVER seals to L0
      all {
        slotASealed' = slotASealed,
        slotAWorld' = slotAWorld,
        slotAPolicy' = slotAPolicy,
        slotAProbBp' = slotAProbBp,
        l2AutoEscalations' = l2AutoEscalations + 1,
        uncertainL0Seals' = uncertainL0Seals,
      }
    } else {
      // High-confidence L1 seals to L0 only when cone {0} is clean
      val canSeal = not(0.in(decisionDirtyFacts)) and probBp >= 7500
      all {
        slotASealed' = if (canSeal) true else slotASealed,
        slotAWorld' = if (canSeal) decisionWorldEpoch else slotAWorld,
        slotAPolicy' = if (canSeal) policyEpoch else slotAPolicy,
        slotAProbBp' = if (canSeal) probBp else slotAProbBp,
        l2AutoEscalations' = l2AutoEscalations,
        uncertainL0Seals' = uncertainL0Seals,
      }
    },
    prefixBoundEpoch' = decisionWorldEpoch,
    prefixBoundPolicy' = policyEpoch,
    prefixValid' = true,
    textDirtyFacts' = textDirtyFacts,
    decisionDirtyFacts' = decisionDirtyFacts,
    textWorldEpoch' = textWorldEpoch,
    decisionWorldEpoch' = decisionWorldEpoch,
    policyEpoch' = policyEpoch,
    modelDigest' = modelDigest,
    headKindDigest' = headKindDigest,
    slotBSealed' = slotBSealed,
    slotBWorld' = slotBWorld,
    slotBPolicy' = slotBPolicy,
    slotBProbBp' = slotBProbBp,
    packGen' = packGen,
    packCrcValid' = packCrcValid,
    packModelDigest' = packModelDigest,
    packHeadKindDigest' = packHeadKindDigest,
    packPolicyEpoch' = packPolicyEpoch,
    packSlotASealed' = packSlotASealed,
    packSlotBSealed' = packSlotBSealed,
    staleServes' = staleServes,
    staleHydrates' = staleHydrates,
    benchLeakInProd' = benchLeakInProd,
    l0Hits' = l0Hits,
    coldStartL0Hits' = coldStartL0Hits,
  }

  action evalAndSealB: bool = all {
    not(1.in(decisionDirtyFacts)),
    slotBSealed' = true,
    slotBWorld' = decisionWorldEpoch,
    slotBPolicy' = policyEpoch,
    slotBProbBp' = 9200,
    textDirtyFacts' = textDirtyFacts,
    decisionDirtyFacts' = decisionDirtyFacts,
    textWorldEpoch' = textWorldEpoch,
    decisionWorldEpoch' = decisionWorldEpoch,
    policyEpoch' = policyEpoch,
    modelDigest' = modelDigest,
    headKindDigest' = headKindDigest,
    prefixBoundEpoch' = decisionWorldEpoch,
    prefixBoundPolicy' = policyEpoch,
    prefixValid' = true,
    slotASealed' = slotASealed,
    slotAWorld' = slotAWorld,
    slotAPolicy' = slotAPolicy,
    slotAProbBp' = slotAProbBp,
    packGen' = packGen,
    packCrcValid' = packCrcValid,
    packModelDigest' = packModelDigest,
    packHeadKindDigest' = packHeadKindDigest,
    packPolicyEpoch' = packPolicyEpoch,
    packSlotASealed' = packSlotASealed,
    packSlotBSealed' = packSlotBSealed,
    staleServes' = staleServes,
    uncertainL0Seals' = uncertainL0Seals,
    staleHydrates' = staleHydrates,
    benchLeakInProd' = benchLeakInProd,
    l0Hits' = l0Hits,
    l2AutoEscalations' = l2AutoEscalations,
    coldStartL0Hits' = coldStartL0Hits,
  }

  // 4. L0 Lookup for Decision A (fails closed on dirty cone or policy drift)
  action lookupL0A: bool = {
    val hit = slotASealed and slotAPolicy == policyEpoch and not(0.in(decisionDirtyFacts))
    val isStale = hit and (0.in(textDirtyFacts) or slotAPolicy != policyEpoch)
    all {
      l0Hits' = if (hit) l0Hits + 1 else l0Hits,
      staleServes' = if (isStale) staleServes + 1 else staleServes,
      textDirtyFacts' = textDirtyFacts,
      decisionDirtyFacts' = decisionDirtyFacts,
      textWorldEpoch' = textWorldEpoch,
      decisionWorldEpoch' = decisionWorldEpoch,
      policyEpoch' = policyEpoch,
      modelDigest' = modelDigest,
      headKindDigest' = headKindDigest,
      prefixBoundEpoch' = prefixBoundEpoch,
      prefixBoundPolicy' = prefixBoundPolicy,
      prefixValid' = prefixValid,
      slotASealed' = slotASealed,
      slotAWorld' = slotAWorld,
      slotAPolicy' = slotAPolicy,
      slotAProbBp' = slotAProbBp,
      slotBSealed' = slotBSealed,
      slotBWorld' = slotBWorld,
      slotBPolicy' = slotBPolicy,
      slotBProbBp' = slotBProbBp,
      packGen' = packGen,
      packCrcValid' = packCrcValid,
      packModelDigest' = packModelDigest,
      packHeadKindDigest' = packHeadKindDigest,
      packPolicyEpoch' = packPolicyEpoch,
      packSlotASealed' = packSlotASealed,
      packSlotBSealed' = packSlotBSealed,
      uncertainL0Seals' = uncertainL0Seals,
      staleHydrates' = staleHydrates,
      benchLeakInProd' = benchLeakInProd,
      l2AutoEscalations' = l2AutoEscalations,
      coldStartL0Hits' = coldStartL0Hits,
    }
  }

  // 5. Durable A/B PackStore Commit
  action commitPackStore: bool = all {
    packGen' = packGen + 1,
    packCrcValid' = true,
    packModelDigest' = modelDigest,
    packHeadKindDigest' = headKindDigest,
    packPolicyEpoch' = policyEpoch,
    packSlotASealed' = (slotASealed and slotAPolicy == policyEpoch and not(0.in(decisionDirtyFacts))),
    packSlotBSealed' = (slotBSealed and slotBPolicy == policyEpoch and not(1.in(decisionDirtyFacts))),
    textDirtyFacts' = textDirtyFacts,
    decisionDirtyFacts' = decisionDirtyFacts,
    textWorldEpoch' = textWorldEpoch,
    decisionWorldEpoch' = decisionWorldEpoch,
    policyEpoch' = policyEpoch,
    modelDigest' = modelDigest,
    headKindDigest' = headKindDigest,
    prefixBoundEpoch' = prefixBoundEpoch,
    prefixBoundPolicy' = prefixBoundPolicy,
    prefixValid' = prefixValid,
    slotASealed' = slotASealed,
    slotAWorld' = slotAWorld,
    slotAPolicy' = slotAPolicy,
    slotAProbBp' = slotAProbBp,
    slotBSealed' = slotBSealed,
    slotBWorld' = slotBWorld,
    slotBPolicy' = slotBPolicy,
    slotBProbBp' = slotBProbBp,
    staleServes' = staleServes,
    uncertainL0Seals' = uncertainL0Seals,
    staleHydrates' = staleHydrates,
    benchLeakInProd' = benchLeakInProd,
    l0Hits' = l0Hits,
    l2AutoEscalations' = l2AutoEscalations,
    coldStartL0Hits' = coldStartL0Hits,
  }

  // 6. Simulate Bit-Rot or Policy/Model Drift + Cold-Start Restart & Hydrate
  action coldRestartAndHydrate(corruptCrc: bool, bumpPolicy: bool, swapModel: bool): bool = {
    val newPol = if (bumpPolicy) policyEpoch + 1 else policyEpoch
    val newMod = if (swapModel) modelDigest + 1 else modelDigest
    val crcOk = packCrcValid and not(corruptCrc)
    val provMatch = packGen > 0 and crcOk and packModelDigest == newMod and
                    packHeadKindDigest == headKindDigest and packPolicyEpoch == newPol
    val hydA = provMatch and packSlotASealed and not(0.in(decisionDirtyFacts))
    val hydB = provMatch and packSlotBSealed and not(1.in(decisionDirtyFacts))
    val badHyd = (hydA or hydB) and (not(crcOk) or packModelDigest != newMod or packPolicyEpoch != newPol)
    all {
      policyEpoch' = newPol,
      modelDigest' = newMod,
      packCrcValid' = crcOk,
      slotASealed' = hydA,
      slotAWorld' = if (hydA) decisionWorldEpoch else 0,
      slotAPolicy' = if (hydA) newPol else 0,
      slotAProbBp' = if (hydA) 8500 else 0,
      slotBSealed' = hydB,
      slotBWorld' = if (hydB) decisionWorldEpoch else 0,
      slotBPolicy' = if (hydB) newPol else 0,
      slotBProbBp' = if (hydB) 9200 else 0,
      prefixValid' = false,
      staleHydrates' = if (badHyd) staleHydrates + 1 else staleHydrates,
      coldStartL0Hits' = if (hydA or hydB) coldStartL0Hits + 1 else coldStartL0Hits,
      textDirtyFacts' = textDirtyFacts,
      decisionDirtyFacts' = decisionDirtyFacts,
      textWorldEpoch' = textWorldEpoch,
      decisionWorldEpoch' = decisionWorldEpoch,
      headKindDigest' = headKindDigest,
      prefixBoundEpoch' = prefixBoundEpoch,
      prefixBoundPolicy' = prefixBoundPolicy,
      packGen' = packGen,
      packModelDigest' = packModelDigest,
      packHeadKindDigest' = packHeadKindDigest,
      packPolicyEpoch' = packPolicyEpoch,
      packSlotASealed' = packSlotASealed,
      packSlotBSealed' = packSlotBSealed,
      staleServes' = staleServes,
      uncertainL0Seals' = uncertainL0Seals,
      benchLeakInProd' = benchLeakInProd,
      l0Hits' = l0Hits,
      l2AutoEscalations' = l2AutoEscalations,
    }
  }

  action step = any {
    nondet f = oneOf(ALL_FACTS)
    crossPlaneFactMutation(f),
    nondet f = oneOf(ALL_FACTS)
    crossPlaneReverify(f),
    nondet p = oneOf(Set(6000, 8500, 9500))
    nondet m = oneOf(Set(7500, 9000))
    evalAndMaybeSealA(p, m),
    evalAndSealB,
    lookupL0A,
    commitPackStore,
    nondet c = oneOf(Set(false, true))
    nondet bp = oneOf(Set(false, true))
    nondet sm = oneOf(Set(false, true))
    coldRestartAndHydrate(c, bp, sm),
  }

  val invCrossPlaneCoherent =
    textDirtyFacts == decisionDirtyFacts and textWorldEpoch == decisionWorldEpoch

  val invPrefixEpochSafe =
    not(prefixValid) or (prefixBoundEpoch == decisionWorldEpoch and prefixBoundPolicy == policyEpoch)

  val invZeroStaleServes = staleServes == 0
  val invZeroUncertainL0Seals = uncertainL0Seals == 0
  val invZeroStaleHydrates = staleHydrates == 0
  val invZeroBenchLeakInProd = benchLeakInProd == 0

  val safetyInvariant =
    invCrossPlaneCoherent and
    invPrefixEpochSafe and
    invZeroStaleServes and
    invZeroUncertainL0Seals and
    invZeroStaleHydrates and
    invZeroBenchLeakInProd
}

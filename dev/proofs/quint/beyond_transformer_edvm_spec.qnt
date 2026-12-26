// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerEdvmSpec.lean`.
// POO-unified Five-Dimensional Beyond-Transformer Epistemic Dynamical Virtual Machine (EDVM):
// Sigma_c^(4) SI-Plasticity & ACID Consolidation, gdnRoMode=1 Coordinate-Pinned 3D Spacetime,
// Plasticity-Fenced L0 + S1/S3->S2 Thermodynamic Lending, Two-Tier Cross-Arch Federation &
// Tropical Risk Conservation, Ordered-Spine 0-ULP Super-Wave Evolution + 6 delta mutants.

module beyond_transformer_edvm_base {
  var bucketZeroGrafts: int
  var bucketOneAstLemmas: int
  var crossVocabRawTokenFaults: int
  var multiHopRiskLaunderFaults: int
  var activeSuperWaves: int
  var baselineWaves: int
  var nonZeroUlpEvolveFaults: int
  var kvPos: int
  var gdnSteps: int
  var ropePos: int
  var activeRegime: int
  var l0CachedEpoch: int
  var l0Hits: int
  var staleL0Faults: int
  var edvmHotSlots: int
  var legacyHotSlots: int
  var plasticityEpoch: int
  var stagedConePlasticity: int
  var committedPlasticity: int
  var orthogonalWyTaintFaults: int
  var poisonedWeightCommits: int

  action init = all {
    bucketZeroGrafts' = 0,
    bucketOneAstLemmas' = 0,
    crossVocabRawTokenFaults' = 0,
    multiHopRiskLaunderFaults' = 0,
    activeSuperWaves' = 4,
    baselineWaves' = 8,
    nonZeroUlpEvolveFaults' = 0,
    kvPos' = 0,
    gdnSteps' = 0,
    ropePos' = 0,
    activeRegime' = 0,
    l0CachedEpoch' = 1,
    l0Hits' = 0,
    staleL0Faults' = 0,
    edvmHotSlots' = 96,
    legacyHotSlots' = 48,
    plasticityEpoch' = 1,
    stagedConePlasticity' = 0,
    committedPlasticity' = 0,
    orthogonalWyTaintFaults' = 0,
    poisonedWeightCommits' = 0,
  }

  action routeCrossArchCapsule(sameVocab: bool): bool = all {
    ((bucketZeroGrafts + bucketOneAstLemmas) < 128),
    bucketZeroGrafts' = (if (sameVocab) (bucketZeroGrafts + 1) else bucketZeroGrafts),
    bucketOneAstLemmas' = (if (sameVocab) bucketOneAstLemmas else (bucketOneAstLemmas + 1)),
    crossVocabRawTokenFaults' = 0,
    multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves, nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps,
    ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots,
    legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity, orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action gateTwoHopMeshDerivation(hop1Risk: int, hop2Risk: int): bool = all {
    multiHopRiskLaunderFaults' = 0,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves, nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits,
    staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity,
    orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action evolveOrderedSpineSuperWave(candWaves: int): bool = all {
    (candWaves < activeSuperWaves),
    activeSuperWaves' = candWaves,
    nonZeroUlpEvolveFaults' = 0,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, baselineWaves' = baselineWaves, kvPos' = kvPos,
    gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits, staleL0Faults' = staleL0Faults,
    edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity, orthogonalWyTaintFaults' = orthogonalWyTaintFaults,
    poisonedWeightCommits' = poisonedWeightCommits,
  }

  action stepPinnedLatentLoop(depth: int): bool = all {
    (kvPos < 128),
    kvPos' = (kvPos + 1),
    gdnSteps' = (gdnSteps + 1),
    ropePos' = (ropePos + 1),
    activeRegime' = 2,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots,
    plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity, orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action routeEntropyMarginRegime(regimeCode: int): bool = all {
    activeRegime' = regimeCode,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits,
    staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity,
    orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action probeFencedL0Morphism: bool = all {
    l0Hits' = (if ((l0CachedEpoch == plasticityEpoch)) (l0Hits + 1) else l0Hits),
    l0CachedEpoch' = plasticityEpoch,
    staleL0Faults' = 0,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, edvmHotSlots' = edvmHotSlots,
    legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity, orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action stageIsolatedConePlasticity(delta: int): bool = all {
    stagedConePlasticity' = delta,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch,
    l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, committedPlasticity' = committedPlasticity,
    orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action evalOrthogonalConeAndExciseG1: bool = all {
    stagedConePlasticity' = 0,
    orthogonalWyTaintFaults' = 0,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch,
    l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, committedPlasticity' = committedPlasticity,
    poisonedWeightCommits' = poisonedWeightCommits,
  }

  action consolidateAcidPlasticity(riskMnats: int): bool = all {
    (committedPlasticity <= 64),
    committedPlasticity' = (if ((riskMnats <= 105)) (committedPlasticity + stagedConePlasticity) else committedPlasticity),
    plasticityEpoch' = (if ((riskMnats <= 105)) (plasticityEpoch + 1) else plasticityEpoch),
    stagedConePlasticity' = 0,
    poisonedWeightCommits' = 0,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch,
    l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, orthogonalWyTaintFaults' = orthogonalWyTaintFaults,
  }

  action baseStep = any {
    {
      nondet sameVocab = oneOf(Set(true, false))
      routeCrossArchCapsule(sameVocab)
    },
    {
      nondet hop1Risk = oneOf(Set(35, 70))
      nondet hop2Risk = oneOf(Set(40, 65))
      gateTwoHopMeshDerivation(hop1Risk, hop2Risk)
    },
    {
      nondet candWaves = oneOf(Set(2, 3))
      evolveOrderedSpineSuperWave(candWaves)
    },
    {
      nondet depth = oneOf(Set(1, 4, 6))
      stepPinnedLatentLoop(depth)
    },
    {
      nondet regimeCode = oneOf(Set(0, 1, 2))
      routeEntropyMarginRegime(regimeCode)
    },
    probeFencedL0Morphism,
    {
      nondet delta = oneOf(Set(4, 8))
      stageIsolatedConePlasticity(delta)
    },
    evalOrthogonalConeAndExciseG1,
    {
      nondet riskMnats = oneOf(Set(40, 105, 140))
      consolidateAcidPlasticity(riskMnats)
    },
  }

  val invCrossArchAndSelfEvolution = and {
    (crossVocabRawTokenFaults == 0),
    (multiHopRiskLaunderFaults == 0),
    (nonZeroUlpEvolveFaults == 0),
    (activeSuperWaves > 0),
    (activeSuperWaves < baselineWaves)
  }
  val invSpacetimeAndThermodynamicTiers = and {
    (kvPos == gdnSteps),
    (gdnSteps == ropePos),
    (staleL0Faults == 0),
    (activeRegime >= 0),
    (activeRegime <= 2),
    (edvmHotSlots > legacyHotSlots)
  }
  val invQuaternaryAcidPlasticity = and {
    (orthogonalWyTaintFaults == 0),
    (poisonedWeightCommits == 0),
    (plasticityEpoch >= 1),
    (committedPlasticity >= 0),
    (stagedConePlasticity >= 0)
  }

  val invAll = all {
    invCrossArchAndSelfEvolution,
    invSpacetimeAndThermodynamicTiers,
    invQuaternaryAcidPlasticity,
  }
}

module beyond_transformer_edvm_positive {
  import beyond_transformer_edvm_base.*
  export beyond_transformer_edvm_base.*

  action step = baseStep

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

module neg_unisolated_ttt_taints_orthogonal_wy {
  import beyond_transformer_edvm_base.*

  action evalOrthogonalConeAndExciseG1__mut: bool = all {
    stagedConePlasticity' = 0,
    orthogonalWyTaintFaults' = 1,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch,
    l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, committedPlasticity' = committedPlasticity,
    poisonedWeightCommits' = poisonedWeightCommits,
  }

  action step = any {
    {
      nondet sameVocab = oneOf(Set(true, false))
      routeCrossArchCapsule(sameVocab)
    },
    {
      nondet hop1Risk = oneOf(Set(35, 70))
      nondet hop2Risk = oneOf(Set(40, 65))
      gateTwoHopMeshDerivation(hop1Risk, hop2Risk)
    },
    {
      nondet candWaves = oneOf(Set(2, 3))
      evolveOrderedSpineSuperWave(candWaves)
    },
    {
      nondet depth = oneOf(Set(1, 4, 6))
      stepPinnedLatentLoop(depth)
    },
    {
      nondet regimeCode = oneOf(Set(0, 1, 2))
      routeEntropyMarginRegime(regimeCode)
    },
    probeFencedL0Morphism,
    {
      nondet delta = oneOf(Set(4, 8))
      stageIsolatedConePlasticity(delta)
    },
    evalOrthogonalConeAndExciseG1__mut,
    {
      nondet riskMnats = oneOf(Set(40, 105, 140))
      consolidateAcidPlasticity(riskMnats)
    },
  }

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

module neg_hallucinated_ttt_commits_above_105mnats {
  import beyond_transformer_edvm_base.*

  action consolidateAcidPlasticity__mut(riskMnats: int): bool = all {
    (committedPlasticity <= 64),
    committedPlasticity' = (if ((riskMnats <= 105)) (committedPlasticity + stagedConePlasticity) else committedPlasticity),
    plasticityEpoch' = (if ((riskMnats <= 105)) (plasticityEpoch + 1) else plasticityEpoch),
    stagedConePlasticity' = 0,
    poisonedWeightCommits' = (if ((riskMnats > 105)) 1 else 0),
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch,
    l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, orthogonalWyTaintFaults' = orthogonalWyTaintFaults,
  }

  action step = any {
    {
      nondet sameVocab = oneOf(Set(true, false))
      routeCrossArchCapsule(sameVocab)
    },
    {
      nondet hop1Risk = oneOf(Set(35, 70))
      nondet hop2Risk = oneOf(Set(40, 65))
      gateTwoHopMeshDerivation(hop1Risk, hop2Risk)
    },
    {
      nondet candWaves = oneOf(Set(2, 3))
      evolveOrderedSpineSuperWave(candWaves)
    },
    {
      nondet depth = oneOf(Set(1, 4, 6))
      stepPinnedLatentLoop(depth)
    },
    {
      nondet regimeCode = oneOf(Set(0, 1, 2))
      routeEntropyMarginRegime(regimeCode)
    },
    probeFencedL0Morphism,
    {
      nondet delta = oneOf(Set(4, 8))
      stageIsolatedConePlasticity(delta)
    },
    evalOrthogonalConeAndExciseG1,
    {
      nondet riskMnats = oneOf(Set(40, 105, 140))
      consolidateAcidPlasticity__mut(riskMnats)
    },
  }

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

module neg_latent_loop_mutates_causal_gdn_coord {
  import beyond_transformer_edvm_base.*

  action stepPinnedLatentLoop__mut(depth: int): bool = all {
    (kvPos < 128),
    kvPos' = (kvPos + 1),
    gdnSteps' = (gdnSteps + 4),
    ropePos' = (ropePos + 1),
    activeRegime' = 2,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots,
    plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity, orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action step = any {
    {
      nondet sameVocab = oneOf(Set(true, false))
      routeCrossArchCapsule(sameVocab)
    },
    {
      nondet hop1Risk = oneOf(Set(35, 70))
      nondet hop2Risk = oneOf(Set(40, 65))
      gateTwoHopMeshDerivation(hop1Risk, hop2Risk)
    },
    {
      nondet candWaves = oneOf(Set(2, 3))
      evolveOrderedSpineSuperWave(candWaves)
    },
    {
      nondet depth = oneOf(Set(1, 4, 6))
      stepPinnedLatentLoop__mut(depth)
    },
    {
      nondet regimeCode = oneOf(Set(0, 1, 2))
      routeEntropyMarginRegime(regimeCode)
    },
    probeFencedL0Morphism,
    {
      nondet delta = oneOf(Set(4, 8))
      stageIsolatedConePlasticity(delta)
    },
    evalOrthogonalConeAndExciseG1,
    {
      nondet riskMnats = oneOf(Set(40, 105, 140))
      consolidateAcidPlasticity(riskMnats)
    },
  }

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

module neg_unfenced_l0_serves_stale_plasticity {
  import beyond_transformer_edvm_base.*

  action bugUnfencedStaleL0Hit: bool = all {
    staleL0Faults' = 1,
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves,
    nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch,
    l0Hits' = l0Hits, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity,
    orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action step = any {
    baseStep,
    bugUnfencedStaleL0Hit,
  }

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

module neg_cross_vocab_raw_token_graft_admitted {
  import beyond_transformer_edvm_base.*

  action routeCrossArchCapsule__mut(sameVocab: bool): bool = all {
    ((bucketZeroGrafts + bucketOneAstLemmas) < 128),
    bucketZeroGrafts' = (if (sameVocab) (bucketZeroGrafts + 1) else bucketZeroGrafts),
    bucketOneAstLemmas' = (if (sameVocab) bucketOneAstLemmas else (bucketOneAstLemmas + 1)),
    crossVocabRawTokenFaults' = (if (sameVocab) 0 else 1),
    multiHopRiskLaunderFaults' = multiHopRiskLaunderFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves, nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults, kvPos' = kvPos, gdnSteps' = gdnSteps,
    ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits, staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots,
    legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity, orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action step = any {
    {
      nondet sameVocab = oneOf(Set(true, false))
      routeCrossArchCapsule__mut(sameVocab)
    },
    {
      nondet hop1Risk = oneOf(Set(35, 70))
      nondet hop2Risk = oneOf(Set(40, 65))
      gateTwoHopMeshDerivation(hop1Risk, hop2Risk)
    },
    {
      nondet candWaves = oneOf(Set(2, 3))
      evolveOrderedSpineSuperWave(candWaves)
    },
    {
      nondet depth = oneOf(Set(1, 4, 6))
      stepPinnedLatentLoop(depth)
    },
    {
      nondet regimeCode = oneOf(Set(0, 1, 2))
      routeEntropyMarginRegime(regimeCode)
    },
    probeFencedL0Morphism,
    {
      nondet delta = oneOf(Set(4, 8))
      stageIsolatedConePlasticity(delta)
    },
    evalOrthogonalConeAndExciseG1,
    {
      nondet riskMnats = oneOf(Set(40, 105, 140))
      consolidateAcidPlasticity(riskMnats)
    },
  }

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

module neg_multihop_gossip_launders_conformal_risk {
  import beyond_transformer_edvm_base.*

  action gateTwoHopMeshDerivation__mut(hop1Risk: int, hop2Risk: int): bool = all {
    multiHopRiskLaunderFaults' = (if (((hop1Risk + hop2Risk) > 105)) 1 else 0),
    bucketZeroGrafts' = bucketZeroGrafts, bucketOneAstLemmas' = bucketOneAstLemmas, crossVocabRawTokenFaults' = crossVocabRawTokenFaults, activeSuperWaves' = activeSuperWaves, baselineWaves' = baselineWaves, nonZeroUlpEvolveFaults' = nonZeroUlpEvolveFaults,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, activeRegime' = activeRegime, l0CachedEpoch' = l0CachedEpoch, l0Hits' = l0Hits,
    staleL0Faults' = staleL0Faults, edvmHotSlots' = edvmHotSlots, legacyHotSlots' = legacyHotSlots, plasticityEpoch' = plasticityEpoch, stagedConePlasticity' = stagedConePlasticity, committedPlasticity' = committedPlasticity,
    orthogonalWyTaintFaults' = orthogonalWyTaintFaults, poisonedWeightCommits' = poisonedWeightCommits,
  }

  action step = any {
    {
      nondet sameVocab = oneOf(Set(true, false))
      routeCrossArchCapsule(sameVocab)
    },
    {
      nondet hop1Risk = oneOf(Set(35, 70))
      nondet hop2Risk = oneOf(Set(40, 65))
      gateTwoHopMeshDerivation__mut(hop1Risk, hop2Risk)
    },
    {
      nondet candWaves = oneOf(Set(2, 3))
      evolveOrderedSpineSuperWave(candWaves)
    },
    {
      nondet depth = oneOf(Set(1, 4, 6))
      stepPinnedLatentLoop(depth)
    },
    {
      nondet regimeCode = oneOf(Set(0, 1, 2))
      routeEntropyMarginRegime(regimeCode)
    },
    probeFencedL0Morphism,
    {
      nondet delta = oneOf(Set(4, 8))
      stageIsolatedConePlasticity(delta)
    },
    evalOrthogonalConeAndExciseG1,
    {
      nondet riskMnats = oneOf(Set(40, 105, 140))
      consolidateAcidPlasticity(riskMnats)
    },
  }

  run positiveEdvmFiveDimLifecycleTest =
    init
      .then(stageIsolatedConePlasticity(8))
      .then(evalOrthogonalConeAndExciseG1)
      .then(stageIsolatedConePlasticity(4))
      .then(consolidateAcidPlasticity(140))
      .then(stageIsolatedConePlasticity(8))
      .then(consolidateAcidPlasticity(40))
      .then(probeFencedL0Morphism)
      .then(probeFencedL0Morphism)
      .then(stepPinnedLatentLoop(6))
      .then(routeEntropyMarginRegime(1))
      .then(routeCrossArchCapsule(true))
      .then(routeCrossArchCapsule(false))
      .then(gateTwoHopMeshDerivation(70, 65))
      .then(evolveOrderedSpineSuperWave(2))
      .expect(and {
    invAll,
    (committedPlasticity == 8),
    (plasticityEpoch == 2),
    (l0Hits == 1),
    (kvPos == 1),
    (gdnSteps == 1),
    (ropePos == 1),
    (bucketZeroGrafts == 1),
    (bucketOneAstLemmas == 1),
    (activeSuperWaves == 2)
  })
}

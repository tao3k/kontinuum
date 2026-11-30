// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/// Adversarial Negative-Control Mutants for Quint Spec #9 (`lineage_batched_attention`).
/// Every mutant injects a concrete implementation bug and MUST violate its targeted invariant.
module lineage_batched_attention_adversarial {
  import lineage_batched_attention.* from "./lineage_batched_attention"

  /// Mutant 1: Invalidate shared spine without GPU pin protection (zeroes shared refcounts mid-flight).
  action buggyForceFreeOnInvalidation: bool = all {
    gpuInFlight,
    spineLive,
    spineLive' = false,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = gpuInFlight,
    gpuPinnedSeqs' = gpuPinnedSeqs,
    gpuPinnedSlabs' = gpuPinnedSlabs,
    slabRefcount' = ALL_SLABS.mapBy(s => if (SHARED_SLABS.contains(s)) 0 else slabRefcount.get(s)),
    kvReadCount' = kvReadCount,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = prefixHomogeneous,
    zeroUlpOrderOk' = zeroUlpOrderOk,
  }

  /// Mutant 2: Retire GPU batch without decrementing pinned slab refcounts (slab leak!).
  action buggyLeakOnGpuRetire: bool = all {
    gpuInFlight,
    spineLive' = spineLive,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = false,
    gpuPinnedSeqs' = Set(),
    gpuPinnedSlabs' = SEQS.mapBy(_ => Set()),
    slabRefcount' = slabRefcount,
    kvReadCount' = kvReadCount,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = prefixHomogeneous,
    zeroUlpOrderOk' = zeroUlpOrderOk,
  }

  /// Mutant 3: Cluster sequence with mismatched prefix block into the shared lineage group.
  action buggyHeterogeneousCluster: bool = all {
    not(gpuInFlight),
    spineLive' = spineLive,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = gpuInFlight,
    gpuPinnedSeqs' = gpuPinnedSeqs,
    gpuPinnedSlabs' = gpuPinnedSlabs,
    slabRefcount' = slabRefcount,
    kvReadCount' = kvReadCount,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = false,
    zeroUlpOrderOk' = zeroUlpOrderOk,
  }

  /// Mutant 4: Include partial tail block (`pos < 16*P - 1`) in Phase 1 full-slab pass (breaks 0-ULP).
  action buggyPartialTailInPhase1: bool = all {
    not(gpuInFlight),
    spineLive' = spineLive,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = gpuInFlight,
    gpuPinnedSeqs' = gpuPinnedSeqs,
    gpuPinnedSlabs' = gpuPinnedSlabs,
    slabRefcount' = slabRefcount,
    kvReadCount' = kvReadCount,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = prefixHomogeneous,
    zeroUlpOrderOk' = false,
  }

  /// Mutant 5: Phase 2 re-scans `[0..P)` instead of resuming at `P` (double-counted prefix + extra reads).
  action buggyDoubleScanPrefix: bool = all {
    not(gpuInFlight),
    spineLive' = spineLive,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = gpuInFlight,
    gpuPinnedSeqs' = gpuPinnedSeqs,
    gpuPinnedSlabs' = gpuPinnedSlabs,
    slabRefcount' = slabRefcount,
    kvReadCount' = naiveReadCount + 2,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = prefixHomogeneous,
    zeroUlpOrderOk' = false,
  }

  /// Mutant 6: Redundant per-member shared-prefix reads exceed naive bound.
  action buggyExceedBandwidthBound: bool = all {
    not(gpuInFlight),
    spineLive' = spineLive,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = gpuInFlight,
    gpuPinnedSeqs' = gpuPinnedSeqs,
    gpuPinnedSlabs' = gpuPinnedSlabs,
    slabRefcount' = slabRefcount,
    kvReadCount' = naiveReadCount + 1,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = prefixHomogeneous,
    zeroUlpOrderOk' = zeroUlpOrderOk,
  }

  run mutant1_ForceFreeInFlightBreaksNoUafTest = {
    init
      .then(spawnSharedSeq(1))
      .then(submitLineageBatch)
      .then(buggyForceFreeOnInvalidation)
      .expect(not(invNoGpuUafOnInvalidation))
  }

  run mutant2_LeakOnRetireBreaksConservationTest = {
    init
      .then(spawnSharedSeq(1))
      .then(submitLineageBatch)
      .then(buggyLeakOnGpuRetire)
      .expect(not(invLineageRefcountConservation))
  }

  run mutant3_HeterogeneousClusterBreaksHomogeneityTest = {
    init
      .then(spawnSharedSeq(1))
      .then(buggyHeterogeneousCluster)
      .expect(not(invLineagePrefixHomogeneity))
  }

  run mutant4_PartialTailBreaksZeroUlpTest = {
    init
      .then(spawnSharedSeq(1))
      .then(buggyPartialTailInPhase1)
      .expect(not(invLineageZeroUlpOrder))
  }

  run mutant5_DoubleScanBreaksOrderAndBandwidthTest = {
    init
      .then(spawnSharedSeq(1))
      .then(buggyDoubleScanPrefix)
      .expect(not(invLineageZeroUlpOrder) and not(invSharedKvBandwidthBound))
  }

  run mutant6_ExcessReadsBreaksBandwidthBoundTest = {
    init
      .then(spawnSharedSeq(1))
      .then(buggyExceedBandwidthBound)
      .expect(not(invSharedKvBandwidthBound))
  }
}

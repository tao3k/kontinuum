// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Mutants (6/6) for Quint Spec #26 (`mla_latent_sparse_moe`).

module mla_latent_sparse_moe_adversarial {
  import mla_latent_sparse_moe.* from "./mla_latent_sparse_moe"

  // Mutant A: aliases an MLA sequence onto a PagedKV slab (state_kind mismatch).
  action buggyAliasPagedKvSlab(sid: int, bid: int): bool = all {
    not(seqActive.get(sid)),
    slabRef.get(bid) == 0,
    seqActive' = seqActive.set(sid, true),
    seqStateKind' = seqStateKind.set(sid, STATE_MLA_LATENT),
    seqSlabs' = seqSlabs.set(sid, Set(bid)),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set(0, 1)),
    seqRoutedCount' = seqRoutedCount.set(sid, TOP_K),
    slabRef' = slabRef.set(bid, 1),
    slabStateKind' = slabStateKind.set(bid, STATE_PAGED_KV),
    slabLatentDim' = slabLatentDim.set(bid, LATENT_DIM),
    stateAliasViolations' = stateAliasViolations + 1,
    batchOrderViolations' = batchOrderViolations,
  }

  // Mutant B: writes a truncated latent vector (< KV_LORA_RANK + QK_ROPE_DIM).
  action buggyTruncatedLatentSlab(sid: int, bid: int): bool = all {
    not(seqActive.get(sid)),
    slabRef.get(bid) == 0,
    seqActive' = seqActive.set(sid, true),
    seqStateKind' = seqStateKind.set(sid, STATE_MLA_LATENT),
    seqSlabs' = seqSlabs.set(sid, Set(bid)),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set(0, 1)),
    seqRoutedCount' = seqRoutedCount.set(sid, TOP_K),
    slabRef' = slabRef.set(bid, 1),
    slabStateKind' = slabStateKind.set(bid, STATE_MLA_LATENT),
    slabLatentDim' = slabLatentDim.set(bid, KV_LORA_RANK),
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  // Mutant C: MoE router activates > TOP_K experts (3 instead of 2).
  action buggyMoeTopKOverflow(sid: int): bool = all {
    seqActive.get(sid),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set(0, 1, 2)),
    seqRoutedCount' = seqRoutedCount.set(sid, 3),
    seqActive' = seqActive,
    seqStateKind' = seqStateKind,
    seqSlabs' = seqSlabs,
    slabRef' = slabRef,
    slabStateKind' = slabStateKind,
    slabLatentDim' = slabLatentDim,
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  // Mutant D: MoE router selects duplicate expert ID (Set(0) has size 1 != TOP_K).
  action buggyMoeDuplicateExpert(sid: int): bool = all {
    seqActive.get(sid),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set(0)),
    seqRoutedCount' = seqRoutedCount.set(sid, TOP_K),
    seqActive' = seqActive,
    seqStateKind' = seqStateKind,
    seqSlabs' = seqSlabs,
    slabRef' = slabRef,
    slabStateKind' = slabStateKind,
    slabLatentDim' = slabLatentDim,
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  // Mutant E: non-canonical batch-order-dependent MoE expert reduction.
  action buggyNonCanonicalBatchOrder(sid: int): bool = all {
    seqActive.get(sid),
    batchOrderViolations' = batchOrderViolations + 1,
    seqActive' = seqActive,
    seqStateKind' = seqStateKind,
    seqSlabs' = seqSlabs,
    seqRoutedExperts' = seqRoutedExperts,
    seqRoutedCount' = seqRoutedCount,
    slabRef' = slabRef,
    slabStateKind' = slabStateKind,
    slabLatentDim' = slabLatentDim,
    stateAliasViolations' = stateAliasViolations,
  }

  // Mutant F: leaks COW slab refcount on MLA release.
  action buggyReleaseLeakSlab(sid: int): bool = all {
    seqActive.get(sid),
    seqActive' = seqActive.set(sid, false),
    seqSlabs' = seqSlabs.set(sid, Set()),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set()),
    seqRoutedCount' = seqRoutedCount.set(sid, 0),
    slabRef' = slabRef,
    slabStateKind' = slabStateKind,
    slabLatentDim' = slabLatentDim,
    seqStateKind' = seqStateKind,
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  run cleanMlaMoeLifecycleTest = {
    init
      .then(mlaPrefillStep(1, 1, 0, 2))
      .then(mlaCowFork(1, 2, 1, 3))
      .then(moeRerouteDecode(2, 0, 3))
      .then(releaseSeq(1))
      .then(releaseSeq(2))
      .expect(invAll)
  }

  run mutantACaughtByInvStateKindHomogeneityTest = {
    init
      .then(buggyAliasPagedKvSlab(1, 1))
      .expect(not(invStateKindHomogeneity))
  }

  run mutantBCaughtByInvMlaLatentGeometryValidTest = {
    init
      .then(buggyTruncatedLatentSlab(1, 1))
      .expect(not(invMlaLatentGeometryValid))
  }

  run mutantCCaughtByInvMoeTopKExactBoundTest = {
    init
      .then(mlaPrefillStep(1, 1, 0, 1))
      .then(buggyMoeTopKOverflow(1))
      .expect(not(invMoeTopKExactBound))
  }

  run mutantDCaughtByInvMoeTopKDistinctTest = {
    init
      .then(mlaPrefillStep(1, 1, 0, 1))
      .then(buggyMoeDuplicateExpert(1))
      .expect(not(invMoeTopKDistinct))
  }

  run mutantECaughtByInvBatchOrderInvarianceTest = {
    init
      .then(mlaPrefillStep(1, 1, 0, 1))
      .then(buggyNonCanonicalBatchOrder(1))
      .expect(not(invBatchOrderInvariance))
  }

  run mutantFCaughtByInvExactSlabRefConservationTest = {
    init
      .then(mlaPrefillStep(1, 1, 0, 1))
      .then(buggyReleaseLeakSlab(1))
      .expect(not(invExactSlabRefConservation))
  }
}

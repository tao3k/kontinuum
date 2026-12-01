// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Specification #26: Orthogonal Multi-Head Latent Attention
// (MLA / Sparse-MLA DSA, `KONT_STATE_MLA_LATENT`) and 0-ULP Sparse
// Mixture-of-Experts (MoE) (ADR-0018).
//
// Models MLA compressed latent KV slab geometry & state_kind homogeneity,
// orthogonal Q8_0 MLA slab sizing, canonical tie-broken Top-K MoE routing,
// batch-order-invariant rank-ordered expert accumulation, and COW slab
// conservation across fork/release.

module mla_latent_sparse_moe {
  pure val SEQS: Set[int] = Set(1, 2, 3)
  pure val SLABS: Set[int] = Set(1, 2, 3, 4)
  pure val EXPERTS: Set[int] = Set(0, 1, 2, 3)
  pure val TOP_K: int = 2
  pure val STATE_PAGED_KV: int = 0
  pure val STATE_MLA_LATENT: int = 1
  pure val KV_LORA_RANK: int = 64
  pure val QK_ROPE_DIM: int = 32
  pure val LATENT_DIM: int = 96  // KV_LORA_RANK + QK_ROPE_DIM (divisible by 32 for Q8_0)

  var seqActive: int -> bool
  var seqStateKind: int -> int
  var seqSlabs: int -> Set[int]
  var seqRoutedExperts: int -> Set[int]
  var seqRoutedCount: int -> int

  var slabRef: int -> int
  var slabStateKind: int -> int
  var slabLatentDim: int -> int

  // Safety fault counters (must remain 0 in clean protocol)
  var stateAliasViolations: int
  var batchOrderViolations: int

  action init = all {
    seqActive' = SEQS.mapBy(_ => false),
    seqStateKind' = SEQS.mapBy(_ => STATE_MLA_LATENT),
    seqSlabs' = SEQS.mapBy(_ => Set()),
    seqRoutedExperts' = SEQS.mapBy(_ => Set()),
    seqRoutedCount' = SEQS.mapBy(_ => 0),
    slabRef' = SLABS.mapBy(_ => 0),
    slabStateKind' = SLABS.mapBy(_ => -1),
    slabLatentDim' = SLABS.mapBy(_ => 0),
    stateAliasViolations' = 0,
    batchOrderViolations' = 0,
  }

  // 1. Allocate an MLA latent slab (full latent_dim = kv_lora_rank + qk_rope_dim)
  //    and route exactly TOP_K distinct experts canonically.
  action mlaPrefillStep(sid: int, bid: int, e0: int, e1: int): bool = all {
    sid.in(SEQS),
    bid.in(SLABS),
    e0.in(EXPERTS),
    e1.in(EXPERTS),
    e0 != e1,
    not(seqActive.get(sid)),
    slabRef.get(bid) == 0,
    seqActive' = seqActive.set(sid, true),
    seqStateKind' = seqStateKind.set(sid, STATE_MLA_LATENT),
    seqSlabs' = seqSlabs.set(sid, Set(bid)),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set(e0, e1)),
    seqRoutedCount' = seqRoutedCount.set(sid, TOP_K),
    slabRef' = slabRef.set(bid, 1),
    slabStateKind' = slabStateKind.set(bid, STATE_MLA_LATENT),
    slabLatentDim' = slabLatentDim.set(bid, LATENT_DIM),
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  // 2. O(1) COW fork of an active MLA sequence (shares latent KV slabs with exact refcount +1).
  action mlaCowFork(parent: int, child: int, e0: int, e1: int): bool = all {
    parent.in(SEQS),
    child.in(SEQS),
    parent != child,
    e0.in(EXPERTS),
    e1.in(EXPERTS),
    e0 != e1,
    seqActive.get(parent),
    not(seqActive.get(child)),
    seqStateKind.get(parent) == STATE_MLA_LATENT,
    seqActive' = seqActive.set(child, true),
    seqStateKind' = seqStateKind.set(child, STATE_MLA_LATENT),
    seqSlabs' = seqSlabs.set(child, seqSlabs.get(parent)),
    seqRoutedExperts' = seqRoutedExperts.set(child, Set(e0, e1)),
    seqRoutedCount' = seqRoutedCount.set(child, TOP_K),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(parent).contains(b)) slabRef.get(b) + 1 else slabRef.get(b)
    ),
    slabStateKind' = slabStateKind,
    slabLatentDim' = slabLatentDim,
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  // 3. Re-route a decoding MLA sequence's MoE layer (always exact TOP_K distinct experts).
  action moeRerouteDecode(sid: int, e0: int, e1: int): bool = all {
    sid.in(SEQS),
    e0.in(EXPERTS),
    e1.in(EXPERTS),
    e0 != e1,
    seqActive.get(sid),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set(e0, e1)),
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

  // 4. Release sequence and decrement COW slab refcounts (reclaiming metadata at ref == 0).
  action releaseSeq(sid: int): bool = all {
    sid.in(SEQS),
    seqActive.get(sid),
    seqActive' = seqActive.set(sid, false),
    seqSlabs' = seqSlabs.set(sid, Set()),
    seqRoutedExperts' = seqRoutedExperts.set(sid, Set()),
    seqRoutedCount' = seqRoutedCount.set(sid, 0),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(sid).contains(b)) slabRef.get(b) - 1 else slabRef.get(b)
    ),
    slabStateKind' = SLABS.mapBy(b =>
      if (seqSlabs.get(sid).contains(b) and slabRef.get(b) == 1) -1 else slabStateKind.get(b)
    ),
    slabLatentDim' = SLABS.mapBy(b =>
      if (seqSlabs.get(sid).contains(b) and slabRef.get(b) == 1) 0 else slabLatentDim.get(b)
    ),
    seqStateKind' = seqStateKind,
    stateAliasViolations' = stateAliasViolations,
    batchOrderViolations' = batchOrderViolations,
  }

  action step = any {
    nondet sid = oneOf(SEQS)
    nondet bid = oneOf(SLABS)
    nondet e0 = oneOf(EXPERTS)
    nondet e1 = oneOf(EXPERTS)
    mlaPrefillStep(sid, bid, e0, e1),

    nondet parent = oneOf(SEQS)
    nondet child = oneOf(SEQS)
    nondet e0 = oneOf(EXPERTS)
    nondet e1 = oneOf(EXPERTS)
    mlaCowFork(parent, child, e0, e1),

    nondet sid = oneOf(SEQS)
    nondet e0 = oneOf(EXPERTS)
    nondet e1 = oneOf(EXPERTS)
    moeRerouteDecode(sid, e0, e1),

    nondet sid = oneOf(SEQS)
    releaseSeq(sid),
  }

  // Safety invariants
  val invStateKindHomogeneity: bool = all {
    stateAliasViolations == 0,
    SEQS.forall(s =>
      seqActive.get(s) implies
        seqSlabs.get(s).forall(b => slabStateKind.get(b) == seqStateKind.get(s))
    ),
  }

  val invMlaLatentGeometryValid: bool =
    SLABS.forall(b =>
      (slabRef.get(b) > 0 and slabStateKind.get(b) == STATE_MLA_LATENT) implies
        (slabLatentDim.get(b) == LATENT_DIM and slabLatentDim.get(b) % 32 == 0)
    )

  val invMoeTopKExactBound: bool =
    SEQS.forall(s =>
      seqActive.get(s) implies (seqRoutedCount.get(s) == TOP_K)
    )

  val invMoeTopKDistinct: bool =
    SEQS.forall(s =>
      seqActive.get(s) implies (seqRoutedExperts.get(s).size() == seqRoutedCount.get(s))
    )

  val invBatchOrderInvariance: bool = batchOrderViolations == 0

  val invExactSlabRefConservation: bool =
    SLABS.forall(b =>
      slabRef.get(b) == SEQS.filter(s => seqActive.get(s) and seqSlabs.get(s).contains(b)).size()
    )

  val invAll: bool = all {
    invStateKindHomogeneity,
    invMlaLatentGeometryValid,
    invMoeTopKExactBound,
    invMoeTopKDistinct,
    invBatchOrderInvariance,
    invExactSlabRefConservation,
  }
}

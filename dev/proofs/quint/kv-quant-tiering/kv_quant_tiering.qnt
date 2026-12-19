// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Specification #24: Orthogonal Q8_0 Quantized KV Cache
// Isolation, Head-Dim Alignment Gate, COW Fork & Two-Tier HBM<->DRAM Conservation.

module kv_quant_tiering {
  pure val SEQS: Set[int] = Set(1, 2, 3)
  pure val SLABS: Set[int] = Set(1, 2, 3, 4)

  // KV precision codes: 0 = F32, 1 = F16, 6 = Q8_0
  pure val KV_DTYPES: Set[int] = Set(0, 1, 6)
  // Candidate head_dim values: 64 and 128 valid for Q8_0; 48 invalid (not % 32 == 0)
  pure val HEAD_DIMS: Set[int] = Set(48, 64, 128)

  var modelKvDtype: int
  var modelHeadDim: int
  var seqActive: int -> bool
  var seqKvDtype: int -> int
  var seqSlabs: int -> Set[int]
  var seqTier: int -> str          // "none", "hbm", "dram"
  var slabRef: int -> int
  var slabKvDtype: int -> int      // -1 when free
  var dramSlotRef: int -> int
  var aliasViolations: int
  var alignViolations: int

  pure def q8HeadDimValid(hd: int, dt: int): bool =
    if (dt == 6) (hd % 32 == 0) else true

  pure def slotBytes(kvDim: int, dt: int): int =
    if (dt == 0) 8 * kvDim
    else if (dt == 1) 4 * kvDim
    else 2 * kvDim + 4 * (kvDim / 32)

  action init = all {
    modelKvDtype' = 6,
    modelHeadDim' = 64,
    seqActive' = SEQS.mapBy(_ => false),
    seqKvDtype' = SEQS.mapBy(_ => 6),
    seqSlabs' = SEQS.mapBy(_ => Set()),
    seqTier' = SEQS.mapBy(_ => "none"),
    slabRef' = SLABS.mapBy(_ => 0),
    slabKvDtype' = SLABS.mapBy(_ => -1),
    dramSlotRef' = SLABS.mapBy(_ => 0),
    aliasViolations' = 0,
    alignViolations' = 0,
  }

  // Reconfigure engine KV dtype when quiescent (all slabs drained), fail-closed on head_dim % 32 != 0.
  action reconfigureModelKv(hd: int, dt: int): bool = all {
    SLABS.forall(b => slabRef.get(b) == 0 and dramSlotRef.get(b) == 0),
    SEQS.forall(s => not(seqActive.get(s))),
    q8HeadDimValid(hd, dt),
    modelHeadDim' = hd,
    modelKvDtype' = dt,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqSlabs' = seqSlabs,
    seqTier' = seqTier,
    slabRef' = slabRef,
    slabKvDtype' = slabKvDtype,
    dramSlotRef' = dramSlotRef,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // Allocate a fresh HBM slab tagged with current modelKvDtype for sequence s.
  action allocSeqSlab(s: int, b: int): bool = all {
    not(seqActive.get(s)),
    slabRef.get(b) == 0,
    dramSlotRef.get(b) == 0,
    q8HeadDimValid(modelHeadDim, modelKvDtype),
    seqActive' = seqActive.set(s, true),
    seqKvDtype' = seqKvDtype.set(s, modelKvDtype),
    seqSlabs' = seqSlabs.set(s, Set(b)),
    seqTier' = seqTier.set(s, "hbm"),
    slabRef' = slabRef.set(b, 1),
    slabKvDtype' = slabKvDtype.set(b, modelKvDtype),
    dramSlotRef' = dramSlotRef,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // O(1) COW fork only when parent and child share identical ProducerDigest kv_dtype.
  action cowForkSeq(parent: int, child: int): bool = all {
    parent != child,
    seqActive.get(parent),
    seqTier.get(parent) == "hbm",
    not(seqActive.get(child)),
    seqKvDtype.get(parent) == modelKvDtype,
    seqActive' = seqActive.set(child, true),
    seqKvDtype' = seqKvDtype.set(child, seqKvDtype.get(parent)),
    seqSlabs' = seqSlabs.set(child, seqSlabs.get(parent)),
    seqTier' = seqTier.set(child, "hbm"),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(parent).contains(b)) slabRef.get(b) + 1 else slabRef.get(b)
    ),
    slabKvDtype' = slabKvDtype,
    dramSlotRef' = dramSlotRef,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // Offload sequence s's HBM slabs to Host-DRAM preserving exact kv_dtype and refcounts.
  action offloadToDram(s: int): bool = all {
    seqActive.get(s),
    seqTier.get(s) == "hbm",
    seqTier' = seqTier.set(s, "dram"),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) slabRef.get(b) - 1 else slabRef.get(b)
    ),
    dramSlotRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) dramSlotRef.get(b) + 1 else dramSlotRef.get(b)
    ),
    slabKvDtype' = slabKvDtype,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqSlabs' = seqSlabs,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // Restore sequence s from Host-DRAM back to HBM under matching kv_dtype.
  action restoreFromDram(s: int): bool = all {
    seqActive.get(s),
    seqTier.get(s) == "dram",
    seqKvDtype.get(s) == modelKvDtype,
    seqTier' = seqTier.set(s, "hbm"),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) slabRef.get(b) + 1 else slabRef.get(b)
    ),
    dramSlotRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) dramSlotRef.get(b) - 1 else dramSlotRef.get(b)
    ),
    slabKvDtype' = slabKvDtype,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqSlabs' = seqSlabs,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // Release sequence s cleanly from either HBM or DRAM, freeing slab tag when total ref hits 0.
  action releaseSeq(s: int): bool = {
    val wasHbm = seqTier.get(s) == "hbm"
    val wasDram = seqTier.get(s) == "dram"
    val nextSlabRef = SLABS.mapBy(b =>
      if (wasHbm and seqSlabs.get(s).contains(b)) slabRef.get(b) - 1 else slabRef.get(b)
    )
    val nextDramRef = SLABS.mapBy(b =>
      if (wasDram and seqSlabs.get(s).contains(b)) dramSlotRef.get(b) - 1 else dramSlotRef.get(b)
    )
    all {
      seqActive.get(s),
      seqActive' = seqActive.set(s, false),
      seqSlabs' = seqSlabs.set(s, Set()),
      seqTier' = seqTier.set(s, "none"),
      seqKvDtype' = seqKvDtype,
      slabRef' = nextSlabRef,
      dramSlotRef' = nextDramRef,
      slabKvDtype' = SLABS.mapBy(b =>
        if (nextSlabRef.get(b) == 0 and nextDramRef.get(b) == 0) -1 else slabKvDtype.get(b)
      ),
      modelKvDtype' = modelKvDtype,
      modelHeadDim' = modelHeadDim,
      aliasViolations' = aliasViolations,
      alignViolations' = alignViolations,
    }
  }

  action step = any {
    nondet hd = oneOf(HEAD_DIMS)
    nondet dt = oneOf(KV_DTYPES)
    reconfigureModelKv(hd, dt),
    nondet s = oneOf(SEQS)
    nondet b = oneOf(SLABS)
    allocSeqSlab(s, b),
    nondet p = oneOf(SEQS)
    nondet c = oneOf(SEQS)
    cowForkSeq(p, c),
    nondet s = oneOf(SEQS)
    offloadToDram(s),
    nondet s = oneOf(SEQS)
    restoreFromDram(s),
    nondet s = oneOf(SEQS)
    releaseSeq(s),
  }

  // Invariant 1: Q8_0 requires head_dim % 32 == 0 at all times.
  val invHeadDimDivisible32FailClosed: bool =
    q8HeadDimValid(modelHeadDim, modelKvDtype) and alignViolations == 0

  // Invariant 2: Zero cross-precision KV slab aliasing.
  val invNoCrossDtypeKvAlias: bool =
    aliasViolations == 0 and
    SEQS.forall(s =>
      if (seqActive.get(s))
        seqSlabs.get(s).forall(b => slabKvDtype.get(b) == seqKvDtype.get(s))
      else true
    )

  // Invariant 3: Exact HBM & DRAM refcount conservation.
  val invExactTwoTierRefcountConservation: bool =
    SLABS.forall(b =>
      slabRef.get(b) == SEQS.filter(s => seqActive.get(s) and seqTier.get(s) == "hbm" and seqSlabs.get(s).contains(b)).size()
      and
      dramSlotRef.get(b) == SEQS.filter(s => seqActive.get(s) and seqTier.get(s) == "dram" and seqSlabs.get(s).contains(b)).size()
    )

  // Invariant 4: Zero slab or DRAM leak when all sequences drain.
  val invZeroLeakOnDrain: bool =
    if (SEQS.forall(s => not(seqActive.get(s))))
      SLABS.forall(b => slabRef.get(b) == 0 and dramSlotRef.get(b) == 0 and slabKvDtype.get(b) == -1)
    else true

  // Invariant 5: Q8_0 slot bytes strictly beat FP16 whenever head_dim is valid.
  val invQ8StrictCompression: bool =
    slotBytes(64, 6) < slotBytes(64, 1) and slotBytes(128, 6) < slotBytes(128, 1)

  val invAll: bool =
    invHeadDimDivisible32FailClosed and
    invNoCrossDtypeKvAlias and
    invExactTwoTierRefcountConservation and
    invZeroLeakOnDrain and
    invQ8StrictCompression
}

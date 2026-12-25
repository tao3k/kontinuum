// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Model #28: Zero-Copy Quantized GGUF MLA/DSA & Sparse MoE
// (ADR-0020; Lean 4 Theorems 96--99).
//
// Models:
//   1. Zero-copy GGUF quantized weight tensor admission (`F32`, `F16`, `BF16`,
//      `FP8_E4M3`, `Q8_0`, `Q4_0`) with fail-closed block alignment (`blockElems | cols`).
//   2. DSA Top-K Sparse-MLA block selection: sink block `0` and active tail
//      `nBlocks - 1` strictly retained, `kBlk != 1` fail-closed, attended block
//      count bounded by `min(nBlocks, kBlk)`.
//   3. Zero-copy mmap view immutability while any sequence is active, plus exact
//      COW slab refcount conservation and zero-leak drain.

module quantized_mla_moe_dsa {
  pure val SEQS: Set[int] = Set(1, 2)
  pure val BLOCKS: Set[int] = Set(0, 1, 2, 3, 4) // logical latent blocks 0..4
  pure val VALID_DTYPES: Set[int] = Set(0, 1, 2, 3, 5, 6) // F32,F16,BF16,FP8,Q4_0,Q8_0

  var mmapLoaded: bool
  var weightDtype: int
  var weightCols: int
  var dsaTopK: int
  var seqActive: int -> bool
  var seqNumBlocks: int -> int
  var seqAttended: int -> Set[int]
  var slabRef: int -> int
  var mmapUafViolations: int
  var alignmentViolations: int
  var dsaSinkTailViolations: int

  pure def blockElemsOf(dt: int): int =
    if (dt == 5 or dt == 6) 32 else 1

  action init = all {
    mmapLoaded' = false,
    weightDtype' = 0,
    weightCols' = 128,
    dsaTopK' = 0,
    seqActive' = SEQS.mapBy(_ => false),
    seqNumBlocks' = SEQS.mapBy(_ => 0),
    seqAttended' = SEQS.mapBy(_ => Set()),
    slabRef' = BLOCKS.mapBy(_ => 0),
    mmapUafViolations' = 0,
    alignmentViolations' = 0,
    dsaSinkTailViolations' = 0,
  }

  // Load zero-copy quantized GGUF model with fail-closed alignment & DSA budget gate.
  action loadQuantizedGguf(dt: int, cols: int, topk: int): bool = all {
    not(mmapLoaded),
    VALID_DTYPES.contains(dt),
    cols > 0,
    cols % blockElemsOf(dt) == 0,
    topk == 0 or topk >= 2,
    mmapLoaded' = true,
    weightDtype' = dt,
    weightCols' = cols,
    dsaTopK' = topk,
    seqActive' = seqActive,
    seqNumBlocks' = seqNumBlocks,
    seqAttended' = seqAttended,
    slabRef' = slabRef,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  // Admit a sequence with nBlocks in 2..5 and run DSA Sparse-MLA or dense MLA selection.
  action admitAndAttend(s: int, nBlks: int, midPick: Set[int]): bool = all {
    mmapLoaded,
    SEQS.contains(s),
    not(seqActive.get(s)),
    nBlks >= 2 and nBlks <= 5,
    val validMid = BLOCKS.filter(b => b >= 1 and b <= nBlks - 2)
    val sparse = (dsaTopK >= 2 and nBlks > dsaTopK)
    val chosen =
      if (not(sparse))
        BLOCKS.filter(b => b < nBlks)
      else
        Set(0, nBlks - 1).union(midPick)
    all {
      if (sparse) (midPick.subseteq(validMid) and midPick.size() == dsaTopK - 2) else (midPick == Set()),
      seqActive' = seqActive.set(s, true),
      seqNumBlocks' = seqNumBlocks.set(s, nBlks),
      seqAttended' = seqAttended.set(s, chosen),
      slabRef' = BLOCKS.mapBy(b =>
        if (b < nBlks) slabRef.get(b) + 1 else slabRef.get(b)
      ),
      mmapLoaded' = mmapLoaded,
      weightDtype' = weightDtype,
      weightCols' = weightCols,
      dsaTopK' = dsaTopK,
      mmapUafViolations' = mmapUafViolations,
      alignmentViolations' = alignmentViolations,
      dsaSinkTailViolations' = dsaSinkTailViolations,
    }
  }

  // Release an active sequence and decrement all its retained latent slabs.
  action releaseSeq(s: int): bool = all {
    SEQS.contains(s),
    seqActive.get(s),
    val nBlks = seqNumBlocks.get(s)
    all {
      seqActive' = seqActive.set(s, false),
      seqNumBlocks' = seqNumBlocks.set(s, 0),
      seqAttended' = seqAttended.set(s, Set()),
      slabRef' = BLOCKS.mapBy(b =>
        if (b < nBlks) slabRef.get(b) - 1 else slabRef.get(b)
      ),
      mmapLoaded' = mmapLoaded,
      weightDtype' = weightDtype,
      weightCols' = weightCols,
      dsaTopK' = dsaTopK,
      mmapUafViolations' = mmapUafViolations,
      alignmentViolations' = alignmentViolations,
      dsaSinkTailViolations' = dsaSinkTailViolations,
    }
  }

  // Unmap GGUF zero-copy model ONLY when all sequences have drained.
  action unloadGguf: bool = all {
    mmapLoaded,
    SEQS.forall(s => not(seqActive.get(s))),
    mmapLoaded' = false,
    weightDtype' = weightDtype,
    weightCols' = weightCols,
    dsaTopK' = dsaTopK,
    seqActive' = seqActive,
    seqNumBlocks' = seqNumBlocks,
    seqAttended' = seqAttended,
    slabRef' = slabRef,
    mmapUafViolations' = mmapUafViolations,
    alignmentViolations' = alignmentViolations,
    dsaSinkTailViolations' = dsaSinkTailViolations,
  }

  action step = any {
    nondet dt = VALID_DTYPES.oneOf()
    nondet cols = Set(64, 96, 128).oneOf()
    nondet topk = Set(0, 2, 3, 4).oneOf()
    loadQuantizedGguf(dt, cols, topk),
    nondet s = SEQS.oneOf()
    nondet nBlks = Set(2, 3, 4, 5).oneOf()
    nondet mid = Set(Set(), Set(1), Set(2), Set(1, 2), Set(1, 3)).oneOf()
    admitAndAttend(s, nBlks, mid),
    nondet s = SEQS.oneOf()
    releaseSeq(s),
    unloadGguf,
  }

  // 1. Zero-copy mmap must stay mapped while any sequence is active (no UAF).
  val invNoMmapUaf: bool =
    mmapUafViolations == 0 and
    SEQS.forall(s => seqActive.get(s) implies mmapLoaded)

  // 2. Loaded quantized tensor columns strictly obey dtype block alignment.
  val invQuantBlockAligned: bool =
    alignmentViolations == 0 and
    (mmapLoaded implies (VALID_DTYPES.contains(weightDtype) and
                         weightCols > 0 and
                         weightCols % blockElemsOf(weightDtype) == 0))

  // 3. DSA budget never equals 1 (fail-closed) and sink 0 + active tail n-1 are retained.
  val invDsaSinkAndTailRetained: bool =
    dsaSinkTailViolations == 0 and
    dsaTopK != 1 and
    SEQS.forall(s =>
      seqActive.get(s) implies (
        val nBlks = seqNumBlocks.get(s)
        val att = seqAttended.get(s)
        att.contains(0) and att.contains(nBlks - 1) and
        att.forall(b => b >= 0 and b < nBlks)
      )
    )

  // 4. DSA attended block count is strictly bounded by min(nBlocks, dsaTopK).
  val invDsaSubquadraticBound: bool =
    SEQS.forall(s =>
      seqActive.get(s) implies (
        val nBlks = seqNumBlocks.get(s)
        val att = seqAttended.get(s)
        if (dsaTopK >= 2 and nBlks > dsaTopK)
          att.size() == dsaTopK
        else
          att.size() == nBlks
      )
    )

  // 5. Exact COW slab refcount conservation across active sequences.
  val invExactSlabRefConservation: bool =
    BLOCKS.forall(b =>
      slabRef.get(b) == SEQS.filter(s => seqActive.get(s) and b < seqNumBlocks.get(s)).size()
    )

  // 6. When drained, every slab refcount returns to exact 0.
  val invZeroLeakDrained: bool =
    SEQS.forall(s => not(seqActive.get(s))) implies BLOCKS.forall(b => slabRef.get(b) == 0)

  val invAll: bool = all {
    invNoMmapUaf,
    invQuantBlockAligned,
    invDsaSinkAndTailRetained,
    invDsaSubquadraticBound,
    invExactSlabRefConservation,
    invZeroLeakDrained,
  }
}

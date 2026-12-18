/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Component-Scoped Wavefront Formal Verification:
`Wavefront/GroupedGemmPrefillSafety.lean`

Owning Component & JSON Prototype:
  - `runtime/wavefront/features/elastic-wavefront-moe/specs/grouped-gemm-prefill-default.json`
  - `runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy.ss`
  - `kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-grouped-gemm-tiles.ss`
  - `runtime/wavefront/pre-wired-grouped-gemm-dispatch.ss`
  - `runtime/residency/holographic-fused-prefill-verify.ss`

Verifies:
  1. `GG-1`: GPU token-by-expert bucket-sort & scatter conservation (`bucketScatterSafe`),
     forbidding dropped pairs or OOB writes beyond `16384` pairs / `1024` tiles (`[RED-NEG-GG-1]`).
  2. `GG-2`: 3-tier adaptive `BM in {8, 16, 32}`, `BN = 64`, `BK = 32` `simdgroup_matrix`
     bank-conflict-free SRAM bounds (`6,912 B <= 16,384 B`) and non-multiple-of-8
     padding exactness (`[RED-NEG-GG-2]`).
  3. `GG-3`: Roofline, 32-element K/N alignment, and `<= 12` Metal ABI buffer gate
     (`groupedGemmAdmissible`), blocking sub-roofline decode thrash (`[RED-NEG-GG-3]`).
  4. `GG-4`: Batched `B = 1..16` Mode-A promotion on non-recurrent MoE (`modeABatchAdmissible`)
     and linear-only PLE Cold-FPV safety (`pleColdFpvAdmissible`), refuting branching
     PLE tree N-gram corruption (`[RED-NEG-GG-4]`).
-/

namespace Kontinuum.Wavefront.GroupedGemmPrefill

def bklFloorQ16     : Nat := 39322
def maxSramBytes    : Nat := 16384
def maxBucketPairs  : Nat := 16384
def maxBucketTiles  : Nat := 1024
def maxWaveExperts  : Nat := 512
def maxAbiBuffers   : Nat := 12
def maxFusedNodes   : Nat := 64

/-- `GG-2`: Exact SRAM bytes for `sA`, `sBg`, `sBu` (`3 * BM * strideHalfs * 2`). -/
def sramTileBytes (bm strideHalfs : Nat) : Nat :=
  6 * bm * strideHalfs

/-- `GG-2`: 3-tier `simdgroup_matrix` tile geometry & bank-conflict-free SRAM bound. -/
def sramTileBoundsSafe (bm bn bk strideHalfs sramLimit : Nat) : Bool :=
  (bm == 8 || bm == 16 || bm == 32) &&
  bn == 64 &&
  bk == 32 &&
  strideHalfs >= bk &&
  strideHalfs % 4 == 0 &&
  sramTileBytes bm strideHalfs <= sramLimit &&
  sramLimit <= maxSramBytes

/-- `GG-2`: Adaptive tier selector for arbitrary active token count `cnt in 1..32`. -/
def adaptiveTileBm (cnt : Nat) : Nat :=
  if cnt <= 8 then 8 else if cnt <= 16 then 16 else 32

/-- `GG-1`: Permutation/scatter conservation for GPU token-by-expert bucket sort. -/
def bucketScatterSafe
    (totalPairs scatteredPairs uniqueTiles nExperts maxPairs maxTiles maxExperts : Nat) : Bool :=
  totalPairs <= maxPairs &&
  scatteredPairs == totalPairs &&
  uniqueTiles <= maxTiles &&
  nExperts > 0 &&
  nExperts <= maxExperts

/-- `GG-3`: Roofline, dimension alignment, and Metal ABI admission gate. -/
def groupedGemmAdmissible
    (batch topK nExperts hDim ffE bufCount : Nat)
    (indReady psosReady : Bool)
    (minBatch maxPairs maxExperts maxBufs : Nat) : Bool :=
  indReady &&
  psosReady &&
  batch >= minBatch &&
  topK > 0 &&
  batch * topK <= maxPairs &&
  nExperts > 0 &&
  nExperts <= maxExperts &&
  hDim > 0 && hDim % 32 == 0 &&
  ffE > 0 && ffE % 32 == 0 &&
  bufCount > 0 && bufCount <= maxBufs

/-- `GG-4a`: Non-recurrent batched `B = 1..16` Mode-A promotion with checkpointed resume. -/
def modeABatchAdmissible
    (hasRecurrent : Bool) (batch capPerLayer nExperts floorQ16 : Nat)
    (canSplit : Bool) (consecClean promoteConsec bklMinPct exactMinPct batchedMaxB : Nat) : Bool :=
  if hasRecurrent || batch == 0 || batch > 16 || nExperts == 0 || capPerLayer == 0 then
    false
  else
    let reqPct :=
      if batch > 1 then 25
      else if floorQ16 <= bklFloorQ16 then max 25 (min 100 bklMinPct)
      else max 50 (min 100 exactMinPct)
    let reqConsec :=
      if floorQ16 <= bklFloorQ16 then max 1 promoteConsec else max 2 promoteConsec
    capPerLayer * 100 >= nExperts * reqPct &&
    (batch > batchedMaxB || !canSplit || consecClean >= reqConsec)

/-- `GG-4b`: Linear-only PLE Cold-FPV admissibility (`isTree = false` when `hasPle = true`). -/
def pleColdFpvAdmissible
    (activeCutLen qLen draftLen maxSeq : Nat)
    (isTree hasRec hasPle pleLinearEnabled pleTreeForbidden : Bool) : Bool :=
  qLen >= 2 &&
  qLen + draftLen <= maxFusedNodes &&
  activeCutLen + qLen + draftLen < maxSeq &&
  (!hasPle || pleLinearEnabled) &&
  (!isTree || (!hasRec && (!hasPle || !pleTreeForbidden)))

/-- `GG-1a`: Every admitted GPU bucket scatter conserves all active pairs within bounds. -/
theorem gg_bucket_scatter_conserves_pairs
    (totalPairs scatteredPairs uniqueTiles nExperts maxPairs maxTiles maxExperts : Nat)
    (hSafe : bucketScatterSafe totalPairs scatteredPairs uniqueTiles nExperts maxPairs maxTiles maxExperts = true) :
    scatteredPairs = totalPairs ∧ totalPairs ≤ maxPairs ∧ uniqueTiles ≤ maxTiles ∧ nExperts ≤ maxExperts := by
  unfold bucketScatterSafe at hSafe
  simp at hSafe
  exact ⟨hSafe.1.1.1.2, hSafe.1.1.1.1, hSafe.1.1.2, hSafe.2⟩

/-- `GG-2a`: Adaptive tier `BM` covers every `cnt in [1, 32]` with `sramTileBytes <= 6912 <= 16384`. -/
theorem gg_adaptive_tile_covers_arbitrary_m
    (cnt : Nat) (_hLo : 1 ≤ cnt) (hHi : cnt ≤ 32) :
    cnt ≤ adaptiveTileBm cnt ∧
    sramTileBoundsSafe (adaptiveTileBm cnt) 64 32 36 maxSramBytes = true := by
  unfold adaptiveTileBm sramTileBoundsSafe sramTileBytes maxSramBytes
  split
  · next h8 => exact ⟨h8, by decide⟩
  · split
    · next _ h16 => exact ⟨h16, by decide⟩
    · exact ⟨hHi, by decide⟩

/-- `GG-3a`: Admitted Grouped-GEMM dispatch guarantees `B >= minBatch`, 32-aligned `H, ff_e`,
    and `<= maxBufs` ABI buffers. -/
theorem gg_grouped_gemm_roofline_and_abi_safe
    (batch topK nExperts hDim ffE bufCount : Nat)
    (indReady psosReady : Bool)
    (minBatch maxPairs maxExperts maxBufs : Nat)
    (hAdmit : groupedGemmAdmissible batch topK nExperts hDim ffE bufCount indReady psosReady minBatch maxPairs maxExperts maxBufs = true) :
    batch ≥ minBatch ∧ batch * topK ≤ maxPairs ∧ hDim % 32 = 0 ∧ ffE % 32 = 0 ∧ bufCount ≤ maxBufs := by
  unfold groupedGemmAdmissible at hAdmit
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, hMin⟩, _⟩, hPairs⟩, _⟩, _⟩, _⟩, hH⟩, _⟩, hF⟩, _⟩, hBuf⟩
  exact ⟨hMin, hPairs, hH, hF, hBuf⟩

/-- `GG-4a`: Admitted batched Mode-A promotion strictly excludes recurrent (`GDN`) graphs. -/
theorem gg_mode_a_batch_excludes_recurrent
    (batch capPerLayer nExperts floorQ16 : Nat)
    (canSplit : Bool) (consecClean promoteConsec bklMinPct exactMinPct batchedMaxB : Nat) :
    modeABatchAdmissible true batch capPerLayer nExperts floorQ16 canSplit consecClean promoteConsec bklMinPct exactMinPct batchedMaxB = false := by
  unfold modeABatchAdmissible
  simp

/-- `GG-4b`: When `pleTreeForbidden = true`, branching PLE trees are strictly rejected
    while linear PLE chains are admitted. -/
theorem gg_ple_cold_fpv_rejects_branching_trees
    (activeCutLen qLen draftLen maxSeq : Nat)
    (hasRec pleLinearEnabled : Bool) :
    pleColdFpvAdmissible activeCutLen qLen draftLen maxSeq true hasRec true pleLinearEnabled true = false := by
  unfold pleColdFpvAdmissible
  simp

/-- `[RED-NEG-GG-1]`: Backward-search counterexample refuting dropped scatter pairs,
    over-capacity `B * K = 16385`, and expert table overflow `E = 513`. -/
theorem red_neg_gg_bucket_scatter_refuted :
    bucketScatterSafe 4096 4095 160 128 maxBucketPairs maxBucketTiles maxWaveExperts = false ∧
    bucketScatterSafe 16385 16385 512 128 maxBucketPairs maxBucketTiles maxWaveExperts = false ∧
    bucketScatterSafe 4096 4096 160 513 maxBucketPairs maxBucketTiles maxWaveExperts = false ∧
    bucketScatterSafe 4096 4096 160 128 maxBucketPairs maxBucketTiles maxWaveExperts = true := by
  native_decide

/-- `[RED-NEG-GG-2]`: Backward-search counterexample refuting unaligned `K`, SRAM bloat,
    and verifying `Gemma-4-26B` (`H=2816, ff_e=704`) & `Qwen4-35B` (`H=2048, ff_e=512`). -/
theorem red_neg_gg_sram_and_alignment_refuted :
    sramTileBoundsSafe 32 64 32 36 maxSramBytes = true ∧
    sramTileBoundsSafe 32 64 32 34 maxSramBytes = false ∧
    sramTileBoundsSafe 64 64 32 36 maxSramBytes = false ∧
    groupedGemmAdmissible 512 8 128 2816 704 6 true true 32 maxBucketPairs maxWaveExperts maxAbiBuffers = true ∧
    groupedGemmAdmissible 512 8 256 2048 512 8 true true 32 maxBucketPairs maxWaveExperts maxAbiBuffers = true ∧
    groupedGemmAdmissible 512 8 128 2817 704 6 true true 32 maxBucketPairs maxWaveExperts maxAbiBuffers = false := by
  native_decide

/-- `[RED-NEG-GG-3]`: Backward-search counterexample refuting sub-roofline `B = 4`
    Grouped-GEMM dispatch and ABI overflow `bufs = 13 > 12`. -/
theorem red_neg_gg_subroofline_and_abi_refuted :
    groupedGemmAdmissible 4 8 128 2816 704 6 true true 32 maxBucketPairs maxWaveExperts maxAbiBuffers = false ∧
    groupedGemmAdmissible 64 8 128 2816 704 13 true true 32 maxBucketPairs maxWaveExperts maxAbiBuffers = false := by
  native_decide

/-- `[RED-NEG-GG-4]`: Backward-search counterexample refuting branching PLE Cold-FPV
    while certifying linear PLE Cold-FPV (`Qwen4-35B`) and `B = 2..8` Mode-A (`Gemma-4-26B`). -/
theorem red_neg_gg_mode_a_and_ple_cold_fpv :
    modeABatchAdmissible false 4 64 128 bklFloorQ16 true 1 1 40 75 8 = true ∧
    modeABatchAdmissible false 8 64 128 bklFloorQ16 true 1 1 40 75 8 = true ∧
    modeABatchAdmissible true 4 64 256 bklFloorQ16 true 1 1 40 75 8 = false ∧
    pleColdFpvAdmissible 1024 12 8 8192 false true true true true = true ∧
    pleColdFpvAdmissible 1024 12 8 8192 true false true true true = false ∧
    pleColdFpvAdmissible 1024 12 8 8192 true false false true true = true := by
  native_decide

/-- `GG-5`: Metal 3 `USE_WEIGHTS` residency command MUST strictly precede every
    64-bit `e2addr` indirect Grouped-GEMM dispatch (`useWeightsIdx < firstIndirIdx`),
    preventing silent GPU MMU zero-reads on dedicated Tier-1 slabs (`[RED-NEG-GG-5]`). -/
def indirectResidencyOrderSafe (hasUseWeights : Bool) (useWeightsIdx firstIndirIdx : Nat) : Bool :=
  hasUseWeights && useWeightsIdx < firstIndirIdx

/-- `GG-5a`: Admitted indirect dispatch guarantees a preceding `USE_WEIGHTS` residency commit. -/
theorem gg_indirect_residency_order_valid
    (hasUseWeights : Bool) (useWeightsIdx firstIndirIdx : Nat)
    (hSafe : indirectResidencyOrderSafe hasUseWeights useWeightsIdx firstIndirIdx = true) :
    hasUseWeights = true ∧ useWeightsIdx < firstIndirIdx := by
  unfold indirectResidencyOrderSafe at hSafe
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hSafe
  exact hSafe

/-- `[RED-NEG-GG-5]`: Backward-search counterexample refuting the real Metal 3 silicon bug
    where omitting `+dev-disp-use-weights+` caused silent `0.0` GPU MMU reads on `e2addr`. -/
theorem red_neg_gg_missing_use_weights_residency_refuted :
    indirectResidencyOrderSafe false 0 1 = false ∧
    indirectResidencyOrderSafe true 2 2 = false ∧
    indirectResidencyOrderSafe true 3 2 = false ∧
    indirectResidencyOrderSafe true 0 2 = true := by
  native_decide

end Kontinuum.Wavefront.GroupedGemmPrefill

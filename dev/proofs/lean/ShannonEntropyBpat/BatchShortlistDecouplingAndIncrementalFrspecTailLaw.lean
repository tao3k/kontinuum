/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Batch-Decoupled Coverage-Exact Target LM-Head Shortlist Admission and
  Incremental Tile-Sliced FR-Spec Tail Repacking Law
  (`dev/proofs/lean/ShannonEntropyBpat/BatchShortlistDecouplingAndIncrementalFrspecTailLaw.lean`).

  Proves:
    1. Batch-decoupled target LM-head shortlist admissibility (`B <= 1` ALWAYS
       rejected so single-token decoding preserves the 0-ULP exact bitplane
       pruner; `B >= 2` admitted iff coverage-exact shortlist invariants hold).
    2. Calibration regime isolation (`B = 1` never enters shortlist calibration
       or disables the exact bitplane pruner when `3 * K_fr >= V`).
    3. Incremental tile-sliced `tn_base` FR-Spec packer soundness:
       - Exact head immutability (`tn_base * 32 = k_head`, zero head writes).
       - Complete tail coverage (`(tn_base + grid_x) * 32 >= k_fr`).
       - Strict tile-count reduction (`grid_x < full_grid_x`) for any valid
         32-aligned dynamic head (`0 < k_head < k_fr`).
       - Exact concrete bounds for `K_fr = 88064`, `V = 262144`:
         `3 * 88064 >= 262144`, `88064 % 64 = 0`, `tn_base = 2688`, `grid_x = 64`,
         and `43 * grid_x = full_grid_x`.

  Complete constructive proofs under `-DwarningAsError=true`.
-/

namespace ShannonEntropyBpat.BatchShortlistDecouplingAndIncrementalFrspecTailLaw

/-! ==========================================================================
    Section 1. Batch-Decoupled Coverage-Exact Target LM-Head Shortlist Gate
    ========================================================================== -/

/-- Coverage-exact shortlist predicate (mirrors `target-lmhead-shortlist-coverage-admissible?`). -/
def targetLmHeadShortlistCoverageAdmissible
    (certRank : Nat) (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat) : Bool :=
  (certZeroUlp || (slLen * 3 >= vocabSize)) &&
  (certRank < 2) &&
  (!hardEsc) &&
  (!tempPos) &&
  slBufValid &&
  (vocabSize > 65536) &&
  (slLen >= 16384) &&
  (slLen < vocabSize)

/-- Batch-decoupled target LM-head shortlist predicate
    (mirrors `target-lmhead-batch-shortlist-admissible?`):
    - `B <= 1`: ALWAYS `false` so single-token steps preserve the 0-ULP exact
      bitplane pruner without shortlist fallback regression.
    - `B >= 2`: delegates to `targetLmHeadShortlistCoverageAdmissible`. -/
def targetLmHeadBatchShortlistAdmissible
    (batchSize certRank : Nat) (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat) : Bool :=
  (batchSize >= 2) &&
  targetLmHeadShortlistCoverageAdmissible
    certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize

theorem b1_always_rejects_shortlist
    (certRank : Nat) (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat) :
    targetLmHeadBatchShortlistAdmissible
      1 certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize = false := by
  simp [targetLmHeadBatchShortlistAdmissible]

theorem b0_always_rejects_shortlist
    (certRank : Nat) (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat) :
    targetLmHeadBatchShortlistAdmissible
      0 certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize = false := by
  simp [targetLmHeadBatchShortlistAdmissible]

theorem zero_ulp_cert_always_rejects_batch_shortlist
    (batchSize certRank : Nat) (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat)
    (hCert : certRank >= 2) :
    targetLmHeadBatchShortlistAdmissible
      batchSize certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize = false := by
  unfold targetLmHeadBatchShortlistAdmissible targetLmHeadShortlistCoverageAdmissible
  have hNotLt : ¬(certRank < 2) := by omega
  simp [hNotLt]

theorem batch_shortlist_implies_coverage_and_multi_token
    (batchSize certRank : Nat) (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat)
    (hAdm : targetLmHeadBatchShortlistAdmissible
              batchSize certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize = true) :
    batchSize >= 2 ∧
    certRank < 2 ∧
    hardEsc = false ∧
    tempPos = false ∧
    slBufValid = true ∧
    (certZeroUlp = true ∨ slLen * 3 >= vocabSize) ∧
    vocabSize > 65536 ∧
    slLen >= 16384 ∧
    slLen < vocabSize := by
  unfold targetLmHeadBatchShortlistAdmissible targetLmHeadShortlistCoverageAdmissible at hAdm
  simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨hB, ⟨⟨⟨⟨⟨⟨⟨hCov, hCr⟩, hEsc⟩, hTmp⟩, hBuf⟩, hV⟩, hLo⟩, hHi⟩⟩
  exact ⟨hB, hCr, hEsc, hTmp, hBuf, hCov, hV, hLo, hHi⟩

theorem canonical_88064_admitted_on_b8_bounded_kl :
    targetLmHeadBatchShortlistAdmissible 8 0 false false true false 88064 262144 = true := by
  decide

theorem canonical_88064_rejected_on_b1_bounded_kl :
    targetLmHeadBatchShortlistAdmissible 1 0 false false true false 88064 262144 = false := by
  decide

/-! ==========================================================================
    Section 2. Exact `B = 1` Pruner Preservation Under Decoupled Shortlist
    ========================================================================== -/

/-- Effective `B = 1` bitplane pruner availability when batch-decoupled shortlist
    is wired into `tree-grammar-driver.ss`. -/
def b1BitplanePrunerPreserved
    (prunerAvailable : Bool) (certRank : Nat)
    (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat) : Bool :=
  prunerAvailable &&
  !(targetLmHeadBatchShortlistAdmissible
      1 certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize)

theorem b1_pruner_never_disabled_by_shortlist
    (prunerAvailable : Bool) (certRank : Nat)
    (hardEsc tempPos slBufValid certZeroUlp : Bool)
    (slLen vocabSize : Nat) :
    b1BitplanePrunerPreserved
      prunerAvailable certRank hardEsc tempPos slBufValid certZeroUlp slLen vocabSize =
    prunerAvailable := by
  simp [b1BitplanePrunerPreserved, b1_always_rejects_shortlist]

/-! ==========================================================================
    Section 3. Incremental Tile-Sliced `tn_base` FR-Spec Packer Soundness
    ========================================================================== -/

/-- Ceiling division by 32 (tile row height of `Q4_0_GPU` packed shortlist tiles). -/
def ceilDiv32 (n : Nat) : Nat := (n + 31) / 32

/-- Dynamic head boundary (`frspec-dynamic-head-size`). -/
def frspecDynamicHeadSize (kFr : Nat) : Nat :=
  if kFr >= 256 then kFr - min 2048 (kFr / 8) else kFr

/-- Pure `(tn_base, grid_x)` slice plan for `mg_dflash_pack_frspec_{q4gpu,q6k_q4gpu}`.
    Falls back cleanly to full pack `(0, ceilDiv32 kFr)` whenever `tailOnly = false`
    or `kHead` is out of range or not 32-row tile-aligned. -/
def frspecPackSlicePlan (kFr kHead : Nat) (tailOnly : Bool) : Nat × Nat :=
  if tailOnly && (kHead > 0) && (kHead < kFr) && (kHead % 32 == 0) then
    (kHead / 32, ceilDiv32 (kFr - kHead))
  else
    (0, ceilDiv32 kFr)

theorem tail_slice_head_immutability
    (kFr kHead : Nat)
    (hPos : kHead > 0) (hLt : kHead < kFr) (hAlign : kHead % 32 = 0) :
    (frspecPackSlicePlan kFr kHead true).1 * 32 = kHead := by
  unfold frspecPackSlicePlan
  have hCond : (true && decide (kHead > 0) && decide (kHead < kFr) && (kHead % 32 == 0)) = true := by
    simp [hPos, hLt, hAlign]
  simp only [hCond, ↓reduceIte]
  omega

theorem tail_slice_full_coverage
    (kFr kHead : Nat) (tailOnly : Bool) :
    ((frspecPackSlicePlan kFr kHead tailOnly).1 +
     (frspecPackSlicePlan kFr kHead tailOnly).2) * 32 >= kFr := by
  unfold frspecPackSlicePlan ceilDiv32
  split
  · rename_i hCond
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hCond
    rcases hCond with ⟨⟨⟨_, _⟩, hLt⟩, hAlign⟩
    dsimp only
    omega
  · dsimp only
    omega

theorem tail_slice_strictly_fewer_tiles
    (kFr kHead : Nat)
    (hPos : kHead > 0) (hLt : kHead < kFr) (hAlign : kHead % 32 = 0) :
    (frspecPackSlicePlan kFr kHead true).2 < ceilDiv32 kFr := by
  unfold frspecPackSlicePlan ceilDiv32
  have hCond : (true && decide (kHead > 0) && decide (kHead < kFr) && (kHead % 32 == 0)) = true := by
    simp [hPos, hLt, hAlign]
  simp only [hCond, ↓reduceIte]
  omega

theorem tail_slice_covers_every_tail_row_and_zero_head_rows
    (kFr kHead row : Nat)
    (hPos : kHead > 0) (hLt : kHead < kFr) (hAlign : kHead % 32 = 0)
    (hRowLo : kHead <= row) (hRowHi : row < kFr) :
    let plan := frspecPackSlicePlan kFr kHead true
    let tn := row / 32
    plan.1 <= tn ∧ tn < plan.1 + plan.2 ∧
    ∀ headRow, headRow < kHead -> headRow / 32 < plan.1 := by
  unfold frspecPackSlicePlan ceilDiv32
  have hCond : (true && decide (kHead > 0) && decide (kHead < kFr) && (kHead % 32 == 0)) = true := by
    simp [hPos, hLt, hAlign]
  simp only [hCond, ↓reduceIte]
  refine ⟨by omega, by omega, ?_⟩
  intro headRow hHead
  omega

theorem canonical_88064_slice_plan_43x_reduction :
    let kFr := 88064
    let kHead := frspecDynamicHeadSize kFr
    let plan := frspecPackSlicePlan kFr kHead true
    kFr % 64 = 0 ∧
    kFr * 3 >= 262144 ∧
    kHead = 86016 ∧
    plan = (2688, 64) ∧
    43 * plan.2 = ceilDiv32 kFr := by
  decide

end ShannonEntropyBpat.BatchShortlistDecouplingAndIncrementalFrspecTailLaw

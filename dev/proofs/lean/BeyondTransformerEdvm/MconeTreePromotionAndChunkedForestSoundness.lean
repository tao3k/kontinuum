import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness Proofs & Constructive Adversarial Refutations for
Tree-Masked `M-Cone` Winning-Branch Direct Promotion (Single-CB Monotonic KV
Compaction + Hybrid-GDN Recurrent Replay) and Disjoint Multi-Wave Chunked
Hybrid-GDN Forest Partitioning
(`dev/proofs/lean/BeyondTransformerEdvm/MconeTreePromotionAndChunkedForestSoundness.lean`):

  - Winning-branch direct promotion from a single `EMUU-KV` `is_tree = 1` wave:
    strictly monotonic compaction (`acc[i] >= i`), mandatory `mg_kv_compact_tree`
    on non-contiguous branches (`winBranchIdx > 0`), single-CB Hybrid-GDN
    recurrent replay (`gdnPos = kvPos = prePos + committedLen`), explicit
    `postRoMode = 0` reset, and zero redundant full-model re-forward passes
  - Fail-closed disjoint multi-wave chunked forest partitioning for wide forests
    exceeding the Hybrid-GDN read-only width cap (`nodeCount <= 8` per wave vs
    `<= 16` on pure attention): zero dropped branches, zero cross-branch sibling
    leakage, read-only GDN preservation on every chunk, and atomic lineage
    restoration (`postPos = prePos`)
  - Six constructive adversarial refutations via
    `LeanPoo.Verification.refuteOptimization_disproves`

Zero `sorry`, zero external axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.MconeTreePromotionAndChunkedForestSoundness

open LeanPoo.Verification

def maxGdnTreeMconeNodes : Nat := 8
def maxAttnTreeMconeNodes : Nat := 16

def mconeTreeNodeCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then maxGdnTreeMconeNodes else maxAttnTreeMconeNodes

-- ============================================================================
-- Winning-Branch Direct Promotion (`is_tree = 1` + Single-CB KV/GDN Commit)
-- ============================================================================

structure MconeTreePromotion where
  nodeCount            : Nat
  branchCount          : Nat
  isRecurrent          : Bool
  isTreeFlag           : Nat
  waveGdnRoMode        : Nat
  postRoMode           : Nat
  siblingCrossBits     : Nat
  winBranchIdx         : Nat
  committedLen         : Nat
  accMonotonic         : Bool
  needsCompact         : Bool
  compactionDispatched : Bool
  recurInputsSaved     : Bool
  gdnReplayDispatched  : Bool
  prePos               : Nat
  kvPos                : Nat
  gdnPos               : Nat
  forwardWaves         : Nat
  commitCbs            : Nat
  evalAndPromoteUs     : Nat
  probeThenSerialUs    : Nat
  deriving DecidableEq, Repr

def mconeTreePromotionAdmissible (p : MconeTreePromotion) : Bool :=
  (2 ≤ p.branchCount) &&
  (p.branchCount < p.nodeCount) &&
  (p.nodeCount ≤ mconeTreeNodeCap p.isRecurrent) &&
  (p.isTreeFlag == 1) &&
  (p.siblingCrossBits == 0) &&
  (p.winBranchIdx < p.branchCount) &&
  (2 ≤ p.committedLen) &&
  (p.committedLen ≤ p.nodeCount) &&
  p.accMonotonic &&
  ((p.winBranchIdx == 0) || p.needsCompact) &&
  ((!p.needsCompact) || p.compactionDispatched) &&
  ((!p.isRecurrent) || ((p.waveGdnRoMode == 2) && p.recurInputsSaved && p.gdnReplayDispatched)) &&
  (p.postRoMode == 0) &&
  (p.kvPos == p.prePos + p.committedLen) &&
  (p.gdnPos == p.kvPos) &&
  (p.forwardWaves == 1) &&
  (p.commitCbs ≤ 1) &&
  (p.evalAndPromoteUs < p.probeThenSerialUs)

theorem admissibleMconeTreePromotion_lockstep_and_zero_reforward
    (p : MconeTreePromotion)
    (h : mconeTreePromotionAdmissible p = true) :
    p.kvPos = p.prePos + p.committedLen ∧
    p.gdnPos = p.prePos + p.committedLen ∧
    p.forwardWaves = 1 ∧
    p.postRoMode = 0 := by
  simp only [mconeTreePromotionAdmissible, Bool.and_eq_true, decide_eq_true_eq,
             beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hro0⟩, hkv⟩, hgdn⟩, hfw⟩, _⟩, _⟩
  exact ⟨hkv, by omega, hfw, hro0⟩

theorem admissibleMconeTreePromotion_noncontiguous_compacts_kv
    (p : MconeTreePromotion)
    (h : mconeTreePromotionAdmissible p = true)
    (hnb : p.winBranchIdx > 0) :
    p.needsCompact = true ∧ p.compactionDispatched = true ∧ p.accMonotonic = true := by
  simp only [mconeTreePromotionAdmissible, Bool.and_eq_true, Bool.or_eq_true,
             Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hmono⟩, hnc⟩, hcd⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩
  have hneed : p.needsCompact = true := by
    rcases hnc with h0 | h1
    · omega
    · exact h1
  have hdisp : p.compactionDispatched = true := by
    rcases hcd with hnf | hok
    · rw [hneed] at hnf; exact absurd hnf (by decide)
    · exact hok
  exact ⟨hneed, hdisp, hmono⟩

theorem admissibleMconeTreePromotion_recurrent_replays_in_lockstep
    (p : MconeTreePromotion)
    (h : mconeTreePromotionAdmissible p = true)
    (hrec : p.isRecurrent = true) :
    p.nodeCount ≤ maxGdnTreeMconeNodes ∧
    p.waveGdnRoMode = 2 ∧
    p.recurInputsSaved = true ∧
    p.gdnReplayDispatched = true ∧
    p.gdnPos = p.prePos + p.committedLen := by
  simp only [mconeTreePromotionAdmissible, mconeTreeNodeCap, hrec, ite_true,
             Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true',
             decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, hcap⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hrecInv⟩, _⟩, hkv⟩, hgdn⟩, _⟩, _⟩, _⟩
  rcases hrecInv with hfalse | ⟨⟨hro, hsave⟩, hrep⟩
  · exact absurd hfalse (by decide)
  · exact ⟨hcap, hro, hsave, hrep, by omega⟩

theorem admissibleMconeTreePromotion_eliminates_discard_latency
    (p : MconeTreePromotion)
    (h : mconeTreePromotionAdmissible p = true) :
    p.evalAndPromoteUs < p.probeThenSerialUs ∧ p.commitCbs ≤ 1 := by
  simp only [mconeTreePromotionAdmissible, Bool.and_eq_true, decide_eq_true_eq,
             beq_iff_eq] at h
  rcases h with ⟨⟨_, hcb⟩, hlat⟩
  exact ⟨hlat, hcb⟩

-- ============================================================================
-- Disjoint Multi-Wave Chunked Hybrid-GDN Forest Partitioning (`N > 8`)
-- ============================================================================

structure ChunkedMconeForest where
  branchCount        : Nat
  totalBranchNodes   : Nat
  maxSingleBranchLen : Nat
  isRecurrent        : Bool
  chunkCount         : Nat
  maxChunkNodes      : Nat
  minChunkRoMode     : Nat
  totalCrossBits     : Nat
  coveredBranches    : Nat
  coveredBranchNodes : Nat
  droppedBranches    : Nat
  prePos             : Nat
  postPos            : Nat
  postRoMode         : Nat
  chunkedForestUs    : Nat
  serialIsolatedUs   : Nat
  deriving DecidableEq, Repr

def chunkedMconeForestAdmissible (f : ChunkedMconeForest) : Bool :=
  (2 ≤ f.branchCount) &&
  (f.branchCount ≤ f.totalBranchNodes) &&
  (1 ≤ f.maxSingleBranchLen) &&
  (f.maxSingleBranchLen + 1 ≤ mconeTreeNodeCap f.isRecurrent) &&
  (1 ≤ f.chunkCount) &&
  (f.maxChunkNodes ≤ mconeTreeNodeCap f.isRecurrent) &&
  ((!f.isRecurrent) || ((1 ≤ f.minChunkRoMode) && (f.minChunkRoMode ≤ 2))) &&
  (f.totalCrossBits == 0) &&
  (f.coveredBranches == f.branchCount) &&
  (f.coveredBranchNodes == f.totalBranchNodes) &&
  (f.droppedBranches == 0) &&
  (f.postPos == f.prePos) &&
  (f.postRoMode == 0) &&
  (f.chunkedForestUs < f.serialIsolatedUs)

theorem admissibleChunkedMconeForest_preserves_gdn_ro_cap
    (f : ChunkedMconeForest)
    (h : chunkedMconeForestAdmissible f = true)
    (hrec : f.isRecurrent = true) :
    f.maxChunkNodes ≤ maxGdnTreeMconeNodes ∧
    f.maxSingleBranchLen ≤ 7 ∧
    1 ≤ f.minChunkRoMode ∧
    f.minChunkRoMode ≤ 2 := by
  simp only [chunkedMconeForestAdmissible, mconeTreeNodeCap, maxGdnTreeMconeNodes,
             hrec, ite_true, Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true',
             decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, hbr⟩, _⟩, hcap⟩, hro⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩
  rcases hro with hfalse | ⟨hlo, hhi⟩
  · exact absurd hfalse (by decide)
  · exact ⟨hcap, by omega, hlo, hhi⟩

theorem admissibleChunkedMconeForest_complete_and_zero_leakage
    (f : ChunkedMconeForest)
    (h : chunkedMconeForestAdmissible f = true) :
    f.coveredBranches = f.branchCount ∧
    f.coveredBranchNodes = f.totalBranchNodes ∧
    f.droppedBranches = 0 ∧
    f.totalCrossBits = 0 := by
  simp only [chunkedMconeForestAdmissible, Bool.and_eq_true, decide_eq_true_eq,
             beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨_, hxb⟩, hcb⟩, hcn⟩, hdrop⟩, _⟩, _⟩, _⟩
  exact ⟨hcb, hcn, hdrop, hxb⟩

theorem admissibleChunkedMconeForest_conserves_lineage_and_dominates_serial
    (f : ChunkedMconeForest)
    (h : chunkedMconeForestAdmissible f = true) :
    f.postPos = f.prePos ∧ f.postRoMode = 0 ∧ f.chunkedForestUs < f.serialIsolatedUs := by
  simp only [chunkedMconeForestAdmissible, Bool.and_eq_true, decide_eq_true_eq,
             beq_iff_eq] at h
  rcases h with ⟨⟨⟨_, hpos⟩, hro0⟩, hlat⟩
  exact ⟨hpos, hro0, hlat⟩

-- ============================================================================
-- Six Constructive Adversarial Refutations (`LeanPoo.Verification`)
-- ============================================================================

def unsafeNonMonotonicPromotion (p : MconeTreePromotion) : Bool :=
  (2 ≤ p.branchCount) && (p.branchCount < p.nodeCount) &&
  (p.nodeCount ≤ mconeTreeNodeCap p.isRecurrent) && (p.isTreeFlag == 1) &&
  (p.siblingCrossBits == 0) && (p.winBranchIdx < p.branchCount) &&
  (2 ≤ p.committedLen) && (p.committedLen ≤ p.nodeCount) &&
  ((p.winBranchIdx == 0) || p.needsCompact) &&
  ((!p.needsCompact) || p.compactionDispatched) &&
  ((!p.isRecurrent) || ((p.waveGdnRoMode == 2) && p.recurInputsSaved && p.gdnReplayDispatched)) &&
  (p.postRoMode == 0) && (p.kvPos == p.prePos + p.committedLen) &&
  (p.gdnPos == p.kvPos) && (p.forwardWaves == 1) && (p.commitCbs ≤ 1) &&
  (p.evalAndPromoteUs < p.probeThenSerialUs)

theorem refute_non_monotonic_compaction :
    ¬ ∀ p : MconeTreePromotion,
      decide (unsafeNonMonotonicPromotion p = mconeTreePromotionAdmissible p) = true := by
  let w : MconeTreePromotion :=
    { nodeCount := 7, branchCount := 3, isRecurrent := true, isTreeFlag := 1
      waveGdnRoMode := 2, postRoMode := 0, siblingCrossBits := 0
      winBranchIdx := 1, committedLen := 3, accMonotonic := false
      needsCompact := true, compactionDispatched := true
      recurInputsSaved := true, gdnReplayDispatched := true
      prePos := 43, kvPos := 46, gdnPos := 46
      forwardWaves := 1, commitCbs := 1, evalAndPromoteUs := 45000, probeThenSerialUs := 102000 }
  refine refuteOptimization_disproves [w] mconeTreePromotionAdmissible unsafeNonMonotonicPromotion
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeSkipNonContigCompact (p : MconeTreePromotion) : Bool :=
  (2 ≤ p.branchCount) && (p.branchCount < p.nodeCount) &&
  (p.nodeCount ≤ mconeTreeNodeCap p.isRecurrent) && (p.isTreeFlag == 1) &&
  (p.siblingCrossBits == 0) && (p.winBranchIdx < p.branchCount) &&
  (2 ≤ p.committedLen) && (p.committedLen ≤ p.nodeCount) &&
  p.accMonotonic &&
  ((!p.isRecurrent) || ((p.waveGdnRoMode == 2) && p.recurInputsSaved && p.gdnReplayDispatched)) &&
  (p.postRoMode == 0) && (p.kvPos == p.prePos + p.committedLen) &&
  (p.gdnPos == p.kvPos) && (p.forwardWaves == 1) && (p.commitCbs ≤ 1) &&
  (p.evalAndPromoteUs < p.probeThenSerialUs)

theorem refute_uncompacted_noncontiguous_branch :
    ¬ ∀ p : MconeTreePromotion,
      decide (unsafeSkipNonContigCompact p = mconeTreePromotionAdmissible p) = true := by
  let w : MconeTreePromotion :=
    { nodeCount := 7, branchCount := 3, isRecurrent := true, isTreeFlag := 1
      waveGdnRoMode := 2, postRoMode := 0, siblingCrossBits := 0
      winBranchIdx := 2, committedLen := 3, accMonotonic := true
      needsCompact := true, compactionDispatched := false
      recurInputsSaved := true, gdnReplayDispatched := true
      prePos := 43, kvPos := 46, gdnPos := 46
      forwardWaves := 1, commitCbs := 1, evalAndPromoteUs := 45000, probeThenSerialUs := 102000 }
  refine refuteOptimization_disproves [w] mconeTreePromotionAdmissible unsafeSkipNonContigCompact
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeSkipRecurrentReplay (p : MconeTreePromotion) : Bool :=
  (2 ≤ p.branchCount) && (p.branchCount < p.nodeCount) &&
  (p.nodeCount ≤ mconeTreeNodeCap p.isRecurrent) && (p.isTreeFlag == 1) &&
  (p.siblingCrossBits == 0) && (p.winBranchIdx < p.branchCount) &&
  (2 ≤ p.committedLen) && (p.committedLen ≤ p.nodeCount) &&
  p.accMonotonic && ((p.winBranchIdx == 0) || p.needsCompact) &&
  ((!p.needsCompact) || p.compactionDispatched) &&
  (p.postRoMode == 0) && (p.kvPos == p.prePos + p.committedLen) &&
  (p.forwardWaves == 1) && (p.commitCbs ≤ 1) &&
  (p.evalAndPromoteUs < p.probeThenSerialUs)

theorem refute_recurrent_promote_without_gdn_replay :
    ¬ ∀ p : MconeTreePromotion,
      decide (unsafeSkipRecurrentReplay p = mconeTreePromotionAdmissible p) = true := by
  let w : MconeTreePromotion :=
    { nodeCount := 7, branchCount := 3, isRecurrent := true, isTreeFlag := 1
      waveGdnRoMode := 2, postRoMode := 0, siblingCrossBits := 0
      winBranchIdx := 1, committedLen := 3, accMonotonic := true
      needsCompact := true, compactionDispatched := true
      recurInputsSaved := true, gdnReplayDispatched := false
      prePos := 43, kvPos := 46, gdnPos := 43
      forwardWaves := 1, commitCbs := 1, evalAndPromoteUs := 45000, probeThenSerialUs := 102000 }
  refine refuteOptimization_disproves [w] mconeTreePromotionAdmissible unsafeSkipRecurrentReplay
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeStaleRoModeAfterPromote (p : MconeTreePromotion) : Bool :=
  (2 ≤ p.branchCount) && (p.branchCount < p.nodeCount) &&
  (p.nodeCount ≤ mconeTreeNodeCap p.isRecurrent) && (p.isTreeFlag == 1) &&
  (p.siblingCrossBits == 0) && (p.winBranchIdx < p.branchCount) &&
  (2 ≤ p.committedLen) && (p.committedLen ≤ p.nodeCount) &&
  p.accMonotonic && ((p.winBranchIdx == 0) || p.needsCompact) &&
  ((!p.needsCompact) || p.compactionDispatched) &&
  ((!p.isRecurrent) || ((p.waveGdnRoMode == 2) && p.recurInputsSaved && p.gdnReplayDispatched)) &&
  (p.kvPos == p.prePos + p.committedLen) && (p.gdnPos == p.kvPos) &&
  (p.forwardWaves == 1) && (p.commitCbs ≤ 1) &&
  (p.evalAndPromoteUs < p.probeThenSerialUs)

theorem refute_stale_ro_mode_after_promote :
    ¬ ∀ p : MconeTreePromotion,
      decide (unsafeStaleRoModeAfterPromote p = mconeTreePromotionAdmissible p) = true := by
  let w : MconeTreePromotion :=
    { nodeCount := 7, branchCount := 3, isRecurrent := true, isTreeFlag := 1
      waveGdnRoMode := 2, postRoMode := 2, siblingCrossBits := 0
      winBranchIdx := 0, committedLen := 3, accMonotonic := true
      needsCompact := false, compactionDispatched := false
      recurInputsSaved := true, gdnReplayDispatched := true
      prePos := 43, kvPos := 46, gdnPos := 46
      forwardWaves := 1, commitCbs := 1, evalAndPromoteUs := 45000, probeThenSerialUs := 102000 }
  refine refuteOptimization_disproves [w] mconeTreePromotionAdmissible unsafeStaleRoModeAfterPromote
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeUnboundedGdnForest (f : ChunkedMconeForest) : Bool :=
  (2 ≤ f.branchCount) && (f.branchCount ≤ f.totalBranchNodes) &&
  (1 ≤ f.maxSingleBranchLen) && (1 ≤ f.chunkCount) &&
  (f.totalCrossBits == 0) && (f.coveredBranches == f.branchCount) &&
  (f.coveredBranchNodes == f.totalBranchNodes) && (f.droppedBranches == 0) &&
  (f.postPos == f.prePos) && (f.postRoMode == 0) &&
  (f.chunkedForestUs < f.serialIsolatedUs)

theorem refute_wide_forest_overflowing_gdn_cap :
    ¬ ∀ f : ChunkedMconeForest,
      decide (unsafeUnboundedGdnForest f = chunkedMconeForestAdmissible f) = true := by
  let w : ChunkedMconeForest :=
    { branchCount := 6, totalBranchNodes := 12, maxSingleBranchLen := 2
      isRecurrent := true, chunkCount := 1, maxChunkNodes := 13
      minChunkRoMode := 0, totalCrossBits := 0, coveredBranches := 6
      coveredBranchNodes := 12, droppedBranches := 0, prePos := 43, postPos := 43
      postRoMode := 0, chunkedForestUs := 82000, serialIsolatedUs := 420000 }
  refine refuteOptimization_disproves [w] chunkedMconeForestAdmissible unsafeUnboundedGdnForest
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeTruncatingForest (f : ChunkedMconeForest) : Bool :=
  (2 ≤ f.branchCount) && (f.branchCount ≤ f.totalBranchNodes) &&
  (1 ≤ f.maxSingleBranchLen) && (f.maxSingleBranchLen + 1 ≤ mconeTreeNodeCap f.isRecurrent) &&
  (1 ≤ f.chunkCount) && (f.maxChunkNodes ≤ mconeTreeNodeCap f.isRecurrent) &&
  ((!f.isRecurrent) || ((1 ≤ f.minChunkRoMode) && (f.minChunkRoMode ≤ 2))) &&
  (f.totalCrossBits == 0) && (f.postPos == f.prePos) &&
  (f.postRoMode == 0) && (f.chunkedForestUs < f.serialIsolatedUs)

theorem refute_chunked_forest_dropping_branch :
    ¬ ∀ f : ChunkedMconeForest,
      decide (unsafeTruncatingForest f = chunkedMconeForestAdmissible f) = true := by
  let w : ChunkedMconeForest :=
    { branchCount := 6, totalBranchNodes := 12, maxSingleBranchLen := 2
      isRecurrent := true, chunkCount := 2, maxChunkNodes := 7
      minChunkRoMode := 2, totalCrossBits := 0, coveredBranches := 5
      coveredBranchNodes := 10, droppedBranches := 1, prePos := 43, postPos := 43
      postRoMode := 0, chunkedForestUs := 85000, serialIsolatedUs := 420000 }
  refine refuteOptimization_disproves [w] chunkedMconeForestAdmissible unsafeTruncatingForest
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

end BeyondTransformerEdvm.MconeTreePromotionAndChunkedForestSoundness

import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness Proofs & Constructive Adversarial Refutations for
Wide-Forest Direct `M-Cone` Promotion (Fast-Path Zero-Extra-Forward Final-Chunk
Single-CB Commit + General-Path Targeted Advance) and Multi-Round Certified
Beam-Tree Rollout (Scheme-Heavy Search + Lean 4 Proof-Frame Digest Chaining +
Atomic Fail-Closed Lineage Rollback)
(`dev/proofs/lean/BeyondTransformerEdvm/MconeBeamRolloutAndForestPromotionSoundness.lean`):

  - Wide-Forest Direct Promotion (`WideForestPromotion`): disjoint chunks all
    bounded by hardware cap (`<= 8` Hybrid GDN, `<= 16` pure attention), zero
    cross-branch sibling leakage, zero extra forward waves when the promoted
    branch resides in the final chunk (`selectedChunkIdx + 1 = chunkCount`), at
    most one targeted forward wave when promoted from an earlier chunk, lockstep
    `gdnPos = kvPos = prePos + committedLen`, explicit `postRoMode = 0`, and
    full 8-obligation Lean 4 proof-kernel discharge (`certMask = 255`)
  - Multi-Round Certified Beam-Tree Rollout (`MconeBeamRollout`): strictly
    monotonic cumulative position `finalPos = startPos + totalCommittedTokens`
    (`totalCommittedTokens >= 2 * roundsExecuted`), per-round Lean 4 proof-frame
    discharge (`certifiedRounds = roundsExecuted`), intact cryptographic digest
    chaining across rounds, atomic rollback to the last certified lineage slot
    on any failed round, and strict latency dominance over serial multi-round
    exploration
  - Six constructive adversarial refutations via
    `LeanPoo.Verification.refuteOptimization_disproves`

Zero `sorry`, zero external axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.MconeBeamRolloutAndForestPromotionSoundness

open LeanPoo.Verification

def maxGdnTreeMconeNodes : Nat := 8
def maxAttnTreeMconeNodes : Nat := 16
def fullPromotionCertMask : Nat := 255

def mconeNodeCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then maxGdnTreeMconeNodes else maxAttnTreeMconeNodes

-- ============================================================================
-- Wide-Forest Direct Promotion (Fast-Path Final Chunk vs General-Path)
-- ============================================================================

structure WideForestPromotion where
  branchCount       : Nat
  coveredBranches   : Nat
  chunkCount        : Nat
  maxChunkNodes     : Nat
  isRecurrent       : Bool
  minChunkRoMode    : Nat
  totalCrossBits    : Nat
  selectedBranchIdx : Nat
  selectedChunkIdx  : Nat
  fastPathUsed      : Bool
  extraForwardWaves : Nat
  commitCbs         : Nat
  prePos            : Nat
  committedLen      : Nat
  kvPos             : Nat
  gdnPos            : Nat
  postRoMode        : Nat
  certMask          : Nat
  promoteTotalUs    : Nat
  serialExploreUs   : Nat
  deriving DecidableEq, Repr

def wideForestPromotionAdmissible (f : WideForestPromotion) : Bool :=
  (2 ≤ f.branchCount) &&
  (f.coveredBranches == f.branchCount) &&
  (1 ≤ f.chunkCount) &&
  (f.maxChunkNodes ≤ mconeNodeCap f.isRecurrent) &&
  (f.totalCrossBits == 0) &&
  ((!f.isRecurrent) || ((1 ≤ f.minChunkRoMode) && (f.minChunkRoMode ≤ 2))) &&
  (f.selectedBranchIdx < f.branchCount) &&
  (f.selectedChunkIdx < f.chunkCount) &&
  ((!f.fastPathUsed) || ((f.selectedChunkIdx + 1 == f.chunkCount) && (f.extraForwardWaves == 0))) &&
  (f.fastPathUsed || (f.extraForwardWaves ≤ 1)) &&
  (f.commitCbs ≤ 1) &&
  (2 ≤ f.committedLen) &&
  (f.kvPos == f.prePos + f.committedLen) &&
  (f.gdnPos == f.kvPos) &&
  (f.postRoMode == 0) &&
  (f.certMask == fullPromotionCertMask) &&
  (f.promoteTotalUs < f.serialExploreUs)

theorem admissibleWideForestPromotion_fastPath_zero_extra_forward
    (f : WideForestPromotion)
    (h : wideForestPromotionAdmissible f = true)
    (hfp : f.fastPathUsed = true) :
    f.selectedChunkIdx + 1 = f.chunkCount ∧
    f.extraForwardWaves = 0 ∧
    f.kvPos = f.prePos + f.committedLen ∧
    f.gdnPos = f.prePos + f.committedLen ∧
    f.postRoMode = 0 := by
  simp only [wideForestPromotionAdmissible, Bool.and_eq_true, Bool.or_eq_true,
             Bool.not_eq_true', decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hfpRule⟩, _⟩, _⟩, _⟩, hkv⟩, hgdn⟩, hro0⟩, _⟩, _⟩
  have hfpCon : f.selectedChunkIdx + 1 = f.chunkCount ∧ f.extraForwardWaves = 0 := by
    rcases hfpRule with hfalse | hok
    · rw [hfp] at hfalse; exact absurd hfalse (by decide)
    · exact hok
  exact ⟨hfpCon.1, hfpCon.2, hkv, by omega, hro0⟩

theorem admissibleWideForestPromotion_generalPath_bounded_advance_and_certified
    (f : WideForestPromotion)
    (h : wideForestPromotionAdmissible f = true)
    (hrec : f.isRecurrent = true) :
    f.maxChunkNodes ≤ maxGdnTreeMconeNodes ∧
    f.extraForwardWaves ≤ 1 ∧
    f.certMask = fullPromotionCertMask ∧
    f.totalCrossBits = 0 := by
  simp only [wideForestPromotionAdmissible, mconeNodeCap, hrec, ite_true,
             Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true',
             decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, hcap⟩, hxb⟩, _⟩, _⟩, _⟩, hfp⟩, hgp⟩, _⟩, _⟩, _⟩, _⟩, _⟩, hcm⟩, _⟩
  have hex : f.extraForwardWaves ≤ 1 := by
    rcases hgp with htr | hle
    · rcases hfp with hfl | hcon
      · rw [htr] at hfl; exact absurd hfl (by decide)
      · omega
    · exact hle
  exact ⟨hcap, hex, hcm, hxb⟩

-- ============================================================================
-- Multi-Round Certified Beam-Tree Rollout (Scheme-Heavy x Lean-4-FFI Chain)
-- ============================================================================

structure MconeBeamRollout where
  maxRounds               : Nat
  roundsExecuted          : Nat
  certifiedRounds         : Nat
  isRecurrent             : Bool
  maxRoundChunkNodes      : Nat
  startPos                : Nat
  totalCommittedTokens    : Nat
  finalPos                : Nat
  digestChainIntact       : Bool
  failedRoundOccurred     : Bool
  rolledBackToLastCertSlot : Bool
  lastCertifiedPos        : Nat
  postRoMode              : Nat
  beamTotalUs             : Nat
  serialMultiRoundUs      : Nat
  deriving DecidableEq, Repr

def mconeBeamRolloutAdmissible (r : MconeBeamRollout) : Bool :=
  (1 ≤ r.maxRounds) &&
  (r.roundsExecuted ≤ r.maxRounds) &&
  (r.maxRoundChunkNodes ≤ mconeNodeCap r.isRecurrent) &&
  (r.certifiedRounds == r.roundsExecuted) &&
  r.digestChainIntact &&
  (r.postRoMode == 0) &&
  (if r.failedRoundOccurred then
     r.rolledBackToLastCertSlot &&
     (r.finalPos == r.lastCertifiedPos) &&
     (r.lastCertifiedPos == r.startPos + r.totalCommittedTokens)
   else
     (1 ≤ r.roundsExecuted) &&
     (2 * r.roundsExecuted ≤ r.totalCommittedTokens) &&
     (r.finalPos == r.startPos + r.totalCommittedTokens) &&
     (r.beamTotalUs < r.serialMultiRoundUs))

theorem admissibleMconeBeamRollout_success_monotonic_and_dominant
    (r : MconeBeamRollout)
    (h : mconeBeamRolloutAdmissible r = true)
    (hnf : r.failedRoundOccurred = false) :
    1 ≤ r.roundsExecuted ∧
    r.certifiedRounds = r.roundsExecuted ∧
    2 * r.roundsExecuted ≤ r.totalCommittedTokens ∧
    r.finalPos = r.startPos + r.totalCommittedTokens ∧
    r.digestChainIntact = true ∧
    r.beamTotalUs < r.serialMultiRoundUs := by
  simp only [mconeBeamRolloutAdmissible, hnf, Bool.false_eq_true, ite_false,
             Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, hcert⟩, hchain⟩, _⟩, ⟨⟨⟨hr1, htok⟩, hfin⟩, hlat⟩⟩
  exact ⟨hr1, hcert, htok, hfin, hchain, hlat⟩

theorem admissibleMconeBeamRollout_failure_rolls_back_atomically
    (r : MconeBeamRollout)
    (h : mconeBeamRolloutAdmissible r = true)
    (hf : r.failedRoundOccurred = true) :
    r.rolledBackToLastCertSlot = true ∧
    r.finalPos = r.lastCertifiedPos ∧
    r.postRoMode = 0 := by
  simp only [mconeBeamRolloutAdmissible, hf, ite_true,
             Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, hro0⟩, ⟨⟨hrb, hfin⟩, _⟩⟩
  exact ⟨hrb, hfin, hro0⟩

-- ============================================================================
-- Six Constructive Adversarial Refutations (`refuteOptimization_disproves`)
-- ============================================================================

theorem refutation1_fastPath_on_nonfinal_chunk_refuted :
    ¬ ∀ a : WideForestPromotion,
      decide ((a.fastPathUsed && decide (a.selectedChunkIdx + 1 < a.chunkCount)) =
              wideForestPromotionAdmissible a) = true := by
  let w : WideForestPromotion := {
    branchCount := 6, coveredBranches := 6, chunkCount := 2, maxChunkNodes := 7,
    isRecurrent := true, minChunkRoMode := 2, totalCrossBits := 0,
    selectedBranchIdx := 1, selectedChunkIdx := 0, fastPathUsed := true,
    extraForwardWaves := 0, commitCbs := 1, prePos := 23, committedLen := 3,
    kvPos := 26, gdnPos := 26, postRoMode := 0, certMask := 255,
    promoteTotalUs := 102200, serialExploreUs := 357720 }
  refine refuteOptimization_disproves [w]
    wideForestPromotionAdmissible
    (fun x => x.fastPathUsed && decide (x.selectedChunkIdx + 1 < x.chunkCount))
    (fun _ safe cand => decide (cand = safe))
    w ?_
  decide

theorem refutation2_uncertified_wide_forest_promotion_refuted :
    ¬ ∀ a : WideForestPromotion,
      decide (decide (a.certMask < fullPromotionCertMask) =
              wideForestPromotionAdmissible a) = true := by
  let w : WideForestPromotion := {
    branchCount := 6, coveredBranches := 6, chunkCount := 2, maxChunkNodes := 7,
    isRecurrent := true, minChunkRoMode := 2, totalCrossBits := 0,
    selectedBranchIdx := 4, selectedChunkIdx := 1, fastPathUsed := true,
    extraForwardWaves := 0, commitCbs := 1, prePos := 23, committedLen := 3,
    kvPos := 26, gdnPos := 26, postRoMode := 0, certMask := 127,
    promoteTotalUs := 102200, serialExploreUs := 357720 }
  refine refuteOptimization_disproves [w]
    wideForestPromotionAdmissible
    (fun x => decide (x.certMask < fullPromotionCertMask))
    (fun _ safe cand => decide (cand = safe))
    w ?_
  decide

theorem refutation3_skip_lean_round_certification_refuted :
    ¬ ∀ a : MconeBeamRollout,
      decide (decide (a.certifiedRounds < a.roundsExecuted) =
              mconeBeamRolloutAdmissible a) = true := by
  let w : MconeBeamRollout := {
    maxRounds := 2, roundsExecuted := 2, certifiedRounds := 1,
    isRecurrent := true, maxRoundChunkNodes := 7, startPos := 23,
    totalCommittedTokens := 6, finalPos := 29, digestChainIntact := true,
    failedRoundOccurred := false, rolledBackToLastCertSlot := false,
    lastCertifiedPos := 29, postRoMode := 0,
    beamTotalUs := 112000, serialMultiRoundUs := 230000 }
  refine refuteOptimization_disproves [w]
    mconeBeamRolloutAdmissible
    (fun x => decide (x.certifiedRounds < x.roundsExecuted))
    (fun _ safe cand => decide (cand = safe))
    w ?_
  decide

theorem refutation4_broken_digest_chain_refuted :
    ¬ ∀ a : MconeBeamRollout,
      decide ((!a.digestChainIntact) = mconeBeamRolloutAdmissible a) = true := by
  let w : MconeBeamRollout := {
    maxRounds := 2, roundsExecuted := 2, certifiedRounds := 2,
    isRecurrent := true, maxRoundChunkNodes := 7, startPos := 23,
    totalCommittedTokens := 6, finalPos := 29, digestChainIntact := false,
    failedRoundOccurred := false, rolledBackToLastCertSlot := false,
    lastCertifiedPos := 29, postRoMode := 0,
    beamTotalUs := 112000, serialMultiRoundUs := 230000 }
  refine refuteOptimization_disproves [w]
    mconeBeamRolloutAdmissible
    (fun x => !x.digestChainIntact)
    (fun _ safe cand => decide (cand = safe))
    w ?_
  decide

theorem refutation5_failed_round_without_rollback_refuted :
    ¬ ∀ a : MconeBeamRollout,
      decide ((a.failedRoundOccurred && !a.rolledBackToLastCertSlot) =
              mconeBeamRolloutAdmissible a) = true := by
  let w : MconeBeamRollout := {
    maxRounds := 2, roundsExecuted := 1, certifiedRounds := 1,
    isRecurrent := true, maxRoundChunkNodes := 7, startPos := 23,
    totalCommittedTokens := 3, finalPos := 29, digestChainIntact := true,
    failedRoundOccurred := true, rolledBackToLastCertSlot := false,
    lastCertifiedPos := 26, postRoMode := 0,
    beamTotalUs := 112000, serialMultiRoundUs := 230000 }
  refine refuteOptimization_disproves [w]
    mconeBeamRolloutAdmissible
    (fun x => x.failedRoundOccurred && !x.rolledBackToLastCertSlot)
    (fun _ safe cand => decide (cand = safe))
    w ?_
  decide

theorem refutation6_round_exceeding_gdn_chunk_cap_refuted :
    ¬ ∀ a : MconeBeamRollout,
      decide ((a.isRecurrent && decide (a.maxRoundChunkNodes > maxGdnTreeMconeNodes)) =
              mconeBeamRolloutAdmissible a) = true := by
  let w : MconeBeamRollout := {
    maxRounds := 2, roundsExecuted := 2, certifiedRounds := 2,
    isRecurrent := true, maxRoundChunkNodes := 9, startPos := 23,
    totalCommittedTokens := 6, finalPos := 29, digestChainIntact := true,
    failedRoundOccurred := false, rolledBackToLastCertSlot := false,
    lastCertifiedPos := 29, postRoMode := 0,
    beamTotalUs := 112000, serialMultiRoundUs := 230000 }
  refine refuteOptimization_disproves [w]
    mconeBeamRolloutAdmissible
    (fun x => x.isRecurrent && decide (x.maxRoundChunkNodes > maxGdnTreeMconeNodes))
    (fun _ safe cand => decide (cand = safe))
    w ?_
  decide

end BeyondTransformerEdvm.MconeBeamRolloutAndForestPromotionSoundness

/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Formal Red-Blue Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Wave D15 Zero-Extra-Byte Centroid-Proxy &
   Hybrid-UCB Stage-1 Thermodynamic Ranking:
     1. `LeanPoo.C4.VerifiedOrder` acyclic layering of `CentroidProxyRanker`
        between `PyramidalSuperBlockIndex` and `ThermodynamicSiliconRouter`.
     2. Convex Sandwich & Monotonicity Invariants (`Theorem 2`):
        - For every block with `centroid <= ub` and `0 <= beta <= 1` (`betaBps <= 10000`),
          `centroid <= hybridUcb(beta) <= ub`, `hybridUcb(0) = centroid`,
          `hybridUcb(1) = ub`, and `hybridUcb` is monotone in `beta`.
     3. Zero-Variance Exactness (`Theorem 3`):
        - Whenever a block is tight (`centroid = exactMax = ub`), every `beta`
          recovers `exactMax` identically.
     4. `[RED-NEG 101]` Variance-Inflation Inversion Witness:
        - Proves that pure `upper-bound` ranking can be inverted by a noisy
          high-radius block, while `centroid-proxy` and `hybrid-ucb (beta = 0.15)`
          both select the true tight high-signal argmax block.
     5. Fail-Closed Track Separation (`Theorem 4` & `[RED-NEG 102..103]`):
        - `flat-strict-zero-ulp` MUST reject `centroid-proxy` and any `beta < 1`
          because `centroid < exactMax` can drop an active token (`[RED-NEG 102]`).
        - Out-of-range `betaBps > 10000` violates the upper sandwich (`[RED-NEG 103]`).
     6. Exact Softmax Mass-Improvement Dominance (`Theorem 5` & `[RED-NEG 104]`):
        - Replacing a lower-mass selected block with a higher-mass block strictly
          improves retained mass and strictly reduces `2 * Z_drop` L1 error.
     7. `LeanPoo.Proof.Patch` / `Invalidation` Primary `0-ULP` Decode Isolation
        (`Theorem 6` & `[RED-NEG 105]`).

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.CentroidProxyStageOneRankingSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Linearization of `CentroidProxyRanker` -/

private def centroidRankerGraph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",        [],                                        true⟩,
  ⟨"OrgContextIrEngine",         [["AlgorithmEngineBase"]],                 false⟩,
  ⟨"SubspacePyramidalBounds",    [["OrgContextIrEngine"]],                  false⟩,
  ⟨"PyramidalSuperBlockIndex",   [["SubspacePyramidalBounds"]],             false⟩,
  ⟨"CentroidProxyRanker",        [["PyramidalSuperBlockIndex"]],            false⟩,
  ⟨"ThermodynamicSiliconRouter", [["CentroidProxyRanker"]],                 false⟩,
  ⟨"SiliconPyramidalBridge",     [["ThermodynamicSiliconRouter"]],          false⟩,
  ⟨"EpistemicChatSession",       [["AlgorithmEngineBase"]],                 false⟩,
  ⟨"EpistemicChatIcsBridge",     [["EpistemicChatSession"],
                                  ["SiliconPyramidalBridge"]],              false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder centroidRankerGraph "EpistemicChatIcsBridge" ==
  some ["EpistemicChatIcsBridge", "EpistemicChatSession",
        "SiliconPyramidalBridge", "ThermodynamicSiliconRouter",
        "CentroidProxyRanker", "PyramidalSuperBlockIndex",
        "SubspacePyramidalBounds", "OrgContextIrEngine", "AlgorithmEngineBase"]

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder` Acyclic Centroid-Proxy Ranker Layering):
    Inserting `CentroidProxyRanker` cleanly between `PyramidalSuperBlockIndex`
    and `ThermodynamicSiliconRouter` preserves a unique cycle-free C4 order
    (`GLOBAL_SCC = 0`). -/
theorem theorem_centroid_proxy_c4_linearizes_acyclic :
    ∃ ord : VerifiedOrder centroidRankerGraph "EpistemicChatIcsBridge",
      ord.output = ["EpistemicChatIcsBridge", "EpistemicChatSession",
                    "SiliconPyramidalBridge", "ThermodynamicSiliconRouter",
                    "CentroidProxyRanker", "PyramidalSuperBlockIndex",
                    "SubspacePyramidalBounds", "OrgContextIrEngine",
                    "AlgorithmEngineBase"] := by
  refine ⟨?_, ?_⟩
  · exact (linearizeVerified centroidRankerGraph "EpistemicChatIcsBridge").toOption.get
      (by native_decide)
  · native_decide

/-! ## 2. Convex Sandwich, Zero-Variance Exactness & `[RED-NEG 101]` -/

/-- Exact integer scaling denominator for `beta in [0, 1]` (`10000` bps = `1.0`). -/
def betaScale : Int := 10000

/-- A leaf block's Stage-1 summary scores: clamped centroid proxy `centroid`,
    true exact block maximum `exactMax`, and Three-Way upper bound `ub`. -/
structure StageOneBlockScores where
  centroid : Int
  exactMax : Int
  ub       : Int
  deriving DecidableEq, Repr

/-- Soundness predicate for a leaf block summary:
    `centroid <= exactMax <= ub` (block mean/clamped proxy never exceeds upper bound). -/
def blockScoresOrdered (b : StageOneBlockScores) : Prop :=
  b.centroid ≤ b.exactMax ∧ b.exactMax ≤ b.ub

/-- Scaled Hybrid-UCB score `10000 * (centroid + (betaBps / 10000) * (ub - centroid))`. -/
def hybridUcbScaled (c ub : Int) (betaBps : Nat) : Int :=
  betaScale * c + (betaBps : Int) * (ub - c)

/-- Theorem 2 (Convex Sandwich, Endpoint Identity & Beta-Monotonicity):
    For any `c <= ub` and `betaBps <= 10000`:
      1. `10000 * c <= hybridUcbScaled c ub betaBps <= 10000 * ub`
      2. `hybridUcbScaled c ub 0 = 10000 * c` (`centroid-proxy`)
      3. `hybridUcbScaled c ub 10000 = 10000 * ub` (`upper-bound`)
      4. `beta1 <= beta2 -> hybridUcbScaled c ub beta1 <= hybridUcbScaled c ub beta2`. -/
theorem theorem_hybrid_ucb_convex_sandwich
    (c ub : Int) (betaBps : Nat)
    (hLe : c ≤ ub)
    (hBeta : betaBps ≤ 10000) :
    betaScale * c ≤ hybridUcbScaled c ub betaBps ∧
    hybridUcbScaled c ub betaBps ≤ betaScale * ub ∧
    hybridUcbScaled c ub 0 = betaScale * c ∧
    hybridUcbScaled c ub 10000 = betaScale * ub := by
  have hDiff : 0 ≤ ub - c := by omega
  have hBNonneg : (0 : Int) ≤ (betaBps : Int) := by omega
  have hBLe : (betaBps : Int) ≤ betaScale := by
    unfold betaScale
    omega
  have hProdNonneg : 0 ≤ (betaBps : Int) * (ub - c) :=
    Int.mul_nonneg hBNonneg hDiff
  have hProdLe : (betaBps : Int) * (ub - c) ≤ betaScale * (ub - c) :=
    Int.mul_le_mul_of_nonneg_right hBLe hDiff
  refine ⟨?_, ?_, ?_, ?_⟩
  · unfold hybridUcbScaled
    omega
  · unfold hybridUcbScaled
    have hExp : betaScale * c + betaScale * (ub - c) = betaScale * ub := by
      rw [← Int.mul_add]
      have hSub : c + (ub - c) = ub := by omega
      rw [hSub]
    omega
  · unfold hybridUcbScaled
    simp
  · unfold hybridUcbScaled betaScale
    have hExp : (10000 : Int) * c + (10000 : Int) * (ub - c) = (10000 : Int) * ub := by
      rw [← Int.mul_add]
      have hSub : c + (ub - c) = ub := by omega
      rw [hSub]
    simpa using hExp

/-- Monotonicity of `hybridUcbScaled` with respect to `betaBps`. -/
theorem theorem_hybrid_ucb_monotone_in_beta
    (c ub : Int) (b1 b2 : Nat)
    (hLe : c ≤ ub)
    (hB : b1 ≤ b2) :
    hybridUcbScaled c ub b1 ≤ hybridUcbScaled c ub b2 := by
  unfold hybridUcbScaled
  have hDiff : 0 ≤ ub - c := by omega
  have hBInt : (b1 : Int) ≤ (b2 : Int) := by omega
  have hMul : (b1 : Int) * (ub - c) ≤ (b2 : Int) * (ub - c) :=
    Int.mul_le_mul_of_nonneg_right hBInt hDiff
  omega

/-- Theorem 3 (Zero-Variance Exact Collapse):
    When a block has zero internal spread (`centroid = exactMax = ub`), EVERY
    `betaBps` recovers `exactMax` identically without bias. -/
theorem theorem_zero_variance_exact_collapse
    (b : StageOneBlockScores) (betaBps : Nat)
    (hTightC : b.centroid = b.exactMax)
    (hTightU : b.ub = b.exactMax) :
    hybridUcbScaled b.centroid b.ub betaBps = betaScale * b.exactMax := by
  unfold hybridUcbScaled
  rw [hTightC, hTightU]
  simp

/-- `[RED-NEG 101]` (Variance-Inflation Inversion Witness):
    Constructs a tight high-signal block `sigBlock` (`centroid=90, exactMax=95, ub=100`)
    and a high-variance low-signal block `noisyBlock` (`centroid=20, exactMax=40, ub=150`):
      - Both obey sound ordering `centroid <= exactMax <= ub`;
      - `sigBlock.exactMax > noisyBlock.exactMax` (true argmax is `sigBlock`);
      - Pure `upper-bound` (`beta = 10000`) is inverted and picks `noisyBlock`;
      - Both `centroid-proxy` (`beta = 0`) and `hybrid-ucb` (`beta = 1500`) select `sigBlock`! -/
theorem red_neg_101_variance_inflation_inversion_witness :
    ∃ (sigBlock noisyBlock : StageOneBlockScores),
      blockScoresOrdered sigBlock ∧
      blockScoresOrdered noisyBlock ∧
      noisyBlock.exactMax < sigBlock.exactMax ∧
      hybridUcbScaled sigBlock.centroid sigBlock.ub 10000 <
        hybridUcbScaled noisyBlock.centroid noisyBlock.ub 10000 ∧
      hybridUcbScaled noisyBlock.centroid noisyBlock.ub 0 <
        hybridUcbScaled sigBlock.centroid sigBlock.ub 0 ∧
      hybridUcbScaled noisyBlock.centroid noisyBlock.ub 1500 <
        hybridUcbScaled sigBlock.centroid sigBlock.ub 1500 := by
  refine ⟨⟨90, 95, 100⟩, ⟨20, 40, 150⟩, ?_, ?_, by decide, by decide, by decide, by decide⟩
  · unfold blockScoresOrdered; decide
  · unfold blockScoresOrdered; decide

/-! ## 3. Fail-Closed Track Separation & `[RED-NEG 102..103]` -/

inductive RoutingTrack where
  | flatStrictZeroUlp
  | starCausalRoutedTopM
  deriving DecidableEq, Repr

inductive StageOneScoreMode where
  | upperBound
  | centroidProxy
  | hybridUcb
  deriving DecidableEq, Repr

/-- SSOT Stage-1 score-mode admissibility gate:
    - `flatStrictZeroUlp` MUST lock strictly to `.upperBound` (`betaBps = 10000`);
    - `starCausalRoutedTopM` accepts `.upperBound`, `.centroidProxy`, and
      `.hybridUcb` strictly when `betaBps <= 10000`. -/
def stageOneModeAdmissible
    (track : RoutingTrack) (mode : StageOneScoreMode) (betaBps : Nat) : Bool :=
  match track, mode with
  | .flatStrictZeroUlp,     .upperBound    => betaBps == 10000
  | .flatStrictZeroUlp,     _              => false
  | .starCausalRoutedTopM,  .upperBound    => true
  | .starCausalRoutedTopM,  .centroidProxy => true
  | .starCausalRoutedTopM,  .hybridUcb     => betaBps ≤ 10000

/-- Theorem 4 (Strict `flat-strict-zero-ulp` Fail-Closed Mode Lock):
    Under `flatStrictZeroUlp`, only `.upperBound` with `betaBps = 10000` is
    admitted; `.centroidProxy` and `.hybridUcb` are unconditionally rejected. -/
theorem theorem_strict_zero_ulp_requires_upper_bound_only
    (mode : StageOneScoreMode) (betaBps : Nat)
    (hAdmit : stageOneModeAdmissible .flatStrictZeroUlp mode betaBps = true) :
    mode = .upperBound ∧ betaBps = 10000 := by
  cases mode with
  | upperBound =>
    simp [stageOneModeAdmissible] at hAdmit
    exact ⟨rfl, hAdmit⟩
  | centroidProxy =>
    simp [stageOneModeAdmissible] at hAdmit
  | hybridUcb =>
    simp [stageOneModeAdmissible] at hAdmit

/-- `[RED-NEG 102]` (Centroid/UCB Hard Pruning Drops an Active Token Under Strict Track):
    Constructs a sound block where `centroid < threshold < exactMax <= ub` and
    `hybridUcb(beta=1500) < 10000 * threshold < 10000 * exactMax`, proving that
    hard `0-ULP` pruning using centroid or `beta < 1` would drop an active token
    and that `stageOneModeAdmissible` rejects both modes on `flatStrictZeroUlp`. -/
theorem red_neg_102_centroid_drops_active_token_under_strict_track :
    ∃ (b : StageOneBlockScores) (threshold : Int),
      blockScoresOrdered b ∧
      b.centroid < threshold ∧
      hybridUcbScaled b.centroid b.ub 1500 < betaScale * threshold ∧
      threshold < b.exactMax ∧
      stageOneModeAdmissible .flatStrictZeroUlp .centroidProxy 0 = false ∧
      stageOneModeAdmissible .flatStrictZeroUlp .hybridUcb 1500 = false := by
  refine ⟨⟨10, 80, 100⟩, 50, ?_, by decide, by decide, by decide, rfl, rfl⟩
  unfold blockScoresOrdered; decide

/-- `[RED-NEG 103]` (Out-of-Range `betaBps > 10000` Violates Upper Sandwich & Is Rejected):
    Whenever `c < ub` and `betaBps > 10000`, `hybridUcbScaled` strictly exceeds
    `10000 * ub`, and `stageOneModeAdmissible` rejects `betaBps > 10000`. -/
theorem red_neg_103_out_of_range_beta_violates_sandwich
    (c ub : Int) (betaBps : Nat)
    (hStrict : c < ub)
    (hOver : 10000 < betaBps) :
    betaScale * ub < hybridUcbScaled c ub betaBps ∧
    stageOneModeAdmissible .starCausalRoutedTopM .hybridUcb betaBps = false := by
  constructor
  · unfold hybridUcbScaled betaScale
    have hDiffPos : 0 < ub - c := by omega
    have hBPos : (0 : Int) < (betaBps : Int) - 10000 := by omega
    have hProdPos : 0 < ((betaBps : Int) - 10000) * (ub - c) :=
      Int.mul_pos hBPos hDiffPos
    have hId :
        (10000 : Int) * c + (betaBps : Int) * (ub - c) - (10000 : Int) * ub =
          ((betaBps : Int) - 10000) * (ub - c) := by
      have h1 : ((betaBps : Int) - 10000) * (ub - c) =
          (betaBps : Int) * (ub - c) - 10000 * (ub - c) :=
        Int.sub_mul (betaBps : Int) 10000 (ub - c)
      have h2 : (10000 : Int) * (ub - c) = 10000 * ub - 10000 * c :=
        Int.mul_sub 10000 ub c
      omega
    omega
  · simp [stageOneModeAdmissible]
    omega

/-! ## 4. Exact Softmax Mass-Improvement Dominance & `[RED-NEG 104]` -/

/-- Theorem 5 (Strict Retained-Mass & L1-Error Improvement Under Better Block Swap):
    Replacing a selected block of probability mass `wOld` with a better-ranked
    block of mass `wNew > wOld` (inside total denominator `zAll = zRest + wOld + wNew + zOther`)
    strictly increases retained mass and strictly reduces the `2 * Z_drop` L1 error numerator. -/
theorem theorem_swap_to_higher_mass_improves_retained_and_l1
    (zRest zOther wOld wNew : Nat)
    (hBetter : wOld < wNew) :
    let zKeptOld := zRest + wOld
    let zKeptNew := zRest + wNew
    let zDropOld := zOther + wNew
    let zDropNew := zOther + wOld
    zKeptOld + zDropOld = zKeptNew + zDropNew ∧
    zKeptOld < zKeptNew ∧
    zDropNew < zDropOld ∧
    2 * zDropNew < 2 * zDropOld := by
  omega

/-- `[RED-NEG 104]` (Regression Swap to Lower-Mass Block Strictly Worsens L1 Error):
    Swapping a selected block `wOld` for a strictly lower-mass block `wNew < wOld`
    strictly decreases retained mass and strictly inflates `2 * Z_drop`. -/
theorem red_neg_104_lower_mass_swap_worsens_l1
    (zRest zOther wOld wNew : Nat)
    (hWorse : wNew < wOld) :
    let zKeptOld := zRest + wOld
    let zKeptNew := zRest + wNew
    let zDropOld := zOther + wNew
    let zDropNew := zOther + wOld
    zKeptNew < zKeptOld ∧ 2 * zDropOld < 2 * zDropNew := by
  omega

/-! ## 5. `LeanPoo.Proof.Patch` & `Invalidation` Primary `0-ULP` Decode Isolation -/

inductive RankerAuditSlot where
  | primaryDecodeStream
  | stageOneScoreMode
  | stageOneUcbBetaBps
  | stageTwoRetainedMassBps
  deriving DecidableEq, Repr

abbrev rankerSlotType : RankerAuditSlot → Type
  | .primaryDecodeStream     => Nat
  | .stageOneScoreMode       => StageOneScoreMode
  | .stageOneUcbBetaBps      => Nat
  | .stageTwoRetainedMassBps => Nat

abbrev RankerState := (k : RankerAuditSlot) → rankerSlotType k
abbrev RankerPatch := Patch RankerAuditSlot rankerSlotType
abbrev RankerObligation := Obligation RankerAuditSlot rankerSlotType

def primaryDecodeObl (tokDig : Nat) : RankerObligation := {
  dependencies := [.primaryDecodeStream]
  holds := fun s => s .primaryDecodeStream = tokDig
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .primaryDecodeStream (by simp)
    simpa [h] using hHolds
}

def centroidRankerPatch (mode : StageOneScoreMode) (betaBps retainedBps : Nat) : RankerPatch :=
  Patch.setMany
    [ ⟨.stageOneScoreMode,       mode⟩
    , ⟨.stageOneUcbBetaBps,      betaBps⟩
    , ⟨.stageTwoRetainedMassBps, retainedBps⟩ ]

/-- Theorem 6 (`LeanPoo.Proof.Patch` & `Invalidation` Primary Decode Isolation):
    Selecting `.centroidProxy` or `.hybridUcb` and updating telemetry strictly
    preserves `primaryDecodeStream` and triggers ZERO invalidations. -/
theorem theorem_centroid_ranking_patch_isolates_primary_decode
    (st : RankerState) (obj : ProofObject RankerAuditSlot rankerSlotType)
    (tokDig betaBps retainedBps : Nat) (mode : StageOneScoreMode)
    (hTok : (primaryDecodeObl tokDig).holds st) :
    let patch := centroidRankerPatch mode betaBps retainedBps
    (primaryDecodeObl tokDig).holds (patch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) patch = [] ∧
    primaryDecodeObl tokDig ∉ pending obj patch ∧
    patch.apply st .stageOneScoreMode = mode := by
  let patch := centroidRankerPatch mode betaBps retainedBps
  have hNotTok : RankerAuditSlot.primaryDecodeStream ∉ patch.touched := by
    simp [patch, centroidRankerPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hEmptyTok : changedDependencies (primaryDecodeObl tokDig) patch = [] := by
    unfold changedDependencies primaryDecodeObl
    simp [hNotTok]
  refine ⟨?_, hEmptyTok, ?_, ?_⟩
  · change patch.apply st .primaryDecodeStream = tokDig
    rw [patch.frame st .primaryDecodeStream hNotTok]
    exact hTok
  · intro hMem
    have hIff := (mem_pending_iff obj patch (primaryDecodeObl tokDig)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (primaryDecodeObl tokDig) patch := by
        simp [changedDependencies, hDep, hTouch]
      rw [hEmptyTok] at hIn
      exact List.not_mem_nil hIn
    · simp [patch, centroidRankerPatch, Patch.setMany, Patch.composeAll,
            Patch.then, Patch.set, Patch.empty] at hInPatch
  · simp [centroidRankerPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]

/-- `[RED-NEG 105]` (Leaky Centroid-Ranking Patch Mutating Primary Decode Is Caught):
    Mutating `primaryDecodeStream` immediately invalidates `primaryDecodeObl`. -/
theorem red_neg_105_leaky_ranking_patch_caught_by_invalidation
    (st : RankerState) (tokDig : Nat) :
    let leakyPatch : RankerPatch := Patch.set .primaryDecodeStream (tokDig + 1)
    ¬ (primaryDecodeObl tokDig).holds (leakyPatch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) leakyPatch = [.primaryDecodeStream] := by
  constructor
  · simp [primaryDecodeObl, Patch.set]
  · simp [changedDependencies, primaryDecodeObl, Patch.set]

end Kontinuum.InferenceContextSystem.CentroidProxyStageOneRankingSafety

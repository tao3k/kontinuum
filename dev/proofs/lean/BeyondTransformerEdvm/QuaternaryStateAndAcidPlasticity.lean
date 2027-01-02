import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Dimension I of the Beyond-Transformer Epistemic Dynamical Virtual Machine (EDVM):
Quaternary State Semigroup `Sigma_c^(4)` & ACID Snapshot-Isolated Test-Time Plasticity
(`dev/proofs/lean/BeyondTransformerEdvm/QuaternaryStateAndAcidPlasticity.lean`, `RFC-0008`).

Proves:
  1. Right-affine quaternary state semigroup action homomorphism & associativity across
     `(S_fast, R_conv, T_emuu, DeltaTheta_TTT)`.
  2. `SI-Plasticity` (Turn/Cone Snapshot Isolation): non-chronological causal excision of a
     contradicted subgoal `G_1` leaves causally orthogonal subgoal `G_2`'s Chunked-WY summary
     100% parameter-untainted (`State-0-ULP`).
  3. Constructive refutation `EDVM-F1a`: naive in-place TTT mutation taints orthogonal subgoal
     WY operators and breaks causal excision (`LeanPoo.Verification.refuteOptimization_disproves`).
  4. ACID Conformal Consolidation Firewall (`!ascentUnsat && completenessOk && risk <= riskCap`)
     preventing persistent weight self-poisoning, plus constructive refutation `EDVM-F1b`.
  5. Parametric Rank-`r` TTT MIMO Epilogue Bandwidth Lever: sharing one read-only `D x D` base
     weight tile across `B` cones/sessions with rank-`r` (`U_c V_c^T`) epilogues reduces
     per-branch weight-delta traffic by `D / (2 * r)` and strictly beats per-branch dense tiles.
-/

namespace Kontinuum.BeyondTransformerEdvm.QuaternaryStateAndAcidPlasticity

open LeanPoo.Verification

/-! ## 1. Right-Affine Quaternary State Semigroup `Sigma_c^(4)` -/

/-- Complete quaternary cut-set `Sigma_c^(4) = (S_fast, R_conv, T_emuu, DeltaTheta_TTT)`. -/
structure QuaternaryCutState where
  fastRecurrent : Nat
  localConvRing : Nat
  emuuDescriptorEpoch : Nat
  tttCommittedWeight : Nat
  deriving DecidableEq, Repr

/-- Window-saturated `Short-Conv1D` shift-register ring transition:
    `none` denotes identity (0-token span); `some tail` overwrites the `(c_k - 1)` ring boundary. -/
abbrev ConvRingOp := Option Nat

def applyConvOp (op : ConvRingOp) (ring : Nat) : Nat :=
  match op with
  | none => ring
  | some tail => tail

def composeConvOp (first second : ConvRingOp) : ConvRingOp :=
  match second with
  | none => first
  | some tail => some tail

/-- Right-affine quaternary subgoal fold operator:
    `S' = wyDecay * S + wyInject`, `R' = applyConvOp convOp R`,
    `T' = T + emuuAdvance`, `Theta' = Theta + tttCommittedDelta`. -/
structure QuaternaryFoldOp where
  wyDecay : Nat
  wyInject : Nat
  convOp : ConvRingOp
  emuuAdvance : Nat
  tttCommittedDelta : Nat
  deriving DecidableEq, Repr

def applyQuatOp (op : QuaternaryFoldOp) (s : QuaternaryCutState) : QuaternaryCutState :=
  { fastRecurrent := op.wyDecay * s.fastRecurrent + op.wyInject
    localConvRing := applyConvOp op.convOp s.localConvRing
    emuuDescriptorEpoch := s.emuuDescriptorEpoch + op.emuuAdvance
    tttCommittedWeight := s.tttCommittedWeight + op.tttCommittedDelta }

def composeQuatOp (op1 op2 : QuaternaryFoldOp) : QuaternaryFoldOp :=
  { wyDecay := op2.wyDecay * op1.wyDecay
    wyInject := op2.wyDecay * op1.wyInject + op2.wyInject
    convOp := composeConvOp op1.convOp op2.convOp
    emuuAdvance := op1.emuuAdvance + op2.emuuAdvance
    tttCommittedDelta := op1.tttCommittedDelta + op2.tttCommittedDelta }

/-- Applying `op1` followed by `op2` equals a single fused quaternary fold `composeQuatOp op1 op2`. -/
theorem quaternary_semigroup_action_homomorphism
    (op1 op2 : QuaternaryFoldOp) (s : QuaternaryCutState) :
    applyQuatOp op2 (applyQuatOp op1 s) = applyQuatOp (composeQuatOp op1 op2) s := by
  cases op1 with | mk a1 u1 c1 e1 t1 =>
  cases op2 with | mk a2 u2 c2 e2 t2 =>
  cases c1 <;> cases c2 <;>
    simp [applyQuatOp, composeQuatOp, applyConvOp, composeConvOp,
          Nat.mul_add, Nat.mul_assoc, Nat.add_assoc]

/-- Quaternary fold operator composition is strictly associative across arbitrary subgoal chains. -/
theorem quaternary_semigroup_associative
    (op1 op2 op3 : QuaternaryFoldOp) :
    composeQuatOp (composeQuatOp op1 op2) op3 =
    composeQuatOp op1 (composeQuatOp op2 op3) := by
  cases op1 with | mk a1 u1 c1 e1 t1 =>
  cases op2 with | mk a2 u2 c2 e2 t2 =>
  cases op3 with | mk a3 u3 c3 e3 t3 =>
  cases c1 <;> cases c2 <;> cases c3 <;>
    simp [composeQuatOp, composeConvOp, Nat.mul_add, Nat.mul_assoc, Nat.add_assoc]

/-! ## 2. Lever 1a: `SI-Plasticity` & Non-Chronological Causal Excision (`EDVM-F1a`) -/

/-- Input tuple `(baseTheta, stagedG1Plasticity, g2Input)` for two causally orthogonal
    subgoals `G_1 _|_ G_2` where `G_1` is later excised due to `:gerbil-ascent` `UNSAT`. -/
structure OrthogonalSubgoalQuery where
  baseTheta : Nat
  stagedG1Plasticity : Nat
  g2Input : Nat
  deriving DecidableEq, Repr

/-- Exact clean causal reference for `G_2` after `G_1` is excised: `G_2`'s Chunked-WY summary
    must match execution where `G_1` never mutated active weights. -/
def cleanCausalG2AfterG1Excision (q : OrthogonalSubgoalQuery) : Nat :=
  q.baseTheta * q.g2Input

/-- Subgoal `G_2` WY evaluation under `snapshotIsolated = true` (`SI-Plasticity`) vs
    naive in-place fast-weight mutation (`snapshotIsolated = false`). -/
def evalSubgoalWy (snapshotIsolated : Bool) (q : OrthogonalSubgoalQuery) : Nat :=
  if snapshotIsolated then
    q.baseTheta * q.g2Input
  else
    (q.baseTheta + q.stagedG1Plasticity) * q.g2Input

/-- `SI-Plasticity` Law: isolating uncommitted `DeltaTheta_G1` inside `G_1`'s private cone
    guarantees 0-taint (`State-0-ULP`) on orthogonal `G_2` when `G_1` is non-chronologically excised. -/
theorem si_plasticity_orthogonal_excision_zero_taint (q : OrthogonalSubgoalQuery) :
    evalSubgoalWy true q = cleanCausalG2AfterG1Excision q := by
  rfl

def edvmF1aCandidates : List OrthogonalSubgoalQuery :=
  [{ baseTheta := 10, stagedG1Plasticity := 3, g2Input := 7 }]

/-- Constructive Refutation `EDVM-F1a`: naive in-place TTT plasticity (`snapshotIsolated = false`)
    parameter-taints causally orthogonal subgoal `G_2` (`91 != 70`), breaking non-chronological
    causal excision even when `G_1`'s fast state `S_G1` is rolled back! -/
theorem unisolated_ttt_taints_orthogonal_excision_refuted :
    ¬ (∀ q : OrthogonalSubgoalQuery,
        decide (cleanCausalG2AfterG1Excision q = evalSubgoalWy false q) = true) :=
  refuteOptimization_disproves
    edvmF1aCandidates
    cleanCausalG2AfterG1Excision
    (evalSubgoalWy false)
    (fun _ exp act => decide (exp = act))
    { baseTheta := 10, stagedG1Plasticity := 3, g2Input := 7 }
    rfl

def edvmF1aWitness : CounterexampleWitness :=
  exportOptimizationCounterexample
    "edvm.si_plasticity.orthogonal_excision_untainted"
    { baseTheta := 10, stagedG1Plasticity := 3, g2Input := 7 }
    cleanCausalG2AfterG1Excision
    (evalSubgoalWy false)
    (fun q => Lean.Json.mkObj
      [ ("baseTheta", Lean.Json.num q.baseTheta),
        ("stagedG1Plasticity", Lean.Json.num q.stagedG1Plasticity),
        ("g2Input", Lean.Json.num q.g2Input) ])
    (fun y => Lean.Json.num y)
    "In-place TTT fast-weight mutation taints orthogonal subgoal WY summaries prior to excision."

/-! ## 3. Lever 1b: ACID Conformal Consolidation Firewall (`EDVM-F1b`) -/

structure TttCommitCandidate where
  baseTheta : Nat
  candidateDelta : Nat
  riskLcbMnats : Nat
  riskCapMnats : Nat
  ascentUnsat : Bool
  completenessOk : Bool
  deriving DecidableEq, Repr

/-- ACID Consolidation Gate: commits `candidateDelta` into persistent session/cartridge memory
    iff `:gerbil-ascent` reports `0` contradiction (`!ascentUnsat`), open-world completeness
    holds (`completenessOk`), and conformal risk stays within `riskCapMnats` (e.g. `<= 105`). -/
def acidConsolidateTtt (c : TttCommitCandidate) : Nat :=
  if !c.ascentUnsat && c.completenessOk && decide (c.riskLcbMnats ≤ c.riskCapMnats) then
    c.baseTheta + c.candidateDelta
  else
    c.baseTheta

/-- Naive continual-TTT commit that folds every gradient step regardless of conformal risk. -/
def naiveUncheckedTttCommit (c : TttCommitCandidate) : Nat :=
  c.baseTheta + c.candidateDelta

theorem acid_ttt_consolidation_firewall_sound (c : TttCommitCandidate) :
    ((c.ascentUnsat = true ∨ c.completenessOk = false ∨ c.riskCapMnats < c.riskLcbMnats) →
      acidConsolidateTtt c = c.baseTheta) ∧
    ((c.ascentUnsat = false ∧ c.completenessOk = true ∧ c.riskLcbMnats ≤ c.riskCapMnats) →
      acidConsolidateTtt c = c.baseTheta + c.candidateDelta) := by
  constructor
  · intro hReject
    rcases hReject with hU | hC | hR
    · simp [acidConsolidateTtt, hU]
    · simp [acidConsolidateTtt, hC]
    · have hNotLe : ¬ (c.riskLcbMnats ≤ c.riskCapMnats) := by omega
      simp [acidConsolidateTtt, hNotLe]
  · rintro ⟨hU, hC, hR⟩
    simp [acidConsolidateTtt, hU, hC, hR]

def edvmF1bCandidates : List TttCommitCandidate :=
  [ { baseTheta := 100
      candidateDelta := 17
      riskLcbMnats := 140
      riskCapMnats := 105
      ascentUnsat := false
      completenessOk := true } ]

/-- Constructive Refutation `EDVM-F1b`: unchecked TTT gradient commit permanently self-poisons
    persistent weights when `riskLcbMnats > riskCapMnats` (`140 > 105`). -/
theorem uncertified_ttt_self_poisoning_refuted :
    ¬ (∀ c : TttCommitCandidate,
        decide (acidConsolidateTtt c = naiveUncheckedTttCommit c) = true) :=
  refuteOptimization_disproves
    edvmF1bCandidates
    acidConsolidateTtt
    naiveUncheckedTttCommit
    (fun _ exp act => decide (exp = act))
    { baseTheta := 100, candidateDelta := 17, riskLcbMnats := 140,
      riskCapMnats := 105, ascentUnsat := false, completenessOk := true }
    rfl

/-! ## 4. Lever 1c: Rank-`r` TTT Epilogue Leverage in Multi-Cone / Multi-Tenant MIMO -/

/-- Memory elements read when `branches` concurrent cones/tenants each mutate a dense `D x D` tile. -/
def perBranchDenseWeightReads (branches modelDim : Nat) : Nat :=
  branches * (modelDim * modelDim)

/-- Memory elements read when `branches` cones share one frozen `D x D` base tile in MIMO MMA
    and apply private rank-`r` (`U_c V_c^T`) epilogues in SRAM (`2 * r * D` per branch). -/
def sharedBaseRankREpilogueReads (branches modelDim rank : Nat) : Nat :=
  modelDim * modelDim + branches * (2 * rank * modelDim)

/-- Single-branch delta footprint ratio `(D * D) / (2 * r * D) = D / (2 * r)` (e.g. `256x` at
    `D = 4096, r = 8`, zero hardcoded dimension constants). -/
theorem single_branch_ttt_delta_leverage_ratio
    (modelDim rank : Nat) (hDim : 0 < modelDim) :
    (modelDim * modelDim) / (2 * rank * modelDim) = modelDim / (2 * rank) := by
  exact Nat.mul_div_mul_right modelDim (2 * rank) hDim

/-- Parametric Multi-Cone Dominance: for ANY `branches >= 2`, `modelDim > 0`, and `4 * rank < modelDim`,
    sharing one base `D x D` tile with per-branch rank-`r` epilogues strictly reduces weight-memory
    traffic below per-branch dense fast-weight tiles. -/
theorem rank_r_epilogue_strictly_beats_per_branch_dense
    (branches modelDim rank : Nat)
    (hBranches : 2 ≤ branches)
    (hDim : 0 < modelDim)
    (hLowRank : 4 * rank < modelDim) :
    sharedBaseRankREpilogueReads branches modelDim rank <
      perBranchDenseWeightReads branches modelDim := by
  unfold sharedBaseRankREpilogueReads perBranchDenseWeightReads
  have hB2 : branches ≤ 2 * (branches - 1) := by omega
  have hMul1 : branches * (2 * rank) ≤ (2 * (branches - 1)) * (2 * rank) :=
    Nat.mul_le_mul_right (2 * rank) hB2
  have hEq1 : (2 * (branches - 1)) * (2 * rank) = (branches - 1) * (4 * rank) := by
    calc
      (2 * (branches - 1)) * (2 * rank)
          = ((branches - 1) * 2) * (2 * rank) := by rw [Nat.mul_comm 2 (branches - 1)]
      _ = (branches - 1) * (2 * (2 * rank)) := by rw [Nat.mul_assoc]
      _ = (branches - 1) * ((2 * 2) * rank) := by rw [Nat.mul_assoc 2 2 rank]
      _ = (branches - 1) * (4 * rank) := rfl
  have hLt1 : (branches - 1) * (4 * rank) < (branches - 1) * modelDim :=
    Nat.mul_lt_mul_of_pos_left hLowRank (by omega)
  have hLt2 : branches * (2 * rank) < (branches - 1) * modelDim := by omega
  have hLt3 : (branches * (2 * rank)) * modelDim < ((branches - 1) * modelDim) * modelDim :=
    Nat.mul_lt_mul_of_pos_right hLt2 hDim
  have hAssocL : branches * (2 * rank * modelDim) = (branches * (2 * rank)) * modelDim := by
    rw [← Nat.mul_assoc branches (2 * rank) modelDim]
  have hAssocR : modelDim * modelDim + ((branches - 1) * modelDim) * modelDim =
      branches * (modelDim * modelDim) := by
    calc
      modelDim * modelDim + ((branches - 1) * modelDim) * modelDim
          = 1 * (modelDim * modelDim) + (branches - 1) * (modelDim * modelDim) := by
            rw [Nat.one_mul, Nat.mul_assoc]
      _ = (1 + (branches - 1)) * (modelDim * modelDim) := by
            rw [← Nat.add_mul]
      _ = branches * (modelDim * modelDim) := by
            have hAdd : 1 + (branches - 1) = branches := by omega
            rw [hAdd]
  rw [hAssocL, ← hAssocR]
  exact Nat.add_lt_add_left hLt3 (modelDim * modelDim)

end Kontinuum.BeyondTransformerEdvm.QuaternaryStateAndAcidPlasticity

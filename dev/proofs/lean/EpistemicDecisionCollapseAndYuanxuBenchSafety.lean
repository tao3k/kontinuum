/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Ceiling XXXIV Formal Proof:
  3-Tier Epistemic Decision-Collapse Safety (L0 Bi-Temporal Cone-Tagged Slab ->
  L1 Non-Autoregressive DecisionHead + M29 Prefix Anchor -> L2 Escalation) &
  Yuanxu Benchmark Mount Isolation (`.make-spec-without` / `.make-spec-for`).

  Machine-checked with `lean -DwarningAsError=true` (zero `sorry`, zero `axiom`)
  using `tao3k/lean-poo` `Patch` algebra.
-/

import LeanPoo.Proof.Patch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.EpistemicDecisionCollapseAndYuanxuBench

open LeanPoo.Proof

/-- Decision slab entry sealed from a high-confidence L1 DecisionHead verdict. -/
structure DecisionSlabEntry where
  occupied : Bool
  key : Nat
  coneMask : Nat
  worldEpoch : Nat
  policyEpoch : Nat
  winner : Nat
  probBp : Nat       -- basis points in [0, 10000]
  deriving DecidableEq, Repr

/-- Live 3-tier epistemic decision-collapse state machine. -/
structure CollapseState where
  curWorldEpoch : Nat
  curPolicyEpoch : Nat
  dirtyMask : Nat
  sealThresholdBp : Nat
  entry : DecisionSlabEntry
  l0Hits : Nat
  l1Evals : Nat
  l1AutoSeals : Nat
  l2Escalations : Nat
  staleServes : Nat
  deriving DecidableEq, Repr

/-- Exact L0 admission predicate for a structured decision request. -/
def canServeL0 (st : CollapseState) (reqKey : Nat) (minConfBp : Nat)
    (contaminated : Bool) : Bool :=
  (!contaminated) &&
  st.entry.occupied &&
  (st.entry.key == reqKey) &&
  (st.entry.policyEpoch == st.curPolicyEpoch) &&
  ((st.entry.coneMask &&& st.dirtyMask) == 0) &&
  (st.entry.probBp >= minConfBp)

/-- Exact L1 -> L0 auto-seal admission predicate (TOCTOU dirty-cone guard). -/
def canSealL1 (st : CollapseState) (coneMask : Nat) (evalWorldEpoch : Nat)
    (evalPolicyEpoch : Nat) (probBp : Nat) (contaminated : Bool) : Bool :=
  (!contaminated) &&
  (evalWorldEpoch == st.curWorldEpoch) &&
  (evalPolicyEpoch == st.curPolicyEpoch) &&
  ((coneMask &&& st.dirtyMask) == 0) &&
  (probBp >= st.sealThresholdBp)

/-- Execute an L0 lookup step: serves at 0 GPU iff `canServeL0` holds. -/
def stepLookupL0 (st : CollapseState) (reqKey : Nat) (minConfBp : Nat)
    (contaminated : Bool) : CollapseState :=
  if canServeL0 st reqKey minConfBp contaminated then
    { st with l0Hits := st.l0Hits + 1 }
  else
    st

/-- Execute an L1 Metal DecisionHead evaluation + optional confidence-gated L0 seal. -/
def stepEvalL1 (st : CollapseState) (reqKey : Nat) (coneMask : Nat)
    (evalWorldEpoch : Nat) (evalPolicyEpoch : Nat)
    (winner : Nat) (probBp : Nat) (contaminated : Bool) : CollapseState :=
  let st1 := { st with l1Evals := st.l1Evals + 1 }
  if canSealL1 st1 coneMask evalWorldEpoch evalPolicyEpoch probBp contaminated then
    { st1 with
      l1AutoSeals := st1.l1AutoSeals + 1,
      entry := {
        occupied := true,
        key := reqKey,
        coneMask := coneMask,
        worldEpoch := evalWorldEpoch,
        policyEpoch := evalPolicyEpoch,
        winner := winner,
        probBp := probBp
      } }
  else
    { st1 with l2Escalations := st1.l2Escalations + 1 }

/-- Bi-temporal surgical fact retraction: bumps world epoch and ORs retracted mask. -/
def stepRetractFact (st : CollapseState) (factMask : Nat) : CollapseState :=
  { st with
    curWorldEpoch := st.curWorldEpoch + 1,
    dirtyMask := st.dirtyMask ||| factMask }

/-- Semantic serving-policy hot-reload: bumps policy epoch without reloading weights. -/
def stepBumpPolicyEpoch (st : CollapseState) : CollapseState :=
  { st with curPolicyEpoch := st.curPolicyEpoch + 1 }

/-- Theorem 1: Any admitted L0 decision hit strictly guarantees clean cone,
    matching policy epoch, non-contamination, and confidence >= threshold. -/
theorem thm_l0_serve_never_stale
    (st : CollapseState) (reqKey minConfBp : Nat) (contaminated : Bool)
    (h : canServeL0 st reqKey minConfBp contaminated = true) :
    contaminated = false ∧
    st.entry.occupied = true ∧
    st.entry.key = reqKey ∧
    st.entry.policyEpoch = st.curPolicyEpoch ∧
    (st.entry.coneMask &&& st.dirtyMask) = 0 ∧
    st.entry.probBp >= minConfBp := by
  unfold canServeL0 at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩
  exact ⟨h1, h2, h3, h4, h5, h6⟩

/-- Theorem 2: Retracting a fact bit intersecting an entry's cone strictly
    blocks L0 serving (surgical invalidation, 0 stale serves). -/
theorem thm_surgical_retraction_blocks_intersecting_cone
    (st : CollapseState) (factMask reqKey minConfBp : Nat) (contaminated : Bool)
    (hHit : (st.entry.coneMask &&& factMask) ≠ 0) :
    canServeL0 (stepRetractFact st factMask) reqKey minConfBp contaminated = false := by
  unfold canServeL0 stepRetractFact
  simp only
  have hAnd : (st.entry.coneMask &&& (st.dirtyMask ||| factMask)) ≠ 0 := by
    intro hZero
    have hDist : (st.entry.coneMask &&& (st.dirtyMask ||| factMask)) =
        ((st.entry.coneMask &&& st.dirtyMask) ||| (st.entry.coneMask &&& factMask)) :=
      Nat.and_or_distrib_left st.entry.coneMask st.dirtyMask factMask
    rw [hDist] at hZero
    have hRight : (st.entry.coneMask &&& factMask) = 0 := by
      apply Nat.eq_of_testBit_eq
      intro i
      have hZ := congrArg (fun x => x.testBit i) hZero
      simp only [Nat.testBit_or, Nat.zero_testBit, Bool.or_eq_false_iff] at hZ
      simpa [Nat.zero_testBit] using hZ.2
    exact hHit hRight
  have hEqFalse : ((st.entry.coneMask &&& (st.dirtyMask ||| factMask)) == 0) = false := by
    cases h : ((st.entry.coneMask &&& (st.dirtyMask ||| factMask)) == 0) with
    | false => rfl
    | true =>
      exfalso
      exact hAnd (beq_iff_eq.mp h)
  rw [hEqFalse]
  simp

/-- Theorem 3: Retracting a disjoint fact bit preserves 100% of unrelated L0
    entries (zero unnecessary eviction, zero GPU wake). -/
theorem thm_disjoint_retraction_preserves_l0_hit
    (st : CollapseState) (factMask reqKey minConfBp : Nat) (contaminated : Bool)
    (hValid : canServeL0 st reqKey minConfBp contaminated = true)
    (hDisjoint : (st.entry.coneMask &&& factMask) = 0) :
    canServeL0 (stepRetractFact st factMask) reqKey minConfBp contaminated = true := by
  rcases thm_l0_serve_never_stale st reqKey minConfBp contaminated hValid with
    ⟨hCont, hOcc, hKey, hPol, hClean, hProb⟩
  unfold canServeL0 stepRetractFact
  simp only [hCont, hOcc, hKey, hPol, Bool.not_false, Bool.true_and, beq_self_eq_true,
    Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq]
  constructor
  · rw [Nat.and_or_distrib_left, hClean, hDisjoint]
    rfl
  · exact hProb

/-- Theorem 4: TOCTOU dirty-cone / stale-epoch L1 evaluations are NEVER sealed
    into L0 (`canSealL1 = false`). -/
theorem thm_toctou_stale_epoch_never_seals
    (st : CollapseState) (coneMask evalWorldEpoch evalPolicyEpoch probBp : Nat)
    (contaminated : Bool)
    (hStale : evalWorldEpoch ≠ st.curWorldEpoch) :
    canSealL1 st coneMask evalWorldEpoch evalPolicyEpoch probBp contaminated = false := by
  unfold canSealL1
  have hNe : (evalWorldEpoch == st.curWorldEpoch) = false := beq_false_of_ne hStale
  rw [hNe]
  simp

/-- Theorem 5: Semantic policy-epoch bump strictly invalidates stale-policy L0
    entries without touching model weights. -/
theorem thm_policy_bump_invalidates_old_policy
    (st : CollapseState) (reqKey minConfBp : Nat) (contaminated : Bool)
    (hOld : st.entry.policyEpoch ≤ st.curPolicyEpoch) :
    canServeL0 (stepBumpPolicyEpoch st) reqKey minConfBp contaminated = false := by
  unfold canServeL0 stepBumpPolicyEpoch
  simp only
  have hNe : st.entry.policyEpoch ≠ st.curPolicyEpoch + 1 := by omega
  have hBeq : (st.entry.policyEpoch == st.curPolicyEpoch + 1) = false := beq_false_of_ne hNe
  rw [hBeq]
  simp

/-- Theorem 6: Yuanxu mount-filter partition algebra:
    production build (`.make-spec-without`) excludes every excluded mount
    (`Proofs`, `Server`, `Benchmarks`) while `.make-spec-for` selects exact
    benchmark mounts with zero overlap. -/
inductive YuanxuMount where
  | Std
  | Profiles
  | Runtime
  | Reasoning
  | Compiler
  | Kernel
  | Models
  | Scenarios
  | Dev
  | Proofs
  | Server
  | Benchmarks
  deriving DecidableEq, Repr

def prodExcludedMount (m : YuanxuMount) : Bool :=
  match m with
  | .Proofs => true
  | .Server => true
  | .Benchmarks => true
  | _ => false

def makeSpecWithoutProd (ms : List YuanxuMount) : List YuanxuMount :=
  ms.filter (fun m => !prodExcludedMount m)

def makeSpecForBenchmarks (ms : List YuanxuMount) : List YuanxuMount :=
  ms.filter (fun m => m == .Benchmarks)

theorem thm_yuanxu_prod_build_excludes_benchmarks (ms : List YuanxuMount) :
    ∀ m ∈ makeSpecWithoutProd ms, m ≠ .Benchmarks := by
  intro m hm hEq
  unfold makeSpecWithoutProd at hm
  have hPred : (!prodExcludedMount m) = true := (List.mem_filter.mp hm).2
  subst hEq
  simp [prodExcludedMount] at hPred

theorem thm_yuanxu_prod_and_benchmark_specs_disjoint (ms : List YuanxuMount) :
    ∀ m ∈ makeSpecWithoutProd ms, m ∉ makeSpecForBenchmarks ms := by
  intro m hmProd hmBench
  have hNotBench := thm_yuanxu_prod_build_excludes_benchmarks ms m hmProd
  unfold makeSpecForBenchmarks at hmBench
  have hIsBench : (m == .Benchmarks) = true := (List.mem_filter.mp hmBench).2
  exact hNotBench (beq_iff_eq.mp hIsBench)

/-- Theorem 7: `tao3k/lean-poo` `Patch.frame` preservation for disjoint slot
    updates (L0 telemetry + Yuanxu benchmark manifest state). -/
inductive CollapseField where
  | l0Hits
  | l1Evals
  | benchmarksExcluded
  deriving DecidableEq, Repr

abbrev CollapseSlotVal : CollapseField -> Type := fun _ => Nat

def recordL0HitPatch (n : Nat) : LeanPoo.Proof.Patch CollapseField CollapseSlotVal :=
  LeanPoo.Proof.Patch.set (Key := CollapseField) (Value := CollapseSlotVal) .l0Hits n

def sealBenchExclusionPatch : LeanPoo.Proof.Patch CollapseField CollapseSlotVal :=
  LeanPoo.Proof.Patch.set (Key := CollapseField) (Value := CollapseSlotVal) .benchmarksExcluded 1

theorem thm_poo_patch_frame_preserves_bench_exclusion
    (s : (k : CollapseField) -> CollapseSlotVal k) (n : Nat) :
    ((sealBenchExclusionPatch.then (recordL0HitPatch n)).apply s)
      CollapseField.benchmarksExcluded = 1 := by
  have hFrame :
      ((recordL0HitPatch n).apply (sealBenchExclusionPatch.apply s))
        CollapseField.benchmarksExcluded =
      (sealBenchExclusionPatch.apply s) CollapseField.benchmarksExcluded := by
    apply (recordL0HitPatch n).frame
    simp [recordL0HitPatch, LeanPoo.Proof.Patch.set]
  simpa [LeanPoo.Proof.Patch.then, sealBenchExclusionPatch,
         LeanPoo.Proof.Patch.set, LeanPoo.Proof.Patch.apply] using hFrame

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:          Kontinuum.LiveRefutationReceipts.epistemicDecisionCollapseEntry
  require_probes: [LeanPoo.Object.CodeContractSyntax.boundaryKillProbe "epistemic-decision-collapse:pow2-guard-negative-winner-and-bit-epoch",
                   LeanPoo.Object.CodeContractSyntax.concurrencyKillProbe "epistemic-decision-collapse:concurrent-commit-fact-change-vs-lookup-fast"]
  proves:         [thm_l0_serve_never_stale, thm_surgical_retraction_blocks_intersecting_cone, thm_disjoint_retraction_preserves_l0_hit, thm_toctou_stale_epoch_never_seals, thm_policy_bump_invalidates_old_policy]

end Kontinuum.EpistemicDecisionCollapseAndYuanxuBench

#eval IO.println "LEAN_POO_F34_EPISTEMIC_DECISION_COLLAPSE_YUANXU_BENCH_OK"

import LeanPoo.Business.Interface
import LeanPoo.Business.Monitor
import LeanPoo.Business.Composition
import BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw.Core

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Stateful Multi-Step Dual-Timescale `BusinessSpec.product`, Bilateral
`SliceNonInterference`, and Certified Executable `RuntimeMonitor` Enforcement
(`BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw.StatefulProduct`):

- **Macro Plane (`statefulMacroGraphSpec`)**: multi-step guarded transitions
  coupling Evolution bounded-det dispatch, synthesis yield, governed Tarjan SCC
  binding, cumulative conformal risk admission, bitemporal epoch reopen, and
  admissibility-gated certified halting.
- **Micro Plane (`statefulMicroLoopSpec`)**: multi-step guarded transitions
  coupling Beyond-Transformer `gdnRoMode` latent loop, coordinate-locked
  exact-once crystallization, `ContextTrunk` bifurcation, `dredEpoch`-bound `L0`
  crystal sealing & instant decrystallization, and `0-ULP` exact full-depth
  firewall.
- **Joint Product & Suppression Monitor (`coupledStatefulDualTimescaleMonitor`)**:
  proves joint safety and bilateral slice non-interference across arbitrary
  untrusted interleaved event streams.

Zero `sorry`, zero axioms, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw

open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

/-! ## 1. Stateful Multi-Step Macro Plane (`Evolution × Reasoning × Graph`) -/

structure MacroGraphState where
  epoch           : Nat
  consecDet       : Nat
  maxDetConsec    : Nat
  cyclicScc       : Bool
  hasContract     : Bool
  conformalRisk   : Nat
  riskCap         : Nat
  admissible      : Bool
  haltedCertified : Bool
  deriving DecidableEq, BEq, Repr

inductive MacroGraphEvent where
  | dispatchDetTask
  | yieldToSynthHole
  | bindGovernedScc
  | admitConformalRisk (delta : Nat)
  | reopenBitemporalEpoch
  | certifyAdmissibleHalt
  deriving DecidableEq, BEq, Repr

def macroGraphInit : MacroGraphState :=
  { epoch := 1, consecDet := 0, maxDetConsec := 4
    cyclicScc := false, hasContract := false
    conformalRisk := 0, riskCap := 105
    admissible := true, haltedCertified := false }

def macroGraphInv (s : MacroGraphState) : Prop :=
  s.consecDet ≤ s.maxDetConsec ∧
  (s.cyclicScc = true → s.hasContract = true) ∧
  s.conformalRisk ≤ s.riskCap ∧
  (s.haltedCertified = true → s.admissible = true)

def macroGraphAuth (s : MacroGraphState) (e : MacroGraphEvent) : Bool :=
  match e with
  | .dispatchDetTask       => !s.haltedCertified && decide (s.consecDet < s.maxDetConsec)
  | .yieldToSynthHole      => !s.haltedCertified
  | .bindGovernedScc       => !s.haltedCertified
  | .admitConformalRisk d  => !s.haltedCertified && decide (s.conformalRisk + d ≤ s.riskCap)
  | .reopenBitemporalEpoch => true
  | .certifyAdmissibleHalt => s.admissible

def macroGraphApply (s : MacroGraphState) (e : MacroGraphEvent) : Option MacroGraphState :=
  if !macroGraphAuth s e then none
  else
    match e with
    | .dispatchDetTask =>
        some { s with consecDet := s.consecDet + 1 }
    | .yieldToSynthHole =>
        some { s with consecDet := 0 }
    | .bindGovernedScc =>
        some { s with cyclicScc := true, hasContract := true }
    | .admitConformalRisk d =>
        some { s with conformalRisk := s.conformalRisk + d }
    | .reopenBitemporalEpoch =>
        some { s with epoch := s.epoch + 1, consecDet := 0, haltedCertified := false }
    | .certifyAdmissibleHalt =>
        some { s with haltedCertified := true }

def statefulMacroGraphSpec : BusinessSpec MacroGraphState MacroGraphEvent where
  name := "stateful_macro_evolution_reasoning_graph_plane"
  protocol :=
    { inv := macroGraphInv
      authorized := fun s e => macroGraphAuth s e = true
      transition := fun s e s' => macroGraphApply s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        unfold macroGraphApply at hStep
        rw [hAuth] at hStep
        cases e with
        | dispatchDetTask =>
            simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            simp only [macroGraphAuth, Bool.and_eq_true, decide_eq_true_eq] at hAuth
            exact ⟨by dsimp; omega, hInv.2.1, hInv.2.2.1, hInv.2.2.2⟩
        | yieldToSynthHole =>
            simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            exact ⟨Nat.zero_le _, hInv.2.1, hInv.2.2.1, hInv.2.2.2⟩
        | bindGovernedScc =>
            simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            exact ⟨hInv.1, fun _ => rfl, hInv.2.2.1, hInv.2.2.2⟩
        | admitConformalRisk d =>
            simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            simp only [macroGraphAuth, Bool.and_eq_true, decide_eq_true_eq] at hAuth
            exact ⟨hInv.1, hInv.2.1, hAuth.2, hInv.2.2.2⟩
        | reopenBitemporalEpoch =>
            simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            exact ⟨Nat.zero_le _, hInv.2.1, hInv.2.2.1, fun h => Bool.noConfusion h⟩
        | certifyAdmissibleHalt =>
            simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep
            exact ⟨hInv.1, hInv.2.1, hInv.2.2.1, fun _ => hAuth⟩ }
  threats :=
    [ { name := "macro_inadmissible_halt"
        isAttack := fun s => s.haltedCertified && !s.admissible } ]

/-! ## 2. Stateful Multi-Step Micro Plane (`Loop-EDVM × Context-Memory`) -/

structure MicroLoopState where
  kvPos            : Nat
  gdnSteps         : Nat
  ropePos          : Nat
  inLatentLoop     : Bool
  gdnRoMode        : Bool
  latentIter       : Nat
  maxLatentIters   : Nat
  liveDredEpoch    : Nat
  crystalDredEpoch : Nat
  crystalSealed    : Bool
  certRank         : Nat
  subdepthActive   : Bool
  deriving DecidableEq, BEq, Repr

inductive MicroLoopEvent where
  | enterLatentRoLoop
  | stepLatentRoIter
  | crystallizeAndAdvance
  | bifurcateContextTrunk
  | sealL0Crystal
  | dredDecrystallize
  | switchExactZeroUlp
  | activateSpineSubdepth
  deriving DecidableEq, BEq, Repr

def microLoopInit : MicroLoopState :=
  { kvPos := 0, gdnSteps := 0, ropePos := 0
    inLatentLoop := false, gdnRoMode := false
    latentIter := 0, maxLatentIters := 4
    liveDredEpoch := 1, crystalDredEpoch := 1, crystalSealed := false
    certRank := 0, subdepthActive := false }

def microLoopInv (s : MicroLoopState) : Prop :=
  s.kvPos = s.gdnSteps ∧ s.gdnSteps = s.ropePos ∧
  (s.inLatentLoop = true → s.gdnRoMode = true) ∧
  s.latentIter ≤ s.maxLatentIters ∧
  (s.crystalSealed = true → s.crystalDredEpoch = s.liveDredEpoch ∧ s.certRank < 2) ∧
  (s.certRank ≥ 2 → s.subdepthActive = false)

def microLoopAuth (s : MicroLoopState) (e : MicroLoopEvent) : Bool :=
  match e with
  | .enterLatentRoLoop     => !s.inLatentLoop && decide (s.certRank < 2)
  | .stepLatentRoIter      => s.inLatentLoop && s.gdnRoMode && decide (s.latentIter < s.maxLatentIters)
  | .crystallizeAndAdvance => s.inLatentLoop
  | .bifurcateContextTrunk => s.inLatentLoop
  | .sealL0Crystal         => !s.inLatentLoop && decide (s.certRank < 2)
  | .dredDecrystallize     => true
  | .switchExactZeroUlp    => !s.inLatentLoop
  | .activateSpineSubdepth => decide (s.certRank < 2)

def microLoopApply (s : MicroLoopState) (e : MicroLoopEvent) : Option MicroLoopState :=
  if !microLoopAuth s e then none
  else
    match e with
    | .enterLatentRoLoop =>
        some { s with inLatentLoop := true, gdnRoMode := true, latentIter := 0 }
    | .stepLatentRoIter =>
        some { s with latentIter := s.latentIter + 1 }
    | .crystallizeAndAdvance =>
        some { s with
          kvPos := s.kvPos + 1, gdnSteps := s.gdnSteps + 1, ropePos := s.ropePos + 1
          inLatentLoop := false, gdnRoMode := false, latentIter := 0 }
    | .bifurcateContextTrunk =>
        some { s with inLatentLoop := false, gdnRoMode := false, latentIter := 0 }
    | .sealL0Crystal =>
        some { s with crystalSealed := true, crystalDredEpoch := s.liveDredEpoch }
    | .dredDecrystallize =>
        some { s with liveDredEpoch := s.liveDredEpoch + 1, crystalSealed := false }
    | .switchExactZeroUlp =>
        some { s with certRank := 2, crystalSealed := false, subdepthActive := false }
    | .activateSpineSubdepth =>
        some { s with subdepthActive := true }

def statefulMicroLoopSpec : BusinessSpec MicroLoopState MicroLoopEvent where
  name := "stateful_micro_loop_edvm_and_context_memory_plane"
  protocol :=
    { inv := microLoopInv
      authorized := fun s e => microLoopAuth s e = true
      transition := fun s e s' => microLoopApply s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        unfold microLoopApply at hStep
        rw [hAuth] at hStep
        cases e <;> simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte,
          Option.some.injEq] at hStep <;> subst hStep
        · exact ⟨hInv.1, hInv.2.1, fun _ => rfl, Nat.zero_le _, hInv.2.2.2.2.1, hInv.2.2.2.2.2⟩
        · simp only [microLoopAuth, Bool.and_eq_true, decide_eq_true_eq] at hAuth
          exact ⟨hInv.1, hInv.2.1, hInv.2.2.1, by dsimp; omega, hInv.2.2.2.2.1, hInv.2.2.2.2.2⟩
        · exact ⟨congrArg Nat.succ hInv.1, congrArg Nat.succ hInv.2.1,
            fun h => Bool.noConfusion h, Nat.zero_le _, hInv.2.2.2.2.1, hInv.2.2.2.2.2⟩
        · exact ⟨hInv.1, hInv.2.1, fun h => Bool.noConfusion h, Nat.zero_le _,
            hInv.2.2.2.2.1, hInv.2.2.2.2.2⟩
        · simp only [microLoopAuth, Bool.and_eq_true, decide_eq_true_eq] at hAuth
          exact ⟨hInv.1, hInv.2.1, hInv.2.2.1, hInv.2.2.2.1, fun _ => ⟨rfl, hAuth.2⟩,
            hInv.2.2.2.2.2⟩
        · exact ⟨hInv.1, hInv.2.1, hInv.2.2.1, hInv.2.2.2.1, fun h => Bool.noConfusion h,
            hInv.2.2.2.2.2⟩
        · exact ⟨hInv.1, hInv.2.1, hInv.2.2.1, hInv.2.2.2.1, fun h => Bool.noConfusion h,
            fun _ => rfl⟩
        · simp only [microLoopAuth, decide_eq_true_eq] at hAuth
          exact ⟨hInv.1, hInv.2.1, hInv.2.2.1, hInv.2.2.2.1, hInv.2.2.2.2.1,
            fun hRk => by dsimp at hRk; omega⟩ }
  threats :=
    [ { name := "micro_stale_crystal_or_zero_ulp_subdepth_leak"
        isAttack := fun s =>
          (s.crystalSealed && (s.crystalDredEpoch != s.liveDredEpoch || s.certRank ≥ 2)) ||
          (s.certRank ≥ 2 && s.subdepthActive) } ]

/-! ## 3. Composed Product, Bilateral Non-Interference & Suppression Monitor -/

abbrev coupledStatefulDualTimescaleSpec :
    BusinessSpec (MacroGraphState × MicroLoopState) (MacroGraphEvent ⊕ MicroLoopEvent) :=
  BusinessSpec.product statefulMacroGraphSpec statefulMicroLoopSpec

theorem coupled_stateful_dual_timescale_non_interference :
    SliceNonInterference coupledStatefulDualTimescaleSpec Prod.fst
      (fun e => match e with | Sum.inr _ => True | Sum.inl _ => False) ∧
    SliceNonInterference coupledStatefulDualTimescaleSpec Prod.snd
      (fun e => match e with | Sum.inl _ => True | Sum.inr _ => False) := by
  refine ⟨?_, ?_⟩
  · intro s0 tr s1 hTr hDisj
    exact BusinessSpec.product_nonInterference_left statefulMacroGraphSpec statefulMicroLoopSpec
      s0 tr s1 hTr (fun e h => by cases e <;> exact hDisj _ h)
  · intro s0 tr s1 hTr hDisj
    exact BusinessSpec.product_nonInterference_right statefulMacroGraphSpec statefulMicroLoopSpec
      s0 tr s1 hTr (fun e h => by cases e <;> exact hDisj _ h)

def statefulMacroMonitor : RuntimeMonitor statefulMacroGraphSpec where
  decideAuth := macroGraphAuth
  applyStep  := macroGraphApply
  sound_auth := fun _ _ h => h
  sound_step := fun _ _ _ _ h => h

def statefulMicroMonitor : RuntimeMonitor statefulMicroLoopSpec where
  decideAuth := microLoopAuth
  applyStep  := microLoopApply
  sound_auth := fun _ _ h => h
  sound_step := fun _ _ _ _ h => h

def coupledStatefulDualTimescaleMonitor :
    RuntimeMonitor coupledStatefulDualTimescaleSpec :=
  RuntimeMonitor.product statefulMacroMonitor statefulMicroMonitor

theorem coupled_stateful_monitor_preserves_joint_inv_on_arbitrary_stream
    (stream : List (MacroGraphEvent ⊕ MicroLoopEvent)) :
    coupledStatefulDualTimescaleSpec.protocol.inv
      (coupledStatefulDualTimescaleMonitor.enforceTrace
        (macroGraphInit, microLoopInit) stream).finalState :=
  coupledStatefulDualTimescaleMonitor.enforceTrace_preserves_inv
    (macroGraphInit, microLoopInit) stream
    ⟨⟨Nat.zero_le _, fun h => Bool.noConfusion h, Nat.zero_le _, fun h => Bool.noConfusion h⟩,
     ⟨rfl, rfl, fun h => Bool.noConfusion h, Nat.zero_le _,
      fun h => Bool.noConfusion h, fun _ => rfl⟩⟩

end BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw

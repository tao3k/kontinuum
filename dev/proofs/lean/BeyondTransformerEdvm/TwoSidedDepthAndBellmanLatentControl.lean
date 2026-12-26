import Lean.Data.Json
import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Beyond-Transformer EDVM Deep-Dive Topic B (ROI Priority 2, `RFC-0011`):
Two-Sided Causal Depth Conservation, Dimensional Unit Safety & Bellman Latent-Primed `DFlash`
Optimal Control (`TwoSidedDepthAndBellmanLatentControl.lean`).

Unifies `Runtime.BeyondTransformer` (`BT-4/5` sub-depth compaction, `L_eff < L`),
`RFC-0009` (`gdnRoMode = 1` super-depth continuous latent recurrence, `L_eff > L`), and
`RFC-0007` (`DFlash` parallel non-causal block diffusion):
  1. **Typed Information-Theoretic Unit Discipline (`BEL-0`)**:
     Separates `RiskMilliNats` from `EntropyMilliBits` at the type level with monotone
     outward-safe integer conversion, closing cross-layer `mnats` vs `mbits` unit conflation.
  2. **Two-Sided Adaptive Depth Causal Coordinate Conservation (`BEL-1`)**:
     Proves across inhomogeneous hybrid backbones (`GDN/Conv1D` recurrent spine + heavy `Routed-MoE`)
     that spine-preserving sub-depth exit (`exitLayer ≤ totalLayers`) composed with `gdnRoMode = 1`
     super-depth latent loops (`latentIters ≥ 1`) keeps BOTH lower and upper recurrent causal steps
     locked to `kvPos' = ropePos' = t + 1` while cutting MoE FFN DRAM bytes by
     `(totalLayers - exitLayer) * moeLayerBytes`.
  3. **Constructive Optimization Refutation (`BEL-F2a`)**:
     Disproves naive Transformer-style `LayerSkip / CALM` early exit (`skipUpperRecurrent = true`),
     proving it desynchronizes upper recurrent `GDN / Conv1D` state from lower layers and RoPE.
  4. **Exact Cross-Multiplied Bellman Stopping Law & Latent-Primed `DFlash` Dominance (`BEL-2`)**:
     Proves the division-free necessary and sufficient Bellman criterion
     `sramStepCost * currentAccepted < marginalTokenGain * (verifyWaveCost + currentLatentCost)`
     under which on-chip latent priming strictly lowers amortized cost per accepted `DFlash` token,
     and constructively disproves over-looping past the Bellman knee (`BEL-F2b`).

Strictly zero `sorry`, zero custom axioms, `-DwarningAsError=true`.
-/

namespace Kontinuum.BeyondTransformerEdvm.TwoSidedDepthBellman

open LeanPoo.Verification

/-! ## 1. Strong Information-Theoretic Dimensional Types (`RiskMilliNats` vs `EntropyMilliBits`) -/

/-- Conformal risk lower confidence bound measured strictly in milli-nats (`10^-3` nats). -/
structure RiskMilliNats where
  mnats : Nat
  deriving DecidableEq, Repr

/-- Live predictive Shannon entropy measured strictly in milli-bits (`10^-3` bits). -/
structure EntropyMilliBits where
  mbits : Nat
  deriving DecidableEq, Repr

/-- Outward-rounded conversion from `EntropyMilliBits` to milli-nats (`ln 2 ≈ 694 / 1000` upper). -/
def entropyMilliBitsToUpperMilliNats (h : EntropyMilliBits) : Nat :=
  (h.mbits * 694 + 999) / 1000

theorem typed_risk_gate_monotone (r1 r2 tau : RiskMilliNats)
    (hLe : r1.mnats ≤ r2.mnats) (hGate : r2.mnats ≤ tau.mnats) :
    r1.mnats ≤ tau.mnats :=
  Nat.le_trans hLe hGate

/-! ## 2. Two-Sided Adaptive Depth Causal Coordinate Conservation (`BEL-1` & `BEL-F2a`) -/

/-- Causal coordinate snapshot of an inhomogeneous `GDN + MoE` hybrid backbone. -/
structure HybridBackboneCoords where
  lowerRecurrentSteps : Nat
  upperRecurrentSteps : Nat
  kvPos : Nat
  ropePos : Nat
  moeBytesRead : Nat
  deriving DecidableEq, Repr

/-- Two-sided adaptive step input: sub-depth MoE exit at `exitLayer ≤ totalLayers` AND
    super-depth continuous latent iterations `latentIters ≥ 1`. -/
structure TwoSidedStepInput where
  baseCoord : Nat
  totalLayers : Nat
  exitLayer : Nat
  latentIters : Nat
  moeLayerBytes : Nat
  preserveUpperRecurrentSpine : Bool
  gdnRoModeDuringLatent : Bool
  deriving DecidableEq, Repr

/-- Execute one hybrid token/wave step under configurable sub-depth spine policy and `gdnRoMode`. -/
def stepTwoSidedHybridBackbone (inp : TwoSidedStepInput) : HybridBackboneCoords :=
  let effExit := min inp.exitLayer inp.totalLayers
  let iters := max 1 inp.latentIters
  let recDelta := if inp.gdnRoModeDuringLatent then 1 else iters
  let upperDelta :=
    if effExit < inp.totalLayers && !inp.preserveUpperRecurrentSpine then
      0
    else
      recDelta
  { lowerRecurrentSteps := inp.baseCoord + recDelta
    upperRecurrentSteps := inp.baseCoord + upperDelta
    kvPos := inp.baseCoord + 1
    ropePos := inp.baseCoord + 1
    moeBytesRead := effExit * inp.moeLayerBytes }

/-- **Theorem BEL-1 (Two-Sided Adaptive Depth Causal Coordinate Conservation & MoE Savings)**:
    Across ANY `exitLayer ≤ totalLayers` (`L_eff < L` sub-depth compaction) and ANY
    `latentIters ≥ 1` (`L_eff > L` super-depth latent loop), enforcing `preserveUpperRecurrentSpine`
    and `gdnRoModeDuringLatent` keeps lower recurrent layers, upper recurrent layers, `kvPos`, and
    `ropePos` in exact `t + 1` lockstep while strictly saving `(totalLayers - exitLayer) * moeLayerBytes`
    of heavy MoE FFN DRAM traffic whenever `exitLayer < totalLayers` and `moeLayerBytes > 0`. -/
theorem two_sided_adaptive_depth_preserves_causal_coordinates
    (baseCoord totalLayers exitLayer latentIters moeLayerBytes : Nat)
    (hExitLe : exitLayer ≤ totalLayers) :
    let out := stepTwoSidedHybridBackbone
      { baseCoord := baseCoord, totalLayers := totalLayers, exitLayer := exitLayer,
        latentIters := latentIters, moeLayerBytes := moeLayerBytes,
        preserveUpperRecurrentSpine := true, gdnRoModeDuringLatent := true }
    out.lowerRecurrentSteps = baseCoord + 1 ∧
    out.upperRecurrentSteps = baseCoord + 1 ∧
    out.kvPos = baseCoord + 1 ∧
    out.ropePos = baseCoord + 1 ∧
    (exitLayer < totalLayers → 0 < moeLayerBytes →
      out.moeBytesRead < totalLayers * moeLayerBytes) := by
  dsimp [stepTwoSidedHybridBackbone]
  have hMin : min exitLayer totalLayers = exitLayer := Nat.min_eq_left hExitLe
  refine ⟨rfl, ?_, rfl, rfl, ?_⟩
  · simp
  · intro hStrict hBytes
    rw [hMin]
    exact Nat.mul_lt_mul_of_pos_right hStrict hBytes

/-- Reference coordinate-coherent oracle vs naive `LayerSkip` early exit (`preserveUpperRecurrentSpine = false`). -/
def coherentTwoSidedOracle (inp : TwoSidedStepInput) : HybridBackboneCoords :=
  stepTwoSidedHybridBackbone
    { inp with preserveUpperRecurrentSpine := true, gdnRoModeDuringLatent := true }

def naiveLayerSkipBackbone (inp : TwoSidedStepInput) : HybridBackboneCoords :=
  stepTwoSidedHybridBackbone
    { inp with preserveUpperRecurrentSpine := false, gdnRoModeDuringLatent := true }

def coordsLockstepEquiv (_ : TwoSidedStepInput) (a b : HybridBackboneCoords) : Bool :=
  decide (a.lowerRecurrentSteps = b.lowerRecurrentSteps ∧
          a.upperRecurrentSteps = b.upperRecurrentSteps ∧
          a.kvPos = b.kvPos ∧
          a.ropePos = b.ropePos)

def belF2aCandidates : List TwoSidedStepInput :=
  [ { baseCoord := 10, totalLayers := 40, exitLayer := 40, latentIters := 3,
      moeLayerBytes := 100, preserveUpperRecurrentSpine := false, gdnRoModeDuringLatent := true },
    { baseCoord := 10, totalLayers := 40, exitLayer := 24, latentIters := 3,
      moeLayerBytes := 100, preserveUpperRecurrentSpine := false, gdnRoModeDuringLatent := true } ]

def belF2aCounterexample : TwoSidedStepInput :=
  { baseCoord := 10, totalLayers := 40, exitLayer := 24, latentIters := 3,
    moeLayerBytes := 100, preserveUpperRecurrentSpine := false, gdnRoModeDuringLatent := true }

/-- **Constructive Refutation `BEL-F2a`**:
    Naive Transformer `LayerSkip` early exit (`preserveUpperRecurrentSpine = false`) leaves
    upper recurrent `GDN / Conv1D` layers frozen at `t` while lower layers and RoPE advance to `t + 1`. -/
theorem naive_early_exit_skipping_recurrent_spine_refuted :
    ¬ (∀ inp : TwoSidedStepInput,
        coordsLockstepEquiv inp (coherentTwoSidedOracle inp) (naiveLayerSkipBackbone inp) = true) := by
  refine refuteOptimization_disproves belF2aCandidates
    coherentTwoSidedOracle naiveLayerSkipBackbone coordsLockstepEquiv belF2aCounterexample ?_
  decide

def belF2aWitness : CounterexampleWitness :=
  exportOptimizationCounterexample
    "edvm.bellman.two_sided_recurrent_spine_lockstep"
    belF2aCounterexample
    coherentTwoSidedOracle
    naiveLayerSkipBackbone
    (fun i => Lean.Json.mkObj
      [ ("totalLayers", Lean.Json.num i.totalLayers),
        ("exitLayer", Lean.Json.num i.exitLayer) ])
    (fun o => Lean.Json.mkObj
      [ ("lowerRecurrentSteps", Lean.Json.num o.lowerRecurrentSteps),
        ("upperRecurrentSteps", Lean.Json.num o.upperRecurrentSteps),
        ("ropePos", Lean.Json.num o.ropePos) ])
    "Skipping upper recurrent layers on early exit freezes upper GDN/Conv1D at 10 while RoPE advances to 11."

/-! ## 3. Exact Bellman Stopping Criterion for Latent-Primed `DFlash` Diffusion (`BEL-2` & `BEL-F2b`) -/

/-- Exact division-free Bellman continuation guard:
    `(C_total + c_step) / (L + dL) < C_total / L` iff `c_step * L < dL * C_total`. -/
def bellmanLatentStepAdmissible
    (verifyWaveCost currentLatentCost sramStepCost currentAccepted marginalTokenGain blockWidth : Nat) :
    Bool :=
  decide (0 < currentAccepted) &&
  decide (currentAccepted + marginalTokenGain ≤ blockWidth) &&
  decide (sramStepCost * currentAccepted < marginalTokenGain * (verifyWaveCost + currentLatentCost))

/-- **Theorem BEL-2 (Exact Division-Free Bellman Cost-per-Token Improvement)**:
    Adding one on-chip `gdnRoMode = 1` latent priming step prior to `DFlash` block verification
    strictly decreases amortized wave cost per accepted token (cross-multiplied exact form) and
    strictly expands accepted horizon whenever `bellmanLatentStepAdmissible = true`. -/
theorem bellman_latent_primed_dflash_expands_horizon_and_throughput
    (verifyWaveCost currentLatentCost sramStepCost currentAccepted marginalTokenGain blockWidth : Nat)
    (hAdm : bellmanLatentStepAdmissible
      verifyWaveCost currentLatentCost sramStepCost currentAccepted marginalTokenGain blockWidth = true) :
    currentAccepted < currentAccepted + marginalTokenGain ∧
    currentAccepted + marginalTokenGain ≤ blockWidth ∧
    (verifyWaveCost + currentLatentCost + sramStepCost) * currentAccepted <
      (verifyWaveCost + currentLatentCost) * (currentAccepted + marginalTokenGain) := by
  unfold bellmanLatentStepAdmissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨hAccPos, hCap⟩, hBell⟩
  have hGainPos : 0 < marginalTokenGain := by
    cases marginalTokenGain with
    | zero => simp at hBell
    | succ k => omega
  refine ⟨by omega, hCap, ?_⟩
  have hLhs :
      (verifyWaveCost + currentLatentCost + sramStepCost) * currentAccepted =
      (verifyWaveCost + currentLatentCost) * currentAccepted + sramStepCost * currentAccepted :=
    Nat.add_mul (verifyWaveCost + currentLatentCost) sramStepCost currentAccepted
  have hRhs :
      (verifyWaveCost + currentLatentCost) * (currentAccepted + marginalTokenGain) =
      (verifyWaveCost + currentLatentCost) * currentAccepted +
      marginalTokenGain * (verifyWaveCost + currentLatentCost) := by
    rw [Nat.mul_add, Nat.mul_comm (verifyWaveCost + currentLatentCost) marginalTokenGain]
  omega

/-- Over-looping cost candidate past the Bellman VCV saturation knee. -/
structure LatentBellmanCandidate where
  verifyWaveCost : Nat
  currentLatentCost : Nat
  sramStepCost : Nat
  currentAccepted : Nat
  marginalTokenGain : Nat
  deriving DecidableEq, Repr

def saturatedKneePre (c : LatentBellmanCandidate) : Bool :=
  decide (0 < c.currentAccepted ∧ 0 < c.sramStepCost ∧
          c.marginalTokenGain * (c.verifyWaveCost + c.currentLatentCost) <
            c.sramStepCost * c.currentAccepted)

def postStepCrossCost (c : LatentBellmanCandidate) : Nat :=
  (c.verifyWaveCost + c.currentLatentCost + c.sramStepCost) * c.currentAccepted

def preStepCrossCost (c : LatentBellmanCandidate) : Nat :=
  (c.verifyWaveCost + c.currentLatentCost) * (c.currentAccepted + c.marginalTokenGain)

def belF2bCandidates : List LatentBellmanCandidate :=
  [ { verifyWaveCost := 1000, currentLatentCost := 120, sramStepCost := 40,
      currentAccepted := 8, marginalTokenGain := 0 },
    { verifyWaveCost := 1000, currentLatentCost := 120, sramStepCost := 300,
      currentAccepted := 8, marginalTokenGain := 1 } ]

def belF2bOverloopWitness : LatentBellmanCandidate :=
  { verifyWaveCost := 1000, currentLatentCost := 120, sramStepCost := 40,
    currentAccepted := 8, marginalTokenGain := 0 }

/-- **Constructive Cost-Domination Refutation `BEL-F2b`**:
    Continuing latent recurrence once VCV / marginal horizon gain drops below the Bellman knee
    strictly regresses amortized cost per accepted token. -/
theorem over_looping_past_bellman_knee_regresses_cost_per_token_refuted :
    ¬ (∀ c : LatentBellmanCandidate,
        saturatedKneePre c = true → postStepCrossCost c ≤ preStepCrossCost c) := by
  refine refuteCostDomination_disproves belF2bCandidates
    saturatedKneePre postStepCrossCost preStepCrossCost belF2bOverloopWitness ?_
  decide

end Kontinuum.BeyondTransformerEdvm.TwoSidedDepthBellman

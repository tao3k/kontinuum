/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Runtime.EpistemicCollapse / Std.Algorithms / Kernel.TilePipeline
  Feature:   AdaptiveCalibrationAndRecurrentRootSanctity

  Object-modular formal verification built directly on `tao3k/lean-poo`:
    - `LeanPoo.Prototype.C3` & `LeanPoo.Prototype.SlotSpec`: composable C3/C4
      Shannon governance prototype inheritance and open-recursion `$computed`
      method composition.
    - `LeanPoo.Proof.Patch` & `LeanPoo.Proof.Invalidation` (`Obligation`,
      `ProofObject`, `Certificate`, `changedDependencies`, `closePending`):
      three strictly decoupled proof obligations so updating any single domain
      slot selectively invalidates ONLY its dependent obligation and preserves
      all sibling certificates by framing:
        1. `oblFirstObsT1Calibration`: zero-hardcode first-observation `t1`
           silicon snap (`entropy-governor-next-t1-ms-ewma`) & `>3x` spike guard.
        2. `oblMarginalDiffusionCal`: Laplace-smoothed marginal speculative gain
           calibration (`dflash-update-diffusion-cal-q16`), universally refuting
           `+1` root-dilution attenuation under Conditioning Reduces Entropy.
        3. `oblRecurrentRow0MultiExpertSanctity`: committed Row-0 (`b == 0`)
           multi-expert floor `k_admit = k_min` banning single-expert `2.0x`
           renormalization collapse while preserving multi-expert `bkl_mass` and
           `top1` paths.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.ShannonEntropyBpat.AdaptiveCalibrationAndRecurrentRootSanctity

open LeanPoo.Prototype
open LeanPoo.Proof

/-! ## 1. Composable `LeanPoo` Prototype Hierarchy (`C3` + `SlotSpec`) -/

def shannonCalibrationHierarchy : List (String × List String) :=
  [ ("shannon-bpat-base",             [])
  , ("first-obs-t1-calibration",      ["shannon-bpat-base"])
  , ("marginal-diffusion-cal",        ["shannon-bpat-base"])
  , ("recurrent-row0-sanctity",       ["shannon-bpat-base"])
  , ("adaptive-shannon-governance",
      ["first-obs-t1-calibration", "marginal-diffusion-cal", "recurrent-row0-sanctity"]) ]

#guard (LeanPoo.Prototype.C3.linearize shannonCalibrationHierarchy "adaptive-shannon-governance").toOption ==
  some [ "adaptive-shannon-governance"
       , "first-obs-t1-calibration"
       , "marginal-diffusion-cal"
       , "recurrent-row0-sanctity"
       , "shannon-bpat-base" ]

def calibrationOverrideMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

theorem calibration_prototype_computed_and_identity
    (baseSpec : SlotSpec Self α)
    (modifier : Self → Next α → α)
    (self : Self) (fallback : Next α) :
    Method.compose (calibrationOverrideMethod (some (.computed modifier))) baseSpec.toMethod self fallback =
      modifier self (fun _ => baseSpec.toMethod self fallback) ∧
    Method.compose (calibrationOverrideMethod (Self := Self) (α := α) none) baseSpec.toMethod =
      baseSpec.toMethod := by
  exact ⟨rfl, Method.compose_identity_left baseSpec.toMethod⟩

/-! ## 2. Exact Pure Models Bound 1-to-1 to Scheme / Kernel AST -/

/-- Exact integer model (in microseconds) of `entropy-governor-next-t1-ms-ewma`. -/
def entropyGovernorNextT1Us (prevUs wUs obsCount : Nat) : Nat :=
  let w := max 500 wUs
  let p := max 500 prevUs
  if obsCount == 0 then w
  else if w > 3 * p then p
  else if obsCount == 1 then (p + w) / 2
  else (4 * p + w) / 5

/-- Exact Q16 model (milli-token marginal gains, Laplace prior `alpha0 = 250`) of
    `dflash-update-diffusion-cal-q16`. -/
def dflashMarginalObsQ16 (dReal dRaw : Nat) : Nat :=
  let raw := ((dReal + 250) * 65536) / (dRaw + 250)
  max 55705 (min 108134 raw)

def dflashMarginalDiffusionCalQ16 (prevQ16 dReal dRaw : Nat) : Nat :=
  let pq := max 65536 (min 108134 prevQ16)
  let oc := dflashMarginalObsQ16 dReal dRaw
  let nxt := (3 * pq + oc) / 4
  max 65536 (min 108134 nxt)

/-- Exact model of Row-0 (`b == 0`) vs speculative row (`b > 0`) multi-expert
    admission in `per-expert-sliced-moe-split-ind-tiles.ss`. -/
def splitIndRowAdmitOk
    (b fl kMin resK totW resW : Nat) (top1Res : Bool) : Bool :=
  let flAdmit :=
    if fl ≥ 52429 then fl
    else if fl ≥ 42598 then (if b == 0 then 39322 else fl / 2)
    else (if b == 0 then 32768 else fl / 2)
  let kAdmit  := if b == 0 then kMin else if fl ≥ 52429 then kMin else 1
  let t1Ok    := if b == 0 then top1Res else true
  let bklMass := decide (fl < 42598) && decide (resK ≥ kMin) &&
                 decide (totW > 0) && decide (resW * 65536 ≥ totW * fl)
  bklMass || (t1Ok && decide (resK ≥ kAdmit) && decide (resK > 0) &&
              decide (totW > 0) && decide (resW * 65536 ≥ totW * flAdmit))

/-! ## 3. Decoupled `LeanPoo.Proof.Obligation` Suite & Selective Invalidation -/

inductive CalibrationSlot where
  | t1PrevUs
  | t1MeasuredUs
  | t1ObsCount
  | diffCalQ16
  | diffDeltaRaw
  | diffDeltaReal
  | row0FloorQ16
  | row0KMin
  | row0ResK
  | row0TotW
  | row0ResW
  | row0Top1Res
  deriving DecidableEq, Repr

@[reducible] def CalibrationVal : CalibrationSlot → Type
  | .t1PrevUs      => Nat
  | .t1MeasuredUs  => Nat
  | .t1ObsCount    => Nat
  | .diffCalQ16    => Nat
  | .diffDeltaRaw  => Nat
  | .diffDeltaReal => Nat
  | .row0FloorQ16  => Nat
  | .row0KMin      => Nat
  | .row0ResK      => Nat
  | .row0TotW      => Nat
  | .row0ResW      => Nat
  | .row0Top1Res   => Bool

abbrev CalibrationState := LeanPoo.Proof.State CalibrationSlot CalibrationVal
abbrev CalibrationPatch := LeanPoo.Proof.Patch CalibrationSlot CalibrationVal

/-- Obligation 1: First live `B=1` observation snaps 100% to silicon timing (`>= 500 us`),
    strictly invariant to any hardcoded prior `t1PrevUs`. -/
def oblFirstObsT1Calibration : Obligation CalibrationSlot CalibrationVal where
  dependencies := [.t1PrevUs, .t1MeasuredUs, .t1ObsCount]
  holds := fun st =>
    st .t1ObsCount = 0 →
      500 ≤ st .t1MeasuredUs →
        entropyGovernorNextT1Us (st .t1PrevUs) (st .t1MeasuredUs) (st .t1ObsCount) = st .t1MeasuredUs
  stable := by
    intro before after hAgree hHolds hObs hW
    have hP : before .t1PrevUs = after .t1PrevUs := hAgree .t1PrevUs (by simp)
    have hM : before .t1MeasuredUs = after .t1MeasuredUs := hAgree .t1MeasuredUs (by simp)
    have hC : before .t1ObsCount = after .t1ObsCount := hAgree .t1ObsCount (by simp)
    rw [← hP, ← hM, ← hC]
    exact hHolds (by rw [hC]; exact hObs) (by rw [hM]; exact hW)

/-- Obligation 2: Marginal speculative gain calibration stays strictly bounded in
    `[65536, 108134]` and strictly dominates `+1` root-diluted totals under
    Conditioning Reduces Entropy (`diffDeltaRaw < diffDeltaReal`). -/
def oblMarginalDiffusionCal : Obligation CalibrationSlot CalibrationVal where
  dependencies := [.diffCalQ16, .diffDeltaRaw, .diffDeltaReal]
  holds := fun st =>
    let nxt := dflashMarginalDiffusionCalQ16 (st .diffCalQ16) (st .diffDeltaReal) (st .diffDeltaRaw)
    65536 ≤ nxt ∧ nxt ≤ 108134 ∧
      (st .diffDeltaRaw < st .diffDeltaReal →
        (1000 + st .diffDeltaReal) * (st .diffDeltaRaw + 250) <
        (st .diffDeltaReal + 250) * (1000 + st .diffDeltaRaw))
  stable := by
    intro before after hAgree hHolds
    have hQ : before .diffCalQ16 = after .diffCalQ16 := hAgree .diffCalQ16 (by simp)
    have hR : before .diffDeltaRaw = after .diffDeltaRaw := hAgree .diffDeltaRaw (by simp)
    have hD : before .diffDeltaReal = after .diffDeltaReal := hAgree .diffDeltaReal (by simp)
    rw [← hQ, ← hR, ← hD]
    exact hHolds

/-- Obligation 3: Committed Row 0 (`b == 0`) NEVER admits single-expert collapse
    (`row0ResK < row0KMin`) under any floor or `top1Res` flag. -/
def oblRecurrentRow0MultiExpertSanctity : Obligation CalibrationSlot CalibrationVal where
  dependencies := [.row0FloorQ16, .row0KMin, .row0ResK, .row0TotW, .row0ResW, .row0Top1Res]
  holds := fun st =>
    st .row0ResK < st .row0KMin →
      splitIndRowAdmitOk 0 (st .row0FloorQ16) (st .row0KMin) (st .row0ResK)
        (st .row0TotW) (st .row0ResW) (st .row0Top1Res) = false
  stable := by
    intro before after hAgree hHolds hLow
    have hF : before .row0FloorQ16 = after .row0FloorQ16 := hAgree .row0FloorQ16 (by simp)
    have hK : before .row0KMin = after .row0KMin := hAgree .row0KMin (by simp)
    have hR : before .row0ResK = after .row0ResK := hAgree .row0ResK (by simp)
    have hT : before .row0TotW = after .row0TotW := hAgree .row0TotW (by simp)
    have hW : before .row0ResW = after .row0ResW := hAgree .row0ResW (by simp)
    have h1 : before .row0Top1Res = after .row0Top1Res := hAgree .row0Top1Res (by simp)
    rw [← hF, ← hK, ← hR, ← hT, ← hW, ← h1]
    exact hHolds (by rw [hR, hK]; exact hLow)

def canonicalAdaptiveCalibrationObligations : List (Obligation CalibrationSlot CalibrationVal) :=
  [ oblFirstObsT1Calibration
  , oblMarginalDiffusionCal
  , oblRecurrentRow0MultiExpertSanctity ]

private theorem marginal_ratio_dominates_total (dRaw dReal : Nat) (hCond : dRaw < dReal) :
    (1000 + dReal) * (dRaw + 250) < (dReal + 250) * (1000 + dRaw) := by
  have hL : (1000 + dReal) * (dRaw + 250) =
      1000 * dRaw + 1000 * 250 + (dReal * dRaw + dReal * 250) := by
    rw [Nat.add_mul, Nat.mul_add, Nat.mul_add]
  have hR : (dReal + 250) * (1000 + dRaw) =
      dReal * 1000 + dReal * dRaw + (250 * 1000 + 250 * dRaw) := by
    rw [Nat.add_mul, Nat.mul_add, Nat.mul_add]
  rw [hL, hR]
  omega

/-- Selective hot-patch on `diffCalQ16` invalidates ONLY `oblMarginalDiffusionCal`
    via `LeanPoo.Proof.closePending`, leaving `oblFirstObsT1Calibration` and
    `oblRecurrentRow0MultiExpertSanctity` framed untouched! -/
def diffCalHotPatch (newCalQ16 : Nat) : CalibrationPatch :=
  Patch.set (Key := CalibrationSlot) (Value := CalibrationVal) .diffCalQ16 newCalQ16

theorem diffCalHotPatch_selective_recertification
    (st : CalibrationState)
    (newCalQ16 : Nat)
    (hCert : Certificate ⟨st, canonicalAdaptiveCalibrationObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalAdaptiveCalibrationObligations⟩ (diffCalHotPatch newCalQ16)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalAdaptiveCalibrationObligations⟩ (diffCalHotPatch newCalQ16) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalAdaptiveCalibrationObligations.filter (fun o =>
      !(changedDependencies o (diffCalHotPatch newCalQ16)).isEmpty) := by
    simpa [pending, diffCalHotPatch, Patch.set] using hPending
  have hOnly : obl = oblMarginalDiffusionCal := by
    simp [canonicalAdaptiveCalibrationObligations, changedDependencies, diffCalHotPatch, Patch.set,
          oblFirstObsT1Calibration, oblMarginalDiffusionCal, oblRecurrentRow0MultiExpertSanctity] at hElem
    exact hElem
  subst hOnly
  show oblMarginalDiffusionCal.holds (Patch.apply (diffCalHotPatch newCalQ16) st)
  have hDiffQ : Patch.apply (diffCalHotPatch newCalQ16) st .diffCalQ16 = newCalQ16 := rfl
  have hDiffRaw : Patch.apply (diffCalHotPatch newCalQ16) st .diffDeltaRaw = st .diffDeltaRaw := rfl
  have hDiffReal : Patch.apply (diffCalHotPatch newCalQ16) st .diffDeltaReal = st .diffDeltaReal := rfl
  simp only [oblMarginalDiffusionCal, hDiffQ, hDiffRaw, hDiffReal]
  refine ⟨?_, ?_, fun hCond => marginal_ratio_dominates_total (st .diffDeltaRaw) (st .diffDeltaReal) hCond⟩
  · unfold dflashMarginalDiffusionCalQ16; dsimp only; omega
  · unfold dflashMarginalDiffusionCalQ16; dsimp only; omega

/-! ## 4. Universal Discharge Theorem for All Three Obligations + Counterexample Refutations -/

theorem shannon_adaptive_calibration_and_row0_sanctity_certificate
    (st : CalibrationState) :
    Certificate ⟨st, canonicalAdaptiveCalibrationObligations⟩ ∧
    entropyGovernorNextT1Us 22500 91500 0 = 91500 ∧
    entropyGovernorNextT1Us 26100 100000 2 = 26100 ∧
    dflashMarginalDiffusionCalQ16 90000 0 1500 < 90000 ∧
    splitIndRowAdmitOk 0 39322 2 1 10000 5500 true = false ∧
    splitIndRowAdmitOk 0 39322 2 2 10000 6200 false = true ∧
    splitIndRowAdmitOk 0 39322 2 2 10000 5500 true = true ∧
    splitIndRowAdmitOk 1 39322 2 1 10000 3500 false = true := by
  refine ⟨?_, by decide, by decide, by decide, by decide, by decide, by decide, by decide⟩
  intro obl hMem
  simp only [canonicalAdaptiveCalibrationObligations, List.mem_cons, List.not_mem_nil, or_false] at hMem
  rcases hMem with rfl | rfl | rfl
  · intro hObs hW
    change st .t1ObsCount = 0 at hObs
    have hW' : (500 : Nat) ≤ st .t1MeasuredUs := hW
    show entropyGovernorNextT1Us (st .t1PrevUs) (st .t1MeasuredUs) (st .t1ObsCount) = st .t1MeasuredUs
    unfold entropyGovernorNextT1Us
    simp only [hObs, beq_self_eq_true, ite_true]
    exact Nat.max_eq_right hW'
  · show let nxt := dflashMarginalDiffusionCalQ16 (st .diffCalQ16) (st .diffDeltaReal) (st .diffDeltaRaw)
         65536 ≤ nxt ∧ nxt ≤ 108134 ∧
           (st .diffDeltaRaw < st .diffDeltaReal →
             (1000 + st .diffDeltaReal) * (st .diffDeltaRaw + 250) <
             (st .diffDeltaReal + 250) * (1000 + st .diffDeltaRaw))
    refine ⟨?_, ?_, fun hCond => marginal_ratio_dominates_total (st .diffDeltaRaw) (st .diffDeltaReal) hCond⟩
    · unfold dflashMarginalDiffusionCalQ16; dsimp only; omega
    · unfold dflashMarginalDiffusionCalQ16; dsimp only; omega
  · intro hLow
    have hLow' : (st .row0ResK : Nat) < (st .row0KMin : Nat) := hLow
    show splitIndRowAdmitOk 0 (st .row0FloorQ16) (st .row0KMin) (st .row0ResK)
           (st .row0TotW) (st .row0ResW) (st .row0Top1Res) = false
    unfold splitIndRowAdmitOk
    dsimp only
    have hGe : decide ((st .row0ResK : Nat) ≥ (st .row0KMin : Nat)) = false :=
      decide_eq_false (Nat.not_le.mpr hLow')
    simp [hGe]

end Kontinuum.ShannonEntropyBpat.AdaptiveCalibrationAndRecurrentRootSanctity

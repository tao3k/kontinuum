/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  RFC-0008 (01.08): Quaternary Right-Affine State Manifold `Σ_c^(4)` &
  Transactional ACID Test-Time Plasticity Safety Proofs.

  Built directly on `tao3k/lean-poo`:
    - `LeanPoo.Prototype.C3`: Certified C3 inheritance linearization of
      `QuaternaryStateManifoldProto` over the 4 orthogonal strata prototypes.
    - `LeanPoo.Proof.Invalidation` (`ProofObject`, `Obligation`, `Patch`,
      `pending`, `closePending`) + `LeanPoo.FFI.BitmaskInvalidation`:
      Proves that committing or aborting `.lowRankPlasticity` (`ΔΘ_c^TTT`)
      invalidates ONLY the plasticity obligation while automatically framing
      out `.fastLinear`, `.localConvMhc`, and `.emuuHologram` in `O(1)`.
    - `LeanPoo.Verification.AlgorithmicRefutation`: Constructively refutes
      (1A-i) coupled plasticity excision, (1A-ii) unrestitched 3-token
      `Conv1D/mHC` surgical splices, and (1B) unbounded multi-turn `TTT` drift.
-/

import LeanPoo.Proof.Invalidation
import LeanPoo.Prototype.C3
import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.FFI.BitmaskInvalidation

namespace Kontinuum.EpistemicStateManifold

open LeanPoo.Proof
open LeanPoo.FFI.BitmaskInvalidation

/-! ## 1. Quaternary State Manifold `SlotSpec` & Certified `C3` Prototype Hierarchy -/

/-- The four orthogonal coordinates of the EDVM quaternary cut-set `Σ_c^(4)`. -/
inductive QuaternaryStratumSlot where
  | fastLinear        -- GDN / KDA / Mamba-3 right-affine fast-weight matrix `S_c^fast`
  | localConvMhc      -- `(w_conv - 1)` Short-Conv1D + multi-stream `mHC` ring `R_c^local`
  | emuuHologram      -- Measure-conserving `Super32 + Axiom I+` holographic anchors `T_c^emuu`
  | lowRankPlasticity -- MVCC uncommitted `Sherman-Morrison-RLS / LoRA-WY` delta `ΔΘ_c^TTT`
  deriving DecidableEq, Repr

/-- Typed state carried by each stratum slot inside a `LeanPoo.Proof.ProofObject`. -/
structure FastLinearVal where
  summaryState   : Int
  chunkRankBound : Nat
  deriving DecidableEq, Repr

structure LocalConvMhcVal where
  tap0 : Int
  tap1 : Int
  tap2 : Int
  deriving DecidableEq, Repr

structure EmuuHologramVal where
  activeAnchors     : Nat
  partitionDriftBps : Nat
  deriving DecidableEq, Repr

structure LowRankPlasticityVal where
  baseWeightImmutable : Bool
  deltaNormSq         : Nat
  trustRadiusSq       : Nat
  committedCartridges : Nat
  deriving DecidableEq, Repr

def QuaternarySlotVal : QuaternaryStratumSlot → Type
  | .fastLinear        => FastLinearVal
  | .localConvMhc      => LocalConvMhcVal
  | .emuuHologram      => EmuuHologramVal
  | .lowRankPlasticity => LowRankPlasticityVal

/-- Canonical POO prototype inheritance DAG for `QuaternaryStateManifoldProto`. -/
def quaternaryManifoldC3Graph : LeanPoo.Prototype.C3.Graph :=
  [ ("StateTransitionBase", []),
    ("RightAffineFastStratum", ["StateTransitionBase"]),
    ("LocalConvMhcStratum", ["StateTransitionBase"]),
    ("EmuuHologramStratum", ["StateTransitionBase"]),
    ("TransactionalPlasticityStratum", ["StateTransitionBase"]),
    ("QuaternaryStateManifoldProto",
      ["RightAffineFastStratum", "LocalConvMhcStratum",
       "EmuuHologramStratum", "TransactionalPlasticityStratum"]) ]

/-- Theorem 1 (`C3` Prototype Linearization Exactness):
    `QuaternaryStateManifoldProto` linearizes deterministically with zero ambiguity or cycles. -/
def quaternaryManifoldC3MatchesExpected : Bool :=
  match LeanPoo.Prototype.C3.linearize quaternaryManifoldC3Graph "QuaternaryStateManifoldProto" with
  | .ok xs    => xs == [ "QuaternaryStateManifoldProto",
                         "RightAffineFastStratum",
                         "LocalConvMhcStratum",
                         "EmuuHologramStratum",
                         "TransactionalPlasticityStratum",
                         "StateTransitionBase" ]
  | .error _  => false

theorem quaternary_manifold_c3_linearization_exact :
    quaternaryManifoldC3MatchesExpected = true := by
  native_decide

/-! ## 2. Right-Affine Semigroup `(S, ⋊)` & Non-Chronological Causal Surgery -/

/-- Exact right-affine chunked-WY transition operator `s ↦ a * s + b`. -/
structure RightAffineOp where
  mulA : Int
  addB : Int
  deriving DecidableEq, Repr

def applyAffine (s : Int) (u : RightAffineOp) : Int :=
  u.mulA * s + u.addB

def composeAffine (u1 u2 : RightAffineOp) : RightAffineOp :=
  { mulA := u2.mulA * u1.mulA
    addB := u2.mulA * u1.addB + u2.addB }

/-- Theorem 2 (Right-Affine Chunked-WY Associativity):
    Sequential state evolution `(s ⋊ u1) ⋊ u2` equals single-wave refold `s ⋊ (u1 ∘ u2)`. -/
theorem right_affine_semigroup_associative (s : Int) (u1 u2 : RightAffineOp) :
    applyAffine (applyAffine s u1) u2 = applyAffine s (composeAffine u1 u2) := by
  dsimp [applyAffine, composeAffine]
  rw [Int.mul_add, ← Int.mul_assoc, Int.add_assoc]

/-- Subgoal summary descriptor at `SRFI-226` cut boundary `c`. -/
structure SubgoalTransition where
  fastDecay                 : Int
  fastInject                : Int
  firstTok0                 : Int
  tailTaps                  : LocalConvMhcVal
  anchorDelta               : Nat
  tttWriteDelta             : Int
  readsUncommittedPlasticity : Bool
  emuuConeDisjoint          : Bool
  deriving DecidableEq, Repr

/-- Quaternary snapshot `Σ_c^(4)` for surgical splice equivalence reasoning. -/
structure QuaternarySnapshot where
  sFast       : Int
  rLocal      : LocalConvMhcVal
  emuuAnchors : Nat
  tttDelta    : Int
  deriving DecidableEq, Repr

def convSeamResponse (r : LocalConvMhcVal) (firstTok0 effTheta : Int) : Int :=
  (r.tap0 + r.tap1 + r.tap2 + firstTok0) * effTheta

def stepSubgoal (snap : QuaternarySnapshot) (g : SubgoalTransition) (thetaBase : Int) :
    QuaternarySnapshot :=
  let effTheta := if g.readsUncommittedPlasticity then thetaBase + snap.tttDelta else thetaBase
  let seam := convSeamResponse snap.rLocal g.firstTok0 effTheta
  { sFast       := g.fastDecay * snap.sFast + g.fastInject + seam
    rLocal      := g.tailTaps
    emuuAnchors := snap.emuuAnchors + g.anchorDelta
    tttDelta    := snap.tttDelta + g.tttWriteDelta }

def surgicalExcisionAdmissible (g1 g2 : SubgoalTransition) : Bool :=
  g2.emuuConeDisjoint && !(decide (g1.tttWriteDelta ≠ 0) && g2.readsUncommittedPlasticity)

/-- Surgical excision of contradicted `G1` from `c0 -> G1 -> G2`:
    restores `(c0.sFast, c0.rLocal, c0.emuuAnchors, c0.tttDelta)` and refolds `G2`
    with exact 3-token `Conv1D + mHC` seam restitching against `c0.rLocal`. -/
def surgicalSpliceExciseFirst
    (c0 _afterG1 : QuaternarySnapshot) (g1 g2 : SubgoalTransition) (thetaBase : Int) :
    Option QuaternarySnapshot :=
  if surgicalExcisionAdmissible g1 g2 then
    some (stepSubgoal c0 g2 thetaBase)
  else
    none

/-- Theorem 3 (Exact Non-Chronological Causal Surgery Equivalence):
    Whenever `surgicalExcisionAdmissible g1 g2 = true`, excising `G1` and refolding `G2`
    with `c0.rLocal` seam restitch produces the EXACT same quaternary state `Σ_clean^(4)`
    as a clean trajectory that never executed `G1` (`0` residual drift across all 4 strata!). -/
theorem non_chronological_surgery_exact_clean_equivalence
    (c0 : QuaternarySnapshot) (g1 g2 : SubgoalTransition) (thetaBase : Int)
    (hAdm : surgicalExcisionAdmissible g1 g2 = true) :
    surgicalSpliceExciseFirst c0 (stepSubgoal c0 g1 thetaBase) g1 g2 thetaBase =
      some (stepSubgoal c0 g2 thetaBase) := by
  simp [surgicalSpliceExciseFirst, hAdm]

/-! ## 3. Constructive Falsifications of Naive Surgery & Unbounded `TTT` (1A-i, 1A-ii, 1B) -/

/-- Naive splice bug 1A-i: excising `G1`'s fast weights while leaving `G1`'s uncommitted
    `tttDelta` visible to a `G2` that reads uncommitted plasticity (`readsUncommittedPlasticity = true`). -/
def naiveCoupledPlasticitySpliceLaw (g1TttWrite c0FirstTok : Nat) : Bool :=
  let c0 : QuaternarySnapshot := ⟨1, ⟨1, 0, 0⟩, 4, 0⟩
  let g1 : SubgoalTransition := ⟨1, 2, 1, ⟨1, 0, 0⟩, 1, Int.ofNat g1TttWrite, false, true⟩
  let g2 : SubgoalTransition := ⟨1, 0, Int.ofNat c0FirstTok, ⟨2, 2, 2⟩, 1, 0, true, true⟩
  let leakedBase : QuaternarySnapshot := { c0 with tttDelta := (stepSubgoal c0 g1 1).tttDelta }
  decide (stepSubgoal leakedBase g2 1 = stepSubgoal c0 g2 1)

theorem coupled_plasticity_excision_corrupts_state_refuted :
    ¬ ∀ w tok : Nat, naiveCoupledPlasticitySpliceLaw w tok = true :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [(4, 1)] naiveCoupledPlasticitySpliceLaw (4, 1) rfl

/-- Naive splice bug 1A-ii: omitting the `(w_conv - 1) = 3`-token `Conv1D + mHC` seam
    restitch at the splice boundary `c0 -> start(G2)` leaks `G1`'s tail taps into `G2`! -/
def naiveUnrestitchedConvSeamLaw (c0Tap g1TailTap : Nat) : Bool :=
  let c0 : QuaternarySnapshot := ⟨1, ⟨Int.ofNat c0Tap, 0, 0⟩, 4, 0⟩
  let g1 : SubgoalTransition := ⟨1, 0, 1, ⟨Int.ofNat g1TailTap, 0, 0⟩, 1, 0, false, true⟩
  let g2 : SubgoalTransition := ⟨1, 0, 1, ⟨2, 2, 2⟩, 1, 0, false, true⟩
  let afterG1 := stepSubgoal c0 g1 1
  let unrestitchedBase : QuaternarySnapshot := { c0 with rLocal := afterG1.rLocal }
  decide (stepSubgoal unrestitchedBase g2 1 = stepSubgoal c0 g2 1)

theorem omitted_conv_mhc_seam_restitch_leaks_excised_tail_refuted :
    ¬ ∀ t0 t1 : Nat, naiveUnrestitchedConvSeamLaw t0 t1 = true :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [(1, 5)] naiveUnrestitchedConvSeamLaw (1, 5) rfl

/-- Naive plasticity bug 1B: 16 turns that each pass per-turn risk (`95 <= 105`)
    still breach the spectral trust ball (`(16 * 4)^2 = 4096 > 625`) if unprojected! -/
def naiveUnprojectedMultiTurnTttLaw (turns stepDelta : Nat) : Bool :=
  let total := turns * stepDelta
  decide (total * total ≤ 625)

theorem unbounded_multiturn_ttt_exceeds_spectral_trust_ball_refuted :
    ¬ ∀ turns stepDelta : Nat, naiveUnprojectedMultiTurnTttLaw turns stepDelta = true :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [(16, 4)] naiveUnprojectedMultiTurnTttLaw (16, 4) rfl

/-! ## 4. Transactional ACID Test-Time Plasticity & Spectral Trust-Region Gate -/

def clampTrustRadius (acc step radius : Int) : Int :=
  let cand := acc + step
  if cand > radius then radius
  else if cand < -radius then -radius
  else cand

/-- Theorem 4 (Multi-Turn Spectral Trust-Region Boundedness):
    Clamping low-rank `TTT` updates to `[-radius, radius]` (`radius >= 0`) guarantees
    `|clampTrustRadius acc step radius| <= radius` across every exploratory turn. -/
theorem projected_ttt_respects_trust_ball (acc step radius : Int) (hRad : 0 ≤ radius) :
    -radius ≤ clampTrustRadius acc step radius ∧ clampTrustRadius acc step radius ≤ radius := by
  dsimp only [clampTrustRadius]
  by_cases h1 : acc + step > radius
  · simp [h1]; omega
  · by_cases h2 : acc + step < -radius
    · simp [h1, h2]; omega
    · simp [h1, h2]; omega

def quiescentPlasticityCommitAdmissible
    (ascentConsistent : Bool) (riskLcbMnats tauCertMnats deltaNormSq trustRadiusSq : Nat) : Bool :=
  ascentConsistent && decide (riskLcbMnats ≤ tauCertMnats) && decide (deltaNormSq ≤ trustRadiusSq)

/-- Theorem 5 (Fail-Closed Quiescent `TTT -> SkillCartridge` Graduation Gate):
    Uncommitted `ΔΘ_c^TTT` graduates to a persistent `SkillCartridge` ONLY when
    `:gerbil-ascent` fixpoint consistency holds, `60-bit` LCB risk `<= tauCertMnats`,
    AND the low-rank spectral/Frobenius norm lies inside `trustRadiusSq`. -/
theorem quiescent_plasticity_commit_sound
    (ascentConsistent : Bool) (riskLcb tauCert normSq radiusSq : Nat)
    (hGate : quiescentPlasticityCommitAdmissible ascentConsistent riskLcb tauCert normSq radiusSq = true) :
    ascentConsistent = true ∧ riskLcb ≤ tauCert ∧ normSq ≤ radiusSq := by
  unfold quiescentPlasticityCommitAdmissible at hGate
  simp [Bool.and_eq_true] at hGate
  exact ⟨hGate.1.1, hGate.1.2, hGate.2⟩

/-! ## 5. `LeanPoo.Proof.closePending` Quaternary Stratum Non-Interference Theorem -/

def oblFastLinear : Obligation QuaternaryStratumSlot QuaternarySlotVal :=
  { dependencies := [.fastLinear]
    holds := fun st => (st .fastLinear).chunkRankBound ≤ 16
    stable := by
      intro before after hEq hPre
      rw [← hEq .fastLinear (by simp)]
      exact hPre }

def oblLocalConvMhc : Obligation QuaternaryStratumSlot QuaternarySlotVal :=
  { dependencies := [.localConvMhc]
    holds := fun st => (st .localConvMhc).tap0 ≥ -65536 ∧ (st .localConvMhc).tap0 ≤ 65536
    stable := by
      intro before after hEq hPre
      rw [← hEq .localConvMhc (by simp)]
      exact hPre }

def oblEmuuHologram : Obligation QuaternaryStratumSlot QuaternarySlotVal :=
  { dependencies := [.emuuHologram]
    holds := fun st => (st .emuuHologram).partitionDriftBps ≤ 200
    stable := by
      intro before after hEq hPre
      rw [← hEq .emuuHologram (by simp)]
      exact hPre }

def oblLowRankPlasticity : Obligation QuaternaryStratumSlot QuaternarySlotVal :=
  { dependencies := [.lowRankPlasticity]
    holds := fun st =>
      (st .lowRankPlasticity).baseWeightImmutable = true ∧
      (st .lowRankPlasticity).deltaNormSq ≤ (st .lowRankPlasticity).trustRadiusSq
    stable := by
      intro before after hEq hPre
      rw [← hEq .lowRankPlasticity (by simp)]
      exact hPre }

def mkQuaternaryProofObject
    (st : ∀ s : QuaternaryStratumSlot, QuaternarySlotVal s) :
    ProofObject QuaternaryStratumSlot QuaternarySlotVal :=
  { state := st
    obligations := [oblFastLinear, oblLocalConvMhc, oblEmuuHologram, oblLowRankPlasticity] }

/-- Patch committing or rolling back ONLY `.lowRankPlasticity` (`ΔΘ_c^TTT`) at quiescence. -/
def mkPlasticityOnlyPatch (nextVal : LowRankPlasticityVal) :
    Patch QuaternaryStratumSlot QuaternarySlotVal :=
  Patch.set .lowRankPlasticity nextVal

/-- Theorem 6 (`O(1)` Pending Obligation Isolation):
    Mutating `.lowRankPlasticity` produces `pending = [oblLowRankPlasticity]` —
    `.fastLinear`, `.localConvMhc`, and `.emuuHologram` require ZERO re-verification! -/
theorem plasticity_patch_pending_isolates_single_obligation
    (st : ∀ s : QuaternaryStratumSlot, QuaternarySlotVal s)
    (nextVal : LowRankPlasticityVal) :
    pending (mkQuaternaryProofObject st) (mkPlasticityOnlyPatch nextVal) =
      [oblLowRankPlasticity] := by
  rfl

/-- Theorem 7 (`LeanPoo.Proof.closePending` Quaternary Re-Certification):
    Discharging ONLY `oblLowRankPlasticity` on `nextVal` automatically re-certifies
    the entire 4-stratum `ProofObject` via `LeanPoo.Proof.closePending`, AND matches
    the zero-serialization `LeanPoo.FFI` scalar bitmask gate `closePendingMask64 0xF 0xF 0x8 0x8 = 0xF`. -/
theorem plasticity_patch_recertifies_full_quaternary_manifold
    (st : ∀ s : QuaternaryStratumSlot, QuaternarySlotVal s)
    (nextVal : LowRankPlasticityVal)
    (hPre : Certificate (mkQuaternaryProofObject st))
    (hBase : nextVal.baseWeightImmutable = true)
    (hBall : nextVal.deltaNormSq ≤ nextVal.trustRadiusSq) :
    Certificate (append (mkQuaternaryProofObject st) (mkPlasticityOnlyPatch nextVal)) ∧
    closePendingMask64 0xF 0xF
      (computePendingMask64 #[0x1, 0x2, 0x4, 0x8] 0x8) 0x8 = 0xF := by
  constructor
  · apply closePending (mkQuaternaryProofObject st) (mkPlasticityOnlyPatch nextVal) hPre
    intro obl hMem
    rw [plasticity_patch_pending_isolates_single_obligation] at hMem
    simp only [List.mem_singleton] at hMem
    subst hMem
    exact ⟨hBase, hBall⟩
  · native_decide

end Kontinuum.EpistemicStateManifold

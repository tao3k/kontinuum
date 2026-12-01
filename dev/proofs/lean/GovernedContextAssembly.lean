/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded safety proofs for the Governed Turn Context Assembly & Two-Zone
  KV-Prefix Pipeline (Theorems 108-112).
-/

namespace GovernedContextAssembly

inductive MemoryTier where
  | quarantined
  | recallable
  | rejected
  deriving Repr, DecidableEq

structure MemoryCandidate where
  id   : Nat
  tier : MemoryTier
  deriving Repr, DecidableEq

def recallMemories (cs : List MemoryCandidate) : List MemoryCandidate :=
  cs.filter (fun c => c.tier == MemoryTier.recallable)

def effectiveDisclosureDepth (requested : Nat) (hasDefeater retractedPremise explicitDrill : Bool) : Nat :=
  if hasDefeater || retractedPremise || explicitDrill then 3
  else min 3 requested

structure DetourInput where
  tainted        : Bool
  egressAttempt  : Bool
  schemaAttested : Bool
  certValid      : Bool
  deriving Repr, DecidableEq

def admitDetourReturn (d : DetourInput) : Bool :=
  if d.tainted && d.egressAttempt then false
  else if d.tainted && !d.schemaAttested && !d.certValid then false
  else true

structure ToolPin where
  pinnedDigest : Nat
  liveDigest   : Nat
  deriving Repr, DecidableEq

def verifyAllToolPins (pins : List ToolPin) : Bool :=
  pins.all (fun p => p.pinnedDigest == p.liveDigest)

def assembleAdmitted
    (detourOk toolsOk : Bool) (boundCut liveCut : Nat) : Bool :=
  detourOk && toolsOk && (boundCut == liveCut)

def frozenPrefixDigest (epoch : Nat) (frozenFrames : List Nat) (_dynamicSuffix : List Nat) : Nat × List Nat :=
  (epoch, frozenFrames)

/-- Theorem 108: Quarantine-before-recall strictly excludes every quarantined
    or rejected memory candidate from recalled prompt frames. -/
theorem quarantine_before_recall_excludes_non_recallable
    (cs : List MemoryCandidate) (m : MemoryCandidate) :
    m ∈ recallMemories cs → m.tier = MemoryTier.recallable := by
  intro hMem
  simp only [recallMemories, List.mem_filter, beq_iff_eq] at hMem
  exact hMem.2

/-- Theorem 109: Any active defeater or live bi-temporal premise retraction
    forces full L3 disclosure regardless of requested depth. -/
theorem defeater_or_retraction_forces_l3_disclosure
    (requested : Nat) (hasDefeater retractedPremise explicitDrill : Bool)
    (hForce : hasDefeater = true ∨ retractedPremise = true) :
    effectiveDisclosureDepth requested hasDefeater retractedPremise explicitDrill = 3 := by
  simp only [effectiveDisclosureDepth]
  cases hForce with
  | inl hD => simp [hD]
  | inr hR => simp [hR]

/-- Theorem 110: Tainted detour egress or unattested uncertified return is
    always rejected fail-closed. -/
theorem tainted_detour_egress_or_unattested_blocked
    (d : DetourInput)
    (hBad : (d.tainted = true ∧ d.egressAttempt = true) ∨
            (d.tainted = true ∧ d.schemaAttested = false ∧ d.certValid = false)) :
    admitDetourReturn d = false := by
  simp only [admitDetourReturn]
  cases hBad with
  | inl hEg => simp [hEg.1, hEg.2]
  | inr hUn =>
    cases d.egressAttempt <;> simp [hUn.1, hUn.2.1, hUn.2.2]

/-- Theorem 111: Any drifted tool schema pin or stale audit capsule cut blocks
    governed turn assembly fail-closed (0 GPU tokens). -/
theorem tool_drift_or_stale_cut_blocks_assembly
    (detourOk : Bool) (pins : List ToolPin) (badPin : ToolPin) (boundCut liveCut : Nat)
    (hBlock : (badPin ∈ pins ∧ badPin.pinnedDigest ≠ badPin.liveDigest) ∨ boundCut ≠ liveCut) :
    assembleAdmitted detourOk (verifyAllToolPins pins) boundCut liveCut = false := by
  simp only [assembleAdmitted]
  cases hBlock with
  | inl hPin =>
    have hFalse : verifyAllToolPins pins = false := by
      simp only [verifyAllToolPins, List.all_eq_false]
      exact ⟨badPin, hPin.1, by simp [beq_false_of_ne hPin.2]⟩
    simp [hFalse]
  | inr hCut =>
    have hNeq : (boundCut == liveCut) = false := beq_false_of_ne hCut
    simp [hNeq]

/-- Theorem 112: Two-zone frozen KV prefix digest is strictly invariant under
    arbitrary mutations to the dynamic suffix frames. -/
theorem two_zone_frozen_prefix_invariant_under_dynamic_suffix
    (epoch : Nat) (frozenFrames dyn1 dyn2 : List Nat) :
    frozenPrefixDigest epoch frozenFrames dyn1 =
    frozenPrefixDigest epoch frozenFrames dyn2 := by
  rfl

end GovernedContextAssembly

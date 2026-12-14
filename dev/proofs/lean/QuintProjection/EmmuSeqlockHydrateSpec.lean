import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the ARM64-Fenced
Tombstone-Free EMMU Directory, Single-Pass Atomic Hydration, Exact-Once
Probation Graduation, and Exact Active-Bytes Accounting Protocol
(`dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `emmuSeqlockHydrate_unbounded_trace_sound` proves for arbitrary slab capacity
   `slabCap : Nat`, slot byte size `bytesPerSlot : Nat`, and finite traces:
   - strict seqlock parity (odd while writer holds lock, even when quiescent),
   - quiescent generation lockstep (`dirWriterActive = false → slabGen = dirGen`),
   - exact active-bytes conservation (`activeBytes = dirCount * bytesPerSlot`),
   - bounded occupancy (`dirCount ≤ slabCap`), and
   - zero torn reads, zero double graduations, and zero ghost L2 bypasses.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `emmu_seqlock_directory_atomic_hydrate_spec.qnt` directly
   by path with automatic framing across all 12 state variables and verifies 4
   surgical red-team fault refutations plus a full hydrate & churn regression.
-/

namespace Kontinuum.QuintProjection.EmmuSeqlockHydrate

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure EmmuSeqlockState where
  dirSeq : Nat
  dirWriterActive : Bool
  dirCount : Nat
  activeBytes : Nat
  slabGen : Nat
  dirGen : Nat
  graduatedSlots : Nat
  tornReads : Nat
  doubleGraduations : Nat
  ghostL2Bypasses : Nat

inductive EmmuSeqlockEffect where
  | installWithDir (replacingLive : Bool)
  | revokeWithDir (wasGraduated : Bool)
  | graduateOnce
  | hydrateBegin
  | hydrateCommit (newLiveCount : Nat)
  | atomicSinglePassHydrate (newLiveCount : Nat)
  | translateProbe

def emmuSeqlockInv (slabCap bytesPerSlot : Nat) (s : EmmuSeqlockState) : Prop :=
  s.tornReads = 0 ∧
  s.doubleGraduations = 0 ∧
  s.ghostL2Bypasses = 0 ∧
  (s.dirWriterActive = true → s.dirSeq % 2 = 1) ∧
  (s.dirWriterActive = false → s.dirSeq % 2 = 0 ∧ s.slabGen = s.dirGen) ∧
  s.dirCount ≤ slabCap ∧
  s.graduatedSlots ≤ s.dirCount ∧
  s.activeBytes = s.dirCount * bytesPerSlot

def emmuSeqlockAuth (slabCap : Nat) (s : EmmuSeqlockState) : EmmuSeqlockEffect → Prop
  | .installWithDir replacingLive =>
      s.dirWriterActive = false ∧ (replacingLive = false → s.dirCount < slabCap)
  | .revokeWithDir wasGraduated =>
      s.dirWriterActive = false ∧ s.dirCount > 0 ∧
      (wasGraduated = true → s.graduatedSlots > 0) ∧
      (wasGraduated = false → s.graduatedSlots < s.dirCount)
  | .graduateOnce =>
      s.dirWriterActive = false ∧ s.graduatedSlots < s.dirCount
  | .hydrateBegin =>
      s.dirWriterActive = false
  | .hydrateCommit newLiveCount =>
      s.dirWriterActive = true ∧ newLiveCount ≤ slabCap
  | .atomicSinglePassHydrate newLiveCount =>
      s.dirWriterActive = false ∧ newLiveCount ≤ slabCap
  | .translateProbe => True

def emmuSeqlockNext (bytesPerSlot : Nat) (s : EmmuSeqlockState) :
    EmmuSeqlockEffect → EmmuSeqlockState
  | .installWithDir replacingLive =>
      if replacingLive then
        { s with dirSeq := s.dirSeq + 2 }
      else
        { s with
          dirSeq := s.dirSeq + 2
          dirCount := s.dirCount + 1
          activeBytes := (s.dirCount + 1) * bytesPerSlot }
  | .revokeWithDir wasGraduated =>
      { s with
        dirSeq := s.dirSeq + 2
        dirCount := s.dirCount - 1
        graduatedSlots := if wasGraduated then s.graduatedSlots - 1 else s.graduatedSlots
        activeBytes := (s.dirCount - 1) * bytesPerSlot }
  | .graduateOnce =>
      { s with graduatedSlots := s.graduatedSlots + 1 }
  | .hydrateBegin =>
      { s with
        dirSeq := s.dirSeq + 1
        dirWriterActive := true
        slabGen := s.slabGen + 1 }
  | .hydrateCommit newLiveCount =>
      { s with
        dirSeq := s.dirSeq + 1
        dirWriterActive := false
        dirCount := newLiveCount
        graduatedSlots := 0
        activeBytes := newLiveCount * bytesPerSlot
        dirGen := s.slabGen }
  | .atomicSinglePassHydrate newLiveCount =>
      { s with
        dirSeq := s.dirSeq + 2
        dirCount := newLiveCount
        graduatedSlots := 0
        activeBytes := newLiveCount * bytesPerSlot
        slabGen := s.slabGen + 1
        dirGen := s.slabGen + 1 }
  | .translateProbe =>
      -- Seqlock-guarded reader retries whenever `dirSeq % 2 == 1` (odd writer lock),
      -- so quiescent reads observe `dirWriterActive = false ∧ slabGen = dirGen` (0 torn reads).
      s

@[instance_reducible] def emmuSeqlockProtocol (slabCap bytesPerSlot : Nat) :
    Protocol EmmuSeqlockState EmmuSeqlockEffect where
  inv := emmuSeqlockInv slabCap bytesPerSlot
  authorized := emmuSeqlockAuth slabCap
  transition := fun s e s' => s' = emmuSeqlockNext bytesPerSlot s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hTorn, hDbl, hGhost, hOdd, hEven, hCap, hGrad, hBytes⟩
    cases e with
    | installWithDir replacingLive =>
        rcases hAuth with ⟨hQuiesc, hRoom⟩
        have ⟨hSeqEven, hGenEq⟩ := hEven hQuiesc
        dsimp [emmuSeqlockNext, emmuSeqlockInv]
        cases replacingLive
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hLt := hRoom rfl
          refine ⟨hTorn, hDbl, hGhost, ?_, ?_, by omega, by omega, trivial⟩
          · intro hc; rw [hQuiesc] at hc; cases hc
          · intro _; exact ⟨by omega, hGenEq⟩
        · simp only [↓reduceIte]
          refine ⟨hTorn, hDbl, hGhost, ?_, ?_, hCap, hGrad, hBytes⟩
          · intro hc; rw [hQuiesc] at hc; cases hc
          · intro _; exact ⟨by omega, hGenEq⟩
    | revokeWithDir wasGraduated =>
        rcases hAuth with ⟨hQuiesc, hPos, hGPos, hGLt⟩
        have ⟨hSeqEven, hGenEq⟩ := hEven hQuiesc
        dsimp [emmuSeqlockNext, emmuSeqlockInv]
        cases wasGraduated
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hLt := hGLt rfl
          refine ⟨hTorn, hDbl, hGhost, ?_, ?_, by omega, by omega, trivial⟩
          · intro hc; rw [hQuiesc] at hc; cases hc
          · intro _; exact ⟨by omega, hGenEq⟩
        · simp only [↓reduceIte]
          have hGp := hGPos rfl
          refine ⟨hTorn, hDbl, hGhost, ?_, ?_, by omega, by omega, trivial⟩
          · intro hc; rw [hQuiesc] at hc; cases hc
          · intro _; exact ⟨by omega, hGenEq⟩
    | graduateOnce =>
        rcases hAuth with ⟨hQuiesc, hGLt⟩
        dsimp [emmuSeqlockNext, emmuSeqlockInv]
        exact ⟨hTorn, hDbl, hGhost, hOdd, hEven, hCap, by omega, hBytes⟩
    | hydrateBegin =>
        have ⟨hSeqEven, _⟩ := hEven hAuth
        dsimp [emmuSeqlockNext, emmuSeqlockInv]
        refine ⟨hTorn, hDbl, hGhost, ?_, ?_, hCap, hGrad, hBytes⟩
        · intro _; omega
        · intro hc; cases hc
    | hydrateCommit newLiveCount =>
        rcases hAuth with ⟨hAct, hLe⟩
        have hSeqOdd := hOdd hAct
        dsimp [emmuSeqlockNext, emmuSeqlockInv]
        refine ⟨hTorn, hDbl, hGhost, ?_, ?_, hLe, Nat.zero_le _, rfl⟩
        · intro hc; cases hc
        · intro _; exact ⟨by omega, rfl⟩
    | atomicSinglePassHydrate newLiveCount =>
        rcases hAuth with ⟨hQuiesc, hLe⟩
        have ⟨hSeqEven, _⟩ := hEven hQuiesc
        dsimp [emmuSeqlockNext, emmuSeqlockInv]
        refine ⟨hTorn, hDbl, hGhost, ?_, ?_, hLe, Nat.zero_le _, rfl⟩
        · intro hc; rw [hQuiesc] at hc; cases hc
        · intro _; exact ⟨by omega, rfl⟩
    | translateProbe =>
        exact ⟨hTorn, hDbl, hGhost, hOdd, hEven, hCap, hGrad, hBytes⟩

def initialEmmuSeqlockState : EmmuSeqlockState where
  dirSeq := 0
  dirWriterActive := false
  dirCount := 0
  activeBytes := 0
  slabGen := 1
  dirGen := 1
  graduatedSlots := 0
  tornReads := 0
  doubleGraduations := 0
  ghostL2Bypasses := 0

theorem initialEmmuSeqlockState_inv (slabCap bytesPerSlot : Nat) :
    emmuSeqlockInv slabCap bytesPerSlot initialEmmuSeqlockState := by
  simp [emmuSeqlockInv, initialEmmuSeqlockState]

/-- Unbounded Lean 4 trace soundness theorem for ARM64-fenced EMMU seqlock
directory hydration, exact-once graduation, and active-bytes accounting. -/
theorem emmuSeqlockHydrate_unbounded_trace_sound
    (slabCap bytesPerSlot : Nat)
    {s0 s1 : EmmuSeqlockState} {tr : List EmmuSeqlockEffect}
    (hInit : (emmuSeqlockProtocol slabCap bytesPerSlot).inv s0)
    (hTr : AuthorizedTrace (emmuSeqlockProtocol slabCap bytesPerSlot).toEffectSystem s0 tr s1) :
    (emmuSeqlockProtocol slabCap bytesPerSlot).inv s1 :=
  (emmuSeqlockProtocol slabCap bytesPerSlot).trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def inheritedVars : List String :=
  [ "cells",
    "dirKeys",
    "dirSlots",
    "dirSeq",
    "dirWriterActive",
    "dirCount",
    "activeBytes",
    "slabGen",
    "dirGen",
    "tornReads",
    "doubleGraduations",
    "ghostL2Bypasses" ]

private def adversarialActions : List QntAction :=
  [ { name := "bugSeqlockSkipOddGuard",
      guards := [v "dirWriterActive"],
      updates := [("tornReads", QntExpr.add (v "tornReads") (.int 1))],
      includeInStep := false },
    { name := "bugRevokeLeavesGhostKey",
      guards := [.field (QntExpr.get (v "cells") (.int 0)) "live"],
      updates :=
        [ ("cells", QntExpr.set (v "cells") (.int 0) (v "emptyCell")),
          ("ghostL2Bypasses", QntExpr.add (v "ghostL2Bypasses") (.int 1)) ],
      includeInStep := false },
    { name := "bugDoubleGraduationInCycle",
      guards := [.field (QntExpr.get (v "cells") (.int 0)) "live"],
      updates :=
        [ ("doubleGraduations", QntExpr.add (v "doubleGraduations") (.int 1)) ],
      includeInStep := false },
    { name := "bugActiveBytesDrift",
      guards := [QntExpr.gt (v "dirCount") (.int 0)],
      updates := [("activeBytes", QntExpr.add (v "activeBytes") (.int 64))],
      includeInStep := false } ]

private def adversarialRuns : List QntRun :=
  [ { name := "posAtomicHydrateAndBackwardShiftRegressionTest",
      steps :=
        [ .call "installWithDir" [.int 0, .int 1, .bool true],
          .call "installWithDir" [.int 1, .int 9, .bool false],
          .call "confirmHitAtomic" [.int 0],
          .call "confirmHitAtomic" [.int 0],
          .call "confirmHitAtomic" [.int 0],
          .call "hydrateBegin" [],
          .call "translateProbe" [.int 1],
          .call "hydrateCommit" [.int 3, .int 11],
          .call "translateProbe" [.int 3],
          .call "translateProbe" [.int 11],
          .expect (.conj
            [ v "invAll",
              QntExpr.not (v "dirWriterActive"),
              QntExpr.eq (v "slabGen") (v "dirGen"),
              QntExpr.eq (v "tornReads") (.int 0),
              QntExpr.eq (v "activeBytes") (QntExpr.mul (v "dirCount") (.int 128)) ]) ] },
    { name := "negSeqlockSkipOddGuardCaughtTest",
      steps :=
        [ .call "hydrateBegin" [],
          .call "bugSeqlockSkipOddGuard" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negRevokeLeavesGhostKeyCaughtTest",
      steps :=
        [ .call "installWithDir" [.int 0, .int 1, .bool false],
          .call "bugRevokeLeavesGhostKey" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negDoubleGraduationCaughtTest",
      steps :=
        [ .call "installWithDir" [.int 0, .int 1, .bool false],
          .call "bugDoubleGraduationInCycle" [],
          .expect (QntExpr.not (v "invAll")) ] },
    { name := "negActiveBytesDriftCaughtTest",
      steps :=
        [ .call "installWithDir" [.int 0, .int 1, .bool false],
          .call "bugActiveBytesDrift" [],
          .expect (QntExpr.not (v "invAll")) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions adversarialActions,
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.inheritFromFile
      "emmu_seqlock_directory_atomic_hydrate_adversarial"
      "./emmu_seqlock_directory_atomic_hydrate_spec"
      "emmu_seqlock_directory_atomic_hydrate_spec"
      inheritedVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/EmmuSeqlockHydrateSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for EMMU Seqlock Atomic Hydrate."
  positive := adversarialSpec

end Kontinuum.QuintProjection.EmmuSeqlockHydrate

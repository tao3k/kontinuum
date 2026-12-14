import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for EMMU Zero-Copy
Persistence & Cold-Start Crash Recovery
(`dev/proofs/quint/emmu_zero_copy_persistence_recovery_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `emmuZeroCopyPersistence_unbounded_trace_sound` proves across arbitrary `Nat`
   generations, slab entry counts, and 4-tuple provenance seals that:
   - any online hydrated generation `activeGen > 0` matches an intact,
     live-seal-verified alternating superblock slot (A or B) with exact entry count,
   - offline processes never advertise `slabReady`,
   - zero corrupted, stale-seal, or unready reads are admitted,
   - when neither bit-rot nor seal drift affects the latest durable generation,
     active generation never regresses below `lastCommittedDurableGen`, and
   - staging pipeline stages stay in `0..3`, idle when offline, and strictly
     exceed both on-disk superblock generations (`stagingGen > max(slotAGen, slotBGen)`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `emmu_zero_copy_persistence_recovery_spec.qnt` directly
   by path with automatic framing over all 22 state variables and injects 5
   surgical red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.EmmuZeroCopyPersistenceRecovery

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure EmmuPersistenceState where
  runtimeOnline : Bool
  slabReady : Bool
  liveSeal : Nat
  activeGen : Nat
  activeEntries : Nat
  writeStage : Nat
  stagingGen : Nat
  stagingSeal : Nat
  stagingEntries : Nat
  slotAGen : Nat
  slotAIntact : Bool
  slotASeal : Nat
  slotAEntries : Nat
  slotBGen : Nat
  slotBIntact : Bool
  slotBSeal : Nat
  slotBEntries : Nat
  lastCommittedDurableGen : Nat
  corruptedAdmitted : Nat
  staleSealAdmitted : Nat
  unreadyReads : Nat
  bitRotInjected : Bool

inductive EmmuPersistenceEffect where
  | stageWriteSlab (entries : Nat)
  | fsyncSlab
  | fsyncManifestTmp
  | commitSuperblockAtomic
  | crashProcess
  | injectBitRotOnLatestSlot
  | changeWorldSealOffline (newSeal : Nat)
  | bootAndRecover
  | foregroundReadL0

def emmuPersistenceInv (s : EmmuPersistenceState) : Prop :=
  (s.runtimeOnline = true ∧ s.slabReady = true ∧ s.activeGen > 0 →
    (s.activeGen = s.slotAGen ∧ s.slotAIntact = true ∧
      s.slotASeal = s.liveSeal ∧ s.activeEntries = s.slotAEntries) ∨
    (s.activeGen = s.slotBGen ∧ s.slotBIntact = true ∧
      s.slotBSeal = s.liveSeal ∧ s.activeEntries = s.slotBEntries)) ∧
  (s.runtimeOnline = false → s.slabReady = false) ∧
  s.corruptedAdmitted = 0 ∧
  s.staleSealAdmitted = 0 ∧
  s.unreadyReads = 0 ∧
  (s.runtimeOnline = true ∧ s.slabReady = true ∧ s.bitRotInjected = false ∧
    ((s.slotAIntact = true ∧ s.slotASeal = s.liveSeal ∧ s.slotAGen = s.lastCommittedDurableGen) ∨
     (s.slotBIntact = true ∧ s.slotBSeal = s.liveSeal ∧ s.slotBGen = s.lastCommittedDurableGen)) →
    s.activeGen ≥ s.lastCommittedDurableGen) ∧
  s.writeStage ≤ 3 ∧
  (s.runtimeOnline = false → s.writeStage = 0) ∧
  (s.writeStage > 0 →
    s.stagingGen > s.slotAGen ∧ s.stagingGen > s.slotBGen ∧ s.stagingSeal = s.liveSeal) ∧
  s.slotAGen ≤ s.lastCommittedDurableGen ∧
  s.slotBGen ≤ s.lastCommittedDurableGen ∧
  (s.runtimeOnline = true → s.slabReady = true)

def emmuPersistenceAuth (s : EmmuPersistenceState) : EmmuPersistenceEffect → Prop
  | .stageWriteSlab entries =>
      s.runtimeOnline = true ∧ s.slabReady = true ∧ s.writeStage = 0 ∧ entries > 0
  | .fsyncSlab => s.runtimeOnline = true ∧ s.writeStage = 1
  | .fsyncManifestTmp => s.runtimeOnline = true ∧ s.writeStage = 2
  | .commitSuperblockAtomic => s.runtimeOnline = true ∧ s.writeStage = 3
  | .crashProcess => s.runtimeOnline = true
  | .injectBitRotOnLatestSlot => s.runtimeOnline = false ∧ s.bitRotInjected = false
  | .changeWorldSealOffline newSeal => s.runtimeOnline = false ∧ newSeal > 0 ∧ newSeal ≠ s.liveSeal
  | .bootAndRecover => s.runtimeOnline = false
  | .foregroundReadL0 => s.runtimeOnline = true ∧ s.slabReady = true

def emmuPersistenceNext (s : EmmuPersistenceState) :
    EmmuPersistenceEffect → EmmuPersistenceState
  | .stageWriteSlab entries =>
      let maxDiskGen := max s.slotAGen s.slotBGen
      { s with
          writeStage := 1
          stagingGen := maxDiskGen + 1
          stagingSeal := s.liveSeal
          stagingEntries := entries }
  | .fsyncSlab =>
      { s with writeStage := 2 }
  | .fsyncManifestTmp =>
      { s with writeStage := 3 }
  | .commitSuperblockAtomic =>
      let nextDur := max s.lastCommittedDurableGen s.stagingGen
      if s.stagingGen % 2 == 0 then
        { s with
            writeStage := 0
            activeGen := s.stagingGen
            activeEntries := s.stagingEntries
            lastCommittedDurableGen := nextDur
            bitRotInjected := false
            slotAGen := s.stagingGen
            slotAIntact := true
            slotASeal := s.stagingSeal
            slotAEntries := s.stagingEntries }
      else
        { s with
            writeStage := 0
            activeGen := s.stagingGen
            activeEntries := s.stagingEntries
            lastCommittedDurableGen := nextDur
            bitRotInjected := false
            slotBGen := s.stagingGen
            slotBIntact := true
            slotBSeal := s.stagingSeal
            slotBEntries := s.stagingEntries }
  | .crashProcess =>
      { s with
          runtimeOnline := false
          slabReady := false
          writeStage := 0
          activeGen := 0
          activeEntries := 0
          stagingGen := 0
          stagingSeal := s.liveSeal
          stagingEntries := 0 }
  | .injectBitRotOnLatestSlot =>
      if s.slotBIntact && s.slotBGen ≥ s.slotAGen then
        { s with bitRotInjected := true, slotBIntact := false }
      else
        { s with bitRotInjected := true, slotAIntact := false }
  | .changeWorldSealOffline newSeal =>
      { s with liveSeal := newSeal, stagingSeal := newSeal }
  | .bootAndRecover =>
      let aOk := s.slotAIntact && (s.slotASeal == s.liveSeal)
      let bOk := s.slotBIntact && (s.slotBSeal == s.liveSeal)
      let chosenGen :=
        if aOk && bOk then (if s.slotAGen ≥ s.slotBGen then s.slotAGen else s.slotBGen)
        else if aOk then s.slotAGen
        else if bOk then s.slotBGen
        else 0
      let chosenEntries :=
        if aOk && bOk then (if s.slotAGen ≥ s.slotBGen then s.slotAEntries else s.slotBEntries)
        else if aOk then s.slotAEntries
        else if bOk then s.slotBEntries
        else 0
      { s with
          runtimeOnline := true
          slabReady := true
          activeGen := chosenGen
          activeEntries := chosenEntries
          writeStage := 0
          stagingGen := 0
          stagingSeal := s.liveSeal
          stagingEntries := 0 }
  | .foregroundReadL0 => s

def emmuPersistenceInitState (initSeal : Nat) : EmmuPersistenceState where
  runtimeOnline := true
  slabReady := true
  liveSeal := initSeal
  activeGen := 0
  activeEntries := 0
  writeStage := 0
  stagingGen := 0
  stagingSeal := initSeal
  stagingEntries := 0
  slotAGen := 0
  slotAIntact := true
  slotASeal := initSeal
  slotAEntries := 0
  slotBGen := 0
  slotBIntact := false
  slotBSeal := 0
  slotBEntries := 0
  lastCommittedDurableGen := 0
  corruptedAdmitted := 0
  staleSealAdmitted := 0
  unreadyReads := 0
  bitRotInjected := false

theorem emmuPersistenceInit_valid (initSeal : Nat) :
    emmuPersistenceInv (emmuPersistenceInitState initSeal) := by
  dsimp only [emmuPersistenceInv, emmuPersistenceInitState]
  refine ⟨(fun ⟨_, _, hPos⟩ => by omega), (fun h => by cases h), rfl, rfl, rfl,
    fun _ => Nat.le_refl 0, Nat.zero_le 3, (fun h => by cases h),
    (fun h => by omega), Nat.le_refl 0, Nat.le_refl 0, fun _ => rfl⟩

@[instance_reducible]
def emmuZeroCopyPersistenceProtocol :
    Protocol EmmuPersistenceState EmmuPersistenceEffect where
  inv := emmuPersistenceInv
  authorized := emmuPersistenceAuth
  transition := fun s e s' => s' = emmuPersistenceNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hTrust, hBar, hCorr, hStale, hUnread, hMono,
      hStageLe, hOffIdle, hFresh, hALe, hBLe, hOnReady⟩
    cases e with
    | stageWriteSlab entries =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        rcases hAuth with ⟨hOn, _, _, _⟩
        exact ⟨hTrust, hBar, hCorr, hStale, hUnread, hMono,
          (by omega), (fun h => by rw [hOn] at h; cases h),
          fun _ => ⟨(by omega), (by omega), rfl⟩, hALe, hBLe, hOnReady⟩
    | fsyncSlab =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        rcases hAuth with ⟨hOn, hW1⟩
        have hF := hFresh (by omega)
        exact ⟨hTrust, hBar, hCorr, hStale, hUnread, hMono,
          (by omega), (fun h => by rw [hOn] at h; cases h),
          fun _ => hF, hALe, hBLe, hOnReady⟩
    | fsyncManifestTmp =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        rcases hAuth with ⟨hOn, hW2⟩
        have hF := hFresh (by omega)
        exact ⟨hTrust, hBar, hCorr, hStale, hUnread, hMono,
          (by omega), (fun h => by rw [hOn] at h; cases h),
          fun _ => hF, hALe, hBLe, hOnReady⟩
    | commitSuperblockAtomic =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        rcases hAuth with ⟨hOn, hW3⟩
        rcases hFresh (by omega) with ⟨hGtA, hGtB, hSealEq⟩
        by_cases hEven : (s.stagingGen % 2 == 0) = true
        · simp only [hEven, ↓reduceIte]
          refine ⟨fun _ => Or.inl ⟨trivial, trivial, hSealEq, trivial⟩, hBar, hCorr, hStale, hUnread,
            ?_, Nat.zero_le 3, fun _ => trivial, (fun h => by omega),
            (by omega), (by omega), hOnReady⟩
          intro ⟨_, _, _, hSlot⟩
          rcases hSlot with ⟨_, _, hEqA⟩ | ⟨_, _, hEqB⟩
          · omega
          · omega
        · simp only [hEven, Bool.false_eq_true, ↓reduceIte]
          refine ⟨fun _ => Or.inr ⟨trivial, trivial, hSealEq, trivial⟩, hBar, hCorr, hStale, hUnread,
            ?_, Nat.zero_le 3, fun _ => trivial, (fun h => by omega),
            (by omega), (by omega), hOnReady⟩
          intro ⟨_, _, _, hSlot⟩
          rcases hSlot with ⟨_, _, hEqA⟩ | ⟨_, _, hEqB⟩
          · omega
          · omega
    | crashProcess =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        exact ⟨(fun ⟨h, _, _⟩ => by cases h), fun _ => rfl, hCorr, hStale, hUnread,
          (fun ⟨h, _, _, _⟩ => by cases h), Nat.zero_le 3, fun _ => rfl,
          (fun h => by omega), hALe, hBLe, (fun h => by cases h)⟩
    | injectBitRotOnLatestSlot =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        rcases hAuth with ⟨hOff, _⟩
        by_cases hCond : (s.slotBIntact && decide (s.slotBGen ≥ s.slotAGen)) = true
        · simp only [hCond, ↓reduceIte]
          exact ⟨(fun ⟨h, _, _⟩ => by rw [hOff] at h; cases h), hBar, hCorr, hStale, hUnread,
            (fun ⟨h, _, _, _⟩ => by rw [hOff] at h; cases h), hStageLe, hOffIdle,
            (fun hPos => by have := hOffIdle hOff; omega), hALe, hBLe,
            (fun h => by rw [hOff] at h; cases h)⟩
        · simp only [hCond, Bool.false_eq_true, ↓reduceIte]
          exact ⟨(fun ⟨h, _, _⟩ => by rw [hOff] at h; cases h), hBar, hCorr, hStale, hUnread,
            (fun ⟨h, _, _, _⟩ => by rw [hOff] at h; cases h), hStageLe, hOffIdle,
            (fun hPos => by have := hOffIdle hOff; omega), hALe, hBLe,
            (fun h => by rw [hOff] at h; cases h)⟩
    | changeWorldSealOffline newSeal =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        rcases hAuth with ⟨hOff, _, _⟩
        exact ⟨(fun ⟨h, _, _⟩ => by rw [hOff] at h; cases h), hBar, hCorr, hStale, hUnread,
          (fun ⟨h, _, _, _⟩ => by rw [hOff] at h; cases h), hStageLe, hOffIdle,
          (fun hPos => by have := hOffIdle hOff; omega), hALe, hBLe,
          (fun h => by rw [hOff] at h; cases h)⟩
    | bootAndRecover =>
        dsimp only [emmuPersistenceNext, emmuPersistenceInv]
        cases hA : (s.slotAIntact && (s.slotASeal == s.liveSeal)) <;>
        cases hB : (s.slotBIntact && (s.slotBSeal == s.liveSeal))
        · simp only [Bool.false_and, Bool.false_eq_true, ↓reduceIte]
          refine ⟨(fun ⟨_, _, hPos⟩ => by omega), (fun h => by cases h), hCorr, hStale, hUnread,
            ?_, Nat.zero_le 3, fun _ => trivial, (fun h => by omega), hALe, hBLe, fun _ => trivial⟩
          intro ⟨_, _, _, hSlot⟩
          rcases hSlot with ⟨hAI, hAS, _⟩ | ⟨hBI, hBS, _⟩
          · simp [hAI, hAS] at hA
          · simp [hBI, hBS] at hB
        · simp only [Bool.false_and, Bool.false_eq_true, ↓reduceIte]
          have hB' : s.slotBIntact = true ∧ s.slotBSeal = s.liveSeal := by
            simpa [Bool.and_eq_true, beq_iff_eq] using hB
          refine ⟨fun _ => Or.inr ⟨trivial, hB'.1, hB'.2, trivial⟩, (fun h => by cases h),
            hCorr, hStale, hUnread, ?_, Nat.zero_le 3, fun _ => trivial,
            (fun h => by omega), hALe, hBLe, fun _ => trivial⟩
          intro ⟨_, _, _, hSlot⟩
          rcases hSlot with ⟨hAI, hAS, _⟩ | ⟨_, _, hEqB⟩
          · simp [hAI, hAS] at hA
          · omega
        · simp only [Bool.and_false, Bool.false_eq_true, ↓reduceIte]
          have hA' : s.slotAIntact = true ∧ s.slotASeal = s.liveSeal := by
            simpa [Bool.and_eq_true, beq_iff_eq] using hA
          refine ⟨fun _ => Or.inl ⟨trivial, hA'.1, hA'.2, trivial⟩, (fun h => by cases h),
            hCorr, hStale, hUnread, ?_, Nat.zero_le 3, fun _ => trivial,
            (fun h => by omega), hALe, hBLe, fun _ => trivial⟩
          intro ⟨_, _, _, hSlot⟩
          rcases hSlot with ⟨_, _, hEqA⟩ | ⟨hBI, hBS, _⟩
          · omega
          · simp [hBI, hBS] at hB
        · simp only [Bool.and_self, ↓reduceIte]
          have hA' : s.slotAIntact = true ∧ s.slotASeal = s.liveSeal := by
            simpa [Bool.and_eq_true, beq_iff_eq] using hA
          have hB' : s.slotBIntact = true ∧ s.slotBSeal = s.liveSeal := by
            simpa [Bool.and_eq_true, beq_iff_eq] using hB
          by_cases hGe : s.slotAGen ≥ s.slotBGen
          · simp only [hGe, ↓reduceIte]
            refine ⟨fun _ => Or.inl ⟨trivial, hA'.1, hA'.2, trivial⟩, (fun h => by cases h),
              hCorr, hStale, hUnread, ?_, Nat.zero_le 3, fun _ => trivial,
              (fun h => by omega), hALe, hBLe, fun _ => trivial⟩
            intro ⟨_, _, _, hSlot⟩
            rcases hSlot with ⟨_, _, hEqA⟩ | ⟨_, _, hEqB⟩ <;> omega
          · simp only [hGe, ↓reduceIte]
            refine ⟨fun _ => Or.inr ⟨trivial, hB'.1, hB'.2, trivial⟩, (fun h => by cases h),
              hCorr, hStale, hUnread, ?_, Nat.zero_le 3, fun _ => trivial,
              (fun h => by omega), hALe, hBLe, fun _ => trivial⟩
            intro ⟨_, _, _, hSlot⟩
            rcases hSlot with ⟨_, _, hEqA⟩ | ⟨_, _, hEqB⟩ <;> omega
    | foregroundReadL0 =>
        exact ⟨hTrust, hBar, hCorr, hStale, hUnread, hMono,
          hStageLe, hOffIdle, hFresh, hALe, hBLe, hOnReady⟩

theorem emmuZeroCopyPersistence_unbounded_trace_sound
    {s0 s1 : EmmuPersistenceState} {tr : List EmmuPersistenceEffect}
    (hInit : emmuZeroCopyPersistenceProtocol.inv s0)
    (hTr : AuthorizedTrace emmuZeroCopyPersistenceProtocol.toEffectSystem s0 tr s1) :
    emmuPersistenceInv s1 :=
  emmuZeroCopyPersistenceProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "runtimeOnline", "slabReady", "liveSeal", "activeGen", "activeEntryCount",
    "writeStage", "stagingGen", "stagingSeal", "stagingEntries",
    "slotAGen", "slotAIntact", "slotASeal", "slotAEntries",
    "slotBGen", "slotBIntact", "slotBSeal", "slotBEntries",
    "lastCommittedDurableGen", "corruptedAdmittedCount",
    "staleSealAdmittedCount", "unreadyReadViolations", "bitRotInjected" ]

private def faultHydrateCorruptedSlot : QntAction :=
  { name := "faultHydrateCorruptedSlot"
    guards := [.not (v "slotAIntact"), .gt (v "slotAGen") (.int 0)]
    updates :=
      [ ("runtimeOnline", .bool true),
        ("slabReady", .bool true),
        ("activeGen", v "slotAGen"),
        ("activeEntryCount", v "slotAEntries") ]
    includeInStep := false }

private def faultHydrateStaleSeal : QntAction :=
  { name := "faultHydrateStaleSeal"
    guards := [.ne (v "slotBSeal") (v "liveSeal"), .gt (v "slotBGen") (.int 0)]
    updates :=
      [ ("runtimeOnline", .bool true),
        ("slabReady", .bool true),
        ("activeGen", v "slotBGen"),
        ("activeEntryCount", v "slotBEntries") ]
    includeInStep := false }

private def faultOfflineSlabReadyLeak : QntAction :=
  { name := "faultOfflineSlabReadyLeak"
    guards := [.not (v "runtimeOnline")]
    updates := [("slabReady", .bool true)]
    includeInStep := false }

private def faultRollbackBelowDurableGen : QntAction :=
  { name := "faultRollbackBelowDurableGen"
    guards := [.gt (v "lastCommittedDurableGen") (.int 1)]
    updates := [("activeGen", .int 1), ("activeEntryCount", v "slotBEntries")]
    includeInStep := false }

private def faultStaleStagingGenCollision : QntAction :=
  { name := "faultStaleStagingGenCollision"
    guards := [.gt (v "slotBGen") (.int 0)]
    updates := [("writeStage", .int 1), ("stagingGen", v "slotBGen")]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultHydrateCorruptedSlot,
          faultHydrateStaleSeal,
          faultOfflineSlabReadyLeak,
          faultRollbackBelowDurableGen,
          faultStaleStagingGenCollision ],
      QntSpec.addRuns
        [ { name := "emmuPersistenceFullCrashBitRotSealRecoveryTest"
            steps :=
              [ .call "stageWriteSlab" [.int 16],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "stageWriteSlab" [.int 32],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "crashProcess" [],
                .call "injectBitRotOnLatestSlot" [],
                .call "bootAndRecover" [],
                .call "foregroundReadL0" [],
                .call "crashProcess" [],
                .call "changeWorldSealOffline" [.int 2],
                .call "bootAndRecover" [],
                .expect (.conj
                  [ v "invAllSafety",
                    .eq (v "activeGen") (.int 0),
                    .eq (v "activeEntryCount") (.int 0),
                    v "slabReady" ]) ] },
          { name := "faultHydrateCorruptedSlotRefutedTest"
            steps :=
              [ .call "stageWriteSlab" [.int 16],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "stageWriteSlab" [.int 32],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "crashProcess" [],
                .call "injectBitRotOnLatestSlot" [],
                .call "faultHydrateCorruptedSlot" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "faultHydrateStaleSealRefutedTest"
            steps :=
              [ .call "stageWriteSlab" [.int 16],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "crashProcess" [],
                .call "changeWorldSealOffline" [.int 2],
                .call "faultHydrateStaleSeal" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "faultOfflineSlabReadyLeakRefutedTest"
            steps :=
              [ .call "crashProcess" [],
                .call "faultOfflineSlabReadyLeak" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "faultRollbackBelowDurableGenRefutedTest"
            steps :=
              [ .call "stageWriteSlab" [.int 16],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "stageWriteSlab" [.int 32],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "faultRollbackBelowDurableGen" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "faultStaleStagingGenCollisionRefutedTest"
            steps :=
              [ .call "stageWriteSlab" [.int 16],
                .call "fsyncSlab" [],
                .call "fsyncManifestTmp" [],
                .call "commitSuperblockAtomic" [],
                .call "faultStaleStagingGenCollision" [],
                .expect (.not (v "invAllSafety")) ] } ] ]
    (QntSpec.inheritFromFile
      "emmu_zero_copy_persistence_recovery_adversarial"
      "./emmu_zero_copy_persistence_recovery_spec"
      "emmu_zero_copy_persistence_recovery_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/emmu_zero_copy_persistence_recovery_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/EmmuZeroCopyPersistenceRecoverySpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for EMMU Zero-Copy Persistence Recovery."
  positive := adversarialSpec

end Kontinuum.QuintProjection.EmmuZeroCopyPersistenceRecovery

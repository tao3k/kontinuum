import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for Turn-Quiescent
Live Config Evolution, Shadow-Trial Verification Gate, Multi-Wave `<think>`
Preservation, and GDN Soft-Limit Watermark Pinning
(`dev/proofs/quint/turn_quiescent_config_shadow_evolution_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `turnQuiescentConfig_unbounded_trace_sound` proves for arbitrary
   `origWeightHandle`, arbitrary `physSlotCap ≥ 1`, and arbitrary finite traces
   of unbounded generations, waves, and shadow trials that:
   - cold weight handle stays immutable (`weightHandle = origWeightHandle`),
   - live generation is strictly positive and pending generation stays strictly
     ahead (`liveGen ≥ 1` and `hasPending → pendingGen > liveGen`),
   - active turns synchronize `turnActive ↔ pinnedWaves > 0` and keep
     `pinnedTurnGen = liveGen` with zero mid-turn tears,
   - quiescence guarantees `pinnedWaves = 0 ∧ ¬thinkOpen ∧ ¬hasPending`,
   - GDN soft watermark stays bounded (`1 ≤ softSlotLimit ≤ physSlotCap`), and
   - all 6 transition fault detectors remain strictly `false`.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `turn_quiescent_config_shadow_evolution_spec.qnt` directly
   by path with automatic framing over all 31 state variables and injects all 6
   surgical fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.TurnQuiescentConfigShadow

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure TurnQuiescentConfigState where
  origWeightHandle : Nat
  physSlotCap : Nat
  weightHandle : Nat
  liveGen : Nat
  softSlotLimit : Nat
  pinnedWaves : Nat
  turnActive : Bool
  thinkOpen : Bool
  pinnedTurnGen : Nat
  hasPending : Bool
  pendingGen : Nat
  pendingGdnTarget : Nat
  pendingFromOperator : Bool
  shadowActive : Bool
  shadowBaseGen : Nat
  shadowVerified : Bool
  shadowJitterPct : Nat
  shadowParetoGain : Bool
  operatorPendingClobbered : Bool
  unsafeShadowPromoted : Bool
  midTurnRollbackOccurred : Bool
  multiWaveThinkPrematurelyClosed : Bool
  pinnedSlotOrphaned : Bool
  invalidGdnAllocOccurred : Bool

inductive TurnQuiescentConfigEffect where
  | openTurn
  | closeThink
  | closeTurnWave
  | operatorHotReload (targetLimit : Nat)
  | beginShadowTrial (verified : Bool) (jitterPct : Nat) (paretoGain : Bool)
  | finalizeShadowTrial (candLimit : Nat)
  | rollbackQuiescent

def effectiveGen (s : TurnQuiescentConfigState) : Nat :=
  if s.hasPending then s.pendingGen else s.liveGen

def turnConfigInv (s : TurnQuiescentConfigState) : Prop :=
  s.physSlotCap ≥ 1 ∧
  s.weightHandle = s.origWeightHandle ∧
  s.liveGen ≥ 1 ∧
  (s.hasPending = true → s.pendingGen > s.liveGen ∧ 1 ≤ s.pendingGdnTarget ∧ s.pendingGdnTarget ≤ s.physSlotCap) ∧
  (s.turnActive = true ↔ s.pinnedWaves > 0) ∧
  (s.turnActive = true → s.pinnedTurnGen = s.liveGen) ∧
  (s.turnActive = false → s.pinnedWaves = 0 ∧ s.thinkOpen = false ∧ s.hasPending = false) ∧
  1 ≤ s.softSlotLimit ∧ s.softSlotLimit ≤ s.physSlotCap ∧
  s.operatorPendingClobbered = false ∧
  s.unsafeShadowPromoted = false ∧
  s.midTurnRollbackOccurred = false ∧
  s.multiWaveThinkPrematurelyClosed = false ∧
  s.pinnedSlotOrphaned = false ∧
  s.invalidGdnAllocOccurred = false

def turnConfigAuth (s : TurnQuiescentConfigState) : TurnQuiescentConfigEffect → Prop
  | .openTurn => True
  | .closeThink => s.turnActive = true ∧ s.thinkOpen = true
  | .closeTurnWave => s.turnActive = true ∧ s.pinnedWaves > 0
  | .operatorHotReload targetLimit => 1 ≤ targetLimit ∧ targetLimit ≤ s.physSlotCap
  | .beginShadowTrial _ _ _ => s.shadowActive = false
  | .finalizeShadowTrial candLimit =>
      s.shadowActive = true ∧ 1 ≤ candLimit ∧ candLimit ≤ s.physSlotCap
  | .rollbackQuiescent => s.turnActive = false ∧ s.pinnedWaves = 0 ∧ s.hasPending = false

def turnConfigNext (s : TurnQuiescentConfigState) :
    TurnQuiescentConfigEffect → TurnQuiescentConfigState
  | .openTurn =>
      if s.pinnedWaves = 0 then
        { s with
            turnActive := true
            thinkOpen := true
            pinnedWaves := 1
            pinnedTurnGen := s.liveGen }
      else
        { s with pinnedWaves := s.pinnedWaves + 1 }
  | .closeThink =>
      { s with thinkOpen := false }
  | .closeTurnWave =>
      if s.pinnedWaves > 1 then
        { s with pinnedWaves := s.pinnedWaves - 1 }
      else if s.hasPending then
        { s with
            turnActive := false
            thinkOpen := false
            pinnedWaves := 0
            liveGen := s.pendingGen
            softSlotLimit := s.pendingGdnTarget
            hasPending := false
            pendingFromOperator := false }
      else
        { s with
            turnActive := false
            thinkOpen := false
            pinnedWaves := 0 }
  | .operatorHotReload targetLimit =>
      if s.turnActive then
        { s with
            hasPending := true
            pendingGen := effectiveGen s + 1
            pendingGdnTarget := targetLimit
            pendingFromOperator := true }
      else
        { s with
            liveGen := s.liveGen + 1
            softSlotLimit := targetLimit }
  | .beginShadowTrial verified jitterPct paretoGain =>
      { s with
          shadowActive := true
          shadowBaseGen := effectiveGen s
          shadowVerified := verified
          shadowJitterPct := jitterPct
          shadowParetoGain := paretoGain }
  | .finalizeShadowTrial candLimit =>
      let admissible :=
        s.shadowVerified && decide (s.shadowJitterPct ≤ 15) &&
        s.shadowParetoGain && decide (s.shadowBaseGen = effectiveGen s)
      if !admissible then
        { s with shadowActive := false }
      else if s.turnActive then
        if s.hasPending && s.pendingFromOperator then
          { s with shadowActive := false }
        else
          { s with
              shadowActive := false
              hasPending := true
              pendingGen := effectiveGen s + 1
              pendingGdnTarget := candLimit
              pendingFromOperator := false }
      else
        { s with
            shadowActive := false
            liveGen := s.liveGen + 1
            softSlotLimit := candLimit }
  | .rollbackQuiescent =>
      { s with liveGen := s.liveGen + 1 }

@[instance_reducible] def turnQuiescentConfigProtocol :
    Protocol TurnQuiescentConfigState TurnQuiescentConfigEffect where
  inv := turnConfigInv
  authorized := turnConfigAuth
  transition s e s' := s' = turnConfigNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hCap, hWt, hGen, hPend, hWaveIff, hPinGen, hQuiet, hSoftLo, hSoftHi,
      hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
    cases e with
    | openTurn =>
        dsimp only [turnConfigNext, turnConfigInv]
        by_cases h0 : s.pinnedWaves = 0
        · simp only [h0, ↓reduceIte]
          exact ⟨hCap, hWt, hGen, hPend, by simp, fun _ => trivial, by simp,
            hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
        · simp only [h0, ↓reduceIte]
          have hPos : s.pinnedWaves > 0 := by omega
          have hAct : s.turnActive = true := hWaveIff.mpr hPos
          refine ⟨hCap, hWt, hGen, hPend, ?_, hPinGen, ?_,
            hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
          · constructor
            · intro _; omega
            · intro _; exact hAct
          · intro hF; rw [hAct] at hF; cases hF
    | closeThink =>
        dsimp only [turnConfigNext, turnConfigInv]
        rcases hAuth with ⟨hAct, _⟩
        refine ⟨hCap, hWt, hGen, hPend, hWaveIff, hPinGen, ?_,
          hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
        intro hF; rw [hAct] at hF; cases hF
    | closeTurnWave =>
        dsimp only [turnConfigNext, turnConfigInv]
        rcases hAuth with ⟨hAct, hPos⟩
        by_cases hGt1 : s.pinnedWaves > 1
        · simp only [hGt1, ↓reduceIte]
          refine ⟨hCap, hWt, hGen, hPend, ?_, hPinGen, ?_,
            hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
          · constructor
            · intro _; omega
            · intro _; exact hAct
          · intro hF; rw [hAct] at hF; cases hF
        · simp only [hGt1, ↓reduceIte]
          cases hP : s.hasPending
          · simp only [Bool.false_eq_true, ↓reduceIte]
            exact ⟨hCap, hWt, hGen, by simp, by simp, by simp, by simp,
              hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
          · simp only [↓reduceIte, Bool.false_eq_true]
            rcases hPend hP with ⟨hPGen, hPLo, hPHi⟩
            exact ⟨hCap, hWt, by omega, by simp, by simp, by simp, by simp,
              hPLo, hPHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
    | operatorHotReload targetLimit =>
        dsimp only [turnConfigNext, turnConfigInv, effectiveGen]
        rcases hAuth with ⟨hLo, hHi⟩
        cases hAct : s.turnActive
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have ⟨hW0, hTh0, hP0⟩ := hQuiet hAct
          exact ⟨hCap, hWt, by omega, by simp [hP0], by simp [hW0], by simp,
            fun _ => ⟨hW0, hTh0, hP0⟩, hLo, hHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
        · simp only [↓reduceIte]
          have hNewPend : (if s.hasPending = true then s.pendingGen else s.liveGen) + 1 > s.liveGen := by
            cases hP : s.hasPending
            · simp
            · simp only [↓reduceIte]
              have := (hPend hP).1
              omega
          refine ⟨hCap, hWt, hGen, ?_, ?_, ?_, ?_,
            hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
          · intro _; exact ⟨hNewPend, hLo, hHi⟩
          · simpa [hAct] using hWaveIff
          · intro _; exact hPinGen hAct
          · intro hF; cases hF
    | beginShadowTrial verified jitterPct paretoGain =>
        dsimp only [turnConfigNext, turnConfigInv]
        exact ⟨hCap, hWt, hGen, hPend, hWaveIff, hPinGen, hQuiet,
          hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
    | finalizeShadowTrial candLimit =>
        dsimp only [turnConfigNext, turnConfigInv]
        rcases hAuth with ⟨_, hLo, hHi⟩
        cases hAdm : (s.shadowVerified && decide (s.shadowJitterPct ≤ 15) &&
            s.shadowParetoGain && decide (s.shadowBaseGen = effectiveGen s))
        · simp only [Bool.not_false, ↓reduceIte]
          exact ⟨hCap, hWt, hGen, hPend, hWaveIff, hPinGen, hQuiet,
            hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
        · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
          cases hAct : s.turnActive
          · simp only [Bool.false_eq_true, ↓reduceIte]
            have ⟨hW0, hTh0, hP0⟩ := hQuiet hAct
            exact ⟨hCap, hWt, by omega, by simp [hP0], by simp [hW0], by simp,
              fun _ => ⟨hW0, hTh0, hP0⟩, hLo, hHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
          · simp only [↓reduceIte]
            cases hOp : (s.hasPending && s.pendingFromOperator)
            · simp only [Bool.false_eq_true, ↓reduceIte]
              have hNewPend : effectiveGen s + 1 > s.liveGen := by
                dsimp only [effectiveGen]
                cases hP : s.hasPending
                · simp
                · simp only [↓reduceIte]
                  have := (hPend hP).1
                  omega
              refine ⟨hCap, hWt, hGen, ?_, ?_, ?_, ?_,
                hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
              · intro _; exact ⟨hNewPend, hLo, hHi⟩
              · simpa [hAct] using hWaveIff
              · intro _; exact hPinGen hAct
              · intro hF; cases hF
            · simp only [↓reduceIte]
              exact ⟨hCap, hWt, hGen, hPend, by simpa [hAct] using hWaveIff,
                fun _ => hPinGen hAct, (by intro hF; cases hF),
                hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩
    | rollbackQuiescent =>
        dsimp only [turnConfigNext, turnConfigInv]
        rcases hAuth with ⟨hActF, hW0, hP0⟩
        have ⟨_, hTh0, _⟩ := hQuiet hActF
        exact ⟨hCap, hWt, by omega, by simp [hP0], by simp [hActF, hW0], by simp [hActF],
          fun _ => ⟨hW0, hTh0, hP0⟩, hSoftLo, hSoftHi, hClob, hUnsafe, hRoll, hThink, hOrph, hAlloc⟩

theorem turnQuiescentConfig_unbounded_trace_sound
    {s0 s1 : TurnQuiescentConfigState} {tr : List TurnQuiescentConfigEffect}
    (hInit : turnQuiescentConfigProtocol.inv s0)
    (hTr : AuthorizedTrace turnQuiescentConfigProtocol.toEffectSystem s0 tr s1) :
    turnConfigInv s1 :=
  turnQuiescentConfigProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "liveGen", "liveEnableThinking", "liveProjMode", "softSlotLimit", "weightHandle",
    "history", "shadowActive", "shadowBaseGen", "shadowVerified", "shadowJitterPct",
    "shadowParetoGain", "pinnedSlots", "pinnedWaves", "turnActive", "thinkOpen",
    "stagedTools", "pinnedTurnGen", "pinnedTurnThinking", "pinnedTurnProjMode",
    "hasPending", "pendingGen", "pendingEnableThinking", "pendingProjMode",
    "pendingGdnTarget", "pendingFromOperator", "operatorPendingClobbered",
    "unsafeShadowPromoted", "midTurnRollbackOccurred", "multiWaveThinkPrematurelyClosed",
    "pinnedSlotOrphaned", "invalidGdnAllocOccurred" ]

private def faultMidTurnLiveGenTear : QntAction :=
  { name := "faultMidTurnLiveGenTear"
    guards := [v "turnActive"]
    updates := [("liveGen", .add (v "liveGen") (.int 1))]
    includeInStep := false }

private def faultOperatorPendingClobber : QntAction :=
  { name := "faultOperatorPendingClobber"
    guards := [v "hasPending", v "pendingFromOperator"]
    updates := [("operatorPendingClobbered", .bool true)]
    includeInStep := false }

private def faultUnsafeShadowPromote : QntAction :=
  { name := "faultUnsafeShadowPromote"
    guards := [v "shadowActive"]
    updates := [("unsafeShadowPromoted", .bool true)]
    includeInStep := false }

private def faultMidTurnRollback : QntAction :=
  { name := "faultMidTurnRollback"
    guards := [v "turnActive"]
    updates := [("midTurnRollbackOccurred", .bool true)]
    includeInStep := false }

private def faultPrematureThinkClose : QntAction :=
  { name := "faultPrematureThinkClose"
    guards := [QntExpr.gt (v "pinnedWaves") (.int 1)]
    updates :=
      [ ("thinkOpen", .bool false),
        ("multiWaveThinkPrematurelyClosed", .bool true) ]
    includeInStep := false }

private def faultWatermarkExceedsCap : QntAction :=
  { name := "faultWatermarkExceedsCap"
    guards := []
    updates := [("softSlotLimit", .add (v "PHYS_SLOT_CAP") (.int 1))]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultMidTurnLiveGenTear,
          faultOperatorPendingClobber,
          faultUnsafeShadowPromote,
          faultMidTurnRollback,
          faultPrematureThinkClose,
          faultWatermarkExceedsCap ],
      QntSpec.addRuns
        [ { name := "turnQuiescentMultiWaveLifecycleTest"
            steps :=
              [ .call "openTurn" [],
                .call "openTurn" [],
                .call "stageTool" [.int 1],
                .call "beginShadowTrial" [.bool true, .int 5, .bool true],
                .call "operatorHotReload" [.bool false, .int 2, .int 4],
                .call "finalizeShadowTrial" [.bool true, .int 3, .int 2],
                .call "closeTurnWave" [],
                .call "closeThink" [],
                .call "closeTurnWave" [],
                .call "rollbackQuiescent" [],
                .expect (.conj
                  [ v "invAll",
                    .eq (v "liveGen") (.int 3),
                    .not (v "turnActive"),
                    .not (v "hasPending") ]) ] },
          { name := "faultMidTurnLiveGenTearRefutedTest"
            steps :=
              [ .call "openTurn" [],
                .call "faultMidTurnLiveGenTear" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultOperatorPendingClobberRefutedTest"
            steps :=
              [ .call "openTurn" [],
                .call "operatorHotReload" [.bool false, .int 2, .int 4],
                .call "faultOperatorPendingClobber" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultUnsafeShadowPromoteRefutedTest"
            steps :=
              [ .call "beginShadowTrial" [.bool true, .int 24, .bool true],
                .call "faultUnsafeShadowPromote" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultMidTurnRollbackRefutedTest"
            steps :=
              [ .call "openTurn" [],
                .call "faultMidTurnRollback" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultPrematureThinkCloseRefutedTest"
            steps :=
              [ .call "openTurn" [],
                .call "openTurn" [],
                .call "faultPrematureThinkClose" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultWatermarkExceedsCapRefutedTest"
            steps :=
              [ .call "faultWatermarkExceedsCap" [],
                .expect (.not (v "invAll")) ] } ] ]
    (QntSpec.inheritFromFile
      "turn_quiescent_config_shadow_evolution_adversarial"
      "./turn_quiescent_config_shadow_evolution_spec"
      "turn_quiescent_config_shadow_evolution_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/turn_quiescent_config_shadow_evolution_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/TurnQuiescentConfigShadowSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Turn-Quiescent Config Evolution."
  positive := adversarialSpec

end Kontinuum.QuintProjection.TurnQuiescentConfigShadow

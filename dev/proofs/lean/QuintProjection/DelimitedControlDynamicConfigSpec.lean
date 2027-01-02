import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for Delimited-Control
Dynamic Configuration & Admission Convergence
(`dev/proofs/quint/delimited_control_dynamic_config_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `delimitedControlDynamicConfig_unbounded_trace_sound` proves across arbitrary
   `Nat` snapshot generations, HTTP reader actors, and saved-token counts that:
   - the published and previous catalog snapshots always reside in committed
     history with `gen ≥ 1`,
   - every HTTP reader observes an exact committed snapshot and resolves a model
     inside that snapshot's active catalog (zero torn reads),
   - big-MoE admission enforces strict mutual exclusion (`inFlight ≤ 1`,
     `maxInFlight ≤ 1`, `mutexOwner = 0 ↔ inFlight = 0`, zero leaked admission
     locks on normal exit, exception, or SRFI-226 escape unwind), and
   - wait-free atomic disconnect telemetry matches expected abort and saved-token
     totals exactly (`disconnectAborts = expectedDisconnects`,
     `tokensSaved = expectedTokensSaved`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `delimited_control_dynamic_config_spec.qnt` directly by
   path with automatic framing over all 18 state variables and injects 5 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.DelimitedControlDynamicConfig

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure DelimitedConfigState where
  publishedGen : Nat
  previousGen : Nat
  committedHistory : Nat → Bool
  readerObsGen : Nat → Nat
  readerModelValid : Nat → Bool
  mutexOwner : Nat
  inFlight : Nat
  maxInFlight : Nat
  disconnectAborts : Nat
  expectedDisconnects : Nat
  tokensSaved : Nat
  expectedTokensSaved : Nat
  hibernated : Bool
  gatewayRunning : Bool

inductive DelimitedConfigEffect where
  | adminUnauthorized
  | adminCommitReload
  | adminRollback
  | readerAcquire (aid : Nat)
  | admissionEnter (aid : Nat)
  | admissionExitOrEscape (aid : Nat)
  | admissionDisconnectAbort (aid : Nat) (savedToks : Nat)
  | toggleHibernate
  | toggleGatewayRun

def delimitedConfigInv (s : DelimitedConfigState) : Prop :=
  s.publishedGen ≥ 1 ∧
  s.committedHistory s.publishedGen = true ∧
  s.previousGen ≥ 1 ∧
  s.committedHistory s.previousGen = true ∧
  (∀ a, s.readerObsGen a ≥ 1 ∧ s.committedHistory (s.readerObsGen a) = true ∧
        s.readerModelValid a = true) ∧
  s.inFlight ≤ 1 ∧
  s.maxInFlight ≤ 1 ∧
  s.inFlight ≤ s.maxInFlight ∧
  (s.mutexOwner = 0 → s.inFlight = 0) ∧
  (s.mutexOwner ≠ 0 → s.inFlight = 1) ∧
  s.disconnectAborts = s.expectedDisconnects ∧
  s.tokensSaved = s.expectedTokensSaved

def delimitedConfigAuth (s : DelimitedConfigState) : DelimitedConfigEffect → Prop
  | .adminUnauthorized => True
  | .adminCommitReload => True
  | .adminRollback => s.publishedGen > 1
  | .readerAcquire _ => True
  | .admissionEnter aid => s.gatewayRunning = true ∧ s.mutexOwner = 0 ∧ aid > 0
  | .admissionExitOrEscape aid => s.mutexOwner = aid ∧ aid > 0
  | .admissionDisconnectAbort aid savedToks => s.mutexOwner = aid ∧ aid > 0 ∧ savedToks ≥ 1
  | .toggleHibernate => s.mutexOwner = 0
  | .toggleGatewayRun => True

def delimitedConfigNext (s : DelimitedConfigState) :
    DelimitedConfigEffect → DelimitedConfigState
  | .adminUnauthorized => s
  | .adminCommitReload =>
      let nextGen := s.publishedGen + 1
      { s with
          previousGen := s.publishedGen
          publishedGen := nextGen
          committedHistory := fun g => if g == nextGen then true else s.committedHistory g }
  | .adminRollback =>
      let nextGen := s.publishedGen + 1
      { s with
          previousGen := s.publishedGen
          publishedGen := nextGen
          committedHistory := fun g => if g == nextGen then true else s.committedHistory g }
  | .readerAcquire aid =>
      { s with
          readerObsGen := fun a => if a == aid then s.publishedGen else s.readerObsGen a
          readerModelValid := fun a => if a == aid then true else s.readerModelValid a }
  | .admissionEnter aid =>
      let nextIn := s.inFlight + 1
      { s with
          mutexOwner := aid
          inFlight := nextIn
          maxInFlight := max s.maxInFlight nextIn }
  | .admissionExitOrEscape _ =>
      { s with
          mutexOwner := 0
          inFlight := s.inFlight - 1 }
  | .admissionDisconnectAbort _ savedToks =>
      { s with
          mutexOwner := 0
          inFlight := s.inFlight - 1
          disconnectAborts := s.disconnectAborts + 1
          expectedDisconnects := s.expectedDisconnects + 1
          tokensSaved := s.tokensSaved + savedToks
          expectedTokensSaved := s.expectedTokensSaved + savedToks }
  | .toggleHibernate =>
      { s with hibernated := !s.hibernated }
  | .toggleGatewayRun =>
      { s with gatewayRunning := !s.gatewayRunning }

def delimitedConfigInitState : DelimitedConfigState where
  publishedGen := 1
  previousGen := 1
  committedHistory := fun g => g == 1
  readerObsGen := fun _ => 1
  readerModelValid := fun _ => true
  mutexOwner := 0
  inFlight := 0
  maxInFlight := 0
  disconnectAborts := 0
  expectedDisconnects := 0
  tokensSaved := 0
  expectedTokensSaved := 0
  hibernated := false
  gatewayRunning := true

theorem delimitedConfigInit_valid : delimitedConfigInv delimitedConfigInitState := by
  refine ⟨Nat.le_refl 1, rfl, Nat.le_refl 1, rfl, fun _ => ⟨Nat.le_refl 1, rfl, rfl⟩,
    Nat.zero_le 1, Nat.zero_le 1, Nat.le_refl 0, fun _ => rfl,
    fun h => False.elim (h rfl), rfl, rfl⟩

@[instance_reducible]
def delimitedControlDynamicConfigProtocol :
    Protocol DelimitedConfigState DelimitedConfigEffect where
  inv := delimitedConfigInv
  authorized := delimitedConfigAuth
  transition := fun s e s' => s' = delimitedConfigNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
      hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩
    cases e with
    | adminUnauthorized =>
        exact ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
          hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩
    | adminCommitReload =>
        dsimp only [delimitedConfigNext, delimitedConfigInv]
        refine ⟨by omega, by simp, hPubGe, ?_, fun a => ?_,
          hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩
        · by_cases hEq : s.publishedGen == s.publishedGen + 1
          · simp [hEq]
          · simp [hEq, hPubHist]
        · rcases hReaders a with ⟨hGe, hHist, hVal⟩
          refine ⟨hGe, ?_, hVal⟩
          by_cases hEq : s.readerObsGen a == s.publishedGen + 1
          · simp [hEq]
          · simp [hEq, hHist]
    | adminRollback =>
        dsimp only [delimitedConfigNext, delimitedConfigInv]
        refine ⟨by omega, by simp, hPubGe, ?_, fun a => ?_,
          hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩
        · by_cases hEq : s.publishedGen == s.publishedGen + 1
          · simp [hEq]
          · simp [hEq, hPubHist]
        · rcases hReaders a with ⟨hGe, hHist, hVal⟩
          refine ⟨hGe, ?_, hVal⟩
          by_cases hEq : s.readerObsGen a == s.publishedGen + 1
          · simp [hEq]
          · simp [hEq, hHist]
    | readerAcquire aid =>
        dsimp only [delimitedConfigNext, delimitedConfigInv]
        refine ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, fun a => ?_,
          hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩
        by_cases hEq : a == aid
        · simp [hEq, hPubGe, hPubHist]
        · simp [hEq, hReaders a]
    | admissionEnter aid =>
        dsimp only [delimitedConfigNext, delimitedConfigInv]
        rcases hAuth with ⟨_, hM0, hAidPos⟩
        have hIn0 : s.inFlight = 0 := hOwn0 hM0
        refine ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
          (by omega), (by omega), (by omega),
          (fun h => by omega), (fun _ => by omega), hAborts, hToks⟩
    | admissionExitOrEscape aid =>
        dsimp only [delimitedConfigNext, delimitedConfigInv]
        rcases hAuth with ⟨hOwn, hAidPos⟩
        have hIn1 : s.inFlight = 1 := hOwnNz (by omega)
        refine ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
          (by omega), hMaxLe, (by omega),
          (fun _ => by omega), fun h => False.elim (h rfl), hAborts, hToks⟩
    | admissionDisconnectAbort aid savedToks =>
        dsimp only [delimitedConfigNext, delimitedConfigInv]
        rcases hAuth with ⟨hOwn, hAidPos, _⟩
        have hIn1 : s.inFlight = 1 := hOwnNz (by omega)
        refine ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
          (by omega), hMaxLe, (by omega),
          (fun _ => by omega), fun h => False.elim (h rfl),
          (by omega), (by omega)⟩
    | toggleHibernate =>
        exact ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
          hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩
    | toggleGatewayRun =>
        exact ⟨hPubGe, hPubHist, hPrevGe, hPrevHist, hReaders,
          hInLe, hMaxLe, hInMax, hOwn0, hOwnNz, hAborts, hToks⟩

theorem delimitedControlDynamicConfig_unbounded_trace_sound
    {s0 s1 : DelimitedConfigState} {tr : List DelimitedConfigEffect}
    (hInit : delimitedControlDynamicConfigProtocol.inv s0)
    (hTr : AuthorizedTrace delimitedControlDynamicConfigProtocol.toEffectSystem s0 tr s1) :
    delimitedConfigInv s1 :=
  delimitedControlDynamicConfigProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "publishedSnap", "previousSnap", "unauthorizedRejects", "committedHistory",
    "readerObsSnap", "readerActive", "readerResolvedModel", "mutexOwner",
    "actorPhase", "inFlight", "maxInFlight", "serializedCount",
    "disconnectAborts", "tokensSaved", "expectedDisconnects",
    "expectedTokensSaved", "hibernated", "gatewayRunning" ]

private def faultUncommittedPublishedGen : QntAction :=
  { name := "faultUncommittedPublishedGen"
    guards := []
    updates := [("publishedSnap", .recordWith (v "publishedSnap") [("gen", .int 99)])]
    includeInStep := false }

private def faultTornReaderResolvedModel : QntAction :=
  { name := "faultTornReaderResolvedModel"
    guards := []
    updates := [("readerResolvedModel", QntExpr.set (v "readerResolvedModel") (.int 1) (.int 99))]
    includeInStep := false }

private def faultAdmissionMutexDoubleEntry : QntAction :=
  { name := "faultAdmissionMutexDoubleEntry"
    guards := [.eq (v "mutexOwner") (.int 1)]
    updates :=
      [ ("inFlight", .int 2),
        ("maxInFlight", .int 2) ]
    includeInStep := false }

private def faultAdmissionEscapeLockLeak : QntAction :=
  { name := "faultAdmissionEscapeLockLeak"
    guards := [.eq (v "mutexOwner") (.int 1)]
    updates := [("inFlight", .int 0)]
    includeInStep := false }

private def faultLostDisconnectTelemetry : QntAction :=
  { name := "faultLostDisconnectTelemetry"
    guards := []
    updates := [("expectedTokensSaved", .add (v "expectedTokensSaved") (.int 8))]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultUncommittedPublishedGen,
          faultTornReaderResolvedModel,
          faultAdmissionMutexDoubleEntry,
          faultAdmissionEscapeLockLeak,
          faultLostDisconnectTelemetry ],
      QntSpec.addRuns
        [ { name := "delimitedControlFullLifecycleTest"
            steps :=
              [ .call "readerAcquireSnapshot" [.int 1, .int 99],
                .call "adminCommitCatalogReload" [.int 3, .setLit [.int 2, .int 3], .int 512],
                .call "readerAcquireSnapshot" [.int 2, .int 1],
                .call "adminUnauthorizedAttempt" [],
                .call "adminRollbackCatalog" [],
                .call "readerCompleteRequest" [.int 1],
                .call "readerCompleteRequest" [.int 2],
                .call "admissionEnter" [.int 1],
                .call "admissionStreamBegin" [.int 1],
                .call "admissionExitOrEscapeUnwind" [.int 1],
                .call "admissionEnter" [.int 2],
                .call "admissionStreamBegin" [.int 2],
                .call "admissionDisconnectAbort" [.int 2, .int 16],
                .expect (.conj
                  [ v "safetyInv",
                    .eq (.field (v "publishedSnap") "gen") (.int 3),
                    .eq (v "mutexOwner") (.int 0),
                    .eq (v "inFlight") (.int 0),
                    .eq (v "maxInFlight") (.int 1),
                    .eq (v "disconnectAborts") (.int 1),
                    .eq (v "tokensSaved") (.int 16) ]) ] },
          { name := "faultUncommittedPublishedGenRefutedTest"
            steps :=
              [ .call "faultUncommittedPublishedGen" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "faultTornReaderResolvedModelRefutedTest"
            steps :=
              [ .call "readerAcquireSnapshot" [.int 1, .int 1],
                .call "faultTornReaderResolvedModel" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "faultAdmissionMutexDoubleEntryRefutedTest"
            steps :=
              [ .call "admissionEnter" [.int 1],
                .call "faultAdmissionMutexDoubleEntry" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "faultAdmissionEscapeLockLeakRefutedTest"
            steps :=
              [ .call "admissionEnter" [.int 1],
                .call "faultAdmissionEscapeLockLeak" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "faultLostDisconnectTelemetryRefutedTest"
            steps :=
              [ .call "faultLostDisconnectTelemetry" [],
                .expect (.not (v "safetyInv")) ] } ] ]
    (QntSpec.inheritFromFile
      "delimited_control_dynamic_config_adversarial"
      "./delimited_control_dynamic_config_spec"
      "delimited_control_dynamic_config_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/delimited_control_dynamic_config_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/DelimitedControlDynamicConfigSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Delimited Control Dynamic Config."
  positive := adversarialSpec

end Kontinuum.QuintProjection.DelimitedControlDynamicConfig

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Showcase (`LeanPoo.Proof.Protocol` + `QntSpec.inheritFromFile`):
Unbounded Lean 4 safety proof and zero-rewrite POO red-team extension over the
existing unmodified `dev/proofs/quint/transactional-plan-rollback/srfi226_lockfree_oneshot_fanout.qnt`.

Demonstrates:
1. Unbounded Lean 4 `Protocol` trace soundness (`srfi226Oneshot_unbounded_trace_sound`)
   proving linearizable one-shot consumption (`cellState = 1 → invokeWins = 1`),
   monotonic promotion with zero resurrection (`promoteOkCount > 0 → cellState = 2`),
   zero-mutex operation, and SATB/capture-safe `%mc-return1` reclamation across
   arbitrary thread counts and finite traces.
2. Zero-rewrite `QntSpec.inheritFromFile`: inherits `srfi226_lockfree_oneshot_fanout.qnt`
   directly by path with automatic frame completion across all 13 inherited state
   variables, emitting `srfi226_lockfree_oneshot_fanout_adversarial.qnt` with both
   positive concurrency regressions and negative fault-injection refutations.
-/

namespace Kontinuum.QuintProjection.Srfi226OneshotRedTeam

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure OneshotState where
  cellState : Nat -- 0 = LIVE, 1 = CONSUMED, 2 = MULTISHOT
  invokeWins : Nat
  promoteOkCount : Nat
  promoteOnConsumedErr : Nat
  mutexAcquires : Nat
  pframeFrozen : Bool
  pframeEscapeKAlive : Bool
  capturedContRef : Bool
  denvMatches : Bool
  reclaimedWhileAliasedFault : Bool
  denvSkipFault : Bool
  clearedEscapeKOnFailFault : Bool
  consumedResurrectFault : Bool

inductive OneshotEffect where
  | invokeOneShot (tid : Nat)
  | promoteOneShot (tid : Nat)
  | captureDelimitedSafe (tid : Nat)
  | toggleDenv (tid : Nat)
  | mcReturn1Safe (tid : Nat) (reclaimOk : Bool)

def oneshotInv (s : OneshotState) : Prop :=
  s.cellState ≤ 2 ∧
  (s.cellState = 0 → s.invokeWins = 0 ∧ s.promoteOkCount = 0) ∧
  (s.cellState = 1 → s.invokeWins = 1) ∧
  s.consumedResurrectFault = false ∧
  (s.promoteOkCount > 0 → s.cellState = 2) ∧
  s.mutexAcquires = 0 ∧
  s.reclaimedWhileAliasedFault = false ∧
  s.denvSkipFault = false ∧
  s.clearedEscapeKOnFailFault = false ∧
  (s.capturedContRef = true → s.pframeFrozen = true)

def oneshotAuth (s : OneshotState) : OneshotEffect → Prop
  | .invokeOneShot _ => True
  | .promoteOneShot _ => True
  | .captureDelimitedSafe _ => s.pframeEscapeKAlive = true
  | .toggleDenv _ => True
  | .mcReturn1Safe _ _ => s.pframeEscapeKAlive = true

def oneshotNext (s : OneshotState) : OneshotEffect → OneshotState
  | .invokeOneShot _ =>
      if s.cellState = 0 then
        { s with cellState := 1, invokeWins := s.invokeWins + 1 }
      else if s.cellState = 2 then
        { s with cellState := 2, invokeWins := s.invokeWins + 1 }
      else
        { s with cellState := 1 }
  | .promoteOneShot _ =>
      if s.cellState = 0 then
        { s with cellState := 2, promoteOkCount := s.promoteOkCount + 1, pframeFrozen := true }
      else if s.cellState = 2 then
        { s with cellState := 2, promoteOkCount := s.promoteOkCount + 1, pframeFrozen := true }
      else
        { s with cellState := 1, promoteOnConsumedErr := s.promoteOnConsumedErr + 1 }
  | .captureDelimitedSafe _ =>
      { s with capturedContRef := true, pframeFrozen := true }
  | .toggleDenv _ =>
      { s with denvMatches := !s.denvMatches }
  | .mcReturn1Safe _ reclaimOk =>
      let tryReclaim := !s.pframeFrozen && s.denvMatches
      let didReclaim := tryReclaim && reclaimOk
      { s with
        pframeEscapeKAlive := !didReclaim
        reclaimedWhileAliasedFault := s.reclaimedWhileAliasedFault || (didReclaim && s.capturedContRef)
        denvSkipFault := s.denvSkipFault || (didReclaim && !s.denvMatches) }

@[instance_reducible] def oneshotProtocol : Protocol OneshotState OneshotEffect where
  inv := oneshotInv
  authorized := oneshotAuth
  transition := fun s e s' => s' = oneshotNext s e
  step_sound := by
    intro s e s' hInv _hAuth hTr
    subst hTr
    rcases hInv with ⟨hDom, hLive, hCons, hNoRes, hProm, hMux, hAlias, hDenv, hClr, hCap⟩
    cases e with
    | invokeOneShot _ =>
        dsimp [oneshotNext, oneshotInv]
        by_cases h0 : s.cellState = 0
        · simp [h0, hLive h0, hNoRes, hMux, hAlias, hDenv, hClr]
          exact hCap
        · by_cases h2 : s.cellState = 2
          · simp [h2, hNoRes, hMux, hAlias, hDenv, hClr]
            exact hCap
          · have h1 : s.cellState = 1 := by omega
            have hProm0 : s.promoteOkCount = 0 := by
              by_cases hp : s.promoteOkCount > 0
              · exact absurd (hProm hp) h2
              · omega
            simp [h0, h2, hCons h1, hProm0, hNoRes, hMux, hAlias, hDenv, hClr]
            exact hCap
    | promoteOneShot _ =>
        dsimp [oneshotNext, oneshotInv]
        by_cases h0 : s.cellState = 0
        · simp [h0, hNoRes, hMux, hAlias, hDenv, hClr]
        · by_cases h2 : s.cellState = 2
          · simp [h2, hNoRes, hMux, hAlias, hDenv, hClr]
          · have h1 : s.cellState = 1 := by omega
            have hProm0 : s.promoteOkCount = 0 := by
              by_cases hp : s.promoteOkCount > 0
              · exact absurd (hProm hp) h2
              · omega
            simp [h0, h2, hCons h1, hProm0, hNoRes, hMux, hAlias, hDenv, hClr]
            exact hCap
    | captureDelimitedSafe _ =>
        dsimp [oneshotNext, oneshotInv]
        refine ⟨hDom, hLive, hCons, hNoRes, hProm, hMux, hAlias, hDenv, hClr, ?_⟩
        intro _; rfl
    | toggleDenv _ =>
        dsimp [oneshotNext, oneshotInv]
        exact ⟨hDom, hLive, hCons, hNoRes, hProm, hMux, hAlias, hDenv, hClr, hCap⟩
    | mcReturn1Safe _ reclaimOk =>
        dsimp [oneshotNext, oneshotInv]
        refine ⟨hDom, hLive, hCons, hNoRes, hProm, hMux, ?_, ?_, hClr, hCap⟩
        · cases hFrz : s.pframeFrozen <;> cases hCapV : s.capturedContRef
          · simp [hAlias]
          · have := hCap hCapV; rw [hFrz] at this; cases this
          · simp [hAlias]
          · simp [hAlias]
        · cases hDm : s.denvMatches <;> simp [hDenv]

/-- Unbounded Lean 4 trace soundness theorem for SRFI-226 lock-free one-shot
continuations and SATB-safe `%mc-return1` reclamation (arbitrary threads & traces). -/
theorem srfi226Oneshot_unbounded_trace_sound
    {s0 s1 : OneshotState} {tr : List OneshotEffect}
    (hInit : oneshotProtocol.inv s0)
    (hTr : AuthorizedTrace oneshotProtocol.toEffectSystem s0 tr s1) :
    oneshotProtocol.inv s1 :=
  oneshotProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def inheritedVars : List String :=
  [ "cellState",
    "invokeWins",
    "promoteOkCount",
    "promoteOnConsumedErr",
    "mutexAcquires",
    "pframeFrozen",
    "pframeEscapeKAlive",
    "capturedContRef",
    "denvMatches",
    "reclaimedWhileAliasedFault",
    "denvSkipFault",
    "clearedEscapeKOnFailFault",
    "consumedResurrectFault" ]

private def adversarialActions : List QntAction :=
  [ { name := "bugResurrectConsumedPromote",
      guards := [QntExpr.eq (v "cellState") (v "STATE_CONSUMED")],
      updates :=
        [ ("cellState", v "STATE_MULTISHOT"),
          ("promoteOkCount", QntExpr.add (v "promoteOkCount") (.int 1)),
          ("consumedResurrectFault", .bool true) ],
      includeInStep := false },
    { name := "bugReclaimAliasedEscapeK",
      guards := [v "capturedContRef", v "pframeEscapeKAlive"],
      updates :=
        [ ("pframeEscapeKAlive", .bool false),
          ("reclaimedWhileAliasedFault", .bool true) ],
      includeInStep := false },
    { name := "bugReclaimWithMismatchedDenv",
      guards := [QntExpr.not (v "denvMatches"), v "pframeEscapeKAlive"],
      updates :=
        [ ("pframeEscapeKAlive", .bool false),
          ("denvSkipFault", .bool true) ],
      includeInStep := false } ]

private def adversarialRuns : List QntRun :=
  [ { name := "raceDoubleInvokeRefusedTest",
      steps :=
        [ .call "invokeOneShot" [.int 0],
          .call "invokeOneShot" [.int 1],
          .call "invokeOneShot" [.int 2],
          .expect (.conj
            [ v "allInvariants",
              QntExpr.eq (v "cellState") (v "STATE_CONSUMED"),
              QntExpr.eq (v "invokeWins") (.int 1),
              QntExpr.eq (v "mutexAcquires") (.int 0) ]) ] },
    { name := "promoteAfterConsumeRejectedTest",
      steps :=
        [ .call "invokeOneShot" [.int 0],
          .call "promoteOneShot" [.int 1],
          .expect (.conj
            [ v "allInvariants",
              QntExpr.eq (v "cellState") (v "STATE_CONSUMED"),
              QntExpr.eq (v "promoteOkCount") (.int 0),
              QntExpr.eq (v "promoteOnConsumedErr") (.int 1) ]) ] },
    { name := "promoteThenMultiInvokeFreezesReclaimTest",
      steps :=
        [ .call "promoteOneShot" [.int 0],
          .call "invokeOneShot" [.int 1],
          .call "invokeOneShot" [.int 2],
          .call "mcReturn1Safe" [.int 0, .bool true],
          .expect (.conj
            [ v "allInvariants",
              QntExpr.eq (v "cellState") (v "STATE_MULTISHOT"),
              QntExpr.eq (v "invokeWins") (.int 2),
              v "pframeFrozen",
              v "pframeEscapeKAlive" ]) ] },
    { name := "delimitedCaptureBlocksReclaimTest",
      steps :=
        [ .call "captureDelimitedSafe" [.int 0],
          .call "mcReturn1Safe" [.int 1, .bool true],
          .expect (.conj
            [ v "allInvariants",
              v "capturedContRef",
              v "pframeFrozen",
              v "pframeEscapeKAlive" ]) ] },
    { name := "denvMismatchAndSatbFallbackReclaimTest",
      steps :=
        [ .call "toggleDenv" [.int 0],
          .call "mcReturn1Safe" [.int 1, .bool true],
          .expect (.conj [v "allInvariants", v "pframeEscapeKAlive"]),
          .call "toggleDenv" [.int 0],
          .call "mcReturn1Safe" [.int 1, .bool false],
          .expect (.conj [v "allInvariants", v "pframeEscapeKAlive"]),
          .call "mcReturn1Safe" [.int 2, .bool true],
          .expect (.conj [v "allInvariants", QntExpr.not (v "pframeEscapeKAlive")]) ] },
    { name := "negResurrectConsumedCaughtTest",
      steps :=
        [ .call "invokeOneShot" [.int 0],
          .call "bugResurrectConsumedPromote" [],
          .expect (QntExpr.not (v "allInvariants")) ] },
    { name := "negReclaimAliasedCaughtTest",
      steps :=
        [ .call "captureDelimitedSafe" [.int 0],
          .call "bugReclaimAliasedEscapeK" [],
          .expect (QntExpr.not (v "allInvariants")) ] },
    { name := "negReclaimMismatchedDenvCaughtTest",
      steps :=
        [ .call "toggleDenv" [.int 0],
          .call "bugReclaimWithMismatchedDenv" [],
          .expect (QntExpr.not (v "allInvariants")) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions adversarialActions,
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.inheritFromFile
      "srfi226_lockfree_oneshot_fanout_adversarial"
      "./srfi226_lockfree_oneshot_fanout"
      "srfi226_lockfree_oneshot_fanout"
      inheritedVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/transactional-plan-rollback/srfi226_lockfree_oneshot_fanout_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/Srfi226OneshotRedTeamSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for SRFI-226 Lock-Free One-Shot."
  positive := adversarialSpec

end Kontinuum.QuintProjection.Srfi226OneshotRedTeam

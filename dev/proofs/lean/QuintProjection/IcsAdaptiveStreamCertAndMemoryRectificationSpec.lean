import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Adaptive Stream Certificate Governance,
Protected-Span Guards, Epistemic Temporal-Causality Memory Rectification
(Anti-Zombie Tombstones + Global Watermark), and Bidirectional MRR-Data/DuckDB
Tabular Sediment Exchange (`IcsAdaptiveStreamCertAndMemoryRectificationSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsAdaptiveStreamCertAndMemoryRectification

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure StreamCertAndRectTraceState where
  liveEpoch               : Nat
  turnClock               : Nat
  rectEpoch               : Nat
  maxTombstones           : Nat
  tombstoneCount          : Nat
  globalMinAdmissibleTurn : Nat
  callerFloorRank         : Nat
  spanGuardRank           : Nat
  inProtectedSpan         : Bool
  effCertRank             : Nat
  cs32Rank                : Nat
  holoRank                : Nat
  slabRank                : Nat
  calmDwell               : Nat
  spanSnaps               : Nat
  mrrImports              : Nat
  zombieRejects           : Nat
  floorWeakenErr          : Nat
  spanRelaxErr            : Nat
  marginSnapMissErr       : Nat
  unwitnessedRectErr      : Nat
  zombieResurrectErr      : Nat
  expiredImportErr        : Nat
  crossTenantImportErr    : Nat
  tombstonedMarkovErr     : Nat

inductive StreamCertAndRectEffect where
  | enterProtectedSpan
  | exitProtectedSpan
  | observeCalmProseRelax
  | observeNarrowMarginSnap
  | rectifyDefeatedTopic
  | importVerifiedMrrRecord
  | rejectZombieOrExpiredImport

def streamCertAndRectInv (s : StreamCertAndRectTraceState) : Prop :=
  s.callerFloorRank ≤ s.effCertRank ∧
  s.effCertRank ≤ 2 ∧
  s.spanGuardRank ≤ 2 ∧
  (s.inProtectedSpan = true → s.spanGuardRank ≤ s.effCertRank ∧ s.calmDwell = 0) ∧
  s.cs32Rank = s.effCertRank ∧
  s.holoRank = s.effCertRank ∧
  s.slabRank = s.effCertRank ∧
  s.tombstoneCount ≤ s.maxTombstones ∧
  s.globalMinAdmissibleTurn ≤ s.turnClock ∧
  s.floorWeakenErr = 0 ∧
  s.spanRelaxErr = 0 ∧
  s.marginSnapMissErr = 0 ∧
  s.unwitnessedRectErr = 0 ∧
  s.zombieResurrectErr = 0 ∧
  s.expiredImportErr = 0 ∧
  s.crossTenantImportErr = 0 ∧
  s.tombstonedMarkovErr = 0

def streamCertAndRectAuth (_s : StreamCertAndRectTraceState) : StreamCertAndRectEffect → Prop
  | _ => True

def streamCertAndRectTransition (s : StreamCertAndRectTraceState) :
    StreamCertAndRectEffect → StreamCertAndRectTraceState
  | .enterProtectedSpan =>
      let snap := max s.callerFloorRank s.spanGuardRank
      { s with
          inProtectedSpan := true,
          effCertRank := snap,
          cs32Rank := snap,
          holoRank := snap,
          slabRank := snap,
          calmDwell := 0,
          spanSnaps := s.spanSnaps + 1 }
  | .exitProtectedSpan =>
      { s with
          inProtectedSpan := false,
          calmDwell := 0 }
  | .observeCalmProseRelax =>
      if s.inProtectedSpan = false && s.callerFloorRank < s.effCertRank then
        let nxt := s.effCertRank - 1
        { s with
            effCertRank := nxt,
            cs32Rank := nxt,
            holoRank := nxt,
            slabRank := nxt,
            calmDwell := 0 }
      else
        s
  | .observeNarrowMarginSnap =>
      { s with
          effCertRank := 2,
          cs32Rank := 2,
          holoRank := 2,
          slabRank := 2,
          calmDwell := 0 }
  | .rectifyDefeatedTopic =>
      let nextClock := s.turnClock + 1
      if s.tombstoneCount < s.maxTombstones then
        { s with
            turnClock := nextClock,
            rectEpoch := s.rectEpoch + 1,
            tombstoneCount := s.tombstoneCount + 1 }
      else
        { s with
            turnClock := nextClock,
            rectEpoch := s.rectEpoch + 1,
            globalMinAdmissibleTurn := nextClock }
  | .importVerifiedMrrRecord =>
      { s with
          turnClock := s.turnClock + 1,
          mrrImports := s.mrrImports + 1 }
  | .rejectZombieOrExpiredImport =>
      { s with
          zombieRejects := s.zombieRejects + 1 }

@[instance_reducible]
def streamCertAndRectProtocol : Protocol StreamCertAndRectTraceState StreamCertAndRectEffect where
  inv := streamCertAndRectInv
  authorized := streamCertAndRectAuth
  transition := fun s e s' => s' = streamCertAndRectTransition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    cases e <;> simp only [streamCertAndRectTransition, streamCertAndRectInv, streamCertAndRectAuth] at hauth ⊢
    · refine ⟨?_, ?_, h2, ?_, trivial, trivial, trivial, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
      · omega
      · omega
      · intro _; exact ⟨by omega, trivial⟩
    · refine ⟨h0, h1, h2, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
      intro hf; cases hf
    · split
      · rename_i hcond
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
        rcases hcond with ⟨hns, hgt⟩
        refine ⟨?_, ?_, h2, ?_, rfl, rfl, rfl, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
        · dsimp only; omega
        · dsimp only; omega
        · intro heq; rw [hns] at heq; cases heq
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
    · refine ⟨?_, ?_, h2, ?_, trivial, trivial, trivial, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩
      · omega
      · omega
      · intro _; exact ⟨h2, trivial⟩
    · split
      · refine ⟨h0, h1, h2, h3, h4, h5, h6, ?_, ?_, h9, h10, h11, h12, h13, h14, h15, h16⟩ <;> (dsimp only; omega)
      · refine ⟨h0, h1, h2, h3, h4, h5, h6, h7, ?_, h9, h10, h11, h12, h13, h14, h15, h16⟩
        dsimp only; omega
    · refine ⟨h0, h1, h2, h3, h4, h5, h6, h7, ?_, h9, h10, h11, h12, h13, h14, h15, h16⟩
      omega
    · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16⟩

theorem stream_cert_and_rect_protocol_trace_sound
    {s0 s1 : StreamCertAndRectTraceState} {tr : List StreamCertAndRectEffect}
    (hinit : streamCertAndRectInv s0)
    (htr : AuthorizedTrace streamCertAndRectProtocol.toEffectSystem s0 tr s1) :
    streamCertAndRectInv s1 :=
  streamCertAndRectProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "streamCertAndMemoryRectificationRun",
            steps :=
              [ .call "enterProtectedSpan" [],
                .call "exitProtectedSpan" [],
                .call "observeCalmProseRelax" [],
                .call "observeCalmProseRelax" [],
                .call "observeNarrowMarginSnap" [],
                .call "rectifyDefeatedTopic" [],
                .call "importVerifiedMrrRecord" [],
                .call "rejectZombieOrExpiredImport" [],
                .expect (.conj
                  [ (v "callerFloorRank").le (v "effCertRank"),
                    (v "effCertRank").le (.int 2),
                    (v "cs32Rank").eq (v "effCertRank"),
                    (v "holoRank").eq (v "effCertRank"),
                    (v "slabRank").eq (v "effCertRank"),
                    (v "tombstoneCount").le (v "maxTombstones"),
                    (v "globalMinAdmissibleTurn").le (v "turnClock"),
                    (v "floorWeakenErr").eq (.int 0),
                    (v "spanRelaxErr").eq (.int 0),
                    (v "marginSnapMissErr").eq (.int 0),
                    (v "unwitnessedRectErr").eq (.int 0),
                    (v "zombieResurrectErr").eq (.int 0),
                    (v "expiredImportErr").eq (.int 0),
                    (v "crossTenantImportErr").eq (.int 0),
                    (v "tombstonedMarkovErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "streamCertAndTriParityInv",
            expr := .conj
              [ (v "callerFloorRank").le (v "effCertRank"),
                (v "effCertRank").le (.int 2),
                (v "cs32Rank").eq (v "effCertRank"),
                (v "holoRank").eq (v "effCertRank"),
                (v "slabRank").eq (v "effCertRank"),
                .or ((v "inProtectedSpan").eq (.int 0))
                    (.conj [ (v "spanGuardRank").le (v "effCertRank"),
                             (v "calmDwell").eq (.int 0) ]),
                (v "tombstoneCount").le (v "maxTombstones"),
                (v "globalMinAdmissibleTurn").le (v "turnClock") ] },
          { name := "zeroStreamRectFaultsInv",
            expr := .conj
              [ (v "floorWeakenErr").eq (.int 0),
                (v "spanRelaxErr").eq (.int 0),
                (v "marginSnapMissErr").eq (.int 0),
                (v "unwitnessedRectErr").eq (.int 0),
                (v "zombieResurrectErr").eq (.int 0),
                (v "expiredImportErr").eq (.int 0),
                (v "crossTenantImportErr").eq (.int 0),
                (v "tombstonedMarkovErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "enterProtectedSpan",
            guards := [ (v "inProtectedSpan").eq (.int 0) ],
            updates :=
              [ ("inProtectedSpan", .int 1),
                ("effCertRank",     .int 2),
                ("cs32Rank",        .int 2),
                ("holoRank",        .int 2),
                ("slabRank",        .int 2),
                ("calmDwell",       .int 0),
                ("spanSnaps",       (v "spanSnaps").add (.int 1)) ] },
          { name := "exitProtectedSpan",
            guards := [ (v "inProtectedSpan").eq (.int 1) ],
            updates :=
              [ ("inProtectedSpan", .int 0),
                ("calmDwell",       .int 0) ] },
          { name := "observeCalmProseRelax",
            guards :=
              [ (v "inProtectedSpan").eq (.int 0),
                (v "callerFloorRank").lt (v "effCertRank") ],
            updates :=
              [ ("effCertRank", (v "effCertRank").sub (.int 1)),
                ("cs32Rank",    (v "effCertRank").sub (.int 1)),
                ("holoRank",    (v "effCertRank").sub (.int 1)),
                ("slabRank",    (v "effCertRank").sub (.int 1)),
                ("calmDwell",   .int 0) ] },
          { name := "observeNarrowMarginSnap",
            guards := [],
            updates :=
              [ ("effCertRank", .int 2),
                ("cs32Rank",    .int 2),
                ("holoRank",    .int 2),
                ("slabRank",    .int 2),
                ("calmDwell",   .int 0) ] },
          { name := "rectifyDefeatedTopic",
            guards := [ (v "tombstoneCount").lt (v "maxTombstones") ],
            updates :=
              [ ("turnClock",      (v "turnClock").add (.int 1)),
                ("rectEpoch",      (v "rectEpoch").add (.int 1)),
                ("tombstoneCount", (v "tombstoneCount").add (.int 1)) ] },
          { name := "rectifyDefeatedTopicSaturated",
            guards := [ (v "tombstoneCount").eq (v "maxTombstones") ],
            updates :=
              [ ("turnClock",               (v "turnClock").add (.int 1)),
                ("rectEpoch",               (v "rectEpoch").add (.int 1)),
                ("globalMinAdmissibleTurn", (v "turnClock").add (.int 1)) ] },
          { name := "importVerifiedMrrRecord",
            guards := [],
            updates :=
              [ ("turnClock",  (v "turnClock").add (.int 1)),
                ("mrrImports", (v "mrrImports").add (.int 1)) ] },
          { name := "rejectZombieOrExpiredImport",
            guards := [],
            updates :=
              [ ("zombieRejects", (v "zombieRejects").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",               ty := .int, init := .int 1 },
          { name := "turnClock",               ty := .int, init := .int 1 },
          { name := "rectEpoch",               ty := .int, init := .int 1 },
          { name := "maxTombstones",           ty := .int, init := .int 4 },
          { name := "tombstoneCount",          ty := .int, init := .int 0 },
          { name := "globalMinAdmissibleTurn", ty := .int, init := .int 0 },
          { name := "callerFloorRank",         ty := .int, init := .int 0 },
          { name := "spanGuardRank",           ty := .int, init := .int 2 },
          { name := "inProtectedSpan",         ty := .int, init := .int 0 },
          { name := "effCertRank",             ty := .int, init := .int 2 },
          { name := "cs32Rank",                ty := .int, init := .int 2 },
          { name := "holoRank",                ty := .int, init := .int 2 },
          { name := "slabRank",                ty := .int, init := .int 2 },
          { name := "calmDwell",               ty := .int, init := .int 0 },
          { name := "spanSnaps",               ty := .int, init := .int 0 },
          { name := "mrrImports",              ty := .int, init := .int 0 },
          { name := "zombieRejects",           ty := .int, init := .int 0 },
          { name := "floorWeakenErr",          ty := .int, init := .int 0 },
          { name := "spanRelaxErr",            ty := .int, init := .int 0 },
          { name := "marginSnapMissErr",       ty := .int, init := .int 0 },
          { name := "unwitnessedRectErr",      ty := .int, init := .int 0 },
          { name := "zombieResurrectErr",      ty := .int, init := .int 0 },
          { name := "expiredImportErr",        ty := .int, init := .int 0 },
          { name := "crossTenantImportErr",    ty := .int, init := .int 0 },
          { name := "tombstonedMarkovErr",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_adaptive_stream_cert_and_memory_rectification_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1CallerFloorWeaken : QntSpec :=
  mkMutant "neg1_stream_caller_floor_weaken" "attackWeakenCallerFloor" "floorWeakenErr"
    [ ("callerFloorRank", .int 2), ("effCertRank", .int 0) ]

def neg2ProtectedSpanRelax : QntSpec :=
  mkMutant "neg2_stream_protected_span_relax" "attackRelaxInsideProtectedSpan" "spanRelaxErr"
    [ ("inProtectedSpan", .int 1), ("effCertRank", .int 0) ]

def neg3MarginSnapMissed : QntSpec :=
  mkMutant "neg3_stream_margin_snap_missed" "attackSkipNarrowMarginSnap" "marginSnapMissErr"

def neg4UnwitnessedRectification : QntSpec :=
  mkMutant "neg4_memory_unwitnessed_rectification" "attackUnwitnessedRectify" "unwitnessedRectErr"

def neg5ZombieResurrection : QntSpec :=
  mkMutant "neg5_memory_zombie_resurrection" "attackResurrectTombstonedTopic" "zombieResurrectErr"

def neg6ExpiredMrrImport : QntSpec :=
  mkMutant "neg6_memory_expired_mrr_import" "attackImportExpiredMrrRow" "expiredImportErr"

def neg7CrossTenantMrrImport : QntSpec :=
  mkMutant "neg7_memory_cross_tenant_mrr_import" "attackImportCrossTenantMrrRow" "crossTenantImportErr"

def neg8TombstonedMarkovPrefetch : QntSpec :=
  mkMutant "neg8_memory_tombstoned_markov_prefetch" "attackMarkovPrefetchTombstoned" "tombstonedMarkovErr"

private theorem mkMutant_preserves_oracle (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr)) :
    (mkMutant modName actionName errVar extraUpdates).vars = positiveSpec.vars ∧
    (mkMutant modName actionName errVar extraUpdates).invariants = positiveSpec.invariants := by
  unfold mkMutant
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg1_preserves_oracle :
    neg1CallerFloorWeaken.vars = positiveSpec.vars ∧
    neg1CallerFloorWeaken.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2ProtectedSpanRelax.vars = positiveSpec.vars ∧
    neg2ProtectedSpanRelax.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3MarginSnapMissed.vars = positiveSpec.vars ∧
    neg3MarginSnapMissed.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4UnwitnessedRectification.vars = positiveSpec.vars ∧
    neg4UnwitnessedRectification.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5ZombieResurrection.vars = positiveSpec.vars ∧
    neg5ZombieResurrection.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6ExpiredMrrImport.vars = positiveSpec.vars ∧
    neg6ExpiredMrrImport.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossTenantMrrImport.vars = positiveSpec.vars ∧
    neg7CrossTenantMrrImport.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8TombstonedMarkovPrefetch.vars = positiveSpec.vars ∧
    neg8TombstonedMarkovPrefetch.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_adaptive_stream_cert_and_memory_rectification_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsAdaptiveStreamCertAndMemoryRectificationSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CallerFloorWeaken,
      neg2ProtectedSpanRelax,
      neg3MarginSnapMissed,
      neg4UnwitnessedRectification,
      neg5ZombieResurrection,
      neg6ExpiredMrrImport,
      neg7CrossTenantMrrImport,
      neg8TombstonedMarkovPrefetch ]
  deltaBase := some "ics_adaptive_stream_cert_and_memory_rectification_base"

end Kontinuum.QuintProjection.IcsAdaptiveStreamCertAndMemoryRectification

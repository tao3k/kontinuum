import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 11:
`Temporal-Entropy Decoupled Epistemic Memory × Well-Founded DRed Upstream-Fix
Self-Healing × Closed-Loop Self-Evolution Organism`
(`IcsTemporalEntropyMemoryEvolutionSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTemporalEntropyMemoryEvolution

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law11State where
  logicalOrgMemories      : Nat
  activeBugs              : Nat
  activeWorkarounds       : Nat
  rectifiedMemories       : Nat
  healedStaleWorkarounds  : Nat
  preservedAltWorkarounds : Nat
  evolutionGenerations    : Nat
  bitemporalHistoryIntact : Bool
  lowAuthDefeatErr        : Nat
  unwitnessedFixErr       : Nat
  staleWorkaroundLeakErr  : Nat
  falseEvictionErr        : Nat
  historyDestroyedErr     : Nat
  expiredDeadlineLeakErr  : Nat

inductive Law11Effect where
  | recordUserRectification (newMems : Nat)
  | recordBugAndWorkarounds (bugs : Nat) (soleWorkarounds : Nat) (sharedWorkarounds : Nat)
  | applyVerifiedUpstreamFixAndDredHeal (healedSole : Nat) (preservedShared : Nat)
  | expireOrgDeadlineWorkaround
  | timeTravelHistoricalAudit
  | promoteCleanSelfEvolutionStep

def law11Inv (s : Law11State) : Prop :=
  s.bitemporalHistoryIntact = true ∧
  s.lowAuthDefeatErr = 0 ∧
  s.unwitnessedFixErr = 0 ∧
  s.staleWorkaroundLeakErr = 0 ∧
  s.falseEvictionErr = 0 ∧
  s.historyDestroyedErr = 0 ∧
  s.expiredDeadlineLeakErr = 0

def law11Auth (s : Law11State) : Law11Effect → Prop
  | .recordUserRectification n => n > 0
  | .recordBugAndWorkarounds b sw shw => b > 0 ∧ sw + shw > 0
  | .applyVerifiedUpstreamFixAndDredHeal hs ps =>
      s.activeBugs > 0 ∧ hs ≤ s.activeWorkarounds ∧ ps ≤ s.activeWorkarounds
  | .expireOrgDeadlineWorkaround => s.activeWorkarounds > 0
  | .timeTravelHistoricalAudit => s.logicalOrgMemories > 0
  | .promoteCleanSelfEvolutionStep =>
      s.staleWorkaroundLeakErr = 0 ∧ s.unwitnessedFixErr = 0 ∧ s.expiredDeadlineLeakErr = 0

def law11Next (s : Law11State) : Law11Effect → Law11State
  | .recordUserRectification n =>
      { s with
        logicalOrgMemories := s.logicalOrgMemories + n,
        rectifiedMemories := s.rectifiedMemories + n }
  | .recordBugAndWorkarounds b sw shw =>
      { s with
        logicalOrgMemories := s.logicalOrgMemories + b + sw + shw,
        activeBugs := s.activeBugs + b,
        activeWorkarounds := s.activeWorkarounds + sw + shw }
  | .applyVerifiedUpstreamFixAndDredHeal hs ps =>
      { s with
        logicalOrgMemories := s.logicalOrgMemories + 1,
        activeBugs := s.activeBugs - 1,
        activeWorkarounds := s.activeWorkarounds - hs,
        healedStaleWorkarounds := s.healedStaleWorkarounds + hs,
        preservedAltWorkarounds := s.preservedAltWorkarounds + ps }
  | .expireOrgDeadlineWorkaround =>
      { s with
        activeWorkarounds := s.activeWorkarounds - 1,
        healedStaleWorkarounds := s.healedStaleWorkarounds + 1 }
  | .timeTravelHistoricalAudit => s
  | .promoteCleanSelfEvolutionStep =>
      { s with evolutionGenerations := s.evolutionGenerations + 1 }

@[instance_reducible]
def law11Protocol : Protocol Law11State Law11Effect where
  inv        := law11Inv
  authorized := law11Auth
  transition := fun s e s' => s' = law11Next s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hh, h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨hh, h1, h2, h3, h4, h5, h6⟩

def law11Init : Law11State where
  logicalOrgMemories      := 0
  activeBugs              := 0
  activeWorkarounds       := 0
  rectifiedMemories       := 0
  healedStaleWorkarounds  := 0
  preservedAltWorkarounds := 0
  evolutionGenerations    := 0
  bitemporalHistoryIntact := true
  lowAuthDefeatErr        := 0
  unwitnessedFixErr       := 0
  staleWorkaroundLeakErr  := 0
  falseEvictionErr        := 0
  historyDestroyedErr     := 0
  expiredDeadlineLeakErr  := 0

theorem law11Init_inv : law11Inv law11Init := by
  simp [law11Inv, law11Init]

theorem temporalEntropyMemoryEvolution_unbounded_trace_sound
    {s0 s1 : Law11State} {tr : List Law11Effect}
    (hinit : law11Protocol.inv s0)
    (htr : AuthorizedTrace law11Protocol.toEffectSystem s0 tr s1) :
    law11Inv s1 :=
  law11Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "temporalEntropyMemoryAndUpstreamFixSelfHealingRun",
            steps :=
              [ .call "actRecordUserRectification" [],
                .expect (.conj [(v "logicalOrgMemories").eq (.int 1), (v "rectifiedMemories").eq (.int 1), v "invAll"]),
                .call "actRecordBugAndDerivedWorkarounds" [],
                .expect (.conj [(v "activeBugs").eq (.int 2), (v "activeWorkarounds").eq (.int 3), v "invAll"]),
                .call "actApplyVerifiedUpstreamFixWithDredHeal" [],
                .expect (.conj [(v "activeBugs").eq (.int 1), (v "activeWorkarounds").eq (.int 1), (v "healedStaleWorkarounds").eq (.int 2), (v "preservedAltWorkarounds").eq (.int 1), v "invAll"]),
                .call "actExpireOrgDeadlineWorkaround" [],
                .expect (.conj [(v "activeWorkarounds").eq (.int 0), (v "healedStaleWorkarounds").eq (.int 3), (v "expiredDeadlineLeakErr").eq (.int 0), v "invAll"]),
                .call "actTimeTravelHistoricalAudit" [],
                .expect (.conj [(v "bitemporalHistoryIntact").eq (.int 1), v "invAll"]),
                .call "actPromoteCleanSelfEvolutionStep" [],
                .expect (.conj [(v "evolutionGenerations").eq (.int 1), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invBitemporalHistoryStrictlyPreserved",
            expr := .and ((v "bitemporalHistoryIntact").eq (.int 1)) ((v "historyDestroyedErr").eq (.int 0)) },
          { name := "invZeroLowAuthorityDefeat",
            expr := (v "lowAuthDefeatErr").eq (.int 0) },
          { name := "invZeroUnwitnessedFixAcceptance",
            expr := (v "unwitnessedFixErr").eq (.int 0) },
          { name := "invZeroStaleWorkaroundLeakInGpuKv",
            expr := (v "staleWorkaroundLeakErr").eq (.int 0) },
          { name := "invZeroFalseEvictionOfAltSupportedMemory",
            expr := (v "falseEvictionErr").eq (.int 0) },
          { name := "invZeroExpiredOrgDeadlineLeak",
            expr := (v "expiredDeadlineLeakErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "actRecordUserRectification",
            guards := [(v "rectifiedMemories").lt (.int 16)],
            updates :=
              [ ("logicalOrgMemories", (v "logicalOrgMemories").add (.int 1)),
                ("rectifiedMemories", (v "rectifiedMemories").add (.int 1)) ] },
          { name := "actRecordBugAndDerivedWorkarounds",
            guards :=
              [ (v "activeBugs").lt (.int 8),
                (v "activeWorkarounds").lt (.int 16) ],
            updates :=
              [ ("logicalOrgMemories", (v "logicalOrgMemories").add (.int 5)),
                ("activeBugs", (v "activeBugs").add (.int 2)),
                ("activeWorkarounds", (v "activeWorkarounds").add (.int 3)) ] },
          { name := "actApplyVerifiedUpstreamFixWithDredHeal",
            guards :=
              [ (v "activeBugs").ge (.int 1),
                (v "activeWorkarounds").ge (.int 2),
                (v "healedStaleWorkarounds").lt (.int 32) ],
            updates :=
              [ ("logicalOrgMemories", (v "logicalOrgMemories").add (.int 1)),
                ("activeBugs", (v "activeBugs").sub (.int 1)),
                ("activeWorkarounds", (v "activeWorkarounds").sub (.int 2)),
                ("healedStaleWorkarounds", (v "healedStaleWorkarounds").add (.int 2)),
                ("preservedAltWorkarounds", (v "preservedAltWorkarounds").add (.int 1)) ] },
          { name := "actExpireOrgDeadlineWorkaround",
            guards :=
              [ (v "activeWorkarounds").ge (.int 1),
                (v "healedStaleWorkarounds").lt (.int 32) ],
            updates :=
              [ ("activeWorkarounds", (v "activeWorkarounds").sub (.int 1)),
                ("healedStaleWorkarounds", (v "healedStaleWorkarounds").add (.int 1)) ] },
          { name := "actTimeTravelHistoricalAudit",
            guards := [(v "logicalOrgMemories").gt (.int 0)],
            updates := [] },
          { name := "actPromoteCleanSelfEvolutionStep",
            guards :=
              [ (v "staleWorkaroundLeakErr").eq (.int 0),
                (v "unwitnessedFixErr").eq (.int 0),
                (v "evolutionGenerations").lt (.int 32) ],
            updates :=
              [ ("evolutionGenerations", (v "evolutionGenerations").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "logicalOrgMemories",      ty := .int, init := .int 0 },
          { name := "activeBugs",              ty := .int, init := .int 0 },
          { name := "activeWorkarounds",       ty := .int, init := .int 0 },
          { name := "rectifiedMemories",       ty := .int, init := .int 0 },
          { name := "healedStaleWorkarounds",  ty := .int, init := .int 0 },
          { name := "preservedAltWorkarounds", ty := .int, init := .int 0 },
          { name := "evolutionGenerations",    ty := .int, init := .int 0 },
          { name := "bitemporalHistoryIntact", ty := .int, init := .int 1 },
          { name := "lowAuthDefeatErr",        ty := .int, init := .int 0 },
          { name := "unwitnessedFixErr",       ty := .int, init := .int 0 },
          { name := "staleWorkaroundLeakErr",  ty := .int, init := .int 0 },
          { name := "falseEvictionErr",        ty := .int, init := .int 0 },
          { name := "historyDestroyedErr",     ty := .int, init := .int 0 },
          { name := "expiredDeadlineLeakErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_temporal_entropy_memory_evolution_spec")

/-! ## 3. Five Kernel-Checked Oracle-Preserving Red-Team Delta Mutants (`neg1..neg5`) -/

def neg1LowAuthRumorDefeatsUserCorrection : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_low_auth_rumor_defeats_user_correction"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAllowRankZeroRumorToDefeatUserRectification",
          guards := [(v "lowAuthDefeatErr").eq (.int 0)],
          updates :=
            [ ("lowAuthDefeatErr", (v "lowAuthDefeatErr").add (.int 1)) ] } ]

def neg2UnwitnessedUpstreamFixRetiresActiveBug : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_unwitnessed_upstream_fix_retires_active_bug"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAcceptUnwitnessedUpstreamFixClaim",
          guards := [(v "unwitnessedFixErr").eq (.int 0)],
          updates :=
            [ ("unwitnessedFixErr", (v "unwitnessedFixErr").add (.int 1)) ] } ]

def neg3StaleWorkaroundZombieLeaksIntoGpuKv : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_stale_workaround_zombie_leaks_into_gpu_kv"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountRetiredWorkaroundIntoGpuEmmuKvAfterFix",
          guards := [(v "staleWorkaroundLeakErr").eq (.int 0)],
          updates :=
            [ ("staleWorkaroundLeakErr", (v "staleWorkaroundLeakErr").add (.int 1)) ] } ]

def neg4BlindOverdeleteEvictsAltSupportedWorkaround : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_blind_overdelete_evicts_alt_supported_workaround"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyOverdeleteWorkaroundStillBackedByUnfixedBug",
          guards := [(v "falseEvictionErr").eq (.int 0)],
          updates :=
            [ ("falseEvictionErr", (v "falseEvictionErr").add (.int 1)) ] } ]

def neg5DestructiveOverwriteBreaksTimeTravelHistory : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_destructive_overwrite_breaks_time_travel_history"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyOverwriteOrgMemoryInPlaceDestroyingPreFixAudit",
          guards := [(v "historyDestroyedErr").eq (.int 0)],
          updates :=
            [ ("bitemporalHistoryIntact", .int 0),
              ("historyDestroyedErr", (v "historyDestroyedErr").add (.int 1)) ] } ]

def neg6ExpiredOrgDeadlineMemoryLeaksIntoGpuKv : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_expired_org_deadline_memory_leaks_into_gpu_kv"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyIgnoreOrgDeadlineAndMountExpiredMemoryIntoGpuKv",
          guards := [(v "expiredDeadlineLeakErr").eq (.int 0)],
          updates :=
            [ ("expiredDeadlineLeakErr", (v "expiredDeadlineLeakErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1LowAuthRumorDefeatsUserCorrection.vars = positiveSpec.vars ∧
    neg1LowAuthRumorDefeatsUserCorrection.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2UnwitnessedUpstreamFixRetiresActiveBug.vars = positiveSpec.vars ∧
    neg2UnwitnessedUpstreamFixRetiresActiveBug.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3StaleWorkaroundZombieLeaksIntoGpuKv.vars = positiveSpec.vars ∧
    neg3StaleWorkaroundZombieLeaksIntoGpuKv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4BlindOverdeleteEvictsAltSupportedWorkaround.vars = positiveSpec.vars ∧
    neg4BlindOverdeleteEvictsAltSupportedWorkaround.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DestructiveOverwriteBreaksTimeTravelHistory.vars = positiveSpec.vars ∧
    neg5DestructiveOverwriteBreaksTimeTravelHistory.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6ExpiredOrgDeadlineMemoryLeaksIntoGpuKv.vars = positiveSpec.vars ∧
    neg6ExpiredOrgDeadlineMemoryLeaksIntoGpuKv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_temporal_entropy_memory_evolution_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTemporalEntropyMemoryEvolutionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1LowAuthRumorDefeatsUserCorrection,
      neg2UnwitnessedUpstreamFixRetiresActiveBug,
      neg3StaleWorkaroundZombieLeaksIntoGpuKv,
      neg4BlindOverdeleteEvictsAltSupportedWorkaround,
      neg5DestructiveOverwriteBreaksTimeTravelHistory,
      neg6ExpiredOrgDeadlineMemoryLeaksIntoGpuKv ]
  deltaBase := some "ics_temporal_entropy_memory_evolution_base"

end Kontinuum.QuintProjection.IcsTemporalEntropyMemoryEvolution

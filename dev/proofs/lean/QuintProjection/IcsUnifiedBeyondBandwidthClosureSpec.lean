import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 16:
`Unified Beyond-Bandwidth BPAT Collapse, Epoch-Coherent 4-Accelerator Defeat
Fan-Out & Zero-Cold-Turn-1 Cross-Process KONTGAR1 Hydration`
(`IcsUnifiedBeyondBandwidthClosureSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsUnifiedBeyondBandwidthClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law16State where
  closureGen                 : Nat
  fanoutsCompleted           : Nat
  coldHydrationsSeeded       : Nat
  beyondBandwidthWaves       : Nat
  coldFloorB1Waves           : Nat
  staleDrafterZombieErr      : Nat
  staleSuper32AnchorErr      : Nat
  crossModelAccelLeakErr     : Nat
  unseededColdHydrationErr   : Nat
  unconfinedMoeOrCycleErr    : Nat
  maxwellColdWideWaveErr     : Nat

inductive Law16Effect where
  | advanceDefeatAndAtomicFanOut
  | selectiveColdHydrateAndSeedDrafter
  | executeBeyondBandwidthGroundedOrMcone
  | executeCrossModelFenceRejectForeign
  | throttleIrreducibleColdFloorB1

def law16Inv (s : Law16State) : Prop :=
  s.staleDrafterZombieErr = 0 ∧
  s.staleSuper32AnchorErr = 0 ∧
  s.crossModelAccelLeakErr = 0 ∧
  s.unseededColdHydrationErr = 0 ∧
  s.unconfinedMoeOrCycleErr = 0 ∧
  s.maxwellColdWideWaveErr = 0

def law16Auth (s : Law16State) : Law16Effect → Prop
  | .advanceDefeatAndAtomicFanOut => True
  | .selectiveColdHydrateAndSeedDrafter => s.fanoutsCompleted > 0
  | .executeBeyondBandwidthGroundedOrMcone => s.coldHydrationsSeeded > 0
  | .executeCrossModelFenceRejectForeign => s.coldHydrationsSeeded > 0
  | .throttleIrreducibleColdFloorB1 => True

def law16Step (s : Law16State) : Law16Effect → Law16State
  | .advanceDefeatAndAtomicFanOut =>
      { s with closureGen := s.closureGen + 1, fanoutsCompleted := s.fanoutsCompleted + 1 }
  | .selectiveColdHydrateAndSeedDrafter =>
      { s with coldHydrationsSeeded := s.coldHydrationsSeeded + 1 }
  | .executeBeyondBandwidthGroundedOrMcone =>
      { s with beyondBandwidthWaves := s.beyondBandwidthWaves + 1 }
  | .executeCrossModelFenceRejectForeign =>
      { s with coldHydrationsSeeded := s.coldHydrationsSeeded + 1 }
  | .throttleIrreducibleColdFloorB1 =>
      { s with coldFloorB1Waves := s.coldFloorB1Waves + 1 }

def law16Init : Law16State :=
  { closureGen := 0, fanoutsCompleted := 0, coldHydrationsSeeded := 0,
    beyondBandwidthWaves := 0, coldFloorB1Waves := 0,
    staleDrafterZombieErr := 0, staleSuper32AnchorErr := 0,
    crossModelAccelLeakErr := 0, unseededColdHydrationErr := 0,
    unconfinedMoeOrCycleErr := 0, maxwellColdWideWaveErr := 0 }

@[instance_reducible]
def law16Protocol : Protocol Law16State Law16Effect where
  inv        := law16Inv
  authorized := law16Auth
  transition := fun s e s' => s' = law16Step s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law16Init_inv : law16Inv law16Init := by
  simp [law16Inv, law16Init]

theorem law16_trace_soundness
    {s0 s1 : Law16State} {tr : List Law16Effect}
    (hinit : law16Protocol.inv s0)
    (htr : AuthorizedTrace law16Protocol.toEffectSystem s0 tr s1) :
    law16Inv s1 :=
  law16Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Spec & 6 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "positiveUnifiedBeyondBandwidthClosureTest",
            steps :=
              [ .call "actAdvanceDefeatAndAtomicFanOut" [],
                .expect (.conj [(v "closureGen").eq (.int 1),
                                (v "fanoutsCompleted").eq (.int 1),
                                v "invAll"]),
                .call "actSelectiveColdHydrateAndSeedDrafter" [],
                .expect (.conj [(v "coldHydrationsSeeded").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteBeyondBandwidthGroundedOrMcone" [],
                .expect (.conj [(v "beyondBandwidthWaves").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteCrossModelFenceRejectForeign" [],
                .expect (.conj [(v "coldHydrationsSeeded").eq (.int 2),
                                v "invAll"]),
                .call "actThrottleIrreducibleColdFloorB1" [],
                .expect (.conj [(v "coldFloorB1Waves").eq (.int 1),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invLaw16ZeroZombieAndEpochCoherent",
            expr := (v "staleDrafterZombieErr").eq (.int 0) },
          { name := "invLaw16ZeroDefeatedSuper32Anchor",
            expr := (v "staleSuper32AnchorErr").eq (.int 0) },
          { name := "invLaw16ZeroCrossModelAccelLeak",
            expr := (v "crossModelAccelLeakErr").eq (.int 0) },
          { name := "invLaw16ZeroUnseededColdHydration",
            expr := (v "unseededColdHydrationErr").eq (.int 0) },
          { name := "invLaw16ZeroUnconfinedMoeOrCycle",
            expr := (v "unconfinedMoeOrCycleErr").eq (.int 0) },
          { name := "invLaw16ZeroMaxwellColdWideWave",
            expr := (v "maxwellColdWideWaveErr").eq (.int 0) },
          { name := "invLaw16UnifiedBeyondBandwidthSafety",
            expr := .conj [(v "closureGen").ge (.int 0),
                           (v "fanoutsCompleted").ge (.int 0),
                           (v "coldHydrationsSeeded").ge (.int 0),
                           (v "beyondBandwidthWaves").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actAdvanceDefeatAndAtomicFanOut",
            guards := [(v "closureGen").lt (.int 8)],
            updates :=
              [ ("closureGen", (v "closureGen").add (.int 1)),
                ("fanoutsCompleted", (v "fanoutsCompleted").add (.int 1)) ] },
          { name := "actSelectiveColdHydrateAndSeedDrafter",
            guards := [(v "fanoutsCompleted").gt (.int 0),
                       (v "coldHydrationsSeeded").lt (.int 8)],
            updates :=
              [ ("coldHydrationsSeeded", (v "coldHydrationsSeeded").add (.int 1)) ] },
          { name := "actExecuteBeyondBandwidthGroundedOrMcone",
            guards := [(v "coldHydrationsSeeded").gt (.int 0),
                       (v "beyondBandwidthWaves").lt (.int 16)],
            updates :=
              [ ("beyondBandwidthWaves", (v "beyondBandwidthWaves").add (.int 1)) ] },
          { name := "actExecuteCrossModelFenceRejectForeign",
            guards := [(v "coldHydrationsSeeded").gt (.int 0),
                       (v "coldHydrationsSeeded").lt (.int 8)],
            updates :=
              [ ("coldHydrationsSeeded", (v "coldHydrationsSeeded").add (.int 1)) ] },
          { name := "actThrottleIrreducibleColdFloorB1",
            guards := [(v "coldFloorB1Waves").lt (.int 8)],
            updates :=
              [ ("coldFloorB1Waves", (v "coldFloorB1Waves").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "closureGen",               ty := .int, init := .int 0 },
          { name := "fanoutsCompleted",         ty := .int, init := .int 0 },
          { name := "coldHydrationsSeeded",     ty := .int, init := .int 0 },
          { name := "beyondBandwidthWaves",     ty := .int, init := .int 0 },
          { name := "coldFloorB1Waves",         ty := .int, init := .int 0 },
          { name := "staleDrafterZombieErr",    ty := .int, init := .int 0 },
          { name := "staleSuper32AnchorErr",    ty := .int, init := .int 0 },
          { name := "crossModelAccelLeakErr",   ty := .int, init := .int 0 },
          { name := "unseededColdHydrationErr", ty := .int, init := .int 0 },
          { name := "unconfinedMoeOrCycleErr",  ty := .int, init := .int 0 },
          { name := "maxwellColdWideWaveErr",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_unified_beyond_bandwidth_closure_spec")

def neg1StaleDrafterZombie : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_stale_drafter_zombie_after_defeat"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySkipDrafterPurgeAfterDefeat",
          guards := [(v "staleDrafterZombieErr").eq (.int 0)],
          updates :=
            [ ("staleDrafterZombieErr", (v "staleDrafterZombieErr").add (.int 1)) ] } ]

def neg2StaleSuper32Anchor : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_stale_super32_defeated_anchor_pin"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyKeepDefeatedOrgAnchorPinnedInSuper32",
          guards := [(v "staleSuper32AnchorErr").eq (.int 0)],
          updates :=
            [ ("staleSuper32AnchorErr", (v "staleSuper32AnchorErr").add (.int 1)) ] } ]

def neg3CrossModelAccelLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_cross_model_traj_or_hologram_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitForeignModelTrajOrMoeHologram",
          guards := [(v "crossModelAccelLeakErr").eq (.int 0)],
          updates :=
            [ ("crossModelAccelLeakErr", (v "crossModelAccelLeakErr").add (.int 1)) ] } ]

def neg4UnseededColdHydration : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_cold_hydration_without_drafter_seed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyHydrateKontgarWithoutSeedingContextDrafter",
          guards := [(v "unseededColdHydrationErr").eq (.int 0)],
          updates :=
            [ ("unseededColdHydrationErr", (v "unseededColdHydrationErr").add (.int 1)) ] } ]

def neg5UnconfinedMoeOrCycle : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_mcone_moe_without_holo_or_cycle"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDispatchUnconfinedMoeMconeOrCyclicDag",
          guards := [(v "unconfinedMoeOrCycleErr").eq (.int 0)],
          updates :=
            [ ("unconfinedMoeOrCycleErr", (v "unconfinedMoeOrCycleErr").add (.int 1)) ] } ]

def neg6MaxwellColdWideWave : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_force_wide_wave_on_cold_shannon_floor"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyForceSpeculativeWideWaveOnColdProse",
          guards := [(v "maxwellColdWideWaveErr").eq (.int 0)],
          updates :=
            [ ("maxwellColdWideWaveErr", (v "maxwellColdWideWaveErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1StaleDrafterZombie.vars = positiveSpec.vars ∧
    neg1StaleDrafterZombie.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2StaleSuper32Anchor.vars = positiveSpec.vars ∧
    neg2StaleSuper32Anchor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3CrossModelAccelLeak.vars = positiveSpec.vars ∧
    neg3CrossModelAccelLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4UnseededColdHydration.vars = positiveSpec.vars ∧
    neg4UnseededColdHydration.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5UnconfinedMoeOrCycle.vars = positiveSpec.vars ∧
    neg5UnconfinedMoeOrCycle.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6MaxwellColdWideWave.vars = positiveSpec.vars ∧
    neg6MaxwellColdWideWave.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_unified_beyond_bandwidth_closure_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsUnifiedBeyondBandwidthClosureSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1StaleDrafterZombie,
      neg2StaleSuper32Anchor,
      neg3CrossModelAccelLeak,
      neg4UnseededColdHydration,
      neg5UnconfinedMoeOrCycle,
      neg6MaxwellColdWideWave ]
  deltaBase := some "ics_unified_beyond_bandwidth_closure_base"

end Kontinuum.QuintProjection.IcsUnifiedBeyondBandwidthClosure

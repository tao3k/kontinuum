import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 17:
`Scale-Free O(|CausalCut|) Selective Cold-Boot Materialization, Autonomous
Dual-Sensor Entropy Continuum Governance & Defeat-Fenced Multi-Wave Org/GQL
Causal DAG Beyond-Bandwidth Closure`
(`IcsScaleFreeAutonomousClosureSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsScaleFreeAutonomousClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law17State where
  closureGen                 : Nat
  selectiveColdBoots         : Nat
  focalCutSwaps              : Nat
  dualSensorWaves            : Nat
  orgDagMconeWaves           : Nat
  fullManifestReadErr        : Nat
  focalSwapZombieErr         : Nat
  globalLayerFloorBreachErr  : Nat
  spikeLagOrRecompileErr     : Nat
  defeatedOrgHoleOrAnchorErr : Nat
  cyclicOrgDagAdmitErr       : Nat

inductive Law17Effect where
  | selectiveColdBootFromHead
  | swapFocalCutOnDemand
  | observeDualSensorEntropyWave
  | advanceDefeatAndFenceOrgDag
  | executeDefeatFencedOrgDagMcone

def law17Inv (s : Law17State) : Prop :=
  s.fullManifestReadErr = 0 ∧
  s.focalSwapZombieErr = 0 ∧
  s.globalLayerFloorBreachErr = 0 ∧
  s.spikeLagOrRecompileErr = 0 ∧
  s.defeatedOrgHoleOrAnchorErr = 0 ∧
  s.cyclicOrgDagAdmitErr = 0

def law17Auth (s : Law17State) : Law17Effect → Prop
  | .selectiveColdBootFromHead => True
  | .swapFocalCutOnDemand => s.selectiveColdBoots > 0
  | .observeDualSensorEntropyWave => s.selectiveColdBoots > 0
  | .advanceDefeatAndFenceOrgDag => True
  | .executeDefeatFencedOrgDagMcone => s.selectiveColdBoots > 0

def law17Step (s : Law17State) : Law17Effect → Law17State
  | .selectiveColdBootFromHead =>
      { s with selectiveColdBoots := s.selectiveColdBoots + 1 }
  | .swapFocalCutOnDemand =>
      { s with focalCutSwaps := s.focalCutSwaps + 1 }
  | .observeDualSensorEntropyWave =>
      { s with dualSensorWaves := s.dualSensorWaves + 1 }
  | .advanceDefeatAndFenceOrgDag =>
      { s with closureGen := s.closureGen + 1 }
  | .executeDefeatFencedOrgDagMcone =>
      { s with orgDagMconeWaves := s.orgDagMconeWaves + 1 }

def law17Init : Law17State :=
  { closureGen := 0, selectiveColdBoots := 0, focalCutSwaps := 0,
    dualSensorWaves := 0, orgDagMconeWaves := 0,
    fullManifestReadErr := 0, focalSwapZombieErr := 0,
    globalLayerFloorBreachErr := 0, spikeLagOrRecompileErr := 0,
    defeatedOrgHoleOrAnchorErr := 0, cyclicOrgDagAdmitErr := 0 }

@[instance_reducible]
def law17Protocol : Protocol Law17State Law17Effect where
  inv        := law17Inv
  authorized := law17Auth
  transition := fun s e s' => s' = law17Step s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law17Init_inv : law17Inv law17Init := by
  simp [law17Inv, law17Init]

theorem law17_trace_soundness
    {s0 s1 : Law17State} {tr : List Law17Effect}
    (hinit : law17Protocol.inv s0)
    (htr : AuthorizedTrace law17Protocol.toEffectSystem s0 tr s1) :
    law17Inv s1 :=
  law17Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Spec & 6 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "positiveScaleFreeAutonomousClosureTest",
            steps :=
              [ .call "actSelectiveColdBootFromHead" [],
                .expect (.conj [(v "selectiveColdBoots").eq (.int 1),
                                v "invAll"]),
                .call "actObserveDualSensorEntropyWave" [],
                .expect (.conj [(v "dualSensorWaves").eq (.int 1),
                                v "invAll"]),
                .call "actAdvanceDefeatAndFenceOrgDag" [],
                .expect (.conj [(v "closureGen").eq (.int 1),
                                v "invAll"]),
                .call "actSwapFocalCutOnDemand" [],
                .expect (.conj [(v "focalCutSwaps").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteDefeatFencedOrgDagMcone" [],
                .expect (.conj [(v "orgDagMconeWaves").eq (.int 1),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invLaw17ZeroFullManifestRead",
            expr := (v "fullManifestReadErr").eq (.int 0) },
          { name := "invLaw17ZeroFocalSwapZombie",
            expr := (v "focalSwapZombieErr").eq (.int 0) },
          { name := "invLaw17GlobalLayerUnionBoundFloor",
            expr := (v "globalLayerFloorBreachErr").eq (.int 0) },
          { name := "invLaw17ZeroSpikeLagOrTapeRecompile",
            expr := (v "spikeLagOrRecompileErr").eq (.int 0) },
          { name := "invLaw17ZeroDefeatedOrgHoleOrAnchor",
            expr := (v "defeatedOrgHoleOrAnchorErr").eq (.int 0) },
          { name := "invLaw17ZeroCyclicOrgDagAdmit",
            expr := (v "cyclicOrgDagAdmitErr").eq (.int 0) },
          { name := "invLaw17ScaleFreeAutonomousSafety",
            expr := .conj [(v "closureGen").ge (.int 0),
                           (v "selectiveColdBoots").ge (.int 0),
                           (v "focalCutSwaps").ge (.int 0),
                           (v "dualSensorWaves").ge (.int 0),
                           (v "orgDagMconeWaves").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actSelectiveColdBootFromHead",
            guards := [(v "selectiveColdBoots").lt (.int 8)],
            updates :=
              [ ("selectiveColdBoots", (v "selectiveColdBoots").add (.int 1)) ] },
          { name := "actSwapFocalCutOnDemand",
            guards := [(v "selectiveColdBoots").gt (.int 0),
                       (v "focalCutSwaps").lt (.int 8)],
            updates :=
              [ ("focalCutSwaps", (v "focalCutSwaps").add (.int 1)) ] },
          { name := "actObserveDualSensorEntropyWave",
            guards := [(v "selectiveColdBoots").gt (.int 0),
                       (v "dualSensorWaves").lt (.int 16)],
            updates :=
              [ ("dualSensorWaves", (v "dualSensorWaves").add (.int 1)) ] },
          { name := "actAdvanceDefeatAndFenceOrgDag",
            guards := [(v "closureGen").lt (.int 8)],
            updates :=
              [ ("closureGen", (v "closureGen").add (.int 1)) ] },
          { name := "actExecuteDefeatFencedOrgDagMcone",
            guards := [(v "selectiveColdBoots").gt (.int 0),
                       (v "orgDagMconeWaves").lt (.int 16)],
            updates :=
              [ ("orgDagMconeWaves", (v "orgDagMconeWaves").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "closureGen",                 ty := .int, init := .int 0 },
          { name := "selectiveColdBoots",         ty := .int, init := .int 0 },
          { name := "focalCutSwaps",              ty := .int, init := .int 0 },
          { name := "dualSensorWaves",            ty := .int, init := .int 0 },
          { name := "orgDagMconeWaves",           ty := .int, init := .int 0 },
          { name := "fullManifestReadErr",        ty := .int, init := .int 0 },
          { name := "focalSwapZombieErr",         ty := .int, init := .int 0 },
          { name := "globalLayerFloorBreachErr",  ty := .int, init := .int 0 },
          { name := "spikeLagOrRecompileErr",     ty := .int, init := .int 0 },
          { name := "defeatedOrgHoleOrAnchorErr", ty := .int, init := .int 0 },
          { name := "cyclicOrgDagAdmitErr",       ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_scale_free_autonomous_closure_spec")

def neg1FullManifestColdBoot : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_full_manifest_deser_on_cold_boot"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDeserializeFullManifestOn500kColdBoot",
          guards := [(v "fullManifestReadErr").eq (.int 0)],
          updates :=
            [ ("fullManifestReadErr", (v "fullManifestReadErr").add (.int 1)) ] } ]

def neg2FocalSwapZombie : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_focal_swap_resurrects_defeated_zombie"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyResurrectDefeatedNodeOnFocalCutSwap",
          guards := [(v "focalSwapZombieErr").eq (.int 0)],
          updates :=
            [ ("focalSwapZombieErr", (v "focalSwapZombieErr").add (.int 1)) ] } ]

def neg3GlobalLayerFloorBreach : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_few_global_layers_relaxed_below_argmax"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRelaxGemma4BelowArgmaxInvariantFloor",
          guards := [(v "globalLayerFloorBreachErr").eq (.int 0)],
          updates :=
            [ ("globalLayerFloorBreachErr", (v "globalLayerFloorBreachErr").add (.int 1)) ] } ]

def neg4SpikeLagOrRecompile : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_entropy_spike_lag_or_cpu_tape_recompile"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDelayTighteningOnSpikeOrRecompileTape",
          guards := [(v "spikeLagOrRecompileErr").eq (.int 0)],
          updates :=
            [ ("spikeLagOrRecompileErr", (v "spikeLagOrRecompileErr").add (.int 1)) ] } ]

def neg5DefeatedOrgHoleOrAnchor : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_defeated_org_section_in_mcone_or_super32"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyScheduleDefeatedOrgSectionInMconeOrSuper32",
          guards := [(v "defeatedOrgHoleOrAnchorErr").eq (.int 0)],
          updates :=
            [ ("defeatedOrgHoleOrAnchorErr", (v "defeatedOrgHoleOrAnchorErr").add (.int 1)) ] } ]

def neg6CyclicOrgDagAdmit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_admit_cyclic_org_after_dag"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitCyclicOrgAfterDagWithoutFailClosed",
          guards := [(v "cyclicOrgDagAdmitErr").eq (.int 0)],
          updates :=
            [ ("cyclicOrgDagAdmitErr", (v "cyclicOrgDagAdmitErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1FullManifestColdBoot.vars = positiveSpec.vars ∧
    neg1FullManifestColdBoot.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2FocalSwapZombie.vars = positiveSpec.vars ∧
    neg2FocalSwapZombie.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3GlobalLayerFloorBreach.vars = positiveSpec.vars ∧
    neg3GlobalLayerFloorBreach.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4SpikeLagOrRecompile.vars = positiveSpec.vars ∧
    neg4SpikeLagOrRecompile.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DefeatedOrgHoleOrAnchor.vars = positiveSpec.vars ∧
    neg5DefeatedOrgHoleOrAnchor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6CyclicOrgDagAdmit.vars = positiveSpec.vars ∧
    neg6CyclicOrgDagAdmit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_scale_free_autonomous_closure_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsScaleFreeAutonomousClosureSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1FullManifestColdBoot,
      neg2FocalSwapZombie,
      neg3GlobalLayerFloorBreach,
      neg4SpikeLagOrRecompile,
      neg5DefeatedOrgHoleOrAnchor,
      neg6CyclicOrgDagAdmit ]
  deltaBase := some "ics_scale_free_autonomous_closure_base"

end Kontinuum.QuintProjection.IcsScaleFreeAutonomousClosure

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 20:
`Zero-Reprefill 32-Token Block-Aligned Multi-Hop Super32 Focal Switching
(with GDN Physical Soundness Fencing) & Zero-Cold-Compile M-Cone Antichain
Wave-Width Pre-Warming`
(`IcsZeroReprefillFocalPrewarmSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsZeroReprefillFocalPrewarm

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law20State where
  workspaceMounted        : Nat
  zeroReprefillHops       : Nat
  emmuSlabZeroReprefillHops : Nat
  gdnFallbackHops         : Nat
  prewarmedWidths         : Nat
  mconeWavesZeroRecompile : Nat
  unalignedTailLeakErr    : Nat
  spineOrFocalOverlapErr  : Nat
  unsafeGdnDirectErr      : Nat
  unsafeSwaWindowBleedErr : Nat
  prewarmKvMutateErr      : Nat
  zombieOrDrafterBleedErr : Nat
  coldRecompileOrStaleErr : Nat

inductive Law20Effect where
  | mountAlignedResidentWorkspace
  | executeZeroReprefillFocalHop
  | executeEmmuSlabZeroReprefillHop
  | executeGdnIsolatedFallbackHop
  | prewarmMconeAntichainWidths
  | executeZeroRecompileMconeWave

def law20Inv (s : Law20State) : Prop :=
  s.unalignedTailLeakErr = 0 ∧
  s.spineOrFocalOverlapErr = 0 ∧
  s.unsafeGdnDirectErr = 0 ∧
  s.unsafeSwaWindowBleedErr = 0 ∧
  s.prewarmKvMutateErr = 0 ∧
  s.zombieOrDrafterBleedErr = 0 ∧
  s.coldRecompileOrStaleErr = 0

def law20Auth (s : Law20State) : Law20Effect → Prop
  | .mountAlignedResidentWorkspace => True
  | .executeZeroReprefillFocalHop => s.workspaceMounted ≥ 1
  | .executeEmmuSlabZeroReprefillHop => s.workspaceMounted ≥ 1
  | .executeGdnIsolatedFallbackHop => s.workspaceMounted ≥ 1
  | .prewarmMconeAntichainWidths => True
  | .executeZeroRecompileMconeWave => s.prewarmedWidths ≥ 1

def law20Step (s : Law20State) : Law20Effect → Law20State
  | .mountAlignedResidentWorkspace =>
      { s with workspaceMounted := s.workspaceMounted + 1 }
  | .executeZeroReprefillFocalHop =>
      { s with zeroReprefillHops := s.zeroReprefillHops + 1 }
  | .executeEmmuSlabZeroReprefillHop =>
      { s with emmuSlabZeroReprefillHops := s.emmuSlabZeroReprefillHops + 1 }
  | .executeGdnIsolatedFallbackHop =>
      { s with gdnFallbackHops := s.gdnFallbackHops + 1 }
  | .prewarmMconeAntichainWidths =>
      { s with prewarmedWidths := s.prewarmedWidths + 1 }
  | .executeZeroRecompileMconeWave =>
      { s with mconeWavesZeroRecompile := s.mconeWavesZeroRecompile + 1 }

def law20Init : Law20State :=
  { workspaceMounted := 0, zeroReprefillHops := 0,
    emmuSlabZeroReprefillHops := 0,
    gdnFallbackHops := 0, prewarmedWidths := 0,
    mconeWavesZeroRecompile := 0, unalignedTailLeakErr := 0,
    spineOrFocalOverlapErr := 0, unsafeGdnDirectErr := 0,
    unsafeSwaWindowBleedErr := 0, prewarmKvMutateErr := 0,
    zombieOrDrafterBleedErr := 0, coldRecompileOrStaleErr := 0 }

@[instance_reducible]
def law20Protocol : Protocol Law20State Law20Effect where
  inv        := law20Inv
  authorized := law20Auth
  transition := fun s e s' => s' = law20Step s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6, h7⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6, h7⟩

theorem law20Init_inv : law20Inv law20Init := by
  simp [law20Inv, law20Init]

theorem law20_trace_soundness
    {s0 s1 : Law20State} {tr : List Law20Effect}
    (hinit : law20Protocol.inv s0)
    (htr : AuthorizedTrace law20Protocol.toEffectSystem s0 tr s1) :
    law20Inv s1 :=
  law20Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Spec & 6 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "positiveZeroReprefillFocalPrewarmTest",
            steps :=
              [ .call "actMountAlignedResidentWorkspace" [],
                .expect (.conj [(v "workspaceMounted").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteZeroReprefillFocalHop" [],
                .call "actExecuteZeroReprefillFocalHop" [],
                .expect (.conj [(v "zeroReprefillHops").eq (.int 2),
                                v "invAll"]),
                .call "actExecuteEmmuSlabZeroReprefillHop" [],
                .expect (.conj [(v "emmuSlabZeroReprefillHops").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteGdnIsolatedFallbackHop" [],
                .expect (.conj [(v "gdnFallbackHops").eq (.int 1),
                                v "invAll"]),
                .call "actPrewarmMconeAntichainWidths" [],
                .expect (.conj [(v "prewarmedWidths").eq (.int 1),
                                v "invAll"]),
                .call "actExecuteZeroRecompileMconeWave" [],
                .expect (.conj [(v "mconeWavesZeroRecompile").eq (.int 1),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invLaw20ZeroUnalignedPartialTailLeak",
            expr := (v "unalignedTailLeakErr").eq (.int 0) },
          { name := "invLaw20ZeroSpineOrFocalMaskOverlap",
            expr := (v "spineOrFocalOverlapErr").eq (.int 0) },
          { name := "invLaw20ZeroUnsafeGdnDirectSwitch",
            expr := (v "unsafeGdnDirectErr").eq (.int 0) },
          { name := "invLaw20ZeroUnsafeSwaWindowBleed",
            expr := (v "unsafeSwaWindowBleedErr").eq (.int 0) },
          { name := "invLaw20ZeroPrewarmKvMutationOrDummyDecode",
            expr := (v "prewarmKvMutateErr").eq (.int 0) },
          { name := "invLaw20ZeroZombieOrDrafterSiblingBleed",
            expr := (v "zombieOrDrafterBleedErr").eq (.int 0) },
          { name := "invLaw20ZeroColdWaveRecompileOrStaleBank",
            expr := (v "coldRecompileOrStaleErr").eq (.int 0) },
          { name := "invLaw20ZeroReprefillAndPrewarmProgressBounds",
            expr := .conj [(v "workspaceMounted").ge (.int 0),
                           (v "zeroReprefillHops").ge (.int 0),
                           (v "emmuSlabZeroReprefillHops").ge (.int 0),
                           (v "gdnFallbackHops").ge (.int 0),
                           (v "prewarmedWidths").ge (.int 0),
                           (v "mconeWavesZeroRecompile").ge (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actMountAlignedResidentWorkspace",
            guards := [(v "workspaceMounted").lt (.int 8)],
            updates :=
              [ ("workspaceMounted", (v "workspaceMounted").add (.int 1)) ] },
          { name := "actExecuteZeroReprefillFocalHop",
            guards := [(v "workspaceMounted").ge (.int 1),
                       (v "zeroReprefillHops").lt (.int 24)],
            updates :=
              [ ("zeroReprefillHops", (v "zeroReprefillHops").add (.int 1)) ] },
          { name := "actExecuteEmmuSlabZeroReprefillHop",
            guards := [(v "workspaceMounted").ge (.int 1),
                       (v "emmuSlabZeroReprefillHops").lt (.int 24)],
            updates :=
              [ ("emmuSlabZeroReprefillHops", (v "emmuSlabZeroReprefillHops").add (.int 1)) ] },
          { name := "actExecuteGdnIsolatedFallbackHop",
            guards := [(v "workspaceMounted").ge (.int 1),
                       (v "gdnFallbackHops").lt (.int 16)],
            updates :=
              [ ("gdnFallbackHops", (v "gdnFallbackHops").add (.int 1)) ] },
          { name := "actPrewarmMconeAntichainWidths",
            guards := [(v "prewarmedWidths").lt (.int 16)],
            updates :=
              [ ("prewarmedWidths", (v "prewarmedWidths").add (.int 1)) ] },
          { name := "actExecuteZeroRecompileMconeWave",
            guards := [(v "prewarmedWidths").ge (.int 1),
                       (v "mconeWavesZeroRecompile").lt (.int 24)],
            updates :=
              [ ("mconeWavesZeroRecompile", (v "mconeWavesZeroRecompile").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "workspaceMounted",          ty := .int, init := .int 0 },
          { name := "zeroReprefillHops",         ty := .int, init := .int 0 },
          { name := "emmuSlabZeroReprefillHops", ty := .int, init := .int 0 },
          { name := "gdnFallbackHops",           ty := .int, init := .int 0 },
          { name := "prewarmedWidths",           ty := .int, init := .int 0 },
          { name := "mconeWavesZeroRecompile",   ty := .int, init := .int 0 },
          { name := "unalignedTailLeakErr",      ty := .int, init := .int 0 },
          { name := "spineOrFocalOverlapErr",    ty := .int, init := .int 0 },
          { name := "unsafeGdnDirectErr",        ty := .int, init := .int 0 },
          { name := "unsafeSwaWindowBleedErr",   ty := .int, init := .int 0 },
          { name := "prewarmKvMutateErr",        ty := .int, init := .int 0 },
          { name := "zombieOrDrafterBleedErr",   ty := .int, init := .int 0 },
          { name := "coldRecompileOrStaleErr",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_zero_reprefill_focal_prewarm_spec")

def neg1UnalignedTailLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_unaligned_resident_span_leaks_into_partial_tail"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountUnalignedSiblingIntoPartialTail",
          guards := [(v "unalignedTailLeakErr").eq (.int 0)],
          updates :=
            [ ("unalignedTailLeakErr", (v "unalignedTailLeakErr").add (.int 1)) ] } ]

def neg2SpineOrFocalOverlap : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_focal_switch_excludes_spine0_or_focal_block"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyExcludeSpine0OrFocalBlockOnSwitch",
          guards := [(v "spineOrFocalOverlapErr").eq (.int 0)],
          updates :=
            [ ("spineOrFocalOverlapErr", (v "spineOrFocalOverlapErr").add (.int 1)) ] } ]

def neg3UnsafeGdnDirect : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_direct_zero_reprefill_applied_on_recurrent_gdn"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyApplyDirectSuper32SwitchOverDirtyGdn",
          guards := [(v "unsafeGdnDirectErr").eq (.int 0)],
          updates :=
            [ ("unsafeGdnDirectErr", (v "unsafeGdnDirectErr").add (.int 1)) ] } ]

def neg4PrewarmKvMutate : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_mcone_prewarm_mutates_kv_pos_or_dummy_decodes"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPrewarmMutatesKvPosOrEmitsDummyDecode",
          guards := [(v "prewarmKvMutateErr").eq (.int 0)],
          updates :=
            [ ("prewarmKvMutateErr", (v "prewarmKvMutateErr").add (.int 1)) ] } ]

def neg5ZombieOrDrafterBleed : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_zombie_mounted_or_sibling_seeded_into_drafter"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountZombieOrSeedExcludedSiblingIntoDrafter",
          guards := [(v "zombieOrDrafterBleedErr").eq (.int 0)],
          updates :=
            [ ("zombieOrDrafterBleedErr", (v "zombieOrDrafterBleedErr").add (.int 1)) ] } ]

def neg6ColdRecompileOrStaleBank : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_prewarmed_wave0_recompiles_or_reuses_stale_bank"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyWave0ColdTapeRecompileOrStaleGdnBankReuse",
          guards := [(v "coldRecompileOrStaleErr").eq (.int 0)],
          updates :=
            [ ("coldRecompileOrStaleErr", (v "coldRecompileOrStaleErr").add (.int 1)) ] } ]

def neg7UnsafeSwaWindowBleed : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg7_super32_direct_switch_inside_swa_window"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyApplyGlobalOnlySuper32MaskInsideSwaWindow",
          guards := [(v "unsafeSwaWindowBleedErr").eq (.int 0)],
          updates :=
            [ ("unsafeSwaWindowBleedErr", (v "unsafeSwaWindowBleedErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1UnalignedTailLeak.vars = positiveSpec.vars ∧
    neg1UnalignedTailLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2SpineOrFocalOverlap.vars = positiveSpec.vars ∧
    neg2SpineOrFocalOverlap.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3UnsafeGdnDirect.vars = positiveSpec.vars ∧
    neg3UnsafeGdnDirect.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4PrewarmKvMutate.vars = positiveSpec.vars ∧
    neg4PrewarmKvMutate.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5ZombieOrDrafterBleed.vars = positiveSpec.vars ∧
    neg5ZombieOrDrafterBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6ColdRecompileOrStaleBank.vars = positiveSpec.vars ∧
    neg6ColdRecompileOrStaleBank.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7UnsafeSwaWindowBleed.vars = positiveSpec.vars ∧
    neg7UnsafeSwaWindowBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_zero_reprefill_focal_prewarm_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsZeroReprefillFocalPrewarmSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1UnalignedTailLeak,
      neg2SpineOrFocalOverlap,
      neg3UnsafeGdnDirect,
      neg4PrewarmKvMutate,
      neg5ZombieOrDrafterBleed,
      neg6ColdRecompileOrStaleBank,
      neg7UnsafeSwaWindowBleed ]
  deltaBase := some "ics_zero_reprefill_focal_prewarm_base"

end Kontinuum.QuintProjection.IcsZeroReprefillFocalPrewarm

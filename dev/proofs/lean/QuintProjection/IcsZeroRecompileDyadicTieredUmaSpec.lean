import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 21:
`True End-to-End tape_rec = 0 Invariant-Buffer Dyadic Prefill (<= 64) &
Mode-Tagged CertifiedSuper32 Transitions + Tiered Beyond-SWA Zero-DMA-Copy
Super32 / UMA-Bounded LRU EMUU-KV Slab Focal Switching`
(`IcsZeroRecompileDyadicTieredUmaSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsZeroRecompileDyadicTieredUma

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law21State where
  prewarmedComplete       : Nat
  dyadicPrefillWaves      : Nat
  mconeZeroRecompileWaves : Nat
  arm1BeyondSwaHops       : Nat
  arm2UmaSlabHits         : Nat
  arm2UmaSlabEvicts       : Nat
  arm3GdnFallbacks        : Nat
  activeSlabUnits         : Nat
  maxSlabUnits            : Nat
  allocatedSlabUnits      : Nat
  freedSlabUnits          : Nat
  denseMtmpChurnErr       : Nat
  super32CacheWipeErr     : Nat
  unchunkedPrefillErr     : Nat
  unsafeSwaBleedErr       : Nat
  umaBudgetOverflowErr    : Nat
  slabLeakOrActiveEvictErr : Nat
  weakCertFloorErr        : Nat

inductive Law21Effect where
  | prewarmCompleteDyadicAndSplitK
  | executeDyadicPrefillTile
  | executeZeroRecompileMconeWave
  | executeArm1BeyondSwaSuper32Hop
  | executeArm2UmaSlabHit
  | executeArm2UmaSlabEvictAndCapture
  | executeArm3GdnFallback

def law21Inv (s : Law21State) : Prop :=
  s.activeSlabUnits ≤ s.maxSlabUnits ∧
  s.allocatedSlabUnits = s.activeSlabUnits + s.freedSlabUnits ∧
  s.denseMtmpChurnErr = 0 ∧
  s.super32CacheWipeErr = 0 ∧
  s.unchunkedPrefillErr = 0 ∧
  s.unsafeSwaBleedErr = 0 ∧
  s.umaBudgetOverflowErr = 0 ∧
  s.slabLeakOrActiveEvictErr = 0 ∧
  s.weakCertFloorErr = 0

def law21Auth (s : Law21State) : Law21Effect → Prop
  | .prewarmCompleteDyadicAndSplitK => True
  | .executeDyadicPrefillTile => s.prewarmedComplete ≥ 1
  | .executeZeroRecompileMconeWave => s.prewarmedComplete ≥ 1
  | .executeArm1BeyondSwaSuper32Hop => True
  | .executeArm2UmaSlabHit => s.activeSlabUnits ≥ 1
  | .executeArm2UmaSlabEvictAndCapture => s.maxSlabUnits ≥ 1
  | .executeArm3GdnFallback => True

def law21Step (s : Law21State) : Law21Effect → Law21State
  | .prewarmCompleteDyadicAndSplitK =>
      { s with prewarmedComplete := s.prewarmedComplete + 1 }
  | .executeDyadicPrefillTile =>
      { s with dyadicPrefillWaves := s.dyadicPrefillWaves + 1 }
  | .executeZeroRecompileMconeWave =>
      { s with mconeZeroRecompileWaves := s.mconeZeroRecompileWaves + 1 }
  | .executeArm1BeyondSwaSuper32Hop =>
      { s with arm1BeyondSwaHops := s.arm1BeyondSwaHops + 1 }
  | .executeArm2UmaSlabHit =>
      { s with arm2UmaSlabHits := s.arm2UmaSlabHits + 1 }
  | .executeArm2UmaSlabEvictAndCapture =>
      if s.activeSlabUnits < s.maxSlabUnits then
        { s with
          activeSlabUnits := s.activeSlabUnits + 1,
          allocatedSlabUnits := s.allocatedSlabUnits + 1 }
      else
        { s with
          arm2UmaSlabEvicts := s.arm2UmaSlabEvicts + 1,
          freedSlabUnits := s.freedSlabUnits + 1,
          allocatedSlabUnits := s.allocatedSlabUnits + 1 }
  | .executeArm3GdnFallback =>
      { s with arm3GdnFallbacks := s.arm3GdnFallbacks + 1 }

def law21Init : Law21State :=
  { prewarmedComplete := 0, dyadicPrefillWaves := 0,
    mconeZeroRecompileWaves := 0, arm1BeyondSwaHops := 0,
    arm2UmaSlabHits := 0, arm2UmaSlabEvicts := 0,
    arm3GdnFallbacks := 0, activeSlabUnits := 0, maxSlabUnits := 3,
    allocatedSlabUnits := 0, freedSlabUnits := 0,
    denseMtmpChurnErr := 0, super32CacheWipeErr := 0,
    unchunkedPrefillErr := 0, unsafeSwaBleedErr := 0,
    umaBudgetOverflowErr := 0, slabLeakOrActiveEvictErr := 0,
    weakCertFloorErr := 0 }

@[instance_reducible]
def law21Protocol : Protocol Law21State Law21Effect where
  inv        := law21Inv
  authorized := law21Auth
  transition := fun s e s' => s' = law21Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩
    cases e with
    | prewarmCompleteDyadicAndSplitK => exact ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩
    | executeDyadicPrefillTile => exact ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩
    | executeZeroRecompileMconeWave => exact ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩
    | executeArm1BeyondSwaSuper32Hop => exact ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩
    | executeArm2UmaSlabHit => exact ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩
    | executeArm2UmaSlabEvictAndCapture =>
        simp only [law21Step, law21Inv]
        split
        · next hLt => dsimp only; exact ⟨by omega, by omega, h1, h2, h3, h4, h5, h6, h7⟩
        · dsimp only; exact ⟨hBud, by omega, h1, h2, h3, h4, h5, h6, h7⟩
    | executeArm3GdnFallback => exact ⟨hBud, hCons, h1, h2, h3, h4, h5, h6, h7⟩

theorem law21Init_inv : law21Inv law21Init := by
  refine ⟨by decide, by decide, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law21_trace_soundness
    {s0 s1 : Law21State} {tr : List Law21Effect}
    (hinit : law21Protocol.inv s0)
    (htr : AuthorizedTrace law21Protocol.toEffectSystem s0 tr s1) :
    law21Inv s1 :=
  law21Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "endToEndZeroRecompileAndTieredUmaWitnessTest",
            steps :=
              [ .call "prewarmCompleteDyadicAndSplitK" [],
                .call "executeDyadicPrefillTile" [],
                .call "executeZeroRecompileMconeWave" [],
                .call "executeArm1BeyondSwaSuper32Hop" [],
                .call "executeArm2UmaSlabCaptureWithinBudget" [],
                .call "executeArm2UmaSlabHit" [],
                .call "executeArm2UmaSlabCaptureWithinBudget" [],
                .call "executeArm2UmaSlabCaptureWithinBudget" [],
                .call "executeArm2UmaSlabLruEvictAndCapture" [],
                .call "executeArm3GdnFallback" [],
                .expect (.conj [(v "mconeZeroRecompileWaves").ge (.int 1),
                                (v "arm1BeyondSwaHops").ge (.int 1),
                                (v "arm2UmaSlabEvicts").ge (.int 1),
                                (v "allocatedSlabUnits").eq ((v "activeSlabUnits").add (v "freedSlabUnits")),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invUmaSlabBudgetBounded",
            expr := (v "activeSlabUnits").le (v "maxSlabUnits") },
          { name := "invZeroSlabMemoryLeak",
            expr := (v "allocatedSlabUnits").eq ((v "activeSlabUnits").add (v "freedSlabUnits")) },
          { name := "invZeroDenseMtmpChurn",
            expr := (v "denseMtmpChurnErr").eq (.int 0) },
          { name := "invZeroSuper32CacheWipe",
            expr := (v "super32CacheWipeErr").eq (.int 0) },
          { name := "invZeroUnchunkedPrefillMiss",
            expr := (v "unchunkedPrefillErr").eq (.int 0) },
          { name := "invZeroUnsafeSwaBleed",
            expr := (v "unsafeSwaBleedErr").eq (.int 0) },
          { name := "invZeroUmaBudgetOverflow",
            expr := (v "umaBudgetOverflowErr").eq (.int 0) },
          { name := "invZeroSlabLeakOrActiveEvict",
            expr := (v "slabLeakOrActiveEvictErr").eq (.int 0) },
          { name := "invZeroWeakCertFloor",
            expr := (v "weakCertFloorErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "prewarmCompleteDyadicAndSplitK",
            guards := [(v "prewarmedComplete").lt (.int 4)],
            updates :=
              [ ("prewarmedComplete", (v "prewarmedComplete").add (.int 1)) ] },
          { name := "executeDyadicPrefillTile",
            guards :=
              [ (v "prewarmedComplete").ge (.int 1),
                (v "dyadicPrefillWaves").lt (.int 12) ],
            updates :=
              [ ("dyadicPrefillWaves", (v "dyadicPrefillWaves").add (.int 1)) ] },
          { name := "executeZeroRecompileMconeWave",
            guards :=
              [ (v "prewarmedComplete").ge (.int 1),
                (v "mconeZeroRecompileWaves").lt (.int 12) ],
            updates :=
              [ ("mconeZeroRecompileWaves", (v "mconeZeroRecompileWaves").add (.int 1)) ] },
          { name := "executeArm1BeyondSwaSuper32Hop",
            guards := [(v "arm1BeyondSwaHops").lt (.int 12)],
            updates :=
              [ ("arm1BeyondSwaHops", (v "arm1BeyondSwaHops").add (.int 1)) ] },
          { name := "executeArm2UmaSlabHit",
            guards :=
              [ (v "activeSlabUnits").ge (.int 1),
                (v "arm2UmaSlabHits").lt (.int 12) ],
            updates :=
              [ ("arm2UmaSlabHits", (v "arm2UmaSlabHits").add (.int 1)) ] },
          { name := "executeArm2UmaSlabCaptureWithinBudget",
            guards :=
              [ (v "activeSlabUnits").lt (v "maxSlabUnits"),
                (v "allocatedSlabUnits").lt (.int 20) ],
            updates :=
              [ ("activeSlabUnits", (v "activeSlabUnits").add (.int 1)),
                ("allocatedSlabUnits", (v "allocatedSlabUnits").add (.int 1)) ] },
          { name := "executeArm2UmaSlabLruEvictAndCapture",
            guards :=
              [ (v "activeSlabUnits").eq (v "maxSlabUnits"),
                (v "arm2UmaSlabEvicts").lt (.int 12),
                (v "allocatedSlabUnits").lt (.int 20) ],
            updates :=
              [ ("arm2UmaSlabEvicts", (v "arm2UmaSlabEvicts").add (.int 1)),
                ("freedSlabUnits", (v "freedSlabUnits").add (.int 1)),
                ("allocatedSlabUnits", (v "allocatedSlabUnits").add (.int 1)) ] },
          { name := "executeArm3GdnFallback",
            guards := [(v "arm3GdnFallbacks").lt (.int 8)],
            updates :=
              [ ("arm3GdnFallbacks", (v "arm3GdnFallbacks").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "prewarmedComplete",       ty := .int, init := .int 0 },
          { name := "dyadicPrefillWaves",      ty := .int, init := .int 0 },
          { name := "mconeZeroRecompileWaves", ty := .int, init := .int 0 },
          { name := "arm1BeyondSwaHops",       ty := .int, init := .int 0 },
          { name := "arm2UmaSlabHits",         ty := .int, init := .int 0 },
          { name := "arm2UmaSlabEvicts",       ty := .int, init := .int 0 },
          { name := "arm3GdnFallbacks",        ty := .int, init := .int 0 },
          { name := "activeSlabUnits",         ty := .int, init := .int 0 },
          { name := "maxSlabUnits",            ty := .int, init := .int 3 },
          { name := "allocatedSlabUnits",      ty := .int, init := .int 0 },
          { name := "freedSlabUnits",          ty := .int, init := .int 0 },
          { name := "denseMtmpChurnErr",       ty := .int, init := .int 0 },
          { name := "super32CacheWipeErr",     ty := .int, init := .int 0 },
          { name := "unchunkedPrefillErr",     ty := .int, init := .int 0 },
          { name := "unsafeSwaBleedErr",       ty := .int, init := .int 0 },
          { name := "umaBudgetOverflowErr",    ty := .int, init := .int 0 },
          { name := "slabLeakOrActiveEvictErr", ty := .int, init := .int 0 },
          { name := "weakCertFloorErr",        ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_zero_recompile_dyadic_tiered_uma_spec")

def neg1DenseMtmpChurn : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_dense_model_reallocates_moe_tmp_buf"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDenseModelReallocatesUnusedMoeTmpBuf",
          guards := [(v "denseMtmpChurnErr").eq (.int 0)],
          updates :=
            [ ("denseMtmpChurnErr", (v "denseMtmpChurnErr").add (.int 1)) ] } ]

def neg2Super32CacheWipe : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_super32_splitk_or_linb1_wipes_tape_cache"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySuper32InvalidatesWholeTapeCacheOnTransition",
          guards := [(v "super32CacheWipeErr").eq (.int 0)],
          updates :=
            [ ("super32CacheWipeErr", (v "super32CacheWipeErr").add (.int 1)) ] } ]

def neg3UnchunkedPrefillMiss : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_unchunked_gt64_prefill_causes_cold_recompile"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySubmitUnchunked395TokenPrefillPast64Cap",
          guards := [(v "unchunkedPrefillErr").eq (.int 0)],
          updates :=
            [ ("unchunkedPrefillErr", (v "unchunkedPrefillErr").add (.int 1)) ] } ]

def neg4UnsafeSwaNearFrontier : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_near_frontier_swa_uses_global_only_arm1"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyUseGlobalOnlySuper32WhenMinExclDistLtSwaWindow",
          guards := [(v "unsafeSwaBleedErr").eq (.int 0)],
          updates :=
            [ ("unsafeSwaBleedErr", (v "unsafeSwaBleedErr").add (.int 1)) ] } ]

def neg5UmaBudgetOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_admit_emmu_slab_without_eviction_overflows_uma"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitSlabPastMaxUmaCapWithoutEviction",
          guards := [(v "umaBudgetOverflowErr").eq (.int 0)],
          updates :=
            [ ("activeSlabUnits", (v "maxSlabUnits").add (.int 1)),
              ("umaBudgetOverflowErr", (v "umaBudgetOverflowErr").add (.int 1)) ] } ]

def neg6SlabLeakOrActiveEvict : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_evict_slab_leaks_gpu_vram_or_evicts_active_focal"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyEvictWithoutFreeingGpuSlabBuffer",
          guards := [(v "slabLeakOrActiveEvictErr").eq (.int 0)],
          updates :=
            [ ("allocatedSlabUnits", (v "allocatedSlabUnits").add (.int 1)),
              ("slabLeakOrActiveEvictErr", (v "slabLeakOrActiveEvictErr").add (.int 1)) ] } ]

def neg7WeakCertFloor : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg7_weak_bounded_kl_cert_on_gemma_5_global"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDowngradeLGlobalLe5BelowArgmaxFloor",
          guards := [(v "weakCertFloorErr").eq (.int 0)],
          updates :=
            [ ("weakCertFloorErr", (v "weakCertFloorErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1DenseMtmpChurn.vars = positiveSpec.vars ∧
    neg1DenseMtmpChurn.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2Super32CacheWipe.vars = positiveSpec.vars ∧
    neg2Super32CacheWipe.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3UnchunkedPrefillMiss.vars = positiveSpec.vars ∧
    neg3UnchunkedPrefillMiss.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4UnsafeSwaNearFrontier.vars = positiveSpec.vars ∧
    neg4UnsafeSwaNearFrontier.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5UmaBudgetOverflow.vars = positiveSpec.vars ∧
    neg5UmaBudgetOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6SlabLeakOrActiveEvict.vars = positiveSpec.vars ∧
    neg6SlabLeakOrActiveEvict.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7WeakCertFloor.vars = positiveSpec.vars ∧
    neg7WeakCertFloor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_zero_recompile_dyadic_tiered_uma_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsZeroRecompileDyadicTieredUmaSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DenseMtmpChurn,
      neg2Super32CacheWipe,
      neg3UnchunkedPrefillMiss,
      neg4UnsafeSwaNearFrontier,
      neg5UmaBudgetOverflow,
      neg6SlabLeakOrActiveEvict,
      neg7WeakCertFloor ]
  deltaBase := some "ics_zero_recompile_dyadic_tiered_uma_base"

end Kontinuum.QuintProjection.IcsZeroRecompileDyadicTieredUma

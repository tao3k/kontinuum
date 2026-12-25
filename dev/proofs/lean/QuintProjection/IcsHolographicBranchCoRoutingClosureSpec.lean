import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 38:
Holographic Branch-KV Closure, Context-Scoped Trace-JIT Co-Routing,
Zero-Thrash Rate-Capped MoE Promotion & High-Occupancy Grouped `Q4_0` Tiling
(`IcsHolographicBranchCoRoutingClosureSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsHolographicBranchCoRoutingClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure HcTraceState where
  liveBranches        : Nat
  maxBranches         : Nat
  liveCacheMib        : Nat
  maxCacheMib         : Nat
  allocBundles        : Nat
  freedBundles        : Nat
  liveEpoch           : Nat
  wavePromotes        : Nat
  maxWavePromotes     : Nat
  wiredMib            : Nat
  umaBudgetMib        : Nat
  completedEpoch      : Nat
  submitEpoch         : Nat
  staleBranchHitErr   : Nat
  foldMaskMismatchErr : Nat
  umaOverflowErr      : Nat
  turnZeroCollideErr  : Nat
  staleScopeHitErr    : Nat
  singleWaveThrashErr : Nat
  waveCapBreachErr    : Nat
  inflightEvictErr    : Nat

inductive HcEffect where
  | insertBranchBundle
  | evictLruBranchBundle
  | blitMountCachedBranch
  | bumpEpochFlushCache
  | scopedTraceW16Wave
  | budgetedMoePromote
  | affinityPrewarmAdvise
  | completeGpuEpoch

def hcInv (s : HcTraceState) : Prop :=
  s.liveBranches ≤ s.maxBranches ∧
  s.liveCacheMib ≤ s.maxCacheMib ∧
  s.freedBundles + s.liveBranches = s.allocBundles ∧
  s.wavePromotes ≤ s.maxWavePromotes ∧
  s.wiredMib ≤ s.umaBudgetMib ∧
  s.completedEpoch ≤ s.submitEpoch ∧
  s.staleBranchHitErr = 0 ∧
  s.foldMaskMismatchErr = 0 ∧
  s.umaOverflowErr = 0 ∧
  s.turnZeroCollideErr = 0 ∧
  s.staleScopeHitErr = 0 ∧
  s.singleWaveThrashErr = 0 ∧
  s.waveCapBreachErr = 0 ∧
  s.inflightEvictErr = 0

def hcAuth (s : HcTraceState) : HcEffect → Prop
  | .insertBranchBundle =>
      s.liveBranches < s.maxBranches ∧ s.liveCacheMib + 32 ≤ s.maxCacheMib
  | .evictLruBranchBundle =>
      s.liveBranches ≥ 1 ∧ s.liveCacheMib ≥ 32
  | .blitMountCachedBranch =>
      s.liveBranches ≥ 1 ∧ s.completedEpoch ≤ s.submitEpoch
  | .bumpEpochFlushCache =>
      True
  | .scopedTraceW16Wave =>
      s.completedEpoch ≤ s.submitEpoch
  | .budgetedMoePromote =>
      s.wavePromotes < s.maxWavePromotes ∧ s.completedEpoch = s.submitEpoch
  | .affinityPrewarmAdvise =>
      s.wiredMib ≤ s.umaBudgetMib
  | .completeGpuEpoch =>
      s.completedEpoch ≤ s.submitEpoch

def hcTransition (s : HcTraceState) : HcEffect → HcTraceState
  | .insertBranchBundle =>
      { s with
        liveBranches := s.liveBranches + 1
        liveCacheMib := s.liveCacheMib + 32
        allocBundles := s.allocBundles + 1 }
  | .evictLruBranchBundle =>
      { s with
        liveBranches := s.liveBranches - 1
        liveCacheMib := s.liveCacheMib - 32
        freedBundles := s.freedBundles + 1 }
  | .blitMountCachedBranch =>
      { s with
        wavePromotes := 0
        submitEpoch  := s.submitEpoch + 1 }
  | .bumpEpochFlushCache =>
      { s with
        liveBranches := 0
        liveCacheMib := 0
        freedBundles := s.freedBundles + s.liveBranches
        liveEpoch    := s.liveEpoch + 1
        wavePromotes := 0 }
  | .scopedTraceW16Wave =>
      { s with
        wavePromotes := 0
        submitEpoch  := s.submitEpoch + 1 }
  | .budgetedMoePromote =>
      { s with
        wavePromotes := s.wavePromotes + 1 }
  | .affinityPrewarmAdvise =>
      s
  | .completeGpuEpoch =>
      { s with
        completedEpoch := s.submitEpoch }

def hcInit : HcTraceState :=
  { liveBranches        := 0
    maxBranches         := 8
    liveCacheMib        := 0
    maxCacheMib         := 256
    allocBundles        := 0
    freedBundles        := 0
    liveEpoch           := 1
    wavePromotes        := 0
    maxWavePromotes     := 4
    wiredMib            := 6602
    umaBudgetMib        := 10325
    completedEpoch      := 0
    submitEpoch         := 0
    staleBranchHitErr   := 0
    foldMaskMismatchErr := 0
    umaOverflowErr      := 0
    turnZeroCollideErr  := 0
    staleScopeHitErr    := 0
    singleWaveThrashErr := 0
    waveCapBreachErr    := 0
    inflightEvictErr    := 0 }

@[instance_reducible]
def hcProtocol : Protocol HcTraceState HcEffect where
  inv := hcInv
  authorized := hcAuth
  transition := fun s e s' => s' = hcTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hBr, hMem, hBal, hWp, hWir, hCmp, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [hcInv, hcTransition, hcAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by omega, by omega, by omega, by omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem hcInit_sound : hcInv hcInit := by
  dsimp only [hcInv, hcInit]
  refine ⟨by omega, by omega, by omega, by omega, by omega, by omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem hcProtocol_trace_soundness
    {s0 s1 : HcTraceState} {tr : List HcEffect}
    (hinit : hcProtocol.inv s0)
    (htr : AuthorizedTrace hcProtocol.toEffectSystem s0 tr s1) :
    hcInv s1 :=
  hcProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathHolographicBranchCoRoutingClosureRun",
            steps :=
              [ .call "insertBranchBundle" [],
                .call "insertBranchBundle" [],
                .call "affinityPrewarmAdvise" [],
                .call "blitMountCachedBranch" [],
                .call "completeGpuEpoch" [],
                .call "scopedTraceW16Wave" [],
                .call "completeGpuEpoch" [],
                .call "budgetedMoePromote" [],
                .call "evictLruBranchBundle" [],
                .call "bumpEpochFlushCache" [],
                .expect (.conj
                  [ (v "liveBranches").eq (.int 0),
                    (v "liveCacheMib").eq (.int 0),
                    (v "freedBundles").eq (v "allocBundles"),
                    (v "wavePromotes").le (v "maxWavePromotes"),
                    (v "wiredMib").le (v "umaBudgetMib"),
                    (v "completedEpoch").eq (v "submitEpoch"),
                    (v "staleBranchHitErr").eq (.int 0),
                    (v "foldMaskMismatchErr").eq (.int 0),
                    (v "umaOverflowErr").eq (.int 0),
                    (v "turnZeroCollideErr").eq (.int 0),
                    (v "staleScopeHitErr").eq (.int 0),
                    (v "singleWaveThrashErr").eq (.int 0),
                    (v "waveCapBreachErr").eq (.int 0),
                    (v "inflightEvictErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "hcBranchUmaAndPromotionInv",
            expr := .conj
              [ (v "liveBranches").le (v "maxBranches"),
                (v "liveCacheMib").le (v "maxCacheMib"),
                ((v "freedBundles").add (v "liveBranches")).eq (v "allocBundles"),
                (v "wavePromotes").le (v "maxWavePromotes"),
                (v "wiredMib").le (v "umaBudgetMib"),
                (v "completedEpoch").le (v "submitEpoch") ] },
          { name := "zeroHcFaultsInv",
            expr := .conj
              [ (v "staleBranchHitErr").eq (.int 0),
                (v "foldMaskMismatchErr").eq (.int 0),
                (v "umaOverflowErr").eq (.int 0),
                (v "turnZeroCollideErr").eq (.int 0),
                (v "staleScopeHitErr").eq (.int 0),
                (v "singleWaveThrashErr").eq (.int 0),
                (v "waveCapBreachErr").eq (.int 0),
                (v "inflightEvictErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "insertBranchBundle",
            guards :=
              [ (v "liveBranches").lt (v "maxBranches"),
                ((v "liveCacheMib").add (.int 32)).le (v "maxCacheMib") ],
            updates :=
              [ ("liveBranches", (v "liveBranches").add (.int 1)),
                ("liveCacheMib", (v "liveCacheMib").add (.int 32)),
                ("allocBundles", (v "allocBundles").add (.int 1)) ] },
          { name := "evictLruBranchBundle",
            guards :=
              [ (v "liveBranches").ge (.int 1),
                (v "liveCacheMib").ge (.int 32) ],
            updates :=
              [ ("liveBranches", (v "liveBranches").sub (.int 1)),
                ("liveCacheMib", (v "liveCacheMib").sub (.int 32)),
                ("freedBundles", (v "freedBundles").add (.int 1)) ] },
          { name := "blitMountCachedBranch",
            guards :=
              [ (v "liveBranches").ge (.int 1),
                (v "completedEpoch").le (v "submitEpoch") ],
            updates :=
              [ ("wavePromotes", .int 0),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "bumpEpochFlushCache",
            guards := [],
            updates :=
              [ ("liveBranches", .int 0),
                ("liveCacheMib", .int 0),
                ("freedBundles", (v "freedBundles").add (v "liveBranches")),
                ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("wavePromotes", .int 0) ] },
          { name := "scopedTraceW16Wave",
            guards := [(v "completedEpoch").le (v "submitEpoch")],
            updates :=
              [ ("wavePromotes", .int 0),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "budgetedMoePromote",
            guards :=
              [ (v "wavePromotes").lt (v "maxWavePromotes"),
                (v "completedEpoch").eq (v "submitEpoch") ],
            updates :=
              [ ("wavePromotes", (v "wavePromotes").add (.int 1)) ] },
          { name := "affinityPrewarmAdvise",
            guards := [(v "wiredMib").le (v "umaBudgetMib")],
            updates := [] },
          { name := "completeGpuEpoch",
            guards := [(v "completedEpoch").le (v "submitEpoch")],
            updates :=
              [ ("completedEpoch", v "submitEpoch") ] } ] ]
    { moduleName := "ics_holographic_branch_corouting_closure_spec",
      vars :=
        [ { name := "liveBranches",        ty := .int, init := .int 0 },
          { name := "maxBranches",         ty := .int, init := .int 8 },
          { name := "liveCacheMib",        ty := .int, init := .int 0 },
          { name := "maxCacheMib",         ty := .int, init := .int 256 },
          { name := "allocBundles",        ty := .int, init := .int 0 },
          { name := "freedBundles",        ty := .int, init := .int 0 },
          { name := "liveEpoch",           ty := .int, init := .int 1 },
          { name := "wavePromotes",        ty := .int, init := .int 0 },
          { name := "maxWavePromotes",     ty := .int, init := .int 4 },
          { name := "wiredMib",            ty := .int, init := .int 6602 },
          { name := "umaBudgetMib",        ty := .int, init := .int 10325 },
          { name := "completedEpoch",      ty := .int, init := .int 0 },
          { name := "submitEpoch",         ty := .int, init := .int 0 },
          { name := "staleBranchHitErr",   ty := .int, init := .int 0 },
          { name := "foldMaskMismatchErr", ty := .int, init := .int 0 },
          { name := "umaOverflowErr",      ty := .int, init := .int 0 },
          { name := "turnZeroCollideErr",  ty := .int, init := .int 0 },
          { name := "staleScopeHitErr",    ty := .int, init := .int 0 },
          { name := "singleWaveThrashErr", ty := .int, init := .int 0 },
          { name := "waveCapBreachErr",    ty := .int, init := .int 0 },
          { name := "inflightEvictErr",    ty := .int, init := .int 0 } ],
      actions := [],
      invariants := [],
      runs := [] }

private def mkNeg (modName actName field : String) (val : QntExpr) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction { name := actName, guards := [], updates := [(field, val)] } ]

def neg1StaleBranchEpochHit : QntSpec :=
  mkNeg "neg1_stale_branch_epoch_hit" "attackStaleBranchEpochHit" "staleBranchHitErr" (.int 1)

def neg2FoldMaskMismatchHit : QntSpec :=
  mkNeg "neg2_fold_mask_mismatch_hit" "attackFoldMaskMismatchHit" "foldMaskMismatchErr" (.int 1)

def neg3UmaCacheOverflow : QntSpec :=
  mkNeg "neg3_uma_cache_overflow" "attackUmaCacheOverflow" "umaOverflowErr" (.int 1)

def neg4TurnZeroTopicCollision : QntSpec :=
  mkNeg "neg4_turn_zero_topic_collision" "attackTurnZeroTopicCollision" "turnZeroCollideErr" (.int 1)

def neg5StaleScopedTraceHit : QntSpec :=
  mkNeg "neg5_stale_scoped_trace_hit" "attackStaleScopedTraceHit" "staleScopeHitErr" (.int 1)

def neg6SingleWaveIommuThrash : QntSpec :=
  mkNeg "neg6_single_wave_iommu_thrash" "attackSingleWaveIommuThrash" "singleWaveThrashErr" (.int 1)

def neg7WavePromotionCapBreach : QntSpec :=
  mkNeg "neg7_wave_promotion_cap_breach" "attackWavePromotionCapBreach" "waveCapBreachErr" (.int 1)

def neg8InflightVictimEvict : QntSpec :=
  mkNeg "neg8_inflight_victim_evict" "attackInflightVictimEvict" "inflightEvictErr" (.int 1)

theorem neg1_preserves_oracle :
    neg1StaleBranchEpochHit.vars = positiveSpec.vars ∧
    neg1StaleBranchEpochHit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2FoldMaskMismatchHit.vars = positiveSpec.vars ∧
    neg2FoldMaskMismatchHit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3UmaCacheOverflow.vars = positiveSpec.vars ∧
    neg3UmaCacheOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4TurnZeroTopicCollision.vars = positiveSpec.vars ∧
    neg4TurnZeroTopicCollision.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5StaleScopedTraceHit.vars = positiveSpec.vars ∧
    neg5StaleScopedTraceHit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6SingleWaveIommuThrash.vars = positiveSpec.vars ∧
    neg6SingleWaveIommuThrash.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7WavePromotionCapBreach.vars = positiveSpec.vars ∧
    neg7WavePromotionCapBreach.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8InflightVictimEvict.vars = positiveSpec.vars ∧
    neg8InflightVictimEvict.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_holographic_branch_corouting_closure_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHolographicBranchCoRoutingClosureSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1StaleBranchEpochHit,
      neg2FoldMaskMismatchHit,
      neg3UmaCacheOverflow,
      neg4TurnZeroTopicCollision,
      neg5StaleScopedTraceHit,
      neg6SingleWaveIommuThrash,
      neg7WavePromotionCapBreach,
      neg8InflightVictimEvict ]
  deltaBase := some "ics_holographic_branch_corouting_closure_base"

end Kontinuum.QuintProjection.IcsHolographicBranchCoRoutingClosure

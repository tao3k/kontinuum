import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 37:
Expert-Grouped `Q4_0` Weight-Reuse MoE Tiling, Decode-Priority Hot-Core Aging,
Suffix-Polymorphic Multi-Fact Skeleton Drafting, Anti-Shadowing Federation &
EOS-Truncated Wave Convergence (`IcsExpertGroupedDecodeConvergenceSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsExpertGroupedDecodeConvergence

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure EgTraceState where
  activePairs         : Nat
  emittedPairs        : Nat
  groupedWeightReads  : Nat
  maxTileLen          : Nat
  decodeHotSlots      : Nat
  envCap              : Nat
  submitEpoch         : Nat
  completedEpoch      : Nat
  localActiveCarts    : Nat
  gossipExportedCarts : Nat
  dupPairErr          : Nat
  unorderedReduceErr  : Nat
  tileOverflowErr     : Nat
  prefillEvictDecErr  : Nat
  zombieFactErr       : Nat
  shallowShadowErr    : Nat
  postEosJunkErr      : Nat
  lowKGossipLeakErr   : Nat

inductive EgEffect where
  | groupedDecodeWave
  | groupedPrefillWave
  | ageHotCoreFreqs
  | factSkeletonMidPhraseWave
  | antiShadowFactWins
  | eosTruncatedTailWave
  | localPromoteDeterministic
  | gossipExportKAnon
  | completeGpuEpoch

def egInv (s : EgTraceState) : Prop :=
  s.emittedPairs = s.activePairs ∧
  s.groupedWeightReads ≤ s.activePairs ∧
  s.maxTileLen ≤ 8 ∧
  s.decodeHotSlots ≤ s.envCap ∧
  s.completedEpoch ≤ s.submitEpoch ∧
  s.dupPairErr = 0 ∧
  s.unorderedReduceErr = 0 ∧
  s.tileOverflowErr = 0 ∧
  s.prefillEvictDecErr = 0 ∧
  s.zombieFactErr = 0 ∧
  s.shallowShadowErr = 0 ∧
  s.postEosJunkErr = 0 ∧
  s.lowKGossipLeakErr = 0

def egAuth (s : EgTraceState) : EgEffect → Prop
  | .groupedDecodeWave =>
      s.completedEpoch ≤ s.submitEpoch ∧ s.envCap ≥ 8
  | .groupedPrefillWave =>
      s.completedEpoch ≤ s.submitEpoch
  | .ageHotCoreFreqs =>
      s.decodeHotSlots ≤ s.envCap
  | .factSkeletonMidPhraseWave =>
      s.zombieFactErr = 0
  | .antiShadowFactWins =>
      s.shallowShadowErr = 0
  | .eosTruncatedTailWave =>
      s.postEosJunkErr = 0
  | .localPromoteDeterministic =>
      True
  | .gossipExportKAnon =>
      s.localActiveCarts ≥ 1
  | .completeGpuEpoch =>
      s.completedEpoch < s.submitEpoch

def egTransition (s : EgTraceState) : EgEffect → EgTraceState
  | .groupedDecodeWave =>
      { s with
        activePairs := 64,
        emittedPairs := 64,
        groupedWeightReads := 22,
        maxTileLen := 4,
        decodeHotSlots := if s.decodeHotSlots < s.envCap then s.decodeHotSlots + 1 else s.decodeHotSlots,
        submitEpoch := s.submitEpoch + 1 }
  | .groupedPrefillWave =>
      { s with
        activePairs := 128,
        emittedPairs := 128,
        groupedWeightReads := 32,
        maxTileLen := 8,
        submitEpoch := s.submitEpoch + 1 }
  | .ageHotCoreFreqs =>
      s
  | .factSkeletonMidPhraseWave =>
      { s with
        activePairs := 64,
        emittedPairs := 64,
        groupedWeightReads := 24,
        maxTileLen := 4,
        submitEpoch := s.submitEpoch + 1 }
  | .antiShadowFactWins =>
      { s with
        activePairs := 64,
        emittedPairs := 64,
        groupedWeightReads := 24,
        maxTileLen := 4,
        submitEpoch := s.submitEpoch + 1 }
  | .eosTruncatedTailWave =>
      { s with
        activePairs := 24,
        emittedPairs := 24,
        groupedWeightReads := 14,
        maxTileLen := 3,
        submitEpoch := s.submitEpoch + 1 }
  | .localPromoteDeterministic =>
      { s with
        localActiveCarts := s.localActiveCarts + 1 }
  | .gossipExportKAnon =>
      { s with
        gossipExportedCarts := s.gossipExportedCarts + 1 }
  | .completeGpuEpoch =>
      { s with
        completedEpoch := s.submitEpoch }

def egInit : EgTraceState :=
  { activePairs := 0,
    emittedPairs := 0,
    groupedWeightReads := 0,
    maxTileLen := 0,
    decodeHotSlots := 0,
    envCap := 48,
    submitEpoch := 0,
    completedEpoch := 0,
    localActiveCarts := 0,
    gossipExportedCarts := 0,
    dupPairErr := 0,
    unorderedReduceErr := 0,
    tileOverflowErr := 0,
    prefillEvictDecErr := 0,
    zombieFactErr := 0,
    shallowShadowErr := 0,
    postEosJunkErr := 0,
    lowKGossipLeakErr := 0 }

@[instance_reducible]
def egProtocol : Protocol EgTraceState EgEffect where
  inv := egInv
  authorized := egAuth
  transition := fun s e s' => s' = egTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hCov, hRd, hTile, hHot, hCmp, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [egInv, egTransition, egAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by omega,
              by repeat (first | split | omega),
              by omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem egInit_sound : egInv egInit := by
  dsimp only [egInv, egInit]
  refine ⟨rfl, by omega, by omega, by omega, by omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem egProtocol_trace_soundness
    {s0 s1 : EgTraceState} {tr : List EgEffect}
    (hinit : egProtocol.inv s0)
    (htr : AuthorizedTrace egProtocol.toEffectSystem s0 tr s1) :
    egInv s1 :=
  egProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathExpertGroupedDecodeConvergenceRun",
            steps :=
              [ .call "groupedPrefillWave" [],
                .call "completeGpuEpoch" [],
                .call "groupedDecodeWave" [],
                .call "completeGpuEpoch" [],
                .call "ageHotCoreFreqs" [],
                .call "factSkeletonMidPhraseWave" [],
                .call "completeGpuEpoch" [],
                .call "antiShadowFactWins" [],
                .call "completeGpuEpoch" [],
                .call "eosTruncatedTailWave" [],
                .call "completeGpuEpoch" [],
                .call "localPromoteDeterministic" [],
                .call "gossipExportKAnon" [],
                .expect (.conj
                  [ (v "emittedPairs").eq (v "activePairs"),
                    (v "groupedWeightReads").le (v "activePairs"),
                    (v "maxTileLen").le (.int 8),
                    (v "decodeHotSlots").le (v "envCap"),
                    (v "completedEpoch").eq (v "submitEpoch"),
                    (v "dupPairErr").eq (.int 0),
                    (v "unorderedReduceErr").eq (.int 0),
                    (v "tileOverflowErr").eq (.int 0),
                    (v "prefillEvictDecErr").eq (.int 0),
                    (v "zombieFactErr").eq (.int 0),
                    (v "shallowShadowErr").eq (.int 0),
                    (v "postEosJunkErr").eq (.int 0),
                    (v "lowKGossipLeakErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "egGroupedTilingAndResidencyInv",
            expr := .conj
              [ (v "emittedPairs").eq (v "activePairs"),
                (v "groupedWeightReads").le (v "activePairs"),
                (v "maxTileLen").le (.int 8),
                (v "decodeHotSlots").le (v "envCap"),
                (v "completedEpoch").le (v "submitEpoch") ] },
          { name := "zeroEgFaultsInv",
            expr := .conj
              [ (v "dupPairErr").eq (.int 0),
                (v "unorderedReduceErr").eq (.int 0),
                (v "tileOverflowErr").eq (.int 0),
                (v "prefillEvictDecErr").eq (.int 0),
                (v "zombieFactErr").eq (.int 0),
                (v "shallowShadowErr").eq (.int 0),
                (v "postEosJunkErr").eq (.int 0),
                (v "lowKGossipLeakErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "groupedDecodeWave",
            guards := [(v "completedEpoch").le (v "submitEpoch"), (v "decodeHotSlots").lt (v "envCap")],
            updates :=
              [ ("activePairs", .int 64),
                ("emittedPairs", .int 64),
                ("groupedWeightReads", .int 22),
                ("maxTileLen", .int 4),
                ("decodeHotSlots", (v "decodeHotSlots").add (.int 1)),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "groupedPrefillWave",
            guards := [(v "completedEpoch").le (v "submitEpoch")],
            updates :=
              [ ("activePairs", .int 128),
                ("emittedPairs", .int 128),
                ("groupedWeightReads", .int 32),
                ("maxTileLen", .int 8),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "ageHotCoreFreqs",
            guards := [(v "decodeHotSlots").le (v "envCap")],
            updates := [] },
          { name := "factSkeletonMidPhraseWave",
            guards := [(v "zombieFactErr").eq (.int 0)],
            updates :=
              [ ("activePairs", .int 64),
                ("emittedPairs", .int 64),
                ("groupedWeightReads", .int 24),
                ("maxTileLen", .int 4),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "antiShadowFactWins",
            guards := [(v "shallowShadowErr").eq (.int 0)],
            updates :=
              [ ("activePairs", .int 64),
                ("emittedPairs", .int 64),
                ("groupedWeightReads", .int 24),
                ("maxTileLen", .int 4),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "eosTruncatedTailWave",
            guards := [(v "postEosJunkErr").eq (.int 0)],
            updates :=
              [ ("activePairs", .int 24),
                ("emittedPairs", .int 24),
                ("groupedWeightReads", .int 14),
                ("maxTileLen", .int 3),
                ("submitEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "localPromoteDeterministic",
            guards := [],
            updates := [("localActiveCarts", (v "localActiveCarts").add (.int 1))] },
          { name := "gossipExportKAnon",
            guards := [(v "localActiveCarts").ge (.int 1)],
            updates := [("gossipExportedCarts", (v "gossipExportedCarts").add (.int 1))] },
          { name := "completeGpuEpoch",
            guards := [(v "completedEpoch").lt (v "submitEpoch")],
            updates := [("completedEpoch", v "submitEpoch")] } ] ]
    { moduleName := "ics_expert_grouped_decode_convergence_spec",
      vars :=
        [ { name := "activePairs",         ty := .int, init := .int 0 },
          { name := "emittedPairs",        ty := .int, init := .int 0 },
          { name := "groupedWeightReads",  ty := .int, init := .int 0 },
          { name := "maxTileLen",          ty := .int, init := .int 0 },
          { name := "decodeHotSlots",      ty := .int, init := .int 0 },
          { name := "envCap",              ty := .int, init := .int 48 },
          { name := "submitEpoch",         ty := .int, init := .int 0 },
          { name := "completedEpoch",      ty := .int, init := .int 0 },
          { name := "localActiveCarts",    ty := .int, init := .int 0 },
          { name := "gossipExportedCarts", ty := .int, init := .int 0 },
          { name := "dupPairErr",          ty := .int, init := .int 0 },
          { name := "unorderedReduceErr",  ty := .int, init := .int 0 },
          { name := "tileOverflowErr",     ty := .int, init := .int 0 },
          { name := "prefillEvictDecErr",  ty := .int, init := .int 0 },
          { name := "zombieFactErr",       ty := .int, init := .int 0 },
          { name := "shallowShadowErr",    ty := .int, init := .int 0 },
          { name := "postEosJunkErr",      ty := .int, init := .int 0 },
          { name := "lowKGossipLeakErr",   ty := .int, init := .int 0 } ],
      actions := [],
      invariants := [],
      runs := [] }

private def mkNeg (modName actName field : String) (val : QntExpr) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction { name := actName, guards := [], updates := [(field, val)] } ]

def neg1DuplicatePairWrite : QntSpec :=
  mkNeg "neg1_duplicate_pair_write" "attackDuplicatePairWrite" "dupPairErr" (.int 1)

def neg2UnorderedKReduce : QntSpec :=
  mkNeg "neg2_unordered_k_reduce" "attackUnorderedKReduce" "unorderedReduceErr" (.int 1)

def neg3TileOverflow : QntSpec :=
  mkNeg "neg3_tile_overflow" "attackTileOverflow" "tileOverflowErr" (.int 1)

def neg4PrefillEvictsDecodeHot : QntSpec :=
  mkNeg "neg4_prefill_evicts_decode_hot" "attackPrefillEvictsDecodeHot" "prefillEvictDecErr" (.int 1)

def neg5ZombieFactSkeleton : QntSpec :=
  mkNeg "neg5_zombie_fact_skeleton" "attackZombieFactSkeleton" "zombieFactErr" (.int 1)

def neg6ShallowSuffixShadowsFact : QntSpec :=
  mkNeg "neg6_shallow_suffix_shadows_fact" "attackShallowSuffixShadowsFact" "shallowShadowErr" (.int 1)

def neg7PostEosJunkTail : QntSpec :=
  mkNeg "neg7_post_eos_junk_tail" "attackPostEosJunkTail" "postEosJunkErr" (.int 1)

def neg8LowKGossipLeak : QntSpec :=
  mkNeg "neg8_low_k_gossip_leak" "attackLowKGossipLeak" "lowKGossipLeakErr" (.int 1)

theorem neg1_preserves_oracle :
    neg1DuplicatePairWrite.vars = positiveSpec.vars ∧
    neg1DuplicatePairWrite.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2UnorderedKReduce.vars = positiveSpec.vars ∧
    neg2UnorderedKReduce.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3TileOverflow.vars = positiveSpec.vars ∧
    neg3TileOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4PrefillEvictsDecodeHot.vars = positiveSpec.vars ∧
    neg4PrefillEvictsDecodeHot.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5ZombieFactSkeleton.vars = positiveSpec.vars ∧
    neg5ZombieFactSkeleton.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6ShallowSuffixShadowsFact.vars = positiveSpec.vars ∧
    neg6ShallowSuffixShadowsFact.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7PostEosJunkTail.vars = positiveSpec.vars ∧
    neg7PostEosJunkTail.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8LowKGossipLeak.vars = positiveSpec.vars ∧
    neg8LowKGossipLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_expert_grouped_decode_convergence_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsExpertGroupedDecodeConvergenceSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DuplicatePairWrite,
      neg2UnorderedKReduce,
      neg3TileOverflow,
      neg4PrefillEvictsDecodeHot,
      neg5ZombieFactSkeleton,
      neg6ShallowSuffixShadowsFact,
      neg7PostEosJunkTail,
      neg8LowKGossipLeak ]
  deltaBase := some "ics_expert_grouped_decode_convergence_base"

end Kontinuum.QuintProjection.IcsExpertGroupedDecodeConvergence

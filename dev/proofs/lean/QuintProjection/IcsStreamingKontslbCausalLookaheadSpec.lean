import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 23:
`Zero-Copy Streaming KONTSLB1 Framing & Causal-Graph (Org/GQL) GPU-Zero
Asynchronous Lookahead Tier-2 Prefetching`
(`IcsStreamingKontslbCausalLookaheadSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsStreamingKontslbCausalLookahead

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law23State where
  streamingReadsCompleted  : Nat
  streamingHeaderPreReject : Nat
  prefetchLaunched         : Nat
  prefetchReady            : Nat  -- 0 = empty, 1 = in-flight, 2 = ready
  prefetchHitsZeroFgIo     : Nat
  prefetchMispredictDrops  : Nat
  prefetchStaleRejects     : Nat
  activeUmaUnits           : Nat
  maxUmaUnits              : Nat
  allocatedGpuUnits        : Nat
  freedGpuUnits            : Nat
  speculativeGpuUnits      : Nat
  activePrefetchHostUnits  : Nat
  maxPrefetchHostUnits     : Nat
  fgDiskReadUnitsOnHit     : Nat
  defeatedPrefetchErr      : Nat
  staleEpochPromoteErr     : Nat
  zombiePromoteErr         : Nat
  crossTenantPromoteErr    : Nat
  corruptHeaderAllocErr    : Nat

inductive Law23Effect where
  | streamReadHeaderPreReject
  | launchCausalPrefetch
  | completeCausalPrefetch
  | promotePrefetchHitZeroFgIo
  | discardMispredictedPrefetch
  | rejectStaleOrDefeatedPrefetch
  | releaseAllZeroLeak

def law23Inv (s : Law23State) : Prop :=
  s.activeUmaUnits ≤ s.maxUmaUnits ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.freedGpuUnits ∧
  s.speculativeGpuUnits = 0 ∧
  s.activePrefetchHostUnits ≤ s.maxPrefetchHostUnits ∧
  s.fgDiskReadUnitsOnHit = 0 ∧
  s.defeatedPrefetchErr = 0 ∧
  s.staleEpochPromoteErr = 0 ∧
  s.zombiePromoteErr = 0 ∧
  s.crossTenantPromoteErr = 0 ∧
  s.corruptHeaderAllocErr = 0

def law23Auth (s : Law23State) : Law23Effect → Prop
  | .streamReadHeaderPreReject => True
  | .launchCausalPrefetch =>
      s.prefetchReady = 0 ∧ s.activePrefetchHostUnits < s.maxPrefetchHostUnits
  | .completeCausalPrefetch => s.prefetchReady = 1
  | .promotePrefetchHitZeroFgIo => s.prefetchReady = 2 ∧ s.maxUmaUnits ≥ 1
  | .discardMispredictedPrefetch => s.prefetchReady ≥ 1
  | .rejectStaleOrDefeatedPrefetch => s.prefetchReady ≥ 1
  | .releaseAllZeroLeak => True

def law23Step (s : Law23State) : Law23Effect → Law23State
  | .streamReadHeaderPreReject =>
      { s with streamingHeaderPreReject := s.streamingHeaderPreReject + 1 }
  | .launchCausalPrefetch =>
      { s with
        prefetchLaunched := s.prefetchLaunched + 1,
        prefetchReady := 1,
        activePrefetchHostUnits := s.activePrefetchHostUnits + 1,
        speculativeGpuUnits := 0 }
  | .completeCausalPrefetch =>
      { s with
        prefetchReady := 2,
        streamingReadsCompleted := s.streamingReadsCompleted + 1 }
  | .promotePrefetchHitZeroFgIo =>
      if s.activeUmaUnits < s.maxUmaUnits then
        { s with
          prefetchReady := 0,
          activePrefetchHostUnits := 0,
          activeUmaUnits := s.activeUmaUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          prefetchHitsZeroFgIo := s.prefetchHitsZeroFgIo + 1 }
      else
        { s with
          prefetchReady := 0,
          activePrefetchHostUnits := 0,
          freedGpuUnits := s.freedGpuUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          prefetchHitsZeroFgIo := s.prefetchHitsZeroFgIo + 1 }
  | .discardMispredictedPrefetch =>
      { s with
        prefetchReady := 0,
        activePrefetchHostUnits := 0,
        prefetchMispredictDrops := s.prefetchMispredictDrops + 1 }
  | .rejectStaleOrDefeatedPrefetch =>
      { s with
        prefetchReady := 0,
        activePrefetchHostUnits := 0,
        prefetchStaleRejects := s.prefetchStaleRejects + 1 }
  | .releaseAllZeroLeak =>
      { s with
        activeUmaUnits := 0,
        freedGpuUnits := s.freedGpuUnits + s.activeUmaUnits,
        prefetchReady := 0,
        activePrefetchHostUnits := 0,
        speculativeGpuUnits := 0 }

def law23Init : Law23State :=
  { streamingReadsCompleted := 0,
    streamingHeaderPreReject := 0,
    prefetchLaunched := 0,
    prefetchReady := 0,
    prefetchHitsZeroFgIo := 0,
    prefetchMispredictDrops := 0,
    prefetchStaleRejects := 0,
    activeUmaUnits := 0,
    maxUmaUnits := 2,
    allocatedGpuUnits := 0,
    freedGpuUnits := 0,
    speculativeGpuUnits := 0,
    activePrefetchHostUnits := 0,
    maxPrefetchHostUnits := 1,
    fgDiskReadUnitsOnHit := 0,
    defeatedPrefetchErr := 0,
    staleEpochPromoteErr := 0,
    zombiePromoteErr := 0,
    crossTenantPromoteErr := 0,
    corruptHeaderAllocErr := 0 }

@[instance_reducible]
def law23Protocol : Protocol Law23State Law23Effect where
  inv := law23Inv
  authorized := law23Auth
  transition := fun s e s' => s' = law23Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hCap, hCons, hSpec, hHost, hFg, h1, h2, h3, h4, h5⟩
    cases e with
    | streamReadHeaderPreReject =>
        exact ⟨hCap, hCons, hSpec, hHost, hFg, h1, h2, h3, h4, h5⟩
    | launchCausalPrefetch =>
        simp only [law23Step, law23Inv, law23Auth] at hAuth ⊢
        exact ⟨hCap, hCons, trivial, by omega, hFg, h1, h2, h3, h4, h5⟩
    | completeCausalPrefetch =>
        exact ⟨hCap, hCons, hSpec, hHost, hFg, h1, h2, h3, h4, h5⟩
    | promotePrefetchHitZeroFgIo =>
        simp only [law23Step, law23Inv]
        split
        · dsimp only; exact ⟨by omega, by omega, hSpec, Nat.zero_le _, hFg, h1, h2, h3, h4, h5⟩
        · dsimp only; exact ⟨hCap, by omega, hSpec, Nat.zero_le _, hFg, h1, h2, h3, h4, h5⟩
    | discardMispredictedPrefetch =>
        exact ⟨hCap, hCons, hSpec, Nat.zero_le _, hFg, h1, h2, h3, h4, h5⟩
    | rejectStaleOrDefeatedPrefetch =>
        exact ⟨hCap, hCons, hSpec, Nat.zero_le _, hFg, h1, h2, h3, h4, h5⟩
    | releaseAllZeroLeak =>
        simp only [law23Step, law23Inv]
        exact ⟨Nat.zero_le _, by omega, trivial, Nat.zero_le _, hFg, h1, h2, h3, h4, h5⟩

theorem law23Init_inv : law23Inv law23Init := by
  refine ⟨by decide, by decide, rfl, by decide, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law23_trace_soundness
    {s0 s1 : Law23State} {tr : List Law23Effect}
    (hinit : law23Protocol.inv s0)
    (htr : AuthorizedTrace law23Protocol.toEffectSystem s0 tr s1) :
    law23Inv s1 :=
  law23Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "endToEndStreamingKontslbAndCausalLookaheadTest",
            steps :=
              [ .call "streamReadHeaderPreReject" [],
                .call "launchCausalPrefetch" [],
                .call "completeCausalPrefetch" [],
                .call "promotePrefetchHitUnderCap" [],
                .call "launchCausalPrefetch" [],
                .call "completeCausalPrefetch" [],
                .call "promotePrefetchHitUnderCap" [],
                .call "launchCausalPrefetch" [],
                .call "completeCausalPrefetch" [],
                .call "promotePrefetchHitEvictSpill" [],
                .call "launchCausalPrefetch" [],
                .call "discardMispredictedPrefetch" [],
                .call "launchCausalPrefetch" [],
                .call "completeCausalPrefetch" [],
                .call "rejectStaleOrDefeatedPrefetch" [],
                .call "releaseAllZeroLeak" [],
                .expect (.conj [(v "prefetchHitsZeroFgIo").ge (.int 3),
                                (v "fgDiskReadUnitsOnHit").eq (.int 0),
                                (v "speculativeGpuUnits").eq (.int 0),
                                (v "activeUmaUnits").eq (.int 0),
                                (v "activePrefetchHostUnits").eq (.int 0),
                                (v "allocatedGpuUnits").eq (v "freedGpuUnits"),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invUmaCapBounded",
            expr := (v "activeUmaUnits").le (v "maxUmaUnits") },
          { name := "invGpuSlabConservation",
            expr := (v "allocatedGpuUnits").eq ((v "activeUmaUnits").add (v "freedGpuUnits")) },
          { name := "invSpeculativeGpuZero",
            expr := (v "speculativeGpuUnits").eq (.int 0) },
          { name := "invHostPrefetchBudgetBounded",
            expr := (v "activePrefetchHostUnits").le (v "maxPrefetchHostUnits") },
          { name := "invZeroFgDiskReadOnHit",
            expr := (v "fgDiskReadUnitsOnHit").eq (.int 0) },
          { name := "invNoDefeatedPrefetch",
            expr := (v "defeatedPrefetchErr").eq (.int 0) },
          { name := "invNoStaleEpochPromote",
            expr := (v "staleEpochPromoteErr").eq (.int 0) },
          { name := "invNoZombiePromote",
            expr := (v "zombiePromoteErr").eq (.int 0) },
          { name := "invNoCrossTenantPromote",
            expr := (v "crossTenantPromoteErr").eq (.int 0) },
          { name := "invNoCorruptHeaderAlloc",
            expr := (v "corruptHeaderAllocErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "streamReadHeaderPreReject",
            guards := [(v "streamingHeaderPreReject").lt (.int 8)],
            updates :=
              [ ("streamingHeaderPreReject", (v "streamingHeaderPreReject").add (.int 1)) ] },
          { name := "launchCausalPrefetch",
            guards :=
              [ (v "prefetchReady").eq (.int 0),
                (v "activePrefetchHostUnits").lt (v "maxPrefetchHostUnits"),
                (v "prefetchLaunched").lt (.int 16) ],
            updates :=
              [ ("prefetchLaunched", (v "prefetchLaunched").add (.int 1)),
                ("prefetchReady", .int 1),
                ("activePrefetchHostUnits", (v "activePrefetchHostUnits").add (.int 1)) ] },
          { name := "completeCausalPrefetch",
            guards := [(v "prefetchReady").eq (.int 1)],
            updates :=
              [ ("prefetchReady", .int 2),
                ("streamingReadsCompleted", (v "streamingReadsCompleted").add (.int 1)) ] },
          { name := "promotePrefetchHitUnderCap",
            guards :=
              [ (v "prefetchReady").eq (.int 2),
                (v "activeUmaUnits").lt (v "maxUmaUnits"),
                (v "allocatedGpuUnits").lt (.int 20) ],
            updates :=
              [ ("prefetchReady", .int 0),
                ("activePrefetchHostUnits", .int 0),
                ("activeUmaUnits", (v "activeUmaUnits").add (.int 1)),
                ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)),
                ("prefetchHitsZeroFgIo", (v "prefetchHitsZeroFgIo").add (.int 1)) ] },
          { name := "promotePrefetchHitEvictSpill",
            guards :=
              [ (v "prefetchReady").eq (.int 2),
                (v "activeUmaUnits").eq (v "maxUmaUnits"),
                (v "allocatedGpuUnits").lt (.int 20) ],
            updates :=
              [ ("prefetchReady", .int 0),
                ("activePrefetchHostUnits", .int 0),
                ("freedGpuUnits", (v "freedGpuUnits").add (.int 1)),
                ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)),
                ("prefetchHitsZeroFgIo", (v "prefetchHitsZeroFgIo").add (.int 1)) ] },
          { name := "discardMispredictedPrefetch",
            guards := [(v "prefetchReady").ge (.int 1)],
            updates :=
              [ ("prefetchReady", .int 0),
                ("activePrefetchHostUnits", .int 0),
                ("prefetchMispredictDrops", (v "prefetchMispredictDrops").add (.int 1)) ] },
          { name := "rejectStaleOrDefeatedPrefetch",
            guards := [(v "prefetchReady").ge (.int 1)],
            updates :=
              [ ("prefetchReady", .int 0),
                ("activePrefetchHostUnits", .int 0),
                ("prefetchStaleRejects", (v "prefetchStaleRejects").add (.int 1)) ] },
          { name := "releaseAllZeroLeak",
            guards := [(v "activeUmaUnits").ge (.int 1)],
            updates :=
              [ ("activeUmaUnits", .int 0),
                ("freedGpuUnits", (v "freedGpuUnits").add (v "activeUmaUnits")),
                ("prefetchReady", .int 0),
                ("activePrefetchHostUnits", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "streamingReadsCompleted",  ty := .int, init := .int 0 },
          { name := "streamingHeaderPreReject", ty := .int, init := .int 0 },
          { name := "prefetchLaunched",         ty := .int, init := .int 0 },
          { name := "prefetchReady",            ty := .int, init := .int 0 },
          { name := "prefetchHitsZeroFgIo",     ty := .int, init := .int 0 },
          { name := "prefetchMispredictDrops",  ty := .int, init := .int 0 },
          { name := "prefetchStaleRejects",     ty := .int, init := .int 0 },
          { name := "activeUmaUnits",           ty := .int, init := .int 0 },
          { name := "maxUmaUnits",              ty := .int, init := .int 2 },
          { name := "allocatedGpuUnits",        ty := .int, init := .int 0 },
          { name := "freedGpuUnits",            ty := .int, init := .int 0 },
          { name := "speculativeGpuUnits",      ty := .int, init := .int 0 },
          { name := "activePrefetchHostUnits",  ty := .int, init := .int 0 },
          { name := "maxPrefetchHostUnits",     ty := .int, init := .int 1 },
          { name := "fgDiskReadUnitsOnHit",     ty := .int, init := .int 0 },
          { name := "defeatedPrefetchErr",      ty := .int, init := .int 0 },
          { name := "staleEpochPromoteErr",     ty := .int, init := .int 0 },
          { name := "zombiePromoteErr",         ty := .int, init := .int 0 },
          { name := "crossTenantPromoteErr",    ty := .int, init := .int 0 },
          { name := "corruptHeaderAllocErr",    ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_streaming_kontslb_causal_lookahead_spec")

/-! ### 7 Kernel-Checked Oracle-Preserving Delta Mutants (`[RED-NEG-CL-1..7]`) -/

def neg1DefeatedCausalPrefetch : QntSpec :=
  positiveSpec.deriveMutant "neg1_defeated_causal_successor_prefetched"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPrefetchDefeatedCausalSuccessor",
          guards := [(v "defeatedPrefetchErr").eq (.int 0)],
          updates := [("defeatedPrefetchErr", .int 1)] } ]

def neg2SpeculativeGpuAllocOverflow : QntSpec :=
  positiveSpec.deriveMutant "neg2_speculative_gpu_alloc_breaks_isolation"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAllocateGpuSpeculativelyInPrefetch",
          guards := [(v "speculativeGpuUnits").eq (.int 0)],
          updates :=
            [ ("speculativeGpuUnits", .int 1),
              ("activeUmaUnits", (v "activeUmaUnits").add (.int 1)),
              ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)) ] } ]

def neg3StaleEpochPromote : QntSpec :=
  positiveSpec.deriveMutant "neg3_stale_epoch_prefetch_promoted_without_recheck"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPromoteStaleEpochPrefetch",
          guards := [(v "staleEpochPromoteErr").eq (.int 0)],
          updates := [("staleEpochPromoteErr", .int 1)] } ]

def neg4InflightsDefeatZombiePromote : QntSpec :=
  positiveSpec.deriveMutant "neg4_inflight_dred_defeat_prefetch_resurrects_zombie"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPromoteDefeatedZombiePrefetch",
          guards := [(v "zombiePromoteErr").eq (.int 0)],
          updates := [("zombiePromoteErr", .int 1)] } ]

def neg5CrossTenantPromote : QntSpec :=
  positiveSpec.deriveMutant "neg5_cross_tenant_or_model_prefetch_promoted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPromoteForeignTenantPrefetch",
          guards := [(v "crossTenantPromoteErr").eq (.int 0)],
          updates := [("crossTenantPromoteErr", .int 1)] } ]

def neg6MispredictLeaksHostBudget : QntSpec :=
  positiveSpec.deriveMutant "neg6_misprediction_leaks_prefetch_host_budget"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugMispredictWithoutReclaimingHostSlot",
          guards := [(v "activePrefetchHostUnits").le (v "maxPrefetchHostUnits")],
          updates :=
            [ ("activePrefetchHostUnits", (v "maxPrefetchHostUnits").add (.int 1)) ] } ]

def neg7CorruptHeaderAllocatesPayload : QntSpec :=
  positiveSpec.deriveMutant "neg7_corrupt_kontslb_header_allocates_payload_buffer"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAllocatePayloadBeforeHeaderValidation",
          guards := [(v "corruptHeaderAllocErr").eq (.int 0)],
          updates := [("corruptHeaderAllocErr", .int 1)] } ]

theorem neg1_preserves_oracle :
    neg1DefeatedCausalPrefetch.vars = positiveSpec.vars ∧
    neg1DefeatedCausalPrefetch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2SpeculativeGpuAllocOverflow.vars = positiveSpec.vars ∧
    neg2SpeculativeGpuAllocOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3StaleEpochPromote.vars = positiveSpec.vars ∧
    neg3StaleEpochPromote.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4InflightsDefeatZombiePromote.vars = positiveSpec.vars ∧
    neg4InflightsDefeatZombiePromote.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5CrossTenantPromote.vars = positiveSpec.vars ∧
    neg5CrossTenantPromote.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6MispredictLeaksHostBudget.vars = positiveSpec.vars ∧
    neg6MispredictLeaksHostBudget.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7CorruptHeaderAllocatesPayload.vars = positiveSpec.vars ∧
    neg7CorruptHeaderAllocatesPayload.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_streaming_kontslb_causal_lookahead_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsStreamingKontslbCausalLookaheadSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DefeatedCausalPrefetch,
      neg2SpeculativeGpuAllocOverflow,
      neg3StaleEpochPromote,
      neg4InflightsDefeatZombiePromote,
      neg5CrossTenantPromote,
      neg6MispredictLeaksHostBudget,
      neg7CorruptHeaderAllocatesPayload ]
  deltaBase := some "ics_streaming_kontslb_causal_lookahead_base"

end Kontinuum.QuintProjection.IcsStreamingKontslbCausalLookahead

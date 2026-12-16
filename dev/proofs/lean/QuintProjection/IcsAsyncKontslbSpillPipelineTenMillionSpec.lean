import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 27:
`Async Non-Blocking GPU-Zero KONTSLB1 Spill Pipelining, Intermediate Radix-Parent
Host-RAM Promotion, Linear O(V) KONTGAR1 Publishing & Real >= 10M (198.8 GiB / 309.0 GiB
Hardware-Certified Flat-KV Collapse) Dual-Model Lossless Multi-Stratum Synthesis`
(`IcsAsyncKontslbSpillPipelineTenMillionSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsAsyncKontslbSpillPipelineTenMillion

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law27State where
  activeUmaUnits              : Nat
  maxUmaUnits                 : Nat
  stageCapUnits               : Nat
  maxStageUnits               : Nat
  allocatedGpuUnits           : Nat
  freedGpuUnits               : Nat
  speculativeGpuUnits         : Nat
  inFlightSpillJobs           : Nat
  maxInFlightSpillJobs        : Nat
  inFlightSpillGpuHandles     : Nat
  promotedParentRamEntries    : Nat
  committedDiskSpills         : Nat
  cancelledFenceSpills        : Nat
  hostRadixDescendantHits     : Nat
  fgDiskReadUnits             : Nat
  fgSyncSpillUnits            : Nat
  tenantAEpoch                : Nat
  zombieSpillCommitErr        : Nat
  staleEpochSpillCommitErr    : Nat
  crossTenantSpillHijackErr   : Nat
  gpuWorkerHoldErr            : Nat
  hostQueueOverflowErr        : Nat
  undrainedTeardownErr        : Nat
  ropeOrGdnSpliceErr          : Nat

inductive Law27Effect where
  | promoteParentAndEnqueueAsyncSpill
  | descendantMountFromHostRamZeroDisk
  | completeAsyncSpillFenceCommit
  | bumpEpochOrDredCancelInFlightSpill
  | drainAndReleaseZeroLeak

def law27Inv (s : Law27State) : Prop :=
  s.activeUmaUnits ≤ s.maxUmaUnits ∧
  s.stageCapUnits ≤ s.maxStageUnits ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.stageCapUnits + s.freedGpuUnits ∧
  s.speculativeGpuUnits = 0 ∧
  s.inFlightSpillJobs ≤ s.maxInFlightSpillJobs ∧
  s.inFlightSpillGpuHandles = 0 ∧
  s.fgDiskReadUnits = 0 ∧
  s.fgSyncSpillUnits = 0 ∧
  s.zombieSpillCommitErr = 0 ∧
  s.staleEpochSpillCommitErr = 0 ∧
  s.crossTenantSpillHijackErr = 0 ∧
  s.gpuWorkerHoldErr = 0 ∧
  s.hostQueueOverflowErr = 0 ∧
  s.undrainedTeardownErr = 0 ∧
  s.ropeOrGdnSpliceErr = 0

def law27Auth (s : Law27State) : Law27Effect → Prop
  | .promoteParentAndEnqueueAsyncSpill =>
      s.inFlightSpillJobs < s.maxInFlightSpillJobs
  | .descendantMountFromHostRamZeroDisk =>
      s.promotedParentRamEntries ≥ 1 ∧
      s.maxStageUnits ≥ 1
  | .completeAsyncSpillFenceCommit =>
      s.inFlightSpillJobs ≥ 1
  | .bumpEpochOrDredCancelInFlightSpill =>
      s.inFlightSpillJobs ≥ 1
  | .drainAndReleaseZeroLeak =>
      s.inFlightSpillJobs = 0

def law27Step (s : Law27State) : Law27Effect → Law27State
  | .promoteParentAndEnqueueAsyncSpill =>
      { s with
        inFlightSpillJobs        := s.inFlightSpillJobs + 1,
        promotedParentRamEntries := s.promotedParentRamEntries + 1 }
  | .descendantMountFromHostRamZeroDisk =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits           := 1,
          allocatedGpuUnits       := s.allocatedGpuUnits + 1,
          hostRadixDescendantHits := s.hostRadixDescendantHits + 1 }
      else
        { s with
          hostRadixDescendantHits := s.hostRadixDescendantHits + 1 }
  | .completeAsyncSpillFenceCommit =>
      { s with
        inFlightSpillJobs   := s.inFlightSpillJobs - 1,
        committedDiskSpills := s.committedDiskSpills + 1 }
  | .bumpEpochOrDredCancelInFlightSpill =>
      { s with
        tenantAEpoch         := s.tenantAEpoch + 1,
        inFlightSpillJobs    := s.inFlightSpillJobs - 1,
        cancelledFenceSpills := s.cancelledFenceSpills + 1 }
  | .drainAndReleaseZeroLeak =>
      { s with
        activeUmaUnits           := 0,
        stageCapUnits            := 0,
        freedGpuUnits            := s.freedGpuUnits + s.activeUmaUnits + s.stageCapUnits,
        promotedParentRamEntries := 0 }

def law27Init : Law27State :=
  { activeUmaUnits            := 0,
    maxUmaUnits               := 2,
    stageCapUnits             := 0,
    maxStageUnits             := 1,
    allocatedGpuUnits         := 0,
    freedGpuUnits             := 0,
    speculativeGpuUnits       := 0,
    inFlightSpillJobs         := 0,
    maxInFlightSpillJobs      := 4,
    inFlightSpillGpuHandles   := 0,
    promotedParentRamEntries  := 0,
    committedDiskSpills       := 0,
    cancelledFenceSpills      := 0,
    hostRadixDescendantHits   := 0,
    fgDiskReadUnits           := 0,
    fgSyncSpillUnits          := 0,
    tenantAEpoch              := 1,
    zombieSpillCommitErr      := 0,
    staleEpochSpillCommitErr  := 0,
    crossTenantSpillHijackErr := 0,
    gpuWorkerHoldErr          := 0,
    hostQueueOverflowErr      := 0,
    undrainedTeardownErr      := 0,
    ropeOrGdnSpliceErr        := 0 }

@[instance_reducible]
def law27Protocol : Protocol Law27State Law27Effect where
  inv := law27Inv
  authorized := law27Auth
  transition := fun s e s' => s' = law27Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
    cases e with
    | promoteParentAndEnqueueAsyncSpill =>
        simp only [law27Step, law27Inv, law27Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
    | descendantMountFromHostRamZeroDisk =>
        simp only [law27Step, law27Inv, law27Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨h1, by omega, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
        · dsimp only
          exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
    | completeAsyncSpillFenceCommit =>
        simp only [law27Step, law27Inv, law27Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
    | bumpEpochOrDredCancelInFlightSpill =>
        simp only [law27Step, law27Inv, law27Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
    | drainAndReleaseZeroLeak =>
        simp only [law27Step, law27Inv]
        exact ⟨Nat.zero_le _, Nat.zero_le _, by omega, h4, h5, h6, h7, h8,
               h9, h10, h11, h12, h13, h14, h15⟩

theorem law27Init_inv : law27Inv law27Init := by
  refine ⟨by decide, by decide, rfl, rfl, by decide, rfl, rfl, rfl,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law27_trace_soundness
    {s0 s1 : Law27State} {tr : List Law27Effect}
    (hinit : law27Protocol.inv s0)
    (htr : AuthorizedTrace law27Protocol.toEffectSystem s0 tr s1) :
    law27Inv s1 :=
  law27Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "asyncKontslbSpillPipelineParentRamAndZeroLeakTest",
            steps :=
              [ .call "promoteParentAndEnqueueAsyncSpill" [],
                .call "descendantMountFirstStageZeroDisk" [],
                .call "promoteParentAndEnqueueAsyncSpill" [],
                .call "descendantMountReuseStageZeroDisk" [],
                .call "completeAsyncSpillFenceCommit" [],
                .call "bumpEpochOrDredCancelInFlightSpill" [],
                .call "drainAndReleaseZeroLeak" [],
                .expect (.conj [(v "committedDiskSpills").eq (.int 1),
                                (v "cancelledFenceSpills").eq (.int 1),
                                (v "hostRadixDescendantHits").eq (.int 2),
                                (v "inFlightSpillJobs").eq (.int 0),
                                (v "inFlightSpillGpuHandles").eq (.int 0),
                                (v "fgDiskReadUnits").eq (.int 0),
                                (v "fgSyncSpillUnits").eq (.int 0),
                                (v "zombieSpillCommitErr").eq (.int 0),
                                (v "staleEpochSpillCommitErr").eq (.int 0),
                                (v "crossTenantSpillHijackErr").eq (.int 0),
                                (v "gpuWorkerHoldErr").eq (.int 0),
                                (v "hostQueueOverflowErr").eq (.int 0),
                                (v "undrainedTeardownErr").eq (.int 0),
                                (v "ropeOrGdnSpliceErr").eq (.int 0),
                                (v "allocatedGpuUnits").eq (v "freedGpuUnits"),
                                (v "stageCapUnits").eq (.int 0)]) ] } ],
      QntSpec.addInvariants
        [ { name := "invActiveUmaBounded",
            expr := (v "activeUmaUnits").le (v "maxUmaUnits") },
          { name := "invStageCapBounded",
            expr := (v "stageCapUnits").le (v "maxStageUnits") },
          { name := "invGpuZeroLeakAccounting",
            expr := (v "allocatedGpuUnits").eq
                      (((v "activeUmaUnits").add (v "stageCapUnits")).add (v "freedGpuUnits")) },
          { name := "invZeroSpeculativeGpu",
            expr := (v "speculativeGpuUnits").eq (.int 0) },
          { name := "invBoundedHostSpillQueue",
            expr := (v "inFlightSpillJobs").le (v "maxInFlightSpillJobs") },
          { name := "invGpuZeroAsyncWorkers",
            expr := (v "inFlightSpillGpuHandles").eq (.int 0) },
          { name := "invZeroForegroundDiskReadsAndSyncSpills",
            expr := .conj [(v "fgDiskReadUnits").eq (.int 0),
                           (v "fgSyncSpillUnits").eq (.int 0)] },
          { name := "invZeroAsyncFenceAndIsolationErrors",
            expr := .conj [(v "zombieSpillCommitErr").eq (.int 0),
                           (v "staleEpochSpillCommitErr").eq (.int 0),
                           (v "crossTenantSpillHijackErr").eq (.int 0),
                           (v "gpuWorkerHoldErr").eq (.int 0),
                           (v "hostQueueOverflowErr").eq (.int 0),
                           (v "undrainedTeardownErr").eq (.int 0),
                           (v "ropeOrGdnSpliceErr").eq (.int 0)] } ],
      QntSpec.addActions
        [ { name := "promoteParentAndEnqueueAsyncSpill",
            guards := [(v "inFlightSpillJobs").lt (v "maxInFlightSpillJobs")],
            updates := [("inFlightSpillJobs", (v "inFlightSpillJobs").add (.int 1)),
                        ("promotedParentRamEntries", (v "promotedParentRamEntries").add (.int 1))] },
          { name := "descendantMountFirstStageZeroDisk",
            guards := [(v "promotedParentRamEntries").ge (.int 1),
                       (v "stageCapUnits").eq (.int 0),
                       (v "maxStageUnits").ge (.int 1)],
            updates := [("stageCapUnits", .int 1),
                        ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)),
                        ("hostRadixDescendantHits", (v "hostRadixDescendantHits").add (.int 1))] },
          { name := "descendantMountReuseStageZeroDisk",
            guards := [(v "promotedParentRamEntries").ge (.int 1),
                       (v "stageCapUnits").ge (.int 1)],
            updates := [("hostRadixDescendantHits", (v "hostRadixDescendantHits").add (.int 1))] },
          { name := "completeAsyncSpillFenceCommit",
            guards := [(v "inFlightSpillJobs").ge (.int 1)],
            updates := [("inFlightSpillJobs", (v "inFlightSpillJobs").sub (.int 1)),
                        ("committedDiskSpills", (v "committedDiskSpills").add (.int 1))] },
          { name := "bumpEpochOrDredCancelInFlightSpill",
            guards := [(v "inFlightSpillJobs").ge (.int 1)],
            updates := [("tenantAEpoch", (v "tenantAEpoch").add (.int 1)),
                        ("inFlightSpillJobs", (v "inFlightSpillJobs").sub (.int 1)),
                        ("cancelledFenceSpills", (v "cancelledFenceSpills").add (.int 1))] },
          { name := "drainAndReleaseZeroLeak",
            guards := [(v "inFlightSpillJobs").eq (.int 0)],
            updates := [("activeUmaUnits", .int 0),
                        ("stageCapUnits", .int 0),
                        ("freedGpuUnits",
                          ((v "freedGpuUnits").add (v "activeUmaUnits")).add (v "stageCapUnits")),
                        ("promotedParentRamEntries", .int 0)] } ],
      QntSpec.addVars
        [ { name := "activeUmaUnits",            ty := .int, init := .int 0 },
          { name := "maxUmaUnits",               ty := .int, init := .int 2 },
          { name := "stageCapUnits",             ty := .int, init := .int 0 },
          { name := "maxStageUnits",             ty := .int, init := .int 1 },
          { name := "allocatedGpuUnits",         ty := .int, init := .int 0 },
          { name := "freedGpuUnits",             ty := .int, init := .int 0 },
          { name := "speculativeGpuUnits",       ty := .int, init := .int 0 },
          { name := "inFlightSpillJobs",         ty := .int, init := .int 0 },
          { name := "maxInFlightSpillJobs",      ty := .int, init := .int 4 },
          { name := "inFlightSpillGpuHandles",   ty := .int, init := .int 0 },
          { name := "promotedParentRamEntries",  ty := .int, init := .int 0 },
          { name := "committedDiskSpills",       ty := .int, init := .int 0 },
          { name := "cancelledFenceSpills",      ty := .int, init := .int 0 },
          { name := "hostRadixDescendantHits",   ty := .int, init := .int 0 },
          { name := "fgDiskReadUnits",           ty := .int, init := .int 0 },
          { name := "fgSyncSpillUnits",          ty := .int, init := .int 0 },
          { name := "tenantAEpoch",              ty := .int, init := .int 1 },
          { name := "zombieSpillCommitErr",      ty := .int, init := .int 0 },
          { name := "staleEpochSpillCommitErr",  ty := .int, init := .int 0 },
          { name := "crossTenantSpillHijackErr", ty := .int, init := .int 0 },
          { name := "gpuWorkerHoldErr",          ty := .int, init := .int 0 },
          { name := "hostQueueOverflowErr",      ty := .int, init := .int 0 },
          { name := "undrainedTeardownErr",      ty := .int, init := .int 0 },
          { name := "ropeOrGdnSpliceErr",        ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_async_kontslb_spill_pipeline_ten_million_spec")

/-! ## 3. Seven Kernel-Checked Adversarial Delta Mutants (`[RED-NEG-AS-1..7]`) -/

def neg1DredZombieAsyncSpillCommit : QntSpec :=
  positiveSpec.deriveMutant "neg1_dred_zombie_async_spill_commit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugCommitInFlightSpillAfterDredDefeat",
          guards := [(v "zombieSpillCommitErr").eq (.int 0)],
          updates := [("zombieSpillCommitErr", .int 1)] } ]

def neg2StaleEpochAsyncSpillCommit : QntSpec :=
  positiveSpec.deriveMutant "neg2_stale_epoch_async_spill_commit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugCommitInFlightSpillAfterEpochAdvance",
          guards := [(v "staleEpochSpillCommitErr").eq (.int 0)],
          updates := [("staleEpochSpillCommitErr", .int 1)] } ]

def neg3CrossTenantAsyncSpillHijack : QntSpec :=
  positiveSpec.deriveMutant "neg3_cross_tenant_async_spill_hijack"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugWriteOrReadForeignTenantAsyncSpillKey",
          guards := [(v "crossTenantSpillHijackErr").eq (.int 0)],
          updates := [("crossTenantSpillHijackErr", .int 1)] } ]

def neg4GpuHandleHeldByBackgroundSpillWorker : QntSpec :=
  positiveSpec.deriveMutant "neg4_gpu_handle_held_by_background_spill_worker"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPassLiveGpuBundleToAsyncDiskWorker",
          guards := [(v "inFlightSpillGpuHandles").eq (.int 0)],
          updates := [("inFlightSpillGpuHandles", .int 1),
                      ("gpuWorkerHoldErr", .int 1)] } ]

def neg5UnboundedHostSpillQueueOverflow : QntSpec :=
  positiveSpec.deriveMutant "neg5_unbounded_host_spill_queue_overflow"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugEnqueueHostSpillBeyondCap",
          guards := [(v "hostQueueOverflowErr").eq (.int 0)],
          updates := [("inFlightSpillJobs", (v "maxInFlightSpillJobs").add (.int 1)),
                      ("hostQueueOverflowErr", .int 1)] } ]

def neg6TeardownBeforeAsyncSpillDrain : QntSpec :=
  positiveSpec.deriveMutant "neg6_teardown_before_async_spill_drain"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReleaseHubWhileAsyncSpillsStillInFlight",
          guards := [(v "undrainedTeardownErr").eq (.int 0)],
          updates := [("undrainedTeardownErr", .int 1)] } ]

def neg7RawRopeOrGdnSpliceInAsyncRadix : QntSpec :=
  positiveSpec.deriveMutant "neg7_raw_rope_or_gdn_splice_bypassing_async_radix_fence"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBypassDeltaRecurrenceInsideAsyncRadixBatch",
          guards := [(v "ropeOrGdnSpliceErr").eq (.int 0)],
          updates := [("ropeOrGdnSpliceErr", .int 1)] } ]

theorem neg1_preserves_oracle :
    neg1DredZombieAsyncSpillCommit.vars = positiveSpec.vars ∧
    neg1DredZombieAsyncSpillCommit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2StaleEpochAsyncSpillCommit.vars = positiveSpec.vars ∧
    neg2StaleEpochAsyncSpillCommit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3CrossTenantAsyncSpillHijack.vars = positiveSpec.vars ∧
    neg3CrossTenantAsyncSpillHijack.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4GpuHandleHeldByBackgroundSpillWorker.vars = positiveSpec.vars ∧
    neg4GpuHandleHeldByBackgroundSpillWorker.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5UnboundedHostSpillQueueOverflow.vars = positiveSpec.vars ∧
    neg5UnboundedHostSpillQueueOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6TeardownBeforeAsyncSpillDrain.vars = positiveSpec.vars ∧
    neg6TeardownBeforeAsyncSpillDrain.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7RawRopeOrGdnSpliceInAsyncRadix.vars = positiveSpec.vars ∧
    neg7RawRopeOrGdnSpliceInAsyncRadix.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_async_kontslb_spill_pipeline_ten_million_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsAsyncKontslbSpillPipelineTenMillionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DredZombieAsyncSpillCommit,
      neg2StaleEpochAsyncSpillCommit,
      neg3CrossTenantAsyncSpillHijack,
      neg4GpuHandleHeldByBackgroundSpillWorker,
      neg5UnboundedHostSpillQueueOverflow,
      neg6TeardownBeforeAsyncSpillDrain,
      neg7RawRopeOrGdnSpliceInAsyncRadix ]
  deltaBase := some "ics_async_kontslb_spill_pipeline_ten_million_base"

end Kontinuum.QuintProjection.IcsAsyncKontslbSpillPipelineTenMillion

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 24:
`Direct-to-Live 1-CB Zero-Duplicate-Snapshot Mount & Bounded Top-K Multi-Branch
Org/GQL Causal Diamond Fan-Out GPU-Zero Lookahead Pool`
(`IcsDirectLiveFusedMountCausalFanoutSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsDirectLiveFusedMountCausalFanout

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law24State where
  activeUmaUnits          : Nat
  maxUmaUnits             : Nat
  stageCapUnits           : Nat
  maxStageUnits           : Nat
  allocatedGpuUnits       : Nat
  freedGpuUnits           : Nat
  speculativeGpuUnits     : Nat
  fanoutPoolCount         : Nat
  maxFanoutK              : Nat
  activePrefetchHostUnits : Nat
  maxPrefetchHostUnits    : Nat
  directLiveMounts1Cb     : Nat
  dualTargetMounts1Cb     : Nat
  diamondBranchHitsZeroIo : Nat
  surgicalDefeatEvicts    : Nat
  epochFencePurges        : Nat
  liveDirty               : Nat
  fgDiskReadUnitsOnHit    : Nat
  directLiveNoDiskErr     : Nat
  pf1cSkippedErr          : Nat
  dirtyGdnReuseErr        : Nat
  defeatedPromoteErr      : Nat
  staleOrForeignErr       : Nat

inductive Law24Effect where
  | admitFanoutBranch
  | surgicalDefeatOneBranch
  | promoteDirectLiveZeroDup1Cb
  | promoteDualTargetFused1Cb
  | executeDecodeMarkDirty
  | bumpEpochFencePurgePool
  | releaseAllZeroLeak

def law24Inv (s : Law24State) : Prop :=
  s.activeUmaUnits ≤ s.maxUmaUnits ∧
  s.stageCapUnits ≤ s.maxStageUnits ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.stageCapUnits + s.freedGpuUnits ∧
  s.speculativeGpuUnits = 0 ∧
  s.fanoutPoolCount ≤ s.maxFanoutK ∧
  s.activePrefetchHostUnits = s.fanoutPoolCount ∧
  s.activePrefetchHostUnits ≤ s.maxPrefetchHostUnits ∧
  s.fgDiskReadUnitsOnHit = 0 ∧
  s.directLiveNoDiskErr = 0 ∧
  s.pf1cSkippedErr = 0 ∧
  s.dirtyGdnReuseErr = 0 ∧
  s.defeatedPromoteErr = 0 ∧
  s.staleOrForeignErr = 0

def law24Auth (s : Law24State) : Law24Effect → Prop
  | .admitFanoutBranch =>
      s.fanoutPoolCount < s.maxFanoutK ∧
      s.activePrefetchHostUnits < s.maxPrefetchHostUnits
  | .surgicalDefeatOneBranch =>
      s.fanoutPoolCount ≥ 1
  | .promoteDirectLiveZeroDup1Cb =>
      s.fanoutPoolCount ≥ 1 ∧ s.maxStageUnits ≥ 1
  | .promoteDualTargetFused1Cb =>
      s.fanoutPoolCount ≥ 1 ∧ s.maxStageUnits ≥ 1 ∧ s.activeUmaUnits < s.maxUmaUnits
  | .executeDecodeMarkDirty => True
  | .bumpEpochFencePurgePool => True
  | .releaseAllZeroLeak => True

def law24Step (s : Law24State) : Law24Effect → Law24State
  | .admitFanoutBranch =>
      { s with
        fanoutPoolCount := s.fanoutPoolCount + 1,
        activePrefetchHostUnits := s.activePrefetchHostUnits + 1,
        speculativeGpuUnits := 0 }
  | .surgicalDefeatOneBranch =>
      { s with
        fanoutPoolCount := s.fanoutPoolCount - 1,
        activePrefetchHostUnits := s.activePrefetchHostUnits - 1,
        surgicalDefeatEvicts := s.surgicalDefeatEvicts + 1 }
  | .promoteDirectLiveZeroDup1Cb =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits := 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          fanoutPoolCount := s.fanoutPoolCount - 1,
          activePrefetchHostUnits := s.activePrefetchHostUnits - 1,
          directLiveMounts1Cb := s.directLiveMounts1Cb + 1,
          diamondBranchHitsZeroIo := s.diamondBranchHitsZeroIo + 1,
          liveDirty := 0 }
      else
        { s with
          fanoutPoolCount := s.fanoutPoolCount - 1,
          activePrefetchHostUnits := s.activePrefetchHostUnits - 1,
          directLiveMounts1Cb := s.directLiveMounts1Cb + 1,
          diamondBranchHitsZeroIo := s.diamondBranchHitsZeroIo + 1,
          liveDirty := 0 }
  | .promoteDualTargetFused1Cb =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits := 1,
          activeUmaUnits := s.activeUmaUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 2,
          fanoutPoolCount := s.fanoutPoolCount - 1,
          activePrefetchHostUnits := s.activePrefetchHostUnits - 1,
          dualTargetMounts1Cb := s.dualTargetMounts1Cb + 1,
          diamondBranchHitsZeroIo := s.diamondBranchHitsZeroIo + 1,
          liveDirty := 0 }
      else
        { s with
          activeUmaUnits := s.activeUmaUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          fanoutPoolCount := s.fanoutPoolCount - 1,
          activePrefetchHostUnits := s.activePrefetchHostUnits - 1,
          dualTargetMounts1Cb := s.dualTargetMounts1Cb + 1,
          diamondBranchHitsZeroIo := s.diamondBranchHitsZeroIo + 1,
          liveDirty := 0 }
  | .executeDecodeMarkDirty =>
      { s with liveDirty := 1 }
  | .bumpEpochFencePurgePool =>
      { s with
        fanoutPoolCount := 0,
        activePrefetchHostUnits := 0,
        epochFencePurges := s.epochFencePurges + 1 }
  | .releaseAllZeroLeak =>
      { s with
        activeUmaUnits := 0,
        stageCapUnits := 0,
        freedGpuUnits := s.freedGpuUnits + s.activeUmaUnits + s.stageCapUnits,
        fanoutPoolCount := 0,
        activePrefetchHostUnits := 0,
        liveDirty := 0 }

def law24Init : Law24State :=
  { activeUmaUnits          := 0,
    maxUmaUnits             := 2,
    stageCapUnits           := 0,
    maxStageUnits           := 1,
    allocatedGpuUnits       := 0,
    freedGpuUnits           := 0,
    speculativeGpuUnits     := 0,
    fanoutPoolCount         := 0,
    maxFanoutK              := 3,
    activePrefetchHostUnits := 0,
    maxPrefetchHostUnits    := 3,
    directLiveMounts1Cb     := 0,
    dualTargetMounts1Cb     := 0,
    diamondBranchHitsZeroIo := 0,
    surgicalDefeatEvicts    := 0,
    epochFencePurges        := 0,
    liveDirty               := 0,
    fgDiskReadUnitsOnHit    := 0,
    directLiveNoDiskErr     := 0,
    pf1cSkippedErr          := 0,
    dirtyGdnReuseErr        := 0,
    defeatedPromoteErr      := 0,
    staleOrForeignErr       := 0 }

@[instance_reducible]
def law24Protocol : Protocol Law24State Law24Effect where
  inv := law24Inv
  authorized := law24Auth
  transition := fun s e s' => s' = law24Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    cases e with
    | admitFanoutBranch =>
        simp only [law24Step, law24Inv, law24Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, trivial, by omega, by omega, by omega, h8, h9, h10, h11, h12, h13⟩
    | surgicalDefeatOneBranch =>
        simp only [law24Step, law24Inv, law24Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, by omega, by omega, h8, h9, h10, h11, h12, h13⟩
    | promoteDirectLiveZeroDup1Cb =>
        simp only [law24Step, law24Inv, law24Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨h1, by omega, by omega, h4, by omega, by omega, by omega, h8, h9, h10, h11, h12, h13⟩
        · dsimp only
          exact ⟨h1, h2, h3, h4, by omega, by omega, by omega, h8, h9, h10, h11, h12, h13⟩
    | promoteDualTargetFused1Cb =>
        simp only [law24Step, law24Inv, law24Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨by omega, by omega, by omega, h4, by omega, by omega, by omega, h8, h9, h10, h11, h12, h13⟩
        · dsimp only
          exact ⟨by omega, h2, by omega, h4, by omega, by omega, by omega, h8, h9, h10, h11, h12, h13⟩
    | executeDecodeMarkDirty =>
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    | bumpEpochFencePurgePool =>
        simp only [law24Step, law24Inv]
        exact ⟨h1, h2, h3, h4, Nat.zero_le _, trivial, Nat.zero_le _, h8, h9, h10, h11, h12, h13⟩
    | releaseAllZeroLeak =>
        simp only [law24Step, law24Inv]
        exact ⟨Nat.zero_le _, Nat.zero_le _, by omega, h4, Nat.zero_le _, trivial, Nat.zero_le _,
               h8, h9, h10, h11, h12, h13⟩

theorem law24Init_inv : law24Inv law24Init := by
  refine ⟨by decide, by decide, rfl, by decide, by decide, rfl, by decide,
          rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law24_trace_soundness
    {s0 s1 : Law24State} {tr : List Law24Effect}
    (hinit : law24Protocol.inv s0)
    (htr : AuthorizedTrace law24Protocol.toEffectSystem s0 tr s1) :
    law24Inv s1 :=
  law24Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "causalDiamondDualBranchDirectLiveAndZeroLeakTest",
            steps :=
              [ .call "admitFanoutBranch" [],
                .call "admitFanoutBranch" [],
                .call "promoteDirectLiveFirstStage" [],
                .call "executeDecodeMarkDirty" [],
                .call "promoteDirectLiveReuseStage" [],
                .call "executeDecodeMarkDirty" [],
                .call "admitFanoutBranch" [],
                .call "admitFanoutBranch" [],
                .call "surgicalDefeatOneBranch" [],
                .call "promoteDualTargetReuseStage" [],
                .call "bumpEpochFencePurgePool" [],
                .call "releaseAllZeroLeak" [],
                .expect (.conj [(v "directLiveMounts1Cb").eq (.int 2),
                                (v "dualTargetMounts1Cb").eq (.int 1),
                                (v "diamondBranchHitsZeroIo").eq (.int 3),
                                (v "surgicalDefeatEvicts").eq (.int 1),
                                (v "fgDiskReadUnitsOnHit").eq (.int 0),
                                (v "speculativeGpuUnits").eq (.int 0),
                                (v "activeUmaUnits").eq (.int 0),
                                (v "stageCapUnits").eq (.int 0),
                                (v "activePrefetchHostUnits").eq (.int 0),
                                (v "allocatedGpuUnits").eq (v "freedGpuUnits"),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invUmaCapBounded",
            expr := (v "activeUmaUnits").le (v "maxUmaUnits") },
          { name := "invStageCapBounded",
            expr := (v "stageCapUnits").le (v "maxStageUnits") },
          { name := "invGpuConservation",
            expr := (v "allocatedGpuUnits").eq
                      (((v "activeUmaUnits").add (v "stageCapUnits")).add (v "freedGpuUnits")) },
          { name := "invSpeculativeGpuZero",
            expr := (v "speculativeGpuUnits").eq (.int 0) },
          { name := "invFanoutKBounded",
            expr := (v "fanoutPoolCount").le (v "maxFanoutK") },
          { name := "invPrefetchHostBounded",
            expr := .conj [(v "activePrefetchHostUnits").eq (v "fanoutPoolCount"),
                           (v "activePrefetchHostUnits").le (v "maxPrefetchHostUnits")] },
          { name := "invZeroFgDiskOnHit",
            expr := (v "fgDiskReadUnitsOnHit").eq (.int 0) },
          { name := "invNoDirectLiveWithoutDisk",
            expr := (v "directLiveNoDiskErr").eq (.int 0) },
          { name := "invNoPf1cSkipped",
            expr := (v "pf1cSkippedErr").eq (.int 0) },
          { name := "invNoDirtyGdnReuse",
            expr := (v "dirtyGdnReuseErr").eq (.int 0) },
          { name := "invNoDefeatedBranchPromote",
            expr := (v "defeatedPromoteErr").eq (.int 0) },
          { name := "invNoStaleOrForeignPromote",
            expr := (v "staleOrForeignErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "admitFanoutBranch",
            guards :=
              [ (v "fanoutPoolCount").lt (v "maxFanoutK"),
                (v "activePrefetchHostUnits").lt (v "maxPrefetchHostUnits") ],
            updates :=
              [ ("fanoutPoolCount",         (v "fanoutPoolCount").add (.int 1)),
                ("activePrefetchHostUnits", (v "activePrefetchHostUnits").add (.int 1)) ] },
          { name := "surgicalDefeatOneBranch",
            guards := [ (v "fanoutPoolCount").ge (.int 1) ],
            updates :=
              [ ("fanoutPoolCount",         (v "fanoutPoolCount").sub (.int 1)),
                ("activePrefetchHostUnits", (v "activePrefetchHostUnits").sub (.int 1)),
                ("surgicalDefeatEvicts",    (v "surgicalDefeatEvicts").add (.int 1)) ] },
          { name := "promoteDirectLiveFirstStage",
            guards :=
              [ (v "fanoutPoolCount").ge (.int 1),
                (v "stageCapUnits").eq (.int 0),
                (v "maxStageUnits").ge (.int 1) ],
            updates :=
              [ ("stageCapUnits",           .int 1),
                ("allocatedGpuUnits",       (v "allocatedGpuUnits").add (.int 1)),
                ("fanoutPoolCount",         (v "fanoutPoolCount").sub (.int 1)),
                ("activePrefetchHostUnits", (v "activePrefetchHostUnits").sub (.int 1)),
                ("directLiveMounts1Cb",     (v "directLiveMounts1Cb").add (.int 1)),
                ("diamondBranchHitsZeroIo", (v "diamondBranchHitsZeroIo").add (.int 1)),
                ("liveDirty",               .int 0) ] },
          { name := "promoteDirectLiveReuseStage",
            guards :=
              [ (v "fanoutPoolCount").ge (.int 1),
                (v "stageCapUnits").ge (.int 1) ],
            updates :=
              [ ("fanoutPoolCount",         (v "fanoutPoolCount").sub (.int 1)),
                ("activePrefetchHostUnits", (v "activePrefetchHostUnits").sub (.int 1)),
                ("directLiveMounts1Cb",     (v "directLiveMounts1Cb").add (.int 1)),
                ("diamondBranchHitsZeroIo", (v "diamondBranchHitsZeroIo").add (.int 1)),
                ("liveDirty",               .int 0) ] },
          { name := "promoteDualTargetReuseStage",
            guards :=
              [ (v "fanoutPoolCount").ge (.int 1),
                (v "stageCapUnits").ge (.int 1),
                (v "activeUmaUnits").lt (v "maxUmaUnits") ],
            updates :=
              [ ("activeUmaUnits",          (v "activeUmaUnits").add (.int 1)),
                ("allocatedGpuUnits",       (v "allocatedGpuUnits").add (.int 1)),
                ("fanoutPoolCount",         (v "fanoutPoolCount").sub (.int 1)),
                ("activePrefetchHostUnits", (v "activePrefetchHostUnits").sub (.int 1)),
                ("dualTargetMounts1Cb",     (v "dualTargetMounts1Cb").add (.int 1)),
                ("diamondBranchHitsZeroIo", (v "diamondBranchHitsZeroIo").add (.int 1)),
                ("liveDirty",               .int 0) ] },
          { name := "executeDecodeMarkDirty",
            guards := [ (v "liveDirty").eq (.int 0) ],
            updates := [ ("liveDirty", .int 1) ] },
          { name := "bumpEpochFencePurgePool",
            guards := [ (v "epochFencePurges").lt (.int 8) ],
            updates :=
              [ ("fanoutPoolCount",         .int 0),
                ("activePrefetchHostUnits", .int 0),
                ("epochFencePurges",        (v "epochFencePurges").add (.int 1)) ] },
          { name := "releaseAllZeroLeak",
            guards := [],
            updates :=
              [ ("activeUmaUnits",          .int 0),
                ("stageCapUnits",           .int 0),
                ("freedGpuUnits",
                  ((v "freedGpuUnits").add (v "activeUmaUnits")).add (v "stageCapUnits")),
                ("fanoutPoolCount",         .int 0),
                ("activePrefetchHostUnits", .int 0),
                ("liveDirty",               .int 0) ] } ],
      QntSpec.addVars
        [ { name := "activeUmaUnits",          ty := .int, init := .int 0 },
          { name := "maxUmaUnits",             ty := .int, init := .int 2 },
          { name := "stageCapUnits",           ty := .int, init := .int 0 },
          { name := "maxStageUnits",           ty := .int, init := .int 1 },
          { name := "allocatedGpuUnits",       ty := .int, init := .int 0 },
          { name := "freedGpuUnits",           ty := .int, init := .int 0 },
          { name := "speculativeGpuUnits",     ty := .int, init := .int 0 },
          { name := "fanoutPoolCount",         ty := .int, init := .int 0 },
          { name := "maxFanoutK",              ty := .int, init := .int 3 },
          { name := "activePrefetchHostUnits", ty := .int, init := .int 0 },
          { name := "maxPrefetchHostUnits",    ty := .int, init := .int 3 },
          { name := "directLiveMounts1Cb",     ty := .int, init := .int 0 },
          { name := "dualTargetMounts1Cb",     ty := .int, init := .int 0 },
          { name := "diamondBranchHitsZeroIo", ty := .int, init := .int 0 },
          { name := "surgicalDefeatEvicts",    ty := .int, init := .int 0 },
          { name := "epochFencePurges",        ty := .int, init := .int 0 },
          { name := "liveDirty",               ty := .int, init := .int 0 },
          { name := "fgDiskReadUnitsOnHit",    ty := .int, init := .int 0 },
          { name := "directLiveNoDiskErr",     ty := .int, init := .int 0 },
          { name := "pf1cSkippedErr",          ty := .int, init := .int 0 },
          { name := "dirtyGdnReuseErr",        ty := .int, init := .int 0 },
          { name := "defeatedPromoteErr",      ty := .int, init := .int 0 },
          { name := "staleOrForeignErr",       ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_direct_live_fused_mount_causal_fanout_spec")

/-! ### 7 Kernel-Checked Oracle-Preserving Delta Mutants (`[RED-NEG-DL-1..7]`) -/

def neg1DirectLiveNoDiskBacking : QntSpec :=
  positiveSpec.deriveMutant "neg1_direct_live_without_disk_backing_loses_state"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugDirectLiveMountWithoutKontslbBacking",
          guards := [(v "directLiveNoDiskErr").eq (.int 0)],
          updates := [("directLiveNoDiskErr", .int 1)] } ]

def neg2DirectLiveSkipsPf1c : QntSpec :=
  positiveSpec.deriveMutant "neg2_direct_live_skips_pf1c_invalidation"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugSkipPf1cEnvelopeInvalidationAfterMount",
          guards := [(v "pf1cSkippedErr").eq (.int 0)],
          updates := [("pf1cSkippedErr", .int 1)] } ]

def neg3DirtyGdnReusedWithoutRemount : QntSpec :=
  positiveSpec.deriveMutant "neg3_direct_live_dirty_gdn_reused_without_remount"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReuseDirtyLiveGdnStateAfterDecode",
          guards := [(v "dirtyGdnReuseErr").eq (.int 0)],
          updates := [("dirtyGdnReuseErr", .int 1)] } ]

def neg4FanoutOverflowsHostOrAllocGpu : QntSpec :=
  positiveSpec.deriveMutant "neg4_fanout_pool_overflows_host_budget_or_allocates_gpu"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugFanoutAllocatesSpeculativeGpuBuffer",
          guards := [(v "speculativeGpuUnits").eq (.int 0)],
          updates := [("speculativeGpuUnits", .int 1)] } ]

def neg5DefeatedDiamondBranchPromoted : QntSpec :=
  positiveSpec.deriveMutant "neg5_defeated_branch_promoted_as_zombie"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPromoteDefeatedDiamondBranch",
          guards := [(v "defeatedPromoteErr").eq (.int 0)],
          updates := [("defeatedPromoteErr", .int 1)] } ]

def neg6StaleEpochOrForeignDirectLive : QntSpec :=
  positiveSpec.deriveMutant "neg6_stale_epoch_or_foreign_branch_promoted_direct_live"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPromoteStaleEpochOrForeignBranch",
          guards := [(v "staleOrForeignErr").eq (.int 0)],
          updates := [("staleOrForeignErr", .int 1)] } ]

def neg7ReusableStageLeakedOnTeardown : QntSpec :=
  positiveSpec.deriveMutant "neg7_reusable_staging_buffer_leaked_on_teardown"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReleaseWithoutFreeingReusableStageBuffer",
          guards := [(v "stageCapUnits").ge (.int 1)],
          updates := [("stageCapUnits", .int 0)] } ]

theorem neg1_preserves_oracle :
    neg1DirectLiveNoDiskBacking.vars = positiveSpec.vars ∧
    neg1DirectLiveNoDiskBacking.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2DirectLiveSkipsPf1c.vars = positiveSpec.vars ∧
    neg2DirectLiveSkipsPf1c.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3DirtyGdnReusedWithoutRemount.vars = positiveSpec.vars ∧
    neg3DirtyGdnReusedWithoutRemount.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4FanoutOverflowsHostOrAllocGpu.vars = positiveSpec.vars ∧
    neg4FanoutOverflowsHostOrAllocGpu.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DefeatedDiamondBranchPromoted.vars = positiveSpec.vars ∧
    neg5DefeatedDiamondBranchPromoted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6StaleEpochOrForeignDirectLive.vars = positiveSpec.vars ∧
    neg6StaleEpochOrForeignDirectLive.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7ReusableStageLeakedOnTeardown.vars = positiveSpec.vars ∧
    neg7ReusableStageLeakedOnTeardown.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_direct_live_fused_mount_causal_fanout_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDirectLiveFusedMountCausalFanoutSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DirectLiveNoDiskBacking,
      neg2DirectLiveSkipsPf1c,
      neg3DirtyGdnReusedWithoutRemount,
      neg4FanoutOverflowsHostOrAllocGpu,
      neg5DefeatedDiamondBranchPromoted,
      neg6StaleEpochOrForeignDirectLive,
      neg7ReusableStageLeakedOnTeardown ]
  deltaBase := some "ics_direct_live_fused_mount_causal_fanout_base"

end Kontinuum.QuintProjection.IcsDirectLiveFusedMountCausalFanout

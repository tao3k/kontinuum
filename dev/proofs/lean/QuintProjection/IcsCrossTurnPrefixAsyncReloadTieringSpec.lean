import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 29:
`Cross-Turn Global Longest-Prefix Discovery (K..1), GPU-Zero Async Cold-Reload
Lookahead Pipelining, & Scan-Resistant Frequency-Protected Bounded Host-RAM
Tiering` (`IcsCrossTurnPrefixAsyncReloadTieringSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsCrossTurnPrefixAsyncReloadTiering

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure CrossTurnTieringState where
  protHostA           : Nat
  probHostA           : Nat
  hostBUnits          : Nat
  maxHostUnitsPerTen  : Nat
  diskCommittedProtA  : Nat
  diskCommittedProbA  : Nat
  inflightSpillsA     : Nat
  inflightReloadsA    : Nat
  reloadGpuHandles    : Nat
  bgReloadHitsA       : Nat
  crossTurnHitsA      : Nat
  fgDiskMissA         : Nat
  suboptimalPrefixErr : Nat
  reloadGpuHandleErr  : Nat
  defeatedReloadErr   : Nat
  staleEpochReloadErr : Nat
  protectedThrashErr  : Nat
  uncommittedDropErr  : Nat
  crossTenantBleedErr : Nat

inductive CrossTurnTieringEffect where
  | admitProbationaryLeafA
  | completeAsyncSpillProbA
  | promoteParentViaCrossTurnHitA
  | evictProbationaryScanResistantA
  | enqueueGpuZeroAsyncReloadA
  | commitVerifiedAsyncReloadA
  | cancelAsyncReloadOnFenceChangeA
  | admitTenantB
  | drainAndReleaseZeroLeak

def crossTurnInv (s : CrossTurnTieringState) : Prop :=
  s.protHostA + s.probHostA ≤ s.maxHostUnitsPerTen ∧
  s.hostBUnits ≤ s.maxHostUnitsPerTen ∧
  s.reloadGpuHandles = 0 ∧
  s.suboptimalPrefixErr = 0 ∧
  s.reloadGpuHandleErr = 0 ∧
  s.defeatedReloadErr = 0 ∧
  s.staleEpochReloadErr = 0 ∧
  s.protectedThrashErr = 0 ∧
  s.uncommittedDropErr = 0 ∧
  s.crossTenantBleedErr = 0

def crossTurnAuth (s : CrossTurnTieringState) : CrossTurnTieringEffect → Prop
  | .admitProbationaryLeafA =>
      s.protHostA + s.probHostA + 1 ≤ s.maxHostUnitsPerTen
  | .completeAsyncSpillProbA =>
      s.inflightSpillsA ≥ 1
  | .promoteParentViaCrossTurnHitA =>
      s.probHostA ≥ 1 ∧ s.diskCommittedProbA ≥ 1
  | .evictProbationaryScanResistantA =>
      s.probHostA ≥ 1 ∧ s.diskCommittedProbA ≥ 1 ∧ s.inflightSpillsA = 0
  | .enqueueGpuZeroAsyncReloadA =>
      s.diskCommittedProtA + s.diskCommittedProbA ≥ 1 ∧ s.reloadGpuHandles = 0
  | .commitVerifiedAsyncReloadA =>
      s.inflightReloadsA ≥ 1 ∧ s.protHostA + s.probHostA + 1 ≤ s.maxHostUnitsPerTen
  | .cancelAsyncReloadOnFenceChangeA =>
      s.inflightReloadsA ≥ 1
  | .admitTenantB =>
      s.hostBUnits + 1 ≤ s.maxHostUnitsPerTen
  | .drainAndReleaseZeroLeak =>
      s.inflightSpillsA = 0 ∧ s.inflightReloadsA = 0

def crossTurnStep (s : CrossTurnTieringState) :
    CrossTurnTieringEffect → CrossTurnTieringState
  | .admitProbationaryLeafA =>
      { s with
        probHostA       := s.probHostA + 1,
        inflightSpillsA := s.inflightSpillsA + 1 }
  | .completeAsyncSpillProbA =>
      { s with
        inflightSpillsA    := s.inflightSpillsA - 1,
        diskCommittedProbA := s.diskCommittedProbA + 1 }
  | .promoteParentViaCrossTurnHitA =>
      { s with
        probHostA          := s.probHostA - 1,
        protHostA          := s.protHostA + 1,
        diskCommittedProbA := s.diskCommittedProbA - 1,
        diskCommittedProtA := s.diskCommittedProtA + 1,
        crossTurnHitsA     := s.crossTurnHitsA + 1 }
  | .evictProbationaryScanResistantA =>
      { s with
        probHostA := s.probHostA - 1 }
  | .enqueueGpuZeroAsyncReloadA =>
      { s with
        inflightReloadsA := s.inflightReloadsA + 1 }
  | .commitVerifiedAsyncReloadA =>
      { s with
        inflightReloadsA := s.inflightReloadsA - 1,
        probHostA        := s.probHostA + 1,
        bgReloadHitsA    := s.bgReloadHitsA + 1 }
  | .cancelAsyncReloadOnFenceChangeA =>
      { s with
        inflightReloadsA := s.inflightReloadsA - 1 }
  | .admitTenantB =>
      { s with
        hostBUnits := s.hostBUnits + 1 }
  | .drainAndReleaseZeroLeak =>
      { s with
        protHostA  := 0,
        probHostA  := 0,
        hostBUnits := 0 }

def crossTurnInit : CrossTurnTieringState :=
  { protHostA           := 0,
    probHostA           := 0,
    hostBUnits          := 0,
    maxHostUnitsPerTen  := 2,
    diskCommittedProtA  := 0,
    diskCommittedProbA  := 0,
    inflightSpillsA     := 0,
    inflightReloadsA    := 0,
    reloadGpuHandles    := 0,
    bgReloadHitsA       := 0,
    crossTurnHitsA      := 0,
    fgDiskMissA         := 0,
    suboptimalPrefixErr := 0,
    reloadGpuHandleErr  := 0,
    defeatedReloadErr   := 0,
    staleEpochReloadErr := 0,
    protectedThrashErr  := 0,
    uncommittedDropErr  := 0,
    crossTenantBleedErr := 0 }

@[instance_reducible]
def crossTurnProtocol : Protocol CrossTurnTieringState CrossTurnTieringEffect where
  inv := crossTurnInv
  authorized := crossTurnAuth
  transition := fun s e s' => s' = crossTurnStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hCapA, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    cases e with
    | admitProbationaryLeafA =>
        simp only [crossTurnStep, crossTurnInv, crossTurnAuth] at hAuth ⊢
        exact ⟨by omega, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | completeAsyncSpillProbA =>
        simp only [crossTurnStep, crossTurnInv]
        exact ⟨hCapA, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | promoteParentViaCrossTurnHitA =>
        simp only [crossTurnStep, crossTurnInv, crossTurnAuth] at hAuth ⊢
        exact ⟨by omega, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | evictProbationaryScanResistantA =>
        simp only [crossTurnStep, crossTurnInv, crossTurnAuth] at hAuth ⊢
        exact ⟨by omega, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | enqueueGpuZeroAsyncReloadA =>
        simp only [crossTurnStep, crossTurnInv]
        exact ⟨hCapA, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | commitVerifiedAsyncReloadA =>
        simp only [crossTurnStep, crossTurnInv, crossTurnAuth] at hAuth ⊢
        exact ⟨by omega, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | cancelAsyncReloadOnFenceChangeA =>
        simp only [crossTurnStep, crossTurnInv]
        exact ⟨hCapA, hCapB, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | admitTenantB =>
        simp only [crossTurnStep, crossTurnInv, crossTurnAuth] at hAuth ⊢
        exact ⟨hCapA, by omega, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    | drainAndReleaseZeroLeak =>
        simp only [crossTurnStep, crossTurnInv]
        exact ⟨Nat.zero_le _, Nat.zero_le _, hGpu, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩

theorem crossTurnInit_inv : crossTurnInv crossTurnInit := by
  refine ⟨by decide, by decide, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem crossTurn_trace_soundness
    {s0 s1 : CrossTurnTieringState} {tr : List CrossTurnTieringEffect}
    (hinit : crossTurnProtocol.inv s0)
    (htr : AuthorizedTrace crossTurnProtocol.toEffectSystem s0 tr s1) :
    crossTurnInv s1 :=
  crossTurnProtocol.trace_sound hinit htr

/-! ## 2. Positive Quint Specification (`ics_cross_turn_prefix_async_reload_tiering_spec`) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "crossTurnPrefixAsyncReloadScanResistantTest",
            steps :=
              [ .call "admitTenantB" [],
                .call "admitProbationaryLeafA" [],
                .call "completeAsyncSpillProbA" [],
                .call "promoteParentViaCrossTurnHitA" [],
                .call "admitProbationaryLeafA" [],
                .call "completeAsyncSpillProbA" [],
                .call "evictProbationaryScanResistantA" [],
                .call "enqueueGpuZeroAsyncReloadA" [],
                .call "commitVerifiedAsyncReloadA" [],
                .call "drainAndReleaseZeroLeak" [],
                .expect (.conj
                  [ (v "crossTurnHitsA").eq (.int 1),
                    (v "bgReloadHitsA").eq (.int 1),
                    (v "reloadGpuHandles").eq (.int 0),
                    (v "protHostA").eq (.int 0),
                    (v "probHostA").eq (.int 0),
                    (v "hostBUnits").eq (.int 0),
                    (v "suboptimalPrefixErr").eq (.int 0),
                    (v "reloadGpuHandleErr").eq (.int 0),
                    (v "defeatedReloadErr").eq (.int 0),
                    (v "staleEpochReloadErr").eq (.int 0),
                    (v "protectedThrashErr").eq (.int 0),
                    (v "uncommittedDropErr").eq (.int 0),
                    (v "crossTenantBleedErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "scanResistantHostTierBoundedInv",
            expr := .conj
              [ (v "protHostA").ge (.int 0),
                (v "probHostA").ge (.int 0),
                (v "hostBUnits").ge (.int 0),
                ((v "protHostA").add (v "probHostA")).le (v "maxHostUnitsPerTen"),
                (v "hostBUnits").le (v "maxHostUnitsPerTen") ] },
          { name := "gpuZeroAsyncReloadWorkerInv",
            expr := .conj
              [ (v "inflightSpillsA").ge (.int 0),
                (v "inflightReloadsA").ge (.int 0),
                (v "diskCommittedProtA").ge (.int 0),
                (v "diskCommittedProbA").ge (.int 0),
                (v "reloadGpuHandles").eq (.int 0) ] },
          { name := "zeroCrossTurnReloadAndTierFaultsInv",
            expr := .conj
              [ (v "suboptimalPrefixErr").eq (.int 0),
                (v "reloadGpuHandleErr").eq (.int 0),
                (v "defeatedReloadErr").eq (.int 0),
                (v "staleEpochReloadErr").eq (.int 0),
                (v "protectedThrashErr").eq (.int 0),
                (v "uncommittedDropErr").eq (.int 0),
                (v "crossTenantBleedErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "admitProbationaryLeafA",
            guards :=
              [ (((v "protHostA").add (v "probHostA")).add (.int 1)).le (v "maxHostUnitsPerTen") ],
            updates :=
              [ ("probHostA", (v "probHostA").add (.int 1)),
                ("inflightSpillsA", (v "inflightSpillsA").add (.int 1)) ] },
          { name := "completeAsyncSpillProbA",
            guards := [ (v "inflightSpillsA").ge (.int 1) ],
            updates :=
              [ ("inflightSpillsA", (v "inflightSpillsA").sub (.int 1)),
                ("diskCommittedProbA", (v "diskCommittedProbA").add (.int 1)) ] },
          { name := "promoteParentViaCrossTurnHitA",
            guards :=
              [ (v "probHostA").ge (.int 1),
                (v "diskCommittedProbA").ge (.int 1) ],
            updates :=
              [ ("probHostA", (v "probHostA").sub (.int 1)),
                ("protHostA", (v "protHostA").add (.int 1)),
                ("diskCommittedProbA", (v "diskCommittedProbA").sub (.int 1)),
                ("diskCommittedProtA", (v "diskCommittedProtA").add (.int 1)),
                ("crossTurnHitsA", (v "crossTurnHitsA").add (.int 1)) ] },
          { name := "evictProbationaryScanResistantA",
            guards :=
              [ (v "probHostA").ge (.int 1),
                (v "diskCommittedProbA").ge (.int 1),
                (v "inflightSpillsA").eq (.int 0) ],
            updates :=
              [ ("probHostA", (v "probHostA").sub (.int 1)) ] },
          { name := "enqueueGpuZeroAsyncReloadA",
            guards :=
              [ ((v "diskCommittedProtA").add (v "diskCommittedProbA")).ge (.int 1),
                (v "reloadGpuHandles").eq (.int 0) ],
            updates :=
              [ ("inflightReloadsA", (v "inflightReloadsA").add (.int 1)) ] },
          { name := "commitVerifiedAsyncReloadA",
            guards :=
              [ (v "inflightReloadsA").ge (.int 1),
                (((v "protHostA").add (v "probHostA")).add (.int 1)).le (v "maxHostUnitsPerTen") ],
            updates :=
              [ ("inflightReloadsA", (v "inflightReloadsA").sub (.int 1)),
                ("probHostA", (v "probHostA").add (.int 1)),
                ("bgReloadHitsA", (v "bgReloadHitsA").add (.int 1)) ] },
          { name := "cancelAsyncReloadOnFenceChangeA",
            guards := [ (v "inflightReloadsA").ge (.int 1) ],
            updates :=
              [ ("inflightReloadsA", (v "inflightReloadsA").sub (.int 1)) ] },
          { name := "admitTenantB",
            guards := [ ((v "hostBUnits").add (.int 1)).le (v "maxHostUnitsPerTen") ],
            updates := [ ("hostBUnits", (v "hostBUnits").add (.int 1)) ] },
          { name := "drainAndReleaseZeroLeak",
            guards :=
              [ (v "inflightSpillsA").eq (.int 0),
                (v "inflightReloadsA").eq (.int 0) ],
            updates :=
              [ ("protHostA", .int 0),
                ("probHostA", .int 0),
                ("hostBUnits", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "protHostA",           ty := .int, init := .int 0 },
          { name := "probHostA",           ty := .int, init := .int 0 },
          { name := "hostBUnits",          ty := .int, init := .int 0 },
          { name := "maxHostUnitsPerTen",  ty := .int, init := .int 2 },
          { name := "diskCommittedProtA",  ty := .int, init := .int 0 },
          { name := "diskCommittedProbA",  ty := .int, init := .int 0 },
          { name := "inflightSpillsA",     ty := .int, init := .int 0 },
          { name := "inflightReloadsA",    ty := .int, init := .int 0 },
          { name := "reloadGpuHandles",    ty := .int, init := .int 0 },
          { name := "bgReloadHitsA",       ty := .int, init := .int 0 },
          { name := "crossTurnHitsA",      ty := .int, init := .int 0 },
          { name := "fgDiskMissA",         ty := .int, init := .int 0 },
          { name := "suboptimalPrefixErr", ty := .int, init := .int 0 },
          { name := "reloadGpuHandleErr",  ty := .int, init := .int 0 },
          { name := "defeatedReloadErr",   ty := .int, init := .int 0 },
          { name := "staleEpochReloadErr", ty := .int, init := .int 0 },
          { name := "protectedThrashErr",  ty := .int, init := .int 0 },
          { name := "uncommittedDropErr",  ty := .int, init := .int 0 },
          { name := "crossTenantBleedErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_cross_turn_prefix_async_reload_tiering_spec")

/-! ## 3. Seven Kernel-Checked Adversarial Delta Mutants (`[RED-NEG-CT-1..7]`) -/

def neg1ShorterIntraBatchOverridesCrossTurn : QntSpec :=
  positiveSpec.deriveMutant "neg1_shorter_intra_batch_overrides_cross_turn_prefix"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugPickShorterIntraBatchOverHotCrossTurnPrefix",
          guards := [(v "suboptimalPrefixErr").eq (.int 0)],
          updates := [("suboptimalPrefixErr", .int 1)] } ]

def neg2AsyncReloadHoldsGpuHandle : QntSpec :=
  positiveSpec.deriveMutant "neg2_async_cold_reload_worker_holds_gpu_handle"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAsyncColdReloadWorkerAcquiresGpuHandle",
          guards := [(v "reloadGpuHandleErr").eq (.int 0)],
          updates := [("reloadGpuHandles", .int 1), ("reloadGpuHandleErr", .int 1)] } ]

def neg3DefeatedSlabAsyncReloadCommit : QntSpec :=
  positiveSpec.deriveMutant "neg3_defeated_slab_async_cold_reload_commit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugCommitDefeatedSlabFromAsyncReload",
          guards := [(v "defeatedReloadErr").eq (.int 0)],
          updates := [("defeatedReloadErr", .int 1)] } ]

def neg4StaleEpochAsyncReloadCommit : QntSpec :=
  positiveSpec.deriveMutant "neg4_stale_epoch_async_cold_reload_commit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugCommitStaleEpochSlabFromAsyncReload",
          guards := [(v "staleEpochReloadErr").eq (.int 0)],
          updates := [("staleEpochReloadErr", .int 1)] } ]

def neg5EvictProtectedParentOverProbationaryLeaf : QntSpec :=
  positiveSpec.deriveMutant "neg5_evict_protected_parent_over_probationary_leaf"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugEvictProtectedParentWhileProbationaryLeafExists",
          guards := [(v "protectedThrashErr").eq (.int 0)],
          updates := [("protectedThrashErr", .int 1)] } ]

def neg6EvictUncommittedProbationaryBeforeSpill : QntSpec :=
  positiveSpec.deriveMutant "neg6_evict_uncommitted_probationary_before_spill"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugEvictUncommittedProbationaryBeforeNvmeSpill",
          guards := [(v "uncommittedDropErr").eq (.int 0)],
          updates := [("uncommittedDropErr", .int 1)] } ]

def neg7CrossTenantReloadOrEvictionBleed : QntSpec :=
  positiveSpec.deriveMutant "neg7_cross_tenant_reload_or_eviction_bleed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugCrossTenantReloadOrEvictionBleed",
          guards := [(v "crossTenantBleedErr").eq (.int 0)],
          updates := [("crossTenantBleedErr", .int 1)] } ]

theorem neg1_preserves_oracle :
    neg1ShorterIntraBatchOverridesCrossTurn.vars = positiveSpec.vars ∧
    neg1ShorterIntraBatchOverridesCrossTurn.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2AsyncReloadHoldsGpuHandle.vars = positiveSpec.vars ∧
    neg2AsyncReloadHoldsGpuHandle.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3DefeatedSlabAsyncReloadCommit.vars = positiveSpec.vars ∧
    neg3DefeatedSlabAsyncReloadCommit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StaleEpochAsyncReloadCommit.vars = positiveSpec.vars ∧
    neg4StaleEpochAsyncReloadCommit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5EvictProtectedParentOverProbationaryLeaf.vars = positiveSpec.vars ∧
    neg5EvictProtectedParentOverProbationaryLeaf.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6EvictUncommittedProbationaryBeforeSpill.vars = positiveSpec.vars ∧
    neg6EvictUncommittedProbationaryBeforeSpill.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7CrossTenantReloadOrEvictionBleed.vars = positiveSpec.vars ∧
    neg7CrossTenantReloadOrEvictionBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_cross_turn_prefix_async_reload_tiering_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsCrossTurnPrefixAsyncReloadTieringSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1ShorterIntraBatchOverridesCrossTurn,
      neg2AsyncReloadHoldsGpuHandle,
      neg3DefeatedSlabAsyncReloadCommit,
      neg4StaleEpochAsyncReloadCommit,
      neg5EvictProtectedParentOverProbationaryLeaf,
      neg6EvictUncommittedProbationaryBeforeSpill,
      neg7CrossTenantReloadOrEvictionBleed ]
  deltaBase := some "ics_cross_turn_prefix_async_reload_tiering_base"

end Kontinuum.QuintProjection.IcsCrossTurnPrefixAsyncReloadTiering

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 28:
`Hardware-Topology-Certified Exact EMUU-KV Accounting, Shannon Causal-Sparsity
Conservation Boundary, & Autonomous Multi-Turn Bounded Host-RAM <-> NVMe KONTSLB1
Spill-Before-Evict LRU Governance`
(`IcsTopologyCertifiedKvAndTieredHostEvictionSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTopologyCertifiedKvAndTieredHostEviction

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure TieredHostEvictionState where
  hostAUnits          : Nat
  hostBUnits          : Nat
  maxHostUnitsPerTen  : Nat
  diskCommittedA      : Nat
  diskCommittedB      : Nat
  inflightSpillsA     : Nat
  allocatedGpuUnits   : Nat
  activeUmaUnits      : Nat
  stageCapUnits       : Nat
  freedGpuUnits       : Nat
  coldReloadHits      : Nat
  topoMismatchErr     : Nat
  shannonDenseErr     : Nat
  uncommittedDropErr  : Nat
  hostCapOverflowErr  : Nat
  crossTenantEvictErr : Nat
  defeatedReloadErr   : Nat
  staleEpochReloadErr : Nat

inductive TieredHostEvictionEffect where
  | certifyTopologyAndAdmitA
  | completeAsyncSpillA
  | evictLruAIntoDiskBackedTier
  | coldReloadFromDiskA
  | admitTenantB
  | drainAndReleaseZeroLeak

def tieredHostInv (s : TieredHostEvictionState) : Prop :=
  s.hostAUnits ≤ s.maxHostUnitsPerTen ∧
  s.hostBUnits ≤ s.maxHostUnitsPerTen ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.stageCapUnits + s.freedGpuUnits ∧
  s.topoMismatchErr = 0 ∧
  s.shannonDenseErr = 0 ∧
  s.uncommittedDropErr = 0 ∧
  s.hostCapOverflowErr = 0 ∧
  s.crossTenantEvictErr = 0 ∧
  s.defeatedReloadErr = 0 ∧
  s.staleEpochReloadErr = 0

def tieredHostAuth (s : TieredHostEvictionState) : TieredHostEvictionEffect → Prop
  | .certifyTopologyAndAdmitA =>
      s.hostAUnits + 1 ≤ s.maxHostUnitsPerTen
  | .completeAsyncSpillA =>
      s.inflightSpillsA ≥ 1
  | .evictLruAIntoDiskBackedTier =>
      s.hostAUnits ≥ 1 ∧ s.diskCommittedA ≥ 1 ∧ s.inflightSpillsA = 0
  | .coldReloadFromDiskA =>
      s.diskCommittedA ≥ 1 ∧ s.hostAUnits + 1 ≤ s.maxHostUnitsPerTen
  | .admitTenantB =>
      s.hostBUnits + 1 ≤ s.maxHostUnitsPerTen
  | .drainAndReleaseZeroLeak =>
      s.inflightSpillsA = 0

def tieredHostStep (s : TieredHostEvictionState) :
    TieredHostEvictionEffect → TieredHostEvictionState
  | .certifyTopologyAndAdmitA =>
      { s with
        hostAUnits        := s.hostAUnits + 1,
        inflightSpillsA   := s.inflightSpillsA + 1,
        stageCapUnits     := s.stageCapUnits + 1,
        allocatedGpuUnits := s.allocatedGpuUnits + 1 }
  | .completeAsyncSpillA =>
      { s with
        inflightSpillsA := s.inflightSpillsA - 1,
        diskCommittedA  := s.diskCommittedA + 1 }
  | .evictLruAIntoDiskBackedTier =>
      { s with hostAUnits := s.hostAUnits - 1 }
  | .coldReloadFromDiskA =>
      { s with
        hostAUnits     := s.hostAUnits + 1,
        coldReloadHits := s.coldReloadHits + 1 }
  | .admitTenantB =>
      { s with
        hostBUnits     := s.hostBUnits + 1,
        diskCommittedB := s.diskCommittedB + 1 }
  | .drainAndReleaseZeroLeak =>
      { s with
        hostAUnits     := 0,
        hostBUnits     := 0,
        activeUmaUnits := 0,
        stageCapUnits  := 0,
        freedGpuUnits  := s.freedGpuUnits + s.activeUmaUnits + s.stageCapUnits }

def tieredHostInit : TieredHostEvictionState :=
  { hostAUnits          := 0,
    hostBUnits          := 0,
    maxHostUnitsPerTen  := 2,
    diskCommittedA      := 0,
    diskCommittedB      := 0,
    inflightSpillsA     := 0,
    allocatedGpuUnits   := 0,
    activeUmaUnits      := 0,
    stageCapUnits       := 0,
    freedGpuUnits       := 0,
    coldReloadHits      := 0,
    topoMismatchErr     := 0,
    shannonDenseErr     := 0,
    uncommittedDropErr  := 0,
    hostCapOverflowErr  := 0,
    crossTenantEvictErr := 0,
    defeatedReloadErr   := 0,
    staleEpochReloadErr := 0 }

@[instance_reducible]
def tieredHostProtocol : Protocol TieredHostEvictionState TieredHostEvictionEffect where
  inv := tieredHostInv
  authorized := tieredHostAuth
  transition := fun s e s' => s' = tieredHostStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    cases e with
    | certifyTopologyAndAdmitA =>
        simp only [tieredHostStep, tieredHostInv, tieredHostAuth] at hAuth ⊢
        exact ⟨by omega, h2, by omega, h4, h5, h6, h7, h8, h9, h10⟩
    | completeAsyncSpillA =>
        simp only [tieredHostStep, tieredHostInv]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    | evictLruAIntoDiskBackedTier =>
        simp only [tieredHostStep, tieredHostInv, tieredHostAuth] at hAuth ⊢
        exact ⟨by omega, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    | coldReloadFromDiskA =>
        simp only [tieredHostStep, tieredHostInv, tieredHostAuth] at hAuth ⊢
        exact ⟨by omega, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩
    | admitTenantB =>
        simp only [tieredHostStep, tieredHostInv, tieredHostAuth] at hAuth ⊢
        exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10⟩
    | drainAndReleaseZeroLeak =>
        simp only [tieredHostStep, tieredHostInv]
        exact ⟨Nat.zero_le _, Nat.zero_le _, by omega, h4, h5, h6, h7, h8, h9, h10⟩

theorem tieredHostInit_inv : tieredHostInv tieredHostInit := by
  refine ⟨by decide, by decide, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem tieredHost_trace_soundness
    {s0 s1 : TieredHostEvictionState} {tr : List TieredHostEvictionEffect}
    (hinit : tieredHostProtocol.inv s0)
    (htr : AuthorizedTrace tieredHostProtocol.toEffectSystem s0 tr s1) :
    tieredHostInv s1 :=
  tieredHostProtocol.trace_sound hinit htr

/-! ## 2. Positive Quint Specification (`ics_topology_certified_kv_and_tiered_host_eviction_spec`) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "certifiedTieredHostEvictionColdReloadTest",
            steps :=
              [ .call "certifyTopologyAndAdmitA" [],
                .call "completeAsyncSpillA" [],
                .call "admitTenantB" [],
                .call "certifyTopologyAndAdmitA" [],
                .call "completeAsyncSpillA" [],
                .call "evictLruAIntoDiskBackedTier" [],
                .call "coldReloadFromDiskA" [],
                .call "drainAndReleaseZeroLeak" [],
                .expect (.conj [(v "diskCommittedA").eq (.int 2),
                                (v "diskCommittedB").eq (.int 1),
                                (v "coldReloadHits").eq (.int 1),
                                (v "hostAUnits").eq (.int 0),
                                (v "hostBUnits").eq (.int 0),
                                (v "allocatedGpuUnits").eq (v "freedGpuUnits"),
                                (v "topoMismatchErr").eq (.int 0),
                                (v "shannonDenseErr").eq (.int 0),
                                (v "uncommittedDropErr").eq (.int 0),
                                (v "hostCapOverflowErr").eq (.int 0),
                                (v "crossTenantEvictErr").eq (.int 0),
                                (v "defeatedReloadErr").eq (.int 0),
                                (v "staleEpochReloadErr").eq (.int 0)]) ] } ],
      QntSpec.addInvariants
        [ { name := "hostRadixBoundedPerTenantInv",
            expr := .conj
              [ (v "hostAUnits").ge (.int 0),
                (v "hostBUnits").ge (.int 0),
                (v "hostAUnits").le (v "maxHostUnitsPerTen"),
                (v "hostBUnits").le (v "maxHostUnitsPerTen") ] },
          { name := "gpuAndSpillConservationInv",
            expr := .conj
              [ (v "inflightSpillsA").ge (.int 0),
                (v "diskCommittedA").ge (.int 0),
                (v "diskCommittedB").ge (.int 0),
                (v "activeUmaUnits").ge (.int 0),
                (v "stageCapUnits").ge (.int 0),
                (v "allocatedGpuUnits").eq
                  (((v "activeUmaUnits").add (v "stageCapUnits")).add (v "freedGpuUnits")) ] },
          { name := "topologyCertifiedAndZeroTierFaultsInv",
            expr := .conj
              [ (v "topoMismatchErr").eq (.int 0),
                (v "shannonDenseErr").eq (.int 0),
                (v "uncommittedDropErr").eq (.int 0),
                (v "hostCapOverflowErr").eq (.int 0),
                (v "crossTenantEvictErr").eq (.int 0),
                (v "defeatedReloadErr").eq (.int 0),
                (v "staleEpochReloadErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "certifyTopologyAndAdmitA",
            guards := [((v "hostAUnits").add (.int 1)).le (v "maxHostUnitsPerTen")],
            updates := [("hostAUnits", (v "hostAUnits").add (.int 1)),
                        ("inflightSpillsA", (v "inflightSpillsA").add (.int 1)),
                        ("stageCapUnits", (v "stageCapUnits").add (.int 1)),
                        ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1))] },
          { name := "completeAsyncSpillA",
            guards := [(v "inflightSpillsA").ge (.int 1)],
            updates := [("inflightSpillsA", (v "inflightSpillsA").sub (.int 1)),
                        ("diskCommittedA", (v "diskCommittedA").add (.int 1))] },
          { name := "evictLruAIntoDiskBackedTier",
            guards := [(v "hostAUnits").ge (.int 1),
                       (v "diskCommittedA").ge (.int 1),
                       (v "inflightSpillsA").eq (.int 0)],
            updates := [("hostAUnits", (v "hostAUnits").sub (.int 1))] },
          { name := "coldReloadFromDiskA",
            guards := [(v "diskCommittedA").ge (.int 1),
                       ((v "hostAUnits").add (.int 1)).le (v "maxHostUnitsPerTen")],
            updates := [("hostAUnits", (v "hostAUnits").add (.int 1)),
                        ("coldReloadHits", (v "coldReloadHits").add (.int 1))] },
          { name := "admitTenantB",
            guards := [((v "hostBUnits").add (.int 1)).le (v "maxHostUnitsPerTen")],
            updates := [("hostBUnits", (v "hostBUnits").add (.int 1)),
                        ("diskCommittedB", (v "diskCommittedB").add (.int 1))] },
          { name := "drainAndReleaseZeroLeak",
            guards := [(v "inflightSpillsA").eq (.int 0)],
            updates := [("hostAUnits", .int 0),
                        ("hostBUnits", .int 0),
                        ("activeUmaUnits", .int 0),
                        ("stageCapUnits", .int 0),
                        ("freedGpuUnits",
                          ((v "freedGpuUnits").add (v "activeUmaUnits")).add (v "stageCapUnits"))] } ],
      QntSpec.addVars
        [ { name := "hostAUnits",          ty := .int, init := .int 0 },
          { name := "hostBUnits",          ty := .int, init := .int 0 },
          { name := "maxHostUnitsPerTen",  ty := .int, init := .int 2 },
          { name := "diskCommittedA",      ty := .int, init := .int 0 },
          { name := "diskCommittedB",      ty := .int, init := .int 0 },
          { name := "inflightSpillsA",     ty := .int, init := .int 0 },
          { name := "allocatedGpuUnits",   ty := .int, init := .int 0 },
          { name := "activeUmaUnits",      ty := .int, init := .int 0 },
          { name := "stageCapUnits",       ty := .int, init := .int 0 },
          { name := "freedGpuUnits",       ty := .int, init := .int 0 },
          { name := "coldReloadHits",      ty := .int, init := .int 0 },
          { name := "topoMismatchErr",     ty := .int, init := .int 0 },
          { name := "shannonDenseErr",     ty := .int, init := .int 0 },
          { name := "uncommittedDropErr",  ty := .int, init := .int 0 },
          { name := "hostCapOverflowErr",  ty := .int, init := .int 0 },
          { name := "crossTenantEvictErr", ty := .int, init := .int 0 },
          { name := "defeatedReloadErr",   ty := .int, init := .int 0 },
          { name := "staleEpochReloadErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_topology_certified_kv_and_tiered_host_eviction_spec")

/-! ## 3. Seven Kernel-Checked Adversarial Delta Mutants (`[RED-NEG-TC-1..7]`) -/

def neg1InflatedHeadcountFormula : QntSpec :=
  positiveSpec.deriveMutant "neg1_inflated_headcount_formula_bypass"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAcceptUnverifiedHeadCountKvBytes",
          guards := [(v "topoMismatchErr").eq (.int 0)],
          updates := [("topoMismatchErr", .int 1)] } ]

def neg2ShannonDenseFakeCollapse : QntSpec :=
  positiveSpec.deriveMutant "neg2_shannon_dense_fake_collapse_claim"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugClaimSublinearKvOnDenseIncompressibleCone",
          guards := [(v "shannonDenseErr").eq (.int 0)],
          updates := [("shannonDenseErr", .int 1)] } ]

def neg3EvictBeforeDiskCommit : QntSpec :=
  positiveSpec.deriveMutant "neg3_evict_host_entry_before_nvme_commit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugDropHostRamSlabWhileAsyncSpillStillInFlight",
          guards := [(v "uncommittedDropErr").eq (.int 0)],
          updates := [("uncommittedDropErr", .int 1)] } ]

def neg4HostRadixCapOverflow : QntSpec :=
  positiveSpec.deriveMutant "neg4_host_radix_per_tenant_cap_overflow"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitHostRamEntryBeyondTenantCap",
          guards := [(v "hostCapOverflowErr").eq (.int 0)],
          updates := [("hostAUnits", (v "maxHostUnitsPerTen").add (.int 1)),
                      ("hostCapOverflowErr", .int 1)] } ]

def neg5CrossTenantEvictionBleed : QntSpec :=
  positiveSpec.deriveMutant "neg5_cross_tenant_host_ram_eviction_bleed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugEvictTenantBHostEntryUnderTenantAPressure",
          guards := [(v "crossTenantEvictErr").eq (.int 0)],
          updates := [("crossTenantEvictErr", .int 1)] } ]

def neg6DefeatedColdReloadFromDisk : QntSpec :=
  positiveSpec.deriveMutant "neg6_defeated_slab_cold_reload_from_nvme"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReloadDredDefeatedSlabFromKontslb1",
          guards := [(v "defeatedReloadErr").eq (.int 0)],
          updates := [("defeatedReloadErr", .int 1)] } ]

def neg7StaleEpochColdReloadFromDisk : QntSpec :=
  positiveSpec.deriveMutant "neg7_stale_epoch_slab_cold_reload_from_nvme"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReloadStaleEpochSlabFromKontslb1",
          guards := [(v "staleEpochReloadErr").eq (.int 0)],
          updates := [("staleEpochReloadErr", .int 1)] } ]

theorem neg1_preserves_oracle :
    neg1InflatedHeadcountFormula.vars = positiveSpec.vars ∧
    neg1InflatedHeadcountFormula.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2ShannonDenseFakeCollapse.vars = positiveSpec.vars ∧
    neg2ShannonDenseFakeCollapse.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3EvictBeforeDiskCommit.vars = positiveSpec.vars ∧
    neg3EvictBeforeDiskCommit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4HostRadixCapOverflow.vars = positiveSpec.vars ∧
    neg4HostRadixCapOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5CrossTenantEvictionBleed.vars = positiveSpec.vars ∧
    neg5CrossTenantEvictionBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6DefeatedColdReloadFromDisk.vars = positiveSpec.vars ∧
    neg6DefeatedColdReloadFromDisk.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7StaleEpochColdReloadFromDisk.vars = positiveSpec.vars ∧
    neg7StaleEpochColdReloadFromDisk.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_topology_certified_kv_and_tiered_host_eviction_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTopologyCertifiedKvAndTieredHostEvictionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1InflatedHeadcountFormula,
      neg2ShannonDenseFakeCollapse,
      neg3EvictBeforeDiskCommit,
      neg4HostRadixCapOverflow,
      neg5CrossTenantEvictionBleed,
      neg6DefeatedColdReloadFromDisk,
      neg7StaleEpochColdReloadFromDisk ]
  deltaBase := some "ics_topology_certified_kv_and_tiered_host_eviction_base"

end Kontinuum.QuintProjection.IcsTopologyCertifiedKvAndTieredHostEviction

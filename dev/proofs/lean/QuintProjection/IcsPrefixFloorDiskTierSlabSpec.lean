import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 22:
`Monotonic Prefix-Floor Super32 Envelope Conservation (full_env_delta = 0) &
3-Tier Content-Addressed KONTSLB1 Physical EMUU-KV Slab Hierarchy
(Active GPU <-> UMA-Bounded LRU <-> Persistent Disk Spill & Cold-Boot cut_pf = 0)`
(`IcsPrefixFloorDiskTierSlabSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsPrefixFloorDiskTierSlab

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law22State where
  bpatCompactZeroFullRebuilds : Nat
  beyondSwaRewindHops         : Nat
  fullEnvRebuildsOnRollback   : Nat
  activeUmaUnits              : Nat
  maxUmaUnits                 : Nat
  allocatedGpuUnits           : Nat
  freedGpuUnits               : Nat
  diskSpillCount              : Nat
  diskWarmReloadCount         : Nat
  coldBootWarmReloadCount     : Nat
  diskZeroTrustRejects        : Nat
  staleMidblockEnvErr         : Nat
  slabMountStaleEnvErr        : Nat
  umaOverflowErr              : Nat
  foreignOrTamperMountErr     : Nat
  zombieDefeatedMountErr      : Nat
  gdnMissingRecurErr          : Nat

inductive Law22Effect where
  | bpatTreeCompactPreservePrefix
  | beyondSwaRewindPreservePrefix
  | tier1UmaEvictSpillToDisk
  | tier1UmaAdmitSlab
  | tier2EvictionWarmReload
  | tier2ColdBootWarmReload
  | tier2ZeroTrustRejectFallback

def law22Inv (s : Law22State) : Prop :=
  s.fullEnvRebuildsOnRollback = 0 ∧
  s.activeUmaUnits ≤ s.maxUmaUnits ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.freedGpuUnits ∧
  s.staleMidblockEnvErr = 0 ∧
  s.slabMountStaleEnvErr = 0 ∧
  s.umaOverflowErr = 0 ∧
  s.foreignOrTamperMountErr = 0 ∧
  s.zombieDefeatedMountErr = 0 ∧
  s.gdnMissingRecurErr = 0

def law22Auth (s : Law22State) : Law22Effect → Prop
  | .bpatTreeCompactPreservePrefix => True
  | .beyondSwaRewindPreservePrefix => True
  | .tier1UmaEvictSpillToDisk => s.activeUmaUnits ≥ 1
  | .tier1UmaAdmitSlab => s.maxUmaUnits ≥ 1
  | .tier2EvictionWarmReload => s.diskSpillCount ≥ 1 ∧ s.maxUmaUnits ≥ 1
  | .tier2ColdBootWarmReload => s.diskSpillCount ≥ 1 ∧ s.maxUmaUnits ≥ 1
  | .tier2ZeroTrustRejectFallback => True

def law22Step (s : Law22State) : Law22Effect → Law22State
  | .bpatTreeCompactPreservePrefix =>
      { s with bpatCompactZeroFullRebuilds := s.bpatCompactZeroFullRebuilds + 1 }
  | .beyondSwaRewindPreservePrefix =>
      { s with beyondSwaRewindHops := s.beyondSwaRewindHops + 1 }
  | .tier1UmaEvictSpillToDisk =>
      { s with
        activeUmaUnits := s.activeUmaUnits - 1,
        freedGpuUnits := s.freedGpuUnits + 1,
        diskSpillCount := s.diskSpillCount + 1 }
  | .tier1UmaAdmitSlab =>
      if s.activeUmaUnits < s.maxUmaUnits then
        { s with
          activeUmaUnits := s.activeUmaUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1 }
      else
        { s with
          freedGpuUnits := s.freedGpuUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          diskSpillCount := s.diskSpillCount + 1 }
  | .tier2EvictionWarmReload =>
      if s.activeUmaUnits < s.maxUmaUnits then
        { s with
          activeUmaUnits := s.activeUmaUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          diskWarmReloadCount := s.diskWarmReloadCount + 1 }
      else
        { s with
          freedGpuUnits := s.freedGpuUnits + 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          diskSpillCount := s.diskSpillCount + 1,
          diskWarmReloadCount := s.diskWarmReloadCount + 1 }
  | .tier2ColdBootWarmReload =>
      { s with
        activeUmaUnits := 1,
        freedGpuUnits := s.freedGpuUnits + s.activeUmaUnits,
        allocatedGpuUnits := s.allocatedGpuUnits + 1,
        coldBootWarmReloadCount := s.coldBootWarmReloadCount + 1 }
  | .tier2ZeroTrustRejectFallback =>
      { s with diskZeroTrustRejects := s.diskZeroTrustRejects + 1 }

def law22Init : Law22State :=
  { bpatCompactZeroFullRebuilds := 0,
    beyondSwaRewindHops := 0,
    fullEnvRebuildsOnRollback := 0,
    activeUmaUnits := 0,
    maxUmaUnits := 2,
    allocatedGpuUnits := 0,
    freedGpuUnits := 0,
    diskSpillCount := 0,
    diskWarmReloadCount := 0,
    coldBootWarmReloadCount := 0,
    diskZeroTrustRejects := 0,
    staleMidblockEnvErr := 0,
    slabMountStaleEnvErr := 0,
    umaOverflowErr := 0,
    foreignOrTamperMountErr := 0,
    zombieDefeatedMountErr := 0,
    gdnMissingRecurErr := 0 }

@[instance_reducible]
def law22Protocol : Protocol Law22State Law22Effect where
  inv := law22Inv
  authorized := law22Auth
  transition := fun s e s' => s' = law22Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hF, hCap, hCons, h1, h2, h3, h4, h5, h6⟩
    cases e with
    | bpatTreeCompactPreservePrefix => exact ⟨hF, hCap, hCons, h1, h2, h3, h4, h5, h6⟩
    | beyondSwaRewindPreservePrefix => exact ⟨hF, hCap, hCons, h1, h2, h3, h4, h5, h6⟩
    | tier1UmaEvictSpillToDisk =>
        simp only [law22Step, law22Inv, law22Auth] at hAuth ⊢
        exact ⟨hF, by omega, by omega, h1, h2, h3, h4, h5, h6⟩
    | tier1UmaAdmitSlab =>
        simp only [law22Step, law22Inv]
        split
        · dsimp only; exact ⟨hF, by omega, by omega, h1, h2, h3, h4, h5, h6⟩
        · dsimp only; exact ⟨hF, hCap, by omega, h1, h2, h3, h4, h5, h6⟩
    | tier2EvictionWarmReload =>
        simp only [law22Step, law22Inv]
        split
        · dsimp only; exact ⟨hF, by omega, by omega, h1, h2, h3, h4, h5, h6⟩
        · dsimp only; exact ⟨hF, hCap, by omega, h1, h2, h3, h4, h5, h6⟩
    | tier2ColdBootWarmReload =>
        simp only [law22Step, law22Inv, law22Auth] at hAuth ⊢
        exact ⟨hF, by omega, by omega, h1, h2, h3, h4, h5, h6⟩
    | tier2ZeroTrustRejectFallback => exact ⟨hF, hCap, hCons, h1, h2, h3, h4, h5, h6⟩

theorem law22Init_inv : law22Inv law22Init := by
  refine ⟨rfl, by decide, by decide, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law22_trace_soundness
    {s0 s1 : Law22State} {tr : List Law22Effect}
    (hinit : law22Protocol.inv s0)
    (htr : AuthorizedTrace law22Protocol.toEffectSystem s0 tr s1) :
    law22Inv s1 :=
  law22Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "endToEndPrefixFloorAndThreeTierDiskReloadTest",
            steps :=
              [ .call "bpatTreeCompactPreservePrefix" [],
                .call "beyondSwaRewindPreservePrefix" [],
                .call "tier1UmaAdmitUnderCap" [],
                .call "tier1UmaAdmitUnderCap" [],
                .call "tier1UmaEvictSpillToDiskAndAdmit" [],
                .call "tier2EvictionWarmReloadZeroReprefill" [],
                .call "tier2ColdBootWarmReloadZeroReprefill" [],
                .call "tier2ZeroTrustRejectFallback" [],
                .expect (.conj [(v "fullEnvRebuildsOnRollback").eq (.int 0),
                                (v "diskSpillCount").ge (.int 1),
                                (v "diskWarmReloadCount").ge (.int 1),
                                (v "coldBootWarmReloadCount").ge (.int 1),
                                (v "allocatedGpuUnits").eq ((v "activeUmaUnits").add (v "freedGpuUnits")),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroFullRebuildOnRollback",
            expr := (v "fullEnvRebuildsOnRollback").eq (.int 0) },
          { name := "invUmaCapBounded",
            expr := (v "activeUmaUnits").le (v "maxUmaUnits") },
          { name := "invGpuSlabConservation",
            expr := (v "allocatedGpuUnits").eq ((v "activeUmaUnits").add (v "freedGpuUnits")) },
          { name := "invNoStaleMidblockEnv",
            expr := (v "staleMidblockEnvErr").eq (.int 0) },
          { name := "invNoSlabMountStaleEnv",
            expr := (v "slabMountStaleEnvErr").eq (.int 0) },
          { name := "invNoUmaOverflow",
            expr := (v "umaOverflowErr").eq (.int 0) },
          { name := "invNoForeignOrTamperMount",
            expr := (v "foreignOrTamperMountErr").eq (.int 0) },
          { name := "invNoZombieDefeatedMount",
            expr := (v "zombieDefeatedMountErr").eq (.int 0) },
          { name := "invNoGdnMissingRecur",
            expr := (v "gdnMissingRecurErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "bpatTreeCompactPreservePrefix",
            guards := [(v "bpatCompactZeroFullRebuilds").lt (.int 8)],
            updates :=
              [ ("bpatCompactZeroFullRebuilds", (v "bpatCompactZeroFullRebuilds").add (.int 1)) ] },
          { name := "beyondSwaRewindPreservePrefix",
            guards := [(v "beyondSwaRewindHops").lt (.int 8)],
            updates :=
              [ ("beyondSwaRewindHops", (v "beyondSwaRewindHops").add (.int 1)) ] },
          { name := "tier1UmaAdmitUnderCap",
            guards :=
              [ (v "activeUmaUnits").lt (v "maxUmaUnits"),
                (v "allocatedGpuUnits").lt (.int 20) ],
            updates :=
              [ ("activeUmaUnits", (v "activeUmaUnits").add (.int 1)),
                ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)) ] },
          { name := "tier1UmaEvictSpillToDiskAndAdmit",
            guards :=
              [ (v "activeUmaUnits").eq (v "maxUmaUnits"),
                (v "diskSpillCount").lt (.int 8),
                (v "allocatedGpuUnits").lt (.int 20) ],
            updates :=
              [ ("freedGpuUnits", (v "freedGpuUnits").add (.int 1)),
                ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)),
                ("diskSpillCount", (v "diskSpillCount").add (.int 1)) ] },
          { name := "tier2EvictionWarmReloadZeroReprefill",
            guards :=
              [ (v "diskSpillCount").ge (.int 1),
                (v "activeUmaUnits").eq (v "maxUmaUnits"),
                (v "diskWarmReloadCount").lt (.int 8),
                (v "allocatedGpuUnits").lt (.int 20) ],
            updates :=
              [ ("freedGpuUnits", (v "freedGpuUnits").add (.int 1)),
                ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)),
                ("diskSpillCount", (v "diskSpillCount").add (.int 1)),
                ("diskWarmReloadCount", (v "diskWarmReloadCount").add (.int 1)) ] },
          { name := "tier2ColdBootWarmReloadZeroReprefill",
            guards :=
              [ (v "diskSpillCount").ge (.int 1),
                (v "coldBootWarmReloadCount").lt (.int 6),
                (v "allocatedGpuUnits").lt (.int 20) ],
            updates :=
              [ ("activeUmaUnits", .int 1),
                ("freedGpuUnits", (v "freedGpuUnits").add (v "activeUmaUnits")),
                ("allocatedGpuUnits", (v "allocatedGpuUnits").add (.int 1)),
                ("coldBootWarmReloadCount", (v "coldBootWarmReloadCount").add (.int 1)) ] },
          { name := "tier2ZeroTrustRejectFallback",
            guards := [(v "diskZeroTrustRejects").lt (.int 6)],
            updates :=
              [ ("diskZeroTrustRejects", (v "diskZeroTrustRejects").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "bpatCompactZeroFullRebuilds", ty := .int, init := .int 0 },
          { name := "beyondSwaRewindHops",         ty := .int, init := .int 0 },
          { name := "fullEnvRebuildsOnRollback",   ty := .int, init := .int 0 },
          { name := "activeUmaUnits",              ty := .int, init := .int 0 },
          { name := "maxUmaUnits",                 ty := .int, init := .int 2 },
          { name := "allocatedGpuUnits",           ty := .int, init := .int 0 },
          { name := "freedGpuUnits",               ty := .int, init := .int 0 },
          { name := "diskSpillCount",              ty := .int, init := .int 0 },
          { name := "diskWarmReloadCount",         ty := .int, init := .int 0 },
          { name := "coldBootWarmReloadCount",     ty := .int, init := .int 0 },
          { name := "diskZeroTrustRejects",        ty := .int, init := .int 0 },
          { name := "staleMidblockEnvErr",         ty := .int, init := .int 0 },
          { name := "slabMountStaleEnvErr",        ty := .int, init := .int 0 },
          { name := "umaOverflowErr",              ty := .int, init := .int 0 },
          { name := "foreignOrTamperMountErr",     ty := .int, init := .int 0 },
          { name := "zombieDefeatedMountErr",      ty := .int, init := .int 0 },
          { name := "gdnMissingRecurErr",          ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_prefix_floor_disk_tier_slab_spec")

def neg1MidblockCeilStale : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_midblock_rewind_ceil_leaves_stale_envelope"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMidblockCeilSkipsDirtyBlockRebuild",
          guards := [(v "staleMidblockEnvErr").eq (.int 0)],
          updates :=
            [ ("staleMidblockEnvErr", (v "staleMidblockEnvErr").add (.int 1)) ] } ]

def neg2TreeCompactBumpsPrefixEpoch : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_bpat_tree_compact_bumps_prefix_epoch_forces_full_rebuild"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTreeCompactBumpsPrefixEpoch",
          guards := [(v "fullEnvRebuildsOnRollback").eq (.int 0)],
          updates :=
            [ ("fullEnvRebuildsOnRollback", (v "fullEnvRebuildsOnRollback").add (.int 1)) ] } ]

def neg3SlabMountSkipsInvalidation : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_slab_mount_zero_skips_prefix_invalidation_stale_env"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySlabMountZeroKeepsOldPrefixFloor",
          guards := [(v "slabMountStaleEnvErr").eq (.int 0)],
          updates :=
            [ ("slabMountStaleEnvErr", (v "slabMountStaleEnvErr").add (.int 1)) ] } ]

def neg4Tier2ReloadOverflowsUma : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_tier2_reload_without_uma_eviction_overflows_cap"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTier2ReloadPastMaxUmaWithoutEvict",
          guards := [(v "umaOverflowErr").eq (.int 0)],
          updates :=
            [ ("activeUmaUnits", (v "maxUmaUnits").add (.int 1)),
              ("umaOverflowErr", (v "umaOverflowErr").add (.int 1)) ] } ]

def neg5ForeignOrTamperMount : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_tier2_foreign_model_or_tenant_or_tamper_mounts_poison"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountForeignOrTamperedKontslb1",
          guards := [(v "foreignOrTamperMountErr").eq (.int 0)],
          updates :=
            [ ("foreignOrTamperMountErr", (v "foreignOrTamperMountErr").add (.int 1)) ] } ]

def neg6DefeatedZombieMount : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_tier2_defeated_entity_slab_resurrects_zombie"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountDefeatedEntityDiskSlab",
          guards := [(v "zombieDefeatedMountErr").eq (.int 0)],
          updates :=
            [ ("zombieDefeatedMountErr", (v "zombieDefeatedMountErr").add (.int 1)) ] } ]

def neg7GdnMissingRecurMount : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg7_gdn_model_tier2_without_recur_bufs_corrupts_state"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMountAttnOnlySlabOntoHybridGdnModel",
          guards := [(v "gdnMissingRecurErr").eq (.int 0)],
          updates :=
            [ ("gdnMissingRecurErr", (v "gdnMissingRecurErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1MidblockCeilStale.vars = positiveSpec.vars ∧
    neg1MidblockCeilStale.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2TreeCompactBumpsPrefixEpoch.vars = positiveSpec.vars ∧
    neg2TreeCompactBumpsPrefixEpoch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3SlabMountSkipsInvalidation.vars = positiveSpec.vars ∧
    neg3SlabMountSkipsInvalidation.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4Tier2ReloadOverflowsUma.vars = positiveSpec.vars ∧
    neg4Tier2ReloadOverflowsUma.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5ForeignOrTamperMount.vars = positiveSpec.vars ∧
    neg5ForeignOrTamperMount.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6DefeatedZombieMount.vars = positiveSpec.vars ∧
    neg6DefeatedZombieMount.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7GdnMissingRecurMount.vars = positiveSpec.vars ∧
    neg7GdnMissingRecurMount.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_prefix_floor_disk_tier_slab_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPrefixFloorDiskTierSlabSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1MidblockCeilStale,
      neg2TreeCompactBumpsPrefixEpoch,
      neg3SlabMountSkipsInvalidation,
      neg4Tier2ReloadOverflowsUma,
      neg5ForeignOrTamperMount,
      neg6DefeatedZombieMount,
      neg7GdnMissingRecurMount ]
  deltaBase := some "ics_prefix_floor_disk_tier_slab_base"

end Kontinuum.QuintProjection.IcsPrefixFloorDiskTierSlab

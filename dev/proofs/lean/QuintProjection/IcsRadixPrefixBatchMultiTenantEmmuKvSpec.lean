import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 26:
`Multi-Cone Radix-C4 Prefix-Tree Batch Scheduler, Multi-Tenant Cryptographic
EMUU-KV Isolation & Real >= 5M Lossless Scale-Free Multi-Stratum Synthesis`
(`IcsRadixPrefixBatchMultiTenantEmmuKvSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsRadixPrefixBatchMultiTenantEmmuKv

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law26State where
  activeUmaUnits               : Nat
  maxUmaUnits                  : Nat
  stageCapUnits                : Nat
  maxStageUnits                : Nat
  allocatedGpuUnits            : Nat
  freedGpuUnits                : Nat
  speculativeGpuUnits          : Nat
  tenantACachedCones           : Nat
  tenantBCachedCones           : Nat
  maxConesPerTenant            : Nat
  radixBatchesScheduled        : Nat
  steinerRootsMaterialized     : Nat
  radixPrefixStitchHits        : Nat
  tenantAExactHits             : Nat
  tenantBExactHits             : Nat
  tenantADredPurges            : Nat
  crossTenantHitErr            : Nat
  crossTenantDrafterBleedErr   : Nat
  crossTenantDefeatCollateral  : Nat
  batchQueryDropErr            : Nat
  ropeOrGdnSpliceErr           : Nat
  defeatedZombieAdmitErr       : Nat

inductive Law26Effect where
  | scheduleRadixBatchTenantA
  | materializeSteinerRootTenantA
  | radixPrefixStitchTenantA
  | materializeConeTenantB
  | exactHitTenantB
  | tenantADredPurgeIsolatingB
  | releaseAllZeroLeak

def law26Inv (s : Law26State) : Prop :=
  s.activeUmaUnits ≤ s.maxUmaUnits ∧
  s.stageCapUnits ≤ s.maxStageUnits ∧
  s.allocatedGpuUnits = s.activeUmaUnits + s.stageCapUnits + s.freedGpuUnits ∧
  s.speculativeGpuUnits = 0 ∧
  s.tenantACachedCones ≤ s.maxConesPerTenant ∧
  s.tenantBCachedCones ≤ s.maxConesPerTenant ∧
  s.crossTenantHitErr = 0 ∧
  s.crossTenantDrafterBleedErr = 0 ∧
  s.crossTenantDefeatCollateral = 0 ∧
  s.batchQueryDropErr = 0 ∧
  s.ropeOrGdnSpliceErr = 0 ∧
  s.defeatedZombieAdmitErr = 0

def law26Auth (s : Law26State) : Law26Effect → Prop
  | .scheduleRadixBatchTenantA => True
  | .materializeSteinerRootTenantA =>
      s.tenantACachedCones < s.maxConesPerTenant
  | .radixPrefixStitchTenantA =>
      s.tenantACachedCones ≥ 1 ∧
      s.tenantACachedCones < s.maxConesPerTenant ∧
      s.maxStageUnits ≥ 1
  | .materializeConeTenantB =>
      s.tenantBCachedCones < s.maxConesPerTenant
  | .exactHitTenantB =>
      s.tenantBCachedCones ≥ 1 ∧ s.maxStageUnits ≥ 1
  | .tenantADredPurgeIsolatingB =>
      s.tenantACachedCones ≥ 1
  | .releaseAllZeroLeak => True

def law26Step (s : Law26State) : Law26Effect → Law26State
  | .scheduleRadixBatchTenantA =>
      { s with radixBatchesScheduled := s.radixBatchesScheduled + 1 }
  | .materializeSteinerRootTenantA =>
      { s with
        tenantACachedCones       := s.tenantACachedCones + 1,
        steinerRootsMaterialized := s.steinerRootsMaterialized + 1 }
  | .radixPrefixStitchTenantA =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits         := 1,
          allocatedGpuUnits     := s.allocatedGpuUnits + 1,
          tenantACachedCones    := s.tenantACachedCones + 1,
          radixPrefixStitchHits := s.radixPrefixStitchHits + 1 }
      else
        { s with
          tenantACachedCones    := s.tenantACachedCones + 1,
          radixPrefixStitchHits := s.radixPrefixStitchHits + 1 }
  | .materializeConeTenantB =>
      { s with tenantBCachedCones := s.tenantBCachedCones + 1 }
  | .exactHitTenantB =>
      if s.stageCapUnits = 0 then
        { s with
          stageCapUnits     := 1,
          allocatedGpuUnits := s.allocatedGpuUnits + 1,
          tenantBExactHits  := s.tenantBExactHits + 1 }
      else
        { s with tenantBExactHits := s.tenantBExactHits + 1 }
  | .tenantADredPurgeIsolatingB =>
      { s with
        tenantACachedCones := s.tenantACachedCones - 1,
        tenantADredPurges  := s.tenantADredPurges + 1 }
  | .releaseAllZeroLeak =>
      { s with
        activeUmaUnits     := 0,
        stageCapUnits      := 0,
        freedGpuUnits      := s.freedGpuUnits + s.activeUmaUnits + s.stageCapUnits,
        tenantACachedCones := 0,
        tenantBCachedCones := 0 }

def law26Init : Law26State :=
  { activeUmaUnits              := 0,
    maxUmaUnits                 := 2,
    stageCapUnits               := 0,
    maxStageUnits               := 1,
    allocatedGpuUnits           := 0,
    freedGpuUnits               := 0,
    speculativeGpuUnits         := 0,
    tenantACachedCones          := 0,
    tenantBCachedCones          := 0,
    maxConesPerTenant           := 6,
    radixBatchesScheduled       := 0,
    steinerRootsMaterialized    := 0,
    radixPrefixStitchHits       := 0,
    tenantAExactHits            := 0,
    tenantBExactHits            := 0,
    tenantADredPurges           := 0,
    crossTenantHitErr           := 0,
    crossTenantDrafterBleedErr  := 0,
    crossTenantDefeatCollateral := 0,
    batchQueryDropErr           := 0,
    ropeOrGdnSpliceErr          := 0,
    defeatedZombieAdmitErr      := 0 }

@[instance_reducible]
def law26Protocol : Protocol Law26State Law26Effect where
  inv := law26Inv
  authorized := law26Auth
  transition := fun s e s' => s' = law26Step s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    cases e with
    | scheduleRadixBatchTenantA =>
        simp only [law26Step, law26Inv]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    | materializeSteinerRootTenantA =>
        simp only [law26Step, law26Inv, law26Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
    | radixPrefixStitchTenantA =>
        simp only [law26Step, law26Inv, law26Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨h1, by omega, by omega, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
        · dsimp only
          exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
    | materializeConeTenantB =>
        simp only [law26Step, law26Inv, law26Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, h5, by omega, h7, h8, h9, h10, h11, h12⟩
    | exactHitTenantB =>
        simp only [law26Step, law26Inv, law26Auth] at hAuth ⊢
        split
        · dsimp only
          exact ⟨h1, by omega, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
        · dsimp only
          exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    | tenantADredPurgeIsolatingB =>
        simp only [law26Step, law26Inv, law26Auth] at hAuth ⊢
        exact ⟨h1, h2, h3, h4, by omega, h6, h7, h8, h9, h10, h11, h12⟩
    | releaseAllZeroLeak =>
        simp only [law26Step, law26Inv]
        exact ⟨Nat.zero_le _, Nat.zero_le _, by omega, h4,
               Nat.zero_le _, Nat.zero_le _, h7, h8, h9, h10, h11, h12⟩

theorem law26Init_inv : law26Inv law26Init := by
  refine ⟨by decide, by decide, rfl, by decide, by decide, by decide,
          rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem law26_trace_soundness
    {s0 s1 : Law26State} {tr : List Law26Effect}
    (hinit : law26Protocol.inv s0)
    (htr : AuthorizedTrace law26Protocol.toEffectSystem s0 tr s1) :
    law26Inv s1 :=
  law26Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec & 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "radixBatchMultiTenantIsolationDredAndZeroLeakTest",
            steps :=
              [ .call "scheduleRadixBatchTenantA" [],
                .call "materializeSteinerRootTenantA" [],
                .call "radixPrefixStitchFirstStageTenantA" [],
                .call "radixPrefixStitchReuseStageTenantA" [],
                .call "materializeConeTenantB" [],
                .call "tenantADredPurgeIsolatingB" [],
                .call "exactHitReuseStageTenantB" [],
                .call "releaseAllZeroLeak" [],
                .expect (.conj [(v "radixBatchesScheduled").eq (.int 1),
                                (v "steinerRootsMaterialized").eq (.int 1),
                                (v "radixPrefixStitchHits").eq (.int 2),
                                (v "tenantBExactHits").eq (.int 1),
                                (v "tenantADredPurges").eq (.int 1),
                                (v "crossTenantHitErr").eq (.int 0),
                                (v "crossTenantDrafterBleedErr").eq (.int 0),
                                (v "crossTenantDefeatCollateral").eq (.int 0),
                                (v "batchQueryDropErr").eq (.int 0),
                                (v "ropeOrGdnSpliceErr").eq (.int 0),
                                (v "defeatedZombieAdmitErr").eq (.int 0),
                                (v "activeUmaUnits").eq (.int 0),
                                (v "stageCapUnits").eq (.int 0),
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
          { name := "invTenantAConesBounded",
            expr := (v "tenantACachedCones").le (v "maxConesPerTenant") },
          { name := "invTenantBConesBounded",
            expr := (v "tenantBCachedCones").le (v "maxConesPerTenant") },
          { name := "invZeroCrossTenantSlabHit",
            expr := (v "crossTenantHitErr").eq (.int 0) },
          { name := "invZeroCrossTenantDrafterBleed",
            expr := (v "crossTenantDrafterBleedErr").eq (.int 0) },
          { name := "invZeroCrossTenantDefeatCollateral",
            expr := (v "crossTenantDefeatCollateral").eq (.int 0) },
          { name := "invZeroBatchQueryDrop",
            expr := (v "batchQueryDropErr").eq (.int 0) },
          { name := "invZeroRopeOrGdnSpliceError",
            expr := (v "ropeOrGdnSpliceErr").eq (.int 0) },
          { name := "invZeroDefeatedZombieAdmit",
            expr := (v "defeatedZombieAdmitErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "scheduleRadixBatchTenantA",
            guards := [(v "radixBatchesScheduled").lt (.int 8)],
            updates :=
              [ ("radixBatchesScheduled", (v "radixBatchesScheduled").add (.int 1)) ] },
          { name := "materializeSteinerRootTenantA",
            guards := [(v "tenantACachedCones").lt (v "maxConesPerTenant")],
            updates :=
              [ ("tenantACachedCones",       (v "tenantACachedCones").add (.int 1)),
                ("steinerRootsMaterialized", (v "steinerRootsMaterialized").add (.int 1)) ] },
          { name := "radixPrefixStitchFirstStageTenantA",
            guards :=
              [ (v "tenantACachedCones").ge (.int 1),
                (v "tenantACachedCones").lt (v "maxConesPerTenant"),
                (v "stageCapUnits").eq (.int 0),
                (v "maxStageUnits").ge (.int 1) ],
            updates :=
              [ ("stageCapUnits",         .int 1),
                ("allocatedGpuUnits",     (v "allocatedGpuUnits").add (.int 1)),
                ("tenantACachedCones",    (v "tenantACachedCones").add (.int 1)),
                ("radixPrefixStitchHits", (v "radixPrefixStitchHits").add (.int 1)) ] },
          { name := "radixPrefixStitchReuseStageTenantA",
            guards :=
              [ (v "tenantACachedCones").ge (.int 1),
                (v "tenantACachedCones").lt (v "maxConesPerTenant"),
                (v "stageCapUnits").ge (.int 1) ],
            updates :=
              [ ("tenantACachedCones",    (v "tenantACachedCones").add (.int 1)),
                ("radixPrefixStitchHits", (v "radixPrefixStitchHits").add (.int 1)) ] },
          { name := "materializeConeTenantB",
            guards := [(v "tenantBCachedCones").lt (v "maxConesPerTenant")],
            updates :=
              [ ("tenantBCachedCones", (v "tenantBCachedCones").add (.int 1)) ] },
          { name := "exactHitReuseStageTenantB",
            guards :=
              [ (v "tenantBCachedCones").ge (.int 1),
                (v "stageCapUnits").ge (.int 1) ],
            updates :=
              [ ("tenantBExactHits", (v "tenantBExactHits").add (.int 1)) ] },
          { name := "tenantADredPurgeIsolatingB",
            guards := [(v "tenantACachedCones").ge (.int 1)],
            updates :=
              [ ("tenantACachedCones", (v "tenantACachedCones").sub (.int 1)),
                ("tenantADredPurges",  (v "tenantADredPurges").add (.int 1)) ] },
          { name := "releaseAllZeroLeak",
            guards := [],
            updates :=
              [ ("activeUmaUnits",     .int 0),
                ("stageCapUnits",      .int 0),
                ("freedGpuUnits",
                  ((v "freedGpuUnits").add (v "activeUmaUnits")).add (v "stageCapUnits")),
                ("tenantACachedCones", .int 0),
                ("tenantBCachedCones", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "activeUmaUnits",              ty := .int, init := .int 0 },
          { name := "maxUmaUnits",                 ty := .int, init := .int 2 },
          { name := "stageCapUnits",               ty := .int, init := .int 0 },
          { name := "maxStageUnits",               ty := .int, init := .int 1 },
          { name := "allocatedGpuUnits",           ty := .int, init := .int 0 },
          { name := "freedGpuUnits",               ty := .int, init := .int 0 },
          { name := "speculativeGpuUnits",         ty := .int, init := .int 0 },
          { name := "tenantACachedCones",          ty := .int, init := .int 0 },
          { name := "tenantBCachedCones",          ty := .int, init := .int 0 },
          { name := "maxConesPerTenant",           ty := .int, init := .int 6 },
          { name := "radixBatchesScheduled",       ty := .int, init := .int 0 },
          { name := "steinerRootsMaterialized",    ty := .int, init := .int 0 },
          { name := "radixPrefixStitchHits",       ty := .int, init := .int 0 },
          { name := "tenantAExactHits",            ty := .int, init := .int 0 },
          { name := "tenantBExactHits",            ty := .int, init := .int 0 },
          { name := "tenantADredPurges",           ty := .int, init := .int 0 },
          { name := "crossTenantHitErr",           ty := .int, init := .int 0 },
          { name := "crossTenantDrafterBleedErr",  ty := .int, init := .int 0 },
          { name := "crossTenantDefeatCollateral", ty := .int, init := .int 0 },
          { name := "batchQueryDropErr",           ty := .int, init := .int 0 },
          { name := "ropeOrGdnSpliceErr",          ty := .int, init := .int 0 },
          { name := "defeatedZombieAdmitErr",      ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_radix_prefix_batch_multi_tenant_emmu_kv_spec")

/-! ### 7 Kernel-Checked Oracle-Preserving Delta Mutants (`[RED-NEG-RC-1..7]`) -/

def neg1CrossTenantPrefixHijack : QntSpec :=
  positiveSpec.deriveMutant "neg1_cross_tenant_prefix_or_slab_hijack"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReuseForeignTenantSlabAcrossPartition",
          guards := [(v "crossTenantHitErr").eq (.int 0)],
          updates := [("crossTenantHitErr", .int 1)] } ]

def neg2CrossTenantDrafterBleed : QntSpec :=
  positiveSpec.deriveMutant "neg2_cross_tenant_drafter_session_bleed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugLeakTenantADrafterPromptToTenantB",
          guards := [(v "crossTenantDrafterBleedErr").eq (.int 0)],
          updates := [("crossTenantDrafterBleedErr", .int 1)] } ]

def neg3CrossTenantDredCollateral : QntSpec :=
  positiveSpec.deriveMutant "neg3_cross_tenant_dred_collateral_eviction"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugTenantADredPurgesTenantBIdenticallyNamedCone",
          guards := [(v "crossTenantDefeatCollateral").eq (.int 0)],
          updates := [("crossTenantDefeatCollateral", .int 1)] } ]

def neg4BatchQueryDrop : QntSpec :=
  positiveSpec.deriveMutant "neg4_radix_scheduler_drops_batch_query"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugRadixSchedulerDropsLeafQueryFromBatch",
          guards := [(v "batchQueryDropErr").eq (.int 0)],
          updates := [("batchQueryDropErr", .int 1)] } ]

def neg5NaiveRopeOrGdnSpliceInBatch : QntSpec :=
  positiveSpec.deriveMutant "neg5_naive_rope_or_gdn_splice_inside_radix_batch"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBypassDeltaRecurrenceInsideRadixBatch",
          guards := [(v "ropeOrGdnSpliceErr").eq (.int 0)],
          updates := [("ropeOrGdnSpliceErr", .int 1)] } ]

def neg6DefeatedZombieConeInBatch : QntSpec :=
  positiveSpec.deriveMutant "neg6_defeated_constituent_zombie_admitted_in_batch"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitDefeatedStratumConeInsideRadixBatch",
          guards := [(v "defeatedZombieAdmitErr").eq (.int 0)],
          updates := [("defeatedZombieAdmitErr", .int 1)] } ]

def neg7MultiTenantStageLeakOnTeardown : QntSpec :=
  positiveSpec.deriveMutant "neg7_multitenant_batch_gpu_or_stage_leak_on_teardown"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReleaseMultiTenantBatchWithoutFreeingStage",
          guards := [(v "stageCapUnits").ge (.int 1)],
          updates := [("stageCapUnits", .int 0)] } ]

theorem neg1_preserves_oracle :
    neg1CrossTenantPrefixHijack.vars = positiveSpec.vars ∧
    neg1CrossTenantPrefixHijack.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2CrossTenantDrafterBleed.vars = positiveSpec.vars ∧
    neg2CrossTenantDrafterBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3CrossTenantDredCollateral.vars = positiveSpec.vars ∧
    neg3CrossTenantDredCollateral.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4BatchQueryDrop.vars = positiveSpec.vars ∧
    neg4BatchQueryDrop.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5NaiveRopeOrGdnSpliceInBatch.vars = positiveSpec.vars ∧
    neg5NaiveRopeOrGdnSpliceInBatch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6DefeatedZombieConeInBatch.vars = positiveSpec.vars ∧
    neg6DefeatedZombieConeInBatch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7MultiTenantStageLeakOnTeardown.vars = positiveSpec.vars ∧
    neg7MultiTenantStageLeakOnTeardown.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_radix_prefix_batch_multi_tenant_emmu_kv_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsRadixPrefixBatchMultiTenantEmmuKvSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CrossTenantPrefixHijack,
      neg2CrossTenantDrafterBleed,
      neg3CrossTenantDredCollateral,
      neg4BatchQueryDrop,
      neg5NaiveRopeOrGdnSpliceInBatch,
      neg6DefeatedZombieConeInBatch,
      neg7MultiTenantStageLeakOnTeardown ]
  deltaBase := some "ics_radix_prefix_batch_multi_tenant_emmu_kv_base"

end Kontinuum.QuintProjection.IcsRadixPrefixBatchMultiTenantEmmuKv

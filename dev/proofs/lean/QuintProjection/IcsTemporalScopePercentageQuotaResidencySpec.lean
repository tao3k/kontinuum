import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Percentage-Bounded POO Scope & Temporal-Causal
(`Org × ISO GQL × Lineage × Temporal Causality`) Expert Residency
(`IcsTemporalScopePercentageQuotaResidencySpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTemporalScopePercentageQuotaResidency

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure TemporalScopeTraceState where
  capPerLayer        : Nat
  defaultCap         : Nat
  defaultIntact      : Nat
  quotaScopeA        : Nat
  quotaScopeB        : Nat
  quotaScopeC        : Nat
  scheduledAdvises   : Nat
  queryVt            : Nat
  scopeCStartVt      : Nat
  scopeBDeadlineVt   : Nat
  scopeBClosed       : Bool
  scopeCDefeated     : Bool
  compEpoch          : Nat
  nextWaveEpoch      : Nat
  bloatErr           : Nat
  defaultEvictErr    : Nat
  expiredRetainErr   : Nat
  closedRetainErr    : Nat
  defeatedRetainErr  : Nat
  scheduledEvictErr  : Nat
  crossTenantErr     : Nat
  inflightGpuErr     : Nat
  ownerDriftErr      : Nat
  blindColdUnloadErr : Nat
  zombieRehomeErr    : Nat
  rehomedSlots       : Nat
  lazyDemotesSaved   : Nat

inductive TemporalScopeEffect where
  | mountHighPriorityScopeA
  | rebalanceConcurrentScopeAB
  | scheduleUpcomingPrewarmC
  | activateScheduledScopeC
  | expireScopeBDeadline
  | closeScopeB
  | defeatScopeCDred
  | advanceGpuEpoch
  | coldVisitLazyPreserve
  | rehomeSharedRetiredSlot
  | singleAuthorityLiveMutate

def temporalScopeInv (s : TemporalScopeTraceState) : Prop :=
  s.defaultCap ≤ s.capPerLayer ∧
  s.defaultIntact = s.defaultCap ∧
  s.defaultCap + s.quotaScopeA + s.quotaScopeB + s.quotaScopeC ≤ s.capPerLayer ∧
  (s.queryVt ≥ s.scopeBDeadlineVt → s.quotaScopeB = 0) ∧
  (s.scopeBClosed = true → s.quotaScopeB = 0) ∧
  (s.scopeCDefeated = true → s.quotaScopeC = 0) ∧
  (s.queryVt < s.scopeCStartVt → s.quotaScopeC = 0) ∧
  s.compEpoch < s.nextWaveEpoch ∧
  s.bloatErr = 0 ∧
  s.defaultEvictErr = 0 ∧
  s.expiredRetainErr = 0 ∧
  s.closedRetainErr = 0 ∧
  s.defeatedRetainErr = 0 ∧
  s.scheduledEvictErr = 0 ∧
  s.crossTenantErr = 0 ∧
  s.inflightGpuErr = 0 ∧
  s.ownerDriftErr = 0 ∧
  s.blindColdUnloadErr = 0 ∧
  s.zombieRehomeErr = 0

def temporalScopeAuth (_s : TemporalScopeTraceState) : TemporalScopeEffect → Prop
  | _ => True

def temporalScopeTransition (s : TemporalScopeTraceState) :
    TemporalScopeEffect → TemporalScopeTraceState
  | .mountHighPriorityScopeA =>
      let dynCap := s.capPerLayer - s.defaultCap
      { s with
          quotaScopeA := dynCap,
          quotaScopeB := 0,
          quotaScopeC := 0 }
  | .rebalanceConcurrentScopeAB =>
      if decide (s.queryVt < s.scopeBDeadlineVt) && !s.scopeBClosed then
        let dynCap := s.capPerLayer - s.defaultCap
        let qB := dynCap / 4
        let qA := dynCap - qB
        { s with
            quotaScopeA := qA,
            quotaScopeB := qB,
            quotaScopeC := 0 }
      else
        s
  | .scheduleUpcomingPrewarmC =>
      if decide (s.queryVt < s.scopeCStartVt) && !s.scopeCDefeated then
        { s with
            quotaScopeC := 0,
            scheduledAdvises := s.scheduledAdvises + 1 }
      else
        s
  | .activateScheduledScopeC =>
      if !s.scopeCDefeated then
        let nextVt := max s.queryVt s.scopeCStartVt
        let dynCap := s.capPerLayer - s.defaultCap
        let bLive := decide (nextVt < s.scopeBDeadlineVt) && !s.scopeBClosed
        let qC := dynCap / 2
        let qB := if bLive then dynCap / 5 else 0
        let qA := dynCap - qC - qB
        { s with
            queryVt := nextVt,
            quotaScopeA := qA,
            quotaScopeB := qB,
            quotaScopeC := qC }
      else
        s
  | .expireScopeBDeadline =>
      let nextVt := max s.queryVt s.scopeBDeadlineVt
      let reclaimed := s.quotaScopeB
      { s with
          queryVt := nextVt,
          quotaScopeA := s.quotaScopeA + reclaimed,
          quotaScopeB := 0 }
  | .closeScopeB =>
      let reclaimed := s.quotaScopeB
      { s with
          scopeBClosed := true,
          quotaScopeA := s.quotaScopeA + reclaimed,
          quotaScopeB := 0 }
  | .defeatScopeCDred =>
      let reclaimed := s.quotaScopeC
      { s with
          scopeCDefeated := true,
          quotaScopeA := s.quotaScopeA + reclaimed,
          quotaScopeC := 0 }
  | .advanceGpuEpoch =>
      { s with
          compEpoch := s.compEpoch + 1,
          nextWaveEpoch := s.nextWaveEpoch + 1 }
  | .coldVisitLazyPreserve =>
      { s with lazyDemotesSaved := s.lazyDemotesSaved + 1 }
  | .rehomeSharedRetiredSlot =>
      if s.scopeCDefeated && decide (s.defaultCap + s.quotaScopeA + s.quotaScopeB + s.quotaScopeC < s.capPerLayer) then
        { s with
            quotaScopeA := s.quotaScopeA + 1,
            rehomedSlots := s.rehomedSlots + 1 }
      else
        s
  | .singleAuthorityLiveMutate =>
      { s with
          compEpoch := s.compEpoch + 1,
          nextWaveEpoch := s.nextWaveEpoch + 1 }

@[instance_reducible]
def temporalScopeProtocol : Protocol TemporalScopeTraceState TemporalScopeEffect where
  inv := temporalScopeInv
  authorized := temporalScopeAuth
  transition := fun s e s' => s' = temporalScopeTransition s e
  step_sound := by
    intro s e s' hinv _ hstep
    subst hstep
    unfold temporalScopeInv at hinv ⊢
    rcases hinv with ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, hepoch,
                      he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    cases e <;> simp only [temporalScopeTransition]
    · refine ⟨hcap, hdef, by omega, ?_, ?_, ?_, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩ <;>
        intro _ <;> trivial
    · split
      · rename_i hcond
        simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hcond
        dsimp only
        refine ⟨hcap, hdef, by omega, ?_, ?_, ?_, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
        · intro hge; omega
        · intro hcb; simp [hcond.2] at hcb
        · intro _; trivial
        · intro _; trivial
      · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    · split
      · dsimp only
        refine ⟨hcap, hdef, by omega, hexp, hcls, ?_, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩ <;>
          intro _ <;> trivial
      · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    · split
      · rename_i hnd
        simp only [Bool.not_eq_true'] at hnd
        by_cases hbl : (decide (max s.queryVt s.scopeCStartVt < s.scopeBDeadlineVt) && !s.scopeBClosed) = true
        · simp only [hbl, ↓reduceIte]
          simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hbl
          refine ⟨hcap, hdef, by omega, ?_, ?_, ?_, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
          · intro hge; omega
          · intro hcb; simp [hbl.2] at hcb
          · intro hdf; simp [hnd] at hdf
          · intro hlt; omega
        · simp only [hbl, Bool.false_eq_true, ↓reduceIte]
          refine ⟨hcap, hdef, by omega, ?_, ?_, ?_, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
          · intro _; trivial
          · intro _; trivial
          · intro hdf; simp [hnd] at hdf
          · intro hlt; omega
      · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    · refine ⟨hcap, hdef, by omega, ?_, ?_, hdfd, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
      · intro _; trivial
      · intro _; trivial
      · intro hlt; exact hsch (by omega)
    · refine ⟨hcap, hdef, by omega, ?_, ?_, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
      · intro _; trivial
      · intro _; trivial
    · refine ⟨hcap, hdef, by omega, hexp, hcls, ?_, ?_, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
      · intro _; trivial
      · intro _; trivial
    · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, by omega, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    · split
      · rename_i hcond
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
        dsimp only
        exact ⟨hcap, hdef, by omega, hexp, hcls, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
      · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, hepoch, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩
    · exact ⟨hcap, hdef, hsum, hexp, hcls, hdfd, hsch, by omega, he1, he2, he3, he4, he5, he6, he7, he8, he9, he10, he11⟩

theorem temporal_scope_trace_soundness
    {s0 s1 : TemporalScopeTraceState} {tr : List TemporalScopeEffect}
    (hinit : temporalScopeInv s0)
    (htr : AuthorizedTrace temporalScopeProtocol.toEffectSystem s0 tr s1) :
    temporalScopeInv s1 :=
  temporalScopeProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "temporalScopeQuotaLifecycleRun",
            steps :=
              [ .call "mountHighPriorityScopeA" [],
                .call "rebalanceConcurrentScopeAB" [],
                .call "scheduleUpcomingPrewarmC" [],
                .call "activateScheduledScopeC" [],
                .call "expireScopeBDeadline" [],
                .call "defeatScopeCDred" [],
                .call "coldVisitLazyPreserve" [],
                .call "advanceGpuEpoch" [],
                .expect (.conj
                  [ (v "defaultCap").le (v "capPerLayer"),
                    (v "defaultIntact").eq (v "defaultCap"),
                    ((((v "defaultCap").add (v "quotaScopeA")).add (v "quotaScopeB")).add (v "quotaScopeC")).le (v "capPerLayer"),
                    (v "quotaScopeB").eq (.int 0),
                    (v "quotaScopeC").eq (.int 0),
                    (v "compEpoch").lt (v "nextWaveEpoch"),
                    (v "bloatErr").eq (.int 0),
                    (v "defaultEvictErr").eq (.int 0),
                    (v "expiredRetainErr").eq (.int 0),
                    (v "closedRetainErr").eq (.int 0),
                    (v "defeatedRetainErr").eq (.int 0),
                    (v "scheduledEvictErr").eq (.int 0),
                    (v "crossTenantErr").eq (.int 0),
                    (v "inflightGpuErr").eq (.int 0),
                    (v "ownerDriftErr").eq (.int 0),
                    (v "blindColdUnloadErr").eq (.int 0),
                    (v "zombieRehomeErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "temporalScopeQuotaConservationInv",
            expr := .conj
              [ (v "defaultCap").le (v "capPerLayer"),
                (v "defaultIntact").eq (v "defaultCap"),
                ((((v "defaultCap").add (v "quotaScopeA")).add (v "quotaScopeB")).add (v "quotaScopeC")).le (v "capPerLayer"),
                ((v "queryVt").ge (v "scopeBDeadlineVt")).implies ((v "quotaScopeB").eq (.int 0)),
                ((v "scopeBClosed").eq (.int 1)).implies ((v "quotaScopeB").eq (.int 0)),
                ((v "scopeCDefeated").eq (.int 1)).implies ((v "quotaScopeC").eq (.int 0)),
                ((v "queryVt").lt (v "scopeCStartVt")).implies ((v "quotaScopeC").eq (.int 0)),
                (v "compEpoch").lt (v "nextWaveEpoch") ] },
          { name := "zeroTemporalScopeQuotaFaultsInv",
            expr := .conj
              [ (v "bloatErr").eq (.int 0),
                (v "defaultEvictErr").eq (.int 0),
                (v "expiredRetainErr").eq (.int 0),
                (v "closedRetainErr").eq (.int 0),
                (v "defeatedRetainErr").eq (.int 0),
                (v "scheduledEvictErr").eq (.int 0),
                (v "crossTenantErr").eq (.int 0),
                (v "inflightGpuErr").eq (.int 0),
                (v "ownerDriftErr").eq (.int 0),
                (v "blindColdUnloadErr").eq (.int 0),
                (v "zombieRehomeErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "mountHighPriorityScopeA",
            guards := [ (v "quotaScopeA").eq (.int 0) ],
            updates :=
              [ ("quotaScopeA", (v "capPerLayer").sub (v "defaultCap")),
                ("quotaScopeB", .int 0),
                ("quotaScopeC", .int 0) ] },
          { name := "rebalanceConcurrentScopeAB",
            guards :=
              [ (v "queryVt").lt (v "scopeBDeadlineVt"),
                (v "scopeBClosed").eq (.int 0) ],
            updates :=
              [ ("quotaScopeA", .int 13),
                ("quotaScopeB", .int 4),
                ("quotaScopeC", .int 0) ] },
          { name := "scheduleUpcomingPrewarmC",
            guards :=
              [ (v "queryVt").lt (v "scopeCStartVt"),
                (v "scopeCDefeated").eq (.int 0) ],
            updates :=
              [ ("quotaScopeC", .int 0),
                ("scheduledAdvises", (v "scheduledAdvises").add (.int 1)) ] },
          { name := "activateScheduledScopeC",
            guards :=
              [ (v "scopeCDefeated").eq (.int 0),
                (v "queryVt").lt (v "scopeBDeadlineVt"),
                (v "scopeBClosed").eq (.int 0) ],
            updates :=
              [ ("queryVt",     v "scopeCStartVt"),
                ("quotaScopeA", .int 6),
                ("quotaScopeB", .int 3),
                ("quotaScopeC", .int 8) ] },
          { name := "expireScopeBDeadline",
            guards := [ (v "queryVt").lt (v "scopeBDeadlineVt") ],
            updates :=
              [ ("queryVt",     v "scopeBDeadlineVt"),
                ("quotaScopeA", (v "quotaScopeA").add (v "quotaScopeB")),
                ("quotaScopeB", .int 0) ] },
          { name := "closeScopeB",
            guards := [ (v "scopeBClosed").eq (.int 0) ],
            updates :=
              [ ("scopeBClosed", .int 1),
                ("quotaScopeA",  (v "quotaScopeA").add (v "quotaScopeB")),
                ("quotaScopeB",  .int 0) ] },
          { name := "defeatScopeCDred",
            guards := [ (v "scopeCDefeated").eq (.int 0) ],
            updates :=
              [ ("scopeCDefeated", .int 1),
                ("quotaScopeA",    (v "quotaScopeA").add (v "quotaScopeC")),
                ("quotaScopeC",    .int 0) ] },
          { name := "advanceGpuEpoch",
            guards := [ (v "compEpoch").lt (v "nextWaveEpoch") ],
            updates :=
              [ ("compEpoch",     (v "compEpoch").add (.int 1)),
                ("nextWaveEpoch", (v "nextWaveEpoch").add (.int 1)) ] },
          { name := "coldVisitLazyPreserve",
            guards := [ (v "defaultIntact").eq (v "defaultCap") ],
            updates :=
              [ ("lazyDemotesSaved", (v "lazyDemotesSaved").add (.int 1)) ] },
          { name := "rehomeSharedRetiredSlot",
            guards :=
              [ (v "scopeCDefeated").eq (.int 1),
                ((((v "defaultCap").add (v "quotaScopeA")).add (v "quotaScopeB")).add (v "quotaScopeC")).lt (v "capPerLayer") ],
            updates :=
              [ ("quotaScopeA",  (v "quotaScopeA").add (.int 1)),
                ("rehomedSlots", (v "rehomedSlots").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "capPerLayer",       ty := .int, init := .int 27 },
          { name := "defaultCap",        ty := .int, init := .int 10 },
          { name := "defaultIntact",     ty := .int, init := .int 10 },
          { name := "quotaScopeA",       ty := .int, init := .int 0 },
          { name := "quotaScopeB",       ty := .int, init := .int 0 },
          { name := "quotaScopeC",       ty := .int, init := .int 0 },
          { name := "scheduledAdvises",  ty := .int, init := .int 0 },
          { name := "queryVt",           ty := .int, init := .int 100 },
          { name := "scopeCStartVt",     ty := .int, init := .int 120 },
          { name := "scopeBDeadlineVt",  ty := .int, init := .int 150 },
          { name := "scopeBClosed",      ty := .int, init := .int 0 },
          { name := "scopeCDefeated",    ty := .int, init := .int 0 },
          { name := "compEpoch",         ty := .int, init := .int 1 },
          { name := "nextWaveEpoch",     ty := .int, init := .int 2 },
          { name := "bloatErr",          ty := .int, init := .int 0 },
          { name := "defaultEvictErr",   ty := .int, init := .int 0 },
          { name := "expiredRetainErr",  ty := .int, init := .int 0 },
          { name := "closedRetainErr",   ty := .int, init := .int 0 },
          { name := "defeatedRetainErr", ty := .int, init := .int 0 },
          { name := "scheduledEvictErr", ty := .int, init := .int 0 },
          { name := "crossTenantErr",     ty := .int, init := .int 0 },
          { name := "inflightGpuErr",     ty := .int, init := .int 0 },
          { name := "ownerDriftErr",      ty := .int, init := .int 0 },
          { name := "blindColdUnloadErr", ty := .int, init := .int 0 },
          { name := "zombieRehomeErr",    ty := .int, init := .int 0 },
          { name := "rehomedSlots",       ty := .int, init := .int 0 },
          { name := "lazyDemotesSaved",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_temporal_scope_percentage_quota_residency_spec")

/-! ## 3. 11 Oracle-Preserving Adversarial Delta Mutants -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1QuotaEnvelopeBloat : QntSpec :=
  mkMutant "neg1_quota_envelope_bloat" "attackQuotaEnvelopeBloat" "bloatErr"
    [ ("quotaScopeA", .int 12), ("quotaScopeB", .int 10) ]

def neg2DefaultScopeEvict : QntSpec :=
  mkMutant "neg2_default_scope_evict" "attackDefaultScopeEvict" "defaultEvictErr"
    [ ("defaultIntact", .int 9) ]

def neg3ExpiredDeadlineRetain : QntSpec :=
  mkMutant "neg3_expired_deadline_retain" "attackExpiredDeadlineRetain" "expiredRetainErr"
    [ ("queryVt", v "scopeBDeadlineVt"), ("quotaScopeB", .int 4) ]

def neg4ClosedScopeRetain : QntSpec :=
  mkMutant "neg4_closed_scope_retain" "attackClosedScopeRetain" "closedRetainErr"
    [ ("scopeBClosed", .int 1), ("quotaScopeB", .int 3) ]

def neg5DefeatedDredRetain : QntSpec :=
  mkMutant "neg5_defeated_dred_retain" "attackDefeatedDredRetain" "defeatedRetainErr"
    [ ("scopeCDefeated", .int 1), ("quotaScopeC", .int 5) ]

def neg6ScheduledTier1Claim : QntSpec :=
  mkMutant "neg6_scheduled_tier1_claim" "attackScheduledTier1Claim" "scheduledEvictErr"
    [ ("queryVt", .int 105), ("quotaScopeC", .int 4) ]

def neg7CrossTenantScopeLeak : QntSpec :=
  mkMutant "neg7_cross_tenant_scope_leak" "attackCrossTenantScopeLeak" "crossTenantErr"

def neg8InflightGpuSlotEvict : QntSpec :=
  mkMutant "neg8_inflight_gpu_slot_evict" "attackInflightGpuSlotEvict" "inflightGpuErr"

def neg9OwnerDriftHijack : QntSpec :=
  mkMutant "neg9_owner_drift_hijack" "attackOwnerDriftHijack" "ownerDriftErr"

def neg10BlindColdDemotion : QntSpec :=
  mkMutant "neg10_blind_cold_demotion" "attackBlindColdDemotion" "blindColdUnloadErr"

def neg11ZombieRehomeWithoutSupporter : QntSpec :=
  mkMutant "neg11_zombie_rehome_without_supporter" "attackZombieRehomeWithoutSupporter" "zombieRehomeErr"

private theorem mkMutant_preserves_oracle (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr)) :
    (mkMutant modName actionName errVar extraUpdates).vars = positiveSpec.vars ∧
    (mkMutant modName actionName errVar extraUpdates).invariants = positiveSpec.invariants := by
  unfold mkMutant
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg1_preserves_oracle :
    neg1QuotaEnvelopeBloat.vars = positiveSpec.vars ∧
    neg1QuotaEnvelopeBloat.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2DefaultScopeEvict.vars = positiveSpec.vars ∧
    neg2DefaultScopeEvict.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3ExpiredDeadlineRetain.vars = positiveSpec.vars ∧
    neg3ExpiredDeadlineRetain.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4ClosedScopeRetain.vars = positiveSpec.vars ∧
    neg4ClosedScopeRetain.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5DefeatedDredRetain.vars = positiveSpec.vars ∧
    neg5DefeatedDredRetain.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6ScheduledTier1Claim.vars = positiveSpec.vars ∧
    neg6ScheduledTier1Claim.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossTenantScopeLeak.vars = positiveSpec.vars ∧
    neg7CrossTenantScopeLeak.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8InflightGpuSlotEvict.vars = positiveSpec.vars ∧
    neg8InflightGpuSlotEvict.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg9_preserves_oracle :
    neg9OwnerDriftHijack.vars = positiveSpec.vars ∧
    neg9OwnerDriftHijack.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg10_preserves_oracle :
    neg10BlindColdDemotion.vars = positiveSpec.vars ∧
    neg10BlindColdDemotion.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg11_preserves_oracle :
    neg11ZombieRehomeWithoutSupporter.vars = positiveSpec.vars ∧
    neg11ZombieRehomeWithoutSupporter.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_temporal_scope_percentage_quota_residency_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTemporalScopePercentageQuotaResidencySpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1QuotaEnvelopeBloat,
      neg2DefaultScopeEvict,
      neg3ExpiredDeadlineRetain,
      neg4ClosedScopeRetain,
      neg5DefeatedDredRetain,
      neg6ScheduledTier1Claim,
      neg7CrossTenantScopeLeak,
      neg8InflightGpuSlotEvict,
      neg9OwnerDriftHijack,
      neg10BlindColdDemotion,
      neg11ZombieRehomeWithoutSupporter ]
  deltaBase := some "ics_temporal_scope_percentage_quota_residency_base"

end Kontinuum.QuintProjection.IcsTemporalScopePercentageQuotaResidency

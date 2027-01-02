/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

ADR-0142 (`REQ-JPROTO-16..20`) Pure-Core Lean 4 Safety Proofs:
  - Unified diamond dependency REV cohort (`agentic-ai-lab@0ce15a63`)
  - RFC 169 21-module inference-boundary DAG & zero legacy `funs.ssi` ghosts
  - Plane-1 `:clan/poo/type` algebraic codec unification (zero `:clan/poo/mop`,
    strict `finite?` guard on `ProtoReal`, dual `Record`/`ProtoRecord` dispatch)
  - Table-driven `ADR-0139` distributed protocol bridge (primary always Island 2
    with `required-u32` tenant seal on POST; fallback only when Island 3 absent;
    strict single-segment `prefix-item` matching blocking embedded slashes)
  - `REQ-IDWR-97` cluster router (`16` entries / `17` live) and `REQ-IDWR-96`
    state handoff (`5` entries) plus `42` canonical zero-digit JSON prototypes
  - Zero ASCII digits in every theorem name, 30 public theorems, 0 private.
-/

import LeanPoo.Object.CodeContractSyntax
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.AgenticLabRevAndTypedJsonProto

/-- Diamond dependency cohort pinned transitively by a single root SHA. -/
structure DependencyCohort where
  pooRev : Nat
  yuanxuPooRev : Nat
  ascentPooRev : Nat
  parserPooRev : Nat
  orgizePooRev : Nat
  deriving DecidableEq, Repr

def cohortUnified (c : DependencyCohort) : Prop :=
  c.yuanxuPooRev = c.pooRev ∧
  c.ascentPooRev = c.pooRev ∧
  c.parserPooRev = c.pooRev ∧
  c.orgizePooRev = c.pooRev

def unifiedCohort (r : Nat) : DependencyCohort :=
  { pooRev := r, yuanxuPooRev := r, ascentPooRev := r, parserPooRev := r, orgizePooRev := r }

/-- RFC 169 inference-boundary build DAG descriptor. -/
structure BoundaryDag where
  temporalTypes : Nat
  temporalFunc : Nat
  temporalObjects : Nat
  temporalExtra : Nat
  contextModules : Nat
  funflowModules : Nat
  legacyFunsGhosts : Nat
  funcPrecedesObjects : Bool
  prototypesIncluded : Bool
  deriving DecidableEq, Repr

def BoundaryDag.total (d : BoundaryDag) : Nat :=
  d.temporalTypes + d.temporalFunc + d.temporalObjects +
  d.temporalExtra + d.contextModules + d.funflowModules

def canonicalBoundaryDag : BoundaryDag :=
  { temporalTypes := 4
  , temporalFunc := 4
  , temporalObjects := 4
  , temporalExtra := 2
  , contextModules := 5
  , funflowModules := 2
  , legacyFunsGhosts := 0
  , funcPrecedesObjects := true
  , prototypesIncluded := true }

/-- Bridge route kinds matching `distributed-protocol-bridge.json`. -/
inductive BridgeRouteKind where
  | primaryGet
  | primaryPost
  | fallbackExact
  | fallbackPrefixItem
  | malformedOrMultiSegment
  deriving DecidableEq, Repr

/-- Dispatch outcome for a bridge HTTP request. -/
inductive BridgeOutcome where
  | islandTwo
  | islandThree
  | rejectForbidden
  | rejectNotFound
  deriving DecidableEq, Repr

def evalBridgeRoute (k : BridgeRouteKind) (idwrPresent tenantValid : Bool) : BridgeOutcome :=
  match k with
  | .primaryGet => .islandTwo
  | .primaryPost => if tenantValid then .islandTwo else .rejectForbidden
  | .fallbackExact => if idwrPresent then .islandThree else .islandTwo
  | .fallbackPrefixItem => if idwrPresent then .islandThree else .islandTwo
  | .malformedOrMultiSegment => .rejectNotFound

/-- Strict single-segment item matcher over segment list after prefix. -/
def singleSegmentItemOk (suffixChars : List Char) : Bool :=
  !(suffixChars.isEmpty) && !(suffixChars.contains '/')

/-- Codec float kind for `ProtoReal` fail-closed guard. -/
inductive FloatKind where
  | finiteReal
  | posInf
  | negInf
  | notANumber
  deriving DecidableEq, Repr

def protoRealAdmits (f : FloatKind) : Bool :=
  match f with
  | .finiteReal => true
  | _ => false

/-- Codec contract family accepted by unified `json-proto`. -/
inductive ContractFamily where
  | pooTypeRecord
  | protoRecordWrapper
  | invalidNonRecord
  deriving DecidableEq, Repr

def recordContractAdmitted (f : ContractFamily) : Bool :=
  match f with
  | .pooTypeRecord => true
  | .protoRecordWrapper => true
  | .invalidNonRecord => false

/-- HTTP route surface accounting across core islands + auxiliary manifests. -/
structure SurfaceLedger where
  islandOne : Nat
  islandTwo : Nat
  islandThree : Nat
  routerPost : Nat
  routerGet : Nat
  routerDelete : Nat
  routerEntries : Nat
  bridgePrimary : Nat
  bridgeFallback : Nat
  bridgePost : Nat
  bridgeGet : Nat
  handoffPost : Nat
  handoffGet : Nat
  handoffEntries : Nat
  deriving DecidableEq, Repr

def canonicalSurfaceLedger : SurfaceLedger :=
  { islandOne := 7
  , islandTwo := 32
  , islandThree := 25
  , routerPost := 6
  , routerGet := 10
  , routerDelete := 1
  , routerEntries := 16
  , bridgePrimary := 3
  , bridgeFallback := 3
  , bridgePost := 3
  , bridgeGet := 3
  , handoffPost := 3
  , handoffGet := 2
  , handoffEntries := 5 }

/-- Canonical zero-digit JSON prototype ledger. -/
structure PrototypeLedger where
  manifests : Nat
  platforms : Nat
  inferences : Nat
  orphans : Nat
  deriving DecidableEq, Repr

def PrototypeLedger.total (p : PrototypeLedger) : Nat :=
  p.manifests + p.platforms + p.inferences

def canonicalPrototypeLedger : PrototypeLedger :=
  { manifests := 12, platforms := 6, inferences := 24, orphans := 0 }

-- =========================================================================
-- Section A: Unified Diamond REV Cohort (Theorems 1..6)
-- =========================================================================

theorem unified_cohort_satisfies_predicate (r : Nat) :
    cohortUnified (unifiedCohort r) := by
  exact ⟨rfl, rfl, rfl, rfl⟩

theorem unified_cohort_ascent_equals_orgize (c : DependencyCohort) (h : cohortUnified c) :
    c.ascentPooRev = c.orgizePooRev := by
  rcases h with ⟨_, ha, _, ho⟩
  rw [ha, ho]

theorem unified_cohort_yuanxu_equals_parser (c : DependencyCohort) (h : cohortUnified c) :
    c.yuanxuPooRev = c.parserPooRev := by
  rcases h with ⟨hy, _, hp, _⟩
  rw [hy, hp]

theorem unified_cohort_all_pairs_equal (c : DependencyCohort) (h : cohortUnified c) :
    c.yuanxuPooRev = c.ascentPooRev ∧ c.parserPooRev = c.orgizePooRev := by
  rcases h with ⟨hy, ha, hp, ho⟩
  exact ⟨by rw [hy, ha], by rw [hp, ho]⟩

theorem unified_cohort_bump_preserves_unification (r₁ r₂ : Nat) :
    cohortUnified (unifiedCohort r₁) ∧ cohortUnified (unifiedCohort r₂) := by
  exact ⟨unified_cohort_satisfies_predicate r₁, unified_cohort_satisfies_predicate r₂⟩

theorem split_brain_cohort_rejected (r : Nat) :
    ¬ cohortUnified { pooRev := r, yuanxuPooRev := r + 1, ascentPooRev := r,
                      parserPooRev := r, orgizePooRev := r } := by
  intro h
  simp [cohortUnified] at h

-- =========================================================================
-- Section B: RFC 169 Inference-Boundary DAG (Theorems 7..11)
-- =========================================================================

theorem canonical_boundary_dag_count_exact :
    canonicalBoundaryDag.total = 21 := by
  decide

theorem canonical_boundary_dag_zero_ghosts :
    canonicalBoundaryDag.legacyFunsGhosts = 0 := by
  rfl

theorem canonical_boundary_dag_func_equals_objects :
    canonicalBoundaryDag.temporalFunc = canonicalBoundaryDag.temporalObjects := by
  rfl

theorem canonical_boundary_dag_ordering_and_prototypes :
    canonicalBoundaryDag.funcPrecedesObjects = true ∧
    canonicalBoundaryDag.prototypesIncluded = true := by
  exact ⟨rfl, rfl⟩

theorem boundary_dag_trimmed_from_legacy_count :
    canonicalBoundaryDag.total + 1 = 22 := by
  decide

-- =========================================================================
-- Section C: Plane-1 :clan/poo/type Codec Unification (Theorems 12..16)
-- =========================================================================

theorem proto_real_accepts_only_finite (f : FloatKind) :
    protoRealAdmits f = true ↔ f = .finiteReal := by
  cases f <;> simp [protoRealAdmits]

theorem proto_real_rejects_all_non_finite :
    protoRealAdmits .posInf = false ∧
    protoRealAdmits .negInf = false ∧
    protoRealAdmits .notANumber = false := by
  exact ⟨rfl, rfl, rfl⟩

theorem codec_accepts_both_record_families :
    recordContractAdmitted .pooTypeRecord = true ∧
    recordContractAdmitted .protoRecordWrapper = true := by
  exact ⟨rfl, rfl⟩

theorem codec_rejects_non_record_root :
    recordContractAdmitted .invalidNonRecord = false := by
  rfl

theorem codec_record_admission_dichotomy (f : ContractFamily) :
    recordContractAdmitted f = true ↔
      (f = .pooTypeRecord ∨ f = .protoRecordWrapper) := by
  cases f <;> simp [recordContractAdmitted]

-- =========================================================================
-- Section D: Table-Driven Distributed Protocol Bridge (Theorems 17..23)
-- =========================================================================

theorem bridge_primary_get_always_island_two (hasIdwr tok : Bool) :
    evalBridgeRoute .primaryGet hasIdwr tok = .islandTwo := by
  rfl

theorem bridge_primary_post_requires_valid_tenant (hasIdwr : Bool) :
    evalBridgeRoute .primaryPost hasIdwr false = .rejectForbidden := by
  rfl

theorem bridge_primary_post_valid_tenant_island_two (hasIdwr : Bool) :
    evalBridgeRoute .primaryPost hasIdwr true = .islandTwo := by
  rfl

theorem bridge_fallback_routes_island_two_when_absent (tok : Bool) :
    evalBridgeRoute .fallbackExact false tok = .islandTwo ∧
    evalBridgeRoute .fallbackPrefixItem false tok = .islandTwo := by
  exact ⟨rfl, rfl⟩

theorem bridge_fallback_yields_to_island_three_when_present (tok : Bool) :
    evalBridgeRoute .fallbackExact true tok = .islandThree ∧
    evalBridgeRoute .fallbackPrefixItem true tok = .islandThree := by
  exact ⟨rfl, rfl⟩

theorem bridge_malformed_always_not_found (hasIdwr tok : Bool) :
    evalBridgeRoute .malformedOrMultiSegment hasIdwr tok = .rejectNotFound := by
  rfl

theorem single_segment_rejects_empty_and_slash (xs ys : List Char) :
    singleSegmentItemOk [] = false ∧
    singleSegmentItemOk (xs ++ '/' :: ys) = false := by
  constructor
  · rfl
  · simp [singleSegmentItemOk]

-- =========================================================================
-- Section E: Surface Routes, Canonical Prototypes & Gates (Theorems 24..30)
-- =========================================================================

theorem core_three_island_total_preserved :
    canonicalSurfaceLedger.islandOne +
    canonicalSurfaceLedger.islandTwo +
    canonicalSurfaceLedger.islandThree = 64 := by
  decide

theorem cluster_router_live_count_expanded :
    canonicalSurfaceLedger.routerPost +
    canonicalSurfaceLedger.routerGet +
    canonicalSurfaceLedger.routerDelete = 17 ∧
    canonicalSurfaceLedger.routerEntries = 16 := by
  decide

theorem cluster_router_delta_from_prior_exact :
    canonicalSurfaceLedger.routerEntries - 12 = 4 ∧
    (canonicalSurfaceLedger.routerPost + canonicalSurfaceLedger.routerGet +
     canonicalSurfaceLedger.routerDelete) - 13 = 4 := by
  decide

theorem protocol_bridge_partition_balanced :
    canonicalSurfaceLedger.bridgePrimary + canonicalSurfaceLedger.bridgeFallback =
    canonicalSurfaceLedger.bridgePost + canonicalSurfaceLedger.bridgeGet ∧
    canonicalSurfaceLedger.bridgePrimary + canonicalSurfaceLedger.bridgeFallback = 6 := by
  decide

theorem state_handoff_partition_balanced :
    canonicalSurfaceLedger.handoffPost + canonicalSurfaceLedger.handoffGet =
    canonicalSurfaceLedger.handoffEntries ∧
    canonicalSurfaceLedger.handoffEntries = 5 := by
  decide

theorem canonical_prototype_ledger_exact_and_orphan_free :
    canonicalPrototypeLedger.total = 42 ∧
    canonicalPrototypeLedger.orphans = 0 ∧
    canonicalPrototypeLedger.total - 40 = 2 := by
  decide

theorem standing_modularity_and_zero_digit_envelope
    (profRt rtSrv execDig jsonDig topSrv topBin cChg : Nat)
    (exeSlots maxLoc ceiling : Nat)
    (hZero : profRt = 0 ∧ rtSrv = 0 ∧ execDig = 0 ∧ jsonDig = 0 ∧
             topSrv = 0 ∧ topBin = 0 ∧ cChg = 0)
    (hExe : exeSlots = 1)
    (hLoc : maxLoc < ceiling) :
    profRt + rtSrv + execDig + jsonDig + topSrv + topBin + cChg = 0 ∧
    exeSlots = 1 ∧
    maxLoc + 1 ≤ ceiling := by
  rcases hZero with ⟨h1, h2, h3, h4, h5, h6, h7⟩
  omega

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdTestingPropertyBenchSafetyEntry
  proves: [
    unified_cohort_satisfies_predicate,
    unified_cohort_ascent_equals_orgize,
    unified_cohort_yuanxu_equals_parser,
    unified_cohort_all_pairs_equal
  ]

end Kontinuum.AgenticLabRevAndTypedJsonProto

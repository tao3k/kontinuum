-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import FiniteChoice
import DependencyInvalidation
import LeanPoo.Functional.KeyIndex

/-!
Formal verification of Kontinuum's four-plane Live Evolution core principles
across POO, Graph-KV, ASCENT dependency invalidation, and ASCENT Dusa
(ground finite-choice logic programming).

Scope:
1. POO + ASCENT locality: editing keys outside a plane/region's `KeyIndex`
   read-set leaves that region's evaluation invariant across arbitrary
   fixed-point rounds (`clean_plane_preserved`).
2. Graph-KV Producer-Digest gate: a cached prefix `RootVersion` is reusable
   under a new `EngineRevision` iff its weight image, prefix layer producer,
   numerical contract, and KV layout digest match (`kv_reuse_safe_iff`),
   ruling out hybrid prefix/suffix contamination.
3. Trust-domain isolation: unverified native candidates (`nativeEval`) can
   never be admitted into the production trust domain (`prod_requires_certified`).
4. ASCENT Dusa (`Ascent.FiniteChoice`): finite-choice route selection admits
   strictly the legal `(Route, KvDisposition)` options; every saturated Dusa
   model forbids contaminated KV reuse and uncertified production admission,
   and sibling choices never overwrite a committed parent attribute.
-/

namespace Kontinuum.LiveEvolutionChoice
open Ascent.FiniteChoice
open Ascent.DependencyInvalidation
open LeanPoo.Functional.Requirements (KeyIndex)

/-! ### 1. Four-Plane EngineRevision, Trust Domain, and Producer Digest -/

inductive TrustDomain where
  | managedLogic   -- Parser, ASCENT rules, POO contracts, certified region composition
  | nativeProd     -- Certified native kernel binary / Metal PSO in serving engine
  | nativeEval     -- Unverified candidate native binary in isolated fail-closed worker
  deriving DecidableEq, BEq, Repr

structure ProducerDigest where
  weightsId   : Nat
  prefixLayer : Nat
  numericMode : Nat  -- e.g. 0-ULP vs fast-path reduction contract
  kvLayout    : Nat
  deriving DecidableEq, BEq, Repr

structure EngineRevision where
  epochId          : Nat
  graphIrRev       : Nat
  parserRev        : Nat
  ascentPolicyRev  : Nat
  kernelCatalogRev : Nat
  producer         : ProducerDigest
  domain           : TrustDomain
  certified        : Bool
  deriving DecidableEq, BEq, Repr

structure KvRoot where
  rootId     : Nat
  producer   : ProducerDigest
  tokenCount : Nat
  readable   : Bool
  deriving DecidableEq, BEq, Repr

/-- Production admission forbids unverified native artifacts.
    Managed Scheme/Datalog/Parser updates remain memory-safe in-process;
    unverified native artifacts are confined to `nativeEval`. -/
def domainAdmissible (rev : EngineRevision) : Bool :=
  match rev.domain with
  | .managedLogic => true
  | .nativeProd   => rev.certified
  | .nativeEval   => false

theorem prod_requires_certified (rev : EngineRevision) (h : rev.domain = .nativeProd) :
    domainAdmissible rev = true ↔ rev.certified = true := by
  simp [domainAdmissible, h]

theorem eval_worker_never_in_prod (rev : EngineRevision) (h : rev.domain = .nativeEval) :
    domainAdmissible rev = false := by
  simp [domainAdmissible, h]

/-- Graph-KV prefix reuse legality against hybrid prefix/suffix contamination.
    Only a readable root produced under the exact same `ProducerDigest` (weights,
    prefix layer boundary, numerical contract, and KV layout) may be reused. -/
def kvPrefixReusable (root : KvRoot) (target : EngineRevision) : Bool :=
  root.readable && decide (root.producer = target.producer) && decide (root.tokenCount > 0)

theorem kv_reuse_safe_iff (root : KvRoot) (target : EngineRevision) :
    kvPrefixReusable root target = true ↔
      root.readable = true ∧ root.producer = target.producer ∧ root.tokenCount > 0 := by
  simp [kvPrefixReusable, Bool.and_eq_true, and_assoc]

theorem contaminated_prefix_rejected (root : KvRoot) (target : EngineRevision)
    (diff : root.producer ≠ target.producer) :
    kvPrefixReusable root target = false := by
  simp [kvPrefixReusable, diff]

/-! ### 2. POO KeyIndex + ASCENT DependencyInvalidation Frame Law -/

abbrev KeyWrites (S : Type) := List (Nat × S)

def publishKeys {S : Type} (old : Nat → S) : KeyWrites S → Nat → S
  | [] => old
  | (k, v) :: rest => publishKeys (fun x => if x = k then v else old x) rest

private theorem publish_preserves_unwritten {S : Type} (old : Nat → S)
    (w : KeyWrites S) (k : Nat) (absent : k ∉ w.map Prod.fst) :
    publishKeys old w k = old k := by
  induction w generalizing old with
  | nil => rfl
  | cons entry rest ih =>
    rcases entry with ⟨key, val⟩
    simp only [List.map_cons, List.mem_cons, not_or] at absent
    simp [publishKeys, ih _ absent.2, absent.1]

def indexHit {S : Type} {deps : List Nat} (idx : KeyIndex deps) (w : KeyWrites S) : Bool :=
  w.any fun e => idx.contains e.1

private theorem indexHit_iff {S : Type} {deps : List Nat} (idx : KeyIndex deps) (w : KeyWrites S) :
    indexHit idx w = true ↔ ∃ k ∈ deps, k ∈ w.map Prod.fst := by
  simp only [indexHit, List.any_eq_true, KeyIndex.contains_iff, List.mem_map]
  constructor
  · rintro ⟨e, mem, hit⟩
    exact ⟨e.1, hit, e, mem, rfl⟩
  · rintro ⟨k, hit, e, mem, rfl⟩
    exact ⟨e, mem, hit⟩

inductive PlaneNode where
  | key (k : Nat)
  | plane
  deriving DecidableEq

private def planeReads (deps : List Nat) : PlaneNode → PlaneNode → Prop
  | .key a, .key b => a = b
  | .key a, .plane => a ∈ deps
  | .plane, _      => False

private def PlaneVal (S V : Type) : PlaneNode → Type
  | .key _ => S
  | .plane => V

/-- POO KeyIndex + ASCENT DependencyInvalidation frame theorem:
    When a live revision updates keys disjoint from a plane/region's `KeyIndex`
    read-set `deps`, the plane's evaluation is preserved across any number of
    ASCENT fixed-point rounds (`rounds`). -/
theorem clean_plane_preserved {S V : Type} {deps : List Nat}
    (idx : KeyIndex deps) (eval : (Nat → S) → V)
    (locality : ∀ s t, (∀ k ∈ deps, s k = t k) → eval s = eval t)
    (old : Nat → S) (w : KeyWrites S) (clean : indexHit idx w = false) (rounds : Nat) :
    let lift (s : Nat → S) : State PlaneNode (PlaneVal S V)
      | .key k => s k
      | .plane => eval old
    let step (st : State PlaneNode (PlaneVal S V)) : State PlaneNode (PlaneVal S V)
      | .key k => st (.key k)
      | .plane => eval (fun k => st (.key k))
    iterate step (rounds + 1) (lift old) .plane =
      iterate step (rounds + 1) (lift (publishKeys old w)) .plane := by
  intro lift step
  let changed : PlaneNode → Prop
    | .key k => k ∈ w.map Prod.fst
    | .plane => ∃ k ∈ deps, k ∈ w.map Prod.fst
  have closed : Closed (planeReads deps) changed := by
    intro a b edge dirty
    cases a with
    | plane => cases b <;> cases edge
    | key k =>
      cases b with
      | key k' => cases edge; exact dirty
      | plane  => exact ⟨k, edge, dirty⟩
  have stepLocal : Local (planeReads deps) step := by
    intro before after target agree
    cases target with
    | key k => exact agree (.key k) rfl
    | plane =>
      apply locality
      intro k mem
      exact agree (.key k) mem
  have agreeInit : AgreeOutside changed (lift old) (lift (publishKeys old w)) := by
    intro target untouched
    cases target with
    | plane => rfl
    | key k =>
      exact (publish_preserves_unwritten old w k untouched).symm
  have planeClean : ¬ changed .plane := by
    intro dirty
    have htrue : indexHit idx w = true := (indexHit_iff idx w).mpr dirty
    rw [clean] at htrue
    cases htrue
  exact iterate_frame (planeReads deps) changed step closed stepLocal agreeInit (rounds + 1) .plane planeClean

/-! ### 3. ASCENT Dusa (Finite-Choice) Evolution Route Admission -/

/-- Ground action codes in ASCENT Dusa's finite-choice database (attribute 0):
    0 = decline (refuse admission / fail-closed)
    1 = liveRolloutReuseKv (concurrent live rollout reusing verified Graph-KV prefix)
    2 = liveRolloutRecomputeKv (concurrent live rollout recomputing invalidated prefix)
    3 = quiescentEvalReuseKv (quiescent benchmark preserving read-only Graph-KV prefix)
    4 = isolatedEvalWorker (sandboxed eval worker for unverified native candidate) -/
def actionDecline : Nat := 0
def actionLiveReuseKv : Nat := 1
def actionLiveRecomputeKv : Nat := 2
def actionQuiescentReuseKv : Nat := 3
def actionIsolatedEval : Nat := 4

/-- Compute the finite list of admissible Dusa route choices for a candidate
    revision, a Graph-KV prefix root, and admission budget/quiescence facts.
    Note: `actionDecline` (0) is always available as a fail-closed fallback. -/
def admissibleActions (rev : EngineRevision) (root : KvRoot)
    (peerBudgetOk quiescent workerHealthy : Bool) : List Nat :=
  if !workerHealthy then
    [actionDecline]
  else
    match rev.domain with
    | .nativeEval =>
      -- Unverified native candidates may NEVER choose production rollout (1 or 2).
      [actionDecline, actionIsolatedEval]
    | .nativeProd =>
      if !rev.certified then
        [actionDecline]
      else
        let kvOk := kvPrefixReusable root rev
        let base := [actionDecline]
        let withLive :=
          if peerBudgetOk then
            if kvOk then base ++ [actionLiveReuseKv, actionLiveRecomputeKv]
            else base ++ [actionLiveRecomputeKv]
          else base
        if quiescent && kvOk then withLive ++ [actionQuiescentReuseKv] else withLive
    | .managedLogic =>
      let kvOk := kvPrefixReusable root rev
      let base := [actionDecline]
      let withLive :=
        if peerBudgetOk then
          if kvOk then base ++ [actionLiveReuseKv, actionLiveRecomputeKv]
          else base ++ [actionLiveRecomputeKv]
        else base
      if quiescent && kvOk then withLive ++ [actionQuiescentReuseKv] else withLive

def choiceRule (actions : List Nat) : Rule := ⟨[], .closed 0 actions⟩
def pickedAction (a : Nat) : Database := assign (fun _ => none) 0 a

/-- Exact characterization of ASCENT Dusa's ground finite-choice semantics:
    a single-attribute model choosing `a` is a reachable saturated solution
    iff `a` belongs to the admissible action list. -/
theorem dusa_choice_iff (actions : List Nat) (a : Nat) :
    solution [choiceRule actions] (pickedAction a) ↔ a ∈ actions := by
  have en (db : Database) : enabled db (choiceRule actions) := by
    simp [enabled, choiceRule]
  have satIff : saturatesHead (pickedAction a) (choiceRule actions).head ↔ a ∈ actions := by
    simp [choiceRule, closed_saturated_iff, pickedAction, assign]
  constructor
  · intro h
    exact satIff.mp (h.2 _ (by simp) (en _))
  · intro mem
    constructor
    · apply Reachable.step (rule := choiceRule actions) Reachable.empty (by simp) (en _)
      apply List.mem_flatMap.mpr
      exact ⟨a, mem, by simp [choose, pickedAction]⟩
    · intro r hr _
      simp only [List.mem_singleton] at hr
      exact hr ▸ satIff.mpr mem

/-- Adversarial Guard 1 (Resource & Peer-B Budget):
    When `peerBudgetOk = false`, no saturated Dusa model can pick live rollout
    (`actionLiveReuseKv` or `actionLiveRecomputeKv`). -/
theorem dusa_forbids_live_without_peer_budget (rev : EngineRevision) (root : KvRoot)
    (quiescent workerHealthy : Bool) (a : Nat)
    (sol : solution [choiceRule (admissibleActions rev root false quiescent workerHealthy)] (pickedAction a)) :
    a ≠ actionLiveReuseKv ∧ a ≠ actionLiveRecomputeKv := by
  have mem := (dusa_choice_iff _ a).mp sol
  cases workerHealthy <;> cases hdom : rev.domain <;> cases hcert : rev.certified <;>
    cases hkv : kvPrefixReusable root rev <;> cases quiescent <;>
    simp [admissibleActions, hdom, hcert, hkv,
          actionDecline, actionLiveReuseKv, actionLiveRecomputeKv,
          actionQuiescentReuseKv, actionIsolatedEval] at mem ⊢ <;>
    omega

/-- Adversarial Guard 2 (Graph-KV Hybrid Contamination):
    When `root.producer ≠ rev.producer`, no saturated Dusa model can select
    prefix-reusing routes (`actionLiveReuseKv` or `actionQuiescentReuseKv`). -/
theorem dusa_forbids_contaminated_kv_reuse (rev : EngineRevision) (root : KvRoot)
    (peerBudgetOk quiescent workerHealthy : Bool) (a : Nat)
    (contaminated : root.producer ≠ rev.producer)
    (sol : solution [choiceRule (admissibleActions rev root peerBudgetOk quiescent workerHealthy)] (pickedAction a)) :
    a ≠ actionLiveReuseKv ∧ a ≠ actionQuiescentReuseKv := by
  have mem := (dusa_choice_iff _ a).mp sol
  have hkv : kvPrefixReusable root rev = false := contaminated_prefix_rejected root rev contaminated
  cases workerHealthy <;> cases hdom : rev.domain <;> cases hcert : rev.certified <;>
    cases peerBudgetOk <;> cases quiescent <;>
    simp [admissibleActions, hdom, hcert, hkv,
          actionDecline, actionLiveReuseKv, actionLiveRecomputeKv,
          actionQuiescentReuseKv, actionIsolatedEval] at mem ⊢ <;>
    omega

/-- Adversarial Guard 3 (Trust Domain & Fail-Closed Hardware Latch):
    1. Unverified native candidates (`nativeEval` or `nativeProd` with `certified = false`)
       can NEVER be admitted to production rollout (`actionLiveReuseKv`, `actionLiveRecomputeKv`, `actionQuiescentReuseKv`).
    2. An unhealthy / faulted worker (`workerHealthy = false`) collapses every
       Dusa solution uniquely to `actionDecline`. -/
theorem dusa_forbids_unverified_native_in_prod (rev : EngineRevision) (root : KvRoot)
    (peerBudgetOk quiescent workerHealthy : Bool) (a : Nat)
    (untrusted : rev.domain = .nativeEval ∨ (rev.domain = .nativeProd ∧ rev.certified = false))
    (sol : solution [choiceRule (admissibleActions rev root peerBudgetOk quiescent workerHealthy)] (pickedAction a)) :
    a ≠ actionLiveReuseKv ∧ a ≠ actionLiveRecomputeKv ∧ a ≠ actionQuiescentReuseKv := by
  have mem := (dusa_choice_iff _ a).mp sol
  rcases untrusted with hEval | ⟨hProd, hUncert⟩
  · cases workerHealthy <;>
      simp [admissibleActions, hEval,
            actionDecline, actionLiveReuseKv, actionLiveRecomputeKv,
            actionQuiescentReuseKv, actionIsolatedEval] at mem ⊢ <;>
      omega
  · cases workerHealthy <;>
      simp [admissibleActions, hProd, hUncert,
            actionDecline, actionLiveReuseKv, actionLiveRecomputeKv,
            actionQuiescentReuseKv] at mem ⊢ <;>
      omega

theorem dusa_faulted_worker_fail_closed (rev : EngineRevision) (root : KvRoot)
    (peerBudgetOk quiescent : Bool) (a : Nat)
    (sol : solution [choiceRule (admissibleActions rev root peerBudgetOk quiescent false)] (pickedAction a)) :
    a = actionDecline := by
  have mem := (dusa_choice_iff _ a).mp sol
  simpa [admissibleActions] using mem

/-- Monotonicity across Dusa choice steps: once an epoch decision is committed
    in the database, no subsequent open or closed choice step can overwrite it. -/
theorem dusa_epoch_decision_monotonic (db succ : Database) (head : Head)
    (key chosen : Nat) (committed : db key = some chosen)
    (step : succ ∈ evolve db head) :
    succ key = some chosen :=
  step_preserves_assignment db succ head key chosen committed step

end Kontinuum.LiveEvolutionChoice

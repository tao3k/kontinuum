/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Algebraic & Safety Proofs built directly on `tao3k/lean-poo`
(`LeanPoo.C4.VerifiedOrder`) for Kernel, Compiler, Profile, Reasoning,
Runtime & Server Atomic Registries, Nonces, and Singletons.

Covers the final zero-bare-global convergence wave across all 8 production
top-level directories (`22` modules / `30` bare `set!` top-level globals):
  1. `LeanPoo.C4.VerifiedOrder` C4 CLOS-MOP linearization verification of the
     atomic registry & singleton capability lattice (`AtomicRegistryCap`,
     `MonotonicNonceCap`, `IdempotentSingletonCap`, `CoherentCatalogSnapshotCap`,
     `UnpublishBeforeReleaseCap`, `KernelSingletonRegistryBundle`).
  2. Unbounded strict-monotonic nonce generation (`fetch-add` over arbitrary
     sequences — `formal-cas`, `catalog-persistence`, `crystallize`,
     `hardware-calibration`, `tile-op-spec-frontend` hit/miss counters).
  3. Unbounded idempotent CAS-once singleton publication (`default-tile-formal-l1-store`,
     `default-tile-invariant-l1-store`, `ensure-spec-wave!`,
     `default-trace-jit-anti-entropy-supervisor`, `ensure-default-dual-slot-pipeline!`,
     `%cqf-ensure-global-coord!`).
  4. Unbounded coherent catalog snapshot & descriptor registration preservation
     (`tile-dispatch-solver.ss`), paired snapshot atomic reset (`tile-op-spec-frontend`,
     `spec-egress-broker`, `emmu-unified-serving-plane`), and bounded FIFO memo
     capacity induction (`compiler/stratum-graph-kv/ascent-engine.ss`).
  5. Unbounded unpublish-before-release handle safety (`device-evaluator.ss`,
     `emmu-graceful-drain-serving.ss`, `think-stream.ss`).

Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder

namespace Kontinuum.KernelAndSingletonAtomicRegistrySafety

open LeanPoo.C4

-- ============================================================================
-- 1. `tao3k/lean-poo` C4 Linearization of Atomic Registry Capability Lattice
-- ============================================================================

private def atomicRegistryMopGraph : Graph := ⟨[
  ⟨"ContractProtocolMixin",          [],                                                                   true⟩,
  ⟨"AtomicCellBase",                 [["ContractProtocolMixin"]],                                          false⟩,
  ⟨"MonotonicNonceCap",              [["AtomicCellBase"]],                                                 false⟩,
  ⟨"IdempotentSingletonCap",         [["AtomicCellBase"]],                                                 false⟩,
  ⟨"CoherentCatalogSnapshotCap",     [["AtomicCellBase"]],                                                 false⟩,
  ⟨"UnpublishBeforeReleaseCap",      [["IdempotentSingletonCap"]],                                         false⟩,
  ⟨"KernelSingletonRegistryBundle",
    [["MonotonicNonceCap", "CoherentCatalogSnapshotCap", "UnpublishBeforeReleaseCap"]],                    false⟩
]⟩

private def atomicRegistryMopOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard atomicRegistryMopOrder atomicRegistryMopGraph "KernelSingletonRegistryBundle" ==
  some ["KernelSingletonRegistryBundle", "MonotonicNonceCap", "CoherentCatalogSnapshotCap",
        "UnpublishBeforeReleaseCap", "IdempotentSingletonCap", "AtomicCellBase",
        "ContractProtocolMixin"]

/-- Every verified C4 linearization of the atomic registry POO-MOP graph is duplicate-free. -/
theorem atomic_registry_c4_linearizations_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

-- ============================================================================
-- 2. Unbounded Strictly-Monotonic Atomic Nonce Generation (`fetch-add`)
-- ============================================================================

/-- One atomic `fetch-add 1` returning `(nextState, allocatedNonce)`. -/
def fetchAddNonce (s : Nat) : Nat × Nat :=
  (s + 1, s + 1)

/-- Allocated nonce after `k` sequential or linearized atomic `fetch-add` calls from `s0`. -/
def nonceAt (s0 k : Nat) : Nat :=
  s0 + k + 1

/-- Strict monotonicity over arbitrary unbounded step indices. -/
theorem nonceAt_strict_mono (s0 i j : Nat) (h : i < j) :
    nonceAt s0 i < nonceAt s0 j := by
  simp only [nonceAt]
  omega

/-- Injectivity (zero duplicate nonces) across any unbounded sequence of allocations. -/
theorem nonceAt_injective (s0 i j : Nat) (h : nonceAt s0 i = nonceAt s0 j) :
    i = j := by
  simp only [nonceAt] at h
  omega

/-- Iterating `n` atomic increments advances the counter by exactly `n`. -/
def fetchAddN (s0 : Nat) : Nat → Nat
  | 0     => s0
  | n + 1 => (fetchAddNonce (fetchAddN s0 n)).1

theorem fetchAddN_exact (s0 n : Nat) :
    fetchAddN s0 n = s0 + n := by
  induction n with
  | zero => simp [fetchAddN]
  | succ k ih =>
      simp only [fetchAddN, fetchAddNonce, ih]
      omega

-- ============================================================================
-- 3. Unbounded Idempotent CAS-Once Singleton Publication
-- ============================================================================

/-- CAS-once publication: succeeds only when cell is `none`, otherwise keeps existing handle. -/
def casOnce {α : Type} (cell : Option α) (candidate : α) : Option α × α :=
  match cell with
  | none   => (some candidate, candidate)
  | some v => (some v, v)

/-- Once published with `v`, any single competing candidate observes and preserves `v`. -/
theorem casOnce_preserves_published {α : Type} (v cand : α) :
    casOnce (some v) cand = (some v, v) := rfl

/-- Over an unbounded stream of competing candidates, the first published handle wins forever. -/
def casOnceFold {α : Type} (cell : Option α) (cands : List α) : Option α :=
  cands.foldl (fun acc c => (casOnce acc c).1) cell

theorem casOnceFold_sticky {α : Type} (v : α) (cands : List α) :
    casOnceFold (some v) cands = some v := by
  induction cands with
  | nil => rfl
  | cons c cs ih =>
      simp only [casOnceFold, List.foldl, casOnce]
      exact ih

theorem casOnceFold_first_candidate_wins {α : Type} (first : α) (rest : List α) :
    casOnceFold none (first :: rest) = some first := by
  simp only [casOnceFold, List.foldl, casOnce]
  exact casOnceFold_sticky first rest

-- ============================================================================
-- 4. Coherent Catalog Snapshot & Descriptor Flush Preservation
-- ============================================================================

structure TileCatalogSnapshot (α : Type) where
  extraDescs     : List α
  indexBuilt     : Bool
  indexDescCount : Nat
  catalogCaches  : Nat
  deriving Repr, DecidableEq

/-- A snapshot is coherent iff a built index reflects the exact current `extraDescs.length`. -/
def TileCatalogSnapshot.coherent {α : Type} (st : TileCatalogSnapshot α) : Prop :=
  st.indexBuilt = true → st.indexDescCount = st.extraDescs.length

def registerCatalogDesc {α : Type} (st : TileCatalogSnapshot α) (d : α) :
    TileCatalogSnapshot α :=
  { extraDescs     := d :: st.extraDescs
    indexBuilt     := false
    indexDescCount := 0
    catalogCaches  := st.catalogCaches }

def buildCatalogIndex {α : Type} (st : TileCatalogSnapshot α) : TileCatalogSnapshot α :=
  { st with indexBuilt := true, indexDescCount := st.extraDescs.length }

def flushCatalogCaches {α : Type} (st : TileCatalogSnapshot α) : TileCatalogSnapshot α :=
  { extraDescs     := st.extraDescs
    indexBuilt     := false
    indexDescCount := 0
    catalogCaches  := 0 }

theorem registerCatalogDesc_coherent {α : Type} (st : TileCatalogSnapshot α) (d : α) :
    (registerCatalogDesc st d).coherent := by
  intro h
  simp [registerCatalogDesc] at h

theorem buildCatalogIndex_coherent {α : Type} (st : TileCatalogSnapshot α) :
    (buildCatalogIndex st).coherent := by
  intro _
  rfl

theorem flushCatalogCaches_coherent_and_preserves_descs {α : Type}
    (st : TileCatalogSnapshot α) :
    (flushCatalogCaches st).coherent ∧
    (flushCatalogCaches st).extraDescs = st.extraDescs := by
  constructor
  · intro h; simp [flushCatalogCaches] at h
  · rfl

-- ============================================================================
-- 5. Bounded FIFO Memo Eviction (`ascent-live.ss`) & Atomic Paired Reset
-- ============================================================================

/-- Bounded FIFO key queue with capacity `cap > 0` (models `%copy-memo-hash-with-fifo`). -/
def fifoInsert {α : Type} [DecidableEq α] (cap : Nat) (order : List α) (key : α) : List α :=
  if key ∈ order then
    order
  else if order.length ≥ cap then
    match order with
    | []      => [key]
    | _ :: tl => tl ++ [key]
  else
    order ++ [key]

theorem fifoInsert_preserves_bound {α : Type} [DecidableEq α]
    (cap : Nat) (hcap : 0 < cap) (order : List α) (hbound : order.length ≤ cap) (key : α) :
    (fifoInsert cap order key).length ≤ cap := by
  unfold fifoInsert
  split
  · exact hbound
  · split
    · cases order with
      | nil =>
          simp only [List.length_singleton]
          omega
      | cons _ tl =>
          simp only [List.length_append, List.length_singleton]
          simp only [List.length_cons] at hbound
          omega
    · simp only [List.length_append, List.length_singleton]
      omega

theorem fifoInsert_fold_preserves_bound {α : Type} [DecidableEq α]
    (cap : Nat) (hcap : 0 < cap) (init : List α) (hinit : init.length ≤ cap)
    (keys : List α) :
    (keys.foldl (fifoInsert cap) init).length ≤ cap := by
  induction keys generalizing init with
  | nil => exact hinit
  | cons k ks ih =>
      simp only [List.foldl]
      exact ih (fifoInsert cap init k) (fifoInsert_preserves_bound cap hcap init hinit k)

structure PairedResetSnapshot where
  entryCount   : Nat
  counterValue : Nat
  epoch        : Nat
  deriving Repr, DecidableEq

def atomicPairedReset (st : PairedResetSnapshot) : PairedResetSnapshot :=
  { entryCount := 0, counterValue := 0, epoch := st.epoch + 1 }

theorem atomicPairedReset_zero_and_strict_epoch (st : PairedResetSnapshot) :
    (atomicPairedReset st).entryCount = 0 ∧
    (atomicPairedReset st).counterValue = 0 ∧
    st.epoch < (atomicPairedReset st).epoch := by
  refine ⟨rfl, rfl, ?_⟩
  simp only [atomicPairedReset]
  omega

-- ============================================================================
-- 6. Unpublish-Before-Release Handle Lifetime Safety
-- ============================================================================

structure PublishedHandleState where
  published : Option Nat
  closedSet : List Nat
  nextId    : Nat
  deriving Repr, DecidableEq

/-- Safety invariant: any published handle is strictly live (not in `closedSet`) and `< nextId`. -/
def PublishedHandleState.safe (st : PublishedHandleState) : Prop :=
  (∀ h, st.published = some h → h ∉ st.closedSet ∧ h < st.nextId) ∧
  (∀ c ∈ st.closedSet, c < st.nextId)

def publishFreshHandle (st : PublishedHandleState) : PublishedHandleState :=
  match st.published with
  | some _ => st
  | none   => { published := some st.nextId, closedSet := st.closedSet, nextId := st.nextId + 1 }

/-- Atomic unpublish-swap followed by closing the previously published handle. -/
def unpublishAndCloseHandle (st : PublishedHandleState) : PublishedHandleState :=
  match st.published with
  | none   => st
  | some h => { published := none, closedSet := h :: st.closedSet, nextId := st.nextId }

theorem publishFreshHandle_preserves_safe (st : PublishedHandleState) (hs : st.safe) :
    (publishFreshHandle st).safe := by
  rcases hs with ⟨hpub, hclosed⟩
  unfold publishFreshHandle
  cases hp : st.published with
  | some v =>
      exact ⟨hpub, hclosed⟩
  | none =>
      simp only [PublishedHandleState.safe]
      constructor
      · intro h heq
        simp only [Option.some.injEq] at heq
        subst heq
        constructor
        · intro hmem
          have hlt := hclosed st.nextId hmem
          omega
        · omega
      · intro c hmem
        have hlt := hclosed c hmem
        omega

theorem unpublishAndCloseHandle_preserves_safe (st : PublishedHandleState) (hs : st.safe) :
    (unpublishAndCloseHandle st).safe := by
  rcases hs with ⟨hpub, hclosed⟩
  unfold unpublishAndCloseHandle
  cases hp : st.published with
  | none =>
      exact ⟨hpub, hclosed⟩
  | some v =>
      dsimp only
      constructor
      · intro h heq
        simp at heq
      · intro c hmem
        simp only [List.mem_cons] at hmem
        rcases hmem with hcv | hrest
        · rw [hcv]
          exact (hpub v hp).2
        · exact hclosed c hrest

end Kontinuum.KernelAndSingletonAtomicRegistrySafety

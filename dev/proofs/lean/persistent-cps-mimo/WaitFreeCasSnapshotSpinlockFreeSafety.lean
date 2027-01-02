/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs & C4-MOP Verification for Wait-Free CAS-COW Snapshots
  and Complete Elimination of Top-Level / Core-Plane SpinLocks
  (`dev/proofs/lean/persistent-cps-mimo/WaitFreeCasSnapshotSpinlockFreeSafety.lean`).

  Scope (strictly unbounded algebraic & C4-MOP properties; bounded concurrent
  interleavings & negative mutants live in Quint
  `wait_free_cas_snapshot_negative_mutants.qnt`):
    1. C4-MOP diamond linearization (`LeanPoo.C4.VerifiedOrder`) over the
       wait-free protocol lattice (`WaitFreeSnapshotProtocol`,
       `CasCowRegistryProtocol`, `AtomicSwapDrainProtocol`,
       `UnifiedWaitFreeTileEngineProtocol`).
    2. Single-identity cold-insert convergence (`std/protocols/types.ss`
       `%clos-epoch-table-box`): concurrent cold registration of the same
       generic function name converges on a single unique `atomic-fxbox` ID.
    3. Single-shot atomic-swap drain conservation (`std/contracts/gpu-tape-capability.ss`
       `gpu-cap-buf-scope`): every tracked buffer ID is drained at most once
       (zero double-free) and all tracked IDs prior to drain are reclaimed.
    4. Stale descriptor-index rejection & descriptor monotonicity
       (`kernel/tile-schedule/tile-dispatch-solver.ss` `+tile-engine-catalog-box+`):
       a concurrent `.register-descriptor!` invalidates in-flight index builds;
       no stale index is ever published and no registered descriptor is lost.
    5. Bounded CAS-COW cache cap preservation (`profiles/platforms/funcs.ss`,
       `kernel/tile-schedule/tile-dispatch-solver.ss`): for any `cap >= 1`,
       size never exceeds `cap` and freshly inserted keys are immediately visible.
    6. Generation-coherent CAS-COW snapshot safety (`tile-op-spec-frontend.ss`
       `+tile-op-cas-box+`) and CAS-once singleton non-clobbering (`stage.ss`
       `%shared-crucible-coord-box`).

  Zero `sorry`, zero `axiom`, compiled with `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder

namespace Kontinuum.WaitFreeCasSnapshotSpinlockFreeSafety

open LeanPoo.C4

/-! ## 1. C4-MOP Linearization Over Wait-Free Protocol Hierarchy -/

private def waitFreeMopGraph : Graph := ⟨[
  ⟨"ContractProtocolMixin",             [],                                                                true⟩,
  ⟨"WaitFreeSnapshotProtocol",          [["ContractProtocolMixin"]],                                       false⟩,
  ⟨"CasCowRegistryProtocol",            [["WaitFreeSnapshotProtocol"]],                                    false⟩,
  ⟨"AtomicSwapDrainProtocol",           [["WaitFreeSnapshotProtocol"]],                                    false⟩,
  ⟨"UnifiedWaitFreeTileEngineProtocol", [["CasCowRegistryProtocol", "AtomicSwapDrainProtocol"]],           false⟩
]⟩

private def waitFreeMopOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard waitFreeMopOrder waitFreeMopGraph "UnifiedWaitFreeTileEngineProtocol" ==
  some ["UnifiedWaitFreeTileEngineProtocol", "CasCowRegistryProtocol",
        "AtomicSwapDrainProtocol", "WaitFreeSnapshotProtocol",
        "ContractProtocolMixin"]

theorem waitFree_c4_verified :
    waitFreeMopOrder waitFreeMopGraph "UnifiedWaitFreeTileEngineProtocol" =
      some ["UnifiedWaitFreeTileEngineProtocol", "CasCowRegistryProtocol",
            "AtomicSwapDrainProtocol", "WaitFreeSnapshotProtocol",
            "ContractProtocolMixin"] := by
  native_decide

theorem casCow_precedes_snapshot_base :
    ∃ order,
      waitFreeMopOrder waitFreeMopGraph "UnifiedWaitFreeTileEngineProtocol" = some order ∧
      order.idxOf "CasCowRegistryProtocol" < order.idxOf "WaitFreeSnapshotProtocol" ∧
      order.idxOf "AtomicSwapDrainProtocol" < order.idxOf "WaitFreeSnapshotProtocol" := by
  refine ⟨_, waitFree_c4_verified, by decide, by decide⟩

/-! ## 2. Persistent Key-Value Map Primitives & Single-Identity Cold Insert -/

abbrev PMap (K V : Type) := List (K × V)

def pmapGet [DecidableEq K] : PMap K V → K → Option V
  | [], _ => none
  | (k', v') :: rest, k => if k' = k then some v' else pmapGet rest k

def pmapRemove [DecidableEq K] : PMap K V → K → PMap K V
  | [], _ => []
  | (k', v') :: rest, k =>
      if k' = k then pmapRemove rest k else (k', v') :: pmapRemove rest k

def pmapPut [DecidableEq K] (m : PMap K V) (k : K) (v : V) : PMap K V :=
  (k, v) :: pmapRemove m k

theorem pmapGet_put_self [DecidableEq K] (m : PMap K V) (k : K) (v : V) :
    pmapGet (pmapPut m k v) k = some v := by
  simp [pmapPut, pmapGet]

theorem pmapGet_remove_other [DecidableEq K] (m : PMap K V) {k k' : K} (hne : k' ≠ k) :
    pmapGet (pmapRemove m k) k' = pmapGet m k' := by
  induction m with
  | nil => rfl
  | cons hd tl ih =>
      rcases hd with ⟨a, b⟩
      by_cases h1 : a = k
      · subst h1
        have hne' : a ≠ k' := fun h => hne h.symm
        simp [pmapRemove, pmapGet, hne', ih]
      · by_cases h2 : a = k'
        · subst h2
          simp [pmapRemove, pmapGet, h1]
        · simp [pmapRemove, pmapGet, h1, h2, ih]

theorem pmapGet_put_other [DecidableEq K] (m : PMap K V) {k k' : K} (hne : k' ≠ k) (v : V) :
    pmapGet (pmapPut m k v) k' = pmapGet m k' := by
  have hne' : k ≠ k' := fun h => hne h.symm
  simp [pmapPut, pmapGet, hne', pmapGet_remove_other m hne]

/-- CAS insert-if-absent returning `(updatedMap, winningBoxId)`. -/
def casInsertIfAbsent [DecidableEq K] (m : PMap K V) (k : K) (cand : V) : PMap K V × V :=
  match pmapGet m k with
  | some existing => (m, existing)
  | none          => (pmapPut m k cand, cand)

/-- Theorem 1a: If `k` is already bound to `v0`, a racing cold caller converges on `v0`
    and never replaces it with `cand`. -/
theorem casInsertIfAbsent_preserves_existing [DecidableEq K]
    (m : PMap K V) (k : K) (v0 cand : V) (h : pmapGet m k = some v0) :
    casInsertIfAbsent m k cand = (m, v0) := by
  simp [casInsertIfAbsent, h]

/-- Theorem 1b: For any key `k` and candidate `cand`, the returned value `vWin` is
    exactly the value stored at `k` in the resulting map. -/
theorem casInsertIfAbsent_returns_stored [DecidableEq K]
    (m : PMap K V) (k : K) (cand : V) :
    let res := casInsertIfAbsent m k cand
    pmapGet res.1 k = some res.2 := by
  unfold casInsertIfAbsent
  cases h : pmapGet m k with
  | none =>
      simp [pmapGet_put_self]
  | some existing =>
      simp [h]

/-- Theorem 1c: Two consecutive inserts on the same key `k` (modeling two threads
    linearizing one after the other) always converge on the first winner's identity. -/
theorem casInsertIfAbsent_two_threads_converge [DecidableEq K]
    (m : PMap K V) (k : K) (cand1 cand2 : V) :
    let r1 := casInsertIfAbsent m k cand1
    let r2 := casInsertIfAbsent r1.1 k cand2
    r2.2 = r1.2 ∧ r2.1 = r1.1 := by
  dsimp only
  have h1 : pmapGet (casInsertIfAbsent m k cand1).1 k = some (casInsertIfAbsent m k cand1).2 :=
    casInsertIfAbsent_returns_stored m k cand1
  rw [casInsertIfAbsent_preserves_existing _ k _ cand2 h1]
  exact ⟨rfl, rfl⟩

/-- Theorem 1d: Inserting `k` never perturbs any distinct key `k' ≠ k`. -/
theorem casInsertIfAbsent_frame [DecidableEq K]
    (m : PMap K V) {k k' : K} (hne : k' ≠ k) (cand : V) :
    pmapGet (casInsertIfAbsent m k cand).1 k' = pmapGet m k' := by
  unfold casInsertIfAbsent
  cases pmapGet m k with
  | none => exact pmapGet_put_other m hne cand
  | some _ => rfl

/-! ## 3. Single-Shot Atomic-Swap Drain Conservation (`gpu-cap-buf-scope`) -/

def casTrack (ids : List Nat) (bufId : Nat) : List Nat :=
  bufId :: ids

def atomicSwapDrain (ids : List Nat) : List Nat × List Nat :=
  (ids, [])

/-- Theorem 2a: Tracking a buffer ID strictly adds it to the live set without
    dropping any previously tracked ID. -/
theorem casTrack_preserves_and_adds (ids : List Nat) (bufId : Nat) :
    (casTrack ids bufId).length = ids.length + 1 ∧
    bufId ∈ casTrack ids bufId ∧
    ∀ x, x ∈ ids → x ∈ casTrack ids bufId := by
  refine ⟨by simp [casTrack], by simp [casTrack], ?_⟩
  intro x hx
  simp [casTrack, hx]

/-- Theorem 2b: A single-shot `atomic-box-swap! '()` drains all live buffer IDs
    and leaves the scope empty so any second racing drain frees zero buffers
    (exact conservation, zero double-free). -/
theorem atomicSwapDrain_once_only (ids : List Nat) :
    let d1 := atomicSwapDrain ids
    let d2 := atomicSwapDrain d1.2
    d1.1 = ids ∧ d1.2 = [] ∧ d2.1 = [] ∧ d2.2 = [] := by
  simp [atomicSwapDrain]

/-! ## 4. Stale Descriptor-Index Rejection (`+tile-engine-catalog-box+`) -/

structure CatalogState where
  extraDescs : List Nat
  indexValidFor : Option (List Nat)
  deriving DecidableEq, Repr

def CatalogCoherent (st : CatalogState) : Prop :=
  ∀ xs, st.indexValidFor = some xs → xs = st.extraDescs

def catalogInit : CatalogState :=
  { extraDescs := [], indexValidFor := none }

def catalogRegister (st : CatalogState) (d : Nat) : CatalogState :=
  { extraDescs := d :: st.extraDescs, indexValidFor := none }

def catalogFlush (st : CatalogState) : CatalogState :=
  { extraDescs := st.extraDescs, indexValidFor := none }

/-- CAS-guarded installation of an index built for `expectedSnapshot`:
    only commits if `cur == expectedSnapshot` (same `extraDescs` and still unbuilt). -/
def catalogCasInstallIndex (cur expected : CatalogState) : CatalogState :=
  if cur = expected then
    { extraDescs := cur.extraDescs, indexValidFor := some expected.extraDescs }
  else
    cur

theorem catalogInit_coherent : CatalogCoherent catalogInit := by
  intro xs h
  simp [catalogInit] at h

theorem catalogRegister_coherent (st : CatalogState) (d : Nat) :
    CatalogCoherent (catalogRegister st d) := by
  intro xs h
  simp [catalogRegister] at h

theorem catalogFlush_coherent (st : CatalogState) :
    CatalogCoherent (catalogFlush st) := by
  intro xs h
  simp [catalogFlush] at h

/-- Theorem 3a: CAS-guarded index installation preserves exact descriptor-index
    coherence even if `cur` diverged via a concurrent `.register-descriptor!`. -/
theorem catalogCasInstallIndex_coherent (cur expected : CatalogState)
    (hcur : CatalogCoherent cur) :
    CatalogCoherent (catalogCasInstallIndex cur expected) := by
  unfold catalogCasInstallIndex
  split
  · rename_i heq
    intro xs hxs
    simp only [Option.some.injEq] at hxs
    rw [← hxs, heq]
  · exact hcur

/-- Theorem 3b: Neither `catalogFlush` nor `catalogCasInstallIndex` ever drops
    any descriptor previously added by `catalogRegister`. -/
theorem catalogOps_preserve_extraDescs (cur expected : CatalogState) :
    (catalogFlush cur).extraDescs = cur.extraDescs ∧
    (catalogCasInstallIndex cur expected).extraDescs = cur.extraDescs := by
  constructor
  · rfl
  · unfold catalogCasInstallIndex
    split <;> rfl

/-- Theorem 3c: If a descriptor `d` was registered after `expected` was read,
    `catalogCasInstallIndex` strictly rejects the stale build and leaves `cur`
    unchanged (never publishing a stale index missing `d`). -/
theorem catalogCasInstallIndex_rejects_stale (expected : CatalogState) (d : Nat) :
    catalogCasInstallIndex (catalogRegister expected d) expected = catalogRegister expected d := by
  unfold catalogCasInstallIndex
  have hne : catalogRegister expected d ≠ expected := by
    intro heq
    have hlen : (catalogRegister expected d).extraDescs.length = expected.extraDescs.length :=
      congrArg (fun s => s.extraDescs.length) heq
    simp [catalogRegister] at hlen
  simp [hne]

/-! ## 5. Bounded CAS-COW Cache Cap Preservation -/

def boundedPut [DecidableEq K] (cap : Nat) (m : PMap K V) (k : K) (v : V) : PMap K V :=
  if m.length ≥ cap then [(k, v)] else pmapPut m k v

theorem pmapRemove_length_le [DecidableEq K] (m : PMap K V) (k : K) :
    (pmapRemove m k).length ≤ m.length := by
  induction m with
  | nil => exact Nat.le_refl 0
  | cons hd tl ih =>
      rcases hd with ⟨a, b⟩
      by_cases h : a = k
      · simp [pmapRemove, h]
        exact Nat.le_trans ih (Nat.le_succ _)
      · simp [pmapRemove, h]
        exact ih

/-- Theorem 4a: For any positive cap `cap >= 1`, `boundedPut` maintains `length <= cap`. -/
theorem boundedPut_length_le [DecidableEq K] {cap : Nat} (hcap : 1 ≤ cap)
    (m : PMap K V) (k : K) (v : V) :
    (boundedPut cap m k v).length ≤ cap := by
  unfold boundedPut
  split
  · exact hcap
  · rename_i hlt
    have hlt' : m.length < cap := Nat.lt_of_not_ge hlt
    have hrem : (pmapRemove m k).length ≤ m.length := pmapRemove_length_le m k
    simp only [pmapPut, List.length_cons]
    exact Nat.succ_le_of_lt (Nat.lt_of_le_of_lt hrem hlt')

/-- Theorem 4b: The newly inserted key is always immediately readable after `boundedPut`. -/
theorem boundedPut_get_self [DecidableEq K] (cap : Nat) (m : PMap K V) (k : K) (v : V) :
    pmapGet (boundedPut cap m k v) k = some v := by
  unfold boundedPut
  split
  · simp [pmapGet]
  · exact pmapGet_put_self m k v

/-! ## 6. Generation-Coherent CAS-COW & CAS-Once Singleton Non-Clobbering -/

structure GenSnapshot (K V : Type) where
  gen : Nat
  table : PMap K V

def genClear (snap : GenSnapshot K V) : GenSnapshot K V :=
  { gen := snap.gen + 1, table := [] }

def genCasInsert [DecidableEq K] (cur : GenSnapshot K V) (expectedGen : Nat) (k : K) (v : V) :
    GenSnapshot K V :=
  if cur.gen = expectedGen then
    { gen := cur.gen, table := pmapPut cur.table k v }
  else
    cur

/-- Theorem 5: After `genClear`, any stale pre-clear insert carrying `old.gen` is
    rejected and cannot resurrect entries into the cleared generation. -/
theorem genCasInsert_blocks_pre_clear_resurrection [DecidableEq K]
    (old : GenSnapshot K V) (k : K) (v : V) :
    let cleared := genClear old
    genCasInsert cleared old.gen k v = cleared ∧
    pmapGet (genCasInsert cleared old.gen k v).table k = none := by
  simp [genClear, genCasInsert, pmapGet]

def casOnceInit (cur : Option α) (cand : α) : Option α × α :=
  match cur with
  | none   => (some cand, cand)
  | some w => (some w, w)

/-- Theorem 6: An explicit `install!` (`some installed`) is never overwritten by
    a racing cold `casOnceInit`, which adopts `installed`. -/
theorem casOnceInit_never_clobbers_installed (installed cand : α) :
    casOnceInit (some installed) cand = (some installed, installed) := by
  rfl

end Kontinuum.WaitFreeCasSnapshotSpinlockFreeSafety

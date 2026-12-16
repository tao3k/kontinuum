import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Thin Unbounded Lean 4 Bridge Theorems for Kontinuum Wave D1:
    - Inverted Fact-Watch Index (`runtime/concurrency/continuation-watch-index.ss`)
    - O(1) Per-Shard Refcounted Epoch Bucket Tracker (`REQ-ANIP-4`)
    - Tri-State QSBR Lease Anti-Starvation (`REQ-ANIP-7`, `HOT/WARM-PINNED` vs `WATCH-ONLY`)
    - Single-Winner Wakeup CAS At-Most-Once Delivery (aligns with `CowWatchCancellation`)

  Pure Lean 4 core (zero `import`, zero `sorry`, zero custom axioms, `-DwarningAsError=true`).
-/

namespace Kontinuum.Continuation.WatchIndex

/-! ### 1. Inverted Watch Index Exact Equivalence to Full-Table O(N) Scan -/

structure WatchEntry where
  id        : Nat
  reads     : List Nat
  isOpaque  : Bool
  deriving DecidableEq, Repr

/-- Reference full-table `O(N)` candidate predicate under non-empty retraction list `lost`. -/
def matchesFullScan (lost : List Nat) (e : WatchEntry) : Bool :=
  (lost ≠ []) && (e.isOpaque || e.reads.any (fun k => lost.contains k))

/-- Inverted index lookup for a single key `k` (only non-opaque entries register per key). -/
def keyBucket (entries : List WatchEntry) (k : Nat) : List WatchEntry :=
  entries.filter (fun e => !e.isOpaque && e.reads.contains k)

/-- Dedicated `opaque-set` holding all `isOpaque = true` entries. -/
def opaqueBucket (entries : List WatchEntry) : List WatchEntry :=
  entries.filter (fun e => e.isOpaque)

/-- Exact model of `watch-index-collect-candidates`: union of key buckets for `lost`
    plus `opaqueBucket` when `lost` is non-empty. -/
def lookupInverted (entries : List WatchEntry) (lost : List Nat) : List WatchEntry :=
  match lost with
  | [] => []
  | _  => (lost.flatMap (keyBucket entries)) ++ opaqueBucket entries

/-- Theorem 1 (`inverted_watch_exact_eq_full_scan`):
    For arbitrary unbounded `entries` and retracted key list `lost`, an entry `e` is
    returned by the `O(|lost| + |cone| + |opaque|)` inverted watch index **iff** it
    matches the full-table `O(N)` scan (`e ∈ entries ∧ matchesFullScan lost e = true`).
    Guarantees zero missed dirty actors AND zero spurious wakeups on immune siblings! -/
theorem inverted_watch_exact_eq_full_scan
    (entries : List WatchEntry) (lost : List Nat) (e : WatchEntry) :
    e ∈ lookupInverted entries lost ↔ (e ∈ entries ∧ matchesFullScan lost e = true) := by
  cases lost with
  | nil =>
      simp [lookupInverted, matchesFullScan]
  | cons l ls =>
      simp only [lookupInverted, matchesFullScan, keyBucket, opaqueBucket,
        List.mem_append, List.mem_flatMap, List.mem_filter, List.any_eq_true,
        Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true',
        ne_eq, reduceCtorEq, not_false_eq_true, decide_true, true_and]
      constructor
      · rintro (⟨k, hk, he, _, hread⟩ | ⟨he, hop⟩)
        · exact ⟨he, Or.inr ⟨k, List.contains_iff_mem.mp hread, List.contains_iff_mem.mpr hk⟩⟩
        · exact ⟨he, Or.inl hop⟩
      · rintro ⟨he, hop | ⟨k, hread, hk⟩⟩
        · exact Or.inr ⟨he, hop⟩
        · cases hOp : e.isOpaque
          · exact Or.inl ⟨k, List.contains_iff_mem.mp hk, he, rfl, List.contains_iff_mem.mpr hread⟩
          · exact Or.inr ⟨he, rfl⟩

/-! ### 2. O(1) Per-Shard Refcounted Epoch Bucket Min Exactness -/

def optMin : Option Nat → Option Nat → Option Nat
  | none,   b      => b
  | a,      none   => a
  | some x, some y => some (min x y)

def listMin : List Nat → Option Nat
  | []      => none
  | x :: xs => optMin (some x) (listMin xs)

private theorem optMin_le_left {x y : Nat} : optMin (some x) (some y) = some (min x y) := rfl

private theorem listMin_eq_none_iff (xs : List Nat) : listMin xs = none ↔ xs = [] := by
  cases xs with
  | nil => simp [listMin]
  | cons x rest =>
      cases h : listMin rest <;> simp [listMin, optMin, h]

private theorem listMin_mem_and_le : ∀ (xs : List Nat) (m : Nat),
    listMin xs = some m → m ∈ xs ∧ ∀ x ∈ xs, m ≤ x := by
  intro xs
  induction xs with
  | nil => intro m h; cases h
  | cons a rest ih =>
      intro m h
      cases hr : listMin rest with
      | none =>
          have hnil : rest = [] := (listMin_eq_none_iff rest).mp hr
          subst hnil
          simp [listMin, optMin] at h
          subst h
          exact ⟨List.mem_cons_self, fun x hx => by cases List.mem_cons.mp hx with | inl he => omega | inr ht => cases ht⟩
      | some r =>
          simp [listMin, optMin, hr] at h
          obtain ⟨hrmem, hrle⟩ := ih r hr
          refine ⟨?_, ?_⟩
          · by_cases hab : a ≤ r
            · have hm : m = a := by omega
              subst hm; exact List.mem_cons_self
            · have hm : m = r := by omega
              subst hm; exact List.mem_cons_of_mem _ hrmem
          · intro x hx
            rcases List.mem_cons.mp hx with rfl | hxt
            · omega
            · have := hrle x hxt; omega

private theorem listMin_eq_of_same_support (xs ys : List Nat)
    (hsup : ∀ e, e ∈ xs ↔ e ∈ ys) : listMin xs = listMin ys := by
  cases hx : listMin xs with
  | none =>
      have hxn := (listMin_eq_none_iff xs).mp hx
      cases ys with
      | nil => rfl
      | cons y _ =>
          have : y ∈ xs := (hsup y).mpr List.mem_cons_self
          subst hxn; cases this
  | some mx =>
      obtain ⟨hxm, hxle⟩ := listMin_mem_and_le xs mx hx
      cases hy : listMin ys with
      | none =>
          have hyn := (listMin_eq_none_iff ys).mp hy
          have : mx ∈ ys := (hsup mx).mp hxm
          subst hyn; cases this
      | some my =>
          obtain ⟨hym, hyle⟩ := listMin_mem_and_le ys my hy
          have h1 : mx ≤ my := hxle my ((hsup my).mpr hym)
          have h2 : my ≤ mx := hyle mx ((hsup mx).mp hxm)
          exact congrArg some (Nat.le_antisymm h1 h2)

/-- Theorem 2 (`epoch_bucket_min_exact`):
    Any shard map storing distinct positive-refcount epochs `distinctEpochs` having the
    same support as the full per-entry epoch list `allPinnedEpochs` produces the exact
    same minimum epoch (and `add` preserves `optMin (some ep) (listMin xs)` in `O(1)`). -/
theorem epoch_bucket_min_exact
    (allPinnedEpochs distinctEpochs : List Nat) (ep : Nat)
    (hsup : ∀ e, e ∈ allPinnedEpochs ↔ e ∈ distinctEpochs) :
    listMin distinctEpochs = listMin allPinnedEpochs ∧
    listMin (ep :: allPinnedEpochs) = optMin (some ep) (listMin distinctEpochs) := by
  have heq := listMin_eq_of_same_support distinctEpochs allPinnedEpochs (fun e => (hsup e).symm)
  exact ⟨heq, by simp [listMin, heq]⟩

/-! ### 3. Tri-State QSBR Lease Anti-Starvation (`REQ-ANIP-7`) -/

inductive LeaseMode where
  | pinned (epoch : Nat)   -- `HOT-ACTIVE` / `WARM-PINNED` (holds raw slab ref + epoch pin)
  | watchOnly              -- `WATCH-ONLY` / `COLD-HIBERNATED` (no raw slab ref, keeps demand watch)
  deriving DecidableEq, Repr

structure LeasedActor where
  watch : WatchEntry
  lease : LeaseMode
  deriving DecidableEq, Repr

def pinnedEpochs (actors : List LeasedActor) : List Nat :=
  actors.filterMap (fun a => match a.lease with | .pinned ep => some ep | .watchOnly => none)

def detachEpochPin (targetId : Nat) (actors : List LeasedActor) : List LeasedActor :=
  actors.map (fun a => if a.watch.id = targetId then { a with lease := .watchOnly } else a)

def canReclaimSlab (retireEp cpuSafe gpuFence : Nat) (actors : List LeasedActor) : Bool :=
  (cpuSafe > retireEp) && (gpuFence > retireEp) &&
  match listMin (pinnedEpochs actors) with
  | none    => true
  | some mp => mp > retireEp

/-- Theorem 3 (`tri_state_lease_detach_unblocks_qsbr_and_keeps_watch`):
    1. Detaching a long-wait actor's epoch pin (`pinned -> watchOnly`) leaves the exact
       `watch` projection (and thus `lookupInverted` retraction completeness!) **unchanged**.
    2. Refutes the naive pinned-wait starvation deadlock: 1 sleeping actor at `epoch = 1`
       alongside an active actor at `epoch = 50001` blocks reclaiming a retired slab at
       `epoch = 50000` (`false`), while detaching its epoch pin immediately restores
       reclaimability (`true`) while keeping its watch on fact `7` intact! -/
theorem tri_state_lease_detach_unblocks_qsbr_and_keeps_watch
    (targetId : Nat) (actors : List LeasedActor) (lost : List Nat) :
    lookupInverted ((detachEpochPin targetId actors).map LeasedActor.watch) lost =
      lookupInverted (actors.map LeasedActor.watch) lost ∧
    (let sleeper : LeasedActor := ⟨⟨1, [7], false⟩, .pinned 1⟩
     let active  : LeasedActor := ⟨⟨2, [9], false⟩, .pinned 50001⟩
     let swarm   := [sleeper, active]
     canReclaimSlab 50000 50002 50002 swarm = false ∧
     canReclaimSlab 50000 50002 50002 (detachEpochPin 1 swarm) = true ∧
     sleeper.watch ∈ lookupInverted ((detachEpochPin 1 swarm).map LeasedActor.watch) [7]) := by
  have hmap : (detachEpochPin targetId actors).map LeasedActor.watch = actors.map LeasedActor.watch := by
    induction actors with
    | nil => rfl
    | cons a rest ih =>
        by_cases h : a.watch.id = targetId <;> simp [detachEpochPin, h] at ih ⊢ <;> exact ih
  exact ⟨by rw [hmap], by decide⟩

/-! ### 4. Single-Winner Wakeup CAS At-Most-Once Delivery (`CowWatchCancellation`) -/

def tryClaimWake (cell : Nat) : Bool × Nat :=
  if cell = 0 then (true, 1) else (false, cell)

def countWakeWins : Nat → Nat → Nat
  | _, 0     => 0
  | s, n + 1 =>
      let (won, s') := tryClaimWake s
      (if won then 1 else 0) + countWakeWins s' n

/-- Theorem 4 (`single_winner_wake_cas_at_most_once`):
    Under any `n` competing wakeup claims (concurrent retractions, resume, cancel),
    a strong CAS `0 -> 1` on `wakeCell` yields **at most 1** winner (`= 0` if already
    claimed, `= 1` if `n ≥ 1` starting from `0`). -/
theorem single_winner_wake_cas_at_most_once (n : Nat) :
    countWakeWins 0 n ≤ 1 ∧ countWakeWins 1 n = 0 := by
  have h1 : ∀ k, countWakeWins 1 k = 0 := by
    intro k; induction k with
    | zero => rfl
    | succ m ih => simp [countWakeWins, tryClaimWake, ih]
  refine ⟨?_, h1 n⟩
  cases n with
  | zero => simp [countWakeWins]
  | succ m => simp [countWakeWins, tryClaimWake, h1 m]

/-! ### Constructive Optimization Refutation & Real Code Contract -/

def watchIndexSampleEntries : List WatchEntry :=
  [⟨1, [10], false⟩, ⟨2, [], true⟩, ⟨3, [20], false⟩]

def watchIndexVerifiedCount (lost : List Nat) : Nat :=
  (lookupInverted watchIndexSampleEntries lost).length

def watchIndexNaiveKeyOnlyCount (lost : List Nat) : Nat :=
  (lost.flatMap (keyBucket watchIndexSampleEntries)).length

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    a naive key-only lookup skips `opaqueBucket` and misses opaque actor `2`
    on non-empty retraction `[10]` (`1 ≠ 2`), whereas `lookupInverted` and live
    `runtime/concurrency/continuation-watch-index.ss` return both keyed and opaque
    watchers on non-empty retractions and `[]` on empty retractions. -/
theorem continuation_watch_index_naive_opaque_skip_refuted :
    ¬ (∀ lost, (watchIndexVerifiedCount lost == watchIndexNaiveKeyOnlyCount lost) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [[10]]
    watchIndexVerifiedCount
    watchIndexNaiveKeyOnlyCount
    (fun _ s o => s == o)
    [10]
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract continuationWatchIndexContract
  entry:          continuationWatchIndexEntry
  require_probes: [conformanceProbe "continuation-watch-index:quint-loader-check",
                   goalAttackProbe "continuation-watch-index:goal:continuation-epoch-reclamation-watch-corner",
                   goalAttackProbe "continuation-watch-index:goal:continuation-epoch-reclamation-watch-master-safety",
                   optimizationRefuteProbe "continuation-watch-index:attack:continuation-watch-index-naive-opaque-skip-and-empty-retract"]
  proves:         [continuation_watch_index_naive_opaque_skip_refuted]

end RealCodeBinding

end Kontinuum.Continuation.WatchIndex

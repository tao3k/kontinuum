/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Soundness of Unboxed Cell Tensor & Elastic Low-Bit Kernels,
  Parallel Worker Fail-Closed Seal Verification, and Per-Head Cached
  Zero-GC EDVM Attention Manifold.

  Zero `sorry`, zero custom axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.UnboxedCellKernelsAndZeroGcManifoldSoundness

-- ============================================================================
-- 1. Left-to-Right 4x-Unrolled Cell Fold Equivalence for Non-Associative `op`
-- ============================================================================

/-- Sequential left-to-right fold over arbitrary non-associative operator `op`
    (models IEEE-754 floating-point addition with zero reassociation). -/
def scalarFold {α β : Type} (op : α → β → α) : α → List β → α
  | acc, [] => acc
  | acc, x :: xs => scalarFold op (op acc x) xs

/-- Four-way unrolled left-to-right cell accumulator fold matching `matvec-rows-f32!`. -/
def cellUnrolled4Fold {α β : Type} (op : α → β → α) : α → List β → α
  | acc, x0 :: x1 :: x2 :: x3 :: rest =>
      cellUnrolled4Fold op (op (op (op (op acc x0) x1) x2) x3) rest
  | acc, xs => scalarFold op acc xs

/-- Exact 0-ULP algebraic identity: 4x-unrolled left-to-right cell accumulation
    produces the identical reduction tree to scalar fold for ANY non-associative
    operator `op` (including IEEE-754 FP64 accumulation). -/
theorem cellUnrolled4_eq_scalarFold {α β : Type} (op : α → β → α)
    (acc : α) (xs : List β) :
    cellUnrolled4Fold op acc xs = scalarFold op acc xs := by
  match xs with
  | [] => rfl
  | [_] => rfl
  | [_, _] => rfl
  | [_, _, _] => rfl
  | x0 :: x1 :: x2 :: x3 :: rest =>
      simp only [cellUnrolled4Fold, scalarFold]
      exact cellUnrolled4_eq_scalarFold op (op (op (op (op acc x0) x1) x2) x3) rest

-- ============================================================================
-- 2. Two-Way Unrolled Low-Bit Block Loop Equivalence for Non-Associative `op`
-- ============================================================================

/-- Two-way unrolled inner block accumulation (`k = 0, 2, 4, 6`) matching
    unboxed cell Quad-LUT kernels without reassociating floating-point additions. -/
def cellUnrolled2Fold {α β : Type} (op : α → β → α) : α → List β → α
  | acc, x0 :: x1 :: rest =>
      cellUnrolled2Fold op (op (op acc x0) x1) rest
  | acc, xs => scalarFold op acc xs

theorem cellUnrolled2_eq_scalarFold {α β : Type} (op : α → β → α)
    (acc : α) (xs : List β) :
    cellUnrolled2Fold op acc xs = scalarFold op acc xs := by
  match xs with
  | [] => rfl
  | [_] => rfl
  | x0 :: x1 :: rest =>
      simp only [cellUnrolled2Fold, scalarFold]
      exact cellUnrolled2_eq_scalarFold op (op (op acc x0) x1) rest

-- ============================================================================
-- 3. Complete Disjoint Batch Tiling Cover (`4, 3, 2, 1` Zero-Subslice Dispatch)
-- ============================================================================

/-- Greedy tile sizes emitted by the zero-subslice batch dispatcher:
    repeated 4-row tiles followed by a single remainder tile in `{1, 2, 3}`. -/
def batchTileSizes (bsz : Nat) : List Nat :=
  if bsz = 0 then []
  else if bsz ≥ 4 then 4 :: batchTileSizes (bsz - 4)
  else [bsz]
termination_by bsz

/-- Sum of tile sizes equals the exact batch size `bsz`. -/
theorem batchTileSizes_sum (bsz : Nat) :
    (batchTileSizes bsz).foldl (· + ·) 0 = bsz := by
  have aux : ∀ n acc, (batchTileSizes n).foldl (· + ·) acc = acc + n := by
    intro n
    induction n using Nat.strongRecOn with
    | ind n ih =>
      intro acc
      unfold batchTileSizes
      split
      · rename_i h0; subst h0; simp
      · split
        · rename_i _ h4
          simp only [List.foldl_cons]
          have hlt : n - 4 < n := by omega
          rw [ih (n - 4) hlt (acc + 4)]
          omega
        · simp
  simpa using aux bsz 0

/-- Every emitted tile has width strictly within `[1, 4]` (zero fallback to
    unspecialized general vector loop, zero temporary sub-vector allocation). -/
theorem batchTileSizes_in_1_to_4 (bsz : Nat) :
    ∀ t ∈ batchTileSizes bsz, 1 ≤ t ∧ t ≤ 4 := by
  induction bsz using Nat.strongRecOn with
  | ind n ih =>
    intro t ht
    unfold batchTileSizes at ht
    split at ht
    · simp at ht
    · split at ht
      · rename_i _ h4
        simp only [List.mem_cons] at ht
        rcases ht with rfl | hrest
        · exact ⟨by omega, by omega⟩
        · exact ih (n - 4) (by omega) t hrest
      · rename_i hne hlt
        simp only [List.mem_singleton] at ht
        subst ht
        omega

-- ============================================================================
-- 4. Parallel Worker Fail-Closed Seal Verification Equivalence
-- ============================================================================

inductive ExecMode where
  | exactFp32
  | fusedLowBit
  | failClosed
  deriving DecidableEq

/-- Serial pre-dispatch classifier checking tier metadata and all 3 matrix seals. -/
def serialClassify (isLowBitTier : Bool) (exactOnly : Bool)
    (slabValid : Bool) (gateSealOk upSealOk downSealOk : Bool) : ExecMode :=
  if !slabValid then .failClosed
  else if exactOnly then .exactFp32
  else if isLowBitTier then
    if gateSealOk && upSealOk && downSealOk then .fusedLowBit else .failClosed
  else .exactFp32

/-- Split two-stage parallel classifier:
    main thread classifies structural tier in O(1); worker thread verifies all 3
    matrix byte-seals in parallel before executing any arithmetic. -/
def fastMainClassify (isLowBitTier : Bool) (exactOnly : Bool) (slabValid : Bool) : ExecMode :=
  if !slabValid then .failClosed
  else if exactOnly then .exactFp32
  else if isLowBitTier then .fusedLowBit
  else .exactFp32

def workerVerifiedExec (fastMode : ExecMode) (gateSealOk upSealOk downSealOk : Bool) : ExecMode :=
  match fastMode with
  | .fusedLowBit =>
      if gateSealOk && upSealOk && downSealOk then .fusedLowBit else .failClosed
  | m => m

/-- Moving byte-seal verification from serial main thread into parallel SMP workers
    produces the exact same admissibility outcome for every boolean assignment. -/
theorem parallel_worker_seal_equiv_serial
    (isLowBitTier exactOnly slabValid gateSealOk upSealOk downSealOk : Bool) :
    workerVerifiedExec (fastMainClassify isLowBitTier exactOnly slabValid)
      gateSealOk upSealOk downSealOk =
    serialClassify isLowBitTier exactOnly slabValid gateSealOk upSealOk downSealOk := by
  cases isLowBitTier <;> cases exactOnly <;> cases slabValid <;>
    cases gateSealOk <;> cases upSealOk <;> cases downSealOk <;> rfl

/-- Fail-closed security: any corrupted matrix seal forces `.failClosed` on
    the fused low-bit path before execution. -/
theorem tampered_seal_always_fails_closed
    (slabValid : Bool) (gateSealOk upSealOk downSealOk : Bool)
    (htamper : !(gateSealOk && upSealOk && downSealOk)) :
    workerVerifiedExec (fastMainClassify true false slabValid)
      gateSealOk upSealOk downSealOk = .failClosed := by
  cases slabValid <;> cases gateSealOk <;> cases upSealOk <;> cases downSealOk <;> simp_all [fastMainClassify, workerVerifiedExec]

-- ============================================================================
-- 5. Per-Head Cached Zero-GC Manifold Lookup Soundness
-- ============================================================================

/-- Head-invariant KV fetch cache model: once slot `idx` is populated on first
    head access after layer-entry reset, every subsequent head reads the exact
    same decoded value as a fresh slab decode. -/
def cachedFetch (decodeFn : Nat → Nat) (cache : Nat → Option Nat) (idx : Nat) : Nat :=
  match cache idx with
  | some v => v
  | none => decodeFn idx

def cacheValid (decodeFn : Nat → Nat) (cache : Nat → Option Nat) (nVis : Nat) : Prop :=
  ∀ i, i < nVis → ∀ v, cache i = some v → v = decodeFn i

def cacheReset (cache : Nat → Option Nat) (nVis : Nat) : Nat → Option Nat :=
  fun i => if i < nVis then none else cache i

def cacheStore (cache : Nat → Option Nat) (idx v : Nat) : Nat → Option Nat :=
  fun i => if i = idx then some v else cache i

theorem reset_cache_is_valid (decodeFn : Nat → Nat) (staleCache : Nat → Option Nat) (nVis : Nat) :
    cacheValid decodeFn (cacheReset staleCache nVis) nVis := by
  intro i hi v hv
  simp [cacheReset, hi] at hv

theorem cachedFetch_exact (decodeFn : Nat → Nat) (cache : Nat → Option Nat)
    (nVis idx : Nat) (hvalid : cacheValid decodeFn cache nVis) (hidx : idx < nVis) :
    cachedFetch decodeFn cache idx = decodeFn idx := by
  unfold cachedFetch
  cases h : cache idx with
  | none => rfl
  | some v => exact hvalid idx hidx v h

theorem cacheStore_preserves_valid (decodeFn : Nat → Nat) (cache : Nat → Option Nat)
    (nVis idx : Nat) (hvalid : cacheValid decodeFn cache nVis) :
    cacheValid decodeFn (cacheStore cache idx (decodeFn idx)) nVis := by
  intro i hi v hv
  unfold cacheStore at hv
  split at hv
  · rename_i heq; subst heq; injection hv with hv'; exact hv'.symm
  · exact hvalid i hi v hv

-- ============================================================================
-- 6. Constructive Refutations (Negative Counterexamples)
-- ============================================================================

/-- Refutation 1: Reassociating `((a + b) + (c + d))` is NOT equivalent to
    left-to-right `(((acc + a) + b) + c) + d` for a non-associative operator
    (proving why exact left-associated unrolling is mandatory for 0-ULP). -/
theorem refutation_reassociated_quad_breaks_nonassoc :
    ∃ (op : Int → Int → Int) (acc x0 x1 x2 x3 : Int),
      op acc (op (op x0 x1) (op x2 x3)) ≠
      scalarFold op acc [x0, x1, x2, x3] := by
  refine ⟨fun a b => a - b, 10, 1, 2, 3, 4, ?_⟩
  decide

/-- Refutation 2: Omitting worker seal verification after fast main-thread
    classification violates fail-closed security when a matrix byte is tampered. -/
theorem refutation_unverified_worker_accepts_tamper :
    ∃ (gateSealOk upSealOk downSealOk : Bool),
      fastMainClassify true false true ≠
      serialClassify true false true gateSealOk upSealOk downSealOk := by
  exact ⟨true, false, true, by decide⟩

/-- Refutation 3: Omitting per-layer cache reset across layers leaks stale
    entries from the previous layer into head 0 of the next layer. -/
theorem refutation_missing_reset_leaks_stale_kv :
    ∃ (decodeFn : Nat → Nat) (staleCache : Nat → Option Nat) (idx : Nat),
      cachedFetch decodeFn staleCache idx ≠ decodeFn idx := by
  exact ⟨fun _ => 42, fun _ => some 99, 0, by decide⟩

/-- Refutation 4: Dropping the remainder tile (`bsz = 7` -> only `[4]`)
    under-covers the batch and silently loses rows `4, 5, 6`. -/
theorem refutation_dropped_remainder_loses_rows :
    ([4] : List Nat).foldl (· + ·) 0 ≠ (batchTileSizes 7).foldl (· + ·) 0 := by
  rw [batchTileSizes_sum]
  decide

end BeyondTransformerEdvm.UnboxedCellKernelsAndZeroGcManifoldSoundness

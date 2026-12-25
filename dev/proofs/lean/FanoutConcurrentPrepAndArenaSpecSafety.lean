/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  ADR-0040 Standalone Zero-Import Lean 4 Formal Proof Suite:
  True Gambit-Multicore Concurrent Host Preparation Determinism, Off-Heap Atomic
  COW Slab Arena ABA-Generation Safety, Speculative Verification Prefix Block
  Conservation & Hybrid SSM Rollback Indexing, and OCP MXFP4 Fail-Closed
  Reference Oracle Invariants (Theorems 176--179).

  Checked with `lean -DwarningAsError=true` (zero imports, zero `sorry`, zero axioms).
-/

namespace Kontinuum.FanoutConcurrentPrepAndArenaSpecSafety

/-! ### Theorem 176: Gambit-Multicore Disjoint Static Chunk Partition & Exact Coverage -/

def chunkSize (n w : Nat) : Nat :=
  (n + w - 1) / w

def chunkLo (n w tid : Nat) : Nat :=
  tid * chunkSize n w

def chunkHi (n w tid : Nat) : Nat :=
  Nat.min ((tid + 1) * chunkSize n w) n

theorem fanout_chunk_disjoint
    (n w t1 t2 : Nat)
    (hLt : t1 < t2) :
    chunkHi n w t1 ≤ chunkLo n w t2 := by
  unfold chunkHi chunkLo
  have hStep : t1 + 1 ≤ t2 := hLt
  have hMul : (t1 + 1) * chunkSize n w ≤ t2 * chunkSize n w :=
    Nat.mul_le_mul_right (chunkSize n w) hStep
  exact Nat.le_trans (Nat.min_le_left _ _) hMul

theorem fanout_chunk_full_coverage
    (n w i : Nat)
    (hw : 0 < w)
    (hi : i < n) :
    ∃ tid, tid < w ∧ chunkLo n w tid ≤ i ∧ i < chunkHi n w tid := by
  have hcsPos : 0 < chunkSize n w := by
    unfold chunkSize
    have hNum : w ≤ n + w - 1 := by omega
    exact Nat.div_pos hNum hw
  refine ⟨i / chunkSize n w, ?_, ?_, ?_⟩
  · have hMulGe : n ≤ w * chunkSize n w := by
      unfold chunkSize
      have hDiv : (n + w - 1) / w * w + (n + w - 1) % w = n + w - 1 :=
        Nat.div_add_mod' (n + w - 1) w
      have hMod : (n + w - 1) % w < w := Nat.mod_lt _ hw
      have hComm : w * ((n + w - 1) / w) = (n + w - 1) / w * w := Nat.mul_comm _ _
      omega
    have hILt : i < w * chunkSize n w := Nat.lt_of_lt_of_le hi hMulGe
    exact (Nat.div_lt_iff_lt_mul hcsPos).2 (by simpa [Nat.mul_comm] using hILt)
  · unfold chunkLo
    simpa [Nat.mul_comm] using Nat.mul_div_le i (chunkSize n w)
  · unfold chunkHi
    apply Nat.lt_min.2
    refine ⟨?_, hi⟩
    have hMod : i % chunkSize n w < chunkSize n w := Nat.mod_lt i hcsPos
    have hEq : chunkSize n w * (i / chunkSize n w) + i % chunkSize n w = i :=
      Nat.div_add_mod i (chunkSize n w)
    have hSucc : (i / chunkSize n w + 1) * chunkSize n w =
        chunkSize n w * (i / chunkSize n w) + chunkSize n w := by
      rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm]
    omega

/-! ### Theorem 177: Off-Heap COW Slab Arena ABA Generation Strict Monotonicity -/

structure SlabState where
  refcount : Nat
  gen      : Nat
  liveBlks : Nat
  deriving Repr, DecidableEq

def slabReleaseLast (s : SlabState) : SlabState :=
  { refcount := 0
  , gen      := s.gen + 1
  , liveBlks := s.liveBlks - 1 }

def slabRealloc (s : SlabState) : SlabState :=
  { refcount := 1
  , gen      := s.gen + 1
  , liveBlks := s.liveBlks + 1 }

theorem arena_slab_aba_generation_monotone
    (s : SlabState)
    (hLive : s.refcount = 1)
    (hCnt : 1 ≤ s.liveBlks) :
    let sFree := slabReleaseLast s
    let sNew  := slabRealloc sFree
    sFree.gen > s.gen ∧
    sNew.gen > sFree.gen ∧
    sNew.gen ≠ s.gen ∧
    sFree.refcount = 0 ∧
    sNew.refcount = s.refcount ∧
    sNew.liveBlks = s.liveBlks := by
  dsimp [slabReleaseLast, slabRealloc]
  omega

/-! ### Theorem 178: Speculative COW Keep-Blocks Conservation & SSM Tail Index Bounds -/

def keepBlocks (curPos accepted tpb : Nat) : Nat :=
  (curPos + accepted + tpb - 1) / tpb

def winBlock (curPos accepted tpb : Nat) : Nat :=
  (curPos + accepted - 1) / tpb

theorem speculative_cow_keep_blocks_exact_conservation
    (curPos draftLen accepted tpb : Nat)
    (htpb : 0 < tpb)
    (hAccLo : 1 ≤ accepted)
    (hAccHi : accepted ≤ draftLen + 1) :
    let keep := keepBlocks curPos accepted tpb
    let total := keepBlocks curPos (draftLen + 1) tpb
    let win := winBlock curPos accepted tpb
    1 ≤ keep ∧
    keep ≤ total ∧
    win < keep ∧
    keep + (total - keep) = total := by
  dsimp [keepBlocks, winBlock]
  have hKeepPos : 1 ≤ (curPos + accepted + tpb - 1) / tpb := by
    apply Nat.div_pos
    · omega
    · exact htpb
  have hKeepLe : (curPos + accepted + tpb - 1) / tpb ≤
                 (curPos + (draftLen + 1) + tpb - 1) / tpb := by
    apply Nat.div_le_div_right
    omega
  have hWinEq : (curPos + accepted + tpb - 1) / tpb =
                (curPos + accepted - 1) / tpb + 1 := by
    have hAdd : curPos + accepted + tpb - 1 = (curPos + accepted - 1) + tpb := by omega
    rw [hAdd, Nat.add_div_right _ htpb]
  refine ⟨hKeepPos, hKeepLe, ?_, ?_⟩
  · omega
  · omega

/-! ### Theorem 179: OCP MXFP4 Fail-Closed E8M0 Sentinel & E2M1 Magnitude Symmetry -/

def e8m0ActiveFlag (e : Nat) : Nat :=
  if e % 256 = 255 then 0 else 1

def e2m1MagX2 (nib : Nat) : Nat :=
  match nib % 8 with
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | 3 => 3
  | 4 => 4
  | 5 => 6
  | 6 => 8
  | _ => 12

theorem mxfp4_e8m0_fail_closed_and_sym
    (e nib : Nat)
    (hValid : e < 255) :
    e8m0ActiveFlag 255 = 0 ∧
    e8m0ActiveFlag e = 1 ∧
    e2m1MagX2 (nib % 16) = e2m1MagX2 ((nib + 8) % 16) ∧
    e2m1MagX2 nib ≤ 12 := by
  unfold e8m0ActiveFlag e2m1MagX2
  have hMod : e % 256 = e := Nat.mod_eq_of_lt (by omega)
  have hSym : (nib % 16) % 8 = ((nib + 8) % 16) % 8 := by omega
  refine ⟨by decide, by rw [hMod]; split <;> omega, by rw [hSym], ?_⟩
  have hBound : nib % 8 < 8 := Nat.mod_lt nib (by decide)
  cases h : nib % 8 with
  | zero => simp
  | succ n =>
    cases n with
    | zero => simp
    | succ n =>
      cases n with
      | zero => simp
      | succ n =>
        cases n with
        | zero => simp
        | succ n =>
          cases n with
          | zero => simp
          | succ n =>
            cases n with
            | zero => simp
            | succ n =>
              cases n with
              | zero => simp
              | succ _ => simp

/-! ### Theorem 180: Adaptive fan-out Worker Bounds & Disjoint Flat Draft-Buffer Strides -/

def adaptiveWorkers (n minPar maxW : Nat) : Nat :=
  if n ≤ 1 then 1
  else if maxW ≤ 1 then 1
  else if n < minPar then 1
  else Nat.min n maxW

theorem fanout_adaptive_workers_and_disjoint_stride
    (n minPar maxW i j stride : Nat)
    (hLt : i < j) :
    1 ≤ adaptiveWorkers n minPar maxW ∧
    (maxW ≥ 1 → adaptiveWorkers n minPar maxW ≤ maxW) ∧
    (n < minPar → adaptiveWorkers n minPar maxW = 1) ∧
    (i + 1) * stride ≤ j * stride := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · unfold adaptiveWorkers
    split
    · omega
    · split
      · omega
      · split
        · omega
        · exact Nat.le_min.2 ⟨by omega, by omega⟩
  · intro hMax
    unfold adaptiveWorkers
    split
    · omega
    · split
      · omega
      · split
        · omega
        · exact Nat.min_le_right n maxW
  · intro hSmall
    unfold adaptiveWorkers
    split
    · rfl
    · split
      · rfl
      · simp
  · exact Nat.mul_le_mul_right stride hLt

/-! ### Theorem 181: RWLock Shared-Reader / Exclusive-Writer Safety (`lineage_pool.c`) -/

structure RWLockState where
  readers : Nat
  writer  : Nat
  deriving Repr, DecidableEq

def rwInv (s : RWLockState) : Prop :=
  (s.writer = 0 ∨ s.readers = 0) ∧ s.writer ≤ 1

def rwRdLock (s : RWLockState) : RWLockState :=
  { s with readers := s.readers + 1 }

def rwRdUnlock (s : RWLockState) : RWLockState :=
  { s with readers := s.readers - 1 }

def rwWrLock (s : RWLockState) : RWLockState :=
  { s with writer := 1 }

def rwWrUnlock (s : RWLockState) : RWLockState :=
  { s with writer := 0 }

theorem rwlock_shared_reader_writer_exclusivity
    (s : RWLockState)
    (hInv : rwInv s) :
    (s.writer = 0 → rwInv (rwRdLock s) ∧ (rwRdLock (rwRdLock s)).readers = s.readers + 2) ∧
    (s.readers > 0 → rwInv (rwRdUnlock s)) ∧
    (s.writer = 0 ∧ s.readers = 0 → rwInv (rwWrLock s) ∧ (rwWrLock s).readers = 0) ∧
    (s.writer = 1 → rwInv (rwWrUnlock s) ∧ (rwWrUnlock s).writer = 0) := by
  dsimp only [rwInv, rwRdLock, rwRdUnlock, rwWrLock, rwWrUnlock] at *
  refine ⟨?_, ?_, ?_, ?_⟩ <;> omega

end Kontinuum.FanoutConcurrentPrepAndArenaSpecSafety

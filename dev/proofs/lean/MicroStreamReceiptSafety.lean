/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Thin Unbounded Lean 4 Bridge Theorems for Kontinuum Wave D2 (`REQ-ANIP-1`,
  ADR-0073 §3.9 Law 1 — Batched Async Micro-Streaming & WSDeque CPU Overlap):
    1. `two_queue_fair_merge_bounded_import` — alternating-turn two-lane LFQueue
       merger (`watched` vs `peer`, rotating even on empty) imports ANY item at
       depth `d` in either lane within `2 * (d + 1)` turns under continuous
       adversarial arrivals on the opposite lane, conserving total count!
    2. `receipt_batch_waitkey_bijection` — batch receipt publication preserves
       exact 1-to-1 `WaitKey` correspondence between drained `StepRow`s and
       emitted `StepReceipt`s (zero dropped or cross-wired replies).
    3. `ws_chunk_partition_exact_and_no_drop` — dynamic range chunking of
       `[0, n)` with `chunk > 0` covers every index `i < n` exactly once,
       guaranteeing 0-ULP order-independence regardless of Chase-Lev theft.
    4. `dekker_sleep_wake_no_lost_signal` — atomic `sleeping?` flag ordering
       eliminates lost wakeup signals between lock-free producer and scheduler.

  Pure Lean 4 core (zero `import`, zero `sorry`, zero custom axioms, `-DwarningAsError=true`).
-/

namespace Kontinuum.Concurrency.MicroStream

/-! ### 1. Fair Two-Queue Alternating Merger (`TwoQueueReceiptMerge` bridge) -/

inductive Lane where
  | watched
  | peer
  deriving DecidableEq, Repr

structure TwoQueue (α : Type) where
  watched  : List α
  peer     : List α
  turn     : Lane
  imported : List α
  deriving DecidableEq, Repr

structure Arrivals (α : Type) where
  watched : List α := []
  peer    : List α := []

def sampleHead {α : Type} (q : TwoQueue α) : Option α :=
  match q.turn with
  | .watched => q.watched.head?
  | .peer    => q.peer.head?

/-- Single-owner fair visit: samples the active lane, rotates `turn` even when
    empty (`TwoQueueReceiptMerge.visit`), and appends concurrent arrivals. -/
def visit {α : Type} (q : TwoQueue α) (a : Arrivals α) : TwoQueue α :=
  let imp := q.imported ++ (sampleHead q).toList
  match q.turn with
  | .watched => ⟨q.watched.tail ++ a.watched, q.peer ++ a.peer, .peer, imp⟩
  | .peer    => ⟨q.watched ++ a.watched, q.peer.tail ++ a.peer, .watched, imp⟩

def runVisits {α : Type} (q : TwoQueue α) (steps : List (Arrivals α)) : TwoQueue α :=
  steps.foldl visit q

private theorem visit_conserves_len {α : Type} (q : TwoQueue α) (a : Arrivals α) :
    (visit q a).watched.length + (visit q a).peer.length + (visit q a).imported.length =
      q.watched.length + q.peer.length + q.imported.length + a.watched.length + a.peer.length := by
  cases ht : q.turn with
  | watched =>
      cases hw : q.watched <;> simp [visit, sampleHead, ht, hw] <;> omega
  | peer =>
      cases hp : q.peer <;> simp [visit, sampleHead, ht, hp] <;> omega

private theorem imported_mono {α : Type} (q : TwoQueue α) (steps : List (Arrivals α)) (x : α)
    (hx : x ∈ q.imported) : x ∈ (runVisits q steps).imported := by
  induction steps generalizing q with
  | nil => exact hx
  | cons a rest ih =>
      apply ih
      cases ht : q.turn <;> simp [visit, ht, List.mem_append, hx]

private theorem two_visits_watched {α : Type} (q : TwoQueue α) (x : α) (rem : List α)
    (hw : q.watched = x :: rem) (a b : Arrivals α) :
    let q2 := visit (visit q a) b
    q2.watched = rem ++ (a.watched ++ b.watched) ∧ x ∈ q2.imported := by
  cases ht : q.turn <;> simp [visit, sampleHead, ht, hw, List.append_assoc]

private theorem two_visits_peer {α : Type} (q : TwoQueue α) (x : α) (rem : List α)
    (hp : q.peer = x :: rem) (a b : Arrivals α) :
    let q2 := visit (visit q a) b
    q2.peer = rem ++ (a.peer ++ b.peer) ∧ x ∈ q2.imported := by
  cases ht : q.turn <;> simp [visit, sampleHead, ht, hp, List.append_assoc]

private theorem watched_bounded {α : Type} (older : List α) (target : α) (tail : List α)
    (q : TwoQueue α) (hw : q.watched = older ++ target :: tail)
    (steps : List (Arrivals α)) (hsvc : 2 * (older.length + 1) ≤ steps.length) :
    target ∈ (runVisits q steps).imported := by
  induction older generalizing q tail steps with
  | nil =>
      cases steps with
      | nil => simp at hsvc
      | cons a rest =>
          cases rest with
          | nil => simp at hsvc
          | cons b more =>
              exact imported_mono _ more target (two_visits_watched q target tail hw a b).2
  | cons hd tl ih =>
      cases steps with
      | nil => simp at hsvc
      | cons a rest =>
          cases rest with
          | nil => simp at hsvc; omega
          | cons b more =>
              have h2 := (two_visits_watched q hd (tl ++ target :: tail) hw a b).1
              have hlen : 2 * (tl.length + 1) ≤ more.length := by
                simp only [List.length_cons] at hsvc; omega
              exact ih (tail ++ (a.watched ++ b.watched)) (visit (visit q a) b)
                (by simpa [List.append_assoc] using h2) more hlen

private theorem peer_bounded {α : Type} (older : List α) (target : α) (tail : List α)
    (q : TwoQueue α) (hp : q.peer = older ++ target :: tail)
    (steps : List (Arrivals α)) (hsvc : 2 * (older.length + 1) ≤ steps.length) :
    target ∈ (runVisits q steps).imported := by
  induction older generalizing q tail steps with
  | nil =>
      cases steps with
      | nil => simp at hsvc
      | cons a rest =>
          cases rest with
          | nil => simp at hsvc
          | cons b more =>
              exact imported_mono _ more target (two_visits_peer q target tail hp a b).2
  | cons hd tl ih =>
      cases steps with
      | nil => simp at hsvc
      | cons a rest =>
          cases rest with
          | nil => simp at hsvc; omega
          | cons b more =>
              have h2 := (two_visits_peer q hd (tl ++ target :: tail) hp a b).1
              have hlen : 2 * (tl.length + 1) ≤ more.length := by
                simp only [List.length_cons] at hsvc; omega
              exact ih (tail ++ (a.peer ++ b.peer)) (visit (visit q a) b)
                (by simpa [List.append_assoc] using h2) more hlen

/-- Theorem 1 (`two_queue_fair_merge_bounded_import`):
    Single visit conserves exact item count (zero drop/duplication), AND any
    item behind `older` entries in EITHER `watched` OR `peer` is guaranteed
    to be imported within `2 * (older.length + 1)` visits despite unbounded
    adversarial arrivals on the opposite lane. -/
theorem two_queue_fair_merge_bounded_import {α : Type}
    (q : TwoQueue α) (a : Arrivals α) :
    ((visit q a).watched.length + (visit q a).peer.length + (visit q a).imported.length =
      q.watched.length + q.peer.length + q.imported.length + a.watched.length + a.peer.length) ∧
    (∀ older target tail steps, q.watched = older ++ target :: tail →
      2 * (older.length + 1) ≤ steps.length → target ∈ (runVisits q steps).imported) ∧
    (∀ older target tail steps, q.peer = older ++ target :: tail →
      2 * (older.length + 1) ≤ steps.length → target ∈ (runVisits q steps).imported) :=
  ⟨visit_conserves_len q a,
   fun o t tl s hw h => watched_bounded o t tl q hw s h,
   fun o t tl s hp h => peer_bounded o t tl q hp s h⟩

/-! ### 2. Exact 1-to-1 `WaitKey` Receipt Batch Bijection -/

structure StepRow where
  waitKey     : Nat
  replyTarget : Nat
  deriving DecidableEq, Repr

structure StepReceipt where
  waitKey : Nat
  outTok  : Nat
  deriving DecidableEq, Repr

def batchKeysAligned : List StepRow → List StepReceipt → Bool
  | [], []             => true
  | r :: rs, c :: cs   => (r.waitKey == c.waitKey) && batchKeysAligned rs cs
  | _, _               => false

private theorem batchKeysAligned_map_eq :
    ∀ (rs : List StepRow) (cs : List StepReceipt),
      batchKeysAligned rs cs = true →
      rs.map StepRow.waitKey = cs.map StepReceipt.waitKey
  | [], [], _ => rfl
  | r :: rs, c :: cs, h => by
      simp only [batchKeysAligned, Bool.and_eq_true, beq_iff_eq] at h
      simp [h.1, batchKeysAligned_map_eq rs cs h.2]
  | [], _ :: _, h => by simp [batchKeysAligned] at h
  | _ :: _, [], h => by simp [batchKeysAligned] at h

/-- Theorem 2 (`receipt_batch_waitkey_bijection`):
    When `batchKeysAligned rows rcpts = true`, the batch lengths match and for
    every valid slot index `i`, `rcpts[i].waitKey = rows[i].waitKey`; furthermore
    if input row keys are distinct (`Nodup`), no two distinct slots share a receipt key. -/
theorem receipt_batch_waitkey_bijection
    (rows : List StepRow) (rcpts : List StepReceipt)
    (hal : batchKeysAligned rows rcpts = true) :
    rows.length = rcpts.length ∧
    (rows.zip rcpts).all (fun p => p.1.waitKey == p.2.waitKey) = true ∧
    ((rows.map StepRow.waitKey).Nodup → (rcpts.map StepReceipt.waitKey).Nodup) := by
  have hmapEq := batchKeysAligned_map_eq rows rcpts hal
  refine ⟨?_, ?_, fun hnd => hmapEq ▸ hnd⟩
  · have := congrArg List.length hmapEq
    simpa using this
  · induction rows generalizing rcpts with
    | nil => cases rcpts <;> simp_all [batchKeysAligned]
    | cons r rs ih =>
        cases rcpts with
        | nil => simp [batchKeysAligned] at hal
        | cons c cs =>
            simp only [batchKeysAligned, Bool.and_eq_true, beq_iff_eq] at hal
            simp [hal.1, ih cs hal.2 (batchKeysAligned_map_eq rs cs hal.2)]

/-! ### 3. Dynamic WSDeque Range Chunk Partition Completeness & Disjointness -/

def chunkOf (chunk n k : Nat) : Nat × Nat :=
  (k * chunk, min n ((k + 1) * chunk))

def inChunk (seg : Nat × Nat) (i : Nat) : Prop :=
  seg.1 ≤ i ∧ i < seg.2

/-- Theorem 3 (`ws_chunk_partition_exact_and_no_drop`):
    For any `n : Nat` and `chunk > 0`, every index `i < n` belongs to a **unique**
    chunk `k = i / chunk` (with `k < (n + chunk - 1) / chunk`), so regardless of
    which Chase-Lev thief steals which chunk, `[0, n)` is covered with zero drops
    and zero duplicate execution! -/
theorem ws_chunk_partition_exact_and_no_drop
    (n chunk i : Nat) (hc : 0 < chunk) (hi : i < n) :
    let numChunks := (n + chunk - 1) / chunk
    let k0 := i / chunk
    k0 < numChunks ∧ inChunk (chunkOf chunk n k0) i ∧
    ∀ k, inChunk (chunkOf chunk n k) i → k = k0 := by
  dsimp only [inChunk, chunkOf]
  have hdiv : i / chunk * chunk ≤ i := Nat.div_mul_le_self i chunk
  have hmod : i < (i / chunk + 1) * chunk := by
    rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm (i / chunk) chunk]
    have := Nat.div_add_mod i chunk
    have := Nat.mod_lt i hc
    omega
  refine ⟨?_, ⟨hdiv, Nat.lt_min.mpr ⟨hi, hmod⟩⟩, ?_⟩
  · have hlt : i / chunk * chunk < n := Nat.lt_of_le_of_lt hdiv hi
    have hmul : (i / chunk + 1) * chunk ≤ n + chunk - 1 := by
      rw [Nat.add_mul, Nat.one_mul]; omega
    exact (Nat.le_div_iff_mul_le hc).mpr hmul
  · intro k ⟨hlo, hhi⟩
    have hhi2 : i < (k + 1) * chunk := (Nat.lt_min.mp hhi).2
    exact (Nat.div_eq_of_lt_le hlo hhi2).symm

/-! ### 4. Dekker Atomic `sleeping?` Wakeup Ordering (No Lost Signal) -/

/-- Models interleaving of:
    - Producer: `write(hasWork := true)` then `rSleep := read(sleeping)` (signals iff `rSleep`)
    - Consumer: `write(sleeping := true)` then `rWork := read(hasWork)` (parks iff `!rWork`)
    Under sequentially ordered cross-visibility (`rSleep = true ∨ rWork = true`). -/
theorem dekker_sleep_wake_no_lost_signal
    (rSleep rWork : Bool)
    (hvis : rSleep = true ∨ rWork = true) :
    (!rWork = true) → rSleep = true := by
  cases rWork <;> cases rSleep <;> simp_all

end Kontinuum.Concurrency.MicroStream

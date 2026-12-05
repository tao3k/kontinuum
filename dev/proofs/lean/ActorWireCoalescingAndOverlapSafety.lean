/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Lean 4 Safety Theorems for Kontinuum Zero-Lock Coalescing Binary
  Actor Wire, Dekker-Guarded Admission/Egress Wakeup, Async COW Tier-3 NVMe
  Persist Overlap, and Wait-Free COW Topic-Directory Snapshots:
    1. `tx_coalescing_roundtrip_fifo` & `tx_coalescing_split_homomorphism` —
       Greedy TX burst coalescing (`coalesce-wire-payloads` in
       `server/actor-protocol/ensemble-host.ss`) is a strict FIFO bijection:
       splitting a frame stream across arbitrary batch boundaries yields the
       exact same wire byte stream and decodes identically (`0` dropped,
       reordered, or merged frames).
    2. `dekker_wake_no_lost_wakeup` — Sequentially-consistent Dekker protocol
       shared by `kont-wire-tx`, `kont-post-egress`, `%ev-stream`, and
       `scheduler-loop!` ingress forbids the lost-wakeup state across all
       valid SC total orders (`¬ (consParked ∧ ¬ prodSignaled)`).
    3. `async_cow_persist_conserves_slabs_and_no_uaf` — Forking an immutable
       COW prefix snapshot onto Lane B (`kv-disk-persist-prefix-async!`)
       maintains `totalRef = gpuRef + laneBRef + readyQueue` across arbitrary
       event traces, forbids premature free (`laneBRef > 0 → totalRef ≥ 1`)
       even when the GPU request finishes first, and guarantees exact zero-leak
       reclamation (`totalRef = 0`) once GPU, Lane B, and single-owner
       scheduler drain finish.
    4. `cow_topic_snapshot_linearizable_no_miss` — Immutable COW snapshots in
       `runtime/concurrency/topic-directory.ss` satisfy exact membership
       equivalence (`n ∈ snap ↔ counts n > 0`) under arbitrary `subscribe` and
       `unsubscribe` sequences, guaranteeing wait-free `topic-directory-targets`
       readers never miss a subscribed node on `fact-retract`.

  Pure Lean 4 core (zero `import`, zero `sorry`, zero custom axioms, `-DwarningAsError=true`).
-/

namespace Kontinuum.Actor.WireCoalescingAndOverlap

/-! ### 1. TX Frame Coalescing Bijection & Split Homomorphism (`T_ipc`) -/

def encodeFrame (p : List Nat) : List Nat :=
  p.length :: p

def coalesceBatch (ps : List (List Nat)) : List Nat :=
  (ps.map encodeFrame).flatten

def splitAtExact : Nat → List Nat → Option (List Nat × List Nat)
  | 0, xs => some ([], xs)
  | _ + 1, [] => none
  | k + 1, x :: xs =>
      match splitAtExact k xs with
      | none => none
      | some (hd, tl) => some (x :: hd, tl)

private theorem splitAtExact_append (p rest : List Nat) :
    splitAtExact p.length (p ++ rest) = some (p, rest) := by
  induction p with
  | nil => rfl
  | cons x xs ih =>
      simp [splitAtExact, ih]

def decodeStreamFuel : Nat → List Nat → Option (List (List Nat))
  | _, [] => some []
  | 0, _ :: _ => none
  | fuel + 1, len :: rest =>
      match splitAtExact len rest with
      | none => none
      | some (payload, tail) =>
          match decodeStreamFuel fuel tail with
          | none => none
          | some more => some (payload :: more)

def decodeStream (buf : List Nat) : Option (List (List Nat)) :=
  decodeStreamFuel buf.length buf

private theorem decodeStreamFuel_coalesce (ps : List (List Nat)) (fuel : Nat)
    (hfuel : ps.length ≤ fuel) :
    decodeStreamFuel fuel (coalesceBatch ps) = some ps := by
  induction ps generalizing fuel with
  | nil =>
      cases fuel <;> rfl
  | cons p rest ih =>
      cases fuel with
      | zero =>
          simp only [List.length_cons] at hfuel
          omega
      | succ f =>
          have hf : rest.length ≤ f := by
            simp only [List.length_cons] at hfuel
            omega
          have hcb : coalesceBatch (p :: rest) = p.length :: (p ++ coalesceBatch rest) := rfl
          rw [hcb]
          simp only [decodeStreamFuel, splitAtExact_append, ih f hf]

private theorem length_le_coalesce (ps : List (List Nat)) :
    ps.length ≤ (coalesceBatch ps).length := by
  induction ps with
  | nil => simp [coalesceBatch]
  | cons p rest ih =>
      have hcb : coalesceBatch (p :: rest) = p.length :: (p ++ coalesceBatch rest) := rfl
      rw [hcb]
      simp only [List.length_cons, List.length_append]
      omega

/-- Theorem 1a: Decoding any coalesced TX batch recovers the exact FIFO payload list. -/
theorem tx_coalescing_roundtrip_fifo (ps : List (List Nat)) :
    decodeStream (coalesceBatch ps) = some ps :=
  decodeStreamFuel_coalesce ps (coalesceBatch ps).length (length_le_coalesce ps)

/-- Theorem 1b: Arbitrary greedy burst batch splits produce the exact same wire bytes. -/
theorem tx_coalescing_split_homomorphism (a b : List (List Nat)) :
    coalesceBatch (a ++ b) = coalesceBatch a ++ coalesceBatch b := by
  simp [coalesceBatch, List.map_append, List.flatten_append]

/-! ### 2. Sequentially-Consistent Dekker Wakeup Liveness (`T_sync`) -/

/-- Timestamps in a sequentially-consistent total order over the 4 atomic events:
    - Producer: `tEnq` (`lf-queue-enqueue!`) then `tReadSleep` (SC load `sleep-b`)
    - Consumer: `tSetSleep` (SC store `sleep-b := 1`) then `tCheckEmpty` (SC check `q`) -/
structure DekkerTrace where
  tEnq        : Nat
  tReadSleep  : Nat
  tSetSleep   : Nat
  tCheckEmpty : Nat
  prod_po     : tEnq < tReadSleep
  cons_po     : tSetSleep < tCheckEmpty
  distinct_ec : tEnq ≠ tCheckEmpty
  distinct_sr : tSetSleep ≠ tReadSleep

/-- Producer signals condvar iff it reads `sleep-b = 1` (i.e. `tSetSleep < tReadSleep`). -/
def DekkerTrace.prodSignaled (tr : DekkerTrace) : Prop :=
  tr.tSetSleep < tr.tReadSleep

/-- Consumer parks on condvar iff it checks the queue BEFORE producer enqueued. -/
def DekkerTrace.consParked (tr : DekkerTrace) : Prop :=
  tr.tCheckEmpty < tr.tEnq

/-- Theorem 2: Under SC program order, a producer enqueue and consumer park can
    NEVER miss a wakeup (`consParked → prodSignaled`). -/
theorem dekker_wake_no_lost_wakeup (tr : DekkerTrace) :
    ¬ (tr.consParked ∧ ¬ tr.prodSignaled) := by
  intro ⟨hpark, hnosig⟩
  have h1 : tr.tSetSleep < tr.tCheckEmpty := tr.cons_po
  have h2 : tr.tCheckEmpty < tr.tEnq := hpark
  have h3 : tr.tEnq < tr.tReadSleep := tr.prod_po
  have hsig : tr.tSetSleep < tr.tReadSleep := by omega
  exact hnosig hsig

/-! ### 3. Async COW Tier-3 NVMe Persist Slab Conservation & No-UAF (`T_bubble`) -/

structure CowPersistState where
  gpuRef     : Nat
  laneBRef   : Nat
  readyQueue : Nat
  totalRef   : Nat
  persisted  : Bool
  deriving DecidableEq, Repr

def CowPersistState.wf (s : CowPersistState) : Prop :=
  s.totalRef = s.gpuRef + s.laneBRef + s.readyQueue

inductive CowPersistStep where
  | forkAsync       -- scheduler thread forks COW snapshot onto Lane B (`gpuRef ≥ 1`)
  | gpuFinish       -- GPU request completes / cancels while Lane B may still run
  | laneBComplete (ok : Bool) -- Lane B finishes SHA-256 + write (or unwind) -> pushes `readyQueue`
  | schedDrainReady -- scheduler thread pops `readyQueue` and calls `kont_seq_release_all`
  deriving DecidableEq, Repr

def stepCowPersist (s : CowPersistState) : CowPersistStep → CowPersistState
  | .forkAsync =>
      if s.gpuRef > 0 then
        { s with laneBRef := s.laneBRef + 1, totalRef := s.totalRef + 1 }
      else s
  | .gpuFinish =>
      if s.gpuRef > 0 then
        { s with gpuRef := s.gpuRef - 1, totalRef := s.totalRef - 1 }
      else s
  | .laneBComplete ok =>
      if s.laneBRef > 0 then
        { s with
          laneBRef   := s.laneBRef - 1
          readyQueue := s.readyQueue + 1
          persisted  := ok || s.persisted }
      else s
  | .schedDrainReady =>
      if s.readyQueue > 0 then
        { s with readyQueue := s.readyQueue - 1, totalRef := s.totalRef - 1 }
      else s

def runCowPersist (s : CowPersistState) (ops : List CowPersistStep) : CowPersistState :=
  ops.foldl stepCowPersist s

private theorem stepCowPersist_wf (s : CowPersistState) (op : CowPersistStep) (h : s.wf) :
    (stepCowPersist s op).wf := by
  unfold CowPersistState.wf at h ⊢
  cases op with
  | forkAsync =>
      simp only [stepCowPersist]
      split <;> (try dsimp only) <;> omega
  | gpuFinish =>
      simp only [stepCowPersist]
      split <;> (try dsimp only) <;> omega
  | laneBComplete ok =>
      simp only [stepCowPersist]
      split <;> (try dsimp only) <;> omega
  | schedDrainReady =>
      simp only [stepCowPersist]
      split <;> (try dsimp only) <;> omega

/-- Theorem 3: Across arbitrary concurrent interleavings of GPU finish, Lane-B
    completion/unwind, and single-owner scheduler drain:
    (a) `totalRef = gpuRef + laneBRef + readyQueue` is strictly conserved;
    (b) while Lane B holds a snapshot (`laneBRef > 0`), `totalRef ≥ 1` (no UAF);
    (c) once GPU, Lane B, and `readyQueue` drain to `0`, `totalRef = 0` (zero leaks). -/
theorem async_cow_persist_conserves_slabs_and_no_uaf
    (s0 : CowPersistState) (ops : List CowPersistStep) (h0 : s0.wf) :
    let sf := runCowPersist s0 ops
    sf.wf ∧
    (sf.laneBRef > 0 → sf.totalRef ≥ 1) ∧
    (sf.gpuRef = 0 → sf.laneBRef = 0 → sf.readyQueue = 0 → sf.totalRef = 0) := by
  have hwf : (runCowPersist s0 ops).wf := by
    induction ops generalizing s0 with
    | nil => exact h0
    | cons op rest ih =>
        exact ih (stepCowPersist s0 op) (stepCowPersist_wf s0 op h0)
  dsimp only
  refine ⟨hwf, ?_, ?_⟩
  · intro hlb
    unfold CowPersistState.wf at hwf
    omega
  · intro hg hl hr
    unfold CowPersistState.wf at hwf
    omega

/-! ### 4. Wait-Free COW Topic-Directory Snapshot Linearizability (`REQ-ANIP-4`) -/

structure TopicBucketModel where
  counts : Nat → Nat
  snap   : List Nat

def TopicBucketModel.matches (b : TopicBucketModel) : Prop :=
  ∀ n : Nat, n ∈ b.snap ↔ b.counts n > 0

def emptyTopicBucket : TopicBucketModel :=
  { counts := fun _ => 0, snap := [] }

def bucketSubscribe (b : TopicBucketModel) (node : Nat) (delta : Nat) : TopicBucketModel :=
  if delta = 0 then b
  else
    let prev := b.counts node
    let counts' := fun n => if n = node then prev + delta else b.counts n
    let snap' := if prev = 0 then node :: b.snap else b.snap
    { counts := counts', snap := snap' }

def bucketUnsubscribe (b : TopicBucketModel) (node : Nat) (delta : Nat) : TopicBucketModel :=
  let prev := b.counts node
  let nxt := prev - delta
  let counts' := fun n => if n = node then nxt else b.counts n
  let snap' := if nxt > 0 then b.snap else b.snap.filter (· != node)
  { counts := counts', snap := snap' }

inductive BucketOp where
  | sub (node delta : Nat)
  | unsub (node delta : Nat)
  deriving DecidableEq, Repr

def runBucketOps (b : TopicBucketModel) (ops : List BucketOp) : TopicBucketModel :=
  ops.foldl (fun cur op => match op with
    | .sub n d => bucketSubscribe cur n d
    | .unsub n d => bucketUnsubscribe cur n d) b

private theorem bucketSubscribe_matches (b : TopicBucketModel) (node delta : Nat)
    (hm : b.matches) : (bucketSubscribe b node delta).matches := by
  intro n
  unfold bucketSubscribe
  split
  · exact hm n
  · rename_i hne0
    dsimp only
    by_cases hprev : b.counts node = 0
    · simp only [hprev, ↓reduceIte, List.mem_cons]
      by_cases heq : n = node
      · subst heq
        simp only [↓reduceIte, true_or, true_iff]
        omega
      · simp only [heq, ↓reduceIte, false_or]
        exact hm n
    · simp only [hprev, ↓reduceIte]
      by_cases heq : n = node
      · subst heq
        simp only [↓reduceIte]
        have hpos : b.counts n > 0 := by omega
        exact ⟨fun _ => by omega, fun _ => (hm n).mpr hpos⟩
      · simp only [heq, ↓reduceIte]
        exact hm n

private theorem bucketUnsubscribe_matches (b : TopicBucketModel) (node delta : Nat)
    (hm : b.matches) : (bucketUnsubscribe b node delta).matches := by
  intro n
  unfold bucketUnsubscribe
  dsimp only
  by_cases hnxt : b.counts node - delta > 0
  · simp only [hnxt, ↓reduceIte]
    by_cases heq : n = node
    · subst heq
      simp only [↓reduceIte]
      have hpos : b.counts n > 0 := by omega
      exact ⟨fun _ => hnxt, fun _ => (hm n).mpr hpos⟩
    · simp only [heq, ↓reduceIte]
      exact hm n
  · simp only [hnxt, ↓reduceIte, List.mem_filter, bne_iff_ne]
    by_cases heq : n = node
    · subst heq
      simp only [↓reduceIte, ne_eq, not_true_eq_false, and_false, false_iff]
      omega
    · simp only [heq, ↓reduceIte, ne_eq, not_false_eq_true, and_true]
      exact hm n

/-- Theorem 4: Arbitrary subscribe/unsubscribe traces keep the wait-free COW
    snapshot exact (`n ∈ snap ↔ counts n > 0`), and any completed `subscribe`
    with `delta > 0` is immediately visible to wait-free readers (zero missed
    `fact-retract` deliveries without acquiring `bk.mu`). -/
theorem cow_topic_snapshot_linearizable_no_miss
    (ops : List BucketOp) (node delta : Nat) (hd : delta > 0) :
    let b := runBucketOps emptyTopicBucket ops
    let b' := bucketSubscribe b node delta
    b.matches ∧ b'.matches ∧ node ∈ b'.snap := by
  have hempty : emptyTopicBucket.matches := by
    intro n
    simp [emptyTopicBucket]
  have hb : (runBucketOps emptyTopicBucket ops).matches := by
    have gen : ∀ (init : TopicBucketModel) (os : List BucketOp),
        init.matches → (runBucketOps init os).matches := by
      intro init os hinit
      induction os generalizing init with
      | nil => exact hinit
      | cons op rest ih =>
          cases op with
          | sub n d => exact ih _ (bucketSubscribe_matches init n d hinit)
          | unsub n d => exact ih _ (bucketUnsubscribe_matches init n d hinit)
    exact gen emptyTopicBucket ops hempty
  have hb' : (bucketSubscribe (runBucketOps emptyTopicBucket ops) node delta).matches :=
    bucketSubscribe_matches _ node delta hb
  refine ⟨hb, hb', ?_⟩
  apply (hb' node).mpr
  unfold bucketSubscribe
  have hne : delta ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  omega

#print axioms tx_coalescing_roundtrip_fifo
#print axioms tx_coalescing_split_homomorphism
#print axioms dekker_wake_no_lost_wakeup
#print axioms async_cow_persist_conserves_slabs_and_no_uaf
#print axioms cow_topic_snapshot_linearizable_no_miss

end Kontinuum.Actor.WireCoalescingAndOverlap

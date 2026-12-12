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

/-! ## 5. Bit-31 Zero-Serde Raw Binary KV-Slab Framing Disjointness & Round-Trip -/

def wireRawFlag : Nat := 2 ^ 31

structure TaggedFrame where
  isRaw   : Bool
  payload : List Nat
  deriving DecidableEq, Repr

def encodeTaggedHeader (f : TaggedFrame) : Nat :=
  if f.isRaw then wireRawFlag + f.payload.length else f.payload.length

def coalesceTaggedBatch : List TaggedFrame → List Nat
  | [] => []
  | f :: rest => encodeTaggedHeader f :: (f.payload ++ coalesceTaggedBatch rest)

def parseTaggedStream : Nat → List Nat → Option (List TaggedFrame)
  | 0, [] => some []
  | 0, _ :: _ => none
  | _ + 1, [] => some []
  | fuel + 1, hdr :: rest =>
      let isRaw := decide (hdr ≥ wireRawFlag)
      let len := if isRaw then hdr - wireRawFlag else hdr
      if len ≤ rest.length then
        match parseTaggedStream fuel (rest.drop len) with
        | some tl => some ({ isRaw := isRaw, payload := rest.take len } :: tl)
        | none => none
      else
        none

/-- Theorem 5: Bit-31 (`0x80000000`) strictly separates `:std/actor` envelope
    headers (`len < 2^31`) from zero-serde raw binary KV-slab headers
    (`2^31 + len`), and every mixed coalesced batch round-trips FIFO identically
    (`server/actor-protocol/wire-frame-codec.ss`). -/
theorem tagged_frame_envelope_raw_disjoint_and_roundtrip
    (fs : List TaggedFrame)
    (hbound : ∀ f ∈ fs, f.payload.length < wireRawFlag) :
    (∀ e r, e.isRaw = false → r.isRaw = true → e.payload.length < wireRawFlag →
      encodeTaggedHeader e ≠ encodeTaggedHeader r) ∧
    parseTaggedStream fs.length (coalesceTaggedBatch fs) = some fs := by
  constructor
  · intro e r he hr hlt
    simp only [encodeTaggedHeader, he, hr, ↓reduceIte, Bool.false_eq_true]
    omega
  · induction fs with
    | nil => rfl
    | cons f rest ih =>
        have hf : f.payload.length < wireRawFlag := hbound f (by simp)
        have hrest : ∀ g ∈ rest, g.payload.length < wireRawFlag :=
          fun g hg => hbound g (by simp [hg])
        have hcb : coalesceTaggedBatch (f :: rest) =
            encodeTaggedHeader f :: (f.payload ++ coalesceTaggedBatch rest) := rfl
        rw [hcb]
        simp only [List.length_cons, parseTaggedStream]
        cases hraw : f.isRaw with
        | false =>
            have hhdr : encodeTaggedHeader f = f.payload.length := by
              simp [encodeTaggedHeader, hraw]
            have hflag : decide (f.payload.length ≥ wireRawFlag) = false := by
              simp only [ge_iff_le, decide_eq_false_iff_not]; omega
            have hle : f.payload.length ≤ (f.payload ++ coalesceTaggedBatch rest).length := by
              simp
            simp only [hhdr, hflag, Bool.false_eq_true, ↓reduceIte, hle,
              List.drop_left, List.take_left, ih hrest]
            cases f with
            | mk r p =>
                simp only at hraw
                subst hraw
                rfl
        | true =>
            have hhdr : encodeTaggedHeader f = wireRawFlag + f.payload.length := by
              simp [encodeTaggedHeader, hraw]
            have hflag : decide (wireRawFlag + f.payload.length ≥ wireRawFlag) = true := by
              simp only [ge_iff_le, decide_eq_true_eq]; omega
            have hsub : wireRawFlag + f.payload.length - wireRawFlag = f.payload.length := by
              omega
            have hle : f.payload.length ≤ (f.payload ++ coalesceTaggedBatch rest).length := by
              simp
            simp only [hhdr, hflag, ↓reduceIte, hsub, hle,
              List.drop_left, List.take_left, ih hrest]
            cases f with
            | mk r p =>
                simp only at hraw
                subst hraw
                rfl

/-! ## 6. Symmetric 64 KiB Buffered RX Reader Chunk-Split Equivalence -/

structure RxBufState where
  buf    : List Nat
  chunks : List (List Nat)
  deriving DecidableEq, Repr

def RxBufState.flat (s : RxBufState) : List Nat :=
  s.buf ++ s.chunks.flatten

def rxBufReadExactAux (n : Nat) (buf : List Nat) : List (List Nat) → Option (List Nat × RxBufState)
  | [] =>
      if n ≤ buf.length then
        some (buf.take n, { buf := buf.drop n, chunks := [] })
      else
        none
  | c :: cs =>
      if n ≤ buf.length then
        some (buf.take n, { buf := buf.drop n, chunks := c :: cs })
      else
        rxBufReadExactAux n (buf ++ c) cs

def rxBufReadExact (n : Nat) (s : RxBufState) : Option (List Nat × RxBufState) :=
  rxBufReadExactAux n s.buf s.chunks

/-- Theorem 6: Arbitrary TLS `Reader-read` chunk boundaries buffered through
    `rx-buf-reader` produce the exact same prefix and unconsumed suffix as
    unbuffered exact-byte reads (`n ≤ flat.length → some (take n flat, s')`
    with `s'.flat = drop n flat`, and `n > flat.length → none`). -/
theorem rx_buffered_chunk_split_invariant (n : Nat) (s : RxBufState) :
    (n ≤ s.flat.length →
      ∃ s', rxBufReadExact n s = some (s.flat.take n, s') ∧ s'.flat = s.flat.drop n) ∧
    (n > s.flat.length → rxBufReadExact n s = none) := by
  cases s with
  | mk buf chunks =>
      induction chunks generalizing buf with
      | nil =>
          constructor
          · intro hle
            have hle' : n ≤ buf.length := by simpa [RxBufState.flat] using hle
            refine ⟨{ buf := buf.drop n, chunks := [] }, ?_, ?_⟩
            · simp [rxBufReadExact, rxBufReadExactAux, hle', RxBufState.flat]
            · simp [RxBufState.flat]
          · intro hgt
            have hgt' : ¬ (n ≤ buf.length) := by
              simp only [RxBufState.flat, List.flatten_nil, List.append_nil] at hgt; omega
            simp [rxBufReadExact, rxBufReadExactAux, hgt']
      | cons c cs ih =>
          by_cases hfit : n ≤ buf.length
          · constructor
            · intro _
              refine ⟨{ buf := buf.drop n, chunks := c :: cs }, ?_, ?_⟩
              · simp [rxBufReadExact, rxBufReadExactAux, hfit, RxBufState.flat,
                      List.take_append_of_le_length hfit]
              · simp [RxBufState.flat, List.drop_append_of_le_length hfit]
            · intro hgt
              simp only [RxBufState.flat, List.length_append] at hgt
              omega
          · have hflat : ({ buf := buf ++ c, chunks := cs } : RxBufState).flat =
                ({ buf := buf, chunks := c :: cs } : RxBufState).flat := by
              simp [RxBufState.flat, List.flatten_cons, List.append_assoc]
            have hstep : rxBufReadExact n { buf := buf, chunks := c :: cs } =
                rxBufReadExact n { buf := buf ++ c, chunks := cs } := by
              simp [rxBufReadExact, rxBufReadExactAux, hfit]
            rw [hstep, ← hflat]
            exact ih (buf ++ c)

/-! ## 7. One-Shot Atomic-Claim Async Tier-3 NVMe Hydrate Slab Conservation -/

structure AsyncHydrateState where
  workerDone    : Bool
  produced      : Nat   -- 0 or 1 hydrated `kont_seq_t*` written before completion-post
  claimed       : Bool  -- atomic `claimed-b`: 0 -> 1 one-shot swap
  ownedByAdmit  : Nat   -- transferred to `admit-req!` via `kv-disk-take-prefetched-prefix!`
  freedCount    : Nat   -- released via `c-kont-seq-release-all`
  doubleFrees   : Nat
  deriving DecidableEq, Repr

def initHydrateState : AsyncHydrateState :=
  { workerDone := false, produced := 0, claimed := false,
    ownedByAdmit := 0, freedCount := 0, doubleFrees := 0 }

def AsyncHydrateState.safe (h : AsyncHydrateState) : Prop :=
  h.produced ≤ 1 ∧
  h.doubleFrees = 0 ∧
  (h.workerDone = false → h.claimed = false ∧ h.produced = 0 ∧ h.ownedByAdmit = 0 ∧ h.freedCount = 0) ∧
  (h.claimed = false → h.ownedByAdmit = 0 ∧ h.freedCount = 0) ∧
  (h.workerDone = true ∧ h.claimed = true → h.ownedByAdmit + h.freedCount = h.produced)

inductive HydrateOp where
  | workerFinish (hit : Bool)
  | consumerTake       -- awaits `workerDone`, then CAS `claimed: false -> true`
  | consumerDiscard    -- awaits `workerDone`, then CAS `claimed: false -> true` & releases
  | shutdownDrain      -- identical one-shot CAS + release barrier
  deriving DecidableEq, Repr

def stepHydrate (h : AsyncHydrateState) (op : HydrateOp) : AsyncHydrateState :=
  match op with
  | .workerFinish hit =>
      if h.workerDone then h
      else { h with workerDone := true, produced := if hit then 1 else 0 }
  | .consumerTake =>
      if h.workerDone && !h.claimed then
        { h with claimed := true, ownedByAdmit := h.ownedByAdmit + h.produced }
      else h
  | .consumerDiscard =>
      if h.workerDone && !h.claimed then
        { h with claimed := true, freedCount := h.freedCount + h.produced }
      else h
  | .shutdownDrain =>
      if h.workerDone && !h.claimed then
        { h with claimed := true, freedCount := h.freedCount + h.produced }
      else h

def runHydrateOps (ops : List HydrateOp) : AsyncHydrateState :=
  ops.foldl stepHydrate initHydrateState

private theorem stepHydrate_preserves_safe (h : AsyncHydrateState) (op : HydrateOp)
    (hs : h.safe) : (stepHydrate h op).safe := by
  have hs0 := hs
  rcases hs with ⟨hp, hdf, hnd, hnc, _hdone⟩
  cases op with
  | workerFinish hit =>
      cases hwd : h.workerDone with
      | false =>
          have ⟨hcl, _hp0, ho0, hf0⟩ := hnd hwd
          cases hit <;> simp [stepHydrate, AsyncHydrateState.safe, hwd, hcl, hdf, ho0, hf0]
      | true =>
          simpa [stepHydrate, hwd] using hs0
  | consumerTake =>
      cases hwd : h.workerDone <;> cases hcl : h.claimed
      · simpa [stepHydrate, hwd, hcl] using hs0
      · simpa [stepHydrate, hwd, hcl] using hs0
      · have ⟨ho0, hf0⟩ := hnc hcl
        simp [stepHydrate, AsyncHydrateState.safe, hwd, hcl, hp, hdf, ho0, hf0]
      · simpa [stepHydrate, hwd, hcl] using hs0
  | consumerDiscard =>
      cases hwd : h.workerDone <;> cases hcl : h.claimed
      · simpa [stepHydrate, hwd, hcl] using hs0
      · simpa [stepHydrate, hwd, hcl] using hs0
      · have ⟨ho0, hf0⟩ := hnc hcl
        simp [stepHydrate, AsyncHydrateState.safe, hwd, hcl, hp, hdf, ho0, hf0]
      · simpa [stepHydrate, hwd, hcl] using hs0
  | shutdownDrain =>
      cases hwd : h.workerDone <;> cases hcl : h.claimed
      · simpa [stepHydrate, hwd, hcl] using hs0
      · simpa [stepHydrate, hwd, hcl] using hs0
      · have ⟨ho0, hf0⟩ := hnc hcl
        simp [stepHydrate, AsyncHydrateState.safe, hwd, hcl, hp, hdf, ho0, hf0]
      · simpa [stepHydrate, hwd, hcl] using hs0

/-- Theorem 7: Across every interleaving of Lane-B hydrate completion,
    `admit-req!` take, cancellation discard, and `shutdownDrain`, the one-shot
    atomic `claimed-b` (`0 -> 1`) swap guarantees zero double-frees, at most one
    owner, and exact `ownedByAdmit + freedCount = produced` conservation once
    drained (`server/kv-disk-store.ss`). -/
theorem async_hydrate_oneshot_claim_no_leak_no_double_free
    (ops : List HydrateOp) (hit : Bool) :
    let h1 := runHydrateOps ops
    let h2 := stepHydrate (stepHydrate h1 (.workerFinish hit)) .shutdownDrain
    h1.safe ∧ h2.safe ∧ h2.doubleFrees = 0 ∧
    h2.ownedByAdmit + h2.freedCount = h2.produced := by
  have hinit : initHydrateState.safe := by
    simp [initHydrateState, AsyncHydrateState.safe]
  have hgen : ∀ (st : AsyncHydrateState) (os : List HydrateOp),
      st.safe → (os.foldl stepHydrate st).safe := by
    intro st os hst
    induction os generalizing st with
    | nil => exact hst
    | cons o rest ih => exact ih _ (stepHydrate_preserves_safe st o hst)
  have hs1 : (runHydrateOps ops).safe := hgen initHydrateState ops hinit
  have hs1' := stepHydrate_preserves_safe _ (.workerFinish hit) hs1
  have hs2 := stepHydrate_preserves_safe _ .shutdownDrain hs1'
  refine ⟨hs1, hs2, hs2.2.1, ?_⟩
  apply hs2.2.2.2.2
  cases hwd : (runHydrateOps ops).workerDone <;> cases hcl : (runHydrateOps ops).claimed <;>
    simp [stepHydrate, hwd, hcl]

/-! ## Section 9: Pre-Framed Single-Copy TX & Reusable Scratch Equivalence -/

inductive TxWireItem where
  | envelope (body : List Nat)
  | rawBody  (body : List Nat)
  | preframed (hdr : Nat) (body : List Nat)
  | rawParts (hdrBytes : List Nat) (payload : List Nat)
  deriving DecidableEq, Repr

def canonicalItemBytes : TxWireItem → List Nat
  | .envelope b       => b.length :: b
  | .rawBody b        => (wireRawFlag + b.length) :: b
  | .preframed h b    => h :: b
  | .rawParts hb pl   => (wireRawFlag + (hb.length + pl.length)) :: (hb ++ pl)

def packScratch (items : List TxWireItem) (staleScratch : List Nat) : Nat × List Nat :=
  let packed := (items.map canonicalItemBytes).flatten
  (packed.length, packed ++ staleScratch.drop packed.length)

/-- Theorem 9: Reusing an actor-private `tx-scratch` buffer across arbitrary
    consecutive bursts (including stale trailing bytes) and bypassing copy for a
    single pre-framed Bit-31 raw slab produces the exact `[0..tot)` wire byte
    stream of fresh `coalesce-wire-payloads`, with zero stale-tail bleed. -/
theorem preframed_and_scratch_coalesce_equiv
    (items : List TxWireItem) (stale : List Nat) (hdrBytes payload : List Nat) :
    let (tot, buf) := packScratch items stale
    buf.take tot = (items.map canonicalItemBytes).flatten ∧
    canonicalItemBytes (.preframed (wireRawFlag + (hdrBytes.length + payload.length))
                                   (hdrBytes ++ payload)) =
    canonicalItemBytes (.rawParts hdrBytes payload) := by
  constructor
  · simp
  · simp [canonicalItemBytes]

/-! ## Section 10: Direct Two-Stage Raw-Slab RX Decode Equivalence -/

def encodeRawSlabWire (actor tag payload : List Nat) (sid bidx : Nat) : List Nat :=
  [actor.length, tag.length, sid, bidx] ++ actor ++ tag ++ payload

def directRxSplit (wire : List Nat) (al tl : Nat) :
    List Nat × List Nat × List Nat × List Nat :=
  let fixedHdr := wire.take 4
  let afterHdr := wire.drop 4
  let actor    := afterHdr.take al
  let afterAct := afterHdr.drop al
  let tag      := afterAct.take tl
  let payload  := afterAct.drop tl
  (fixedHdr, actor, tag, payload)

/-- Theorem 10: Splitting an inbound Bit-31 raw slab directly into a reusable
    fixed-header buffer, reusable metadata buffer, and single direct-read
    `payload` buffer recovers the exact `(fixedHdr, actor, tag, payload)` tuple
    without any intermediate full-frame copy (`rx-read-raw-slab-direct!`). -/
theorem direct_raw_slab_rx_decode_equiv
    (actor tag payload : List Nat) (sid bidx : Nat) :
    directRxSplit (encodeRawSlabWire actor tag payload sid bidx) actor.length tag.length =
      ([actor.length, tag.length, sid, bidx], actor, tag, payload) := by
  simp [directRxSplit, encodeRawSlabWire]

/-! ## Section 11: Wave-Batched Single Dekker Wakeup & P/D Staging Conservation -/

/-- State for a producer emitting `k` tokens without signaling (`nosig`),
    followed by a single wave-end `seq_cst` Dekker flush (`flush-signal!`). -/
structure BatchDekkerState where
  qLen       : Nat
  sleeping   : Bool
  signalSent : Bool
  deriving DecidableEq, Repr

def batchPushNosig (k : Nat) (s : BatchDekkerState) : BatchDekkerState :=
  { s with qLen := s.qLen + k }

def batchFlushSignal (s : BatchDekkerState) : BatchDekkerState :=
  if s.sleeping then { s with signalSent := true } else s

def consumerTrySleep (s : BatchDekkerState) : BatchDekkerState :=
  if s.qLen == 0 then { s with sleeping := true } else { s with sleeping := false }

/-- Purge all staged `Delta-KV` raw slabs belonging to `deadPeer`. -/
def purgePeerSlabs (staged : List (Nat × Nat)) (deadPeer : Nat) : List (Nat × Nat) :=
  staged.filter (fun p => p.1 != deadPeer)

/-- Theorem 11: Under wave-batched `nosig` enqueue (`k1 + k2 >= 1`) + single
    wave-end `seq_cst` Dekker check/signal, no interleaving with
    `consumerTrySleep` (before, mid-batch, between enqueue and flush, or after)
    can leave a sleeping consumer un-signaled with a non-empty queue; and
    disconnecting `deadPeer` purges 100% of its staged `Delta-KV` raw slabs. -/
theorem wave_batched_dekker_no_lost_wakeup_and_stage_purge
    (s0 : BatchDekkerState) (k1 k2 : Nat) (hk : k1 + k2 ≥ 1)
    (staged : List (Nat × Nat)) (deadPeer : Nat) :
    let mid := batchFlushSignal (batchPushNosig k2 (consumerTrySleep (batchPushNosig k1 s0)))
    let aft := consumerTrySleep (batchFlushSignal (batchPushNosig (k1 + k2) s0))
    (mid.qLen > 0 ∧ (mid.sleeping = false ∨ mid.signalSent = true)) ∧
    (aft.qLen > 0 ∧ (aft.sleeping = false ∨ aft.signalSent = true)) ∧
    (∀ p ∈ purgePeerSlabs staged deadPeer, p.1 ≠ deadPeer) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold batchFlushSignal batchPushNosig consumerTrySleep
    cases hq : (s0.qLen + k1 == 0) <;> simp <;> omega
  · unfold consumerTrySleep batchFlushSignal batchPushNosig
    have hne : (s0.qLen + (k1 + k2) == 0) = false := beq_false_of_ne (by omega)
    cases s0.sleeping <;> simp [hne] <;> omega
  · intro p hp
    unfold purgePeerSlabs at hp
    have hmem := (List.mem_filter.mp hp).2
    simpa [bne_iff_ne] using hmem

#print axioms tx_coalescing_roundtrip_fifo
#print axioms tx_coalescing_split_homomorphism
#print axioms dekker_wake_no_lost_wakeup
#print axioms async_cow_persist_conserves_slabs_and_no_uaf
#print axioms cow_topic_snapshot_linearizable_no_miss
#print axioms tagged_frame_envelope_raw_disjoint_and_roundtrip
#print axioms rx_buffered_chunk_split_invariant
#print axioms async_hydrate_oneshot_claim_no_leak_no_double_free
#print axioms preframed_and_scratch_coalesce_equiv
#print axioms direct_raw_slab_rx_decode_equiv
#print axioms wave_batched_dekker_no_lost_wakeup_and_stage_purge

end Kontinuum.Actor.WireCoalescingAndOverlap

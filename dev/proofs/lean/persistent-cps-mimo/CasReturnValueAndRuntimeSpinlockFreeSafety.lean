/-
  SPDX-License-Identifier: Apache-2.0 OR MIT
  Copyright (c) 2026 Kontinuum Contributors

  Unbounded formal verification of:
    1. Value-returning compare-and-swap (CAS) exact equality predicates vs
       Scheme truthiness collapse (both false-positive lost updates / credit
       over-commit and false-negative `#f`-init eviction hook drop);
    2. Unified single-CAS generational device-handle pool conservation and
       double-release impossibility (closing the split `slot-gens` TOCTOU);
    3. Bounded lock-free CAS FIFO federated inbox capacity & single-shot
       atomic-swap drain conservation;
    4. Monotonic CAS-max progress for federated `best-bps` tracking;
    5. C4-MOP capability lattice linearization via `tao3k/lean-poo`.

  Bounded concurrent interleavings and negative mutants are verified
  disjointly in Quint (`cas_return_value_and_runtime_spinlock_free_negative_mutants.qnt`).
-/

import LeanPoo.C4.VerifiedOrder

namespace Kontinuum.CasReturnValueAndRuntimeSpinlockFreeSafety

open LeanPoo.C4

-- ============================================================================
-- 1. C4-MOP Diamond Linearization for the Runtime CAS & Spinlock-Free Lattice
-- ============================================================================

private def runtimeCasSpinlockFreeGraph : Graph := ⟨[
  ⟨"RuntimeConcurrencyRoot",     [],                                                       true⟩,
  ⟨"CasTruthinessGuard",         [["RuntimeConcurrencyRoot"]],                             false⟩,
  ⟨"AtomicGenerationPool",       [["RuntimeConcurrencyRoot"]],                             false⟩,
  ⟨"WaitFreeInboxDrain",         [["RuntimeConcurrencyRoot"]],                             false⟩,
  ⟨"ResidencyGovernorPlane",     [["CasTruthinessGuard", "AtomicGenerationPool"]],         false⟩,
  ⟨"QuiescentCadencePlane",      [["WaitFreeInboxDrain", "CasTruthinessGuard"]],           false⟩,
  ⟨"SpinlockFreeRuntimeSurface", [["ResidencyGovernorPlane", "QuiescentCadencePlane"]],    false⟩
]⟩

private def runtimeCasMopOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

def expectedRuntimeCasLinearization : List String :=
  [ "SpinlockFreeRuntimeSurface"
  , "ResidencyGovernorPlane"
  , "QuiescentCadencePlane"
  , "WaitFreeInboxDrain"
  , "CasTruthinessGuard"
  , "AtomicGenerationPool"
  , "RuntimeConcurrencyRoot"
  ]

#guard (runtimeCasMopOrder runtimeCasSpinlockFreeGraph "SpinlockFreeRuntimeSurface" ==
  some expectedRuntimeCasLinearization)

theorem runtime_cas_lattice_linearizes_c4 :
    runtimeCasMopOrder runtimeCasSpinlockFreeGraph "SpinlockFreeRuntimeSurface" =
      some expectedRuntimeCasLinearization := by
  native_decide

theorem runtime_cas_lattice_preserves_precedence :
    let order := expectedRuntimeCasLinearization
    order.idxOf "SpinlockFreeRuntimeSurface" < order.idxOf "ResidencyGovernorPlane" ∧
    order.idxOf "ResidencyGovernorPlane" < order.idxOf "CasTruthinessGuard" ∧
    order.idxOf "QuiescentCadencePlane" < order.idxOf "WaitFreeInboxDrain" ∧
    order.idxOf "CasTruthinessGuard" < order.idxOf "RuntimeConcurrencyRoot" := by
  native_decide

-- ============================================================================
-- 2. Value-Returning CAS Semantics vs Scheme Truthiness Collapse
-- ============================================================================

/-- Scheme value abstraction distinguishing `#f` from all truthy values
    (fixnums, structs, pairs, empty list `'()`, vectors, hash-tables). -/
inductive SchemeVal (α : Type) where
  | scmFalse : SchemeVal α
  | scmVal   : α → SchemeVal α
  deriving DecidableEq

/-- In Scheme, EVERY value other than `#f` is truthy (including `0`, `'()`, structs). -/
def schemeTruthy {α : Type} : SchemeVal α → Bool
  | .scmFalse => false
  | .scmVal _ => true

/-- Exact semantics of Gerbil's `atomic-[fx]box-compare-and-swap!`:
    updates the box iff `cur = exp`, and ALWAYS returns the previous value `cur`. -/
def casValue {α : Type} [DecidableEq α] (cur exp nxt : α) : α × α :=
  if cur = exp then (nxt, cur) else (cur, cur)

/-- Exact CAS success predicate: `(eq? (atomic-box-compare-and-swap! b exp nxt) exp)`. -/
def casExactSucceeded {α : Type} [DecidableEq α] (ret exp : α) : Bool :=
  decide (ret = exp)

theorem cas_exact_predicate_iff_transition {α : Type} [DecidableEq α]
    (cur exp nxt : α) :
    casExactSucceeded (casValue cur exp nxt).2 exp = true ↔ cur = exp := by
  unfold casExactSucceeded casValue
  split <;> simp_all

theorem cas_exact_state_updated_when_true {α : Type} [DecidableEq α]
    (cur exp nxt : α)
    (h : casExactSucceeded (casValue cur exp nxt).2 exp = true) :
    (casValue cur exp nxt).1 = nxt := by
  have heq : cur = exp := (cas_exact_predicate_iff_transition cur exp nxt).mp h
  simp [casValue, heq]

theorem cas_exact_state_unchanged_when_false {α : Type} [DecidableEq α]
    (cur exp nxt : α)
    (h : casExactSucceeded (casValue cur exp nxt).2 exp = false) :
    (casValue cur exp nxt).1 = cur := by
  by_cases hEq : cur = exp
  · simp [casExactSucceeded, casValue, hEq] at h
  · simp [casValue, hEq]

/-- Bug Class A (False Positive): For ANY truthy expected value and ANY distinct
    truthy current value (fixnum credits, structs, lists, hash-tables), raw Scheme
    truthiness reports `true` even though CAS FAILED and left state unchanged! -/
theorem raw_bool_cas_false_positive_lost_update {α : Type} [DecidableEq α]
    (curVal expVal nxtVal : α) (hne : curVal ≠ expVal) :
    let res := casValue (SchemeVal.scmVal curVal) (SchemeVal.scmVal expVal) (SchemeVal.scmVal nxtVal)
    res.1 = SchemeVal.scmVal curVal ∧
    casExactSucceeded res.2 (SchemeVal.scmVal expVal) = false ∧
    schemeTruthy res.2 = true := by
  have hne' : SchemeVal.scmVal curVal ≠ SchemeVal.scmVal expVal := by
    intro h
    exact hne (SchemeVal.scmVal.inj h)
  simp [casValue, casExactSucceeded, schemeTruthy, hne']

/-- Bug Class B (False Negative): When initializing an `#f`-sentinel slot (such as
    `device-graph-span-handle-evict-cb-b`), a SUCCEEDING CAS returns `#f`, so raw
    Scheme truthiness evaluates to `false` and silently drops the post-CAS hook! -/
theorem raw_bool_cas_false_negative_init_hook_drop {α : Type} [DecidableEq α]
    (nxtVal : α) :
    let res := casValue (SchemeVal.scmFalse : SchemeVal α) SchemeVal.scmFalse (SchemeVal.scmVal nxtVal)
    res.1 = SchemeVal.scmVal nxtVal ∧
    casExactSucceeded res.2 SchemeVal.scmFalse = true ∧
    schemeTruthy res.2 = false := by
  simp [casValue, casExactSucceeded, schemeTruthy]

-- ============================================================================
-- 3. Unbounded RDMA Receive-Queue Credit Conservation
-- ============================================================================

structure CreditState where
  remaining : Nat
  acquired  : Nat
  total     : Nat

def creditInv (s : CreditState) : Prop :=
  s.remaining + s.acquired = s.total ∧ s.acquired ≤ s.total

def tryAcquireCreditStep (s : CreditState) (observed : Nat) : CreditState × Bool :=
  if observed = 0 then
    (s, false)
  else
    let res := casValue s.remaining observed (observed - 1)
    if casExactSucceeded res.2 observed then
      ({ remaining := res.1, acquired := s.acquired + 1, total := s.total }, true)
    else
      (s, false)

theorem credit_init_inv (cap : Nat) :
    creditInv { remaining := cap, acquired := 0, total := cap } := by
  simp [creditInv]

theorem credit_acquire_preserves_inv (s : CreditState) (obs : Nat)
    (hInv : creditInv s) :
    creditInv (tryAcquireCreditStep s obs).1 := by
  unfold tryAcquireCreditStep
  split
  · exact hInv
  · rename_i hObsNe
    dsimp only
    by_cases hEq : s.remaining = obs
    · have hPos : obs ≥ 1 := Nat.pos_of_ne_zero hObsNe
      simp only [casValue, casExactSucceeded, hEq, ↓reduceIte, decide_true, creditInv]
      rcases hInv with ⟨hSum, _⟩
      constructor <;> omega
    · simp only [casValue, casExactSucceeded, hEq, ↓reduceIte]
      exact hInv

-- ============================================================================
-- 4. Unified Single-CAS Generational Handle Pool (Zero Double-Release TOCTOU)
-- ============================================================================

structure HandlePoolState where
  nextBuf  : Nat
  freeList : List Nat
  liveBufs : Nat
  gen      : Nat
  slotGen  : Nat → Nat

def poolInv (s : HandlePoolState) : Prop :=
  s.liveBufs + s.freeList.length = s.nextBuf ∧
  ∀ sid, s.slotGen sid ≤ s.gen

def poolInit : HandlePoolState :=
  { nextBuf := 0, freeList := [], liveBufs := 0, gen := 1, slotGen := fun _ => 0 }

def updateSlotGen (f : Nat → Nat) (sid g : Nat) : Nat → Nat :=
  fun k => if k = sid then g else f k

/-- Single-CAS fresh slot acquire (when free-list has no fit and `nextBuf < cap`). -/
def poolAcquireFresh (s : HandlePoolState) : HandlePoolState × (Nat × Nat) :=
  let sid := s.nextBuf
  let ng  := s.gen + 1
  ( { nextBuf  := s.nextBuf + 1
      freeList := s.freeList
      liveBufs := s.liveBufs + 1
      gen      := ng
      slotGen  := updateSlotGen s.slotGen sid ng }
  , (sid, ng) )

/-- Single-CAS recycled slot acquire (head of free-list). -/
def poolAcquireRecycle (s : HandlePoolState) : Option (HandlePoolState × (Nat × Nat)) :=
  match s.freeList with
  | [] => none
  | sid :: rest =>
    let ng := s.gen + 1
    some ( { nextBuf  := s.nextBuf
             freeList := rest
             liveBufs := s.liveBufs + 1
             gen      := ng
             slotGen  := updateSlotGen s.slotGen sid ng }
         , (sid, ng) )

/-- Single-CAS generational release: verifies `slotGen sid = tgen` AND advances
    `slotGen sid := gen + 1` inside the SAME atomic state transition. -/
def poolRelease (s : HandlePoolState) (sid tgen : Nat) : HandlePoolState × Bool :=
  if s.slotGen sid = tgen ∧ s.liveBufs > 0 then
    let ng := s.gen + 1
    ( { nextBuf  := s.nextBuf
        freeList := sid :: s.freeList
        liveBufs := s.liveBufs - 1
        gen      := ng
        slotGen  := updateSlotGen s.slotGen sid ng }
    , true )
  else
    (s, false)

theorem pool_init_inv : poolInv poolInit := by
  refine ⟨rfl, ?_⟩
  intro _
  simp [poolInit]

theorem pool_acquire_fresh_preserves_inv (s : HandlePoolState) (h : poolInv s) :
    poolInv (poolAcquireFresh s).1 := by
  rcases h with ⟨hSum, hGen⟩
  refine ⟨?_, ?_⟩
  · simp [poolAcquireFresh]
    omega
  · intro k
    simp only [poolAcquireFresh, updateSlotGen]
    split
    · omega
    · have hk := hGen k
      omega

theorem pool_acquire_recycle_preserves_inv (s s' : HandlePoolState) (tok : Nat × Nat)
    (h : poolInv s) (hRec : poolAcquireRecycle s = some (s', tok)) :
    poolInv s' := by
  rcases h with ⟨hSum, hGen⟩
  cases hfl : s.freeList with
  | nil => simp [poolAcquireRecycle, hfl] at hRec
  | cons sid rest =>
    simp [poolAcquireRecycle, hfl] at hRec
    rcases hRec with ⟨rfl, _⟩
    refine ⟨?_, ?_⟩
    · simp [hfl] at hSum ⊢
      omega
    · intro k
      simp only [updateSlotGen]
      split
      · omega
      · have hk := hGen k
        omega

theorem pool_release_preserves_inv (s : HandlePoolState) (sid tgen : Nat) (h : poolInv s) :
    poolInv (poolRelease s sid tgen).1 := by
  rcases h with ⟨hSum, hGen⟩
  unfold poolRelease
  split
  · rename_i hCond
    rcases hCond with ⟨_, hLive⟩
    refine ⟨?_, ?_⟩
    · simp
      omega
    · intro k
      simp only [updateSlotGen]
      split
      · omega
      · have hk := hGen k
        omega
  · exact ⟨hSum, hGen⟩

/-- Unbounded double-release impossibility: once `(sid, tgen)` is released from
    a valid pool state, `slotGen'(sid) = gen + 1 > tgen`, so any immediate second
    release of the same `(sid, tgen)` MUST fail closed (`false`) and leave state unchanged! -/
theorem pool_double_release_impossible (s : HandlePoolState) (sid tgen : Nat)
    (h : poolInv s) (hFirst : (poolRelease s sid tgen).2 = true) :
    let s1 := (poolRelease s sid tgen).1
    (poolRelease s1 sid tgen).2 = false ∧ (poolRelease s1 sid tgen).1 = s1 := by
  rcases h with ⟨_, hGen⟩
  unfold poolRelease at hFirst
  split at hFirst
  · rename_i hCond
    rcases hCond with ⟨hMatch, hLive⟩
    have hTgenLe : tgen ≤ s.gen := by
      rw [← hMatch]
      exact hGen sid
    have hNe : s.gen + 1 ≠ tgen := by omega
    simp [poolRelease, hMatch, hLive, updateSlotGen, hNe]
  · simp at hFirst

-- ============================================================================
-- 5. Bounded Lock-Free CAS Federated Inbox & Single-Shot Drain Conservation
-- ============================================================================

structure InboxState (α : Type) where
  maxCap   : Nat
  queue    : List α
  enqueued : Nat
  dropped  : Nat
  drained  : Nat

def inboxInv {α : Type} (s : InboxState α) : Prop :=
  s.maxCap ≥ 1 ∧
  s.queue.length ≤ s.maxCap ∧
  s.drained + s.queue.length = s.enqueued

def inboxInit {α : Type} (cap : Nat) (hCap : cap ≥ 1) : InboxState α :=
  let _ := hCap
  { maxCap := cap, queue := [], enqueued := 0, dropped := 0, drained := 0 }

def inboxEnqueue {α : Type} (s : InboxState α) (x : α) : InboxState α × Bool :=
  if s.queue.length ≥ s.maxCap then
    ({ s with dropped := s.dropped + 1 }, false)
  else
    ({ s with queue := s.queue ++ [x], enqueued := s.enqueued + 1 }, true)

/-- Single-shot `atomic-box-swap! queue-box '()` drain. -/
def inboxDrain {α : Type} (s : InboxState α) : InboxState α × List α :=
  ({ s with queue := [], drained := s.drained + s.queue.length }, s.queue)

theorem inbox_init_inv {α : Type} (cap : Nat) (hCap : cap ≥ 1) :
    inboxInv (inboxInit (α := α) cap hCap) := by
  simp [inboxInv, inboxInit, hCap]

theorem inbox_enqueue_preserves_inv {α : Type} (s : InboxState α) (x : α)
    (h : inboxInv s) :
    inboxInv (inboxEnqueue s x).1 := by
  rcases h with ⟨hCap, hLen, hCons⟩
  unfold inboxEnqueue
  split
  · exact ⟨hCap, hLen, hCons⟩
  · rename_i hLt
    refine ⟨hCap, ?_, ?_⟩ <;> simp <;> omega

theorem inbox_drain_preserves_inv {α : Type} (s : InboxState α) (h : inboxInv s) :
    inboxInv (inboxDrain s).1 ∧
    (inboxDrain s).1.queue = [] ∧
    (inboxDrain s).2.length + (inboxDrain s).1.queue.length = s.queue.length := by
  rcases h with ⟨hCap, _, hCons⟩
  refine ⟨⟨hCap, ?_, ?_⟩, rfl, ?_⟩
  · simp [inboxDrain]
  · simp [inboxDrain]
    omega
  · simp [inboxDrain]

theorem inbox_second_drain_empty {α : Type} (s : InboxState α) :
    (inboxDrain (inboxDrain s).1).2 = [] := by
  simp [inboxDrain]

-- ============================================================================
-- 6. Monotonic CAS-Max Progress for Federated `best-bps`
-- ============================================================================

def casMaxStep (cur cand : Nat) : Nat :=
  if cand > cur then cand else cur

theorem cas_max_never_regresses (cur cand : Nat) :
    casMaxStep cur cand ≥ cur ∧ casMaxStep cur cand ≥ cand := by
  unfold casMaxStep
  split <;> omega

end Kontinuum.CasReturnValueAndRuntimeSpinlockFreeSafety

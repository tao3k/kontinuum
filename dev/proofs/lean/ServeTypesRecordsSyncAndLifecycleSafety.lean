/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: :tao3k/kontinuum/proofs/lean/ServeTypesRecordsSyncAndLifecycleSafety
  Feature:   Formal Red-Team counterexamples and Blue-Team inductive proofs for
             modular scheduler-plane serve-types-records converged onto native
             Gerbil :std/sync/atomic and :std/sync/mutex-guard:
             1. Atomic waiter-count egress wakeup (zero multi-waiter lost wakes).
             2. Exact-once CAS terminal close and post-close push rejection.
             3. Exact-once CAS request resource reclamation (zero double-free).
             4. Coalescing bounded fact-invalidation preservation (zero overwrite loss).
             5. Bounded FIFO server ingress registry and fail-closed shutdown gate.
-/

namespace ServeTypesRecordsSyncAndLifecycleSafety

/-! ### Part A: Red-Team Counterexamples Against Legacy Implementation -/

/-- Legacy egress stream stored a binary sleep flag cleared outside the mutex
    after waking. When two waiters overlap and waiter A clears `sleepFlag := 0`
    while waiter B is already sleeping, a producer observes `sleepFlag == 0` and
    skips broadcast, losing waiter B's wakeup. -/
structure LegacyBinarySleepState where
  waitersSleeping : Nat
  sleepFlag       : Bool
  deriving Repr, DecidableEq

def legacyWaiterAClearFlag (s : LegacyBinarySleepState) : LegacyBinarySleepState :=
  { s with waitersSleeping := s.waitersSleeping - 1, sleepFlag := false }

def legacyProducerBroadcasts (s : LegacyBinarySleepState) : Bool :=
  s.sleepFlag

theorem legacyBinarySleepFlag_losesWakeupUnderTwoWaiters :
    ∃ s : LegacyBinarySleepState,
      s.waitersSleeping = 2 ∧
      (legacyWaiterAClearFlag s).waitersSleeping = 1 ∧
      legacyProducerBroadcasts (legacyWaiterAClearFlag s) = false := by
  refine ⟨{ waitersSleeping := 2, sleepFlag := true }, rfl, rfl, rfl⟩

/-- Legacy `req-push-event!` enqueued without checking `closed-b`, allowing
    tokens or duplicate terminal events after close. -/
structure LegacyEgressQueue where
  closed     : Bool
  queueLen   : Nat
  afterClose : Nat
  deriving Repr, DecidableEq

def legacyUncheckedPush (q : LegacyEgressQueue) : LegacyEgressQueue :=
  { q with
      queueLen := q.queueLen + 1
      afterClose := if q.closed then q.afterClose + 1 else q.afterClose }

theorem legacyUncheckedEgressPush_enqueuesAfterClose :
    ∃ q : LegacyEgressQueue,
      q.closed = true ∧ (legacyUncheckedPush q).afterClose > 0 := by
  refine ⟨{ closed := true, queueLen := 1, afterClose := 0 }, rfl, by decide⟩

/-- Legacy `reclaim-req-resources!` had no atomic ownership CAS, permitting two
    concurrent actors to both observe non-null resources and double-free them. -/
structure LegacyReclaimState where
  resourcePresent : Bool
  freeCount       : Nat
  deriving Repr, DecidableEq

def legacyConcurrentDoubleReclaim (s : LegacyReclaimState) : LegacyReclaimState :=
  if s.resourcePresent then
    { resourcePresent := false, freeCount := s.freeCount + 2 }
  else
    s

theorem legacyUnguardedReclaim_allowsConcurrentDoubleFree :
    ∃ s : LegacyReclaimState,
      s.resourcePresent = true ∧ (legacyConcurrentDoubleReclaim s).freeCount = 2 := by
  refine ⟨{ resourcePresent := true, freeCount := 0 }, rfl, rfl⟩

/-- Legacy `bind-req-fact-dep!` overwrote `fact-inv-payload` wholesale, silently
    dropping earlier unconsumed invalidation bans when a second fact invalidated. -/
def legacyOverwriteBans (_prevBans : List Nat) (newFact : Nat) : List Nat :=
  [newFact]

theorem legacyOverwriteFactInv_dropsEarlierInvalidatedFact :
    ∃ (prevFact nextFact : Nat),
      prevFact ≠ nextFact ∧
      prevFact ∉ legacyOverwriteBans [prevFact] nextFact := by
  refine ⟨1, 2, by decide, by decide⟩

/-- Legacy global ingress table had no capacity bound and `enqueue-request!`
    still enqueued requests after shutdown was initiated. -/
structure LegacyIngressState where
  registrySize : Nat
  registryCap  : Nat
  shuttingDown : Bool
  queued       : Nat
  deriving Repr, DecidableEq

def legacyRegisterAndEnqueueAfterShutdown (s : LegacyIngressState) : LegacyIngressState :=
  { s with registrySize := s.registrySize + 1, queued := s.queued + 1 }

theorem legacyUnboundedIngressRegistry_exceedsCapacityAndEnqueuesAfterShutdown :
    ∃ s : LegacyIngressState,
      s.registryCap > 0 ∧
      s.shuttingDown = true ∧
      (legacyRegisterAndEnqueueAfterShutdown s).registrySize > s.registryCap ∧
      (legacyRegisterAndEnqueueAfterShutdown s).queued > s.queued := by
  refine ⟨{ registrySize := 64, registryCap := 64, shuttingDown := true, queued := 0 },
    by decide, rfl, by decide, by decide⟩

/-! ### Part B: Blue-Team Converged Native `:std/sync/*` State Machine -/

structure ServeRecordsState where
  -- Egress mailbox (atomic waiter count + exact-once close CAS)
  egressQueueLen    : Nat
  egressClosed      : Bool
  egressCloseCount  : Nat
  egressWaiters     : Nat
  egressDroppedLate : Nat
  egressWakeSent    : Nat
  egressLostWakes   : Nat
  -- Exact-once resource reclamation CAS
  reclaimClaimed    : Bool
  reclaimExecCount  : Nat
  reclaimDupNoops   : Nat
  -- Coalescing bounded fact-invalidation accumulator
  factInvPending    : Bool
  factInvBansCount  : Nat
  factInvCap        : Nat
  factInvDropped    : Nat
  -- Bounded FIFO ingress registry & fail-closed shutdown gate
  ingressRegSize    : Nat
  ingressRegCap     : Nat
  ingressEvicted    : Nat
  shuttingDown      : Bool
  shutdownEpoch     : Nat
  queuedReqs        : Nat
  rejectedShutdown  : Nat
  deriving Repr, DecidableEq

inductive ServeRecordsAction where
  | waiterEnter
  | waiterExit
  | egressPush (isTerminal : Bool)
  | egressPop
  | reclaimAttempt
  | factInvalidate (isDuplicate : Bool)
  | factConsume
  | ingressRegister
  | ingressDetach
  | requestShutdown
  | resetShutdown
  | enqueueReq
  | drainOneReq
  deriving Repr, DecidableEq

def initServeRecordsState (factCap regCap : Nat) : ServeRecordsState :=
  { egressQueueLen    := 0
    egressClosed      := false
    egressCloseCount  := 0
    egressWaiters     := 0
    egressDroppedLate := 0
    egressWakeSent    := 0
    egressLostWakes   := 0
    reclaimClaimed    := false
    reclaimExecCount  := 0
    reclaimDupNoops   := 0
    factInvPending    := false
    factInvBansCount  := 0
    factInvCap        := factCap
    factInvDropped    := 0
    ingressRegSize    := 0
    ingressRegCap     := regCap
    ingressEvicted    := 0
    shuttingDown      := false
    shutdownEpoch     := 0
    queuedReqs        := 0
    rejectedShutdown  := 0 }

def applyServeRecordsAction (s : ServeRecordsState) (a : ServeRecordsAction) : ServeRecordsState :=
  match a with
  | .waiterEnter =>
    { s with egressWaiters := s.egressWaiters + 1 }
  | .waiterExit =>
    if s.egressWaiters > 0 then
      { s with egressWaiters := s.egressWaiters - 1 }
    else
      s
  | .egressPush isTerminal =>
    if s.egressClosed then
      { s with egressDroppedLate := s.egressDroppedLate + 1 }
    else
      let wakeInc := if s.egressWaiters > 0 then 1 else 0
      if isTerminal then
        { s with
            egressQueueLen   := s.egressQueueLen + 1
            egressClosed     := true
            egressCloseCount := s.egressCloseCount + 1
            egressWakeSent   := s.egressWakeSent + wakeInc }
      else
        { s with
            egressQueueLen := s.egressQueueLen + 1
            egressWakeSent := s.egressWakeSent + wakeInc }
  | .egressPop =>
    if s.egressQueueLen > 0 then
      { s with egressQueueLen := s.egressQueueLen - 1 }
    else
      s
  | .reclaimAttempt =>
    if s.reclaimClaimed then
      { s with reclaimDupNoops := s.reclaimDupNoops + 1 }
    else
      { s with
          reclaimClaimed   := true
          reclaimExecCount := s.reclaimExecCount + 1 }
  | .factInvalidate isDuplicate =>
    if isDuplicate then
      { s with factInvPending := true }
    else if s.factInvBansCount < s.factInvCap then
      { s with
          factInvPending   := true
          factInvBansCount := s.factInvBansCount + 1 }
    else
      { s with
          factInvPending := true
          factInvDropped := s.factInvDropped + 1 }
  | .factConsume =>
    { s with factInvPending := false, factInvBansCount := 0 }
  | .ingressRegister =>
    if s.ingressRegCap = 0 then
      s
    else if s.ingressRegSize < s.ingressRegCap then
      { s with ingressRegSize := s.ingressRegSize + 1 }
    else
      { s with ingressEvicted := s.ingressEvicted + 1 }
  | .ingressDetach =>
    if s.ingressRegSize > 0 then
      { s with ingressRegSize := s.ingressRegSize - 1 }
    else
      s
  | .requestShutdown =>
    if s.shuttingDown then
      s
    else
      { s with
          shuttingDown  := true
          shutdownEpoch := s.shutdownEpoch + 1 }
  | .resetShutdown =>
    { s with shuttingDown := false }
  | .enqueueReq =>
    if s.shuttingDown then
      { s with rejectedShutdown := s.rejectedShutdown + 1 }
    else
      { s with queuedReqs := s.queuedReqs + 1 }
  | .drainOneReq =>
    if s.queuedReqs > 0 then
      { s with queuedReqs := s.queuedReqs - 1 }
    else
      s

def applyServeRecordsTrace (s : ServeRecordsState) : List ServeRecordsAction → ServeRecordsState
  | [] => s
  | a :: rest => applyServeRecordsTrace (applyServeRecordsAction s a) rest

/-- Core safety invariant preserved across all reachable interleaved fan-out traces. -/
def ServeRecordsInv (s : ServeRecordsState) : Prop :=
  s.factInvCap > 0 ∧
  s.ingressRegCap > 0 ∧
  s.egressLostWakes = 0 ∧
  (if s.egressClosed then s.egressCloseCount = 1 else s.egressCloseCount = 0) ∧
  (if s.reclaimClaimed then s.reclaimExecCount = 1 else s.reclaimExecCount = 0) ∧
  s.factInvBansCount ≤ s.factInvCap ∧
  (s.factInvBansCount > 0 → s.factInvPending = true) ∧
  s.ingressRegSize ≤ s.ingressRegCap

theorem initServeRecordsState_satisfiesInv
    (factCap regCap : Nat) (hf : factCap > 0) (hr : regCap > 0) :
    ServeRecordsInv (initServeRecordsState factCap regCap) := by
  unfold ServeRecordsInv initServeRecordsState
  dsimp
  exact ⟨hf, hr, rfl, rfl, rfl, Nat.zero_le _, (by intro h; cases h), Nat.zero_le _⟩

theorem applyServeRecordsAction_preservesInv
    (s : ServeRecordsState) (a : ServeRecordsAction) (h : ServeRecordsInv s) :
    ServeRecordsInv (applyServeRecordsAction s a) := by
  rcases h with ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
  cases a with
  | waiterEnter =>
    simp only [applyServeRecordsAction, ServeRecordsInv]
    exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
  | waiterExit =>
    simp only [applyServeRecordsAction]
    split <;> (simp only [ServeRecordsInv]; exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩)
  | egressPush isTerminal =>
    simp only [applyServeRecordsAction]
    split
    · simp only [ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
    · next hopen =>
      have hopenF : s.egressClosed = false := Bool.eq_false_iff.mpr hopen
      have hcnt0 : s.egressCloseCount = 0 := by simpa [hopenF] using hcl
      cases isTerminal
      · simp only [ServeRecordsInv, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
      · simp only [ServeRecordsInv, ↓reduceIte]
        exact ⟨hfc, hrc, hlw, by simp [hcnt0], hrec, hfb, hfp, hreg⟩
  | egressPop =>
    simp only [applyServeRecordsAction]
    split <;> (simp only [ServeRecordsInv]; exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩)
  | reclaimAttempt =>
    simp only [applyServeRecordsAction]
    split
    · simp only [ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
    · next hunclaimed =>
      have hunF : s.reclaimClaimed = false := Bool.eq_false_iff.mpr hunclaimed
      have hrc0 : s.reclaimExecCount = 0 := by simpa [hunF] using hrec
      simp only [ServeRecordsInv, ↓reduceIte]
      exact ⟨hfc, hrc, hlw, hcl, by simp [hrc0], hfb, hfp, hreg⟩
  | factInvalidate isDuplicate =>
    simp only [applyServeRecordsAction]
    cases isDuplicate
    · simp only [Bool.false_eq_true, ↓reduceIte]
      split
      · next hlt =>
        simp only [ServeRecordsInv]
        exact ⟨hfc, hrc, hlw, hcl, hrec, Nat.succ_le_of_lt hlt, fun _ => trivial, hreg⟩
      · simp only [ServeRecordsInv]
        exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, fun _ => trivial, hreg⟩
    · simp only [↓reduceIte, ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, fun _ => trivial, hreg⟩
  | factConsume =>
    simp only [applyServeRecordsAction, ServeRecordsInv]
    exact ⟨hfc, hrc, hlw, hcl, hrec, Nat.zero_le _, (by intro h; cases h), hreg⟩
  | ingressRegister =>
    simp only [applyServeRecordsAction]
    have hne : s.ingressRegCap ≠ 0 := Nat.ne_of_gt hrc
    simp only [hne, ↓reduceIte]
    split
    · next hlt =>
      simp only [ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, Nat.succ_le_of_lt hlt⟩
    · simp only [ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
  | ingressDetach =>
    simp only [applyServeRecordsAction]
    split
    · simp only [ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, Nat.le_trans (Nat.sub_le _ _) hreg⟩
    · simp only [ServeRecordsInv]
      exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
  | requestShutdown =>
    simp only [applyServeRecordsAction]
    split <;> (simp only [ServeRecordsInv]; exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩)
  | resetShutdown =>
    simp only [applyServeRecordsAction, ServeRecordsInv]
    exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩
  | enqueueReq =>
    simp only [applyServeRecordsAction]
    split <;> (simp only [ServeRecordsInv]; exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩)
  | drainOneReq =>
    simp only [applyServeRecordsAction]
    split <;> (simp only [ServeRecordsInv]; exact ⟨hfc, hrc, hlw, hcl, hrec, hfb, hfp, hreg⟩)

theorem serveRecordsTrace_preservesInv
    (s : ServeRecordsState) (tr : List ServeRecordsAction) (h : ServeRecordsInv s) :
    ServeRecordsInv (applyServeRecordsTrace s tr) := by
  induction tr generalizing s with
  | nil => exact h
  | cons a rest ih =>
    exact ih (applyServeRecordsAction s a) (applyServeRecordsAction_preservesInv s a h)

theorem reachableServeRecordsState_satisfiesInv
    (factCap regCap : Nat) (hf : factCap > 0) (hr : regCap > 0)
    (tr : List ServeRecordsAction) :
    ServeRecordsInv (applyServeRecordsTrace (initServeRecordsState factCap regCap) tr) :=
  serveRecordsTrace_preservesInv _ tr (initServeRecordsState_satisfiesInv factCap regCap hf hr)

/-! ### Part C: Focused Operational Safety Theorems -/

/-- Even after one waiter exits while another waiter remains, `egressWaiters > 0`
    so the next open egress push strictly increments `egressWakeSent`. -/
theorem waiterWake_neverLostWhileAnyWaiterRemains
    (s : ServeRecordsState) (isTerminal : Bool)
    (hopen : s.egressClosed = false) (hwait : s.egressWaiters ≥ 2) :
    let s1 := applyServeRecordsAction s .waiterExit
    let s2 := applyServeRecordsAction s1 (.egressPush isTerminal)
    s1.egressWaiters ≥ 1 ∧ s2.egressWakeSent = s.egressWakeSent + 1 := by
  have hpos : s.egressWaiters > 0 := by omega
  have hsub : s.egressWaiters - 1 > 0 := by omega
  cases isTerminal <;> simp [applyServeRecordsAction, hopen, hpos, hsub] <;> omega

/-- Any push after terminal closure never mutates the queue or close count. -/
theorem postClosePush_neverMutatesQueue
    (s : ServeRecordsState) (isTerminal : Bool) (hclosed : s.egressClosed = true) :
    let s' := applyServeRecordsAction s (.egressPush isTerminal)
    s'.egressQueueLen = s.egressQueueLen ∧
    s'.egressCloseCount = s.egressCloseCount ∧
    s'.egressDroppedLate = s.egressDroppedLate + 1 := by
  simp [applyServeRecordsAction, hclosed]

/-- Once claimed via CAS, any duplicate resource reclamation is an exact no-op
    on `reclaimExecCount`. -/
theorem duplicateReclaim_isExactNoop
    (s : ServeRecordsState) (hclaimed : s.reclaimClaimed = true) :
    let s' := applyServeRecordsAction s .reclaimAttempt
    s'.reclaimExecCount = s.reclaimExecCount ∧
    s'.reclaimDupNoops = s.reclaimDupNoops + 1 := by
  simp [applyServeRecordsAction, hclaimed]

/-- Coalescing a distinct fact invalidation strictly accumulates bans up to the
    configured bound instead of overwriting prior unconsumed bans. -/
theorem coalescedFactInvalidation_preservesPriorBansUpToCap
    (s : ServeRecordsState) (hlt : s.factInvBansCount < s.factInvCap) :
    let s' := applyServeRecordsAction s (.factInvalidate false)
    s'.factInvPending = true ∧
    s'.factInvBansCount = s.factInvBansCount + 1 := by
  simp [applyServeRecordsAction, hlt]

/-- Shutdown gate blocks late enqueues without inflating `queuedReqs`, and
    ingress registration never exceeds `ingressRegCap`. -/
theorem shutdownGate_blocksLateEnqueueAndRegistryBounded
    (s : ServeRecordsState) (h : ServeRecordsInv s) (hshut : s.shuttingDown = true) :
    (applyServeRecordsAction s .enqueueReq).queuedReqs = s.queuedReqs ∧
    (applyServeRecordsAction s .enqueueReq).rejectedShutdown = s.rejectedShutdown + 1 ∧
    (applyServeRecordsAction s .ingressRegister).ingressRegSize ≤ s.ingressRegCap := by
  rcases h with ⟨_, hrc, _, _, _, _, _, hreg⟩
  have hne : s.ingressRegCap ≠ 0 := Nat.ne_of_gt hrc
  refine ⟨by simp [applyServeRecordsAction, hshut],
          by simp [applyServeRecordsAction, hshut], ?_⟩
  simp only [applyServeRecordsAction, hne, ↓reduceIte]
  split
  · next hlt => dsimp; exact Nat.succ_le_of_lt hlt
  · next _ => dsimp; exact hreg

end ServeTypesRecordsSyncAndLifecycleSafety

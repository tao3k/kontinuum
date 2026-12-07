-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Specification for ADR-0134:
--   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure &
--   Async-Signal-Safe OS Signal Auto-Drain (`Runtime.emmu +observability-quota-drain`).
--
-- Naming hygiene: zero digits in module name, namespace, type names, or theorem names.

namespace Kontinuum.EmmuObservabilityQuotaDrainSafety

/-- Capability bitmask covering all five orthogonal observability/quota/signal levers. -/
def oqdCapsAll : Nat := 1 + 2 + 4 + 8 + 16

inductive SignalLatchState where
  | armed
  | sigterm
  | sigint
  deriving DecidableEq, Repr

inductive DrainState where
  | active
  | draining
  | sealed
  | stopped
  deriving DecidableEq, Repr

inductive ProbeStatus where
  | ready
  | notReadySignal
  | notReadyDraining
  | notReadyUnlocked
  | notReadyDegraded
  deriving DecidableEq, Repr

inductive QuotaStatus where
  | admit
  | rejectTenant
  | rejectDraining
  | rejectSessions
  | rejectBytes
  | rejectTokens
  | rejectInvalid
  deriving DecidableEq, Repr

structure ProbeInput where
  processAlive       : Bool
  signalState        : SignalLatchState
  drainState         : DrainState
  writerLockHeld     : Bool
  bankConservationOk : Bool
  deriving DecidableEq, Repr

structure ProbeDecision where
  livenessOk             : Bool
  livenessHttpStatus     : Nat
  readinessOk            : Bool
  readinessHttpStatus    : Nat
  probeStatus            : ProbeStatus
  shouldTriggerAutoDrain : Bool
  policyBits             : Nat
  deriving DecidableEq, Repr

structure QuotaInput where
  tenantDomain   : Nat
  drainState     : DrainState
  signalState    : SignalLatchState
  writerLockHeld : Bool
  curSessions    : Nat
  reqSessions    : Nat
  maxSessions    : Nat
  curBytes       : Nat
  reqBytes       : Nat
  maxBytes       : Nat
  curTokens      : Nat
  reqTokens      : Nat
  maxTokens      : Nat
  deriving DecidableEq, Repr

structure QuotaDecision where
  admitted          : Bool
  status            : QuotaStatus
  httpStatus        : Nat
  retryAfterSecs    : Nat
  nextSessions      : Nat
  nextBytes         : Nat
  nextTokens        : Nat
  remainingSessions : Nat
  remainingBytes    : Nat
  remainingTokens   : Nat
  policyBits        : Nat
  deriving DecidableEq, Repr

structure ReleaseInput where
  curSessions : Nat
  relSessions : Nat
  curBytes    : Nat
  relBytes    : Nat
  curTokens   : Nat
  relTokens   : Nat
  deriving DecidableEq, Repr

structure ReleaseDecision where
  nextSessions     : Nat
  nextBytes        : Nat
  nextTokens       : Nat
  underflowClamped : Bool
  policyBits       : Nat
  deriving DecidableEq, Repr

structure SignalDecision where
  nextState  : SignalLatchState
  latchedNow : Bool
  policyBits : Nat
  deriving DecidableEq, Repr

def evaluateProbes (i : ProbeInput) : ProbeDecision :=
  if !i.processAlive then
    { livenessOk := false, livenessHttpStatus := 503,
      readinessOk := false, readinessHttpStatus := 503,
      probeStatus := .notReadyDegraded, shouldTriggerAutoDrain := false, policyBits := 0 }
  else if i.signalState != .armed then
    { livenessOk := true, livenessHttpStatus := 200,
      readinessOk := false, readinessHttpStatus := 503,
      probeStatus := .notReadySignal,
      shouldTriggerAutoDrain := (i.drainState == .active),
      policyBits := 0 }
  else if i.drainState != .active then
    { livenessOk := true, livenessHttpStatus := 200,
      readinessOk := false, readinessHttpStatus := 503,
      probeStatus := .notReadyDraining, shouldTriggerAutoDrain := false, policyBits := 0 }
  else if !i.writerLockHeld then
    { livenessOk := true, livenessHttpStatus := 200,
      readinessOk := false, readinessHttpStatus := 503,
      probeStatus := .notReadyUnlocked, shouldTriggerAutoDrain := false, policyBits := 0 }
  else if !i.bankConservationOk then
    { livenessOk := true, livenessHttpStatus := 200,
      readinessOk := false, readinessHttpStatus := 503,
      probeStatus := .notReadyDegraded, shouldTriggerAutoDrain := false, policyBits := 0 }
  else
    { livenessOk := true, livenessHttpStatus := 200,
      readinessOk := true, readinessHttpStatus := 200,
      probeStatus := .ready, shouldTriggerAutoDrain := false, policyBits := 0 }

def admitTenantQuota (i : QuotaInput) : QuotaDecision :=
  let remS := i.maxSessions - i.curSessions
  let remB := i.maxBytes - i.curBytes
  let remT := i.maxTokens - i.curTokens
  if i.tenantDomain == 0 then
    { admitted := false, status := .rejectTenant, httpStatus := 403, retryAfterSecs := 0,
      nextSessions := i.curSessions, nextBytes := i.curBytes, nextTokens := i.curTokens,
      remainingSessions := remS, remainingBytes := remB, remainingTokens := remT, policyBits := 0 }
  else if i.maxSessions == 0 || i.maxBytes == 0 || i.maxTokens == 0 || i.reqSessions == 0 then
    { admitted := false, status := .rejectInvalid, httpStatus := 400, retryAfterSecs := 0,
      nextSessions := i.curSessions, nextBytes := i.curBytes, nextTokens := i.curTokens,
      remainingSessions := remS, remainingBytes := remB, remainingTokens := remT, policyBits := 0 }
  else if i.signalState != .armed || i.drainState != .active || !i.writerLockHeld then
    { admitted := false, status := .rejectDraining, httpStatus := 503, retryAfterSecs := 5,
      nextSessions := i.curSessions, nextBytes := i.curBytes, nextTokens := i.curTokens,
      remainingSessions := remS, remainingBytes := remB, remainingTokens := remT, policyBits := 0 }
  else if i.curSessions + i.reqSessions > i.maxSessions then
    { admitted := false, status := .rejectSessions, httpStatus := 429, retryAfterSecs := 2,
      nextSessions := i.curSessions, nextBytes := i.curBytes, nextTokens := i.curTokens,
      remainingSessions := remS, remainingBytes := remB, remainingTokens := remT, policyBits := 0 }
  else if i.curBytes + i.reqBytes > i.maxBytes then
    { admitted := false, status := .rejectBytes, httpStatus := 429, retryAfterSecs := 3,
      nextSessions := i.curSessions, nextBytes := i.curBytes, nextTokens := i.curTokens,
      remainingSessions := remS, remainingBytes := remB, remainingTokens := remT, policyBits := 0 }
  else if i.curTokens + i.reqTokens > i.maxTokens then
    { admitted := false, status := .rejectTokens, httpStatus := 429, retryAfterSecs := 1,
      nextSessions := i.curSessions, nextBytes := i.curBytes, nextTokens := i.curTokens,
      remainingSessions := remS, remainingBytes := remB, remainingTokens := remT, policyBits := 0 }
  else
    let ns := i.curSessions + i.reqSessions
    let nb := i.curBytes + i.reqBytes
    let nt := i.curTokens + i.reqTokens
    { admitted := true, status := .admit, httpStatus := 200, retryAfterSecs := 0,
      nextSessions := ns, nextBytes := nb, nextTokens := nt,
      remainingSessions := i.maxSessions - ns,
      remainingBytes := i.maxBytes - nb,
      remainingTokens := i.maxTokens - nt,
      policyBits := 0 }

def releaseTenantQuota (i : ReleaseInput) : ReleaseDecision :=
  let clS := i.relSessions > i.curSessions
  let clB := i.relBytes > i.curBytes
  let clT := i.relTokens > i.curTokens
  { nextSessions := i.curSessions - i.relSessions,
    nextBytes := i.curBytes - i.relBytes,
    nextTokens := i.curTokens - i.relTokens,
    underflowClamped := clS || clB || clT,
    policyBits := 0 }

def classifySignalLatch (cur : SignalLatchState) (incoming : Nat) : SignalDecision :=
  match cur with
  | .armed =>
    if incoming == 1 then
      { nextState := .sigterm, latchedNow := true, policyBits := 0 }
    else if incoming == 2 then
      { nextState := .sigint, latchedNow := true, policyBits := 0 }
    else
      { nextState := .armed, latchedNow := false, policyBits := 0 }
  | .sigterm => { nextState := .sigterm, latchedNow := false, policyBits := 0 }
  | .sigint  => { nextState := .sigint, latchedNow := false, policyBits := 0 }

-- =========================================================================
-- 18 Mechanized Safety Theorems
-- =========================================================================

theorem oqdCapsComplete : oqdCapsAll = 31 := rfl

theorem livenessSurvivesSignalAndDrain (i : ProbeInput) (halive : i.processAlive = true) :
    (evaluateProbes i).livenessOk = true ∧ (evaluateProbes i).livenessHttpStatus = 200 := by
  unfold evaluateProbes
  rw [halive]
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  repeat (split <;> try exact ⟨rfl, rfl⟩)

theorem livenessFailsWhenProcessDead (i : ProbeInput) (hdead : i.processAlive = false) :
    (evaluateProbes i).livenessOk = false ∧
    (evaluateProbes i).livenessHttpStatus = 503 ∧
    (evaluateProbes i).readinessOk = false ∧
    (evaluateProbes i).readinessHttpStatus = 503 := by
  unfold evaluateProbes
  rw [hdead]
  simp

theorem readinessReadyWhenAllInvariantsHold (i : ProbeInput)
    (ha : i.processAlive = true)
    (hs : i.signalState = .armed)
    (hd : i.drainState = .active)
    (hl : i.writerLockHeld = true)
    (hb : i.bankConservationOk = true) :
    (evaluateProbes i).readinessOk = true ∧
    (evaluateProbes i).readinessHttpStatus = 200 ∧
    (evaluateProbes i).probeStatus = .ready := by
  unfold evaluateProbes
  rw [ha, hs, hd, hl, hb]
  simp

theorem signalDropsReadinessAndTriggersAutoDrain (i : ProbeInput)
    (ha : i.processAlive = true)
    (hs : i.signalState ≠ .armed)
    (hd : i.drainState = .active) :
    (evaluateProbes i).livenessHttpStatus = 200 ∧
    (evaluateProbes i).readinessOk = false ∧
    (evaluateProbes i).readinessHttpStatus = 503 ∧
    (evaluateProbes i).probeStatus = .notReadySignal ∧
    (evaluateProbes i).shouldTriggerAutoDrain = true := by
  unfold evaluateProbes
  cases hsig : i.signalState with
  | armed => exact absurd hsig hs
  | sigterm =>
    rw [ha, hd]
    simp
  | sigint =>
    rw [ha, hd]
    simp

theorem drainingDropsReadinessWithoutRetriggering (i : ProbeInput)
    (ha : i.processAlive = true)
    (hs : i.signalState = .armed)
    (hd : i.drainState ≠ .active) :
    (evaluateProbes i).livenessHttpStatus = 200 ∧
    (evaluateProbes i).readinessOk = false ∧
    (evaluateProbes i).readinessHttpStatus = 503 ∧
    (evaluateProbes i).probeStatus = .notReadyDraining ∧
    (evaluateProbes i).shouldTriggerAutoDrain = false := by
  unfold evaluateProbes
  cases hdr : i.drainState with
  | active => exact absurd hdr hd
  | draining =>
    rw [ha, hs]
    simp
  | sealed =>
    rw [ha, hs]
    simp
  | stopped =>
    rw [ha, hs]
    simp

theorem unlockedDropsReadiness (i : ProbeInput)
    (ha : i.processAlive = true)
    (hs : i.signalState = .armed)
    (hd : i.drainState = .active)
    (hl : i.writerLockHeld = false) :
    (evaluateProbes i).readinessOk = false ∧
    (evaluateProbes i).readinessHttpStatus = 503 ∧
    (evaluateProbes i).probeStatus = .notReadyUnlocked := by
  unfold evaluateProbes
  rw [ha, hs, hd, hl]
  simp

theorem bankConservationViolationDropsReadiness (i : ProbeInput)
    (ha : i.processAlive = true)
    (hs : i.signalState = .armed)
    (hd : i.drainState = .active)
    (hl : i.writerLockHeld = true)
    (hb : i.bankConservationOk = false) :
    (evaluateProbes i).readinessOk = false ∧
    (evaluateProbes i).readinessHttpStatus = 503 ∧
    (evaluateProbes i).probeStatus = .notReadyDegraded := by
  unfold evaluateProbes
  rw [ha, hs, hd, hl, hb]
  simp

theorem probePolicyBitsAlwaysZero (i : ProbeInput) :
    (evaluateProbes i).policyBits = 0 := by
  unfold evaluateProbes
  repeat (split <;> try rfl)

theorem zeroTenantFailClosedForbidden (i : QuotaInput) (ht : i.tenantDomain = 0) :
    (admitTenantQuota i).admitted = false ∧
    (admitTenantQuota i).httpStatus = 403 ∧
    (admitTenantQuota i).status = .rejectTenant := by
  unfold admitTenantQuota
  rw [ht]
  simp

theorem invalidQuotaCeilingFailClosedBadRequest (i : QuotaInput)
    (ht : i.tenantDomain ≠ 0)
    (hinv : i.maxSessions = 0 ∨ i.maxBytes = 0 ∨ i.maxTokens = 0 ∨ i.reqSessions = 0) :
    (admitTenantQuota i).admitted = false ∧
    (admitTenantQuota i).httpStatus = 400 ∧
    (admitTenantQuota i).status = .rejectInvalid := by
  unfold admitTenantQuota
  have ht0 : (i.tenantDomain == 0) = false := beq_false_of_ne ht
  rw [ht0]
  rcases hinv with h | h | h | h <;> simp [h]

theorem drainingOrSignalRejectsQuotaUnavailable (i : QuotaInput)
    (ht : i.tenantDomain ≠ 0)
    (hms : i.maxSessions ≠ 0)
    (hmb : i.maxBytes ≠ 0)
    (hmt : i.maxTokens ≠ 0)
    (hrs : i.reqSessions ≠ 0)
    (hunavail : i.signalState ≠ .armed ∨ i.drainState ≠ .active ∨ i.writerLockHeld = false) :
    (admitTenantQuota i).admitted = false ∧
    (admitTenantQuota i).httpStatus = 503 ∧
    (admitTenantQuota i).retryAfterSecs = 5 := by
  unfold admitTenantQuota
  have ht0 : (i.tenantDomain == 0) = false := beq_false_of_ne ht
  have hms0 : (i.maxSessions == 0) = false := beq_false_of_ne hms
  have hmb0 : (i.maxBytes == 0) = false := beq_false_of_ne hmb
  have hmt0 : (i.maxTokens == 0) = false := beq_false_of_ne hmt
  have hrs0 : (i.reqSessions == 0) = false := beq_false_of_ne hrs
  rw [ht0, hms0, hmb0, hmt0, hrs0]
  rcases hunavail with hs | hd | hl
  · have : (i.signalState != .armed) = true := bne_iff_ne.mpr hs
    simp [this]
  · have : (i.drainState != .active) = true := bne_iff_ne.mpr hd
    simp [this]
  · simp [hl]

theorem sessionOverflowRejectsTooManyRequests (i : QuotaInput)
    (ht : i.tenantDomain ≠ 0)
    (hms : i.maxSessions ≠ 0) (hmb : i.maxBytes ≠ 0) (hmt : i.maxTokens ≠ 0) (hrs : i.reqSessions ≠ 0)
    (hs : i.signalState = .armed) (hd : i.drainState = .active) (hl : i.writerLockHeld = true)
    (hov : i.curSessions + i.reqSessions > i.maxSessions) :
    (admitTenantQuota i).admitted = false ∧
    (admitTenantQuota i).httpStatus = 429 ∧
    (admitTenantQuota i).status = .rejectSessions ∧
    (admitTenantQuota i).nextSessions = i.curSessions ∧
    (admitTenantQuota i).retryAfterSecs > 0 := by
  unfold admitTenantQuota
  have ht0 : (i.tenantDomain == 0) = false := beq_false_of_ne ht
  have hms0 : (i.maxSessions == 0) = false := beq_false_of_ne hms
  have hmb0 : (i.maxBytes == 0) = false := beq_false_of_ne hmb
  have hmt0 : (i.maxTokens == 0) = false := beq_false_of_ne hmt
  have hrs0 : (i.reqSessions == 0) = false := beq_false_of_ne hrs
  rw [ht0, hms0, hmb0, hmt0, hrs0, hs, hd, hl]
  simp [hov]

theorem byteOverflowRejectsTooManyRequests (i : QuotaInput)
    (ht : i.tenantDomain ≠ 0)
    (hms : i.maxSessions ≠ 0) (hmb : i.maxBytes ≠ 0) (hmt : i.maxTokens ≠ 0) (hrs : i.reqSessions ≠ 0)
    (hs : i.signalState = .armed) (hd : i.drainState = .active) (hl : i.writerLockHeld = true)
    (hsok : ¬ (i.curSessions + i.reqSessions > i.maxSessions))
    (hov : i.curBytes + i.reqBytes > i.maxBytes) :
    (admitTenantQuota i).admitted = false ∧
    (admitTenantQuota i).httpStatus = 429 ∧
    (admitTenantQuota i).status = .rejectBytes ∧
    (admitTenantQuota i).nextBytes = i.curBytes ∧
    (admitTenantQuota i).retryAfterSecs > 0 := by
  unfold admitTenantQuota
  have ht0 : (i.tenantDomain == 0) = false := beq_false_of_ne ht
  have hms0 : (i.maxSessions == 0) = false := beq_false_of_ne hms
  have hmb0 : (i.maxBytes == 0) = false := beq_false_of_ne hmb
  have hmt0 : (i.maxTokens == 0) = false := beq_false_of_ne hmt
  have hrs0 : (i.reqSessions == 0) = false := beq_false_of_ne hrs
  rw [ht0, hms0, hmb0, hmt0, hrs0, hs, hd, hl]
  simp [hsok, hov]

theorem tokenOverflowRejectsTooManyRequests (i : QuotaInput)
    (ht : i.tenantDomain ≠ 0)
    (hms : i.maxSessions ≠ 0) (hmb : i.maxBytes ≠ 0) (hmt : i.maxTokens ≠ 0) (hrs : i.reqSessions ≠ 0)
    (hs : i.signalState = .armed) (hd : i.drainState = .active) (hl : i.writerLockHeld = true)
    (hsok : ¬ (i.curSessions + i.reqSessions > i.maxSessions))
    (hbok : ¬ (i.curBytes + i.reqBytes > i.maxBytes))
    (hov : i.curTokens + i.reqTokens > i.maxTokens) :
    (admitTenantQuota i).admitted = false ∧
    (admitTenantQuota i).httpStatus = 429 ∧
    (admitTenantQuota i).status = .rejectTokens ∧
    (admitTenantQuota i).nextTokens = i.curTokens ∧
    (admitTenantQuota i).retryAfterSecs > 0 := by
  unfold admitTenantQuota
  have ht0 : (i.tenantDomain == 0) = false := beq_false_of_ne ht
  have hms0 : (i.maxSessions == 0) = false := beq_false_of_ne hms
  have hmb0 : (i.maxBytes == 0) = false := beq_false_of_ne hmb
  have hmt0 : (i.maxTokens == 0) = false := beq_false_of_ne hmt
  have hrs0 : (i.reqSessions == 0) = false := beq_false_of_ne hrs
  rw [ht0, hms0, hmb0, hmt0, hrs0, hs, hd, hl]
  simp [hsok, hbok, hov]

theorem admittedQuotaConservesBounds (i : QuotaInput)
    (ht : i.tenantDomain ≠ 0)
    (hms : i.maxSessions ≠ 0) (hmb : i.maxBytes ≠ 0) (hmt : i.maxTokens ≠ 0) (hrs : i.reqSessions ≠ 0)
    (hs : i.signalState = .armed) (hd : i.drainState = .active) (hl : i.writerLockHeld = true)
    (hsok : i.curSessions + i.reqSessions ≤ i.maxSessions)
    (hbok : i.curBytes + i.reqBytes ≤ i.maxBytes)
    (htok : i.curTokens + i.reqTokens ≤ i.maxTokens) :
    let d := admitTenantQuota i
    d.admitted = true ∧
    d.httpStatus = 200 ∧
    d.nextSessions + d.remainingSessions = i.maxSessions ∧
    d.nextBytes + d.remainingBytes = i.maxBytes ∧
    d.nextTokens + d.remainingTokens = i.maxTokens ∧
    d.policyBits = 0 := by
  dsimp only
  unfold admitTenantQuota
  have ht0 : (i.tenantDomain == 0) = false := beq_false_of_ne ht
  have hms0 : (i.maxSessions == 0) = false := beq_false_of_ne hms
  have hmb0 : (i.maxBytes == 0) = false := beq_false_of_ne hmb
  have hmt0 : (i.maxTokens == 0) = false := beq_false_of_ne hmt
  have hrs0 : (i.reqSessions == 0) = false := beq_false_of_ne hrs
  have hns : ¬ (i.curSessions + i.reqSessions > i.maxSessions) := Nat.not_lt.mpr hsok
  have hnb : ¬ (i.curBytes + i.reqBytes > i.maxBytes) := Nat.not_lt.mpr hbok
  have hnt : ¬ (i.curTokens + i.reqTokens > i.maxTokens) := Nat.not_lt.mpr htok
  rw [ht0, hms0, hmb0, hmt0, hrs0, hs, hd, hl]
  simp only [Bool.false_eq_true, Bool.or_false, bne_self_eq_false, Bool.not_true, ↓reduceIte,
             hns, hnb, hnt]
  exact ⟨trivial, trivial, Nat.add_sub_of_le hsok, Nat.add_sub_of_le hbok, Nat.add_sub_of_le htok, trivial⟩

theorem releaseQuotaMonotoneNoUnderflow (i : ReleaseInput) :
    let d := releaseTenantQuota i
    d.nextSessions ≤ i.curSessions ∧
    d.nextBytes ≤ i.curBytes ∧
    d.nextTokens ≤ i.curTokens ∧
    d.policyBits = 0 := by
  exact ⟨Nat.sub_le _ _, Nat.sub_le _ _, Nat.sub_le _ _, rfl⟩

theorem signalLatchMonotoneSticky (cur : SignalLatchState) (incoming : Nat)
    (hlatched : cur ≠ .armed) :
    (classifySignalLatch cur incoming).nextState = cur ∧
    (classifySignalLatch cur incoming).latchedNow = false ∧
    (classifySignalLatch cur incoming).policyBits = 0 := by
  cases cur with
  | armed => exact absurd rfl hlatched
  | sigterm => exact ⟨rfl, rfl, rfl⟩
  | sigint => exact ⟨rfl, rfl, rfl⟩

end Kontinuum.EmmuObservabilityQuotaDrainSafety

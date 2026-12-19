-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0136:
--   EMMU Tamper-Evident FIPS SHA Hash-Chained Operational Audit Trail &
--   Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload
--   (`Runtime.emmu +audit-chain-policy-reload`).
--
-- Mirrors the Plane-1 pure-C11 single-source contract in
-- `csrc/include/kont_emmu_audit_chain_policy_reload.h`.
-- Strictly zero digits in module, type, function, and theorem identifiers.

namespace EmmuAuditChainPolicyReloadSafety

def minAuditBytes : Nat := 256
def maxSessionsCap : Nat := 1048576
def maxBytesCap : Nat := 1125899906842624
def maxTokensCap : Nat := 1099511627776
def maxAuditBytesCap : Nat := 1099511627776

def eventKindMin : Nat := 1
def eventKindMax : Nat := 6

def httpOk : Nat := 200
def httpBadRequest : Nat := 400
def httpConflict : Nat := 409
def httpUnprocessable : Nat := 422

inductive VerifyStatus where
  | ok
  | seqGap
  | prevMismatch
  | hashTamper
  | invalid
  deriving DecidableEq, Repr

structure VerifyDecision where
  valid : Bool
  status : VerifyStatus
  httpStatus : Nat
  policyBits : Nat
  nextExpectedSeq : Nat
  deriving DecidableEq, Repr

def verifyChainLink
    (expectedSeq : Nat)
    (entrySeq : Nat)
    (eventKind : Nat)
    (prevHashMatch : Bool)
    (recomputedHashMatch : Bool) : VerifyDecision :=
  if expectedSeq == 0 || eventKind < eventKindMin || eventKind > eventKindMax then
    { valid := false, status := .invalid, httpStatus := httpUnprocessable,
      policyBits := 0, nextExpectedSeq := expectedSeq }
  else if entrySeq != expectedSeq then
    { valid := false, status := .seqGap, httpStatus := httpUnprocessable,
      policyBits := 0, nextExpectedSeq := expectedSeq }
  else if !prevHashMatch then
    { valid := false, status := .prevMismatch, httpStatus := httpUnprocessable,
      policyBits := 0, nextExpectedSeq := expectedSeq }
  else if !recomputedHashMatch then
    { valid := false, status := .hashTamper, httpStatus := httpUnprocessable,
      policyBits := 0, nextExpectedSeq := expectedSeq }
  else
    { valid := true, status := .ok, httpStatus := httpOk,
      policyBits := 0, nextExpectedSeq := expectedSeq + 1 }

structure RotateDecision where
  shouldRotate : Bool
  invalid : Bool
  policyBits : Nat
  nextFileBytes : Nat
  nextRotations : Nat
  deriving DecidableEq, Repr

def planAuditRotation
    (curBytes : Nat)
    (entryBytes : Nat)
    (maxAuditBytes : Nat)
    (curRotations : Nat) : RotateDecision :=
  if entryBytes == 0 || maxAuditBytes < minAuditBytes then
    { shouldRotate := false, invalid := true, policyBits := 0,
      nextFileBytes := curBytes, nextRotations := curRotations }
  else if curBytes > 0 && curBytes + entryBytes > maxAuditBytes then
    { shouldRotate := true, invalid := false, policyBits := 0,
      nextFileBytes := entryBytes, nextRotations := curRotations + 1 }
  else
    { shouldRotate := false, invalid := false, policyBits := 0,
      nextFileBytes := curBytes + entryBytes, nextRotations := curRotations }

inductive ReloadStatus where
  | applied
  | staleEpoch
  | invalidLimits
  deriving DecidableEq, Repr

structure PolicyLimits where
  epoch : Nat
  maxSessions : Nat
  maxBytes : Nat
  maxTokens : Nat
  maxAuditBytes : Nat
  deriving DecidableEq, Repr

structure ReloadDecision where
  applied : Bool
  status : ReloadStatus
  httpStatus : Nat
  policyBits : Nat
  effective : PolicyLimits
  deriving DecidableEq, Repr

def limitsValid (p : PolicyLimits) : Bool :=
  (p.maxSessions > 0) && (p.maxSessions <= maxSessionsCap) &&
  (p.maxBytes > 0) && (p.maxBytes <= maxBytesCap) &&
  (p.maxTokens > 0) && (p.maxTokens <= maxTokensCap) &&
  (p.maxAuditBytes >= minAuditBytes) && (p.maxAuditBytes <= maxAuditBytesCap)

def validatePolicyReload (cur : PolicyLimits) (cand : PolicyLimits) : ReloadDecision :=
  if !limitsValid cand then
    { applied := false, status := .invalidLimits, httpStatus := httpBadRequest,
      policyBits := 0, effective := cur }
  else if cand.epoch <= cur.epoch then
    { applied := false, status := .staleEpoch, httpStatus := httpConflict,
      policyBits := 0, effective := cur }
  else
    { applied := true, status := .applied, httpStatus := httpOk,
      policyBits := 0, effective := cand }

structure SighupDecision where
  pendingReload : Bool
  policyBits : Nat
  nextSeenCount : Nat
  deltaSignals : Nat
  deriving DecidableEq, Repr

def classifySighupLatch (prevSeen : Nat) (curCount : Nat) : SighupDecision :=
  if curCount > prevSeen then
    { pendingReload := true, policyBits := 0,
      nextSeenCount := curCount, deltaSignals := curCount - prevSeen }
  else
    { pendingReload := false, policyBits := 0,
      nextSeenCount := prevSeen, deltaSignals := 0 }

-- =========================================================================
-- Section A: Hash-Chain Verification Theorems
-- =========================================================================

theorem verifyChainLinkPolicyBitsZero
    (es eq ek : Nat) (pm hm : Bool) :
    (verifyChainLink es eq ek pm hm).policyBits = 0 := by
  unfold verifyChainLink
  repeat (split <;> try rfl)

theorem verifyChainLinkRejectsZeroExpectedSeq
    (eq ek : Nat) (pm hm : Bool) :
    let d := verifyChainLink 0 eq ek pm hm
    d.valid = false ∧ d.status = .invalid ∧ d.httpStatus = httpUnprocessable := by
  simp [verifyChainLink]

theorem verifyChainLinkRejectsInvalidEventKind
    (es eq ek : Nat) (pm hm : Bool)
    (hbad : ek < eventKindMin ∨ ek > eventKindMax) :
    let d := verifyChainLink es eq ek pm hm
    d.valid = false ∧ d.status = .invalid ∧ d.httpStatus = httpUnprocessable := by
  unfold verifyChainLink
  have hcond : (es == 0 || decide (ek < eventKindMin) || decide (ek > eventKindMax)) = true := by
    cases hbad with
    | inl hlt =>
      simp [hlt]
    | inr hgt =>
      simp [hgt]
  simp [hcond]

theorem verifyChainLinkRejectsSeqGap
    (es eq ek : Nat) (pm hm : Bool)
    (hes : es > 0)
    (hlo : ek >= eventKindMin) (hhi : ek <= eventKindMax)
    (hneq : eq ≠ es) :
    let d := verifyChainLink es eq ek pm hm
    d.valid = false ∧ d.status = .seqGap ∧ d.httpStatus = httpUnprocessable := by
  have hneZero : (es == 0) = false := by
    cases es with
    | zero => contradiction
    | succ _ => rfl
  have hnotLt : ¬ (ek < eventKindMin) := Nat.not_lt.mpr hlo
  have hnotGt : ¬ (ek > eventKindMax) := Nat.not_lt.mpr hhi
  have hneqB : (eq != es) = true := by
    simp [bne_iff_ne, hneq]
  simp [verifyChainLink, hneZero, hnotLt, hnotGt, hneqB]

theorem verifyChainLinkRejectsPrevHashMismatch
    (es ek : Nat) (hm : Bool)
    (hes : es > 0)
    (hlo : ek >= eventKindMin) (hhi : ek <= eventKindMax) :
    let d := verifyChainLink es es ek false hm
    d.valid = false ∧ d.status = .prevMismatch ∧ d.httpStatus = httpUnprocessable := by
  have hneZero : (es == 0) = false := by
    cases es with
    | zero => contradiction
    | succ _ => rfl
  have hnotLt : ¬ (ek < eventKindMin) := Nat.not_lt.mpr hlo
  have hnotGt : ¬ (ek > eventKindMax) := Nat.not_lt.mpr hhi
  simp [verifyChainLink, hneZero, hnotLt, hnotGt]

theorem verifyChainLinkRejectsHashTamper
    (es ek : Nat)
    (hes : es > 0)
    (hlo : ek >= eventKindMin) (hhi : ek <= eventKindMax) :
    let d := verifyChainLink es es ek true false
    d.valid = false ∧ d.status = .hashTamper ∧ d.httpStatus = httpUnprocessable := by
  have hneZero : (es == 0) = false := by
    cases es with
    | zero => contradiction
    | succ _ => rfl
  have hnotLt : ¬ (ek < eventKindMin) := Nat.not_lt.mpr hlo
  have hnotGt : ¬ (ek > eventKindMax) := Nat.not_lt.mpr hhi
  simp [verifyChainLink, hneZero, hnotLt, hnotGt]

theorem verifyChainLinkAcceptsValidLink
    (es ek : Nat)
    (hes : es > 0)
    (hlo : ek >= eventKindMin) (hhi : ek <= eventKindMax) :
    let d := verifyChainLink es es ek true true
    d.valid = true ∧ d.status = .ok ∧ d.httpStatus = httpOk ∧ d.nextExpectedSeq = es + 1 := by
  have hneZero : (es == 0) = false := by
    cases es with
    | zero => contradiction
    | succ _ => rfl
  have hnotLt : ¬ (ek < eventKindMin) := Nat.not_lt.mpr hlo
  have hnotGt : ¬ (ek > eventKindMax) := Nat.not_lt.mpr hhi
  simp [verifyChainLink, hneZero, hnotLt, hnotGt]

theorem verifyChainLinkValidIffHttpOk
    (es eq ek : Nat) (pm hm : Bool) :
    (verifyChainLink es eq ek pm hm).valid = true ↔
    (verifyChainLink es eq ek pm hm).httpStatus = httpOk := by
  unfold verifyChainLink
  split
  · simp [httpOk, httpUnprocessable]
  · split
    · simp [httpOk, httpUnprocessable]
    · split
      · simp [httpOk, httpUnprocessable]
      · split
        · simp [httpOk, httpUnprocessable]
        · simp [httpOk]

-- =========================================================================
-- Section B: Atomic Audit Rotation Theorems
-- =========================================================================

theorem planAuditRotationPolicyBitsZero
    (cb eb mb rot : Nat) :
    (planAuditRotation cb eb mb rot).policyBits = 0 := by
  unfold planAuditRotation
  repeat (split <;> try rfl)

theorem planAuditRotationRejectsInvalidInput
    (cb eb mb rot : Nat)
    (hbad : eb = 0 ∨ mb < minAuditBytes) :
    let d := planAuditRotation cb eb mb rot
    d.invalid = true ∧ d.shouldRotate = false ∧ d.nextRotations = rot := by
  unfold planAuditRotation
  have hcond : (eb == 0 || decide (mb < minAuditBytes)) = true := by
    cases hbad with
    | inl hz => simp [hz]
    | inr hlt => simp [hlt]
  simp [hcond]

theorem planAuditRotationTriggersOnThresholdBreach
    (cb eb mb rot : Nat)
    (hcb : cb > 0) (heb : eb > 0) (hmb : mb >= minAuditBytes)
    (hbreach : cb + eb > mb) :
    let d := planAuditRotation cb eb mb rot
    d.invalid = false ∧ d.shouldRotate = true ∧
    d.nextFileBytes = eb ∧ d.nextRotations = rot + 1 := by
  have hebNz : (eb == 0) = false := by
    cases eb with
    | zero => contradiction
    | succ _ => rfl
  have hnotLt : ¬ (mb < minAuditBytes) := Nat.not_lt.mpr hmb
  simp [planAuditRotation, hebNz, hnotLt, hcb, hbreach]

theorem planAuditRotationPreservesCountWithoutBreach
    (cb eb mb rot : Nat)
    (heb : eb > 0) (hmb : mb >= minAuditBytes)
    (hfit : cb + eb <= mb) :
    let d := planAuditRotation cb eb mb rot
    d.invalid = false ∧ d.shouldRotate = false ∧
    d.nextFileBytes = cb + eb ∧ d.nextRotations = rot := by
  have hebNz : (eb == 0) = false := by
    cases eb with
    | zero => contradiction
    | succ _ => rfl
  have hnotLt : ¬ (mb < minAuditBytes) := Nat.not_lt.mpr hmb
  have hnotGt : ¬ (cb + eb > mb) := Nat.not_lt.mpr hfit
  simp [planAuditRotation, hebNz, hnotLt, hnotGt]

-- =========================================================================
-- Section C: Zero-Downtime Policy Hot-Reload Theorems
-- =========================================================================

theorem validatePolicyReloadPolicyBitsZero
    (cur cand : PolicyLimits) :
    (validatePolicyReload cur cand).policyBits = 0 := by
  unfold validatePolicyReload
  repeat (split <;> try rfl)

theorem validatePolicyReloadRejectsInvalidLimitsPreservesActive
    (cur cand : PolicyLimits)
    (hbad : limitsValid cand = false) :
    let d := validatePolicyReload cur cand
    d.applied = false ∧ d.status = .invalidLimits ∧
    d.httpStatus = httpBadRequest ∧ d.effective = cur := by
  simp [validatePolicyReload, hbad]

theorem validatePolicyReloadRejectsStaleEpochPreservesActive
    (cur cand : PolicyLimits)
    (hok : limitsValid cand = true)
    (hstale : cand.epoch <= cur.epoch) :
    let d := validatePolicyReload cur cand
    d.applied = false ∧ d.status = .staleEpoch ∧
    d.httpStatus = httpConflict ∧ d.effective = cur := by
  simp [validatePolicyReload, hok, hstale]

theorem validatePolicyReloadAppliesValidStrictlyMonotoneEpoch
    (cur cand : PolicyLimits)
    (hok : limitsValid cand = true)
    (hgt : cand.epoch > cur.epoch) :
    let d := validatePolicyReload cur cand
    d.applied = true ∧ d.status = .applied ∧
    d.httpStatus = httpOk ∧ d.effective = cand := by
  have hnotLe : ¬ (cand.epoch <= cur.epoch) := Nat.not_le.mpr hgt
  simp [validatePolicyReload, hok, hnotLe]

-- =========================================================================
-- Section D: Async-Signal-Safe POSIX SIGHUP Latch Theorems
-- =========================================================================

theorem classifySighupLatchPolicyBitsZero
    (prevSeen curCount : Nat) :
    (classifySighupLatch prevSeen curCount).policyBits = 0 := by
  unfold classifySighupLatch
  split <;> rfl

theorem classifySighupLatchMonotoneNonRegressing
    (prevSeen curCount : Nat) :
    let d := classifySighupLatch prevSeen curCount
    d.nextSeenCount >= prevSeen ∧
    (curCount > prevSeen → d.pendingReload = true ∧ d.deltaSignals = curCount - prevSeen) ∧
    (curCount <= prevSeen → d.pendingReload = false ∧ d.deltaSignals = 0) := by
  unfold classifySighupLatch
  by_cases h : curCount > prevSeen
  · simp [h, Nat.le_of_lt h]
  · have hle : curCount <= prevSeen := Nat.not_lt.mp h
    simp [h, hle]

end EmmuAuditChainPolicyReloadSafety

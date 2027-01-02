/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  ADR-0182 Formal Proof Module (30 public theorems, zero private theorems,
  zero unchecked assumptions, zero digits in theorem names):
    1. Ascent Stratified Traffic Governance & Canary Eligibility Oracle (REQ-JPROTO-106)
    2. Whole-Document Canonical GDN Algebraic Cartridge Sealing (REQ-JPROTO-107)
    3. Wave-Four/Five Pure-Scheme EMMU-KV Digest, Ticket & NaN/Inf Guards (REQ-JPROTO-108)
    4. Complete Atomic Persistent Writer Closure across Server & Residency (REQ-JPROTO-109)
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace KontinuumAscentTrafficGovernanceCanonicalCartridgeSealingAndAtomicResidencyHardening

-- ============================================================================
-- Part 1: Ascent Stratified Canary Target Eligibility & Lane Governance
-- ============================================================================

structure CanaryNodeState where
  inPool : Bool
  targetMatch : Bool
  draining : Bool
  drained : Bool
  sleeping : Bool
  quarantined : Bool
  probeHealthy : Bool
  deriving DecidableEq

def nodeCanaryBlocked (s : CanaryNodeState) : Bool :=
  s.draining || s.drained || s.sleeping || s.quarantined || !s.probeHealthy

def nodeCanaryEligible (s : CanaryNodeState) : Bool :=
  s.inPool && s.targetMatch && !nodeCanaryBlocked s

inductive CanaryLane where
  | stable
  | affinityPinned
  | canaryReady
  | stableCanaryFallback
  deriving DecidableEq

def decideCanaryLane (canaryActive stickyPinned hasEligible : Bool) : CanaryLane :=
  if !canaryActive then CanaryLane.stable
  else if stickyPinned then CanaryLane.affinityPinned
  else if hasEligible then CanaryLane.canaryReady
  else CanaryLane.stableCanaryFallback

theorem canary_blocked_if_draining (s : CanaryNodeState) (h : s.draining = true) :
    nodeCanaryEligible s = false := by
  simp [nodeCanaryEligible, nodeCanaryBlocked, h]

theorem canary_blocked_if_drained (s : CanaryNodeState) (h : s.drained = true) :
    nodeCanaryEligible s = false := by
  simp [nodeCanaryEligible, nodeCanaryBlocked, h]

theorem canary_blocked_if_sleeping (s : CanaryNodeState) (h : s.sleeping = true) :
    nodeCanaryEligible s = false := by
  simp [nodeCanaryEligible, nodeCanaryBlocked, h]

theorem canary_blocked_if_quarantined (s : CanaryNodeState) (h : s.quarantined = true) :
    nodeCanaryEligible s = false := by
  simp [nodeCanaryEligible, nodeCanaryBlocked, h]

theorem canary_blocked_if_probe_unhealthy (s : CanaryNodeState) (h : s.probeHealthy = false) :
    nodeCanaryEligible s = false := by
  simp [nodeCanaryEligible, nodeCanaryBlocked, h]

theorem canary_eligible_requires_healthy_unblocked_match (s : CanaryNodeState)
    (h : nodeCanaryEligible s = true) :
    s.inPool = true ∧ s.targetMatch = true ∧ s.draining = false ∧
    s.drained = false ∧ s.sleeping = false ∧ s.quarantined = false ∧ s.probeHealthy = true := by
  cases s with
  | mk ip tm dg dd sl q ph =>
    cases ip <;> cases tm <;> cases dg <;> cases dd <;> cases sl <;> cases q <;> cases ph <;>
      simp [nodeCanaryEligible, nodeCanaryBlocked] at h ⊢

theorem lane_stable_when_canary_inactive (sticky hasElig : Bool) :
    decideCanaryLane false sticky hasElig = CanaryLane.stable := by
  simp [decideCanaryLane]

theorem lane_affinity_overrides_canary_when_sticky (hasElig : Bool) :
    decideCanaryLane true true hasElig = CanaryLane.affinityPinned := by
  simp [decideCanaryLane]

theorem lane_canary_ready_requires_active_nonsticky_eligible (a s e : Bool)
    (h : decideCanaryLane a s e = CanaryLane.canaryReady) :
    a = true ∧ s = false ∧ e = true := by
  cases a <;> cases s <;> cases e <;> simp [decideCanaryLane] at h ⊢

theorem lane_fallback_when_active_nonsticky_ineligible :
    decideCanaryLane true false false = CanaryLane.stableCanaryFallback := by
  simp [decideCanaryLane]

theorem lane_ready_and_fallback_disjoint (a s e : Bool) :
    ¬ (decideCanaryLane a s e = CanaryLane.canaryReady ∧
       decideCanaryLane a s e = CanaryLane.stableCanaryFallback) := by
  intro h
  have eq := h.1.symm.trans h.2
  cases eq

-- ============================================================================
-- Part 2: Ascent Priority / Fairness Admission & Bounded Tenant Buckets
-- ============================================================================

inductive ReqPriority where
  | critical
  | standard
  | sheddable
  deriving DecidableEq

inductive AdmitOutcome where
  | admitted
  | rejectBounds
  | rejectRateLimit
  | rejectPriorityShed
  deriving DecidableEq

def decideTrafficAdmission (prio : ReqPriority) (hasToken overShed forbidCrit boundsOk : Bool) :
    AdmitOutcome :=
  if !boundsOk then AdmitOutcome.rejectBounds
  else if !hasToken then AdmitOutcome.rejectRateLimit
  else if prio == ReqPriority.critical && forbidCrit then AdmitOutcome.admitted
  else if prio == ReqPriority.sheddable && overShed then AdmitOutcome.rejectPriorityShed
  else AdmitOutcome.admitted

theorem critical_never_priority_shed (hasToken overShed forbidCrit boundsOk : Bool) :
    decideTrafficAdmission ReqPriority.critical hasToken overShed forbidCrit boundsOk ≠
      AdmitOutcome.rejectPriorityShed := by
  cases hasToken <;> cases overShed <;> cases forbidCrit <;> cases boundsOk <;>
    simp [decideTrafficAdmission]

theorem standard_never_priority_shed (hasToken overShed forbidCrit boundsOk : Bool) :
    decideTrafficAdmission ReqPriority.standard hasToken overShed forbidCrit boundsOk ≠
      AdmitOutcome.rejectPriorityShed := by
  cases hasToken <;> cases overShed <;> cases forbidCrit <;> cases boundsOk <;>
    simp [decideTrafficAdmission]

theorem invalid_bounds_always_rejected (prio : ReqPriority) (hasToken overShed forbidCrit : Bool) :
    decideTrafficAdmission prio hasToken overShed forbidCrit false = AdmitOutcome.rejectBounds := by
  simp [decideTrafficAdmission]

theorem rate_limit_takes_precedence_over_priority_shed (prio : ReqPriority) (overShed forbidCrit : Bool) :
    decideTrafficAdmission prio false overShed forbidCrit true = AdmitOutcome.rejectRateLimit := by
  simp [decideTrafficAdmission]

theorem sheddable_overload_triggers_priority_shed (forbidCrit : Bool) :
    decideTrafficAdmission ReqPriority.sheddable true true forbidCrit true =
      AdmitOutcome.rejectPriorityShed := by
  simp [decideTrafficAdmission]

def prunedBucketCount (cur cap drop : Nat) : Nat :=
  if cur ≥ cap then cur - drop else cur

theorem tenant_bucket_prune_maintains_bound (cur cap drop : Nat)
    (hcur : cur ≤ cap) (hdrop : drop ≥ 1) (hcap : cap ≥ 1) :
    prunedBucketCount cur cap drop + 1 ≤ cap := by
  unfold prunedBucketCount
  split
  · omega
  · omega

-- ============================================================================
-- Part 3: Whole-Document Canonical GDN Algebraic Cartridge Sealing
-- ============================================================================

structure CartridgeVerifyState where
  topKeyCount : Nat
  keysAllowlisted : Bool
  rawCanonicalParity : Bool
  outerSealMatches : Bool
  innerIntegrityOk : Bool

def cartridgeLoadAdmitted (c : CartridgeVerifyState) : Bool :=
  (c.topKeyCount == 14) && c.keysAllowlisted && c.rawCanonicalParity &&
  c.outerSealMatches && c.innerIntegrityOk

theorem cartridge_rejects_wrong_top_key_count (c : CartridgeVerifyState)
    (h : c.topKeyCount ≠ 14) :
    cartridgeLoadAdmitted c = false := by
  simp [cartridgeLoadAdmitted, h]

theorem cartridge_rejects_unknown_top_keys (c : CartridgeVerifyState)
    (h : c.keysAllowlisted = false) :
    cartridgeLoadAdmitted c = false := by
  simp [cartridgeLoadAdmitted, h]

theorem cartridge_rejects_raw_canonical_mismatch (c : CartridgeVerifyState)
    (h : c.rawCanonicalParity = false) :
    cartridgeLoadAdmitted c = false := by
  simp [cartridgeLoadAdmitted, h]

theorem cartridge_admitted_implies_every_byte_sealed (c : CartridgeVerifyState)
    (h : cartridgeLoadAdmitted c = true) :
    c.topKeyCount = 14 ∧ c.keysAllowlisted = true ∧ c.rawCanonicalParity = true ∧
    c.outerSealMatches = true ∧ c.innerIntegrityOk = true := by
  cases c with
  | mk k al rp os ii =>
    cases al <;> cases rp <;> cases os <;> cases ii <;>
      simp [cartridgeLoadAdmitted] at h ⊢
    exact h

-- ============================================================================
-- Part 4: Wave-Four/Five Pure-Scheme EMMU-KV Digest, Ticket & NaN/Inf Guards
-- ============================================================================

def exactUnsignedBound (v cap : Nat) : Bool :=
  decide (v ≤ cap)

def ticketAcquireNext (cur cap : Nat) : Option Nat :=
  if cur < cap then some (cur + 1) else none

def idwrGuardInputs (allFinite allNonneg : Bool) : Bool :=
  allFinite && allNonneg

theorem unsigned_bound_rejects_overflow (v cap : Nat) (h : v > cap) :
    exactUnsignedBound v cap = false := by
  unfold exactUnsignedBound
  simp [Nat.not_le.mpr h]

theorem unsigned_bound_prevents_aliasing (a b cap : Nat)
    (ha : exactUnsignedBound a cap = true) (hb : exactUnsignedBound b cap = true)
    (hmod : a % (cap + 1) = b % (cap + 1)) :
    a = b := by
  unfold exactUnsignedBound at ha hb
  have ha' : a < cap + 1 := Nat.lt_succ_of_le (of_decide_eq_true ha)
  have hb' : b < cap + 1 := Nat.lt_succ_of_le (of_decide_eq_true hb)
  rw [Nat.mod_eq_of_lt ha', Nat.mod_eq_of_lt hb'] at hmod
  exact hmod

theorem ticket_acquire_fail_closed_at_cap (cap : Nat) :
    ticketAcquireNext cap cap = none := by
  simp [ticketAcquireNext]

theorem ticket_acquire_preserves_cap (cur cap nxt : Nat)
    (h : ticketAcquireNext cur cap = some nxt) :
    nxt ≤ cap := by
  unfold ticketAcquireNext at h
  split at h
  · injection h with heq
    omega
  · cases h

theorem idwr_guard_rejects_nonfinite_or_negative (f n : Bool)
    (h : f = false ∨ n = false) :
    idwrGuardInputs f n = false := by
  rcases h with hf | hn <;> simp [idwrGuardInputs, *]

-- ============================================================================
-- Part 5: Complete Atomic Persistent Writer Closure
-- ============================================================================

structure AtomicWriteOutcome where
  tempCreated : Bool
  flushed : Bool
  renamed : Bool
  finallyCleaned : Bool

def atomicTempRemains (o : AtomicWriteOutcome) : Bool :=
  o.tempCreated && !o.renamed && !o.finallyCleaned

def atomicReaderSeesPartial (o : AtomicWriteOutcome) : Bool :=
  o.renamed && !o.flushed

theorem atomic_write_zero_orphans_on_rename (tc fl fc : Bool) :
    atomicTempRemains { tempCreated := tc, flushed := fl, renamed := true, finallyCleaned := fc } = false := by
  simp [atomicTempRemains]

theorem atomic_write_zero_orphans_on_cleanup (tc fl rn : Bool) :
    atomicTempRemains { tempCreated := tc, flushed := fl, renamed := rn, finallyCleaned := true } = false := by
  simp [atomicTempRemains]

theorem atomic_write_flushed_rename_never_partial (tc rn fc : Bool) :
    atomicReaderSeesPartial { tempCreated := tc, flushed := true, renamed := rn, finallyCleaned := fc } = false := by
  simp [atomicReaderSeesPartial]

theorem atomic_write_failed_rename_never_partial (tc fl fc : Bool) :
    atomicReaderSeesPartial { tempCreated := tc, flushed := fl, renamed := false, finallyCleaned := fc } = false := by
  simp [atomicReaderSeesPartial]

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverHttpPlaneEmmuFbiServingSafetyEntry
  proves: [
    unsigned_bound_rejects_overflow,
    ticket_acquire_fail_closed_at_cap,
    atomic_write_zero_orphans_on_rename,
    atomic_write_flushed_rename_never_partial
  ]

end KontinuumAscentTrafficGovernanceCanonicalCartridgeSealingAndAtomicResidencyHardening

-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0139:
--   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
--   Probe & Cloud Control-Plane Convergence (Runtime.emmu +distributed-protocol-bridge).
--
-- Zero digits in all namespaces, types, definitions, and theorem identifiers.

namespace EmmuDistributedProtocolBridgeSafety

inductive LocalityKind where
  | coldMiss
  | hotEmmuResident
  | spectralBridge
  | drainingUnavailable
  | quotaSaturated
  deriving DecidableEq, Repr

inductive ActionKind where
  | routeAny
  | routeLocal
  | routeLocalSpectral
  | routeOtherDraining
  | routeOtherQuota
  deriving DecidableEq, Repr

inductive NegotiateVerdict where
  | admit
  | rejectTenant
  | rejectProtocol
  | rejectOperation
  | rejectDraining
  | rejectQuota
  | rejectCaps
  deriving DecidableEq, Repr

inductive ExtensionVerdict where
  | admit
  | rejectSchema
  | rejectId
  | rejectParent
  | rejectCapacity
  deriving DecidableEq, Repr

structure AffinityInput where
  nodeReady            : Bool
  draining             : Bool
  checkpointResident   : Bool
  sameModelFamily      : Bool
  crossModelBridge     : Bool
  tenantMatch          : Bool
  activeInflight       : Nat
  tenantActiveSessions : Nat
  tenantMaxSessions    : Nat
  sameModelWeight      : Nat
  spectralBridgeWeight : Nat
  inflightPenalty      : Nat

structure AffinityDecision where
  httpStatus : Nat
  locality   : LocalityKind
  action     : ActionKind
  scoreMilli : Nat
  resident   : Bool
  isSleeping : Bool
  deriving DecidableEq, Repr

structure NegotiateInput where
  protocolFound       : Bool
  nodeReady           : Bool
  draining            : Bool
  tenantQuotaExceeded : Bool
  requiredCaps        : Nat
  nodeCaps            : Nat
  operationCode       : Nat
  tenantDomain        : Nat

structure NegotiateDecision where
  httpStatus  : Nat
  verdict     : NegotiateVerdict
  grantedCaps : Nat
  missingCaps : Nat
  admitted    : Bool
  deriving DecidableEq, Repr

structure ExtensionDecision where
  httpStatus : Nat
  verdict    : ExtensionVerdict
  admitted   : Bool
  deriving DecidableEq, Repr

def clampMilli (v hi : Nat) : Nat :=
  if v > hi then hi else v

def penalizedScoreMilli (baseWeight inflight penalty : Nat) : Nat :=
  let base := clampMilli baseWeight 10000
  let pen  := inflight * clampMilli penalty 10000
  base - pen

def evaluateAffinityProbe (inp : AffinityInput) : AffinityDecision :=
  if (!inp.nodeReady) || inp.draining then
    { httpStatus := 200
      locality   := .drainingUnavailable
      action     := .routeOtherDraining
      scoreMilli := 0
      resident   := false
      isSleeping := true }
  else if inp.tenantMaxSessions > 0 && inp.tenantActiveSessions >= inp.tenantMaxSessions then
    { httpStatus := 200
      locality   := .quotaSaturated
      action     := .routeOtherQuota
      scoreMilli := 0
      resident   := false
      isSleeping := false }
  else if (!inp.checkpointResident) || (!inp.tenantMatch) then
    { httpStatus := 200
      locality   := .coldMiss
      action     := .routeAny
      scoreMilli := 0
      resident   := false
      isSleeping := false }
  else if inp.sameModelFamily then
    { httpStatus := 200
      locality   := .hotEmmuResident
      action     := .routeLocal
      scoreMilli := penalizedScoreMilli inp.sameModelWeight inp.activeInflight inp.inflightPenalty
      resident   := true
      isSleeping := false }
  else if inp.crossModelBridge then
    { httpStatus := 200
      locality   := .spectralBridge
      action     := .routeLocalSpectral
      scoreMilli := penalizedScoreMilli inp.spectralBridgeWeight inp.activeInflight inp.inflightPenalty
      resident   := true
      isSleeping := false }
  else
    { httpStatus := 200
      locality   := .coldMiss
      action     := .routeAny
      scoreMilli := 0
      resident   := false
      isSleeping := false }

def opAllowedDuringDrain (opCode : Nat) : Bool :=
  opCode == 1 || opCode == 2 || opCode == 4 || opCode == 5

def opRequiresQuota (opCode : Nat) : Bool :=
  opCode == 3 || opCode == 7

def missingCapsNat (reqCaps nodeCaps : Nat) : Nat :=
  reqCaps &&& (reqCaps ^^^ (reqCaps &&& nodeCaps))

def negotiateProtocol (inp : NegotiateInput) : NegotiateDecision :=
  if inp.tenantDomain == 0 then
    { httpStatus := 403, verdict := .rejectTenant, grantedCaps := 0, missingCaps := 0, admitted := false }
  else if !inp.protocolFound then
    { httpStatus := 404, verdict := .rejectProtocol, grantedCaps := 0, missingCaps := 0, admitted := false }
  else if inp.operationCode < 1 || inp.operationCode > 7 then
    { httpStatus := 400, verdict := .rejectOperation, grantedCaps := 0, missingCaps := 0, admitted := false }
  else if ((!inp.nodeReady) || inp.draining) && (!opAllowedDuringDrain inp.operationCode) then
    { httpStatus := 503, verdict := .rejectDraining, grantedCaps := 0, missingCaps := 0, admitted := false }
  else if inp.tenantQuotaExceeded && opRequiresQuota inp.operationCode then
    { httpStatus := 429, verdict := .rejectQuota, grantedCaps := 0, missingCaps := 0, admitted := false }
  else
    let missing := missingCapsNat inp.requiredCaps inp.nodeCaps
    let granted := inp.requiredCaps &&& inp.nodeCaps
    if missing != 0 then
      { httpStatus := 422, verdict := .rejectCaps, grantedCaps := granted, missingCaps := missing, admitted := false }
    else
      { httpStatus := 200, verdict := .admit, grantedCaps := granted, missingCaps := 0, admitted := true }

def checkExtensionLoad
    (schemaValid idNonEmpty parentFound isOverwrite : Bool)
    (currentCount maxProtocols : Nat) : ExtensionDecision :=
  if !schemaValid then
    { httpStatus := 400, verdict := .rejectSchema, admitted := false }
  else if !idNonEmpty then
    { httpStatus := 400, verdict := .rejectId, admitted := false }
  else if !parentFound then
    { httpStatus := 400, verdict := .rejectParent, admitted := false }
  else if (!isOverwrite) && (maxProtocols == 0 || currentCount >= maxProtocols) then
    { httpStatus := 409, verdict := .rejectCapacity, admitted := false }
  else
    { httpStatus := 200, verdict := .admit, admitted := true }

-- Theorem 1: Draining node ALWAYS signals sleeping failover with zero score and non-resident.
theorem drainingForcesSleepingFailover (inp : AffinityInput) (h : inp.draining = true) :
    let d := evaluateAffinityProbe inp
    d.isSleeping = true ∧ d.scoreMilli = 0 ∧ d.resident = false ∧ d.locality = .drainingUnavailable := by
  simp [evaluateAffinityProbe, h]

-- Theorem 2: Unready node ALWAYS signals sleeping failover with zero score.
theorem unreadyForcesSleepingFailover (inp : AffinityInput) (h : inp.nodeReady = false) :
    let d := evaluateAffinityProbe inp
    d.isSleeping = true ∧ d.scoreMilli = 0 ∧ d.action = .routeOtherDraining := by
  simp [evaluateAffinityProbe, h]

-- Theorem 3: Saturated tenant quota steers router away with zero score and zero residency leakage.
theorem quotaSaturatedSteersPeer (inp : AffinityInput)
    (hr : inp.nodeReady = true) (hd : inp.draining = false)
    (hm : inp.tenantMaxSessions > 0) (hs : inp.tenantActiveSessions >= inp.tenantMaxSessions) :
    let d := evaluateAffinityProbe inp
    d.locality = .quotaSaturated ∧ d.action = .routeOtherQuota ∧ d.scoreMilli = 0 ∧ d.resident = false := by
  simp [evaluateAffinityProbe, hr, hd, hm, hs]

-- Theorem 4: Strict tenant boundary prevents any cross-tenant residency leakage.
theorem crossTenantZeroResidencyLeakage (inp : AffinityInput) (htm : inp.tenantMatch = false) :
    let d := evaluateAffinityProbe inp
    d.resident = false ∧ d.scoreMilli = 0 := by
  unfold evaluateAffinityProbe
  by_cases h1 : (!inp.nodeReady) || inp.draining
  · simp [h1]
  · by_cases h2 : inp.tenantMaxSessions > 0 && inp.tenantActiveSessions >= inp.tenantMaxSessions
    · simp [h1, h2]
    · simp [h1, h2, htm]

-- Theorem 5: Absent checkpoint never reports resident or positive affinity score.
theorem absentCheckpointNeverResident (inp : AffinityInput) (hcr : inp.checkpointResident = false) :
    let d := evaluateAffinityProbe inp
    d.resident = false ∧ d.scoreMilli = 0 := by
  unfold evaluateAffinityProbe
  by_cases h1 : (!inp.nodeReady) || inp.draining
  · simp [h1]
  · by_cases h2 : inp.tenantMaxSessions > 0 && inp.tenantActiveSessions >= inp.tenantMaxSessions
    · simp [h1, h2]
    · simp [h1, h2, hcr]

-- Theorem 6: Hot same-model hit yields routeLocal and resident when healthy, under quota, and tenant matches.
theorem hotSameModelRoutesLocal (inp : AffinityInput)
    (hr : inp.nodeReady = true) (hd : inp.draining = false)
    (hq : ¬(inp.tenantMaxSessions > 0 ∧ inp.tenantActiveSessions >= inp.tenantMaxSessions))
    (hcr : inp.checkpointResident = true) (htm : inp.tenantMatch = true)
    (hsf : inp.sameModelFamily = true) :
    let d := evaluateAffinityProbe inp
    d.locality = .hotEmmuResident ∧ d.action = .routeLocal ∧ d.resident = true ∧ d.isSleeping = false := by
  have hq' : ¬(0 < inp.tenantMaxSessions ∧ inp.tenantMaxSessions ≤ inp.tenantActiveSessions) := by
    intro h; exact hq ⟨h.1, h.2⟩
  simp [evaluateAffinityProbe, hr, hd, hq', hcr, htm, hsf]

-- Theorem 7: Cross-model spectral bridge hit routes local spectral when same-model is false.
theorem crossModelBridgeRoutesSpectral (inp : AffinityInput)
    (hr : inp.nodeReady = true) (hd : inp.draining = false)
    (hq : ¬(inp.tenantMaxSessions > 0 ∧ inp.tenantActiveSessions >= inp.tenantMaxSessions))
    (hcr : inp.checkpointResident = true) (htm : inp.tenantMatch = true)
    (hsf : inp.sameModelFamily = false) (hxm : inp.crossModelBridge = true) :
    let d := evaluateAffinityProbe inp
    d.locality = .spectralBridge ∧ d.action = .routeLocalSpectral ∧ d.resident = true := by
  have hq' : ¬(0 < inp.tenantMaxSessions ∧ inp.tenantMaxSessions ≤ inp.tenantActiveSessions) := by
    intro h; exact hq ⟨h.1, h.2⟩
  simp [evaluateAffinityProbe, hr, hd, hq', hcr, htm, hsf, hxm]

-- Theorem 8: Penalized score is bounded above by the clamped weight ceiling.
theorem penalizedScoreBoundedCeiling (baseWeight inflight penalty : Nat) :
    penalizedScoreMilli baseWeight inflight penalty <= 10000 := by
  unfold penalizedScoreMilli clampMilli
  dsimp only
  split <;> omega

-- Theorem 9: Higher active inflight never increases affinity score (monotonicity).
theorem inflightPenaltyMonotone (baseWeight a b penalty : Nat) (h : a <= b) :
    penalizedScoreMilli baseWeight b penalty <= penalizedScoreMilli baseWeight a penalty := by
  unfold penalizedScoreMilli
  dsimp only
  have hmul : a * clampMilli penalty 10000 <= b * clampMilli penalty 10000 :=
    Nat.mul_le_mul_right _ h
  omega

-- Theorem 10: Every affinity probe returns HTTP 200 status.
theorem affinityProbeAlwaysHttpOk (inp : AffinityInput) :
    (evaluateAffinityProbe inp).httpStatus = 200 := by
  unfold evaluateAffinityProbe
  repeat (split <;> try rfl)

-- Theorem 11: Zero tenant domain always fails closed with HTTP 403.
theorem zeroTenantRejectsForbidden (inp : NegotiateInput) (ht : inp.tenantDomain = 0) :
    let d := negotiateProtocol inp
    d.httpStatus = 403 ∧ d.verdict = .rejectTenant ∧ d.admitted = false := by
  simp [negotiateProtocol, ht]

-- Theorem 12: Unknown protocol fails closed with HTTP 404 when tenant is valid.
theorem unknownProtocolRejectsNotFound (inp : NegotiateInput)
    (ht : inp.tenantDomain != 0) (hp : inp.protocolFound = false) :
    let d := negotiateProtocol inp
    d.httpStatus = 404 ∧ d.verdict = .rejectProtocol ∧ d.admitted = false := by
  have htn : (inp.tenantDomain == 0) = false := by
    cases h : (inp.tenantDomain == 0) <;> simp_all
  simp [negotiateProtocol, htn, hp]

-- Theorem 13: Out-of-range operation fails closed with HTTP 400.
theorem invalidOperationRejectsBadRequest (inp : NegotiateInput)
    (ht : inp.tenantDomain != 0) (hp : inp.protocolFound = true)
    (ho : inp.operationCode = 0 ∨ 7 < inp.operationCode) :
    let d := negotiateProtocol inp
    d.httpStatus = 400 ∧ d.verdict = .rejectOperation ∧ d.admitted = false := by
  have htn : (inp.tenantDomain == 0) = false := by
    cases h : (inp.tenantDomain == 0) <;> simp_all
  simp [negotiateProtocol, htn, hp, ho]

-- Theorem 14: Draining blocks new-session registration with HTTP 503 failover.
theorem drainingBlocksSessionRegister (inp : NegotiateInput)
    (ht : inp.tenantDomain != 0) (hp : inp.protocolFound = true)
    (ho : inp.operationCode = 7) (hd : inp.draining = true) :
    let d := negotiateProtocol inp
    d.httpStatus = 503 ∧ d.verdict = .rejectDraining ∧ d.admitted = false := by
  have htn : (inp.tenantDomain == 0) = false := by
    cases h : (inp.tenantDomain == 0) <;> simp_all
  simp [negotiateProtocol, opAllowedDuringDrain, htn, hp, ho, hd]

-- Theorem 15: Drain handoff and audit verify remain permitted during graceful drain (anti-deadlock).
theorem drainHandoffAllowedDuringDrain (inp : NegotiateInput)
    (ht : inp.tenantDomain != 0) (hp : inp.protocolFound = true)
    (ho : inp.operationCode = 2) (hd : inp.draining = true)
    (hc : missingCapsNat inp.requiredCaps inp.nodeCaps = 0) :
    let d := negotiateProtocol inp
    d.httpStatus = 200 ∧ d.verdict = .admit ∧ d.admitted = true := by
  have htn : (inp.tenantDomain == 0) = false := by
    cases h : (inp.tenantDomain == 0) <;> simp_all
  simp [negotiateProtocol, opAllowedDuringDrain, opRequiresQuota, htn, hp, ho, hd, hc]

-- Theorem 16: Quota exceeded rejects quota-gated operation with HTTP 429.
theorem quotaExceededRejectsTooMany (inp : NegotiateInput)
    (ht : inp.tenantDomain != 0) (hp : inp.protocolFound = true)
    (hr : inp.nodeReady = true) (hd : inp.draining = false)
    (ho : inp.operationCode = 3) (hq : inp.tenantQuotaExceeded = true) :
    let d := negotiateProtocol inp
    d.httpStatus = 429 ∧ d.verdict = .rejectQuota ∧ d.admitted = false := by
  have htn : (inp.tenantDomain == 0) = false := by
    cases h : (inp.tenantDomain == 0) <;> simp_all
  simp [negotiateProtocol, opRequiresQuota, htn, hp, hr, hd, ho, hq]

-- Theorem 17: Missing required capabilities fail closed with HTTP 422.
theorem missingCapsRejectsUnprocessable (inp : NegotiateInput)
    (ht : inp.tenantDomain != 0) (hp : inp.protocolFound = true)
    (hr : inp.nodeReady = true) (hd : inp.draining = false)
    (hq : inp.tenantQuotaExceeded = false)
    (hoLo : 1 <= inp.operationCode) (hoHi : inp.operationCode <= 7)
    (hm : missingCapsNat inp.requiredCaps inp.nodeCaps != 0) :
    let d := negotiateProtocol inp
    d.httpStatus = 422 ∧ d.verdict = .rejectCaps ∧ d.admitted = false := by
  have htn : (inp.tenantDomain == 0) = false := by
    cases h : (inp.tenantDomain == 0) <;> simp_all
  have hbad : ¬(inp.operationCode = 0 ∨ 7 < inp.operationCode) := by omega
  simp [negotiateProtocol, htn, hp, hr, hd, hq, hbad, hm]

-- Theorem 18: Admitted negotiation guarantees HTTP 200 and zero missing capabilities.
theorem admittedNegotiationHasZeroMissingCaps (inp : NegotiateInput)
    (hadm : (negotiateProtocol inp).admitted = true) :
    (negotiateProtocol inp).httpStatus = 200 ∧ (negotiateProtocol inp).missingCaps = 0 := by
  generalize hdef : negotiateProtocol inp = d at hadm ⊢
  unfold negotiateProtocol at hdef
  split at hdef
  · subst hdef; cases hadm
  · split at hdef
    · subst hdef; cases hadm
    · split at hdef
      · subst hdef; cases hadm
      · split at hdef
        · subst hdef; cases hadm
        · split at hdef
          · subst hdef; cases hadm
          · dsimp only at hdef
            split at hdef
            · subst hdef; cases hadm
            · subst hdef; exact ⟨rfl, rfl⟩

-- Theorem 19: Extension load fails closed with HTTP 409 when registry is at capacity for new IDs.
theorem extensionCapacityRejectsConflict (cur maxP : Nat) (hfull : cur >= maxP) :
    let d := checkExtensionLoad true true true false cur maxP
    d.httpStatus = 409 ∧ d.verdict = .rejectCapacity ∧ d.admitted = false := by
  simp [checkExtensionLoad, hfull]

-- Theorem 20: Extension overwrite of existing protocol ID succeeds even when registry is at capacity.
theorem extensionOverwriteAllowedAtCapacity (cur maxP : Nat) :
    let d := checkExtensionLoad true true true true cur maxP
    d.httpStatus = 200 ∧ d.verdict = .admit ∧ d.admitted = true := by
  simp [checkExtensionLoad]

end EmmuDistributedProtocolBridgeSafety

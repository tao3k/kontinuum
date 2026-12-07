-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0143:
--   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
--   Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration
--   (`Runtime.emmu +cluster-quorum-failover`).
--
-- Mirrors `csrc/include/kont_emmu_cluster_quorum_failover.h` bit-for-bit.
-- Strictly zero imports, zero digits in identifiers/theorem names, zero `sorry`.

namespace KontinuumEmmuClusterQuorumFailoverSafety

def capsAll : Nat := 31
def maxClusterNodes : Nat := 64

def leaseGranted : Nat := 1
def leaseFenced : Nat := 2
def leaseNoQuorum : Nat := 3
def leaseForbidden : Nat := 4
def leaseInvalid : Nat := 5

def cbClosed : Nat := 0
def cbOpen : Nat := 1
def cbHalfOpen : Nat := 2

def cbEvSuccess : Nat := 0
def cbEvFailure : Nat := 1
def cbEvProbeTick : Nat := 2

def txIdle : Nat := 0
def txPrepared : Nat := 1
def txCommitted : Nat := 2
def txAborted : Nat := 3

def txActPrepare : Nat := 1
def txActCommit : Nat := 2
def txActAbort : Nat := 3

def reasonOk : Nat := 0
def reasonTenantZero : Nat := 1
def reasonInvalidArg : Nat := 2
def reasonQuorumLost : Nat := 3
def reasonTermStale : Nat := 4
def reasonSplitBrain : Nat := 5
def reasonCircuitOpen : Nat := 6
def reasonHalfOpenBusy : Nat := 7
def reasonInvalidTxTrans : Nat := 8
def reasonDigestConflict : Nat := 9
def reasonTerminalAborted : Nat := 10
def reasonSealMismatch : Nat := 11
def reasonLeaseExpired : Nat := 12

structure QuorumResult where
  admitted : Bool
  httpStatus : Nat
  leaseStatus : Nat
  reasonCode : Nat
  quorumNeeded : Nat
  policyBits : Nat
  grantedTerm : Nat
  deriving DecidableEq, Repr

structure CircuitResult where
  allowTraffic : Bool
  httpStatus : Nat
  nextState : Nat
  nextFailures : Nat
  nextProbeInflight : Bool
  reasonCode : Nat
  policyBits : Nat
  deriving DecidableEq, Repr

structure TxResult where
  admitted : Bool
  httpStatus : Nat
  nextPhase : Nat
  idempotentReplay : Bool
  reasonCode : Nat
  policyBits : Nat
  deriving DecidableEq, Repr

def majorityQuorum (clusterSize : Nat) : Nat :=
  if clusterSize = 0 then 0 else (clusterSize / 2) + 1

def evalQuorumLease
    (tenantDomain clusterSize votesGranted conflictingVotes : Nat)
    (conflictingHigherTerm : Bool)
    (currentTerm proposedTerm candidateNodeHash leaseTtlMs : Nat) : QuorumResult :=
  if tenantDomain = 0 then
    { admitted := false, httpStatus := 403, leaseStatus := leaseForbidden,
      reasonCode := reasonTenantZero, quorumNeeded := 0, policyBits := 0,
      grantedTerm := currentTerm }
  else if clusterSize = 0 || clusterSize > maxClusterNodes ||
          candidateNodeHash = 0 || leaseTtlMs = 0 ||
          votesGranted > clusterSize || conflictingVotes > clusterSize ||
          votesGranted + conflictingVotes > clusterSize then
    { admitted := false, httpStatus := 400, leaseStatus := leaseInvalid,
      reasonCode := reasonInvalidArg, quorumNeeded := 0, policyBits := 0,
      grantedTerm := currentTerm }
  else
    let q := majorityQuorum clusterSize
    if conflictingHigherTerm then
      { admitted := false, httpStatus := 409, leaseStatus := leaseFenced,
        reasonCode := reasonSplitBrain, quorumNeeded := q, policyBits := 0,
        grantedTerm := currentTerm }
    else if proposedTerm <= currentTerm then
      { admitted := false, httpStatus := 409, leaseStatus := leaseFenced,
        reasonCode := reasonTermStale, quorumNeeded := q, policyBits := 0,
        grantedTerm := currentTerm }
    else if votesGranted < q then
      { admitted := false, httpStatus := 503, leaseStatus := leaseNoQuorum,
        reasonCode := reasonQuorumLost, quorumNeeded := q, policyBits := 0,
        grantedTerm := currentTerm }
    else
      { admitted := true, httpStatus := 200, leaseStatus := leaseGranted,
        reasonCode := reasonOk, quorumNeeded := q, policyBits := 0,
        grantedTerm := proposedTerm }

def stepCircuitBreaker
    (curState consecutiveFailures failureThreshold : Nat)
    (openedAtMs cooldownMs nowMs : Nat)
    (halfOpenProbeInflight : Bool)
    (event : Nat) : CircuitResult :=
  if curState > cbHalfOpen || event > cbEvProbeTick ||
     failureThreshold = 0 || cooldownMs = 0 then
    { allowTraffic := false, httpStatus := 400, nextState := curState,
      nextFailures := consecutiveFailures, nextProbeInflight := halfOpenProbeInflight,
      reasonCode := reasonInvalidArg, policyBits := 0 }
  else if curState = cbClosed then
    if event = cbEvSuccess then
      { allowTraffic := true, httpStatus := 200, nextState := cbClosed,
        nextFailures := 0, nextProbeInflight := false,
        reasonCode := reasonOk, policyBits := 0 }
    else if event = cbEvFailure then
      let nf := consecutiveFailures + 1
      if nf >= failureThreshold then
        { allowTraffic := false, httpStatus := 503, nextState := cbOpen,
          nextFailures := failureThreshold, nextProbeInflight := false,
          reasonCode := reasonCircuitOpen, policyBits := 0 }
      else
        { allowTraffic := true, httpStatus := 200, nextState := cbClosed,
          nextFailures := nf, nextProbeInflight := false,
          reasonCode := reasonOk, policyBits := 0 }
    else
      { allowTraffic := true, httpStatus := 200, nextState := cbClosed,
        nextFailures := consecutiveFailures, nextProbeInflight := false,
        reasonCode := reasonOk, policyBits := 0 }
  else if curState = cbOpen then
    let cooled := decide (nowMs >= openedAtMs ∧ nowMs - openedAtMs >= cooldownMs)
    if cooled && event = cbEvProbeTick then
      { allowTraffic := true, httpStatus := 200, nextState := cbHalfOpen,
        nextFailures := consecutiveFailures, nextProbeInflight := true,
        reasonCode := reasonOk, policyBits := 0 }
    else
      { allowTraffic := false, httpStatus := 503, nextState := cbOpen,
        nextFailures := consecutiveFailures, nextProbeInflight := false,
        reasonCode := reasonCircuitOpen, policyBits := 0 }
  else
    if event = cbEvSuccess then
      { allowTraffic := true, httpStatus := 200, nextState := cbClosed,
        nextFailures := 0, nextProbeInflight := false,
        reasonCode := reasonOk, policyBits := 0 }
    else if event = cbEvFailure then
      { allowTraffic := false, httpStatus := 503, nextState := cbOpen,
        nextFailures := failureThreshold, nextProbeInflight := false,
        reasonCode := reasonCircuitOpen, policyBits := 0 }
    else if halfOpenProbeInflight then
      { allowTraffic := false, httpStatus := 503, nextState := cbHalfOpen,
        nextFailures := consecutiveFailures, nextProbeInflight := true,
        reasonCode := reasonHalfOpenBusy, policyBits := 0 }
    else
      { allowTraffic := true, httpStatus := 200, nextState := cbHalfOpen,
        nextFailures := consecutiveFailures, nextProbeInflight := true,
        reasonCode := reasonOk, policyBits := 0 }

def stepTxPhase
    (tenantDomain curPhase action : Nat)
    (leaseValid sealValid : Bool)
    (storedHi storedLo reqHi reqLo quorumTerm reqTerm : Nat) : TxResult :=
  if tenantDomain = 0 then
    { admitted := false, httpStatus := 403, nextPhase := curPhase,
      idempotentReplay := false, reasonCode := reasonTenantZero, policyBits := 0 }
  else if curPhase > txAborted || action < txActPrepare || action > txActAbort ||
          (reqHi = 0 && reqLo = 0) then
    { admitted := false, httpStatus := 400, nextPhase := curPhase,
      idempotentReplay := false, reasonCode := reasonInvalidArg, policyBits := 0 }
  else if !sealValid then
    { admitted := false, httpStatus := 422, nextPhase := curPhase,
      idempotentReplay := false, reasonCode := reasonSealMismatch, policyBits := 0 }
  else if reqTerm = 0 || reqTerm < quorumTerm then
    { admitted := false, httpStatus := 409, nextPhase := curPhase,
      idempotentReplay := false, reasonCode := reasonTermStale, policyBits := 0 }
  else
    let digestMatch := decide (storedHi = reqHi ∧ storedLo = reqLo)
    if curPhase = txCommitted then
      if action = txActCommit then
        if !digestMatch then
          { admitted := false, httpStatus := 409, nextPhase := curPhase,
            idempotentReplay := false, reasonCode := reasonDigestConflict, policyBits := 0 }
        else
          { admitted := true, httpStatus := 200, nextPhase := txCommitted,
            idempotentReplay := true, reasonCode := reasonOk, policyBits := 0 }
      else
        { admitted := false, httpStatus := 409, nextPhase := curPhase,
          idempotentReplay := false,
          reasonCode := if !digestMatch then reasonDigestConflict else reasonInvalidTxTrans,
          policyBits := 0 }
    else if curPhase = txAborted then
      if action = txActAbort && digestMatch then
        { admitted := true, httpStatus := 200, nextPhase := txAborted,
          idempotentReplay := true, reasonCode := reasonOk, policyBits := 0 }
      else
        { admitted := false, httpStatus := 409, nextPhase := curPhase,
          idempotentReplay := false, reasonCode := reasonTerminalAborted, policyBits := 0 }
    else if !leaseValid then
      { admitted := false, httpStatus := 503, nextPhase := curPhase,
        idempotentReplay := false, reasonCode := reasonLeaseExpired, policyBits := 0 }
    else if curPhase = txIdle then
      if action = txActPrepare then
        { admitted := true, httpStatus := 200, nextPhase := txPrepared,
          idempotentReplay := false, reasonCode := reasonOk, policyBits := 0 }
      else if action = txActAbort then
        { admitted := true, httpStatus := 200, nextPhase := txAborted,
          idempotentReplay := false, reasonCode := reasonOk, policyBits := 0 }
      else
        { admitted := false, httpStatus := 409, nextPhase := curPhase,
          idempotentReplay := false, reasonCode := reasonInvalidTxTrans, policyBits := 0 }
    else
      if !digestMatch then
        { admitted := false, httpStatus := 409, nextPhase := curPhase,
          idempotentReplay := false, reasonCode := reasonDigestConflict, policyBits := 0 }
      else if action = txActPrepare then
        { admitted := true, httpStatus := 200, nextPhase := txPrepared,
          idempotentReplay := true, reasonCode := reasonOk, policyBits := 0 }
      else if action = txActCommit then
        { admitted := true, httpStatus := 200, nextPhase := txCommitted,
          idempotentReplay := false, reasonCode := reasonOk, policyBits := 0 }
      else
        { admitted := true, httpStatus := 200, nextPhase := txAborted,
          idempotentReplay := false, reasonCode := reasonOk, policyBits := 0 }

-- ============================================================================
-- 22 Standalone Zero-Import Formal Theorems (Zero Digits in Identifiers)
-- ============================================================================

theorem majorityQuorumStrictlyExceedsHalf (n : Nat) (hn : n > 0) :
    2 * majorityQuorum n > n := by
  unfold majorityQuorum
  have hne : n ≠ 0 := by omega
  simp [hne]
  omega

theorem disjointPartitionsCannotBothHoldQuorum
    (n votesAlpha votesBeta : Nat)
    (hn : n > 0)
    (hdisjoint : votesAlpha + votesBeta ≤ n)
    (hAlpha : votesAlpha ≥ majorityQuorum n) :
    votesBeta < majorityQuorum n := by
  have hm := majorityQuorumStrictlyExceedsHalf n hn
  omega

theorem quorumLeaseRejectsZeroTenant
    (cs vg cv curTerm propTerm candHash ttl : Nat) (cht : Bool) :
    (evalQuorumLease 0 cs vg cv cht curTerm propTerm candHash ttl).httpStatus = 403 := by
  unfold evalQuorumLease
  rfl

theorem quorumLeaseFencesHigherTermConflict
    (td cs vg cv curTerm propTerm candHash ttl : Nat)
    (htd : td > 0) (hcsPos : cs > 0) (hcsMax : cs ≤ maxClusterNodes)
    (hcand : candHash > 0) (httl : ttl > 0)
    (hsum : vg + cv ≤ cs) :
    (evalQuorumLease td cs vg cv true curTerm propTerm candHash ttl).httpStatus = 409 := by
  unfold evalQuorumLease maxClusterNodes at *
  have htdNe : td ≠ 0 := by omega
  have hcsNe : cs ≠ 0 := by omega
  have hcandNe : candHash ≠ 0 := by omega
  have httlNe : ttl ≠ 0 := by omega
  have h1 : ¬ (64 < cs) := by omega
  have h2 : ¬ (cs < vg) := by omega
  have h3 : ¬ (cs < cv) := by omega
  have h4 : ¬ (cs < vg + cv) := by omega
  simp [htdNe, hcsNe, hcandNe, httlNe, h1, h2, h3, h4]

theorem quorumLeaseFencesStaleOrEqualTerm
    (td cs vg cv curTerm propTerm candHash ttl : Nat)
    (htd : td > 0) (hcsPos : cs > 0) (hcsMax : cs ≤ maxClusterNodes)
    (hcand : candHash > 0) (httl : ttl > 0)
    (hsum : vg + cv ≤ cs) (hstale : propTerm ≤ curTerm) :
    (evalQuorumLease td cs vg cv false curTerm propTerm candHash ttl).httpStatus = 409 := by
  unfold evalQuorumLease maxClusterNodes at *
  have htdNe : td ≠ 0 := by omega
  have hcsNe : cs ≠ 0 := by omega
  have hcandNe : candHash ≠ 0 := by omega
  have httlNe : ttl ≠ 0 := by omega
  have h1 : ¬ (64 < cs) := by omega
  have h2 : ¬ (cs < vg) := by omega
  have h3 : ¬ (cs < cv) := by omega
  have h4 : ¬ (cs < vg + cv) := by omega
  simp [htdNe, hcsNe, hcandNe, httlNe, h1, h2, h3, h4, hstale]

theorem quorumLeaseRejectsLostQuorum
    (td cs vg cv curTerm propTerm candHash ttl : Nat)
    (htd : td > 0) (hcsPos : cs > 0) (hcsMax : cs ≤ maxClusterNodes)
    (hcand : candHash > 0) (httl : ttl > 0)
    (hsum : vg + cv ≤ cs) (hterm : propTerm > curTerm)
    (hnoq : vg < majorityQuorum cs) :
    (evalQuorumLease td cs vg cv false curTerm propTerm candHash ttl).httpStatus = 503 := by
  unfold evalQuorumLease maxClusterNodes at *
  have htdNe : td ≠ 0 := by omega
  have hcsNe : cs ≠ 0 := by omega
  have hcandNe : candHash ≠ 0 := by omega
  have httlNe : ttl ≠ 0 := by omega
  have h1 : ¬ (64 < cs) := by omega
  have h2 : ¬ (cs < vg) := by omega
  have h3 : ¬ (cs < cv) := by omega
  have h4 : ¬ (cs < vg + cv) := by omega
  have hnotLe : ¬ (propTerm ≤ curTerm) := by omega
  simp [htdNe, hcsNe, hcandNe, httlNe, h1, h2, h3, h4, hnotLe, hnoq]

theorem quorumLeaseAdmitsValidMajorityAndAdvancesTerm
    (td cs vg cv curTerm propTerm candHash ttl : Nat)
    (htd : td > 0) (hcsPos : cs > 0) (hcsMax : cs ≤ maxClusterNodes)
    (hcand : candHash > 0) (httl : ttl > 0)
    (hsum : vg + cv ≤ cs) (hterm : propTerm > curTerm)
    (hmaj : vg ≥ majorityQuorum cs) :
    let r := evalQuorumLease td cs vg cv false curTerm propTerm candHash ttl
    r.admitted = true ∧ r.httpStatus = 200 ∧ r.grantedTerm = propTerm ∧ r.policyBits = 0 := by
  unfold evalQuorumLease maxClusterNodes at *
  have htdNe : td ≠ 0 := by omega
  have hcsNe : cs ≠ 0 := by omega
  have hcandNe : candHash ≠ 0 := by omega
  have httlNe : ttl ≠ 0 := by omega
  have h1 : ¬ (64 < cs) := by omega
  have h2 : ¬ (cs < vg) := by omega
  have h3 : ¬ (cs < cv) := by omega
  have h4 : ¬ (cs < vg + cv) := by omega
  have hnotLe : ¬ (propTerm ≤ curTerm) := by omega
  have hnotLt : ¬ (vg < majorityQuorum cs) := by omega
  simp [htdNe, hcsNe, hcandNe, httlNe, h1, h2, h3, h4, hnotLe, hnotLt]

theorem quorumLeaseZeroPolicyBits
    (td cs vg cv curTerm propTerm candHash ttl : Nat) (cht : Bool) :
    (evalQuorumLease td cs vg cv cht curTerm propTerm candHash ttl).policyBits = 0 := by
  unfold evalQuorumLease
  split
  · rfl
  · split
    · rfl
    · dsimp only
      split
      · rfl
      · split
        · rfl
        · split <;> rfl

theorem circuitBreakerTripsOpenAtThreshold
    (fails thresh openedAt cooldown nowMs : Nat) (pinf : Bool)
    (hthresh : thresh > 0) (hcd : cooldown > 0) (htrip : fails + 1 ≥ thresh) :
    let r := stepCircuitBreaker cbClosed fails thresh openedAt cooldown nowMs pinf cbEvFailure
    r.nextState = cbOpen ∧ r.allowTraffic = false ∧ r.httpStatus = 503 := by
  unfold stepCircuitBreaker cbClosed cbOpen cbHalfOpen cbEvSuccess cbEvFailure cbEvProbeTick
  have hthNe : thresh ≠ 0 := by omega
  have hcdNe : cooldown ≠ 0 := by omega
  simp [hthNe, hcdNe, htrip]

theorem circuitBreakerBlocksOpenBeforeCooldown
    (fails thresh openedAt cooldown nowMs : Nat) (pinf : Bool) (ev : Nat)
    (hthresh : thresh > 0) (hcd : cooldown > 0) (hev : ev ≤ cbEvProbeTick)
    (hnotCooled : ¬ (nowMs ≥ openedAt ∧ nowMs - openedAt ≥ cooldown)) :
    let r := stepCircuitBreaker cbOpen fails thresh openedAt cooldown nowMs pinf ev
    r.nextState = cbOpen ∧ r.allowTraffic = false ∧ r.httpStatus = 503 := by
  unfold stepCircuitBreaker cbClosed cbOpen cbHalfOpen cbEvProbeTick at *
  have hthNe : thresh ≠ 0 := by omega
  have hcdNe : cooldown ≠ 0 := by omega
  have hnotGt : ¬ (2 < ev) := by omega
  simp [hthNe, hcdNe, hnotGt, hnotCooled]

theorem circuitBreakerTransitionsOpenToHalfOpenAfterCooldown
    (fails thresh openedAt cooldown nowMs : Nat) (pinf : Bool)
    (hthresh : thresh > 0) (hcd : cooldown > 0)
    (hge : nowMs ≥ openedAt) (hcool : nowMs - openedAt ≥ cooldown) :
    let r := stepCircuitBreaker cbOpen fails thresh openedAt cooldown nowMs pinf cbEvProbeTick
    r.nextState = cbHalfOpen ∧ r.allowTraffic = true ∧ r.nextProbeInflight = true ∧ r.httpStatus = 200 := by
  unfold stepCircuitBreaker cbClosed cbOpen cbHalfOpen cbEvProbeTick
  have hthNe : thresh ≠ 0 := by omega
  have hcdNe : cooldown ≠ 0 := by omega
  simp [hthNe, hcdNe, hge, hcool]

theorem circuitBreakerEnforcesSingleHalfOpenProbe
    (fails thresh openedAt cooldown nowMs : Nat)
    (hthresh : thresh > 0) (hcd : cooldown > 0) :
    let r := stepCircuitBreaker cbHalfOpen fails thresh openedAt cooldown nowMs true cbEvProbeTick
    r.nextState = cbHalfOpen ∧ r.allowTraffic = false ∧ r.httpStatus = 503 ∧ r.reasonCode = reasonHalfOpenBusy := by
  unfold stepCircuitBreaker cbClosed cbOpen cbHalfOpen cbEvSuccess cbEvFailure cbEvProbeTick reasonHalfOpenBusy
  have hthNe : thresh ≠ 0 := by omega
  have hcdNe : cooldown ≠ 0 := by omega
  simp [hthNe, hcdNe]

theorem circuitBreakerRecoversHalfOpenToClosedOnSuccess
    (fails thresh openedAt cooldown nowMs : Nat) (pinf : Bool)
    (hthresh : thresh > 0) (hcd : cooldown > 0) :
    let r := stepCircuitBreaker cbHalfOpen fails thresh openedAt cooldown nowMs pinf cbEvSuccess
    r.nextState = cbClosed ∧ r.nextFailures = 0 ∧ r.allowTraffic = true ∧ r.httpStatus = 200 := by
  unfold stepCircuitBreaker cbClosed cbOpen cbHalfOpen cbEvSuccess cbEvProbeTick
  have hthNe : thresh ≠ 0 := by omega
  have hcdNe : cooldown ≠ 0 := by omega
  simp [hthNe, hcdNe]

theorem circuitBreakerReopensHalfOpenOnFailure
    (fails thresh openedAt cooldown nowMs : Nat) (pinf : Bool)
    (hthresh : thresh > 0) (hcd : cooldown > 0) :
    let r := stepCircuitBreaker cbHalfOpen fails thresh openedAt cooldown nowMs pinf cbEvFailure
    r.nextState = cbOpen ∧ r.allowTraffic = false ∧ r.httpStatus = 503 := by
  unfold stepCircuitBreaker cbClosed cbOpen cbHalfOpen cbEvSuccess cbEvFailure cbEvProbeTick
  have hthNe : thresh ≠ 0 := by omega
  have hcdNe : cooldown ≠ 0 := by omega
  simp [hthNe, hcdNe]

theorem txRejectsZeroTenant
    (phase act : Nat) (lv sv : Bool) (shi slo rhi rlo qt rt : Nat) :
    (stepTxPhase 0 phase act lv sv shi slo rhi rlo qt rt).httpStatus = 403 := by
  unfold stepTxPhase
  rfl

theorem txRejectsTamperedSeal
    (td phase act : Nat) (lv : Bool) (shi slo rhi rlo qt rt : Nat)
    (htd : td > 0) (hph : phase ≤ txAborted)
    (hactLo : act ≥ txActPrepare) (hactHi : act ≤ txActAbort)
    (hdig : rhi > 0) :
    (stepTxPhase td phase act lv false shi slo rhi rlo qt rt).httpStatus = 422 := by
  unfold stepTxPhase txAborted txActPrepare txActAbort at *
  have htdNe : td ≠ 0 := by omega
  have hrhiNe : rhi ≠ 0 := by omega
  have hphNotGt : ¬ (phase > 3) := by omega
  have hactNotLt : ¬ (act < 1) := by omega
  have hactNotGt : ¬ (act > 3) := by omega
  simp [htdNe, hrhiNe, hphNotGt, hactNotLt, hactNotGt]

theorem txRejectsDirectCommitFromIdle
    (td shi slo rhi rlo qt rt : Nat)
    (htd : td > 0) (hdig : rhi > 0) (hrt : rt ≥ qt) (hrtPos : rt > 0) :
    (stepTxPhase td txIdle txActCommit true true shi slo rhi rlo qt rt).httpStatus = 409 := by
  unfold stepTxPhase txIdle txPrepared txCommitted txAborted txActPrepare txActCommit txActAbort
  have htdNe : td ≠ 0 := by omega
  have hrhiNe : rhi ≠ 0 := by omega
  have hrtNe : rt ≠ 0 := by omega
  have hnotLt : ¬ (rt < qt) := by omega
  simp [htdNe, hrhiNe, hrtNe, hnotLt]

theorem txPrepareThenCommitLifecycle
    (td dhi dlo qt rt : Nat)
    (htd : td > 0) (hdig : dhi > 0) (hrt : rt ≥ qt) (hrtPos : rt > 0) :
    let p := stepTxPhase td txIdle txActPrepare true true dhi dlo dhi dlo qt rt
    let c := stepTxPhase td p.nextPhase txActCommit true true dhi dlo dhi dlo qt rt
    p.admitted = true ∧ p.nextPhase = txPrepared ∧
    c.admitted = true ∧ c.nextPhase = txCommitted ∧ c.idempotentReplay = false := by
  unfold stepTxPhase txIdle txPrepared txCommitted txAborted txActPrepare txActCommit txActAbort
  have htdNe : td ≠ 0 := by omega
  have hdhiNe : dhi ≠ 0 := by omega
  have hrtNe : rt ≠ 0 := by omega
  have hnotLt : ¬ (rt < qt) := by omega
  simp [htdNe, hdhiNe, hrtNe, hnotLt]

theorem txLostAckCommitReplayIsIdempotent
    (td dhi dlo qt rt : Nat) (lv : Bool)
    (htd : td > 0) (hdig : dhi > 0) (hrt : rt ≥ qt) (hrtPos : rt > 0) :
    let r := stepTxPhase td txCommitted txActCommit lv true dhi dlo dhi dlo qt rt
    r.admitted = true ∧ r.httpStatus = 200 ∧ r.nextPhase = txCommitted ∧ r.idempotentReplay = true := by
  unfold stepTxPhase txCommitted txAborted txActPrepare txActCommit txActAbort
  have htdNe : td ≠ 0 := by omega
  have hdhiNe : dhi ≠ 0 := by omega
  have hrtNe : rt ≠ 0 := by omega
  have hnotLt : ¬ (rt < qt) := by omega
  simp [htdNe, hdhiNe, hrtNe, hnotLt]

theorem txCommitDigestConflictIsFenced
    (td shi slo rhi rlo qt rt : Nat) (lv : Bool)
    (htd : td > 0) (hdig : rhi > 0) (hrt : rt ≥ qt) (hrtPos : rt > 0)
    (hdiff : shi ≠ rhi) :
    let r := stepTxPhase td txCommitted txActCommit lv true shi slo rhi rlo qt rt
    r.admitted = false ∧ r.httpStatus = 409 ∧ r.reasonCode = reasonDigestConflict := by
  unfold stepTxPhase txCommitted txAborted txActPrepare txActCommit txActAbort reasonDigestConflict
  have htdNe : td ≠ 0 := by omega
  have hrhiNe : rhi ≠ 0 := by omega
  have hrtNe : rt ≠ 0 := by omega
  have hnotLt : ¬ (rt < qt) := by omega
  simp [htdNe, hrhiNe, hrtNe, hnotLt, hdiff]

theorem txCommittedCannotAbort
    (td dhi dlo qt rt : Nat) (lv : Bool)
    (htd : td > 0) (hdig : dhi > 0) (hrt : rt ≥ qt) (hrtPos : rt > 0) :
    let r := stepTxPhase td txCommitted txActAbort lv true dhi dlo dhi dlo qt rt
    r.admitted = false ∧ r.httpStatus = 409 := by
  unfold stepTxPhase txCommitted txAborted txActPrepare txActCommit txActAbort
  have htdNe : td ≠ 0 := by omega
  have hdhiNe : dhi ≠ 0 := by omega
  have hrtNe : rt ≠ 0 := by omega
  have hnotLt : ¬ (rt < qt) := by omega
  simp [htdNe, hdhiNe, hrtNe, hnotLt]

theorem txAbortedCannotCommit
    (td dhi dlo qt rt : Nat) (lv : Bool)
    (htd : td > 0) (hdig : dhi > 0) (hrt : rt ≥ qt) (hrtPos : rt > 0) :
    let r := stepTxPhase td txAborted txActCommit lv true dhi dlo dhi dlo qt rt
    r.admitted = false ∧ r.httpStatus = 409 ∧ r.reasonCode = reasonTerminalAborted := by
  unfold stepTxPhase txCommitted txAborted txActPrepare txActCommit txActAbort reasonTerminalAborted
  have htdNe : td ≠ 0 := by omega
  have hdhiNe : dhi ≠ 0 := by omega
  have hrtNe : rt ≠ 0 := by omega
  have hnotLt : ¬ (rt < qt) := by omega
  simp [htdNe, hdhiNe, hrtNe, hnotLt]

end KontinuumEmmuClusterQuorumFailoverSafety

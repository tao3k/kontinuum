-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0145:
--   EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
--   Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach
--   (Runtime.emmu +federated-quorum-reconciler).
--
-- Strictly mirrors csrc/include/kont_emmu_federated_quorum_reconciler.h
-- with zero digits in any identifier or theorem name.

namespace EmmuFederatedQuorumReconcilerSafety

-- =========================================================================
-- Shared Constants (zero-digit identifiers)
-- =========================================================================

def capsMaskAll : Nat := 31
def maxBatchSessions : Nat := 64
def maxPeers : Nat := 16
def maxPerPeer : Nat := 64
def maxChunkSeq : Nat := 1073741823

def txIdle : Nat := 0
def txPrepared : Nat := 1
def txCommitted : Nat := 2
def txAborted : Nat := 3

def evacPlanned : Nat := 0
def evacPartial : Nat := 1
def evacDeferredNone : Nat := 2
def evacRejected : Nat := 3

def recSelectA : Nat := 0
def recSelectB : Nat := 1
def recConverged : Nat := 2
def recQuarantine : Nat := 3
def recRejected : Nat := 4

def reattachGranted : Nat := 0
def reattachStaleFence : Nat := 1
def reattachSeqConflict : Nat := 2
def reattachBadSeal : Nat := 3
def reattachQuarantined : Nat := 4
def reattachRejected : Nat := 5

def httpOk : Nat := 200
def httpBadRequest : Nat := 400
def httpForbidden : Nat := 403
def httpConflict : Nat := 409
def httpUnprocessable : Nat := 422
def httpUnavailable : Nat := 503

-- =========================================================================
-- 1. Bounded Multi-Session Batch Quorum Evacuation Model
-- =========================================================================

structure BatchEvacVerdict where
  admitted : Bool
  httpStatus : Nat
  evacStatus : Nat
  assignedSessions : Nat
  deferredSessions : Nat
  perPeerCeiling : Nat
  policyBits : Nat
deriving DecidableEq, Repr

def planBatchEvac
    (tenantDomain reqSessions totalPeers healthyPeers drainingPeers openCircuitPeers maxPerPeerVal : Nat) :
    BatchEvacVerdict :=
  if tenantDomain = 0 then
    ⟨false, httpForbidden, evacRejected, 0, 0, 0, 0⟩
  else if reqSessions = 0 ∨ reqSessions > maxBatchSessions then
    ⟨false, httpBadRequest, evacRejected, 0, 0, 0, 0⟩
  else if totalPeers = 0 ∨ totalPeers > maxPeers ∨ maxPerPeerVal = 0 ∨ maxPerPeerVal > maxPerPeer then
    ⟨false, httpBadRequest, evacRejected, 0, 0, 0, 0⟩
  else if healthyPeers > totalPeers ∨ drainingPeers > totalPeers ∨ openCircuitPeers > totalPeers ∨
          healthyPeers + drainingPeers + openCircuitPeers > totalPeers then
    ⟨false, httpBadRequest, evacRejected, 0, 0, 0, 0⟩
  else if healthyPeers = 0 then
    ⟨false, httpUnavailable, evacDeferredNone, 0, reqSessions, 0, 0⟩
  else
    let totalCap := healthyPeers * maxPerPeerVal
    let assigned := if reqSessions > totalCap then totalCap else reqSessions
    let deferred := reqSessions - assigned
    if assigned = 0 then
      ⟨false, httpUnavailable, evacDeferredNone, 0, reqSessions, 0, 0⟩
    else
      let ceilVal := (assigned + healthyPeers - 1) / healthyPeers
      let status := if deferred = 0 then evacPlanned else evacPartial
      ⟨true, httpOk, status, assigned, deferred, ceilVal, 0⟩

-- =========================================================================
-- 2. Post-Partition Split-Brain Reconciliation Model
-- =========================================================================

structure SplitBrainVerdict where
  admitted : Bool
  httpStatus : Nat
  outcome : Nat
  winnerTerm : Nat
  winnerEpoch : Nat
  quarantineRequired : Bool
  policyBits : Nat
deriving DecidableEq, Repr

def reconcileSplitBrain
    (tenantDomain termA epochA phaseA termB epochB phaseB : Nat)
    (digestsEqual : Bool) : SplitBrainVerdict :=
  if tenantDomain = 0 then
    ⟨false, httpForbidden, recRejected, 0, 0, false, 0⟩
  else if phaseA > txAborted ∨ phaseB > txAborted ∨ (termA = 0 ∧ termB = 0) then
    ⟨false, httpBadRequest, recRejected, 0, 0, false, 0⟩
  else if termA > termB then
    ⟨true, httpOk, recSelectA, termA, epochA, false, 0⟩
  else if termB > termA then
    ⟨true, httpOk, recSelectB, termB, epochB, false, 0⟩
  else if epochA > epochB then
    ⟨true, httpOk, recSelectA, termA, epochA, false, 0⟩
  else if epochB > epochA then
    ⟨true, httpOk, recSelectB, termB, epochB, false, 0⟩
  else if phaseA = txCommitted ∧ phaseB = txCommitted then
    if digestsEqual then
      ⟨true, httpOk, recConverged, termA, epochA, false, 0⟩
    else
      ⟨false, httpConflict, recQuarantine, termA, epochA, true, 0⟩
  else if (phaseA = txCommitted ∧ phaseB = txAborted) ∨
          (phaseA = txAborted ∧ phaseB = txCommitted) then
    ⟨false, httpConflict, recQuarantine, termA, epochA, true, 0⟩
  else if phaseA = txCommitted then
    if phaseB = txIdle ∨ digestsEqual then
      ⟨true, httpOk, recSelectA, termA, epochA, false, 0⟩
    else
      ⟨false, httpConflict, recQuarantine, termA, epochA, true, 0⟩
  else if phaseB = txCommitted then
    if phaseA = txIdle ∨ digestsEqual then
      ⟨true, httpOk, recSelectB, termA, epochA, false, 0⟩
    else
      ⟨false, httpConflict, recQuarantine, termA, epochA, true, 0⟩
  else if phaseA = txPrepared ∧ phaseB = txPrepared then
    if digestsEqual then
      ⟨true, httpOk, recConverged, termA, epochA, false, 0⟩
    else
      ⟨false, httpConflict, recQuarantine, termA, epochA, true, 0⟩
  else if phaseA = txAborted ∧ phaseB = txAborted then
    ⟨true, httpOk, recConverged, termA, epochA, false, 0⟩
  else if phaseA = txAborted then
    ⟨true, httpOk, recSelectA, termA, epochA, false, 0⟩
  else if phaseB = txAborted then
    ⟨true, httpOk, recSelectB, termA, epochA, false, 0⟩
  else if phaseA = txPrepared then
    ⟨true, httpOk, recSelectA, termA, epochA, false, 0⟩
  else if phaseB = txPrepared then
    ⟨true, httpOk, recSelectB, termA, epochA, false, 0⟩
  else
    ⟨true, httpOk, recConverged, termA, epochA, false, 0⟩

-- =========================================================================
-- 3. Live SSE Stream Transparent Re-Attach Model
-- =========================================================================

structure StreamReattachVerdict where
  admitted : Bool
  httpStatus : Nat
  reattachStatus : Nat
  nextChunkSeq : Nat
  replayCount : Nat
  policyBits : Nat
deriving DecidableEq, Repr

def validateStreamReattach
    (tenantDomain expectedTenant : Nat)
    (sealVerified quarantined : Bool)
    (tokenTerm currentTerm tokenEpoch currentEpoch clientAckSeq minRetainedSeq serverHeadSeq : Nat) :
    StreamReattachVerdict :=
  if tenantDomain = 0 ∨ expectedTenant = 0 ∨ tenantDomain ≠ expectedTenant then
    ⟨false, httpForbidden, reattachRejected, 0, 0, 0⟩
  else if !sealVerified then
    ⟨false, httpUnprocessable, reattachBadSeal, 0, 0, 0⟩
  else if quarantined then
    ⟨false, httpConflict, reattachQuarantined, 0, 0, 0⟩
  else if tokenTerm = 0 ∨ currentTerm = 0 ∨ serverHeadSeq > maxChunkSeq ∨ minRetainedSeq > serverHeadSeq then
    ⟨false, httpBadRequest, reattachRejected, 0, 0, 0⟩
  else if tokenTerm ≠ currentTerm ∨ tokenEpoch ≠ currentEpoch then
    ⟨false, httpConflict, reattachStaleFence, 0, 0, 0⟩
  else if clientAckSeq > serverHeadSeq ∨ clientAckSeq < minRetainedSeq then
    ⟨false, httpConflict, reattachSeqConflict, 0, 0, 0⟩
  else
    ⟨true, httpOk, reattachGranted, clientAckSeq + 1, serverHeadSeq - clientAckSeq, 0⟩

-- =========================================================================
-- Theorems (24 standalone zero-import theorems, zero digits in names)
-- =========================================================================

theorem capsMaskExact : capsMaskAll = 31 := rfl

theorem evacZeroTenantForbidden
    (req total healthy drain openC maxPP : Nat) :
    (planBatchEvac 0 req total healthy drain openC maxPP).httpStatus = httpForbidden ∧
    (planBatchEvac 0 req total healthy drain openC maxPP).admitted = false := by
  simp [planBatchEvac]

theorem evacZeroRequestedBadRequest
    (td total healthy drain openC maxPP : Nat)
    (htd : td ≠ 0) :
    (planBatchEvac td 0 total healthy drain openC maxPP).httpStatus = httpBadRequest := by
  simp [planBatchEvac, htd]

theorem evacOverflowBatchBadRequest
    (td req total healthy drain openC maxPP : Nat)
    (htd : td ≠ 0)
    (hgt : req > maxBatchSessions) :
    (planBatchEvac td req total healthy drain openC maxPP).httpStatus = httpBadRequest := by
  simp [planBatchEvac, htd, hgt]

theorem evacPeerSumOverflowBadRequest
    (td req total healthy drain openC maxPP : Nat)
    (htd : td ≠ 0)
    (hreq : req ≠ 0 ∧ req ≤ maxBatchSessions)
    (htot : total ≠ 0 ∧ total ≤ maxPeers)
    (hpp : maxPP ≠ 0 ∧ maxPP ≤ maxPerPeer)
    (hover : healthy + drain + openC > total) :
    (planBatchEvac td req total healthy drain openC maxPP).httpStatus = httpBadRequest := by
  have hnr : ¬ (req > maxBatchSessions) := by omega
  have hnt : ¬ (total > maxPeers) := by omega
  have hnp : ¬ (maxPP > maxPerPeer) := by omega
  simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hover]

theorem evacZeroHealthyUnavailableConservesAll
    (td req total drain openC maxPP : Nat)
    (htd : td ≠ 0)
    (hreq : req ≠ 0 ∧ req ≤ maxBatchSessions)
    (htot : total ≠ 0 ∧ total ≤ maxPeers)
    (hpp : maxPP ≠ 0 ∧ maxPP ≤ maxPerPeer)
    (hsum : drain + openC ≤ total) :
    let v := planBatchEvac td req total 0 drain openC maxPP
    v.admitted = false ∧ v.httpStatus = httpUnavailable ∧ v.deferredSessions = req := by
  have hnr : ¬ (req > maxBatchSessions) := by omega
  have hnt : ¬ (total > maxPeers) := by omega
  have hnp : ¬ (maxPP > maxPerPeer) := by omega
  have hnd : ¬ (drain > total) := by omega
  have hno : ¬ (openC > total) := by omega
  have hns : ¬ (drain + openC > total) := by omega
  simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hnd, hno, hns]

theorem evacConservationZeroDropLaw
    (td req total healthy drain openC maxPP : Nat)
    (htd : td ≠ 0)
    (hreq : req ≠ 0 ∧ req ≤ maxBatchSessions)
    (htot : total ≠ 0 ∧ total ≤ maxPeers)
    (hpp : maxPP ≠ 0 ∧ maxPP ≤ maxPerPeer)
    (hsum : healthy + drain + openC ≤ total) :
    let v := planBatchEvac td req total healthy drain openC maxPP
    v.assignedSessions + v.deferredSessions = req ∧
    v.assignedSessions ≤ healthy * maxPP ∧
    v.policyBits = 0 := by
  have hnr : ¬ (req > maxBatchSessions) := by omega
  have hnt : ¬ (total > maxPeers) := by omega
  have hnp : ¬ (maxPP > maxPerPeer) := by omega
  have hnh : ¬ (healthy > total) := by omega
  have hnd : ¬ (drain > total) := by omega
  have hno : ¬ (openC > total) := by omega
  have hns : ¬ (healthy + drain + openC > total) := by omega
  by_cases hh : healthy = 0
  · subst hh
    have hnsZero : ¬ (drain + openC > total) := by omega
    simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hnd, hno, hnsZero]
  · have hcap : healthy * maxPP > 0 := Nat.mul_pos (Nat.pos_of_ne_zero hh) (Nat.pos_of_ne_zero hpp.1)
    by_cases hgt : req > healthy * maxPP
    · have hna : ¬ (healthy * maxPP = 0) := by omega
      simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hnh, hnd, hno, hns, hh, hgt, hna]
      omega
    · simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hnh, hnd, hno, hns, hh, hgt]
      omega

theorem evacFullCapacityPlanned
    (td req total healthy drain openC maxPP : Nat)
    (htd : td ≠ 0)
    (hreq : req ≠ 0 ∧ req ≤ maxBatchSessions)
    (htot : total ≠ 0 ∧ total ≤ maxPeers)
    (hpp : maxPP ≠ 0 ∧ maxPP ≤ maxPerPeer)
    (hh : healthy ≠ 0)
    (hsum : healthy + drain + openC ≤ total)
    (hfit : req ≤ healthy * maxPP) :
    let v := planBatchEvac td req total healthy drain openC maxPP
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.evacStatus = evacPlanned ∧
    v.assignedSessions = req ∧ v.deferredSessions = 0 := by
  have hnr : ¬ (req > maxBatchSessions) := by omega
  have hnt : ¬ (total > maxPeers) := by omega
  have hnp : ¬ (maxPP > maxPerPeer) := by omega
  have hnh : ¬ (healthy > total) := by omega
  have hnd : ¬ (drain > total) := by omega
  have hno : ¬ (openC > total) := by omega
  have hns : ¬ (healthy + drain + openC > total) := by omega
  have hng : ¬ (req > healthy * maxPP) := by omega
  simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hnh, hnd, hno, hns, hh, hng]

theorem evacOverCapacityPartial
    (td req total healthy drain openC maxPP : Nat)
    (htd : td ≠ 0)
    (hreq : req ≠ 0 ∧ req ≤ maxBatchSessions)
    (htot : total ≠ 0 ∧ total ≤ maxPeers)
    (hpp : maxPP ≠ 0 ∧ maxPP ≤ maxPerPeer)
    (hh : healthy ≠ 0)
    (hsum : healthy + drain + openC ≤ total)
    (hover : req > healthy * maxPP) :
    let v := planBatchEvac td req total healthy drain openC maxPP
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.evacStatus = evacPartial ∧
    v.assignedSessions = healthy * maxPP ∧ v.deferredSessions = req - healthy * maxPP := by
  have hnr : ¬ (req > maxBatchSessions) := by omega
  have hnt : ¬ (total > maxPeers) := by omega
  have hnp : ¬ (maxPP > maxPerPeer) := by omega
  have hnh : ¬ (healthy > total) := by omega
  have hnd : ¬ (drain > total) := by omega
  have hno : ¬ (openC > total) := by omega
  have hns : ¬ (healthy + drain + openC > total) := by omega
  have hcap : healthy * maxPP > 0 := Nat.mul_pos (Nat.pos_of_ne_zero hh) (Nat.pos_of_ne_zero hpp.1)
  have hna : ¬ (healthy * maxPP = 0) := by omega
  have hndf : ¬ (req - healthy * maxPP = 0) := by omega
  simp [planBatchEvac, htd, hreq.1, hnr, htot.1, hnt, hpp.1, hnp, hnh, hnd, hno, hns, hh, hover, hna, hndf]

theorem reconcileZeroTenantForbidden
    (ta ea pa tb eb pb : Nat) (deq : Bool) :
    (reconcileSplitBrain 0 ta ea pa tb eb pb deq).httpStatus = httpForbidden ∧
    (reconcileSplitBrain 0 ta ea pa tb eb pb deq).admitted = false := by
  simp [reconcileSplitBrain]

theorem reconcileZeroBothTermsBadRequest
    (td ea pa eb pb : Nat) (deq : Bool) (htd : td ≠ 0) :
    (reconcileSplitBrain td 0 ea pa 0 eb pb deq).httpStatus = httpBadRequest := by
  simp [reconcileSplitBrain, htd]

theorem reconcileHigherTermAWins
    (td ta ea pa tb eb pb : Nat) (deq : Bool)
    (htd : td ≠ 0) (hpa : pa ≤ txAborted) (hpb : pb ≤ txAborted)
    (hgt : ta > tb) :
    let v := reconcileSplitBrain td ta ea pa tb eb pb deq
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.outcome = recSelectA ∧
    v.winnerTerm = ta ∧ v.winnerEpoch = ea ∧ v.quarantineRequired = false := by
  have hnpa : ¬ (pa > txAborted) := by omega
  have hnpb : ¬ (pb > txAborted) := by omega
  have hta : ta ≠ 0 := by omega
  simp [reconcileSplitBrain, htd, hnpa, hnpb, hta, hgt]

theorem reconcileHigherTermBWins
    (td ta ea pa tb eb pb : Nat) (deq : Bool)
    (htd : td ≠ 0) (hpa : pa ≤ txAborted) (hpb : pb ≤ txAborted)
    (hgt : tb > ta) :
    let v := reconcileSplitBrain td ta ea pa tb eb pb deq
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.outcome = recSelectB ∧
    v.winnerTerm = tb ∧ v.winnerEpoch = eb ∧ v.quarantineRequired = false := by
  have hnpa : ¬ (pa > txAborted) := by omega
  have hnpb : ¬ (pb > txAborted) := by omega
  have htb : tb ≠ 0 := by omega
  have hngt : ¬ (ta > tb) := by omega
  simp [reconcileSplitBrain, htd, hnpa, hnpb, htb, hngt, hgt]

theorem reconcileEqualTermHigherEpochAWins
    (td t ea pa eb pb : Nat) (deq : Bool)
    (htd : td ≠ 0) (ht : t ≠ 0) (hpa : pa ≤ txAborted) (hpb : pb ≤ txAborted)
    (hegt : ea > eb) :
    let v := reconcileSplitBrain td t ea pa t eb pb deq
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.outcome = recSelectA ∧
    v.winnerTerm = t ∧ v.winnerEpoch = ea := by
  have hnpa : ¬ (pa > txAborted) := by omega
  have hnpb : ¬ (pb > txAborted) := by omega
  simp [reconcileSplitBrain, htd, ht, hnpa, hnpb, hegt]

theorem reconcileDualCommitSameDigestConverges
    (td t e : Nat) (htd : td ≠ 0) (ht : t ≠ 0) :
    let v := reconcileSplitBrain td t e txCommitted t e txCommitted true
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.outcome = recConverged ∧
    v.quarantineRequired = false := by
  simp [reconcileSplitBrain, htd, ht, txCommitted, txAborted]

theorem reconcileDualCommitDigestConflictQuarantines
    (td t e : Nat) (htd : td ≠ 0) (ht : t ≠ 0) :
    let v := reconcileSplitBrain td t e txCommitted t e txCommitted false
    v.admitted = false ∧ v.httpStatus = httpConflict ∧ v.outcome = recQuarantine ∧
    v.quarantineRequired = true := by
  simp [reconcileSplitBrain, htd, ht, txCommitted, txAborted]

theorem reconcileCommitVsAbortQuarantines
    (td t e : Nat) (deq : Bool) (htd : td ≠ 0) (ht : t ≠ 0) :
    let v := reconcileSplitBrain td t e txCommitted t e txAborted deq
    v.admitted = false ∧ v.httpStatus = httpConflict ∧ v.outcome = recQuarantine ∧
    v.quarantineRequired = true := by
  simp [reconcileSplitBrain, htd, ht, txCommitted, txAborted]

theorem reconcilePreparedDigestConflictQuarantines
    (td t e : Nat) (htd : td ≠ 0) (ht : t ≠ 0) :
    let v := reconcileSplitBrain td t e txPrepared t e txPrepared false
    v.admitted = false ∧ v.httpStatus = httpConflict ∧ v.outcome = recQuarantine ∧
    v.quarantineRequired = true := by
  simp [reconcileSplitBrain, htd, ht, txPrepared, txCommitted, txAborted]

theorem reattachTenantMismatchForbidden
    (td expTd : Nat) (sealOk quar : Bool) (tt ct te ce ack minR head : Nat)
    (hne : td ≠ expTd) :
    (validateStreamReattach td expTd sealOk quar tt ct te ce ack minR head).httpStatus = httpForbidden ∧
    (validateStreamReattach td expTd sealOk quar tt ct te ce ack minR head).admitted = false := by
  simp [validateStreamReattach, hne]

theorem reattachTamperedSealUnprocessable
    (td : Nat) (quar : Bool) (tt ct te ce ack minR head : Nat)
    (htd : td ≠ 0) :
    let v := validateStreamReattach td td false quar tt ct te ce ack minR head
    v.admitted = false ∧ v.httpStatus = httpUnprocessable ∧ v.reattachStatus = reattachBadSeal := by
  simp [validateStreamReattach, htd]

theorem reattachQuarantinedBlockedConflict
    (td tt ct te ce ack minR head : Nat)
    (htd : td ≠ 0) :
    let v := validateStreamReattach td td true true tt ct te ce ack minR head
    v.admitted = false ∧ v.httpStatus = httpConflict ∧ v.reattachStatus = reattachQuarantined := by
  simp [validateStreamReattach, htd]

theorem reattachStaleTermConflict
    (td tt ct te ce ack minR head : Nat)
    (htd : td ≠ 0) (htt : tt ≠ 0) (hct : ct ≠ 0)
    (hhead : head ≤ maxChunkSeq) (hmin : minR ≤ head)
    (hne : tt ≠ ct) :
    let v := validateStreamReattach td td true false tt ct te ce ack minR head
    v.admitted = false ∧ v.httpStatus = httpConflict ∧ v.reattachStatus = reattachStaleFence := by
  have hnh : ¬ (head > maxChunkSeq) := by omega
  have hnm : ¬ (minR > head) := by omega
  simp [validateStreamReattach, htd, htt, hct, hnh, hnm, hne]

theorem reattachFutureOrExpiredSeqConflict
    (td t e ack minR head : Nat)
    (htd : td ≠ 0) (ht : t ≠ 0)
    (hhead : head ≤ maxChunkSeq) (hmin : minR ≤ head)
    (hbad : ack > head ∨ ack < minR) :
    let v := validateStreamReattach td td true false t t e e ack minR head
    v.admitted = false ∧ v.httpStatus = httpConflict ∧ v.reattachStatus = reattachSeqConflict := by
  have hnh : ¬ (head > maxChunkSeq) := by omega
  have hnm : ¬ (minR > head) := by omega
  simp [validateStreamReattach, htd, ht, hnh, hnm, hbad]

theorem reattachValidZeroDupZeroDropLaw
    (td t e ack minR head : Nat)
    (htd : td ≠ 0) (ht : t ≠ 0)
    (hhead : head ≤ maxChunkSeq) (hmin : minR ≤ head)
    (hlo : minR ≤ ack) (hhi : ack ≤ head) :
    let v := validateStreamReattach td td true false t t e e ack minR head
    v.admitted = true ∧ v.httpStatus = httpOk ∧ v.reattachStatus = reattachGranted ∧
    v.nextChunkSeq = ack + 1 ∧ v.nextChunkSeq > ack ∧
    ack + v.replayCount = head ∧ v.policyBits = 0 := by
  have hnh : ¬ (head > maxChunkSeq) := by omega
  have hnm : ¬ (minR > head) := by omega
  have hna : ¬ (ack > head) := by omega
  have hnb : ¬ (ack < minR) := by omega
  simp [validateStreamReattach, htd, ht, hnh, hnm, hna, hnb]
  omega

end EmmuFederatedQuorumReconcilerSafety

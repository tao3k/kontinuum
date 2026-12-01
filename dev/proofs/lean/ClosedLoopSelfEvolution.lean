/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal proofs for closed-loop self-evolution across Trust Lattice authority,
  bi-temporal causal cones, ASCENT Dusa anti-hallucination calibration,
  isolated hardware health latching, and cross-plane Marlin/KV epoch fencing
  (Theorems 84--88).
-/

namespace Kontinuum.ClosedLoopSelfEvolution

structure EvolutionState where
  epoch          : Nat
  producer       : Nat
  workerHealthy  : Bool
  freeCells      : Nat
  peerBReserve   : Nat
  marlinFloor    : Nat
  deriving DecidableEq, Repr

structure CalibrationEvidence where
  expectedSha      : Nat
  receiptSha       : Nat
  expectedProducer : Nat
  receiptProducer  : Nat
  cmdVerified      : Bool
  hwVerified       : Bool
  specVerified     : Bool
  coneClean        : Bool
  taintClean       : Bool
  llmClaimedPass   : Bool
  deriving DecidableEq, Repr

inductive TrustDomain where
  | managedLogic
  | nativeProd
  | nativeEval
  deriving DecidableEq, Repr

structure CandidateRequest where
  callerTrustRank : Nat       -- 0..4 (4 = system-policy)
  expectedEpoch   : Nat
  domain          : TrustDomain
  certified       : Bool
  nextProducer    : Nat
  extraWorkspace  : Nat
  peerBProtected  : Bool
  evidence        : CalibrationEvidence
  deriving DecidableEq, Repr

inductive CalibVerdict where
  | decline
  | calibratedReject
  | promote
  deriving DecidableEq, Repr

def groundTruthOk (e : CalibrationEvidence) : Bool :=
  decide (e.receiptSha = e.expectedSha) &&
  decide (e.receiptProducer = e.expectedProducer) &&
  e.cmdVerified &&
  e.hwVerified &&
  e.specVerified &&
  e.coneClean &&
  e.taintClean

def ascentCalibrate (e : CalibrationEvidence) : CalibVerdict × Bool :=
  if !e.taintClean then
    (.decline, e.llmClaimedPass)
  else if groundTruthOk e then
    (.promote, false)
  else
    (.calibratedReject, e.llmClaimedPass)

def domainCanPublish (d : TrustDomain) (cert : Bool) : Bool :=
  match d with
  | .managedLogic => true
  | .nativeProd   => cert
  | .nativeEval   => false

def budgetOk (st : EvolutionState) (req : CandidateRequest) : Bool :=
  if req.peerBProtected then
    decide (req.extraWorkspace + st.peerBReserve ≤ st.freeCells)
  else
    decide (req.extraWorkspace ≤ st.freeCells)

structure AdmissionOutcome where
  nextState           : EvolutionState
  published           : Bool
  verdict             : CalibVerdict
  hallucinationCaught : Bool
  deriving DecidableEq, Repr

def admitEvolutionCandidate (st : EvolutionState) (req : CandidateRequest) : AdmissionOutcome :=
  let (v, halluc) := ascentCalibrate req.evidence
  let authOk := decide (req.callerTrustRank = 4)
  let epochOk := decide (req.expectedEpoch = st.epoch)
  let canPub :=
    authOk &&
    st.workerHealthy &&
    epochOk &&
    domainCanPublish req.domain req.certified &&
    budgetOk st req &&
    decide (v = .promote)
  if canPub then
    let nextEp := st.epoch + 1
    { nextState := {
        epoch         := nextEp
        producer      := req.nextProducer
        workerHealthy := st.workerHealthy
        freeCells     := st.freeCells - req.extraWorkspace
        peerBReserve  := st.peerBReserve
        marlinFloor   := Nat.max st.marlinFloor nextEp
      }
      published := true
      verdict := v
      hallucinationCaught := false }
  else
    { nextState := st
      published := false
      verdict := v
      hallucinationCaught := halluc }

/-- **Theorem 84 (`evolution_requires_system_policy_authority`)**:
    Callers below `system-policy` (`callerTrustRank ≠ 4`) can never publish
    a live evolution epoch, leaving engine state untouched. -/
theorem evolution_requires_system_policy_authority
    (st : EvolutionState) (req : CandidateRequest)
    (hNoAuth : req.callerTrustRank ≠ 4) :
    let out := admitEvolutionCandidate st req
    out.published = false ∧ out.nextState = st := by
  simp [admitEvolutionCandidate, hNoAuth]

/-- **Theorem 85 (`ascent_calibration_hallucination_blocks_epoch_bump`)**:
    Whenever an LLM claims pass (`llmClaimedPass = true`) while any ground-truth
    evidence edge fails, ASCENT calibration catches the hallucination and blocks
    epoch publication without modifying `st`. -/
theorem ascent_calibration_hallucination_blocks_epoch_bump
    (st : EvolutionState) (req : CandidateRequest)
    (hClaim : req.evidence.llmClaimedPass = true)
    (hBroken : req.evidence.receiptSha ≠ req.evidence.expectedSha ∨
               req.evidence.receiptProducer ≠ req.evidence.expectedProducer ∨
               req.evidence.cmdVerified = false ∨
               req.evidence.hwVerified = false ∨
               req.evidence.specVerified = false ∨
               req.evidence.coneClean = false ∨
               req.evidence.taintClean = false) :
    let out := admitEvolutionCandidate st req
    out.published = false ∧
    out.hallucinationCaught = true ∧
    out.verdict ≠ .promote ∧
    out.nextState = st := by
  have hGtFalse : groundTruthOk req.evidence = false := by
    unfold groundTruthOk
    rcases hBroken with h1 | h2 | h3 | h4 | h5 | h6 | h7
    · simp [h1]
    · simp [h2]
    · simp [h3]
    · simp [h4]
    · simp [h5]
    · simp [h6]
    · simp [h7]
  cases hT : req.evidence.taintClean with
  | false =>
      simp [admitEvolutionCandidate, ascentCalibrate, hT, hClaim]
  | true =>
      simp [admitEvolutionCandidate, ascentCalibrate, hT, hGtFalse, hClaim]

/-- **Theorem 86 (`bitemporal_retraction_blocks_evolution_promotion`)**:
    A dirty bi-temporal causal cone (`coneClean = false`) prevents promotion
    regardless of caller authority or `llmClaimedPass`. -/
theorem bitemporal_retraction_blocks_evolution_promotion
    (st : EvolutionState) (req : CandidateRequest)
    (hDirty : req.evidence.coneClean = false) :
    let out := admitEvolutionCandidate st req
    out.published = false ∧ out.nextState = st := by
  have hGtFalse : groundTruthOk req.evidence = false := by
    simp [groundTruthOk, hDirty]
  cases hT : req.evidence.taintClean <;>
    simp [admitEvolutionCandidate, ascentCalibrate, hT, hGtFalse]

/-- **Theorem 87 (`promotion_fences_stale_marlin_actors_and_kv`)**:
    Every published evolution strictly advances `epoch` and `marlinFloor` past
    any prior actor epoch (`actorEpoch ≤ st.epoch → actorEpoch < out.nextState.marlinFloor`),
    and any producer change invalidates cached prefixes from `st.producer`. -/
theorem promotion_fences_stale_marlin_actors_and_kv
    (st : EvolutionState) (req : CandidateRequest) (actorEpoch : Nat)
    (hPub : (admitEvolutionCandidate st req).published = true)
    (hOldActor : actorEpoch ≤ st.epoch) :
    let out := admitEvolutionCandidate st req
    out.nextState.epoch = st.epoch + 1 ∧
    actorEpoch < out.nextState.marlinFloor ∧
    (req.nextProducer ≠ st.producer → out.nextState.producer ≠ st.producer) := by
  unfold admitEvolutionCandidate at hPub ⊢
  dsimp only at hPub ⊢
  split at hPub
  · next hCan =>
      simp only [hCan, ↓reduceIte]
      refine ⟨trivial, ?_, fun hNe => hNe⟩
      have hLt : actorEpoch < st.epoch + 1 := Nat.lt_succ_of_le hOldActor
      exact Nat.lt_of_lt_of_le hLt (Nat.le_max_right st.marlinFloor (st.epoch + 1))
  · simp at hPub

/-- **Theorem 88 (`health_latch_absorbs_post_fault_evolution`)**:
    Once a hardware/weight-integrity fault latches `workerHealthy = false`,
    no candidate can publish until worker recovery restores health. -/
theorem health_latch_absorbs_post_fault_evolution
    (st : EvolutionState) (req : CandidateRequest)
    (hFault : st.workerHealthy = false) :
    let out := admitEvolutionCandidate st req
    out.published = false ∧ out.nextState = st := by
  simp [admitEvolutionCandidate, hFault]

end Kontinuum.ClosedLoopSelfEvolution

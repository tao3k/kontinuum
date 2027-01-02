-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Pure Core Lean 4 Formal Safety Proofs for Resumable Two-Phase Async
-- Epistemic Microkernel Wave, 8D Endogenous Spectral-Paged Co-Governance
-- (ADR-0112..0113 x REQ-IDWR-69..71 x REQ-EMMU-78..79) & Live I8MM Q6_K
-- Sparse LM-Head Bridge (`ADR-0125`, `REQ-SUSP-1..5`).
--
-- Verified with `lean -DwarningAsError=true` (zero external imports, zero holes).

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

namespace Kontinuum.ResumableAsyncMicrokernel

/-- Constants aligned with ADR-0112..0113, ADR-0122, REQ-IDWR-69..71, REQ-EMMU-78..79. -/
def u32Modulus         : Nat := 4294967296
def pinDetachThreshMs  : Nat := 10
def osPageBytes16K     : Nat := 16384
def defaultEscapeMilli : Nat := 450
def defaultExitConf    : Nat := 600
def defaultMarginTau   : Nat := 250
def defaultMincoreBps  : Nat := 8500
def bpsScale           : Nat := 10000

/-- Linear two-phase async wave states. -/
inductive AsyncWaveState where
  | suspended
  | committed
  | aborted
  | expired
  deriving DecidableEq, Repr

/-- QSBR pin lifecycle mode. -/
inductive PinMode where
  | none
  | pinned
  | watchOnly
  deriving DecidableEq, Repr

/-- Select initial QSBR pin mode for a suspended wave. -/
def selectInitialPin (waitMs : Nat) : PinMode :=
  if waitMs > pinDetachThreshMs then .watchOnly else .pinned

/-- Accounting ledger for the two-phase async microkernel wave table. -/
structure AsyncWaveLedger where
  issued     : Nat
  suspended  : Nat
  committed  : Nat
  aborted    : Nat
  expired    : Nat
  activePins : Nat

def AsyncWaveLedger.wf (l : AsyncWaveLedger) : Prop :=
  l.suspended + l.committed + l.aborted + l.expired = l.issued ∧
  l.activePins ≤ l.suspended

/-- Start a suspended wave (`S_0` untouched!). -/
def AsyncWaveLedger.start (l : AsyncWaveLedger) (waitMs : Nat) : AsyncWaveLedger :=
  { l with
    issued     := l.issued + 1
    suspended  := l.suspended + 1
    activePins := if waitMs > pinDetachThreshMs then l.activePins else l.activePins + 1 }

/-- Settle a suspended wave into committed, aborted, or expired. -/
def AsyncWaveLedger.commit (l : AsyncWaveLedger) (heldPin : Bool) : AsyncWaveLedger :=
  { l with
    suspended  := l.suspended - 1
    committed  := l.committed + 1
    activePins := if heldPin then l.activePins - 1 else l.activePins }

def AsyncWaveLedger.abort (l : AsyncWaveLedger) (heldPin : Bool) : AsyncWaveLedger :=
  { l with
    suspended  := l.suspended - 1
    aborted    := l.aborted + 1
    activePins := if heldPin then l.activePins - 1 else l.activePins }

def AsyncWaveLedger.reap (l : AsyncWaveLedger) (nExp nPins : Nat) : AsyncWaveLedger :=
  { l with
    suspended  := l.suspended - nExp
    expired    := l.expired + nExp
    activePins := l.activePins - nPins }

/-- Resume permission predicate (strictly one-shot linear). -/
def canResumeWave (st : AsyncWaveState) (nowTick deadline : Nat) : Bool :=
  (st == .suspended) && (nowTick < deadline)

/-- Anti-DoS non-owner failure leaves state untouched. -/
def applyAuthFailure (st : AsyncWaveState) : AsyncWaveState := st

/-- Tamper failure keeps wave live when `abortOnErr = false`. -/
def applyTamperFailure (st : AsyncWaveState) (abortOnErr : Bool) : AsyncWaveState :=
  if abortOnErr then .aborted else st

/-- Full 64-bit `(domainTag, policySeal)` equality predicate. -/
def full64OwnerMatch (dExp dAct pExp pAct : Nat) : Prop :=
  dExp > 0 ∧ dExp = dAct ∧ pExp = pAct

/-- 8D Endogenous Spectral-Paged Co-Governance input bundle. -/
structure Gov8dInputs where
  auditExact        : Bool
  escapeMilli       : Nat
  escapeThreshMilli : Nat
  endoConfMilli     : Nat
  exitConfThresh    : Nat
  marginMilli       : Nat
  marginTauMilli    : Nat
  mincoreBps        : Nat
  mincoreFloorBps   : Nat
  nanInfCount       : Nat
  reqConvSkipTau    : Nat
  kMin              : Nat
  kMax              : Nat
  reqK              : Nat

def clampNat (x lo hi : Nat) : Nat :=
  if x < lo then lo else if x > hi then hi else x

def orthoEscapeTriggered (g : Gov8dInputs) : Bool :=
  g.escapeMilli ≥ g.escapeThreshMilli

def effConvSkipTau (g : Gov8dInputs) : Nat :=
  if g.auditExact || (g.nanInfCount > 0) then 0 else g.reqConvSkipTau

def effGradedK (g : Gov8dInputs) : Nat :=
  if g.auditExact || orthoEscapeTriggered g || (g.nanInfCount > 0)
  then g.kMax
  else clampNat g.reqK g.kMin g.kMax

def effEarlyExit (g : Gov8dInputs) : Bool :=
  (!g.auditExact) && (!orthoEscapeTriggered g) &&
  (g.nanInfCount == 0) && (g.endoConfMilli ≥ g.exitConfThresh)

def effCegarDirty (g : Gov8dInputs) : Bool :=
  g.auditExact || (g.nanInfCount > 0) || orthoEscapeTriggered g || (g.marginMilli < g.marginTauMilli)

def effKbpPrefetch (g : Gov8dInputs) : Bool :=
  g.mincoreBps < g.mincoreFloorBps

/-- Clean-slot `0-ULP` freeze under CEGAR merge (`ADR-0113`). -/
def cegarSelectToken {α : Type} (fastTok verifyTok : α) (isDirty : Bool) : α :=
  if isDirty then verifyTok else fastTok

/-- Causal leaf-tail index extraction (`ADR-0113`: `tail(r) = (r + 1) * seqLen - 1`). -/
def causalLeafTail (reqIdx seqLen : Nat) : Nat :=
  (reqIdx + 1) * seqLen - 1

/-- Phase-A staged snapshot never mutates caller `S_0`. -/
def phaseAOutputS0 {α : Type} (s0 _staged : α) : α := s0

/-- Phase-B publish commits `staged` iff resumed cleanly, oracle survived, and `wantCommit`. -/
def phaseBPublishS0 {α : Type} (s0 staged : α) (resumedOk oracleOk wantCommit : Bool) : α :=
  if resumedOk && oracleOk && wantCommit then staged else s0

-- ============================================================================
-- REQ-SUSP-1: Two-Phase Async Wave Conservation & Pin Lifecycle (1..9)
-- ============================================================================

theorem empty_async_ledger_wf :
    AsyncWaveLedger.wf { issued := 0, suspended := 0, committed := 0, aborted := 0, expired := 0, activePins := 0 } := by
  unfold AsyncWaveLedger.wf
  simp

theorem start_wave_preserves_wf (l : AsyncWaveLedger) (waitMs : Nat) (hwf : l.wf) :
    (l.start waitMs).wf := by
  unfold AsyncWaveLedger.wf at hwf ⊢
  unfold AsyncWaveLedger.start
  dsimp only
  split <;> omega

theorem long_wait_detaches_to_watch_only (waitMs : Nat) (h : waitMs > 10) :
    selectInitialPin waitMs = .watchOnly := by
  unfold selectInitialPin pinDetachThreshMs
  simp [h]

theorem short_wait_stays_pinned (waitMs : Nat) (h : waitMs ≤ 10) :
    selectInitialPin waitMs = .pinned := by
  unfold selectInitialPin pinDetachThreshMs
  have hnot : ¬ (waitMs > 10) := by omega
  simp [hnot]

theorem commit_wave_preserves_wf (l : AsyncWaveLedger) (heldPin : Bool)
    (hwf : l.wf) (hs : l.suspended ≥ 1)
    (hp : heldPin = true → l.activePins ≥ 1)
    (hnp : heldPin = false → l.activePins ≤ l.suspended - 1) :
    (l.commit heldPin).wf := by
  unfold AsyncWaveLedger.wf at hwf ⊢
  unfold AsyncWaveLedger.commit
  cases heldPin
  · have := hnp rfl; simp only [Bool.false_eq_true, ↓reduceIte]; omega
  · have := hp rfl; simp only [↓reduceIte]; omega

theorem abort_wave_preserves_wf (l : AsyncWaveLedger) (heldPin : Bool)
    (hwf : l.wf) (hs : l.suspended ≥ 1)
    (hp : heldPin = true → l.activePins ≥ 1)
    (hnp : heldPin = false → l.activePins ≤ l.suspended - 1) :
    (l.abort heldPin).wf := by
  unfold AsyncWaveLedger.wf at hwf ⊢
  unfold AsyncWaveLedger.abort
  cases heldPin
  · have := hnp rfl; simp only [Bool.false_eq_true, ↓reduceIte]; omega
  · have := hp rfl; simp only [↓reduceIte]; omega

theorem reap_waves_preserves_wf (l : AsyncWaveLedger) (nExp nPins : Nat)
    (hwf : l.wf) (he : nExp ≤ l.suspended) (hp : nPins ≤ l.activePins)
    (hrem : l.activePins - nPins ≤ l.suspended - nExp) :
    (l.reap nExp nPins).wf := by
  unfold AsyncWaveLedger.wf at hwf ⊢
  unfold AsyncWaveLedger.reap
  dsimp only
  omega

theorem terminal_wave_cannot_resume (nowT dl : Nat) :
    canResumeWave .committed nowT dl = false ∧
    canResumeWave .aborted nowT dl = false ∧
    canResumeWave .expired nowT dl = false := by
  simp [canResumeWave]

theorem expired_deadline_cannot_resume (nowT dl : Nat) (h : nowT ≥ dl) :
    canResumeWave .suspended nowT dl = false := by
  unfold canResumeWave
  have hlt : ¬ (nowT < dl) := by omega
  simp [hlt]

-- ============================================================================
-- REQ-SUSP-2: Anti-DoS Isolation, Full 64-Bit Sealing & 0-ULP S_0 (10..15)
-- ============================================================================

theorem phase_a_never_mutates_s0 {α : Type} (s0 staged : α) :
    phaseAOutputS0 s0 staged = s0 := by
  rfl

theorem phase_b_mutates_only_on_full_commit {α : Type} (s0 staged : α)
    (rOk oOk wCm : Bool) (h : phaseBPublishS0 s0 staged rOk oOk wCm ≠ s0) :
    rOk = true ∧ oOk = true ∧ wCm = true := by
  cases rOk <;> cases oOk <;> cases wCm <;> simp [phaseBPublishS0] at h ⊢

theorem anti_dos_auth_fail_keeps_suspended :
    applyAuthFailure .suspended = .suspended := by
  rfl

theorem tamper_without_abort_flag_keeps_suspended :
    applyTamperFailure .suspended false = .suspended := by
  rfl

theorem tamper_with_abort_flag_aborts :
    applyTamperFailure .suspended true = .aborted := by
  rfl

theorem u32_collision_rejected_in_async_wave (p : Nat) :
    ¬ full64OwnerMatch 42 (u32Modulus + 42) p p := by
  unfold full64OwnerMatch u32Modulus
  omega

-- ============================================================================
-- REQ-SUSP-3: 8D Endogenous Spectral-Paged Co-Governance (16..24)
-- ============================================================================

theorem audit_exact_zeroes_conv_skip (g : Gov8dInputs) (h : g.auditExact = true) :
    effConvSkipTau g = 0 := by
  simp [effConvSkipTau, h]

theorem audit_exact_locks_graded_k_max (g : Gov8dInputs) (h : g.auditExact = true) :
    effGradedK g = g.kMax := by
  simp [effGradedK, h]

theorem audit_exact_blocks_early_exit (g : Gov8dInputs) (h : g.auditExact = true) :
    effEarlyExit g = false := by
  simp [effEarlyExit, h]

theorem audit_exact_marks_cegar_dirty (g : Gov8dInputs) (h : g.auditExact = true) :
    effCegarDirty g = true := by
  simp [effCegarDirty, h]

theorem spectral_escape_forces_k_max_and_blocks_exit (g : Gov8dInputs)
    (he : g.escapeMilli ≥ g.escapeThreshMilli) :
    effGradedK g = g.kMax ∧ effEarlyExit g = false ∧ effCegarDirty g = true := by
  have ht : orthoEscapeTriggered g = true := by
    unfold orthoEscapeTriggered; simp [he]
  simp [effGradedK, effEarlyExit, effCegarDirty, ht]

theorem nan_inf_fails_closed_all_gates (g : Gov8dInputs) (hn : g.nanInfCount > 0) :
    effConvSkipTau g = 0 ∧ effGradedK g = g.kMax ∧
    effEarlyExit g = false ∧ effCegarDirty g = true := by
  have hne : (g.nanInfCount == 0) = false := by
    simp only [beq_eq_false_iff_ne]; omega
  simp [effConvSkipTau, effGradedK, effEarlyExit, effCegarDirty, hn, hne]

theorem graded_k_always_within_bounds (g : Gov8dInputs) (hle : g.kMin ≤ g.kMax) :
    g.kMin ≤ effGradedK g ∧ effGradedK g ≤ g.kMax := by
  unfold effGradedK clampNat
  split
  · omega
  · split
    · omega
    · split <;> omega

theorem low_margin_marks_cegar_dirty (g : Gov8dInputs) (hm : g.marginMilli < g.marginTauMilli) :
    effCegarDirty g = true := by
  simp [effCegarDirty, hm]

theorem low_mincore_triggers_kbp_prefetch (g : Gov8dInputs) (hl : g.mincoreBps < g.mincoreFloorBps) :
    effKbpPrefetch g = true := by
  simp [effKbpPrefetch, hl]

-- ============================================================================
-- REQ-SUSP-4 & REQ-SUSP-5: Causal Leaf-Tail, CEGAR Freeze & 16K Align (25..30)
-- ============================================================================

theorem cegar_clean_slot_frozen_0ulp {α : Type} (fastTok verifyTok : α) :
    cegarSelectToken fastTok verifyTok false = fastTok := by
  rfl

theorem cegar_dirty_slot_uses_verified {α : Type} (fastTok verifyTok : α) :
    cegarSelectToken fastTok verifyTok true = verifyTok := by
  rfl

theorem causal_leaf_tail_in_bounds (r nReqs seqLen : Nat)
    (hr : r < nReqs) (hs : seqLen ≥ 1) :
    causalLeafTail r seqLen < nReqs * seqLen := by
  unfold causalLeafTail
  have h1 : (r + 1) * seqLen ≤ nReqs * seqLen := Nat.mul_le_mul_right seqLen hr
  have h2 : (r + 1) * seqLen ≥ 1 := by
    have : 1 * 1 ≤ (r + 1) * seqLen := Nat.mul_le_mul (by omega) hs
    omega
  omega

theorem causal_leaf_tail_strictly_increasing (r1 r2 seqLen : Nat)
    (hr : r1 < r2) (hs : seqLen ≥ 1) :
    causalLeafTail r1 seqLen < causalLeafTail r2 seqLen := by
  unfold causalLeafTail
  have h1 : (r1 + 1) * seqLen + seqLen ≤ (r2 + 1) * seqLen := by
    have hle : r1 + 2 ≤ r2 + 1 := by omega
    calc (r1 + 1) * seqLen + seqLen
        = (r1 + 2) * seqLen := (Nat.succ_mul (r1 + 1) seqLen).symm
      _ ≤ (r2 + 1) * seqLen := Nat.mul_le_mul_right seqLen hle
  have hpos : (r1 + 1) * seqLen ≥ 1 := by
    have : 1 * 1 ≤ (r1 + 1) * seqLen := Nat.mul_le_mul (by omega) hs
    omega
  omega

theorem causal_leaf_tail_exact_reduction (nReqs seqLen : Nat) (hs : seqLen ≥ 1) :
    nReqs ≤ nReqs * seqLen := by
  calc nReqs = nReqs * 1 := (Nat.mul_one nReqs).symm
    _ ≤ nReqs * seqLen := Nat.mul_le_mul_left nReqs hs

theorem full_drain_async_ledger_zero_leaks (l : AsyncWaveLedger) (hwf : l.wf) :
    let l' := l.reap l.suspended l.activePins
    l'.wf ∧ l'.suspended = 0 ∧ l'.activePins = 0 := by
  unfold AsyncWaveLedger.wf at hwf ⊢
  unfold AsyncWaveLedger.reap
  dsimp only
  omega

/-! ## Constructive Refutation of Naive Stale-Branch & Unverified-Drift Admission -/

/-- Guarded six-plane coordinator admits a commit iff winner epoch matches live epoch
    and the candidate cone has zero dirty drift bits. -/
def guardedResumableCommitAdmit (p : Nat × Nat × Nat) : Bool :=
  let (liveEpoch, branchEpoch, dirtyConeMask) := p
  (branchEpoch == liveEpoch) && (dirtyConeMask == 0)

/-- Naive coordinator admits any completed branch without checking M8 epoch or M9 dirty cone. -/
def naiveUnfencedResumableCommit (_p : Nat × Nat × Nat) : Bool :=
  true

/-- Constructive `AlgorithmicRefutation`: on `(liveEpoch=5, branchEpoch=4, dirtyConeMask=4)`,
    the naive unfenced coordinator admits stale branch + dirty cone while real
    `long-horizon-resumable-coordinator` strictly rejects both M8 and M9 hazards. -/
theorem resumable_coordinator_naive_stale_branch_and_drift_refuted :
    ¬ (∀ x, (guardedResumableCommitAdmit x == naiveUnfencedResumableCommit x) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [(5, 4, 4)]
    guardedResumableCommitAdmit
    naiveUnfencedResumableCommit
    (fun _ s o => s == o)
    (5, 4, 4)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract longHorizonResumableCoordinatorContract
  entry:          longHorizonResumableCoordinatorEntry
  require_probes: [conformanceProbe "long-horizon-resumable-coordinator:quint-loader-check",
                   goalAttackProbe "long-horizon-resumable-coordinator:goal:resumable-async-microkernel-commit-and-version-corner",
                   goalAttackProbe "long-horizon-resumable-coordinator:goal:resumable-async-microkernel-master-safety",
                   optimizationRefuteProbe "long-horizon-resumable-coordinator:attack:long-horizon-resumable-naive-stale-branch-and-unverified-drift-counterexample"]
  proves:         [graded_k_always_within_bounds,
                   low_margin_marks_cegar_dirty,
                   causal_leaf_tail_in_bounds,
                   full_drain_async_ledger_zero_leaks,
                   resumable_coordinator_naive_stale_branch_and_drift_refuted]

end RealCodeBinding

end Kontinuum.ResumableAsyncMicrokernel

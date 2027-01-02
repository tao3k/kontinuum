-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Machine-Checked Lean 4 Proof Suite for Zero-Stoppage Continuation Trap
-- Syscalls & Co-Resident Multi-Model Latent-Thought Low-Rank Grafting Bridge
-- (`ADR-0122`, `REQ-TRAP-1..5`).
--
-- Pure core Lean 4 (zero external dependencies, `-DwarningAsError=true`).
-- Every theorem below is completely verified with zero unproven holes.

namespace Kontinuum.ContinuationTrapLatentGraft

/-! ## §1. Linear One-Shot Trap FSM & Exact Conservation (`REQ-TRAP-1`) -/

inductive TrapState where
  | suspended
  | resumed
  | aborted
  | expired
  deriving DecidableEq, Repr

inductive PinMode where
  | none
  | pinned
  | watchOnly
  deriving DecidableEq, Repr

def pinDetachThresholdMs : Nat := 10
def u32Modulus : Nat := 4294967296
def kltcHeaderBytes : Nat := 56
def kltcTrailerBytes : Nat := 8

def initialPinMode (expectedWaitMs : Nat) : PinMode :=
  if expectedWaitMs > pinDetachThresholdMs then PinMode.watchOnly else PinMode.pinned

structure TrapCounters where
  issued    : Nat
  active    : Nat
  resumed   : Nat
  aborted   : Nat
  expired   : Nat
  pinned    : Nat
  watchOnly : Nat
  deriving DecidableEq, Repr

def countersConserved (c : TrapCounters) : Prop :=
  c.active + c.resumed + c.aborted + c.expired = c.issued ∧
  c.pinned + c.watchOnly = c.active

def initCounters : TrapCounters := ⟨0, 0, 0, 0, 0, 0, 0⟩

def onSuspend (c : TrapCounters) (longWait : Bool) : TrapCounters :=
  { issued    := c.issued + 1
    active    := c.active + 1
    resumed   := c.resumed
    aborted   := c.aborted
    expired   := c.expired
    pinned    := if longWait then c.pinned else c.pinned + 1
    watchOnly := if longWait then c.watchOnly + 1 else c.watchOnly }

def onDetachPin (c : TrapCounters) : TrapCounters :=
  { c with pinned := c.pinned - 1, watchOnly := c.watchOnly + 1 }

def onReattachPin (c : TrapCounters) : TrapCounters :=
  { c with pinned := c.pinned + 1, watchOnly := c.watchOnly - 1 }

def onResume (c : TrapCounters) (wasPinned : Bool) : TrapCounters :=
  { c with
    active    := c.active - 1
    resumed   := c.resumed + 1
    pinned    := if wasPinned then c.pinned - 1 else c.pinned
    watchOnly := if wasPinned then c.watchOnly else c.watchOnly - 1 }

def onAbort (c : TrapCounters) (wasPinned : Bool) : TrapCounters :=
  { c with
    active    := c.active - 1
    aborted   := c.aborted + 1
    pinned    := if wasPinned then c.pinned - 1 else c.pinned
    watchOnly := if wasPinned then c.watchOnly else c.watchOnly - 1 }

def onExpire (c : TrapCounters) (wasPinned : Bool) : TrapCounters :=
  { c with
    active    := c.active - 1
    expired   := c.expired + 1
    pinned    := if wasPinned then c.pinned - 1 else c.pinned
    watchOnly := if wasPinned then c.watchOnly else c.watchOnly - 1 }

theorem init_counters_conserved : countersConserved initCounters := by
  exact ⟨rfl, rfl⟩

theorem suspend_preserves_conservation (c : TrapCounters) (longWait : Bool)
    (h : countersConserved c) : countersConserved (onSuspend c longWait) := by
  rcases h with ⟨h1, h2⟩
  cases longWait <;> simp [countersConserved, onSuspend] <;> omega

theorem detach_pin_preserves_conservation (c : TrapCounters)
    (h : countersConserved c) (hp : c.pinned ≥ 1) :
    countersConserved (onDetachPin c) := by
  rcases h with ⟨h1, h2⟩
  simp [countersConserved, onDetachPin]
  omega

theorem reattach_pin_preserves_conservation (c : TrapCounters)
    (h : countersConserved c) (hw : c.watchOnly ≥ 1) :
    countersConserved (onReattachPin c) := by
  rcases h with ⟨h1, h2⟩
  simp [countersConserved, onReattachPin]
  omega

theorem resume_preserves_conservation (c : TrapCounters) (wasPinned : Bool)
    (h : countersConserved c)
    (hp : if wasPinned then c.pinned ≥ 1 else c.watchOnly ≥ 1) :
    countersConserved (onResume c wasPinned) := by
  rcases h with ⟨h1, h2⟩
  cases wasPinned <;> simp [countersConserved, onResume] at hp ⊢ <;> omega

theorem abort_preserves_conservation (c : TrapCounters) (wasPinned : Bool)
    (h : countersConserved c)
    (hp : if wasPinned then c.pinned ≥ 1 else c.watchOnly ≥ 1) :
    countersConserved (onAbort c wasPinned) := by
  rcases h with ⟨h1, h2⟩
  cases wasPinned <;> simp [countersConserved, onAbort] at hp ⊢ <;> omega

theorem expire_preserves_conservation (c : TrapCounters) (wasPinned : Bool)
    (h : countersConserved c)
    (hp : if wasPinned then c.pinned ≥ 1 else c.watchOnly ≥ 1) :
    countersConserved (onExpire c wasPinned) := by
  rcases h with ⟨h1, h2⟩
  cases wasPinned <;> simp [countersConserved, onExpire] at hp ⊢ <;> omega

theorem long_wait_detaches_qsbr_pin (w : Nat) (hw : w > pinDetachThresholdMs) :
    initialPinMode w = PinMode.watchOnly := by
  simp [initialPinMode, hw]

theorem short_wait_keeps_qsbr_pin (w : Nat) (hw : w ≤ pinDetachThresholdMs) :
    initialPinMode w = PinMode.pinned := by
  have hng : ¬ (w > pinDetachThresholdMs) := by omega
  simp [initialPinMode, hng]

theorem zero_leaked_continuations_when_drained (c : TrapCounters)
    (h : countersConserved c) (ha : c.active = 0) :
    c.resumed + c.aborted + c.expired = c.issued ∧ c.pinned = 0 ∧ c.watchOnly = 0 := by
  rcases h with ⟨h1, h2⟩
  omega

/-! ## §2. Linear One-Shot Consumption & TTL / Dirty Fencing (`REQ-TRAP-1`) -/

def canResume (st : TrapState) (dirty : Bool) (nowTick deadline : Nat) : Bool :=
  (st == TrapState.suspended) && (!dirty) && (nowTick < deadline)

def resumeHttpStatus (st : TrapState) (dirty : Bool) (nowTick deadline : Nat) : Nat :=
  if canResume st dirty nowTick deadline then 200 else 409

theorem double_resume_rejected_409 (dirty : Bool) (now deadline : Nat) :
    resumeHttpStatus TrapState.resumed dirty now deadline = 409 := by
  simp [resumeHttpStatus, canResume]

theorem resume_after_abort_rejected_409 (dirty : Bool) (now deadline : Nat) :
    resumeHttpStatus TrapState.aborted dirty now deadline = 409 := by
  simp [resumeHttpStatus, canResume]

theorem resume_after_expire_rejected_409 (dirty : Bool) (now deadline : Nat) :
    resumeHttpStatus TrapState.expired dirty now deadline = 409 := by
  simp [resumeHttpStatus, canResume]

theorem dirty_trap_resume_rejected_409 (st : TrapState) (now deadline : Nat) :
    resumeHttpStatus st true now deadline = 409 := by
  cases st <;> simp [resumeHttpStatus, canResume]

theorem expired_deadline_rejected_409 (st : TrapState) (dirty : Bool)
    (now deadline : Nat) (hexp : now ≥ deadline) :
    resumeHttpStatus st dirty now deadline = 409 := by
  have hnl : ¬ (now < deadline) := by omega
  cases st <;> cases dirty <;> simp [resumeHttpStatus, canResume, hnl]

theorem valid_suspended_clean_admitted_200 (now deadline : Nat) (hlt : now < deadline) :
    resumeHttpStatus TrapState.suspended false now deadline = 200 := by
  simp [resumeHttpStatus, canResume, hlt]

/-! ## §3. Cross-Model Low-Rank Adapter Compression & Residual Gate (`REQ-TRAP-2`) -/

def denseAdapterParams (dSrc dDst : Nat) : Nat := dSrc * dDst

def lowRankAdapterParams (dSrc dDst r : Nat) : Nat := r * (dSrc + dDst) + r

def gatedNormBps (rawNormBps maxNormBps : Nat) (clampMode : Bool) : Option Nat :=
  if rawNormBps ≤ maxNormBps then some rawNormBps
  else if clampMode then some maxNormBps
  else none

theorem qwen_to_gemma_lowrank_over_20x_smaller :
    lowRankAdapterParams 2048 3840 64 * 20 < denseAdapterParams 2048 3840 := by
  decide

theorem qwen_to_gemma_exact_param_counts :
    lowRankAdapterParams 2048 3840 64 = 376896 ∧
    denseAdapterParams 2048 3840 = 7864320 := by
  decide

theorem lowrank_strictly_smaller_general (dSrc dDst r : Nat)
    (h : r * (dSrc + dDst + 1) < dSrc * dDst) :
    lowRankAdapterParams dSrc dDst r < denseAdapterParams dSrc dDst := by
  unfold lowRankAdapterParams denseAdapterParams
  have heq : r * (dSrc + dDst + 1) = r * (dSrc + dDst) + r := by
    rw [Nat.mul_add, Nat.mul_one]
  omega

theorem lowrank_params_symmetric (dSrc dDst r : Nat) :
    lowRankAdapterParams dSrc dDst r = lowRankAdapterParams dDst dSrc r := by
  simp [lowRankAdapterParams, Nat.add_comm]

theorem clamped_norm_never_exceeds_ceiling (raw maxN : Nat) :
    ∀ g, gatedNormBps raw maxN true = some g → g ≤ maxN := by
  intro g hg
  unfold gatedNormBps at hg
  split at hg
  · injection hg with h; omega
  · simp at hg; omega

theorem reject_mode_blocks_excess_norm (raw maxN : Nat) (hov : raw > maxN) :
    gatedNormBps raw maxN false = none := by
  have hle : ¬ (raw ≤ maxN) := by omega
  simp [gatedNormBps, hle]

theorem zero_alpha_residual_identity (hBase delta : Int) :
    hBase + 0 * delta = hBase := by
  simp

/-! ## §4. Binary KLTC Capsule Size, Zero-Tax Elimination & 64-Bit Sealing (`REQ-TRAP-3..5`) -/

def kltcCapsuleBytes (nTokens dim : Nat) : Nat :=
  kltcHeaderBytes + nTokens * dim * 4 + kltcTrailerBytes

def full64SealMatch (reqDom expDom reqPol expPol reqSrc expSrc reqDst expDst : Nat) : Bool :=
  (reqDom == expDom) && (reqPol == expPol) && (reqSrc == expSrc) && (reqDst == expDst)

def effectiveGdnCommit (admitted doCommit : Bool) (proposedLen chunkLen : Nat) : Nat :=
  if admitted && doCommit && (proposedLen ≤ chunkLen) then proposedLen else 0

theorem kltc_overhead_exact_64_bytes (k d : Nat) :
    kltcCapsuleBytes k d = 64 + k * d * 4 := by
  simp [kltcCapsuleBytes, kltcHeaderBytes, kltcTrailerBytes]
  omega

theorem kltc_qwen_4thoughts_exact_size :
    kltcCapsuleBytes 4 2048 = 32832 := by
  decide

theorem u32_collision_rejected_by_full64_seal (dom pol sm dm : Nat) :
    (dom % u32Modulus = (dom + u32Modulus) % u32Modulus) ∧
    full64SealMatch dom (dom + u32Modulus) pol pol sm sm dm dm = false := by
  constructor
  · rw [Nat.add_mod_right]
  · simp [full64SealMatch, u32Modulus]

theorem unadmitted_handoff_commits_zero (doCommit : Bool) (propLen chunkLen : Nat) :
    effectiveGdnCommit false doCommit propLen chunkLen = 0 := by
  simp [effectiveGdnCommit]

theorem readonly_handoff_commits_zero (admitted : Bool) (propLen chunkLen : Nat) :
    effectiveGdnCommit admitted false propLen chunkLen = 0 := by
  cases admitted <;> simp [effectiveGdnCommit]

theorem committed_prefix_bounded_by_chunk (admitted doCommit : Bool) (propLen chunkLen : Nat) :
    effectiveGdnCommit admitted doCommit propLen chunkLen ≤ chunkLen := by
  unfold effectiveGdnCommit
  split
  · rename_i h
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    exact h.2
  · exact Nat.zero_le chunkLen

end Kontinuum.ContinuationTrapLatentGraft

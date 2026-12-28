import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness & Constructive Refutation Suite for:
1. Self-Calibrating Shannon EWMA Speculative Horizon & Fan-Out Controller
   (`ewmaAcceptBps in [0, 10000]`, exact bounded integer update, adaptive shift
   between deep-spine and multi-candidate fan-out without ever violating
   `rootCount >= 2`, `totalNodes <= hardwareCap`, `primaryDepth <= depthCap`,
   or `crossTreeBits = 0`).
2. Zero-Restore Contiguous Multi-Turn M-Cone Streaming (`entryRestoreBlits = 0`,
   `crossTurnSeedWaves = 0`, monotonic `pos` continuity across consecutive turns,
   unbroken chained Lean 4 proof digests, `oracleTokensRead = 0`, `postRoMode = 0`).
3. Zero-Allocation Workspace Reuse of Cross-Tree Mask Buffers (`rofBuf` and
   `smBuf` reused across rounds with zero per-round heap allocations and exact
   `crossTreeBits = 0` isolation preservation).
-/

namespace BeyondTransformerEdvm.MconeStreamingCalibratorAndZeroAllocTreeSoundness

open LeanPoo.Verification

def streamHardwareSlotCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then 8 else 16

def streamDepthCeiling (isRecurrent : Bool) : Nat :=
  if isRecurrent then 4 else 6

/-- Exact integer/bps EWMA acceptance update used identically in Scheme and C11. -/
def ewmaUpdateBps (curBps obsBps alphaBps : Nat) : Nat :=
  ((10000 - alphaBps) * curBps + alphaBps * obsBps) / 10000

/-- Regime selection driven by EWMA acceptance bps (`0 = fanout-guard`,
    `1 = balanced-adaptive`, `2 = aggressive-deep`). -/
def calibratorRegime (ewmaBps lowThreshBps highThreshBps : Nat) : Nat :=
  if ewmaBps >= highThreshBps then 2
  else if ewmaBps < lowThreshBps then 0
  else 1

/-- Effective depth ceiling under the calibrated regime, bounded by hardware cap. -/
def calibratedDepthCap (isRecurrent : Bool) (regime : Nat) : Nat :=
  let hw := streamDepthCeiling isRecurrent
  if regime = 0 then Nat.min 3 hw else hw

/-- Self-calibrating EWMA step audit record. -/
structure CalibratorStepAudit where
  isRecurrent       : Bool
  curEwmaBps        : Nat
  obsBps            : Nat
  alphaBps          : Nat
  nextEwmaBps       : Nat
  lowThreshBps      : Nat
  highThreshBps     : Nat
  rootCount         : Nat
  primaryDepth      : Nat
  totalNodes        : Nat
  crossTreeBits     : Nat
  deriving Repr, DecidableEq

/-- Contiguous multi-turn M-Cone streaming transition audit record. -/
structure ContiguousStreamTurnAudit where
  turnIdx             : Nat
  contiguousContinue  : Bool
  prevTurnEndPos      : Nat
  turnStartPos        : Nat
  turnCommittedTokens : Nat
  turnFinalPos        : Nat
  entryRestoreBlits   : Nat
  healthyInterBlits   : Nat
  crossTurnSeedWaves  : Nat
  oracleTokensRead    : Nat
  postRoMode          : Nat
  digestChainLinked   : Bool
  exactB1Verified     : Bool
  deriving Repr, DecidableEq

/-- Zero-allocation workspace cross-tree verification scratch audit record. -/
structure ZeroAllocTreeVerifyAudit where
  rootCount        : Nat
  totalNodes       : Nat
  rofBufCap        : Nat
  smBufCap         : Nat
  crossTreeBits    : Nat
  heapAllocsInCall : Nat
  clearedPrefixLen : Nat
  deriving Repr, DecidableEq

def calibratorStepValid (a : CalibratorStepAudit) : Bool :=
  let cap := streamHardwareSlotCap a.isRecurrent
  let reg := calibratorRegime a.nextEwmaBps a.lowThreshBps a.highThreshBps
  let dcap := calibratedDepthCap a.isRecurrent reg
  decide (a.curEwmaBps <= 10000) &&
  decide (a.obsBps <= 10000) &&
  decide (a.alphaBps >= 1000) &&
  decide (a.alphaBps <= 8000) &&
  decide (a.lowThreshBps < a.highThreshBps) &&
  decide (a.highThreshBps <= 10000) &&
  decide (a.nextEwmaBps = ewmaUpdateBps a.curEwmaBps a.obsBps a.alphaBps) &&
  decide (a.nextEwmaBps <= 10000) &&
  decide (a.rootCount >= 2) &&
  decide (a.primaryDepth >= 1) &&
  decide (a.primaryDepth <= dcap) &&
  decide (a.totalNodes <= cap) &&
  decide (a.crossTreeBits = 0)

def contiguousStreamTurnValid (t : ContiguousStreamTurnAudit) : Bool :=
  decide (t.turnCommittedTokens >= 1) &&
  decide (t.turnFinalPos = t.turnStartPos + t.turnCommittedTokens) &&
  decide (t.healthyInterBlits = 0) &&
  decide (t.oracleTokensRead = 0) &&
  decide (t.postRoMode = 0) &&
  t.digestChainLinked &&
  t.exactB1Verified &&
  ((!t.contiguousContinue) ||
    (decide (t.turnStartPos = t.prevTurnEndPos) &&
     decide (t.entryRestoreBlits = 0) &&
     decide (t.crossTurnSeedWaves = 0)))

def zeroAllocTreeVerifyValid (v : ZeroAllocTreeVerifyAudit) : Bool :=
  decide (v.rootCount >= 2) &&
  decide (v.totalNodes >= v.rootCount) &&
  decide (v.rofBufCap >= v.totalNodes) &&
  decide (v.smBufCap >= v.rootCount) &&
  decide (v.clearedPrefixLen >= v.rootCount) &&
  decide (v.crossTreeBits = 0) &&
  decide (v.heapAllocsInCall = 0)

/-- Fundamental boundedness theorem: the integer bps EWMA update is closed on
    `[0, 10000]` for every valid prior, observation, and smoothing factor. -/
theorem ewma_update_bounded
    (cur obs alpha : Nat)
    (hc : cur <= 10000) (ho : obs <= 10000) (ha : alpha <= 10000) :
    ewmaUpdateBps cur obs alpha <= 10000 := by
  unfold ewmaUpdateBps
  have h1 : (10000 - alpha) * cur <= (10000 - alpha) * 10000 := Nat.mul_le_mul_left _ hc
  have h2 : alpha * obs <= alpha * 10000 := Nat.mul_le_mul_left _ ho
  have hsum : (10000 - alpha) * cur + alpha * obs <=
      (10000 - alpha) * 10000 + alpha * 10000 := Nat.add_le_add h1 h2
  have hlin : (10000 - alpha) * 10000 + alpha * 10000 = 10000 * 10000 := by omega
  have hbound : (10000 - alpha) * cur + alpha * obs <= 10000 * 10000 := by omega
  omega

/-- Calibrated depth cap never exceeds the hardware depth ceiling for any regime. -/
theorem calibrated_depth_le_hardware_ceiling (isRecurrent : Bool) (regime : Nat) :
    calibratedDepthCap isRecurrent regime <= streamDepthCeiling isRecurrent := by
  unfold calibratedDepthCap
  split
  · exact Nat.min_le_right 3 (streamDepthCeiling isRecurrent)
  · exact Nat.le_refl (streamDepthCeiling isRecurrent)

/-- Valid calibrator steps always preserve multi-root coverage (`rootCount >= 2`),
    slot ceiling, hardware depth ceiling, and zero cross-tree mask leakage. -/
theorem calibrator_step_preserves_mcone_invariants
    (a : CalibratorStepAudit) (h : calibratorStepValid a = true) :
    a.nextEwmaBps <= 10000 ∧
    a.rootCount >= 2 ∧
    a.primaryDepth <= streamDepthCeiling a.isRecurrent ∧
    a.totalNodes <= streamHardwareSlotCap a.isRecurrent ∧
    a.crossTreeBits = 0 := by
  unfold calibratorStepValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  have hdcap := calibrated_depth_le_hardware_ceiling a.isRecurrent
    (calibratorRegime a.nextEwmaBps a.lowThreshBps a.highThreshBps)
  exact ⟨h.1.1.1.1.1.2, h.1.1.1.1.2, Nat.le_trans h.1.1.2 hdcap, h.1.2, h.2⟩

/-- Contiguous streaming turns preserve exact lockstep position continuity across
    turns with zero entry restore blits, zero cross-turn seed waves, zero oracle
    tokens, and `postRoMode = 0`. -/
theorem contiguous_stream_turn_zero_restore_and_lockstep
    (t : ContiguousStreamTurnAudit) (h : contiguousStreamTurnValid t = true)
    (hc : t.contiguousContinue = true) :
    t.turnStartPos = t.prevTurnEndPos ∧
    t.turnFinalPos = t.prevTurnEndPos + t.turnCommittedTokens ∧
    t.entryRestoreBlits = 0 ∧
    t.crossTurnSeedWaves = 0 ∧
    t.postRoMode = 0 := by
  unfold contiguousStreamTurnValid at h
  rw [hc] at h
  simp only [Bool.not_true, Bool.false_or, Bool.and_eq_true, decide_eq_true_eq] at h
  have hstart : t.turnStartPos = t.prevTurnEndPos := h.2.1.1
  have hfin : t.turnFinalPos = t.turnStartPos + t.turnCommittedTokens := h.1.1.1.1.1.1.2
  exact ⟨hstart, by rw [hfin, hstart], h.2.1.2, h.2.2, h.1.1.1.2⟩

/-- Zero-allocation workspace tree verification requires sufficient buffer capacity
    and guarantees zero heap allocations and zero cross-tree bits. -/
theorem zero_alloc_tree_verify_sound
    (v : ZeroAllocTreeVerifyAudit) (h : zeroAllocTreeVerifyValid v = true) :
    v.rofBufCap >= v.totalNodes ∧
    v.smBufCap >= v.rootCount ∧
    v.crossTreeBits = 0 ∧
    v.heapAllocsInCall = 0 := by
  unfold zeroAllocTreeVerifyValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.2, h.1.1.1.2, h.1.2, h.2⟩

-- ============================================================================
-- Constructive Refutations (6/6 via `refuteOptimization_disproves`)
-- ============================================================================

-- 1. Refute calibrator collapse to single root (`rootCount = 1 < 2`).
def buggyCalibratorSingleRoot (a : CalibratorStepAudit) : Bool :=
  decide (a.nextEwmaBps <= 10000) && decide (a.rootCount >= 1) &&
  decide (a.totalNodes <= streamHardwareSlotCap a.isRecurrent) && decide (a.crossTreeBits = 0)

private def witnessCalibratorSingleRoot : CalibratorStepAudit :=
  { isRecurrent := true, curEwmaBps := 6000, obsBps := 10000, alphaBps := 3000,
    nextEwmaBps := 7200, lowThreshBps := 2500, highThreshBps := 5000,
    rootCount := 1, primaryDepth := 4, totalNodes := 4, crossTreeBits := 0 }

theorem refute_calibrator_single_root :
    ¬ (∀ a : CalibratorStepAudit,
        decide (buggyCalibratorSingleRoot a = calibratorStepValid a) = true) :=
  refuteOptimization_disproves [witnessCalibratorSingleRoot]
    calibratorStepValid buggyCalibratorSingleRoot
    (fun _ safe cand => decide (cand = safe)) witnessCalibratorSingleRoot (by decide)

-- 2. Refute calibrator overflow beyond depth guard in low-acceptance regime.
def buggyCalibratorIgnoreDepthGuard (a : CalibratorStepAudit) : Bool :=
  decide (a.nextEwmaBps <= 10000) && decide (a.rootCount >= 2) &&
  decide (a.primaryDepth <= streamDepthCeiling a.isRecurrent) &&
  decide (a.totalNodes <= streamHardwareSlotCap a.isRecurrent) && decide (a.crossTreeBits = 0)

private def witnessCalibratorDepthExceedsGuard : CalibratorStepAudit :=
  { isRecurrent := true, curEwmaBps := 1500, obsBps := 0, alphaBps := 3000,
    nextEwmaBps := 1050, lowThreshBps := 2500, highThreshBps := 5000,
    rootCount := 3, primaryDepth := 4, totalNodes := 7, crossTreeBits := 0 }

theorem refute_calibrator_depth_exceeds_guard :
    ¬ (∀ a : CalibratorStepAudit,
        decide (buggyCalibratorIgnoreDepthGuard a = calibratorStepValid a) = true) :=
  refuteOptimization_disproves [witnessCalibratorDepthExceedsGuard]
    calibratorStepValid buggyCalibratorIgnoreDepthGuard
    (fun _ safe cand => decide (cand = safe)) witnessCalibratorDepthExceedsGuard (by decide)

-- 3. Refute contiguous streaming turn that pays a redundant entry restore blit.
def buggyStreamAllowEntryBlit (t : ContiguousStreamTurnAudit) : Bool :=
  decide (t.turnCommittedTokens >= 1) &&
  decide (t.turnFinalPos = t.turnStartPos + t.turnCommittedTokens) &&
  decide (t.healthyInterBlits = 0) && decide (t.oracleTokensRead = 0) &&
  decide (t.postRoMode = 0) && t.digestChainLinked && t.exactB1Verified

private def witnessStreamEntryBlit : ContiguousStreamTurnAudit :=
  { turnIdx := 1, contiguousContinue := true, prevTurnEndPos := 120,
    turnStartPos := 120, turnCommittedTokens := 9, turnFinalPos := 129,
    entryRestoreBlits := 1, healthyInterBlits := 0, crossTurnSeedWaves := 0,
    oracleTokensRead := 0, postRoMode := 0, digestChainLinked := true,
    exactB1Verified := true }

theorem refute_contiguous_stream_entry_blit :
    ¬ (∀ t : ContiguousStreamTurnAudit,
        decide (buggyStreamAllowEntryBlit t = contiguousStreamTurnValid t) = true) :=
  refuteOptimization_disproves [witnessStreamEntryBlit]
    contiguousStreamTurnValid buggyStreamAllowEntryBlit
    (fun _ safe cand => decide (cand = safe)) witnessStreamEntryBlit (by decide)

-- 4. Refute contiguous streaming turn that pays a cross-turn seed wave.
def buggyStreamAllowSeedWave (t : ContiguousStreamTurnAudit) : Bool :=
  decide (t.turnCommittedTokens >= 1) &&
  decide (t.turnFinalPos = t.turnStartPos + t.turnCommittedTokens) &&
  decide (t.entryRestoreBlits = 0) && decide (t.postRoMode = 0) &&
  t.digestChainLinked && t.exactB1Verified

private def witnessStreamCrossTurnSeed : ContiguousStreamTurnAudit :=
  { turnIdx := 2, contiguousContinue := true, prevTurnEndPos := 129,
    turnStartPos := 129, turnCommittedTokens := 8, turnFinalPos := 137,
    entryRestoreBlits := 0, healthyInterBlits := 0, crossTurnSeedWaves := 1,
    oracleTokensRead := 0, postRoMode := 0, digestChainLinked := true,
    exactB1Verified := true }

theorem refute_contiguous_stream_seed_wave :
    ¬ (∀ t : ContiguousStreamTurnAudit,
        decide (buggyStreamAllowSeedWave t = contiguousStreamTurnValid t) = true) :=
  refuteOptimization_disproves [witnessStreamCrossTurnSeed]
    contiguousStreamTurnValid buggyStreamAllowSeedWave
    (fun _ safe cand => decide (cand = safe)) witnessStreamCrossTurnSeed (by decide)

-- 5. Refute contiguous streaming turn with position drift across turn boundary.
def buggyStreamIgnorePosDrift (t : ContiguousStreamTurnAudit) : Bool :=
  decide (t.turnCommittedTokens >= 1) &&
  decide (t.turnFinalPos = t.turnStartPos + t.turnCommittedTokens) &&
  decide (t.entryRestoreBlits = 0) && decide (t.crossTurnSeedWaves = 0) &&
  decide (t.postRoMode = 0) && t.digestChainLinked && t.exactB1Verified

private def witnessStreamPosDrift : ContiguousStreamTurnAudit :=
  { turnIdx := 1, contiguousContinue := true, prevTurnEndPos := 120,
    turnStartPos := 118, turnCommittedTokens := 7, turnFinalPos := 125,
    entryRestoreBlits := 0, healthyInterBlits := 0, crossTurnSeedWaves := 0,
    oracleTokensRead := 0, postRoMode := 0, digestChainLinked := true,
    exactB1Verified := true }

theorem refute_contiguous_stream_pos_drift :
    ¬ (∀ t : ContiguousStreamTurnAudit,
        decide (buggyStreamIgnorePosDrift t = contiguousStreamTurnValid t) = true) :=
  refuteOptimization_disproves [witnessStreamPosDrift]
    contiguousStreamTurnValid buggyStreamIgnorePosDrift
    (fun _ safe cand => decide (cand = safe)) witnessStreamPosDrift (by decide)

-- 6. Refute tree-mask verification that allocates heap scratch per round.
def buggyTreeVerifyAllowHeapAlloc (v : ZeroAllocTreeVerifyAudit) : Bool :=
  decide (v.rootCount >= 2) && decide (v.totalNodes >= v.rootCount) &&
  decide (v.crossTreeBits = 0)

private def witnessTreeVerifyHeapAlloc : ZeroAllocTreeVerifyAudit :=
  { rootCount := 4, totalNodes := 8, rofBufCap := 16, smBufCap := 16,
    crossTreeBits := 0, heapAllocsInCall := 2, clearedPrefixLen := 4 }

theorem refute_tree_verify_heap_alloc :
    ¬ (∀ v : ZeroAllocTreeVerifyAudit,
        decide (buggyTreeVerifyAllowHeapAlloc v = zeroAllocTreeVerifyValid v) = true) :=
  refuteOptimization_disproves [witnessTreeVerifyHeapAlloc]
    zeroAllocTreeVerifyValid buggyTreeVerifyAllowHeapAlloc
    (fun _ safe cand => decide (cand = safe)) witnessTreeVerifyHeapAlloc (by decide)

/-- Witness valid configurations for all three audit structures. -/
def witnessCalibratorDeep : CalibratorStepAudit :=
  { isRecurrent := true, curEwmaBps := 5500, obsBps := 10000, alphaBps := 3000,
    nextEwmaBps := 6850, lowThreshBps := 2500, highThreshBps := 5000,
    rootCount := 3, primaryDepth := 4, totalNodes := 8, crossTreeBits := 0 }

def witnessContiguousTurn : ContiguousStreamTurnAudit :=
  { turnIdx := 1, contiguousContinue := true, prevTurnEndPos := 120,
    turnStartPos := 120, turnCommittedTokens := 9, turnFinalPos := 129,
    entryRestoreBlits := 0, healthyInterBlits := 0, crossTurnSeedWaves := 0,
    oracleTokensRead := 0, postRoMode := 0, digestChainLinked := true,
    exactB1Verified := true }

def witnessZeroAllocTreeVerify : ZeroAllocTreeVerifyAudit :=
  { rootCount := 4, totalNodes := 8, rofBufCap := 16, smBufCap := 16,
    crossTreeBits := 0, heapAllocsInCall := 0, clearedPrefixLen := 4 }

theorem witness_calibrator_valid : calibratorStepValid witnessCalibratorDeep = true := by decide
theorem witness_contiguous_turn_valid : contiguousStreamTurnValid witnessContiguousTurn = true := by decide
theorem witness_zero_alloc_tree_verify_valid : zeroAllocTreeVerifyValid witnessZeroAllocTreeVerify = true := by decide

end BeyondTransformerEdvm.MconeStreamingCalibratorAndZeroAllocTreeSoundness

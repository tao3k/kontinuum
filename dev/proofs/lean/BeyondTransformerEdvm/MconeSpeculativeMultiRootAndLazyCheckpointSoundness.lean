import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness Proofs & Constructive Adversarial Refutations for
Multi-Root Depth-2 Speculative Tree Expansion, Generalized Monotonic Dual-Commit,
Compaction PSO Pre-Warm, and Zero-Blit Lazy-Checkpoint Rollout
(`dev/proofs/lean/BeyondTransformerEdvm/MconeSpeculativeMultiRootAndLazyCheckpointSoundness.lean`):

  - Multi-Root Depth-2 Speculative Forest (`MultiRootDepth2SpecPlan`):
    `K >= 2` competing roots `0 .. K-1` paired with `K` speculative depth-1
    children `K .. 2K-1` (`totalNodes = 2 * K <= hardwareCap`, `<= 8` on Hybrid
    GDN, `<= 16` on pure attention), pairwise cross-tree bitmask isolation
    (`crossTreeBits = 0`), lossless dual-commit on speculative hit
    (`specHit = true -> committedLen = 2`, `acc0 = winRoot`, `acc1 = K + winRoot`,
    strictly monotonic `acc0 < acc1 ∧ acc0 >= 0 ∧ acc1 >= 2`, `needsCompact = true`),
    lossless single-token fallback on speculative miss
    (`specHit = false -> committedLen = 1`, `acc0 = winRoot`,
    `needsCompact = decide (winRoot > 0)`), and lockstep position update
    (`postPos = prePos + committedLen`, `postRoMode = 0`)
  - Lazy Copy-on-Repulsion Checkpoint & Speculative Rollout
    (`LazyCheckpointSpecRollout`): zero inter-round snapshot blits on healthy
    rounds when `lazyCheckpoint = true` (`healthyBlits = 0`), bounded repulsion
    envelope (`<= 2`, `0` prompt bloat, `0` extra seed waves), strict lockstep
    spine monotonicity (`finalPos = startPos + totalCommittedTokens`), full
    `8-bit` Lean 4 proof-frame closure (`certMask = 255`), intact digest chain,
    and atomic rollback on failure
  - Six constructive adversarial refutations via
    `LeanPoo.Verification.refuteOptimization_disproves`

Zero `sorry`, zero external axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.MconeSpeculativeMultiRootAndLazyCheckpointSoundness

open LeanPoo.Verification

def maxGdnDepth2Slots : Nat := 8
def maxAttnDepth2Slots : Nat := 16
def maxRepulsionsCap : Nat := 2
def minAlphaBps : Nat := 100
def maxAlphaBps : Nat := 250
def fullSpecMultiRootCertMask : Nat := 255

def depth2HardwareSlotCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then maxGdnDepth2Slots else maxAttnDepth2Slots

-- ============================================================================
-- Multi-Root Depth-2 Speculative Forest & Monotonic Dual-Commit Plan
-- ============================================================================

structure MultiRootDepth2SpecPlan where
  isRecurrent       : Bool
  rootCount         : Nat
  uniqueRootCount   : Nat
  totalNodes        : Nat
  crossTreeBits     : Nat
  winRootIdx        : Nat
  specHit           : Bool
  committedLen      : Nat
  acc0              : Nat
  acc1              : Nat
  needsCompact      : Bool
  gdnRoModeDuring   : Nat
  postRoMode        : Nat
  prePos            : Nat
  postPos           : Nat
  deriving Repr, DecidableEq

def multiRootDepth2SpecPlanValid (p : MultiRootDepth2SpecPlan) : Bool :=
  decide (p.rootCount >= 2) &&
  decide (p.uniqueRootCount = p.rootCount) &&
  decide (p.totalNodes = 2 * p.rootCount) &&
  decide (p.totalNodes <= depth2HardwareSlotCap p.isRecurrent) &&
  decide (p.crossTreeBits = 0) &&
  decide (p.winRootIdx < p.rootCount) &&
  decide (p.acc0 = p.winRootIdx) &&
  (if p.specHit then
     decide (p.committedLen = 2) &&
     decide (p.acc1 = p.rootCount + p.winRootIdx) &&
     decide (p.acc0 < p.acc1) &&
     decide (p.acc1 >= 2) &&
     decide (p.needsCompact = true)
   else
     decide (p.committedLen = 1) &&
     decide (p.needsCompact = decide (p.winRootIdx > 0))) &&
  (if p.isRecurrent then decide (p.gdnRoModeDuring = 2) else true) &&
  decide (p.postRoMode = 0) &&
  decide (p.postPos = p.prePos + p.committedLen)

theorem multiRootDepth2SpecPlan_isolated_and_monotonic
    (p : MultiRootDepth2SpecPlan)
    (h : multiRootDepth2SpecPlanValid p = true) :
    p.rootCount >= 2 ∧
    p.totalNodes = 2 * p.rootCount ∧
    p.totalNodes <= depth2HardwareSlotCap p.isRecurrent ∧
    p.crossTreeBits = 0 ∧
    p.winRootIdx < p.rootCount ∧
    p.acc0 = p.winRootIdx ∧
    p.postRoMode = 0 ∧
    p.postPos = p.prePos + p.committedLen := by
  unfold multiRootDepth2SpecPlanValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hMin, _⟩, hTot⟩, hCap⟩, hXb⟩, hWin⟩, hA0⟩, _⟩, _⟩, hRo⟩, hPos⟩
  exact ⟨hMin, hTot, hCap, hXb, hWin, hA0, hRo, hPos⟩

theorem multiRootDepth2SpecPlan_hit_commits_two_monotonically
    (p : MultiRootDepth2SpecPlan)
    (h : multiRootDepth2SpecPlanValid p = true)
    (hHit : p.specHit = true) :
    p.committedLen = 2 ∧
    p.acc0 = p.winRootIdx ∧
    p.acc1 = p.rootCount + p.winRootIdx ∧
    p.acc0 < p.acc1 ∧
    p.acc1 >= 2 ∧
    p.needsCompact = true ∧
    p.postPos = p.prePos + 2 := by
  unfold multiRootDepth2SpecPlanValid at h
  rw [hHit] at h
  simp only [ite_true, Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, _⟩, hA0⟩, ⟨⟨⟨⟨hLen, hA1⟩, hLt⟩, hGe2⟩, hCmp⟩⟩, _⟩, _⟩, hPos⟩
  exact ⟨hLen, hA0, hA1, hLt, hGe2, hCmp, by omega⟩

theorem multiRootDepth2SpecPlan_miss_lossless_fallback
    (p : MultiRootDepth2SpecPlan)
    (h : multiRootDepth2SpecPlanValid p = true)
    (hMiss : p.specHit = false) :
    p.committedLen = 1 ∧
    p.acc0 = p.winRootIdx ∧
    p.needsCompact = decide (p.winRootIdx > 0) ∧
    p.postPos = p.prePos + 1 := by
  unfold multiRootDepth2SpecPlanValid at h
  rw [hMiss] at h
  simp only [Bool.false_eq_true, ite_false, Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, _⟩, _⟩, _⟩, hA0⟩, ⟨hLen, hCmp⟩⟩, _⟩, _⟩, hPos⟩
  exact ⟨hLen, hA0, hCmp, by omega⟩

-- ============================================================================
-- Zero-Blit Lazy-Checkpoint Speculative Rollout & Compaction Pre-Warm
-- ============================================================================

structure LazyCheckpointSpecRollout where
  requestedRounds      : Nat
  roundsExecuted       : Nat
  certifiedRounds      : Nat
  isRecurrent          : Bool
  rootCount            : Nat
  maxWaveNodes         : Nat
  warmEntry            : Bool
  lazyCheckpoint       : Bool
  prewarmEnabled       : Bool
  prewarmedPsoCount    : Nat
  healthyInterBlits    : Nat
  totalSeedWaves       : Nat
  forwardedSeedWaves   : Nat
  repulsionSeedWaves   : Nat
  specHits             : Nat
  specMisses           : Nat
  repulsionsUsed       : Nat
  maxRepulsions        : Nat
  repulsionAlphaBps    : Nat
  addedPromptTokens    : Nat
  startPos             : Nat
  finalPos             : Nat
  totalCommittedTokens : Nat
  postRoMode           : Nat
  certMask             : Nat
  digestChainLen       : Nat
  rolledBack           : Bool
  deriving Repr, DecidableEq

def lazyCheckpointSpecRolloutAdmitted (r : LazyCheckpointSpecRollout) : Bool :=
  decide (r.requestedRounds >= 1) &&
  decide (r.roundsExecuted = r.requestedRounds) &&
  decide (r.certifiedRounds = r.roundsExecuted) &&
  decide (r.rootCount >= 2) &&
  decide (r.maxWaveNodes >= 2) &&
  decide (r.maxWaveNodes <= depth2HardwareSlotCap r.isRecurrent) &&
  (if r.lazyCheckpoint then decide (r.healthyInterBlits = 0) else true) &&
  (if r.prewarmEnabled then decide (r.prewarmedPsoCount >= 2) else true) &&
  (if r.warmEntry then decide (r.totalSeedWaves = 0) else decide (r.totalSeedWaves <= 1)) &&
  decide (r.forwardedSeedWaves = 0) &&
  decide (r.repulsionSeedWaves = 0) &&
  decide (r.specHits + r.specMisses <= r.roundsExecuted) &&
  decide (r.maxRepulsions <= maxRepulsionsCap) &&
  decide (r.repulsionsUsed <= r.maxRepulsions) &&
  (if r.repulsionsUsed > 0 then
     decide (r.repulsionAlphaBps >= minAlphaBps) && decide (r.repulsionAlphaBps <= maxAlphaBps)
   else true) &&
  decide (r.addedPromptTokens = 0) &&
  decide (r.totalCommittedTokens >= r.roundsExecuted + r.specHits) &&
  decide (r.finalPos = r.startPos + r.totalCommittedTokens) &&
  decide (r.postRoMode = 0) &&
  decide (r.certMask = fullSpecMultiRootCertMask) &&
  decide (r.digestChainLen = r.roundsExecuted) &&
  decide (r.rolledBack = false)

theorem lazyCheckpointSpecRollout_sound_zero_blit_and_dual_commit
    (r : LazyCheckpointSpecRollout)
    (h : lazyCheckpointSpecRolloutAdmitted r = true) :
    r.roundsExecuted = r.requestedRounds ∧
    r.certifiedRounds = r.requestedRounds ∧
    r.maxWaveNodes <= depth2HardwareSlotCap r.isRecurrent ∧
    (r.lazyCheckpoint = true → r.healthyInterBlits = 0) ∧
    (r.prewarmEnabled = true → r.prewarmedPsoCount >= 2) ∧
    (r.warmEntry = true → r.totalSeedWaves = 0) ∧
    r.forwardedSeedWaves = 0 ∧
    r.repulsionSeedWaves = 0 ∧
    r.repulsionsUsed <= maxRepulsionsCap ∧
    r.addedPromptTokens = 0 ∧
    r.totalCommittedTokens >= r.roundsExecuted + r.specHits ∧
    r.finalPos = r.startPos + r.totalCommittedTokens ∧
    r.postRoMode = 0 ∧
    r.certMask = fullSpecMultiRootCertMask ∧
    r.digestChainLen = r.requestedRounds ∧
    r.rolledBack = false := by
  unfold lazyCheckpointSpecRolloutAdmitted at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨_, hExec⟩, hCert⟩, _⟩, _⟩, hCap⟩, hLazy⟩, hPre⟩, hWarm⟩, hFwd⟩, hRepS⟩, _⟩, hMrep⟩, hRepU⟩, _⟩, hBloat⟩, hGain⟩, hPos⟩, hRo⟩, hMask⟩, hDig⟩, hRb⟩
  refine ⟨hExec, by omega, hCap, ?_, ?_, ?_, hFwd, hRepS, by omega, hBloat, hGain, hPos, hRo, hMask, by omega, hRb⟩
  · intro hl; rw [hl] at hLazy; simpa using hLazy
  · intro hp; rw [hp] at hPre; simpa using hPre
  · intro hw; rw [hw] at hWarm; simpa using hWarm

-- Atomic fail-closed rollback contract on any verification or device error.
def lazyCheckpointSpecRollbackSafe (r : LazyCheckpointSpecRollout) : Bool :=
  decide (r.rolledBack = true) &&
  decide (r.postRoMode = 0) &&
  decide (r.finalPos = r.startPos + r.totalCommittedTokens) &&
  decide (r.addedPromptTokens = 0)

theorem lazyCheckpointSpecRollback_conserves_spine_and_resets_ro
    (r : LazyCheckpointSpecRollout)
    (h : lazyCheckpointSpecRollbackSafe r = true) :
    r.rolledBack = true ∧
    r.postRoMode = 0 ∧
    r.finalPos = r.startPos + r.totalCommittedTokens ∧
    r.addedPromptTokens = 0 := by
  unfold lazyCheckpointSpecRollbackSafe at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨hRb, hRo⟩, hPos⟩, hBloat⟩
  exact ⟨hRb, hRo, hPos, hBloat⟩

-- ============================================================================
-- Constructive Adversarial Refutations (`refuteOptimization_disproves`)
-- ============================================================================

-- 1. Refute oversubscribing Hybrid-GDN depth-2 slots (`K = 5 -> 10 > 8`).
def buggyOversubscribedDepth2 (p : MultiRootDepth2SpecPlan) : Bool :=
  decide (p.rootCount >= 2) && decide (p.totalNodes = 2 * p.rootCount) && decide (p.crossTreeBits = 0)

private def witnessOversubscribedDepth2 : MultiRootDepth2SpecPlan :=
  { isRecurrent := true, rootCount := 5, uniqueRootCount := 5, totalNodes := 10,
    crossTreeBits := 0, winRootIdx := 0, specHit := true, committedLen := 2,
    acc0 := 0, acc1 := 5, needsCompact := true, gdnRoModeDuring := 2,
    postRoMode := 0, prePos := 16, postPos := 18 }

theorem refute_oversubscribed_gdn_depth2 :
    ¬ (∀ p : MultiRootDepth2SpecPlan,
        decide (buggyOversubscribedDepth2 p = multiRootDepth2SpecPlanValid p) = true) :=
  refuteOptimization_disproves [witnessOversubscribedDepth2]
    multiRootDepth2SpecPlanValid buggyOversubscribedDepth2
    (fun _ safe cand => decide (cand = safe)) witnessOversubscribedDepth2 (by decide)

-- 2. Refute cross-tree attention mask leakage (`crossTreeBits > 0`).
def buggyCrossTreeLeak (p : MultiRootDepth2SpecPlan) : Bool :=
  decide (p.rootCount >= 2) && decide (p.totalNodes <= depth2HardwareSlotCap p.isRecurrent)

private def witnessCrossTreeLeak : MultiRootDepth2SpecPlan :=
  { isRecurrent := true, rootCount := 4, uniqueRootCount := 4, totalNodes := 8,
    crossTreeBits := 1, winRootIdx := 1, specHit := true, committedLen := 2,
    acc0 := 1, acc1 := 5, needsCompact := true, gdnRoModeDuring := 2,
    postRoMode := 0, prePos := 16, postPos := 18 }

theorem refute_cross_tree_mask_leakage :
    ¬ (∀ p : MultiRootDepth2SpecPlan,
        decide (buggyCrossTreeLeak p = multiRootDepth2SpecPlanValid p) = true) :=
  refuteOptimization_disproves [witnessCrossTreeLeak]
    multiRootDepth2SpecPlanValid buggyCrossTreeLeak
    (fun _ safe cand => decide (cand = safe)) witnessCrossTreeLeak (by decide)

-- 3. Refute skipping compaction on a speculative dual-commit hit (`needsCompact = false`).
def buggySkipCompactOnDualHit (p : MultiRootDepth2SpecPlan) : Bool :=
  decide (p.rootCount >= 2) && decide (p.totalNodes = 2 * p.rootCount) &&
  decide (p.totalNodes <= depth2HardwareSlotCap p.isRecurrent) && decide (p.specHit = true) &&
  decide (p.committedLen = 2)

private def witnessSkipCompactOnDualHit : MultiRootDepth2SpecPlan :=
  { isRecurrent := true, rootCount := 4, uniqueRootCount := 4, totalNodes := 8,
    crossTreeBits := 0, winRootIdx := 0, specHit := true, committedLen := 2,
    acc0 := 0, acc1 := 4, needsCompact := false, gdnRoModeDuring := 2,
    postRoMode := 0, prePos := 16, postPos := 18 }

theorem refute_skip_compact_on_dual_hit :
    ¬ (∀ p : MultiRootDepth2SpecPlan,
        decide (buggySkipCompactOnDualHit p = multiRootDepth2SpecPlanValid p) = true) :=
  refuteOptimization_disproves [witnessSkipCompactOnDualHit]
    multiRootDepth2SpecPlanValid buggySkipCompactOnDualHit
    (fun _ safe cand => decide (cand = safe)) witnessSkipCompactOnDualHit (by decide)

-- 4. Refute committing 2 tokens on a speculative miss (`specHit = false, committedLen = 2`).
def buggyCommitTwoOnSpecMiss (p : MultiRootDepth2SpecPlan) : Bool :=
  decide (p.rootCount >= 2) && decide (p.totalNodes = 2 * p.rootCount) &&
  decide (p.totalNodes <= depth2HardwareSlotCap p.isRecurrent) &&
  decide (p.postPos = p.prePos + p.committedLen)

private def witnessCommitTwoOnSpecMiss : MultiRootDepth2SpecPlan :=
  { isRecurrent := true, rootCount := 4, uniqueRootCount := 4, totalNodes := 8,
    crossTreeBits := 0, winRootIdx := 2, specHit := false, committedLen := 2,
    acc0 := 2, acc1 := 6, needsCompact := true, gdnRoModeDuring := 2,
    postRoMode := 0, prePos := 16, postPos := 18 }

theorem refute_commit_two_on_spec_miss :
    ¬ (∀ p : MultiRootDepth2SpecPlan,
        decide (buggyCommitTwoOnSpecMiss p = multiRootDepth2SpecPlanValid p) = true) :=
  refuteOptimization_disproves [witnessCommitTwoOnSpecMiss]
    multiRootDepth2SpecPlanValid buggyCommitTwoOnSpecMiss
    (fun _ safe cand => decide (cand = safe)) witnessCommitTwoOnSpecMiss (by decide)

-- 5. Refute sneaky inter-round GDN blits while claiming `lazyCheckpoint = true`.
def buggyLazyCheckpointWithBlits (r : LazyCheckpointSpecRollout) : Bool :=
  decide (r.requestedRounds >= 1) && decide (r.roundsExecuted = r.requestedRounds) &&
  decide (r.lazyCheckpoint = true)

private def witnessLazyCheckpointWithBlits : LazyCheckpointSpecRollout :=
  { requestedRounds := 3, roundsExecuted := 3, certifiedRounds := 3,
    isRecurrent := true, rootCount := 4, maxWaveNodes := 8,
    warmEntry := true, lazyCheckpoint := true, prewarmEnabled := true,
    prewarmedPsoCount := 7, healthyInterBlits := 2,
    totalSeedWaves := 0, forwardedSeedWaves := 0, repulsionSeedWaves := 0,
    specHits := 2, specMisses := 1, repulsionsUsed := 0, maxRepulsions := 2,
    repulsionAlphaBps := 150, addedPromptTokens := 0,
    startPos := 20, finalPos := 25, totalCommittedTokens := 5,
    postRoMode := 0, certMask := 255, digestChainLen := 3, rolledBack := false }

theorem refute_lazy_checkpoint_inter_round_blit :
    ¬ (∀ r : LazyCheckpointSpecRollout,
        decide (buggyLazyCheckpointWithBlits r = lazyCheckpointSpecRolloutAdmitted r) = true) :=
  refuteOptimization_disproves [witnessLazyCheckpointWithBlits]
    lazyCheckpointSpecRolloutAdmitted buggyLazyCheckpointWithBlits
    (fun _ safe cand => decide (cand = safe)) witnessLazyCheckpointWithBlits (by decide)

-- 6. Refute admitting a rollout with `postRoMode != 0` or truncated digest chain.
def buggyUnresetRoModeRollout (r : LazyCheckpointSpecRollout) : Bool :=
  decide (r.requestedRounds >= 1) && decide (r.roundsExecuted = r.requestedRounds) &&
  decide (r.finalPos = r.startPos + r.totalCommittedTokens)

private def witnessUnresetRoModeRollout : LazyCheckpointSpecRollout :=
  { requestedRounds := 3, roundsExecuted := 3, certifiedRounds := 3,
    isRecurrent := true, rootCount := 4, maxWaveNodes := 8,
    warmEntry := true, lazyCheckpoint := true, prewarmEnabled := true,
    prewarmedPsoCount := 7, healthyInterBlits := 0,
    totalSeedWaves := 0, forwardedSeedWaves := 0, repulsionSeedWaves := 0,
    specHits := 1, specMisses := 2, repulsionsUsed := 0, maxRepulsions := 2,
    repulsionAlphaBps := 150, addedPromptTokens := 0,
    startPos := 20, finalPos := 24, totalCommittedTokens := 4,
    postRoMode := 2, certMask := 255, digestChainLen := 3, rolledBack := false }

theorem refute_unreset_ro_mode_after_spec_rollout :
    ¬ (∀ r : LazyCheckpointSpecRollout,
        decide (buggyUnresetRoModeRollout r = lazyCheckpointSpecRolloutAdmitted r) = true) :=
  refuteOptimization_disproves [witnessUnresetRoModeRollout]
    lazyCheckpointSpecRolloutAdmitted buggyUnresetRoModeRollout
    (fun _ safe cand => decide (cand = safe)) witnessUnresetRoModeRollout (by decide)

end BeyondTransformerEdvm.MconeSpeculativeMultiRootAndLazyCheckpointSoundness

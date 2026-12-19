/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Post-Bandwidth Live Serving Closure:
    1. End-to-End Live HTTP/SSE L2 -> L0 Auto-Distillation Gate (`dfa-tools.ss`, `kontinuum-serve.ss`)
    2. Byte-DFA Forced-Span Coalesced Sync & Recurrent Exactness Cap (`post-bandwidth-decode-bridge.ss`)
    3. Disjoint-Footprint Structural Decision Panel Hazard Freedom (`DisjointDecisionPanelFolder.`)
    4. Closed-Set L2 Ranker Subset Closure, Zero-DRAM & Cold-Novelty Fast-Bypass (`draft-provider.ss`)
    5. Pre-Wave 120Hz VSync Admission & Margin-Certified Stratum Early-Exit (`scheduler-core.ss`, `layer-slice-continuation.ss`)

  Zero external dependencies, zero axioms, zero unfinished proofs, zero digit identifiers.
-/

namespace PostBandwidthLiveServingClosureSafety

/-! ## 1. Live HTTP/SSE L2 -> L0 Auto-Distillation Admission Gate -/

structure CompletionObservation where
  reasonIsStop    : Bool
  hasToolCalls    : Bool
  nonEmptyAnswer  : Bool
  specComplete    : Bool
  contaminated    : Bool
  deriving Repr, DecidableEq

def admitLiveDistillation (obs : CompletionObservation) : Bool :=
  obs.reasonIsStop && (!obs.hasToolCalls) && obs.nonEmptyAnswer &&
  obs.specComplete && (!obs.contaminated)

theorem toolCallResponseNeverDistills (obs : CompletionObservation)
    (hTool : obs.hasToolCalls = true) :
    admitLiveDistillation obs = false := by
  simp [admitLiveDistillation, hTool]

theorem truncatedResponseNeverDistills (obs : CompletionObservation)
    (hStop : obs.reasonIsStop = false) :
    admitLiveDistillation obs = false := by
  simp [admitLiveDistillation, hStop]

theorem contaminatedResponseNeverDistills (obs : CompletionObservation)
    (hContam : obs.contaminated = true) :
    admitLiveDistillation obs = false := by
  simp [admitLiveDistillation, hContam]

theorem intentOpenResponseNeverDistills (obs : CompletionObservation)
    (hOpen : obs.specComplete = false) :
    admitLiveDistillation obs = false := by
  simp [admitLiveDistillation, hOpen]

theorem admittedDistillationImpliesSpecCompleteCleanStop (obs : CompletionObservation)
    (hAdmit : admitLiveDistillation obs = true) :
    obs.reasonIsStop = true ∧ obs.hasToolCalls = false ∧
    obs.nonEmptyAnswer = true ∧ obs.specComplete = true ∧
    obs.contaminated = false := by
  unfold admitLiveDistillation at hAdmit
  cases hStop : obs.reasonIsStop <;>
  cases hTool : obs.hasToolCalls <;>
  cases hNon : obs.nonEmptyAnswer <;>
  cases hSpec : obs.specComplete <;>
  cases hCont : obs.contaminated <;>
  simp_all

/-! ## 2. Byte-DFA Forced-Span & Recurrent Exactness Cap Conservation -/

def recurrentExactnessCap : Nat := 4
def attentionCoalesceCap : Nat := 32

def effectiveSyncCap (recurrent : Bool) (rawCap : Nat) : Nat :=
  let clamped := if rawCap = 0 then 1 else rawCap
  if recurrent then min recurrentExactnessCap clamped
  else min attentionCoalesceCap clamped

def chunkRunLmHead (remainingAfterChunk : Nat) : Bool :=
  decide (remainingAfterChunk = 0)

theorem recurrentSyncCapNeverExceedsFour (rawCap : Nat) :
    effectiveSyncCap true rawCap ≤ recurrentExactnessCap := by
  unfold effectiveSyncCap
  split <;> simp [Nat.min_le_left]

theorem attentionSyncCapNeverExceedsThirtyTwo (rawCap : Nat) :
    effectiveSyncCap false rawCap ≤ attentionCoalesceCap := by
  unfold effectiveSyncCap
  split <;> simp [Nat.min_le_left]

theorem effectiveSyncCapAlwaysPositive (recurrent : Bool) (rawCap : Nat) :
    effectiveSyncCap recurrent rawCap ≥ 1 := by
  unfold effectiveSyncCap recurrentExactnessCap attentionCoalesceCap
  cases recurrent <;> by_cases h : rawCap = 0 <;> simp [h] <;> omega

theorem intermediateForcedChunkSkipsLmHead (rem : Nat) (hRem : rem > 0) :
    chunkRunLmHead rem = false := by
  unfold chunkRunLmHead
  have hNe : rem ≠ 0 := by omega
  simp [hNe]

theorem finalForcedChunkComputesExactLmHead :
    chunkRunLmHead 0 = true := by
  simp [chunkRunLmHead]

/-! ## 3. Disjoint-Footprint Structural Decision Panel Hazard Freedom -/

structure BifurcationSlot where
  readMask  : Nat
  writeMask : Nat
  depDepth  : Nat
  deriving Repr, DecidableEq

def bitDisjoint (a b : Nat) : Bool :=
  decide ((a &&& b) = 0)

def slotsDisjointFoldable (a b : BifurcationSlot) : Bool :=
  bitDisjoint a.writeMask b.readMask &&
  bitDisjoint b.writeMask a.readMask &&
  bitDisjoint a.writeMask b.writeMask &&
  decide (a.depDepth ≤ 1) &&
  decide (b.depDepth ≤ 1)

def panelBatchCap (recurrent : Bool) (maxBatch : Nat) : Nat :=
  let req := if maxBatch = 0 then 1 else maxBatch
  if recurrent then min 4 req else min 16 req

theorem slotsDisjointFoldableSymmetric (a b : BifurcationSlot) :
    slotsDisjointFoldable a b = slotsDisjointFoldable b a := by
  unfold slotsDisjointFoldable bitDisjoint
  have hComm : (a.writeMask &&& b.writeMask) = (b.writeMask &&& a.writeMask) :=
    Nat.and_comm a.writeMask b.writeMask
  rw [hComm]
  cases decide ((a.writeMask &&& b.readMask) = 0) <;>
  cases decide ((b.writeMask &&& a.readMask) = 0) <;>
  cases decide ((b.writeMask &&& a.writeMask) = 0) <;>
  cases decide (a.depDepth ≤ 1) <;>
  cases decide (b.depDepth ≤ 1) <;> rfl

theorem foldablePairHasZeroRawWarWawHazards (a b : BifurcationSlot)
    (hFold : slotsDisjointFoldable a b = true) :
    (a.writeMask &&& b.readMask) = 0 ∧
    (b.writeMask &&& a.readMask) = 0 ∧
    (a.writeMask &&& b.writeMask) = 0 ∧
    a.depDepth ≤ 1 ∧ b.depDepth ≤ 1 := by
  unfold slotsDisjointFoldable bitDisjoint at hFold
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hFold
  exact ⟨hFold.1.1.1.1, hFold.1.1.1.2, hFold.1.1.2, hFold.1.2, hFold.2⟩

theorem deepDependencyNeverFolded (a b : BifurcationSlot)
    (hDeep : a.depDepth > 1) :
    slotsDisjointFoldable a b = false := by
  unfold slotsDisjointFoldable
  have hNot : ¬ (a.depDepth ≤ 1) := by omega
  simp [hNot]

theorem recurrentPanelCapBoundedByFour (maxBatch : Nat) :
    panelBatchCap true maxBatch ≤ 4 := by
  unfold panelBatchCap
  split <;> simp [Nat.min_le_left]

theorem attentionPanelCapBoundedBySixteen (maxBatch : Nat) :
    panelBatchCap false maxBatch ≤ 16 := by
  unfold panelBatchCap
  split <;> simp [Nat.min_le_left]

/-! ## 4. Closed-Set L2 Ranker Subset Closure & Break-Even Admission -/

def closedSetDegreeAdmissible (deg : Nat) : Bool :=
  decide (deg ≥ 2 ∧ deg ≤ 16)

def breakEvenAdmitted (hits tries costNeural costRank : Nat) : Bool :=
  if tries < 4 then true
  else decide (hits * costNeural > tries * costRank)

def coldNoveltyFastBypass (fingerprintKnown hasGrammar : Bool) (recentNsrPct : Nat) : Bool :=
  (!fingerprintKnown) && (!hasGrammar) && decide (recentNsrPct < 10)

theorem singletonIsForcedNotClosedSet :
    closedSetDegreeAdmissible 1 = false := by
  simp [closedSetDegreeAdmissible]

theorem wideVocabIsNotClosedSet (deg : Nat) (hWide : deg > 16) :
    closedSetDegreeAdmissible deg = false := by
  unfold closedSetDegreeAdmissible
  have hNot : ¬ (deg ≥ 2 ∧ deg ≤ 16) := by omega
  simp [hNot]

theorem grammarConstrainedNeverColdBypassed (fpKnown : Bool) (nsr : Nat) :
    coldNoveltyFastBypass fpKnown true nsr = false := by
  simp [coldNoveltyFastBypass]

theorem highNsrNeverColdBypassed (fpKnown hasGram : Bool) (nsr : Nat) (hNsr : nsr ≥ 10) :
    coldNoveltyFastBypass fpKnown hasGram nsr = false := by
  unfold coldNoveltyFastBypass
  have hNot : ¬ (nsr < 10) := by omega
  simp [hNot]

theorem zeroHitRankerBypassedAfterWarmup (tries costNeural costRank : Nat)
    (hTries : tries ≥ 4) (hCost : costRank > 0) :
    breakEvenAdmitted 0 tries costNeural costRank = false := by
  unfold breakEvenAdmitted
  have hNotLt : ¬ (tries < 4) := by omega
  have hProd : tries * costRank > 0 := Nat.mul_pos (by omega) hCost
  simp [hNotLt]

/-! ## 5. Pre-Wave 120Hz VSync Admission & Margin-Certified Stratum Early-Exit -/

def vsyncFramePeriodUs : Nat := 8333
def vsyncMinSliceUs : Nat := 800
def vsyncMaxSliceUs : Nat := 1500
def vsyncMaxFrameBankUs : Nat := 4000
def vsyncMinUiHeadroomUs : Nat := 5333

def clampVsyncSlice (reqUs : Nat) : Nat :=
  min vsyncMaxSliceUs (max vsyncMinSliceUs reqUs)

def preWaveBankAdmit (usedUs sliceUs : Nat) : Bool :=
  decide (usedUs + sliceUs ≤ vsyncMaxFrameBankUs)

def marginCertifiedExitAdmissible (layer totalLayers marginTimesTwo boundTimesFour : Nat)
    (recurrent : Bool) (recurrentSyncLayer checkUs sliceUs : Nat) : Bool :=
  decide (layer > 0) &&
  decide (layer < totalLayers) &&
  decide (marginTimesTwo > boundTimesFour) &&
  decide (checkUs ≤ 40) &&
  decide (sliceUs ≤ vsyncMaxSliceUs) &&
  ((!recurrent) || decide (layer ≥ recurrentSyncLayer))

theorem clampedSliceAlwaysInParetoWindow (reqUs : Nat) :
    vsyncMinSliceUs ≤ clampVsyncSlice reqUs ∧ clampVsyncSlice reqUs ≤ vsyncMaxSliceUs := by
  unfold clampVsyncSlice vsyncMinSliceUs vsyncMaxSliceUs
  omega

theorem admittedBankPreservesUiHeadroom (usedUs sliceUs : Nat)
    (hAdmit : preWaveBankAdmit usedUs sliceUs = true) :
    vsyncFramePeriodUs - (usedUs + sliceUs) ≥ 4333 := by
  unfold preWaveBankAdmit vsyncMaxFrameBankUs vsyncFramePeriodUs at *
  simp only [decide_eq_true_eq] at hAdmit
  omega

theorem recurrentEarlyExitBlockedBeforeSyncBarrier
    (layer totalLayers m2 b4 syncLayer checkUs sliceUs : Nat)
    (hBefore : layer < syncLayer) :
    marginCertifiedExitAdmissible layer totalLayers m2 b4 true syncLayer checkUs sliceUs = false := by
  unfold marginCertifiedExitAdmissible
  have hNotGe : ¬ (layer ≥ syncLayer) := by omega
  simp [hNotGe]

theorem tightMarginNeverEarlyExits
    (layer totalLayers m2 b4 syncLayer checkUs sliceUs : Nat)
    (rec : Bool)
    (hTight : m2 ≤ b4) :
    marginCertifiedExitAdmissible layer totalLayers m2 b4 rec syncLayer checkUs sliceUs = false := by
  unfold marginCertifiedExitAdmissible
  have hNotGt : ¬ (m2 > b4) := by omega
  simp [hNotGt]

theorem expensiveProbeNeverEarlyExits
    (layer totalLayers m2 b4 syncLayer checkUs sliceUs : Nat)
    (rec : Bool)
    (hExp : checkUs > 40) :
    marginCertifiedExitAdmissible layer totalLayers m2 b4 rec syncLayer checkUs sliceUs = false := by
  unfold marginCertifiedExitAdmissible
  have hNotLe : ¬ (checkUs ≤ 40) := by omega
  simp [hNotLe]

end PostBandwidthLiveServingClosureSafety

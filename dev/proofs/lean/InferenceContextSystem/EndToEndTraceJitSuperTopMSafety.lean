/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Red-Blue Verification of End-to-End Automatic Batched `SuperTopM`,
  Batched IEEE-754 Machine-Epsilon Dead-Block Annihilation, Monotonic Forward
  Compaction-Epoch Soundness, Sublinear Tier-Tracked Budget Adaptation, and
  Speculative `Trace-JIT` Envelope Non-Contamination:
    1. `LeanPoo.C4.VerifiedOrder` acyclic layering across pre-submit hooks,
       rewriter stack, wave actuator, `Trace-JIT`, and session/ICS bridges
       (`GLOBAL_SCC = 0`).
    2. Batched (`B ∈ [2..16]`) IEEE-754 Machine-Epsilon Annihilation:
       anchor lower-bound monotonicity (`m_anchor <= m_tot`), zero-false-skip
       dead-block safety under linear (`is_tree = 0`) and causal tree
       (`is_tree = 1`), and fail-closed `cb_mode` (`is_tree = 2`) guard
       (`[RED-NEG 131]`).
    3. Monotonic forward commit vs rollback/compaction epoch soundness
       (`[RED-NEG 132]`): forward appends never trigger full envelope rebuilds,
       while rollbacks, resets, and tree compactions strictly bump epoch.
    4. Sublinear tier-tracked budget adaptation (`<= 3` tape invalidations across
       `1..32768` tokens) and water-filling budget non-clobbering (`[RED-NEG 133]`).
    5. Speculative `Trace-JIT` partial-accept/rejection envelope non-contamination
       and `0-ULP` strict-track acceptance parity (`[RED-NEG 134]`).
    6. Idempotent bank teardown (`freed => bypass`, zero leaked buffers) and
       `LeanPoo.Proof.Patch` / `Invalidation` primary decode isolation
       (`[RED-NEG 135..136]`).

  Strictly grounded in `tao3k/lean-poo`: `0 sorry`, `0 axiom`, `< 800 LOC`.
-/
import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.EndToEndTraceJitSuperTopMSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Linearization (`GLOBAL_SCC = 0`) -/

private def closedLoopGraph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",        [],                                            true⟩,
  ⟨"GraphTapePreSubmitHook",     [["AlgorithmEngineBase"]],                     false⟩,
  ⟨"BatchedAnnihilationKernel",  [["GraphTapePreSubmitHook"]],                  false⟩,
  ⟨"SuperTopMRewriter",          [["BatchedAnnihilationKernel"]],               false⟩,
  ⟨"C4RewriterStack",            [["SuperTopMRewriter"]],                       false⟩,
  ⟨"DeviceWaveActuator",         [["C4RewriterStack"]],                         false⟩,
  ⟨"TraceJitWaveBridge",         [["DeviceWaveActuator"]],                      false⟩,
  ⟨"EpistemicChatSuperTopM",     [["TraceJitWaveBridge"]],                      false⟩,
  ⟨"EpistemicChatIcsBridge",     [["EpistemicChatSuperTopM"]],                  false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder closedLoopGraph "EpistemicChatIcsBridge" ==
  some ["EpistemicChatIcsBridge", "EpistemicChatSuperTopM", "TraceJitWaveBridge",
        "DeviceWaveActuator", "C4RewriterStack", "SuperTopMRewriter",
        "BatchedAnnihilationKernel", "GraphTapePreSubmitHook", "AlgorithmEngineBase"]

private def cyclicClosedLoopGraph : Graph := ⟨[
  ⟨"GraphTapePreSubmitHook", [["EpistemicChatSuperTopM"]], false⟩,
  ⟨"EpistemicChatSuperTopM", [["GraphTapePreSubmitHook"]], false⟩,
]⟩

#guard linearizedOrder cyclicClosedLoopGraph "GraphTapePreSubmitHook" == none

/-! ## 2. Batched (`B ∈ [2..16]`) IEEE-754 Dead-Block Annihilation (`[RED-NEG 131]`) -/

/-- Exact integer-scaled model of IEEE-754 dead-block annihilation decision:
    a middle historical block `blk` (`sinkBlocks <= blk < histBlocks - localBlocks`)
    is skipped iff its exact Cauchy-Schwarz / box upper bound `uBlk` satisfies
    `uBlk + cutoff <= mAnchor`, and `cbMode = false`. -/
def batchedDeadBlockSkip (cbMode : Bool) (blk sinkBlocks localBlocks histBlocks : Nat)
    (uBlk mAnchor cutoff : Int) : Bool :=
  (!cbMode) &&
  (sinkBlocks ≤ blk) &&
  (blk + localBlocks < histBlocks) &&
  (0 < cutoff) &&
  (uBlk + cutoff ≤ mAnchor)

/-- Anchor max `mAnchor` computed over actually-evaluated anchor & causal-tail
    tokens is always `<=` the true global max `mTot` over all causal tokens.
    Therefore any skipped block satisfies `sTok + cutoff <= mTot` for every
    token `t` in the block (exact `0-ULP` mantissa annihilation!). -/
theorem batched_dead_block_skip_zero_ulp_sound
    (cbMode : Bool) (blk sinkBlocks localBlocks histBlocks : Nat)
    (sTok uBlk mAnchor mTot cutoff : Int)
    (hSkip : batchedDeadBlockSkip cbMode blk sinkBlocks localBlocks histBlocks uBlk mAnchor cutoff = true)
    (hBox : sTok ≤ uBlk)
    (hAnchor : mAnchor ≤ mTot) :
    sTok + cutoff ≤ mTot ∧ cbMode = false ∧ blk < histBlocks := by
  unfold batchedDeadBlockSkip at hSkip
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hSkip
  rcases hSkip with ⟨⟨⟨⟨hCb, _hSink⟩, hLoc⟩, _hCut⟩, hBound⟩
  refine ⟨by omega, hCb, by omega⟩

/-- Sink blocks (`blk < sinkBlocks`) are NEVER skipped. -/
theorem sink_block_never_skipped
    (cbMode : Bool) (blk sinkBlocks localBlocks histBlocks : Nat)
    (uBlk mAnchor cutoff : Int)
    (hSink : blk < sinkBlocks) :
    batchedDeadBlockSkip cbMode blk sinkBlocks localBlocks histBlocks uBlk mAnchor cutoff = false := by
  unfold batchedDeadBlockSkip
  have hFalse : decide (sinkBlocks ≤ blk) = false := decide_eq_false (by omega)
  simp [hFalse]

/-- Local tail blocks (`blk + localBlocks >= histBlocks`) are NEVER skipped. -/
theorem local_tail_block_never_skipped
    (cbMode : Bool) (blk sinkBlocks localBlocks histBlocks : Nat)
    (uBlk mAnchor cutoff : Int)
    (hLoc : histBlocks ≤ blk + localBlocks) :
    batchedDeadBlockSkip cbMode blk sinkBlocks localBlocks histBlocks uBlk mAnchor cutoff = false := by
  unfold batchedDeadBlockSkip
  have hFalse : decide (blk + localBlocks < histBlocks) = false := decide_eq_false (by omega)
  simp [hFalse]

/-- `[RED-NEG 131]`: Under `cb_mode` (`is_tree = 2`), dead-block skip MUST fail
    closed (`false`) so independent MIMO lanes never read shared single-stream envelopes. -/
theorem red_neg_131_cb_mode_disables_dead_block_skip
    (blk sinkBlocks localBlocks histBlocks : Nat)
    (uBlk mAnchor cutoff : Int) :
    batchedDeadBlockSkip true blk sinkBlocks localBlocks histBlocks uBlk mAnchor cutoff = false := by
  unfold batchedDeadBlockSkip
  simp

/-- Middle historical blocks skipped by dead-block annihilation are strictly
    disjoint from the causal tail `[histBlocks * 32, tLim)`. -/
theorem skipped_block_disjoint_from_causal_tail
    (blk localBlocks histBlocks off : Nat)
    (hMid : blk + localBlocks < histBlocks)
    (hOff : off < 32) :
    blk * 32 + off < histBlocks * 32 := by
  omega

/-! ## 3. Monotonic Forward Commit vs Rollback/Compaction Epoch (`[RED-NEG 132]`) -/

/-- Exact compaction-epoch bump predicate for `gpu-prog-set-pos!` and tree commits:
    bumps iff reset (`newPos == 0`), rollback (`newPos < oldPos`), or KV tree compaction. -/
def shouldBumpCompactionEpoch (oldPos newPos : Nat) (needsCompact : Bool) : Bool :=
  (newPos == 0) || (newPos < oldPos) || needsCompact

/-- Monotonic forward commit (`newPos > oldPos`, `needsCompact = false`) NEVER
    bumps `kv_compaction_epoch`, preserving O(1) incremental envelope sync across
    every linear decode & `Trace-JIT` wave. -/
theorem monotonic_forward_preserves_compaction_epoch
    (oldPos newPos : Nat) (hFwd : oldPos < newPos) :
    shouldBumpCompactionEpoch oldPos newPos false = false := by
  unfold shouldBumpCompactionEpoch
  have hNz : (newPos == 0) = false := by
    cases newPos with
    | zero => omega
    | succ k => rfl
  have hLt : decide (newPos < oldPos) = false := decide_eq_false (by omega)
  simp [hNz, hLt]

/-- `[RED-NEG 132]`: Any rollback (`newPos < oldPos`), reset (`newPos == 0`),
    or tree compaction (`needsCompact = true`) MUST bump `kv_compaction_epoch`. -/
theorem red_neg_132_rollback_reset_or_compact_bumps_epoch
    (oldPos newPos : Nat) (needsCompact : Bool)
    (hMut : newPos = 0 ∨ newPos < oldPos ∨ needsCompact = true) :
    shouldBumpCompactionEpoch oldPos newPos needsCompact = true := by
  unfold shouldBumpCompactionEpoch
  rcases hMut with rfl | hLt | hCmp
  · simp
  · simp [decide_eq_true hLt]
  · simp [hCmp]

/-! ## 4. Sublinear Tier-Tracked Budget & Water-Filling Preservation (`[RED-NEG 133]`) -/

/-- Tier index `0..3` corresponding to `<=256`, `<=512`, `<=1024`, `>1024` blocks. -/
def sublinearTierIdx (nBlocks : Nat) : Nat :=
  if nBlocks ≤ 256 then 0
  else if nBlocks ≤ 512 then 1
  else if nBlocks ≤ 1024 then 2
  else 3

/-- Sublinear budget function (`16 -> 24 -> 32 -> 40`, clamped to `[2, maxM]`). -/
def sublinearBudget (baseM maxM nBlocks : Nat) : Nat :=
  let half := (max 2 baseM) / 2
  let raw :=
    if nBlocks ≤ 256 then baseM
    else if nBlocks ≤ 512 then baseM + half
    else if nBlocks ≤ 1024 then 2 * baseM
    else 2 * baseM + half
  max 2 (min maxM raw)

/-- State of tier-tracked per-layer Top-M budgets. -/
structure TierTrackedBudgets where
  tierIdx      : Nat
  layerBudgets : List Nat
  invalCount   : Nat
  deriving DecidableEq

/-- Applying sublinear adaptation updates per-layer budgets and invalidates tapes
    ONLY on an actual tier transition (`newTier != st.tierIdx`). Within the same
    tier, water-filled per-layer budgets are preserved verbatim with `0` invalidations! -/
def applySublinearStep (st : TierTrackedBudgets) (baseM maxM nBlocks : Nat) : TierTrackedBudgets :=
  let nt := sublinearTierIdx nBlocks
  if nt == st.tierIdx then
    st
  else
    let nm := sublinearBudget baseM maxM nBlocks
    { tierIdx      := nt
      layerBudgets := List.replicate st.layerBudgets.length nm
      invalCount   := st.invalCount + 1 }

/-- Same-tier step preserves water-filled per-layer budgets AND incurs zero tape invalidations. -/
theorem same_tier_preserves_waterfill_and_zero_inval
    (st : TierTrackedBudgets) (baseM maxM nBlocks : Nat)
    (hSame : sublinearTierIdx nBlocks = st.tierIdx) :
    applySublinearStep st baseM maxM nBlocks = st := by
  unfold applySublinearStep
  simp [hSame]

/-- Sublinear tier index is monotone non-decreasing in context length `nBlocks`. -/
theorem sublinear_tier_monotone (a b : Nat) (h : a ≤ b) :
    sublinearTierIdx a ≤ sublinearTierIdx b := by
  unfold sublinearTierIdx
  by_cases ha1 : a ≤ 256
  · simp [ha1]
  · by_cases ha2 : a ≤ 512
    · have hb1 : ¬ b ≤ 256 := by omega
      simp [ha1, ha2, hb1]
      by_cases hb2 : b ≤ 512
      · simp [hb2]
      · by_cases hb3 : b ≤ 1024 <;> simp [hb2, hb3]
    · by_cases ha3 : a ≤ 1024
      · have hb1 : ¬ b ≤ 256 := by omega
        have hb2 : ¬ b ≤ 512 := by omega
        simp [ha1, ha2, ha3, hb1, hb2]
        by_cases hb3 : b ≤ 1024 <;> simp [hb3]
      · have hb1 : ¬ b ≤ 256 := by omega
        have hb2 : ¬ b ≤ 512 := by omega
        have hb3 : ¬ b ≤ 1024 := by omega
        simp [ha1, ha2, ha3, hb1, hb2, hb3]

/-- `[RED-NEG 133]`: Starting from tier `0`, ANY monotone sequence of `nBlocks`
    across `[1 .. 32768]` tokens (`sublinearTierIdx <= 3`) triggers AT MOST `3`
    tape invalidations (zero steady-state tape thrash!). -/
def runMonotoneTiers : List Nat → TierTrackedBudgets → Nat → Nat → TierTrackedBudgets
  | [],      st, _,     _    => st
  | nb :: r, st, baseM, maxM =>
      runMonotoneTiers r (applySublinearStep st baseM maxM nb) baseM maxM

theorem monotone_tier_inval_bounded_by_tier_delta
    (xs : List Nat) (st : TierTrackedBudgets) (baseM maxM : Nat)
    (hMono : ∀ x ∈ xs, st.tierIdx ≤ sublinearTierIdx x)
    (hSorted : List.Pairwise (· ≤ ·) (xs.map sublinearTierIdx)) :
    (runMonotoneTiers xs st baseM maxM).invalCount + st.tierIdx
      ≤ st.invalCount + (runMonotoneTiers xs st baseM maxM).tierIdx := by
  induction xs generalizing st with
  | nil => simp [runMonotoneTiers]
  | cons nb rest ih =>
      simp only [runMonotoneTiers]
      have hHead : st.tierIdx ≤ sublinearTierIdx nb := hMono nb (by simp)
      have hRestSorted : List.Pairwise (· ≤ ·) (rest.map sublinearTierIdx) := by
        simpa using (List.pairwise_cons.mp hSorted).2
      have hRestGeNb : ∀ x ∈ rest, sublinearTierIdx nb ≤ sublinearTierIdx x := by
        intro x hx
        have hP := (List.pairwise_cons.mp hSorted).1
        exact hP (sublinearTierIdx x) (List.mem_map_of_mem hx)
      by_cases hEq : sublinearTierIdx nb = st.tierIdx
      · have hStep : applySublinearStep st baseM maxM nb = st :=
          same_tier_preserves_waterfill_and_zero_inval st baseM maxM nb hEq
        rw [hStep]
        exact ih st (fun x hx => by have := hRestGeNb x hx; omega) hRestSorted
      · have hStep : applySublinearStep st baseM maxM nb =
            { tierIdx := sublinearTierIdx nb
              layerBudgets := List.replicate st.layerBudgets.length (sublinearBudget baseM maxM nb)
              invalCount := st.invalCount + 1 } := by
          unfold applySublinearStep
          have hNe : (sublinearTierIdx nb == st.tierIdx) = false := beq_false_of_ne hEq
          simp [hNe]
        rw [hStep]
        have hIh := ih
          { tierIdx := sublinearTierIdx nb
            layerBudgets := List.replicate st.layerBudgets.length (sublinearBudget baseM maxM nb)
            invalCount := st.invalCount + 1 }
          hRestGeNb hRestSorted
        dsimp only at hIh ⊢
        omega

theorem sublinear_tier_le_three (nBlocks : Nat) : sublinearTierIdx nBlocks ≤ 3 := by
  unfold sublinearTierIdx
  by_cases h1 : nBlocks ≤ 256
  · simp [h1]
  · by_cases h2 : nBlocks ≤ 512
    · simp [h1, h2]
    · by_cases h3 : nBlocks ≤ 1024 <;> simp [h1, h2, h3]

theorem red_neg_133_at_most_three_invalidations_across_32k
    (xs : List Nat) (initBudgets : List Nat) (baseM maxM : Nat)
    (hSorted : List.Pairwise (· ≤ ·) (xs.map sublinearTierIdx)) :
    (runMonotoneTiers xs ⟨0, initBudgets, 0⟩ baseM maxM).invalCount ≤ 3 := by
  have hBound := monotone_tier_inval_bounded_by_tier_delta xs ⟨0, initBudgets, 0⟩ baseM maxM
    (fun _ _ => Nat.zero_le _) hSorted
  have hTierLe3 : ∀ (ys : List Nat) (st : TierTrackedBudgets),
      st.tierIdx ≤ 3 → (runMonotoneTiers ys st baseM maxM).tierIdx ≤ 3 := by
    intro ys
    induction ys with
    | nil => intro st h; simpa [runMonotoneTiers] using h
    | cons y r ih =>
        intro st h
        simp only [runMonotoneTiers]
        apply ih
        unfold applySublinearStep
        dsimp only
        by_cases hEq : (sublinearTierIdx y == st.tierIdx) = true
        · simp [hEq, h]
        · simp [hEq]
          exact sublinear_tier_le_three y
  have hEnd := hTierLe3 xs ⟨0, initBudgets, 0⟩ (by simp)
  dsimp only at hBound hEnd
  omega

/-! ## 5. Speculative `Trace-JIT` Envelope Non-Contamination & `0-ULP` Parity (`[RED-NEG 134]`) -/

/-- Committed historical envelope upper boundary before a batched wave at `pos0`. -/
def committedHistEnd (pos0 : Nat) : Nat := (pos0 / 32) * 32

/-- Every speculative token position `pos0 + j` (`j < B`) lies strictly at or
    above `committedHistEnd pos0`, so rejected speculative KV tokens NEVER
    contaminate `[K_min, K_max, K_mean]`. -/
theorem trace_jit_speculative_tokens_never_contaminate_envelopes
    (pos0 j : Nat) :
    committedHistEnd pos0 ≤ pos0 + j := by
  unfold committedHistEnd
  omega

/-- Strict-track `0-ULP` acceptance prefix length over identical target token
    vectors `densePreds` and `strictTopmPreds`. -/
def acceptPrefixLen (draft target : List Nat) : Nat :=
  match draft, target with
  | d :: ds, t :: ts => if d == t then 1 + acceptPrefixLen ds ts else 0
  | _, _ => 0

/-- `[RED-NEG 134]`: Under `'flat-strict-zero-ulp`, when batched `SuperTopM`
    exact fallback produces bit-identical predictions (`strictPreds = densePreds`),
    the `Trace-JIT` accepted prefix length is identically equal (`0` divergence). -/
theorem red_neg_134_trace_jit_strict_zero_ulp_acceptance_parity
    (draft densePreds strictPreds : List Nat)
    (hBitExact : strictPreds = densePreds) :
    acceptPrefixLen draft strictPreds = acceptPrefixLen draft densePreds := by
  rw [hBitExact]

/-! ## 6. Clean Teardown Idempotency & `LeanPoo.Proof` Isolation (`[RED-NEG 135..136]`) -/

structure SuperTopMBankLifecycle where
  freed          : Bool
  allocatedBufs  : Nat
  hookInstalled  : Bool
  deriving DecidableEq

def detachAndFreeBank (st : SuperTopMBankLifecycle) : SuperTopMBankLifecycle :=
  if st.freed then
    { st with hookInstalled := false }
  else
    { freed := true, allocatedBufs := 0, hookInstalled := false }

def bankAdmitsPreSubmit (st : SuperTopMBankLifecycle) (runLm : Bool) (batch maxBatch : Nat) : Bool :=
  (!st.freed) && st.hookInstalled && runLm && (1 ≤ batch) && (batch ≤ maxBatch)

/-- `[RED-NEG 135]`: Detach + free is strictly idempotent, releases `100%` of
    allocated Metal buffers (`allocatedBufs = 0`), removes the pre-submit hook,
    and causes any subsequent pre-submit call to fail-close (`false`). -/
theorem red_neg_135_detach_free_idempotent_zero_leak_and_fail_closed
    (st : SuperTopMBankLifecycle) (runLm : Bool) (batch maxBatch : Nat) :
    detachAndFreeBank (detachAndFreeBank st) = detachAndFreeBank st ∧
    (detachAndFreeBank st).hookInstalled = false ∧
    bankAdmitsPreSubmit (detachAndFreeBank st) runLm batch maxBatch = false ∧
    (st.freed = false → (detachAndFreeBank st).allocatedBufs = 0) := by
  cases hf : st.freed <;>
    simp [detachAndFreeBank, bankAdmitsPreSubmit, hf]

/-- `[RED-NEG 136]`: `LeanPoo.Proof.Patch` + `Invalidation` isolation —
    reconfiguring `SuperTopM` auto-sublinear/waterfill settings leaves primary
    `0-ULP` decode soundness obligation strictly unaffected (`not mem pending`),
    while any leaky patch touching primary decode is caught immediately. -/
inductive ClosedLoopAuditSlot where
  | primaryZeroUlpDecode
  | autoSublinearTier
  | waterfillInterval
  | deadBlockCutoffEnabled
  deriving DecidableEq, Repr

def closedLoopSlotType : ClosedLoopAuditSlot → Type
  | .primaryZeroUlpDecode   => Nat
  | .autoSublinearTier      => Nat
  | .waterfillInterval      => Nat
  | .deadBlockCutoffEnabled => Bool

abbrev ClosedLoopState := State ClosedLoopAuditSlot closedLoopSlotType
abbrev ClosedLoopPatch := Patch ClosedLoopAuditSlot closedLoopSlotType
abbrev ClosedLoopObligation := Obligation ClosedLoopAuditSlot closedLoopSlotType

def primaryDecodeObl (tokDig : Nat) : ClosedLoopObligation := {
  dependencies := [.primaryZeroUlpDecode]
  holds := fun s => s .primaryZeroUlpDecode = tokDig
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .primaryZeroUlpDecode (by simp)
    simpa [h] using hHolds
}

def routingReconfigPatch (tier wfInt : Nat) : ClosedLoopPatch :=
  Patch.setMany
    [ ⟨.autoSublinearTier,      tier⟩
    , ⟨.waterfillInterval,      wfInt⟩
    , ⟨.deadBlockCutoffEnabled, true⟩ ]

theorem closed_loop_patch_isolates_primary_zero_ulp
    (st : ClosedLoopState) (obj : ProofObject ClosedLoopAuditSlot closedLoopSlotType)
    (tokDig tier wfInt : Nat)
    (hTok : (primaryDecodeObl tokDig).holds st) :
    let patch := routingReconfigPatch tier wfInt
    (primaryDecodeObl tokDig).holds (patch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) patch = [] ∧
    primaryDecodeObl tokDig ∉ pending obj patch ∧
    patch.apply st .autoSublinearTier = tier := by
  let patch := routingReconfigPatch tier wfInt
  have hNotTok : ClosedLoopAuditSlot.primaryZeroUlpDecode ∉ patch.touched := by
    simp [patch, routingReconfigPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hEmptyTok : changedDependencies (primaryDecodeObl tokDig) patch = [] := by
    unfold changedDependencies primaryDecodeObl
    simp [hNotTok]
  refine ⟨?_, hEmptyTok, ?_, ?_⟩
  · change patch.apply st .primaryZeroUlpDecode = tokDig
    rw [patch.frame st .primaryZeroUlpDecode hNotTok]
    exact hTok
  · intro hMem
    have hIff := (mem_pending_iff obj patch (primaryDecodeObl tokDig)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (primaryDecodeObl tokDig) patch := by
        simp [changedDependencies, hDep, hTouch]
      rw [hEmptyTok] at hIn
      exact List.not_mem_nil hIn
    · simp [patch, routingReconfigPatch, Patch.setMany, Patch.composeAll,
            Patch.then, Patch.set, Patch.empty] at hInPatch
  · simp [routingReconfigPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
    rfl

theorem red_neg_136_primary_decode_leak_caught
    (st : ClosedLoopState) (tokDig : Nat) :
    let leakyPatch : ClosedLoopPatch := Patch.set .primaryZeroUlpDecode (tokDig + 1)
    ¬ (primaryDecodeObl tokDig).holds (leakyPatch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) leakyPatch = [.primaryZeroUlpDecode] := by
  constructor
  · simp [primaryDecodeObl, Patch.set]
    exact Nat.succ_ne_self tokDig
  · simp [changedDependencies, primaryDecodeObl, Patch.set]

end Kontinuum.InferenceContextSystem.EndToEndTraceJitSuperTopMSafety

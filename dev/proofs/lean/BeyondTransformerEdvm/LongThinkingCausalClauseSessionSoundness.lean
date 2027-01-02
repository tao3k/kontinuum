import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness Proofs & Constructive Adversarial Refutations for
Beyond-Transformer Long-Thinking Causal Clause Sessions & Real-GGUF Submodel
Hydration (`dev/proofs/lean/BeyondTransformerEdvm/LongThinkingCausalClauseSessionSoundness.lean`):

  - Non-chronological causal clause DRed excision & independent branch preservation
  - Strictly monotone logical position compaction after dead-branch retraction
  - Ephemeral thinking scratchpad fold (zero active bleed, lossless dual-view audit)
  - Exact-lossless firewall & bounded certified convergence step decision
  - Clause-coupled elastic MoE residency reclamation dominance (UMA headroom & server reinvestment)
  - Real-GGUF tensor slice bounds & low-bit + EoRA compression dominance
  - Constructive adversarial refutations via `LeanPoo.Verification.refuteOptimization_disproves`

Zero `sorry`, zero external axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.LongThinkingCausalClauseSessionSoundness

open LeanPoo.Verification

-- ============================================================================
-- Non-Chronological Causal Clause Visibility & Logical Position Compaction
-- ============================================================================

/-- Token stamp recording its causal clause id (`0` = shared root prompt). -/
structure ClauseTokenStamp where
  clauseId     : Nat
  ancestorMask : Nat
  deriving Repr, DecidableEq

/-- Bit test `((mask / 2^cid) % 2) == 1`. -/
def bitSet (mask cid : Nat) : Bool :=
  ((mask >>> cid) &&& 1) == 1

/-- A token is visible to a query with `qAncMask` under `retractedMask` iff
    the token's clause is an ancestor of the query and not retracted. -/
def clauseTokenVisible (tok : ClauseTokenStamp) (qAncMask retractedMask : Nat) : Bool :=
  bitSet qAncMask tok.clauseId && !(bitSet retractedMask tok.clauseId)

/-- Retracting a clause updates the retraction bitmask by setting bit `cid`. -/
def retractClauseMask (retractedMask cid : Nat) : Nat :=
  retractedMask ||| (1 <<< cid)

/-- Any token belonging to a retracted clause is hidden immediately. -/
theorem retracted_clause_token_hidden (tok : ClauseTokenStamp) (qAncMask retractedMask : Nat)
    (hRet : bitSet retractedMask tok.clauseId = true) :
    clauseTokenVisible tok qAncMask retractedMask = false := by
  unfold clauseTokenVisible
  simp [hRet]

/-- Any surviving independent branch token whose clause bit is unset in `retractedMask`
    and set in `qAncMask` remains visible with zero semantic ghosting. -/
theorem independent_branch_preserved (tok : ClauseTokenStamp) (qAncMask retractedMask : Nat)
    (hAnc : bitSet qAncMask tok.clauseId = true)
    (hNotRet : bitSet retractedMask tok.clauseId = false) :
    clauseTokenVisible tok qAncMask retractedMask = true := by
  unfold clauseTokenVisible
  simp [hAnc, hNotRet]

/-- Compacted logical position counts strictly how many tokens survive in a prefix. -/
def compactedCount (vis : List Bool) : Nat :=
  match vis with
  | [] => 0
  | b :: rest => (if b then 1 else 0) + compactedCount rest

/-- Compacted count is bounded by the physical token count. -/
theorem compactedCount_le_length : ∀ (vis : List Bool), compactedCount vis ≤ vis.length
  | [] => Nat.le_refl 0
  | b :: rest => by
      unfold compactedCount
      have ih := compactedCount_le_length rest
      cases b <;> simp <;> omega

/-- Excising at least one dead-branch token strictly reduces compacted attention length. -/
theorem excision_strictly_shrinks_length (pre suf : List Bool) :
    compactedCount (pre ++ false :: suf) < (pre ++ false :: suf).length := by
  induction pre with
  | nil =>
      unfold compactedCount
      have h := compactedCount_le_length suf
      simp
      omega
  | cons b tl ih =>
      unfold compactedCount
      cases b <;> simp at ih ⊢ <;> omega

-- ============================================================================
-- Ephemeral Scratchpad Fold & Dual-View Audit Conservation
-- ============================================================================

/-- Visibility of a thinking scratchpad token for a post-think answer query. -/
def scratchpadTokenVisible (inAnswer folded auditView : Bool) : Bool :=
  if !inAnswer then
    true
  else
    !folded || auditView

/-- Folding the thinking scratchpad leaves zero active attention bleed into the answer. -/
theorem folded_scratchpad_zero_active_bleed :
    scratchpadTokenVisible true true false = false := rfl

/-- Enabling audit view restores full visibility with zero recomputation. -/
theorem audit_view_restores_folded_scratchpad :
    scratchpadTokenVisible true true true = true := rfl

/-- During active thinking, scratchpad tokens remain causally visible. -/
theorem active_thinking_sees_scratchpad (folded auditView : Bool) :
    scratchpadTokenVisible false folded auditView = true := by
  unfold scratchpadTokenVisible
  rfl

-- ============================================================================
-- Exact-Lossless Firewall & Certified Convergence Decision
-- ============================================================================

inductive ThinkingStepAction where
  | keepThinking
  | forceCloseBudget
  | forceCloseCertified
  | forceCloseSpin
  deriving Repr, DecidableEq

structure ThinkingSessionConfig where
  exactLossless  : Bool
  minThinkBudget : Nat
  maxThinkBudget : Nat
  spinThreshold  : Nat
  boundaryGrace  : Nat
  deriving Repr, DecidableEq

structure ThinkingStepInput where
  inThinking        : Bool
  alreadyClosed     : Bool
  thinkTokens       : Nat
  spinStreak        : Nat
  goalCertified     : Bool
  sentenceBoundary  : Bool
  deriving Repr, DecidableEq

def decideThinkingStep (cfg : ThinkingSessionConfig) (inp : ThinkingStepInput) : ThinkingStepAction :=
  if !inp.inThinking || inp.alreadyClosed || cfg.exactLossless then
    .keepThinking
  else if cfg.maxThinkBudget > 0 && inp.thinkTokens ≥ cfg.maxThinkBudget then
    .forceCloseBudget
  else if inp.thinkTokens < cfg.minThinkBudget then
    .keepThinking
  else if inp.goalCertified then
    .forceCloseCertified
  else if (inp.sentenceBoundary && inp.spinStreak ≥ cfg.spinThreshold) ||
          (inp.spinStreak ≥ cfg.spinThreshold + cfg.boundaryGrace) then
    .forceCloseSpin
  else
    .keepThinking

/-- Under `exactLossless = true`, the thinking session never forces early closure. -/
theorem exact_lossless_firewall_keeps_thinking
    (cfg : ThinkingSessionConfig) (inp : ThinkingStepInput)
    (hLossless : cfg.exactLossless = true) :
    decideThinkingStep cfg inp = .keepThinking := by
  unfold decideThinkingStep
  simp [hLossless]

/-- Without a hard budget cap, tokens below `minThinkBudget` never force early closure. -/
theorem min_budget_floor_prevents_premature_close
    (cfg : ThinkingSessionConfig) (inp : ThinkingStepInput)
    (hNoCap : cfg.maxThinkBudget = 0)
    (hBelow : inp.thinkTokens < cfg.minThinkBudget) :
    decideThinkingStep cfg inp = .keepThinking := by
  unfold decideThinkingStep
  simp [hNoCap, hBelow]

-- ============================================================================
-- Clause-Coupled MoE Reclamation & Real-GGUF Elastic Compression Dominance
-- ============================================================================

/-- Resident expert memory after unloading `unloadedExperts` from `activeExperts`. -/
def residentExpertBytes (activeExperts unloadedExperts bytesPerExpert : Nat) : Nat :=
  (activeExperts - unloadedExperts) * bytesPerExpert

/-- Unloading dead-branch or folded-think experts strictly decreases resident memory. -/
theorem clause_moe_unload_reduces_resident_bytes
    (active unloaded bytesPerExpert : Nat)
    (hUnlPos : 0 < unloaded)
    (hBound : unloaded ≤ active)
    (hBytesPos : 0 < bytesPerExpert) :
    residentExpertBytes active unloaded bytesPerExpert <
    residentExpertBytes active 0 bytesPerExpert := by
  unfold residentExpertBytes
  have hSub : active - unloaded < active - 0 := by omega
  exact Nat.mul_lt_mul_of_pos_right hSub hBytesPos

/-- GGUF tensor slice is admissible iff `offset + sliceBytes ≤ shardBytes`. -/
def ggufSliceAdmissible (offset sliceBytes shardBytes : Nat) : Bool :=
  decide (offset + sliceBytes ≤ shardBytes)

/-- Validated GGUF slice guarantees no out-of-bounds shard access. -/
theorem ggufSliceAdmissible_bounds (offset sliceBytes shardBytes : Nat)
    (hOk : ggufSliceAdmissible offset sliceBytes shardBytes = true) :
    offset + sliceBytes ≤ shardBytes := by
  unfold ggufSliceAdmissible at hOk
  exact of_decide_eq_true hOk

/-- FP32 byte footprint of one MoE expert (3 matrices: gate, up, down). -/
def expertFp32Bytes (hdim moed : Nat) : Nat :=
  3 * hdim * moed * 4

/-- `Q2_0_EMMU` (2 bits/weight + 8B scale per 32-elem block) + rank-`r` FP32 EoRA bytes per expert. -/
def expertElasticQ2EoraBytes (hdim moed rank : Nat) : Nat :=
  let nWeights := 3 * hdim * moed
  let q2Bytes := (nWeights / 32) * 16
  let eoraBytes := (2 * (hdim + moed) * rank + (moed + hdim) * rank) * 4
  q2Bytes + eoraBytes

/-- For real Qwen4-35B-A3B expert geometry `(2048, 512)` with rank `2`, elastic storage reclaims >80% RAM vs FP32. -/
theorem qwen4_real_expert_elastic_dominates_fp32 :
    expertElasticQ2EoraBytes 2048 512 2 * 5 < expertFp32Bytes 2048 512 := by
  decide

/-- For real Gemma-4-26B-A4B expert geometry `(2816, 704)` with rank `2`, elastic storage reclaims >80% RAM vs FP32. -/
theorem gemma4_real_expert_elastic_dominates_fp32 :
    expertElasticQ2EoraBytes 2816 704 2 * 5 < expertFp32Bytes 2816 704 := by
  decide

-- ============================================================================
-- Constructive Adversarial Refutations (`refuteOptimization_disproves`)
-- ============================================================================

def unsafeCloseIgnoringLossless (inp : ThinkingStepInput) : ThinkingStepAction :=
  if inp.inThinking && !inp.alreadyClosed && (inp.goalCertified || inp.spinStreak ≥ 3) then
    .forceCloseCertified
  else
    .keepThinking

def losslessRefuteWitness : ThinkingSessionConfig × ThinkingStepInput :=
  ({ exactLossless := true, minThinkBudget := 32, maxThinkBudget := 256,
     spinThreshold := 4, boundaryGrace := 8 },
   { inThinking := true, alreadyClosed := false, thinkTokens := 64,
     spinStreak := 5, goalCertified := true, sentenceBoundary := true })

theorem refute_unguarded_early_close_under_lossless :
    ¬ (∀ w : ThinkingSessionConfig × ThinkingStepInput,
        decide (unsafeCloseIgnoringLossless w.2 = decideThinkingStep w.1 w.2) = true) := by
  refine refuteOptimization_disproves [losslessRefuteWitness]
    (fun w => decideThinkingStep w.1 w.2)
    (fun w => unsafeCloseIgnoringLossless w.2)
    (fun _ safe cand => decide (cand = safe)) losslessRefuteWitness ?_
  decide

def unsafeScratchpadRetainingBleed (_inAnswer _folded _auditView : Bool) : Bool := true

theorem refute_unisolated_scratchpad_bleed :
    ¬ (∀ x : Bool × Bool × Bool,
        decide (unsafeScratchpadRetainingBleed x.1 x.2.1 x.2.2 =
                scratchpadTokenVisible x.1 x.2.1 x.2.2) = true) := by
  refine refuteOptimization_disproves [(true, true, false)]
    (fun x => scratchpadTokenVisible x.1 x.2.1 x.2.2)
    (fun x => unsafeScratchpadRetainingBleed x.1 x.2.1 x.2.2)
    (fun _ safe cand => decide (cand = safe)) (true, true, false) ?_
  decide

def unsafePrefixOnlyRetract (tok : ClauseTokenStamp) (_qAncMask retractedMask : Nat) : Bool :=
  !(bitSet retractedMask tok.clauseId)

def crossBranchWitness : ClauseTokenStamp × Nat × Nat :=
  ({ clauseId := 2, ancestorMask := 5 }, 3, 0)

theorem refute_non_ancestor_branch_leak :
    ¬ (∀ w : ClauseTokenStamp × Nat × Nat,
        decide (unsafePrefixOnlyRetract w.1 w.2.1 w.2.2 =
                clauseTokenVisible w.1 w.2.1 w.2.2) = true) := by
  refine refuteOptimization_disproves [crossBranchWitness]
    (fun w => clauseTokenVisible w.1 w.2.1 w.2.2)
    (fun w => unsafePrefixOnlyRetract w.1 w.2.1 w.2.2)
    (fun _ safe cand => decide (cand = safe)) crossBranchWitness ?_
  decide

def unsafeGgufSliceCheck (offset sliceBytes shardBytes : Nat) : Bool :=
  decide (offset ≤ shardBytes && sliceBytes ≤ shardBytes)

theorem refute_overflowing_gguf_slice_check :
    ¬ (∀ t : Nat × Nat × Nat,
        decide (unsafeGgufSliceCheck t.1 t.2.1 t.2.2 =
                ggufSliceAdmissible t.1 t.2.1 t.2.2) = true) := by
  refine refuteOptimization_disproves [(800, 400, 1000)]
    (fun t => ggufSliceAdmissible t.1 t.2.1 t.2.2)
    (fun t => unsafeGgufSliceCheck t.1 t.2.1 t.2.2)
    (fun _ safe cand => decide (cand = safe)) (800, 400, 1000) ?_
  decide

def unsafeRetainDeadClauseExperts (active _unloaded bytesPerExpert : Nat) : Nat :=
  active * bytesPerExpert

theorem refute_dead_clause_expert_retention :
    ¬ (∀ t : Nat × Nat × Nat,
        decide (unsafeRetainDeadClauseExperts t.1 t.2.1 t.2.2 =
                residentExpertBytes t.1 t.2.1 t.2.2) = true) := by
  refine refuteOptimization_disproves [(16, 6, 4096)]
    (fun t => residentExpertBytes t.1 t.2.1 t.2.2)
    (fun t => unsafeRetainDeadClauseExperts t.1 t.2.1 t.2.2)
    (fun _ safe cand => decide (cand = safe)) (16, 6, 4096) ?_
  decide

end BeyondTransformerEdvm.LongThinkingCausalClauseSessionSoundness

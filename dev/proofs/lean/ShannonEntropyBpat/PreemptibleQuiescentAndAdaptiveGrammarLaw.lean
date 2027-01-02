/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal laws for:
  1. Preemptible post-turn quiescent residency maintenance (bounding turn-arrival
     lockout to at most 1 layer and Over-RAM turn-boundary replacement fanout <= 2).
  2. Short-prompt 50%-mass KV-fidelity preservation in `mg_moe_coalesce_res_1cb`
     (`sl_c4` restricted strictly to closed-set shortlists under Bounded-KL).
  3. Monotonic persistent shortlist buffer reuse and exact GPU shortlist argmax
     preservation under speculative enum grounding.
  4. Prompt-seeded `StreamingAstDrafter` lexical turn isolation, cross-phase
     linear spine-tip extension soundness (`gdn_ro = 1`, `branches = 0`), and
     open-span live silicon entropy reset.
-/

namespace Kontinuum.ShannonEntropyBpat.PreemptibleQuiescentAndAdaptiveGrammarLaw

def flArgmax : Nat := 52429
def flExact  : Nat := 65536

-- ============================================================================
-- 1. Preemptible Post-Turn Quiescent Promotion Cap & Layer Yield Bound
-- ============================================================================

def quiescentPostTurnPromoteCap (activeTurns : Nat) (overRam : Bool) (rawCap : Nat) : Nat :=
  if activeTurns > 0 then 0
  else if overRam then min rawCap 2
  else rawCap

def layersCompletedBeforeYield (nl arriveLayer : Nat) : Nat :=
  min nl arriveLayer

theorem quiescent_post_turn_cap_zero_when_active (atn : Nat) (ov : Bool) (rc : Nat)
    (hAct : atn > 0) :
    quiescentPostTurnPromoteCap atn ov rc = 0 := by
  unfold quiescentPostTurnPromoteCap
  split <;> omega

theorem quiescent_post_turn_overram_cap_bounded (rc : Nat) :
    quiescentPostTurnPromoteCap 0 true rc ≤ 2 := by
  unfold quiescentPostTurnPromoteCap
  simp only [Nat.lt_irrefl, ↓reduceIte]
  omega

theorem quiescent_yield_halts_before_remaining_layers (nl arriveLayer : Nat)
    (hArr : arriveLayer ≤ nl) :
    layersCompletedBeforeYield nl arriveLayer ≤ arriveLayer := by
  unfold layersCompletedBeforeYield
  omega

theorem counterexample_unpreempted_actor_locks_all_40_layers :
    layersCompletedBeforeYield 40 1 = 1 ∧ 1 < 40 := by
  decide

-- ============================================================================
-- 2. Short-Prompt 50%-Mass KV-Fidelity Preservation in `mg_moe_coalesce_res_1cb`
-- ============================================================================

def coalesceModeBits (shortlistLen flRootQ16 : Nat) : Nat :=
  if shortlistLen > 0 && flRootQ16 < flArgmax then 1 else 0

def packCoalesceMeta (layerIdx kMin rootB shortlistLen flRootQ16 : Nat) : Nat :=
  (layerIdx * 65536) + ((kMin % 256) * 256) + ((rootB % 64) * 4) +
    coalesceModeBits shortlistLen flRootQ16

def decodeSlC4 (mp : Nat) : Bool := (mp % 2) == 1
def decodeRootB (mp : Nat) : Nat := (mp / 4) % 64
def decodeKMin (mp : Nat) : Nat := (mp / 256) % 256
def decodeLayerIdx (mp : Nat) : Nat := mp / 65536

theorem coalesce_mode_bits_bounded (sl fl : Nat) :
    coalesceModeBits sl fl < 2 := by
  unfold coalesceModeBits
  split <;> omega

theorem coalesce_mode_bits_zero_for_short_prompts_and_exact (sl fl : Nat)
    (hGuard : sl = 0 ∨ fl ≥ flArgmax) :
    coalesceModeBits sl fl = 0 := by
  unfold coalesceModeBits
  rcases hGuard with hSl | hFl
  · simp [hSl]
  · have hNot : ¬ (fl < flArgmax) := by omega
    simp [hNot]

theorem pack_coalesce_meta_roundtrips_all_fields
    (li km rb sl fl : Nat)
    (hKm : km < 256) (hRb : rb < 64) :
    decodeLayerIdx (packCoalesceMeta li km rb sl fl) = li ∧
    decodeKMin (packCoalesceMeta li km rb sl fl) = km ∧
    decodeRootB (packCoalesceMeta li km rb sl fl) = rb := by
  have hMode : coalesceModeBits sl fl < 2 := coalesce_mode_bits_bounded sl fl
  unfold packCoalesceMeta decodeLayerIdx decodeKMin decodeRootB
  rw [Nat.mod_eq_of_lt hKm, Nat.mod_eq_of_lt hRb]
  omega

theorem short_prompt_keeps_sl_c4_disabled (li km rb fl : Nat) :
    decodeSlC4 (packCoalesceMeta li km rb 0 fl) = false := by
  unfold packCoalesceMeta decodeSlC4 coalesceModeBits
  simp
  omega

def nonRootRowAdmitted50Pct (fl resK actK totW resW : Nat) : Bool :=
  (resK == actK) || (fl < flArgmax && resK ≥ 2 && totW > 0 && resW * 65536 ≥ totW * 32768)

theorem counterexample_50pct_rejects_under_covered_short_prompt_row :
    nonRootRowAdmitted50Pct 45430 1 8 1000 250 = false ∧
    nonRootRowAdmitted50Pct 45430 2 8 1000 550 = true := by
  decide

-- ============================================================================
-- 3. Persistent Monotonic Shortlist Buffer Reuse & Speculative Grounding Safety
-- ============================================================================

def persistentShortlistBufReusable (bufId curCap needLen : Nat) (valid : Bool) : Bool :=
  valid && needLen > 0 && curCap ≥ needLen && bufId < 1000000

def nextShortlistBufId (curId curCap needLen nextFreshId : Nat) (valid : Bool) : Nat :=
  if persistentShortlistBufReusable curId curCap needLen valid then curId else nextFreshId

theorem persistent_shortlist_buf_stable_across_hops
    (curId curCap needLen freshId : Nat)
    (hId : curId < 1000000) (hNeed : needLen > 0) (hCap : curCap ≥ needLen) :
    nextShortlistBufId curId curCap needLen freshId true = curId := by
  unfold nextShortlistBufId persistentShortlistBufReusable
  simp [hId, hNeed, hCap]

theorem persistent_shortlist_buf_grows_when_capacity_exceeded
    (curId curCap needLen freshId : Nat) (hOver : needLen > curCap) :
    nextShortlistBufId curId curCap needLen freshId true = freshId := by
  unfold nextShortlistBufId persistentShortlistBufReusable
  have hNot : ¬ (curCap ≥ needLen) := by omega
  simp [hNot]

def verifiedShortlistOutcome (guess gpuWin : Nat) : Nat :=
  if guess == gpuWin then guess else gpuWin

theorem speculative_enum_guess_preserves_exact_shortlist_argmax (guess gpuWin : Nat) :
    verifiedShortlistOutcome guess gpuWin = gpuWin := by
  unfold verifiedShortlistOutcome
  split
  · next h => exact beq_iff_eq.mp h
  · rfl

theorem counterexample_wrong_guess_still_emits_exact_gpu_winner :
    verifiedShortlistOutcome 0 1 = 1 := by
  decide

-- ============================================================================
-- 4. Prompt-Seeded Streaming-AST Isolation, Linear Spine-Tip & Open-Span Entropy
-- ============================================================================

structure AstLexicalState where
  inFence    : Bool
  directCode : Bool
  delimDepth : Nat
  obsTokens  : Nat
  ringLen    : Nat
  deriving Repr, DecidableEq

/-- Prompt seeding populates `think-table`/`sym-table` from at most `maxToks` (<= 256)
    prompt tokens while leaving lexical fence/delimiter/ring state cleanly reset. -/
def astPromptSeedCount (promptLen maxToks : Nat) : Nat :=
  min promptLen (min maxToks 256)

def astStateAfterPromptSeed (_st : AstLexicalState) : AstLexicalState :=
  { inFence := false, directCode := false, delimDepth := 0, obsTokens := 0, ringLen := 0 }

theorem ast_prompt_seed_count_bounded (promptLen maxToks : Nat) :
    astPromptSeedCount promptLen maxToks ≤ 256 := by
  unfold astPromptSeedCount
  omega

theorem ast_prompt_seed_preserves_turn_lexical_isolation (st : AstLexicalState) :
    let st' := astStateAfterPromptSeed st
    st'.inFence = false ∧ st'.directCode = false ∧ st'.delimDepth = 0 ∧ st'.ringLen = 0 := by
  exact ⟨rfl, rfl, rfl, rfl⟩

/-- Cross-phase linear spine-tip extension: admits `chainLen >= 2` exact pair continuations
    strictly on linear spines (`branches = 0`, `gdn_ro = 1`) bounded by `verifyCap`. -/
def astCrossPhaseSpineTipAdd (curNodes chainLen verifyCap : Nat) : Nat :=
  if curNodes ≥ 2 && chainLen ≥ 2 && curNodes < verifyCap then
    min chainLen (verifyCap - curNodes)
  else 0

theorem ast_cross_phase_spine_tip_bounded (curNodes chainLen verifyCap : Nat)
    (hCur : curNodes ≤ verifyCap) :
    curNodes + astCrossPhaseSpineTipAdd curNodes chainLen verifyCap ≤ verifyCap := by
  unfold astCrossPhaseSpineTipAdd
  split <;> omega

theorem counterexample_single_token_chain_rejected_while_pair_extends :
    astCrossPhaseSpineTipAdd 2 1 6 = 0 ∧ astCrossPhaseSpineTipAdd 2 2 6 = 2 := by
  decide

/-- Open-span turn entry resets stale preceding-turn entropy (`-1` sentinel) so live
    silicon sensor measurements govern open-span waves instead of stale `4K+80` entropy. -/
def openSpanEffectiveEntropyMbits (freshPoll : Bool) (sensorMbits : Nat) : Int :=
  if freshPoll then Int.ofNat sensorMbits else -1

theorem open_span_entry_never_inherits_stale_turn_entropy (sensorMbits : Nat) :
    openSpanEffectiveEntropyMbits false sensorMbits = -1 := by
  rfl

theorem open_span_live_poll_publishes_sensor_mbits (sensorMbits : Nat) :
    openSpanEffectiveEntropyMbits true sensorMbits = Int.ofNat sensorMbits := by
  rfl

#print axioms quiescent_post_turn_cap_zero_when_active
#print axioms quiescent_post_turn_overram_cap_bounded
#print axioms quiescent_yield_halts_before_remaining_layers
#print axioms counterexample_unpreempted_actor_locks_all_40_layers
#print axioms coalesce_mode_bits_bounded
#print axioms coalesce_mode_bits_zero_for_short_prompts_and_exact
#print axioms pack_coalesce_meta_roundtrips_all_fields
#print axioms short_prompt_keeps_sl_c4_disabled
#print axioms counterexample_50pct_rejects_under_covered_short_prompt_row
#print axioms persistent_shortlist_buf_stable_across_hops
#print axioms persistent_shortlist_buf_grows_when_capacity_exceeded
#print axioms speculative_enum_guess_preserves_exact_shortlist_argmax
#print axioms counterexample_wrong_guess_still_emits_exact_gpu_winner
#print axioms ast_prompt_seed_count_bounded
#print axioms ast_prompt_seed_preserves_turn_lexical_isolation
#print axioms ast_cross_phase_spine_tip_bounded
#print axioms counterexample_single_token_chain_rejected_while_pair_extends
#print axioms open_span_entry_never_inherits_stale_turn_entropy
#print axioms open_span_live_poll_publishes_sensor_mbits

#eval IO.println "=== LEANPOO_PREEMPTIBLE_QUIESCENT_AND_ADAPTIVE_GRAMMAR_GREEN ==="

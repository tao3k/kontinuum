/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal safety proofs for Universe-A Bounded Thinking -> `</think>` ->
Deterministic `R1` Grammar FSM Seamless Handoff (`TG-1 .. TG-4`):
  - `TG-1`: Answer-headroom-conserving think budget clamping (`max_tokens >= 24`)
  - `TG-2`: Phase-strict `REASONING -> </think> -> CONTENT` handoff with zero bleed
  - `TG-3`: Non-recurrent live KV prefix coherence across two-phase turns
  - `TG-4`: Disjoint effort-tier / explicit `max_thinking_tokens` wire bijection
-/

namespace Kontinuum.DelimitedThinkToGrammarHandoff

/-- Symbolic reasoning effort tiers occupy `0..3`; explicit `max_thinking_tokens`
    budgets occupy `16..16384`. -/
def minExplicitThinkBudget : Nat := 16
def maxExplicitThinkBudget : Nat := 16384

def decodeEffortWire (wire : Nat) : Nat × Nat :=
  if wire >= minExplicitThinkBudget then
    (0, min wire maxExplicitThinkBudget)
  else
    (wire, 0)

def encodeEffortWire (symbolicEffort : Nat) (explicitBudget : Nat) : Nat :=
  if explicitBudget >= minExplicitThinkBudget then
    min explicitBudget maxExplicitThinkBudget
  else
    min symbolicEffort 3

/-- Reserved answer headroom guaranteeing every bounded-thinking turn retains
    dedicated token budget for the final answer or Phase-2 `R1` grammar output. -/
def answerHeadroomReserve (maxTokens : Nat) : Nat :=
  if maxTokens >= 24 then
    min (max 16 (maxTokens / 3)) 64
  else
    max 1 (maxTokens / 2)

/-- Effective hard think budget clamped to `maxTokens - reserve - closeLen`. -/
def clampedHardThinkBudget (rawHard maxTokens closeLen : Nat) : Nat :=
  let reserve := answerHeadroomReserve maxTokens
  let avail := maxTokens - reserve - closeLen
  if maxTokens <= reserve + closeLen then
    1
  else if rawHard == 0 then
    max 1 avail
  else
    max 1 (min rawHard avail)

def clampedSoftThinkBudget (rawSoft effHard : Nat) : Nat :=
  if rawSoft == 0 then effHard else min rawSoft effHard

def clampedMinFloor (rawFloor effSoft : Nat) : Nat :=
  min rawFloor effSoft

theorem tg1_reserve_bounds (maxTokens : Nat) (hMax : maxTokens >= 24) :
    16 <= answerHeadroomReserve maxTokens ∧ answerHeadroomReserve maxTokens <= 64 := by
  unfold answerHeadroomReserve
  simp [hMax]
  omega

theorem tg1_answer_headroom_guaranteed
    (rawHard maxTokens closeLen : Nat)
    (hMax : maxTokens >= 24)
    (hCloseLo : 1 <= closeLen)
    (hCloseHi : closeLen <= 4) :
    clampedHardThinkBudget rawHard maxTokens closeLen + closeLen
      <= maxTokens - answerHeadroomReserve maxTokens ∧
    clampedHardThinkBudget rawHard maxTokens closeLen >= 1 := by
  have hRes := tg1_reserve_bounds maxTokens hMax
  have hSlack : answerHeadroomReserve maxTokens + closeLen < maxTokens := by
    simp [answerHeadroomReserve, hMax]
    omega
  unfold clampedHardThinkBudget
  have hNotLe : ¬ (maxTokens <= answerHeadroomReserve maxTokens + closeLen) := by omega
  simp [hNotLe]
  split
  · omega
  · omega

theorem tg1_budget_ordering (rawFloor rawSoft rawHard maxTokens closeLen : Nat) :
    let h := clampedHardThinkBudget rawHard maxTokens closeLen
    let s := clampedSoftThinkBudget rawSoft h
    let f := clampedMinFloor rawFloor s
    f <= s ∧ s <= h := by
  dsimp only [clampedSoftThinkBudget, clampedMinFloor]
  split <;> omega

/-- Phase state machine for two-phase `Think -> </think> -> R1 Grammar` handoff. -/
inductive HandoffPhase where
  | reasoning
  | content
  | done
  deriving DecidableEq, Repr

structure HandoffState where
  phase            : HandoffPhase
  thinkClosed      : Bool
  grammarArmed     : Bool
  reasoningEmitted : Nat
  contentEmitted   : Nat
  deriving DecidableEq, Repr

def handoffInvariant (s : HandoffState) : Prop :=
  (s.phase = .reasoning → s.thinkClosed = false ∧ s.grammarArmed = false ∧ s.contentEmitted = 0) ∧
  (s.phase = .content → s.thinkClosed = true ∧ s.grammarArmed = true)

def initTwoPhaseState : HandoffState :=
  { phase := .reasoning
    thinkClosed := false
    grammarArmed := false
    reasoningEmitted := 0
    contentEmitted := 0 }

def stepReasoningToken (s : HandoffState) : HandoffState :=
  if s.phase = .reasoning then
    { s with reasoningEmitted := s.reasoningEmitted + 1 }
  else
    s

def stepThinkCloseHandoff (s : HandoffState) : HandoffState :=
  if s.phase = .reasoning then
    { s with phase := .content, thinkClosed := true, grammarArmed := true }
  else
    s

def stepGrammarContentToken (s : HandoffState) : HandoffState :=
  if s.phase = .content ∧ s.grammarArmed then
    { s with contentEmitted := s.contentEmitted + 1 }
  else
    s

theorem tg2_init_invariant : handoffInvariant initTwoPhaseState := by
  simp [handoffInvariant, initTwoPhaseState]

theorem tg2_reasoning_step_preserves (s : HandoffState) (h : handoffInvariant s) :
    handoffInvariant (stepReasoningToken s) := by
  unfold stepReasoningToken
  split
  · rename_i hR
    have h1 := h.1 hR
    simp [handoffInvariant, hR, h1]
  · exact h

theorem tg2_handoff_preserves_and_arms (s : HandoffState) (h : handoffInvariant s) :
    handoffInvariant (stepThinkCloseHandoff s) ∧
    (s.phase = .reasoning →
      (stepThinkCloseHandoff s).phase = .content ∧
      (stepThinkCloseHandoff s).grammarArmed = true ∧
      (stepThinkCloseHandoff s).thinkClosed = true) := by
  unfold stepThinkCloseHandoff
  split
  · simp [handoffInvariant]
  · refine ⟨h, ?_⟩
    intro hR
    contradiction

theorem tg2_content_step_zero_reasoning_bleed (s : HandoffState) (h : handoffInvariant s) :
    handoffInvariant (stepGrammarContentToken s) ∧
    (stepGrammarContentToken s).reasoningEmitted = s.reasoningEmitted := by
  unfold stepGrammarContentToken
  split
  · rename_i hC
    have h2 := h.2 hC.1
    simp [handoffInvariant, hC.1, h2]
  · exact ⟨h, rfl⟩

/-- `TG-3`: Two-phase live KV rewind preserves non-recurrent prefix within SWA slack. -/
def kvSyncResultPos (hasRec : Bool) (posBefore posAfter swaSlack : Nat) : Nat :=
  let delta := posAfter - posBefore
  if (!hasRec) && (posBefore > 0) && (posAfter >= posBefore) &&
     ((swaSlack == 0) || (delta + 16 < swaSlack)) then
    posBefore
  else if posAfter == posBefore then
    posBefore
  else
    0

theorem tg3_nonrecurrent_within_slack_preserves_prefix
    (posBefore posAfter swaSlack : Nat)
    (hPos : posBefore > 0)
    (hGe : posAfter >= posBefore)
    (hSlack : swaSlack = 0 ∨ (posAfter - posBefore) + 16 < swaSlack) :
    kvSyncResultPos false posBefore posAfter swaSlack = posBefore := by
  unfold kvSyncResultPos
  rcases hSlack with h0 | hLt
  · simp [hPos, hGe, h0]
  · have hPosB : decide (0 < posBefore) = true := decide_eq_true hPos
    have hGeB : decide (posBefore <= posAfter) = true := decide_eq_true hGe
    have hLtB : decide (posAfter - posBefore + 16 < swaSlack) = true := decide_eq_true hLt
    simp [hPosB, hGeB, hLtB]

/-- `TG-4`: Effort wire encoding is strictly disjoint between symbolic tiers `0..3`
    and explicit token budgets `16..16384`. -/
theorem tg4_explicit_budget_roundtrip (sym budget : Nat)
    (hLo : minExplicitThinkBudget <= budget)
    (hHi : budget <= maxExplicitThinkBudget) :
    decodeEffortWire (encodeEffortWire sym budget) = (0, budget) := by
  unfold encodeEffortWire decodeEffortWire minExplicitThinkBudget maxExplicitThinkBudget at *
  have hMin : min budget 16384 = budget := Nat.min_eq_left hHi
  simp [hLo, hMin]

theorem tg4_symbolic_effort_roundtrip (sym : Nat) (hSym : sym <= 3) :
    decodeEffortWire (encodeEffortWire sym 0) = (sym, 0) := by
  unfold encodeEffortWire decodeEffortWire minExplicitThinkBudget maxExplicitThinkBudget at *
  have hMin : min sym 3 = sym := Nat.min_eq_left hSym
  have hNotGe : ¬ (16 <= sym) := by omega
  simp [hMin, hNotGe]

end Kontinuum.DelimitedThinkToGrammarHandoff

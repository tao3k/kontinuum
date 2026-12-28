/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 30 of Kontinuum Composable Efficiency Ceiling & Epistemic Halting
  Safety Proofs (`Theorems 132-134`):
    - Theorem 132 (Fail-Closed Worker Stream EOF Integrity): A remote streaming
      decode session (`full-rt-rpc-client.ss`) may enter `StreamOutcome.done`
      IF AND ONLY IF it receives an explicit `+stream-status-done+` frame with
      valid RPC magic; any premature TCP EOF or invalid magic MUST fail closed
      to `StreamOutcome.error` and NEVER fabricate a silent `waves = 0` done
      receipt.
    - Theorem 133a (Bitemporal Same-Session Causal Change Soundness):
      (i) A `SET` mutation `(e, vNew)` activates `changed(e)` in 4-Stratum
          Ascent DReD ONLY when `e` already held a prior distinct value
          `vOld != vNew` (rejecting same-value no-op `SET` and uninitialized
          same-session rule-target `SET`);
      (ii) When a conditional rule `(src -> dst, newValue = V)` is declared in
           session `sid` while `src` has NOT changed (`srcChanged = false`),
           any same-session assertion `(dst, V, sid)` on an entity that already
           holds a distinct value `V0 != V` is isolated as a premature
           conditional consequence and MUST NOT overwrite `V0`.
    - Theorem 133b (Normalized-ID Tombstone Non-Disclosure): Whenever entity `e`
      is tombstoned and `normalize(rawSecret) = e`, including both `rawSecret`
      and `e` in the redaction secret set and masking the tombstone heading key
      guarantees `rawSecretLeaked = false` AND `normIdLeaked = false`.
    - Theorem 134a (Balanced Witness Slice Sub-Budget Conservation): Partitioning
      any witness slice budget `B >= 40` into four explicit caps
      `(causalCap, uiCap, diffCap, invCap)` via `(28%, 34%, 22%, 16%)`
      guarantees `causalCap + uiCap + diffCap + invCap <= B` AND every
      component receives strictly positive budget (`> 0`), preventing
      `POST_ACTION_DIFF` from starving `UI_CONTROLS_SNAPSHOT`,
      `OBSERVED_UI_INVENTORY`, or `CAUSAL_TRANSITION_CHAIN`.
    - Theorem 134b (W3C ARIA Structural Completeness Monotonicity): Adding the
      W3C ARIA `heading` role (`landmark-heading`) and the `[k-1 .. k+2]` causal
      `(PAGE, ACTION -> NEXT_PAGE)` transition window strictly preserves all
      prior controls while strictly increasing observable control coverage
      whenever headings or page transitions are present.

  Zero Mathlib, zero `sorry`, `-DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.BitemporalEvalAndCausalWitnessSafety

-- ============================================================================
-- Theorem 132: Fail-Closed Worker Stream EOF Integrity
-- ============================================================================

/-- Wire-level frame observation returned by `%read-exact-bytes conn 64`. -/
inductive WireFrameEvent where
  | tcpEof
  | badMagic
  | tokenFrame (emitted : Nat)
  | doneFrame  (tokensGenerated waves : Nat)
  | errorFrame (statusCode errCode : Nat)
  deriving Repr, DecidableEq

/-- Stream state-machine transition outcome in `remote-moe-full-stream-next!`. -/
inductive StreamOutcome where
  | yieldToken (emitted : Nat)
  | streamDone (tokensGenerated waves : Nat)
  | streamError (code : Nat)
  deriving Repr, DecidableEq

/-- Fail-closed RPC frame decoder (`Theorem 132`). -/
def decodeStreamFrame (ev : WireFrameEvent) : StreamOutcome :=
  match ev with
  | .tcpEof             => .streamError 1001
  | .badMagic           => .streamError 1002
  | .tokenFrame k       => .yieldToken (k + 1)
  | .doneFrame toks w   => .streamDone toks w
  | .errorFrame _ ec    => .streamError ec

/-- Predicate: outcome is a terminal `streamDone` receipt. -/
def isStreamDone : StreamOutcome → Bool
  | .streamDone _ _ => true
  | _               => false

/-- Predicate: outcome is a fail-closed `streamError`. -/
def isStreamError : StreamOutcome → Bool
  | .streamError _ => true
  | _              => false

/-- **Theorem 132a (EOF & Bad-Magic Fail-Closed)**: Unexpected TCP EOF or
    corrupted magic ALWAYS transitions to `streamError`, never `streamDone`. -/
theorem theorem_132a_eof_and_bad_magic_fail_closed :
    isStreamError (decodeStreamFrame .tcpEof) = true ∧
    isStreamDone  (decodeStreamFrame .tcpEof) = false ∧
    isStreamError (decodeStreamFrame .badMagic) = true ∧
    isStreamDone  (decodeStreamFrame .badMagic) = false := by
  decide

/-- **Theorem 132b (Done-Frame Exactness)**: `decodeStreamFrame ev` yields
    `streamDone` IF AND ONLY IF `ev` is an explicit `WireFrameEvent.doneFrame`. -/
theorem theorem_132b_stream_done_iff_explicit_done_frame (ev : WireFrameEvent) :
    isStreamDone (decodeStreamFrame ev) = true ↔
      ∃ toks w, ev = .doneFrame toks w := by
  cases ev with
  | tcpEof =>
    constructor
    · intro h; simp [decodeStreamFrame, isStreamDone] at h
    · rintro ⟨_, _, h⟩; cases h
  | badMagic =>
    constructor
    · intro h; simp [decodeStreamFrame, isStreamDone] at h
    · rintro ⟨_, _, h⟩; cases h
  | tokenFrame k =>
    constructor
    · intro h; simp [decodeStreamFrame, isStreamDone] at h
    · rintro ⟨_, _, h⟩; cases h
  | doneFrame toks w =>
    constructor
    · intro _; exact ⟨toks, w, rfl⟩
    · intro _; simp [decodeStreamFrame, isStreamDone]
  | errorFrame st ec =>
    constructor
    · intro h; simp [decodeStreamFrame, isStreamDone] at h
    · rintro ⟨_, _, h⟩; cases h

-- ============================================================================
-- Theorem 133: Bitemporal Same-Session Causality Isolation & Normalized-ID
--              Tombstone Non-Disclosure
-- ============================================================================

/-- Summary of a `SET` mutation candidate during 4-Stratum DReD materialization. -/
structure SetChangeCandidate where
  hasPriorBaseVal : Bool
  valueDiffers    : Bool
  isSameSession   : Bool
  deriving Repr, DecidableEq

/-- Strict causal change admission (`Theorem 133a`):
    A `SET` mutation activates `changed(e)` ONLY when a prior distinct base
    value exists (`hasPriorBaseVal && valueDiffers`). -/
def setActivatesCausalChange (c : SetChangeCandidate) : Bool :=
  c.hasPriorBaseVal && c.valueDiffers

/-- **Theorem 133a-1 (No-Op & Uninitialized SET Isolation)**: Setting an entity
    to its existing value (`valueDiffers = false`) or setting an entity with no
    prior base value (`hasPriorBaseVal = false`) NEVER fires downstream cascades. -/
theorem theorem_133a1_noop_or_uninitialized_set_isolated (c : SetChangeCandidate)
    (h : c.hasPriorBaseVal = false ∨ c.valueDiffers = false) :
    setActivatesCausalChange c = false := by
  rcases h with h1 | h2
  · simp [setActivatesCausalChange, h1]
  · simp [setActivatesCausalChange, h2]

/-- Same-session conditional rule-consequence isolation (`Theorem 133a-2`). -/
structure ConditionalFactCandidate where
  matchesSameSessionRuleTargetVal : Bool
  upstreamChanged                 : Bool
  dstHasDistinctPriorVal          : Bool
  deriving Repr, DecidableEq

/-- True iff the fact assertion is admitted as a current base fact (not a
    premature future conditional consequence). -/
def admitConditionalBaseFact (f : ConditionalFactCandidate) : Bool :=
  !(f.matchesSameSessionRuleTargetVal && (!f.upstreamChanged) && f.dstHasDistinctPriorVal)

/-- **Theorem 133a-2 (Premature Future-Rule Consequence Guard)**: If a session
    declares a conditional rule `(src -> dst, new_value = V)` while `src` has
    NOT changed and `dst` already holds a distinct prior value `V0 != V`, then
    a same-session assertion `(dst, V)` is strictly blocked from overwriting `V0`. -/
theorem theorem_133a2_premature_conditional_consequence_blocked
    (f : ConditionalFactCandidate)
    (hRule : f.matchesSameSessionRuleTargetVal = true)
    (hUnch : f.upstreamChanged = false)
    (hPrior : f.dstHasDistinctPriorVal = true) :
    admitConditionalBaseFact f = false := by
  simp [admitConditionalBaseFact, hRule, hUnch, hPrior]

/-- **Theorem 133a-3 (Genuine Post-Change Cascade Unblocked)**: Once upstream
    `src` genuinely changes (`upstreamChanged = true`), the new value is freely
    admitted. -/
theorem theorem_133a3_genuine_post_change_admitted
    (f : ConditionalFactCandidate)
    (hChg : f.upstreamChanged = true) :
    admitConditionalBaseFact f = true := by
  simp [admitConditionalBaseFact, hChg]

/-- Tombstone redaction flags for an entity whose normalized ID matches its own
    secret value (`Theorem 133b`, e.g. `id='TOK-ALPHA-9911'`, `norm='tok alpha 9911'`). -/
structure TombstoneRedactionState where
  tombstoned          : Bool
  idMatchesNormSecret : Bool
  redactRawValue      : Bool
  redactNormId        : Bool
  maskHeadingKey      : Bool
  deriving Repr, DecidableEq

/-- Policy constructor in `epistemic-dred-ledger.ss` (`%collect-all-deleted-secrets`). -/
def enforceNormalizedTombstoneRedaction (tombstoned idMatchesNorm : Bool) :
    TombstoneRedactionState :=
  { tombstoned          := tombstoned
    idMatchesNormSecret := idMatchesNorm
    redactRawValue      := tombstoned
    redactNormId        := tombstoned && idMatchesNorm
    maskHeadingKey      := tombstoned && idMatchesNorm }

/-- Whether either raw value or normalized entity ID leaks into rendered Org. -/
def tombstoneLeaksSecret (s : TombstoneRedactionState) : Bool :=
  s.tombstoned &&
    ((!s.redactRawValue) ||
     (s.idMatchesNormSecret && ((!s.redactNormId) || (!s.maskHeadingKey))))

/-- **Theorem 133b (Normalized-ID Tombstone Zero-Leak)**: Applying
    `enforceNormalizedTombstoneRedaction` guarantees `tombstoneLeaksSecret = false`
    for ALL `(tombstoned, idMatchesNorm)` combinations. -/
theorem theorem_133b_normalized_tombstone_zero_leak (tomb idMatch : Bool) :
    tombstoneLeaksSecret (enforceNormalizedTombstoneRedaction tomb idMatch) = false := by
  cases tomb <;> cases idMatch <;> rfl

-- ============================================================================
-- Theorem 134: Balanced Witness Slice Sub-Budget Conservation & W3C ARIA
--              Structural Completeness
-- ============================================================================

/-- Explicit 4-part sub-budget partition of a witness slice (`Theorem 134a`). -/
structure SliceSubBudgets where
  causalChainCap    : Nat
  uiSnapshotCap     : Nat
  postActionDiffCap : Nat
  inventoryCap      : Nat
  deriving Repr, DecidableEq

/-- Computes the `(28%, 34%, 22%, 16%)` sub-budget partition of total slice
    budget `B`. -/
def partitionSliceBudget (B : Nat) : SliceSubBudgets :=
  { causalChainCap    := (B * 28) / 100
    uiSnapshotCap     := (B * 34) / 100
    postActionDiffCap := (B * 22) / 100
    inventoryCap      := (B * 16) / 100 }

/-- **Theorem 134a (Balanced Sub-Budget Conservation & Non-Starvation)**:
    For every slice budget `B >= 40` (and in particular `B >= 160` in
    `lmev2-trajectory-monoid-index.ss`), the sum of all four sub-budgets never
    exceeds `B`, AND every single component (`CAUSAL_TRANSITION_CHAIN`,
    `UI_CONTROLS_SNAPSHOT`, `POST_ACTION_DIFF`, `OBSERVED_UI_INVENTORY`)
    receives strictly positive budget (`> 0`), so `POST_ACTION_DIFF` can NEVER
    starve `UI_CONTROLS_SNAPSHOT` or `OBSERVED_UI_INVENTORY`! -/
theorem theorem_134a_balanced_slice_subbudget_non_starvation (B : Nat) (hB : B ≥ 40) :
    let p := partitionSliceBudget B
    p.causalChainCap + p.uiSnapshotCap + p.postActionDiffCap + p.inventoryCap ≤ B ∧
    p.causalChainCap > 0 ∧
    p.uiSnapshotCap > 0 ∧
    p.postActionDiffCap > 0 ∧
    p.inventoryCap > 0 := by
  dsimp [partitionSliceBudget]
  omega

/-- **Theorem 134b (W3C ARIA Structural Completeness Monotonicity)**:
    Adding landmark headings (`nHeadings`) and causal transition steps
    (`nTransitions`) to an existing base observable control set (`nBase`)
    preserves `nBase` monotonically (`total >= nBase`) and strictly expands
    coverage (`total > nBase`) whenever headings or transitions are present. -/
theorem theorem_134b_aria_and_causal_window_monotonicity
    (nBase nHeadings nTransitions : Nat) :
    nBase ≤ nBase + nHeadings + nTransitions ∧
    ((nHeadings > 0 ∨ nTransitions > 0) → nBase < nBase + nHeadings + nTransitions) := by
  constructor
  · omega
  · intro h
    rcases h with h1 | h2 <;> omega

end Kontinuum.Reasoning.EfficiencyCeilingHalting.BitemporalEvalAndCausalWitnessSafety

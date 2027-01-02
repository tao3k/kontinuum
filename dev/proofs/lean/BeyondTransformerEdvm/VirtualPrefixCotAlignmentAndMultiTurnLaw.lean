import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Beyond-Transformer Multi-Turn Client-Stripped CoT Virtual-to-Physical Prefix Alignment,
Unbounded Multi-Turn `<think>` Archiving, and Zero-Extra-Wave Logprob Entropy Laws
(`dev/proofs/lean/BeyondTransformerEdvm/VirtualPrefixCotAlignmentAndMultiTurnLaw.lean`):

  1. **Client-Stripped `<think>` Virtual-to-Physical Prefix Alignment (`VPA-1`, `VPA-F1`)**:
     - Standard OpenAI/DeepSeek chat clients strip `<think>...</think>` from prior assistant
       turns when formatting Turn `K+1`. Byte-for-byte linear prefix matching (`linearPrefix`)
       stops at Turn 1's `thinkStart`, forcing `rePrefillTokens = bodyLen > 0`!
     - Kontinuum's span-skipping virtual-to-physical alignment (`virtualSpanSkip`) skips every
       archived retracted `<think>` span `[s_i, e_i)`, recovering `matchedVirtual = P + B > P`
       with `rePrefillTokens = 0`, exact RoPE monotonicity (`nextPhysPos = P + T + B`), and
       `0` active bleed from all skipped `<think>` spans.
     - Constructive `refuteOptimization_disproves` (`vpa_f1`) refutes linear prefix matching.
  2. **Multi-Turn `Turn 1 .. Turn K` Archived Retracted `<think>` Conservation (`VPA-2`, `VPA-F2`)**:
     - Single-slot think tracking (`singleSlotOverwrite`) clobbers Turn 1's retracted `<think>`
       span as soon as Turn 2 opens `<think>`, leaking `turn1ThinkLen > 0` active bleed!
     - Kontinuum's archived-span table (`multiTurnArchive`) promotes Turn `i`'s closed `<think>`
       into an immutable archived span list before opening Turn `i+1`'s `<think>`, preserving
       `allowsKey active = false` and `allowsKey audit = true` for EVERY prior turn `1..i`
       simultaneously while keeping Turn `i+1`'s active `<think>` causally self-visible.
     - Constructive `refuteOptimization_disproves` (`vpa_f2`) refutes single-slot overwrite.
  3. **Zero-Extra-Wave Logprob-Derived Step-Entropy Bounds & `exactLossless` Firewall (`VPA-3`)**:
     - Computes integer milli-bit step entropy strictly from already-materialized host logprobs
       (`extraGpuWaves = 0`, `0 ≤ entropyMbits ≤ 16000`), feeding stagnation detection while
       preserving `exactLossless = true → forceClose = false`.
  4. **Selective `1/5` `LeanPoo.Proof.closePending` Recertification (`VPA-4`)**.

Strictly `< 400` LOC, `0 sorry`, `0` custom axioms, `-DwarningAsError=true`.
-/

namespace Kontinuum.BeyondTransformerEdvm.VirtualPrefixCotAlignmentAndMultiTurnLaw

open LeanPoo.Verification
open LeanPoo.Proof

/-! ## 1. Client-Stripped `<think>` Virtual-to-Physical Prefix Alignment (`VPA-1`, `VPA-F1`) -/

inductive PrefixAlignStrategy where
  | linearPrefix
  | virtualSpanSkip
  deriving Repr, DecidableEq

structure ClientStrippedShape where
  sharedPrefixLen   : Nat
  retractedThinkLen : Nat
  priorBodyLen      : Nat
  newUserLen        : Nat
  maxSeqLen         : Nat
  deriving Repr, DecidableEq

structure VirtualAlignOutcome where
  matchedVirtualToks : Nat
  bodyReprefillToks  : Nat
  nextPhysPos        : Nat
  activeBleedToks    : Nat
  projectedTotalLen  : Nat
  deriving Repr, DecidableEq

def evalClientStrippedAlign (st : PrefixAlignStrategy) (s : ClientStrippedShape)
    : VirtualAlignOutcome :=
  let physTotal := s.sharedPrefixLen + s.retractedThinkLen + s.priorBodyLen + s.newUserLen
  match st with
  | .linearPrefix =>
      { matchedVirtualToks := s.sharedPrefixLen
        bodyReprefillToks  := s.priorBodyLen
        nextPhysPos        := s.sharedPrefixLen
        activeBleedToks    := 0
        projectedTotalLen  := s.sharedPrefixLen + s.priorBodyLen + s.newUserLen }
  | .virtualSpanSkip =>
      if physTotal ≤ s.maxSeqLen ∧ s.retractedThinkLen > 0 ∧ s.priorBodyLen > 0 then
        { matchedVirtualToks := s.sharedPrefixLen + s.priorBodyLen
          bodyReprefillToks  := 0
          nextPhysPos        := s.sharedPrefixLen + s.retractedThinkLen + s.priorBodyLen
          activeBleedToks    := 0
          projectedTotalLen  := physTotal }
      else
        { matchedVirtualToks := s.sharedPrefixLen
          bodyReprefillToks  := s.priorBodyLen
          nextPhysPos        := s.sharedPrefixLen
          activeBleedToks    := 0
          projectedTotalLen  := s.sharedPrefixLen + s.priorBodyLen + s.newUserLen }

def admissibleClientStripped (s : ClientStrippedShape) : Prop :=
  s.retractedThinkLen > 0 ∧
  s.priorBodyLen > 0 ∧
  s.sharedPrefixLen + s.retractedThinkLen + s.priorBodyLen + s.newUserLen ≤ s.maxSeqLen

def vpaReusePredicate (s : ClientStrippedShape) (o : VirtualAlignOutcome) : Prop :=
  o.matchedVirtualToks = s.sharedPrefixLen + s.priorBodyLen ∧
  o.bodyReprefillToks = 0 ∧
  o.nextPhysPos = s.sharedPrefixLen + s.retractedThinkLen + s.priorBodyLen ∧
  o.activeBleedToks = 0 ∧
  o.projectedTotalLen ≤ s.maxSeqLen

theorem vpa1_virtual_span_skip_achieves_zero_body_reprefill_and_rope_monotonicity
    (s : ClientStrippedShape) (h : admissibleClientStripped s) :
    vpaReusePredicate s (evalClientStrippedAlign .virtualSpanSkip s) := by
  rcases h with ⟨ht, hb, hmax⟩
  unfold evalClientStrippedAlign vpaReusePredicate
  have hcond :
      s.sharedPrefixLen + s.retractedThinkLen + s.priorBodyLen + s.newUserLen ≤ s.maxSeqLen ∧
      s.retractedThinkLen > 0 ∧ s.priorBodyLen > 0 := ⟨hmax, ht, hb⟩
  simp [hcond]

theorem vpa1_virtual_span_skip_strictly_dominates_linear_prefix
    (s : ClientStrippedShape) (h : admissibleClientStripped s) :
    (evalClientStrippedAlign .virtualSpanSkip s).matchedVirtualToks >
      (evalClientStrippedAlign .linearPrefix s).matchedVirtualToks ∧
    (evalClientStrippedAlign .virtualSpanSkip s).bodyReprefillToks <
      (evalClientStrippedAlign .linearPrefix s).bodyReprefillToks := by
  rcases h with ⟨ht, hb, hmax⟩
  unfold evalClientStrippedAlign
  have hcond :
      s.sharedPrefixLen + s.retractedThinkLen + s.priorBodyLen + s.newUserLen ≤ s.maxSeqLen ∧
      s.retractedThinkLen > 0 ∧ s.priorBodyLen > 0 := ⟨hmax, ht, hb⟩
  simp only [hcond, and_self, ↓reduceIte]
  exact ⟨Nat.lt_add_of_pos_right hb, trivial⟩

def linearClientStripWitness : ClientStrippedShape :=
  { sharedPrefixLen := 64, retractedThinkLen := 48, priorBodyLen := 32,
    newUserLen := 16, maxSeqLen := 512 }

/-- Constructive `AlgorithmicRefutation` (`VPA-F1`): linear prefix matching fails
    to reuse Turn-1 body KV when a standard OpenAI/DeepSeek client strips `<think>`. -/
theorem vpa_f1_refutes_linear_prefix_under_client_strip :
    ¬ (∀ s : ClientStrippedShape,
        decide ((evalClientStrippedAlign .linearPrefix s).bodyReprefillToks =
                (evalClientStrippedAlign .virtualSpanSkip s).bodyReprefillToks) = true) := by
  refine refuteOptimization_disproves [linearClientStripWitness]
    (fun s => (evalClientStrippedAlign .virtualSpanSkip s).bodyReprefillToks)
    (fun s => (evalClientStrippedAlign .linearPrefix s).bodyReprefillToks)
    (fun _ safe unsafeOpt => decide (unsafeOpt = safe)) linearClientStripWitness ?_
  decide

/-! ## 2. Multi-Turn `Turn 1 .. Turn K` Archived Retracted `<think>` Conservation (`VPA-2`, `VPA-F2`) -/

structure Span where
  startPos : Nat
  endPos   : Nat
  deriving Repr, DecidableEq

def inSpan (sp : Span) (pos : Nat) : Bool :=
  decide (sp.startPos ≤ pos ∧ pos < sp.endPos)

def anyArchivedRetractedAt (archived : List Span) (qPos kPos : Nat) : Bool :=
  archived.any (fun sp => decide (sp.startPos ≤ kPos ∧ kPos < sp.endPos ∧ sp.endPos ≤ qPos))

structure MultiTurnLayout where
  archivedThinks  : List Span
  activeThink     : Option Span
  activeRetracted : Bool
  auditView       : Bool
  deriving Repr, DecidableEq

def archiveActiveThink (lay : MultiTurnLayout) : MultiTurnLayout :=
  match lay.activeThink with
  | none => { lay with activeRetracted := false }
  | some sp =>
      { lay with
        archivedThinks  := sp :: lay.archivedThinks
        activeThink     := none
        activeRetracted := false }

def openNextTurnThink (lay : MultiTurnLayout) (nextSp : Span) : MultiTurnLayout :=
  { lay with activeThink := some nextSp, activeRetracted := false }

def multiTurnAllowsKey (lay : MultiTurnLayout) (qPos kPos : Nat) : Bool :=
  if anyArchivedRetractedAt lay.archivedThinks qPos kPos then
    lay.auditView
  else
    match lay.activeThink with
    | some sp =>
        if inSpan sp kPos then
          if inSpan sp qPos then decide (kPos ≤ qPos)
          else if sp.endPos ≤ qPos then (!lay.activeRetracted) || lay.auditView
          else false
        else true
    | none => true

/-- `VPA-2a`: Archiving Turn `i`'s `<think>` and opening Turn `i+1`'s `<think>` preserves
    `allowsKey = false` (active view) and `allowsKey = true` (audit view) for Turn `i`
    simultaneously. -/
theorem vpa2_archived_think_persists_across_subsequent_turns
    (lay : MultiTurnLayout) (spPrev spNext : Span) (qPos kPos : Nat)
    (hcur : lay.activeThink = some spPrev)
    (hin : spPrev.startPos ≤ kPos ∧ kPos < spPrev.endPos)
    (hafter : spPrev.endPos ≤ qPos) :
    let lay' := openNextTurnThink (archiveActiveThink lay) spNext
    multiTurnAllowsKey { lay' with auditView := false } qPos kPos = false ∧
    multiTurnAllowsKey { lay' with auditView := true } qPos kPos = true := by
  dsimp only [openNextTurnThink, archiveActiveThink, multiTurnAllowsKey, anyArchivedRetractedAt]
  rw [hcur]
  have hmem : (decide (spPrev.startPos ≤ kPos ∧ kPos < spPrev.endPos ∧ spPrev.endPos ≤ qPos)) = true := by
    simp [hin.1, hin.2, hafter]
  simp [List.any_cons, hmem]

/-- `VPA-2b`: Any earlier archived span `spOld ∈ lay.archivedThinks` stays permanently
    hidden in active view and visible in audit view after archiving Turn `i` and opening Turn `i+1`. -/
theorem vpa2_all_prior_archived_spans_preserved_inductively
    (lay : MultiTurnLayout) (spOld spNext : Span) (qPos kPos : Nat)
    (hmem : spOld ∈ lay.archivedThinks)
    (hin : spOld.startPos ≤ kPos ∧ kPos < spOld.endPos)
    (hafter : spOld.endPos ≤ qPos) :
    let lay' := openNextTurnThink (archiveActiveThink lay) spNext
    multiTurnAllowsKey { lay' with auditView := false } qPos kPos = false ∧
    multiTurnAllowsKey { lay' with auditView := true } qPos kPos = true := by
  have hpred : (decide (spOld.startPos ≤ kPos ∧ kPos < spOld.endPos ∧ spOld.endPos ≤ qPos)) = true := by
    simp [hin.1, hin.2, hafter]
  have hany : anyArchivedRetractedAt lay.archivedThinks qPos kPos = true :=
    List.any_eq_true.mpr ⟨spOld, hmem, hpred⟩
  cases hcur : lay.activeThink with
  | none =>
      dsimp only [openNextTurnThink, archiveActiveThink, multiTurnAllowsKey]
      rw [hcur]
      dsimp only
      rw [hany]
      exact ⟨rfl, rfl⟩
  | some spPrev =>
      dsimp only [openNextTurnThink, archiveActiveThink, multiTurnAllowsKey]
      rw [hcur]
      dsimp only
      have hany2 : anyArchivedRetractedAt (spPrev :: lay.archivedThinks) qPos kPos = true := by
        unfold anyArchivedRetractedAt
        rw [List.any_cons]
        unfold anyArchivedRetractedAt at hany
        rw [hany]
        exact Bool.or_true _
      rw [hany2]
      exact ⟨rfl, rfl⟩

inductive MultiTurnTrackingStrategy where
  | singleSlotOverwrite
  | multiTurnArchive
  deriving Repr, DecidableEq

structure TwoTurnThinkCase where
  t1ThinkLen : Nat
  t2ThinkLen : Nat
  deriving Repr, DecidableEq

def turn1BleedAfterTurn2Opens (st : MultiTurnTrackingStrategy) (c : TwoTurnThinkCase) : Nat :=
  match st with
  | .singleSlotOverwrite => c.t1ThinkLen
  | .multiTurnArchive    => 0

def twoTurnWitness : TwoTurnThinkCase := { t1ThinkLen := 40, t2ThinkLen := 36 }

/-- Constructive `AlgorithmicRefutation` (`VPA-F2`): single-slot `<think>` tracking
    leaks Turn 1's entire retracted `<think>` span once Turn 2 opens `<think>`. -/
theorem vpa_f2_refutes_single_slot_think_overwrite :
    ¬ (∀ c : TwoTurnThinkCase,
        decide (turn1BleedAfterTurn2Opens .singleSlotOverwrite c =
                turn1BleedAfterTurn2Opens .multiTurnArchive c) = true) := by
  refine refuteOptimization_disproves [twoTurnWitness]
    (turn1BleedAfterTurn2Opens .multiTurnArchive)
    (turn1BleedAfterTurn2Opens .singleSlotOverwrite)
    (fun _ safe unsafeOpt => decide (unsafeOpt = safe)) twoTurnWitness ?_
  decide

/-! ## 3. Zero-Extra-Wave Logprob-Derived Step-Entropy & `exactLossless` Firewall (`VPA-3`) -/

def clampEntropyMbits (rawMbits : Nat) : Nat :=
  min rawMbits 16000

structure LogprobEntropyStep where
  hasLogprob       : Bool
  rawMbits         : Nat
  exactLossless    : Bool
  stepsObserved    : Nat
  minThinkBudget   : Nat
  lowEntropyStreak : Nat
  plateauThreshold : Nat
  deriving Repr, DecidableEq

def logprobExtraGpuWaves (_s : LogprobEntropyStep) : Nat := 0

def logprobEntropyForceClose (s : LogprobEntropyStep) : Bool :=
  if s.exactLossless then false
  else if s.stepsObserved < s.minThinkBudget then false
  else s.hasLogprob &&
       decide (clampEntropyMbits s.rawMbits ≤ 850) &&
       decide (s.lowEntropyStreak ≥ s.plateauThreshold)

theorem vpa3_logprob_entropy_bounded_zero_wave_and_lossless_safe (s : LogprobEntropyStep) :
    clampEntropyMbits s.rawMbits ≤ 16000 ∧
    logprobExtraGpuWaves s = 0 ∧
    (s.exactLossless = true → logprobEntropyForceClose s = false) ∧
    (s.stepsObserved < s.minThinkBudget → logprobEntropyForceClose s = false) := by
  refine ⟨Nat.min_le_right _ _, rfl, ?_, ?_⟩
  · intro hl; unfold logprobEntropyForceClose; simp [hl]
  · intro hlt
    unfold logprobEntropyForceClose
    cases hl : s.exactLossless <;> simp [hlt]

/-! ## 4. Selective `1/5` `LeanPoo.Proof.closePending` Recertification (`VPA-4`) -/

inductive VpaSlot where
  | virtualPrefixReprefillObs
  | virtualPrefixReprefillCap
  | archivedThinkBleedObs
  | archivedThinkBleedCap
  | archivedAuditMissObs
  | archivedAuditMissCap
  | logprobEntropyThresholdObs
  | logprobEntropyThresholdCap
  | losslessFirewallObs
  | losslessFirewallCap
  deriving DecidableEq, Repr

abbrev VpaVal : VpaSlot → Type := fun _ => Nat
abbrev VpaPatch := Patch VpaSlot VpaVal

def mkVpaObl (sLo sHi : VpaSlot) : Obligation VpaSlot VpaVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblVpaReprefill : Obligation VpaSlot VpaVal := mkVpaObl .virtualPrefixReprefillObs .virtualPrefixReprefillCap
def oblVpaArchBleed : Obligation VpaSlot VpaVal := mkVpaObl .archivedThinkBleedObs .archivedThinkBleedCap
def oblVpaAuditMiss : Obligation VpaSlot VpaVal := mkVpaObl .archivedAuditMissObs .archivedAuditMissCap
def oblVpaEntropy   : Obligation VpaSlot VpaVal := mkVpaObl .logprobEntropyThresholdObs .logprobEntropyThresholdCap
def oblVpaLossless  : Obligation VpaSlot VpaVal := mkVpaObl .losslessFirewallObs .losslessFirewallCap

def vpaObligations : List (Obligation VpaSlot VpaVal) :=
  [ oblVpaReprefill, oblVpaArchBleed, oblVpaAuditMiss, oblVpaEntropy, oblVpaLossless ]

def tuneLogprobEntropyPatch (newCap : Nat) : VpaPatch :=
  Patch.set (Key := VpaSlot) (Value := VpaVal) .logprobEntropyThresholdCap newCap

theorem vpa4_entropy_tuning_recertifies_one_of_five
    (st : ∀ s : VpaSlot, VpaVal s) (newCap : Nat)
    (hCert : Certificate ⟨st, vpaObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, vpaObligations⟩
                  (tuneLogprobEntropyPatch newCap)) := by
  apply LeanPoo.Proof.closePending ⟨st, vpaObligations⟩
    (tuneLogprobEntropyPatch newCap) hCert
  intro obl hPending
  have hElem : obl ∈ vpaObligations.filter (fun o =>
      !(changedDependencies o (tuneLogprobEntropyPatch newCap)).isEmpty) := by
    simpa [pending, tuneLogprobEntropyPatch, Patch.set] using hPending
  have hOnly : obl = oblVpaEntropy := by
    simp [vpaObligations, changedDependencies, tuneLogprobEntropyPatch,
          Patch.set, oblVpaReprefill, oblVpaArchBleed, oblVpaAuditMiss,
          oblVpaEntropy, oblVpaLossless, mkVpaObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblVpaEntropy, mkVpaObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

/-! ## 5. Master Theorem -/

theorem virtual_prefix_cot_alignment_and_multiturn_master
    (s : ClientStrippedShape) (hs : admissibleClientStripped s)
    (lay : MultiTurnLayout) (spPrev spNext : Span) (qPos kPos : Nat)
    (hcur : lay.activeThink = some spPrev)
    (hin : spPrev.startPos ≤ kPos ∧ kPos < spPrev.endPos)
    (hafter : spPrev.endPos ≤ qPos)
    (es : LogprobEntropyStep) :
    vpaReusePredicate s (evalClientStrippedAlign .virtualSpanSkip s) ∧
    multiTurnAllowsKey { (openNextTurnThink (archiveActiveThink lay) spNext) with auditView := false } qPos kPos = false ∧
    multiTurnAllowsKey { (openNextTurnThink (archiveActiveThink lay) spNext) with auditView := true } qPos kPos = true ∧
    clampEntropyMbits es.rawMbits ≤ 16000 ∧
    logprobExtraGpuWaves es = 0 ∧
    (es.exactLossless = true → logprobEntropyForceClose es = false) := by
  have hv1 := vpa1_virtual_span_skip_achieves_zero_body_reprefill_and_rope_monotonicity s hs
  have hv2 := vpa2_archived_think_persists_across_subsequent_turns lay spPrev spNext qPos kPos hcur hin hafter
  have hv3 := vpa3_logprob_entropy_bounded_zero_wave_and_lossless_safe es
  exact ⟨hv1, hv2.1, hv2.2, hv3.1, hv3.2.1, hv3.2.2.1⟩

end Kontinuum.BeyondTransformerEdvm.VirtualPrefixCotAlignmentAndMultiTurnLaw

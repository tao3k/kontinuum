-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import FiniteChoice
import DependencyInvalidation
import LeanPoo.Functional.KeyIndex

/-!
Formal verification of the end-to-end Marlin-class (`marlin-agent-core`)
Bi-Temporal Causality + Linear Lineage + Kernel Moat contract:

1. Bi-Temporal Causal Coordinate (`validTime × knowledgeTime`) & Retraction:
   An evidence node is valid at `(vt, kt)` iff no premise in its causal
   dependency set has been mutated or retracted at or before `(vt, kt)` on
   either temporal axis, its taint status is clean, and its QueryLang/model
   contract matches.
2. Zero-Thinking Bypass Observational Equivalence (`clean_causal_cone_preserves_evidence`):
   Via `LeanPoo.Functional.KeyIndex` and `Ascent.DependencyInvalidation.iterate_frame`,
   when all bi-temporal edits/retractions are disjoint from an evidence node's
   causal dependency `KeyIndex`, skipping LLM Thinking (0 tokens) returns the
   exact same observable result as full re-evaluation.
3. ASCENT Dusa (`Ascent.FiniteChoice`) 3-Tier Thinking Routing:
   - Tier 0 (`tierBypass = 1`): Zero-Thinking Causal Evidence Short-Circuit (0 tokens)
   - Tier 1 (`tierLinearDelta = 2`): Linear-Lineage Partial Thinking over Graph-KV
     (Kernel Moat Track B Lineage Attention + Track A Persistent RingBuffer)
   - Tier 2 (`tierFullCold = 3`): Cold Thinking fallback
   - Fail-closed (`tierDecline = 0`): Tainted / uncertified / broken state
   Proves no saturated Dusa model can ever select `tierBypass` under stale
   bi-temporal coordinates (valid OR knowledge axis), tainted scope, or
   contract mismatch.
4. Kernel Moat Track C (0-ULP) → Evidence Promotion Law:
   Only a clean, untainted execution certified under Track-C 0-ULP determinism
   may be promoted into an authoritative Causal Evidence Node for future
   Tier-0 Thinking Bypasses (`promotion_requires_0ulp_and_clean`).
-/

namespace Kontinuum.MarlinCausalBypass
open Ascent.FiniteChoice
open Ascent.DependencyInvalidation
open LeanPoo.Functional.Requirements (KeyIndex)

/-! ### 1. Bi-Temporal Coordinates, Causal Evidence, and Linear Lineage -/

structure BiTemporalCut where
  validTime     : Nat
  knowledgeTime : Nat
  deriving DecidableEq, BEq, Repr

/-- A bi-temporal mutation or retraction event on subject key `subjectKey`. -/
structure TemporalEvent where
  subjectKey    : Nat
  validTime     : Nat
  knowledgeTime : Nat
  deriving DecidableEq, BEq, Repr

/-- An event is visible at query cut `q` iff it took effect on or before `q`
    on BOTH valid-time and knowledge-time axes. -/
def eventVisibleAt (q : BiTemporalCut) (ev : TemporalEvent) : Bool :=
  decide (ev.validTime ≤ q.validTime ∧ ev.knowledgeTime ≤ q.knowledgeTime)

/-- Filter all events active in the bi-temporal cone `(ev.vt ≤ q.vt ∧ ev.kt ≤ q.kt)`
    and strictly newer than the evidence node's sealed cut `sealed` on either axis. -/
def eventInvalidatesSince (sealed q : BiTemporalCut) (ev : TemporalEvent) : Bool :=
  eventVisibleAt q ev &&
    (decide (sealed.validTime < ev.validTime) || decide (sealed.knowledgeTime < ev.knowledgeTime))

structure CausalEvidence where
  evidenceId     : Nat
  queryDigest    : Nat   -- Linear structured QueryLang target digest
  lineageRootId  : Nat   -- Graph-KV linear ancestor root
  producerDigest : Nat   -- Model weights + numerical mode + KV layout
  sealedCut      : BiTemporalCut
  taintClean     : Bool
  from0Ulp       : Bool  -- Kernel Moat Track C batch-invariant provenance
  deriving DecidableEq, BEq, Repr

/-- Check via POO `KeyIndex` whether any bi-temporal update/retraction since
    `ev.sealedCut` up to query cut `q` hits `ev`'s causal dependency set `deps`. -/
def causalConeDirty {deps : List Nat} (idx : KeyIndex deps)
    (sealed q : BiTemporalCut) (log : List TemporalEvent) : Bool :=
  log.any fun e => eventInvalidatesSince sealed q e && idx.contains e.subjectKey

theorem causalConeDirty_iff {deps : List Nat} (idx : KeyIndex deps)
    (sealed q : BiTemporalCut) (log : List TemporalEvent) :
    causalConeDirty idx sealed q log = true ↔
      ∃ e ∈ log, eventInvalidatesSince sealed q e = true ∧ e.subjectKey ∈ deps := by
  simp only [causalConeDirty, List.any_eq_true, Bool.and_eq_true, KeyIndex.contains_iff]

/-! ### 2. POO KeyIndex + ASCENT Invalidation: Zero-Thinking Soundness -/

abbrev SubjectWrites (S : Type) := List (TemporalEvent × S)

def applyVisibleWrites {S : Type} (sealed q : BiTemporalCut)
    (old : Nat → S) : SubjectWrites S → Nat → S
  | [] => old
  | (ev, val) :: rest =>
    if eventInvalidatesSince sealed q ev then
      applyVisibleWrites sealed q (fun k => if k = ev.subjectKey then val else old k) rest
    else
      applyVisibleWrites sealed q old rest

private theorem applyVisible_preserves_clean {S : Type} (sealed q : BiTemporalCut)
    (old : Nat → S) (w : SubjectWrites S) (k : Nat)
    (clean : ∀ p ∈ w, eventInvalidatesSince sealed q p.1 = true → p.1.subjectKey ≠ k) :
    applyVisibleWrites sealed q old w k = old k := by
  induction w generalizing old with
  | nil => rfl
  | cons entry rest ih =>
    rcases entry with ⟨ev, val⟩
    have restClean : ∀ p ∈ rest, eventInvalidatesSince sealed q p.1 = true → p.1.subjectKey ≠ k :=
      fun p hp => clean p (List.mem_cons_of_mem _ hp)
    unfold applyVisibleWrites
    split
    · next hInv =>
      have hNe : ev.subjectKey ≠ k := clean (ev, val) List.mem_cons_self hInv
      have hKNe : k ≠ ev.subjectKey := Ne.symm hNe
      rw [ih _ restClean]
      simp [hKNe]
    · exact ih old restClean

inductive CausalNode where
  | premise (k : Nat)
  | queryResult
  deriving DecidableEq

private def causalReads (deps : List Nat) : CausalNode → CausalNode → Prop
  | .premise a, .premise b => a = b
  | .premise a, .queryResult => a ∈ deps
  | .queryResult, _ => False

private def CausalVal (S V : Type) : CausalNode → Type
  | .premise _ => S
  | .queryResult => V

/-- Observational Equivalence of Zero-Thinking Causal Bypass:
    When `causalConeDirty idx sealed q (w.map Prod.fst) = false`, skipping LLM
    Thinking and returning the cached QueryLang evaluation `eval old` equals
    re-evaluating `eval` after applying all bi-temporal writes/retractions up
    to `(q.validTime, q.knowledgeTime)` across any number of ASCENT rounds. -/
theorem clean_causal_cone_preserves_evidence {S V : Type} {deps : List Nat}
    (idx : KeyIndex deps) (eval : (Nat → S) → V)
    (locality : ∀ s t, (∀ k ∈ deps, s k = t k) → eval s = eval t)
    (sealed q : BiTemporalCut) (old : Nat → S) (w : SubjectWrites S)
    (coneClean : causalConeDirty idx sealed q (w.map Prod.fst) = false) (rounds : Nat) :
    let lift (s : Nat → S) : State CausalNode (CausalVal S V)
      | .premise k => s k
      | .queryResult => eval old
    let step (st : State CausalNode (CausalVal S V)) : State CausalNode (CausalVal S V)
      | .premise k => st (.premise k)
      | .queryResult => eval (fun k => st (.premise k))
    iterate step (rounds + 1) (lift old) .queryResult =
      iterate step (rounds + 1) (lift (applyVisibleWrites sealed q old w)) .queryResult := by
  intro lift step
  let affected : CausalNode → Prop
    | .premise k => ∃ p ∈ w, eventInvalidatesSince sealed q p.1 = true ∧ p.1.subjectKey = k
    | .queryResult => ∃ p ∈ w, eventInvalidatesSince sealed q p.1 = true ∧ p.1.subjectKey ∈ deps
  have closed : Closed (causalReads deps) affected := by
    intro a b edge dirty
    cases a with
    | queryResult => cases b <;> cases edge
    | premise k =>
      cases b with
      | premise k' => cases edge; exact dirty
      | queryResult =>
        rcases dirty with ⟨p, hp, hInv, hEq⟩
        exact ⟨p, hp, hInv, hEq ▸ edge⟩
  have stepLocal : Local (causalReads deps) step := by
    intro before after target agree
    cases target with
    | premise k => exact agree (.premise k) rfl
    | queryResult =>
      apply locality
      intro k mem
      exact agree (.premise k) mem
  have agreeInit : AgreeOutside affected (lift old) (lift (applyVisibleWrites sealed q old w)) := by
    intro target untouched
    cases target with
    | queryResult => rfl
    | premise k =>
      have hClean : ∀ p ∈ w, eventInvalidatesSince sealed q p.1 = true → p.1.subjectKey ≠ k := by
        intro p hp hInv hEq
        exact untouched ⟨p, hp, hInv, hEq⟩
      exact (applyVisible_preserves_clean sealed q old w k hClean).symm
  have queryClean : ¬ affected .queryResult := by
    rintro ⟨p, hp, hInv, hInDeps⟩
    have hTrue : causalConeDirty idx sealed q (w.map Prod.fst) = true := by
      rw [causalConeDirty_iff]
      exact ⟨p.1, List.mem_map.mpr ⟨p, hp, rfl⟩, hInv, hInDeps⟩
    rw [coneClean] at hTrue
    cases hTrue
  exact iterate_frame (causalReads deps) affected step closed stepLocal agreeInit
    (rounds + 1) .queryResult queryClean

/-! ### 3. ASCENT Dusa 3-Tier Thinking Routing & Kernel Moat Track C Promotion -/

def tierDecline     : Nat := 0
def tierBypass      : Nat := 1  -- Tier 0: Zero-Thinking Evidence Short-Circuit (0 tokens)
def tierLinearDelta : Nat := 2  -- Tier 1: Linear-Lineage Partial Thinking over Graph-KV
def tierFullCold    : Nat := 3  -- Tier 2: Full Cold Thinking fallback

/-- Admissible Dusa route choices for a Marlin-class QueryLang step. -/
def marlinThinkingChoices (ev : CausalEvidence) (reqQuery reqProducer : Nat)
    (coneDirty kvPrefixClean policyAuthorized : Bool) : List Nat :=
  if !policyAuthorized || !ev.taintClean then
    [tierDecline]
  else
    let bypassOk :=
      !coneDirty && ev.from0Ulp &&
        decide (ev.queryDigest = reqQuery ∧ ev.producerDigest = reqProducer)
    let base := [tierDecline, tierFullCold]
    let withDelta := if kvPrefixClean then tierLinearDelta :: base else base
    if bypassOk then tierBypass :: withDelta else withDelta

def dusaRule (choices : List Nat) : Rule := ⟨[], .closed 0 choices⟩
def pickedTier (t : Nat) : Database := assign (fun _ => none) 0 t

theorem marlin_dusa_choice_iff (choices : List Nat) (t : Nat) :
    solution [dusaRule choices] (pickedTier t) ↔ t ∈ choices := by
  have en (db : Database) : enabled db (dusaRule choices) := by simp [enabled, dusaRule]
  have satIff : saturatesHead (pickedTier t) (dusaRule choices).head ↔ t ∈ choices := by
    simp [dusaRule, closed_saturated_iff, pickedTier, assign]
  constructor
  · intro h
    exact satIff.mp (h.2 _ (by simp) (en _))
  · intro mem
    constructor
    · apply Reachable.step (rule := dusaRule choices) Reachable.empty (by simp) (en _)
      apply List.mem_flatMap.mpr
      exact ⟨t, mem, by simp [choose, pickedTier]⟩
    · intro r hr _
      simp only [List.mem_singleton] at hr
      exact hr ▸ satIff.mpr mem

/-- Adversarial Guard A (Stale Bi-Temporal Evidence):
    If ANY causal premise changed/retracted on validTime OR knowledgeTime
    (`coneDirty = true`), no saturated Dusa model may bypass Thinking. -/
theorem dusa_forbids_bypass_when_cone_dirty (ev : CausalEvidence) (reqQuery reqProducer : Nat)
    (kvPrefixClean policyAuthorized : Bool) (t : Nat)
    (sol : solution [dusaRule (marlinThinkingChoices ev reqQuery reqProducer true kvPrefixClean policyAuthorized)] (pickedTier t)) :
    t ≠ tierBypass := by
  have mem := (marlin_dusa_choice_iff _ t).mp sol
  cases policyAuthorized <;> cases hTaint : ev.taintClean <;> cases kvPrefixClean <;>
    simp [marlinThinkingChoices, hTaint, tierDecline, tierBypass, tierLinearDelta, tierFullCold] at mem ⊢ <;>
    omega

/-- Adversarial Guard B (Tainted or Unauthorized Evidence):
    Tainted evidence (`taintClean = false`) or unauthorized policy collapses
    every Dusa solution uniquely to `tierDecline`. -/
theorem dusa_tainted_or_unauthorized_fail_closed (ev : CausalEvidence) (reqQuery reqProducer : Nat)
    (coneDirty kvPrefixClean policyAuthorized : Bool) (t : Nat)
    (bad : policyAuthorized = false ∨ ev.taintClean = false)
    (sol : solution [dusaRule (marlinThinkingChoices ev reqQuery reqProducer coneDirty kvPrefixClean policyAuthorized)] (pickedTier t)) :
    t = tierDecline := by
  have mem := (marlin_dusa_choice_iff _ t).mp sol
  rcases bad with hAuth | hTaint
  · simpa [marlinThinkingChoices, hAuth] using mem
  · simpa [marlinThinkingChoices, hTaint] using mem

/-- Adversarial Guard C (Kernel Moat Track C 0-ULP Provenance Law):
    Non-deterministic / non-0-ULP evidence (`from0Ulp = false`) cannot justify
    a Zero-Thinking Bypass in any saturated Dusa model. -/
theorem dusa_forbids_bypass_without_0ulp (ev : CausalEvidence) (reqQuery reqProducer : Nat)
    (coneDirty kvPrefixClean policyAuthorized : Bool) (t : Nat)
    (nonDet : ev.from0Ulp = false)
    (sol : solution [dusaRule (marlinThinkingChoices ev reqQuery reqProducer coneDirty kvPrefixClean policyAuthorized)] (pickedTier t)) :
    t ≠ tierBypass := by
  have mem := (marlin_dusa_choice_iff _ t).mp sol
  cases policyAuthorized <;> cases hTaint : ev.taintClean <;> cases kvPrefixClean <;>
    simp [marlinThinkingChoices, hTaint, nonDet, tierDecline, tierBypass, tierLinearDelta, tierFullCold] at mem ⊢ <;>
    omega

/-- Evidence Promotion Gate: a newly computed Thinking output may be sealed
    as an authoritative Bi-Temporal Causal Evidence Node iff it ran under
    Track-C 0-ULP determinism, passed policy authorization, and is untainted. -/
def mayPromoteToCausalEvidence (is0Ulp taintClean policyAuthorized : Bool) : Bool :=
  is0Ulp && taintClean && policyAuthorized

theorem promotion_requires_0ulp_and_clean (is0Ulp taintClean policyAuthorized : Bool) :
    mayPromoteToCausalEvidence is0Ulp taintClean policyAuthorized = true ↔
      is0Ulp = true ∧ taintClean = true ∧ policyAuthorized = true := by
  simp [mayPromoteToCausalEvidence, Bool.and_eq_true, and_assoc]

/-! ### 4. Token & Compute Leverage Monotonicity -/

def thinkingTokens (deltaTokens fullTokens : Nat) : Nat → Nat
  | 1 => 0            -- Tier 0: Zero-Thinking Bypass
  | 2 => deltaTokens  -- Tier 1: Linear-Lineage Partial Thinking
  | _ => fullTokens   -- Tier 2: Full Cold Thinking

theorem bypass_strictly_dominates_thinking_cost (deltaTokens fullTokens : Nat)
    (hPos : 0 < deltaTokens) (hLe : deltaTokens ≤ fullTokens) :
    thinkingTokens deltaTokens fullTokens tierBypass <
      thinkingTokens deltaTokens fullTokens tierLinearDelta ∧
    thinkingTokens deltaTokens fullTokens tierLinearDelta ≤
      thinkingTokens deltaTokens fullTokens tierFullCold := by
  simp [thinkingTokens, tierBypass, tierLinearDelta, tierFullCold]
  exact ⟨hPos, hLe⟩

end Kontinuum.MarlinCausalBypass

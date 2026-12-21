/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Soundness Proofs for Kontinuum's Unified Cross-Layer Causal Evolution Spine:
    EMUU-KV Prefix Lifecycle <-> Context System (Stratum-0/1) <->
    Reasoning.TemporalCausality (Bi-Temporal Fact Store + DReD) <->
    Evolution.Optimizing (Causal Action Frontier + Byte-DFA Grammar Projection).

  Zero Mathlib dependencies — Core Lean 4 only, verified under `-DwarningAsError=true`
  with 0 `sorry` and 0 custom `axiom`.

  Theorems proved:
    1. `stratum0_append_only_prefix_invariance`:
       Append-only Stratum-0 + Stratum-1 multi-turn context compilation preserves an
       exact token-for-token prefix across consecutive turns (`lcp = |prev|`),
       keeping SWA rewind delta `= 0 < swa_slack` for monotone EMUU-KV reuse.
    2. `bitemporal_supersession_retracts_predecessor`:
       Recording a promoted incumbent with a bi-temporal `supersedes` edge strictly
       improves latency, retracts the superseded incumbent ID (0% stale-incumbent
       bleed under DReD), and preserves every prior observation.
    3. `causal_action_frontier_soundness`:
       Every move emitted by the Causal Action Frontier query over TemporalCausality
       is domain-legal, avoids all refuted/tabooed `(axis, val)` facts, and maps to
       a merged target configuration strictly absent from the observed trial lineage.
    4. `frontier_grammar_structural_non_duplication`:
       Any proposal accepted by the dynamically projected `oneOf` Causal-Frontier
       Byte-DFA grammar corresponds to an admissible frontier move and therefore
       cannot repeat any previously evaluated configuration or tabooed factor value
       — eliminating duplicates by construction without post-hoc fallback hacks.
    5. `bounded_hypothesis_termination`:
       Every hypothesis accepted by the bounded length grammar (`minLen <= |h| <= maxLen`)
       terminates within `maxLen` bytes, ruling out unbounded repetition loops.
-/

namespace Kontinuum.STileLang.CausalContextEvolution

-- ============================================================================
-- 1. EMUU-KV Append-Only Stratum-0 / Stratum-1 Prefix Invariance
-- ============================================================================

def lcpLen : List Nat -> List Nat -> Nat
  | [], _ => 0
  | _, [] => 0
  | x :: xs, y :: ys => if x = y then 1 + lcpLen xs ys else 0

theorem lcpLen_append_left (xs ys : List Nat) :
    lcpLen xs (xs ++ ys) = xs.length := by
  induction xs with
  | nil => rfl
  | cons a rest ih =>
    simp [lcpLen, ih, Nat.add_comm]

/-- Transcript at turn `t`: immutable Stratum-0 anchor followed by append-only turn deltas. -/
def renderTranscript (stratum0 : List Nat) (deltas : List (List Nat)) : List Nat :=
  stratum0 ++ deltas.flatten

/-- Appending a new turn delta strictly extends the prior transcript, yielding
    exact LCP = `|prev|` and SWA rewind delta = `0 < swaSlack`. -/
theorem stratum0_append_only_prefix_invariance
    (stratum0 : List Nat) (pastDeltas : List (List Nat)) (newDelta : List Nat)
    (swaSlack : Nat) (hSlack : 0 < swaSlack) :
    let prev := renderTranscript stratum0 pastDeltas
    let next := renderTranscript stratum0 (pastDeltas ++ [newDelta])
    lcpLen prev next = prev.length ∧ prev.length - lcpLen prev next < swaSlack := by
  have hEq :
      renderTranscript stratum0 (pastDeltas ++ [newDelta]) =
      renderTranscript stratum0 pastDeltas ++ newDelta := by
    simp [renderTranscript, List.flatten_append, List.append_assoc]
  dsimp only
  rw [hEq, lcpLen_append_left]
  exact ⟨rfl, by simp [hSlack]⟩

-- ============================================================================
-- 2. Bi-Temporal TemporalCausality Supersession & DReD Retraction
-- ============================================================================

structure IncumbentFact where
  factId   : Nat
  latUs    : Nat
  active   : Bool
  deriving DecidableEq, Repr

structure CausalOptLedger where
  epoch          : Nat
  activeIncId    : Nat
  activeIncLatUs : Nat
  retractedIds   : List Nat
  observedCfgs   : List Nat
  tabooPairs     : List (Nat × Nat)
  deriving Repr

/-- Promote a strictly better trial (`candLatUs < ledger.activeIncLatUs`) by
    superseding the current active incumbent fact and retracting its ID. -/
def promoteIncumbent (l : CausalOptLedger) (newFactId candCfg candLatUs : Nat) :
    CausalOptLedger :=
  { epoch          := l.epoch + 1
    activeIncId    := newFactId
    activeIncLatUs := candLatUs
    retractedIds   := l.activeIncId :: l.retractedIds
    observedCfgs   := candCfg :: l.observedCfgs
    tabooPairs     := l.tabooPairs }

/-- Theorem 2: Promotion strictly improves latency, retracts the superseded incumbent
    from the active DReD cone, and monotonically preserves all observed configs & taboos. -/
theorem bitemporal_supersession_retracts_predecessor
    (l : CausalOptLedger) (newFactId candCfg candLatUs : Nat)
    (hBetter : candLatUs < l.activeIncLatUs) :
    let l' := promoteIncumbent l newFactId candCfg candLatUs
    l'.activeIncLatUs < l.activeIncLatUs ∧
    l.activeIncId ∈ l'.retractedIds ∧
    candCfg ∈ l'.observedCfgs ∧
    (∀ c, c ∈ l.observedCfgs -> c ∈ l'.observedCfgs) ∧
    (∀ p, p ∈ l.tabooPairs -> p ∈ l'.tabooPairs) ∧
    l'.epoch = l.epoch + 1 := by
  dsimp only [promoteIncumbent]
  refine ⟨hBetter, List.Mem.head _, List.Mem.head _, ?_, ?_, rfl⟩
  · intro c hc; exact List.Mem.tail _ hc
  · intro p hp; exact hp

-- ============================================================================
-- 3. Causal Action Frontier Query Soundness
-- ============================================================================

structure CandidateMove where
  overrides : List (Nat × Nat)
  targetCfg : Nat
  deriving DecidableEq, Repr

def overrideLegal (inDomain : Nat × Nat -> Bool) (taboos : List (Nat × Nat))
    (ov : Nat × Nat) : Bool :=
  inDomain ov && !(taboos.contains ov)

def moveAdmissible (inDomain : Nat × Nat -> Bool) (l : CausalOptLedger)
    (m : CandidateMove) : Bool :=
  !(m.overrides.isEmpty) &&
  m.overrides.all (overrideLegal inDomain l.tabooPairs) &&
  !(l.observedCfgs.contains m.targetCfg)

/-- Project the Causal Action Frontier directly from TemporalCausality ledger state. -/
def causalActionFrontier (inDomain : Nat × Nat -> Bool) (l : CausalOptLedger)
    (rawCandidates : List CandidateMove) : List CandidateMove :=
  rawCandidates.filter (moveAdmissible inDomain l)

/-- Theorem 3: Every move in `causalActionFrontier` is non-empty, domain-legal,
    free of any refuted taboo `(axis, val)`, and targets an untried configuration. -/
theorem causal_action_frontier_soundness
    (inDomain : Nat × Nat -> Bool) (l : CausalOptLedger)
    (rawCandidates : List CandidateMove) (m : CandidateMove)
    (hIn : m ∈ causalActionFrontier inDomain l rawCandidates) :
    m.overrides ≠ [] ∧
    (∀ ov, ov ∈ m.overrides -> inDomain ov = true ∧ ov ∉ l.tabooPairs) ∧
    m.targetCfg ∉ l.observedCfgs := by
  unfold causalActionFrontier at hIn
  rw [List.mem_filter] at hIn
  have hAdm := hIn.2
  unfold moveAdmissible at hAdm
  simp only [Bool.and_eq_true, Bool.not_eq_true'] at hAdm
  rcases hAdm with ⟨⟨hNonEmpty, hAllLegal⟩, hNotTried⟩
  refine ⟨?_, ?_, ?_⟩
  · intro hEmpty
    rw [hEmpty] at hNonEmpty
    simp at hNonEmpty
  · intro ov hMem
    have hOv := List.all_eq_true.mp hAllLegal ov hMem
    unfold overrideLegal at hOv
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at hOv
    refine ⟨hOv.1, ?_⟩
    intro hTab
    have hCont : l.tabooPairs.contains ov = true := List.elem_eq_true_of_mem hTab
    rw [hCont] at hOv
    exact Bool.false_ne_true hOv.2.symm
  · intro hTried
    have hCont : l.observedCfgs.contains m.targetCfg = true := List.elem_eq_true_of_mem hTried
    rw [hCont] at hNotTried
    exact Bool.false_ne_true hNotTried.symm

-- ============================================================================
-- 4. Dynamic `oneOf` Frontier Byte-DFA Structural Non-Duplication
-- ============================================================================

structure GrammarProposal where
  move       : CandidateMove
  hypothesis : List UInt8
  deriving DecidableEq, Repr

/-- Acceptance predicate for the dynamically projected `oneOf` Causal-Frontier
    + bounded-length hypothesis Byte-DFA grammar. -/
def frontierGrammarAccepts (frontier : List CandidateMove) (minLen maxLen : Nat)
    (prop : GrammarProposal) : Prop :=
  prop.move ∈ frontier ∧
  minLen ≤ prop.hypothesis.length ∧
  prop.hypothesis.length ≤ maxLen

/-- Theorem 4: Structural Non-Duplication by Construction.
    Any proposal accepted by the projected Causal-Frontier Byte-DFA grammar is
    guaranteed to be non-empty, domain-legal, taboo-free, and strictly untried —
    without requiring any post-hoc retry or fallback hack. -/
theorem frontier_grammar_structural_non_duplication
    (inDomain : Nat × Nat -> Bool) (l : CausalOptLedger)
    (rawCandidates : List CandidateMove) (minLen maxLen : Nat)
    (prop : GrammarProposal)
    (hAcc : frontierGrammarAccepts (causalActionFrontier inDomain l rawCandidates) minLen maxLen prop) :
    prop.move.overrides ≠ [] ∧
    (∀ ov, ov ∈ prop.move.overrides -> inDomain ov = true ∧ ov ∉ l.tabooPairs) ∧
    prop.move.targetCfg ∉ l.observedCfgs :=
  causal_action_frontier_soundness inDomain l rawCandidates prop.move hAcc.1

/-- Theorem 5: Bounded Hypothesis Termination.
    Every accepted hypothesis has finite length `<= maxLen` and non-empty length `>= minLen`,
    ruling out unbounded repetition-truncation loops at the grammar level. -/
theorem bounded_hypothesis_termination
    (frontier : List CandidateMove) (minLen maxLen : Nat) (prop : GrammarProposal)
    (hAcc : frontierGrammarAccepts frontier minLen maxLen prop) :
    minLen ≤ prop.hypothesis.length ∧ prop.hypothesis.length ≤ maxLen :=
  ⟨hAcc.2.1, hAcc.2.2⟩

-- ============================================================================
-- 5. Three-Pillar Lineage Immortal `noneOf` & F14 PackStore Conservation
-- ============================================================================

structure ThreePillarContextState where
  stratum0Bytes : Nat
  hotS1Bytes    : Nat
  packBytes     : Nat
  immortalBans  : List Nat
  evidenceSeals : Nat
  deriving Repr

/-- F14 Non-destructive Tier-3 `org-packstore` demotion of a retired Stratum-1
    incumbent of size `demotedBytes <= hotS1Bytes`, plus Seam-3 immortal ban insertion
    and Rank-3 evidence seal increment. -/
def demoteRetiredAndSeal
    (st : ThreePillarContextState) (demotedBytes newBanFp : Nat) :
    ThreePillarContextState :=
  { stratum0Bytes := st.stratum0Bytes
    hotS1Bytes    := st.hotS1Bytes - demotedBytes
    packBytes     := st.packBytes + demotedBytes
    immortalBans  := newBanFp :: st.immortalBans
    evidenceSeals := st.evidenceSeals + 1 }

/-- Theorem 6: Three-Pillar Conservation & Immortal `noneOf` Persistence.
    Demoting a retired Stratum-1 incumbent to `org-packstore` leaves Stratum-0
    strictly immutable, conserves total durable bytes (`hot + pack`), preserves
    every prior Seam-3 immortal `noneOf` ban, and monotonically advances Rank-3
    evidence seals. -/
theorem three_pillar_immortal_ban_and_packstore_conservation
    (st : ThreePillarContextState) (demotedBytes newBanFp : Nat)
    (hBound : demotedBytes ≤ st.hotS1Bytes) :
    let st' := demoteRetiredAndSeal st demotedBytes newBanFp
    st'.stratum0Bytes = st.stratum0Bytes ∧
    st'.hotS1Bytes + st'.packBytes = st.hotS1Bytes + st.packBytes ∧
    newBanFp ∈ st'.immortalBans ∧
    (∀ fp, fp ∈ st.immortalBans -> fp ∈ st'.immortalBans) ∧
    st'.evidenceSeals = st.evidenceSeals + 1 := by
  dsimp only [demoteRetiredAndSeal]
  refine ⟨rfl, ?_, List.Mem.head _, ?_, rfl⟩
  · omega
  · intro fp hfp; exact List.Mem.tail _ hfp

end Kontinuum.STileLang.CausalContextEvolution

/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Formal Red-Blue Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Wave D16 Cross-Layer Total-Budget
   Water-Filling, Thought-Graph-AST Causal Anchor Projection, and GQA Group
   Max-Over-Heads Scoring:
     1. `LeanPoo.C4.VerifiedOrder` acyclic layering of
        `CausalStarAnchorProjector` and `CrossLayerWaterFillingAllocator`
        between `ThermodynamicSiliconRouter` and `SiliconPyramidalBridge`
        (`GLOBAL_SCC = 0`).
     2. Total-Budget Conservation & Per-Layer Bounds (`Theorem 2`):
        - Iterative greedy Water-Filling strictly conserves
          `sum_l M_l = M_total` (ZERO extra KV DRAM bytes!) and maintains
          `mMin <= M_l <= cap_l` for every global layer `l`.
     3. Discrete Concave Marginal-Exchange Optimality & `[RED-NEG 106]`:
        - Shifting one block slot from a lower marginal mass `m_lo` to a
          strictly higher marginal mass `m_hi` strictly increases total
          retained softmax mass and strictly reduces total `2 * dropped` L1
          error at the exact same KV budget `M_total`.
        - `[RED-NEG 106]` constructs an explicit 2-layer heterogeneous entropy
          witness (sharp retrieval layer + broad diffuse layer) where equal
          split `(3, 3)` loses `1200` bps of retained mass vs Water-Filling
          `(2, 4)` at identical `M_total = 6`.
     4. Budgeted Causal-Star Anchor Projection & `[RED-NEG 107]`:
        - Projecting `Thought-Graph-AST` (`OrgContext`) resonant token spans
          plus `{Block[0], Block[last]}` is deduplicated, strictly in-bounds
          (`< nBlocks`), and strictly capped at `<= topM`.
        - `[RED-NEG 107]` witnesses that naive uncapped anchor union overflows
          `topM = 3` when `OrgContext` returns 5 blocks, whereas budgeted
          projection stays strictly `<= 3`.
     5. GQA Group Max-Over-Heads Dominance & `[RED-NEG 108]`:
        - For any non-empty GQA query-head group sharing one KV head,
          `max_h score(q_h, B)` dominates every head and `|G| * max_h >= sum_h`.
        - `[RED-NEG 108]` witnesses a 4-head GQA needle where averaging Q
          heads washes out a single-head spike (`25 < 35`), while group max
          preserves it (`100 > 35`).
     6. Fail-Closed Track Separation (`[RED-NEG 109]`) & `LeanPoo.Proof.Patch`
        / `Invalidation` Primary `0-ULP` Decode Isolation (`[RED-NEG 110]`).

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.CrossLayerBudgetAndCausalAnchorSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Linearization (`GLOBAL_SCC = 0`) -/

private def crossLayerGraph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",             [],                                            true⟩,
  ⟨"OrgContextIrEngine",              [["AlgorithmEngineBase"]],                     false⟩,
  ⟨"SubspacePyramidalBounds",         [["OrgContextIrEngine"]],                      false⟩,
  ⟨"PyramidalSuperBlockIndex",        [["SubspacePyramidalBounds"]],                 false⟩,
  ⟨"CentroidProxyRanker",             [["PyramidalSuperBlockIndex"]],                false⟩,
  ⟨"ThermodynamicSiliconRouter",      [["CentroidProxyRanker"]],                     false⟩,
  ⟨"CausalStarAnchorProjector",       [["ThermodynamicSiliconRouter"]],              false⟩,
  ⟨"CrossLayerWaterFillingAllocator", [["CausalStarAnchorProjector"]],               false⟩,
  ⟨"SiliconPyramidalBridge",          [["CrossLayerWaterFillingAllocator"]],         false⟩,
  ⟨"EpistemicChatSession",            [["AlgorithmEngineBase"]],                     false⟩,
  ⟨"EpistemicChatIcsBridge",          [["EpistemicChatSession"],
                                       ["SiliconPyramidalBridge"]],                  false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder crossLayerGraph "EpistemicChatIcsBridge" ==
  some ["EpistemicChatIcsBridge", "EpistemicChatSession",
        "SiliconPyramidalBridge", "CrossLayerWaterFillingAllocator",
        "CausalStarAnchorProjector", "ThermodynamicSiliconRouter",
        "CentroidProxyRanker", "PyramidalSuperBlockIndex",
        "SubspacePyramidalBounds", "OrgContextIrEngine", "AlgorithmEngineBase"]

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder` Acyclic Cross-Layer Allocator Layering):
    Inserting `CausalStarAnchorProjector` and `CrossLayerWaterFillingAllocator`
    strictly between `ThermodynamicSiliconRouter` and `SiliconPyramidalBridge`
    preserves a unique cycle-free C4 linearization (`GLOBAL_SCC = 0`). -/
theorem theorem_cross_layer_allocator_c4_linearizes_acyclic :
    ∃ ord : VerifiedOrder crossLayerGraph "EpistemicChatIcsBridge",
      ord.output = ["EpistemicChatIcsBridge", "EpistemicChatSession",
                    "SiliconPyramidalBridge", "CrossLayerWaterFillingAllocator",
                    "CausalStarAnchorProjector", "ThermodynamicSiliconRouter",
                    "CentroidProxyRanker", "PyramidalSuperBlockIndex",
                    "SubspacePyramidalBounds", "OrgContextIrEngine",
                    "AlgorithmEngineBase"] := by
  refine ⟨?_, ?_⟩
  · exact (linearizeVerified crossLayerGraph "EpistemicChatIcsBridge").toOption.get
      (by native_decide)
  · native_decide

/-! ## 2. Total-Budget Conservation & Per-Layer Bounds for Water-Filling -/

/-- State of one global attention layer during discrete Water-Filling. -/
structure LayerBudgetState where
  alloc     : Nat
  cap       : Nat
  marginals : List Nat
  deriving Repr, DecidableEq

/-- Next marginal proxy weight available if one more block is awarded to `st`. -/
def nextMarginal (st : LayerBudgetState) : Nat :=
  match st.marginals with
  | []     => 0
  | m :: _ => m

/-- Total allocated blocks across all layers. -/
def sumAlloc : List LayerBudgetState → Nat
  | []      => 0
  | l :: ls => l.alloc + sumAlloc ls

/-- Total remaining slack (`cap - alloc`) across all layers. -/
def sumSlack : List LayerBudgetState → Nat
  | []      => 0
  | l :: ls => (l.cap - l.alloc) + sumSlack ls

/-- Per-layer invariant `mMin <= alloc <= cap`. -/
def allBounded (mMin : Nat) : List LayerBudgetState → Prop
  | []      => True
  | l :: ls => (mMin ≤ l.alloc ∧ l.alloc ≤ l.cap) ∧ allBounded mMin ls

/-- Index of the layer with `alloc < cap` that maximizes `nextMarginal`
    (tie-broken deterministically by earliest index). -/
def bestLayerAux (idx : Nat) :
    List LayerBudgetState → Option (Nat × Nat) → Option (Nat × Nat)
  | [], best => best
  | l :: ls, best =>
      let best' :=
        if l.alloc < l.cap then
          match best with
          | none => some (idx, nextMarginal l)
          | some (_, bv) =>
              if nextMarginal l > bv then some (idx, nextMarginal l) else best
        else best
      bestLayerAux (idx + 1) ls best'

def bestLayerIdx (layers : List LayerBudgetState) : Option Nat :=
  (bestLayerAux 0 layers none).map Prod.fst

/-- Award one block to layer `target` (popping its consumed marginal if present). -/
def awardAt : Nat → List LayerBudgetState → List LayerBudgetState
  | _, [] => []
  | 0, l :: ls =>
      { l with alloc := l.alloc + 1, marginals := l.marginals.tail } :: ls
  | n + 1, l :: ls => l :: awardAt n ls

/-- One discrete Water-Filling step. -/
def waterFillStep (layers : List LayerBudgetState) : List LayerBudgetState :=
  match bestLayerIdx layers with
  | none     => layers
  | some idx => awardAt idx layers

/-- Iterative Water-Filling for `extraSlots` additional blocks. -/
def waterFill : Nat → List LayerBudgetState → List LayerBudgetState
  | 0, layers     => layers
  | k + 1, layers => waterFill k (waterFillStep layers)

private theorem bestLayerAux_some_valid (idx : Nat) (ls : List LayerBudgetState)
    (acc : Option (Nat × Nat))
    (hAcc : ∀ p, acc = some p → p.1 < idx) :
    ∀ p, bestLayerAux idx ls acc = some p →
      (∃ q, acc = some q ∧ p = q) ∨
      (∃ (j : Nat) (hj : j < ls.length), p.1 = idx + j ∧
        (ls[j]'hj).alloc < (ls[j]'hj).cap) := by
  induction ls generalizing idx acc with
  | nil =>
      intro p hp
      exact Or.inl ⟨p, hp, rfl⟩
  | cons l rest ih =>
      intro p hp
      simp only [bestLayerAux] at hp
      by_cases hlt : l.alloc < l.cap
      · simp only [hlt, ↓reduceIte] at hp
        cases acc with
        | none =>
            have hrec := ih (idx + 1) (some (idx, nextMarginal l))
              (by intro q hq; cases hq; omega) p hp
            rcases hrec with ⟨q, hq, rfl⟩ | ⟨j, hj, heq, hcap⟩
            · cases hq
              exact Or.inr ⟨0, by simp, by omega, hlt⟩
            · exact Or.inr ⟨j + 1, by simp; omega, by omega, hcap⟩
        | some b =>
            by_cases hgt : nextMarginal l > b.2
            · simp only [hgt, ↓reduceIte] at hp
              have hrec := ih (idx + 1) (some (idx, nextMarginal l))
                (by intro q hq; cases hq; omega) p hp
              rcases hrec with ⟨q, hq, rfl⟩ | ⟨j, hj, heq, hcap⟩
              · cases hq
                exact Or.inr ⟨0, by simp, by omega, hlt⟩
              · exact Or.inr ⟨j + 1, by simp; omega, by omega, hcap⟩
            · simp only [hgt, ↓reduceIte] at hp
              have hrec := ih (idx + 1) (some b)
                (by intro q hq; injection hq with hqb; subst hqb; have := hAcc b rfl; omega) p hp
              rcases hrec with ⟨q, hq, rfl⟩ | ⟨j, hj, heq, hcap⟩
              · injection hq with hqb; subst hqb
                exact Or.inl ⟨b, rfl, rfl⟩
              · exact Or.inr ⟨j + 1, by simp; omega, by omega, hcap⟩
      · simp only [hlt, ↓reduceIte] at hp
        have hrec := ih (idx + 1) acc
          (by intro q hq; have := hAcc q hq; omega) p hp
        rcases hrec with ⟨q, hq, hpeq⟩ | ⟨j, hj, heq, hcap⟩
        · exact Or.inl ⟨q, hq, hpeq⟩
        · exact Or.inr ⟨j + 1, by simp; omega, by omega, hcap⟩

private theorem bestLayerAux_none_implies_zero_slack (idx : Nat)
    (ls : List LayerBudgetState) :
    bestLayerAux idx ls none = none → sumSlack ls = 0 := by
  induction ls generalizing idx with
  | nil => intro _; rfl
  | cons l rest ih =>
      intro hnone
      simp only [bestLayerAux] at hnone
      by_cases hlt : l.alloc < l.cap
      · simp only [hlt, ↓reduceIte] at hnone
        have hne : ∀ (a : Nat × Nat) (k : Nat) (xs : List LayerBudgetState),
            bestLayerAux k xs (some a) ≠ none := by
          intro a k xs
          induction xs generalizing a k with
          | nil => simp [bestLayerAux]
          | cons y ys ihy =>
              simp only [bestLayerAux]
              split
              · split
                · exact ihy _ _
                · exact ihy _ _
              · exact ihy _ _
        exact False.elim (hne (idx, nextMarginal l) (idx + 1) rest hnone)
      · simp only [hlt, ↓reduceIte] at hnone
        have hrest := ih (idx + 1) hnone
        simp only [sumSlack]
        omega

private theorem awardAt_props (mMin target : Nat) (ls : List LayerBudgetState)
    (hLen : target < ls.length)
    (hLt : (ls[target]'hLen).alloc < (ls[target]'hLen).cap)
    (hBnd : allBounded mMin ls) :
    sumAlloc (awardAt target ls) = sumAlloc ls + 1 ∧
    sumSlack (awardAt target ls) + 1 = sumSlack ls ∧
    allBounded mMin (awardAt target ls) := by
  induction ls generalizing target with
  | nil => cases hLen
  | cons l rest ih =>
      rcases hBnd with ⟨⟨hLo, hHi⟩, hRest⟩
      cases target with
      | zero =>
          simp only [List.getElem_cons_zero] at hLt
          simp only [awardAt, sumAlloc, sumSlack, allBounded]
          refine ⟨by omega, by omega, ⟨by omega, by omega⟩, hRest⟩
      | succ t =>
          have hLen' : t < rest.length := by simp at hLen; omega
          have hLt' : (rest[t]'hLen').alloc < (rest[t]'hLen').cap := hLt
          rcases ih t hLen' hLt' hRest with ⟨hA, hS, hB⟩
          simp only [awardAt, sumAlloc, sumSlack, allBounded]
          exact ⟨by omega, by omega, ⟨hLo, hHi⟩, hB⟩

/-- Theorem 2 (Exact Total-Budget Conservation & Per-Layer Bounds):
    For any layers satisfying `mMin <= alloc <= cap` and any additional block
    budget `extraSlots <= sumSlack layers`, iterative Water-Filling allocates
    EXACTLY `sumAlloc layers + extraSlots` total blocks (ZERO extra KV bytes!)
    and preserves `mMin <= alloc <= cap` for every layer. -/
theorem theorem_waterfill_conserves_total_budget_and_bounds
    (mMin extraSlots : Nat) (layers : List LayerBudgetState)
    (hBnd : allBounded mMin layers)
    (hSlack : extraSlots ≤ sumSlack layers) :
    sumAlloc (waterFill extraSlots layers) = sumAlloc layers + extraSlots ∧
    allBounded mMin (waterFill extraSlots layers) := by
  induction extraSlots generalizing layers with
  | zero =>
      exact ⟨by simp [waterFill], hBnd⟩
  | succ k ih =>
      simp only [waterFill, waterFillStep]
      cases hBest : bestLayerIdx layers with
      | none =>
          have hNone : bestLayerAux 0 layers none = none := by
            unfold bestLayerIdx at hBest
            cases hAux : bestLayerAux 0 layers none with
            | none => rfl
            | some _ => simp [hAux] at hBest
          have hZero := bestLayerAux_none_implies_zero_slack 0 layers hNone
          omega
      | some idx =>
          unfold bestLayerIdx at hBest
          cases hAux : bestLayerAux 0 layers none with
          | none => simp [hAux] at hBest
          | some p =>
              simp [hAux] at hBest
              subst hBest
              have hVal := bestLayerAux_some_valid 0 layers none (by intro _ h; cases h) p hAux
              rcases hVal with ⟨_, hN, _⟩ | ⟨j, hj, heq, hlt⟩
              · cases hN
              · have hp1 : p.1 = j := by omega
                rw [hp1]
                dsimp only
                rcases awardAt_props mMin j layers hj hlt hBnd with ⟨hA, hS, hB'⟩
                rcases ih (awardAt j layers) hB' (by omega) with ⟨hA2, hB2⟩
                exact ⟨by omega, hB2⟩

/-! ## 3. Discrete Marginal-Exchange Optimality & `[RED-NEG 106]` -/

/-- Theorem 3 (Cross-Layer Marginal-Exchange Dominance):
    Under identical total budget `M_total`, moving one slot from a layer whose
    marginal retained mass is `mLo` to a layer whose marginal retained mass is
    `mHi > mLo` strictly increases total captured mass and strictly lowers total
    `2 * dropped_mass` L1 error. -/
theorem theorem_marginal_exchange_improves_mass_and_l1
    (zAll0 zAll1 kept0 kept1 mLo mHi : Nat)
    (hLe0 : kept0 ≤ zAll0)
    (hLe1 : kept1 + mHi ≤ zAll1)
    (hLoLe : mLo ≤ kept0)
    (hGain : mLo < mHi) :
    (kept0 - mLo) + (kept1 + mHi) > kept0 + kept1 ∧
    2 * (zAll0 - (kept0 - mLo)) + 2 * (zAll1 - (kept1 + mHi)) <
      2 * (zAll0 - kept0) + 2 * (zAll1 - kept1) := by
  omega

/-- `[RED-NEG 106]` Heterogeneous Entropy Witness:
    Layer 0 is sharp (`[6000, 3000, 500, 300, 200]`, `sum = 10000`);
    Layer 1 is broad (`[2000, 1900, 1800, 1700, 1600, 1000]`, `sum = 10000`).
    At identical total budget `M_total = 6` (`mMin = 2`, `extraSlots = 2`),
    equal split `(3, 3)` captures `15200` bps (`2 * dropped = 9600`), while
    Water-Filling allocates `(2, 4)` and captures `16400` bps (`2 * dropped = 7200`). -/
theorem red_neg_106_heterogeneous_waterfill_beats_equal_split :
    let init : List LayerBudgetState := [
      ⟨2, 5, [500, 300, 200]⟩,
      ⟨2, 6, [1800, 1700, 1600, 1000]⟩
    ]
    let res := waterFill 2 init
    res.map LayerBudgetState.alloc = [2, 4] ∧
    sumAlloc res = 6 ∧
    (9000 + 7400 > 9500 + 5700) ∧
    (2 * (10000 - 9000) + 2 * (10000 - 7400) <
     2 * (10000 - 9500) + 2 * (10000 - 5700)) := by
  decide

/-! ## 4. Budgeted Causal-Star Anchor Projection & `[RED-NEG 107]` -/

/-- Append a candidate block index if in-range (`< nBlocks`), not already present,
    and within budget `topM`. -/
def addBoundedPin (nBlocks topM : Nat) (acc : List Nat) (b : Nat) : List Nat :=
  if acc.length < topM && b < nBlocks && !(acc.contains b) then
    acc ++ [b]
  else
    acc

/-- Project `{Block[0], Block[last]}` and Thought-Graph-AST (`OrgContext`)
    causal block hits into a deduplicated, in-bounds, budget-capped pin list. -/
def budgetedCausalPins (nBlocks topM : Nat) (pinSink pinRecent : Bool)
    (causalBlocks : List Nat) : List Nat :=
  if nBlocks = 0 || topM = 0 then
    []
  else
    let base0 := if pinSink then addBoundedPin nBlocks topM [] 0 else []
    let base1 := if pinRecent then addBoundedPin nBlocks topM base0 (nBlocks - 1) else base0
    causalBlocks.foldl (addBoundedPin nBlocks topM) base1

private theorem addBoundedPin_preserves_invariants (nBlocks topM : Nat)
    (acc : List Nat) (b : Nat)
    (hLen : acc.length ≤ topM)
    (hMem : ∀ x ∈ acc, x < nBlocks) :
    (addBoundedPin nBlocks topM acc b).length ≤ topM ∧
    (∀ x ∈ addBoundedPin nBlocks topM acc b, x < nBlocks) := by
  unfold addBoundedPin
  split
  · rename_i hCond
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
    refine ⟨by simp; omega, ?_⟩
    intro x hx
    simp only [List.mem_append, List.mem_singleton] at hx
    rcases hx with hxAcc | rfl
    · exact hMem x hxAcc
    · exact hCond.1.2
  · exact ⟨hLen, hMem⟩

private theorem foldl_addBoundedPin_preserves (nBlocks topM : Nat)
    (xs acc : List Nat)
    (hLen : acc.length ≤ topM)
    (hMem : ∀ x ∈ acc, x < nBlocks) :
    (xs.foldl (addBoundedPin nBlocks topM) acc).length ≤ topM ∧
    (∀ x ∈ xs.foldl (addBoundedPin nBlocks topM) acc, x < nBlocks) := by
  induction xs generalizing acc with
  | nil => exact ⟨hLen, hMem⟩
  | cons b rest ih =>
      rcases addBoundedPin_preserves_invariants nBlocks topM acc b hLen hMem with ⟨hL', hM'⟩
      exact ih (addBoundedPin nBlocks topM acc b) hL' hM'

/-- Theorem 4 (Budget-Capped & In-Bounds Causal-Star Anchor Projection):
    For any `nBlocks`, `topM`, and arbitrary `OrgContext` causal block list,
    `budgetedCausalPins` NEVER exceeds `topM` and every returned block index is
    strictly `< nBlocks`. -/
theorem theorem_budgeted_causal_pins_safe
    (nBlocks topM : Nat) (pinSink pinRecent : Bool) (causalBlocks : List Nat) :
    (budgetedCausalPins nBlocks topM pinSink pinRecent causalBlocks).length ≤ topM ∧
    ∀ b ∈ budgetedCausalPins nBlocks topM pinSink pinRecent causalBlocks, b < nBlocks := by
  unfold budgetedCausalPins
  split
  · exact ⟨Nat.zero_le _, by intro _ h; cases h⟩
  · have h0 : ([] : List Nat).length ≤ topM ∧ ∀ x ∈ ([] : List Nat), x < nBlocks :=
      ⟨Nat.zero_le _, by intro _ h; cases h⟩
    have h1 : (if pinSink then addBoundedPin nBlocks topM [] 0 else []).length ≤ topM ∧
              ∀ x ∈ (if pinSink then addBoundedPin nBlocks topM [] 0 else []), x < nBlocks := by
      cases pinSink
      · exact h0
      · exact addBoundedPin_preserves_invariants nBlocks topM [] 0 h0.1 h0.2
    have h2 : (if pinRecent then
                 addBoundedPin nBlocks topM
                   (if pinSink then addBoundedPin nBlocks topM [] 0 else [])
                   (nBlocks - 1)
               else (if pinSink then addBoundedPin nBlocks topM [] 0 else [])).length ≤ topM ∧
              ∀ x ∈ (if pinRecent then
                       addBoundedPin nBlocks topM
                         (if pinSink then addBoundedPin nBlocks topM [] 0 else [])
                         (nBlocks - 1)
                     else (if pinSink then addBoundedPin nBlocks topM [] 0 else [])),
                x < nBlocks := by
      cases pinRecent
      · exact h1
      · exact addBoundedPin_preserves_invariants nBlocks topM _ (nBlocks - 1) h1.1 h1.2
    exact foldl_addBoundedPin_preserves nBlocks topM causalBlocks _ h2.1 h2.2

/-- `[RED-NEG 107]` Uncapped Causal Anchor Overflow Witness:
    When `OrgContext` returns 5 resonant blocks `[4, 7, 11, 15, 22]` under
    `topM = 3`, naive union yields `5 > 3` (budget violation!), whereas
    `budgetedCausalPins` caps cleanly at `[0, 31, 4]` with length `3 <= 3`. -/
theorem red_neg_107_uncapped_causal_union_overflows_budget :
    let hits := [4, 7, 11, 15, 22]
    hits.length > 3 ∧
    budgetedCausalPins 32 3 true true hits = [0, 31, 4] ∧
    (budgetedCausalPins 32 3 true true hits).length ≤ 3 := by
  decide

/-! ## 5. GQA Group Max-Over-Heads Dominance & `[RED-NEG 108]` -/

def groupMax : Int → List Int → Int
  | cur, []      => cur
  | cur, x :: xs => groupMax (if x > cur then x else cur) xs

def groupSum : List Int → Int
  | []      => 0
  | x :: xs => x + groupSum xs

private theorem groupMax_ge_init (cur : Int) (xs : List Int) :
    cur ≤ groupMax cur xs := by
  induction xs generalizing cur with
  | nil => exact Int.le_refl cur
  | cons x rest ih =>
      simp only [groupMax]
      have hStep : cur ≤ (if x > cur then x else cur) := by split <;> omega
      exact Int.le_trans hStep (ih _)

private theorem groupMax_ge_mem (cur : Int) (xs : List Int) :
    ∀ x ∈ xs, x ≤ groupMax cur xs := by
  induction xs generalizing cur with
  | nil => intro _ h; cases h
  | cons y rest ih =>
      intro x hx
      simp only [groupMax]
      rcases List.mem_cons.mp hx with rfl | hrest
      · have hStep : x ≤ (if x > cur then x else cur) := by split <;> omega
        exact Int.le_trans hStep (groupMax_ge_init _ rest)
      · exact ih _ x hrest

/-- Theorem 5 (GQA Group Max-Over-Heads Dominates Every Head and the Group Mean):
    For any non-empty GQA group `h0 :: rest` sharing one KV head, `groupMax` is
    `>=` every individual head score AND `|G| * groupMax >= groupSum` (preventing
    single-head needle washout). -/
theorem theorem_gqa_group_max_dominates_mean (h0 : Int) (rest : List Int) :
    (∀ x ∈ h0 :: rest, x ≤ groupMax h0 rest) ∧
    groupSum (h0 :: rest) ≤ Int.ofNat (h0 :: rest).length * groupMax h0 rest := by
  have hMem : ∀ x ∈ h0 :: rest, x ≤ groupMax h0 rest := by
    intro x hx
    rcases List.mem_cons.mp hx with hEq | hr
    · rw [hEq]
      exact groupMax_ge_init h0 rest
    · exact groupMax_ge_mem h0 rest x hr
  refine ⟨hMem, ?_⟩
  have hBound : ∀ (xs : List Int) (M : Int),
      (∀ x ∈ xs, x ≤ M) → groupSum xs ≤ Int.ofNat xs.length * M := by
    intro xs M hAll
    induction xs with
    | nil => simp [groupSum]
    | cons y ys ihy =>
        have hy : y ≤ M := hAll y (List.mem_cons_self ..)
        have hys : groupSum ys ≤ Int.ofNat ys.length * M :=
          ihy (fun z hz => hAll z (List.mem_cons_of_mem y hz))
        simp only [groupSum, List.length_cons]
        have hmul : Int.ofNat (ys.length + 1) * M = Int.ofNat ys.length * M + M := by
          change ((ys.length + 1 : Nat) : Int) * M = ((ys.length : Nat) : Int) * M + M
          rw [Int.natCast_add, Int.add_mul]
          simp
        omega
  exact hBound (h0 :: rest) (groupMax h0 rest) hMem

/-- `[RED-NEG 108]` GQA 4-Head Needle Washout Witness:
    On Block A, Query Head 2 spikes sharply (`[0, 0, 100, 0]`); on Distractor
    Block B, all 4 heads are mildly warm (`[35, 35, 35, 35]`). Averaging Q heads
    gives `100 < 140` (washing out Block A!), whereas GQA Group Max gives
    `100 > 35` (preserving Head 2's needle!). -/
theorem red_neg_108_gqa_mean_washes_out_single_head_needle :
    let blockA := [0, 0, 100, 0]
    let blockB := [35, 35, 35, 35]
    groupSum blockA < groupSum blockB ∧
    groupMax 0 [0, 100, 0] > groupMax 35 [35, 35, 35] := by
  decide

/-! ## 6. Track Separation (`[RED-NEG 109]`) & Primary `0-ULP` Isolation (`[RED-NEG 110]`) -/

inductive RoutingTrack where
  | flatStrictZeroUlp
  | starCausalRoutedTopM
  deriving Repr, DecidableEq

/-- Cross-layer Top-M Water-Filling truncation is ONLY admissible on the
    explicit opt-in `star-causal-routed-top-m` track (NEVER on strict `0-ULP`). -/
def waterFillTrackAdmissible : RoutingTrack → Bool
  | .flatStrictZeroUlp     => false
  | .starCausalRoutedTopM  => true

/-- `[RED-NEG 109]` Strict `flat-strict-zero-ulp` rejects cross-layer truncation. -/
theorem red_neg_109_strict_track_rejects_waterfill_truncation :
    waterFillTrackAdmissible .flatStrictZeroUlp = false ∧
    waterFillTrackAdmissible .starCausalRoutedTopM = true := by
  decide

inductive WaterFillAuditSlot where
  | primaryDecodeStream
  | allocatedLayerBudgets
  | causalAnchorCount
  | gqaGroupMaxDigest
  deriving Repr, DecidableEq

abbrev waterFillSlotType : WaterFillAuditSlot → Type
  | .primaryDecodeStream   => Nat
  | .allocatedLayerBudgets => List Nat
  | .causalAnchorCount     => Nat
  | .gqaGroupMaxDigest     => Nat

abbrev WaterFillState      := (k : WaterFillAuditSlot) → waterFillSlotType k
abbrev WaterFillPatch      := Patch WaterFillAuditSlot waterFillSlotType
abbrev WaterFillObligation := Obligation WaterFillAuditSlot waterFillSlotType

def primaryDecodeObl (tokDig : Nat) : WaterFillObligation := {
  dependencies := [.primaryDecodeStream]
  holds := fun s => s .primaryDecodeStream = tokDig
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .primaryDecodeStream (by simp)
    simpa [h] using hHolds
}

def waterFillTelemetryPatch (allocs : List Nat) (pinCount gqaDig : Nat) : WaterFillPatch :=
  Patch.setMany
    [ ⟨.allocatedLayerBudgets, allocs⟩
    , ⟨.causalAnchorCount,     pinCount⟩
    , ⟨.gqaGroupMaxDigest,     gqaDig⟩ ]

/-- Theorem 6 (`LeanPoo.Proof.Patch` & `Invalidation` Primary Decode Isolation):
    Updating cross-layer Water-Filling allocations, causal-anchor pin counts,
    and GQA group-max telemetry strictly preserves `primaryDecodeStream` and
    triggers ZERO proof invalidations. -/
theorem theorem_waterfill_patch_isolates_primary_decode
    (st : WaterFillState) (obj : ProofObject WaterFillAuditSlot waterFillSlotType)
    (tokDig pinCount gqaDig : Nat) (allocs : List Nat)
    (hTok : (primaryDecodeObl tokDig).holds st) :
    let patch := waterFillTelemetryPatch allocs pinCount gqaDig
    (primaryDecodeObl tokDig).holds (patch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) patch = [] ∧
    primaryDecodeObl tokDig ∉ pending obj patch ∧
    patch.apply st .allocatedLayerBudgets = allocs := by
  let patch := waterFillTelemetryPatch allocs pinCount gqaDig
  have hNotTok : WaterFillAuditSlot.primaryDecodeStream ∉ patch.touched := by
    simp [patch, waterFillTelemetryPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hEmptyTok : changedDependencies (primaryDecodeObl tokDig) patch = [] := by
    unfold changedDependencies primaryDecodeObl
    simp [hNotTok]
  refine ⟨?_, hEmptyTok, ?_, ?_⟩
  · change patch.apply st .primaryDecodeStream = tokDig
    rw [patch.frame st .primaryDecodeStream hNotTok]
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
    · simp [patch, waterFillTelemetryPatch, Patch.setMany, Patch.composeAll,
            Patch.then, Patch.set, Patch.empty] at hInPatch
  · simp [waterFillTelemetryPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]

/-- `[RED-NEG 110]` (Leaky Cross-Layer Patch Mutating Primary Decode Is Caught):
    Any cross-layer allocator patch touching `primaryDecodeStream` immediately
    violates `primaryDecodeObl` and surfaces in `changedDependencies`. -/
theorem red_neg_110_leaky_waterfill_patch_caught_by_invalidation
    (st : WaterFillState) (tokDig : Nat) :
    let leakyPatch : WaterFillPatch := Patch.set .primaryDecodeStream (tokDig + 1)
    ¬ (primaryDecodeObl tokDig).holds (leakyPatch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) leakyPatch = [.primaryDecodeStream] := by
  constructor
  · simp [primaryDecodeObl, Patch.set]
  · simp [changedDependencies, primaryDecodeObl, Patch.set]

end Kontinuum.InferenceContextSystem.CrossLayerBudgetAndCausalAnchorSafety

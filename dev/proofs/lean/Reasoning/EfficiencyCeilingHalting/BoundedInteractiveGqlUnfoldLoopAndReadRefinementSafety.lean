/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 34 of Kontinuum Composable Efficiency Ceiling & Epistemic Halting
  Safety Proofs (`Theorems 144-146`):
    - Theorem 144a (Bounded Interactive GQL Unfold Halting):
      A bounded interactive read-refinement loop (`maxHops = 1` or any fixed
      `maxHops : Nat`) strictly terminates in at most `maxHops + 1` LLM turns
      (at most 2 turns when `maxHops = 1`), preventing unbounded agent loops
      inside the inference-context read path.
    - Theorem 144b (Prefix Conservation & SWA Ring-Slack Preservation Across
      Interactive Unfold):
      When Turn 1 keeps its dynamic Stratum-2 tail `tailTurn1 <= swaSlack` and
      the interactive GQL unfold controller caps the appended Stratum-2 delta by
      `unfoldDelta <= swaSlack - tailTurn1`, Turn 2 strictly conserves the
      Stratum-0/1 canonical `EMUU-KV` prefix (`prefixHash' = prefixHash`,
      `prefixLen' = prefixLen`) AND satisfies `gqaRewindAdmissible = true`
      (`saved = prefixLen`, ZERO cold-prefill!).
    - Theorem 145 (Externalized Declarative Unfold-Template Parametric
      Equivariance):
      Loading the interactive GQL unfold protocol strictly from an externalized
      `$LAB` declarative Org template (`template-kind: 'unfold`) with zero
      hardcoded core natural-language literals commutes identically with any
      bijective multilingual renaming `e : Bijection α β`.
    - Theorem 146a-b (Exact-Key & Property-Scoped Trajectory-Monoid GQL Unfold
      Soundness & Equivariance):
      Extending trajectory-monoid GQL `MATCH ... RETURN` unfold to match by
      exact slice key (`BySliceKey`), trajectory ID (`ByTrajId`), or open-ontology
      label (`ByLabel`) strictly enforces tenant isolation, AGM tombstone
      exclusion, token budget ceiling, and bijective renaming equivariance.

  Zero Mathlib, zero `sorry`, `-DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.BoundedInteractiveGqlUnfoldLoopAndReadRefinementSafety

-- ============================================================================
-- 1. Self-Contained Bijection Utilities
-- ============================================================================

structure Bijection (α β : Type) where
  toFun    : α → β
  invFun   : β → α
  leftInv  : ∀ x, invFun (toFun x) = x
  rightInv : ∀ y, toFun (invFun y) = y

theorem bijection_eq_iff {α β : Type} (e : Bijection α β) (x y : α) :
    e.toFun x = e.toFun y ↔ x = y := by
  constructor
  · intro h
    have h1 := congrArg e.invFun h
    rw [e.leftInv, e.leftInv] at h1
    exact h1
  · intro h
    rw [h]

private theorem mem_map_bijection_iff {α β : Type} (e : Bijection α β)
    (x : α) (xs : List α) :
    e.toFun x ∈ xs.map e.toFun ↔ x ∈ xs := by
  constructor
  · intro h
    induction xs with
    | nil => cases h
    | cons a as ih =>
      simp only [List.map_cons, List.mem_cons] at h ⊢
      rcases h with heq | hrest
      · left
        exact (bijection_eq_iff e x a).mp heq
      · right
        exact ih hrest
  · intro h
    induction xs with
    | nil => cases h
    | cons a as ih =>
      simp only [List.mem_cons] at h
      simp only [List.map_cons, List.mem_cons]
      rcases h with rfl | hrest
      · left; rfl
      · right; exact ih hrest

-- ============================================================================
-- 2. Theorem 144a-b: Bounded Interactive Unfold Halting & SWA-Slack Preservation
-- ============================================================================

def gqaRewindAdmissible (prevTotalLen lcpLen swaSlack : Nat) : Bool :=
  decide (lcpLen ≤ prevTotalLen ∧ prevTotalLen - lcpLen ≤ swaSlack)

def gqaRewindSavedTokens (prevTotalLen lcpLen swaSlack : Nat) : Nat :=
  if gqaRewindAdmissible prevTotalLen lcpLen swaSlack then lcpLen else 0

structure InteractiveUnfoldState where
  prefixLen  : Nat
  prefixHash : Nat
  tailLen    : Nat
  swaSlack   : Nat
  hop        : Nat
  maxHops    : Nat
  turnsUsed  : Nat
  halted     : Bool
  deriving Repr, DecidableEq

inductive ModelTurnAction where
  | directAnswer : ModelTurnAction
  | requestUnfold (unfoldDelta : Nat) : ModelTurnAction
  deriving Repr, DecidableEq

def residualUnfoldBudget (st : InteractiveUnfoldState) : Nat :=
  st.swaSlack - st.tailLen

def stepInteractiveUnfold (st : InteractiveUnfoldState) (act : ModelTurnAction) :
    InteractiveUnfoldState :=
  if st.halted then
    st
  else
    match act with
    | ModelTurnAction.directAnswer =>
      { st with turnsUsed := st.turnsUsed + 1, halted := true }
    | ModelTurnAction.requestUnfold rawDelta =>
      if st.hop < st.maxHops then
        let effDelta := min rawDelta (residualUnfoldBudget st)
        { st with
          tailLen   := st.tailLen + effDelta
          hop       := st.hop + 1
          turnsUsed := st.turnsUsed + 1
          halted    := false }
      else
        { st with turnsUsed := st.turnsUsed + 1, halted := true }

def runInteractiveTrace (st : InteractiveUnfoldState) : List ModelTurnAction → InteractiveUnfoldState
  | [] => st
  | a :: rest => runInteractiveTrace (stepInteractiveUnfold st a) rest

/-- Loop invariant preserved by every step of `stepInteractiveUnfold`:
    1. `hop ≤ maxHops`
    2. `turnsUsed ≤ hop + (if halted then 1 else 0)`
    3. `prefixLen` and `prefixHash` are strictly invariant
    4. `tailLen ≤ swaSlack` (when initially `tailLen ≤ swaSlack`). -/
def InteractiveLoopInv (initPrefixLen initPrefixHash swaSlack maxHops : Nat)
    (st : InteractiveUnfoldState) : Prop :=
  st.prefixLen = initPrefixLen ∧
  st.prefixHash = initPrefixHash ∧
  st.swaSlack = swaSlack ∧
  st.maxHops = maxHops ∧
  st.hop ≤ maxHops ∧
  st.tailLen ≤ swaSlack ∧
  st.turnsUsed ≤ st.hop + (if st.halted then 1 else 0)

theorem theorem_144_step_preserves_inv
    (initPrefixLen initPrefixHash swaSlack maxHops : Nat)
    (st : InteractiveUnfoldState) (act : ModelTurnAction)
    (hInv : InteractiveLoopInv initPrefixLen initPrefixHash swaSlack maxHops st) :
    InteractiveLoopInv initPrefixLen initPrefixHash swaSlack maxHops
      (stepInteractiveUnfold st act) := by
  rcases hInv with ⟨hpL, hpH, hSwa, hMax, hHop, hTail, hTurns⟩
  unfold stepInteractiveUnfold
  cases hH : st.halted
  · simp only [hH, Bool.false_eq_true, ↓reduceIte] at hTurns
    simp only [Bool.false_eq_true, ↓reduceIte]
    cases act with
    | directAnswer =>
      simp only [InteractiveLoopInv, ↓reduceIte]
      exact ⟨hpL, hpH, hSwa, hMax, hHop, hTail, by omega⟩
    | requestUnfold rawDelta =>
      by_cases hLt : st.hop < st.maxHops
      · simp only [hLt, ↓reduceIte, InteractiveLoopInv, residualUnfoldBudget, Bool.false_eq_true]
        refine ⟨hpL, hpH, hSwa, hMax, by omega, by omega, by omega⟩
      · simp only [hLt, ↓reduceIte, InteractiveLoopInv]
        exact ⟨hpL, hpH, hSwa, hMax, hHop, hTail, by omega⟩
  · simp only [↓reduceIte]
    exact ⟨hpL, hpH, hSwa, hMax, hHop, hTail, hTurns⟩

/-- Theorem 144a (Bounded Halting): For ANY sequence of model actions of any
    length, starting from `(hop = 0, turnsUsed = 0, halted = false)`, the
    interactive unfold loop executes at most `maxHops + 1` LLM turns (and for
    `maxHops = 1`, at most 2 LLM turns). -/
theorem theorem_144a_interactive_loop_halting
    (prefixLen prefixHash tailTurn1 swaSlack maxHops : Nat)
    (hTail : tailTurn1 ≤ swaSlack)
    (actions : List ModelTurnAction) :
    let st0 : InteractiveUnfoldState :=
      { prefixLen := prefixLen
        prefixHash := prefixHash
        tailLen := tailTurn1
        swaSlack := swaSlack
        hop := 0
        maxHops := maxHops
        turnsUsed := 0
        halted := false }
    let stF := runInteractiveTrace st0 actions
    stF.hop ≤ maxHops ∧ stF.turnsUsed ≤ maxHops + 1 := by
  dsimp only
  have hInv0 : InteractiveLoopInv prefixLen prefixHash swaSlack maxHops
      { prefixLen := prefixLen
        prefixHash := prefixHash
        tailLen := tailTurn1
        swaSlack := swaSlack
        hop := 0
        maxHops := maxHops
        turnsUsed := 0
        halted := false } := by
    simp [InteractiveLoopInv, hTail]
  have hInvF : ∀ (s : InteractiveUnfoldState) (as : List ModelTurnAction),
      InteractiveLoopInv prefixLen prefixHash swaSlack maxHops s →
      InteractiveLoopInv prefixLen prefixHash swaSlack maxHops (runInteractiveTrace s as) := by
    intro s as
    induction as generalizing s with
    | nil => intro hs; exact hs
    | cons a rest ih =>
      intro hs
      exact ih (stepInteractiveUnfold s a)
        (theorem_144_step_preserves_inv prefixLen prefixHash swaSlack maxHops s a hs)
  have hFinal := hInvF _ actions hInv0
  rcases hFinal with ⟨_, _, _, _, hHop, _, hTurns⟩
  constructor
  · exact hHop
  · split at hTurns <;> omega

/-- Theorem 144b (Prefix Conservation & SWA Ring-Slack Zero-Cold-Prefill Across
    1-Hop Interactive Unfold): After an interactive GQL unfold transition, the
    Stratum-0/1 canonical prefix is byte-identical AND Turn 2 strictly satisfies
    `gqaRewindAdmissible = true` (`saved = prefixLen`, zero cold-prefill!). -/
theorem theorem_144b_prefix_conservation_and_swa_slack_preservation
    (prefixLen prefixHash tailTurn1 swaSlack rawDelta : Nat)
    (hTail : tailTurn1 ≤ swaSlack) :
    let st0 : InteractiveUnfoldState :=
      { prefixLen := prefixLen
        prefixHash := prefixHash
        tailLen := tailTurn1
        swaSlack := swaSlack
        hop := 0
        maxHops := 1
        turnsUsed := 0
        halted := false }
    let st1 := stepInteractiveUnfold st0 (ModelTurnAction.requestUnfold rawDelta)
    st1.prefixLen = prefixLen ∧
    st1.prefixHash = prefixHash ∧
    st1.tailLen ≤ swaSlack ∧
    gqaRewindAdmissible (st1.prefixLen + st1.tailLen) prefixLen swaSlack = true ∧
    gqaRewindSavedTokens (st1.prefixLen + st1.tailLen) prefixLen swaSlack = prefixLen := by
  dsimp only [stepInteractiveUnfold, residualUnfoldBudget]
  have h1 : (0 : Nat) < 1 := by omega
  simp only [Bool.false_eq_true, ↓reduceIte, h1]
  have hTail1 : tailTurn1 + min rawDelta (swaSlack - tailTurn1) ≤ swaSlack := by omega
  have hAdm : gqaRewindAdmissible
      (prefixLen + (tailTurn1 + min rawDelta (swaSlack - tailTurn1)))
      prefixLen swaSlack = true := by
    unfold gqaRewindAdmissible
    simp only [decide_eq_true_eq]
    omega
  refine ⟨trivial, trivial, hTail1, hAdm, ?_⟩
  unfold gqaRewindSavedTokens
  rw [hAdm]
  rfl

-- ============================================================================
-- 3. Theorem 145: Externalized Declarative Unfold-Template Equivariance
-- ============================================================================

structure DeclarativeUnfoldPrompt (Atom : Type) where
  templateHeader : List Atom
  contextPrefix  : List Atom
  userQuestion   : List Atom
  deriving Repr, DecidableEq

def mapUnfoldPrompt {α β : Type} (e : Bijection α β)
    (p : DeclarativeUnfoldPrompt α) : DeclarativeUnfoldPrompt β :=
  { templateHeader := p.templateHeader.map e.toFun
    contextPrefix  := p.contextPrefix.map e.toFun
    userQuestion   := p.userQuestion.map e.toFun }

def composeDeclarativeUnfoldPrompt {Atom : Type}
    (extTemplate : List Atom) (ctx : List Atom) (q : List Atom) :
    DeclarativeUnfoldPrompt Atom :=
  { templateHeader := extTemplate
    contextPrefix  := ctx
    userQuestion   := q }

def flattenPrompt {Atom : Type} (p : DeclarativeUnfoldPrompt Atom) : List Atom :=
  p.templateHeader ++ p.contextPrefix ++ p.userQuestion

/-- Theorem 145: Composing an interactive unfold prompt solely from an
    externalized `$LAB` template, Stratum context, and user question (ZERO
    hardcoded core natural-language strings) commutes identically with ANY
    multilingual bijective renaming `e : Bijection α β`. -/
theorem theorem_145_externalized_unfold_template_equivariance
    {α β : Type} (e : Bijection α β)
    (extTemplate ctx q : List α) :
    (flattenPrompt (composeDeclarativeUnfoldPrompt extTemplate ctx q)).map e.toFun =
    flattenPrompt (composeDeclarativeUnfoldPrompt
      (extTemplate.map e.toFun) (ctx.map e.toFun) (q.map e.toFun)) := by
  simp [flattenPrompt, composeDeclarativeUnfoldPrompt, List.map_append]

-- ============================================================================
-- 4. Theorem 146a-b: Exact-Key & Trajectory-Scoped GQL Unfold Soundness
-- ============================================================================

structure ScopedTrajectoryRecord (Tenant Label Key Traj Val : Type) where
  tenant  : Tenant
  label   : Label
  key     : Key
  trajId  : Traj
  val     : Val
  tokCost : Nat
  deriving Repr, DecidableEq

inductive TrajectoryUnfoldFilter (Label Key Traj : Type) where
  | bySliceKey (k : Key) : TrajectoryUnfoldFilter Label Key Traj
  | byTrajId   (t : Traj) : TrajectoryUnfoldFilter Label Key Traj
  | byLabel    (l : Label) : TrajectoryUnfoldFilter Label Key Traj
  deriving Repr, DecidableEq

def mapScopedRecord {T L₁ L₂ K₁ K₂ Tr₁ Tr₂ V₁ V₂ : Type}
    (eL : Bijection L₁ L₂) (eK : Bijection K₁ K₂)
    (eTr : Bijection Tr₁ Tr₂) (eV : Bijection V₁ V₂)
    (r : ScopedTrajectoryRecord T L₁ K₁ Tr₁ V₁) :
    ScopedTrajectoryRecord T L₂ K₂ Tr₂ V₂ :=
  { tenant  := r.tenant
    label   := eL.toFun r.label
    key     := eK.toFun r.key
    trajId  := eTr.toFun r.trajId
    val     := eV.toFun r.val
    tokCost := r.tokCost }

def mapUnfoldFilter {L₁ L₂ K₁ K₂ Tr₁ Tr₂ : Type}
    (eL : Bijection L₁ L₂) (eK : Bijection K₁ K₂) (eTr : Bijection Tr₁ Tr₂) :
    TrajectoryUnfoldFilter L₁ K₁ Tr₁ → TrajectoryUnfoldFilter L₂ K₂ Tr₂
  | TrajectoryUnfoldFilter.bySliceKey k => TrajectoryUnfoldFilter.bySliceKey (eK.toFun k)
  | TrajectoryUnfoldFilter.byTrajId t   => TrajectoryUnfoldFilter.byTrajId (eTr.toFun t)
  | TrajectoryUnfoldFilter.byLabel l    => TrajectoryUnfoldFilter.byLabel (eL.toFun l)

def recordMatchesFilter {T L K Tr V : Type} [DecidableEq L] [DecidableEq K] [DecidableEq Tr]
    (flt : TrajectoryUnfoldFilter L K Tr) (r : ScopedTrajectoryRecord T L K Tr V) : Bool :=
  match flt with
  | TrajectoryUnfoldFilter.bySliceKey k => decide (r.key = k)
  | TrajectoryUnfoldFilter.byTrajId t   => decide (r.trajId = t)
  | TrajectoryUnfoldFilter.byLabel l    => decide (r.label = l)

def scopedUnfoldFilterAndPack {T L K Tr V : Type}
    [DecidableEq T] [DecidableEq L] [DecidableEq K] [DecidableEq Tr]
    (activeTenant : T) (flt : TrajectoryUnfoldFilter L K Tr)
    (tombstones : List K) (budget : Nat) :
    List (ScopedTrajectoryRecord T L K Tr V) → List (ScopedTrajectoryRecord T L K Tr V)
  | [] => []
  | r :: rs =>
    if r.tenant = activeTenant ∧ recordMatchesFilter flt r = true ∧
       ¬(r.key ∈ tombstones) ∧ r.tokCost ≤ budget then
      r :: scopedUnfoldFilterAndPack activeTenant flt tombstones (budget - r.tokCost) rs
    else
      scopedUnfoldFilterAndPack activeTenant flt tombstones budget rs

def sumScopedCost {T L K Tr V : Type} : List (ScopedTrajectoryRecord T L K Tr V) → Nat
  | [] => 0
  | r :: rs => r.tokCost + sumScopedCost rs

/-- Theorem 146a (Safety): Exact-key (`BySliceKey`), trajectory-scoped (`ByTrajId`),
    and label-scoped (`ByLabel`) GQL unfold strictly preserves tenant isolation,
    AGM tombstone exclusion, filter soundness, and token budget ceiling. -/
theorem theorem_146a_scoped_trajectory_unfold_safety
    {T L K Tr V : Type} [DecidableEq T] [DecidableEq L] [DecidableEq K] [DecidableEq Tr]
    (activeTenant : T) (flt : TrajectoryUnfoldFilter L K Tr)
    (tombstones : List K) (budget : Nat)
    (rs : List (ScopedTrajectoryRecord T L K Tr V)) :
    (∀ r ∈ scopedUnfoldFilterAndPack activeTenant flt tombstones budget rs,
      r.tenant = activeTenant ∧ recordMatchesFilter flt r = true ∧ ¬(r.key ∈ tombstones)) ∧
    sumScopedCost (scopedUnfoldFilterAndPack activeTenant flt tombstones budget rs) ≤ budget := by
  induction rs generalizing budget with
  | nil =>
    simp [scopedUnfoldFilterAndPack, sumScopedCost]
  | cons r rest ih =>
    simp only [scopedUnfoldFilterAndPack]
    split
    · rename_i hcond
      rcases hcond with ⟨hten, hflt, hnot, hle⟩
      have hsub := ih (budget - r.tokCost)
      rcases hsub with ⟨hmem, hcost⟩
      constructor
      · intro x hx
        simp only [List.mem_cons] at hx
        rcases hx with rfl | hxrest
        · exact ⟨hten, hflt, hnot⟩
        · exact hmem x hxrest
      · simp only [sumScopedCost]
        omega
    · exact ih budget

private theorem recordMatchesFilter_equivariant
    {T L₁ L₂ K₁ K₂ Tr₁ Tr₂ V₁ V₂ : Type}
    [DecidableEq L₁] [DecidableEq L₂] [DecidableEq K₁] [DecidableEq K₂]
    [DecidableEq Tr₁] [DecidableEq Tr₂]
    (eL : Bijection L₁ L₂) (eK : Bijection K₁ K₂)
    (eTr : Bijection Tr₁ Tr₂) (eV : Bijection V₁ V₂)
    (flt : TrajectoryUnfoldFilter L₁ K₁ Tr₁)
    (r : ScopedTrajectoryRecord T L₁ K₁ Tr₁ V₁) :
    recordMatchesFilter (mapUnfoldFilter eL eK eTr flt) (mapScopedRecord eL eK eTr eV r) =
    recordMatchesFilter flt r := by
  cases flt with
  | bySliceKey k =>
    simp only [mapUnfoldFilter, mapScopedRecord, recordMatchesFilter]
    by_cases h : r.key = k
    · simp [h]
    · have h2 : eK.toFun r.key ≠ eK.toFun k := by
        intro heq
        exact h ((bijection_eq_iff eK r.key k).mp heq)
      simp [h, h2]
  | byTrajId t =>
    simp only [mapUnfoldFilter, mapScopedRecord, recordMatchesFilter]
    by_cases h : r.trajId = t
    · simp [h]
    · have h2 : eTr.toFun r.trajId ≠ eTr.toFun t := by
        intro heq
        exact h ((bijection_eq_iff eTr r.trajId t).mp heq)
      simp [h, h2]
  | byLabel l =>
    simp only [mapUnfoldFilter, mapScopedRecord, recordMatchesFilter]
    by_cases h : r.label = l
    · simp [h]
    · have h2 : eL.toFun r.label ≠ eL.toFun l := by
        intro heq
        exact h ((bijection_eq_iff eL r.label l).mp heq)
      simp [h, h2]

/-- Theorem 146b (Parametric Equivariance): Scoped trajectory GQL unfold commutes
    identically with arbitrary bijections `(eL, eK, eTr, eV)` over labels, keys,
    trajectory IDs, and multilingual values — mathematically impossible to depend
    on any hardcoded English/domain keywords! -/
theorem theorem_146b_scoped_trajectory_unfold_equivariance
    {T L₁ L₂ K₁ K₂ Tr₁ Tr₂ V₁ V₂ : Type}
    [DecidableEq T] [DecidableEq L₁] [DecidableEq L₂]
    [DecidableEq K₁] [DecidableEq K₂] [DecidableEq Tr₁] [DecidableEq Tr₂]
    (eL : Bijection L₁ L₂) (eK : Bijection K₁ K₂)
    (eTr : Bijection Tr₁ Tr₂) (eV : Bijection V₁ V₂)
    (activeTenant : T) (flt : TrajectoryUnfoldFilter L₁ K₁ Tr₁)
    (tombstones : List K₁) (budget : Nat)
    (rs : List (ScopedTrajectoryRecord T L₁ K₁ Tr₁ V₁)) :
    (scopedUnfoldFilterAndPack activeTenant flt tombstones budget rs).map
      (mapScopedRecord eL eK eTr eV) =
    scopedUnfoldFilterAndPack activeTenant (mapUnfoldFilter eL eK eTr flt)
      (tombstones.map eK.toFun) budget (rs.map (mapScopedRecord eL eK eTr eV)) := by
  induction rs generalizing budget with
  | nil =>
    simp [scopedUnfoldFilterAndPack]
  | cons r rest ih =>
    simp only [List.map_cons, scopedUnfoldFilterAndPack]
    have hflt := recordMatchesFilter_equivariant eL eK eTr eV flt r
    have hmem := mem_map_bijection_iff eK r.key tombstones
    by_cases hcond :
        r.tenant = activeTenant ∧ recordMatchesFilter flt r = true ∧
        ¬(r.key ∈ tombstones) ∧ r.tokCost ≤ budget
    · have hcond2 :
          (mapScopedRecord eL eK eTr eV r).tenant = activeTenant ∧
          recordMatchesFilter (mapUnfoldFilter eL eK eTr flt)
            (mapScopedRecord eL eK eTr eV r) = true ∧
          ¬((mapScopedRecord eL eK eTr eV r).key ∈ tombstones.map eK.toFun) ∧
          (mapScopedRecord eL eK eTr eV r).tokCost ≤ budget := by
        rcases hcond with ⟨hten, hf, hnt, hle⟩
        refine ⟨hten, ?_, ?_, hle⟩
        · rw [hflt]; exact hf
        · simp only [mapScopedRecord]
          rw [hmem]; exact hnt
      rw [ite_eq_left_iff.mpr (fun hn => False.elim (hn hcond))]
      rw [ite_eq_left_iff.mpr (fun hn => False.elim (hn hcond2))]
      simp only [List.map_cons, mapScopedRecord]
      congr 1
      exact ih (budget - r.tokCost)
    · have hcond2 :
          ¬((mapScopedRecord eL eK eTr eV r).tenant = activeTenant ∧
            recordMatchesFilter (mapUnfoldFilter eL eK eTr flt)
              (mapScopedRecord eL eK eTr eV r) = true ∧
            ¬((mapScopedRecord eL eK eTr eV r).key ∈ tombstones.map eK.toFun) ∧
            (mapScopedRecord eL eK eTr eV r).tokCost ≤ budget) := by
        intro h2
        apply hcond
        rcases h2 with ⟨hten, hf, hnt, hle⟩
        refine ⟨hten, ?_, ?_, hle⟩
        · rw [← hflt]; exact hf
        · simp only [mapScopedRecord] at hnt
          rw [← hmem]; exact hnt
      rw [ite_eq_right_iff.mpr (fun hp => False.elim (hcond hp))]
      rw [ite_eq_right_iff.mpr (fun hp => False.elim (hcond2 hp))]
      exact ih budget

end Kontinuum.Reasoning.EfficiencyCeilingHalting.BoundedInteractiveGqlUnfoldLoopAndReadRefinementSafety

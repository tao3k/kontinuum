/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 42: 4-Gate Dynamic `:gerbil-parser` Grammar Quarantine, 8-Role
  3-Plane Open-Ontology Homomorphism, AST Sibling/Atomic Conservation &
  Micro-GraphAr Zero-Cold-Byte Skip Safety (`Theorems 164a-164e`).
  Pure Lean 4 (zero Mathlib, zero `sorry`, `-DwarningAsError=true`).
-/

namespace Reasoning.EfficiencyCeilingHalting.DynamicGrammarThreePlaneOntologySafety

/-- The 8 universal Open-Ontology algebraic roles spanning Semantic, Kinetic,
    and Dynamic planes (`(ai-agentic-context +ontology)`). -/
inductive OntologyAlgebraicRole where
  | assertRole      -- Semantic: entity-slot value assertion
  | quoteRole       -- Semantic: indivisible atomic verbatim AST span
  | subsumesRole    -- Semantic: category/facet <-> instance (`Agg`)
  | aliasesRole     -- Semantic: canonical entity/slot resolution (`Tr`)
  | transitionsRole -- Kinetic: `(PreScope, Action) -> (PostScope, +Diff)`
  | contrastsRole   -- Dynamic: `PASS` vs `FAIL` counterfactual gotcha
  | propagateRole   -- Dynamic: conditional cascade derivation (`Cas`)
  | invalidateRole  -- Dynamic: upstream dependency invalidation (`Abs`)
  deriving DecidableEq, Repr

/-- Three-plane classification of every algebraic role. -/
inductive OntologyPlane where
  | semanticPlane
  | kineticPlane
  | dynamicPlane
  deriving DecidableEq, Repr

def classifyRolePlane : OntologyAlgebraicRole → OntologyPlane
  | .assertRole      => .semanticPlane
  | .quoteRole       => .semanticPlane
  | .subsumesRole    => .semanticPlane
  | .aliasesRole     => .semanticPlane
  | .transitionsRole => .kineticPlane
  | .contrastsRole   => .dynamicPlane
  | .propagateRole   => .dynamicPlane
  | .invalidateRole  => .dynamicPlane

/-- 4-Gate Dynamic `:gerbil-parser` Grammar Quarantine configuration. -/
structure DynamicGrammarQuarantineInput where
  metaGrammarDeterministic : Bool
  contiguousLosslessBytes  : Bool
  bpeSeamMergeFree         : Bool
  ontologyRolesValid       : Bool
  deriving DecidableEq, Repr

def admitDynamicGrammar (g : DynamicGrammarQuarantineInput) : Bool :=
  g.metaGrammarDeterministic &&
  g.contiguousLosslessBytes &&
  g.bpeSeamMergeFree &&
  g.ontologyRolesValid

/-- Theorem 164a (Fail-Closed 4-Gate Dynamic Grammar Quarantine):
    A model-synthesized `:gerbil-parser` grammar is admitted if and only if all
    four static verification gates succeed (`0` runtime `eval`, `0` byte loss). -/
theorem theorem_164a_four_gate_grammar_quarantine_iff
    (g : DynamicGrammarQuarantineInput) :
    admitDynamicGrammar g = true ↔
      (g.metaGrammarDeterministic = true ∧
       g.contiguousLosslessBytes = true ∧
       g.bpeSeamMergeFree = true ∧
       g.ontologyRolesValid = true) := by
  unfold admitDynamicGrammar
  simp [Bool.and_eq_true, and_assoc]

/-- Gap-completion accounting: an interior AST span `[s, e)` with `0 <= s <= e <= N`
    plus its leading discourse prefix `[0, s)` and trailing discourse suffix `[e, N)`
    conserves 100% of UTF-8 byte mass `N` (`Theorem ICS-11a` completion). -/
def completedThreeSpanMass (s e totalBytes : Nat) : Nat :=
  s + (e - s) + (totalBytes - e)

theorem theorem_164a_gap_completion_byte_conservation
    (s e totalBytes : Nat) (h1 : s ≤ e) (h2 : e ≤ totalBytes) :
    completedThreeSpanMass s e totalBytes = totalBytes := by
  unfold completedThreeSpanMass
  omega

/-- Monotonic 8-Role Open-Ontology contract lookup (`overlay` extends `base`
    without mutating or erasing unoverridden base bindings). -/
def resolveExtendedRole
    (base overlay : Nat → Option OntologyAlgebraicRole) (labelId : Nat) :
    Option OntologyAlgebraicRole :=
  match overlay labelId with
  | some r => some r
  | none   => base labelId

/-- Theorem 164b (8-Role 3-Plane Open-Ontology Monotonicity & Bijective Equivariance):
    1. Any base binding unaffected by `overlay` is preserved identically.
    2. Relabeling domain identifiers by any bijection `pi` with inverse `piInv`
       preserves exact algebraic role and plane resolution (`0` domain-noun coupling). -/
theorem theorem_164b_ontology_extension_preserves_base
    (base overlay : Nat → Option OntologyAlgebraicRole) (labelId : Nat)
    (hNone : overlay labelId = none) :
    resolveExtendedRole base overlay labelId = base labelId := by
  unfold resolveExtendedRole
  simp [hNone]

theorem theorem_164b_ontology_bijective_equivariance
    (contract : Nat → OntologyAlgebraicRole)
    (pi piInv : Nat → Nat)
    (hLeftInv : ∀ x, piInv (pi x) = x)
    (x : Nat) :
    classifyRolePlane ((fun y => contract (piInv y)) (pi x)) =
      classifyRolePlane (contract x) := by
  simp [hLeftInv]

/-- Closed-world 3-valued verdict over complete AST container children
    (`Theorem 122` composed with `:gerbil-parser` AST completeness). -/
inductive AstPremiseVerdict where
  | supported
  | premiseRefuted
  | insufficientScope
  deriving DecidableEq, Repr

def evalAstContainerPremise
    (scopeObserved astChildrenComplete targetPresent : Bool) : AstPremiseVerdict :=
  if !scopeObserved || !astChildrenComplete then
    .insufficientScope
  else if targetPresent then
    .supported
  else
    .premiseRefuted

/-- Theorem 164c (Complete-AST Closed-World Refutation Zero-False-Refutation):
    `premiseRefuted` is emitted if and only if the container scope was observed,
    its AST child list was captured completely without truncation, and the
    queried control/option is genuinely absent. -/
theorem theorem_164c_complete_ast_closed_world_soundness
    (scopeObserved astChildrenComplete targetPresent : Bool) :
    evalAstContainerPremise scopeObserved astChildrenComplete targetPresent = .premiseRefuted ↔
      (scopeObserved = true ∧ astChildrenComplete = true ∧ targetPresent = false) := by
  cases scopeObserved <;> cases astChildrenComplete <;> cases targetPresent <;>
    simp [evalAstContainerPremise]

/-- Theorem 164d (Indivisible Atomic Verbatim Block Conservation — `ER = 100%`):
    When an atomic verbatim AST block of `k` lines has total token cost
    `blockBpe <= sectionBudget`, atomic AST packing retains all `k` lines intact
    (`retainedLines = k`), preventing first-newline clipping. -/
def atomicBlockRetainedLines (k blockBpe sectionBudget : Nat) : Nat :=
  if blockBpe ≤ sectionBudget then k else 0

theorem theorem_164d_atomic_verbatim_full_retention
    (k blockBpe sectionBudget : Nat)
    (hFit : blockBpe ≤ sectionBudget) :
    atomicBlockRetainedLines k blockBpe sectionBudget = k := by
  unfold atomicBlockRetainedLines
  simp [hFit]

/-- Theorem 164e (Hot `Micro-GraphAr` Zero-Cold-Byte Skip & Bounded Hydration):
    Every vertex outside the surviving `inCausalCut` predicate reads strictly `0`
    bytes from cold `KONTGAR1` verbatim storage, and any single surviving hydration
    clamped to `cap` never exceeds `cap`. -/
def selectiveColdBytesRead (inCausalCut : Bool) (coldPayloadBytes cap : Nat) : Nat :=
  if inCausalCut then Nat.min coldPayloadBytes cap else 0

theorem theorem_164e_pruned_vertex_zero_cold_bytes
    (coldPayloadBytes cap : Nat) :
    selectiveColdBytesRead false coldPayloadBytes cap = 0 ∧
    selectiveColdBytesRead true coldPayloadBytes cap ≤ cap := by
  unfold selectiveColdBytesRead
  simp [Nat.min_le_right]

end Reasoning.EfficiencyCeilingHalting.DynamicGrammarThreePlaneOntologySafety

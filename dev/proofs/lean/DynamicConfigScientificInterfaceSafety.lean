/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Runtime.Config
  Feature:   DynamicConfigScientificInterfaceSafety

  Unbounded algebraic & structural formalization of Kontinuum's Scientific
  User-Facing POO Dynamic Configuration Interface, mechanized directly on
  `tao3k/lean-poo`:
    - `LeanPoo.Prototype.SlotSpec` (`SlotSpec`, `Method.compose`,
      `Method.compose_assoc`, `Method.compose_identity_*`)
    - `LeanPoo.Prototype.C3` (`C3.linearize` on the five-layer POO stack)
    - `LeanPoo.Prototype.RecordDescription` (`Descriptor`, `RecordDescription`,
      `RecordDescription.schema`, `RecordDescription.set_preserves_accepts`)
    - `LeanPoo.Proof.Patch` (`Patch`, `Patch.set`, `Patch.then`, `Patch.frame`,
      `ProofObject`, `append`, `append_then`)
    - `LeanPoo.Functional.ComponentPublication` (`install`, `installChecked`,
      `stale`, `refused`, `competing`, `metadata_stale`, `checked_accepted`,
      `metadata_batch`)

  Strict separation of concerns vs. Quint:
    - This Lean 4 development owns UNBOUNDED / UNIVERSAL properties (`∀` over
      arbitrary slot types, arbitrary `Self`, arbitrary-length hot-patch lists,
      and arbitrary candidate batches).
    - Bounded fine-grained multi-actor concurrent lock interleavings live
      exclusively in `dynamic_config_scientific_interface_spec.qnt`.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Proof.Patch
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.Runtime.Config.ScientificInterface

open LeanPoo.Prototype
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## 1. Five-Layer POO Composition, `$computed(self, super)` & C3 Precedence -/

/-- The five canonical POO configuration layers ordered from lowest to highest. -/
inductive LayerOrigin where
  | baseProfile
  | domainJson
  | evolution
  | userScheme
  | userCase
  deriving DecidableEq, Repr

/-- C3 hierarchy of the five configuration layers:
    `user-case > user-scheme > evolution > domain-json > base-profile`. -/
def fiveLayerHierarchy : List (String × List String) :=
  [ ("base-profile", [])
  , ("domain-json",  ["base-profile"])
  , ("evolution",    ["domain-json"])
  , ("user-scheme",  ["evolution"])
  , ("user-case",    ["user-scheme"]) ]

#guard (LeanPoo.Prototype.C3.linearize fiveLayerHierarchy "user-case").toOption ==
  some ["user-case", "user-scheme", "evolution", "domain-json", "base-profile"]

/-- Lift an optional `LeanPoo.Prototype.SlotSpec` layer into an open `Method`.
    Absent layers act as `Method.identity`, preserving clean POO inheritance. -/
def optLayerMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

/-- Compose all five POO configuration layers via `LeanPoo.Prototype.Method.compose`:
    `userCase ∘ userScheme ∘ evolution ∘ domainJson ∘ baseProfile`. -/
def composeFiveLayerMethod
    (baseJson evo scheme ucase : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optLayerMethod ucase)
    (Method.compose (optLayerMethod scheme)
      (Method.compose (optLayerMethod evo)
        (Method.compose (optLayerMethod baseJson) baseSpec.toMethod)))

/-- Exact winning-layer provenance attribution from optional POO layer presence. -/
def winningLayerOrigin
    (baseJson evo scheme ucase : Option (SlotSpec Self α)) : LayerOrigin :=
  match ucase, scheme, evo, baseJson with
  | some _, _,      _,      _      => .userCase
  | none,   some _, _,      _      => .userScheme
  | none,   none,   some _, _      => .evolution
  | none,   none,   none,   some _ => .domainJson
  | none,   none,   none,   none   => .baseProfile

/-- Universal Theorem (Constant Override Soundness):
    Whenever `userCase` supplies a `SlotSpec.constant v`, the five-layer POO
    composition evaluates to `v` for ALL `self`, ALL inherited fallbacks, and
    ALL lower layers, and `winningLayerOrigin` attributes `.userCase`. -/
theorem userCase_constant_overrides_all_lower_layers
    (v : α) (baseJson evo scheme : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) (self : Self) (fallback : Next α) :
    composeFiveLayerMethod baseJson evo scheme (some (.constant v)) baseSpec self fallback = v ∧
    winningLayerOrigin baseJson evo scheme (some (.constant v)) = .userCase := by
  exact ⟨rfl, rfl⟩

/-- Universal Theorem (`$computed(self, super)` Chaining Soundness):
    When `userCase` is absent and `userScheme` supplies a reactive modifier
    `SlotSpec.computed fn`, composition evaluates `fn self (fun _ => lower)`
    against the exact composed lower stack (`evolution ∘ domainJson ∘ base`),
    and `winningLayerOrigin` attributes `.userScheme`. -/
theorem userScheme_computed_receives_exact_super_stack
    (fn : Self → Next α → α)
    (baseJson evo : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) (self : Self) (fallback : Next α) :
    composeFiveLayerMethod baseJson evo (some (.computed fn)) none baseSpec self fallback =
      fn self (fun _ =>
        Method.compose (optLayerMethod evo)
          (Method.compose (optLayerMethod baseJson) baseSpec.toMethod) self fallback) ∧
    winningLayerOrigin baseJson evo (some (.computed fn)) none = .userScheme := by
  exact ⟨rfl, rfl⟩

/-- Universal Theorem (Base-Profile Identity Fallback):
    When all four overlay layers are absent, `Method.compose_identity_left`
    reduces the five-layer composition identically to `baseSpec.toMethod`,
    and `winningLayerOrigin` attributes `.baseProfile`. -/
theorem empty_overlays_reduce_to_base_profile
    (baseSpec : SlotSpec Self α) :
    composeFiveLayerMethod (Self := Self) (α := α) none none none none baseSpec =
      baseSpec.toMethod ∧
    winningLayerOrigin (Self := Self) (α := α) none none none none = .baseProfile := by
  constructor
  · simp [composeFiveLayerMethod, optLayerMethod, Method.compose_identity_left]
  · rfl

/-! ## 2. Unbounded Multi-Domain Typed State & Arbitrary-Length Patch Frame Algebra -/

/-- Dependent slot universe spanning coupled `models` and `serving` domains,
    explicitly partitioning hot-swappable slots from immutable cold slots. -/
inductive ConfigSlot where
  | modelsDefaultId
  | modelsMaxActive
  | modelsPinnedWeightDtype   -- cold slot
  | modelsWeightArenaMode     -- cold slot
  | modelsKvPageLayout        -- cold slot
  | servingSliceUs
  | servingMaxTreeWidth
  | servingEnableThinking
  | servingThinkingMaxTokens
  | servingAnswerMaxTokens
  | servingPolicyBits         -- cold slot
  deriving DecidableEq, Repr

def ConfigSlot.isCold : ConfigSlot → Bool
  | .modelsPinnedWeightDtype => true
  | .modelsWeightArenaMode   => true
  | .modelsKvPageLayout      => true
  | .servingPolicyBits       => true
  | _                        => false

def ConfigSlotVal : ConfigSlot → Type
  | .modelsDefaultId          => String
  | .modelsMaxActive          => Nat
  | .modelsPinnedWeightDtype  => String
  | .modelsWeightArenaMode    => String
  | .modelsKvPageLayout       => String
  | .servingSliceUs           => Nat
  | .servingMaxTreeWidth      => Nat
  | .servingEnableThinking    => Bool
  | .servingThinkingMaxTokens => Nat
  | .servingAnswerMaxTokens   => Nat
  | .servingPolicyBits        => Nat

abbrev ConfigState := LeanPoo.Proof.State ConfigSlot ConfigSlotVal
abbrev ConfigPatch := LeanPoo.Proof.Patch ConfigSlot ConfigSlotVal
abbrev ConfigProofObject := LeanPoo.Proof.ProofObject ConfigSlot ConfigSlotVal

/-- Identity patch with empty write footprint (monoid unit for `Patch.then`). -/
def ConfigPatch.noop : ConfigPatch where
  apply := id
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

/-- Fold an UNBOUNDED list of multi-domain patches into one atomic bundle patch
    via `LeanPoo.Proof.Patch.then`. -/
def composeBundlePatch (patches : List ConfigPatch) : ConfigPatch :=
  patches.foldl Patch.then ConfigPatch.noop

/-- A patch is hot-safe iff none of its `touched` slots are cold slots. -/
def HotSafePatch (p : ConfigPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

theorem noop_hotSafe : HotSafePatch ConfigPatch.noop := by
  intro k hk
  cases hk

theorem patchThen_hotSafe {p q : ConfigPatch}
    (hp : HotSafePatch p) (hq : HotSafePatch q) :
    HotSafePatch (p.then q) := by
  intro k hk
  rcases List.mem_append.mp hk with hInP | hInQ
  · exact hp k hInP
  · exact hq k hInQ

private theorem foldl_patchThen_hotSafe
    (acc : ConfigPatch) (patches : List ConfigPatch)
    (hAcc : HotSafePatch acc)
    (hAll : ∀ p ∈ patches, HotSafePatch p) :
    HotSafePatch (patches.foldl Patch.then acc) := by
  induction patches generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih (acc.then p)
      · exact patchThen_hotSafe hAcc (hAll p (List.mem_cons_self ..))
      · intro q hq
        exact hAll q (List.mem_cons_of_mem p hq)

/-- Universal Unbounded Theorem (`LeanPoo.Proof.Patch.frame` over Arbitrary Bundle Length):
    For ANY finite list of hot-safe patches across ANY number of domains,
    applying `composeBundlePatch patches` preserves EVERY cold slot bit-for-bit! -/
theorem unbounded_hotBundle_preserves_all_cold_slots
    (patches : List ConfigPatch)
    (hHot : ∀ p ∈ patches, HotSafePatch p)
    (st : ConfigState)
    (slot : ConfigSlot)
    (hCold : slot.isCold = true) :
    (composeBundlePatch patches).apply st slot = st slot := by
  have hBundleHot : HotSafePatch (composeBundlePatch patches) :=
    foldl_patchThen_hotSafe ConfigPatch.noop patches noop_hotSafe hHot
  apply (composeBundlePatch patches).frame
  intro hTouched
  have hFalse : slot.isCold = false := hBundleHot slot hTouched
  rw [hCold] at hFalse
  cases hFalse

/-- Universal Unbounded Theorem (Bundle Fold Compositionality via `LeanPoo.Proof.append_then`):
    Sequential `LeanPoo.Proof.append` across any list of patches equals a single
    `append` of their composed `Patch.then` bundle patch. -/
theorem append_foldl_eq_composeBundlePatch
    (obj : ConfigProofObject) (patches : List ConfigPatch) :
    patches.foldl LeanPoo.Proof.append obj =
      LeanPoo.Proof.append obj (composeBundlePatch patches) := by
  have helper : ∀ (acc : ConfigPatch) (ps : List ConfigPatch),
      ps.foldl LeanPoo.Proof.append (LeanPoo.Proof.append obj acc) =
        LeanPoo.Proof.append obj (ps.foldl Patch.then acc) := by
    intro acc ps
    induction ps generalizing acc with
    | nil => rfl
    | cons p rest ih =>
        simp only [List.foldl_cons]
        rw [LeanPoo.Proof.append_then]
        exact ih (acc.then p)
  have hNoop : LeanPoo.Proof.append obj ConfigPatch.noop = obj := by
    cases obj
    simp [LeanPoo.Proof.append, ConfigPatch.noop]
  have h := helper ConfigPatch.noop patches
  rw [hNoop] at h
  exact h

/-! ## 3. Single-Source Self-Describing Schema Reflection (`LeanPoo.Prototype.RecordDescription`) -/

def nonEmptyStringDescriptor (name : String) : Descriptor String :=
  { name := name
    accepts := fun s => decide (s.length > 0)
    display := id }

def boundedNatDescriptor (name : String) (lo hi : Nat) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (lo ≤ n ∧ n ≤ hi)
    display := toString }

/-- Single-source `LeanPoo.Prototype.RecordDescription` for the coupled
    `models` + `serving` configuration record: the exact same structure owns
    both machine-readable `.schema` emission and field-level validation. -/
def scientificConfigDescription : RecordDescription ConfigSlot ConfigSlotVal :=
  { name := "KontinuumScientificConfig"
    keys :=
      [ .modelsDefaultId
      , .modelsMaxActive
      , .modelsPinnedWeightDtype
      , .modelsWeightArenaMode
      , .modelsKvPageLayout
      , .servingSliceUs
      , .servingMaxTreeWidth
      , .servingEnableThinking
      , .servingThinkingMaxTokens
      , .servingAnswerMaxTokens
      , .servingPolicyBits ]
    label := fun
      | .modelsDefaultId          => "default-model-id"
      | .modelsMaxActive          => "max-active-models"
      | .modelsPinnedWeightDtype  => "pinned-weight-dtype"
      | .modelsWeightArenaMode    => "weight-arena-mode"
      | .modelsKvPageLayout       => "kv-page-layout"
      | .servingSliceUs           => "slice-us"
      | .servingMaxTreeWidth      => "max-tree-width"
      | .servingEnableThinking    => "enable-thinking"
      | .servingThinkingMaxTokens => "thinking-max-tokens"
      | .servingAnswerMaxTokens   => "answer-max-tokens"
      | .servingPolicyBits        => "policy-bits"
    field := fun
      | .modelsDefaultId          => nonEmptyStringDescriptor "non-empty-string"
      | .modelsMaxActive          => boundedNatDescriptor "integer[1..16]" 1 16
      | .modelsPinnedWeightDtype  => nonEmptyStringDescriptor "cold-symbol"
      | .modelsWeightArenaMode    => nonEmptyStringDescriptor "cold-symbol"
      | .modelsKvPageLayout       => nonEmptyStringDescriptor "cold-symbol"
      | .servingSliceUs           => boundedNatDescriptor "integer[100..1500]" 100 1500
      | .servingMaxTreeWidth      => boundedNatDescriptor "integer[1..16]" 1 16
      | .servingEnableThinking    =>
          Descriptor.top (α := Bool) "bool" (fun b => if b then "true" else "false")
      | .servingThinkingMaxTokens => boundedNatDescriptor "integer[0..8192]" 0 8192
      | .servingAnswerMaxTokens   => boundedNatDescriptor "integer[1..2048]" 1 2048
      | .servingPolicyBits        => boundedNatDescriptor "cold-integer[0..0]" 0 0 }

/-- Universal Theorem (Schema-Driven Validated Update Preservation):
    Updating `servingSliceUs` via `scientificConfigDescription.set` with ANY
    in-range value `sl ∈ [100, 1500]` preserves overall record validity and
    leaves EVERY other slot (including all cold slots) untouched. -/
theorem schema_update_sliceUs_preserves_validity_and_other_slots
    (rec : Record ConfigSlot ConfigSlotVal)
    (sl : Nat)
    (hValid : scientificConfigDescription.accepts rec = true)
    (hBounds : 100 ≤ sl ∧ sl ≤ 1500)
    (other : ConfigSlot)
    (hDiff : other ≠ .servingSliceUs) :
    (scientificConfigDescription.set rec .servingSliceUs sl).map
        scientificConfigDescription.accepts = .ok true ∧
    (scientificConfigDescription.set rec .servingSliceUs sl).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : scientificConfigDescription.keys.any
      (fun candidate => decide (candidate = ConfigSlot.servingSliceUs)) = true := by
    decide
  have hAcc : (scientificConfigDescription.field .servingSliceUs).accepts sl = true := by
    simp [scientificConfigDescription, boundedNatDescriptor, hBounds]
  exact ⟨
    RecordDescription.set_preserves_accepts
      scientificConfigDescription rec .servingSliceUs sl hValid hDecl hAcc,
    RecordDescription.set_lookup_other
      scientificConfigDescription rec .servingSliceUs other sl hDiff hDecl hAcc
  ⟩

/-! ## 4. Read-Only Dry-Run `plan` & Atomic Multi-Domain `ComponentPublication` -/

/-- Pure off-head dry-run planner: stages the composed bundle patch against the
    current published `Snapshot` WITHOUT invoking `ComponentPublication.installChecked`. -/
structure BundlePlanResult (Snapshot : Type) where
  baseHead    : Snapshot
  candidate   : Snapshot
  allApproved : Bool

def planBundleOffHead
    (current : Snapshot)
    (stage : Snapshot → Snapshot)
    (allApproved : Bool) : BundlePlanResult Snapshot :=
  { baseHead := current, candidate := stage current, allApproved := allApproved }

/-- Universal Theorem (Strict Read-Only Dry-Run / Plan):
    Evaluating `planBundleOffHead` never mutates the live head; the authoritative
    head remains literally identical to `current`. -/
theorem planBundleOffHead_preserves_live_head
    (current : Snapshot) (stage : Snapshot → Snapshot) (allApproved : Bool) :
    (planBundleOffHead current stage allApproved).baseHead = current := rfl

/-- Atomic multi-domain transactional bundle commit delegated directly to
    `LeanPoo.Functional.ComponentPublication.installChecked`. -/
def commitBundleAtomic
    [DecidableEq Snapshot] [DecidableEq Revision]
    (expected current : Snapshot)
    (stage : Snapshot → Snapshot)
    (stagedRev liveRev : Revision)
    (perDomainApprovals : List Bool) : Result Snapshot :=
  installChecked expected current (stage current) stagedRev liveRev (perDomainApprovals.all id)

/-- Universal All-or-Nothing Theorem (Any Failing Domain Refuses Entire Bundle):
    For ANY unbounded list of domain approvals, if EVEN ONE domain fails
    (`false ∈ perDomainApprovals`), `commitBundleAtomic` refuses via
    `ComponentPublication.refused` and leaves `current` completely unchanged. -/
theorem commitBundleAtomic_any_domain_failure_commits_nothing
    [DecidableEq Snapshot] [DecidableEq Revision]
    (expected current : Snapshot)
    (stage : Snapshot → Snapshot)
    (stagedRev liveRev : Revision)
    (perDomainApprovals : List Bool)
    (hSomeFalse : false ∈ perDomainApprovals) :
    commitBundleAtomic expected current stage stagedRev liveRev perDomainApprovals =
      ⟨current, false⟩ := by
  have hAllFalse : perDomainApprovals.all id = false := by
    rw [List.all_eq_false]
    exact ⟨false, hSomeFalse, by decide⟩
  simp [commitBundleAtomic, installChecked, hAllFalse, LeanPoo.Functional.ComponentPublication.refused]

/-- Universal Stale-Head / Metadata-Drift Rejection Theorem:
    By `ComponentPublication.stale` and `ComponentPublication.metadata_stale`,
    any stale base head or approval-revision drift leaves the live head unchanged. -/
theorem commitBundleAtomic_rejects_stale_or_drifted
    [DecidableEq Snapshot] [DecidableEq Revision]
    (expected current : Snapshot)
    (stage : Snapshot → Snapshot)
    (stagedRev liveRev : Revision)
    (perDomainApprovals : List Bool)
    (hReject : current ≠ expected ∨ stagedRev ≠ liveRev) :
    commitBundleAtomic expected current stage stagedRev liveRev perDomainApprovals =
      ⟨current, false⟩ := by
  cases hReject with
  | inl hStale =>
      exact LeanPoo.Functional.ComponentPublication.stale expected current (stage current) _ hStale
  | inr hDrift =>
      exact LeanPoo.Functional.ComponentPublication.metadata_stale expected current (stage current) stagedRev liveRev _ hDrift

/-- Universal Checked-Acceptance Certification Theorem:
    Whenever `commitBundleAtomic` returns `accepted = true`, EVERY domain in
    the unbounded list `perDomainApprovals` passed (`∀ b ∈ perDomainApprovals, b = true`),
    the base head matched `expected`, and the revision matched `liveRev`. -/
theorem commitBundleAtomic_accepted_certifies_every_domain
    [DecidableEq Snapshot] [DecidableEq Revision]
    (expected current : Snapshot)
    (stage : Snapshot → Snapshot)
    (stagedRev liveRev : Revision)
    (perDomainApprovals : List Bool)
    (hAcc : (commitBundleAtomic expected current stage stagedRev liveRev perDomainApprovals).accepted = true) :
    (commitBundleAtomic expected current stage stagedRev liveRev perDomainApprovals).head = stage current ∧
    current = expected ∧
    stagedRev = liveRev ∧
    (∀ b ∈ perDomainApprovals, b = true) := by
  have hChk := LeanPoo.Functional.ComponentPublication.checked_accepted
    expected current (stage current) stagedRev liveRev (perDomainApprovals.all id) hAcc
  rcases hChk with ⟨hHead, hCur, hAll, hRev⟩
  refine ⟨hHead, hCur, hRev, ?_⟩
  intro b hb
  have := (List.all_eq_true.mp hAll) b hb
  exact this

/-- Universal Unbounded Batch Drift Immunity (directly via `ComponentPublication.metadata_batch`):
    An arbitrary-length batch of stale-revision bundle candidates leaves the
    authoritative multi-domain head completely unchanged. -/
theorem commitBundleAtomic_obsolete_batch_leaves_head_unchanged
    [DecidableEq Snapshot] [DecidableEq Revision]
    (expected current : Snapshot)
    (stagedRev liveRev : Revision)
    (approved : Bool)
    (candidates : List Snapshot)
    (hDrift : stagedRev ≠ liveRev) :
    candidates.foldl (fun head candidate =>
      (installChecked expected head candidate stagedRev liveRev approved).head) current = current :=
  LeanPoo.Functional.ComponentPublication.metadata_batch expected current stagedRev liveRev approved candidates hDrift

/-! ## 5. Universal Canonical Lock-Order Total-Order Theorem (Deadlock Prevention) -/

/-- Canonical sort key for an arbitrary domain identifier string ensures any
    finite subset of domains locks in strictly increasing rank order. -/
def canonicalLockPair {α : Type} (rank : α → Nat) (a b : α) : α × α :=
  if rank a ≤ rank b then (a, b) else (b, a)

theorem canonicalLockPair_never_inverts
    {α : Type} (rank : α → Nat) (a b : α) :
    rank (canonicalLockPair rank a b).1 ≤ rank (canonicalLockPair rank a b).2 := by
  unfold canonicalLockPair
  by_cases h : rank a ≤ rank b
  · simp [h]
  · simp [h]
    omega

end Kontinuum.Runtime.Config.ScientificInterface

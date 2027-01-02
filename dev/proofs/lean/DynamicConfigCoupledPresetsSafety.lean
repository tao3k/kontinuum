/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Runtime.Config
  Feature:   DynamicConfigCoupledPresetsSafety

  Unbounded algebraic & dependency-invalidation formalization for Kontinuum's
  Composable POO Workload Presets, Cross-Domain Coupled Obligations (`models x
  serving x headroom x concurrency`), and Content-Addressed Optimistic CAS
  (`expected_digest`), mechanized deeply on `tao3k/lean-poo`:
    - `LeanPoo.Prototype.SlotSpec` & `LeanPoo.Prototype.C3` (composable POO
      workload preset inheritance & `$computed` derivation)
    - `LeanPoo.Proof.Types`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Invalidation`
      (`Obligation`, `ProofObject`, `Certificate`, `changedDependencies`,
      `pending`, `closePending`, `Patch.frame`)
    - `LeanPoo.Functional.ComponentPublication` (`installChecked`, `refused`,
      `metadata_stale`, `checked_accepted`, `metadata_batch`)

  Strict separation of concerns vs. Quint:
    - This Lean 4 proof owns UNBOUNDED / UNIVERSAL properties (arbitrary preset
      overrides, arbitrary unbounded hot-patch lists, selective obligation
      invalidation via `closePending`, and universal optimistic digest CAS over
      arbitrary batches).
    - Bounded fine-grained multi-actor TOCTOU interleavings and CAS retry races
      live exclusively in `dynamic_config_coupled_presets_spec.qnt`.

  Zero `sorry`, zero custom axioms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.Runtime.Config.CoupledPresets

open LeanPoo.Prototype
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## 1. Composable POO Workload Preset Inheritance (`SlotSpec` + `C3`) -/

/-- Built-in POO workload preset hierarchy extensible by user overlays. -/
def presetHierarchy : List (String × List String) :=
  [ ("workload-preset-base",    [])
  , ("interactive-low-latency", ["workload-preset-base"])
  , ("deep-reasoning-verified", ["workload-preset-base"])
  , ("dense-high-throughput",   ["workload-preset-base"])
  , ("host-symbiotic-quiet",    ["workload-preset-base"])
  , ("user-custom-preset",      ["interactive-low-latency", "host-symbiotic-quiet"]) ]

#guard (LeanPoo.Prototype.C3.linearize presetHierarchy "user-custom-preset").toOption ==
  some ["user-custom-preset", "interactive-low-latency", "host-symbiotic-quiet", "workload-preset-base"]

/-- Lift an optional preset override slot into an open `LeanPoo.Prototype.Method`. -/
def presetOverrideMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

/-- Universal Theorem (Composable Preset Extension):
    Extending a base preset with a user `$computed` modifier passes the base
    preset's exact evaluated result as `super`, while leaving an absent override
    identically equal to the base preset via `Method.compose_identity_left`. -/
theorem preset_extension_computed_and_identity
    (basePreset : SlotSpec Self α)
    (modifier : Self → Next α → α)
    (self : Self) (fallback : Next α) :
    Method.compose (presetOverrideMethod (some (.computed modifier))) basePreset.toMethod self fallback =
      modifier self (fun _ => basePreset.toMethod self fallback) ∧
    Method.compose (presetOverrideMethod (Self := Self) (α := α) none) basePreset.toMethod =
      basePreset.toMethod := by
  exact ⟨rfl, Method.compose_identity_left basePreset.toMethod⟩

/-! ## 2. Cross-Domain Coupled State & `LeanPoo.Proof.Obligation` Suite -/

/-- Unified slot key spanning `models`, `serving`, `headroom`, and `concurrency`. -/
inductive CoupledSlot where
  | modelsActiveCount
  | modelsMinLayers
  | modelsHasDense
  | modelsPinnedWeightDtype   -- cold
  | servingSliceUs
  | servingMaxTreeWidth
  | servingEnableThinking
  | servingThinkingMaxTokens
  | servingAnswerMaxTokens
  | servingPolicyBits         -- cold
  | headroomRollingColdLayers -- cold
  | concurrencyPoolWorkers    -- cold
  | concurrencyKvSliceSlabs
  deriving DecidableEq, Repr

def CoupledSlot.isCold : CoupledSlot → Bool
  | .modelsPinnedWeightDtype   => true
  | .servingPolicyBits         => true
  | .headroomRollingColdLayers => true
  | .concurrencyPoolWorkers    => true
  | _                          => false

@[reducible] def CoupledVal : CoupledSlot → Type
  | .modelsActiveCount         => Nat
  | .modelsMinLayers           => Nat
  | .modelsHasDense            => Bool
  | .modelsPinnedWeightDtype   => String
  | .servingSliceUs            => Nat
  | .servingMaxTreeWidth       => Nat
  | .servingEnableThinking     => Bool
  | .servingThinkingMaxTokens  => Nat
  | .servingAnswerMaxTokens    => Nat
  | .servingPolicyBits         => Nat
  | .headroomRollingColdLayers => Nat
  | .concurrencyPoolWorkers    => Nat
  | .concurrencyKvSliceSlabs   => Nat

abbrev CoupledState := LeanPoo.Proof.State CoupledSlot CoupledVal
abbrev CoupledPatch := LeanPoo.Proof.Patch CoupledSlot CoupledVal
abbrev CoupledProofObject := LeanPoo.Proof.ProofObject CoupledSlot CoupledVal

/-- Obligation A (`models x headroom`): rolling cold layers must stay strictly
    below the minimum layer count of all active models. -/
def oblHeadroomWithinModelLayers : Obligation CoupledSlot CoupledVal where
  dependencies := [.modelsMinLayers, .headroomRollingColdLayers]
  holds := fun st => st .headroomRollingColdLayers < st .modelsMinLayers
  stable := by
    intro before after hAgree hHolds
    have hL : before .modelsMinLayers = after .modelsMinLayers :=
      hAgree .modelsMinLayers (by simp)
    have hR : before .headroomRollingColdLayers = after .headroomRollingColdLayers :=
      hAgree .headroomRollingColdLayers (by simp)
    rw [← hL, ← hR]
    exact hHolds

/-- Obligation B (`models x serving`): when any Dense model is active, the
    VSync slice x tree-width compute envelope stays within the bounded budget. -/
def oblDenseModelVsyncBudget : Obligation CoupledSlot CoupledVal where
  dependencies := [.modelsHasDense, .servingSliceUs, .servingMaxTreeWidth]
  holds := fun st =>
    st .modelsHasDense = true → st .servingSliceUs * st .servingMaxTreeWidth ≤ 12000
  stable := by
    intro before after hAgree hHolds hDense
    have hD : before .modelsHasDense = after .modelsHasDense :=
      hAgree .modelsHasDense (by simp)
    have hS : before .servingSliceUs = after .servingSliceUs :=
      hAgree .servingSliceUs (by simp)
    have hW : before .servingMaxTreeWidth = after .servingMaxTreeWidth :=
      hAgree .servingMaxTreeWidth (by simp)
    rw [← hS, ← hW]
    exact hHolds (by rw [hD]; exact hDense)

/-- Obligation C (`serving`): when thinking is enabled, thinking token budget
    must be at least as large as the answer token budget. -/
def oblThinkingBudgetEnvelope : Obligation CoupledSlot CoupledVal where
  dependencies := [.servingEnableThinking, .servingThinkingMaxTokens, .servingAnswerMaxTokens]
  holds := fun st =>
    st .servingEnableThinking = true → st .servingThinkingMaxTokens ≥ st .servingAnswerMaxTokens
  stable := by
    intro before after hAgree hHolds hEn
    have hE : before .servingEnableThinking = after .servingEnableThinking :=
      hAgree .servingEnableThinking (by simp)
    have hT : before .servingThinkingMaxTokens = after .servingThinkingMaxTokens :=
      hAgree .servingThinkingMaxTokens (by simp)
    have hA : before .servingAnswerMaxTokens = after .servingAnswerMaxTokens :=
      hAgree .servingAnswerMaxTokens (by simp)
    rw [← hT, ← hA]
    exact hHolds (by rw [hE]; exact hEn)

/-- Obligation D (`models x concurrency`): at least one worker lane exists, and
    multi-model catalogs reserve sufficient KV slice slabs per active model. -/
def oblConcurrencyMatchesCatalog : Obligation CoupledSlot CoupledVal where
  dependencies := [.modelsActiveCount, .concurrencyPoolWorkers, .concurrencyKvSliceSlabs]
  holds := fun st =>
    st .concurrencyPoolWorkers ≥ 1 ∧
      (st .modelsActiveCount > 1 → st .concurrencyKvSliceSlabs ≥ st .modelsActiveCount * 32)
  stable := by
    intro before after hAgree hHolds
    have hC : before .modelsActiveCount = after .modelsActiveCount :=
      hAgree .modelsActiveCount (by simp)
    have hW : before .concurrencyPoolWorkers = after .concurrencyPoolWorkers :=
      hAgree .concurrencyPoolWorkers (by simp)
    have hK : before .concurrencyKvSliceSlabs = after .concurrencyKvSliceSlabs :=
      hAgree .concurrencyKvSliceSlabs (by simp)
    rw [← hC, ← hW, ← hK]
    exact hHolds

def canonicalCoupledObligations : List (Obligation CoupledSlot CoupledVal) :=
  [ oblHeadroomWithinModelLayers
  , oblDenseModelVsyncBudget
  , oblThinkingBudgetEnvelope
  , oblConcurrencyMatchesCatalog ]

/-! ## 3. Selective Dependency Invalidation via `LeanPoo.Proof.Invalidation.closePending` -/

/-- Hot patch adjusting only `servingSliceUs` with no newly added obligations. -/
def servingSliceHotPatch (newSliceUs : Nat) : CoupledPatch :=
  Patch.set (Key := CoupledSlot) (Value := CoupledVal) .servingSliceUs newSliceUs

/-- Universal Selective-Invalidation Theorem (`LeanPoo.Proof.Invalidation.closePending`):
    Starting from ANY certified multi-domain `ProofObject` owning all four
    cross-domain obligations, applying `servingSliceHotPatch newSliceUs`
    invalidates ONLY `oblDenseModelVsyncBudget`. Discharging that single
    obligation universally re-certifies the ENTIRE global `Certificate`! -/
theorem servingSliceHotPatch_selective_recertification
    (st : CoupledState)
    (newSliceUs : Nat)
    (hCert : Certificate ⟨st, canonicalCoupledObligations⟩)
    (hDenseOk : st .modelsHasDense = true → newSliceUs * st .servingMaxTreeWidth ≤ 12000) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalCoupledObligations⟩ (servingSliceHotPatch newSliceUs)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalCoupledObligations⟩ (servingSliceHotPatch newSliceUs) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalCoupledObligations.filter (fun o =>
      !(changedDependencies o (servingSliceHotPatch newSliceUs)).isEmpty) := by
    simpa [pending, servingSliceHotPatch, Patch.set] using hPending
  have hOnly : obl = oblDenseModelVsyncBudget := by
    simp [canonicalCoupledObligations, changedDependencies, servingSliceHotPatch, Patch.set,
          oblHeadroomWithinModelLayers, oblDenseModelVsyncBudget,
          oblThinkingBudgetEnvelope, oblConcurrencyMatchesCatalog] at hElem
    exact hElem
  subst hOnly
  intro hDenseAfter
  have hD : (servingSliceHotPatch newSliceUs).apply st .modelsHasDense = st .modelsHasDense := by
    apply (servingSliceHotPatch newSliceUs).frame
    simp [servingSliceHotPatch, Patch.set]
  have hW : (servingSliceHotPatch newSliceUs).apply st .servingMaxTreeWidth = st .servingMaxTreeWidth := by
    apply (servingSliceHotPatch newSliceUs).frame
    simp [servingSliceHotPatch, Patch.set]
  have hS : (servingSliceHotPatch newSliceUs).apply st .servingSliceUs = newSliceUs := by
    simp [servingSliceHotPatch, Patch.set]
  change (servingSliceHotPatch newSliceUs).apply st .modelsHasDense = true at hDenseAfter
  rw [hD] at hDenseAfter
  change (servingSliceHotPatch newSliceUs).apply st .servingSliceUs *
      (servingSliceHotPatch newSliceUs).apply st .servingMaxTreeWidth ≤ 12000
  rw [hS, hW]
  exact hDenseOk hDenseAfter

/-! ## 4. Unbounded Hot Preset Patch Frame Invariance (`LeanPoo.Proof.Patch.frame`) -/

def CoupledPatch.noop : CoupledPatch where
  apply := id
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldPresetPatches (patches : List CoupledPatch) : CoupledPatch :=
  patches.foldl Patch.then CoupledPatch.noop

def HotPresetPatch (p : CoupledPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldl_hotPresetPatch
    (acc : CoupledPatch) (ps : List CoupledPatch)
    (hAcc : HotPresetPatch acc)
    (hAll : ∀ p ∈ ps, HotPresetPatch p) :
    HotPresetPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih (acc.then p)
      · intro k hk
        rcases List.mem_append.mp hk with hInA | hInP
        · exact hAcc k hInA
        · exact hAll p (List.mem_cons_self ..) k hInP
      · intro q hq
        exact hAll q (List.mem_cons_of_mem p hq)

/-- Universal Unbounded Cold-Slot Preservation across Arbitrary Preset Projections:
    Any finite sequence of hot preset patches preserves every cold slot across
    all four domains bit-for-bit via `LeanPoo.Proof.Patch.frame`. -/
theorem unbounded_presetPatches_preserve_all_cold_slots
    (patches : List CoupledPatch)
    (hHot : ∀ p ∈ patches, HotPresetPatch p)
    (st : CoupledState)
    (slot : CoupledSlot)
    (hCold : slot.isCold = true) :
    (foldPresetPatches patches).apply st slot = st slot := by
  have hAllHot : HotPresetPatch (foldPresetPatches patches) :=
    foldl_hotPresetPatch CoupledPatch.noop patches (fun _ hk => nomatch hk) hHot
  apply (foldPresetPatches patches).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

/-! ## 5. Content-Addressed Optimistic CAS (`expected_digest`) via `ComponentPublication` -/

/-- Atomic preset/bundle publication gated by BOTH expected content-addressed
    digest (`expectedDigest = liveDigest`) AND full cross-domain obligation
    certification (`obligationsCertified = true`). -/
def commitWithDigestCas
    [DecidableEq Snapshot] [DecidableEq Digest]
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest)
    (obligationsCertified : Bool) : Result Snapshot :=
  installChecked expectedHead currentHead candidateHead expectedDigest liveDigest obligationsCertified

/-- Universal Stale-Digest Rejection Theorem (`ComponentPublication.metadata_stale`):
    Whenever a concurrent actor drifted `liveDigest` away from `expectedDigest`,
    the stale preset/bundle commit is rejected with ZERO mutation. -/
theorem commitWithDigestCas_staleDigest_commits_nothing
    [DecidableEq Snapshot] [DecidableEq Digest]
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest)
    (obligationsCertified : Bool)
    (hDrift : expectedDigest ≠ liveDigest) :
    commitWithDigestCas expectedHead currentHead candidateHead expectedDigest liveDigest obligationsCertified =
      ⟨currentHead, false⟩ :=
  LeanPoo.Functional.ComponentPublication.metadata_stale
    expectedHead currentHead candidateHead expectedDigest liveDigest obligationsCertified hDrift

/-- Universal Uncertified Cross-Domain Rejection Theorem (`ComponentPublication.refused`):
    If any cross-domain obligation fails (`obligationsCertified = false`),
    nothing commits even when the digest matches. -/
theorem commitWithDigestCas_uncertified_commits_nothing
    [DecidableEq Snapshot] [DecidableEq Digest]
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest) :
    commitWithDigestCas expectedHead currentHead candidateHead expectedDigest liveDigest false =
      ⟨currentHead, false⟩ := by
  simp [commitWithDigestCas, installChecked, LeanPoo.Functional.ComponentPublication.refused]

/-- Universal Acceptance Certification Theorem (`ComponentPublication.checked_accepted`):
    An accepted preset/bundle commit certifies exact head equality, exact
    content-addressed digest match, AND all cross-domain obligations. -/
theorem commitWithDigestCas_accepted_certifies_digest_and_obligations
    [DecidableEq Snapshot] [DecidableEq Digest]
    (expectedHead currentHead candidateHead : Snapshot)
    (expectedDigest liveDigest : Digest)
    (obligationsCertified : Bool)
    (hAcc : (commitWithDigestCas expectedHead currentHead candidateHead
              expectedDigest liveDigest obligationsCertified).accepted = true) :
    (commitWithDigestCas expectedHead currentHead candidateHead
      expectedDigest liveDigest obligationsCertified).head = candidateHead ∧
    currentHead = expectedHead ∧
    obligationsCertified = true ∧
    expectedDigest = liveDigest :=
  LeanPoo.Functional.ComponentPublication.checked_accepted
    expectedHead currentHead candidateHead expectedDigest liveDigest obligationsCertified hAcc

/-- Universal Unbounded Obsolete-Digest Batch Immunity (`ComponentPublication.metadata_batch`):
    Any unbounded stream of stale-digest preset/bundle requests leaves the
    authoritative multi-domain snapshot completely unchanged. -/
theorem commitWithDigestCas_obsolete_batch_immunity
    [DecidableEq Snapshot] [DecidableEq Digest]
    (expectedHead currentHead : Snapshot)
    (staleDigest liveDigest : Digest)
    (obligationsCertified : Bool)
    (candidates : List Snapshot)
    (hDrift : staleDigest ≠ liveDigest) :
    candidates.foldl (fun head candidate =>
      (commitWithDigestCas expectedHead head candidate staleDigest liveDigest obligationsCertified).head)
      currentHead = currentHead :=
  LeanPoo.Functional.ComponentPublication.metadata_batch
    expectedHead currentHead staleDigest liveDigest obligationsCertified candidates hDrift

/-! ## Code-Bound LeanPoo Contract for `profiles/config/grammar-catalog.ss` -/

def grammarCatalogAdmissible (lrStates prods compileMs minSeen stepUs : Nat)
    (safeIds defInActive uniqueIds reqSc reqBpe pin noIpc : Bool) : Bool :=
  decide (16 ≤ lrStates ∧ lrStates ≤ 4096) &&
  decide (8 ≤ prods ∧ prods ≤ 2048) &&
  decide (1 ≤ compileMs ∧ compileMs ≤ 50) &&
  decide (2 ≤ minSeen ∧ minSeen ≤ 64) &&
  decide (1 ≤ stepUs ∧ stepUs ≤ 50) &&
  safeIds && defInActive && uniqueIds &&
  reqSc && reqBpe && pin && noIpc

theorem grammarCatalogBoundsAndFirewallFailClosed :
    grammarCatalogAdmissible 16 8 1 2 1 true true true true true true true = true ∧
    grammarCatalogAdmissible 4096 2048 50 64 50 true true true true true true true = true ∧
    grammarCatalogAdmissible 15 8 1 2 1 true true true true true true true = false ∧
    grammarCatalogAdmissible 4097 1024 50 2 50 true true true true true true true = false ∧
    grammarCatalogAdmissible 4096 7 50 2 50 true true true true true true true = false ∧
    grammarCatalogAdmissible 4096 2049 50 2 50 true true true true true true true = false ∧
    grammarCatalogAdmissible 4096 1024 50 2 50 false true true true true true true = false ∧
    grammarCatalogAdmissible 4096 1024 50 2 50 true true true false true true true = false ∧
    grammarCatalogAdmissible 4096 1024 50 2 50 true true true true true true false = false := by
  decide

private def buggyGrammarCatalogStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (4096, 1024, false) => [("applyValidCatalog", (512, 256, false))]
  | (512, 256, false) => [("buggy_admit_traversal_profile_id_or_unverified_r1_firewall", (8192, 4096, true))]
  | _ => []

private def buggyGrammarCatalogSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (4096, 1024, false))
    [(4096, 1024, false), (512, 256, false), (8192, 4096, true)]
    buggyGrammarCatalogStep

theorem backwardSearchRefutesGrammarCatalogBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyGrammarCatalogSys [(8192, 4096, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (4096, 1024, false)
          , steps := [("applyValidCatalog", (512, 256, false)),
                      ("buggy_admit_traversal_profile_id_or_unverified_r1_firewall", (8192, 4096, true))] },
          by native_decide, rfl⟩

private def fixedGrammarCatalogStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (4096, 1024, false) => [("applyValidCatalog", (512, 256, false))]
  | (512, 256, false) => [("rejectUnsafeCatalog", (512, 256, false))]
  | _ => []

private def fixedGrammarCatalogSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (4096, 1024, false))
    [(4096, 1024, false), (512, 256, false), (8192, 4096, true)]
    fixedGrammarCatalogStep

theorem backwardSearchFixedGrammarCatalogExhausts :
    (LeanPoo.Verification.backwardSearch fixedGrammarCatalogSys [(8192, 4096, true)] 6 32).isRefuted = false :=
  rfl

private def exportedGrammarCatalogAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyGrammarCatalogSys [(8192, 4096, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("maxLrStates", Lean.Json.num s.1),
           ("maxProductions", Lean.Json.num s.2.1),
           ("unsafeCatalog", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedGrammarCatalogAttackJson).isOk == true
#guard (exportedGrammarCatalogAttackJson.splitOn "buggy_admit_traversal_profile_id_or_unverified_r1_firewall").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  grammarCatalogConfigDomainSafetyEntry
  proves: [grammarCatalogBoundsAndFirewallFailClosed,
           backwardSearchRefutesGrammarCatalogBypass,
           backwardSearchFixedGrammarCatalogExhausts]

end Kontinuum.Runtime.Config.CoupledPresets

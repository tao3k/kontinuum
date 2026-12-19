/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.FormalEvidence.SuiteJsonProtoContract
  Feature:   SuiteJsonProtoContract

  Kernel-verified `LeanPoo.Functional.ObjectContract.Contract` enforcing
  `JsonProto` mixin discipline across all conformance suite manifests under
  `t/conformance/suites/*.json` (mirroring the 10 blocking `RefinementPremises`
  rules in `t/conformance/premises/kontinuum-refinement-premises.json`).

  Prevents agents from emitting flat, non-mixin boilerplate suites containing
  raw `conformanceCmd`, `conformanceArgs`, `traceMaxSamples`, `traceMaxSteps`,
  inline attack `cmd`/`args`/`--replay-attack`, or raw `domains`/`domains+`.
-/

import LeanPoo.Functional.ObjectContract
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.SuiteJsonProtoContract

open LeanPoo.Functional.ObjectContract

inductive SuiteSlotVal where
  | str (s : String)
  | list (xs : List String)
  | flag (b : Bool)
  deriving DecidableEq, Repr

structure SuiteManifestView where
  isObject : Bool
  extendsList : List String
  declaredKeys : List String
  hasInlineAttackCmdOrArgs : Bool
  deriving DecidableEq, Repr

def canonicalSuiteKeys : List String :=
  ["name", "extends", "main", "sources"]

def suiteLookup (s : SuiteManifestView) (k : String) : Option SuiteSlotVal :=
  if k ∈ s.declaredKeys then
    if k == "extends" then some (.list s.extendsList)
    else some (.flag true)
  else none

def suiteObjectView : View SuiteManifestView String SuiteSlotVal where
  isObject := SuiteManifestView.isObject
  prototype := fun s => !s.extendsList.isEmpty
  names := SuiteManifestView.declaredKeys
  lookup := suiteLookup

def suiteJsonProtoContract : Contract SuiteManifestView String SuiteSlotVal String where
  view := suiteObjectView
  fields :=
    [ { name := "name", check := fun _ _ => [] }
    , { name := "extends", check := fun v path =>
          match v with
          | .list [] => [.rejected path "extends-must-be-nonempty-mixin-chain"]
          | .list _ => []
          | _ => [.rejected path "extends-must-be-list"] }
    , { name := "main", check := fun _ _ => [] }
    , { name := "sources", check := fun _ _ => [] }
    ]
  strict := true
  constraints :=
    [ fun s path =>
        if s.hasInlineAttackCmdOrArgs then
          [.rejected path "inline-attack-cmd-or-args-forbidden-use-itf-attack-replay"]
        else [] ]
  obligations := fun _ _ => []
  validInventory := Or.inl rfl

/-- Theorem SJPC-1: Any suite missing `extends` (non-mixin flat JSON) is rejected
at prototype check BEFORE any field inspection. -/
theorem missing_extends_rejected_by_contract (keys : List String) (inl : Bool) :
    diagnose suiteJsonProtoContract
      { isObject := true, extendsList := [], declaredKeys := keys, hasInlineAttackCmdOrArgs := inl } [] =
      [.prototypeMismatch []] := by
  simp [diagnose, suiteJsonProtoContract, suiteObjectView]

/-- Theorem SJPC-2: Any suite containing flat boilerplate keys (such as `conformanceCmd`,
`conformanceArgs`, `domains+`, or `traceMaxSamples`) is strictly rejected by `strict := true`
inventory checking (`unknownField`). -/
theorem flat_boilerplate_key_rejected_by_contract
    (badKey : String)
    (hBad : badKey ∉ canonicalSuiteKeys) :
    diagnose suiteJsonProtoContract
      { isObject := true
      , extendsList := ["quint-itf-conformance", "dom-opt", "dom-alg", "goals-300-30", "itf-attack-replay"]
      , declaredKeys := ["name", "extends", "main", "sources", badKey]
      , hasInlineAttackCmdOrArgs := false } [] ≠ [] := by
  intro hNil
  have hAll := (diagnose_nil_iff suiteJsonProtoContract _ []).mp hNil
  have hExt : extras suiteJsonProtoContract
      { isObject := true
      , extendsList := ["quint-itf-conformance", "dom-opt", "dom-alg", "goals-300-30", "itf-attack-replay"]
      , declaredKeys := ["name", "extends", "main", "sources", badKey]
      , hasInlineAttackCmdOrArgs := false } [] = [] := hAll.2.2.1
  have hIn := (extras_nil_iff suiteJsonProtoContract _ [] rfl).mp hExt badKey (by simp [suiteJsonProtoContract, suiteObjectView])
  simp [suiteJsonProtoContract, canonicalSuiteKeys] at hIn hBad
  rcases hIn with rfl | rfl | rfl | rfl
  · exact hBad.1 rfl
  · exact hBad.2.1 rfl
  · exact hBad.2.2.1 rfl
  · exact hBad.2.2.2 rfl

/-- Theorem SJPC-3: Any suite inlining per-attack `cmd`/`args`/`--replay-attack` instead of
inheriting `itf-attack-replay` `$each` is strictly rejected by whole-value constraints. -/
theorem inline_attack_cmd_rejected_by_contract :
    diagnose suiteJsonProtoContract
      { isObject := true
      , extendsList := ["quint-itf-conformance", "itf-attack-replay"]
      , declaredKeys := ["name", "extends", "main", "sources"]
      , hasInlineAttackCmdOrArgs := true } [] =
      [.rejected [] "inline-attack-cmd-or-args-forbidden-use-itf-attack-replay"] := by
  decide

/-- Theorem SJPC-4: A canonical `JsonProto` mixin suite (`extends` non-empty, zero flat
boilerplate keys, zero inline attack `cmd`/`args`) passes `diagnose` with zero issues. -/
theorem canonical_mixin_suite_admitted_by_contract :
    diagnose suiteJsonProtoContract
      { isObject := true
      , extendsList := ["quint-itf-conformance", "dom-opt", "dom-alg", "goals-300-30", "itf-attack-replay"]
      , declaredKeys := ["name", "extends", "main", "sources"]
      , hasInlineAttackCmdOrArgs := false } [] = [] := by
  decide

/-- `models/gemma/types.ss` contract predicate: exact global+sliding layer conservation,
    mandatory Gemma `tieLmHead ∧ spmClean`, and GDN head divisibility (`gdnNv % gdnNk = 0`). -/
def gemmaTypesAndProfileAdmissible
    (nLayers globalEvery globalLayers slidingLayers gdnNk gdnNv : Nat)
    (tieLmHead spmClean : Bool) : Bool :=
  (nLayers > 0) && (globalEvery > 0) && (globalEvery ≤ nLayers) &&
  (globalLayers == nLayers / globalEvery) &&
  (globalLayers + slidingLayers == nLayers) &&
  tieLmHead && spmClean &&
  (gdnNk > 0) && (gdnNv > 0) && (gdnNv % gdnNk == 0)

theorem gemmaTypesAndProfileFailClosed
    (nLayers globalEvery globalLayers slidingLayers gdnNk gdnNv : Nat)
    (tieLmHead spmClean : Bool)
    (h : gemmaTypesAndProfileAdmissible nLayers globalEvery globalLayers slidingLayers gdnNk gdnNv tieLmHead spmClean = true) :
    globalLayers + slidingLayers = nLayers ∧ tieLmHead = true ∧ spmClean = true ∧ gdnNv % gdnNk = 0 := by
  simp only [gemmaTypesAndProfileAdmissible, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  exact ⟨h.1.1.1.1.1.2, h.1.1.1.1.2, h.1.1.1.2, h.2⟩

private def buggyGemmaTypesStep :
    (Bool × Bool × Nat) → List (String × (Bool × Bool × Nat))
  | (true, true, 32) => [("buggy_bad_gemma_flags_and_gdn", (false, false, 25))]
  | _ => []

private def buggyGemmaTypesSys :
    LeanPoo.Verification.BackwardSystem (Bool × Bool × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (true, true, 32))
    [(true, true, 32), (false, false, 25)]
    buggyGemmaTypesStep

theorem backwardSearchRefutesGemmaTypesBypass :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyGemmaTypesSys [(false, false, 25)] 4 16 = .refuted t ∧
      t.finalState = (false, false, 25) :=
  ⟨{ initial := (true, true, 32),
     steps := [("buggy_bad_gemma_flags_and_gdn", (false, false, 25))] },
   by native_decide, rfl⟩

private def fixedGemmaTypesStep :
    (Bool × Bool × Nat) → List (String × (Bool × Bool × Nat))
  | (true, true, 32) => [("selectGemma4Dense31B", (true, true, 32))]
  | _ => []

private def fixedGemmaTypesSys :
    LeanPoo.Verification.BackwardSystem (Bool × Bool × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (true, true, 32))
    [(true, true, 32), (false, false, 25)]
    fixedGemmaTypesStep

theorem backwardSearchProvesGemmaTypesBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedGemmaTypesSys [(false, false, 25)] 6 32).isRefuted = false :=
  rfl

#guard gemmaTypesAndProfileAdmissible 60 6 10 50 16 32 true true == true
#guard gemmaTypesAndProfileAdmissible 30 60 0 30 16 25 false false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: modelsGemmaTypesAndProfileSafetyEntry
  proves: [
    missing_extends_rejected_by_contract,
    flat_boilerplate_key_rejected_by_contract,
    inline_attack_cmd_rejected_by_contract,
    canonical_mixin_suite_admitted_by_contract,
    gemmaTypesAndProfileFailClosed,
    backwardSearchRefutesGemmaTypesBypass,
    backwardSearchProvesGemmaTypesBypassUnreachable
  ]

end Kontinuum.SuiteJsonProtoContract

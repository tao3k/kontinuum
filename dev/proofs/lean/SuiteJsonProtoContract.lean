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

end Kontinuum.SuiteJsonProtoContract

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Shannon Entropy-Weighted Non-Uniform
Per-Layer Residency Quotas, Quiesced Shrink-Before-Grow Online Rebalancing,
Unified Per-Layer DefaultCore Floors, and Cross-Scope Intersection Adaptive
`DefaultPersistentScope` (`IcsEntropyWeightedLayerQuotaSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsEntropyWeightedLayerQuota

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure EntropyLayerQuotaTraceState where
  budgetBytes          : Nat
  strideBytes          : Nat
  topK                 : Nat
  nExperts             : Nat
  capLayerLow          : Nat
  capLayerHigh         : Nat
  dcapLow              : Nat
  dcapHigh             : Nat
  bcapLow              : Nat
  bcapHigh             : Nat
  dynQuotaLow          : Nat
  dynQuotaHigh         : Nat
  submitEpoch          : Nat
  compEpoch            : Nat
  observedScopes       : Nat
  minSupport           : Nat
  defaultSupportMin    : Nat
  rebalancePhase       : Nat
  byteOvershootErr     : Nat
  capBoundErr          : Nat
  growBeforeShrinkErr  : Nat
  perLayerBloatErr     : Nat
  bcapMismatchErr      : Nat
  singleScopeHijackErr : Nat
  unquiescedRebalErr   : Nat

inductive EntropyLayerQuotaEffect where
  | observeMultiScopeRouting
  | rebalancePhaseShrinkLowLayer
  | rebalancePhaseGrowHighLayer
  | allocatePerLayerDynamicQuotas
  | promoteCrossScopeDefaultExpert
  | completeGpuEpoch

def entropyLayerQuotaInv (s : EntropyLayerQuotaTraceState) : Prop :=
  s.topK ≤ s.capLayerLow ∧ s.capLayerLow ≤ s.nExperts ∧
  s.topK ≤ s.capLayerHigh ∧ s.capLayerHigh ≤ s.nExperts ∧
  (s.capLayerLow + s.capLayerHigh) * s.strideBytes ≤ s.budgetBytes ∧
  s.dcapLow = s.bcapLow ∧ s.dcapHigh = s.bcapHigh ∧
  s.dcapLow + s.dynQuotaLow ≤ s.capLayerLow ∧
  s.dcapHigh + s.dynQuotaHigh ≤ s.capLayerHigh ∧
  (s.observedScopes ≥ s.minSupport → s.defaultSupportMin ≥ s.minSupport) ∧
  s.byteOvershootErr = 0 ∧
  s.capBoundErr = 0 ∧
  s.growBeforeShrinkErr = 0 ∧
  s.perLayerBloatErr = 0 ∧
  s.bcapMismatchErr = 0 ∧
  s.singleScopeHijackErr = 0 ∧
  s.unquiescedRebalErr = 0

def entropyLayerQuotaAuth (_s : EntropyLayerQuotaTraceState) : EntropyLayerQuotaEffect → Prop
  | _ => True

def entropyLayerQuotaTransition (s : EntropyLayerQuotaTraceState) :
    EntropyLayerQuotaEffect → EntropyLayerQuotaTraceState
  | .observeMultiScopeRouting =>
      let nextObs := s.observedScopes + 1
      { s with
          observedScopes := nextObs,
          defaultSupportMin := if nextObs ≥ s.minSupport then s.minSupport else s.defaultSupportMin }
  | .rebalancePhaseShrinkLowLayer =>
      if decide (s.rebalancePhase = 0) && decide (s.submitEpoch ≤ s.compEpoch) &&
         decide (s.topK ≤ 16) && decide (16 ≤ s.capLayerLow) then
        { s with
            capLayerLow := 16,
            dcapLow := 5,
            bcapLow := 5,
            dynQuotaLow := 11,
            rebalancePhase := 1 }
      else
        s
  | .rebalancePhaseGrowHighLayer =>
      if decide (s.rebalancePhase = 1) && decide (s.submitEpoch ≤ s.compEpoch) &&
         decide (s.topK ≤ 36) && decide (36 ≤ s.nExperts) &&
         decide ((s.capLayerLow + 36) * s.strideBytes ≤ s.budgetBytes) then
        { s with
            capLayerHigh := 36,
            dcapHigh := 12,
            bcapHigh := 12,
            dynQuotaHigh := 24,
            rebalancePhase := 0 }
      else
        s
  | .allocatePerLayerDynamicQuotas =>
      { s with
          dynQuotaLow := s.capLayerLow - s.dcapLow,
          dynQuotaHigh := s.capLayerHigh - s.dcapHigh }
  | .promoteCrossScopeDefaultExpert =>
      if decide (s.submitEpoch ≤ s.compEpoch) && decide (s.observedScopes ≥ s.minSupport) then
        { s with defaultSupportMin := s.minSupport }
      else
        s
  | .completeGpuEpoch =>
      { s with
          submitEpoch := s.submitEpoch + 1,
          compEpoch := s.submitEpoch + 1 }

@[instance_reducible]
def entropyLayerQuotaProtocol : Protocol EntropyLayerQuotaTraceState EntropyLayerQuotaEffect where
  inv := entropyLayerQuotaInv
  authorized := entropyLayerQuotaAuth
  transition := fun s e s' => s' = entropyLayerQuotaTransition s e
  step_sound := by
    intro s e s' hinv _ hstep
    subst hstep
    unfold entropyLayerQuotaInv at hinv ⊢
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16, h17⟩
    cases e <;> simp only [entropyLayerQuotaTransition]
    · refine ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, ?_, h11, h12, h13, h14, h15, h16, h17⟩
      intro hobs
      split <;> omega
    · split
      · rename_i hcond
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
        dsimp only
        refine ⟨by omega, by omega, h3, h4, ?_, rfl, h7, by omega, h9, h10,
                h11, h12, h13, h14, h15, h16, h17⟩
        have hle : (16 + s.capLayerHigh) * s.strideBytes ≤ (s.capLayerLow + s.capLayerHigh) * s.strideBytes :=
          Nat.mul_le_mul_right s.strideBytes (by omega)
        exact Nat.le_trans hle h5
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16, h17⟩
    · split
      · rename_i hcond
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
        dsimp only
        exact ⟨h1, h2, by omega, by omega, hcond.2, h6, rfl, h8, by omega, h10,
               h11, h12, h13, h14, h15, h16, h17⟩
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16, h17⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, by omega, by omega, h10,
             h11, h12, h13, h14, h15, h16, h17⟩
    · split
      · dsimp only
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, by intro _; omega,
               h11, h12, h13, h14, h15, h16, h17⟩
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16, h17⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15, h16, h17⟩

theorem entropy_layer_quota_trace_soundness
    {s0 s1 : EntropyLayerQuotaTraceState} {tr : List EntropyLayerQuotaEffect}
    (hinit : entropyLayerQuotaInv s0)
    (htr : AuthorizedTrace entropyLayerQuotaProtocol.toEffectSystem s0 tr s1) :
    entropyLayerQuotaInv s1 :=
  entropyLayerQuotaProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "entropyWeightedLayerQuotaLifecycleRun",
            steps :=
              [ .call "observeMultiScopeRouting" [],
                .call "rebalancePhaseShrinkLowLayer" [],
                .call "rebalancePhaseGrowHighLayer" [],
                .call "allocatePerLayerDynamicQuotas" [],
                .call "promoteCrossScopeDefaultExpert" [],
                .call "completeGpuEpoch" [],
                .expect (.conj
                  [ (v "capLayerLow").eq (.int 16),
                    (v "capLayerHigh").eq (.int 36),
                    (((v "capLayerLow").add (v "capLayerHigh")).mul (v "strideBytes")).le (v "budgetBytes"),
                    (v "dcapLow").eq (v "bcapLow"),
                    (v "dcapHigh").eq (v "bcapHigh"),
                    (v "defaultSupportMin").ge (v "minSupport"),
                    (v "byteOvershootErr").eq (.int 0),
                    (v "capBoundErr").eq (.int 0),
                    (v "growBeforeShrinkErr").eq (.int 0),
                    (v "perLayerBloatErr").eq (.int 0),
                    (v "bcapMismatchErr").eq (.int 0),
                    (v "singleScopeHijackErr").eq (.int 0),
                    (v "unquiescedRebalErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "entropyLayerQuotaConservationInv",
            expr := .conj
              [ (v "topK").le (v "capLayerLow"),
                (v "capLayerLow").le (v "nExperts"),
                (v "topK").le (v "capLayerHigh"),
                (v "capLayerHigh").le (v "nExperts"),
                (((v "capLayerLow").add (v "capLayerHigh")).mul (v "strideBytes")).le (v "budgetBytes"),
                (v "dcapLow").eq (v "bcapLow"),
                (v "dcapHigh").eq (v "bcapHigh"),
                ((v "dcapLow").add (v "dynQuotaLow")).le (v "capLayerLow"),
                ((v "dcapHigh").add (v "dynQuotaHigh")).le (v "capLayerHigh"),
                ((v "observedScopes").ge (v "minSupport")).implies ((v "defaultSupportMin").ge (v "minSupport")) ] },
          { name := "zeroEntropyLayerQuotaFaultsInv",
            expr := .conj
              [ (v "byteOvershootErr").eq (.int 0),
                (v "capBoundErr").eq (.int 0),
                (v "growBeforeShrinkErr").eq (.int 0),
                (v "perLayerBloatErr").eq (.int 0),
                (v "bcapMismatchErr").eq (.int 0),
                (v "singleScopeHijackErr").eq (.int 0),
                (v "unquiescedRebalErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "observeMultiScopeRouting",
            guards := [ (v "observedScopes").lt (.int 4) ],
            updates :=
              [ ("observedScopes", (v "observedScopes").add (.int 1)),
                ("defaultSupportMin", v "minSupport") ] },
          { name := "rebalancePhaseShrinkLowLayer",
            guards :=
              [ (v "rebalancePhase").eq (.int 0),
                (v "submitEpoch").le (v "compEpoch"),
                (v "capLayerLow").eq (.int 26),
                (v "capLayerHigh").eq (.int 26) ],
            updates :=
              [ ("capLayerLow", .int 16),
                ("dcapLow", .int 5),
                ("bcapLow", .int 5),
                ("dynQuotaLow", .int 11),
                ("rebalancePhase", .int 1) ] },
          { name := "rebalancePhaseGrowHighLayer",
            guards :=
              [ (v "rebalancePhase").eq (.int 1),
                (v "submitEpoch").le (v "compEpoch"),
                (v "capLayerLow").eq (.int 16),
                (v "capLayerHigh").eq (.int 26),
                (((v "capLayerLow").add (.int 36)).mul (v "strideBytes")).le (v "budgetBytes") ],
            updates :=
              [ ("capLayerHigh", .int 36),
                ("dcapHigh", .int 12),
                ("bcapHigh", .int 12),
                ("dynQuotaHigh", .int 24),
                ("rebalancePhase", .int 0) ] },
          { name := "allocatePerLayerDynamicQuotas",
            guards := [],
            updates :=
              [ ("dynQuotaLow", (v "capLayerLow").sub (v "dcapLow")),
                ("dynQuotaHigh", (v "capLayerHigh").sub (v "dcapHigh")) ] },
          { name := "promoteCrossScopeDefaultExpert",
            guards :=
              [ (v "submitEpoch").le (v "compEpoch"),
                (v "observedScopes").ge (v "minSupport") ],
            updates :=
              [ ("defaultSupportMin", v "minSupport") ] },
          { name := "completeGpuEpoch",
            guards := [],
            updates :=
              [ ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("compEpoch", (v "submitEpoch").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "budgetBytes",          ty := .int, init := .int 166400 },
          { name := "strideBytes",          ty := .int, init := .int 3200 },
          { name := "topK",                 ty := .int, init := .int 8 },
          { name := "nExperts",             ty := .int, init := .int 128 },
          { name := "capLayerLow",          ty := .int, init := .int 26 },
          { name := "capLayerHigh",         ty := .int, init := .int 26 },
          { name := "dcapLow",              ty := .int, init := .int 9 },
          { name := "dcapHigh",             ty := .int, init := .int 9 },
          { name := "bcapLow",              ty := .int, init := .int 9 },
          { name := "bcapHigh",             ty := .int, init := .int 9 },
          { name := "dynQuotaLow",          ty := .int, init := .int 14 },
          { name := "dynQuotaHigh",         ty := .int, init := .int 14 },
          { name := "submitEpoch",          ty := .int, init := .int 1 },
          { name := "compEpoch",            ty := .int, init := .int 1 },
          { name := "observedScopes",       ty := .int, init := .int 1 },
          { name := "minSupport",           ty := .int, init := .int 2 },
          { name := "defaultSupportMin",    ty := .int, init := .int 1 },
          { name := "rebalancePhase",       ty := .int, init := .int 0 },
          { name := "byteOvershootErr",     ty := .int, init := .int 0 },
          { name := "capBoundErr",          ty := .int, init := .int 0 },
          { name := "growBeforeShrinkErr",  ty := .int, init := .int 0 },
          { name := "perLayerBloatErr",     ty := .int, init := .int 0 },
          { name := "bcapMismatchErr",      ty := .int, init := .int 0 },
          { name := "singleScopeHijackErr", ty := .int, init := .int 0 },
          { name := "unquiescedRebalErr",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_entropy_weighted_layer_quota_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1GlobalByteOvershoot : QntSpec :=
  mkMutant "neg1_global_byte_overshoot" "attackGlobalByteOvershoot" "byteOvershootErr"
    [ ("capLayerHigh", .int 40) ]

def neg2CapBelowTopK : QntSpec :=
  mkMutant "neg2_cap_below_topk" "attackCapBelowTopK" "capBoundErr"
    [ ("capLayerLow", .int 6) ]

def neg3CapAboveExperts : QntSpec :=
  mkMutant "neg3_cap_above_experts" "attackCapAboveExperts" "capBoundErr"
    [ ("capLayerHigh", .int 140) ]

def neg4GrowBeforeShrinkOvershoot : QntSpec :=
  mkMutant "neg4_grow_before_shrink_overshoot" "attackGrowBeforeShrink" "growBeforeShrinkErr"
    [ ("capLayerHigh", .int 36) ]

def neg5PerLayerBloat : QntSpec :=
  mkMutant "neg5_per_layer_bloat" "attackPerLayerBloat" "perLayerBloatErr"
    [ ("dynQuotaHigh", (v "capLayerHigh").add (.int 1)) ]

def neg6BcapMismatch : QntSpec :=
  mkMutant "neg6_bcap_mismatch" "attackBcapMismatch" "bcapMismatchErr"
    [ ("bcapLow", (v "dcapLow").add (.int 1)) ]

def neg7SingleScopeDefaultHijack : QntSpec :=
  mkMutant "neg7_single_scope_default_hijack" "attackSingleScopeDefaultHijack" "singleScopeHijackErr"
    [ ("observedScopes", .int 3), ("defaultSupportMin", .int 1) ]

def neg8UnquiescedRebalance : QntSpec :=
  mkMutant "neg8_unquiesced_rebalance" "attackUnquiescedRebalance" "unquiescedRebalErr"
    [ ("submitEpoch", (v "compEpoch").add (.int 1)) ]

private theorem mkMutant_preserves_oracle (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr)) :
    (mkMutant modName actionName errVar extraUpdates).vars = positiveSpec.vars ∧
    (mkMutant modName actionName errVar extraUpdates).invariants = positiveSpec.invariants := by
  unfold mkMutant
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg1_preserves_oracle :
    neg1GlobalByteOvershoot.vars = positiveSpec.vars ∧
    neg1GlobalByteOvershoot.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2CapBelowTopK.vars = positiveSpec.vars ∧
    neg2CapBelowTopK.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3CapAboveExperts.vars = positiveSpec.vars ∧
    neg3CapAboveExperts.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4GrowBeforeShrinkOvershoot.vars = positiveSpec.vars ∧
    neg4GrowBeforeShrinkOvershoot.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5PerLayerBloat.vars = positiveSpec.vars ∧
    neg5PerLayerBloat.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6BcapMismatch.vars = positiveSpec.vars ∧
    neg6BcapMismatch.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7SingleScopeDefaultHijack.vars = positiveSpec.vars ∧
    neg7SingleScopeDefaultHijack.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8UnquiescedRebalance.vars = positiveSpec.vars ∧
    neg8UnquiescedRebalance.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_entropy_weighted_layer_quota_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEntropyWeightedLayerQuotaSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1GlobalByteOvershoot,
      neg2CapBelowTopK,
      neg3CapAboveExperts,
      neg4GrowBeforeShrinkOvershoot,
      neg5PerLayerBloat,
      neg6BcapMismatch,
      neg7SingleScopeDefaultHijack,
      neg8UnquiescedRebalance ]
  deltaBase := some "ics_entropy_weighted_layer_quota_base"

end Kontinuum.QuintProjection.IcsEntropyWeightedLayerQuota

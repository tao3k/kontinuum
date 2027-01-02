import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Soundness Proof for Stratum-Partitioned Invariant
`L1`-Spine Mounting, Bounded `<= 3`-Wave `L1`-Boundary GDN Keyframes, and
Fail-Closed Partial `L1`-Spine Base PackStore Hydration (`GK-1..3`, `neg1..neg5`).
-/

namespace Kontinuum.QuintProjection.IcsStratumPrefixGdnKeyframe

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure StratumGdnKeyframeState where
  l1SpineSections     : Nat
  mountedL1Prefix     : Nat
  mountedDetailCount  : Nat
  lastPrefillWaves    : Nat
  liveGdnSlots        : Nat
  l1BoundaryKeyframed : Nat
  l1BaseStoredEpoch   : Nat
  liveCorpusEpoch     : Nat
  l1BaseStoredTenant  : Nat
  reqTenant           : Nat
  l1BaseCertRank      : Nat
  reqCertRank         : Nat
  l1BaseCached        : Nat
  inlinePrefixBreakErr : Nat
  waveBudgetErr       : Nat
  staleEpochErr       : Nat
  certUpgradeErr      : Nat
  dredZombieL1Err     : Nat

inductive StratumGdnKeyframeEffect where
  | coldMountL1AndDetail
  | crossAncestorDrilldownLiveHit
  | coldProcessHydrateL1BaseAndDrilldown
  | dredDefeatAncestorEvictL1Base

def stratumKeyframeInv (s : StratumGdnKeyframeState) : Prop :=
  s.lastPrefillWaves ≤ 3 ∧
  s.liveGdnSlots ≤ 3 ∧
  (s.l1BaseCached = 1 → s.l1BaseStoredEpoch = s.liveCorpusEpoch) ∧
  (s.l1BaseCached = 1 → s.l1BaseStoredTenant = s.reqTenant) ∧
  s.l1BaseCertRank ≥ s.reqCertRank ∧
  s.inlinePrefixBreakErr = 0 ∧
  s.waveBudgetErr = 0 ∧
  s.staleEpochErr = 0 ∧
  s.certUpgradeErr = 0 ∧
  s.dredZombieL1Err = 0

def stratumKeyframeAuth (_s : StratumGdnKeyframeState) :
    StratumGdnKeyframeEffect → Prop
  | _ => True

def stratumKeyframeTransition (s : StratumGdnKeyframeState) :
    StratumGdnKeyframeEffect → StratumGdnKeyframeState
  | .coldMountL1AndDetail =>
      { s with
          mountedL1Prefix := s.l1SpineSections,
          mountedDetailCount := 1,
          lastPrefillWaves := 3,
          liveGdnSlots := 3,
          l1BoundaryKeyframed := 1,
          l1BaseStoredEpoch := s.liveCorpusEpoch,
          l1BaseStoredTenant := s.reqTenant,
          l1BaseCertRank := 2,
          reqCertRank := 1,
          l1BaseCached := 1 }
  | .crossAncestorDrilldownLiveHit =>
      if decide (s.l1BoundaryKeyframed = 1 ∧ s.mountedL1Prefix = s.l1SpineSections) then
        { s with
            mountedDetailCount := 1,
            lastPrefillWaves := 1,
            liveGdnSlots := 3 }
      else s
  | .coldProcessHydrateL1BaseAndDrilldown =>
      if decide (s.l1BaseCached = 1 ∧
                 s.l1BaseStoredEpoch = s.liveCorpusEpoch ∧
                 s.l1BaseStoredTenant = s.reqTenant ∧
                 s.reqCertRank ≤ s.l1BaseCertRank) then
        { s with
            mountedL1Prefix := s.l1SpineSections,
            mountedDetailCount := 1,
            lastPrefillWaves := 1,
            liveGdnSlots := 2,
            l1BoundaryKeyframed := 1 }
      else s
  | .dredDefeatAncestorEvictL1Base =>
      { s with
          mountedL1Prefix := 0,
          mountedDetailCount := 0,
          lastPrefillWaves := 0,
          liveGdnSlots := 0,
          l1BoundaryKeyframed := 0,
          liveCorpusEpoch := s.liveCorpusEpoch + 1,
          l1BaseCached := 0 }

@[instance_reducible]
def stratumKeyframeProtocol : Protocol StratumGdnKeyframeState StratumGdnKeyframeEffect where
  inv := stratumKeyframeInv
  authorized := stratumKeyframeAuth
  transition := fun s e s' => s' = stratumKeyframeTransition s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    unfold stratumKeyframeInv at hInv ⊢
    rcases hInv with ⟨hW, hG, hEp, hTen, hCert, hE1, hE2, hE3, hE4, hE5⟩
    cases e <;> simp only [stratumKeyframeTransition]
    · refine ⟨by omega, by omega, ?_, ?_, by omega, hE1, hE2, hE3, hE4, hE5⟩
      · intro _; trivial
      · intro _; trivial
    · by_cases hC : s.l1BoundaryKeyframed = 1 ∧ s.mountedL1Prefix = s.l1SpineSections
      · simp only [decide_eq_true hC, ↓reduceIte]
        exact ⟨by omega, by omega, hEp, hTen, hCert, hE1, hE2, hE3, hE4, hE5⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hW, hG, hEp, hTen, hCert, hE1, hE2, hE3, hE4, hE5⟩
    · by_cases hC : s.l1BaseCached = 1 ∧ s.l1BaseStoredEpoch = s.liveCorpusEpoch ∧
                    s.l1BaseStoredTenant = s.reqTenant ∧ s.reqCertRank ≤ s.l1BaseCertRank
      · simp only [decide_eq_true hC, ↓reduceIte]
        exact ⟨by omega, by omega, hEp, hTen, hCert, hE1, hE2, hE3, hE4, hE5⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hW, hG, hEp, hTen, hCert, hE1, hE2, hE3, hE4, hE5⟩
    · refine ⟨by omega, by omega, ?_, ?_, hCert, hE1, hE2, hE3, hE4, hE5⟩
      · intro h; omega
      · intro h; omega

theorem stratumKeyframe_trace_soundness
    {s0 s1 : StratumGdnKeyframeState} {tr : List StratumGdnKeyframeEffect}
    (hinit : stratumKeyframeInv s0)
    (htr : AuthorizedTrace stratumKeyframeProtocol.toEffectSystem s0 tr s1) :
    stratumKeyframeInv s1 :=
  stratumKeyframeProtocol.trace_sound hinit htr

/-! ## 2. Positive `QntSpec` (Layer-2 Executable Specification) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "stratumPrefixGdnKeyframeRun",
            steps :=
              [ .call "coldMountL1AndDetail" [],
                .call "crossAncestorDrilldownLiveHit" [],
                .call "coldProcessHydrateL1BaseAndDrilldown" [],
                .call "dredDefeatAncestorEvictL1Base" [],
                .call "coldMountL1AndDetail" [],
                .expect (.conj
                  [ (v "lastPrefillWaves").le (.int 3),
                    (v "liveGdnSlots").le (.int 3),
                    ((v "l1BaseCached").eq (.int 0)).or ((v "l1BaseStoredEpoch").eq (v "liveCorpusEpoch")),
                    ((v "l1BaseCached").eq (.int 0)).or ((v "l1BaseStoredTenant").eq (v "reqTenant")),
                    (v "reqCertRank").le (v "l1BaseCertRank"),
                    (v "inlinePrefixBreakErr").eq (.int 0),
                    (v "waveBudgetErr").eq (.int 0),
                    (v "staleEpochErr").eq (.int 0),
                    (v "certUpgradeErr").eq (.int 0),
                    (v "dredZombieL1Err").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "stratumKeyframeSafeInv",
            expr := .conj
              [ (v "lastPrefillWaves").le (.int 3),
                (v "liveGdnSlots").le (.int 3),
                ((v "l1BaseCached").eq (.int 0)).or ((v "l1BaseStoredEpoch").eq (v "liveCorpusEpoch")),
                ((v "l1BaseCached").eq (.int 0)).or ((v "l1BaseStoredTenant").eq (v "reqTenant")),
                (v "reqCertRank").le (v "l1BaseCertRank") ] },
          { name := "zeroStratumKeyframeFaultsInv",
            expr := .conj
              [ (v "inlinePrefixBreakErr").eq (.int 0),
                (v "waveBudgetErr").eq (.int 0),
                (v "staleEpochErr").eq (.int 0),
                (v "certUpgradeErr").eq (.int 0),
                (v "dredZombieL1Err").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "coldMountL1AndDetail",
            guards := [],
            updates :=
              [ ("mountedL1Prefix", v "l1SpineSections"),
                ("mountedDetailCount", .int 1),
                ("lastPrefillWaves", .int 3),
                ("liveGdnSlots", .int 3),
                ("l1BoundaryKeyframed", .int 1),
                ("l1BaseStoredEpoch", v "liveCorpusEpoch"),
                ("l1BaseStoredTenant", v "reqTenant"),
                ("l1BaseCertRank", .int 2),
                ("reqCertRank", .int 1),
                ("l1BaseCached", .int 1) ] },
          { name := "crossAncestorDrilldownLiveHit",
            guards :=
              [ (v "l1BoundaryKeyframed").eq (.int 1),
                (v "mountedL1Prefix").eq (v "l1SpineSections") ],
            updates :=
              [ ("mountedDetailCount", .int 1),
                ("lastPrefillWaves", .int 1),
                ("liveGdnSlots", .int 3) ] },
          { name := "coldProcessHydrateL1BaseAndDrilldown",
            guards :=
              [ (v "l1BaseCached").eq (.int 1),
                (v "l1BaseStoredEpoch").eq (v "liveCorpusEpoch"),
                (v "l1BaseStoredTenant").eq (v "reqTenant"),
                (v "reqCertRank").le (v "l1BaseCertRank") ],
            updates :=
              [ ("mountedL1Prefix", v "l1SpineSections"),
                ("mountedDetailCount", .int 1),
                ("lastPrefillWaves", .int 1),
                ("liveGdnSlots", .int 2),
                ("l1BoundaryKeyframed", .int 1) ] },
          { name := "dredDefeatAncestorEvictL1Base",
            guards := [],
            updates :=
              [ ("mountedL1Prefix", .int 0),
                ("mountedDetailCount", .int 0),
                ("lastPrefillWaves", .int 0),
                ("liveGdnSlots", .int 0),
                ("l1BoundaryKeyframed", .int 0),
                ("liveCorpusEpoch", (v "liveCorpusEpoch").add (.int 1)),
                ("l1BaseCached", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "l1SpineSections",     ty := .int, init := .int 13 },
          { name := "mountedL1Prefix",     ty := .int, init := .int 0 },
          { name := "mountedDetailCount",  ty := .int, init := .int 0 },
          { name := "lastPrefillWaves",    ty := .int, init := .int 0 },
          { name := "liveGdnSlots",        ty := .int, init := .int 0 },
          { name := "l1BoundaryKeyframed", ty := .int, init := .int 0 },
          { name := "l1BaseStoredEpoch",   ty := .int, init := .int 1 },
          { name := "liveCorpusEpoch",     ty := .int, init := .int 1 },
          { name := "l1BaseStoredTenant",  ty := .int, init := .int 77 },
          { name := "reqTenant",           ty := .int, init := .int 77 },
          { name := "l1BaseCertRank",      ty := .int, init := .int 2 },
          { name := "reqCertRank",         ty := .int, init := .int 1 },
          { name := "l1BaseCached",        ty := .int, init := .int 0 },
          { name := "inlinePrefixBreakErr", ty := .int, init := .int 0 },
          { name := "waveBudgetErr",       ty := .int, init := .int 0 },
          { name := "staleEpochErr",       ty := .int, init := .int 0 },
          { name := "certUpgradeErr",      ty := .int, init := .int 0 },
          { name := "dredZombieL1Err",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_stratum_prefix_gdn_keyframe_spec")

/-! ## 3. 5 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-GK-1..5`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

theorem mkMutant_preserves_oracle (m a e : String) (xs : List (String × QntExpr)) :
    (mkMutant m a e xs).vars = positiveSpec.vars ∧
    (mkMutant m a e xs).invariants = positiveSpec.invariants := ⟨rfl, rfl⟩

def neg1InlineMutationBreaksL1Prefix : QntSpec :=
  mkMutant "neg1_inline_mutation_breaks_l1_prefix" "attackInlineMutation" "inlinePrefixBreakErr" []

def neg2UnboundedPrefillWaves : QntSpec :=
  mkMutant "neg2_unbounded_prefill_waves" "attackUnboundedPrefillWaves" "waveBudgetErr"
    [ ("lastPrefillWaves", .int 13), ("liveGdnSlots", .int 13) ]

def neg3StaleEpochL1BaseHydrate : QntSpec :=
  mkMutant "neg3_stale_epoch_l1_base_hydrate" "attackStaleEpochL1Base" "staleEpochErr"
    [ ("l1BaseCached", .int 1), ("l1BaseStoredEpoch", .int 1), ("liveCorpusEpoch", .int 2) ]

def neg4CertUpgradeOnL1Base : QntSpec :=
  mkMutant "neg4_cert_upgrade_on_l1_base" "attackCertUpgradeL1Base" "certUpgradeErr"
    [ ("l1BaseCertRank", .int 0), ("reqCertRank", .int 2) ]

def neg5DredZombieL1BaseSurvives : QntSpec :=
  mkMutant "neg5_dred_zombie_l1_base_survives" "attackDredZombieL1Base" "dredZombieL1Err" []

theorem neg1_preserves_oracle :
    neg1InlineMutationBreaksL1Prefix.vars = positiveSpec.vars ∧
    neg1InlineMutationBreaksL1Prefix.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2UnboundedPrefillWaves.vars = positiveSpec.vars ∧
    neg2UnboundedPrefillWaves.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3StaleEpochL1BaseHydrate.vars = positiveSpec.vars ∧
    neg3StaleEpochL1BaseHydrate.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4CertUpgradeOnL1Base.vars = positiveSpec.vars ∧
    neg4CertUpgradeOnL1Base.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5DredZombieL1BaseSurvives.vars = positiveSpec.vars ∧
    neg5DredZombieL1BaseSurvives.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_stratum_prefix_gdn_keyframe_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsStratumPrefixGdnKeyframeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1InlineMutationBreaksL1Prefix,
      neg2UnboundedPrefillWaves,
      neg3StaleEpochL1BaseHydrate,
      neg4CertUpgradeOnL1Base,
      neg5DredZombieL1BaseSurvives ]
  deltaBase := some "ics_stratum_prefix_gdn_keyframe_base"

end Kontinuum.QuintProjection.IcsStratumPrefixGdnKeyframe

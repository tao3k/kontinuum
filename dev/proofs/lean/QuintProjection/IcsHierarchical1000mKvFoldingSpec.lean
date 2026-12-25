import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for 1000M-Scale Hierarchical Org/GQL KV Folding,
Fold-Stratum Isolation, Certificate-Monotone Cut-KV Reuse, and Cross-Session
Hydrated Sediment Pre-Mount Warming (`HF-1..4`, `neg1..neg6`).
-/

namespace Kontinuum.QuintProjection.IcsHierarchical1000mKvFolding

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Hierarchical1000mFoldingState where
  logicalCorpusTokens   : Nat
  rawActiveConeTokens   : Nat
  mountedPhysKvTokens   : Nat
  maxCutPhysTokens      : Nat
  activeStratum         : Nat
  mountedFoldMask       : Nat
  storedCutCertRank     : Nat
  liveDecodeCertRank    : Nat
  summaryLossBytes      : Nat
  liveHotExperts        : Nat
  capPerLayer           : Nat
  baseCoreCap           : Nat
  sedimentHydrated      : Nat
  sedimentModelMatch    : Nat
  sedimentTombstoned    : Nat
  defeatLeakErr         : Nat
  foldAliasErr          : Nat
  physOverflowErr       : Nat
  certUpgradeErr        : Nat
  zombieSedimentErr     : Nat
  capEvictErr           : Nat

inductive Hierarchical1000mFoldingEffect where
  | mountHierarchicalFoldedCut
  | drillDownUnfoldL1ToL2
  | relaxDecodeCertMonotone
  | hydratePreMountSediment
  | defeatAndClearStratum

def hierarchicalFoldingInv (s : Hierarchical1000mFoldingState) : Prop :=
  s.mountedPhysKvTokens ≤ s.maxCutPhysTokens ∧
  s.mountedPhysKvTokens ≤ s.rawActiveConeTokens ∧
  s.summaryLossBytes = 0 ∧
  s.storedCutCertRank ≥ s.liveDecodeCertRank ∧
  s.liveHotExperts ≤ s.capPerLayer ∧
  s.baseCoreCap ≤ s.capPerLayer ∧
  s.defeatLeakErr = 0 ∧
  s.foldAliasErr = 0 ∧
  s.physOverflowErr = 0 ∧
  s.certUpgradeErr = 0 ∧
  s.zombieSedimentErr = 0 ∧
  s.capEvictErr = 0

def hierarchicalFoldingAuth (_s : Hierarchical1000mFoldingState) :
    Hierarchical1000mFoldingEffect → Prop
  | _ => True

def hierarchicalFoldingTransition (s : Hierarchical1000mFoldingState) :
    Hierarchical1000mFoldingEffect → Hierarchical1000mFoldingState
  | .mountHierarchicalFoldedCut =>
      let targetPhys := Nat.min 480 (Nat.min s.maxCutPhysTokens s.rawActiveConeTokens)
      { s with
          activeStratum := 1,
          mountedFoldMask := 268435459,
          mountedPhysKvTokens := targetPhys,
          storedCutCertRank := 2,
          liveDecodeCertRank := 1 }
  | .drillDownUnfoldL1ToL2 =>
      let targetPhys := Nat.min 760 (Nat.min s.maxCutPhysTokens s.rawActiveConeTokens)
      { s with
          activeStratum := 2,
          mountedFoldMask := 536870919,
          mountedPhysKvTokens := targetPhys }
  | .relaxDecodeCertMonotone =>
      if decide (0 ≤ s.storedCutCertRank) then
        { s with liveDecodeCertRank := 0 }
      else s
  | .hydratePreMountSediment =>
      if decide (s.sedimentHydrated = 1 ∧ s.sedimentModelMatch = 1 ∧ s.sedimentTombstoned = 0 ∧
                 s.liveHotExperts + 4 ≤ s.capPerLayer) then
        { s with liveHotExperts := s.liveHotExperts + 4 }
      else s
  | .defeatAndClearStratum =>
      { s with
          activeStratum := 0,
          mountedFoldMask := 0,
          mountedPhysKvTokens := 0,
          sedimentTombstoned := 1 }

@[instance_reducible]
def hierarchicalFoldingProtocol :
    Protocol Hierarchical1000mFoldingState Hierarchical1000mFoldingEffect where
  inv := hierarchicalFoldingInv
  authorized := hierarchicalFoldingAuth
  transition := fun s e s' => s' = hierarchicalFoldingTransition s e
  step_sound := by
    intro s e s' hinv _hauth hstep
    subst hstep
    unfold hierarchicalFoldingInv at hinv ⊢
    rcases hinv with ⟨hMntMax, hMntRaw, hLoss, hCert, hHot, hBase, h1, h2, h3, h4, h5, h6⟩
    cases e <;> simp only [hierarchicalFoldingTransition]
    · refine ⟨?_, ?_, hLoss, by omega, hHot, hBase, h1, h2, h3, h4, h5, h6⟩
      · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)
      · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
    · refine ⟨?_, ?_, hLoss, hCert, hHot, hBase, h1, h2, h3, h4, h5, h6⟩
      · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)
      · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
    · by_cases h0 : 0 ≤ s.storedCutCertRank
      · simp only [decide_eq_true h0, ↓reduceIte]
        exact ⟨hMntMax, hMntRaw, hLoss, h0, hHot, hBase, h1, h2, h3, h4, h5, h6⟩
      · simp only [decide_eq_false h0, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hMntMax, hMntRaw, hLoss, hCert, hHot, hBase, h1, h2, h3, h4, h5, h6⟩
    · by_cases hg : s.sedimentHydrated = 1 ∧ s.sedimentModelMatch = 1 ∧ s.sedimentTombstoned = 0 ∧
                    s.liveHotExperts + 4 ≤ s.capPerLayer
      · simp only [decide_eq_true hg, ↓reduceIte]
        exact ⟨hMntMax, hMntRaw, hLoss, hCert, hg.2.2.2, hBase, h1, h2, h3, h4, h5, h6⟩
      · simp only [decide_eq_false hg, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hMntMax, hMntRaw, hLoss, hCert, hHot, hBase, h1, h2, h3, h4, h5, h6⟩
    · exact ⟨Nat.zero_le _, Nat.zero_le _, hLoss, hCert, hHot, hBase, h1, h2, h3, h4, h5, h6⟩

theorem hierarchical_folding_trace_soundness
    {s0 s1 : Hierarchical1000mFoldingState} {tr : List Hierarchical1000mFoldingEffect}
    (hinit : hierarchicalFoldingInv s0)
    (htr : AuthorizedTrace hierarchicalFoldingProtocol.toEffectSystem s0 tr s1) :
    hierarchicalFoldingInv s1 :=
  hierarchicalFoldingProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "hierarchical1000mFoldAndMonotoneCertRun",
            steps :=
              [ .call "hydratePreMountSediment" [],
                .call "mountHierarchicalFoldedCut" [],
                .call "relaxDecodeCertMonotone" [],
                .call "drillDownUnfoldL1ToL2" [],
                .call "defeatAndClearStratum" [],
                .expect (.conj
                  [ (v "mountedPhysKvTokens").le (v "maxCutPhysTokens"),
                    (v "mountedPhysKvTokens").le (v "rawActiveConeTokens"),
                    (v "summaryLossBytes").eq (.int 0),
                    (v "liveDecodeCertRank").le (v "storedCutCertRank"),
                    (v "liveHotExperts").le (v "capPerLayer"),
                    (v "baseCoreCap").le (v "capPerLayer"),
                    (v "defeatLeakErr").eq (.int 0),
                    (v "foldAliasErr").eq (.int 0),
                    (v "physOverflowErr").eq (.int 0),
                    (v "certUpgradeErr").eq (.int 0),
                    (v "zombieSedimentErr").eq (.int 0),
                    (v "capEvictErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "hierarchical1000mFoldSafetyInv",
            expr := .conj
              [ (v "mountedPhysKvTokens").le (v "maxCutPhysTokens"),
                (v "mountedPhysKvTokens").le (v "rawActiveConeTokens"),
                (v "summaryLossBytes").eq (.int 0),
                (v "liveDecodeCertRank").le (v "storedCutCertRank"),
                (v "liveHotExperts").le (v "capPerLayer"),
                (v "baseCoreCap").le (v "capPerLayer") ] },
          { name := "zeroHierarchical1000mFoldFaultsInv",
            expr := .conj
              [ (v "defeatLeakErr").eq (.int 0),
                (v "foldAliasErr").eq (.int 0),
                (v "physOverflowErr").eq (.int 0),
                (v "certUpgradeErr").eq (.int 0),
                (v "zombieSedimentErr").eq (.int 0),
                (v "capEvictErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "mountHierarchicalFoldedCut",
            guards :=
              [ (QntExpr.int 480).le (v "maxCutPhysTokens") ],
            updates :=
              [ ("activeStratum", .int 1),
                ("mountedFoldMask", .int 268435459),
                ("mountedPhysKvTokens", .int 480),
                ("storedCutCertRank", .int 2),
                ("liveDecodeCertRank", .int 1) ] },
          { name := "drillDownUnfoldL1ToL2",
            guards :=
              [ (v "activeStratum").eq (.int 1),
                (QntExpr.int 760).le (v "maxCutPhysTokens") ],
            updates :=
              [ ("activeStratum", .int 2),
                ("mountedFoldMask", .int 536870919),
                ("mountedPhysKvTokens", .int 760) ] },
          { name := "relaxDecodeCertMonotone",
            guards :=
              [ (QntExpr.int 0).le (v "storedCutCertRank") ],
            updates :=
              [ ("liveDecodeCertRank", .int 0) ] },
          { name := "hydratePreMountSediment",
            guards :=
              [ (v "sedimentHydrated").eq (.int 1),
                (v "sedimentModelMatch").eq (.int 1),
                (v "sedimentTombstoned").eq (.int 0),
                ((v "liveHotExperts").add (.int 4)).le (v "capPerLayer") ],
            updates :=
              [ ("liveHotExperts", (v "liveHotExperts").add (.int 4)) ] },
          { name := "defeatAndClearStratum",
            guards := [],
            updates :=
              [ ("activeStratum", .int 0),
                ("mountedFoldMask", .int 0),
                ("mountedPhysKvTokens", .int 0),
                ("sedimentTombstoned", .int 1) ] } ],
      QntSpec.addVars
        [ { name := "logicalCorpusTokens", ty := .int, init := .int 1000000000 },
          { name := "rawActiveConeTokens", ty := .int, init := .int 96000 },
          { name := "mountedPhysKvTokens", ty := .int, init := .int 0 },
          { name := "maxCutPhysTokens",    ty := .int, init := .int 1024 },
          { name := "activeStratum",       ty := .int, init := .int 0 },
          { name := "mountedFoldMask",     ty := .int, init := .int 0 },
          { name := "storedCutCertRank",   ty := .int, init := .int 2 },
          { name := "liveDecodeCertRank",  ty := .int, init := .int 1 },
          { name := "summaryLossBytes",    ty := .int, init := .int 0 },
          { name := "liveHotExperts",      ty := .int, init := .int 20 },
          { name := "capPerLayer",         ty := .int, init := .int 48 },
          { name := "baseCoreCap",         ty := .int, init := .int 16 },
          { name := "sedimentHydrated",    ty := .int, init := .int 1 },
          { name := "sedimentModelMatch",  ty := .int, init := .int 1 },
          { name := "sedimentTombstoned",  ty := .int, init := .int 0 },
          { name := "defeatLeakErr",       ty := .int, init := .int 0 },
          { name := "foldAliasErr",        ty := .int, init := .int 0 },
          { name := "physOverflowErr",     ty := .int, init := .int 0 },
          { name := "certUpgradeErr",      ty := .int, init := .int 0 },
          { name := "zombieSedimentErr",   ty := .int, init := .int 0 },
          { name := "capEvictErr",         ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_hierarchical_1000m_kv_folding_spec")

/-! ## 3. 6 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-HF-1..6`) -/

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

def neg1DefeatedForceUnfold : QntSpec :=
  mkMutant "neg1_defeated_force_unfold" "attackDefeatedForceUnfold" "defeatLeakErr" []

def neg2FoldStratumAlias : QntSpec :=
  mkMutant "neg2_fold_stratum_alias" "attackFoldStratumAlias" "foldAliasErr" []

def neg3PhysCeilingOverflow : QntSpec :=
  mkMutant "neg3_phys_ceiling_overflow" "attackPhysCeilingOverflow" "physOverflowErr"
    [ ("mountedPhysKvTokens", .int 96000) ]

def neg4CertUpgradeAccepted : QntSpec :=
  mkMutant "neg4_cert_upgrade_accepted" "attackCertUpgradeAccepted" "certUpgradeErr"
    [ ("storedCutCertRank", .int 0), ("liveDecodeCertRank", .int 2) ]

def neg5ZombieSedimentPreMount : QntSpec :=
  mkMutant "neg5_zombie_sediment_pre_mount" "attackZombieSedimentPreMount" "zombieSedimentErr" []

def neg6PreMountExceedsCap : QntSpec :=
  mkMutant "neg6_pre_mount_exceeds_cap" "attackPreMountExceedsCap" "capEvictErr"
    [ ("liveHotExperts", .int 52) ]

theorem neg1_preserves_oracle :
    neg1DefeatedForceUnfold.vars = positiveSpec.vars ∧
    neg1DefeatedForceUnfold.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2FoldStratumAlias.vars = positiveSpec.vars ∧
    neg2FoldStratumAlias.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3PhysCeilingOverflow.vars = positiveSpec.vars ∧
    neg3PhysCeilingOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4CertUpgradeAccepted.vars = positiveSpec.vars ∧
    neg4CertUpgradeAccepted.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5ZombieSedimentPreMount.vars = positiveSpec.vars ∧
    neg5ZombieSedimentPreMount.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6PreMountExceedsCap.vars = positiveSpec.vars ∧
    neg6PreMountExceedsCap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_hierarchical_1000m_kv_folding_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHierarchical1000mKvFoldingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DefeatedForceUnfold,
      neg2FoldStratumAlias,
      neg3PhysCeilingOverflow,
      neg4CertUpgradeAccepted,
      neg5ZombieSedimentPreMount,
      neg6PreMountExceedsCap ]
  deltaBase := some "ics_hierarchical_1000m_kv_folding_base"

end Kontinuum.QuintProjection.IcsHierarchical1000mKvFolding

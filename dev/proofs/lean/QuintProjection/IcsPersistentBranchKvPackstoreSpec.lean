import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Persistent Tier-2 `PackStore` Physical
`EMMU-KV`+`GDN` Branch Hydration, Dual-Tier `DRed` Eviction, Anchor-Fenced
Recurrent Tail Coalescing, Partial-Residency Recurrent `Cold-FPV` Anti-Tax,
and Cross-Session Signed Topic-Expert Sediment Co-Hydration (`PB-1..6`, `neg1..neg7`).
-/

namespace Kontinuum.QuintProjection.IcsPersistentBranchKvPackstore

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure PersistentPackstoreState where
  liveModelFp        : Nat
  diskModelFp        : Nat
  liveEpoch          : Nat
  diskEpoch          : Nat
  liveCertRank       : Nat
  diskCertRank       : Nat
  hasGdn             : Nat
  diskRecurCount     : Nat
  tier1LiveBytes     : Nat
  tier1MaxBytes      : Nat
  stageAllocBytes    : Nat
  stageFreedBytes    : Nat
  stageLiveBytes     : Nat
  diskLiveEntries    : Nat
  lastPrefillCalls   : Nat
  crossModelErr      : Nat
  gdnStripErr        : Nat
  certDowngradeErr   : Nat
  tier1OverflowErr   : Nat
  zombieDiskErr      : Nat
  uncoalescedRecErr  : Nat
  coldFpvTaxErr      : Nat
  sedimentPoisonErr  : Nat

inductive PersistentPackstoreEffect where
  | persistBranchToDisk
  | hydrateDualTargetWithinBudget
  | hydrateDirectLiveOversized
  | dredDualTierEvict
  | recurrentAnchorTailCoalesce
  | releaseSessionStagePool

def persistentPackstoreInv (s : PersistentPackstoreState) : Prop :=
  s.diskModelFp = s.liveModelFp ∧
  s.diskEpoch = s.liveEpoch ∧
  s.diskCertRank ≥ s.liveCertRank ∧
  s.tier1LiveBytes ≤ s.tier1MaxBytes ∧
  s.stageLiveBytes + s.stageFreedBytes = s.stageAllocBytes ∧
  s.lastPrefillCalls ≤ 2 ∧
  s.crossModelErr = 0 ∧
  s.gdnStripErr = 0 ∧
  s.certDowngradeErr = 0 ∧
  s.tier1OverflowErr = 0 ∧
  s.zombieDiskErr = 0 ∧
  s.uncoalescedRecErr = 0 ∧
  s.coldFpvTaxErr = 0 ∧
  s.sedimentPoisonErr = 0

def persistentPackstoreAuth (_s : PersistentPackstoreState) :
    PersistentPackstoreEffect → Prop
  | _ => True

def persistentPackstoreTransition (s : PersistentPackstoreState) :
    PersistentPackstoreEffect → PersistentPackstoreState
  | .persistBranchToDisk =>
      { s with
          diskModelFp := s.liveModelFp,
          diskEpoch := s.liveEpoch,
          diskCertRank := s.liveCertRank,
          diskRecurCount := if decide (s.hasGdn = 1) then 48 else 0,
          diskLiveEntries := s.diskLiveEntries + 1 }
  | .hydrateDualTargetWithinBudget =>
      if decide (s.diskLiveEntries > 0 ∧ s.tier1LiveBytes + 64 ≤ s.tier1MaxBytes) then
        if decide (s.stageLiveBytes = 0) then
          { s with
              tier1LiveBytes := s.tier1LiveBytes + 64,
              stageAllocBytes := s.stageAllocBytes + 64,
              stageLiveBytes := 64 }
        else
          { s with tier1LiveBytes := s.tier1LiveBytes + 64 }
      else s
  | .hydrateDirectLiveOversized =>
      if decide (s.stageLiveBytes = 0) then
        { s with
            stageAllocBytes := s.stageAllocBytes + 64,
            stageLiveBytes := 64 }
      else s
  | .dredDualTierEvict =>
      { s with
          liveEpoch := s.liveEpoch + 1,
          diskEpoch := s.liveEpoch + 1,
          tier1LiveBytes := 0,
          diskLiveEntries := 0 }
  | .recurrentAnchorTailCoalesce =>
      { s with lastPrefillCalls := 2 }
  | .releaseSessionStagePool =>
      { s with
          stageFreedBytes := s.stageFreedBytes + s.stageLiveBytes,
          stageLiveBytes := 0,
          tier1LiveBytes := 0 }

@[instance_reducible]
def persistentPackstoreProtocol :
    Protocol PersistentPackstoreState PersistentPackstoreEffect where
  inv := persistentPackstoreInv
  authorized := persistentPackstoreAuth
  transition := fun s e s' => s' = persistentPackstoreTransition s e
  step_sound := by
    intro s e s' hinv _hauth hstep
    subst hstep
    unfold persistentPackstoreInv at hinv ⊢
    rcases hinv with ⟨hm, he, hc, htb, hsc, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
    cases e <;> simp only [persistentPackstoreTransition]
    · exact ⟨trivial, trivial, Nat.le_refl _, htb, hsc, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
    · by_cases hcond : s.diskLiveEntries > 0 ∧ s.tier1LiveBytes + 64 ≤ s.tier1MaxBytes
      · simp only [decide_eq_true hcond, ↓reduceIte]
        by_cases hst : s.stageLiveBytes = 0
        · simp only [decide_eq_true hst, ↓reduceIte]
          exact ⟨hm, he, hc, hcond.2, by omega, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
        · simp only [decide_eq_false hst, Bool.false_eq_true, ↓reduceIte]
          exact ⟨hm, he, hc, hcond.2, hsc, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
      · simp only [decide_eq_false hcond, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hm, he, hc, htb, hsc, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
    · by_cases hst : s.stageLiveBytes = 0
      · simp only [decide_eq_true hst, ↓reduceIte]
        exact ⟨hm, he, hc, htb, by omega, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
      · simp only [decide_eq_false hst, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hm, he, hc, htb, hsc, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
    · exact ⟨hm, trivial, hc, Nat.zero_le _, hsc, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩
    · exact ⟨hm, he, hc, htb, hsc, by omega, h1, h2, h3, h4, h5, h6, h7, h8⟩
    · exact ⟨hm, he, hc, Nat.zero_le _, by omega, hpc, h1, h2, h3, h4, h5, h6, h7, h8⟩

theorem persistent_packstore_trace_soundness
    {s0 s1 : PersistentPackstoreState} {tr : List PersistentPackstoreEffect}
    (hinit : persistentPackstoreInv s0)
    (htr : AuthorizedTrace persistentPackstoreProtocol.toEffectSystem s0 tr s1) :
    persistentPackstoreInv s1 :=
  persistentPackstoreProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "persistentPackstoreLifecycleRun",
            steps :=
              [ .call "persistBranchToDisk" [],
                .call "hydrateDualTargetWithinBudget" [],
                .call "recurrentAnchorTailCoalesce" [],
                .call "dredDualTierEvict" [],
                .call "releaseSessionStagePool" [],
                .expect (.conj
                  [ (v "diskModelFp").eq (v "liveModelFp"),
                    (v "diskEpoch").eq (v "liveEpoch"),
                    (v "liveCertRank").le (v "diskCertRank"),
                    (v "tier1LiveBytes").le (v "tier1MaxBytes"),
                    ((v "stageLiveBytes").add (v "stageFreedBytes")).eq (v "stageAllocBytes"),
                    (v "lastPrefillCalls").le (.int 2),
                    (v "crossModelErr").eq (.int 0),
                    (v "gdnStripErr").eq (.int 0),
                    (v "certDowngradeErr").eq (.int 0),
                    (v "tier1OverflowErr").eq (.int 0),
                    (v "zombieDiskErr").eq (.int 0),
                    (v "uncoalescedRecErr").eq (.int 0),
                    (v "coldFpvTaxErr").eq (.int 0),
                    (v "sedimentPoisonErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "persistentPackstoreSafetyInv",
            expr := .conj
              [ (v "diskModelFp").eq (v "liveModelFp"),
                (v "diskEpoch").eq (v "liveEpoch"),
                (v "liveCertRank").le (v "diskCertRank"),
                (v "tier1LiveBytes").le (v "tier1MaxBytes"),
                ((v "stageLiveBytes").add (v "stageFreedBytes")).eq (v "stageAllocBytes"),
                (v "lastPrefillCalls").le (.int 2) ] },
          { name := "zeroPersistentPackstoreFaultsInv",
            expr := .conj
              [ (v "crossModelErr").eq (.int 0),
                (v "gdnStripErr").eq (.int 0),
                (v "certDowngradeErr").eq (.int 0),
                (v "tier1OverflowErr").eq (.int 0),
                (v "zombieDiskErr").eq (.int 0),
                (v "uncoalescedRecErr").eq (.int 0),
                (v "coldFpvTaxErr").eq (.int 0),
                (v "sedimentPoisonErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "persistBranchToDisk",
            guards := [],
            updates :=
              [ ("diskModelFp", v "liveModelFp"),
                ("diskEpoch", v "liveEpoch"),
                ("diskCertRank", v "liveCertRank"),
                ("diskRecurCount", .int 48),
                ("diskLiveEntries", (v "diskLiveEntries").add (.int 1)) ] },
          { name := "hydrateDualTargetWithinBudget",
            guards :=
              [ (QntExpr.int 0).lt (v "diskLiveEntries"),
                ((v "tier1LiveBytes").add (.int 64)).le (v "tier1MaxBytes"),
                (v "stageLiveBytes").eq (.int 0) ],
            updates :=
              [ ("tier1LiveBytes", (v "tier1LiveBytes").add (.int 64)),
                ("stageAllocBytes", (v "stageAllocBytes").add (.int 64)),
                ("stageLiveBytes", .int 64) ] },
          { name := "hydrateDualTargetReuseStage",
            guards :=
              [ (QntExpr.int 0).lt (v "diskLiveEntries"),
                ((v "tier1LiveBytes").add (.int 64)).le (v "tier1MaxBytes"),
                (QntExpr.int 0).lt (v "stageLiveBytes") ],
            updates :=
              [ ("tier1LiveBytes", (v "tier1LiveBytes").add (.int 64)) ] },
          { name := "hydrateDirectLiveOversized",
            guards :=
              [ (QntExpr.int 0).lt (v "diskLiveEntries"),
                (v "tier1MaxBytes").lt ((v "tier1LiveBytes").add (.int 64)),
                (v "stageLiveBytes").eq (.int 0) ],
            updates :=
              [ ("stageAllocBytes", (v "stageAllocBytes").add (.int 64)),
                ("stageLiveBytes", .int 64) ] },
          { name := "dredDualTierEvict",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("diskEpoch", (v "liveEpoch").add (.int 1)),
                ("tier1LiveBytes", .int 0),
                ("diskLiveEntries", .int 0) ] },
          { name := "recurrentAnchorTailCoalesce",
            guards := [],
            updates :=
              [ ("lastPrefillCalls", .int 2) ] },
          { name := "releaseSessionStagePool",
            guards := [],
            updates :=
              [ ("stageFreedBytes", (v "stageFreedBytes").add (v "stageLiveBytes")),
                ("stageLiveBytes", .int 0),
                ("tier1LiveBytes", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveModelFp",       ty := .int, init := .int 101 },
          { name := "diskModelFp",       ty := .int, init := .int 101 },
          { name := "liveEpoch",         ty := .int, init := .int 1 },
          { name := "diskEpoch",         ty := .int, init := .int 1 },
          { name := "liveCertRank",      ty := .int, init := .int 1 },
          { name := "diskCertRank",      ty := .int, init := .int 1 },
          { name := "hasGdn",            ty := .int, init := .int 1 },
          { name := "diskRecurCount",    ty := .int, init := .int 48 },
          { name := "tier1LiveBytes",    ty := .int, init := .int 0 },
          { name := "tier1MaxBytes",     ty := .int, init := .int 256 },
          { name := "stageAllocBytes",   ty := .int, init := .int 0 },
          { name := "stageFreedBytes",   ty := .int, init := .int 0 },
          { name := "stageLiveBytes",    ty := .int, init := .int 0 },
          { name := "diskLiveEntries",   ty := .int, init := .int 0 },
          { name := "lastPrefillCalls",  ty := .int, init := .int 0 },
          { name := "crossModelErr",     ty := .int, init := .int 0 },
          { name := "gdnStripErr",       ty := .int, init := .int 0 },
          { name := "certDowngradeErr",  ty := .int, init := .int 0 },
          { name := "tier1OverflowErr",  ty := .int, init := .int 0 },
          { name := "zombieDiskErr",     ty := .int, init := .int 0 },
          { name := "uncoalescedRecErr", ty := .int, init := .int 0 },
          { name := "coldFpvTaxErr",     ty := .int, init := .int 0 },
          { name := "sedimentPoisonErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_persistent_branch_kv_packstore_spec")

/-! ## 3. 7 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-PB-1..7`) -/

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

def neg1CrossModelDiskHit : QntSpec :=
  mkMutant "neg1_cross_model_disk_hit" "attackCrossModelDiskHit" "crossModelErr"
    [ ("diskModelFp", .int 202) ]

def neg2GdnStrippedDiskMount : QntSpec :=
  mkMutant "neg2_gdn_stripped_disk_mount" "attackGdnStrippedDiskMount" "gdnStripErr"
    [ ("diskRecurCount", .int 0) ]

def neg3CertDowngradeDiskHit : QntSpec :=
  mkMutant "neg3_cert_downgrade_disk_hit" "attackCertDowngradeDiskHit" "certDowngradeErr"
    [ ("diskCertRank", .int 0) ]

def neg4OversizedDualTargetOverflow : QntSpec :=
  mkMutant "neg4_oversized_dual_target_overflow" "attackOversizedDualTarget" "tier1OverflowErr"
    [ ("tier1LiveBytes", .int 320) ]

def neg5DredZombieDiskSlabRetained : QntSpec :=
  mkMutant "neg5_dred_zombie_disk_slab_retained" "attackDredZombieDiskSlab" "zombieDiskErr"
    [ ("liveEpoch", (v "liveEpoch").add (.int 1)) ]

def neg6UncoalescedRecurrentAndColdFpvTax : QntSpec :=
  mkMutant "neg6_uncoalesced_rec_and_cold_fpv_tax" "attackUncoalescedRecColdFpv" "uncoalescedRecErr"
    [ ("lastPrefillCalls", .int 5), ("coldFpvTaxErr", .int 1) ]

def neg7CrossModelSedimentPoison : QntSpec :=
  mkMutant "neg7_cross_model_sediment_poison" "attackCrossModelSedimentPoison" "sedimentPoisonErr" []

theorem neg1_preserves_oracle :
    neg1CrossModelDiskHit.vars = positiveSpec.vars ∧
    neg1CrossModelDiskHit.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2GdnStrippedDiskMount.vars = positiveSpec.vars ∧
    neg2GdnStrippedDiskMount.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3CertDowngradeDiskHit.vars = positiveSpec.vars ∧
    neg3CertDowngradeDiskHit.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4OversizedDualTargetOverflow.vars = positiveSpec.vars ∧
    neg4OversizedDualTargetOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5DredZombieDiskSlabRetained.vars = positiveSpec.vars ∧
    neg5DredZombieDiskSlabRetained.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6UncoalescedRecurrentAndColdFpvTax.vars = positiveSpec.vars ∧
    neg6UncoalescedRecurrentAndColdFpvTax.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossModelSedimentPoison.vars = positiveSpec.vars ∧
    neg7CrossModelSedimentPoison.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_persistent_branch_kv_packstore_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPersistentBranchKvPackstoreSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CrossModelDiskHit,
      neg2GdnStrippedDiskMount,
      neg3CertDowngradeDiskHit,
      neg4OversizedDualTargetOverflow,
      neg5DredZombieDiskSlabRetained,
      neg6UncoalescedRecurrentAndColdFpvTax,
      neg7CrossModelSedimentPoison ]
  deltaBase := some "ics_persistent_branch_kv_packstore_base"

end Kontinuum.QuintProjection.IcsPersistentBranchKvPackstore

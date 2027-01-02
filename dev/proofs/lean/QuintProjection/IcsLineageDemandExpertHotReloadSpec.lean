import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-10a..10e`:
User Demand x ISO GQL x Reasoning x Lineage-Driven Hot/Cold Expert Triggering
and POO C4 Epoch-Fenced Zero-Alloc Tier-1 Hot-Core Hot-Reloading
(`IcsLineageDemandExpertHotReloadSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsLineageDemandExpertHotReload

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd10TraceState where
  liveEpoch             : Nat
  capPerLayer           : Nat
  um2aSafeCap           : Nat
  liveSlots             : Nat
  completedEpoch        : Nat
  maxSwappedGpuEpoch    : Nat
  policyReloadGen       : Nat
  affinityAdvises       : Nat
  hotReloads            : Nat
  dynBufCreates         : Nat
  crossTenantLeakErr    : Nat
  defeatedStaleLeakErr  : Nat
  overBudgetPolicyErr   : Nat
  inflightGpuCorruptErr : Nat
  slotAliasErr          : Nat
  selfEvictOrFloorErr   : Nat
  zeroUlpDriftErr       : Nat
  staleCommitErr        : Nat

inductive Nd10Effect where
  | fireLineageTrigger
  | hotReloadTier1Free
  | hotReloadTier1QuiescedSwap
  | issueMadvisePrewarm
  | mixPooTriggerPolicy
  | commitLineageFootprint
  | completeGpuEpoch
  | bumpCorpusEpochFlush

def nd10Inv (s : Nd10TraceState) : Prop :=
  s.capPerLayer ≤ s.um2aSafeCap ∧
  s.liveSlots ≤ s.capPerLayer ∧
  s.maxSwappedGpuEpoch ≤ s.completedEpoch ∧
  s.dynBufCreates = 0 ∧
  s.crossTenantLeakErr = 0 ∧
  s.defeatedStaleLeakErr = 0 ∧
  s.overBudgetPolicyErr = 0 ∧
  s.inflightGpuCorruptErr = 0 ∧
  s.slotAliasErr = 0 ∧
  s.selfEvictOrFloorErr = 0 ∧
  s.zeroUlpDriftErr = 0 ∧
  s.staleCommitErr = 0

def nd10Auth (_s : Nd10TraceState) : Nd10Effect → Prop
  | _ => True

def nd10Transition (s : Nd10TraceState) : Nd10Effect → Nd10TraceState
  | .fireLineageTrigger =>
      { s with affinityAdvises := s.affinityAdvises + 4 }
  | .hotReloadTier1Free =>
      if s.liveSlots < s.capPerLayer then
        { s with liveSlots := s.liveSlots + 1, hotReloads := s.hotReloads + 1 }
      else s
  | .hotReloadTier1QuiescedSwap =>
      { s with
          maxSwappedGpuEpoch := s.completedEpoch,
          hotReloads := s.hotReloads + 1 }
  | .issueMadvisePrewarm =>
      { s with affinityAdvises := s.affinityAdvises + 8 }
  | .mixPooTriggerPolicy =>
      { s with
          capPerLayer := Nat.min s.capPerLayer s.um2aSafeCap,
          policyReloadGen := s.policyReloadGen + 1 }
  | .commitLineageFootprint => s
  | .completeGpuEpoch =>
      { s with completedEpoch := s.completedEpoch + 1 }
  | .bumpCorpusEpochFlush =>
      { s with liveEpoch := s.liveEpoch + 1 }

@[instance_reducible]
def nd10Protocol : Protocol Nd10TraceState Nd10Effect where
  inv := nd10Inv
  authorized := nd10Auth
  transition := fun s e s' => s' = nd10Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    cases e <;> simp only [nd10Transition, nd10Inv, nd10Auth, Nat.min_def] at hauth ⊢
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · refine ⟨h1, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
        dsimp only; omega
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
      · omega
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩

theorem nd10_protocol_trace_sound
    {s0 s1 : Nd10TraceState} {tr : List Nd10Effect}
    (hinit : nd10Inv s0)
    (htr : AuthorizedTrace nd10Protocol.toEffectSystem s0 tr s1) :
    nd10Inv s1 :=
  nd10Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathLineageDemandExpertHotReloadRun",
            steps :=
              [ .call "fireLineageTrigger" [],
                .call "hotReloadTier1Free" [],
                .call "completeGpuEpoch" [],
                .call "hotReloadTier1QuiescedSwap" [],
                .call "issueMadvisePrewarm" [],
                .call "mixPooTriggerPolicy" [],
                .call "commitLineageFootprint" [],
                .call "bumpCorpusEpochFlush" [],
                .expect (.conj
                  [ (v "capPerLayer").le (v "um2aSafeCap"),
                    (v "liveSlots").le (v "capPerLayer"),
                    (v "maxSwappedGpuEpoch").le (v "completedEpoch"),
                    (v "dynBufCreates").eq (.int 0),
                    (v "crossTenantLeakErr").eq (.int 0),
                    (v "defeatedStaleLeakErr").eq (.int 0),
                    (v "overBudgetPolicyErr").eq (.int 0),
                    (v "inflightGpuCorruptErr").eq (.int 0),
                    (v "slotAliasErr").eq (.int 0),
                    (v "selfEvictOrFloorErr").eq (.int 0),
                    (v "zeroUlpDriftErr").eq (.int 0),
                    (v "staleCommitErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd10UmaEpochAndZeroAllocBoundsInv",
            expr := .conj
              [ (v "capPerLayer").le (v "um2aSafeCap"),
                (v "liveSlots").le (v "capPerLayer"),
                (v "maxSwappedGpuEpoch").le (v "completedEpoch"),
                (v "dynBufCreates").eq (.int 0) ] },
          { name := "zeroNd10FaultsInv",
            expr := .conj
              [ (v "crossTenantLeakErr").eq (.int 0),
                (v "defeatedStaleLeakErr").eq (.int 0),
                (v "overBudgetPolicyErr").eq (.int 0),
                (v "inflightGpuCorruptErr").eq (.int 0),
                (v "slotAliasErr").eq (.int 0),
                (v "selfEvictOrFloorErr").eq (.int 0),
                (v "zeroUlpDriftErr").eq (.int 0),
                (v "staleCommitErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "fireLineageTrigger",
            guards := [],
            updates := [ ("affinityAdvises", (v "affinityAdvises").add (.int 4)) ] },
          { name := "hotReloadTier1Free",
            guards := [ (v "liveSlots").lt (v "capPerLayer") ],
            updates :=
              [ ("liveSlots", (v "liveSlots").add (.int 1)),
                ("hotReloads", (v "hotReloads").add (.int 1)) ] },
          { name := "hotReloadTier1QuiescedSwap",
            guards := [ (v "maxSwappedGpuEpoch").le (v "completedEpoch") ],
            updates :=
              [ ("maxSwappedGpuEpoch", v "completedEpoch"),
                ("hotReloads", (v "hotReloads").add (.int 1)) ] },
          { name := "issueMadvisePrewarm",
            guards := [],
            updates := [ ("affinityAdvises", (v "affinityAdvises").add (.int 8)) ] },
          { name := "mixPooTriggerPolicy",
            guards := [],
            updates :=
              [ ("capPerLayer", v "um2aSafeCap"),
                ("policyReloadGen", (v "policyReloadGen").add (.int 1)) ] },
          { name := "commitLineageFootprint",
            guards := [],
            updates := [] },
          { name := "completeGpuEpoch",
            guards := [],
            updates := [ ("completedEpoch", (v "completedEpoch").add (.int 1)) ] },
          { name := "bumpCorpusEpochFlush",
            guards := [],
            updates := [ ("liveEpoch", (v "liveEpoch").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",             ty := .int, init := .int 1 },
          { name := "capPerLayer",           ty := .int, init := .int 29 },
          { name := "um2aSafeCap",           ty := .int, init := .int 29 },
          { name := "liveSlots",             ty := .int, init := .int 14 },
          { name := "completedEpoch",        ty := .int, init := .int 10 },
          { name := "maxSwappedGpuEpoch",    ty := .int, init := .int 10 },
          { name := "policyReloadGen",       ty := .int, init := .int 1 },
          { name := "affinityAdvises",       ty := .int, init := .int 0 },
          { name := "hotReloads",            ty := .int, init := .int 0 },
          { name := "dynBufCreates",         ty := .int, init := .int 0 },
          { name := "crossTenantLeakErr",    ty := .int, init := .int 0 },
          { name := "defeatedStaleLeakErr",  ty := .int, init := .int 0 },
          { name := "overBudgetPolicyErr",   ty := .int, init := .int 0 },
          { name := "inflightGpuCorruptErr", ty := .int, init := .int 0 },
          { name := "slotAliasErr",          ty := .int, init := .int 0 },
          { name := "selfEvictOrFloorErr",   ty := .int, init := .int 0 },
          { name := "zeroUlpDriftErr",       ty := .int, init := .int 0 },
          { name := "staleCommitErr",        ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_lineage_demand_expert_hot_reload_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND10-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1CrossTenantBleed : QntSpec :=
  mkMutant "neg1_nd10_cross_tenant_bleed" "attackCrossTenantTrigger" "crossTenantLeakErr"

def neg2DefeatedStaleLineage : QntSpec :=
  mkMutant "neg2_nd10_defeated_stale_lineage" "attackDefeatedStaleTrigger" "defeatedStaleLeakErr"

def neg3OverBudgetPooPolicy : QntSpec :=
  mkMutant "neg3_nd10_overbudget_poo_policy" "attackOverBudgetPooPolicy" "overBudgetPolicyErr"
    [ ("capPerLayer", (v "um2aSafeCap").add (.int 32)) ]

def neg4InflightGpuSlotSwap : QntSpec :=
  mkMutant "neg4_nd10_inflight_gpu_slot_swap" "attackInflightGpuSwap" "inflightGpuCorruptErr"
    [ ("maxSwappedGpuEpoch", (v "completedEpoch").add (.int 1)) ]

def neg5SlotAliasRebind : QntSpec :=
  mkMutant "neg5_nd10_slot_alias_rebind" "attackDuplicateSlotAlias" "slotAliasErr"

def neg6SelfEvictOrFloor : QntSpec :=
  mkMutant "neg6_nd10_self_evict_or_floor" "attackSelfEvictOrFloor" "selfEvictOrFloorErr"

def neg7ZeroUlpOffsetDrift : QntSpec :=
  mkMutant "neg7_nd10_zero_ulp_offset_drift" "attackZeroUlpOffsetDrift" "zeroUlpDriftErr"

def neg8StaleDefeatedCommit : QntSpec :=
  mkMutant "neg8_nd10_stale_defeated_commit" "attackStaleDefeatedCommit" "staleCommitErr"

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
    neg1CrossTenantBleed.vars = positiveSpec.vars ∧
    neg1CrossTenantBleed.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2DefeatedStaleLineage.vars = positiveSpec.vars ∧
    neg2DefeatedStaleLineage.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3OverBudgetPooPolicy.vars = positiveSpec.vars ∧
    neg3OverBudgetPooPolicy.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4InflightGpuSlotSwap.vars = positiveSpec.vars ∧
    neg4InflightGpuSlotSwap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5SlotAliasRebind.vars = positiveSpec.vars ∧
    neg5SlotAliasRebind.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6SelfEvictOrFloor.vars = positiveSpec.vars ∧
    neg6SelfEvictOrFloor.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7ZeroUlpOffsetDrift.vars = positiveSpec.vars ∧
    neg7ZeroUlpOffsetDrift.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8StaleDefeatedCommit.vars = positiveSpec.vars ∧
    neg8StaleDefeatedCommit.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_lineage_demand_expert_hot_reload_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsLineageDemandExpertHotReloadSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CrossTenantBleed,
      neg2DefeatedStaleLineage,
      neg3OverBudgetPooPolicy,
      neg4InflightGpuSlotSwap,
      neg5SlotAliasRebind,
      neg6SelfEvictOrFloor,
      neg7ZeroUlpOffsetDrift,
      neg8StaleDefeatedCommit ]
  deltaBase := some "ics_lineage_demand_expert_hot_reload_base"

end Kontinuum.QuintProjection.IcsLineageDemandExpertHotReload

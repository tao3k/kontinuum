import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-12a..12d`:
Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclamation, Free-Topic
Live Chat Worker Automatic Expand/Remove, Deterministic Universal Base-Core
Calibration & Cross-Topic Stable-Core Promotion, and Prefix-Pre-Advanced `M >= 3`
Closed-Set Multi-Hole Coalescing
(`IcsPreMountColdHydrationAndTopicLifecycleSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsPreMountColdHydrationAndTopicLifecycle

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd12TraceState where
  liveEpoch              : Nat
  capPerLayer            : Nat
  baseCoreCap            : Nat
  floorAnchorCount       : Nat
  baseWiredSlots         : Nat
  dynamicLiveSlots       : Nat
  completedEpoch         : Nat
  maxMutatedGpuEpoch     : Nat
  preMountFills          : Nat
  departedCutReclaims    : Nat
  topicShiftRemoves      : Nat
  topicRecallExpands     : Nat
  stableCorePromotions   : Nat
  preadvanceCoalesces    : Nat
  stalePreMountErr       : Nat
  preMountOverflowErr    : Nat
  baseReclaimErr         : Nat
  incomingReclaimErr     : Nat
  crossTenantTopicErr    : Nat
  sameTopicRemoveErr     : Nat
  floorPromoteErr        : Nat
  maskOverflowErr        : Nat

inductive Nd12Effect where
  | warmBaseCoreCalibrate
  | preMountReclaimDepartedCut
  | preMountZeroEvictFill
  | freeTopicShiftRemove
  | freeTopicRecallExpand
  | promoteCrossTopicBaseCore
  | prefixPreadvanceCoalesce
  | completeGpuEpoch
  | bumpCorpusEpochFlush

def nd12Inv (s : Nd12TraceState) : Prop :=
  s.floorAnchorCount ≤ s.baseCoreCap ∧
  s.baseCoreCap ≤ s.capPerLayer ∧
  s.baseWiredSlots ≤ s.baseCoreCap ∧
  s.baseWiredSlots + s.dynamicLiveSlots ≤ s.capPerLayer ∧
  s.maxMutatedGpuEpoch ≤ s.completedEpoch ∧
  s.stalePreMountErr = 0 ∧
  s.preMountOverflowErr = 0 ∧
  s.baseReclaimErr = 0 ∧
  s.incomingReclaimErr = 0 ∧
  s.crossTenantTopicErr = 0 ∧
  s.sameTopicRemoveErr = 0 ∧
  s.floorPromoteErr = 0 ∧
  s.maskOverflowErr = 0

def nd12Auth (_s : Nd12TraceState) : Nd12Effect → Prop
  | _ => True

def nd12Transition (s : Nd12TraceState) : Nd12Effect → Nd12TraceState
  | .warmBaseCoreCalibrate =>
      if s.baseWiredSlots < s.baseCoreCap ∧ s.baseWiredSlots + s.dynamicLiveSlots < s.capPerLayer then
        { s with baseWiredSlots := s.baseWiredSlots + 1 }
      else s
  | .preMountReclaimDepartedCut =>
      if 0 < s.dynamicLiveSlots then
        { s with
            dynamicLiveSlots := s.dynamicLiveSlots - 1,
            maxMutatedGpuEpoch := s.completedEpoch,
            departedCutReclaims := s.departedCutReclaims + 1 }
      else s
  | .preMountZeroEvictFill =>
      if s.baseWiredSlots + s.dynamicLiveSlots < s.capPerLayer then
        { s with
            dynamicLiveSlots := s.dynamicLiveSlots + 1,
            preMountFills := s.preMountFills + 1 }
      else s
  | .freeTopicShiftRemove =>
      if 0 < s.dynamicLiveSlots then
        { s with
            dynamicLiveSlots := s.dynamicLiveSlots - 1,
            maxMutatedGpuEpoch := s.completedEpoch,
            topicShiftRemoves := s.topicShiftRemoves + 1 }
      else s
  | .freeTopicRecallExpand =>
      if s.baseWiredSlots + s.dynamicLiveSlots < s.capPerLayer then
        { s with
            dynamicLiveSlots := s.dynamicLiveSlots + 1,
            topicRecallExpands := s.topicRecallExpands + 1 }
      else s
  | .promoteCrossTopicBaseCore =>
      if s.floorAnchorCount < s.baseWiredSlots then
        { s with
            maxMutatedGpuEpoch := s.completedEpoch,
            stableCorePromotions := s.stableCorePromotions + 1 }
      else s
  | .prefixPreadvanceCoalesce =>
      { s with preadvanceCoalesces := s.preadvanceCoalesces + 1 }
  | .completeGpuEpoch =>
      { s with completedEpoch := s.completedEpoch + 1 }
  | .bumpCorpusEpochFlush =>
      { s with
          liveEpoch := s.liveEpoch + 1,
          dynamicLiveSlots := 0,
          maxMutatedGpuEpoch := s.completedEpoch }

@[instance_reducible]
def nd12Protocol : Protocol Nd12TraceState Nd12Effect where
  inv := nd12Inv
  authorized := nd12Auth
  transition := fun s e s' => s' = nd12Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    cases e <;> simp only [nd12Transition, nd12Inv, nd12Auth] at hauth ⊢
    · split
      · refine ⟨h0, h1, ?_, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · refine ⟨h0, h1, h2, ?_, ?_, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · refine ⟨h0, h1, h2, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · refine ⟨h0, h1, h2, ?_, ?_, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · refine ⟨h0, h1, h2, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · split
      · refine ⟨h0, h1, h2, h3, ?_, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> (dsimp only; omega)
      · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h0, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h0, h1, h2, h3, by omega, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h0, h1, h2, by omega, by omega, h5, h6, h7, h8, h9, h10, h11, h12⟩

theorem nd12_protocol_trace_sound
    {s0 s1 : Nd12TraceState} {tr : List Nd12Effect}
    (hinit : nd12Inv s0)
    (htr : AuthorizedTrace nd12Protocol.toEffectSystem s0 tr s1) :
    nd12Inv s1 :=
  nd12Protocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "nd12PreMountAndTopicLifecycleRun",
            steps :=
              [ .call "warmBaseCoreCalibrate" [],
                .call "warmBaseCoreCalibrate" [],
                .call "warmBaseCoreCalibrate" [],
                .call "warmBaseCoreCalibrate" [],
                .call "warmBaseCoreCalibrate" [],
                .call "preMountZeroEvictFill" [],
                .call "preMountZeroEvictFill" [],
                .call "completeGpuEpoch" [],
                .call "preMountReclaimDepartedCut" [],
                .call "preMountZeroEvictFill" [],
                .call "freeTopicRecallExpand" [],
                .call "completeGpuEpoch" [],
                .call "freeTopicShiftRemove" [],
                .call "promoteCrossTopicBaseCore" [],
                .call "prefixPreadvanceCoalesce" [],
                .call "bumpCorpusEpochFlush" [],
                .expect (.conj
                  [ (v "floorAnchorCount").le (v "baseCoreCap"),
                    (v "baseCoreCap").le (v "capPerLayer"),
                    (v "baseWiredSlots").le (v "baseCoreCap"),
                    ((v "baseWiredSlots").add (v "dynamicLiveSlots")).le (v "capPerLayer"),
                    (v "maxMutatedGpuEpoch").le (v "completedEpoch"),
                    (v "stalePreMountErr").eq (.int 0),
                    (v "preMountOverflowErr").eq (.int 0),
                    (v "baseReclaimErr").eq (.int 0),
                    (v "incomingReclaimErr").eq (.int 0),
                    (v "crossTenantTopicErr").eq (.int 0),
                    (v "sameTopicRemoveErr").eq (.int 0),
                    (v "floorPromoteErr").eq (.int 0),
                    (v "maskOverflowErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd12PreMountUmaAndQuiescenceInv",
            expr := .conj
              [ (v "floorAnchorCount").le (v "baseCoreCap"),
                (v "baseCoreCap").le (v "capPerLayer"),
                (v "baseWiredSlots").le (v "baseCoreCap"),
                ((v "baseWiredSlots").add (v "dynamicLiveSlots")).le (v "capPerLayer"),
                (v "maxMutatedGpuEpoch").le (v "completedEpoch") ] },
          { name := "zeroNd12FaultsInv",
            expr := .conj
              [ (v "stalePreMountErr").eq (.int 0),
                (v "preMountOverflowErr").eq (.int 0),
                (v "baseReclaimErr").eq (.int 0),
                (v "incomingReclaimErr").eq (.int 0),
                (v "crossTenantTopicErr").eq (.int 0),
                (v "sameTopicRemoveErr").eq (.int 0),
                (v "floorPromoteErr").eq (.int 0),
                (v "maskOverflowErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "warmBaseCoreCalibrate",
            guards := [ (v "baseWiredSlots").lt (v "baseCoreCap"),
                        ((v "baseWiredSlots").add (v "dynamicLiveSlots")).lt (v "capPerLayer") ],
            updates := [ ("baseWiredSlots", (v "baseWiredSlots").add (.int 1)) ] },
          { name := "preMountReclaimDepartedCut",
            guards := [ (QntExpr.int 0).lt (v "dynamicLiveSlots") ],
            updates := [ ("dynamicLiveSlots", (v "dynamicLiveSlots").sub (.int 1)),
                         ("maxMutatedGpuEpoch", v "completedEpoch"),
                         ("departedCutReclaims", (v "departedCutReclaims").add (.int 1)) ] },
          { name := "preMountZeroEvictFill",
            guards := [ ((v "baseWiredSlots").add (v "dynamicLiveSlots")).lt (v "capPerLayer") ],
            updates := [ ("dynamicLiveSlots", (v "dynamicLiveSlots").add (.int 1)),
                         ("preMountFills", (v "preMountFills").add (.int 1)) ] },
          { name := "freeTopicShiftRemove",
            guards := [ (QntExpr.int 0).lt (v "dynamicLiveSlots") ],
            updates := [ ("dynamicLiveSlots", (v "dynamicLiveSlots").sub (.int 1)),
                         ("maxMutatedGpuEpoch", v "completedEpoch"),
                         ("topicShiftRemoves", (v "topicShiftRemoves").add (.int 1)) ] },
          { name := "freeTopicRecallExpand",
            guards := [ ((v "baseWiredSlots").add (v "dynamicLiveSlots")).lt (v "capPerLayer") ],
            updates := [ ("dynamicLiveSlots", (v "dynamicLiveSlots").add (.int 1)),
                         ("topicRecallExpands", (v "topicRecallExpands").add (.int 1)) ] },
          { name := "promoteCrossTopicBaseCore",
            guards := [ (v "floorAnchorCount").lt (v "baseWiredSlots") ],
            updates := [ ("maxMutatedGpuEpoch", v "completedEpoch"),
                         ("stableCorePromotions", (v "stableCorePromotions").add (.int 1)) ] },
          { name := "prefixPreadvanceCoalesce",
            guards := [],
            updates := [ ("preadvanceCoalesces", (v "preadvanceCoalesces").add (.int 1)) ] },
          { name := "completeGpuEpoch",
            guards := [],
            updates := [ ("completedEpoch", (v "completedEpoch").add (.int 1)) ] },
          { name := "bumpCorpusEpochFlush",
            guards := [],
            updates := [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                         ("dynamicLiveSlots", .int 0),
                         ("maxMutatedGpuEpoch", v "completedEpoch") ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",            ty := .int, init := .int 1 },
          { name := "capPerLayer",          ty := .int, init := .int 29 },
          { name := "baseCoreCap",          ty := .int, init := .int 11 },
          { name := "floorAnchorCount",     ty := .int, init := .int 4 },
          { name := "baseWiredSlots",       ty := .int, init := .int 0 },
          { name := "dynamicLiveSlots",     ty := .int, init := .int 0 },
          { name := "completedEpoch",       ty := .int, init := .int 1 },
          { name := "maxMutatedGpuEpoch",   ty := .int, init := .int 0 },
          { name := "preMountFills",        ty := .int, init := .int 0 },
          { name := "departedCutReclaims",  ty := .int, init := .int 0 },
          { name := "topicShiftRemoves",    ty := .int, init := .int 0 },
          { name := "topicRecallExpands",   ty := .int, init := .int 0 },
          { name := "stableCorePromotions", ty := .int, init := .int 0 },
          { name := "preadvanceCoalesces",  ty := .int, init := .int 0 },
          { name := "stalePreMountErr",     ty := .int, init := .int 0 },
          { name := "preMountOverflowErr",  ty := .int, init := .int 0 },
          { name := "baseReclaimErr",       ty := .int, init := .int 0 },
          { name := "incomingReclaimErr",   ty := .int, init := .int 0 },
          { name := "crossTenantTopicErr",  ty := .int, init := .int 0 },
          { name := "sameTopicRemoveErr",   ty := .int, init := .int 0 },
          { name := "floorPromoteErr",      ty := .int, init := .int 0 },
          { name := "maskOverflowErr",      ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_pre_mount_cold_hydration_and_topic_lifecycle_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND12-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1StalePreMount : QntSpec :=
  mkMutant "neg1_nd12_stale_pre_mount" "attackStalePreMountHydrate" "stalePreMountErr"

def neg2PreMountOverflow : QntSpec :=
  mkMutant "neg2_nd12_pre_mount_overflow" "attackPreMountUmaOverflow" "preMountOverflowErr"
    [ ("dynamicLiveSlots", (v "capPerLayer").add (.int 2)) ]

def neg3BaseCoreReclaim : QntSpec :=
  mkMutant "neg3_nd12_base_core_reclaim" "attackReclaimBaseCoreSlot" "baseReclaimErr"

def neg4IncomingCutReclaim : QntSpec :=
  mkMutant "neg4_nd12_incoming_cut_reclaim" "attackReclaimIncomingExpert" "incomingReclaimErr"

def neg5CrossTenantTopic : QntSpec :=
  mkMutant "neg5_nd12_cross_tenant_topic" "attackCrossTenantTopicRecall" "crossTenantTopicErr"

def neg6SameTopicRemove : QntSpec :=
  mkMutant "neg6_nd12_same_topic_remove" "attackRemoveSameTopic" "sameTopicRemoveErr"

def neg7FloorPromote : QntSpec :=
  mkMutant "neg7_nd12_floor_promote" "attackPromoteIntoFloorAnchor" "floorPromoteErr"
    [ ("maxMutatedGpuEpoch", (v "completedEpoch").add (.int 1)) ]

def neg8MaskOverflow : QntSpec :=
  mkMutant "neg8_nd12_mask_overflow" "attackPrefixPreadvanceMaskOverflow" "maskOverflowErr"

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
    neg1StalePreMount.vars = positiveSpec.vars ∧
    neg1StalePreMount.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2PreMountOverflow.vars = positiveSpec.vars ∧
    neg2PreMountOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3BaseCoreReclaim.vars = positiveSpec.vars ∧
    neg3BaseCoreReclaim.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4IncomingCutReclaim.vars = positiveSpec.vars ∧
    neg4IncomingCutReclaim.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5CrossTenantTopic.vars = positiveSpec.vars ∧
    neg5CrossTenantTopic.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6SameTopicRemove.vars = positiveSpec.vars ∧
    neg6SameTopicRemove.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7FloorPromote.vars = positiveSpec.vars ∧
    neg7FloorPromote.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8MaskOverflow.vars = positiveSpec.vars ∧
    neg8MaskOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_pre_mount_cold_hydration_and_topic_lifecycle_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPreMountColdHydrationAndTopicLifecycleSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1StalePreMount,
      neg2PreMountOverflow,
      neg3BaseCoreReclaim,
      neg4IncomingCutReclaim,
      neg5CrossTenantTopic,
      neg6SameTopicRemove,
      neg7FloorPromote,
      neg8MaskOverflow ]
  deltaBase := some "ics_pre_mount_cold_hydration_and_topic_lifecycle_base"

end Kontinuum.QuintProjection.IcsPreMountColdHydrationAndTopicLifecycle

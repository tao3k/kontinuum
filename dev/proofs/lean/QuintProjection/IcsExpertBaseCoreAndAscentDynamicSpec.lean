import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-11a..11e`:
POO Base-Profile Expert Core Partition, Targeted `/v1/models/warm` Base-Core
Pre-Binding, Stratified `:gerbil-ascent` x ISO GQL Dynamic POO Overlay
Expand/Remove, Miss-Density Adaptive Swaps, and Signed Sediment Isolation
(`IcsExpertBaseCoreAndAscentDynamicSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsExpertBaseCoreAndAscentDynamic

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd11TraceState where
  liveEpoch              : Nat
  capPerLayer            : Nat
  baseCoreCap            : Nat
  baseWiredSlots         : Nat
  dynamicLiveSlots       : Nat
  activeOverlays         : Nat
  completedEpoch         : Nat
  maxMutatedGpuEpoch     : Nat
  explicitRemoves        : Nat
  freeFills              : Nat
  blindWiringSlices      : Nat
  baseStarveErr          : Nat
  floorRemoveErr         : Nat
  inflightRemoveErr      : Nat
  defeatedSemanticErr    : Nat
  sedimentMismatchErr    : Nat
  adaptiveOverCapErr     : Nat
  sameCutChurnErr        : Nat
  blindWiringErr         : Nat

inductive Nd11Effect where
  | warmBaseCoreProfile
  | expandPooOverlayFreeFill
  | expandPooOverlayAdaptiveSwap
  | removePooOverlayAscentUnbind
  | semanticNeighborColdTrigger
  | loadSignedSediment
  | completeGpuEpoch
  | bumpCorpusEpochFlush

def nd11Inv (s : Nd11TraceState) : Prop :=
  s.baseCoreCap ≤ s.capPerLayer ∧
  s.baseWiredSlots ≤ s.baseCoreCap ∧
  s.baseWiredSlots + s.dynamicLiveSlots ≤ s.capPerLayer ∧
  s.maxMutatedGpuEpoch ≤ s.completedEpoch ∧
  s.blindWiringSlices = 0 ∧
  s.baseStarveErr = 0 ∧
  s.floorRemoveErr = 0 ∧
  s.inflightRemoveErr = 0 ∧
  s.defeatedSemanticErr = 0 ∧
  s.sedimentMismatchErr = 0 ∧
  s.adaptiveOverCapErr = 0 ∧
  s.sameCutChurnErr = 0 ∧
  s.blindWiringErr = 0

def nd11Auth (_s : Nd11TraceState) : Nd11Effect → Prop
  | _ => True

def nd11Transition (s : Nd11TraceState) : Nd11Effect → Nd11TraceState
  | .warmBaseCoreProfile =>
      if s.baseWiredSlots < s.baseCoreCap ∧ s.baseWiredSlots + s.dynamicLiveSlots < s.capPerLayer then
        { s with baseWiredSlots := s.baseWiredSlots + 1 }
      else s
  | .expandPooOverlayFreeFill =>
      if s.baseWiredSlots + s.dynamicLiveSlots < s.capPerLayer then
        { s with
            dynamicLiveSlots := s.dynamicLiveSlots + 1,
            activeOverlays := s.activeOverlays + 1,
            freeFills := s.freeFills + 1 }
      else s
  | .expandPooOverlayAdaptiveSwap =>
      { s with maxMutatedGpuEpoch := s.completedEpoch }
  | .removePooOverlayAscentUnbind =>
      if 0 < s.dynamicLiveSlots then
        { s with
            dynamicLiveSlots := s.dynamicLiveSlots - 1,
            activeOverlays := s.activeOverlays - 1,
            maxMutatedGpuEpoch := s.completedEpoch,
            explicitRemoves := s.explicitRemoves + 1 }
      else s
  | .semanticNeighborColdTrigger => s
  | .loadSignedSediment => s
  | .completeGpuEpoch =>
      { s with completedEpoch := s.completedEpoch + 1 }
  | .bumpCorpusEpochFlush =>
      { s with
          liveEpoch := s.liveEpoch + 1,
          dynamicLiveSlots := 0,
          activeOverlays := 0,
          maxMutatedGpuEpoch := s.completedEpoch }

@[instance_reducible]
def nd11Protocol : Protocol Nd11TraceState Nd11Effect where
  inv := nd11Inv
  authorized := nd11Auth
  transition := fun s e s' => s' = nd11Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    cases e <;> simp only [nd11Transition, nd11Inv, nd11Auth] at hauth ⊢
    · split
      · refine ⟨h1, ?_, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩ <;> (dsimp only; omega)
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · split
      · refine ⟨h1, h2, ?_, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩; dsimp only; omega
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · exact ⟨h1, h2, h3, by omega, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · split
      · refine ⟨h1, h2, ?_, ?_, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩ <;> (dsimp only; omega)
      · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · exact ⟨h1, h2, h3, by omega, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · exact ⟨h1, h2, by omega, by omega, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩

theorem nd11_protocol_trace_sound
    {s0 s1 : Nd11TraceState} {tr : List Nd11Effect}
    (hinit : nd11Inv s0)
    (htr : AuthorizedTrace nd11Protocol.toEffectSystem s0 tr s1) :
    nd11Inv s1 :=
  nd11Protocol.trace_sound hinit htr

/-! ## 2. Layer 2: Positive `QntSpec` (Machine-Projected to Quint) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "nd11BaseCoreWarmExpandRemoveRun",
            steps :=
              [ .call "warmBaseCoreProfile" [],
                .call "expandPooOverlayFreeFill" [],
                .call "completeGpuEpoch" [],
                .call "expandPooOverlayAdaptiveSwap" [],
                .call "removePooOverlayAscentUnbind" [],
                .call "semanticNeighborColdTrigger" [],
                .call "loadSignedSediment" [],
                .call "bumpCorpusEpochFlush" [],
                .expect (.conj
                  [ (v "baseCoreCap").le (v "capPerLayer"),
                    (v "baseWiredSlots").le (v "baseCoreCap"),
                    ((v "baseWiredSlots").add (v "dynamicLiveSlots")).le (v "capPerLayer"),
                    (v "maxMutatedGpuEpoch").le (v "completedEpoch"),
                    (v "blindWiringSlices").eq (.int 0),
                    (v "baseStarveErr").eq (.int 0),
                    (v "floorRemoveErr").eq (.int 0),
                    (v "inflightRemoveErr").eq (.int 0),
                    (v "defeatedSemanticErr").eq (.int 0),
                    (v "sedimentMismatchErr").eq (.int 0),
                    (v "adaptiveOverCapErr").eq (.int 0),
                    (v "sameCutChurnErr").eq (.int 0),
                    (v "blindWiringErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd11BaseCoreUmaAndEpochInv",
            expr := .conj
              [ (v "baseCoreCap").le (v "capPerLayer"),
                (v "baseWiredSlots").le (v "baseCoreCap"),
                ((v "baseWiredSlots").add (v "dynamicLiveSlots")).le (v "capPerLayer"),
                (v "maxMutatedGpuEpoch").le (v "completedEpoch"),
                (v "blindWiringSlices").eq (.int 0) ] },
          { name := "zeroNd11FaultsInv",
            expr := .conj
              [ (v "baseStarveErr").eq (.int 0),
                (v "floorRemoveErr").eq (.int 0),
                (v "inflightRemoveErr").eq (.int 0),
                (v "defeatedSemanticErr").eq (.int 0),
                (v "sedimentMismatchErr").eq (.int 0),
                (v "adaptiveOverCapErr").eq (.int 0),
                (v "sameCutChurnErr").eq (.int 0),
                (v "blindWiringErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "warmBaseCoreProfile",
            guards := [ (v "baseWiredSlots").lt (v "baseCoreCap"),
                        ((v "baseWiredSlots").add (v "dynamicLiveSlots")).lt (v "capPerLayer") ],
            updates := [ ("baseWiredSlots", (v "baseWiredSlots").add (.int 1)) ] },
          { name := "expandPooOverlayFreeFill",
            guards := [ ((v "baseWiredSlots").add (v "dynamicLiveSlots")).lt (v "capPerLayer") ],
            updates := [ ("dynamicLiveSlots", (v "dynamicLiveSlots").add (.int 1)),
                         ("activeOverlays", (v "activeOverlays").add (.int 1)),
                         ("freeFills", (v "freeFills").add (.int 1)) ] },
          { name := "expandPooOverlayAdaptiveSwap",
            guards := [ (QntExpr.int 0).lt (v "dynamicLiveSlots") ],
            updates := [ ("maxMutatedGpuEpoch", v "completedEpoch") ] },
          { name := "removePooOverlayAscentUnbind",
            guards := [ (QntExpr.int 0).lt (v "dynamicLiveSlots") ],
            updates := [ ("dynamicLiveSlots", (v "dynamicLiveSlots").sub (.int 1)),
                         ("activeOverlays",
                           .ite ((QntExpr.int 0).lt (v "activeOverlays"))
                                ((v "activeOverlays").sub (.int 1))
                                (.int 0)),
                         ("maxMutatedGpuEpoch", v "completedEpoch"),
                         ("explicitRemoves", (v "explicitRemoves").add (.int 1)) ] },
          { name := "semanticNeighborColdTrigger",
            guards := [],
            updates := [] },
          { name := "loadSignedSediment",
            guards := [],
            updates := [] },
          { name := "completeGpuEpoch",
            guards := [],
            updates := [ ("completedEpoch", (v "completedEpoch").add (.int 1)) ] },
          { name := "bumpCorpusEpochFlush",
            guards := [],
            updates := [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                         ("dynamicLiveSlots", .int 0),
                         ("activeOverlays", .int 0),
                         ("maxMutatedGpuEpoch", v "completedEpoch") ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",           ty := .int, init := .int 1 },
          { name := "capPerLayer",         ty := .int, init := .int 29 },
          { name := "baseCoreCap",         ty := .int, init := .int 12 },
          { name := "baseWiredSlots",      ty := .int, init := .int 0 },
          { name := "dynamicLiveSlots",    ty := .int, init := .int 0 },
          { name := "activeOverlays",      ty := .int, init := .int 0 },
          { name := "completedEpoch",      ty := .int, init := .int 1 },
          { name := "maxMutatedGpuEpoch",  ty := .int, init := .int 0 },
          { name := "explicitRemoves",     ty := .int, init := .int 0 },
          { name := "freeFills",           ty := .int, init := .int 0 },
          { name := "blindWiringSlices",   ty := .int, init := .int 0 },
          { name := "baseStarveErr",       ty := .int, init := .int 0 },
          { name := "floorRemoveErr",      ty := .int, init := .int 0 },
          { name := "inflightRemoveErr",   ty := .int, init := .int 0 },
          { name := "defeatedSemanticErr", ty := .int, init := .int 0 },
          { name := "sedimentMismatchErr", ty := .int, init := .int 0 },
          { name := "adaptiveOverCapErr",  ty := .int, init := .int 0 },
          { name := "sameCutChurnErr",     ty := .int, init := .int 0 },
          { name := "blindWiringErr",      ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_expert_base_core_and_ascent_dynamic_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND11-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1BaseCoreStarve : QntSpec :=
  mkMutant "neg1_nd11_base_core_starve" "attackBaseCoreStarve" "baseStarveErr"
    [ ("baseCoreCap", (v "capPerLayer").add (.int 4)) ]

def neg2FloorSlotRemove : QntSpec :=
  mkMutant "neg2_nd11_floor_slot_remove" "attackRemoveFloorSlot" "floorRemoveErr"

def neg3InflightSlotRemove : QntSpec :=
  mkMutant "neg3_nd11_inflight_slot_remove" "attackRemoveInflightSlot" "inflightRemoveErr"
    [ ("maxMutatedGpuEpoch", (v "completedEpoch").add (.int 1)) ]

def neg4DefeatedSemanticNeighbor : QntSpec :=
  mkMutant "neg4_nd11_defeated_semantic_neighbor" "attackDefeatedSemanticEdge" "defeatedSemanticErr"

def neg5SedimentMismatch : QntSpec :=
  mkMutant "neg5_nd11_sediment_mismatch" "attackSedimentDigestOrTenantMismatch" "sedimentMismatchErr"

def neg6AdaptiveOverCap : QntSpec :=
  mkMutant "neg6_nd11_adaptive_over_cap" "attackAdaptiveOverCap" "adaptiveOverCapErr"

def neg7SameCutChurn : QntSpec :=
  mkMutant "neg7_nd11_same_cut_churn" "attackSameCutChurn" "sameCutChurnErr"

def neg8BlindLinearWiring : QntSpec :=
  mkMutant "neg8_nd11_blind_linear_wiring" "attackBlindLinearWiring" "blindWiringErr"
    [ ("blindWiringSlices", .int 64) ]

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
    neg1BaseCoreStarve.vars = positiveSpec.vars ∧
    neg1BaseCoreStarve.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2FloorSlotRemove.vars = positiveSpec.vars ∧
    neg2FloorSlotRemove.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3InflightSlotRemove.vars = positiveSpec.vars ∧
    neg3InflightSlotRemove.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4DefeatedSemanticNeighbor.vars = positiveSpec.vars ∧
    neg4DefeatedSemanticNeighbor.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5SedimentMismatch.vars = positiveSpec.vars ∧
    neg5SedimentMismatch.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6AdaptiveOverCap.vars = positiveSpec.vars ∧
    neg6AdaptiveOverCap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7SameCutChurn.vars = positiveSpec.vars ∧
    neg7SameCutChurn.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8BlindLinearWiring.vars = positiveSpec.vars ∧
    neg8BlindLinearWiring.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_expert_base_core_and_ascent_dynamic_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsExpertBaseCoreAndAscentDynamicSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1BaseCoreStarve,
      neg2FloorSlotRemove,
      neg3InflightSlotRemove,
      neg4DefeatedSemanticNeighbor,
      neg5SedimentMismatch,
      neg6AdaptiveOverCap,
      neg7SameCutChurn,
      neg8BlindLinearWiring ]
  deltaBase := some "ics_expert_base_core_and_ascent_dynamic_base"

end Kontinuum.QuintProjection.IcsExpertBaseCoreAndAscentDynamic

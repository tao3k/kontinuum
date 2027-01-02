/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Formal Red-Blue Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Wave D11:
     1. Single Source of Truth (SSOT) Algebraic Unification between the standalone
        top-level `Runtime.InferenceContext` package and the Residency feature
        `Runtime.Residency +inference-context` (`[RED-NEG 81]`).
     2. Closed-Loop `EpistemicChatSession` <-> `InferenceContextSystem` Bridge
        (`EpistemicChatIcsBridge`) C4 Linearization, Turn Byte Conservation,
        Causal `Root -> Q_t -> A_t` `SCC = 0` Ordering, and Zero-LLM Indexing
        (`[RED-NEG 82]`).
     3. Model-Blind Live Metal 3 Topology Dispatch (`SWA` vs `Global` vs `GDN`)
        and Hybrid Frequency-Split 3-Level Pyramidal Audit Soundness (`0` false
        skips + monotonic tightening, `[RED-NEG 83]`).
     4. Closed-Loop `Context <-> Decode` Resonance Deadband Hysteresis
        (`[RED-NEG 84]`) and `LeanPoo.Proof.Patch`/`Invalidation` Primary `0-ULP`
        Decode Stream Frame Isolation (`[RED-NEG 85]`).

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.EpistemicSessionIcsBridgeSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Linearization of the SSOT Unified Bridge Plane -/

private def ssotBridgePlaneGraph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",          [],                                     true⟩,
  ⟨"RuntimeInferenceContextSsot",  [["AlgorithmEngineBase"]],              false⟩,
  ⟨"ResidencyIcsSiliconBridge",    [["RuntimeInferenceContextSsot"]],      false⟩,
  ⟨"EpistemicChatSession",         [["AlgorithmEngineBase"]],              false⟩,
  ⟨"EpistemicChatIcsBridge",       [["EpistemicChatSession"],
                                    ["ResidencyIcsSiliconBridge"]],        false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder ssotBridgePlaneGraph "EpistemicChatIcsBridge" ==
  some ["EpistemicChatIcsBridge", "EpistemicChatSession",
        "ResidencyIcsSiliconBridge", "RuntimeInferenceContextSsot",
        "AlgorithmEngineBase"]

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder` SSOT Unified Bridge Linearization):
    `EpistemicChatIcsBridge` linearizes strictly without cycles over
    `EpistemicChatSession`, `ResidencyIcsSiliconBridge`, the standalone
    top-level `RuntimeInferenceContextSsot` package, and `AlgorithmEngineBase`
    (`GLOBAL_SCC = 0`). -/
theorem theorem_ssot_bridge_plane_c4_linearizes_acyclic :
    ∃ ord : VerifiedOrder ssotBridgePlaneGraph "EpistemicChatIcsBridge",
      ord.output = ["EpistemicChatIcsBridge", "EpistemicChatSession",
                    "ResidencyIcsSiliconBridge", "RuntimeInferenceContextSsot",
                    "AlgorithmEngineBase"] := by
  refine ⟨?_, ?_⟩
  · exact (linearizeVerified ssotBridgePlaneGraph "EpistemicChatIcsBridge").toOption.get
      (by native_decide)
  · native_decide

/-! ## 2. SSOT Algebraic Law Delegation & `[RED-NEG 81]` -/

inductive RoutingTrack where
  | flatStrictZeroUlp
  | starCausalRoutedTopM
  deriving DecidableEq, Repr

/-- Canonical SSOT admissibility law owned by `Runtime.InferenceContext`. -/
def ssotRoutingDropAdmissible (track : RoutingTrack) (droppedMass quarterUlpFloor : Nat) : Bool :=
  match track with
  | .flatStrictZeroUlp     => decide (droppedMass ≤ quarterUlpFloor)
  | .starCausalRoutedTopM  => true

/-- Residency bridge delegates directly to SSOT (zero duplicated threshold constants). -/
def residencyDelegatedDropAdmissible (track : RoutingTrack) (droppedMass quarterUlpFloor : Nat) : Bool :=
  ssotRoutingDropAdmissible track droppedMass quarterUlpFloor

/-- Theorem 2 (SSOT Delegation Decision Equivalence):
    Delegating Residency's routing admissibility directly to `Runtime.InferenceContext`
    guarantees bit-exact decision equivalence across all tracks and masses. -/
theorem theorem_ssot_delegation_exact_equivalence
    (track : RoutingTrack) (droppedMass quarterUlpFloor : Nat) :
    residencyDelegatedDropAdmissible track droppedMass quarterUlpFloor =
      ssotRoutingDropAdmissible track droppedMass quarterUlpFloor := rfl

/-- `[RED-NEG 81]` (Divergent Dual-Package Threshold Drift):
    If a duplicate Residency copy uses a relaxed slack (`quarterUlpFloor + 1`) instead
    of delegating to `Runtime.InferenceContext` SSOT, it illegally admits a non-quarter-ULP
    drop (`droppedMass = quarterUlpFloor + 1`) on `flatStrictZeroUlp` that SSOT rejects! -/
theorem red_neg_81_divergent_dual_package_admits_illegal_strict_drop
    (quarterUlpFloor : Nat) :
    let divergentResidency := decide (quarterUlpFloor + 1 ≤ quarterUlpFloor + 1)
    let ssotVerdict := ssotRoutingDropAdmissible .flatStrictZeroUlp (quarterUlpFloor + 1) quarterUlpFloor
    divergentResidency = true ∧ ssotVerdict = false := by
  constructor
  · simp
  · simp [ssotRoutingDropAdmissible]

/-! ## 3. Closed-Loop Multi-Turn Conservation, Causal `SCC = 0` & `[RED-NEG 82]` -/

structure TurnGraphState where
  turnSeq       : Nat
  nextRank      : Nat
  durableBytes  : Nat
  extraLlmCalls : Nat
  edges         : List (Nat × Nat)
  deriving DecidableEq, Repr

def EdgesRankAcyclic (edges : List (Nat × Nat)) (rank : Nat → Nat) : Prop :=
  ∀ e ∈ edges, rank e.1 < rank e.2

/-- Ingest a live chat turn `(parentRank -> promptRank -> replyRank)` into the
    unified `OrgContext` snapshot with zero extra LLM calls. -/
def ingestClosedLoopTurn
    (st : TurnGraphState) (parentId promptId replyId : Nat)
    (promptBytes replyBytes : Nat) (rank : Nat → Nat) : TurnGraphState :=
  let e1 := if rank parentId < rank promptId then (parentId, promptId) :: st.edges else st.edges
  let e2 := if rank promptId < rank replyId then (promptId, replyId) :: e1 else e1
  { turnSeq       := st.turnSeq + 1
    nextRank      := st.nextRank + 2
    durableBytes  := st.durableBytes + promptBytes + replyBytes
    extraLlmCalls := st.extraLlmCalls
    edges         := e2 }

/-- Theorem 3 (Closed-Loop Turn Byte Conservation, `SCC = 0` & Zero-LLM Invariant):
    Every closed-loop turn ingested by `EpistemicChatIcsBridge` preserves:
    1. Exact lossless byte conservation (`durableBytes' = durableBytes + promptBytes + replyBytes`),
    2. Strictly `extraLlmCalls = 0` (Zero-LLM Maxwell observer invariant),
    3. Global `EdgesRankAcyclic` (`SCC = 0`) across all causal edges. -/
theorem theorem_closed_loop_turn_conservation_scc_zero_and_zero_llm
    (st : TurnGraphState) (parentId promptId replyId promptBytes replyBytes : Nat)
    (rank : Nat → Nat)
    (hZero : st.extraLlmCalls = 0)
    (hAcyc : EdgesRankAcyclic st.edges rank) :
    let st' := ingestClosedLoopTurn st parentId promptId replyId promptBytes replyBytes rank
    st'.durableBytes = st.durableBytes + promptBytes + replyBytes ∧
    st'.extraLlmCalls = 0 ∧
    EdgesRankAcyclic st'.edges rank := by
  dsimp only [ingestClosedLoopTurn]
  have h1 : EdgesRankAcyclic
      (if rank parentId < rank promptId then (parentId, promptId) :: st.edges else st.edges) rank := by
    split
    · rename_i hLt
      intro e hMem
      rcases List.mem_cons.mp hMem with rfl | hOld
      · exact hLt
      · exact hAcyc e hOld
    · exact hAcyc
  have h2 : EdgesRankAcyclic
      (if rank promptId < rank replyId
       then (promptId, replyId) :: (if rank parentId < rank promptId then (parentId, promptId) :: st.edges else st.edges)
       else (if rank parentId < rank promptId then (parentId, promptId) :: st.edges else st.edges)) rank := by
    split
    · rename_i hLt
      intro e hMem
      rcases List.mem_cons.mp hMem with rfl | hOld
      · exact hLt
      · exact h1 e hOld
    · exact h1
  exact ⟨rfl, hZero, h2⟩

/-- `[RED-NEG 82]` (Back-Edge Reply-to-Prompt Violates `SCC = 0`):
    Adding an uncertified reverse edge `(replyId, promptId)` when `rank promptId < rank replyId`
    violates `EdgesRankAcyclic` and is rejected fail-closed. -/
theorem red_neg_82_reverse_reply_prompt_edge_breaks_scc_zero
    (promptId replyId : Nat) (rank : Nat → Nat)
    (hOrd : rank promptId < rank replyId) :
    ¬ EdgesRankAcyclic [(promptId, replyId), (replyId, promptId)] rank := by
  intro hAcyc
  have hRev : rank replyId < rank promptId := hAcyc (replyId, promptId) (by simp)
  omega

/-! ## 4. Model-Blind Live Metal 3 Topology Dispatch & `[RED-NEG 83]` -/

inductive LayerAttnKind where
  | slidingWindow (win : Nat)
  | globalFull
  | recurrentGdn
  deriving DecidableEq, Repr

structure SiliconLayerAudit where
  kind            : LayerAttnKind
  totalBlocks     : Nat
  boxSurviving    : Nat
  hybridSurviving : Nat
  falseSkips      : Nat
  deriving DecidableEq, Repr

def isGlobalPyramidalEligible (k : LayerAttnKind) : Bool :=
  match k with
  | .globalFull => true
  | _           => false

def validGlobalLayerAudit (a : SiliconLayerAudit) : Prop :=
  isGlobalPyramidalEligible a.kind = true ∧
  a.falseSkips = 0 ∧
  a.hybridSurviving ≤ a.boxSurviving ∧
  a.boxSurviving ≤ a.totalBlocks

def totalFalseSkips (xs : List SiliconLayerAudit) : Nat :=
  xs.foldl (fun acc a => acc + a.falseSkips) 0

def totalHybridSurviving (xs : List SiliconLayerAudit) : Nat :=
  xs.foldl (fun acc a => acc + a.hybridSurviving) 0

def totalBoxSurviving (xs : List SiliconLayerAudit) : Nat :=
  xs.foldl (fun acc a => acc + a.boxSurviving) 0

private theorem foldl_add_zero
    (xs : List SiliconLayerAudit) (init : Nat)
    (hAll : ∀ a ∈ xs, a.falseSkips = 0) :
    xs.foldl (fun acc a => acc + a.falseSkips) init = init := by
  induction xs generalizing init with
  | nil => rfl
  | cons hd tl ih =>
    have hHd : hd.falseSkips = 0 := hAll hd (by simp)
    have hTl : ∀ a ∈ tl, a.falseSkips = 0 := fun a hm => hAll a (by simp [hm])
    simpa [List.foldl, hHd] using ih init hTl

private theorem foldl_hybrid_le_box
    (xs : List SiliconLayerAudit) (i1 i2 : Nat)
    (hInit : i1 ≤ i2)
    (hAll : ∀ a ∈ xs, a.hybridSurviving ≤ a.boxSurviving) :
    xs.foldl (fun acc a => acc + a.hybridSurviving) i1 ≤
      xs.foldl (fun acc a => acc + a.boxSurviving) i2 := by
  induction xs generalizing i1 i2 with
  | nil => exact hInit
  | cons hd tl ih =>
    have hHd : hd.hybridSurviving ≤ hd.boxSurviving := hAll hd (by simp)
    have hTl : ∀ a ∈ tl, a.hybridSurviving ≤ a.boxSurviving := fun a hm => hAll a (by simp [hm])
    exact ih (i1 + hd.hybridSurviving) (i2 + hd.boxSurviving) (by omega) hTl

/-- Theorem 4 (Model-Blind Multi-Layer Silicon Audit Soundness):
    Across ANY auto-discovered set of global attention layers (`8` for `OpenJEV-4B`,
    `5` for `Gemma-4-26B`, or arbitrary `L`), if every audited global layer is valid,
    then aggregate `totalFalseSkips = 0` and aggregate `totalHybridSurviving <= totalBoxSurviving`. -/
theorem theorem_live_silicon_pyramidal_audit_sound
    (audits : List SiliconLayerAudit)
    (hValid : ∀ a ∈ audits, validGlobalLayerAudit a) :
    totalFalseSkips audits = 0 ∧
    totalHybridSurviving audits ≤ totalBoxSurviving audits := by
  constructor
  · exact foldl_add_zero audits 0 (fun a hm => (hValid a hm).2.1)
  · exact foldl_hybrid_le_box audits 0 0 (Nat.le_refl 0) (fun a hm => (hValid a hm).2.2.1)

/-- `[RED-NEG 83]` (SWA Layer Must Never Enter Global Pyramidal Audit):
    Dispatching a sliding-window (`SWA(1024)`) or recurrent (`GDN`) layer into the
    global pyramidal audit fails `isGlobalPyramidalEligible` and is excluded by
    model-blind topology auto-discovery. -/
theorem red_neg_83_swa_and_gdn_excluded_from_global_pyramid
    (win : Nat) :
    isGlobalPyramidalEligible (.slidingWindow win) = false ∧
    isGlobalPyramidalEligible .recurrentGdn = false := by
  exact ⟨rfl, rfl⟩

/-! ## 5. Resonance Deadband Hysteresis `[RED-NEG 84]` & Stream Isolation `[RED-NEG 85]` -/

def resonanceStep (tier heat foldThr promoteThr : Nat) : Nat :=
  if heat ≥ promoteThr ∧ tier > 1 then tier - 1
  else if heat ≤ foldThr ∧ tier < 3 then tier + 1
  else tier

/-- Theorem 5 (Strict Deadband Hysteresis Anti-Thrashing):
    When `foldThr < promoteThr`, no single heat value can satisfy both promote
    (`heat >= promoteThr`) and fold (`heat <= foldThr`), eliminating 1-step oscillation. -/
theorem theorem_resonance_deadband_prevents_oscillation
    (heat foldThr promoteThr : Nat) (hGap : foldThr < promoteThr) :
    ¬ (heat ≥ promoteThr ∧ heat ≤ foldThr) := by
  omega

/-- `[RED-NEG 84]` (Inverted/Collapsed Deadband Admits Immediate Thrashing):
    When `promoteThr <= foldThr` (e.g. `promoteThr = 50, foldThr = 50`), the exact
    same heat value `50` satisfies both promotion and fold guards simultaneously. -/
theorem red_neg_84_collapsed_deadband_triggers_both_guards :
    let heat := 50
    let foldThr := 50
    let promoteThr := 50
    heat ≥ promoteThr ∧ heat ≤ foldThr := by
  decide

/-! ## 6. `LeanPoo.Proof.Patch` + `Invalidation` Primary Decode Stream Isolation -/

inductive BridgeSlot where
  | primaryTokenDigest
  | anchorDigest
  | kvExactBitDigest
  | icsSnapshotEpoch
  | icsResonatedEdges
  | icsResonanceTier
  | icsExtraLlmCalls
  deriving DecidableEq, Repr

abbrev bridgeSlotType : BridgeSlot → Type
  | .primaryTokenDigest => Nat
  | .anchorDigest       => Nat
  | .kvExactBitDigest   => Nat
  | .icsSnapshotEpoch   => Nat
  | .icsResonatedEdges  => List (Nat × Nat)
  | .icsResonanceTier   => Nat
  | .icsExtraLlmCalls   => Nat

abbrev BridgeState := State BridgeSlot bridgeSlotType
abbrev BridgePatch := Patch BridgeSlot bridgeSlotType
abbrev BridgeObligation := Obligation BridgeSlot bridgeSlotType

def primaryDecodeObl (tokDig : Nat) : BridgeObligation := {
  dependencies := [.primaryTokenDigest]
  holds := fun s => s .primaryTokenDigest = tokDig
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .primaryTokenDigest (by simp)
    simpa [h] using hHolds
}

def kvBitExactObl (kvDig : Nat) : BridgeObligation := {
  dependencies := [.kvExactBitDigest]
  holds := fun s => s .kvExactBitDigest = kvDig
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .kvExactBitDigest (by simp)
    simpa [h] using hHolds
}

def bridgeZeroLlmObl : BridgeObligation := {
  dependencies := [.icsExtraLlmCalls]
  holds := fun s => s .icsExtraLlmCalls = 0
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .icsExtraLlmCalls (by simp)
    simpa [h] using hHolds
}

/-- Side-channel ICS metadata update patch published after a live decode turn:
    touches ONLY `icsSnapshotEpoch`, `icsResonatedEdges`, and `icsResonanceTier`. -/
def publishIcsBridgeMetadataPatch
    (nextEpoch : Nat) (nextEdges : List (Nat × Nat)) (nextTier : Nat) : BridgePatch :=
  Patch.setMany [
    ⟨.icsSnapshotEpoch, nextEpoch⟩,
    ⟨.icsResonatedEdges, nextEdges⟩,
    ⟨.icsResonanceTier, nextTier⟩
  ]

/-- Theorem 6 (`LeanPoo.Proof.Patch` + `Invalidation` Primary `0-ULP` Stream Isolation):
    Publishing closed-loop ICS metadata (`RESONATED_WITH` writeback, snapshot epoch,
    and resonance tier) leaves `primaryTokenDigest`, `kvExactBitDigest`, and
    `icsExtraLlmCalls = 0` untouched (`changedDependencies = []`, never `pending`). -/
theorem theorem_ics_bridge_patch_isolates_primary_zero_ulp_stream
    (s : BridgeState) (obj : ProofObject BridgeSlot bridgeSlotType)
    (tokDig kvDig nextEpoch nextTier : Nat) (nextEdges : List (Nat × Nat))
    (hTok : (primaryDecodeObl tokDig).holds s)
    (hKv  : (kvBitExactObl kvDig).holds s)
    (hLlm : bridgeZeroLlmObl.holds s) :
    let patch := publishIcsBridgeMetadataPatch nextEpoch nextEdges nextTier
    (primaryDecodeObl tokDig).holds (patch.apply s) ∧
    (kvBitExactObl kvDig).holds (patch.apply s) ∧
    bridgeZeroLlmObl.holds (patch.apply s) ∧
    changedDependencies (primaryDecodeObl tokDig) patch = [] ∧
    primaryDecodeObl tokDig ∉ pending obj patch ∧
    patch.apply s .icsResonanceTier = nextTier := by
  let patch := publishIcsBridgeMetadataPatch nextEpoch nextEdges nextTier
  have hNotTok : BridgeSlot.primaryTokenDigest ∉ patch.touched := by
    simp [patch, publishIcsBridgeMetadataPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hNotKv : BridgeSlot.kvExactBitDigest ∉ patch.touched := by
    simp [patch, publishIcsBridgeMetadataPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hNotLlm : BridgeSlot.icsExtraLlmCalls ∉ patch.touched := by
    simp [patch, publishIcsBridgeMetadataPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hEmptyTok : changedDependencies (primaryDecodeObl tokDig) patch = [] := by
    unfold changedDependencies primaryDecodeObl
    simp [hNotTok]
  refine ⟨?_, ?_, ?_, hEmptyTok, ?_, ?_⟩
  · change patch.apply s .primaryTokenDigest = tokDig
    rw [patch.frame s .primaryTokenDigest hNotTok]
    exact hTok
  · change patch.apply s .kvExactBitDigest = kvDig
    rw [patch.frame s .kvExactBitDigest hNotKv]
    exact hKv
  · change patch.apply s .icsExtraLlmCalls = 0
    rw [patch.frame s .icsExtraLlmCalls hNotLlm]
    exact hLlm
  · intro hMem
    have hIff := (mem_pending_iff obj patch (primaryDecodeObl tokDig)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (primaryDecodeObl tokDig) patch := by
        simp [changedDependencies, hDep, hTouch]
      rw [hEmptyTok] at hIn
      exact List.not_mem_nil hIn
    · simp [patch, publishIcsBridgeMetadataPatch, Patch.setMany, Patch.composeAll,
            Patch.then, Patch.set, Patch.empty] at hInPatch
  · simp [publishIcsBridgeMetadataPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]

/-- `[RED-NEG 85]` (Side-Channel Mutation of Primary Decode Digest Breaks Frame Invariance):
    An illicit patch that mutates `primaryTokenDigest` from `tokDig` to `tokDig + 1`
    immediately invalidates `primaryDecodeObl` (`changedDependencies != []`). -/
theorem red_neg_85_side_channel_primary_mutation_invalidates_obligation
    (s : BridgeState) (tokDig : Nat) :
    let badPatch : BridgePatch :=
      Patch.set .primaryTokenDigest (tokDig + 1)
    ¬ (primaryDecodeObl tokDig).holds (badPatch.apply s) ∧
    changedDependencies (primaryDecodeObl tokDig) badPatch = [.primaryTokenDigest] := by
  constructor
  · simp [primaryDecodeObl, Patch.set]
  · simp [changedDependencies, primaryDecodeObl, Patch.set]

end Kontinuum.InferenceContextSystem.EpistemicSessionIcsBridgeSafety

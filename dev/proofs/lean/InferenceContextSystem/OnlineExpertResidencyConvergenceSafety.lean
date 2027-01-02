import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proofs for Online Multi-Turn Cold/Hot Expert Residency
Convergence (`OnlineExpertResidencyConvergenceSafety.lean`):
  1. Same-Cluster Zero-Churn Guard: follow-up turns resolving to the active
     canonical topic cluster strictly forbid dynamic slot eviction churn.
  2. Incoming-Protected Coldest-First Batched `:gerbil-ascent` Reclamation:
     single-session multi-layer stratified Datalog arbitration via injective
     `(layer, expert)` keys protects both Base-Core `[0..bcap-1]` and incoming
     cluster candidates while reclaiming strictly coldest dynamic victims.
  3. Cross-Cluster Dynamic Shift Aging & Responsive Online Promotion:
     monotone frequency halving strictly on dynamic slots `[bcap..cap-1]`
     preserves Base-Core anchors (`LeanPoo.Proof.Patch.frame`) and enforces
     GPU epoch quiescence (`vicGpuEpoch <= compEpoch`) for every replacement.
  4. Prefill-to-Decode Hot-Expert Handoff & Multi-Turn Cluster Continuity:
     bounded prefill-observed free-fill and quiesced dynamic promotion before
     Decode Wave 0, plus bounded tenant/slot/epoch-fenced cluster signature
     consolidation with anti-zombie tombstone respect.

Zero `sorry`, zero `axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.OnlineExpertResidencyConvergenceSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. Verified C4 Prototype Linearization Over Online Residency Mixins -/

private def residencyPolicyGraph : Graph := ⟨[
  ⟨"OnlineExpertResidencyPolicy", [], true⟩,
  ⟨"SameClusterRetainMixin",      [["OnlineExpertResidencyPolicy"]], false⟩,
  ⟨"ShiftDecayPromoteMixin",      [["OnlineExpertResidencyPolicy"]], false⟩,
  ⟨"PrefillDecodeHandoffMixin",   [["OnlineExpertResidencyPolicy"]], false⟩,
  ⟨"ClusterContinuityMixin",      [["OnlineExpertResidencyPolicy"]], false⟩,
  ⟨"AdaptiveOnlineResidency",
     [["SameClusterRetainMixin", "ShiftDecayPromoteMixin",
       "PrefillDecodeHandoffMixin", "ClusterContinuityMixin"]], false⟩
]⟩

private def adaptiveOnlineOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard adaptiveOnlineOrder residencyPolicyGraph "AdaptiveOnlineResidency" ==
  some ["AdaptiveOnlineResidency", "SameClusterRetainMixin",
        "ShiftDecayPromoteMixin", "PrefillDecodeHandoffMixin",
        "ClusterContinuityMixin", "OnlineExpertResidencyPolicy"]

/-- In any valid online-residency policy graph, `OnlineExpertResidencyPolicy`
    (`suffix = true`) remains protected at the suffix of the verified C4 linearization. -/
theorem adaptive_online_c4_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

/-! ## 2. Injective Multi-Layer Batched `:gerbil-ascent` Key Encoding -/

def batchedLayerExpertKey (layerIdx eid stride : Nat) : Nat :=
  layerIdx * stride + eid

def decodeBatchedLayer (key stride : Nat) : Nat :=
  key / stride

def decodeBatchedExpert (key stride : Nat) : Nat :=
  key % stride

theorem batched_key_roundtrip (li eid stride : Nat) (h : eid < stride) :
    decodeBatchedLayer (batchedLayerExpertKey li eid stride) stride = li ∧
    decodeBatchedExpert (batchedLayerExpertKey li eid stride) stride = eid := by
  unfold batchedLayerExpertKey decodeBatchedLayer decodeBatchedExpert
  have hs : 0 < stride := Nat.lt_of_le_of_lt (Nat.zero_le eid) h
  constructor
  · rw [Nat.mul_comm, Nat.mul_add_div hs, Nat.div_eq_of_lt h, Nat.add_zero]
  · rw [Nat.mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt h]

theorem batched_key_injective (l1 e1 l2 e2 stride : Nat)
    (he1 : e1 < stride) (he2 : e2 < stride)
    (heq : batchedLayerExpertKey l1 e1 stride = batchedLayerExpertKey l2 e2 stride) :
    l1 = l2 ∧ e1 = e2 := by
  have r1 := batched_key_roundtrip l1 e1 stride he1
  have r2 := batched_key_roundtrip l2 e2 stride he2
  constructor
  · rw [← r1.1, heq, r2.1]
  · rw [← r1.2, heq, r2.2]

/-! ## 3. Same-Cluster Zero-Churn Guard & Incoming-Protected Coldest-First Reclaim -/

def sameClusterReclaimAdmissible
    (prevTopicHash matchedCanonHash : Nat)
    (topicShiftFlag : Bool)
    (maxReclaimPerLayer : Nat) : Bool :=
  topicShiftFlag &&
  decide (prevTopicHash ≠ matchedCanonHash) &&
  decide (0 < maxReclaimPerLayer)

theorem same_cluster_forbids_reclaim (th : Nat) (sh : Bool) (mr : Nat) :
    sameClusterReclaimAdmissible th th sh mr = false := by
  unfold sameClusterReclaimAdmissible
  simp

theorem zero_budget_forbids_reclaim (p c : Nat) (sh : Bool) :
    sameClusterReclaimAdmissible p c sh 0 = false := by
  unfold sameClusterReclaimAdmissible
  simp

def dynamicVictimSlotAdmissible
    (slotIdx baseCap cap liveSlots : Nat)
    (isFloor isPinned isIncomingActive : Bool)
    (lastGpuEp compEp pinWaveEp nextWaveEp : Nat) : Bool :=
  decide (baseCap ≤ slotIdx) &&
  decide (slotIdx < cap) &&
  decide (0 < liveSlots) &&
  (!isFloor) &&
  (!isPinned) &&
  (!isIncomingActive) &&
  decide (lastGpuEp ≤ compEp) &&
  decide (pinWaveEp < nextWaveEp)

theorem dynamic_victim_protects_base_core
    (s bcap cap live : Nat) (fl pin inc : Bool) (lg ce pw nw : Nat)
    (h : dynamicVictimSlotAdmissible s bcap cap live fl pin inc lg ce pw nw = true) :
    bcap ≤ s ∧ s < cap ∧ inc = false ∧ lg ≤ ce ∧ pw < nw := by
  unfold dynamicVictimSlotAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1.1.1, h.1.1.1.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

def victimColderThan (fA tA fB tB : Nat) : Bool :=
  decide (fA < fB) || (decide (fA = fB) && decide (tA < tB))

theorem victim_colder_irreflexive (f t : Nat) :
    victimColderThan f t f t = false := by
  unfold victimColderThan
  simp

theorem victim_colder_asymmetric (fA tA fB tB : Nat)
    (h : victimColderThan fA tA fB tB = true) :
    victimColderThan fB tB fA tA = false := by
  unfold victimColderThan at *
  simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at h
  simp only [Bool.or_eq_false_iff, Bool.and_eq_false_iff, decide_eq_false_iff_not]
  omega

/-! ## 4. Cross-Cluster Dynamic Shift Decay & Base-Core Patch Frame Invariance -/

def dynamicShiftDecayFreq (freq shiftBits : Nat) : Nat :=
  let sb := min shiftBits 4
  let d  := freq >>> sb
  if d = 0 then 1 else d

theorem dynamic_shift_decay_positive (freq sb : Nat) :
    1 ≤ dynamicShiftDecayFreq freq sb := by
  unfold dynamicShiftDecayFreq
  dsimp only
  split
  · exact Nat.le_refl 1
  · rename_i hne
    exact Nat.pos_of_ne_zero hne

theorem dynamic_shift_decay_monotone_le (freq sb : Nat) (hpos : 1 ≤ freq) :
    dynamicShiftDecayFreq freq sb ≤ freq := by
  unfold dynamicShiftDecayFreq
  dsimp only
  have hshift : freq >>> min sb 4 ≤ freq := by
    rw [Nat.shiftRight_eq_div_pow]
    exact Nat.div_le_self freq (2 ^ min sb 4)
  split
  · exact hpos
  · exact hshift

inductive ResidencySlotKey where
  | baseCoreCap
  | baseCoreDigest
  | capPerLayer
  | dynamicFreqSum
  | shiftBoostWaves
  | shiftArmed
  deriving DecidableEq

def ResidencySlotVal : ResidencySlotKey → Type
  | .shiftArmed => Bool
  | _           => Nat

def shiftDecayPatch (newDynFreqSum boostWaves : Nat) (armed : Bool) :
    Patch ResidencySlotKey ResidencySlotVal :=
  Patch.then (Patch.set (Key := ResidencySlotKey) (Value := ResidencySlotVal) .dynamicFreqSum newDynFreqSum)
    (Patch.then (Patch.set (Key := ResidencySlotKey) (Value := ResidencySlotVal) .shiftBoostWaves boostWaves)
                (Patch.set (Key := ResidencySlotKey) (Value := ResidencySlotVal) .shiftArmed armed))

/-- `LeanPoo.Proof.Patch.frame` guarantees cross-cluster shift aging and boost arming
    preserve Base-Core cap, Base-Core digest, and UMA per-layer cap without aliasing. -/
theorem shift_decay_preserves_base_core_frame
    (st : (k : ResidencySlotKey) → ResidencySlotVal k)
    (nf bw : Nat) (armed : Bool) :
    (shiftDecayPatch nf bw armed).apply st .baseCoreCap = st .baseCoreCap ∧
    (shiftDecayPatch nf bw armed).apply st .baseCoreDigest = st .baseCoreDigest ∧
    (shiftDecayPatch nf bw armed).apply st .capPerLayer = st .capPerLayer := by
  refine ⟨?_, ?_, ?_⟩
  · apply (shiftDecayPatch nf bw armed).frame
    simp only [shiftDecayPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩
  · apply (shiftDecayPatch nf bw armed).frame
    simp only [shiftDecayPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩
  · apply (shiftDecayPatch nf bw armed).frame
    simp only [shiftDecayPatch, Patch.then, Patch.set, List.mem_append, List.mem_singleton, not_or]
    exact ⟨(by intro h; cases h), (by intro h; cases h), (by intro h; cases h)⟩

/-! ## 5. Responsive Online Post-Shift Promotion & Prefill-to-Decode Handoff -/

def onlineShiftPromoteAdmissible
    (isPrefill : Bool)
    (slotIdx baseCap cap : Nat)
    (layerProms maxLayerProms waveProms maxWaveProms : Nat)
    (decodeWaves minPersistWaves ghostFreq vicFreq effHyst : Nat)
    (vicGpuEp compEp vicPinEp nextWaveEp : Nat) : Bool :=
  (!isPrefill) &&
  decide (baseCap ≤ slotIdx) &&
  decide (slotIdx < cap) &&
  decide (layerProms < maxLayerProms) &&
  decide (waveProms < maxWaveProms) &&
  decide (minPersistWaves ≤ decodeWaves) &&
  decide (vicFreq + effHyst ≤ ghostFreq) &&
  decide (vicGpuEp ≤ compEp) &&
  decide (vicPinEp < nextWaveEp)

theorem online_shift_promote_preserves_safety
    (pf : Bool) (s bcap cap lp mlp wp mwp dw mpw gf vf hyst lg ce pw nw : Nat)
    (h : onlineShiftPromoteAdmissible pf s bcap cap lp mlp wp mwp dw mpw gf vf hyst lg ce pw nw = true) :
    pf = false ∧ bcap ≤ s ∧ s < cap ∧ lp < mlp ∧ wp < mwp ∧
    mpw ≤ dw ∧ vf + hyst ≤ gf ∧ lg ≤ ce ∧ pw < nw := by
  unfold onlineShiftPromoteAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1.1.1.1, h.1.1.1.1.1.1.1.2, h.1.1.1.1.1.1.2,
         h.1.1.1.1.1.2, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

def prefillHandoffSwapAdmissible
    (shiftArmed : Bool)
    (slotIdx baseCap cap : Nat)
    (swapsDone maxHandoffSwaps : Nat)
    (candPrefillHits minPrefillHits : Nat)
    (vicFreq maxVicFreq : Nat)
    (vicGpuEp compEp vicPinEp nextWaveEp : Nat) : Bool :=
  shiftArmed &&
  decide (baseCap ≤ slotIdx) &&
  decide (slotIdx < cap) &&
  decide (swapsDone < maxHandoffSwaps) &&
  decide (minPrefillHits ≤ candPrefillHits) &&
  decide (vicFreq ≤ maxVicFreq) &&
  decide (vicGpuEp ≤ compEp) &&
  decide (vicPinEp < nextWaveEp)

theorem prefill_handoff_swap_preserves_base_and_quiescence
    (arm : Bool) (s bcap cap sd mhs cph mph vf mvf lg ce pw nw : Nat)
    (h : prefillHandoffSwapAdmissible arm s bcap cap sd mhs cph mph vf mvf lg ce pw nw = true) :
    arm = true ∧ bcap ≤ s ∧ s < cap ∧ sd < mhs ∧ mph ≤ cph ∧ vf ≤ mvf ∧ lg ≤ ce ∧ pw < nw := by
  unfold prefillHandoffSwapAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1.1.1, h.1.1.1.1.1.1.2, h.1.1.1.1.1.2,
         h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

/-! ## 6. Bounded Multi-Turn Cluster Signature Consolidation -/

def clusterSignatureUnionLen (existingLen addedUnique maxSigHashes : Nat) : Nat :=
  min maxSigHashes (existingLen + addedUnique)

theorem cluster_signature_union_bounded (e a m : Nat) :
    clusterSignatureUnionLen e a m ≤ m := by
  unfold clusterSignatureUnionLen
  exact Nat.min_le_left m (e + a)

def clusterContinuityAdmissible
    (storedTenant reqTenant storedSlot reqSlot storedEpoch reqEpoch : Nat)
    (tombstoned : Bool)
    (jaccardQ16 threshQ16 : Nat) : Bool :=
  decide (storedTenant = reqTenant) &&
  decide (storedSlot = reqSlot) &&
  decide (storedEpoch = reqEpoch) &&
  (!tombstoned) &&
  decide (threshQ16 ≤ jaccardQ16)

theorem cluster_continuity_blocks_cross_tenant_and_zombie
    (st rt ss rs se re : Nat) (tb : Bool) (jq th : Nat)
    (h : clusterContinuityAdmissible st rt ss rs se re tb jq th = true) :
    st = rt ∧ ss = rs ∧ se = re ∧ tb = false ∧ th ≤ jq := by
  unfold clusterContinuityAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

/-! ## 7. Eight Constructive Refutations -/

theorem red_neg_1_same_cluster_reclaim_blocked :
    sameClusterReclaimAdmissible 777 777 true 8 = false := by decide

theorem red_neg_2_base_core_victim_blocked :
    dynamicVictimSlotAdmissible 4 10 27 27 false false false 5 5 4 6 = false := by decide

theorem red_neg_3_incoming_active_victim_blocked :
    dynamicVictimSlotAdmissible 12 10 27 27 false false true 5 5 4 6 = false := by decide

theorem red_neg_4_inflight_gpu_victim_blocked :
    dynamicVictimSlotAdmissible 12 10 27 27 false false false 6 5 4 6 = false := by decide

theorem red_neg_5_online_promote_base_core_blocked :
    onlineShiftPromoteAdmissible false 9 10 27 0 1 0 8 2 2 20 2 3 5 5 4 6 = false := by decide

theorem red_neg_6_prefill_handoff_over_budget_blocked :
    prefillHandoffSwapAdmissible true 14 10 27 4 4 8 2 4 6 5 5 4 6 = false := by decide

theorem red_neg_7_prefill_handoff_inflight_blocked :
    prefillHandoffSwapAdmissible true 14 10 27 0 4 8 2 4 6 6 5 4 6 = false := by decide

theorem red_neg_8_cross_tenant_or_zombie_continuity_blocked :
    clusterContinuityAdmissible 1 2 1 1 1 1 false 40000 16384 = false ∧
    clusterContinuityAdmissible 1 1 1 1 1 1 true  40000 16384 = false := by decide

end Kontinuum.InferenceContextSystem.OnlineExpertResidencyConvergenceSafety

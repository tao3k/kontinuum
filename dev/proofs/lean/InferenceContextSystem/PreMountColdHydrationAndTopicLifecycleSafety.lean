-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Verification of Engineering Rules & POO Policies `ND-12a..12d`:
-- Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclamation,
-- Free-Topic Live Chat Worker Automatic Expand/Remove, Deterministic
-- Universal Base-Core Calibration & Online Cross-Topic Stable-Core Promotion,
-- and Prefix-Pre-Advanced `M >= 3` Closed-Set Multi-Hole Coalescing
-- (`PreMountColdHydrationAndTopicLifecycleSafety.lean`).
--
-- Built directly on `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder` +
-- `LeanPoo.Proof.Patch`) so pre-mount reclamation, free-topic overlay shifts,
-- and cross-topic Base-Core promotions strictly preserve UMA residency caps
-- (`ΔSwapouts = 0`), immutable floor anchors, tenant/epoch fences, epoch
-- quiescence, and 64-bit hardware tree-mask bounds.
--
-- Strictly `0 sorry`, `0 axiom`, compiles cleanly under `-DwarningAsError=true`.

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

namespace Kontinuum.InferenceContextSystem.PreMountColdHydrationAndTopicLifecycleSafety
open LeanPoo.C4
open LeanPoo.Proof

def nd12Q16One              : Nat := 65536
def nd12MaxTreeNodes        : Nat := 64
def nd12MaxUnionShortlist   : Nat := 64
def nd12DefaultShiftThresh  : Nat := 13107  -- ~20% Jaccard overlap
def nd12DefaultNeighThresh  : Nat := 16384  -- 25% Jaccard overlap
def nd12DefaultMinPromo     : Nat := 3      -- >= 3 distinct scopes

/-! ## 1. `ND-12a`: Pre-Mount Zero-Eviction Cold Hydration & Departed-Cut Reclamation -/

/-- Admission guard for pre-mount zero-eviction cold hydration (`ND-12a`):
    runs AFTER causal-cut admission and BEFORE `%ensure-causal-cut-mounted!`
    executes prefill Layer 0, binding hydrated/semantic experts strictly into
    FREE dynamic slots `[B_base .. C_env - 1]` without evicting any resident slot. -/
def nd12PreMountHydrateAdmissible
    (cutAdmitted sameMountedCut tenantMatch epochMatch branchMatch defeated : Bool)
    (staleInCut baseCap capPerLayer liveBefore fillCount : Nat) : Bool :=
  cutAdmitted &&
  (!sameMountedCut) &&
  decide (staleInCut = 0) &&
  tenantMatch &&
  epochMatch &&
  branchMatch &&
  (!defeated) &&
  decide (baseCap ≤ capPerLayer) &&
  decide (liveBefore + fillCount ≤ capPerLayer)

/-- Admission guard for pre-mount departed-cut reclamation via `:gerbil-ascent`:
    strictly reclaims dynamic slots `slotIdx >= baseCap` not belonging to the
    incoming cut and not inflight on the GPU. -/
def nd12DepartedCutReclaimAdmissible
    (slotIdx baseCap capPerLayer floorCount prevCutDigest incomingCutDigest : Nat)
    (inIncomingCut inflight : Bool) : Bool :=
  decide (prevCutDigest ≠ 0) &&
  decide (prevCutDigest ≠ incomingCutDigest) &&
  decide (baseCap ≤ slotIdx) &&
  decide (slotIdx < capPerLayer) &&
  decide (floorCount ≤ slotIdx) &&
  (!inIncomingCut) &&
  (!inflight)

/-- Theorem `ND-12a.1`: Pre-mount hydration never overflows `C_env`, never fires on
    stale/defeated/cross-tenant/same-cut requests, and preserves `B_base <= C_env`. -/
theorem nd12_pre_mount_hydrate_sound
    (adm same ten ep br def_ : Bool) (st b c live fill : Nat)
    (h : nd12PreMountHydrateAdmissible adm same ten ep br def_ st b c live fill = true) :
    adm = true ∧ same = false ∧ st = 0 ∧ ten = true ∧ ep = true ∧
    br = true ∧ def_ = false ∧ b ≤ c ∧ live + fill ≤ c := by
  unfold nd12PreMountHydrateAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨ha, hs⟩, hst⟩, ht⟩, he⟩, hb⟩, hd⟩, hbc⟩, hl⟩
  exact ⟨ha, hs, hst, ht, he, hb, hd, hbc, hl⟩

/-- Theorem `ND-12a.2`: Departed-cut reclamation strictly protects Base-Core,
    floor anchors, incoming-cut experts, and inflight GPU slots. -/
theorem nd12_departed_cut_reclaim_sound
    (s b c fl prev inc : Nat) (inInc inf : Bool)
    (h : nd12DepartedCutReclaimAdmissible s b c fl prev inc inInc inf = true) :
    prev ≠ 0 ∧ prev ≠ inc ∧ b ≤ s ∧ s < c ∧ fl ≤ s ∧
    inInc = false ∧ inf = false := by
  unfold nd12DepartedCutReclaimAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨hp0, hne⟩, hbs⟩, hsc⟩, hfl⟩, hinc⟩, hinf⟩
  exact ⟨hp0, hne, hbs, hsc, hfl, hinc, hinf⟩

/-- `LeanPoo.Proof.Patch` frame model proving pre-mount departed-cut reclamation
    followed by zero-eviction free-fill mutates ONLY dynamic slots (`>= B_base`)
    and leaves every Base-Core slot (`< B_base`) bit-identical. -/
inductive PreMountSlot where
  | slot (idx : Nat)
  deriving DecidableEq

inductive PreMountVal where
  | empty
  | resident (eid : Nat)
  deriving DecidableEq

def nd12PreMountReclaimAndFillPatch
    (dynIdx : Nat) (incomingEid : Nat) :
    LeanPoo.Proof.Patch PreMountSlot (fun _ => PreMountVal) :=
  (LeanPoo.Proof.Patch.set (Key := PreMountSlot) (Value := fun _ => PreMountVal)
      (PreMountSlot.slot dynIdx) PreMountVal.empty).then
    (LeanPoo.Proof.Patch.set (Key := PreMountSlot) (Value := fun _ => PreMountVal)
      (PreMountSlot.slot dynIdx) (PreMountVal.resident incomingEid))

/-- Theorem `ND-12a.3` (`LeanPoo.Proof.Patch.frame`): Pre-mount reclaim + fill on any
    dynamic slot `dynIdx >= baseCap` preserves every Base-Core slot `baseIdx < baseCap`. -/
theorem nd12_pre_mount_patch_preserves_base_core
    (st : (k : PreMountSlot) → PreMountVal) (baseIdx dynIdx baseCap eid : Nat)
    (hbase : baseIdx < baseCap) (hdyn : baseCap ≤ dynIdx) :
    (nd12PreMountReclaimAndFillPatch dynIdx eid).apply st (PreMountSlot.slot baseIdx) =
      st (PreMountSlot.slot baseIdx) := by
  have hneq : PreMountSlot.slot baseIdx ≠ PreMountSlot.slot dynIdx := by
    intro h
    injection h with hEq
    omega
  apply (nd12PreMountReclaimAndFillPatch dynIdx eid).frame
  simp only [nd12PreMountReclaimAndFillPatch, LeanPoo.Proof.Patch.then,
             LeanPoo.Proof.Patch.set, List.mem_append, List.mem_singleton, not_or]
  exact ⟨hneq, hneq⟩

/-! ## 2. `ND-12b`: Free-Topic Live Chat Worker Lifecycle (Jaccard + Expand/Remove) -/

/-- Fixed-point Q16 Jaccard overlap between two normalized prompt topic signatures. -/
def nd12TopicJaccardQ16 (interCount unionCount : Nat) : Nat :=
  if unionCount = 0 then 0
  else Nat.min nd12Q16One ((interCount * nd12Q16One) / unionCount)

/-- Theorem `ND-12b.1`: Topic-signature Jaccard Q16 is always within `[0 .. 65536]`. -/
theorem nd12_jaccard_bounded (inter union_ : Nat) :
    nd12TopicJaccardQ16 inter union_ ≤ nd12Q16One := by
  unfold nd12TopicJaccardQ16
  split
  · exact Nat.zero_le _
  · exact Nat.min_le_left _ _

/-- Theorem `ND-12b.2`: Disjoint topic signatures always score `0`. -/
theorem nd12_jaccard_zero_disjoint (union_ : Nat) :
    nd12TopicJaccardQ16 0 union_ = 0 := by
  unfold nd12TopicJaccardQ16
  split
  · rfl
  · simp

/-- Theorem `ND-12b.3`: Identical non-empty topic signatures always score `65536` (`1.0`). -/
theorem nd12_jaccard_full_match (u : Nat) (hu : 0 < u) :
    nd12TopicJaccardQ16 u u = nd12Q16One := by
  unfold nd12TopicJaccardQ16
  have hne : u ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  rw [Nat.mul_div_cancel_left nd12Q16One hu]
  exact Nat.min_self nd12Q16One

/-- Automatic `:gerbil-ascent` topic-shift Remove guard (`ND-12b`):
    fires strictly on genuine topic departure within the same tenant & slot. -/
def nd12TopicShiftRemoveAdmissible
    (prevTopicHash currTopicHash savedLcpToks jaccardQ16 shiftThreshQ16 : Nat)
    (tenantMatch slotMatch : Bool) : Bool :=
  tenantMatch &&
  slotMatch &&
  decide (prevTopicHash ≠ 0) &&
  decide (prevTopicHash ≠ currTopicHash) &&
  (decide (savedLcpToks = 0) || decide (jaccardQ16 < shiftThreshQ16))

/-- Automatic topic-recall / semantic-neighbor Expand guard (`ND-12b`):
    strictly fenced by `(tenant, slot, epoch)` and bounded by free dynamic headroom. -/
def nd12TopicRecallExpandAdmissible
    (candTenant reqTenant candSlot reqSlot candEpoch liveEpoch jaccardQ16 neighThreshQ16 : Nat)
    (exactTopicMatch : Bool) (baseCap capPerLayer liveBefore : Nat) : Bool :=
  decide (candTenant = reqTenant) &&
  decide (candSlot = reqSlot) &&
  decide (candEpoch = liveEpoch) &&
  (exactTopicMatch || decide (neighThreshQ16 ≤ jaccardQ16)) &&
  decide (baseCap ≤ capPerLayer) &&
  decide (liveBefore < capPerLayer)

/-- Theorem `ND-12b.4`: Topic-shift Remove never crosses tenant/slot boundaries and
    never churns an identical topic. -/
theorem nd12_topic_shift_remove_sound
    (prev curr lcp jac thresh : Nat) (tm sm : Bool)
    (h : nd12TopicShiftRemoveAdmissible prev curr lcp jac thresh tm sm = true) :
    tm = true ∧ sm = true ∧ prev ≠ 0 ∧ prev ≠ curr ∧ (lcp = 0 ∨ jac < thresh) := by
  unfold nd12TopicShiftRemoveAdmissible at h
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨ht, hs⟩, hp⟩, hne⟩, hor⟩
  exact ⟨ht, hs, hp, hne, hor⟩

/-- Theorem `ND-12b.5`: Topic-recall Expand is strictly fenced by tenant/slot/epoch
    and guarantees `liveBefore + 1 <= capPerLayer` (zero UMA overflow). -/
theorem nd12_topic_recall_expand_sound
    (ct rt cs rs ce le jac nth b c live : Nat) (ex : Bool)
    (h : nd12TopicRecallExpandAdmissible ct rt cs rs ce le jac nth ex b c live = true) :
    ct = rt ∧ cs = rs ∧ ce = le ∧ (ex = true ∨ nth ≤ jac) ∧ b ≤ c ∧ live + 1 ≤ c := by
  unfold nd12TopicRecallExpandAdmissible at h
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨ht, hs⟩, he⟩, hm⟩, hbc⟩, hlt⟩
  exact ⟨ht, hs, he, hm, hbc, by omega⟩

/-! ## 3. `ND-12c`: Universal Base-Core Calibration & Online Cross-Topic Promotion -/

/-- Exact targeted `MADV_WILLNEED` slice-advise accounting on Base-Core warm start
    (both cold calibration and sediment-hydrated paths advise `2 * L * B_base` slices). -/
def nd12CalibrationAdviseExact (nLayers baseCap advisedSlices : Nat) : Bool :=
  decide (advisedSlices = 2 * nLayers * baseCap)

/-- Online cross-topic Base-Core promotion guard (`ND-12c`):
    promotes an expert observed across `>= minPromoScopes` distinct scopes into
    a non-floor Base-Core slot `[floorCount .. baseCap - 1]` with strictly higher
    cross-topic stability, epoch quiescence, and strict tenant/model-digest match. -/
def nd12BaseCorePromotionAdmissible
    (distinctScopes minPromoScopes slotIdx floorCount baseCap capPerLayer
     candStability victimStability lastGpuEpoch completedEpoch pinnedWave nextWave : Nat)
    (tenantMatch digestMatch : Bool) : Bool :=
  tenantMatch &&
  digestMatch &&
  decide (0 < minPromoScopes) &&
  decide (minPromoScopes ≤ distinctScopes) &&
  decide (floorCount ≤ slotIdx) &&
  decide (slotIdx < baseCap) &&
  decide (baseCap ≤ capPerLayer) &&
  decide (victimStability < candStability) &&
  decide (lastGpuEpoch ≤ completedEpoch) &&
  decide (pinnedWave < nextWave)

/-- Theorem `ND-12c.1`: Online Base-Core promotion strictly protects floor anchors,
    stays inside `[floorCount .. B_base - 1]`, guarantees strict stability ascent,
    and respects GPU epoch quiescence. -/
theorem nd12_base_core_promotion_sound
    (ds mp s fl b c cs vs lg ce pw nw : Nat) (tm dm : Bool)
    (h : nd12BaseCorePromotionAdmissible ds mp s fl b c cs vs lg ce pw nw tm dm = true) :
    tm = true ∧ dm = true ∧ mp ≤ ds ∧ fl ≤ s ∧ s < b ∧ b ≤ c ∧
    vs < cs ∧ lg ≤ ce ∧ pw < nw := by
  unfold nd12BaseCorePromotionAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨ht, hd⟩, _hmp0⟩, hds⟩, hfl⟩, hsb⟩, hbc⟩, hst⟩, hlg⟩, hpw⟩
  exact ⟨ht, hd, hds, hfl, hsb, hbc, hst, hlg, hpw⟩

/-- Executable `LeanPoo.C4.VerifiedOrder` graph for `ND-12` free-topic lifecycle:
    `TopicLifecycleOverlay` extends `BaseCoreProfile` (`suffix = true`) which extends
    `FloorAnchorProfile` (`suffix = true`). -/
private def nd12TopicLifecycleGraph : Graph := ⟨[
  ⟨"FloorAnchorProfile", [], true⟩,
  ⟨"BaseCoreProfile", [["FloorAnchorProfile"]], true⟩,
  ⟨"TopicRecallOverlay", [["BaseCoreProfile"]], false⟩,
  ⟨"TopicLifecycleOverlay", [["TopicRecallOverlay"]], false⟩
]⟩

private def nd12TopicOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard nd12TopicOrder nd12TopicLifecycleGraph "TopicLifecycleOverlay" ==
  some ["TopicLifecycleOverlay", "TopicRecallOverlay", "BaseCoreProfile", "FloorAnchorProfile"]

/-- Theorem `ND-12c.2` (`LeanPoo.C4.VerifiedOrder`): In any valid topic-lifecycle
    overlay graph, `BaseCoreProfile` (`suffix = true`) remains protected at the tail. -/
theorem nd12_topic_overlay_c4_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

/-! ## 4. `ND-12d`: Prefix-Pre-Advanced `M >= 3` Closed-Set Multi-Hole Coalescing -/

/-- Admission guard for `ND-12d` prefix-pre-advanced closed-set tree coalescing:
    when `M >= 3` independent pure-Attn/MoE holes exceed 64 nodes with their
    shared prefix (`pLen + sumSuf > 64`) yet fit the 64-bit hardware tree mask
    after pre-advancing `P[0 .. pLen - 2]` (`1 + sumSuf <= 64`), collapse
    `M` waves into `2` waves (`1` prefix prefill + `1` tree shortlist wave). -/
def nd12PrefixPreadvanceCoalesceAdmissible
    (nHoles sharedPrefixLen sumSuffixLen unionToks pos0 maxSeq staleInCut : Nat)
    (hasRec hasPle : Bool) : Bool :=
  decide (3 ≤ nHoles) &&
  decide (2 ≤ sharedPrefixLen) &&
  decide (nd12MaxTreeNodes < sharedPrefixLen + sumSuffixLen) &&
  decide (1 + sumSuffixLen ≤ nd12MaxTreeNodes) &&
  decide (2 ≤ unionToks) &&
  decide (unionToks ≤ nd12MaxUnionShortlist) &&
  decide (pos0 + sharedPrefixLen + sumSuffixLen < maxSeq) &&
  decide (staleInCut = 0) &&
  (!hasRec) &&
  (!hasPle)

def nd12PrefixPreadvanceWavesSaved (nHoles : Nat) : Nat :=
  if 2 ≤ nHoles then nHoles - 2 else 0

/-- Theorem `ND-12d.1`: Admitted prefix-pre-advance coalescing strictly saves at
    least `1` GPU wave (`2 < M`), fits inside the 64-bit hardware ancestor mask
    (`1 + sumSuf <= 64`), preserves KV bounds, and requires clean non-recurrent cuts. -/
theorem nd12_prefix_preadvance_sound
    (m plen ssuf ut pos0 mseq st : Nat) (hrec hple : Bool)
    (h : nd12PrefixPreadvanceCoalesceAdmissible m plen ssuf ut pos0 mseq st hrec hple = true) :
    2 < m ∧ 1 ≤ nd12PrefixPreadvanceWavesSaved m ∧
    1 + ssuf ≤ nd12MaxTreeNodes ∧
    pos0 + (plen - 1) + (1 + ssuf) < mseq ∧
    st = 0 ∧ hrec = false ∧ hple = false := by
  unfold nd12PrefixPreadvanceCoalesceAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨⟨⟨⟨hm, hp⟩, _hov⟩, hfit⟩, _hu2⟩, _hu64⟩, hseq⟩, hst⟩, hnr⟩, hnp⟩
  refine ⟨by omega, ?_, hfit, by omega, hst, hnr, hnp⟩
  unfold nd12PrefixPreadvanceWavesSaved
  have h2m : 2 ≤ m := by omega
  simp only [h2m, ↓reduceIte]
  omega

/-! ## 5. 8 Constructive Adversarial Refutations (`RED-NEG-ND12-1..8`) -/

/-- `RED-NEG-ND12-1`: Stale causal cut (`staleInCut = 1`) fails closed out of pre-mount hydration. -/
theorem red_neg_nd12_1_stale_pre_mount_rejected :
    nd12PreMountHydrateAdmissible true false true true true false 1 11 29 11 4 = false := by
  decide

/-- `RED-NEG-ND12-2`: Pre-mount hydration overflowing UMA cap `C_env` fails closed. -/
theorem red_neg_nd12_2_pre_mount_uma_overflow_rejected :
    nd12PreMountHydrateAdmissible true false true true true false 0 11 29 26 4 = false := by
  decide

/-- `RED-NEG-ND12-3`: Departed-cut reclaim touching Base-Core (`slotIdx = 10 < 11`) fails closed. -/
theorem red_neg_nd12_3_reclaim_base_core_rejected :
    nd12DepartedCutReclaimAdmissible 10 11 29 4 101 202 false false = false := by
  decide

/-- `RED-NEG-ND12-4`: Departed-cut reclaim targeting incoming-cut expert fails closed. -/
theorem red_neg_nd12_4_reclaim_incoming_expert_rejected :
    nd12DepartedCutReclaimAdmissible 15 11 29 4 101 202 true false = false := by
  decide

/-- `RED-NEG-ND12-5`: Cross-tenant free-topic recall (`tenant 10 != 20`) fails closed. -/
theorem red_neg_nd12_5_cross_tenant_topic_recall_rejected :
    nd12TopicRecallExpandAdmissible 10 20 1 1 1 1 65536 16384 true 11 29 15 = false := by
  decide

/-- `RED-NEG-ND12-6`: Topic-shift Remove on identical topic (`prev = curr`) fails closed. -/
theorem red_neg_nd12_6_same_topic_remove_rejected :
    nd12TopicShiftRemoveAdmissible 777 777 0 0 13107 true true = false := by
  decide

/-- `RED-NEG-ND12-7`: Base-Core promotion targeting immutable floor anchor (`slotIdx = 2 < 4`) fails closed. -/
theorem red_neg_nd12_7_promote_into_floor_rejected :
    nd12BaseCorePromotionAdmissible 5 3 2 4 11 29 10 2 5 6 4 6 true true = false := by
  decide

/-- `RED-NEG-ND12-8`: Prefix-preadvance coalescing with `M = 2` (no wave saving) or
    `1 + sumSuf = 65 > 64` (u64 mask overflow) fails closed. -/
theorem red_neg_nd12_8_preadvance_invalid_rejected :
    nd12PrefixPreadvanceCoalesceAdmissible 2 12 56 6 512 4096 0 false false = false ∧
    nd12PrefixPreadvanceCoalesceAdmissible 3 12 64 6 512 4096 0 false false = false := by
  decide

end Kontinuum.InferenceContextSystem.PreMountColdHydrationAndTopicLifecycleSafety

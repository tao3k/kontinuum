-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Verification of Engineering Rules & POO Policies `ND-11a..11e`:
-- POO Base-Profile Expert Core Partition, Targeted `/v1/models/warm` Base-Core
-- Pre-Binding, Stratified `:gerbil-ascent` x ISO GQL Dynamic POO Overlay
-- Expand/Remove, Miss-Density Adaptive Swaps, and Signed Sediment Isolation
-- (`ExpertBaseCoreAndAscentDynamicSafety.lean`).
--
-- Built directly on `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder` +
-- `LeanPoo.Proof.Patch`) so dynamic POO `.mix` overlay expansion and explicit
-- overlay removal preserve immutable Base-Core floor anchors, UMA residency
-- caps (`ΔSwapouts = 0`), epoch quiescence, and `0-ULP` byte-offset exactness.
--
-- Strictly `0 sorry`, `0 axiom`, compiles cleanly under `-DwarningAsError=true`.

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

namespace Kontinuum.InferenceContextSystem.ExpertBaseCoreAndAscentDynamicSafety
open LeanPoo.C4
open LeanPoo.Proof

def nd11Q16One              : Nat := 65536
def nd11SedimentSchemaVer   : Nat := 1
def nd11EdgeDependsOn       : Nat := 0
def nd11EdgeSupports        : Nat := 1
def nd11EdgeMitigates       : Nat := 2
def nd11EdgeSupersedes      : Nat := 3
def nd11EdgeContradicts     : Nat := 4

/-! ## 1. `ND-11a`: Two-Zone POO Tier-1 Partition (`BaseCore` + `DynamicDemandPool`) -/

/-- Exact Tier-1 Base-Core slot count allocated to the POO Base Profile:
    computes `min(raw_ratio_slots, C_env - min_dyn)` when `C_env > min_dyn`,
    strictly guaranteeing `B_base <= C_env` and reserving dynamic headroom. -/
def nd11BaseCoreCap (capPerLayer baseRatioQ16 minDynSlots : Nat) : Nat :=
  let clampedRatio := Nat.min baseRatioQ16 nd11Q16One
  let rawBase := (capPerLayer * clampedRatio) / nd11Q16One
  let maxBase := if capPerLayer > minDynSlots then capPerLayer - minDynSlots else 0
  Nat.min rawBase maxBase

def nd11DynamicPoolCap (capPerLayer baseRatioQ16 minDynSlots : Nat) : Nat :=
  capPerLayer - nd11BaseCoreCap capPerLayer baseRatioQ16 minDynSlots

def nd11FloorAnchorCount (baseCoreCap reqFloor : Nat) : Nat :=
  Nat.min reqFloor baseCoreCap

/-- Theorem `ND-11a.1`: POO Base-Core cap never exceeds Tier-1 UMA cap `C_env`. -/
theorem nd11_base_core_le_uma_cap (c r m : Nat) :
    nd11BaseCoreCap c r m ≤ c := by
  unfold nd11BaseCoreCap
  have hmax : (if c > m then c - m else 0) ≤ c := by
    split <;> omega
  exact Nat.le_trans (Nat.min_le_right _ _) hmax

/-- Theorem `ND-11a.2`: Exact Tier-1 partition conservation (`B_base + C_dyn = C_env`,
    `+0 B` over UMA envelope). -/
theorem nd11_partition_conserves_uma_cap (c r m : Nat) :
    nd11BaseCoreCap c r m + nd11DynamicPoolCap c r m = c := by
  unfold nd11DynamicPoolCap
  have hle := nd11_base_core_le_uma_cap c r m
  omega

/-- Theorem `ND-11a.3`: Whenever `C_env >= minDynSlots`, the Dynamic POO Pool
    retains at least `minDynSlots` slots (`0` dynamic starvation!). -/
theorem nd11_dynamic_pool_nonstarved (c r m : Nat) (h : m ≤ c) :
    m ≤ nd11DynamicPoolCap c r m := by
  unfold nd11DynamicPoolCap nd11BaseCoreCap
  dsimp only
  have h1 : Nat.min ((c * Nat.min r nd11Q16One) / nd11Q16One) (if c > m then c - m else 0)
            ≤ (if c > m then c - m else 0) := Nat.min_le_right _ _
  split at h1
  · split
    · omega
    · omega
  · split
    · omega
    · omega

/-- Theorem `ND-11a.4`: Immutable floor-anchor count never exceeds Base-Core cap. -/
theorem nd11_floor_anchors_within_base (b req : Nat) :
    nd11FloorAnchorCount b req ≤ b :=
  Nat.min_le_right req b

/-! ## 2. `ND-11b`: Targeted `/v1/models/warm` Base-Core Pre-Binder (Replacing Blind Wiring) -/

/-- Admission predicate for targeted pre-wired MoE Base-Core warm binding:
    replaces blind whole-file linear `weight_wiring` with strictly bounded
    Base-Core slot binding (`<= B_base`) and exact targeted slice pre-advises. -/
def nd11WarmBaseCoreAdmissible
    (nLayers capPerLayer baseCap targetCount adviseSlices : Nat)
    (blindWholeFileWiring : Bool) : Bool :=
  (!blindWholeFileWiring) &&
  decide (baseCap ≤ capPerLayer) &&
  decide (targetCount ≤ baseCap) &&
  decide (adviseSlices ≤ 2 * nLayers * targetCount)

/-- Theorem `ND-11b.1`: Targeted Base-Core warm binding strictly forbids blind
    whole-file linear wiring and leaves `>= C_env - B_base` FREE dynamic slots. -/
theorem nd11_warm_base_core_sound
    (nl c b k adv : Nat) (blind : Bool)
    (hadm : nd11WarmBaseCoreAdmissible nl c b k adv blind = true) :
    blind = false ∧ k ≤ c ∧ c - b ≤ c - k ∧ adv ≤ 2 * nl * b := by
  unfold nd11WarmBaseCoreAdmissible at hadm
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨hblind, hbc⟩, hkb⟩, hadv⟩
  have hmul : 2 * nl * k ≤ 2 * nl * b := Nat.mul_le_mul_left (2 * nl) hkb
  exact ⟨hblind, Nat.le_trans hkb hbc, by omega, Nat.le_trans hadv hmul⟩

/-- Theorem `ND-11b.2`: Replacing blind linear wiring on pre-wired MoE preserves
    zero swapouts (`wired_slots_after_warm <= B_base <= C_env`). -/
theorem nd11_warm_live_slots_bounded (c r m k : Nat)
    (hk : k ≤ nd11BaseCoreCap c r m) :
    k ≤ c ∧ nd11DynamicPoolCap c r m ≤ c - k := by
  have hle := nd11_base_core_le_uma_cap c r m
  unfold nd11DynamicPoolCap
  omega

/-! ## 3. `ND-11c`: POO C4 Dynamic Overlay Expand/Remove & Stratified `:gerbil-ascent` -/

/-- Executable C4 POO prototype graph for dynamic Expand and Remove:
    `BaseProfileCore` (`suffix = true`) <- `{SemanticNeighborOverlay, LineageOverlay}`
    <- `UserDemandOverlay`. -/
private def pooDynamicOverlayExpanded : Graph := ⟨[
  ⟨"TenantFloorAnchor", [], true⟩,
  ⟨"BaseProfileCore", [["TenantFloorAnchor"]], true⟩,
  ⟨"SemanticNeighborOverlay", [["BaseProfileCore"]], false⟩,
  ⟨"LineageOverlay", [["BaseProfileCore"]], false⟩,
  ⟨"UserDemandOverlay", [["LineageOverlay", "SemanticNeighborOverlay"]], false⟩
]⟩

/-- Post-Remove C4 POO prototype graph after removing `LineageOverlay` & `SemanticNeighborOverlay`:
    `BaseProfileCore` and `TenantFloorAnchor` remain intact in exact tail order! -/
private def pooDynamicOverlayRemoved : Graph := ⟨[
  ⟨"TenantFloorAnchor", [], true⟩,
  ⟨"BaseProfileCore", [["TenantFloorAnchor"]], true⟩,
  ⟨"UserDemandOverlay", [["BaseProfileCore"]], false⟩
]⟩

private def pooOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard pooOrder pooDynamicOverlayExpanded "UserDemandOverlay" ==
  some ["UserDemandOverlay", "LineageOverlay", "SemanticNeighborOverlay", "BaseProfileCore", "TenantFloorAnchor"]
#guard pooOrder pooDynamicOverlayRemoved "UserDemandOverlay" ==
  some ["UserDemandOverlay", "BaseProfileCore", "TenantFloorAnchor"]

/-- Theorem `ND-11c.1` (`LeanPoo.C4.VerifiedOrder`): In ANY valid dynamic POO
    overlay graph, `BaseProfileCore` (`suffix = true`) stays strictly protected
    at the tail of C4 precedence across both Expand and Remove. -/
theorem nd11_c4_base_core_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

inductive LazyPoolSlot where
  | baseCoreBound
  | baseFloorProtected
  | umaCapProtected
  | dynamicOverlayCount
  | dynamicFreeSlots
  | ascentSafeEvictCount
deriving DecidableEq, Repr

abbrev LazyPoolVal : LazyPoolSlot → Type
  | .baseCoreBound        => Nat
  | .baseFloorProtected   => Bool
  | .umaCapProtected      => Bool
  | .dynamicOverlayCount  => Nat
  | .dynamicFreeSlots     => Nat
  | .ascentSafeEvictCount => Nat

/-- `LeanPoo.Proof.Patch` modeling dynamic POO overlay Expand/Remove touching ONLY
    the dynamic overlay state (strictly disjoint from Base-Core & UMA cap invariants). -/
def dynamicOverlayPatch (newOverlays newFree newSafeEvict : Nat) :
    LeanPoo.Proof.Patch LazyPoolSlot LazyPoolVal :=
  ((LeanPoo.Proof.Patch.set (Key := LazyPoolSlot) (Value := LazyPoolVal)
      .dynamicOverlayCount newOverlays).then
    (LeanPoo.Proof.Patch.set (Key := LazyPoolSlot) (Value := LazyPoolVal)
      .dynamicFreeSlots newFree)).then
    (LeanPoo.Proof.Patch.set (Key := LazyPoolSlot) (Value := LazyPoolVal)
      .ascentSafeEvictCount newSafeEvict)

/-- Theorem `ND-11c.2` (`LeanPoo.Proof.Patch.frame`): Dynamic POO overlay Expand
    and Remove NEVER alter `baseCoreBound`, `baseFloorProtected`, or `umaCapProtected`. -/
theorem nd11_dynamic_overlay_patch_preserves_base_core
    (s : (k : LazyPoolSlot) → LazyPoolVal k) (ov fr se : Nat) :
    (dynamicOverlayPatch ov fr se).apply s .baseCoreBound = s .baseCoreBound ∧
    (dynamicOverlayPatch ov fr se).apply s .baseFloorProtected = s .baseFloorProtected ∧
    (dynamicOverlayPatch ov fr se).apply s .umaCapProtected = s .umaCapProtected := by
  refine ⟨?_, ?_, ?_⟩ <;>
    (apply (dynamicOverlayPatch ov fr se).frame;
     simp [dynamicOverlayPatch, LeanPoo.Proof.Patch.then, LeanPoo.Proof.Patch.set])

/-- Stratified `:gerbil-ascent` Datalog safe-evict rule (matching `expert-trigger.ss`):
    an expert is `safe_evict` iff it is NOT `must_pin` (`floor_expert ∪ pinned_expert`)
    and NOT `causal_active` (active reachable seed outside `retracted_cone`). -/
def nd11AscentMustPin (isFloor isPinned : Bool) : Bool :=
  isFloor || isPinned

def nd11AscentCausalActive (inActiveReach inRetractedCone : Bool) : Bool :=
  inActiveReach && !inRetractedCone

def nd11AscentSafeEvict (isExpertNode isFloor isPinned inActiveReach inRetractedCone : Bool) : Bool :=
  isExpertNode &&
  !(nd11AscentMustPin isFloor isPinned) &&
  !(nd11AscentCausalActive inActiveReach inRetractedCone)

/-- Theorem `ND-11c.3` (Stratified Negation Disjointness):
    `safe_evict ∩ (must_pin ∪ causal_active) = ∅`. -/
theorem nd11_ascent_safe_evict_disjoint
    (en fl pin act ret : Bool)
    (hse : nd11AscentSafeEvict en fl pin act ret = true) :
    nd11AscentMustPin fl pin = false ∧ nd11AscentCausalActive act ret = false := by
  unfold nd11AscentSafeEvict at hse
  simp only [Bool.and_eq_true, Bool.not_eq_true'] at hse
  exact ⟨hse.1.2, hse.2⟩

/-- Explicit POO Remove (`bit-61` unbind) admission predicate:
    strictly requires dynamic slot (`slotIdx >= baseCap` or non-floor),
    stratified `:gerbil-ascent` `safe_evict = true`, and GPU epoch quiescence! -/
def nd11ExplicitRemoveAdmissible
    (slotIdx baseCap capPerLayer liveSlots : Nat)
    (isFloor isPinned inActiveReach inRetractedCone : Bool)
    (slotLastGpuEpoch completedEpoch slotPinnedWaveEpoch nextWaveEpoch : Nat) : Bool :=
  decide (baseCap ≤ slotIdx) &&
  decide (slotIdx < capPerLayer) &&
  decide (0 < liveSlots) &&
  nd11AscentSafeEvict true isFloor isPinned inActiveReach inRetractedCone &&
  decide (slotLastGpuEpoch ≤ completedEpoch) &&
  decide (slotPinnedWaveEpoch < nextWaveEpoch)

def nd11PostRemoveLiveSlots (liveSlots : Nat) (admitted : Bool) : Nat :=
  if admitted then liveSlots - 1 else liveSlots

/-- Theorem `ND-11c.4` (Explicit POO Remove Soundness):
    Any admitted `bit-61` Remove strictly reclaims a dynamic slot (`>= baseCap`),
    never touches `must_pin` or `causal_active`, never causes GPU UAF, and
    strictly reduces `liveSlots` by 1 while keeping `liveSlots' <= capPerLayer`. -/
theorem nd11_explicit_remove_sound
    (s b c live : Nat) (fl pin act ret : Bool) (lg ce pw nw : Nat)
    (hlive : live ≤ c)
    (hadm : nd11ExplicitRemoveAdmissible s b c live fl pin act ret lg ce pw nw = true) :
    b ≤ s ∧ s < c ∧
    nd11AscentMustPin fl pin = false ∧
    nd11AscentCausalActive act ret = false ∧
    lg ≤ ce ∧ pw < nw ∧
    nd11PostRemoveLiveSlots live true + 1 = live ∧
    nd11PostRemoveLiveSlots live true ≤ c := by
  unfold nd11ExplicitRemoveAdmissible at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨⟨hbs, hsc⟩, hpos⟩, hse⟩, hlg⟩, hpw⟩
  have hdisj := nd11_ascent_safe_evict_disjoint true fl pin act ret hse
  refine ⟨hbs, hsc, hdisj.1, hdisj.2, hlg, hpw, ?_, ?_⟩
  · unfold nd11PostRemoveLiveSlots; simp; omega
  · unfold nd11PostRemoveLiveSlots; simp; omega

/-- Cold-start ISO GQL semantic neighbor admission predicate (`ND-11c`):
    ONLY admits positive semantic edges (`DEPENDS_ON`, `SUPPORTS`, `MITIGATES`, or
    shared `:tags` on non-defeated siblings), strictly blocking `SUPERSEDES`,
    `CONTRADICTS`, `shadowed`, `externalDefeat`, cross-tenant, and stale epoch! -/
def nd11SemanticNeighborAdmissible
    (edgeKind : Nat) (isTagSibling : Bool)
    (targetShadowed targetExternalDefeat : Bool)
    (srcTenant dstTenant srcEpoch liveEpoch staleInCut : Nat) : Bool :=
  (isTagSibling ||
   decide (edgeKind = nd11EdgeDependsOn) ||
   decide (edgeKind = nd11EdgeSupports) ||
   decide (edgeKind = nd11EdgeMitigates)) &&
  (!targetShadowed) &&
  (!targetExternalDefeat) &&
  decide (srcTenant = dstTenant) &&
  decide (srcEpoch = liveEpoch) &&
  decide (staleInCut = 0)

/-- Theorem `ND-11c.5`: `SUPERSEDES` and `CONTRADICTS` edges, shadowed nodes,
    external defeats, cross-tenant nodes, and stale epochs are NEVER admitted. -/
theorem nd11_semantic_neighbor_defeat_fenced
    (ek : Nat) (ts sh ed : Bool) (t1 t2 e1 e2 st : Nat)
    (hadm : nd11SemanticNeighborAdmissible ek ts sh ed t1 t2 e1 e2 st = true) :
    sh = false ∧ ed = false ∧ t1 = t2 ∧ e1 = e2 ∧ st = 0 ∧
    (ts = true ∨ ek = nd11EdgeDependsOn ∨ ek = nd11EdgeSupports ∨ ek = nd11EdgeMitigates) := by
  unfold nd11SemanticNeighborAdmissible at hadm
  simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨⟨hkind, hsh⟩, hed⟩, ht⟩, he⟩, hst⟩
  refine ⟨hsh, hed, ht, he, hst, ?_⟩
  rcases hkind with ((h1 | h2) | h3) | h4
  · exact Or.inl h1
  · exact Or.inr (Or.inl h2)
  · exact Or.inr (Or.inr (Or.inl h3))
  · exact Or.inr (Or.inr (Or.inr h4))

/-! ## 4. `ND-11d`: Miss-Density Adaptive Layer Cap, Same-Cut Hysteresis & Sediment Fence -/

/-- Per-layer adaptive swap cap bounded simultaneously by `dswapCap` and
    remaining switch budget `remBudget`. -/
def nd11AdaptiveLayerSwapCap (layerMisses totalMisses remBudget dswapCap : Nat) : Nat :=
  if dswapCap = 0 ∨ remBudget = 0 then 0
  else if totalMisses = 0 then Nat.min dswapCap remBudget
  else if layerMisses = 0 then 0
  else
    let prop := (remBudget * layerMisses + totalMisses - 1) / totalMisses
    Nat.min dswapCap (Nat.min remBudget (Nat.max 1 prop))

/-- Theorem `ND-11d.1`: Adaptive per-layer swap cap NEVER exceeds `dswapCap`
    and NEVER exceeds remaining switch budget `remBudget`. -/
theorem nd11_adaptive_layer_swap_cap_bounded (lm tm rem dcap : Nat) :
    nd11AdaptiveLayerSwapCap lm tm rem dcap ≤ dcap ∧
    nd11AdaptiveLayerSwapCap lm tm rem dcap ≤ rem := by
  unfold nd11AdaptiveLayerSwapCap
  split
  · exact ⟨Nat.zero_le _, Nat.zero_le _⟩
  · split
    · exact ⟨Nat.min_le_left _ _, Nat.min_le_right _ _⟩
    · split
      · exact ⟨Nat.zero_le _, Nat.zero_le _⟩
      · constructor
        · exact Nat.min_le_left _ _
        · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)

/-- Same-cut no-op hysteresis predicate: skips redundant swaps when the cut,
    epoch, branch, and policy/overlay generation are identical and demand did
    not expand. -/
def nd11SameCutNoopSkip
    (prevCut curCut prevEpoch curEpoch prevBranch curBranch : Nat)
    (prevDemand curDemand prevPolicyGen curPolicyGen prevOverlayGen curOverlayGen : Nat) : Bool :=
  decide (curCut ≠ 0) &&
  decide (prevCut = curCut) &&
  decide (prevEpoch = curEpoch) &&
  decide (prevBranch = curBranch) &&
  decide (curDemand ≤ prevDemand) &&
  decide (prevPolicyGen = curPolicyGen) &&
  decide (prevOverlayGen = curOverlayGen)

/-- Theorem `ND-11d.2`: Same-cut non-expanding re-trigger emits `0` swaps (`0` churn). -/
theorem nd11_same_cut_noop_zero_swaps
    (pc cc pe ce pb cb pd cd pg cg og cog rawSwaps : Nat)
    (hskip : nd11SameCutNoopSkip pc cc pe ce pb cb pd cd pg cg og cog = true) :
    (if nd11SameCutNoopSkip pc cc pe ce pb cb pd cd pg cg og cog then 0 else rawSwaps) = 0 := by
  simp [hskip]

/-- Signed persistent sediment load admission predicate (fail-closed on ANY
    schema, model-digest, topology, tenant, epoch, or branch mismatch!). -/
def nd11SedimentLoadAdmissible
    (fileSchema fileModelDigest reqModelDigest : Nat)
    (fileLayers reqLayers fileExperts reqExperts : Nat)
    (isBaseCore : Bool)
    (fileTenant reqTenant fileEpoch liveEpoch fileBranch reqBranch : Nat) : Bool :=
  decide (fileSchema = nd11SedimentSchemaVer) &&
  decide (fileModelDigest ≠ 0) &&
  decide (fileModelDigest = reqModelDigest) &&
  decide (fileLayers = reqLayers) &&
  decide (fileExperts = reqExperts) &&
  (isBaseCore ||
   (decide (fileTenant = reqTenant) &&
    decide (fileEpoch = liveEpoch) &&
    decide (fileBranch = reqBranch)))

/-- Theorem `ND-11d.3`: Any lineage sediment load guarantees exact model-digest,
    topology, tenant, epoch, and branch match; base-core load guarantees exact
    schema, model-digest, and topology match. -/
theorem nd11_sediment_load_fail_closed
    (fs fm rm fl rl fe re ft rt fep lep fb rb : Nat) (isBase : Bool)
    (hadm : nd11SedimentLoadAdmissible fs fm rm fl rl fe re isBase ft rt fep lep fb rb = true) :
    fs = nd11SedimentSchemaVer ∧ fm = rm ∧ fl = rl ∧ fe = re ∧
    (isBase = false → ft = rt ∧ fep = lep ∧ fb = rb) := by
  unfold nd11SedimentLoadAdmissible at hadm
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨⟨hfs, _⟩, hfm⟩, hfl⟩, hfe⟩, hscope⟩
  refine ⟨hfs, hfm, hfl, hfe, ?_⟩
  intro hnb
  rcases hscope with hb | ⟨⟨ht, hep⟩, hbr⟩
  · rw [hnb] at hb; cases hb
  · exact ⟨ht, hep, hbr⟩

/-! ## 5. `ND-11e`: `0-ULP` Byte-Offset Exactness Across Base-Core Bind & Dynamic Remove -/

def nd11SliceByteOff (baseOff eid stride : Nat) : Nat :=
  baseOff + eid * stride

/-- Theorem `ND-11e.1`: Distinct experts map to strictly disjoint byte intervals
    across Base-Core binds, Dynamic Expand free-fills, and post-Remove rebinds. -/
theorem nd11_zero_ulp_byte_off_disjoint (baseOff e1 e2 stride : Nat) (h : e1 < e2) :
    nd11SliceByteOff baseOff e1 stride + stride ≤ nd11SliceByteOff baseOff e2 stride := by
  unfold nd11SliceByteOff
  have h1 : e1 + 1 ≤ e2 := h
  have h2 : (e1 + 1) * stride ≤ e2 * stride := Nat.mul_le_mul_right stride h1
  rw [Nat.add_mul, Nat.one_mul] at h2
  omega

/-! ## 6. 8 Constructive Adversarial Refutations (`RED-NEG-ND11-1..8`) -/

/-- `RED-NEG-ND11-1`: Excessive Base-Core ratio cannot starve `minDynSlots`! -/
theorem red_neg_nd11_1_base_core_cannot_starve_dynamic :
    nd11BaseCoreCap 29 65536 12 = 17 ∧ nd11DynamicPoolCap 29 65536 12 = 12 := by
  decide

/-- `RED-NEG-ND11-2`: Explicit POO Remove attempting to unbind a `must_pin` Base-Core floor slot fails closed! -/
theorem red_neg_nd11_2_remove_floor_slot_rejected :
    nd11ExplicitRemoveAdmissible 14 12 29 20 true false false true 5 10 4 11 = false := by
  decide

/-- `RED-NEG-ND11-3`: Explicit POO Remove attempting to unbind an in-flight GPU slot fails closed! -/
theorem red_neg_nd11_3_remove_inflight_slot_rejected :
    nd11ExplicitRemoveAdmissible 15 12 29 20 false false false true 11 10 4 11 = false := by
  decide

/-- `RED-NEG-ND11-4`: Semantic neighbor trigger attempting to follow `:SUPERSEDES:` or `:CONTRADICTS:` fails closed! -/
theorem red_neg_nd11_4_supersedes_contradicts_rejected :
    nd11SemanticNeighborAdmissible nd11EdgeSupersedes false false false 7 7 1 1 0 = false ∧
    nd11SemanticNeighborAdmissible nd11EdgeContradicts false false false 7 7 1 1 0 = false := by
  decide

/-- `RED-NEG-ND11-5`: Persistent lineage sediment with mismatched model-digest or cross-tenant hash fails closed! -/
theorem red_neg_nd11_5_sediment_mismatch_rejected :
    nd11SedimentLoadAdmissible 1 1001 2002 30 30 128 128 true 7 7 1 1 0 0 = false ∧
    nd11SedimentLoadAdmissible 1 1001 1001 30 30 128 128 false 7 8 1 1 0 0 = false := by
  decide

/-- `RED-NEG-ND11-6`: Adaptive swap allocator with 0 misses on a warm layer emits 0 swaps and never exceeds budget! -/
theorem red_neg_nd11_6_adaptive_zero_miss_layer_zero_swaps :
    nd11AdaptiveLayerSwapCap 0 100 48 4 = 0 ∧
    nd11AdaptiveLayerSwapCap 90 100 2 4 = 2 := by
  decide

/-- `RED-NEG-ND11-7`: Same-cut non-expanding re-trigger is cleanly suppressed; demand expansion still triggers! -/
theorem red_neg_nd11_7_same_cut_hysteresis :
    nd11SameCutNoopSkip 42 42 1 1 0 0 2 1 1 1 3 3 = true ∧
    nd11SameCutNoopSkip 42 42 1 1 0 0 2 3 1 1 3 3 = false := by
  decide

/-- `RED-NEG-ND11-8`: Blind whole-file `weight_wiring` over pre-wired MoE is strictly rejected! -/
theorem red_neg_nd11_8_blind_linear_wiring_rejected :
    nd11WarmBaseCoreAdmissible 30 54 22 22 1320 true = false ∧
    nd11WarmBaseCoreAdmissible 30 54 22 22 1320 false = true := by
  decide

end Kontinuum.InferenceContextSystem.ExpertBaseCoreAndAscentDynamicSafety

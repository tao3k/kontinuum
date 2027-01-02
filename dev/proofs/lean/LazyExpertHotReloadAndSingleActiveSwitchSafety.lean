-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Mechanized Lean 4 Safety Proofs built directly on `tao3k/lean-poo`
-- (`LeanPoo.C4.VerifiedOrder` + `LeanPoo.Proof.Patch`) for Multi-Shard Lazy
-- Expert Loading, Dynamic `.mix` / `remove-mix` C4 Precedence Eviction,
-- Generation-Fenced Expert Hot-Reload, and Single-Active / On-Demand Hibernate
-- Track Switching (`REQ-DELC-27`, `RT-70 .. RT-75`).
--
-- Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch

namespace Kontinuum.LazyExpertHotReloadAndSingleActiveSwitchSafety
open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. Direct Reuse of `LeanPoo.C4.VerifiedOrder` for MoE Expert Mixin Chains
-- ============================================================================

/-- Theorem 1 (`LeanPoo.C4.VerifiedOrder` — Diamond Deduplication):
    Any C4-linearized expert mixin chain contains zero duplicate experts. -/
theorem c4_expert_mixin_chain_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

/-- Theorem 2 (`LeanPoo.C4.VerifiedOrder` — Leaf-First Unload Head):
    The most recently mixed dynamic leaf expert sits strictly at the head of
    the C4 unload precedence list (first candidate for weak-expert `remove-mix`). -/
theorem c4_dynamic_leaf_is_unload_head (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.head? = some root :=
  order.head

/-- Theorem 3 (`LeanPoo.C4.VerifiedOrder` — Floor Anchor Tail Protection):
    Any `suffix = true` Floor Anchor ancestor (`base`) occupies a protected tail
    suffix of the composite expert chain's C4 unload order (`rootOrder.output`),
    and its reversed load order is a strict prefix of the composite load order. -/
theorem c4_floor_anchor_suffix_protected (g : Graph) (root base : String) (node : Node)
    (rootOrder : VerifiedOrder g root) (baseOrder : VerifiedOrder g base)
    (path : Ancestor g base root) (found : g.findNode? base = some node)
    (flag : node.suffix = true) :
    baseOrder.output.reverse.IsPrefix rootOrder.output.reverse := by
  obtain ⟨output, _, trace, front, suffix⟩ := rootOrder.ancestor_suffix path found flag
  obtain ⟨_, checked⟩ := baseOrder.derivation
  obtain ⟨same, _⟩ := trace.unique checked
  exact ⟨front.reverse, by rw [← suffix, List.reverse_append, same]⟩

/-- Executable C4 diamond witness matching `runtime/residency/expert-mixin.ss`:
    `FloorAnchor` (`suffix=true`) <- `{MidA, MidB}` <- `LeafSpec`.
    Dynamic `remove-mix` of `LeafSpec` peels the head while preserving the exact
    diamond parent & floor tail order. -/
private def moeExpertDiamond : Graph := ⟨[
  ⟨"FloorAnchor", [], true⟩,
  ⟨"MidA", [["FloorAnchor"]], false⟩,
  ⟨"MidB", [["FloorAnchor"]], false⟩,
  ⟨"LeafSpec", [["MidA", "MidB"]], false⟩
]⟩

private def moeUnloadOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard moeUnloadOrder moeExpertDiamond "LeafSpec" ==
  some ["LeafSpec", "MidA", "MidB", "FloorAnchor"]
#guard moeUnloadOrder moeExpertDiamond "MidA" ==
  some ["MidA", "FloorAnchor"]
#guard moeUnloadOrder moeExpertDiamond "FloorAnchor" ==
  some ["FloorAnchor"]

-- ============================================================================
-- 2. Direct Reuse of `LeanPoo.Proof.Patch` (`Patch.frame` Non-Interference)
-- ============================================================================

inductive ExpertResidencySlot where
  | floorAnchorsIntact
  | pinnedHotSlabsIntact
  | dynamicLeafSlabGen
  deriving DecidableEq, Repr

abbrev ExpertResidencyVal : ExpertResidencySlot → Type
  | .floorAnchorsIntact   => Bool
  | .pinnedHotSlabsIntact => Bool
  | .dynamicLeafSlabGen   => Nat

def sealFloorAndPinnedPatch : LeanPoo.Proof.Patch ExpertResidencySlot ExpertResidencyVal :=
  (LeanPoo.Proof.Patch.set (Key := ExpertResidencySlot) (Value := ExpertResidencyVal)
      .floorAnchorsIntact true).then
    (LeanPoo.Proof.Patch.set (Key := ExpertResidencySlot) (Value := ExpertResidencyVal)
      .pinnedHotSlabsIntact true)

def hotReloadLeafPatch (nextGen : Nat) : LeanPoo.Proof.Patch ExpertResidencySlot ExpertResidencyVal :=
  LeanPoo.Proof.Patch.set (Key := ExpertResidencySlot) (Value := ExpertResidencyVal)
    .dynamicLeafSlabGen nextGen

/-- Theorem 4 (`LeanPoo.Proof.Patch.frame` — Floor Anchor Non-Interference):
    Hot-reloading or remove-mixing a dynamic leaf expert strictly preserves
    `floorAnchorsIntact = true` via `Patch.frame`. -/
theorem hot_reload_patch_preserves_floor_anchors
    (s : (k : ExpertResidencySlot) → ExpertResidencyVal k) (nextGen : Nat) :
    ((sealFloorAndPinnedPatch.then (hotReloadLeafPatch nextGen)).apply s)
      ExpertResidencySlot.floorAnchorsIntact = true := by
  have hFrame :
      ((hotReloadLeafPatch nextGen).apply (sealFloorAndPinnedPatch.apply s))
        ExpertResidencySlot.floorAnchorsIntact =
      (sealFloorAndPinnedPatch.apply s) ExpertResidencySlot.floorAnchorsIntact := by
    apply (hotReloadLeafPatch nextGen).frame
    simp [hotReloadLeafPatch, LeanPoo.Proof.Patch.set]
  simpa [LeanPoo.Proof.Patch.then, sealFloorAndPinnedPatch,
         LeanPoo.Proof.Patch.set, LeanPoo.Proof.Patch.apply] using hFrame

/-- Theorem 5 (`LeanPoo.Proof.Patch.frame` — Pinned GPU-Active Non-Interference):
    Hot-reloading a dynamic leaf expert strictly preserves `pinnedHotSlabsIntact = true`. -/
theorem hot_reload_patch_preserves_pinned_slabs
    (s : (k : ExpertResidencySlot) → ExpertResidencyVal k) (nextGen : Nat) :
    ((sealFloorAndPinnedPatch.then (hotReloadLeafPatch nextGen)).apply s)
      ExpertResidencySlot.pinnedHotSlabsIntact = true := by
  have hFrame :
      ((hotReloadLeafPatch nextGen).apply (sealFloorAndPinnedPatch.apply s))
        ExpertResidencySlot.pinnedHotSlabsIntact =
      (sealFloorAndPinnedPatch.apply s) ExpertResidencySlot.pinnedHotSlabsIntact := by
    apply (hotReloadLeafPatch nextGen).frame
    simp [hotReloadLeafPatch, LeanPoo.Proof.Patch.set]
  simpa [LeanPoo.Proof.Patch.then, sealFloorAndPinnedPatch,
         LeanPoo.Proof.Patch.set, LeanPoo.Proof.Patch.apply] using hFrame

-- ============================================================================
-- 3. Multi-Shard Lazy Budget, Hot-Reload & Single-Active Track Switching
-- ============================================================================

inductive HostPressure where
  | nominal
  | elevated
  | critical
  deriving DecidableEq, Repr

structure EngineResidencyState where
  totalShards          : Nat
  indexedShards        : Nat
  floorCapSlots        : Nat
  hotPoolSlots         : Nat
  hotPoolCapSlots      : Nat
  floorAnchorCount     : Nat
  pinnedHotCount       : Nat
  weakLeafCount        : Nat
  reloadGen            : Nat
  ctxClosed            : Bool
  primaryActive        : Bool
  auxActive            : Bool
  primaryBorrows       : Nat
  auxBorrows           : Nat
  hostAvailMib         : Nat
  hostPressure         : HostPressure
  switcherClosed       : Bool
  deriving DecidableEq, Repr

def activeGpuTracks (s : EngineResidencyState) : Nat :=
  (if s.primaryActive then 1 else 0) + (if s.auxActive then 1 else 0)

def multiShardComplete (s : EngineResidencyState) : Prop :=
  s.indexedShards = 0 ∨ s.indexedShards = s.totalShards

def hotPoolBudgetSafe (s : EngineResidencyState) : Prop :=
  s.hotPoolSlots ≤ s.hotPoolCapSlots ∧
  s.hotPoolCapSlots ≤ s.floorCapSlots ∧
  s.pinnedHotCount ≤ s.hotPoolSlots

def singleActiveSafe (s : EngineResidencyState) : Prop :=
  activeGpuTracks s ≤ 1 ∧
  (s.primaryBorrows > 0 → s.primaryActive = true) ∧
  (s.auxBorrows > 0 → s.auxActive = true)

def indexAllShards (s : EngineResidencyState) : EngineResidencyState :=
  if s.ctxClosed then s else { s with indexedShards := s.totalShards }

def syncHotPoolEvictOne (s : EngineResidencyState) : EngineResidencyState :=
  if s.ctxClosed then s
  else if s.hotPoolSlots > s.hotPoolCapSlots ∧ s.weakLeafCount > 0 ∧ s.hotPoolSlots > s.pinnedHotCount then
    { s with hotPoolSlots := s.hotPoolSlots - 1, weakLeafCount := s.weakLeafCount - 1 }
  else s

def hotReloadExpert (s : EngineResidencyState)
    (digestOk : Bool) (sizeOk : Bool) (targetPinned : Bool) (alreadyInHotPool : Bool) :
    EngineResidencyState :=
  if s.ctxClosed ∨ !digestOk ∨ !sizeOk ∨ targetPinned then s
  else if alreadyInHotPool then
    { s with reloadGen := s.reloadGen + 1 }
  else if s.hotPoolSlots < s.hotPoolCapSlots then
    { s with hotPoolSlots := s.hotPoolSlots + 1, reloadGen := s.reloadGen + 1 }
  else if s.weakLeafCount > 0 ∧ s.hotPoolSlots > s.pinnedHotCount ∧ s.hotPoolCapSlots > 0 then
    { s with weakLeafCount := s.weakLeafCount - 1, reloadGen := s.reloadGen + 1 }
  else s

def switchPrimaryToAux (s : EngineResidencyState) (hibOk : Bool) (rehOk : Bool) :
    EngineResidencyState :=
  if s.switcherClosed then s
  else if s.primaryBorrows > 0 then s
  else if !hibOk then s
  else
    let afterHib := { s with primaryActive := false }
    if afterHib.hostPressure = HostPressure.nominal ∧ afterHib.hostAvailMib > 0 ∧ rehOk then
      { afterHib with auxActive := true }
    else
      afterHib

def switchAuxToPrimary (s : EngineResidencyState) (hibOk : Bool) (rehOk : Bool) :
    EngineResidencyState :=
  if s.switcherClosed then s
  else if s.auxBorrows > 0 then s
  else if !hibOk then s
  else
    let afterHib := { s with auxActive := false }
    if afterHib.hostPressure = HostPressure.nominal ∧ afterHib.hostAvailMib > 0 ∧ rehOk then
      { afterHib with primaryActive := true }
    else
      afterHib

/-- Theorem 6 (`RT-70`): Multi-shard indexing reaches full shard completeness. -/
theorem index_all_shards_preserves_complete (s : EngineResidencyState)
    (hPre : multiShardComplete s) :
    multiShardComplete (indexAllShards s) := by
  unfold indexAllShards multiShardComplete at *
  by_cases h : s.ctxClosed
  · simp [h, hPre]
  · simp [h]

/-- Theorem 7 (`RT-72`): Closed `lazy-overclock-ctx` freezes `syncHotPoolEvictOne`. -/
theorem closed_ctx_freezes_sync (s : EngineResidencyState) (h : s.ctxClosed = true) :
    syncHotPoolEvictOne s = s := by
  simp [syncHotPoolEvictOne, h]

/-- Theorem 8 (`RT-72`): `syncHotPoolEvictOne` NEVER drops `hotPoolSlots` below `pinnedHotCount`. -/
theorem sync_never_evicts_pinned (s : EngineResidencyState)
    (hPin : s.pinnedHotCount ≤ s.hotPoolSlots) :
    (syncHotPoolEvictOne s).pinnedHotCount ≤ (syncHotPoolEvictOne s).hotPoolSlots := by
  unfold syncHotPoolEvictOne
  split
  · exact hPin
  · split
    · rename_i hCond
      have hGt : s.pinnedHotCount < s.hotPoolSlots := hCond.2.2
      dsimp only
      omega
    · exact hPin

/-- Theorem 9 (`RT-73`): Corrupt digest is strictly rejected by `hotReloadExpert`. -/
theorem hot_reload_rejects_bad_digest (s : EngineResidencyState)
    (sizeOk targetPinned inPool : Bool) :
    hotReloadExpert s false sizeOk targetPinned inPool = s := by
  simp [hotReloadExpert]

/-- Theorem 10 (`RT-73`): Mismatched byte size is strictly rejected by `hotReloadExpert`. -/
theorem hot_reload_rejects_bad_size (s : EngineResidencyState)
    (digestOk targetPinned inPool : Bool) :
    hotReloadExpert s digestOk false targetPinned inPool = s := by
  simp [hotReloadExpert]

/-- Theorem 11 (`RT-73`): Pinned GPU-active expert is strictly forbidden from hot-reload swap. -/
theorem hot_reload_rejects_pinned_slot (s : EngineResidencyState)
    (digestOk sizeOk inPool : Bool) :
    hotReloadExpert s digestOk sizeOk true inPool = s := by
  simp [hotReloadExpert]

/-- Theorem 12 (`RT-73`): `hotReloadExpert` strictly preserves `hotPoolBudgetSafe`. -/
theorem hot_reload_preserves_budget (s : EngineResidencyState)
    (digestOk sizeOk targetPinned inPool : Bool)
    (hBud : hotPoolBudgetSafe s) :
    hotPoolBudgetSafe (hotReloadExpert s digestOk sizeOk targetPinned inPool) := by
  rcases hBud with ⟨hLe, hCap, hPin⟩
  unfold hotReloadExpert hotPoolBudgetSafe
  split
  · exact ⟨hLe, hCap, hPin⟩
  · split
    · exact ⟨hLe, hCap, hPin⟩
    · split
      · rename_i hLt
        dsimp only
        exact ⟨by omega, hCap, by omega⟩
      · split
        · dsimp only
          exact ⟨hLe, hCap, hPin⟩
        · exact ⟨hLe, hCap, hPin⟩

/-- Theorem 13 (`RT-73`): `hotReloadExpert` generation counter is strictly monotonic (`>=`). -/
theorem hot_reload_gen_monotonic (s : EngineResidencyState)
    (digestOk sizeOk targetPinned inPool : Bool) :
    s.reloadGen ≤ (hotReloadExpert s digestOk sizeOk targetPinned inPool).reloadGen := by
  unfold hotReloadExpert
  split
  · exact Nat.le_refl _
  · split
    · simp
    · split
      · simp
      · split
        · simp
        · exact Nat.le_refl _

/-- Theorem 14 (`RT-75`): `switchPrimaryToAux` strictly blocks when primary holds active borrows. -/
theorem switch_p2a_blocked_when_borrowed (s : EngineResidencyState)
    (hibOk rehOk : Bool) (hB : s.primaryBorrows > 0) :
    switchPrimaryToAux s hibOk rehOk = s := by
  simp [switchPrimaryToAux, hB]

/-- Theorem 15 (`RT-75`): `switchPrimaryToAux` NEVER mounts aux under critical/non-nominal pressure. -/
theorem switch_p2a_blocks_critical_rehydrate (s : EngineResidencyState)
    (hibOk rehOk : Bool) (hAux0 : s.auxActive = false)
    (hCrit : s.hostPressure ≠ HostPressure.nominal) :
    (switchPrimaryToAux s hibOk rehOk).auxActive = false := by
  unfold switchPrimaryToAux
  split
  · exact hAux0
  · split
    · exact hAux0
    · split
      · exact hAux0
      · simp [hCrit, hAux0]

/-- Theorem 16 (`RT-75`): `switchPrimaryToAux` strictly preserves `singleActiveSafe` (`activeGpuTracks <= 1`). -/
theorem switch_p2a_preserves_single_active (s : EngineResidencyState)
    (hibOk rehOk : Bool) (hSafe : singleActiveSafe s) :
    singleActiveSafe (switchPrimaryToAux s hibOk rehOk) := by
  rcases hSafe with ⟨hAct, hPb, hAb⟩
  unfold switchPrimaryToAux singleActiveSafe activeGpuTracks at *
  split
  · exact ⟨hAct, hPb, hAb⟩
  · split
    · exact ⟨hAct, hPb, hAb⟩
    · split
      · exact ⟨hAct, hPb, hAb⟩
      · rename_i _ hPb0 _
        dsimp only
        split
        · refine ⟨by simp, ?_, ?_⟩
          · intro hGt; exact absurd hGt hPb0
          · intro _; rfl
        · refine ⟨?_, ?_, hAb⟩
          · cases s.auxActive <;> simp
          · intro hGt; exact absurd hGt hPb0

/-- Theorem 17 (`RT-75`): `switchAuxToPrimary` strictly preserves `singleActiveSafe` (`activeGpuTracks <= 1`). -/
theorem switch_a2p_preserves_single_active (s : EngineResidencyState)
    (hibOk rehOk : Bool) (hSafe : singleActiveSafe s) :
    singleActiveSafe (switchAuxToPrimary s hibOk rehOk) := by
  rcases hSafe with ⟨hAct, hPb, hAb⟩
  unfold switchAuxToPrimary singleActiveSafe activeGpuTracks at *
  split
  · exact ⟨hAct, hPb, hAb⟩
  · split
    · exact ⟨hAct, hPb, hAb⟩
    · split
      · exact ⟨hAct, hPb, hAb⟩
      · rename_i _ hAb0 _
        dsimp only
        split
        · refine ⟨by simp, ?_, ?_⟩
          · intro _; rfl
          · intro hGt; exact absurd hGt hAb0
        · refine ⟨?_, hPb, ?_⟩
          · cases s.primaryActive <;> simp
          · intro hGt; exact absurd hGt hAb0

/-- Theorem 18 (`RT-75`): Failed outgoing hibernate leaves state untouched and NEVER double-mounts. -/
theorem failed_outgoing_hibernate_no_double_mount (s : EngineResidencyState) (rehOk : Bool) :
    switchPrimaryToAux s false rehOk = s ∧ switchAuxToPrimary s false rehOk = s := by
  constructor
  · unfold switchPrimaryToAux
    split
    · rfl
    · split
      · rfl
      · simp
  · unfold switchAuxToPrimary
    split
    · rfl
    · split
      · rfl
      · simp

end Kontinuum.LazyExpertHotReloadAndSingleActiveSwitchSafety

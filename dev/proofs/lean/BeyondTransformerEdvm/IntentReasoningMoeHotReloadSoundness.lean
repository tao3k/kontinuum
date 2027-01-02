/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Intent- & Reasoning-Driven Demand-Paged MoE
  Hot-Reload / Causal Unload & Shannon Adaptive-K Routing (`IRM-1..4`):

    - `IRM-1`: Shannon Rate-Distortion Adaptive-K conformal tail-risk
               conservation, strict `0-ULP` fail-closed exactness under
               `exactLossless ∨ grammarConstrained`, strict active-expert
               bandwidth dominance over traditional fixed Top-K, and
               constructive refutation (`IRM-F1`).
    - `IRM-2`: Base-Core `[0 .. baseCoreCap)` immutability, bounded layer
               working-set capacity (`liveHot <= capPerLayer`), zero
               use-after-free quiescent pin protection (`inflightPins > 0`),
               automatic deferred-unload completion on final unpin, and
               constructive refutation (`IRM-F2`).
    - `IRM-3`: Zero-zombie causal unload completeness upon `DReD` clause
               retraction, `<think>` `WY-Fold` closure, or intent switch,
               with bitwise `frame` invariance for Base-Core and surviving
               active intents/clauses, plus constructive refutation (`IRM-F3`).
    - `IRM-4`: Shannon source-channel dominance of Intent + Reasoning
               predictive hot-reload over reactive stateless Top-K thrashing,
               anti-thrash hysteresis zero-churn Host-SIMD fallback, and
               constructive refutation (`IRM-F4`).

  Zero `sorry`, zero custom axioms, pure Lean 4 core (`-DwarningAsError=true`).
-/

namespace BeyondTransformerEdvm.IntentReasoningMoe

/-- Residency tier for one expert in one MoE layer. -/
inductive ExpertTier where
  | baseCore
  | hotResident
  | coldUnloaded
  deriving DecidableEq, Repr

/-- Per-expert residency & ownership custody descriptor. -/
structure ExpertSlot where
  eid            : Nat
  tier           : ExpertTier
  ownerIntent    : Nat
  ownerClause    : Nat
  inflightPins   : Nat
  deferredUnload : Bool
  deriving DecidableEq, Repr

/-- `IRM-1`: Fail-closed Shannon conformal tail-pruning gate for a cold expert. -/
def admitTailPrune (exactLossless grammarConstrained hasHot : Bool)
    (massBps remBudgetBps : Nat) : Bool :=
  (!exactLossless) && (!grammarConstrained) && hasHot && decide (massBps <= remBudgetBps)

/-- `IRM-1a`: Admitted Shannon tail pruning strictly conserves the conformal risk ledger. -/
theorem irm1_tail_prune_conserves_budget
    (exactLossless grammarConstrained hasHot : Bool)
    (massBps remBudgetBps : Nat)
    (hAdmit : admitTailPrune exactLossless grammarConstrained hasHot massBps remBudgetBps = true) :
    massBps <= remBudgetBps ∧ (remBudgetBps - massBps) + massBps = remBudgetBps := by
  unfold admitTailPrune at hAdmit
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  have hLe : massBps <= remBudgetBps := hAdmit.2
  exact ⟨hLe, by omega⟩

/-- `IRM-1b`: Strict `exactLossless` or `grammarConstrained` decoding NEVER prunes any expert. -/
theorem irm1_exact_or_grammar_zero_pruning
    (exactLossless grammarConstrained hasHot : Bool)
    (massBps remBudgetBps : Nat)
    (hStrict : exactLossless = true ∨ grammarConstrained = true) :
    admitTailPrune exactLossless grammarConstrained hasHot massBps remBudgetBps = false := by
  unfold admitTailPrune
  rcases hStrict with hE | hG
  · simp [hE]
  · simp [hG]

/-- `IRM-1c`: Adaptive-K (`1 <= kEff < kMax`) strictly reduces active expert channel bytes vs fixed Top-K. -/
theorem irm1_adaptive_k_strictly_dominates_fixed_topk
    (kEff kMax expertBytes : Nat)
    (hLt : kEff < kMax) (hBytes : 0 < expertBytes) :
    kEff * expertBytes < kMax * expertBytes :=
  Nat.mul_lt_mul_of_pos_right hLt hBytes

/-- `IRM-F1` (Constructive Refutation): Dropping a high-mass cold expert or pruning under
    `exactLossless` is provably rejected. -/
theorem irm1_refutation_unsafe_drop_rejected :
    admitTailPrune true false true 50 500 = false ∧
    admitTailPrune false true true 50 500 = false ∧
    admitTailPrune false false true 600 500 = false ∧
    admitTailPrune false false false 50 500 = false := by
  decide

/-- `IRM-2`: Predicate authorizing physical eviction or unload of an expert slot. -/
def canEvictOrUnload (baseCoreCap : Nat) (s : ExpertSlot) : Bool :=
  decide (s.eid >= baseCoreCap) && (s.tier == ExpertTier.hotResident) && decide (s.inflightPins == 0)

/-- `IRM-2a`: Base-Core experts `[0 .. baseCoreCap)` can NEVER be evicted or unloaded. -/
theorem irm2_base_core_immutable (baseCoreCap : Nat) (s : ExpertSlot)
    (hBase : s.eid < baseCoreCap) :
    canEvictOrUnload baseCoreCap s = false := by
  unfold canEvictOrUnload
  have hNotGe : ¬ (s.eid >= baseCoreCap) := by omega
  simp [hNotGe]

/-- `IRM-2b`: Any expert pinned by an inflight forward wave (`inflightPins > 0`) can NEVER be unloaded. -/
theorem irm2_pinned_never_unloaded (baseCoreCap : Nat) (s : ExpertSlot)
    (hPin : s.inflightPins > 0) :
    canEvictOrUnload baseCoreCap s = false := by
  unfold canEvictOrUnload
  have hNe : s.inflightPins ≠ 0 := by omega
  simp [hNe]

/-- `IRM-2c`: Bounded capacity conservation under free-slot mount and victim-swap hot-reload. -/
theorem irm2_hot_reload_preserves_capacity_bound
    (liveCount capPerLayer : Nat)
    (hBound : liveCount <= capPerLayer) :
    (liveCount < capPerLayer -> liveCount + 1 <= capPerLayer) ∧
    (0 < liveCount -> (liveCount - 1) + 1 <= capPerLayer) := by
  constructor
  · intro hFree; omega
  · intro hPos; omega

/-- Quiescent unpin transition: when the last pin drops and `deferredUnload` is set on a
    non-Base-Core hot expert, the slot immediately transitions to `coldUnloaded`. -/
def unpinExpertSlot (baseCoreCap : Nat) (s : ExpertSlot) : ExpertSlot :=
  let nextPins := s.inflightPins - 1
  if nextPins == 0 && s.deferredUnload && decide (s.eid >= baseCoreCap) && (s.tier == ExpertTier.hotResident) then
    { s with
      tier := ExpertTier.coldUnloaded
      ownerIntent := 0
      ownerClause := 0
      inflightPins := 0
      deferredUnload := false }
  else
    { s with inflightPins := nextPins }

/-- `IRM-2d`: Final unpin of a deferred-unload dynamic expert deterministically completes unload. -/
theorem irm2_quiescent_unpin_completes_deferred_unload (baseCoreCap : Nat) (s : ExpertSlot)
    (hLastPin : s.inflightPins = 1)
    (hDef : s.deferredUnload = true)
    (hDyn : s.eid >= baseCoreCap)
    (hHot : s.tier = ExpertTier.hotResident) :
    (unpinExpertSlot baseCoreCap s).tier = ExpertTier.coldUnloaded ∧
    (unpinExpertSlot baseCoreCap s).inflightPins = 0 ∧
    (unpinExpertSlot baseCoreCap s).deferredUnload = false := by
  unfold unpinExpertSlot
  simp [hLastPin, hDef, hDyn, hHot]

/-- `IRM-F2` (Constructive Refutation): Attempting to evict a Base-Core or inflight-pinned slot fails. -/
theorem irm2_refutation_base_or_pinned_eviction_blocked :
    canEvictOrUnload 2 { eid := 1, tier := ExpertTier.hotResident, ownerIntent := 1, ownerClause := 1, inflightPins := 0, deferredUnload := false } = false ∧
    canEvictOrUnload 2 { eid := 4, tier := ExpertTier.hotResident, ownerIntent := 1, ownerClause := 1, inflightPins := 2, deferredUnload := false } = false := by
  decide

/-- `IRM-3`: Causal unload sweep operator on `DReD` clause retraction or `<think>` `WY-Fold`. -/
def shouldCausalUnload (baseCoreCap deadClause : Nat) (s : ExpertSlot) : Bool :=
  canEvictOrUnload baseCoreCap s && decide (s.ownerClause == deadClause)

def causalUnloadSlot (baseCoreCap deadClause : Nat) (s : ExpertSlot) : ExpertSlot :=
  if shouldCausalUnload baseCoreCap deadClause s then
    { s with
      tier := ExpertTier.coldUnloaded
      ownerIntent := 0
      ownerClause := 0
      deferredUnload := false }
  else if decide (s.eid >= baseCoreCap) && (s.tier == ExpertTier.hotResident) && decide (s.ownerClause == deadClause) then
    { s with deferredUnload := true }
  else
    s

/-- A zombie slot is an unpinned dynamic hot-resident slot still owned by a retracted/closed clause. -/
def isZombieSlot (baseCoreCap deadClause : Nat) (s : ExpertSlot) : Bool :=
  decide (s.eid >= baseCoreCap) && (s.tier == ExpertTier.hotResident) &&
  decide (s.ownerClause == deadClause) && decide (s.inflightPins == 0)

/-- `IRM-3a`: Single-slot causal unload eliminates any zombie state unconditionally. -/
theorem irm3_causal_unload_slot_no_zombie (baseCoreCap deadClause : Nat) (s : ExpertSlot) :
    isZombieSlot baseCoreCap deadClause (causalUnloadSlot baseCoreCap deadClause s) = false := by
  unfold causalUnloadSlot shouldCausalUnload canEvictOrUnload isZombieSlot
  by_cases h1 : s.eid >= baseCoreCap
  · cases hT : s.tier with
    | baseCore => simp [h1, hT]
    | coldUnloaded => simp [h1, hT]
    | hotResident =>
      by_cases hC : s.ownerClause = deadClause
      · by_cases hP : s.inflightPins = 0
        · simp [h1, hC, hP]
        · simp [h1, hC, hP]
      · simp [h1, hT, hC]
  · simp [h1]

/-- `IRM-3b`: Causal unload sweep across an arbitrary layer bank leaves ZERO zombie slots. -/
theorem irm3_causal_unload_bank_zero_zombies
    (baseCoreCap deadClause : Nat) (slots : List ExpertSlot) :
    ∀ s, s ∈ slots.map (causalUnloadSlot baseCoreCap deadClause) ->
      isZombieSlot baseCoreCap deadClause s = false := by
  intro s hMem
  rw [List.mem_map] at hMem
  rcases hMem with ⟨orig, _, rfl⟩
  exact irm3_causal_unload_slot_no_zombie baseCoreCap deadClause orig

/-- `IRM-3c` (Frame Invariance): Base-Core and surviving active clauses are bitwise untouched. -/
theorem irm3_causal_unload_frame_invariance
    (baseCoreCap deadClause : Nat) (s : ExpertSlot)
    (hKeep : s.eid < baseCoreCap ∨ s.ownerClause ≠ deadClause) :
    causalUnloadSlot baseCoreCap deadClause s = s := by
  unfold causalUnloadSlot shouldCausalUnload canEvictOrUnload
  rcases hKeep with hBase | hOther
  · have hNotGe : ¬ (s.eid >= baseCoreCap) := by omega
    simp [hNotGe]
  · simp [hOther]

/-- `IRM-F3` (Constructive Refutation): Skipping causal unload on a defeated clause leaves an active zombie. -/
theorem irm3_refutation_unreclaimed_zombie_persists :
    let stale : ExpertSlot :=
      { eid := 5, tier := ExpertTier.hotResident, ownerIntent := 7, ownerClause := 3,
        inflightPins := 0, deferredUnload := false }
    isZombieSlot 2 3 stale = true ∧
    isZombieSlot 2 3 (causalUnloadSlot 2 3 stale) = false := by
  decide

/-- `IRM-4`: Shannon source-channel DMA cost for Intent+Reasoning amortized hot-reload
    vs reactive stateless per-token fixed Top-K thrashing. -/
def intentHotReloadChannelCost (workingSetSize expertBytes costPerByte : Nat) : Nat :=
  workingSetSize * expertBytes * costPerByte

def reactiveTopKChannelCost (tokens missesPerToken expertBytes costPerByte : Nat) : Nat :=
  tokens * missesPerToken * expertBytes * costPerByte

/-- Hysteresis gate preventing single-token cold spikes from thrashing hot VRAM slots. -/
def admitDemandHotReload (missStreak promoteThreshold : Nat) (isReasoningPredicted : Bool) : Bool :=
  isReasoningPredicted || decide (missStreak >= promoteThreshold)

/-- `IRM-4a`: Amortized Intent+Reasoning predictive hot-reload strictly dominates reactive
    per-token Top-K thrashing in Shannon channel cost whenever `workingSetSize < tokens * missesPerToken`. -/
theorem irm4_intent_hot_reload_strictly_dominates_reactive_topk
    (workingSetSize tokens missesPerToken expertBytes costPerByte : Nat)
    (hExp : 0 < expertBytes) (hCost : 0 < costPerByte)
    (hAmort : workingSetSize < tokens * missesPerToken) :
    intentHotReloadChannelCost workingSetSize expertBytes costPerByte <
    reactiveTopKChannelCost tokens missesPerToken expertBytes costPerByte := by
  unfold intentHotReloadChannelCost reactiveTopKChannelCost
  have h1 : workingSetSize * expertBytes < (tokens * missesPerToken) * expertBytes :=
    Nat.mul_lt_mul_of_pos_right hAmort hExp
  exact Nat.mul_lt_mul_of_pos_right h1 hCost

/-- `IRM-4b`: Anti-thrash hysteresis routes unpredicted one-off cold spikes (`missStreak < threshold`)
    away from VRAM hot-reload to zero-churn Host-SIMD streaming fallback. -/
theorem irm4_hysteresis_blocks_single_spike_thrash
    (missStreak promoteThreshold : Nat)
    (hBelow : missStreak < promoteThreshold) :
    admitDemandHotReload missStreak promoteThreshold false = false := by
  unfold admitDemandHotReload
  have hNotGe : ¬ (missStreak >= promoteThreshold) := by omega
  simp [hNotGe]

/-- `IRM-F4` (Constructive Refutation): Reactive stateless Top-K thrashing across a 64-token
    reasoning span incurs 32x higher Shannon channel cost than Intent+Reasoning hot-reload. -/
theorem irm4_refutation_reactive_topk_thrash_strictly_worse :
    intentHotReloadChannelCost 4 1048576 3 < reactiveTopKChannelCost 64 2 1048576 3 ∧
    admitDemandHotReload 1 2 false = false ∧
    admitDemandHotReload 1 2 true = true := by
  decide

end BeyondTransformerEdvm.IntentReasoningMoe

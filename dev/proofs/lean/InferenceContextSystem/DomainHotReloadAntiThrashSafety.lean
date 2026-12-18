/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proof for Purposeful Multi-Domain Expert Hot Reload,
Rebalance/Default-Refine Anti-Thrash Cooldowns, Single-CB Rebalance Floor,
and In-RAM-Aware Zero-Swapout Pre-Mount Hydration (`DHT-1..5`, `RED-NEG-DHT-1..7`).

Strictly pure Lean 4 (`0 sorry`, `0 axiom`, `0` hardcoded model constants):
all thresholds live in `DomainHotReloadConfig` mirrored 1:1 from L1 Dynamic Config.
-/

namespace Kontinuum.InferenceContextSystem.DomainHotReloadAntiThrashSafety

/-- Parameterized L1 Dynamic Config for Domain Hot Reload & Anti-Thrash Closure. -/
structure DomainHotReloadConfig where
  rebalanceCooldownTurns       : Nat
  refineCooldownTurns          : Nat
  premountReclaimPressureFloor : Nat
  inramPremountFloorMib        : Nat
  overramPremountFloorMib      : Nat
  inramPremountSlackDivisor    : Nat
  overramPremountSlackDivisor  : Nat
  singleCbMinLivePct           : Nat
  overRamMinPct                : Nat
  deriving Repr, DecidableEq

/-- Well-formedness bounds enforced fail-closed by L1 Dynamic Config & POO Contracts. -/
def dhtConfigValid (cfg : DomainHotReloadConfig) : Prop :=
  2 ≤ cfg.rebalanceCooldownTurns ∧ cfg.rebalanceCooldownTurns ≤ 32 ∧
  2 ≤ cfg.refineCooldownTurns ∧ cfg.refineCooldownTurns ≤ 32 ∧
  1 ≤ cfg.premountReclaimPressureFloor ∧ cfg.premountReclaimPressureFloor ≤ 16 ∧
  512 ≤ cfg.inramPremountFloorMib ∧ cfg.inramPremountFloorMib ≤ cfg.overramPremountFloorMib ∧
  cfg.overramPremountFloorMib ≤ 8192 ∧
  1 ≤ cfg.inramPremountSlackDivisor ∧ cfg.inramPremountSlackDivisor ≤ cfg.overramPremountSlackDivisor ∧
  cfg.overramPremountSlackDivisor ≤ 8 ∧
  25 ≤ cfg.singleCbMinLivePct ∧ cfg.singleCbMinLivePct ≤ 75 ∧
  50 ≤ cfg.overRamMinPct ∧ cfg.overRamMinPct ≤ 150

def defaultDhtConfig : DomainHotReloadConfig :=
  { rebalanceCooldownTurns       := 4
    refineCooldownTurns          := 4
    premountReclaimPressureFloor := 4
    inramPremountFloorMib        := 1536
    overramPremountFloorMib      := 4096
    inramPremountSlackDivisor    := 1
    overramPremountSlackDivisor  := 4
    singleCbMinLivePct           := 42
    overRamMinPct                := 55 }

theorem default_dht_config_valid : dhtConfigValid defaultDhtConfig := by
  unfold dhtConfigValid defaultDhtConfig
  decide

/-! ## Law 1 (`DHT-1`): Entropy-Weighted Rebalance Anti-Thrash Cooldown & Sample-Delta Gate -/

def dhtRebalanceCooldownAdmissible
    (totSamples lastRebalanceSamples minSamples turnSeq lastRebalanceTurn
     cooldownTurns rebalanceCount : Nat) : Bool :=
  decide (minSamples > 0 ∧
          totSamples ≥ minSamples ∧
          (rebalanceCount = 0 ∨
           (turnSeq ≥ lastRebalanceTurn + cooldownTurns ∧
            totSamples ≥ lastRebalanceSamples + minSamples)))

theorem dht_rebalance_no_consecutive_thrash
    (totSamples lastRebalanceSamples minSamples turnSeq lastRebalanceTurn
     cooldownTurns rebalanceCount : Nat)
    (hCount : rebalanceCount > 0)
    (hWithin : turnSeq < lastRebalanceTurn + cooldownTurns) :
    dhtRebalanceCooldownAdmissible totSamples lastRebalanceSamples minSamples
      turnSeq lastRebalanceTurn cooldownTurns rebalanceCount = false := by
  unfold dhtRebalanceCooldownAdmissible
  simp only [decide_eq_false_iff_not]
  omega

theorem dht_rebalance_requires_sample_delta
    (totSamples lastRebalanceSamples minSamples turnSeq lastRebalanceTurn
     cooldownTurns rebalanceCount : Nat)
    (hCount : rebalanceCount > 0)
    (hLow : totSamples < lastRebalanceSamples + minSamples) :
    dhtRebalanceCooldownAdmissible totSamples lastRebalanceSamples minSamples
      turnSeq lastRebalanceTurn cooldownTurns rebalanceCount = false := by
  unfold dhtRebalanceCooldownAdmissible
  simp only [decide_eq_false_iff_not]
  omega

theorem dht_rebalance_first_admitted_when_ready
    (totSamples lastRebalanceSamples minSamples turnSeq lastRebalanceTurn
     cooldownTurns : Nat)
    (hMin : minSamples > 0)
    (hReady : totSamples ≥ minSamples) :
    dhtRebalanceCooldownAdmissible totSamples lastRebalanceSamples minSamples
      turnSeq lastRebalanceTurn cooldownTurns 0 = true := by
  unfold dhtRebalanceCooldownAdmissible
  simp only [decide_eq_true_eq]
  exact ⟨hMin, hReady, Or.inl trivial⟩

/-! ## Law 2 (`DHT-2`): Cross-Scope DefaultCore Refine Anti-Thrash Gate -/

def dhtDefaultRefineAdmissible
    (obsScopes lastRefinedScopes minSupport turnSeq lastRefineTurn
     cooldownTurns : Nat) : Bool :=
  decide (minSupport > 0 ∧
          obsScopes ≥ minSupport ∧
          (obsScopes > lastRefinedScopes ∨
           (lastRefineTurn > 0 ∧ turnSeq ≥ lastRefineTurn + cooldownTurns)))

theorem dht_refine_no_same_scope_thrash
    (obsScopes lastRefinedScopes minSupport turnSeq lastRefineTurn
     cooldownTurns : Nat)
    (hSame : obsScopes ≤ lastRefinedScopes)
    (hCool : turnSeq < lastRefineTurn + cooldownTurns) :
    dhtDefaultRefineAdmissible obsScopes lastRefinedScopes minSupport
      turnSeq lastRefineTurn cooldownTurns = false := by
  unfold dhtDefaultRefineAdmissible
  simp only [decide_eq_false_iff_not]
  omega

theorem dht_refine_admits_new_scope
    (obsScopes lastRefinedScopes minSupport turnSeq lastRefineTurn
     cooldownTurns : Nat)
    (hMin : minSupport > 0)
    (hSup : obsScopes ≥ minSupport)
    (hNew : obsScopes > lastRefinedScopes) :
    dhtDefaultRefineAdmissible obsScopes lastRefinedScopes minSupport
      turnSeq lastRefineTurn cooldownTurns = true := by
  unfold dhtDefaultRefineAdmissible
  simp only [decide_eq_true_eq]
  exact ⟨hMin, hSup, Or.inl hNew⟩

/-! ## Law 3 (`DHT-3`): Pre-Mount `:gerbil-ascent` Reclaim Decoupled From Fill Cap -/

def dhtPremountAscentReclaimAdmissible
    (prevDigest incDigest staleInCut maxReclaim minFreeSlots pressureFloor : Nat)
    (hasExternalDefeats hasShadowedDefeats : Bool) : Bool :=
  decide (prevDigest > 0 ∧
          incDigest > 0 ∧
          prevDigest ≠ incDigest ∧
          staleInCut = 0 ∧
          maxReclaim > 0 ∧
          (hasExternalDefeats = true ∨
           hasShadowedDefeats = true ∨
           minFreeSlots < pressureFloor))

theorem dht_reclaim_false_on_same_cut
    (d staleInCut maxReclaim minFreeSlots pressureFloor : Nat)
    (hasExt hasShad : Bool) :
    dhtPremountAscentReclaimAdmissible d d staleInCut maxReclaim minFreeSlots
      pressureFloor hasExt hasShad = false := by
  unfold dhtPremountAscentReclaimAdmissible
  simp only [decide_eq_false_iff_not]
  omega

theorem dht_reclaim_false_on_stale_cut
    (prevDigest incDigest staleInCut maxReclaim minFreeSlots pressureFloor : Nat)
    (hasExt hasShad : Bool)
    (hStale : staleInCut > 0) :
    dhtPremountAscentReclaimAdmissible prevDigest incDigest staleInCut maxReclaim
      minFreeSlots pressureFloor hasExt hasShad = false := by
  unfold dhtPremountAscentReclaimAdmissible
  simp only [decide_eq_false_iff_not]
  omega

theorem dht_reclaim_fires_on_shadowed_defeat_without_external
    (prevDigest incDigest maxReclaim minFreeSlots pressureFloor : Nat)
    (hP : prevDigest > 0) (hI : incDigest > 0) (hNe : prevDigest ≠ incDigest)
    (hRec : maxReclaim > 0) :
    dhtPremountAscentReclaimAdmissible prevDigest incDigest 0 maxReclaim
      minFreeSlots pressureFloor false true = true := by
  unfold dhtPremountAscentReclaimAdmissible
  simp only [decide_eq_true_eq]
  exact ⟨hP, hI, hNe, trivial, hRec, Or.inr (Or.inl trivial)⟩

theorem dht_reclaim_fires_under_pressure_on_clean_domain_switch
    (prevDigest incDigest maxReclaim minFreeSlots pressureFloor : Nat)
    (hP : prevDigest > 0) (hI : incDigest > 0) (hNe : prevDigest ≠ incDigest)
    (hRec : maxReclaim > 0) (hPr : minFreeSlots < pressureFloor) :
    dhtPremountAscentReclaimAdmissible prevDigest incDigest 0 maxReclaim
      minFreeSlots pressureFloor false false = true := by
  unfold dhtPremountAscentReclaimAdmissible
  simp only [decide_eq_true_eq]
  exact ⟨hP, hI, hNe, trivial, hRec, Or.inr (Or.inr hPr)⟩

/-! ## Law 4 (`DHT-4`): In-RAM vs Over-RAM Aware Zero-Swapout Pre-Mount Fill Cap -/

def dhtRawHeadroomCap
    (availMib floorMib pressureLevel swapoutRate nLayers sliceBytes
     targetCap slackDivisor tightRoundBytes tightMaxCap : Nat) : Nat :=
  if pressureLevel > 0 ∨ swapoutRate > 0 ∨ availMib ≤ floorMib ∨
     nLayers = 0 ∨ sliceBytes = 0 ∨ targetCap = 0 ∨ slackDivisor = 0 then
    0
  else
    let slackMib    := availMib - floorMib
    let budgetBytes := (slackMib / slackDivisor) * 1048576
    let roundBytes  := nLayers * sliceBytes
    let maxRounds   := budgetBytes / roundBytes
    let tightCap    := if roundBytes > tightRoundBytes then Nat.min targetCap tightMaxCap else targetCap
    Nat.min tightCap maxRounds

def dhtInRamAwarePremountFillCap
    (cfg : DomainHotReloadConfig)
    (availMib pressureLevel swapoutRate nLayers sliceBytes targetCap
     tightRoundBytes tightMaxCap totalModelBytes totalRamMib : Nat) : Nat :=
  if pressureLevel > 0 ∨ swapoutRate > 0 ∨ totalRamMib = 0 then
    0
  else if totalModelBytes * 100 ≥ totalRamMib * 1048576 * cfg.overRamMinPct then
    dhtRawHeadroomCap availMib cfg.overramPremountFloorMib pressureLevel swapoutRate
      nLayers sliceBytes targetCap cfg.overramPremountSlackDivisor tightRoundBytes tightMaxCap
  else
    dhtRawHeadroomCap availMib cfg.inramPremountFloorMib pressureLevel swapoutRate
      nLayers sliceBytes targetCap cfg.inramPremountSlackDivisor tightRoundBytes targetCap

theorem dht_premount_zero_under_pressure
    (cfg : DomainHotReloadConfig)
    (availMib pressureLevel swapoutRate nLayers sliceBytes targetCap
     tightRoundBytes tightMaxCap totalModelBytes totalRamMib : Nat)
    (hPr : pressureLevel > 0 ∨ swapoutRate > 0) :
    dhtInRamAwarePremountFillCap cfg availMib pressureLevel swapoutRate nLayers
      sliceBytes targetCap tightRoundBytes tightMaxCap totalModelBytes totalRamMib = 0 := by
  unfold dhtInRamAwarePremountFillCap
  have hCond : pressureLevel > 0 ∨ swapoutRate > 0 ∨ totalRamMib = 0 := by
    cases hPr with
    | inl h => exact Or.inl h
    | inr h => exact Or.inr (Or.inl h)
  simp [hCond]

theorem dht_raw_headroom_le_target
    (availMib floorMib pressureLevel swapoutRate nLayers sliceBytes
     targetCap slackDivisor tightRoundBytes tightMaxCap : Nat) :
    dhtRawHeadroomCap availMib floorMib pressureLevel swapoutRate nLayers sliceBytes
      targetCap slackDivisor tightRoundBytes tightMaxCap ≤ targetCap := by
  unfold dhtRawHeadroomCap
  split
  · exact Nat.zero_le _
  · dsimp only
    by_cases hR : nLayers * sliceBytes > tightRoundBytes
    · simp only [hR, ↓reduceIte]
      exact Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)
    · simp only [hR, ↓reduceIte]
      exact Nat.min_le_left _ _

theorem dht_premount_bounded_by_target
    (cfg : DomainHotReloadConfig)
    (availMib pressureLevel swapoutRate nLayers sliceBytes targetCap
     tightRoundBytes tightMaxCap totalModelBytes totalRamMib : Nat) :
    dhtInRamAwarePremountFillCap cfg availMib pressureLevel swapoutRate nLayers
      sliceBytes targetCap tightRoundBytes tightMaxCap totalModelBytes totalRamMib ≤ targetCap := by
  unfold dhtInRamAwarePremountFillCap
  split
  · omega
  · split <;> exact dht_raw_headroom_le_target ..

theorem dht_overram_premount_strictly_tight
    (cfg : DomainHotReloadConfig)
    (availMib nLayers sliceBytes targetCap tightRoundBytes tightMaxCap
     totalModelBytes totalRamMib : Nat)
    (hRam : totalRamMib > 0)
    (hOver : totalModelBytes * 100 ≥ totalRamMib * 1048576 * cfg.overRamMinPct)
    (hRound : nLayers * sliceBytes > tightRoundBytes) :
    dhtInRamAwarePremountFillCap cfg availMib 0 0 nLayers sliceBytes targetCap
      tightRoundBytes tightMaxCap totalModelBytes totalRamMib ≤ tightMaxCap := by
  unfold dhtInRamAwarePremountFillCap
  have hNotZero : ¬ (0 > 0 ∨ 0 > 0 ∨ totalRamMib = 0) := by omega
  simp only [hNotZero, ↓reduceIte, hOver]
  unfold dhtRawHeadroomCap
  split
  · exact Nat.zero_le _
  · dsimp only
    simp only [hRound, ↓reduceIte]
    exact Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_right _ _)

/-! ## Law 5 (`DHT-5`): Single-CB Floor-Preserving Entropy Rebalance Lower Bound -/

def dhtRebalanceSingleCbFloorCap
    (baseCap nExperts minLayerCap singleCbMinLivePct : Nat) : Nat :=
  if nExperts > 0 ∧ baseCap * 100 ≥ nExperts * singleCbMinLivePct then
    let reqSlots := (nExperts * singleCbMinLivePct + 99) / 100
    Nat.min baseCap (Nat.max minLayerCap reqSlots)
  else
    Nat.min baseCap minLayerCap

theorem dht_rebalance_floor_bounded_by_base_cap
    (baseCap nExperts minLayerCap singleCbMinLivePct : Nat) :
    dhtRebalanceSingleCbFloorCap baseCap nExperts minLayerCap singleCbMinLivePct ≤ baseCap := by
  unfold dhtRebalanceSingleCbFloorCap
  split
  · exact Nat.min_le_left _ _
  · exact Nat.min_le_left _ _

theorem dht_rebalance_floor_preserves_single_cb
    (baseCap nExperts minLayerCap singleCbMinLivePct : Nat)
    (hE : nExperts > 0)
    (hQual : baseCap * 100 ≥ nExperts * singleCbMinLivePct) :
    dhtRebalanceSingleCbFloorCap baseCap nExperts minLayerCap singleCbMinLivePct * 100 ≥
      nExperts * singleCbMinLivePct := by
  unfold dhtRebalanceSingleCbFloorCap
  split
  · dsimp only
    have hReq : ((nExperts * singleCbMinLivePct + 99) / 100) * 100 ≥ nExperts * singleCbMinLivePct := by
      omega
    have hMax : Nat.max minLayerCap ((nExperts * singleCbMinLivePct + 99) / 100) * 100 ≥
        nExperts * singleCbMinLivePct := by
      have hLe : (nExperts * singleCbMinLivePct + 99) / 100 ≤
          Nat.max minLayerCap ((nExperts * singleCbMinLivePct + 99) / 100) := Nat.le_max_right _ _
      exact Nat.le_trans hReq (Nat.mul_le_mul_right 100 hLe)
    by_cases hM : baseCap ≤ Nat.max minLayerCap ((nExperts * singleCbMinLivePct + 99) / 100)
    · simp only [Nat.min_def, hM, ↓reduceIte]; exact hQual
    · simp only [Nat.min_def, hM, ↓reduceIte]; exact hMax
  · omega

/-! ## Law 6 (`DHT-6`): Demand-Backed Zero-Hole Pre-Mount Reclaim Cap -/

def dhtDemandBackedPremountReclaimCap
    (maxRec freeSlots incomingNeed defeatedNeed : Nat) : Nat :=
  let deficit := incomingNeed - freeSlots
  let rawNeed := Nat.max defeatedNeed deficit
  Nat.min maxRec rawNeed

theorem dht_demand_backed_reclaim_le_max_rec
    (maxRec freeSlots incomingNeed defeatedNeed : Nat) :
    dhtDemandBackedPremountReclaimCap maxRec freeSlots incomingNeed defeatedNeed ≤ maxRec := by
  unfold dhtDemandBackedPremountReclaimCap
  exact Nat.min_le_left _ _

theorem dht_demand_backed_reclaim_zero_when_covered
    (maxRec freeSlots incomingNeed : Nat)
    (hCov : incomingNeed ≤ freeSlots) :
    dhtDemandBackedPremountReclaimCap maxRec freeSlots incomingNeed 0 = 0 := by
  unfold dhtDemandBackedPremountReclaimCap
  have hSub : incomingNeed - freeSlots = 0 := Nat.sub_eq_zero_of_le hCov
  simp [hSub]

theorem dht_demand_backed_reclaim_preserves_live_floor
    (maxRec freeSlots incomingNeed live r : Nat)
    (hR : r ≤ dhtDemandBackedPremountReclaimCap maxRec freeSlots incomingNeed 0)
    (hLive : r ≤ live) :
    live - r + incomingNeed ≥ live := by
  have hDef : dhtDemandBackedPremountReclaimCap maxRec freeSlots incomingNeed 0 ≤ incomingNeed - freeSlots := by
    unfold dhtDemandBackedPremountReclaimCap
    dsimp only
    have hMax : Nat.max 0 (incomingNeed - freeSlots) = incomingNeed - freeSlots := Nat.zero_max _
    rw [hMax]
    exact Nat.min_le_right _ _
  omega

theorem dht_demand_backed_reclaim_never_blocks_defeats
    (maxRec freeSlots incomingNeed defeatedNeed : Nat)
    (hMax : maxRec > 0)
    (hDef : defeatedNeed > 0) :
    dhtDemandBackedPremountReclaimCap maxRec freeSlots incomingNeed defeatedNeed > 0 := by
  unfold dhtDemandBackedPremountReclaimCap
  dsimp only
  have hM : Nat.max defeatedNeed (incomingNeed - freeSlots) ≥ defeatedNeed := Nat.le_max_left _ _
  by_cases hC : maxRec ≤ Nat.max defeatedNeed (incomingNeed - freeSlots)
  · simp only [Nat.min_def, hC, ↓reduceIte]; omega
  · simp only [Nat.min_def, hC, ↓reduceIte]; omega

/-! ## Law 7 (`DHT-7`): Bounded Synchronous Reconcile Bind Cap + `MADV_WILLNEED` Spillover -/

def dhtReconcileSyncBindCap
    (desiredMisses syncCapInRam syncCapOverRam : Nat) (overRam : Bool) : Nat :=
  let cap := if overRam then syncCapOverRam else syncCapInRam
  Nat.min desiredMisses cap

theorem dht_reconcile_sync_bind_le_cap
    (desiredMisses syncCapInRam syncCapOverRam : Nat) (overRam : Bool) :
    dhtReconcileSyncBindCap desiredMisses syncCapInRam syncCapOverRam overRam ≤
      (if overRam then syncCapOverRam else syncCapInRam) := by
  unfold dhtReconcileSyncBindCap
  exact Nat.min_le_right _ _

theorem dht_reconcile_sync_bind_overram_monotone
    (desiredMisses syncCapInRam syncCapOverRam : Nat)
    (hOrd : syncCapOverRam ≤ syncCapInRam) :
    dhtReconcileSyncBindCap desiredMisses syncCapInRam syncCapOverRam true ≤
      dhtReconcileSyncBindCap desiredMisses syncCapInRam syncCapOverRam false := by
  unfold dhtReconcileSyncBindCap
  simp only [↓reduceIte, Bool.false_eq_true, Nat.min_def]
  split <;> split <;> omega

theorem dht_reconcile_sync_bind_spillover_exact_partition
    (desiredMisses syncCapInRam syncCapOverRam : Nat) (overRam : Bool) :
    let syncBinds := dhtReconcileSyncBindCap desiredMisses syncCapInRam syncCapOverRam overRam
    syncBinds + (desiredMisses - syncBinds) = desiredMisses := by
  dsimp only
  have hLe : dhtReconcileSyncBindCap desiredMisses syncCapInRam syncCapOverRam overRam ≤ desiredMisses := by
    unfold dhtReconcileSyncBindCap
    exact Nat.min_le_left _ _
  omega

/-! ## Law 8 (`DHT-8`): Single-Authority Ownership Sync & Zero Double-Reloader Contention -/

def dhtLineageMutateAdmissible (temporalReconciledThisTurn : Bool) : Bool :=
  !temporalReconciledThisTurn

def dhtSlotOwnerSyncClean (slotInDynamicZone slotOccupied hasOwner : Bool) : Bool :=
  (slotInDynamicZone && slotOccupied) || !hasOwner

def dhtSyncSlotOwner (slotInDynamicZone slotOccupied prevHasOwner : Bool) : Bool :=
  slotInDynamicZone && slotOccupied && prevHasOwner

theorem dht_single_authority_excludes_double_reloader :
    dhtLineageMutateAdmissible true = false := by rfl

theorem dht_sync_slot_owner_eliminates_drift
    (inDyn occ prevOwner : Bool) :
    dhtSlotOwnerSyncClean inDyn occ (dhtSyncSlotOwner inDyn occ prevOwner) = true := by
  cases inDyn <;> cases occ <;> cases prevOwner <;> rfl

theorem dht_sync_slot_owner_preserves_live_dynamic_owner
    (prevOwner : Bool) :
    dhtSyncSlotOwner true true prevOwner = prevOwner := by
  cases prevOwner <;> rfl

/-! ## Adversarial Red-Team Negative Counterexamples (`RED-NEG-DHT-1..11`) -/

theorem red_neg_dht_1_consecutive_rebalance_thrash_blocked :
    dhtRebalanceCooldownAdmissible 2048 1024 512 3 2 4 1 = false := by decide

theorem red_neg_dht_2_insufficient_sample_delta_blocked :
    dhtRebalanceCooldownAdmissible 1200 1024 512 10 2 4 1 = false := by decide

theorem red_neg_dht_3_same_scope_refine_thrash_blocked :
    dhtDefaultRefineAdmissible 2 2 2 3 2 4 = false := by decide

theorem red_neg_dht_4_same_cut_reclaim_blocked :
    dhtPremountAscentReclaimAdmissible 999 999 0 8 0 4 true true = false := by decide

theorem red_neg_dht_5_stale_cut_reclaim_blocked :
    dhtPremountAscentReclaimAdmissible 111 222 1 8 0 4 true true = false := by decide

theorem red_neg_dht_6_pressure_premount_blocked :
    dhtInRamAwarePremountFillCap defaultDhtConfig 9000 1 0 30 3774873 56 134217728 4 15000000000 32768 = 0 := by decide

theorem red_neg_dht_7_gemma26b_inram_full_hydrate_vs_qwen35b_tight :
    dhtInRamAwarePremountFillCap defaultDhtConfig 8500 0 0 30 3774873 56 134217728 4 15000000000 32768 = 56 ∧
    dhtInRamAwarePremountFillCap defaultDhtConfig 8500 0 0 40 3774873 6 134217728 4 25000000000 32768 = 4 := by decide

theorem red_neg_dht_8_empty_hole_reclaim_blocked :
    dhtDemandBackedPremountReclaimCap 8 6 2 0 = 0 ∧
    dhtDemandBackedPremountReclaimCap 8 0 0 0 = 0 ∧
    dhtDemandBackedPremountReclaimCap 8 2 5 0 = 3 ∧
    dhtDemandBackedPremountReclaimCap 8 6 0 4 = 4 := by decide

theorem red_neg_dht_9_reconcile_sync_bind_bounded :
    dhtReconcileSyncBindCap 24 4 2 false = 4 ∧
    dhtReconcileSyncBindCap 24 4 2 true = 2 ∧
    dhtReconcileSyncBindCap 1 4 2 true = 1 := by decide

theorem red_neg_dht_10_double_reloader_blocked :
    dhtLineageMutateAdmissible true = false ∧
    dhtLineageMutateAdmissible false = true := by decide

theorem red_neg_dht_11_external_unbind_and_default_promotion_zero_drift :
    dhtSlotOwnerSyncClean true false (dhtSyncSlotOwner true false true) = true ∧
    dhtSlotOwnerSyncClean false true (dhtSyncSlotOwner false true true) = true := by decide

end Kontinuum.InferenceContextSystem.DomainHotReloadAntiThrashSafety

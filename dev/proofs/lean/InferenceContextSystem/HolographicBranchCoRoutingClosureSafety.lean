/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 38: Holographic Branch-KV Closure, Context-Scoped Trace-JIT
Co-Routing, Zero-Thrash Rate-Capped MoE Promotion & High-Occupancy Grouped Q4_0
Tiling (`HolographicBranchCoRoutingClosureSafety.lean`).

Proves Theorems `HC-1a..1e` and Constructive Refutations `RED-NEG-HC-1..8`
with `0 sorry`, `0 axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.HolographicBranchCoRoutingClosureSafety

/-! ## 1. Constitutional Constants & Helpers -/

def maxCachedBranches : Nat := 8
def maxCacheMib : Nat := 256
def maxPromotesPerLayerWave : Nat := 1
def maxPromotesPerWave : Nat := 4
def minPersistDecodeWaves : Nat := 2
def minPromotionHyst : Nat := 6
def maxMoeWaveWidth : Nat := 16
def maxMoeLearnSpan : Nat := 15
def affinityTopKPerLayer : Nat := 8
def warpsPerHighOccTg : Nat := 4

def ceilDiv (a b : Nat) : Nat :=
  if a = 0 ∨ b = 0 then 0 else (a + b - 1) / b

theorem ceilDiv_mul_ge (a b : Nat) (hb : b ≥ 1) : ceilDiv a b * b ≥ a := by
  unfold ceilDiv
  by_cases ha : a = 0
  · simp [ha]
  · have hnb : ¬(a = 0 ∨ b = 0) := by omega
    simp only [hnb, ↓reduceIte]
    have hmod := Nat.div_add_mod (a + b - 1) b
    have hlt : (a + b - 1) % b < b := Nat.mod_lt _ hb
    have hmul : (a + b - 1) / b * b = b * ((a + b - 1) / b) := Nat.mul_comm _ _
    omega

/-! ## 2. Theorem `HC-1a`: Epoch-, Fold-Mask- & Cert-Isolated Multi-Branch Physical KV Closure -/

structure BranchKvKey where
  cutDigest      : Nat
  foldMaskDigest : Nat
  corpusEpoch    : Nat
  certDigest     : Nat
  deriving DecidableEq

structure BranchKvEntry where
  key         : BranchKvKey
  bundleBytes : Nat
  tokLen      : Nat
  hasGdnSnap  : Bool

structure BranchKvCacheState where
  liveCount      : Nat
  liveBytes      : Nat
  maxBranches    : Nat
  maxBytes       : Nat
  allocBundles   : Nat
  freedBundles   : Nat
  liveEpoch      : Nat

def hcBranchCacheLookupAdmissible
    (entry : BranchKvEntry) (req : BranchKvKey) (liveEpoch : Nat) : Bool :=
  decide (entry.key = req ∧ entry.key.corpusEpoch = liveEpoch ∧ entry.tokLen > 0)

def hcBranchCacheInv (s : BranchKvCacheState) : Prop :=
  s.liveCount ≤ s.maxBranches ∧
  s.liveBytes ≤ s.maxBytes ∧
  s.freedBundles + s.liveCount = s.allocBundles

def hcBranchCacheEvictOne (s : BranchKvCacheState) (evBytes : Nat) : BranchKvCacheState :=
  { s with
    liveCount    := s.liveCount - 1
    liveBytes    := s.liveBytes - evBytes
    freedBundles := s.freedBundles + 1 }

def hcBranchCacheInsert (s : BranchKvCacheState) (addBytes : Nat) : BranchKvCacheState :=
  { s with
    liveCount    := s.liveCount + 1
    liveBytes    := s.liveBytes + addBytes
    allocBundles := s.allocBundles + 1 }

def hcBranchCacheFlushAll (s : BranchKvCacheState) (newEpoch : Nat) : BranchKvCacheState :=
  { s with
    liveCount    := 0
    liveBytes    := 0
    freedBundles := s.freedBundles + s.liveCount
    liveEpoch    := newEpoch }

theorem hc_1a_epoch_fold_cert_isolation
    (e : BranchKvEntry) (req : BranchKvKey) (liveEpoch : Nat)
    (hadm : hcBranchCacheLookupAdmissible e req liveEpoch = true) :
    e.key.cutDigest = req.cutDigest ∧
    e.key.foldMaskDigest = req.foldMaskDigest ∧
    e.key.corpusEpoch = liveEpoch ∧
    e.key.certDigest = req.certDigest ∧
    e.tokLen > 0 := by
  unfold hcBranchCacheLookupAdmissible at hadm
  simp only [decide_eq_true_eq] at hadm
  rcases hadm with ⟨hkey, hep, htok⟩
  rw [hkey]
  exact ⟨rfl, rfl, by rw [← hkey]; exact hep, rfl, htok⟩

theorem hc_1a_evict_preserves_inv
    (s : BranchKvCacheState) (evBytes : Nat)
    (hinv : hcBranchCacheInv s) (hpos : s.liveCount ≥ 1) (hble : evBytes ≤ s.liveBytes) :
    hcBranchCacheInv (hcBranchCacheEvictOne s evBytes) := by
  rcases hinv with ⟨hc, hb, hbal⟩
  unfold hcBranchCacheInv hcBranchCacheEvictOne
  dsimp only
  refine ⟨?_, ?_, ?_⟩ <;> omega

theorem hc_1a_insert_preserves_inv
    (s : BranchKvCacheState) (addBytes : Nat)
    (hinv : hcBranchCacheInv s)
    (hcRoom : s.liveCount + 1 ≤ s.maxBranches)
    (hbRoom : s.liveBytes + addBytes ≤ s.maxBytes) :
    hcBranchCacheInv (hcBranchCacheInsert s addBytes) := by
  rcases hinv with ⟨_, _, hbal⟩
  unfold hcBranchCacheInv hcBranchCacheInsert
  dsimp only
  refine ⟨hcRoom, hbRoom, ?_⟩
  omega

theorem hc_1a_flush_zero_leak
    (s : BranchKvCacheState) (newEpoch : Nat)
    (hinv : hcBranchCacheInv s) :
    hcBranchCacheInv (hcBranchCacheFlushAll s newEpoch) ∧
    (hcBranchCacheFlushAll s newEpoch).freedBundles = (hcBranchCacheFlushAll s newEpoch).allocBundles ∧
    (hcBranchCacheFlushAll s newEpoch).liveBytes = 0 := by
  rcases hinv with ⟨_, _, hbal⟩
  unfold hcBranchCacheInv hcBranchCacheFlushAll
  dsimp only
  refine ⟨⟨by omega, by omega, by omega⟩, by omega, rfl⟩

theorem hc_1a_blit_dominates_reprefill
    (blitUs reprefillUs : Nat) (hfast : blitUs < reprefillUs) :
    blitUs + 1 ≤ reprefillUs := by omega

/-! ## 3. Theorem `HC-1b`: Context-Scoped Holographic Trace-JIT & `W=16` MoE Unlock -/

structure ScopedTraceKey where
  corpusEpoch : Nat
  cutDigest   : Nat
  queryDigest : Nat
  anchorHash  : Nat
  deriving DecidableEq

def hcScopedTraceLookupAdmissible
    (stored req : ScopedTraceKey) (liveEpoch : Nat) : Bool :=
  decide (stored = req ∧ stored.corpusEpoch = liveEpoch)

def hcMoeWaveCap (hasMoe hotOrScopedHit : Bool) (room : Nat) : Nat :=
  let cap := if hasMoe then (if hotOrScopedHit then maxMoeWaveWidth else 8) else maxMoeWaveWidth
  Nat.min room cap

theorem hc_1b_zero_turn0_boilerplate_collision
    (ep c1 c2 q1 q2 anc : Nat)
    (hdiff : c1 ≠ c2 ∨ q1 ≠ q2) :
    hcScopedTraceLookupAdmissible
      ⟨ep, c1, q1, anc⟩ ⟨ep, c2, q2, anc⟩ ep = false := by
  unfold hcScopedTraceLookupAdmissible
  simp only [decide_eq_false_iff_not]
  intro h
  rcases h with ⟨heq, _⟩
  cases heq
  rcases hdiff with hc | hq
  · exact hc rfl
  · exact hq rfl

theorem hc_1b_epoch_bump_invalidates_scope
    (stored req : ScopedTraceKey) (liveEpoch : Nat)
    (hstale : stored.corpusEpoch < liveEpoch) :
    hcScopedTraceLookupAdmissible stored req liveEpoch = false := by
  unfold hcScopedTraceLookupAdmissible
  simp only [decide_eq_false_iff_not]
  omega

theorem hc_1b_moe_w16_unlocked_on_scoped_hit (room : Nat) (hroom : room ≥ 16) :
    hcMoeWaveCap true true room = 16 := by
  unfold hcMoeWaveCap maxMoeWaveWidth
  simp only [↓reduceIte]
  exact Nat.min_eq_right hroom

theorem hc_1b_moe_w16_throughput_dominance
    (tau8 tau16 : Nat) (hsublin : tau16 < 2 * tau8) :
    16 * tau8 > 8 * tau16 := by
  omega

/-! ## 4. Theorem `HC-1c`: Zero-Thrash Rate-Capped Tier-1 MoE Promotion Gate -/

structure PromotionGateInput where
  isPrefill           : Bool
  batch               : Nat
  freeSlotAvailable   : Bool
  layerPromotesSoFar  : Nat
  wavePromotesSoFar   : Nat
  distinctDecodeWaves : Nat
  ghostFreq           : Nat
  victimFreq          : Nat
  hyst                : Nat
  victimLastGpuEpoch  : Nat
  completedEpoch      : Nat

inductive PromotionDecision where
  | fillFreeSlot
  | promoteReplace
  | stageTransientBypass
  deriving DecidableEq

def hcDecideColdExpertAction (inp : PromotionGateInput) : PromotionDecision :=
  if inp.freeSlotAvailable then
    .fillFreeSlot
  else if (!inp.isPrefill) &&
          decide (inp.batch ≤ 16) &&
          decide (inp.layerPromotesSoFar < maxPromotesPerLayerWave) &&
          decide (inp.wavePromotesSoFar < maxPromotesPerWave) &&
          decide (inp.distinctDecodeWaves ≥ minPersistDecodeWaves) &&
          decide (inp.hyst ≥ minPromotionHyst) &&
          decide (inp.ghostFreq ≥ 2 * inp.victimFreq + inp.hyst) &&
          decide (inp.victimLastGpuEpoch ≤ inp.completedEpoch) then
    .promoteReplace
  else
    .stageTransientBypass

theorem hc_1c_replace_implies_all_safety_guards
    (inp : PromotionGateInput)
    (hrep : hcDecideColdExpertAction inp = .promoteReplace) :
    inp.freeSlotAvailable = false ∧
    inp.isPrefill = false ∧
    inp.batch ≤ 16 ∧
    inp.layerPromotesSoFar < maxPromotesPerLayerWave ∧
    inp.wavePromotesSoFar < maxPromotesPerWave ∧
    inp.distinctDecodeWaves ≥ minPersistDecodeWaves ∧
    inp.ghostFreq ≥ 2 * inp.victimFreq + inp.hyst ∧
    inp.victimLastGpuEpoch ≤ inp.completedEpoch := by
  unfold hcDecideColdExpertAction at hrep
  cases hf : inp.freeSlotAvailable
  · simp only [hf, Bool.false_eq_true, ↓reduceIte] at hrep
    split at hrep
    · rename_i hcond
      simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hcond
      rcases hcond with ⟨⟨⟨⟨⟨⟨⟨hpf, hb⟩, hlp⟩, hwp⟩, hdw⟩, _⟩, hgf⟩, hq⟩
      exact ⟨rfl, hpf, hb, hlp, hwp, hdw, hgf, hq⟩
    · cases hrep
  · simp only [hf, ↓reduceIte] at hrep
    cases hrep

theorem hc_1c_single_wave_burst_never_evicts
    (inp : PromotionGateInput)
    (hfull : inp.freeSlotAvailable = false)
    (hburst : inp.distinctDecodeWaves < minPersistDecodeWaves) :
    hcDecideColdExpertAction inp = .stageTransientBypass := by
  unfold hcDecideColdExpertAction
  simp only [hfull, Bool.false_eq_true, ↓reduceIte]
  have hd : decide (inp.distinctDecodeWaves ≥ minPersistDecodeWaves) = false := by
    simp only [decide_eq_false_iff_not]; omega
  simp [hd]

theorem hc_1c_wave_cap_blocks_iommu_thrash
    (inp : PromotionGateInput)
    (hfull : inp.freeSlotAvailable = false)
    (hcap : inp.wavePromotesSoFar ≥ maxPromotesPerWave) :
    hcDecideColdExpertAction inp = .stageTransientBypass := by
  unfold hcDecideColdExpertAction
  simp only [hfull, Bool.false_eq_true, ↓reduceIte]
  have hw : decide (inp.wavePromotesSoFar < maxPromotesPerWave) = false := by
    simp only [decide_eq_false_iff_not]; omega
  simp [hw]

theorem hc_1c_prefill_never_replaces_hot_core
    (inp : PromotionGateInput)
    (hfull : inp.freeSlotAvailable = false)
    (hpf : inp.isPrefill = true) :
    hcDecideColdExpertAction inp = .stageTransientBypass := by
  unfold hcDecideColdExpertAction
  simp [hfull, hpf]

theorem hc_1c_inflight_victim_never_evicted
    (inp : PromotionGateInput)
    (hfull : inp.freeSlotAvailable = false)
    (hbusy : inp.victimLastGpuEpoch > inp.completedEpoch) :
    hcDecideColdExpertAction inp = .stageTransientBypass := by
  unfold hcDecideColdExpertAction
  simp only [hfull, Bool.false_eq_true, ↓reduceIte]
  have hq : decide (inp.victimLastGpuEpoch ≤ inp.completedEpoch) = false := by
    simp only [decide_eq_false_iff_not]; omega
  simp [hq]

/-! ## 5. Theorem `HC-1d`: Zero-Wired Affinity Pre-Warm & `128t NR=1` Row Bijection -/

structure AffinityPrewarmState where
  wiredBytes       : Nat
  umaBudgetBytes   : Nat
  advisedExperts   : Nat
  hintCap          : Nat

def hcApplyAffinityPrewarm
    (s : AffinityPrewarmState) (kExperts : Nat) : AffinityPrewarmState :=
  { s with advisedExperts := s.advisedExperts + Nat.min kExperts affinityTopKPerLayer }

theorem hc_1d_affinity_zero_wired_delta
    (s : AffinityPrewarmState) (k : Nat) (hbud : s.wiredBytes ≤ s.umaBudgetBytes) :
    (hcApplyAffinityPrewarm s k).wiredBytes = s.wiredBytes ∧
    (hcApplyAffinityPrewarm s k).wiredBytes ≤ s.umaBudgetBytes := by
  unfold hcApplyAffinityPrewarm
  exact ⟨rfl, hbud⟩

def highOccRowOf (gidX sg : Nat) : Nat :=
  gidX * warpsPerHighOccTg + sg

theorem hc_1d_128t_row_bijection
    (rows r : Nat) (hr : r < rows) :
    let gidX := r / warpsPerHighOccTg
    let sg   := r % warpsPerHighOccTg
    gidX < ceilDiv rows warpsPerHighOccTg ∧
    sg < warpsPerHighOccTg ∧
    highOccRowOf gidX sg = r := by
  dsimp only [highOccRowOf, warpsPerHighOccTg]
  have h4 : (4 : Nat) ≥ 1 := by omega
  have hmul : ceilDiv rows 4 * 4 ≥ rows := ceilDiv_mul_ge rows 4 h4
  refine ⟨?_, ?_, ?_⟩
  · have hlt : r < ceilDiv rows 4 * 4 := by omega
    exact (Nat.div_lt_iff_lt_mul (by omega)).2 hlt
  · exact Nat.mod_lt r (by omega)
  · have hdm := Nat.div_add_mod r 4
    omega

theorem hc_1d_128t_row_injective
    (g1 s1 g2 s2 : Nat)
    (hs1 : s1 < warpsPerHighOccTg) (hs2 : s2 < warpsPerHighOccTg)
    (heq : highOccRowOf g1 s1 = highOccRowOf g2 s2) :
    g1 = g2 ∧ s1 = s2 := by
  unfold highOccRowOf warpsPerHighOccTg at heq
  unfold warpsPerHighOccTg at hs1 hs2
  omega

/-! ## 6. Theorem `HC-1e`: Unified Closure & 8 Constructive Red-Team Refutations -/

theorem hc_1e_unified_closure
    (cs : BranchKvCacheState) (evB addB : Nat)
    (hinv : hcBranchCacheInv cs)
    (hpos : cs.liveCount ≥ 1) (hev : evB ≤ cs.liveBytes)
    (hcRoom : cs.liveCount ≤ cs.maxBranches)
    (hbRoom : cs.liveBytes - evB + addB ≤ cs.maxBytes)
    (pinp : PromotionGateInput) (hrep : hcDecideColdExpertAction pinp = .promoteReplace) :
    hcBranchCacheInv (hcBranchCacheInsert (hcBranchCacheEvictOne cs evB) addB) ∧
    pinp.wavePromotesSoFar < maxPromotesPerWave ∧
    pinp.distinctDecodeWaves ≥ minPersistDecodeWaves ∧
    pinp.victimLastGpuEpoch ≤ pinp.completedEpoch := by
  have h1 := hc_1a_evict_preserves_inv cs evB hinv hpos hev
  have h2 := hc_1a_insert_preserves_inv (hcBranchCacheEvictOne cs evB) addB h1
               (by unfold hcBranchCacheEvictOne; dsimp only; omega)
               (by unfold hcBranchCacheEvictOne; dsimp only; exact hbRoom)
  have h3 := hc_1c_replace_implies_all_safety_guards pinp hrep
  exact ⟨h2, h3.2.2.2.2.1, h3.2.2.2.2.2.1, h3.2.2.2.2.2.2.2⟩

/-- `RED-NEG-HC-1`: Stale corpus-epoch branch KV hit MUST be rejected. -/
theorem red_neg_hc_1_stale_epoch_kv_rejected :
    hcBranchCacheLookupAdmissible
      ⟨⟨101, 7, 1, 99⟩, 26000000, 117, false⟩ ⟨101, 7, 2, 99⟩ 2 = false := by
  decide

/-- `RED-NEG-HC-2`: Fold-mask mismatch (unfolded query hitting folded cache entry) MUST be rejected. -/
theorem red_neg_hc_2_fold_mask_mismatch_rejected :
    hcBranchCacheLookupAdmissible
      ⟨⟨101, 0, 2, 99⟩, 26000000, 41, false⟩ ⟨101, 3, 2, 99⟩ 2 = false := by
  decide

/-- `RED-NEG-HC-3`: Exceeding UMA cache budget without eviction violates `hcBranchCacheInv`. -/
theorem red_neg_hc_3_uma_budget_overflow_refuted :
    ¬ hcBranchCacheInv ⟨4, 270, 8, 256, 4, 0, 1⟩ := by
  unfold hcBranchCacheInv
  dsimp only
  omega

/-- `RED-NEG-HC-4`: Cross-topic Turn-0 boilerplate anchor collision MUST be rejected. -/
theorem red_neg_hc_4_turn0_cross_topic_collision_rejected :
    hcScopedTraceLookupAdmissible ⟨1, 4001, 8001, 99999⟩ ⟨1, 4002, 8002, 99999⟩ 1 = false := by
  decide

/-- `RED-NEG-HC-5`: Stale-epoch context-scoped Trace-JIT hit MUST be rejected. -/
theorem red_neg_hc_5_stale_scoped_trace_rejected :
    hcScopedTraceLookupAdmissible ⟨1, 4001, 8001, 99999⟩ ⟨1, 4001, 8001, 99999⟩ 2 = false := by
  decide

/-- `RED-NEG-HC-6`: Single-wave cold burst (`distinctDecodeWaves = 1`) MUST NOT trigger IOMMU replacement. -/
theorem red_neg_hc_6_single_wave_burst_blocked :
    hcDecideColdExpertAction
      ⟨false, 8, false, 0, 0, 1, 20, 2, 6, 5, 10⟩ = .stageTransientBypass := by
  decide

/-- `RED-NEG-HC-7`: Exhausted per-wave IOMMU promotion cap (`wavePromotes = 4`) MUST bypass to Tier-2 staging. -/
theorem red_neg_hc_7_wave_promotion_cap_enforced :
    hcDecideColdExpertAction
      ⟨false, 8, false, 0, 4, 5, 40, 2, 6, 5, 10⟩ = .stageTransientBypass := by
  decide

/-- `RED-NEG-HC-8`: In-flight GPU victim (`victimLastGpuEpoch > completedEpoch`) MUST NOT be evicted. -/
theorem red_neg_hc_8_inflight_victim_protected :
    hcDecideColdExpertAction
      ⟨false, 8, false, 0, 0, 5, 40, 2, 6, 11, 10⟩ = .stageTransientBypass := by
  decide

end Kontinuum.InferenceContextSystem.HolographicBranchCoRoutingClosureSafety

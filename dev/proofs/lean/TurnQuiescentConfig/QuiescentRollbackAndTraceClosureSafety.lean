-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TurnQuiescentConfig.ConfigSlotsAndTransitionModel
import LiveRefutationReceipts

namespace Kontinuum.TurnQuiescentConfigSafety
open LeanPoo.Proof


/-- Helper lemma: `clampSoftLimit` always lies within `[1, physCap]` when `1 <= physCap`. -/
theorem clamp_soft_limit_bounds (req physCap : Nat) (hCap : 1 ≤ physCap) :
    1 ≤ clampSoftLimit req physCap ∧ clampSoftLimit req physCap ≤ physCap := by
  unfold clampSoftLimit
  by_cases h0 : req = 0
  · subst h0
    simp [hCap]
  · have hNe : (req == 0) = false := by simp [h0]
    rw [hNe]
    simp only [Bool.false_eq_true, ↓reduceIte]
    constructor
    · exact Nat.le_min.mpr ⟨Nat.pos_of_ne_zero h0, hCap⟩
    · exact Nat.min_le_right req physCap

/-- Helper lemma: Under `inv`, `liveGen <= effectiveGen`. -/
theorem effective_gen_ge_live_gen (s : GovState) (origW : Nat) (hInv : inv s origW) :
    s.liveGen ≤ effectiveGen s := by
  rcases hInv with ⟨_, _, _, _, hPendGt, _, _, _, _, _, _, _, _⟩
  unfold effectiveGen
  cases hp : s.hasPending
  · simp
  · simp only [↓reduceIte]
    exact Nat.le_of_lt (hPendGt hp)

/-- Theorem 2: Initial state satisfies the full structural joint invariant. -/
theorem init_satisfies_inv (physCap initWeight : Nat) :
    inv (initState physCap initWeight) initWeight := by
  unfold inv initState pinnedWithinPhys
  by_cases h0 : physCap = 0
  · subst h0
    simp [maxGdnSlotCap]
  · have hNe : (physCap == 0) = false := by simp [h0]
    simp [hNe, maxGdnSlotCap]
    have hMin1 : 1 ≤ min physCap 32 := Nat.le_min.mpr ⟨Nat.pos_of_ne_zero h0, by decide⟩
    exact ⟨hMin1, Nat.min_le_right physCap 32, hMin1⟩

/-- Theorem 3: `applyConfigReload` always strictly advances `effectiveGen`. -/
theorem operator_reload_strictly_advances_effective_gen
    (s : GovState) (cfg : ConfigSnapshot) (fromOp : Bool) :
    effectiveGen s < effectiveGen (applyConfigReload s cfg fromOp) := by
  unfold applyConfigReload effectiveGen
  cases ht : s.turnActive
  · simp
  · simp

/-- Theorem 4: A shadow trial started before a mid-turn operator reload can NEVER
    clobber the operator's staged pending configuration (CAS against `effectiveGen`). -/
theorem stale_shadow_cannot_clobber_midturn_operator_pending
    (s : GovState) (v : Bool) (j : Nat) (pg : Bool)
    (opTh : Bool) (opPm opGt : Nat)
    (shTh : Bool) (shPm shGt : Nat)
    (hTurn : s.turnActive = true) :
    let s1 := beginShadowTrial s v j pg
    let s2 := operatorHotReload s1 opTh opPm opGt
    let s3 := finalizeShadowTrial s2 shTh shPm shGt
    s3.hasPending = true ∧
    s3.pendingCfg = s2.pendingCfg ∧
    s3.pendingGen = s2.pendingGen ∧
    s3.pendingFromOperator = true ∧
    s3.shadowActive = false := by
  let s1 := beginShadowTrial s v j pg
  let s2 := operatorHotReload s1 opTh opPm opGt
  have hEffEq : effectiveGen s1 = effectiveGen s := rfl
  have hLt : effectiveGen s < effectiveGen s2 := by
    rw [← hEffEq]
    exact operator_reload_strictly_advances_effective_gen
            s1
            (snapshotOfProto ((mkHotConfigPatch opTh opPm opGt).apply (protoOfSnapshot s1.liveCfg)))
            true
  have hNe : (effectiveGen s == effectiveGen s2) = false :=
    beq_false_of_ne (Nat.ne_of_lt hLt)
  have hAct : s2.shadowActive = true := by
    simp [s2, s1, operatorHotReload, applyConfigReload, beginShadowTrial, hTurn]
  have hBase : s2.shadowBaseGen = effectiveGen s := by
    simp [s2, s1, operatorHotReload, applyConfigReload, beginShadowTrial, hTurn]
  have hS3 : finalizeShadowTrial s2 shTh shPm shGt = { s2 with shadowActive := false } := by
    unfold finalizeShadowTrial
    rw [hAct, hBase, hNe]
    simp
  change (finalizeShadowTrial s2 shTh shPm shGt).hasPending = true ∧
         (finalizeShadowTrial s2 shTh shPm shGt).pendingCfg = s2.pendingCfg ∧
         (finalizeShadowTrial s2 shTh shPm shGt).pendingGen = s2.pendingGen ∧
         (finalizeShadowTrial s2 shTh shPm shGt).pendingFromOperator = true ∧
         (finalizeShadowTrial s2 shTh shPm shGt).shadowActive = false
  rw [hS3]
  simp [s2, s1, operatorHotReload, applyConfigReload, beginShadowTrial, hTurn]

/-- Theorem 5: Quiescent-only rollback refuses fail-closed whenever a turn is active,
    preserving both the active turn's pinned snapshot and any staged pending update. -/
theorem rollback_refused_while_turn_active
    (s : GovState) (hTurn : s.turnActive = true) :
    rollbackQuiescent s = s := by
  simp [rollbackQuiescent, hTurn]

/-- Theorem 6: When quiescent with non-empty history, rollback strictly advances
    `liveGen`, pops the history head (non-resurrecting), preserves `weightHandle`,
    and never mutates `pinnedMask`. -/
theorem rollback_strictly_monotone_and_non_resurrecting
    (s : GovState) (prev : ConfigSnapshot) (rest : List ConfigSnapshot)
    (hTurn : s.turnActive = false) (hThink : s.thinkOpen = false)
    (hPend : s.hasPending = false) (hHist : s.history = prev :: rest) :
    let s' := rollbackQuiescent s
    s'.liveGen = s.liveGen + 1 ∧
    s'.history = rest ∧
    s'.liveCfg.weightHandle = prev.weightHandle ∧
    s'.pinnedMask = s.pinnedMask := by
  simp [rollbackQuiescent, effectiveGen, hTurn, hThink, hPend, hHist]

/-- Theorem 7: Closing one wave while another concurrent wave remains pinned
    (`pinnedWaves > 1`) decrements `pinnedWaves` without closing `<think>` or
    tearing `liveGen`/`liveCfg`. -/
theorem multi_wave_close_preserves_think_and_active_turn
    (s : GovState) (hTurn : s.turnActive = true) (hMulti : s.pinnedWaves > 1) :
    let s' := closeTurnWave s
    s'.pinnedWaves = s.pinnedWaves - 1 ∧
    s'.turnActive = true ∧
    s'.thinkOpen = s.thinkOpen ∧
    s'.liveGen = s.liveGen ∧
    s'.liveCfg = s.liveCfg := by
  simp [closeTurnWave, hTurn, hMulti]

/-- Theorem 8: Closing the final wave while `<think>` is open refuses fail-closed. -/
theorem close_final_wave_refused_while_think_open
    (s : GovState) (hTurn : s.turnActive = true)
    (hOne : s.pinnedWaves = 1) (hThink : s.thinkOpen = true) :
    closeTurnWave s = s := by
  simp [closeTurnWave, hTurn, hOne, hThink]

/-- Theorem 9: Shrinking `gdnTarget` via hot-reload NEVER clears any pinned GDN bit. -/
theorem hot_reload_shrink_preserves_all_pinned_gdn_slots
    (s : GovState) (th : Bool) (pm newTarget slot : Nat) :
    (operatorHotReload s th pm newTarget).pinnedMask.testBit slot = s.pinnedMask.testBit slot := by
  unfold operatorHotReload applyConfigReload
  cases ht : s.turnActive <;> simp

/-- Theorem 10: Mid-turn hot-reload NEVER tears the active turn's pinned generation or config. -/
theorem mid_turn_hot_reload_never_tears_pinned_policy
    (s : GovState) (th : Bool) (pm gt : Nat) (hTurn : s.turnActive = true) :
    let s' := operatorHotReload s th pm gt
    s'.liveGen = s.liveGen ∧
    s'.liveCfg = s.liveCfg ∧
    s'.pinnedTurnGen = s.pinnedTurnGen ∧
    s'.pinnedTurnCfg = s.pinnedTurnCfg ∧
    s'.hasPending = true := by
  simp [operatorHotReload, applyConfigReload, hTurn]

/-- Theorem 11: Finalizing an unsafe or stale-base-gen shadow trial leaves
    `liveGen`, `liveCfg`, `hasPending`, and `pendingCfg` completely untouched. -/
theorem shadow_trial_rejects_unsafe_or_stale_effective_gen
    (s : GovState) (th : Bool) (pm gt : Nat)
    (hReject : s.shadowVerified = false ∨ s.shadowJitterPct > maxHostJitterPct ∨
               s.shadowParetoGain = false ∨ s.shadowBaseGen ≠ effectiveGen s) :
    let s' := finalizeShadowTrial s th pm gt
    s'.liveGen = s.liveGen ∧
    s'.liveCfg = s.liveCfg ∧
    s'.hasPending = s.hasPending ∧
    s'.pendingCfg = s.pendingCfg := by
  unfold finalizeShadowTrial
  by_cases hAct : s.shadowActive
  · have hNotAdm :
        (s.shadowVerified &&
         decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
         s.shadowParetoGain &&
         decide (s.shadowBaseGen == effectiveGen s)) = false := by
      rcases hReject with hV | hJ | hP | hG
      · simp [hV]
      · have hLe : ¬(s.shadowJitterPct ≤ maxHostJitterPct) := Nat.not_le.mpr hJ
        simp [hLe]
      · simp [hP]
      · have hEq : (s.shadowBaseGen == effectiveGen s) = false := beq_false_of_ne hG
        simp [hEq]
    simp only [hAct, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hNotAdm]
    exact ⟨trivial, trivial, trivial, trivial⟩
  · simp [hAct]

/-- Helper lemma: `applyConfigReload` preserves the full structural invariant `inv`
    whenever `cfg.weightHandle = origW`. -/
theorem apply_config_reload_preserves_inv
    (s : GovState) (origW : Nat) (cfg : ConfigSnapshot) (fromOp : Bool)
    (hInv : inv s origW) (hCfgW : cfg.weightHandle = origW) :
    inv (applyConfigReload s cfg fromOp) origW := by
  have hEffGe : s.liveGen ≤ effectiveGen s := effective_gen_ge_live_gen s origW hInv
  rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  unfold applyConfigReload
  cases ht : s.turnActive
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hB := clamp_soft_limit_bounds cfg.gdnTarget s.physSlotCap hcap1
    have hNext1 : 1 ≤ effectiveGen s + 1 := Nat.succ_le_succ (Nat.zero_le _)
    have hQ := hquiesc ht
    refine ⟨hCfgW, ?_, ?_, hNext1, ?_, hcap1, hcapM, hB.1, hB.2, hpin, ?_, ?_, ?_⟩
    · intro hF; exact Bool.noConfusion hF
    · intro h hm
      simp only [List.mem_cons] at hm
      rcases hm with rfl | hrest
      · exact hw
      · exact hhistW h hrest
    · intro hF; exact Bool.noConfusion hF
    · simpa [ht] using hsync
    · intro hF; exact Bool.noConfusion hF
    · intro _; exact ⟨hQ.1, hQ.2.1, rfl⟩
  · simp only [↓reduceIte]
    refine ⟨hw, ?_, hhistW, hgen1, ?_, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
    · intro _; exact hCfgW
    · intro _; exact Nat.lt_succ_of_le hEffGe
    · simpa [ht] using hsync
    · intro _; exact hmid ht
    · intro hF; exact Bool.noConfusion hF

/-- Theorem 12: Composing an arbitrary `List ConfigPatch` (with cold-slot framing)
    via `LeanPoo.Proof.Patch.composeAll` preserves the full structural invariant `inv`. -/
theorem poo_patch_batch_preserves_inv
    (s : GovState) (origW : Nat) (ps : List ConfigPatch)
    (hCold : ∀ p ∈ ps, ConfigSlot.weightHandle ∉ p.touched)
    (hInv : inv s origW) :
    inv (applyPooPatchBatch s ps) origW := by
  have hw : s.liveCfg.weightHandle = origW := hInv.1
  have hCfgW : (snapshotOfProto ((Patch.composeAll ps).apply (protoOfSnapshot s.liveCfg))).weightHandle = origW := by
    simp only [snapshotOfProto]
    rw [hot_patch_batch_preserves_cold_weight_handle ps hCold (protoOfSnapshot s.liveCfg)]
    exact hw
  exact apply_config_reload_preserves_inv s origW _ true hInv hCfgW

/-- Theorem 13: Allocating a GDN slot preserves `inv` and strictly enforces
    `slot < softSlotLimit <= physSlotCap`. -/
theorem alloc_gdn_slot_preserves_inv
    (s : GovState) (origW slot : Nat) (hInv : inv s origW) :
    inv (allocGdnSlot s slot) origW := by
  rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  unfold allocGdnSlot
  by_cases hAdmit : slot < s.softSlotLimit ∧ ¬(s.pinnedMask.testBit slot = true)
  · have hCond : (decide (slot < s.softSlotLimit) && !s.pinnedMask.testBit slot) = true := by
      simp [hAdmit.1, hAdmit.2]
    rw [hCond]
    simp only [↓reduceIte]
    refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, ?_, hsync, hmid, hquiesc⟩
    intro k hk
    rw [Nat.testBit_or] at hk
    cases hOr : s.pinnedMask.testBit k
    · simp [hOr] at hk
      have h1 : slot ≤ k := hk.1
      have h2 : Nat.testBit 1 (k - slot) = true := hk.2
      have hSub : k - slot = 0 := by
        cases hSubVal : k - slot with
        | zero => rfl
        | succ m =>
          rw [hSubVal] at h2
          simp [Nat.testBit_succ] at h2
      have hEq : k = slot := Nat.le_antisymm (Nat.sub_eq_zero_iff_le.mp hSub) h1
      subst hEq
      exact Nat.lt_of_lt_of_le hAdmit.1 hsoftC
    · exact hpin k hOr
  · have hCond : (decide (slot < s.softSlotLimit) && !s.pinnedMask.testBit slot) = false := by
      by_cases h1 : slot < s.softSlotLimit
      · cases h2 : s.pinnedMask.testBit slot
        · exfalso; exact hAdmit ⟨h1, by simp [h2]⟩
        · simp [h1]
      · simp [h1]
    rw [hCond]
    simp only [Bool.false_eq_true, ↓reduceIte]
    exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩

/-- Theorem 14: Every single governance step preserves the full structural invariant `inv`. -/
theorem step_preserves_inv (s s' : GovState) (origW : Nat)
    (hInv : inv s origW) (hStep : Step s s') : inv s' origW := by
  cases hStep with
  | openTurn =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold openTurn
    cases ht : s.turnActive
    · simp only [Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simp
      · intro _; exact ⟨rfl, rfl⟩
      · intro hF; exact Bool.noConfusion hF
    · simp only [↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simp
      · intro _; exact hmid ht
      · intro hF; exact Bool.noConfusion hF
  | stageTool b =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold stageToolInTurn
    cases ht : s.turnActive
    · simp only [Bool.not_false, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simpa [ht] using hsync
      · intro _; exact hmid ht
      · intro hF; exact Bool.noConfusion hF
  | closeThink =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold closeThinkInTurn
    cases ht : s.turnActive
    · simp only [Bool.not_false, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
      · simpa [ht] using hsync
      · intro _; exact hmid ht
      · intro hF; exact Bool.noConfusion hF
  | closeWave =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold closeTurnWave
    cases ht : s.turnActive
    · simp only [Bool.not_false, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      by_cases hMulti : s.pinnedWaves > 1
      · simp only [hMulti, ↓reduceIte]
        refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
        · have hPos : 0 < s.pinnedWaves - 1 := Nat.sub_pos_of_lt hMulti
          simp [hPos]
        · intro _; exact hmid ht
        · intro hF; exact Bool.noConfusion hF
      · simp only [hMulti, ↓reduceIte]
        cases hTo : s.thinkOpen
        · simp only [Bool.false_eq_true, ↓reduceIte]
          cases hPend : s.hasPending
          · simp only [Bool.false_eq_true, ↓reduceIte]
            refine ⟨hw, ?_, hhistW, hgen1, ?_, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_, ?_, ?_⟩
            · intro hF; exact Bool.noConfusion hF
            · intro hF; exact Bool.noConfusion hF
            · simp
            · intro hF; exact Bool.noConfusion hF
            · intro _; exact ⟨rfl, rfl, rfl⟩
          · simp only [↓reduceIte]
            have hB := clamp_soft_limit_bounds s.pendingCfg.gdnTarget s.physSlotCap hcap1
            have hP1 : 1 ≤ s.pendingGen := Nat.le_trans hgen1 (Nat.le_of_lt (hpendGt hPend))
            refine ⟨hpw hPend, ?_, ?_, hP1, ?_, hcap1, hcapM, hB.1, hB.2, hpin, ?_, ?_, ?_⟩
            · intro hF; exact Bool.noConfusion hF
            · intro h hm
              simp only [List.mem_cons] at hm
              rcases hm with rfl | hrest
              · exact hw
              · exact hhistW h hrest
            · intro hF; exact Bool.noConfusion hF
            · simp
            · intro hF; exact Bool.noConfusion hF
            · intro _; exact ⟨rfl, rfl, rfl⟩
        · simp only [↓reduceIte]
          exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  | hotReload th pm gt =>
    exact apply_config_reload_preserves_inv s origW _ true hInv hInv.1
  | patchBatch ps hCold =>
    exact poo_patch_batch_preserves_inv s origW ps hCold hInv
  | beginShadow v j pg =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  | finalizeShadow th pm gt =>
    unfold finalizeShadowTrial
    by_cases hAct : s.shadowActive
    · simp only [hAct, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      by_cases hAdm :
          (s.shadowVerified &&
           decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
           s.shadowParetoGain &&
           decide (s.shadowBaseGen == effectiveGen s)) = true
      · simp only [hAdm, ↓reduceIte]
        have hCleared : inv { s with shadowActive := false } origW := by
          rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
          exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
        exact apply_config_reload_preserves_inv { s with shadowActive := false } origW _ false hCleared hInv.1
      · simp only [hAdm, Bool.false_eq_true, ↓reduceIte]
        rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
        exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [hAct, Bool.not_false, ↓reduceIte]
      exact hInv
  | rollback =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold rollbackQuiescent
    cases ht : s.turnActive
    · cases hTo : s.thinkOpen
      · cases hPend : s.hasPending
        · simp only [Bool.or_self, Bool.false_eq_true, ↓reduceIte]
          cases hHist : s.history with
          | nil =>
            exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
          | cons prev rest =>
            have hB := clamp_soft_limit_bounds prev.gdnTarget s.physSlotCap hcap1
            have hNext1 : 1 ≤ effectiveGen s + 1 := Nat.succ_le_succ (Nat.zero_le _)
            have hPrevW : prev.weightHandle = origW := hhistW prev (by simp [hHist])
            have hRestW : ∀ h ∈ rest, h.weightHandle = origW := fun h hh => hhistW h (by simp [hHist, hh])
            refine ⟨hPrevW, ?_, hRestW, hNext1, ?_, hcap1, hcapM, hB.1, hB.2, hpin, ?_, ?_, ?_⟩
            · intro hF; exact Bool.noConfusion hF
            · intro hF; exact Bool.noConfusion hF
            · simpa [ht] using hsync
            · intro hF; exact Bool.noConfusion hF
            · intro _; exact ⟨rfl, (hquiesc ht).2.1, rfl⟩
        · simp only [Bool.or_true, ↓reduceIte]
          exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
      · simp only [Bool.false_or, Bool.true_or, ↓reduceIte]
        exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    · simp only [Bool.true_or, ↓reduceIte]
      exact ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
  | allocGdn slot =>
    exact alloc_gdn_slot_preserves_inv s origW slot hInv
  | releaseGdn slot =>
    rcases hInv with ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, hpin, hsync, hmid, hquiesc⟩
    unfold releaseGdnSlot
    refine ⟨hw, hpw, hhistW, hgen1, hpendGt, hcap1, hcapM, hsoft1, hsoftC, ?_, hsync, hmid, hquiesc⟩
    intro k hk
    rw [Nat.testBit_and] at hk
    simp only [Bool.and_eq_true] at hk
    exact hpin k hk.1

/-- Reflexive-transitive closure of `Step`. -/
inductive Reachable : GovState → GovState → Prop where
  | refl (s : GovState) : Reachable s s
  | trans {a b c : GovState} : Step a b → Reachable b c → Reachable a c

/-- Theorem 15: Unbounded arbitrary-trace inductive closure across all 11 governance actions. -/
theorem arbitrary_trace_preserves_inv (physCap initWeight : Nat) (s : GovState)
    (hReach : Reachable (initState physCap initWeight) s) :
    inv s initWeight := by
  have hAux : ∀ a b, Reachable a b → inv a initWeight → inv b initWeight := by
    intro a b hr
    induction hr with
    | refl _ => intro ha; exact ha
    | trans hStep _ ih => intro ha; exact ih (step_preserves_inv _ _ initWeight ha hStep)
  exact hAux _ _ hReach (init_satisfies_inv physCap initWeight)


open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:  Kontinuum.LiveRefutationReceipts.turnQuiescentConfigGovernorEntry
  proves: [arbitrary_trace_preserves_inv]

end Kontinuum.TurnQuiescentConfigSafety

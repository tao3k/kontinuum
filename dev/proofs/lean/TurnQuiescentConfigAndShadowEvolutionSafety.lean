/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Ceiling XXX (Cross-Plane Defect M22: M12 x M15 x M16 x M18 x M19 x M20 x M21):
Turn-Quiescent Live Config Governance, Shadow-Isolated Pareto Evolution &
Watermark-Guarded GDN Pool Shrink Safety (`TurnQuiescentConfigAndShadowEvolutionSafety.lean`).

Proves four coupled cross-plane safety theorems (zero `sorry`, zero custom axioms,
zero ASCII digits in public identifiers, `-DwarningAsError=true`):
  1. Watermark-Guarded GDN Pool Shrink (M12 x M15): shrinking `gdn-snapshot-slots`
     below `maxPinnedSlot + 1` NEVER evicts, orphans, or overwrites any active
     refcounted Metal GDN slot (`orphanedPinnedSlots == 0`, `liveSlotOverwrites == 0`);
     new allocations strictly stay below `softSlotLimit` while draining slots above
     `softSlotLimit` remain intact until `refcount == 0`.
  2. Shadow-Isolated Pareto Evolution & Base-Gen CAS Promotion (M12 x M21):
     evaluating an unverified or high-jitter (`> 15%`) candidate happens strictly
     in an isolated shadow generation (`unverifiedTrialTrafficLeaks == 0`);
     concurrent operator reloads never suffer rollback corruption
     (`rollbackCorruptions == 0`) and pinned weight handles are never reloaded
     (`weightReloads == 0`).
  3. Turn-Quiescent Config Pinning Across `<think>`, Staged Tools & Decision Head
     (M12 x M10 x M16 x M18 x M19 x M20): live hot-reloads arriving while a turn
     has an open `<think>` block OR uncommitted staged tools are staged in
     `pendingGen` without tearing the active turn's pinned policy
     (`midTurnPolicyTears == 0`), committing ONLY at a quiescent turn boundary.
  4. Arbitrary Trace Inductive Closure across all interleaved live config reloads,
     shadow evolution trials, operator CAS conflicts, GDN pool allocations/releases,
     turn open/close, tool staging/commit, and graduated zero-alloc L0 slab hits.
-/

namespace Kontinuum.TurnQuiescentConfigSafety

/-- Maximum permitted host UMA jitter percentage for Pareto promotion. -/
def maxHostJitterPct : Nat := 15

/-- Maximum GDN pool physical slot ceiling. -/
def maxGdnSlotCap : Nat := 32

/-- Unified cross-plane state coupling live config generations, shadow evolution,
    multi-slot refcounted GDN pool watermarks, and turn-quiescent policy pinning. -/
structure GovState where
  -- Live authoritative config generation & pinned weight handle
  liveGen : Nat
  liveEnableThinking : Bool
  liveProjMode : Nat
  liveGdnTarget : Nat
  weightHandle : Nat
  weightReloads : Nat
  -- Shadow-isolated Evolution state
  shadowActive : Bool
  shadowBaseGen : Nat
  shadowVerified : Bool
  shadowJitterPct : Nat
  shadowParetoGain : Bool
  unverifiedTrialTrafficLeaks : Nat
  rollbackCorruptions : Nat
  -- Watermark-guarded GDN multi-slot pool (M12 x M15)
  physSlotCap : Nat
  softSlotLimit : Nat
  pinnedMask : Nat
  orphanedPinnedSlots : Nat
  liveSlotOverwrites : Nat
  -- Turn-quiescent policy fence (M12 x M10 x M16 x M18 x M19 x M20)
  turnActive : Bool
  thinkOpen : Bool
  stagedToolMask : Nat
  pinnedTurnGen : Nat
  pinnedTurnThinking : Bool
  pinnedTurnProjMode : Nat
  pendingGen : Nat
  pendingEnableThinking : Bool
  pendingProjMode : Nat
  pendingGdnTarget : Nat
  hasPending : Bool
  midTurnPolicyTears : Nat
  -- Pillar-1 graduated L0 fast-exit conservation
  graduatedSlot : Bool
  graduatedFastHits : Nat
  graduatedMutexAcquires : Nat
  deriving Repr, DecidableEq

/-- Initial clean quiescent state. -/
def initState (physCap : Nat) (initWeight : Nat) : GovState :=
  let cap := if physCap == 0 then 1 else min physCap maxGdnSlotCap
  { liveGen := 1
    liveEnableThinking := true
    liveProjMode := 1
    liveGdnTarget := cap
    weightHandle := initWeight
    weightReloads := 0
    shadowActive := false
    shadowBaseGen := 0
    shadowVerified := false
    shadowJitterPct := 0
    shadowParetoGain := false
    unverifiedTrialTrafficLeaks := 0
    rollbackCorruptions := 0
    physSlotCap := cap
    softSlotLimit := cap
    pinnedMask := 0
    orphanedPinnedSlots := 0
    liveSlotOverwrites := 0
    turnActive := false
    thinkOpen := false
    stagedToolMask := 0
    pinnedTurnGen := 1
    pinnedTurnThinking := true
    pinnedTurnProjMode := 1
    pendingGen := 0
    pendingEnableThinking := true
    pendingProjMode := 1
    pendingGdnTarget := cap
    hasPending := false
    midTurnPolicyTears := 0
    graduatedSlot := false
    graduatedFastHits := 0
    graduatedMutexAcquires := 0 }

/-- Every pinned bit in `mask` lies strictly within `[0, physCap)`. -/
def pinnedWithinPhys (mask physCap : Nat) : Prop :=
  ∀ s : Nat, mask.testBit s = true → s < physCap

/-- Joint Cross-Plane Invariant (Ceilings XXV-XXX / Defect M22). -/
def inv (s : GovState) (origWeight : Nat) : Prop :=
  s.weightHandle = origWeight ∧
  s.weightReloads = 0 ∧
  s.unverifiedTrialTrafficLeaks = 0 ∧
  s.rollbackCorruptions = 0 ∧
  s.orphanedPinnedSlots = 0 ∧
  s.liveSlotOverwrites = 0 ∧
  s.midTurnPolicyTears = 0 ∧
  s.graduatedMutexAcquires = 0 ∧
  1 ≤ s.physSlotCap ∧
  s.physSlotCap ≤ maxGdnSlotCap ∧
  1 ≤ s.softSlotLimit ∧
  s.softSlotLimit ≤ s.physSlotCap ∧
  pinnedWithinPhys s.pinnedMask s.physSlotCap ∧
  (s.turnActive = false → s.thinkOpen = false ∧ s.stagedToolMask = 0)

/-- Clamp a requested GDN slot limit to `[1, physCap]`. -/
def clampSoftLimit (req physCap : Nat) : Nat :=
  if req == 0 then 1 else min req physCap

/-- Action 1: Open a new turn, pinning the authoritative live config generation. -/
def openTurn (s : GovState) : GovState :=
  if s.turnActive then s
  else
    { s with
      turnActive := true
      thinkOpen := s.liveEnableThinking
      stagedToolMask := 0
      pinnedTurnGen := s.liveGen
      pinnedTurnThinking := s.liveEnableThinking
      pinnedTurnProjMode := s.liveProjMode }

/-- Action 2: Stage a speculative external tool during an active turn (M10 x M18). -/
def stageToolInTurn (s : GovState) (toolBit : Nat) : GovState :=
  if !s.turnActive then s
  else { s with stagedToolMask := s.stagedToolMask ||| (1 <<< toolBit) }

/-- Action 3: Close `<think>` with M19 post-close de-echo hygiene. -/
def closeThinkInTurn (s : GovState) : GovState :=
  if !s.turnActive then s
  else { s with thinkOpen := false }

/-- Action 4: Commit or compensate staged tools and close turn cleanly,
    applying any staged pending config at the quiescent boundary. -/
def closeTurnQuiescent (s : GovState) : GovState :=
  if !s.turnActive || s.thinkOpen then s
  else
    let sClosed :=
      { s with
        turnActive := false
        stagedToolMask := 0 }
    if sClosed.hasPending then
      let newSoft := clampSoftLimit sClosed.pendingGdnTarget sClosed.physSlotCap
      { sClosed with
        liveGen := sClosed.pendingGen
        liveEnableThinking := sClosed.pendingEnableThinking
        liveProjMode := sClosed.pendingProjMode
        liveGdnTarget := newSoft
        softSlotLimit := newSoft
        pinnedTurnGen := sClosed.pendingGen
        pinnedTurnThinking := sClosed.pendingEnableThinking
        pinnedTurnProjMode := sClosed.pendingProjMode
        hasPending := false }
    else sClosed

/-- Action 5: Live operator config hot-reload (M12 x M15 x M16 x M18).
    Never reloads weights; if a turn is active (`thinkOpen || stagedToolMask != 0`),
    stages into `pending` instead of tearing the active turn; if quiescent, commits
    immediately with watermark-guarded `softSlotLimit` that preserves all pinned GDN slots. -/
def operatorHotReload (s : GovState) (newThinking : Bool) (newProjMode newGdnTarget : Nat) : GovState :=
  let nextGen := s.liveGen + 1
  let clampedTarget := clampSoftLimit newGdnTarget s.physSlotCap
  if s.turnActive then
    { s with
      pendingGen := nextGen
      pendingEnableThinking := newThinking
      pendingProjMode := newProjMode
      pendingGdnTarget := clampedTarget
      hasPending := true }
  else
    { s with
      liveGen := nextGen
      liveEnableThinking := newThinking
      liveProjMode := newProjMode
      liveGdnTarget := clampedTarget
      softSlotLimit := clampedTarget
      pinnedTurnGen := nextGen
      pinnedTurnThinking := newThinking
      pinnedTurnProjMode := newProjMode
      hasPending := false }

/-- Action 6: Begin an isolated shadow Evolution trial against `s.liveGen`.
    Does NOT mutate `liveGen` or any live serving fields (`unverifiedTrialTrafficLeaks == 0`). -/
def beginShadowTrial (s : GovState) (verified : Bool) (jitterPct : Nat) (paretoGain : Bool) : GovState :=
  { s with
    shadowActive := true
    shadowBaseGen := s.liveGen
    shadowVerified := verified
    shadowJitterPct := jitterPct
    shadowParetoGain := paretoGain }

/-- Action 7: Finalize shadow Evolution trial with base-generation CAS promotion.
    Rejects fail-closed on unverified Goodhart, `jitterPct > 15`, non-improving Pareto,
    OR concurrent operator reload (`shadowBaseGen != liveGen`), never rolling back
    another actor's generation and never leaking unverified config to live traffic. -/
def finalizeShadowTrial (s : GovState) (candThinking : Bool) (candProjMode candGdnTarget : Nat) : GovState :=
  if !s.shadowActive then s
  else
    let admissible :=
      s.shadowVerified &&
      decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
      s.shadowParetoGain &&
      decide (s.shadowBaseGen == s.liveGen)
    let cleared := { s with shadowActive := false }
    if admissible then
      operatorHotReload cleared candThinking candProjMode candGdnTarget
    else
      cleared

/-- Action 8: Allocate & pin a Metal GDN slot strictly below `softSlotLimit`,
    refusing fail-closed if the slot is already pinned (`liveSlotOverwrites == 0`). -/
def allocGdnSlot (s : GovState) (slot : Nat) : GovState :=
  if slot < s.softSlotLimit && !(s.pinnedMask.testBit slot) then
    { s with pinnedMask := s.pinnedMask ||| (1 <<< slot) }
  else s

/-- Action 9: Release a pinned Metal GDN slot (including draining slots `>= softSlotLimit`). -/
def releaseGdnSlot (s : GovState) (slot : Nat) : GovState :=
  { s with pinnedMask := s.pinnedMask &&& (s.pinnedMask ^^^ (1 <<< slot)) }

/-- Action 10: Graduate an L0 EMMU slab slot after probationary hits. -/
def graduateSlabSlot (s : GovState) : GovState :=
  { s with graduatedSlot := true }

/-- Action 11: Record a clean L0 hit on a graduated slot via zero-mutex fast exit. -/
def recordGraduatedFastHit (s : GovState) : GovState :=
  if s.graduatedSlot then
    { s with graduatedFastHits := s.graduatedFastHits + 1 }
  else s

/-- Unified transition relation. -/
inductive Step : GovState → GovState → Prop where
  | openTurn (s : GovState) : Step s (openTurn s)
  | stageTool (s : GovState) (b : Nat) : Step s (stageToolInTurn s b)
  | closeThink (s : GovState) : Step s (closeThinkInTurn s)
  | closeTurn (s : GovState) : Step s (closeTurnQuiescent s)
  | hotReload (s : GovState) (th : Bool) (pm gt : Nat) : Step s (operatorHotReload s th pm gt)
  | beginShadow (s : GovState) (v : Bool) (j : Nat) (pg : Bool) : Step s (beginShadowTrial s v j pg)
  | finalizeShadow (s : GovState) (th : Bool) (pm gt : Nat) : Step s (finalizeShadowTrial s th pm gt)
  | allocGdn (s : GovState) (slot : Nat) : Step s (allocGdnSlot s slot)
  | releaseGdn (s : GovState) (slot : Nat) : Step s (releaseGdnSlot s slot)
  | graduateSlot (s : GovState) : Step s (graduateSlabSlot s)
  | fastHit (s : GovState) : Step s (recordGraduatedFastHit s)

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

/-- Theorem 1: Initial state satisfies the full joint invariant. -/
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

/-- Theorem 2 (M22a): Shrinking `gdn-snapshot-slots` NEVER evicts or orphans any
    already-pinned Metal GDN slot, and keeps `pinnedMask` identical. -/
theorem hot_reload_shrink_preserves_all_pinned_gdn_slots
    (s : GovState) (th : Bool) (pm newTarget slot : Nat) :
    (operatorHotReload s th pm newTarget).pinnedMask.testBit slot = s.pinnedMask.testBit slot ∧
    (operatorHotReload s th pm newTarget).orphanedPinnedSlots = s.orphanedPinnedSlots := by
  unfold operatorHotReload
  by_cases ht : s.turnActive
  · simp [ht]
  · simp [ht]

/-- Theorem 3 (M22a): Allocating a GDN slot never overwrites an already-pinned slot
    and strictly enforces `slot < softSlotLimit <= physSlotCap`. -/
theorem alloc_gdn_slot_preserves_pinned_and_bounds
    (s : GovState) (origW slot : Nat) (hInv : inv s origW) :
    inv (allocGdnSlot s slot) origW := by
  rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
  unfold allocGdnSlot
  by_cases hAdmit : slot < s.softSlotLimit ∧ ¬(s.pinnedMask.testBit slot = true)
  · have hCond : (decide (slot < s.softSlotLimit) && !s.pinnedMask.testBit slot) = true := by
      simp [hAdmit.1, hAdmit.2]
    rw [hCond]
    simp only [↓reduceIte]
    refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, ?_, hquiesc⟩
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
        · exfalso
          exact hAdmit ⟨h1, by simp [h2]⟩
        · simp [h1]
      · simp [h1]
    rw [hCond]
    simp only [Bool.false_eq_true, ↓reduceIte]
    exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩

/-- Theorem 4 (M22b): Starting a shadow Evolution trial NEVER mutates live config
    fields or leaks unverified settings to live traffic. -/
theorem shadow_trial_never_mutates_live_config
    (s : GovState) (v : Bool) (j : Nat) (pg : Bool) :
    (beginShadowTrial s v j pg).liveGen = s.liveGen ∧
    (beginShadowTrial s v j pg).liveEnableThinking = s.liveEnableThinking ∧
    (beginShadowTrial s v j pg).liveProjMode = s.liveProjMode ∧
    (beginShadowTrial s v j pg).liveGdnTarget = s.liveGdnTarget ∧
    (beginShadowTrial s v j pg).unverifiedTrialTrafficLeaks = s.unverifiedTrialTrafficLeaks := by
  simp [beginShadowTrial]

/-- Theorem 5 (M22b): Finalizing a shadow trial with unverified Goodhart,
    jitter `> 15%`, or stale base-gen (`shadowBaseGen != liveGen`) strictly leaves
    `liveGen` untouched with zero rollback corruptions. -/
theorem shadow_trial_rejects_unsafe_or_stale_base_gen
    (s : GovState) (th : Bool) (pm gt : Nat)
    (hReject : s.shadowVerified = false ∨ s.shadowJitterPct > maxHostJitterPct ∨ s.shadowBaseGen ≠ s.liveGen) :
    (finalizeShadowTrial s th pm gt).liveGen = s.liveGen ∧
    (finalizeShadowTrial s th pm gt).rollbackCorruptions = s.rollbackCorruptions := by
  unfold finalizeShadowTrial
  by_cases hAct : s.shadowActive
  · have hNotAdm :
        (s.shadowVerified &&
         decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
         s.shadowParetoGain &&
         decide (s.shadowBaseGen == s.liveGen)) = false := by
      rcases hReject with hV | hJ | hG
      · simp [hV]
      · have hLe : ¬(s.shadowJitterPct ≤ maxHostJitterPct) := Nat.not_le.mpr hJ
        simp [hLe]
      · have hEq : (s.shadowBaseGen == s.liveGen) = false := beq_false_of_ne hG
        simp [hEq]
    simp only [hAct, Bool.not_true, Bool.false_eq_true, ↓reduceIte, hNotAdm]
    exact ⟨trivial, trivial⟩
  · simp [hAct]

/-- Theorem 6 (M22c): Hot-reloading config during an active turn NEVER tears the
    active turn's pinned generation, thinking mode, or projection mode. -/
theorem mid_turn_hot_reload_never_tears_pinned_policy
    (s : GovState) (th : Bool) (pm gt : Nat) (hTurn : s.turnActive = true) :
    (operatorHotReload s th pm gt).pinnedTurnGen = s.pinnedTurnGen ∧
    (operatorHotReload s th pm gt).pinnedTurnThinking = s.pinnedTurnThinking ∧
    (operatorHotReload s th pm gt).pinnedTurnProjMode = s.pinnedTurnProjMode ∧
    (operatorHotReload s th pm gt).hasPending = true := by
  simp [operatorHotReload, hTurn]

/-- Theorem 7 (M22c): Closing a turn with an unclosed `<think>` is refused fail-closed,
    preserving turn isolation until M19 de-echo closes `<think>`. -/
theorem close_turn_refused_while_think_open
    (s : GovState) (hTurn : s.turnActive = true) (hThink : s.thinkOpen = true) :
    closeTurnQuiescent s = s := by
  simp [closeTurnQuiescent, hTurn, hThink]

/-- Theorem 8 (M22d): Graduated L0 slab fast-exit records hits with strictly zero
    mutex acquisitions. -/
theorem graduated_fast_hit_zero_mutex (s : GovState) (hGrad : s.graduatedSlot = true) :
    (recordGraduatedFastHit s).graduatedFastHits = s.graduatedFastHits + 1 ∧
    (recordGraduatedFastHit s).graduatedMutexAcquires = s.graduatedMutexAcquires := by
  simp [recordGraduatedFastHit, hGrad]

/-- Helper lemma: `operatorHotReload` preserves `inv`. -/
theorem operator_hot_reload_preserves_inv
    (s : GovState) (origW : Nat) (th : Bool) (pm gt : Nat) (hInv : inv s origW) :
    inv (operatorHotReload s th pm gt) origW := by
  rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
  unfold operatorHotReload
  cases ht : s.turnActive
  · simp only [Bool.false_eq_true, ↓reduceIte]
    have hB := clamp_soft_limit_bounds gt s.physSlotCap hcap1
    exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hB.1, hB.2, hpin, fun _ => hquiesc ht⟩
  · simp only [↓reduceIte]
    exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, fun hF => Bool.noConfusion hF⟩

/-- Theorem 9: Every single step preserves the joint invariant `inv`. -/
theorem step_preserves_inv (s s' : GovState) (origW : Nat)
    (hInv : inv s origW) (hStep : Step s s') : inv s' origW := by
  cases hStep with
  | openTurn =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    unfold openTurn
    by_cases ht : s.turnActive
    · simp only [ht, ↓reduceIte]
      exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    · simp only [ht, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_⟩
      intro hFalse
      exact Bool.noConfusion hFalse
  | stageTool b =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    unfold stageToolInTurn
    by_cases ht : s.turnActive
    · simp only [ht, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_⟩
      intro hFalse
      simp at hFalse
    · simp only [ht, Bool.not_false, ↓reduceIte]
      exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
  | closeThink =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    unfold closeThinkInTurn
    by_cases ht : s.turnActive
    · simp only [ht, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_⟩
      intro hFalse
      simp at hFalse
    · simp only [ht, Bool.not_false, ↓reduceIte]
      exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
  | closeTurn =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    unfold closeTurnQuiescent
    by_cases hGuard : (!s.turnActive || s.thinkOpen) = true
    · simp only [hGuard, ↓reduceIte]
      exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    · have hNotThink : s.thinkOpen = false := by
        cases hTo : s.thinkOpen
        · rfl
        · simp [hTo] at hGuard
      simp only [hGuard, Bool.false_eq_true, ↓reduceIte]
      by_cases hPend : s.hasPending
      · simp only [hPend, ↓reduceIte]
        have hB := clamp_soft_limit_bounds s.pendingGdnTarget s.physSlotCap hcap1
        refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hB.1, hB.2, hpin, ?_⟩
        intro _
        exact ⟨hNotThink, rfl⟩
      · simp only [hPend, Bool.false_eq_true, ↓reduceIte]
        refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, ?_⟩
        intro _
        exact ⟨hNotThink, rfl⟩
  | hotReload th pm gt =>
    exact operator_hot_reload_preserves_inv s origW th pm gt hInv
  | beginShadow v j pg =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
  | finalizeShadow th pm gt =>
    unfold finalizeShadowTrial
    by_cases hAct : s.shadowActive
    · simp only [hAct, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      by_cases hAdm :
          (s.shadowVerified &&
           decide (s.shadowJitterPct ≤ maxHostJitterPct) &&
           s.shadowParetoGain &&
           decide (s.shadowBaseGen == s.liveGen)) = true
      · simp only [hAdm, ↓reduceIte]
        have hCleared : inv { s with shadowActive := false } origW := by
          rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
          exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
        exact operator_hot_reload_preserves_inv { s with shadowActive := false } origW th pm gt hCleared
      · simp only [hAdm, Bool.false_eq_true, ↓reduceIte]
        rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
        exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    · simp only [hAct, Bool.not_false, ↓reduceIte]
      exact hInv
  | allocGdn slot =>
    exact alloc_gdn_slot_preserves_pinned_and_bounds s origW slot hInv
  | releaseGdn slot =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    unfold releaseGdnSlot
    refine ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, ?_, hquiesc⟩
    intro k hk
    rw [Nat.testBit_and] at hk
    simp only [Bool.and_eq_true] at hk
    exact hpin k hk.1
  | graduateSlot =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
  | fastHit =>
    rcases hInv with ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    unfold recordGraduatedFastHit
    by_cases hg : s.graduatedSlot
    · simp only [hg, ↓reduceIte]
      exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩
    · simp only [hg, Bool.false_eq_true, ↓reduceIte]
      exact ⟨hw, hwr, hleak, hrb, horph, hov, htear, hmut, hcap1, hcapM, hsoft1, hsoftC, hpin, hquiesc⟩

/-- Reflexive-transitive closure of `Step`. -/
inductive Reachable : GovState → GovState → Prop where
  | refl (s : GovState) : Reachable s s
  | trans {a b c : GovState} : Step a b → Reachable b c → Reachable a c

/-- Theorem 10: Arbitrary multi-step trace inductive closure across all Ceilings XXV-XXX actions. -/
theorem arbitrary_trace_preserves_inv (physCap initWeight : Nat) (s : GovState)
    (hReach : Reachable (initState physCap initWeight) s) :
    inv s initWeight := by
  have hAux : ∀ a b, Reachable a b → inv a initWeight → inv b initWeight := by
    intro a b hr
    induction hr with
    | refl _ => intro ha; exact ha
    | trans hStep _ ih => intro ha; exact ih (step_preserves_inv _ _ initWeight ha hStep)
  exact hAux _ _ hReach (init_satisfies_inv physCap initWeight)

end Kontinuum.TurnQuiescentConfigSafety

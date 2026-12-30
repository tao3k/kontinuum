import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Surge Wave-Union Parity, Concurrent DAG Barrier Elision,
Mid-Turn Zero-NVMe Tier-2 to Surge Blit Promotion, Calm Working-Set Surge Sizing,
and Partial-Surge Anti-Cliff Governance (`SWU-1..SWU-5`).

Pure Lean 4 stdlib (zero Mathlib, zero `sorry`, zero custom axioms).
Mirrored 1-to-1 by:
  - `runtime/wavefront/features/elastic-wavefront-moe/surge-wave-union-dag-policy.ss`
  - `dev/proofs/cbmc/surge-wave-union-dag-blit-c11/harness.c`
  - `dev/proofs/lean/BeyondTransformerEdvm/DomainEquivalenceOracle.lean`
-/

namespace BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw

open LeanPoo.Verification

-- ============================================================================
-- Law SWU-1: Surge Wave-Union Coalesced Speculative Floor, Union Cap & LM-Head Fusion
-- ============================================================================

def swuCoalescedSpecFloorQ16
    (certRank resFloorQ16 batch : Nat) (surge1cb : Bool) : Nat :=
  if batch > 16 || certRank >= 2 || resFloorQ16 >= 65536 then
    65536
  else if surge1cb then
    if batch >= 2 || (certRank == 0 && resFloorQ16 < 52429) then
      39322
    else
      Nat.max 52429 (Nat.min 65536 resFloorQ16)
  else
    Nat.max 39322 (Nat.min 65536 resFloorQ16)

theorem swu_coalesced_spec_floor_exact_immutable
    (certRank resFloorQ16 batch : Nat) (surge1cb : Bool)
    (h : batch > 16 ∨ certRank >= 2 ∨ resFloorQ16 >= 65536) :
    swuCoalescedSpecFloorQ16 certRank resFloorQ16 batch surge1cb = 65536 := by
  unfold swuCoalescedSpecFloorQ16
  rcases h with h1 | h2 | h3
  · have hb : decide (batch > 16) = true := decide_eq_true h1
    simp [hb]
  · have hc : decide (certRank >= 2) = true := decide_eq_true h2
    simp [hc]
  · have hf : decide (resFloorQ16 >= 65536) = true := decide_eq_true h3
    simp [hf]

theorem swu_coalesced_spec_floor_bkl_enables_gpu_mass_fastpath
    (resFloorQ16 batch : Nat)
    (hb : batch <= 16) (hf : resFloorQ16 < 52429) :
    swuCoalescedSpecFloorQ16 0 resFloorQ16 batch true = 39322 ∧
    swuCoalescedSpecFloorQ16 0 resFloorQ16 batch true < 42598 := by
  unfold swuCoalescedSpecFloorQ16
  have h1 : decide (batch > 16) = false := decide_eq_false (by omega)
  have h2 : decide (resFloorQ16 >= 65536) = false := decide_eq_false (by omega)
  have h3 : decide (resFloorQ16 < 52429) = true := decide_eq_true hf
  simp [h1, h2, h3]

theorem swu_coalesced_spec_floor_argmax_spec_enables_gpu_mass_fastpath
    (certRank resFloorQ16 batch : Nat)
    (hb1 : 2 <= batch) (hb2 : batch <= 16)
    (hrk : certRank < 2) (hf : resFloorQ16 < 65536) :
    swuCoalescedSpecFloorQ16 certRank resFloorQ16 batch true = 39322 ∧
    swuCoalescedSpecFloorQ16 certRank resFloorQ16 batch true < 42598 := by
  unfold swuCoalescedSpecFloorQ16
  have h1 : decide (batch > 16) = false := decide_eq_false (by omega)
  have h2 : decide (certRank >= 2) = false := decide_eq_false (by omega)
  have h3 : decide (resFloorQ16 >= 65536) = false := decide_eq_false (by omega)
  have h4 : decide (batch >= 2) = true := decide_eq_true hb1
  simp [h1, h2, h3, h4]

theorem swu_coalesced_spec_floor_bounds
    (certRank resFloorQ16 batch : Nat) (surge1cb : Bool) :
    39322 <= swuCoalescedSpecFloorQ16 certRank resFloorQ16 batch surge1cb ∧
    swuCoalescedSpecFloorQ16 certRank resFloorQ16 batch surge1cb <= 65536 := by
  unfold swuCoalescedSpecFloorQ16
  split
  · omega
  · cases surge1cb
    · simp only [Bool.false_eq_true, ↓reduceIte]
      exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨by omega, Nat.min_le_left _ _⟩⟩
    · simp only [↓reduceIte]
      split
      · omega
      · exact ⟨Nat.le_trans (by omega) (Nat.le_max_left _ _),
               Nat.max_le.mpr ⟨by omega, Nat.min_le_left _ _⟩⟩

def swuSurgeSpecUnionCap
    (surge1cb : Bool)
    (flSpecQ16 batch topK effCap nExperts capPct : Nat) : Nat :=
  if !surge1cb || flSpecQ16 >= 65536 || batch < 2 || batch > 16 ||
     topK == 0 || effCap == 0 || nExperts == 0 || capPct == 0 then
    0
  else
    let effPct  := Nat.max 100 (Nat.min 300 capPct)
    let rawCap  := (topK * effPct + 99) / 100
    let minCap  := topK + (if topK >= 4 then 2 else 1)
    let bStep   := (topK + 3) / 4
    let bBudget := topK + (batch - 1) * bStep
    let bounded := Nat.max minCap (Nat.min rawCap bBudget)
    let limEff  := Nat.min bounded (Nat.min effCap nExperts)
    Nat.min 255 limEff

theorem swu_surge_union_cap_zero_ulp_unbounded
    (surge1cb : Bool) (flSpecQ16 batch topK effCap nExperts capPct : Nat)
    (hExact : flSpecQ16 >= 65536) :
    swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct = 0 := by
  unfold swuSurgeSpecUnionCap
  have hf : decide (flSpecQ16 >= 65536) = true := decide_eq_true hExact
  simp [hf]

theorem swu_surge_union_cap_bounds
    (surge1cb : Bool) (flSpecQ16 batch topK effCap nExperts capPct : Nat) :
    swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct <= 255 ∧
    swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct <= effCap ∧
    swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct <= nExperts := by
  unfold swuSurgeSpecUnionCap
  split
  · exact ⟨by omega, Nat.zero_le _, Nat.zero_le _⟩
  · refine ⟨Nat.min_le_left _ _, ?_, ?_⟩
    · exact Nat.le_trans (Nat.min_le_right _ _)
        (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _))
    · exact Nat.le_trans (Nat.min_le_right _ _)
        (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _))

def swuSurgeLmheadTailFuseAdmissible
    (batch cap nExperts : Nat) (surge1cb fullMode : Bool) (consecClean : Nat) : Bool :=
  decide (batch == 1) ||
  decide (nExperts > 0 ∧ cap >= nExperts) ||
  (surge1cb && decide (1 <= batch ∧ batch <= 16) && (fullMode || decide (consecClean >= 1)))

theorem swu_lmhead_tail_fuse_rejects_partial_prefill
    (batch cap nExperts consecClean : Nat) (surge1cb fullMode : Bool)
    (hB : batch > 16) (hPartial : cap < nExperts) :
    swuSurgeLmheadTailFuseAdmissible batch cap nExperts surge1cb fullMode consecClean = false := by
  unfold swuSurgeLmheadTailFuseAdmissible
  have h1 : (batch == 1) = false := beq_false_of_ne (by omega)
  have h2 : decide (nExperts > 0 ∧ cap >= nExperts) = false := decide_eq_false (by omega)
  have h3 : decide (1 <= batch ∧ batch <= 16) = false := decide_eq_false (by omega)
  simp [h1, h2, h3]

-- ============================================================================
-- Law SWU-2: Surge Single-CB Concurrent DAG Barrier Elision Admission
-- ============================================================================

def swuSurgeConcurrentDagAdmissible
    (dagEnabled okTpl : Bool) (batch cap nExperts : Nat) (surge1cb : Bool) : Bool :=
  dagEnabled && okTpl && decide (1 <= batch ∧ batch <= 16) &&
  (decide (nExperts > 0 ∧ cap >= nExperts) || surge1cb)

theorem swu_concurrent_dag_requires_enabled_and_template
    (dagEnabled okTpl : Bool) (batch cap nExperts : Nat) (surge1cb : Bool)
    (h : dagEnabled = false ∨ okTpl = false ∨ batch = 0 ∨ batch > 16) :
    swuSurgeConcurrentDagAdmissible dagEnabled okTpl batch cap nExperts surge1cb = false := by
  unfold swuSurgeConcurrentDagAdmissible
  rcases h with h1 | h2 | h3 | h4
  · simp [h1]
  · simp [h2]
  · subst h3; simp
  · have hb : decide (1 <= batch ∧ batch <= 16) = false := decide_eq_false (by omega)
    simp [hb]

-- ============================================================================
-- Law SWU-3: Mid-Turn Zero-NVMe Tier-2 -> Surge Online Blit Promotion
-- Returns: `0` = NOOP, `1` = BLIT_FREE_SLOT, `2` = BLIT_REPLACE_COLD.
-- ============================================================================

def swuMidturnT2BlitAction
    (slabClosed isPrefill inTier1 inSurge t2Inflight : Bool)
    (batch pressureLevel swapoutPps surgeCap surgeLive
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff vicAff hystPct : Nat) : Nat :=
  if slabClosed || isPrefill || inTier1 || inSurge || t2Inflight ||
     batch < 1 || batch > 8 ||
     pressureLevel > 0 || swapoutPps > 0 ||
     surgeCap == 0 || t2Slot >= stageCap || compEp < t2GpuEp ||
     waveBlits >= maxWaveBlits then
    0
  else if surgeLive < surgeCap then
    1
  else if surgeCap >= 8 && waveBlits < Nat.min 2 maxWaveBlits &&
          candAff > 0 && candAff * 100 >= vicAff * (100 + hystPct) then
    2
  else
    0

theorem swu_midturn_t2_blit_fail_closed_under_pressure_or_hazard
    (slabClosed isPrefill inTier1 inSurge t2Inflight : Bool)
    (batch pressureLevel swapoutPps surgeCap surgeLive
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff vicAff hystPct : Nat)
    (h : slabClosed = true ∨ isPrefill = true ∨ t2Inflight = true ∨
         pressureLevel > 0 ∨ swapoutPps > 0 ∨ compEp < t2GpuEp ∨
         waveBlits >= maxWaveBlits) :
    swuMidturnT2BlitAction slabClosed isPrefill inTier1 inSurge t2Inflight
      batch pressureLevel swapoutPps surgeCap surgeLive
      t2Slot stageCap t2GpuEp compEp
      waveBlits maxWaveBlits candAff vicAff hystPct = 0 := by
  unfold swuMidturnT2BlitAction
  rcases h with h1 | h2 | h3 | h4 | h5 | h6 | h7
  · simp [h1]
  · simp [h2]
  · simp [h3]
  · have hp : decide (pressureLevel > 0) = true := decide_eq_true h4; simp [hp]
  · have hs : decide (swapoutPps > 0) = true := decide_eq_true h5; simp [hs]
  · have he : decide (compEp < t2GpuEp) = true := decide_eq_true h6; simp [he]
  · have hw : decide (waveBlits >= maxWaveBlits) = true := decide_eq_true h7; simp [hw]

theorem swu_midturn_t2_blit_action_bounded
    (slabClosed isPrefill inTier1 inSurge t2Inflight : Bool)
    (batch pressureLevel swapoutPps surgeCap surgeLive
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff vicAff hystPct : Nat) :
    swuMidturnT2BlitAction slabClosed isPrefill inTier1 inSurge t2Inflight
      batch pressureLevel swapoutPps surgeCap surgeLive
      t2Slot stageCap t2GpuEp compEp
      waveBlits maxWaveBlits candAff vicAff hystPct <= 2 := by
  unfold swuMidturnT2BlitAction
  split
  · omega
  · split
    · omega
    · split <;> omega

-- ============================================================================
-- Law SWU-4: Calm-Host Working-Set Surge Target (Strictly Bounded by OEH-1 scap)
-- ============================================================================

def swuWorkingSetSurgeTarget
    (scap baseCap nExperts topK observedMaxC : Nat)
    (hasSpecDrafter : Bool) : Nat :=
  if scap == 0 || observedMaxC == 0 then
    0
  else
    let kMin    := if topK == 0 then 1 else topK
    let wsPct   := if hasSpecDrafter then 50 else 40
    let wsFloor := (nExperts * wsPct + 99) / 100
    let wsExtra := if baseCap < wsFloor then wsFloor - baseCap else 0
    let obsNeed := observedMaxC + kMin * 2
    let kWs     := kMin * 4
    let target  := Nat.max obsNeed (Nat.max kWs wsExtra)
    Nat.min scap target

theorem swu_working_set_surge_target_le_scap
    (scap baseCap nExperts topK observedMaxC : Nat)
    (hasSpecDrafter : Bool) :
    swuWorkingSetSurgeTarget scap baseCap nExperts topK observedMaxC hasSpecDrafter <= scap := by
  unfold swuWorkingSetSurgeTarget
  split
  · exact Nat.zero_le _
  · exact Nat.min_le_left _ _

theorem swu_working_set_surge_target_zero_when_unobserved_or_pressured
    (scap baseCap nExperts topK observedMaxC : Nat)
    (hasSpecDrafter : Bool)
    (h : scap = 0 ∨ observedMaxC = 0) :
    swuWorkingSetSurgeTarget scap baseCap nExperts topK observedMaxC hasSpecDrafter = 0 := by
  unfold swuWorkingSetSurgeTarget
  rcases h with h1 | h2
  · subst h1; simp
  · subst h2; simp

-- ============================================================================
-- Law SWU-5: Partial-Surge Asymmetric Prose Certificate Anti-Cliff
-- Returns packed `nextGov + nextEff * 4 + (min 255 nextDwell) * 16`, or `65535`
-- sentinel when outside partial-Surge prose (`delegate unchanged to legacy law`).
-- ============================================================================

def swuPartialSurgeCertOverrideAdmissible
    (asymRootExact partialSurge inProtectedSpan : Bool)
    (callerFloorRank : Nat) : Bool :=
  asymRootExact && partialSurge && (!inProtectedSpan) && decide (callerFloorRank < 2)

def swuPartialSurgeCertNextPacked
    (asymRootExact partialSurge inProtectedSpan fresh : Bool)
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : Nat) : Nat :=
  if !swuPartialSurgeCertOverrideAdmissible asymRootExact partialSurge inProtectedSpan callerFloorRank then
    65535
  else
    let c  := Nat.min 2 curGovRank
    let f  := Nat.min 2 callerFloorRank
    let dw := calmDwell
    let pack := fun (ng ne nd : Nat) => ng + ne * 4 + Nat.min 255 nd * 16
    if !fresh then
      pack 2 2 0
    else if hMbits > 3500 || marginMilli < 250 then
      let tgt := Nat.max f 1
      pack tgt tgt 0
    else if hMbits > 2500 then
      if c == 2 && hMbits + 250 <= 3500 then
        if dw >= 1 then
          let tgt := Nat.max f 1
          pack tgt tgt 0
        else
          pack 2 2 (dw + 1)
      else
        let tgt := Nat.max f c
        pack tgt tgt 0
    else
      if c <= f then
        pack f f (dw + 1)
      else if (c >= 2 && hMbits + 250 <= 3500) || (c < 2 && hMbits + 250 <= 2500) then
        if dw >= 1 then
          let nxt := Nat.max f (c - 1)
          pack nxt nxt 0
        else
          pack c (Nat.max f c) (dw + 1)
      else
        pack c (Nat.max f c) 0

theorem swu_partial_surge_cert_preserves_zero_ulp_caller
    (asymRootExact partialSurge inProtectedSpan fresh : Bool)
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : Nat)
    (hExact : callerFloorRank >= 2) :
    swuPartialSurgeCertNextPacked asymRootExact partialSurge inProtectedSpan fresh
      curGovRank callerFloorRank calmDwell hMbits marginMilli = 65535 := by
  unfold swuPartialSurgeCertNextPacked swuPartialSurgeCertOverrideAdmissible
  have hf : decide (callerFloorRank < 2) = false := decide_eq_false (by omega)
  simp [hf]

theorem swu_partial_surge_cert_stale_sensor_fails_closed
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : Nat)
    (hf : callerFloorRank < 2) :
    swuPartialSurgeCertNextPacked true true false false
      curGovRank callerFloorRank calmDwell hMbits marginMilli = 10 := by
  unfold swuPartialSurgeCertNextPacked swuPartialSurgeCertOverrideAdmissible
  have h1 : decide (callerFloorRank < 2) = true := decide_eq_true hf
  simp [h1]

theorem swu_partial_surge_cert_fresh_prose_spike_caps_at_argmax
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : Nat)
    (hf : callerFloorRank < 2) (hSpike : hMbits > 3500) :
    (swuPartialSurgeCertNextPacked true true false true
      curGovRank callerFloorRank calmDwell hMbits marginMilli / 4) % 4 = 1 := by
  unfold swuPartialSurgeCertNextPacked swuPartialSurgeCertOverrideAdmissible
  have h1 : decide (callerFloorRank < 2) = true := decide_eq_true hf
  have h2 : decide (hMbits > 3500) = true := decide_eq_true hSpike
  have h3 : Nat.min 2 callerFloorRank = callerFloorRank := Nat.min_eq_right (by omega)
  have h4 : Nat.max callerFloorRank 1 = 1 := Nat.max_eq_right (by omega)
  simp [h1, h2, h3, h4]

-- ============================================================================
-- Constructive Refutation: Omitting `u_cap` & Passing Inverted `fl_spec = 45430`
-- ============================================================================

structure SwuAuditCase where
  resFloorQ16 : Nat
  batch       : Nat
  topK        : Nat
  effCap      : Nat
  nExperts    : Nat
  capPct      : Nat
  deriving DecidableEq, Repr

private def witnessInvertedSpecFloor : SwuAuditCase :=
  { resFloorQ16 := 45430, batch := 8, topK := 8, effCap := 64, nExperts := 128, capPct := 200 }

def safeSpecFloorSpec (x : SwuAuditCase) : Nat :=
  swuCoalescedSpecFloorQ16 0 x.resFloorQ16 x.batch true

def legacyInvertedSpecFloor (x : SwuAuditCase) : Nat :=
  Nat.max 39322 (Nat.min 65536 x.resFloorQ16)

theorem legacy_inverted_spec_floor_refuted :
    ¬ (∀ x : SwuAuditCase,
        decide (legacyInvertedSpecFloor x < 42598 ∧
                legacyInvertedSpecFloor x = safeSpecFloorSpec x) = true) :=
  refuteOptimization_disproves
    [witnessInvertedSpecFloor]
    safeSpecFloorSpec
    legacyInvertedSpecFloor
    (fun _ safe cand => decide (cand < 42598 ∧ cand = safe))
    witnessInvertedSpecFloor
    (by decide)

end BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw

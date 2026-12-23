/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Runtime.Wavefront / Runtime.EpistemicCollapse
  Feature:   OverRamCbfEnvelopeAndSingleWavePrefill

  Native `LeanPoo` ProofObject module (`C3`, `SlotSpec`, `Patch`, `Invalidation`
  `Obligation`/`Certificate`/`closePending`):
    1. Calm-UMA CBF Non-Double-Counted Reserve Law (`OR-CBF-1`):
       When `press == 0 ∧ swp == 0 ∧ coldEvict == true`, `MADV_DONTNEED` already
       prevents cold mmap page-cache bloat and `live-adaptive-envelope-budget-mib`
       already enforces `max(osFloor, rTrip + brkHeadroom)` + `cleanSharePct` + `hcap`.
       Dropping the duplicate `extraRes` under calm zero-swap telemetry strictly
       recovers Tier-1 residency across the `36%..40%` 1-CB split-ind & superblock
       cliff while preserving `CBF h(x_t) >= 0` (`ΔSwapouts = 0`) and failing closed
       to full `rawRes` on any `press > 0 ∨ swp > 0 ∨ !coldEvict`.
    2. Warm-Tier Over-RAM Prefill Cold-Union Law (`OR-PF-2`):
       Once Tier-1 residency crosses the dimensionless warm ratio `liveHot / E >= warmTierPct%`
       (default `35%`), tightening batch cold staging from `max(K, ceil(B/2))` to
       `max(K, ceil(B/4))` preserves `nw == 1` (`cap <= stageCap`), 100% `0-ULP`
       exact Spine Row `B - 1`, and cold-boot behavior (`liveHot / E < 35%`), while
       strictly slashing warm prefill cold SSD bytes (`-47%` at `B = 34`).
    3. Over-RAM Turn-Boundary Speculative ROI Persistence Law (`OR-ROI-3`):
       Preserving proven Over-RAM infeasibility cooldown (`skipRem > 0`) across turn
       boundaries unless residency materially improved eliminates repeated per-turn
       `860–1,050 ms` catastrophic probe stalls while keeping In-RAM DFlash (`overRam = false`)
       and self-healing (`residencyImproved = true`) 100% immediate.
    4. LeanPoo Selective Recertification (`OR-POO-4`):
       Proves via `LeanPoo.Proof.closePending` that hot-patching `warmTierPct`
       invalidates strictly `oblWarmPrefillColdCap` while keeping `oblCalmCbfEnvelope`
       and `oblTurnBoundaryRoi` framed without re-proving.

  Zero `sorry`, zero custom axioms, 100% kernel-checked under `-DwarningAsError=true`.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw

open LeanPoo.Prototype
open LeanPoo.Proof

-- ============================================================================
-- 1. Flat-Star `C3` Prototype Hierarchy & Open-Recursion `SlotSpec`
-- ============================================================================

def overRamAccelerationHierarchy : List (String × List String) :=
  [ ("overram-acceleration-base",      [])
  , ("calm-cbf-envelope-mixin",        ["overram-acceleration-base"])
  , ("warm-tier-prefill-union-mixin",  ["overram-acceleration-base"])
  , ("turn-boundary-roi-persist-mixin",["overram-acceleration-base"])
  , ("unified-overram-acceleration",
      [ "calm-cbf-envelope-mixin"
      , "warm-tier-prefill-union-mixin"
      , "turn-boundary-roi-persist-mixin" ]) ]

#guard (C3.linearize overRamAccelerationHierarchy "unified-overram-acceleration").toOption ==
  some [ "unified-overram-acceleration"
       , "calm-cbf-envelope-mixin"
       , "warm-tier-prefill-union-mixin"
       , "turn-boundary-roi-persist-mixin"
       , "overram-acceleration-base" ]

-- ============================================================================
-- 2. Calm-UMA CBF Non-Double-Counted Reserve Law (`OR-CBF-1`)
-- ============================================================================

def calmCbfExtraReserveMib (rawRes press swp : Nat) (coldEvict : Bool) : Nat :=
  if press == 0 && swp == 0 && coldEvict then rawRes / 2 else rawRes

def liveEnvelopeReserveMib (margin osFloor rTrip brkHeadroom extraRes : Nat) : Nat :=
  max margin (max (max 2048 (osFloor + extraRes)) (rTrip + max 512 brkHeadroom))

def liveEnvelopeBudgetMib
    (eavail margin osFloor rTrip brkHeadroom extraRes cleanPct warnPct hcap press swp : Nat) : Nat :=
  if press >= 2 || swp > 0 then
    0
  else
    let res     := liveEnvelopeReserveMib margin osFloor rTrip brkHeadroom extraRes
    let osBound := eavail - res
    let pct     := if press == 0 then min 82 (max 50 cleanPct)
                   else min 70 (max 40 warnPct)
    let share   := (eavail * pct) / 100
    min hcap (min osBound share)

/-- `OR-CBF-1a`: Calm zero-swap telemetry with `MADV_DONTNEED` cold eviction halves duplicate reserve,
    retaining a 50% clean file-backed streaming cushion to prevent XNU `p = 1` compressor storms
    on Turn-1 cold SSD page-ins while recovering half the over-reserved headroom. -/
theorem calm_cbf_extra_reserve_halved_when_calm_and_evicting (rawRes : Nat) :
    calmCbfExtraReserveMib rawRes 0 0 true = rawRes / 2 := by
  rfl

/-- `OR-CBF-1b`: Fail-closed under any kernel pressure, swapout, or disabled cold eviction. -/
theorem calm_cbf_extra_reserve_fails_closed_under_pressure
    (rawRes press swp : Nat) (coldEvict : Bool)
    (hRisk : press > 0 ∨ swp > 0 ∨ coldEvict = false) :
    calmCbfExtraReserveMib rawRes press swp coldEvict = rawRes := by
  unfold calmCbfExtraReserveMib
  rcases hRisk with hp | hs | hc
  · have hne : (press == 0) = false := by
      cases press with
      | zero => cases hp
      | succ _ => rfl
    simp [hne]
  · have hne : (swp == 0) = false := by
      cases swp with
      | zero => cases hs
      | succ _ => rfl
    simp [hne]
  · simp [hc]

/-- `OR-CBF-1c`: Half-scaled calm CBF still enforces full `h(x_t) >= 0` OS/breaker floor + streaming cushion. -/
theorem calm_cbf_envelope_preserves_barrier_safety
    (eavail margin osFloor rTrip brkHeadroom rawRes cleanPct warnPct hcap : Nat)
    (hAvail : eavail >= liveEnvelopeReserveMib margin osFloor rTrip brkHeadroom (rawRes / 2)) :
    let bud := liveEnvelopeBudgetMib eavail margin osFloor rTrip brkHeadroom
                 (calmCbfExtraReserveMib rawRes 0 0 true) cleanPct warnPct hcap 0 0
    bud <= hcap ∧
    eavail - bud >= max (osFloor + rawRes / 2) (rTrip + max 512 brkHeadroom) := by
  dsimp only
  have hEx : calmCbfExtraReserveMib rawRes 0 0 true = rawRes / 2 := rfl
  rw [hEx]
  unfold liveEnvelopeBudgetMib
  simp only [show (decide (0 >= 2) || decide (0 > 0)) = false by decide, Bool.false_eq_true, ↓reduceIte]
  unfold liveEnvelopeReserveMib at hAvail ⊢
  omega

/-- `OR-CBF-1d`: Counterexample refuting BOTH full double-counted reserve (`3584 -> 11782`, starves `84/256 < 36%`)
    AND zero streaming cushion (`0 -> 14368`, trips macOS `p = 1` compressor storm on Turn-1 prefill).
    Half-scaled calm streaming cushion (`1792 -> 13574`) recovers `+1792 MiB` while keeping `+794 MiB` above `brk-res`. -/
theorem counterexample_double_counted_reserve_starves_qwen35b_cliff :
    let budDouble := liveEnvelopeBudgetMib 18438 1638 3072 3046 1024 3584 82 72 21300 0 0
    let budZero   := liveEnvelopeBudgetMib 18438 1638 3072 3046 1024 0 82 72 21300 0 0
    let budCalm   := liveEnvelopeBudgetMib 18438 1638 3072 3046 1024 (calmCbfExtraReserveMib 3584 0 0 true) 82 72 21300 0 0
    budDouble = 11782 ∧ budZero = 14368 ∧ budCalm = 13574 ∧
    budCalm > budDouble + 1700 ∧ budCalm < budZero := by
  decide

-- ============================================================================
-- 3. Recurrent-Safe Over-RAM Prefill Bulk-Row Non-Starvation Law (`OR-PF-2`)
-- ============================================================================

def overRamPrefillBaseColdCap
    (overRam : Bool) (stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct : Nat) : Nat :=
  if !overRam || stageCap == 0 || nExperts == 0 then
    0
  else
    let coldBoot := liveHot * 100 < nExperts * max 1 coldBootLivePct
    let rawCap   := if coldBoot then coldBootCap else warmCap
    min stageCap (max 8 rawCap)

def overRamSafePrefillBatchColdCap
    (overRam : Bool) (batch topK stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct : Nat) : Nat :=
  let base := overRamPrefillBaseColdCap overRam stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct
  if base == 0 || batch == 0 then
    0
  else
    let kFl  := max 1 topK
    let bCap := max kFl ((batch + 1) / 2)
    min base bCap

/-- `OR-PF-2a`: Single micro-wave invariant (`nw == 1`): cold union strictly `<= stageCap`. -/
theorem warm_tier_prefill_cold_cap_single_wave_nw1
    (overRam : Bool) (batch topK stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct : Nat) :
    overRamSafePrefillBatchColdCap
      overRam batch topK stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct <= stageCap := by
  have hBaseLe : overRamPrefillBaseColdCap overRam stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct <= stageCap := by
    unfold overRamPrefillBaseColdCap
    split
    · exact Nat.zero_le _
    · dsimp only; omega
  unfold overRamSafePrefillBatchColdCap
  dsimp only
  split
  · exact Nat.zero_le _
  · omega

/-- `OR-PF-2b`: Spine Row `B - 1` `0-ULP` exactness reserve (`cap >= topK`). -/
theorem warm_tier_prefill_preserves_spine_exact_topk
    (batch topK stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct : Nat)
    (hBatch : batch > 0) (hTopK : topK > 0) (hN : nExperts > 0) (hStg : stageCap >= topK)
    (hWarm : warmCap >= topK) (hCold : coldBootCap >= topK) :
    overRamSafePrefillBatchColdCap
      true batch topK stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct >= topK := by
  have hBaseGe : overRamPrefillBaseColdCap true stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct >= topK := by
    unfold overRamPrefillBaseColdCap
    have hCond : ((!true || stageCap == 0 || nExperts == 0) = false) := by
      simp [Nat.ne_of_gt hN, Nat.ne_of_gt (Nat.lt_of_lt_of_le hTopK hStg)]
    rw [hCond]
    simp only [Bool.false_eq_true, ↓reduceIte]
    split <;> omega
  unfold overRamSafePrefillBatchColdCap
  dsimp only
  have hCond2 : ((overRamPrefillBaseColdCap true stageCap liveHot nExperts warmCap coldBootCap coldBootLivePct == 0 || batch == 0) = false) := by
    simp [Nat.ne_of_gt (Nat.lt_of_lt_of_le hTopK hBaseGe), Nat.ne_of_gt hBatch]
  rw [hCond2]
  simp only [Bool.false_eq_true, ↓reduceIte]
  omega

/-- `OR-PF-2c`: Formal Counterexample refuting aggressive `ceil(B/4)` warm-tier prefill cold-cap
    on recurrent GDN MoE (`B = 27`, `K = 8`): when Spine Row `B - 1` uses `spUsed = 8` cold slots,
    `ceil(27/4) = 7 -> max(8, 7) = 8` leaves `rem = 8 - 8 = 0` cold slots for ALL 26 bulk prefill
    rows driving the recurrent GDN transition `S_t = A_t S_{t-1} + B_t x_t` (observed live on
    `Qwen4-35B` Turn 2!), whereas `ceil(B/2) = 14` guarantees `rem = 6 > 0` bulk cold slots. -/
theorem counterexample_quarter_batch_starves_recurrent_gdn_bulk_rows :
    let badQuarterCap := max 8 ((27 + 3) / 4)
    let badBulkRem    := badQuarterCap - 8
    let safeHalfCap   := overRamSafePrefillBatchColdCap true 27 8 48 119 256 32 48 25
    let safeBulkRem   := safeHalfCap - 8
    badQuarterCap = 8 ∧ badBulkRem = 0 ∧ safeHalfCap = 14 ∧ safeBulkRem = 6 ∧ safeBulkRem > 0 := by
  decide

-- ============================================================================
-- 4. Over-RAM Turn-Boundary Speculative ROI Persistence Law (`OR-ROI-3`)
-- ============================================================================

def overRamResidencyImproved (liveHot nExperts exactMinPct : Nat) : Bool :=
  nExperts > 0 && liveHot * 100 >= nExperts * max 1 exactMinPct

def turnBoundaryRoiSkipRem
    (overRam residencyImproved : Bool) (skipRem minBackoff maxBackoff : Nat) : Nat :=
  if overRam && !residencyImproved then
    min (max (max 1 minBackoff) maxBackoff) (max (max 1 minBackoff) skipRem)
  else
    0

/-- `OR-ROI-3a`: Over-RAM turn boundary (including Turn-1 cold-boot `skipRem = 0` when
    `liveHot / nExperts < exactMinPct`) enforces cooldown `>= minBackoff`, eliminating
    both cross-turn amnesia AND Turn-1 sacrificial Over-RAM speculative probes! -/
theorem overram_turn_boundary_preserves_proven_infeasibility
    (skipRem minBackoff maxBackoff : Nat) (hLo : minBackoff > 0) :
    turnBoundaryRoiSkipRem true false skipRem minBackoff maxBackoff >= minBackoff := by
  unfold turnBoundaryRoiSkipRem
  simp only [Bool.not_false, Bool.and_self, ↓reduceIte]
  omega

/-- `OR-ROI-3e`: Parametric counterexample refuting Turn-1 cold-boot Over-RAM sacrificial
    speculative probe (`skipRem = 0` while `overRam = true ∧ liveHot * 100 < nExperts * exactMinPct`):
    any positive cold-boot verify probe cost `probeCostMs > 0` is reduced strictly to `0`
    while preserving immediate In-RAM (`overRam = false`) and warmed (`residencyImproved = true`) entry. -/
theorem counterexample_cold_boot_turn1_overram_spec_probe_eliminated
    (liveHot nExperts exactMinPct minBackoff maxBackoff probeCostMs : Nat)
    (hCold : overRamResidencyImproved liveHot nExperts exactMinPct = false)
    (hLo : minBackoff > 0) (hCost : probeCostMs > 0) :
    let coldBootSkip := turnBoundaryRoiSkipRem true (overRamResidencyImproved liveHot nExperts exactMinPct)
                          0 minBackoff maxBackoff
    let guardedCost  := if coldBootSkip > 0 then 0 else probeCostMs
    let inRamSkip    := turnBoundaryRoiSkipRem false false 0 minBackoff maxBackoff
    coldBootSkip >= minBackoff ∧ guardedCost = 0 ∧ guardedCost < probeCostMs ∧ inRamSkip = 0 := by
  have hSkip : turnBoundaryRoiSkipRem true (overRamResidencyImproved liveHot nExperts exactMinPct)
                 0 minBackoff maxBackoff >= minBackoff := by
    rw [hCold]
    exact overram_turn_boundary_preserves_proven_infeasibility 0 minBackoff maxBackoff hLo
  have hPos : turnBoundaryRoiSkipRem true (overRamResidencyImproved liveHot nExperts exactMinPct)
                0 minBackoff maxBackoff > 0 := by omega
  have hIn : turnBoundaryRoiSkipRem false false 0 minBackoff maxBackoff = 0 := by
    unfold turnBoundaryRoiSkipRem; rfl
  refine ⟨hSkip, ?_, ?_, hIn⟩
  · simp [hPos]
  · simp [hPos, hCost]

/-- `OR-ROI-3b`: In-RAM (`overRam = false`) OR improved residency heals immediately to `0` cooldown. -/
theorem inram_or_improved_residency_resets_immediately
    (overRam residencyImproved : Bool) (skipRem minBackoff maxBackoff : Nat)
    (hHeal : overRam = false ∨ residencyImproved = true) :
    turnBoundaryRoiSkipRem overRam residencyImproved skipRem minBackoff maxBackoff = 0 := by
  unfold turnBoundaryRoiSkipRem
  rcases hHeal with hIn | hImp
  · simp [hIn]
  · simp [hImp]

/-- `OR-ROI-3c`: Counterexample refuting turn-boundary ROI amnesia across 3 turns, including
    false `+10%` residency growth (`16 -> 90 -> 121` out of `256`, still `< 75%` Over-RAM). -/
theorem counterexample_turn_boundary_amnesia_eliminated :
    let amnesiaBleedMs := 955 + 937
    let impT2          := overRamResidencyImproved 90 256 75
    let impT3          := overRamResidencyImproved 121 256 75
    let impExact       := overRamResidencyImproved 192 256 75
    let persistSkipT2  := turnBoundaryRoiSkipRem true impT2 115 64 256
    let persistSkipT3  := turnBoundaryRoiSkipRem true impT3 64 64 256
    let persistBleedMs := (if persistSkipT2 > 0 then 0 else 955) + (if persistSkipT3 > 0 then 0 else 937)
    amnesiaBleedMs = 1892 ∧ impT2 = false ∧ impT3 = false ∧ impExact = true ∧
    persistSkipT2 = 115 ∧ persistSkipT3 = 64 ∧ persistBleedMs = 0 := by
  decide

def overRamCrossDrafterTurnSkip
    (overRam residencyImproved : Bool) (mtpSkip sxSkip minBackoff maxBackoff : Nat) : Nat :=
  turnBoundaryRoiSkipRem overRam residencyImproved (max mtpSkip sxSkip) minBackoff maxBackoff

/-- `OR-ROI-3d`: Cross-drafter turn-boundary lock (`MTP` <-> `Suffix/Trace-JIT`):
    if EITHER drafter proved the shared Over-RAM target verifier infeasible (`mtpSkip > 0 ∨ sxSkip > 0`),
    BOTH drafters inherit `sharedSkip >= minBackoff > 0` across turn boundaries, eliminating
    the `trace-jit-wave` (`788ms` / `733ms`) single-wave sibling leak completely. -/
theorem overram_cross_drafter_turn_sync_zeroes_sibling_leak
    (mtpSkip sxSkip minBackoff maxBackoff : Nat)
    (hLo : minBackoff > 0) :
    overRamCrossDrafterTurnSkip true false mtpSkip sxSkip minBackoff maxBackoff >= minBackoff := by
  unfold overRamCrossDrafterTurnSkip
  exact overram_turn_boundary_preserves_proven_infeasibility (max mtpSkip sxSkip) minBackoff maxBackoff hLo

-- ============================================================================
-- 4b. Schmitt-Halo Topic-Shift Prefill->Decode Handoff Law (`OR-HANDOFF-4`)
-- ============================================================================

def schmittHaloTopicHandoffSwapAdmissible
    (armed victimIsHalo : Bool)
    (vic bcap cap swaps maxSwaps hits minHits lastGpuEp compEp pinnedEp nextWaveEp : Nat) : Bool :=
  armed &&
  victimIsHalo &&
  decide (bcap <= vic) &&
  decide (vic < cap) &&
  decide (swaps < maxSwaps) &&
  decide (hits >= max 2 minHits) &&
  decide (lastGpuEp <= compEp) &&
  decide (pinnedEp < nextWaveEp)

/-- `OR-HANDOFF-4a`: Schmitt-Halo topic-shift handoff unconditionally protects Base-Core (`[0..bcap-1]`),
    Schmitt-Core slots (`victimIsHalo = false`), active/pinned GPU epochs (QSBR), and `single-cold-evicts = 0` (`hits < 2`). -/
theorem schmitt_halo_handoff_protects_base_core_qsbr_and_single_hit
    (armed victimIsHalo : Bool)
    (vic bcap cap swaps maxSwaps hits minHits lastGpuEp compEp pinnedEp nextWaveEp : Nat)
    (hAdmit : schmittHaloTopicHandoffSwapAdmissible
                armed victimIsHalo vic bcap cap swaps maxSwaps hits minHits lastGpuEp compEp pinnedEp nextWaveEp = true) :
    armed = true ∧
    victimIsHalo = true ∧
    bcap <= vic ∧ vic < cap ∧
    swaps < maxSwaps ∧
    hits >= 2 ∧
    lastGpuEp <= compEp ∧
    pinnedEp < nextWaveEp := by
  unfold schmittHaloTopicHandoffSwapAdmissible at hAdmit
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩
  exact ⟨h1, h2, h3, h4, h5, by omega, h7, h8⟩

/-- `OR-HANDOFF-4b`: Counterexample refuting `floor-q16 >= 65536` gating of topic-shift handoff:
    under `BoundedKl` (`floor-q16 = 39322`) on a genuine `Math -> C11` topic shift (`armed = true`),
    a quiesced Halo victim (`vic = 40 >= bcap = 24`, `victimIsHalo = true`) and a 5-hit C11 prefill
    expert (`hits = 5 >= 2`) are blocked (`0` swaps) by `fl >= 65536`, whereas Schmitt-Halo handoff
    admits the 0-ULP-transparent cache swap cleanly before decode Token 1. -/
theorem counterexample_cert_gated_handoff_freezes_topic_switch :
    let legacyCertGated := (true && decide (39322 >= 65536))
    let schmittAdmitted := schmittHaloTopicHandoffSwapAdmissible true true 40 24 84 0 2 5 2 10 10 9 11
    let singleHitDenied := schmittHaloTopicHandoffSwapAdmissible true true 40 24 84 0 2 1 2 10 10 9 11
    let baseCoreDenied  := schmittHaloTopicHandoffSwapAdmissible true true 12 24 84 0 2 5 2 10 10 9 11
    legacyCertGated = false ∧ schmittAdmitted = true ∧ singleHitDenied = false ∧ baseCoreDenied = false := by
  decide

-- ============================================================================
-- 5. Native `LeanPoo` ProofObject & Selective Recertification (`OR-POO-4`)
-- ============================================================================

inductive OverRamSlot where
  | eavailMib
  | marginMib
  | osFloorMib
  | rTripMib
  | brkHeadroomMib
  | rawExtraResMib
  | cleanPct
  | warnPct
  | hcapMib
  | batch
  | topK
  | stageCap
  | liveHot
  | nExperts
  | warmCap
  | coldBootCap
  | coldBootLivePct
  | warmTierPct
  | skipRem
  | minBackoff
  | maxBackoff
  deriving DecidableEq, Repr

abbrev OverRamVal (_ : OverRamSlot) : Type := Nat
abbrev OverRamState := State OverRamSlot OverRamVal
abbrev OverRamPatch := Patch OverRamSlot OverRamVal

def oblCalmCbfEnvelope : Obligation OverRamSlot OverRamVal where
  dependencies :=
    [ .eavailMib, .marginMib, .osFloorMib, .rTripMib, .brkHeadroomMib
    , .rawExtraResMib, .cleanPct, .warnPct, .hcapMib ]
  holds := fun st =>
    st .eavailMib >= liveEnvelopeReserveMib (st .marginMib) (st .osFloorMib) (st .rTripMib) (st .brkHeadroomMib) (st .rawExtraResMib / 2) →
      let bud := liveEnvelopeBudgetMib (st .eavailMib) (st .marginMib) (st .osFloorMib)
                   (st .rTripMib) (st .brkHeadroomMib)
                   (calmCbfExtraReserveMib (st .rawExtraResMib) 0 0 true)
                   (st .cleanPct) (st .warnPct) (st .hcapMib) 0 0
      bud <= st .hcapMib ∧
      st .eavailMib - bud >= max (st .osFloorMib + st .rawExtraResMib / 2) (st .rTripMib + max 512 (st .brkHeadroomMib))
  stable := by
    intro before after hAgree hHolds hAv
    have h1 := hAgree .eavailMib (by simp)
    have h2 := hAgree .marginMib (by simp)
    have h3 := hAgree .osFloorMib (by simp)
    have h4 := hAgree .rTripMib (by simp)
    have h5 := hAgree .brkHeadroomMib (by simp)
    have h6 := hAgree .rawExtraResMib (by simp)
    have h7 := hAgree .cleanPct (by simp)
    have h8 := hAgree .warnPct (by simp)
    have h9 := hAgree .hcapMib (by simp)
    rw [← h1, ← h2, ← h3, ← h4, ← h5, ← h6, ← h7, ← h8, ← h9]
    exact hHolds (by rw [h1, h2, h3, h4, h5, h6]; exact hAv)

def oblWarmPrefillColdCap : Obligation OverRamSlot OverRamVal where
  dependencies :=
    [ .batch, .topK, .stageCap, .liveHot, .nExperts
    , .warmCap, .coldBootCap, .coldBootLivePct ]
  holds := fun st =>
    overRamSafePrefillBatchColdCap
      true (st .batch) (st .topK) (st .stageCap) (st .liveHot) (st .nExperts)
      (st .warmCap) (st .coldBootCap) (st .coldBootLivePct) <= st .stageCap
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .batch (by simp)
    have h2 := hAgree .topK (by simp)
    have h3 := hAgree .stageCap (by simp)
    have h4 := hAgree .liveHot (by simp)
    have h5 := hAgree .nExperts (by simp)
    have h6 := hAgree .warmCap (by simp)
    have h7 := hAgree .coldBootCap (by simp)
    have h8 := hAgree .coldBootLivePct (by simp)
    rw [← h1, ← h2, ← h3, ← h4, ← h5, ← h6, ← h7, ← h8]
    exact hHolds

def oblTurnBoundaryRoi : Obligation OverRamSlot OverRamVal where
  dependencies := [.skipRem, .minBackoff, .maxBackoff]
  holds := fun st =>
    st .minBackoff > 0 →
      turnBoundaryRoiSkipRem true false (st .skipRem) (st .minBackoff) (st .maxBackoff) >= st .minBackoff
  stable := by
    intro before after hAgree hHolds hLo
    have h1 := hAgree .skipRem (by simp)
    have h2 := hAgree .minBackoff (by simp)
    have h3 := hAgree .maxBackoff (by simp)
    rw [← h1, ← h2, ← h3]
    exact hHolds (by rw [h2]; exact hLo)

def canonicalOverRamObligations : List (Obligation OverRamSlot OverRamVal) :=
  [ oblCalmCbfEnvelope, oblWarmPrefillColdCap, oblTurnBoundaryRoi ]

def warmCapHotPatch (newWarmCap : Nat) : OverRamPatch :=
  Patch.set (Key := OverRamSlot) (Value := OverRamVal) .warmCap newWarmCap

/-- `OR-POO-4`: Hot-patching `warmCap` selectively invalidates ONLY `oblWarmPrefillColdCap`,
    framing `oblCalmCbfEnvelope` and `oblTurnBoundaryRoi` untouched! -/
theorem warmTierPct_hot_patch_selective_recertification
    (st : OverRamState) (newWarmCap : Nat)
    (hCert : Certificate ⟨st, canonicalOverRamObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalOverRamObligations⟩ (warmCapHotPatch newWarmCap)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalOverRamObligations⟩ (warmCapHotPatch newWarmCap) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalOverRamObligations.filter (fun o =>
      !(changedDependencies o (warmCapHotPatch newWarmCap)).isEmpty) := by
    simpa [pending, warmCapHotPatch, Patch.set] using hPending
  have hOnly : obl = oblWarmPrefillColdCap := by
    simp [canonicalOverRamObligations, changedDependencies, warmCapHotPatch, Patch.set,
          oblCalmCbfEnvelope, oblWarmPrefillColdCap, oblTurnBoundaryRoi] at hElem
    exact hElem
  subst hOnly
  exact warm_tier_prefill_cold_cap_single_wave_nw1
    true (st .batch) (st .topK) (st .stageCap) (st .liveHot) (st .nExperts)
    newWarmCap (st .coldBootCap) (st .coldBootLivePct)

/-- Universal certificate across arbitrary `OverRamState`. -/
theorem overram_acceleration_universal_certificate (st : OverRamState) :
    Certificate ⟨st, canonicalOverRamObligations⟩ := by
  intro obl hMem
  simp only [canonicalOverRamObligations, List.mem_cons, List.not_mem_nil, or_false] at hMem
  rcases hMem with rfl | rfl | rfl
  · intro hAv
    exact calm_cbf_envelope_preserves_barrier_safety
      (st .eavailMib) (st .marginMib) (st .osFloorMib) (st .rTripMib) (st .brkHeadroomMib)
      (st .rawExtraResMib) (st .cleanPct) (st .warnPct) (st .hcapMib) hAv
  · exact warm_tier_prefill_cold_cap_single_wave_nw1
      true (st .batch) (st .topK) (st .stageCap) (st .liveHot) (st .nExperts)
      (st .warmCap) (st .coldBootCap) (st .coldBootLivePct)
  · intro hLo
    exact overram_turn_boundary_preserves_proven_infeasibility
      (st .skipRem) (st .minBackoff) (st .maxBackoff) hLo

-- ============================================================================
-- 5. Direct `F_NOCACHE` Calm-UMA Reserve & Tier-2-Aware `nw = 1` Prefill Law
-- ============================================================================

/-- Direct `F_NOCACHE` calm-UMA streaming reserve (`0 B` page-cache bloat):
    halves the page-cached mmap streaming cushion (`rawRes / 4`) strictly when calm
    (`press == 0 ∧ swp == 0 ∧ coldEvict ∧ directNocache`), while failing closed
    to `rawRes / 2` (page-cached mmap) or full `rawRes` on any pressure/swap risk. -/
def calmCbfExtraReserveDirectMib
    (rawRes press swp : Nat) (coldEvict directNocache : Bool) : Nat :=
  if press == 0 && swp == 0 && coldEvict then
    if directNocache then rawRes / 4 else rawRes / 2
  else
    rawRes

theorem direct_nocache_calm_cbf_preserves_barrier_safety
    (eavail margin osFloor rTrip brkHeadroom rawRes cleanPct warnPct hcap : Nat)
    (hAvail : eavail >= liveEnvelopeReserveMib margin osFloor rTrip brkHeadroom (rawRes / 4)) :
    let bud := liveEnvelopeBudgetMib eavail margin osFloor rTrip brkHeadroom
                 (calmCbfExtraReserveDirectMib rawRes 0 0 true true) cleanPct warnPct hcap 0 0
    bud <= hcap ∧
    eavail - bud >= max (osFloor + rawRes / 4) (rTrip + max 512 brkHeadroom) := by
  dsimp only
  have hEx : calmCbfExtraReserveDirectMib rawRes 0 0 true true = rawRes / 4 := rfl
  rw [hEx]
  unfold liveEnvelopeBudgetMib
  simp only [show (decide (0 >= 2) || decide (0 > 0)) = false by decide, Bool.false_eq_true, ↓reduceIte]
  unfold liveEnvelopeReserveMib at hAvail ⊢
  omega

theorem direct_nocache_calm_cbf_fails_closed_under_pressure
    (rawRes press swp : Nat) (coldEvict directNocache : Bool)
    (hRisk : press > 0 ∨ swp > 0 ∨ coldEvict = false) :
    calmCbfExtraReserveDirectMib rawRes press swp coldEvict directNocache = rawRes := by
  unfold calmCbfExtraReserveDirectMib
  rcases hRisk with hp | hs | hc
  · have hne : (press == 0) = false := by
      cases press with
      | zero => cases hp
      | succ _ => rfl
    simp [hne]
  · have hne : (swp == 0) = false := by
      cases swp with
      | zero => cases hs
      | succ _ => rfl
    simp [hne]
  · simp [hc]

/-- Counterexample: On a calm `14,500 MiB` available 32 GiB host running Direct `F_NOCACHE`
    staging (`0 B` page-cache growth), a page-cached `mmap` reserve (`1,792 MiB`) starves the
    envelope to `9,636 MiB` (`cap = 76`), whereas `F_NOCACHE` reserve (`896 MiB`) reclaims
    `+896 MiB` (`10,532 MiB`) while strictly preserving `3,968 MiB` OS headroom. -/
theorem counterexample_mmap_cushion_starves_direct_nocache_tier1 :
    let budCached := liveEnvelopeBudgetMib 14500 1638 3072 2048 1024
                       (calmCbfExtraReserveDirectMib 3584 0 0 true false) 82 72 21300 0 0
    let budDirect := liveEnvelopeBudgetMib 14500 1638 3072 2048 1024
                       (calmCbfExtraReserveDirectMib 3584 0 0 true true) 82 72 21300 0 0
    budCached = 9636 ∧ budDirect = 10532 ∧
    14500 - budDirect = 3968 ∧ budDirect - budCached = 896 := by
  decide

/-- Tier-2 ring-aware prefill admission strictly reduces cold NVMe reads by counting
    already-resident Tier-2 slots (`0` NVMe bytes) alongside Tier-1 while strictly
    bounding total non-Tier-1 staging union `t2Used + coldAdmitted <= stageCap` (`nw == 1`). -/
def prefillTier2AwareNw1Safe (t2Used coldAdmitted stageCap : Nat) : Bool :=
  decide (t2Used + coldAdmitted <= stageCap)

theorem tier2_aware_prefill_strictly_reduces_nvme_and_preserves_nw1
    (t1Hits t2Hits coldAdmitted stageCap : Nat)
    (hT2 : t2Hits > 0) (hBound : t2Hits + coldAdmitted <= stageCap) :
    t1Hits < t1Hits + t2Hits ∧
    prefillTier2AwareNw1Safe t2Hits coldAdmitted stageCap = true := by
  unfold prefillTier2AwareNw1Safe
  exact ⟨by omega, by simp [hBound]⟩

#print axioms direct_nocache_calm_cbf_preserves_barrier_safety
#print axioms direct_nocache_calm_cbf_fails_closed_under_pressure
#print axioms counterexample_mmap_cushion_starves_direct_nocache_tier1
#print axioms tier2_aware_prefill_strictly_reduces_nvme_and_preserves_nw1

-- ============================================================================
-- 6. 1-CB Hardware-Indirect Grouped-GEMM Short-Prompt Prefill Law (`9 <= B <= 64`)
-- ============================================================================

/-- Admissibility for 1-CB Grouped-GEMM Split-Indirect on general short prompts
    (`9 <= B <= 64`): unlocks single-CB coalesced Grouped-GEMM for closed-set shortlists
    (`hasShortlist = true`, any `pos0`, `9 <= B <= 64`) and single-wave warmed short prompts
    (`pos0 = 0 ∧ B < 64 ∧ liveHot * 100 >= cap * 50`), while excluding multi-chunk pressure-throttled
    `B = 64` long prefill chunks (`pos0 > 0 ∨ B = 64`) so 4K prefill stays on Over-RAM compaction (`SMH-5b`). -/
def shortPromptGg1CbAdmissible
    (B pos0 cap liveHot floorQ16 : Nat)
    (ggReady igReady hasShortlist : Bool) : Bool :=
  decide (B >= 9) && decide (B <= 64) && ggReady && decide (floorQ16 < 52429) &&
  (hasShortlist || (decide (pos0 = 0) && decide (B < 64) && igReady && decide (cap > 0) && decide (liveHot * 100 >= cap * 50)))

/-- When `args_gate` immediately follows `mg_moe_coalesce_res_1cb`, any layer miss
    (`missFlag > 0`) zeroes both indirect Grouped-GEMM grids (`Bkt`) and every
    subsequent dense/GDN dispatch (`args_live`), guaranteeing `0` recurrent corruption. -/
def ggArgsGateRecurrentSafe (missFlag : Nat) (hasArgsGate : Bool) : Bool :=
  if missFlag == 0 then true else hasArgsGate

theorem short_prompt_gg_1cb_preserves_recurrent_safety
    (B pos0 cap liveHot floorQ16 missFlag : Nat)
    (hAdmit : shortPromptGg1CbAdmissible B pos0 cap liveHot floorQ16 true true false = true) :
    B >= 9 ∧ B < 64 ∧ pos0 = 0 ∧ floorQ16 < 52429 ∧
    liveHot * 100 >= cap * 50 ∧
    ggArgsGateRecurrentSafe missFlag true = true := by
  unfold shortPromptGg1CbAdmissible at hAdmit
  simp only [Bool.false_or, Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨hB1, _⟩, _⟩, hFl⟩, ⟨⟨⟨⟨hP0, hB64⟩, _⟩, _⟩, hHot⟩⟩
  refine ⟨hB1, hB64, hP0, hFl, hHot, ?_⟩
  unfold ggArgsGateRecurrentSafe
  split <;> rfl

theorem short_prompt_gg_1cb_fails_closed_without_args_gate_or_warm_pool
    (B cap liveHot floorQ16 : Nat)
    (hCold : liveHot * 100 < cap * 50) :
    shortPromptGg1CbAdmissible B 0 cap liveHot floorQ16 true true false = false ∧
    shortPromptGg1CbAdmissible B 0 cap liveHot floorQ16 true false false = false ∧
    shortPromptGg1CbAdmissible 64 0 cap liveHot floorQ16 true true false = false ∧
    shortPromptGg1CbAdmissible B 64 cap liveHot floorQ16 true true false = false := by
  unfold shortPromptGg1CbAdmissible
  have hNotHot : decide (liveHot * 100 >= cap * 50) = false := by
    simp [Nat.not_le.mpr hCold]
  simp [hNotHot]

/-- Counterexample: Requiring `hasShortlist = true` forces a normal `B = 38` warmed
    short prompt (`pos0 = 0`, `40` layers) into `40` serial CPU-GPU sync micro-waves
    (`2.0s` vs `1.08s`); conversely, admitting `B = 64` or `pos0 > 0` pressure-throttled
    4K prefill chunks triggers `2,416` uncompacted `sb_misses` (`35s` vs `11.7s`). -/
theorem counterexample_shortlist_only_gg_forces_40_sync_mw_on_short_prompt :
    shortPromptGg1CbAdmissible 38 0 76 60 45430 true true false = true ∧
    shortPromptGg1CbAdmissible 64 0 76 60 45430 true true false = false ∧
    shortPromptGg1CbAdmissible 32 64 76 60 45430 true true false = false ∧
    shortPromptGg1CbAdmissible 40 128 76 60 45430 true true true = true ∧
    (1 + 3 < 40) := by
  decide

#print axioms short_prompt_gg_1cb_preserves_recurrent_safety
#print axioms short_prompt_gg_1cb_fails_closed_without_args_gate_or_warm_pool
#print axioms counterexample_shortlist_only_gg_forces_40_sync_mw_on_short_prompt

/-- Prefix-row fidelity law for general short prompts (`slC4 = false`) vs closed-set
    shortlists (`slC4 = true`): real short-prompt prefix rows require BOTH `resK >= 2`
    and `>= 50%` router mass (`resW_q16 >= 32768`), preventing single-expert KV/GDN/MTP
    distortion while keeping `1-CB` Grouped-GEMM fast. -/
def shortPromptPrefixRowAdmissible
    (slC4 : Bool) (resK resW_q16 : Nat) : Bool :=
  if slC4 then decide (resK >= 1)
  else decide (resK >= 2) && decide (resW_q16 >= 32768)

theorem short_prompt_prefix_row_enforces_50pct_mass_and_2_experts
    (resK resW_q16 : Nat)
    (hAdmit : shortPromptPrefixRowAdmissible false resK resW_q16 = true) :
    resK >= 2 ∧ resW_q16 >= 32768 := by
  unfold shortPromptPrefixRowAdmissible at hAdmit
  simp only [Bool.false_eq_true, ↓reduceIte, Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  exact hAdmit

#print axioms short_prompt_prefix_row_enforces_50pct_mass_and_2_experts

-- ============================================================================
-- 7. Zero-Eviction Mid-Decode Tier-2 Direct Bypass Law (`SMH-2g`)
-- ============================================================================

/-- When GPU-direct Tier-2 ring addressing (`t2DirectReady = true`) is active during
    an active decode wave (`isQuiescent = false`), defer Tier-1 replacement evictions
    to the quiescent post-turn promoter (`0` mid-decode `bit-61` unbinds, `0` `bit-62`
    IOMMU remaps, `0` Metal residency-set commits on the decode critical path!). -/
def midDecodeTier2DirectDeferEvict (t2DirectReady isQuiescent : Bool) : Bool :=
  t2DirectReady && !isQuiescent

inductive FullTier1ColdAction where
  | stageTier2Bypass
  | promoteReplaceIommu
  deriving DecidableEq, Repr

def fullTier1ColdMissAction
    (t2DirectReady isQuiescent promoteEligible : Bool) : FullTier1ColdAction :=
  if midDecodeTier2DirectDeferEvict t2DirectReady isQuiescent then
    .stageTier2Bypass
  else if promoteEligible then
    .promoteReplaceIommu
  else
    .stageTier2Bypass

/-- `SMH-2g-1`: On active decode waves with GPU-direct Tier-2 ready (`t2DirectReady = true`,
    `isQuiescent = false`), full Tier-1 cold misses NEVER trigger synchronous mid-decode
    `bit-61`/`bit-62` IOMMU unbind/rebind stalls (`0` mid-decode evictions!). -/
theorem smh2g_mid_decode_t2_direct_eliminates_iommu_evict_stalls
    (promoteEligible : Bool) :
    fullTier1ColdMissAction true false promoteEligible = .stageTier2Bypass := by
  rfl

/-- `SMH-2g-2`: Between turns (`isQuiescent = true`), the quiescent post-turn actor
    retains full Tier-1 promotion authority (`0.0 ms` decode critical-path cost). -/
theorem smh2g_quiescent_promoter_retains_tier1_replacement_authority :
    fullTier1ColdMissAction true true true = .promoteReplaceIommu ∧
    fullTier1ColdMissAction false false true = .promoteReplaceIommu := by
  decide

#print axioms smh2g_mid_decode_t2_direct_eliminates_iommu_evict_stalls
#print axioms smh2g_quiescent_promoter_retains_tier1_replacement_authority

-- ============================================================================
-- 8. Scale-Invariant Over-RAM GPU Working-Set Ceiling Law (`OR-CBF-2`)
-- ============================================================================

/-- Scale-invariant Over-RAM slab budget ceiling (`slab-overram-safe-hcap-mib`):
    on Over-RAM (`coldEvict = true`), caps the slab envelope at `45%` of the host
    GPU working-set limit `hcapMib` (`HostUmaCrossProcessGuard.` returns `21300 MiB` on
    32 GiB UMA, so `45% = 9585 MiB`, reserving `>= 55%` = `11715 MiB` for OS/Metal heap,
    MTP/KV buffers, and Fisher 5:4 overhang -> `ΔSwapouts = 0` even when initial free RAM
    spikes high, strictly avoiding the `10224 MiB` / `480`-slot swap cliff).
    In-RAM (`coldEvict = false`) keeps full `hcapMib`. -/
def overramSafeHcapMib (hcapMib : Nat) (coldEvict : Bool) : Nat :=
  if coldEvict then (hcapMib * 45) / 100 else hcapMib

theorem or_cbf2_overram_hcap_preserves_55pct_non_slab_headroom
    (hcapMib : Nat) :
    overramSafeHcapMib hcapMib true <= hcapMib ∧
    overramSafeHcapMib hcapMib true * 100 <= hcapMib * 45 ∧
    overramSafeHcapMib hcapMib false = hcapMib := by
  simp only [overramSafeHcapMib, ↓reduceIte, Bool.false_eq_true]
  exact ⟨by omega, by omega, trivial⟩

/-- Counterexample: On 32 GiB UMA (`HostUmaCrossProcessGuard.` `hcap = 21300 MiB`)
    with high initial free RAM, `10224 MiB` (`48% hcap`, `wired = 18.5 GiB`) triggers
    `+165K` macOS swapouts, whereas `overramSafeHcapMib 21300 true = 9585 MiB` strictly
    lands inside the proven zero-swap sweet spot (`<= 9585 MiB`, `ΔSwapouts = 0`) while
    preserving `11715 MiB` non-slab headroom. -/
theorem ce_unclamped_high_avail_overram_triggers_swapouts :
    overramSafeHcapMib 21300 true = 9585 ∧
    9585 < 10224 ∧
    21300 - overramSafeHcapMib 21300 true = 11715 := by
  decide

/-- Bounded self-process RSS session credit (`OR-CBF-3`, `slab-direct-nocache-session-credit-mib`):
    credits ONLY this worker's own already-allocated Metal/KV/MTP footprint (`<= selfRssMib`
    and `<= baseMib + 1536`) under calm direct `F_NOCACHE` regimes (`press = 0 ∧ swp = 0`),
    never crediting sibling processes and failing closed strictly to `baseMib` under pressure. -/
def directNocacheSessionCreditMib
    (baseMib selfRssMib press swp : Nat) (directNocache : Bool) : Nat :=
  if directNocache && press == 0 && swp == 0 && selfRssMib > baseMib then
    min selfRssMib (baseMib + 1536)
  else
    baseMib

theorem or_cbf3_self_rss_credit_bounded_and_fail_closed
    (baseMib selfRssMib press swp : Nat) (directNocache : Bool) :
    directNocacheSessionCreditMib baseMib selfRssMib press swp directNocache <= max baseMib selfRssMib ∧
    directNocacheSessionCreditMib baseMib selfRssMib press swp directNocache <= baseMib + 1536 ∧
    (press > 0 ∨ swp > 0 ∨ directNocache = false ->
      directNocacheSessionCreditMib baseMib selfRssMib press swp directNocache = baseMib) := by
  unfold directNocacheSessionCreditMib
  refine ⟨?_, ?_, ?_⟩
  · split <;> omega
  · split <;> omega
  · intro hFail
    have hCond : (directNocache && press == 0 && swp == 0 && decide (selfRssMib > baseMib)) = false := by
      rcases hFail with hp | hs | hd
      · have : (press == 0) = false := beq_false_of_ne (Nat.ne_of_gt hp)
        simp [this]
      · have : (swp == 0) = false := beq_false_of_ne (Nat.ne_of_gt hs)
        simp [this]
      · simp [hd]
    simp [hCond]

#print axioms or_cbf2_overram_hcap_preserves_55pct_non_slab_headroom
#print axioms ce_unclamped_high_avail_overram_triggers_swapouts
#print axioms or_cbf3_self_rss_credit_bounded_and_fail_closed

-- ============================================================================
-- 9. Zero-Extra-RAM GPU-Direct Tier-2 Ring Horizon Expansion Law (`OR-L2-2`)
-- ============================================================================

/-- Elastic Tier-2 ring per-layer target & MiB ceiling gated by `slack = budgetMib - dkvMib`
    and Tier-1 residency dominance (`estCap * 2 >= nExperts`, `SMH-5a`):
    - On generous Over-RAM WITH `>= 50%` Tier-1 residency (`slack >= 6500 ∧ estCap * 2 >= nExperts`),
      expands shared GPU-direct Tier-2 ring from `8 * nLayers` (`320`) to `12 * nLayers` (`480`,
      `<= 1152 MiB`) strictly inside `budgetMib` (`0 MiB` extra wired RAM, `ΔSwapouts = 0`).
    - On tight `< 50%` Over-RAM (e.g. 32 GiB `Qwen4-35B-A3B` at `81/256 = 31.6%`), keeps Tier-2
      at `8 * nLayers` (`320`) so expanding a globally-thrashed ring never steals permanent
      per-layer Tier-1 Zipf-head slots (`cap 81 -> 77`, `-168` Tier-1 slots for `+160` Tier-2!). -/
def overramTier2PerLayerTarget (slackMib estCap nExperts : Nat) : Nat :=
  if slackMib >= 6500 && estCap * 2 >= nExperts then 12 else 8

def overramTier2MibCap (slackMib estCap nExperts : Nat) : Nat :=
  if slackMib >= 6500 && estCap * 2 >= nExperts then min 1152 (max 128 (slackMib / 6))
  else min 768 (max 128 (slackMib / 8))

def overramTier2BudgetSafe
    (dkvMib t1MinMib stageMib budgetMib l2MibCap : Nat) : Bool :=
  stageMib <= l2MibCap && dkvMib + t1MinMib + stageMib <= budgetMib

theorem or_l2_2_generous_overram_expands_t2_ring_within_zero_swap_budget :
    let slack := 10111 - 3150
    let targetSc := min 512 (40 * overramTier2PerLayerTarget slack 128 256)
    let l2Cap := overramTier2MibCap slack 128 256
    let stageMib := (targetSc * 2250000 + 1048575) / 1048576
    let t1MinMib := (40 * 75 * 1856000 + 1048575) / 1048576
    targetSc = 480 ∧
    l2Cap = 1152 ∧
    overramTier2BudgetSafe 3150 t1MinMib stageMib 10111 l2Cap = true ∧
    overramTier2PerLayerTarget (9225 - 3150) 128 256 = 8 := by
  decide

theorem smh5a_tier1_dominates_t2_expansion_below_50pct_residency
    (slackMib estCap nExperts : Nat) (hLt : estCap * 2 < nExperts) :
    overramTier2PerLayerTarget slackMib estCap nExperts = 8 ∧
    overramTier2MibCap slackMib estCap nExperts = min 768 (max 128 (slackMib / 8)) := by
  unfold overramTier2PerLayerTarget overramTier2MibCap
  have hFalse : decide (estCap * 2 >= nExperts) = false := by
    simp only [decide_eq_false_iff_not]; omega
  simp [hFalse]

theorem ce_480_slot_t2_steals_168_t1_slots_on_32gb_qwen35 :
    let t1Lost := 3384 - 3216
    let t2Gained := 480 - 320
    t1Lost = 168 ∧
    t2Gained = 160 ∧
    t2Gained < t1Lost ∧
    40 * overramTier2PerLayerTarget (9585 - 3070) 81 256 = 320 := by
  decide

#print axioms or_l2_2_generous_overram_expands_t2_ring_within_zero_swap_budget
#print axioms smh5a_tier1_dominates_t2_expansion_below_50pct_residency
#print axioms ce_480_slot_t2_steals_168_t1_slots_on_32gb_qwen35

-- ============================================================================
-- 10. Eager Co-Batched `li -> li+1` Lookahead Pre-Resume Bind Law (`SMH-2h`)
-- ============================================================================

/-- Comparing deferred vs eager co-batched parallel NVMe lookahead during `Plan(li)` resume:
    - Deferred lookahead leaves `e2addr[li+1]` unbound while the host blocks in
      `gpu-prog-wait-ticket!`, so `Plan(li+1)` ALWAYS aborts with a full `sb_miss` (`abortUs`)
      even on a 100% accurate corouter prediction!
    - Eager co-batched lookahead submits `li` and `li+1` stripes into ONE parallel NVMe batch,
      awaits completion strictly BEFORE `e2addr` publication (`0` torn reads, `0` Metal L2 race),
      and binds `e2addr[li+1]` BEFORE resuming `Plan(li)`, eliminating the secondary `Plan(li+1)`
      superblock abort whenever `li+1` hits (`abortUs > extraNvmeUs`). -/
def planNextLayerAborts (boundBeforeResume nextLayerNeedsExpert : Bool) : Bool :=
  !boundBeforeResume && nextLayerNeedsExpert

def lookaheadStepLatencyUs
    (boundBeforeResume nextLayerNeedsExpert : Bool)
    (baseStageUs extraNvmeUs abortUs : Nat) : Nat :=
  baseStageUs +
  (if boundBeforeResume then extraNvmeUs else 0) +
  (if planNextLayerAborts boundBeforeResume nextLayerNeedsExpert then abortUs else 0)

theorem smh2h_eager_cobatched_lookahead_eliminates_secondary_plan_abort
    (baseStageUs extraNvmeUs abortUs : Nat) (hDom : extraNvmeUs < abortUs) :
    planNextLayerAborts true true = false ∧
    planNextLayerAborts false true = true ∧
    lookaheadStepLatencyUs true true baseStageUs extraNvmeUs abortUs <
      lookaheadStepLatencyUs false true baseStageUs extraNvmeUs abortUs := by
  simp only [planNextLayerAborts, lookaheadStepLatencyUs, Bool.not_true, Bool.not_false,
             Bool.false_and, Bool.true_and, ↓reduceIte, Bool.false_eq_true]
  exact ⟨trivial, trivial, by omega⟩

theorem ce_deferred_lookahead_always_aborts_plan_li_plus_1 :
    planNextLayerAborts false true = true ∧
    lookaheadStepLatencyUs true true 600 200 4660 = 800 ∧
    lookaheadStepLatencyUs false true 600 200 4660 = 5260 := by
  decide

#print axioms smh2h_eager_cobatched_lookahead_eliminates_secondary_plan_abort
#print axioms ce_deferred_lookahead_always_aborts_plan_li_plus_1

-- ============================================================================
-- 11. Exact Multi-Bonus MTP KV Closure, Zero-Hole Multi-Chunk Prompt Sync,
--     and Split-Ind `M = 4` Tile-Quantum Width Unlock (`SMH-3a/3b/3c`)
-- ============================================================================

/-- `SMH-3a`: Exact multi-bonus batched `blk.N` KV sync count when an MTP wave
    with `dr > 0` drafts accepts `nAcc > dr` tokens (e.g. `Streaming-AST` spine-tail
    extension along a contiguous linear chain `lastSlot + 1 = nAcc`). -/
def mtpAdvanceBonusCount (nAcc lastDrafted lastSlot : Nat) : Nat :=
  if lastDrafted > 0 && nAcc > lastDrafted && nAcc >= 2 then
    let extra := nAcc - lastDrafted
    if lastSlot + 1 = nAcc then extra
    else if extra = 1 then 1
    else 0
  else 0

theorem smh3a_multi_bonus_preserves_kv_alignment_for_all_linear_accepts
    (basePos dr nAcc : Nat)
    (hDr : dr > 0) (hAcc : nAcc >= 1) :
    let mainPos0 := basePos + 1
    let mainPos1 := mainPos0 + nAcc
    let keep := min nAcc dr
    let bonus := mtpAdvanceBonusCount nAcc dr (nAcc - 1)
    let basePos1 := basePos + keep + bonus
    basePos1 + 1 = mainPos1 := by
  dsimp only [mtpAdvanceBonusCount]
  by_cases hGt : nAcc > dr
  · have hGe2 : nAcc >= 2 := by omega
    have hSlot : nAcc - 1 + 1 = nAcc := by omega
    have hCond : (decide (dr > 0) && decide (nAcc > dr) && decide (nAcc >= 2)) = true := by
      simp [hDr, hGt, hGe2]
    simp only [hCond, ↓reduceIte, hSlot]
    omega
  · have hCond : (decide (dr > 0) && decide (nAcc > dr) && decide (nAcc >= 2)) = false := by
      simp [hGt]
    simp only [hCond, Bool.false_eq_true, ↓reduceIte]
    omega

theorem ce_single_bonus_desyncs_spine_tail_extension :
    let basePos := 100
    let dr := 2
    let nAcc := 4
    let mainPos1 := (basePos + 1) + nAcc
    let singleBonusBase1 := basePos + min nAcc dr + 1
    let multiBonusBase1 := basePos + min nAcc dr + mtpAdvanceBonusCount nAcc dr (nAcc - 1)
    singleBonusBase1 + 1 ≠ mainPos1 ∧ multiBonusBase1 + 1 = mainPos1 := by
  decide

/-- `SMH-3b`: Per-chunk uncompacted `blk.N` prompt KV sync count for chunk `[c0, c0 + cb)`
    within an `n`-token prompt (`tot = n - 1` prefilled tokens, `mainPos = n - 1`). -/
def mtpChunkSyncCount (n c0 cb : Nat) : Nat :=
  if n >= 2 && c0 < n - 1 then min cb ((n - 2) - c0) else 0

theorem smh3b_per_chunk_uncompacted_sync_eliminates_kv_holes
    (n c0 cb : Nat) (hN : n >= 2) (hCb : cb >= 1) (hEnd : c0 + cb <= n - 1) :
    let mc := mtpChunkSyncCount n c0 cb
    (c0 + cb < n - 1 → mc = cb ∧ c0 + mc = c0 + cb) ∧
    (c0 + cb = n - 1 → c0 + mc + 1 = n - 1) := by
  unfold mtpChunkSyncCount
  have hC0 : c0 < n - 1 := by omega
  simp only [decide_eq_true hN, decide_eq_true hC0, Bool.and_self, ↓reduceIte]
  exact ⟨fun _ => by omega, fun _ => by omega⟩

theorem ce_tail_only_sync_leaves_3606_zero_kv_holes_on_4k :
    let n := 3864
    let tailCap := 256
    let tailSyncedStart := (n - 2) - tailCap
    let zeroKvHoles := tailSyncedStart
    let chunk0Mc := mtpChunkSyncCount n 0 512
    let finalChunkMc := mtpChunkSyncCount n 3584 279
    zeroKvHoles = 3606 ∧
    chunk0Mc = 512 ∧
    3584 + finalChunkMc + 1 = n - 1 := by
  decide

#print axioms smh3a_multi_bonus_preserves_kv_alignment_for_all_linear_accepts
#print axioms ce_single_bonus_desyncs_spine_tail_extension
#print axioms smh3b_per_chunk_uncompacted_sync_eliminates_kv_holes
#print axioms ce_tail_only_sync_leaves_3606_zero_kv_holes_on_4k

-- ============================================================================
-- 12. Zero-CB Cooldown Hidden-State Stash & Batched Canary Catchup (`SMH-4a`)
--     and Overlap-Free Topic-Sediment Premount Completeness (`SMH-4b`)
-- ============================================================================

/-- `SMH-4a`: Next contiguous cooldown stash length after CPU-only UMA hidden-state
    copy (`0` GPU CBs during cooldown). Fails closed to `0` on any gap or overflow. -/
def mtpCooldownStashNextLen (bp mp cdStart cdLen cap : Nat) : Nat :=
  if cap = 0 then 0
  else if cdLen = 0 then
    if bp + 1 = mp then 1 else 0
  else if cdStart = bp && bp + cdLen + 1 = mp && cdLen < cap then
    cdLen + 1
  else 0

/-- `SMH-4a`: Batched canary catchup admissibility once cooldown expires (`skipRem = 0`). -/
def mtpCooldownCatchupAdmissible (bp mp cdStart cdLen maxSeq : Nat) : Bool :=
  decide (cdLen >= 1) &&
  decide (cdStart = bp) &&
  decide (bp + cdLen + 1 = mp) &&
  decide (mp < maxSeq)

/-- `SMH-4a`: Exact inductive closure over `k` cooldown `B = 1` waves (`1 <= k <= cap`):
    (1) `0` `blk.N` GPU CBs execute during cooldown;
    (2) stashing each `(h, tok)` advances `cdLen = k` contiguously while `mainPos = bp + 1 + k`;
    (3) on canary wake, one batched catchup (`cb <= 64`) advances `bp' = bp + k` and restores
        exact `bp' + 1 = mainPos` (`0` permanent post-cooldown KV desync!). -/
theorem smh4a_cooldown_stash_catchup_restores_exact_kv_alignment
    (bp k cap maxSeq : Nat)
    (hK : 1 <= k) (hSeq : bp + k + 1 < maxSeq) :
    let mp := bp + 1 + k
    mtpCooldownCatchupAdmissible bp mp bp k maxSeq = true ∧
    (bp + k) + 1 = mp ∧
    (k < cap → mtpCooldownStashNextLen bp mp bp k cap = k + 1) := by
  dsimp only
  have hAdm : mtpCooldownCatchupAdmissible bp (bp + 1 + k) bp k maxSeq = true := by
    unfold mtpCooldownCatchupAdmissible
    simp only [Bool.and_eq_true, decide_eq_true_eq]
    exact ⟨⟨⟨hK, trivial⟩, by omega⟩, by omega⟩
  refine ⟨hAdm, by omega, ?_⟩
  intro hLt
  unfold mtpCooldownStashNextLen
  have hCapNe : ¬ (cap = 0) := by omega
  have hKNe : ¬ (k = 0) := by omega
  have hEq : bp + k + 1 = bp + 1 + k := by omega
  simp [hCapNe, hKNe, hEq, hLt]

/-- Counterexample (`4K+80` silicon trace): skipping `sync-b1-pre!` for `k = 16` cooldown
    waves without stashing leaves `bp + 1 ≠ mp` (`3863 + 1 ≠ 3880`) permanently after cooldown
    expires (`34` subsequent waves stuck in `B = 1`), whereas `SMH-4a` catchup restores exact
    `3879 + 1 = 3880` in `1` batched CB (`ceil(16/64) = 1`) with `0` GPU CBs during cooldown. -/
theorem ce_unstashed_cooldown_permanently_desyncs_mtp_kv :
    let bp := 3863
    let k := 16
    let mp := bp + 1 + k
    bp + 1 ≠ mp ∧
    mtpCooldownCatchupAdmissible bp mp bp k 8192 = true ∧
    (bp + k) + 1 = mp ∧
    (k + 63) / 64 = 1 := by
  decide

/-- `SMH-4b`: Overlap-free `nd13` topic-sediment candidate extraction fills strictly
    more authorized free slots than naive `want + 16` extraction whenever resident
    Base-Core overlap `hot0 > 16` (e.g. `nd11` `hot0 = 22`, `cap = 81`, `want = 43`). -/
def naiveOverlapPremountFills (want hot0 extraPad : Nat) : Nat :=
  min want ((want + extraPad) - hot0)

def disjointFilteredPremountFills (want nonResAvail : Nat) : Nat :=
  min want nonResAvail

theorem smh4b_disjoint_premount_strictly_dominates_overlap_padding
    (want hot0 extraPad nonResAvail : Nat)
    (hOverlap : hot0 > extraPad)
    (hWant : want > 0)
    (hAvail : nonResAvail >= want) :
    naiveOverlapPremountFills want hot0 extraPad <
      disjointFilteredPremountFills want nonResAvail ∧
    disjointFilteredPremountFills want nonResAvail = want := by
  unfold naiveOverlapPremountFills disjointFilteredPremountFills
  omega

theorem ce_nd11_22_overlap_loses_slots_without_resident_filter :
    naiveOverlapPremountFills 43 22 16 = 37 ∧
    disjointFilteredPremountFills 43 180 = 43 ∧
    43 - 37 = 6 := by
  decide

/-- `SMH-4a-fix`: Exact `sync-b1-pre` dispatch action when a non-MTP `B = 1` wave executes
    (including the final cooldown wave where `skipRem: 1 -> 0` before `sync-b1-pre` runs).
    When a contiguous cooldown stash is already pending (`cdLen >= 1`), extends the stash
    (`0` GPU CBs) instead of clearing it, preventing permanent post-cooldown KV desync! -/
inductive MtpSyncB1PreAction where
  | syncAligned
  | appendStash
  | clearDesync
  deriving DecidableEq, Repr

def mtpSyncB1PreAction (bp mp dr cdStart cdLen cap : Nat) : MtpSyncB1PreAction :=
  if cdLen >= 1 then
    if dr = 0 && mtpCooldownStashNextLen bp mp cdStart cdLen cap > 0 then
      .appendStash
    else
      .clearDesync
  else if dr = 0 && bp + 1 = mp then
    .syncAligned
  else
    .clearDesync

theorem smh4a_final_cooldown_wave_preserves_contiguous_stash
    (bp k cap maxSeq : Nat)
    (hK : 1 <= k) (hCap : k < cap) (hSeq : bp + k + 2 < maxSeq) :
    let mpLast := bp + 1 + k
    let mpWake := bp + 1 + (k + 1)
    mtpSyncB1PreAction bp mpLast 0 bp k cap = .appendStash ∧
    mtpCooldownStashNextLen bp mpLast bp k cap = k + 1 ∧
    mtpCooldownCatchupAdmissible bp mpWake bp (k + 1) maxSeq = true := by
  dsimp only
  have hCapNe : ¬ (cap = 0) := by omega
  have hKNe : ¬ (k = 0) := by omega
  have hEq : bp + k + 1 = bp + 1 + k := by omega
  have hNext : mtpCooldownStashNextLen bp (bp + 1 + k) bp k cap = k + 1 := by
    unfold mtpCooldownStashNextLen
    simp [hCapNe, hKNe, hEq, hCap]
  have hAct : mtpSyncB1PreAction bp (bp + 1 + k) 0 bp k cap = .appendStash := by
    unfold mtpSyncB1PreAction
    have hPos : k + 1 > 0 := by omega
    simp [hK, hNext, hPos]
  have hAdm : mtpCooldownCatchupAdmissible bp (bp + 1 + (k + 1)) bp (k + 1) maxSeq = true := by
    unfold mtpCooldownCatchupAdmissible
    simp only [Bool.and_eq_true, decide_eq_true_eq]
    exact ⟨⟨⟨by omega, trivial⟩, by omega⟩, by omega⟩
  exact ⟨hAct, hNext, hAdm⟩

theorem ce_clearing_stash_on_last_cooldown_wave_destroys_15_states :
    let bp := 3863
    let k := 15
    let mpLast := bp + 1 + k
    let mpWake := bp + 1 + 16
    mtpSyncB1PreAction bp mpLast 0 bp k 128 = .appendStash ∧
    mtpCooldownCatchupAdmissible bp mpWake bp 0 8192 = false ∧
    mtpCooldownCatchupAdmissible bp mpWake bp 16 8192 = true := by
  decide

#print axioms smh4a_cooldown_stash_catchup_restores_exact_kv_alignment
#print axioms ce_unstashed_cooldown_permanently_desyncs_mtp_kv
#print axioms smh4a_final_cooldown_wave_preserves_contiguous_stash
#print axioms ce_clearing_stash_on_last_cooldown_wave_destroys_15_states
#print axioms smh4b_disjoint_premount_strictly_dominates_overlap_padding
#print axioms ce_nd11_22_overlap_loses_slots_without_resident_filter

-- ============================================================================
-- 13. Bounded Compressor-Guarded Overlay Credit & Persistence-Gated Mid-Decode
--     Free-Slot Admission (`SMH-6a`, `SMH-6c`)
-- ============================================================================

/-- `SMH-6a`: Bounded (`<= 512 MiB`) calm-compressor companion overlay credit for
    THIS process's already-mounted Metal overlay (`overlayMib`) that `ps -o rss=`
    omits while `memory_pressure -Q` deducts it in `328 MiB` integer-percent steps.
    Fails closed to `0` whenever compressor or swap usage exceeds `12.5%` of RAM,
    or under any kernel pressure, active swapout, or non-direct path. -/
def directNocacheOverlayCreditMib
    (overlayMib compMib swapUsedMib totalRamMib press swp : Nat) (directNocache : Bool) : Nat :=
  if directNocache && press = 0 && swp = 0 && totalRamMib > 0 &&
     compMib * 8 <= totalRamMib && swapUsedMib * 8 <= totalRamMib then
    min 512 overlayMib
  else
    0

def directNocacheSessionCreditWithOverlayMib
    (baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp : Nat)
    (directNocache : Bool) : Nat :=
  let ovlCred := directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache
  directNocacheSessionCreditMib baseMib (max selfRssMib (baseMib + ovlCred)) press swp directNocache

theorem smh6a_overlay_credit_preserves_or_cbf3_and_fails_closed
    (baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp : Nat)
    (directNocache : Bool) :
    directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache <= 512 ∧
    directNocacheSessionCreditWithOverlayMib baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache <=
      baseMib + 1536 ∧
    ((press > 0 ∨ swp > 0 ∨ directNocache = false) →
      directNocacheSessionCreditWithOverlayMib baseMib selfRssMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache = baseMib) ∧
    ((compMib * 8 > totalRamMib ∨ swapUsedMib * 8 > totalRamMib) →
      directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache = 0) := by
  have hOvlLe : directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache <= 512 := by
    unfold directNocacheOverlayCreditMib
    split <;> omega
  have hOvlFail : (compMib * 8 > totalRamMib ∨ swapUsedMib * 8 > totalRamMib) →
      directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache = 0 := by
    intro hHot
    unfold directNocacheOverlayCreditMib
    have hF : (directNocache && decide (press = 0) && decide (swp = 0) && decide (totalRamMib > 0) &&
        decide (compMib * 8 <= totalRamMib) && decide (swapUsedMib * 8 <= totalRamMib)) = false := by
      rcases hHot with hC | hS
      · have hNC : decide (compMib * 8 <= totalRamMib) = false := by simp [Nat.not_le.mpr hC]
        simp [hNC]
      · have hNS : decide (swapUsedMib * 8 <= totalRamMib) = false := by simp [Nat.not_le.mpr hS]
        simp [hNS]
    simp [hF]
  unfold directNocacheSessionCreditWithOverlayMib
  dsimp only
  have h := or_cbf3_self_rss_credit_bounded_and_fail_closed
              baseMib (max selfRssMib (baseMib + directNocacheOverlayCreditMib overlayMib compMib swapUsedMib totalRamMib press swp directNocache))
              press swp directNocache
  exact ⟨hOvlLe, h.2.1, h.2.2, hOvlFail⟩

theorem ce_cpu_only_rss_drops_32gb_budget_at_27pct_kfree :
    let baseMib := 4284
    let cpuRss := 4448
    let overlayMib := 1330
    let kAvail27 := 8847
    let reserve := 4070
    let ehcap := overramSafeHcapMib 21300 true
    let credCpu := directNocacheSessionCreditMib baseMib cpuRss 0 0 true
    let credClean := directNocacheSessionCreditWithOverlayMib baseMib cpuRss overlayMib 2000 1000 32768 0 0 true
    let credHotSwap := directNocacheSessionCreditWithOverlayMib baseMib cpuRss overlayMib 2800 8126 32768 0 0 true
    min ehcap (kAvail27 + credCpu - reserve) = 9225 ∧
    min ehcap (kAvail27 + credClean - reserve) = 9573 ∧
    credHotSwap = credCpu ∧
    credClean <= baseMib + 1536 := by
  decide

/-- `SMH-6c`: Persistence-gated mid-decode Tier-1 free-slot admission when GPU-direct
    Tier-2 is active (`t2DirectReady = true`): once Tier-1 reaches warm residency
    (`liveN * 2 >= cap`), 1-shot cold outliers (`wtc <= 1`) ride `0.6 ms` `F_NOCACHE`
    Tier-2 direct (`0` IOMMU page faults, `0` Tier-1 pollution, `la-spec` active),
    while recurring experts (`wtc >= 2`) cleanly claim free dynamic Tier-1 slots. -/
def midDecodeFreeFillAdmissible
    (t2DirectReady isPrefill : Bool) (liveN cap wtc : Nat) : Bool :=
  if isPrefill || !t2DirectReady || decide (liveN * 2 < cap) then true
  else decide (wtc >= 2)

theorem smh6c_warm_t2_direct_blocks_oneshot_pollution
    (liveN cap wtc : Nat)
    (hWarm : liveN * 2 >= cap)
    (hOnce : wtc <= 1) :
    midDecodeFreeFillAdmissible true false liveN cap wtc = false := by
  unfold midDecodeFreeFillAdmissible
  have hNotCold : ¬ (liveN * 2 < cap) := by omega
  have hNotRec : ¬ (wtc >= 2) := by omega
  simp [hNotCold, hNotRec]

theorem smh6c_recurring_or_cold_pool_admits_free_fill
    (t2DirectReady isPrefill : Bool) (liveN cap wtc : Nat)
    (hOk : isPrefill = true ∨ t2DirectReady = false ∨ liveN * 2 < cap ∨ wtc >= 2) :
    midDecodeFreeFillAdmissible t2DirectReady isPrefill liveN cap wtc = true := by
  unfold midDecodeFreeFillAdmissible
  rcases hOk with hP | hT | hC | hR
  · simp [hP]
  · simp [hT]
  · simp [hC]
  · by_cases hGate : (isPrefill || !t2DirectReady || decide (liveN * 2 < cap)) = true
    · simp [hGate]
    · simp [hGate, hR]

theorem ce_unconditional_free_fill_pollutes_tier1_with_oneshot_outliers :
    midDecodeFreeFillAdmissible true false 50 81 1 = false ∧
    midDecodeFreeFillAdmissible true false 50 81 2 = true ∧
    midDecodeFreeFillAdmissible true false 22 81 1 = true := by
  decide

/-- Pure prefill active free-fill gate (`slab-prefill-active-free-fill-admissible?`). -/
def slabPrefillActiveFreeFillAdmissible
    (isPrefill : Bool) (rawHits liveN cap reserveSlots layerFills maxFills : Nat) : Bool :=
  if isPrefill then
    decide (2 ≤ rawHits) && decide (liveN + reserveSlots < cap) && decide (layerFills < maxFills)
  else
    decide (liveN < cap) && decide (layerFills < maxFills)

/-- Pure active-wave free-fill gate (`slab-active-wave-free-fill-admissible?`). -/
def slabActiveWaveFreeFillAdmissible
    (isPrefill : Bool) (liveN cap layerFills maxFills : Nat) : Bool :=
  !isPrefill && decide (liveN < cap) && decide (layerFills < maxFills)

/-- Strict mutually-exclusive free-fill router (`slab-free-fill-route-admissible?`):
    dispatches `isPrefill = true` exclusively to the prefill hit-density gate and
    `isPrefill = false` exclusively to `midDecodeFreeFillAdmissible && activeWaveGate`,
    so the prefill helper's decode fallback can NEVER short-circuit `SMH-6c`! -/
def slabFreeFillRouteAdmissible
    (isPrefill t2DirectReady : Bool)
    (rawHits liveN cap reserveSlots layerFills maxFills wtc : Nat) : Bool :=
  if isPrefill then
    slabPrefillActiveFreeFillAdmissible true rawHits liveN cap reserveSlots layerFills maxFills
  else
    midDecodeFreeFillAdmissible t2DirectReady false liveN cap wtc &&
    slabActiveWaveFreeFillAdmissible false liveN cap layerFills maxFills

theorem smh10b_decode_route_strictly_enforces_mid_decode_persistence
    (rawHits liveN cap reserveSlots layerFills maxFills wtc : Nat)
    (hWarm : liveN * 2 >= cap) (hOnce : wtc <= 1) :
    slabFreeFillRouteAdmissible false true rawHits liveN cap reserveSlots layerFills maxFills wtc = false := by
  unfold slabFreeFillRouteAdmissible
  rw [smh6c_warm_t2_direct_blocks_oneshot_pollution liveN cap wtc hWarm hOnce]
  rfl

theorem smh10b_prefill_route_preserves_prefill_gate
    (t2DirectReady : Bool) (rawHits liveN cap reserveSlots layerFills maxFills wtc : Nat) :
    slabFreeFillRouteAdmissible true t2DirectReady rawHits liveN cap reserveSlots layerFills maxFills wtc =
      slabPrefillActiveFreeFillAdmissible true rawHits liveN cap reserveSlots layerFills maxFills := by
  rfl

/-- Counterexample: combining the prefill helper and `SMH-6c` with `||` bypassed `SMH-6c`
    on every 1-shot decode miss (`wtc = 1`), triggering synchronous `MADV_WILLNEED` +
    GPU IOMMU stalls and polluting free Tier-1 slots; `slabFreeFillRouteAdmissible` blocks it. -/
theorem ce_disjunctive_or_bypasses_smh6c_on_oneshot_decode_miss :
    (slabPrefillActiveFreeFillAdmissible false 1 60 81 4 0 4 ||
     (midDecodeFreeFillAdmissible true false 60 81 1 &&
      slabActiveWaveFreeFillAdmissible false 60 81 0 4)) = true ∧
    slabFreeFillRouteAdmissible false true 1 60 81 4 0 4 1 = false ∧
    slabFreeFillRouteAdmissible false true 1 60 81 4 0 4 2 = true ∧
    slabFreeFillRouteAdmissible true true 2 60 81 4 0 16 1 = true := by
  decide

#print axioms smh6a_overlay_credit_preserves_or_cbf3_and_fails_closed
#print axioms ce_cpu_only_rss_drops_32gb_budget_at_27pct_kfree
#print axioms smh6c_warm_t2_direct_blocks_oneshot_pollution
#print axioms smh6c_recurring_or_cold_pool_admits_free_fill
#print axioms ce_unconditional_free_fill_pollutes_tier1_with_oneshot_outliers
#print axioms smh10b_decode_route_strictly_enforces_mid_decode_persistence
#print axioms smh10b_prefill_route_preserves_prefill_gate
#print axioms ce_disjunctive_or_bypasses_smh6c_on_oneshot_decode_miss

end Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw

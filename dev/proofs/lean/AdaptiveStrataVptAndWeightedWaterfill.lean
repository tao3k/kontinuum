import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  ADR-0074 Phase 55 Formal Safety Proofs (`AdaptiveStrataVptAndWeightedWaterfill.lean`):
    1. Weighted open multi-target non-cannibalizing waterfill exact apportionment,
       sum conservation, donor floor preservation, and non-cannibalization (Thm 1 / #103).
    2. Pressure-adaptive GPU VPT migration stage: pinned-hot non-demotion, zero-churn
       no-op skipping when `targetSid = curSid`, and monotone pressure demotion (Thm 2 / #104).
    3. Phase 55 Master Composition uniting weighted waterfill + VPT pressure migration +
       pressure-adaptive open strata monotonicity (Thm 3 / #105).

  Zero Mathlib dependencies; verified with `lean -DwarningAsError=true`.
-/

namespace Kontinuum.Adr0074.AdaptiveStrataVptAndWeightedWaterfill

/-- Pure-integer weighted 2-target proportional apportionment matching
    `shift-lane-weight-multi-target-waterfill` in `runtime/evolution/workload-feedback-mutator.ss`. -/
def weightedSplit2 (delta w1 w2 : Nat) : Nat × Nat :=
  let tot := w1 + w2
  if tot = 0 then (0, 0)
  else
    let b1 := (delta * w1) / tot
    let b2 := (delta * w2) / tot
    let rem := delta - (b1 + b2)
    (b1 + rem, b2)

/-- Non-cannibalizing weighted 2-target conserving waterfill from donor to `(t1, t2)`. -/
def weightedDualWaterfill (donor t1 t2 delta w1 w2 minFloor : Nat) : Nat × Nat × Nat :=
  let sp := weightedSplit2 delta w1 w2
  let avail1 := if donor > minFloor then donor - minFloor else 0
  let m1 := if sp.1 ≤ avail1 then sp.1 else avail1
  let d1 := donor - m1
  let avail2 := if d1 > minFloor then d1 - minFloor else 0
  let m2 := if sp.2 ≤ avail2 then sp.2 else avail2
  (d1 - m2, t1 + m1, t2 + m2)

private theorem weighted_base_sum_le (delta w1 w2 : Nat) (hPos : 0 < w1 + w2) :
    (delta * w1) / (w1 + w2) + (delta * w2) / (w1 + w2) ≤ delta := by
  have h1 : (delta * w1) / (w1 + w2) * (w1 + w2) ≤ delta * w1 := Nat.div_mul_le_self _ _
  have h2 : (delta * w2) / (w1 + w2) * (w1 + w2) ≤ delta * w2 := Nat.div_mul_le_self _ _
  have hSum : ((delta * w1) / (w1 + w2) + (delta * w2) / (w1 + w2)) * (w1 + w2) ≤
      delta * (w1 + w2) := by
    calc ((delta * w1) / (w1 + w2) + (delta * w2) / (w1 + w2)) * (w1 + w2)
        = (delta * w1) / (w1 + w2) * (w1 + w2) + (delta * w2) / (w1 + w2) * (w1 + w2) := Nat.add_mul _ _ _
      _ ≤ delta * w1 + delta * w2 := Nat.add_le_add h1 h2
      _ = delta * (w1 + w2) := (Nat.mul_add delta w1 w2).symm
  exact Nat.le_of_mul_le_mul_right hSum hPos

/-- Theorem 1 (#103 — Weighted Multi-Target Waterfill Exact Apportionment & Conservation):
    For any positive target weights `w1, w2` (`0 < w1 + w2`) and donor satisfying `minFloor ≤ donor`:
    1. Exact weighted split conservation: `sp.1 + sp.2 = delta` and `sp.1 ≥ (delta * w1) / (w1 + w2)`.
    2. Exact total lane-weight sum conservation: `d' + t1' + t2' = donor + t1 + t2`.
    3. Donor floor strictly preserved: `minFloor ≤ d'`.
    4. Non-cannibalization: neither co-targeted lane is ever drained (`t1 ≤ t1' ∧ t2 ≤ t2'`). -/
theorem weighted_apportionment_exact_sum_and_proportional_bounds
    (donor t1 t2 delta w1 w2 minFloor : Nat)
    (hPos : 0 < w1 + w2) (hFloor : minFloor ≤ donor) :
    let sp := weightedSplit2 delta w1 w2
    let out := weightedDualWaterfill donor t1 t2 delta w1 w2 minFloor
    sp.1 + sp.2 = delta ∧
    (delta * w1) / (w1 + w2) ≤ sp.1 ∧
    out.1 + out.2.1 + out.2.2 = donor + t1 + t2 ∧
    minFloor ≤ out.1 ∧
    t1 ≤ out.2.1 ∧
    t2 ≤ out.2.2 := by
  have hBaseLe := weighted_base_sum_le delta w1 w2 hPos
  have hSp : (weightedSplit2 delta w1 w2).1 + (weightedSplit2 delta w1 w2).2 = delta ∧
      (delta * w1) / (w1 + w2) ≤ (weightedSplit2 delta w1 w2).1 := by
    unfold weightedSplit2
    dsimp only
    have hNe : w1 + w2 ≠ 0 := by omega
    simp only [hNe, ite_false]
    omega
  have hWf :
      let out := weightedDualWaterfill donor t1 t2 delta w1 w2 minFloor
      out.1 + out.2.1 + out.2.2 = donor + t1 + t2 ∧
      minFloor ≤ out.1 ∧
      t1 ≤ out.2.1 ∧
      t2 ≤ out.2.2 := by
    unfold weightedDualWaterfill
    dsimp only
    repeat (first | split | omega)
  exact ⟨hSp.1, hSp.2, hWf.1, hWf.2.1, hWf.2.2.1, hWf.2.2.2⟩

/-- Pressure-adaptive stratum threshold (mirrors `compute-pressure-adaptive-stratum-bps`). -/
def adaptiveThreshBps (baseBps hostPressure headroomX100 : Nat) : Nat :=
  let base := if baseBps ≤ 10000 then baseBps else 10000
  let hr := if headroomX100 ≤ 100 then headroomX100 else 100
  if hostPressure ≥ 2 then 10000
  else
    let hPen := if hr < 50 then (50 - hr) * 60 else 0
    let wPen := if hostPressure = 1 then 2000 else 0
    let raw := base + hPen + wPen
    if raw ≤ 10000 then raw else 10000

/-- Target stratum under pressure: `0 = NativeZeroCopy`, `1 = CompactQ2`. -/
def vptTargetStratum (hitBps baseBps hostPressure headroomX100 : Nat) (isPinnedHot : Bool) : Nat :=
  if isPinnedHot then 0
  else if hitBps ≥ adaptiveThreshBps baseBps hostPressure headroomX100 then 0
  else 1

/-- Returns `(shouldStagePte, targetStratumId)` matching `make-pressure-adaptive-vpt-migration-stage`. -/
def vptMigrationDecision
    (hitBps baseBps hostPressure headroomX100 curSid : Nat)
    (isPinnedHot : Bool) : Bool × Nat :=
  let dst := vptTargetStratum hitBps baseBps hostPressure headroomX100 isPinnedHot
  (decide (dst ≠ curSid), dst)

/-- Theorem 2 (#104 — Pressure-Adaptive VPT Migration Pinned Safety & Zero-Churn No-Op):
    1. Pinned hot experts (`isPinnedHot = true`) ALWAYS target stratum `0` (NEVER demoted to compact Q2),
       and when already in stratum `0` produce ZERO PTE staging churn (`shouldStage = false`).
    2. For ANY expert already in its target stratum (`curSid = dst`), `shouldStage = false` (zero churn).
    3. For a non-pinned warm expert in stratum `0` whose `hitBps < adaptiveThresh`, migration fires
       (`shouldStage = true`) cleanly into compact stratum `1` (`CompactQ2Stratum.`). -/
theorem vpt_pressure_migration_never_demotes_pinned_and_skips_noop
    (hitBps baseBps hostPressure headroomX100 curSid : Nat) (isPinnedHot : Bool) :
    (vptMigrationDecision hitBps baseBps hostPressure headroomX100 curSid true).2 = 0 ∧
    (vptMigrationDecision hitBps baseBps hostPressure headroomX100 0 true).1 = false ∧
    (curSid = vptTargetStratum hitBps baseBps hostPressure headroomX100 isPinnedHot →
      (vptMigrationDecision hitBps baseBps hostPressure headroomX100 curSid isPinnedHot).1 = false) ∧
    (hitBps < adaptiveThreshBps baseBps hostPressure headroomX100 →
      vptMigrationDecision hitBps baseBps hostPressure headroomX100 0 false = (true, 1)) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · unfold vptMigrationDecision vptTargetStratum; rfl
  · unfold vptMigrationDecision vptTargetStratum; rfl
  · intro hEq
    unfold vptMigrationDecision
    dsimp only
    rw [← hEq]
    simp
  · intro hLt
    unfold vptMigrationDecision vptTargetStratum
    dsimp only
    have hNotGe : ¬ (hitBps ≥ adaptiveThreshBps baseBps hostPressure headroomX100) := by omega
    simp [hNotGe]

/-- Theorem 3 (#105 — Phase 55 Master Composition: Weighted Waterfill + Pressure-Driven VPT Migration):
    Unites weighted non-cannibalizing multi-target waterfill (Thm 1 / #103), pinned-safe zero-churn
    VPT pressure migration (Thm 2 / #104), and WARN/CRIT monotone threshold tightening. -/
theorem phase55_end_to_end_vpt_pressure_and_weighted_waterfill_safety
    (donor t1 t2 delta w1 w2 minFloor hitBps baseBps hr : Nat)
    (hPos : 0 < w1 + w2) (hFloor : minFloor ≤ donor)
    (hBase : baseBps ≤ 10000)
    (hWarnDemote : hitBps < adaptiveThreshBps baseBps 1 hr) :
    let out := weightedDualWaterfill donor t1 t2 delta w1 w2 minFloor
    out.1 + out.2.1 + out.2.2 = donor + t1 + t2 ∧
    minFloor ≤ out.1 ∧
    t1 ≤ out.2.1 ∧
    t2 ≤ out.2.2 ∧
    adaptiveThreshBps baseBps 0 hr ≤ adaptiveThreshBps baseBps 1 hr ∧
    adaptiveThreshBps baseBps 1 hr ≤ adaptiveThreshBps baseBps 2 hr ∧
    (vptMigrationDecision hitBps baseBps 2 hr 0 true) = (false, 0) ∧
    (vptMigrationDecision hitBps baseBps 1 hr 0 false) = (true, 1) := by
  have hW := weighted_apportionment_exact_sum_and_proportional_bounds
    donor t1 t2 delta w1 w2 minFloor hPos hFloor
  have hV := vpt_pressure_migration_never_demotes_pinned_and_skips_noop
    hitBps baseBps 1 hr 0 false
  have hPin := vpt_pressure_migration_never_demotes_pinned_and_skips_noop
    hitBps baseBps 2 hr 0 true
  have hMono : adaptiveThreshBps baseBps 0 hr ≤ adaptiveThreshBps baseBps 1 hr ∧
      adaptiveThreshBps baseBps 1 hr ≤ adaptiveThreshBps baseBps 2 hr := by
    unfold adaptiveThreshBps; dsimp only
    repeat (first | split | omega)
  have hPinEq : vptMigrationDecision hitBps baseBps 2 hr 0 true = (false, 0) := by
    unfold vptMigrationDecision vptTargetStratum; rfl
  exact ⟨hW.2.2.1, hW.2.2.2.1, hW.2.2.2.2.1, hW.2.2.2.2.2,
         hMono.1, hMono.2, hPinEq, hV.2.2.2 hWarnDemote⟩

/-! ## Section 3: Asymmetric Promotion Hysteresis & Per-Expert Cooldown Anti-Ping-Pong (Phase 56) -/

/-- Promotion threshold with asymmetric hysteresis margin clamped to `[0, 10000]`.
    Matches `vpt-migration-admitted-with-hysteresis` in `composable-residency-mesh.ss`. -/
def promoHystThreshBps (req promoHyst : Nat) : Nat :=
  if req + promoHyst ≤ 10000 then req + promoHyst else 10000

/-- Phase 56 VPT migration decision `(admit, dstSid)` with asymmetric promotion hysteresis
    and per-expert cooldown anti-ping-pong:
    - `isPinnedHot = true` ALWAYS targets Native Q4 (`0`) and NEVER demotes.
    - Demotion (`curSid = 0 -> 1`) has ZERO hysteresis; under WARN/CRIT (`hostPressure ≥ 1`)
      it ALSO bypasses cooldown for instant memory reclamation.
    - Promotion (`curSid = 1 -> 0`) requires BOTH `elapsedRuns ≥ cooldownRuns` AND
      `hitBps ≥ promoHystThreshBps req promoHyst`. -/
def vptMigrationDecisionHyst
    (hitBps baseBps hostPressure headroomX100 curSid promoHyst elapsedRuns cooldownRuns : Nat)
    (isPinnedHot : Bool) : Bool × Nat :=
  let req := adaptiveThreshBps baseBps hostPressure headroomX100
  let rawDst := if isPinnedHot then 0 else if hitBps ≥ req then 0 else 1
  if rawDst = curSid then
    (false, curSid)
  else if isPinnedHot then
    (true, 0)
  else if rawDst > curSid then
    -- Demotion to compact stratum: zero hysteresis; emergency pressure bypasses cooldown.
    if hostPressure ≥ 1 ∨ elapsedRuns ≥ cooldownRuns then
      (true, rawDst)
    else
      (false, curSid)
  else
    -- Promotion to Native Q4 (`0`): requires cooldown AND asymmetric promotion hysteresis.
    if elapsedRuns < cooldownRuns then
      (false, curSid)
    else if hitBps ≥ promoHystThreshBps req promoHyst then
      (true, 0)
    else
      (false, curSid)

/-- Theorem 4 (#106 — Asymmetric Promotion Hysteresis & Instant Emergency Demotion):
    1. Emergency WARN/CRIT demotion (`hostPressure ≥ 1`, `hitBps < req`) fires with ZERO
       hysteresis and ZERO cooldown delay (`(true, 1)` even when `elapsedRuns = 0`).
    2. Promotion from compact Q2 (`curSid = 1`) inside the hysteresis deadband
       `req ≤ hitBps < promoHystThreshBps req promoHyst` is strictly blocked (`(false, 1)`),
       eliminating boundary ping-pong.
    3. Once `elapsedRuns ≥ cooldownRuns` and `hitBps ≥ promoHystThreshBps req promoHyst`,
       promotion cleanly recovers Native Q4 (`(true, 0)`). -/
theorem vpt_asymmetric_hysteresis_blocks_boundary_pingpong_and_keeps_instant_demotion
    (hitBps baseBps hostPressure headroomX100 promoHyst elapsedRuns cooldownRuns : Nat) :
    let req := adaptiveThreshBps baseBps hostPressure headroomX100
    (hostPressure ≥ 1 → hitBps < req →
      vptMigrationDecisionHyst hitBps baseBps hostPressure headroomX100 0 promoHyst 0 cooldownRuns false = (true, 1)) ∧
    (req ≤ hitBps → hitBps < promoHystThreshBps req promoHyst →
      vptMigrationDecisionHyst hitBps baseBps hostPressure headroomX100 1 promoHyst elapsedRuns cooldownRuns false = (false, 1)) ∧
    (elapsedRuns ≥ cooldownRuns → hitBps ≥ promoHystThreshBps req promoHyst →
      hitBps ≥ req →
      vptMigrationDecisionHyst hitBps baseBps hostPressure headroomX100 1 promoHyst elapsedRuns cooldownRuns false = (true, 0)) := by
  dsimp only
  refine ⟨?_, ?_, ?_⟩
  · intro hPr hLt
    unfold vptMigrationDecisionHyst
    dsimp only
    have hNotGe : ¬ (hitBps ≥ adaptiveThreshBps baseBps hostPressure headroomX100) := by omega
    simp [hNotGe, hPr]
  · intro hGe hLtHyst
    unfold vptMigrationDecisionHyst
    dsimp only
    simp only [hGe, ite_true, Bool.false_eq_true, ite_false]
    split
    · rfl
    · have hNotHyst : ¬ (hitBps ≥ promoHystThreshBps (adaptiveThreshBps baseBps hostPressure headroomX100) promoHyst) := by omega
      simp [hNotHyst]
  · intro hCd hGeHyst hGeReq
    unfold vptMigrationDecisionHyst
    dsimp only
    have hNotLt : ¬ (elapsedRuns < cooldownRuns) := by omega
    simp [hGeReq, hNotLt, hGeHyst]

/-- Theorem 5 (#107 — Per-Expert Cooldown Anti-Oscillation & Unconditional Pinned Protection):
    1. Within cooldown (`elapsedRuns < cooldownRuns`), non-emergency promotion from `1 -> 0`
       and non-emergency voluntary demotion (`hostPressure = 0`, `0 -> 1`) are BOTH blocked,
       strictly bounding oscillation frequency to at most 1 non-emergency flip per `cooldownRuns`.
    2. Emergency WARN/CRIT demotion (`hostPressure ≥ 1`) STILL fires during cooldown (`(true, 1)`).
    3. Pinned hot experts (`isPinnedHot = true`) in Native Q4 (`0`) are NEVER demoted under any
       pressure, hysteresis, or cooldown setting (`(false, 0)`). -/
theorem vpt_per_expert_cooldown_bounds_oscillation_frequency_and_preserves_pinned
    (hitBps baseBps hostPressure headroomX100 promoHyst elapsedRuns cooldownRuns : Nat) :
    let req := adaptiveThreshBps baseBps hostPressure headroomX100
    (elapsedRuns < cooldownRuns →
      vptMigrationDecisionHyst hitBps baseBps hostPressure headroomX100 1 promoHyst elapsedRuns cooldownRuns false = (false, 1)) ∧
    (elapsedRuns < cooldownRuns → hitBps < adaptiveThreshBps baseBps 0 headroomX100 →
      vptMigrationDecisionHyst hitBps baseBps 0 headroomX100 0 promoHyst elapsedRuns cooldownRuns false = (false, 0)) ∧
    (elapsedRuns < cooldownRuns → hostPressure ≥ 1 → hitBps < req →
      vptMigrationDecisionHyst hitBps baseBps hostPressure headroomX100 0 promoHyst elapsedRuns cooldownRuns false = (true, 1)) ∧
    (vptMigrationDecisionHyst hitBps baseBps hostPressure headroomX100 0 promoHyst elapsedRuns cooldownRuns true = (false, 0)) := by
  dsimp only
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hLtCd
    unfold vptMigrationDecisionHyst
    dsimp only
    by_cases hGe : hitBps ≥ adaptiveThreshBps baseBps hostPressure headroomX100
    · simp [hGe, hLtCd]
    · simp [hGe]
  · intro hLtCd hLtReq
    unfold vptMigrationDecisionHyst
    dsimp only
    have hNotGe : ¬ (hitBps ≥ adaptiveThreshBps baseBps 0 headroomX100) := by omega
    have hNotCd : ¬ (elapsedRuns ≥ cooldownRuns) := by omega
    simp [hNotGe, hNotCd]
  · intro _hLtCd hPr hLtReq
    unfold vptMigrationDecisionHyst
    dsimp only
    have hNotGe : ¬ (hitBps ≥ adaptiveThreshBps baseBps hostPressure headroomX100) := by omega
    simp [hNotGe, hPr]
  · unfold vptMigrationDecisionHyst
    simp

/-- Theorem 6 (#108 — Phase 56 Master Composition: Anti-Ping-Pong Hysteresis + Cooldown + Weighted Waterfill):
    End-to-end safety composition uniting:
    - Weighted non-cannibalizing multi-target waterfill exact conservation & floor preservation;
    - Instant zero-latency emergency WARN demotion bypassing cooldown;
    - Cooldown anti-oscillation blocking immediate rebound;
    - Asymmetric hysteresis blocking boundary deadband `[req, req + hyst)` ping-pong;
    - Clean promotion recovery above `req + hyst` after cooldown;
    - Unconditional pinned-hot invariance under CRIT pressure. -/
theorem phase56_anti_pingpong_vpt_hysteresis_master_safety
    (donor t1 t2 delta w1 w2 minFloor baseBps hr promoHyst cooldownRuns
     hitDemote hitDeadband hitHot : Nat)
    (hPos : 0 < w1 + w2) (hFloor : minFloor ≤ donor)
    (hCdPos : 0 < cooldownRuns)
    (hWarnDemote : hitDemote < adaptiveThreshBps baseBps 1 hr)
    (hDeadGe : adaptiveThreshBps baseBps 0 hr ≤ hitDeadband)
    (hDeadLt : hitDeadband < promoHystThreshBps (adaptiveThreshBps baseBps 0 hr) promoHyst)
    (hHotGeHyst : promoHystThreshBps (adaptiveThreshBps baseBps 0 hr) promoHyst ≤ hitHot)
    (hHotGeReq : adaptiveThreshBps baseBps 0 hr ≤ hitHot) :
    let out := weightedDualWaterfill donor t1 t2 delta w1 w2 minFloor
    out.1 + out.2.1 + out.2.2 = donor + t1 + t2 ∧
    minFloor ≤ out.1 ∧
    vptMigrationDecisionHyst hitDemote baseBps 1 hr 0 promoHyst 0 cooldownRuns false = (true, 1) ∧
    vptMigrationDecisionHyst hitHot baseBps 0 hr 1 promoHyst 0 cooldownRuns false = (false, 1) ∧
    vptMigrationDecisionHyst hitDeadband baseBps 0 hr 1 promoHyst cooldownRuns cooldownRuns false = (false, 1) ∧
    vptMigrationDecisionHyst hitHot baseBps 0 hr 1 promoHyst cooldownRuns cooldownRuns false = (true, 0) ∧
    vptMigrationDecisionHyst hitDemote baseBps 2 hr 0 promoHyst 0 cooldownRuns true = (false, 0) := by
  have hW := weighted_apportionment_exact_sum_and_proportional_bounds
    donor t1 t2 delta w1 w2 minFloor hPos hFloor
  have hDem := (vpt_asymmetric_hysteresis_blocks_boundary_pingpong_and_keeps_instant_demotion
    hitDemote baseBps 1 hr promoHyst 0 cooldownRuns).1 (by omega) hWarnDemote
  have hCdBlk := (vpt_per_expert_cooldown_bounds_oscillation_frequency_and_preserves_pinned
    hitHot baseBps 0 hr promoHyst 0 cooldownRuns).1 hCdPos
  have hHystBlk := (vpt_asymmetric_hysteresis_blocks_boundary_pingpong_and_keeps_instant_demotion
    hitDeadband baseBps 0 hr promoHyst cooldownRuns cooldownRuns).2.1 hDeadGe hDeadLt
  have hPromo := (vpt_asymmetric_hysteresis_blocks_boundary_pingpong_and_keeps_instant_demotion
    hitHot baseBps 0 hr promoHyst cooldownRuns cooldownRuns).2.2 (by omega) hHotGeHyst hHotGeReq
  have hPin := (vpt_per_expert_cooldown_bounds_oscillation_frequency_and_preserves_pinned
    hitDemote baseBps 2 hr promoHyst 0 cooldownRuns).2.2.2
  exact ⟨hW.2.2.1, hW.2.2.2.1, hDem, hCdBlk, hHystBlk, hPromo, hPin⟩

/-! ## Section 4: Bidirectional VPT Precision-Recovery & Pressure-Aware I8MM Spillover (Phase 57) -/

/-- Rule #9 (`vpt-compact-demotion-precision-recovery`) predicate matching
    `runtime/evolution/workload-feedback-mutator.ss`. -/
def vptPrecisionRecoveryTriggers (demotes hystBlocks promotes : Nat) : Bool :=
  decide (demotes > 0 ∧ demotes + hystBlocks > promotes)

/-- Theorem 7 (#109 — Bidirectional VPT Precision-Recovery Rule #9 Conservation & 80/20 Dominance):
    1. Rule #9 triggers if and only if `demotes > 0 ∧ demotes + hystBlocks > promotes` (zero false
       trigger when `demotes = 0`).
    2. Its weighted 80/20 waterfill (`w1 = 8, w2 = 2`) conserves exact total lane mass, respects
       `minFloor`, never decreases either target lane, and apportions at least `80%` of `delta`
       to `emmu-vm` (`(delta * 8) / 10 ≤ (weightedSplit2 delta 8 2).1`). -/
theorem vpt_demotion_precision_recovery_rule_conserves_sum_and_floors
    (donor emmu lookahead delta minFloor demotes hystBlocks promotes : Nat)
    (hFloor : minFloor ≤ donor) :
    vptPrecisionRecoveryTriggers 0 hystBlocks promotes = false ∧
    (demotes > 0 → demotes + hystBlocks > promotes →
      vptPrecisionRecoveryTriggers demotes hystBlocks promotes = true) ∧
    (let out := weightedDualWaterfill donor emmu lookahead delta 8 2 minFloor
     out.1 + out.2.1 + out.2.2 = donor + emmu + lookahead ∧
     minFloor ≤ out.1 ∧
     emmu ≤ out.2.1 ∧
     lookahead ≤ out.2.2 ∧
     (delta * 8) / 10 ≤ (weightedSplit2 delta 8 2).1) := by
  have hW := weighted_apportionment_exact_sum_and_proportional_bounds
    donor emmu lookahead delta 8 2 minFloor (by omega) hFloor
  refine ⟨?_, ?_, ?_⟩
  · unfold vptPrecisionRecoveryTriggers; simp
  · intro hD hGt
    unfold vptPrecisionRecoveryTriggers
    simp [hD, hGt]
  · exact ⟨hW.2.2.1, hW.2.2.2.1, hW.2.2.2.2.1, hW.2.2.2.2.2, hW.2.1⟩

private def clampU (x hi : Nat) : Nat := if x ≤ hi then x else hi

private theorem clampU_le (x hi : Nat) : clampU x hi ≤ hi := by
  unfold clampU; split <;> omega

private theorem clampU_idem (x hi : Nat) : clampU (clampU x hi) hi = clampU x hi := by
  unfold clampU; repeat (first | split | omega)

private theorem clampU_mono {a b hi : Nat} (h : a ≤ b) : clampU a hi ≤ clampU b hi := by
  unfold clampU; split <;> split <;> omega

/-- Pure-integer GPU throughput derating scale matching `compute-pressure-gpu-scale-bps`
    in `runtime/framework/heterogeneous-wave-graph.ss` (cross-ADR ADR-0074 x ADR-0091). -/
def pressureGpuScaleBps (hostPressure vptDemoteBps warnDer critDer maxDer : Nat) : Nat :=
  let capDer := clampU maxDer 10000
  let wDer   := clampU warnDer capDer
  let cRaw   := if wDer ≤ critDer then critDer else wDer
  let cDer   := clampU cRaw capDer
  let pDer   := if hostPressure ≥ 2 then cDer else if hostPressure ≥ 1 then wDer else 0
  let vExtra := clampU vptDemoteBps capDer
  let totDer := clampU (pDer + vExtra) capDer
  10000 - totDer

/-- Theorem 8 (#110 — Pressure-Aware Heterogeneous ARM64 I8MM Spillover Monotonicity & Bounds):
    1. Exact identity when healthy: `pressureGpuScaleBps 0 0 w c m = 10000`.
    2. Strictly bounded in `[10000 - min(m, 10000), 10000]`.
    3. Monotonically non-increasing in `hostPressure` (`p=2 ≤ p=1 ≤ p=0`) so memory pressure
       monotonically shifts bounded FFN rows onto stateless ARM64 I8MM CPU cores.
    4. Monotonically non-increasing in `vptDemoteBps` (`v1 ≤ v2 → scale(v2) ≤ scale(v1)`). -/
theorem pressure_modulated_het_gpu_scale_monotone_and_bounded
    (hostPressure v1 v2 warnDer critDer maxDer : Nat) (hV : v1 ≤ v2) :
    let cap := if maxDer ≤ 10000 then maxDer else 10000
    pressureGpuScaleBps 0 0 warnDer critDer maxDer = 10000 ∧
    10000 - cap ≤ pressureGpuScaleBps hostPressure v1 warnDer critDer maxDer ∧
    pressureGpuScaleBps hostPressure v1 warnDer critDer maxDer ≤ 10000 ∧
    pressureGpuScaleBps 2 v1 warnDer critDer maxDer ≤ pressureGpuScaleBps 1 v1 warnDer critDer maxDer ∧
    pressureGpuScaleBps 1 v1 warnDer critDer maxDer ≤ pressureGpuScaleBps 0 v1 warnDer critDer maxDer ∧
    pressureGpuScaleBps hostPressure v2 warnDer critDer maxDer ≤ pressureGpuScaleBps hostPressure v1 warnDer critDer maxDer := by
  dsimp only
  have hWleC : clampU warnDer (clampU maxDer 10000) ≤
      clampU (if clampU warnDer (clampU maxDer 10000) ≤ critDer then critDer
              else clampU warnDer (clampU maxDer 10000)) (clampU maxDer 10000) := by
    calc clampU warnDer (clampU maxDer 10000)
        = clampU (clampU warnDer (clampU maxDer 10000)) (clampU maxDer 10000) :=
          (clampU_idem warnDer (clampU maxDer 10000)).symm
      _ ≤ clampU (if clampU warnDer (clampU maxDer 10000) ≤ critDer then critDer
                  else clampU warnDer (clampU maxDer 10000)) (clampU maxDer 10000) :=
          clampU_mono (by split <;> omega)
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold pressureGpuScaleBps clampU; dsimp only; simp
  · unfold pressureGpuScaleBps; dsimp only
    have hLe := clampU_le ((if hostPressure ≥ 2 then
      clampU (if clampU warnDer (clampU maxDer 10000) ≤ critDer then critDer
              else clampU warnDer (clampU maxDer 10000)) (clampU maxDer 10000)
      else if hostPressure ≥ 1 then clampU warnDer (clampU maxDer 10000) else 0) +
      clampU v1 (clampU maxDer 10000)) (clampU maxDer 10000)
    have hCapEq : clampU maxDer 10000 = if maxDer ≤ 10000 then maxDer else 10000 := rfl
    omega
  · unfold pressureGpuScaleBps; dsimp only; omega
  · unfold pressureGpuScaleBps; dsimp only
    simp only [Nat.le_refl, ite_true, show ¬ (1 ≥ 2) by omega, ite_false]
    have hMono := clampU_mono (hi := clampU maxDer 10000)
      (Nat.add_le_add_right hWleC (clampU v1 (clampU maxDer 10000)))
    omega
  · unfold pressureGpuScaleBps; dsimp only
    simp only [show ¬ (1 ≥ 2) by omega, show ¬ (0 ≥ 2) by omega,
               show ¬ (0 ≥ 1) by omega, Nat.le_refl, ite_true, ite_false]
    have hMono := clampU_mono (hi := clampU maxDer 10000)
      (Nat.add_le_add_right (Nat.zero_le (clampU warnDer (clampU maxDer 10000)))
        (clampU v1 (clampU maxDer 10000)))
    omega
  · unfold pressureGpuScaleBps; dsimp only
    have hVm := clampU_mono (hi := clampU maxDer 10000) hV
    have hMono := clampU_mono (hi := clampU maxDer 10000)
      (Nat.add_le_add_left hVm
        (if hostPressure ≥ 2 then
          clampU (if clampU warnDer (clampU maxDer 10000) ≤ critDer then critDer
                  else clampU warnDer (clampU maxDer 10000)) (clampU maxDer 10000)
         else if hostPressure ≥ 1 then clampU warnDer (clampU maxDer 10000) else 0))
    omega

/-- Theorem 9 (#111 — Phase 57 Master Cross-ADR Safety Composition):
    Unites ADR-0074 bidirectional VPT precision-recovery self-evolution (Rule #9 80/20
    waterfill, Thm #109), ADR-0091 monotone pressure-aware ARM64 I8MM CPU spillover (Thm #110),
    instant emergency WARN demotion, and unconditional pinned-hot invariance under CRIT pressure. -/
theorem phase57_bidirectional_precision_and_i8mm_spillover_master_safety
    (donor emmu lookahead delta minFloor baseBps hr promoHyst cooldownRuns
     hitDemote demotes hystBlocks promotes warnDer critDer maxDer vptBps : Nat)
    (hFloor : minFloor ≤ donor)
    (hDemPos : demotes > 0) (hPrecLoss : demotes + hystBlocks > promotes)
    (hWarnDemote : hitDemote < adaptiveThreshBps baseBps 1 hr) :
    let out := weightedDualWaterfill donor emmu lookahead delta 8 2 minFloor
    vptPrecisionRecoveryTriggers demotes hystBlocks promotes = true ∧
    out.1 + out.2.1 + out.2.2 = donor + emmu + lookahead ∧
    minFloor ≤ out.1 ∧
    pressureGpuScaleBps 0 0 warnDer critDer maxDer = 10000 ∧
    pressureGpuScaleBps 2 vptBps warnDer critDer maxDer ≤ pressureGpuScaleBps 1 vptBps warnDer critDer maxDer ∧
    pressureGpuScaleBps 1 vptBps warnDer critDer maxDer ≤ pressureGpuScaleBps 0 vptBps warnDer critDer maxDer ∧
    vptMigrationDecisionHyst hitDemote baseBps 1 hr 0 promoHyst 0 cooldownRuns false = (true, 1) ∧
    vptMigrationDecisionHyst hitDemote baseBps 2 hr 0 promoHyst 0 cooldownRuns true = (false, 0) := by
  have hR9 := vpt_demotion_precision_recovery_rule_conserves_sum_and_floors
    donor emmu lookahead delta minFloor demotes hystBlocks promotes hFloor
  have hSp := pressure_modulated_het_gpu_scale_monotone_and_bounded
    1 vptBps vptBps warnDer critDer maxDer (Nat.le_refl _)
  have hDem := (vpt_asymmetric_hysteresis_blocks_boundary_pingpong_and_keeps_instant_demotion
    hitDemote baseBps 1 hr promoHyst 0 cooldownRuns).1 (by omega) hWarnDemote
  have hPin := (vpt_per_expert_cooldown_bounds_oscillation_frequency_and_preserves_pinned
    hitDemote baseBps 2 hr promoHyst 0 cooldownRuns).2.2.2
  exact ⟨hR9.2.1 hDemPos hPrecLoss, hR9.2.2.1, hR9.2.2.2.1,
         hSp.1, hSp.2.2.2.1, hSp.2.2.2.2.1, hDem, hPin⟩

/-! ## Section 5: Lock-Free Atomic Spillover Signal & Concurrent Rule #8+#9 Composition (Phase 58) -/

/-- Pure arithmetic model of `pack-het-spillover-signal` / `unpack-het-spillover-*`
    in `runtime/framework/heterogeneous-wave-graph.ss` (`v * 16 + p`, low 4 bits = pressure). -/
def packHetSpillover (hostPressure vptDemoteBps : Nat) : Nat :=
  let p := clampU hostPressure 15
  let v := clampU vptDemoteBps 10000
  v * 16 + p

def unpackHetPressure (word : Nat) : Nat := word % 16

def unpackHetVptBps (word : Nat) : Nat := clampU (word / 16) 10000

/-- Pure-integer model of `compute-vpt-demote-pressure-bps`. -/
def vptDemotePressureBps (demotes promotes runs : Nat) : Nat :=
  if demotes = 0 then 0
  else
    let r := if runs ≥ 1 then runs else 1
    clampU ((demotes * 10000) / (demotes + promotes + r)) 10000

/-- Theorem 10 (#112 — Lossless Lock-Free Atomic Spillover Bit-Packing Bijection & Signal Bounds):
    1. Healthy identity: `packHetSpillover 0 0 = 0` (zero-overhead fast path in `spec-batch.ss`).
    2. Lossless round-trip for ALL `hostPressure ≤ 15` and `vptDemoteBps ≤ 10000`.
    3. `vptDemotePressureBps` is strictly `0` when `demotes = 0` and always bounded by `10000`. -/
theorem het_spillover_signal_bitpack_lossless_bijection
    (hostPressure vptDemoteBps demotes promotes runs : Nat)
    (hP : hostPressure ≤ 15) (hV : vptDemoteBps ≤ 10000) :
    packHetSpillover 0 0 = 0 ∧
    unpackHetPressure (packHetSpillover hostPressure vptDemoteBps) = hostPressure ∧
    unpackHetVptBps (packHetSpillover hostPressure vptDemoteBps) = vptDemoteBps ∧
    vptDemotePressureBps 0 promotes runs = 0 ∧
    vptDemotePressureBps demotes promotes runs ≤ 10000 := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · rfl
  · unfold unpackHetPressure packHetSpillover clampU
    dsimp only
    simp only [hP, hV, ite_true]
    omega
  · unfold unpackHetVptBps packHetSpillover clampU
    dsimp only
    simp only [hP, hV, ite_true]
    have hDiv : (vptDemoteBps * 16 + hostPressure) / 16 = vptDemoteBps := by omega
    rw [hDiv]
    simp only [hV, ite_true]
  · rfl
  · unfold vptDemotePressureBps
    split
    · omega
    · exact clampU_le _ 10000

/-- Theorem 11 (#113 — Concurrent Rule #8 (70/30) + Rule #9 (80/20) Dual-Storm Conservation):
    When BOTH EMMU eviction thrash (Rule #8) AND VPT compact-Q2 demotion (Rule #9) fire
    concurrently in the same evolution wave, composing their weighted waterfills sequentially
    strictly conserves total lane mass, preserves `minFloor` on the donor, and never decreases
    either co-targeted lane (`emmu-vm` or `lookahead-ring`). -/
theorem concurrent_rule8_and_rule9_composite_waterfill_conserves_sum_and_floors
    (donor emmu lookahead delta8 delta9 minFloor : Nat)
    (hFloor : minFloor ≤ donor) :
    let mid := weightedDualWaterfill donor emmu lookahead delta8 7 3 minFloor
    let fin := weightedDualWaterfill mid.1 mid.2.1 mid.2.2 delta9 8 2 minFloor
    fin.1 + fin.2.1 + fin.2.2 = donor + emmu + lookahead ∧
    minFloor ≤ fin.1 ∧
    emmu ≤ fin.2.1 ∧
    lookahead ≤ fin.2.2 := by
  have h1 := weighted_apportionment_exact_sum_and_proportional_bounds
    donor emmu lookahead delta8 7 3 minFloor (by omega) hFloor
  have h2 := weighted_apportionment_exact_sum_and_proportional_bounds
    (weightedDualWaterfill donor emmu lookahead delta8 7 3 minFloor).1
    (weightedDualWaterfill donor emmu lookahead delta8 7 3 minFloor).2.1
    (weightedDualWaterfill donor emmu lookahead delta8 7 3 minFloor).2.2
    delta9 8 2 minFloor (by omega) h1.2.2.2.1
  dsimp only
  refine ⟨?_, h2.2.2.2.1, Nat.le_trans h1.2.2.2.2.1 h2.2.2.2.2.1,
          Nat.le_trans h1.2.2.2.2.2 h2.2.2.2.2.2⟩
  omega

/-- Theorem 12 (#114 — Phase 58 Master Last-Mile Lock-Free Spillover & Dual-Storm Safety):
    Unites lossless SRFI-230 atomic fixnum spillover bit-packing (Thm #112), concurrent
    Rule #8+#9 storm mass/floor conservation (Thm #113), monotone ARM64 I8MM CPU spillover
    (Thm #110), and unconditional pinned-hot invariance under CRIT pressure. -/
theorem phase58_last_mile_lockfree_spillover_and_dual_rule_master_safety
    (donor emmu lookahead delta8 delta9 minFloor baseBps hr promoHyst cooldownRuns
     hitDemote hostP vptBps warnDer critDer maxDer : Nat)
    (hFloor : minFloor ≤ donor) (hP : hostP ≤ 15) (hV : vptBps ≤ 10000) :
    let w   := packHetSpillover hostP vptBps
    let mid := weightedDualWaterfill donor emmu lookahead delta8 7 3 minFloor
    let fin := weightedDualWaterfill mid.1 mid.2.1 mid.2.2 delta9 8 2 minFloor
    packHetSpillover 0 0 = 0 ∧
    unpackHetPressure w = hostP ∧
    unpackHetVptBps w = vptBps ∧
    fin.1 + fin.2.1 + fin.2.2 = donor + emmu + lookahead ∧
    minFloor ≤ fin.1 ∧
    pressureGpuScaleBps 2 (unpackHetVptBps w) warnDer critDer maxDer ≤
      pressureGpuScaleBps 0 (unpackHetVptBps w) warnDer critDer maxDer ∧
    vptMigrationDecisionHyst hitDemote baseBps 2 hr 0 promoHyst 0 cooldownRuns true = (false, 0) := by
  have hB := het_spillover_signal_bitpack_lossless_bijection hostP vptBps 0 0 1 hP hV
  have hC := concurrent_rule8_and_rule9_composite_waterfill_conserves_sum_and_floors
    donor emmu lookahead delta8 delta9 minFloor hFloor
  have hS := pressure_modulated_het_gpu_scale_monotone_and_bounded
    hostP (unpackHetVptBps (packHetSpillover hostP vptBps))
    (unpackHetVptBps (packHetSpillover hostP vptBps)) warnDer critDer maxDer (Nat.le_refl _)
  have hPin := (vpt_per_expert_cooldown_bounds_oscillation_frequency_and_preserves_pinned
    hitDemote baseBps 2 hr promoHyst 0 cooldownRuns).2.2.2
  exact ⟨hB.1, hB.2.1, hB.2.2.1, hC.1, hC.2.1,
         Nat.le_trans hS.2.2.2.1 hS.2.2.2.2.1, hPin⟩

/-! ### Constructive Algebraic-Law Refutation & Real Code Contract -/

def waterfillShiftToTarget (donor tA tB delta minFloor : Nat) (toFirst : Bool) : Nat × Nat × Nat :=
  let avail := if donor > minFloor then donor - minFloor else 0
  let eff   := if delta ≤ avail then delta else avail
  if toFirst then (donor - eff, tA + eff, tB) else (donor - eff, tA, tB + eff)

def sequentialSharedDonorShift (firstToA secondToA : Bool) : Nat × Nat × Nat :=
  let mid := waterfillShiftToTarget 30 20 20 20 5 firstToA
  waterfillShiftToTarget mid.1 mid.2.1 mid.2.2 20 5 secondToA

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    sequential floor-clamped shifts from a shared capacity-constrained donor
    (`donor = 30, minFloor = 5, delta = 20`) are strictly non-commutative
    (`(5, 40, 25) ≠ (5, 25, 40)`), proving why `reasoning/evolution/workload-feedback-mutator.ss`
    requires explicit proportional `shift-lane-weight-multi-target-waterfill`. -/
theorem workload_feedback_mutator_floor_clamped_shift_noncommutative_refuted :
    ¬ (∀ a b, (sequentialSharedDonorShift a b == sequentialSharedDonorShift b a) = true) :=
  LeanPoo.Verification.refuteBinaryLaw_disproves
    [(true, false)]
    (fun a b => sequentialSharedDonorShift a b == sequentialSharedDonorShift b a)
    (true, false)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract workloadFeedbackMutatorContract
  entry:          workloadFeedbackMutatorEntry
  require_probes: [conformanceProbe "workload-feedback-mutator:quint-loader-check",
                   goalAttackProbe "workload-feedback-mutator:goal:workload-feedback-capacity-champion-corner",
                   goalAttackProbe "workload-feedback-mutator:goal:workload-feedback-capacity-champion-master-safety",
                   algebraicLawRefuteProbe "workload-feedback-mutator:attack:workload-feedback-mutator-naive-commutative-shift-and-floor-breach"]
  proves:         [workload_feedback_mutator_floor_clamped_shift_noncommutative_refuted]

end RealCodeBinding

end Kontinuum.Adr0074.AdaptiveStrataVptAndWeightedWaterfill

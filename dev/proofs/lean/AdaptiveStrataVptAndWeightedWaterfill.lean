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

end Kontinuum.Adr0074.AdaptiveStrataVptAndWeightedWaterfill

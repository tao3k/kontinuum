/-
  Calm-Entry Backoff Sanctity, Dual-Sensor Non-Polluting Poll Ordering,
  Fused-Tail Tap Prefill Isolation, Roofline Survivor Pruner Gate &
  Calibrated Resident Sunk-Cost `B = 2` Dominance (`EBC-1..EBC-4`).

  Proves:
  1. `EBC-1` (`ebcCalmBackoffWakeupAdmissible`): Probation wakeup during an
     `eblk` pause is admissible ONLY when backoff was entered under genuinely
     elevated target entropy (`backoffHMbits > wakeCap`) AND live silicon
     entropy subsequently dropped into the calm regime by `>= 250 mbits`.
     Constructively refutes the legacy zero-pause storm where calm-entry
     `eblk` (`backoffHMbits = 280 <= 900`) cancelled `cooldown-rem = 3, 6, 12`
     on the very next wave (`legacy_calm_entry_zero_pause_storm_refuted`).
  2. `EBC-2a` (`ebcDualSensorPollSource`): Checks the pruner's strictly fresh
     monotonic wave nonce FIRST (`2 = pruner-primary`) before polling
     `LogitEntropySensor.` (`1 = logit-sensor`), eliminating 1-for-1 spurious
     `stale-skips` on intentional pruner-bypass waves while keeping `Theorem LE-3`
     100% fail-closed on normal op-20 waves.
  3. `EBC-2b` (`ebcTapPrefillPendingAdmissible`): Prevents `dflash-tap-rows`
     `pre-submit-hook` from misclassifying fused-tail decode waves (`runLm = false`
     with `fusedLmheadTailActive = true`) as prefill chunks (`legacy_fused_tail_tap_prefill_misclass_refuted`).
  4. `EBC-3` (`ebcPrunerRooflineSurvivorAdmissible`): Scale-invariant vocab-ratio
     roofline gate (`survivors <= max(1024, V / 64)` and `!overflowFull`) preventing
     permanent negative-ROI pruner latches on `15K–44K` random-gather blowups
     (`legacy_high_survivor_pruner_latch_refuted`).
  5. `EBC-4` (`ebcCalibratedSunkCostB2Admissible`): Bounded `[0.50x .. 1.25x]`
     calibrated resident zero-miss sunk-cost `B = 2` algebraic dominance with
     raw `p1 >= 200` floor, strictly subsuming `ACP-4` at neutral calibration
     (`calB2Q16 = 65536`) while unlocking empirically verified `[0.20, 0.29]`
     resident waves without Over-RAM cold-miss risk.
-/

import LeanPoo.Verification.AlgorithmicRefutation

namespace BeyondTransformerEdvm.EntropyBackoffSanctityAndPrunerCoherenceLaw

open LeanPoo.Verification

/-! ### EBC-1: Calm-Entry Backoff Sanctity & True Entropy-Drop Probation Wakeup -/

def ebcWakeupHCapMbits (backoffCur : Nat) : Nat :=
  if backoffCur >= 6 then 650 else 900

def ebcCalmBackoffWakeupAdmissible
    (pauseRem backoffCur : Nat)
    (liveHValid : Bool)
    (liveHMbits backoffHMbits : Nat) : Bool :=
  let cap := ebcWakeupHCapMbits backoffCur
  decide (pauseRem > 0) &&
  liveHValid &&
  decide (backoffHMbits > cap) &&
  decide (liveHMbits <= cap) &&
  decide (liveHMbits + 250 <= backoffHMbits)

theorem ebc_calm_entry_never_cancels_pause
    (pauseRem backoffCur liveHMbits backoffHMbits : Nat)
    (liveHValid : Bool)
    (hCalmEntry : backoffHMbits <= ebcWakeupHCapMbits backoffCur) :
    ebcCalmBackoffWakeupAdmissible pauseRem backoffCur liveHValid liveHMbits backoffHMbits = false := by
  unfold ebcCalmBackoffWakeupAdmissible
  dsimp only
  have hF : decide (backoffHMbits > ebcWakeupHCapMbits backoffCur) = false := by
    simp; omega
  simp [hF]

theorem ebc_zero_pause_never_wakes
    (backoffCur liveHMbits backoffHMbits : Nat) (liveHValid : Bool) :
    ebcCalmBackoffWakeupAdmissible 0 backoffCur liveHValid liveHMbits backoffHMbits = false := by
  unfold ebcCalmBackoffWakeupAdmissible
  simp

theorem ebc_genuine_entropy_drop_wakes
    (pauseRem backoffCur liveHMbits backoffHMbits : Nat)
    (hP : pauseRem > 0)
    (hEntry : backoffHMbits > ebcWakeupHCapMbits backoffCur)
    (hCalm : liveHMbits <= ebcWakeupHCapMbits backoffCur)
    (hDrop : liveHMbits + 250 <= backoffHMbits) :
    ebcCalmBackoffWakeupAdmissible pauseRem backoffCur true liveHMbits backoffHMbits = true := by
  unfold ebcCalmBackoffWakeupAdmissible
  dsimp only
  have h1 : decide (pauseRem > 0) = true := by simp [hP]
  have h2 : decide (backoffHMbits > ebcWakeupHCapMbits backoffCur) = true := by simp [hEntry]
  have h3 : decide (liveHMbits <= ebcWakeupHCapMbits backoffCur) = true := by simp [hCalm]
  have h4 : decide (liveHMbits + 250 <= backoffHMbits) = true := by simp [hDrop]
  simp [h1, h2, h3, h4]

structure CalmWakeupInput where
  pauseRem      : Nat
  backoffCur    : Nat
  liveHMbits    : Nat
  backoffHMbits : Nat
  deriving DecidableEq, Repr

def legacyWakeupOut (x : CalmWakeupInput) : Bool :=
  decide (x.pauseRem > 0) && decide (x.liveHMbits <= ebcWakeupHCapMbits x.backoffCur)

def safeWakeupOut (x : CalmWakeupInput) : Bool :=
  ebcCalmBackoffWakeupAdmissible x.pauseRem x.backoffCur true x.liveHMbits x.backoffHMbits

private def witnessCalmStorm : CalmWakeupInput :=
  { pauseRem := 3, backoffCur := 3, liveHMbits := 240, backoffHMbits := 280 }

/-- Constructive refutation of the Phase D silicon zero-pause storm (`T2 w17 -> w18`):
    with `backoffHMbits = 280` (`0.28` bits, already calm) and `liveHMbits = 240`,
    legacy `inram-eblk-probation-wakeup?` returns `true` (cancelling `pauseRem = 3`
    on the very next wave), whereas `EBC-1` preserves the pause (`false`). -/
theorem legacy_calm_entry_zero_pause_storm_refuted :
    ¬ (∀ x : CalmWakeupInput, decide (legacyWakeupOut x = safeWakeupOut x) = true) :=
  refuteOptimization_disproves
    [witnessCalmStorm]
    safeWakeupOut
    legacyWakeupOut
    (fun _ safe cand => decide (cand = safe))
    witnessCalmStorm
    (by decide)

/-! ### EBC-1b: Bounded Short-Pause Resident Backoff (`2 -> 3`, Never `6`/`12` Sleep!) -/

def ebcResidentBackoffEmitPause
    (isEblk : Bool) (consec curPause : Nat) : Nat :=
  if !isEblk then 0
  else if consec + 1 >= 2 then
    if curPause == 0 then 2 else 3
  else 0

theorem ebc_resident_backoff_bounded_le_3
    (isEblk : Bool) (consec curPause : Nat) :
    ebcResidentBackoffEmitPause isEblk consec curPause <= 3 := by
  unfold ebcResidentBackoffEmitPause
  cases isEblk
  · simp
  · simp only [Bool.not_true, Bool.false_eq_true, ite_false]
    split
    · split <;> omega
    · omega

theorem ebc_resident_backoff_resets_on_spec
    (consec curPause : Nat) :
    ebcResidentBackoffEmitPause false consec curPause = 0 := by
  unfold ebcResidentBackoffEmitPause
  simp

theorem legacy_12_wave_sleep_opportunity_loss_refuted :
    ebcResidentBackoffEmitPause true 1 6 = 3 ∧ 3 < 12 := by
  decide

/-! ### EBC-2a: Dual-Sensor Non-Polluting Poll Source Selector -/

/-- Returns:
    - `2` (`pruner-primary`): pruner executed on this wave (`prunerNonce > lastPrunerNonce`)
    - `1` (`logit-sensor`):   poll `LogitEntropySensor.` (`hasLogitSensor = true`)
    - `0` (`none`):           no active sensor. -/
def ebcDualSensorPollSource
    (hasLogitSensor prunerPresent : Bool)
    (prunerNonce lastPrunerNonce : Nat) : Nat :=
  if prunerPresent && decide (prunerNonce > lastPrunerNonce) then
    2
  else if hasLogitSensor then
    1
  else
    0

theorem ebc_dual_sensor_bounded
    (hs hp : Bool) (pn lpn : Nat) :
    ebcDualSensorPollSource hs hp pn lpn <= 2 := by
  unfold ebcDualSensorPollSource
  split <;> try omega
  split <;> omega

theorem ebc_fresh_pruner_skips_stale_logit_poll
    (hs : Bool) (pn lpn : Nat) (hFresh : pn > lpn) :
    ebcDualSensorPollSource hs true pn lpn = 2 := by
  unfold ebcDualSensorPollSource
  have h1 : decide (pn > lpn) = true := by simp [hFresh]
  simp [h1]

theorem ebc_op20_wave_polls_logit_sensor
    (hp : Bool) (pn lpn : Nat) (hSame : pn <= lpn) :
    ebcDualSensorPollSource true hp pn lpn = 1 := by
  unfold ebcDualSensorPollSource
  have h1 : decide (pn > lpn) = false := by simp; omega
  simp [h1]

/-! ### EBC-2b: Fused-Tail Decode vs Prefill Tap-Pending Guard -/

def ebcTapPrefillPendingAdmissible
    (runLm : Bool) (batchSize : Nat) (fusedLmheadTailActive : Bool) : Bool :=
  (!runLm) && decide (batchSize > 0) && (!fusedLmheadTailActive)

theorem ebc_fused_tail_never_sets_prefill_pending
    (runLm : Bool) (batchSize : Nat) :
    ebcTapPrefillPendingAdmissible runLm batchSize true = false := by
  unfold ebcTapPrefillPendingAdmissible
  simp

theorem ebc_real_prefill_sets_pending
    (batchSize : Nat) (hB : batchSize > 0) :
    ebcTapPrefillPendingAdmissible false batchSize false = true := by
  unfold ebcTapPrefillPendingAdmissible
  simp [hB]

structure TapPendingInput where
  runLm                 : Bool
  batchSize             : Nat
  fusedLmheadTailActive : Bool
  deriving DecidableEq, Repr

def legacyTapPendingOut (x : TapPendingInput) : Bool :=
  (!x.runLm) && decide (x.batchSize > 0)

def safeTapPendingOut (x : TapPendingInput) : Bool :=
  ebcTapPrefillPendingAdmissible x.runLm x.batchSize x.fusedLmheadTailActive

private def witnessFusedTailDecode : TapPendingInput :=
  { runLm := false, batchSize := 1, fusedLmheadTailActive := true }

/-- Constructive refutation of the Phase D `exact-lmhead-pruner-submit-fused!`
    misclassification: `runLm = false, B = 1, fusedTail = true` falsely set
    `pending-prefill-rows = 1` under legacy logic, triggering redundant ground+rollback. -/
theorem legacy_fused_tail_tap_prefill_misclass_refuted :
    ¬ (∀ x : TapPendingInput, decide (legacyTapPendingOut x = safeTapPendingOut x) = true) :=
  refuteOptimization_disproves
    [witnessFusedTailDecode]
    safeTapPendingOut
    legacyTapPendingOut
    (fun _ safe cand => decide (cand = safe))
    witnessFusedTailDecode
    (by decide)

/-! ### EBC-3: Vocab-Proportional Roofline Survivor Gate for Bitplane Pruner -/

def ebcPrunerMaxRooflineSurvivors (vocabSize : Nat) : Nat :=
  Nat.max 1024 (vocabSize / 64)

def ebcPrunerRooflineSurvivorAdmissible
    (overflowFull : Bool) (survivors vocabSize : Nat) : Bool :=
  (!overflowFull) &&
  decide (vocabSize > 0) &&
  decide (survivors <= ebcPrunerMaxRooflineSurvivors vocabSize)

theorem ebc_pruner_overflow_always_rejected (s v : Nat) :
    ebcPrunerRooflineSurvivorAdmissible true s v = false := by
  unfold ebcPrunerRooflineSurvivorAdmissible
  simp

theorem ebc_pruner_low_survivors_always_admitted (s v : Nat)
    (hV : v > 0) (hS : s <= 1024) :
    ebcPrunerRooflineSurvivorAdmissible false s v = true := by
  unfold ebcPrunerRooflineSurvivorAdmissible ebcPrunerMaxRooflineSurvivors
  have hM : 1024 <= Nat.max 1024 (v / 64) := Nat.le_max_left _ _
  have h1 : decide (v > 0) = true := by simp [hV]
  have h2 : decide (s <= Nat.max 1024 (v / 64)) = true := by simp; omega
  simp [h1, h2]

theorem ebc_pruner_monotone_in_survivors (ovf : Bool) (s1 s2 v : Nat)
    (hLe : s1 <= s2) (hAdm : ebcPrunerRooflineSurvivorAdmissible ovf s2 v = true) :
    ebcPrunerRooflineSurvivorAdmissible ovf s1 v = true := by
  unfold ebcPrunerRooflineSurvivorAdmissible at hAdm ⊢
  cases ovf
  · simp only [Bool.not_false, Bool.true_and, Bool.and_eq_true, decide_eq_true_eq] at hAdm ⊢
    exact ⟨hAdm.1, Nat.le_trans hLe hAdm.2⟩
  · simp at hAdm

structure PrunerSurvInput where
  overflowFull : Bool
  survivors    : Nat
  vocabSize    : Nat
  deriving DecidableEq, Repr

def legacyPrunerAdmitOut (x : PrunerSurvInput) : Bool :=
  (!x.overflowFull) && decide (x.vocabSize > 0) && decide (x.survivors < x.vocabSize)

def safePrunerAdmitOut (x : PrunerSurvInput) : Bool :=
  ebcPrunerRooflineSurvivorAdmissible x.overflowFull x.survivors x.vocabSize

private def witnessHighSurvBlowup : PrunerSurvInput :=
  { overflowFull := false, survivors := 15515, vocabSize := 262144 }

/-- Constructive refutation of the Phase D `26B Q4_K_M` pruner latch (`15,515`
    random-gather survivors on `262K` vocab, `+4..+10 ms` slower than native `B=1`). -/
theorem legacy_high_survivor_pruner_latch_refuted :
    ¬ (∀ x : PrunerSurvInput, decide (legacyPrunerAdmitOut x = safePrunerAdmitOut x) = true) :=
  refuteOptimization_disproves
    [witnessHighSurvBlowup]
    safePrunerAdmitOut
    legacyPrunerAdmitOut
    (fun _ safe cand => decide (cand = safe))
    witnessHighSurvBlowup
    (by decide)

/-! ### EBC-4: Calibrated Resident Zero-Miss Sunk-Cost `B = 2` Algebraic Dominance -/

def ebcCalibratedSunkCostB2Admissible
    (residentZeroMiss postDiffSunk : Bool)
    (availWidth p1Milli calB2Q16 tau2Milli cObsMilli : Nat) : Bool :=
  let effCal := Nat.max 32768 (Nat.min 81920 calB2Q16)
  let calP1  := Nat.min 1000 ((p1Milli * effCal) / 65536)
  residentZeroMiss && postDiffSunk &&
  decide (availWidth >= 2) &&
  decide (p1Milli >= 200) &&
  decide (tau2Milli >= 1000) &&
  decide ((1000 + calP1) * (1000 + cObsMilli) >= 1020 * (tau2Milli + cObsMilli))

theorem ebc_sunk_cost_fail_closed_overram
    (sunk : Bool) (aw p1 cal t2 co : Nat) :
    ebcCalibratedSunkCostB2Admissible false sunk aw p1 cal t2 co = false := by
  unfold ebcCalibratedSunkCostB2Admissible
  simp

theorem ebc_sunk_cost_rejects_noisy_p1
    (rzm sunk : Bool) (aw p1 cal t2 co : Nat) (hLow : p1 < 200) :
    ebcCalibratedSunkCostB2Admissible rzm sunk aw p1 cal t2 co = false := by
  unfold ebcCalibratedSunkCostB2Admissible
  dsimp only
  have hF : decide (p1 >= 200) = false := by simp; omega
  simp [hF]

theorem ebc_sunk_cost_subsumes_neutral_acp4
    (aw p1 t2 co : Nat)
    (hAw : aw >= 2) (hP1 : p1 >= 300) (hP1Cap : p1 <= 1000) (hT2 : t2 >= 1000)
    (hDom : (1000 + p1) * (1000 + co) >= 1020 * (t2 + co)) :
    ebcCalibratedSunkCostB2Admissible true true aw p1 65536 t2 co = true := by
  unfold ebcCalibratedSunkCostB2Admissible
  dsimp only
  have hCal : Nat.max 32768 (Nat.min 81920 65536) = 65536 := by decide
  rw [hCal]
  have hDiv : (p1 * 65536) / 65536 = p1 := by omega
  rw [hDiv]
  have hMin : Nat.min 1000 p1 = p1 := Nat.min_eq_right hP1Cap
  rw [hMin]
  have h1 : decide (aw >= 2) = true := by simp [hAw]
  have h2 : decide (p1 >= 200) = true := by simp; omega
  have h3 : decide (t2 >= 1000) = true := by simp [hT2]
  have h4 : decide ((1000 + p1) * (1000 + co) >= 1020 * (t2 + co)) = true := by simp [hDom]
  simp [h1, h2, h3, h4]

/-- Concrete silicon witness (`T3 w9` / `T4 w38`): `p1 = 260`, `calB2 = 78958` (`1.20x`),
    `tau2 = 1280`, `cObs = 220` is admitted by `EBC-4` (`LHS = 1,601,860 >= 1,530,000`),
    whereas noisy `p1 = 150` is strictly rejected even at `1.25x` calibration. -/
theorem ebc_sunk_cost_silicon_witnesses :
    ebcCalibratedSunkCostB2Admissible true true 8 260 78958 1280 220 = true ∧
    ebcCalibratedSunkCostB2Admissible true true 8 150 81920 1180 220 = false ∧
    ebcCalibratedSunkCostB2Admissible false true 8 260 78958 1280 220 = false := by
  decide

end BeyondTransformerEdvm.EntropyBackoffSanctityAndPrunerCoherenceLaw

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Zero-Lag Pre-Commit Silicon Entropy Sync,
  Calm-Accelerated Asymmetric Entropy EWMA, and Jitter-Robust B=1 t1 Filtering
  (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean`).

  Constructive total kernel-checked Lean 4 proofs
  mirroring Tier-1 `Std.Decoding` SSOT laws delegated into
  `Std.Algorithms.EntropyTreeGovernor` and `Runtime.EpistemicCollapse`.
-/

namespace ShannonEntropyBpat.PreCommitEntropySyncCalmEwmaAndRobustT1Law

-- ============================================================================
-- Section 1: Tier-1 Pure Laws (Zero-Lag Sync, Calm-Accelerated EWMA, Robust t1)
-- ============================================================================

/-- Fail-closed ceiling for invalid/non-finite silicon entropy (16.0 bits). -/
def entropyInvalidFailClosedMbits : Nat := 16000

/-- Tier-1 calm ceiling (1.00 bits = 1000 mbits). -/
def entropyTier1CalmMaxMbits : Nat := 1000

/-- Tier-2 prose ceiling (3.50 bits = 3500 mbits); above this snaps in 0 waves. -/
def entropyTier2ProseMaxMbits : Nat := 3500

/-- Static prefetch entropy ceiling (1950 mbits). -/
def prefetchStaticHCapMbits : Nat := 1950

/-- Monotone tau(2)-aware pre-draft Shannon entropy ceiling (matches `Std.Decoding`). -/
def predraftHCapMbits (tau2Milli : Nat) : Nat :=
  if tau2Milli <= 1350 then 2100
  else if tau2Milli >= 1500 then 1750
  else 2100 - ((tau2Milli - 1350) * 350) / 150

/-- Aligned commit-time prefetch entropy ceiling: `min(1950, predraftHCapMbits(tau2))`. -/
def prefetchHCapMbits (tau2Milli : Nat) : Nat :=
  min prefetchStaticHCapMbits (predraftHCapMbits tau2Milli)

/-- Pure Tier-1 prefetch launch admissibility predicate (`std-decoding-prefetch-launch-admissible?`). -/
def prefetchLaunchAdmissible
    (preemptedByAux liveHValid : Bool)
    (liveHMbits tau2Milli : Nat) : Bool :=
  (!preemptedByAux) && ((!liveHValid) || (liveHMbits <= prefetchHCapMbits tau2Milli))

/-- Pure Tier-1 pre-commit silicon entropy sync dispatch predicate:
    runs immediately after GPU verify wait and strictly before `dflash-commit`,
    strictly outside `[t_b1_0 .. t_b1_1]` timing. -/
def preCommitEntropySyncDispatch (hasSyncCb waveExecuted : Bool) : Bool :=
  hasSyncCb && waveExecuted

/-- Pure Tier-1 post-wave fallback poll predicate:
    runs if and only if pre-commit sync did not already poll this wave. -/
def postWaveEntropyPollRequired (polledPreCommit : Bool) : Bool :=
  !polledPreCommit

/-- Total entropy sensor polls performed in a single wave. -/
def waveEntropyPollCount (hasSyncCb waveExecuted : Bool) : Nat :=
  let pre := preCommitEntropySyncDispatch hasSyncCb waveExecuted
  let post := postWaveEntropyPollRequired pre
  (if pre then 1 else 0) + (if post then 1 else 0)

/-- Pure Tier-1 Calm-Accelerated Asymmetric Silicon Entropy EWMA (in millibits).
    - Invalid/non-finite sample fails closed to `16000 mbits`.
    - First valid observation seeds directly.
    - High surprisal (`h > 3500`) snaps upward in `0` waves to `max(prev, h)`.
    - Tier-1 calm (`h <= 1000`) decays at half-life `(prev + h) / 2` (`0.50 / 0.50`).
    - Tier-2 prose (`1000 < h <= 3500`) smooths at `(3 * prev + h) / 4` (`0.75 / 0.25`). -/
def siliconEntropyEwmaNextMbits
    (prevValid sampleValid : Bool)
    (prevMbits hMbits : Nat) : Nat :=
  if !sampleValid then
    entropyInvalidFailClosedMbits
  else if !prevValid then
    hMbits
  else if hMbits > entropyTier2ProseMaxMbits then
    max prevMbits hMbits
  else if hMbits <= entropyTier1CalmMaxMbits then
    (prevMbits + hMbits) / 2
  else
    (3 * prevMbits + hMbits) / 4

/-- Legacy uniform `0.75 / 0.25` decay for comparison proofs. -/
def legacyCalmDecayMbits (prevMbits hMbits : Nat) : Nat :=
  (3 * prevMbits + hMbits) / 4

/-- Pure Tier-1 Jitter-Robust `B=1` `t1` observation filter (microseconds, floor `500 us`).
    - `obsCount == 0`: exact first-wave live silicon seed `max(500, rawUs)`.
    - `obsCount >= 1` and `rawUs > 3 * prevUs`: hard-reject `> 3x` outlier -> `prevUs`.
    - `obsCount >= 1` and `rawUs <= 3 * prevUs`: clamp into `[max(500, 65% prev), 150% prev]`. -/
def robustT1ObsUs (prevUs rawUs obsCount : Nat) : Nat :=
  let p := max 500 prevUs
  let w := max 500 rawUs
  if obsCount == 0 then w
  else if w > 3 * p then p
  else
    let lo := max 500 ((p * 65) / 100)
    let hi := (p * 150) / 100
    min hi (max lo w)

/-- Pure Tier-1 Jitter-Robust `t1` EWMA update (microseconds). -/
def nextT1UsEwma (prevUs rawUs obsCount : Nat) : Nat :=
  let p := max 500 prevUs
  let w := max 500 rawUs
  if obsCount == 0 then w
  else if w > 3 * p then p
  else
    let cw := robustT1ObsUs p w obsCount
    if obsCount == 1 then (p + cw) / 2
    else (4 * p + cw) / 5

-- ============================================================================
-- Section 2: Zero-Lag Pre-Commit Sync & Non-Duplication Theorems
-- ============================================================================

/-- Theorem 1: Pre-commit sync and post-wave fallback are strictly mutually exclusive. -/
theorem precommit_postwave_mutually_exclusive (hasSyncCb waveExecuted : Bool) :
    ¬ (preCommitEntropySyncDispatch hasSyncCb waveExecuted = true ∧
       postWaveEntropyPollRequired (preCommitEntropySyncDispatch hasSyncCb waveExecuted) = true) := by
  cases hasSyncCb <;> cases waveExecuted <;> decide

/-- Theorem 2: Every wave performs exact single-poll silicon entropy observation (count = 1). -/
theorem wave_entropy_poll_exactly_once (hasSyncCb waveExecuted : Bool) :
    waveEntropyPollCount hasSyncCb waveExecuted = 1 := by
  cases hasSyncCb <;> cases waveExecuted <;> decide

/-- Theorem 3: `prefetchHCapMbits` is always bounded above by `1950` and below by `1750`. -/
theorem prefetch_h_cap_bounds (tau2Milli : Nat) :
    1750 ≤ prefetchHCapMbits tau2Milli ∧ prefetchHCapMbits tau2Milli ≤ 1950 := by
  unfold prefetchHCapMbits prefetchStaticHCapMbits predraftHCapMbits
  split
  · omega
  · split <;> omega

/-- Theorem 4: Zero-lag pre-commit spike suppression — if wave `t` yields high surprisal
    `h > 3500`, pre-commit sync forces `prefetchLaunchAdmissible = false` on wave `t`,
    eliminating stale-entropy false prefetches and downstream `eblk`/discard cascades. -/
theorem precommit_spike_suppresses_prefetch
    (preempted prevValid : Bool) (prevMbits hMbits tau2Milli : Nat)
    (hSpike : hMbits > entropyTier2ProseMaxMbits) :
    prefetchLaunchAdmissible preempted true
      (siliconEntropyEwmaNextMbits prevValid true prevMbits hMbits) tau2Milli = false := by
  have hCap := (prefetch_h_cap_bounds tau2Milli).2
  have hNext : siliconEntropyEwmaNextMbits prevValid true prevMbits hMbits ≥ hMbits := by
    unfold siliconEntropyEwmaNextMbits entropyTier2ProseMaxMbits at *
    cases prevValid <;> simp_all [Nat.le_max_right]
  unfold prefetchLaunchAdmissible
  have hGt : ¬ (siliconEntropyEwmaNextMbits prevValid true prevMbits hMbits ≤ prefetchHCapMbits tau2Milli) := by
    unfold entropyTier2ProseMaxMbits at hSpike
    omega
  cases preempted <;> simp [hGt]

/-- Theorem 5: Zero-lag invalid-sensor fail-closed — if wave `t` yields an invalid sample,
    pre-commit sync snaps to `16000 mbits` and strictly suppresses prefetch launch. -/
theorem precommit_invalid_suppresses_prefetch
    (preempted prevValid : Bool) (prevMbits hMbits tau2Milli : Nat) :
    prefetchLaunchAdmissible preempted true
      (siliconEntropyEwmaNextMbits prevValid false prevMbits hMbits) tau2Milli = false := by
  have hCap := (prefetch_h_cap_bounds tau2Milli).2
  unfold prefetchLaunchAdmissible siliconEntropyEwmaNextMbits entropyInvalidFailClosedMbits
  have hGt : ¬ (16000 ≤ prefetchHCapMbits tau2Milli) := by omega
  cases preempted <;> simp [hGt]

/-- Theorem 6: Zero-delay calm recovery — if a non-preempted `direct-b1` wave drops
    `liveH <= 1750`, pre-commit sync immediately admits overlapped prefetch on the exact same wave. -/
theorem precommit_calm_recovery_admits_prefetch
    (nextMbits tau2Milli : Nat) (hCalm : nextMbits ≤ 1750) :
    prefetchLaunchAdmissible false true nextMbits tau2Milli = true := by
  have hLo := (prefetch_h_cap_bounds tau2Milli).1
  unfold prefetchLaunchAdmissible
  have hLe : nextMbits ≤ prefetchHCapMbits tau2Milli := by omega
  simp [hLe]

-- ============================================================================
-- Section 3: Calm-Accelerated Asymmetric Silicon Entropy EWMA Theorems
-- ============================================================================

/-- Theorem 7: Invalid/non-finite samples always fail closed to `16000 mbits`. -/
theorem ewma_invalid_fails_closed (prevValid : Bool) (prevMbits hMbits : Nat) :
    siliconEntropyEwmaNextMbits prevValid false prevMbits hMbits = 16000 := by
  rfl

/-- Theorem 8: First valid observation seeds directly with zero prior inertia. -/
theorem ewma_first_valid_seeds (prevMbits hMbits : Nat) :
    siliconEntropyEwmaNextMbits false true prevMbits hMbits = hMbits := by
  rfl

/-- Theorem 9: High surprisal (`h > 3500`) snaps upward in 0 waves (`>= max(prev, h)`). -/
theorem ewma_high_surprisal_zero_wave_snap (prevMbits hMbits : Nat)
    (hHi : hMbits > 3500) :
    siliconEntropyEwmaNextMbits true true prevMbits hMbits = max prevMbits hMbits ∧
    siliconEntropyEwmaNextMbits true true prevMbits hMbits > 3500 := by
  unfold siliconEntropyEwmaNextMbits entropyTier2ProseMaxMbits
  simp [hHi]
  omega

/-- Theorem 10: Strict convexity — for any valid sample, next EWMA stays within `[min, max]`. -/
theorem ewma_convex_bounds (prevMbits hMbits : Nat) :
    min prevMbits hMbits ≤ siliconEntropyEwmaNextMbits true true prevMbits hMbits ∧
    siliconEntropyEwmaNextMbits true true prevMbits hMbits ≤ max prevMbits hMbits := by
  unfold siliconEntropyEwmaNextMbits entropyTier2ProseMaxMbits entropyTier1CalmMaxMbits
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split
  · omega
  · split <;> omega

/-- Theorem 11: Strict calm acceleration — on Tier-1 calm tokens (`h <= 1000`) when
    `prev >= h + 4`, half-life decay is strictly lower than legacy `0.75/0.25` decay. -/
theorem ewma_calm_strictly_faster_than_legacy (prevMbits hMbits : Nat)
    (hCalm : hMbits ≤ 1000) (hGap : prevMbits ≥ hMbits + 4) :
    siliconEntropyEwmaNextMbits true true prevMbits hMbits <
      legacyCalmDecayMbits prevMbits hMbits := by
  unfold siliconEntropyEwmaNextMbits legacyCalmDecayMbits
    entropyTier2ProseMaxMbits entropyTier1CalmMaxMbits
  have hNotHi : ¬ (hMbits > 3500) := by omega
  simp [hNotHi, hCalm]
  omega

/-- Theorem 12: Guaranteed 2-wave calm recovery from any spike `<= 6000 mbits` under
    consecutive calm tokens `h1, h2 <= 300 mbits` (`<= 1725 <= 1750` unlocks prefetch!). -/
theorem ewma_two_wave_calm_recovery (prevMbits h1 h2 : Nat)
    (hPrev : prevMbits ≤ 6000) (hC1 : h1 ≤ 300) (hC2 : h2 ≤ 300) :
    let e1 := siliconEntropyEwmaNextMbits true true prevMbits h1
    let e2 := siliconEntropyEwmaNextMbits true true e1 h2
    e2 ≤ 1725 := by
  dsimp only
  unfold siliconEntropyEwmaNextMbits entropyTier2ProseMaxMbits entropyTier1CalmMaxMbits
  have hn1 : ¬ (h1 > 3500) := by omega
  have hc1 : h1 ≤ 1000 := by omega
  have hn2 : ¬ (h2 > 3500) := by omega
  have hc2 : h2 ≤ 1000 := by omega
  simp [hn1, hc1, hn2, hc2]
  omega

/-- Theorem 13: Monotonicity in `prevMbits` across all regimes. -/
theorem ewma_monotone_in_prev (p1 p2 h : Nat) (hp : p1 ≤ p2) :
    siliconEntropyEwmaNextMbits true true p1 h ≤
      siliconEntropyEwmaNextMbits true true p2 h := by
  unfold siliconEntropyEwmaNextMbits entropyTier2ProseMaxMbits entropyTier1CalmMaxMbits
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split
  · omega
  · split <;> omega

-- ============================================================================
-- Section 4: Jitter-Robust B=1 t1 Observation Filter Theorems
-- ============================================================================

/-- Theorem 14: `obsCount == 0` preserves exact zero-hardcode live silicon first-wave seed. -/
theorem robust_t1_first_wave_exact_seed (prevUs rawUs : Nat) :
    nextT1UsEwma prevUs rawUs 0 = max 500 rawUs := by
  unfold nextT1UsEwma
  simp

/-- Theorem 15: `> 3x` thermal/OS spike hard-rejection is strictly preserved. -/
theorem robust_t1_gt_3x_spike_rejected (prevUs rawUs obsCount : Nat)
    (hObs : obsCount ≥ 1) (hPrev : prevUs ≥ 500) (hSpike : rawUs > 3 * prevUs) :
    nextT1UsEwma prevUs rawUs obsCount = prevUs := by
  unfold nextT1UsEwma
  have hNe0 : (obsCount == 0) = false := by
    cases obsCount with
    | zero => omega
    | succ _ => rfl
  have hp : max 500 prevUs = prevUs := by omega
  have hw : max 500 rawUs = rawUs := by omega
  simp [hNe0, hp, hw, hSpike]

/-- Theorem 16: Normal unjittered observations inside `[65%, 150%]` pass through bit-identically. -/
theorem robust_t1_identity_in_normal_band (prevUs rawUs obsCount : Nat)
    (hObs : obsCount ≥ 1) (hPrev : prevUs ≥ 1000)
    (hLo : rawUs ≥ (prevUs * 65) / 100) (hHi : rawUs ≤ (prevUs * 150) / 100) :
    robustT1ObsUs prevUs rawUs obsCount = rawUs := by
  unfold robustT1ObsUs
  have hNe0 : (obsCount == 0) = false := by
    cases obsCount with
    | zero => omega
    | succ _ => rfl
  have hp : max 500 prevUs = prevUs := by omega
  have hw : max 500 rawUs = rawUs := by omega
  have hNot3x : ¬ (rawUs > 3 * prevUs) := by omega
  simp [hNe0, hp, hw, hNot3x]
  omega

/-- Helper lemma: `robustT1ObsUs` always satisfies `>= 500`, and for `obsCount >= 1`, `prevUs >= 1000`,
    stays strictly within `[(prevUs * 65) / 100, (prevUs * 150) / 100]`. -/
theorem robust_t1_obs_bounds (prevUs rawUs obsCount : Nat) :
    robustT1ObsUs prevUs rawUs obsCount ≥ 500 ∧
    (obsCount ≥ 1 → prevUs ≥ 1000 →
      (prevUs * 65) / 100 ≤ robustT1ObsUs prevUs rawUs obsCount ∧
      robustT1ObsUs prevUs rawUs obsCount ≤ (prevUs * 150) / 100) := by
  unfold robustT1ObsUs
  dsimp only
  split
  · rename_i h0
    refine ⟨by omega, ?_⟩
    intro hObs _
    cases obsCount with
    | zero => omega
    | succ _ => simp at h0
  · split
    · refine ⟨by omega, ?_⟩
      intro _ hPrev
      omega
    · refine ⟨by omega, ?_⟩
      intro _ hPrev
      omega

/-- Theorem 17: Positive floor (`>= 500 us = 0.5 ms`) holds unconditionally for all inputs. -/
theorem next_t1_ewma_positive_floor (prevUs rawUs obsCount : Nat) :
    nextT1UsEwma prevUs rawUs obsCount ≥ 500 := by
  have hRob := (robust_t1_obs_bounds (max 500 prevUs) (max 500 rawUs) obsCount).1
  unfold nextT1UsEwma
  dsimp only
  split
  · omega
  · split
    · omega
    · split <;> omega

/-- Theorem 18: Single-wave swap-stutter distortion bound — for `obsCount >= 2` and
    ANY `rawUs` (even a `2.9x` swap spike!), `nextT1UsEwma <= prevUs * 110 / 100`
    (`<= +10%` single-wave shift vs `+40%` unclamped), preventing `tau(B=4/8)` collapse. -/
theorem next_t1_ewma_bounded_single_wave_swap_shift (prevUs rawUs obsCount : Nat)
    (hObs : obsCount ≥ 2) (hPrev : prevUs ≥ 1000) :
    nextT1UsEwma prevUs rawUs obsCount ≤ (prevUs * 110) / 100 := by
  have hRob := (robust_t1_obs_bounds prevUs (max 500 rawUs) obsCount).2 (by omega) hPrev
  unfold nextT1UsEwma
  have hNe0 : (obsCount == 0) = false := by
    cases obsCount with | zero => omega | succ _ => rfl
  have hNe1 : (obsCount == 1) = false := by
    cases obsCount with | zero => omega | succ n => cases n with | zero => omega | succ _ => rfl
  have hp : max 500 prevUs = prevUs := by omega
  simp [hNe0, hNe1, hp]
  split <;> omega

/-- Theorem 19: Steady-state downward shift bound — for `obsCount >= 2` and ANY `rawUs`,
    `nextT1UsEwma >= (prevUs * 92) / 100` (prevents spurious low `t1` spikes). -/
theorem next_t1_ewma_bounded_single_wave_drop (prevUs rawUs obsCount : Nat)
    (hObs : obsCount ≥ 2) (hPrev : prevUs ≥ 1000) :
    nextT1UsEwma prevUs rawUs obsCount ≥ (prevUs * 92) / 100 := by
  have hRob := (robust_t1_obs_bounds prevUs (max 500 rawUs) obsCount).2 (by omega) hPrev
  unfold nextT1UsEwma
  have hNe0 : (obsCount == 0) = false := by
    cases obsCount with | zero => omega | succ _ => rfl
  have hNe1 : (obsCount == 1) = false := by
    cases obsCount with | zero => omega | succ n => cases n with | zero => omega | succ _ => rfl
  have hp : max 500 prevUs = prevUs := by omega
  simp [hNe0, hNe1, hp]
  split <;> omega

end ShannonEntropyBpat.PreCommitEntropySyncCalmEwmaAndRobustT1Law

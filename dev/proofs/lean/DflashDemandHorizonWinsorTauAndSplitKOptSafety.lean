/-
  Formal Verification of Lever A4 (`SC-14..SC-17`):
    - SC-14: Demand-Driven `bd = 8` Cold-Start Active Horizon & Warmup-Preserving
             Adaptive Block-Size Escalation (`dflashInitialActiveBlockSize`,
             `dflashAdaptiveBlockSize`)
    - SC-15a: Silicon-Calibrated Double-Monotone `tau(lane, B)` Priors
              (Anti-`B=2`-Truncation & Anti-`B=16`-Overshoot while preserving `SQ-2c`)
    - SC-15b: Winsorized `tau(B)` Jitter-Spike Guard (`dflashRobustTauObsRatio`)
              bounding single-wave OS/bus glitch EWMA drift to <= +5% with zero normal bias
    - SC-17: Dyadic-Uniform Adaptive `S in {2, 4}` Split-K Selection for
             `lin-post-rmsnorm` (`q4gpuSplitKPostRmsNormSplits`) within 1 MiB SLC scratch

  Strictly `0 sorry`, `0 axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.LeverA4

/-- Normalize requested horizon into `{4, 8, 16}`. -/
def normBlk (b : Nat) : Nat :=
  if b >= 16 then 16 else if b >= 8 then 8 else 4

/-- SC-14: Demand-driven initial active diffusion block size (`min(8, normBlk eff)`).
    Keeps GPU buffers allocated at `max-block-size = eff` (`16`) and warm-primes both
    `8` and `16`, while booting/resetting active `block-size` cleanly to `8` so turns
    never burn 4 cold `76 ms` `B=16` waves before proving saturation. -/
def dflashInitialActiveBlockSize (effBlk : Nat) : Nat :=
  if effBlk >= 8 then 8 else 4

/-- SC-14: Warmup-preserving demand-driven adaptive diffusion block size. -/
def dflashAdaptiveBlockSize
    (cfgBlk curBlk maxNeedK obsWaves satStreak : Nat) : Nat :=
  let top := normBlk cfgBlk
  let cur := min top (normBlk curBlk)
  if top <= 8 then top
  else if obsWaves < 4 then cur
  else if cur <= 8 then (if satStreak >= 3 then 16 else 8)
  else if maxNeedK <= 6 then 8
  else 16

theorem sc14_initial_active_within_allocated_buf (eff : Nat) :
    4 <= dflashInitialActiveBlockSize eff ∧
    dflashInitialActiveBlockSize eff <= normBlk eff ∧
    dflashInitialActiveBlockSize eff <= 8 := by
  unfold dflashInitialActiveBlockSize normBlk
  by_cases h16 : eff >= 16
  · have h8 : eff >= 8 := by omega
    simp [h16, h8]
  · by_cases h8 : eff >= 8
    · simp [h16, h8]
    · simp [h16, h8]

theorem sc14_warmup_preserves_initial_8_and_existing_16
    (need obs : Nat) (hobs : obs < 4) :
    dflashAdaptiveBlockSize 16 8 need obs 0 = 8 ∧
    dflashAdaptiveBlockSize 16 16 need obs 0 = 16 := by
  unfold dflashAdaptiveBlockSize normBlk
  simp [hobs]

theorem sc14_demand_escalation_and_shrink
    (need obs : Nat) (hobs : obs >= 4) :
    dflashAdaptiveBlockSize 16 8 need obs 2 = 8 ∧
    dflashAdaptiveBlockSize 16 8 need obs 3 = 16 ∧
    (need <= 6 → dflashAdaptiveBlockSize 16 16 need obs 0 = 8) := by
  unfold dflashAdaptiveBlockSize normBlk
  have hn : ¬ obs < 4 := by omega
  refine ⟨?_, ?_, ?_⟩
  · simp [hn]
  · simp [hn]
  · intro hle
    simp [hn, hle]

/-- SC-15a: Silicon-calibrated In-RAM Coalesced `tau(lane, B)` priors in milli-units. -/
def dflashInitTauCoalMilli (lane widthBucket : Nat) : Nat :=
  if widthBucket <= 2 then
    if lane == 0 then 1400 else if lane == 1 then 1450 else 1500
  else if widthBucket <= 4 then
    if lane == 0 then 1550 else if lane == 1 then 1680 else 1850
  else if widthBucket <= 8 then
    if lane == 0 then 1680 else if lane == 1 then 1900 else 2200
  else
    if lane == 0 then 3400 else if lane == 1 then 3650 else 3950

theorem sc15a_tau_double_monotone_and_calibrated :
    (∀ lane, lane <= 2 →
      1000 <= dflashInitTauCoalMilli lane 2 ∧
      dflashInitTauCoalMilli lane 2 <= dflashInitTauCoalMilli lane 4 ∧
      dflashInitTauCoalMilli lane 4 <= dflashInitTauCoalMilli lane 8 ∧
      dflashInitTauCoalMilli lane 8 <= dflashInitTauCoalMilli lane 16) ∧
    (∀ w, w = 2 ∨ w = 4 ∨ w = 8 ∨ w = 16 →
      dflashInitTauCoalMilli 0 w <= dflashInitTauCoalMilli 1 w ∧
      dflashInitTauCoalMilli 1 w <= dflashInitTauCoalMilli 2 w) ∧
    dflashInitTauCoalMilli 0 8 <= 1700 ∧
    dflashInitTauCoalMilli 0 2 >= 1400 ∧
    dflashInitTauCoalMilli 0 16 >= 3400 := by
  refine ⟨?_, ?_, by decide, by decide, by decide⟩
  · intro lane hl
    match lane with
    | 0 => decide
    | 1 => decide
    | 2 => decide
    | n + 3 => omega
  · intro w hw
    rcases hw with rfl | rfl | rfl | rfl <;> decide

/-- SC-15b: Winsorized `tau(B)` jitter-spike guard in milli-units (`1000 = 1.0`).
    Clamps into `[850, 6000]`; whenever `prev >= 1000` and `raw > 1850 * prev / 1000`,
    caps the single-wave observation at `min 6000 (max 1500 (1250 * prev / 1000))`. -/
def dflashRobustTauObsMilli (prev raw : Nat) : Nat :=
  let clamped := max 850 (min 6000 raw)
  if prev >= 1000 ∧ clamped > (prev * 1850) / 1000 then
    min 6000 (max 1500 ((prev * 1250) / 1000))
  else
    clamped

theorem sc15b_robust_tau_bounded (prev raw : Nat) :
    850 <= dflashRobustTauObsMilli prev raw ∧
    dflashRobustTauObsMilli prev raw <= 6000 := by
  unfold dflashRobustTauObsMilli
  by_cases h : prev >= 1000 ∧ max 850 (min 6000 raw) > prev * 1850 / 1000
  · simp only [h, and_self, ↓reduceIte]
    omega
  · simp only [h, ↓reduceIte]
    omega

theorem sc15b_normal_obs_unbiased (prev raw : Nat)
    (hlo : 850 <= raw) (hhi : raw <= 6000)
    (hnospike : raw <= prev * 1850 / 1000) :
    dflashRobustTauObsMilli prev raw = raw := by
  unfold dflashRobustTauObsMilli
  have hcl : max 850 (min 6000 raw) = raw := by omega
  rw [hcl]
  have hnot : ¬ (prev >= 1000 ∧ raw > prev * 1850 / 1000) := by omega
  simp only [hnot, ↓reduceIte]

/-- Single-wave EWMA `(4 * prev + obs) / 5` drift under an arbitrary OS/bus jitter spike
    is bounded by `+5%` (`prev / 20`) for all `prev >= 1200` (e.g. `tau4 = 1.64` shifts
    by at most `+0.08` on a `106 ms` spike instead of exploding to `2.49`). -/
theorem sc15b_spike_ewma_drift_bounded (prev raw : Nat)
    (hp : prev >= 1200) (hsp : max 850 (min 6000 raw) > prev * 1850 / 1000) :
    (4 * prev + dflashRobustTauObsMilli prev raw) / 5 <= prev + prev / 20 := by
  unfold dflashRobustTauObsMilli
  have hcond : prev >= 1000 ∧ max 850 (min 6000 raw) > prev * 1850 / 1000 := ⟨by omega, hsp⟩
  simp only [hcond, and_self, ↓reduceIte]
  omega

/-- Dyadic hardware batch class (`B in {3,4} -> 4`, `{5..8} -> 8`, `{9..16} -> 16`). -/
def dyadicClass (B : Nat) : Nat :=
  if B <= 1 then 1
  else if B <= 2 then 2
  else if B <= 4 then 4
  else if B <= 8 then 8
  else 16

/-- Admissibility predicate for Split-K `lin-post-rmsnorm` (`N, K, B`). -/
def splitKPostRmsNormAdm (N K B : Nat) : Bool :=
  decide (3 <= B) && decide (B <= 16) &&
  decide (0 < N) && decide (N <= 4096) && decide (N % 4 = 0) &&
  decide (2048 <= K) && decide (K % 64 = 0) && decide ((N + 63) / 64 <= 48)

/-- SC-17: Dyadic-uniform adaptive `S in {2, 4}` Split-K selection for `lin-post-rmsnorm`. -/
def q4gpuSplitKPostRmsNormSplits (N K B : Nat) : Nat :=
  if splitKPostRmsNormAdm N K B then
    let nk64 := K / 64
    if B <= 4 then
      if nk64 >= 64 then 2 else 4
    else
      if nk64 < 48 then 2 else 4
  else
    0

theorem sc17_splitk_splits_dyadic_uniform (N K B1 B2 : Nat)
    (h1 : 3 <= B1) (h2 : B1 <= 16) (h3 : 3 <= B2) (h4 : B2 <= 16)
    (hdc : dyadicClass B1 = dyadicClass B2) :
    q4gpuSplitKPostRmsNormSplits N K B1 = q4gpuSplitKPostRmsNormSplits N K B2 := by
  unfold dyadicClass at hdc
  have hn1a : ¬ B1 <= 1 := by omega
  have hn1b : ¬ B1 <= 2 := by omega
  have hn2a : ¬ B2 <= 1 := by omega
  have hn2b : ¬ B2 <= 2 := by omega
  simp only [hn1a, hn1b, hn2a, hn2b, ↓reduceIte] at hdc
  have hadmEq : splitKPostRmsNormAdm N K B1 = splitKPostRmsNormAdm N K B2 := by
    unfold splitKPostRmsNormAdm
    simp [h1, h2, h3, h4]
  unfold q4gpuSplitKPostRmsNormSplits
  rw [hadmEq]
  by_cases ha : splitKPostRmsNormAdm N K B2 = true
  · simp only [ha, ↓reduceIte]
    by_cases hb1 : B1 <= 4
    · by_cases hb2 : B2 <= 4
      · simp only [hb1, hb2, ↓reduceIte]
      · simp only [hb1, hb2, ↓reduceIte] at hdc
        by_cases hb28 : B2 <= 8 <;> simp [hb28] at hdc
    · by_cases hb2 : B2 <= 4
      · simp only [hb1, hb2, ↓reduceIte] at hdc
        by_cases hb18 : B1 <= 8 <;> simp [hb18] at hdc
      · simp only [hb1, hb2, ↓reduceIte]
  · simp only [ha, Bool.false_eq_true, ↓reduceIte]

theorem sc17_splitk_scratch_within_1mib_and_min_8_ktiles (N K B : Nat) :
    let S := q4gpuSplitKPostRmsNormSplits N K B
    S > 0 →
      (S = 2 ∨ S = 4) ∧
      S * B * N * 4 <= 1048576 ∧
      S * 8 <= K / 64 := by
  intro S hS
  have ha : splitKPostRmsNormAdm N K B = true := by
    by_cases h : splitKPostRmsNormAdm N K B = true
    · exact h
    · unfold S q4gpuSplitKPostRmsNormSplits at hS
      simp only [h, Bool.false_eq_true, ↓reduceIte] at hS
      omega
  have haProps := ha
  unfold splitKPostRmsNormAdm at haProps
  simp only [Bool.and_eq_true, decide_eq_true_eq] at haProps
  rcases haProps with ⟨⟨⟨⟨⟨⟨⟨_, hB16⟩, _⟩, _⟩, _⟩, hK2048⟩, _⟩, hNtile⟩
  have hN3072 : N <= 3072 := by omega
  have hBN : B * N <= 16 * 3072 := Nat.mul_le_mul hB16 hN3072
  unfold S q4gpuSplitKPostRmsNormSplits
  simp only [ha, ↓reduceIte]
  by_cases hB4 : B <= 4
  · simp only [hB4, ↓reduceIte]
    by_cases h64 : K / 64 >= 64
    · simp only [h64, ↓reduceIte]
      refine ⟨Or.inl trivial, ?_, by omega⟩
      have hmul : 2 * B * N * 4 = 8 * (B * N) := by
        rw [Nat.mul_assoc 2 B N, Nat.mul_comm (2 * (B * N)) 4, ← Nat.mul_assoc]
      omega
    · simp only [h64, ↓reduceIte]
      refine ⟨Or.inr trivial, ?_, by omega⟩
      have hmul : 4 * B * N * 4 = 16 * (B * N) := by
        rw [Nat.mul_assoc 4 B N, Nat.mul_comm (4 * (B * N)) 4, ← Nat.mul_assoc]
      omega
  · simp only [hB4, ↓reduceIte]
    by_cases h48 : K / 64 < 48
    · simp only [h48, ↓reduceIte]
      refine ⟨Or.inl trivial, ?_, by omega⟩
      have hmul : 2 * B * N * 4 = 8 * (B * N) := by
        rw [Nat.mul_assoc 2 B N, Nat.mul_comm (2 * (B * N)) 4, ← Nat.mul_assoc]
      omega
    · simp only [h48, ↓reduceIte]
      refine ⟨Or.inr trivial, ?_, by omega⟩
      have hmul : 4 * B * N * 4 = 16 * (B * N) := by
        rw [Nat.mul_assoc 4 B N, Nat.mul_comm (4 * (B * N)) 4, ← Nat.mul_assoc]
      omega

end Kontinuum.LeverA4

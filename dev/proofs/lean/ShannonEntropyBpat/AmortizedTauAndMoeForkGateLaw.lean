/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of:
    1. Quantum-Amortized Pre-Draft & Prefetch Effective Tau Law
       (`effective-predraft-tau-milli` in `std/decoding/core-laws.ss`),
    2. Sparse-MoE Expert-Union-Aware Speculative Tree Fork Admission
       (`moe-aware-fork-prob-floor-milli` & `moe-aware-max-forks` in `std/decoding/core-laws.ss`),
    3. Pressure-Gated In-RAM Grouped-GEMM Silence-Warm Prime Batch Law
       (`silence-warm-grouped-gemm-prime-batch` in `runtime/residency/features/silence-warm/lifecycle.ss`).

  Zero proof holes, zero external dependencies (`Init` only).
-/

namespace AmortizedTauAndMoeForkGateLaw

/-! ### 1. Quantum-Amortized Effective Tau for Pre-Draft & Prefetch Entropy Caps -/

def tau2LoMilli : Nat := 1350
def tau2HiMilli : Nat := 1500
def hCalmMbits  : Nat := 2100
def hSteepMbits : Nat := 1750
def prefetchStaticCapMbits : Nat := 1950

def minWideBlockSize : Nat := 8
def wideAmortNumPct  : Nat := 55

/-- Pure antitone linear interpolation matching `predraft-h-cap-mbits`. -/
def predraftHCapMbits (tauEffMilli : Nat) : Nat :=
  if tauEffMilli ≤ tau2LoMilli then
    hCalmMbits
  else if tauEffMilli ≥ tau2HiMilli then
    hSteepMbits
  else
    let span := tau2HiMilli - tau2LoMilli
    let drop := ((tauEffMilli - tau2LoMilli) * (hCalmMbits - hSteepMbits)) / span
    hCalmMbits - drop

/-- Pure prefetch entropy cap matching `prefetch-h-cap-mbits`. -/
def prefetchHCapMbits (tauEffMilli : Nat) : Nat :=
  Nat.min prefetchStaticCapMbits (predraftHCapMbits tauEffMilli)

/-- Quantum-amortized effective tau for pre-draft and prefetch gating.
    When `blockSize >= 8` and `tau8Milli > 0`, amortizes the narrow `B = 2`
    tile-quantum cliff via `min(tau2Milli, (tau8Milli * 55) / 100)`.
    Strictly preserves `tau2Milli` for narrow blocks (`blockSize < 8`) and
    strictly fails closed to the steep regime whenever `tau8Milli >= 2728`. -/
def effectivePredraftTauMilli (tau2Milli tau8Milli blockSize : Nat) : Nat :=
  if blockSize ≥ minWideBlockSize ∧ tau8Milli > 0 then
    Nat.min tau2Milli ((tau8Milli * wideAmortNumPct) / 100)
  else
    tau2Milli

theorem effective_tau_narrow_preserves_tau2 (t2 t8 B : Nat) (hB : B < 8) :
    effectivePredraftTauMilli t2 t8 B = t2 := by
  unfold effectivePredraftTauMilli minWideBlockSize
  have h : ¬(B ≥ 8 ∧ t8 > 0) := by omega
  simp [h]

theorem effective_tau_le_tau2 (t2 t8 B : Nat) :
    effectivePredraftTauMilli t2 t8 B ≤ t2 := by
  unfold effectivePredraftTauMilli
  split
  · exact Nat.min_le_left _ _
  · exact Nat.le_refl _

theorem effective_tau_monotone (t2a t2b t8a t8b B : Nat)
    (h2 : t2a ≤ t2b) (h8 : t8a ≤ t8b) (h8pos : t8a > 0) :
    effectivePredraftTauMilli t2a t8a B ≤ effectivePredraftTauMilli t2b t8b B := by
  unfold effectivePredraftTauMilli minWideBlockSize wideAmortNumPct
  have h8bpos : t8b > 0 := by omega
  by_cases hB : B ≥ 8
  · simp [hB, h8pos, h8bpos, Nat.min_def]
    split <;> split <;> omega
  · simp [hB, h2]

theorem predraft_h_cap_antitone (a b : Nat) (hle : a ≤ b) :
    predraftHCapMbits b ≤ predraftHCapMbits a := by
  unfold predraftHCapMbits tau2LoMilli tau2HiMilli hCalmMbits hSteepMbits
  by_cases ha1 : a ≤ 1350 <;> by_cases hb1 : b ≤ 1350 <;>
    by_cases ha2 : a ≥ 1500 <;> by_cases hb2 : b ≥ 1500 <;>
    simp [ha1, hb1, ha2, hb2] <;> omega

theorem prefetch_le_predraft_coherence (t2 t8 B : Nat) :
    prefetchHCapMbits (effectivePredraftTauMilli t2 t8 B) ≤
      predraftHCapMbits (effectivePredraftTauMilli t2 t8 B) ∧
    prefetchHCapMbits (effectivePredraftTauMilli t2 t8 B) ≤ prefetchStaticCapMbits := by
  unfold prefetchHCapMbits
  exact ⟨Nat.min_le_right _ _, Nat.min_le_left _ _⟩

theorem effective_tau_steep_wide_fails_closed (t2 t8 B : Nat)
    (h2 : t2 ≥ 1500) (h8 : t8 ≥ 2728) :
    predraftHCapMbits (effectivePredraftTauMilli t2 t8 B) = hSteepMbits := by
  have heff : effectivePredraftTauMilli t2 t8 B ≥ 1500 := by
    unfold effectivePredraftTauMilli minWideBlockSize wideAmortNumPct
    by_cases hcond : B ≥ 8 ∧ t8 > 0
    · simp [hcond, Nat.min_def]
      split <;> omega
    · simp [hcond]
      omega
  unfold predraftHCapMbits tau2LoMilli tau2HiMilli hSteepMbits
  have hnotlo : ¬(effectivePredraftTauMilli t2 t8 B ≤ 1350) := by omega
  simp [hnotlo, heff]

theorem effective_tau_inram_wide_unlocks_calm :
    effectivePredraftTauMilli 1866 2270 8 = 1248 ∧
    predraftHCapMbits (effectivePredraftTauMilli 1866 2270 8) = 2100 ∧
    prefetchHCapMbits (effectivePredraftTauMilli 1866 2270 8) = 1950 := by
  native_decide

/-! ### 2. Sparse-MoE Expert-Union-Aware Speculative Tree Fork Admission -/

def denseForkFloorMilli (p0Milli : Nat) (allowBranch : Bool) : Nat :=
  if !allowBranch then 1010
  else if p0Milli ≥ 920 then 160
  else if p0Milli ≥ 700 then 120
  else 100

def denseMaxForks (p0Milli : Nat) (allowBranch : Bool) : Nat :=
  if !allowBranch then 0
  else if p0Milli ≥ 920 then 1
  else if p0Milli ≥ 700 then 2
  else 3

def moeAwareForkFloorMilli (p0Milli : Nat) (allowBranch isMoe : Bool) : Nat :=
  if !allowBranch then 1010
  else if !isMoe then denseForkFloorMilli p0Milli true
  else if p0Milli ≥ 920 then 320
  else if p0Milli ≥ 700 then 280
  else 260

def moeAwareMaxForks (p0Milli : Nat) (allowBranch isMoe : Bool) : Nat :=
  if !allowBranch then 0
  else if !isMoe then denseMaxForks p0Milli true
  else if p0Milli ≥ 920 then 0
  else 1

theorem moe_fork_disabled_exact (p0 : Nat) (isMoe : Bool) :
    moeAwareForkFloorMilli p0 false isMoe = 1010 ∧
    moeAwareMaxForks p0 false isMoe = 0 := by
  unfold moeAwareForkFloorMilli moeAwareMaxForks
  simp

theorem moe_fork_dense_identity (p0 : Nat) (allow : Bool) :
    moeAwareForkFloorMilli p0 allow false = denseForkFloorMilli p0 allow ∧
    moeAwareMaxForks p0 allow false = denseMaxForks p0 allow := by
  cases allow <;> simp [moeAwareForkFloorMilli, moeAwareMaxForks, denseForkFloorMilli, denseMaxForks]

theorem moe_fork_strictly_more_selective (p0 : Nat) (allow : Bool) :
    moeAwareForkFloorMilli p0 allow true ≥ moeAwareForkFloorMilli p0 allow false ∧
    moeAwareMaxForks p0 allow true ≤ moeAwareMaxForks p0 allow false := by
  cases allow
  · simp [moeAwareForkFloorMilli, moeAwareMaxForks]
  · unfold moeAwareForkFloorMilli moeAwareMaxForks denseForkFloorMilli denseMaxForks
    by_cases h920 : p0 ≥ 920 <;> by_cases h700 : p0 ≥ 700 <;>
      simp [h920, h700]

theorem moe_fork_monotone_in_p0 (p1 p2 : Nat) (hle : p1 ≤ p2) (allow isMoe : Bool) :
    moeAwareForkFloorMilli p1 allow isMoe ≤ moeAwareForkFloorMilli p2 allow isMoe ∧
    moeAwareMaxForks p2 allow isMoe ≤ moeAwareMaxForks p1 allow isMoe := by
  cases allow
  · simp [moeAwareForkFloorMilli, moeAwareMaxForks]
  · cases isMoe <;>
    unfold moeAwareForkFloorMilli moeAwareMaxForks denseForkFloorMilli denseMaxForks <;>
    by_cases h1a : p1 ≥ 920 <;> by_cases h1b : p1 ≥ 700 <;>
    by_cases h2a : p2 ≥ 920 <;> by_cases h2b : p2 ≥ 700 <;>
    simp [h1a, h1b, h2a, h2b] <;> omega

/-- Spine-capacity guarantee for `B = 8` on Sparse MoE: at most 1 fork node is
    admitted, preserving at least 7 primary linear spine slots. -/
theorem moe_fork_preserves_b8_spine_capacity (p0 : Nat) (allow : Bool) :
    moeAwareMaxForks p0 allow true ≤ 1 ∧
    8 - moeAwareMaxForks p0 allow true ≥ 7 := by
  cases allow
  · simp [moeAwareMaxForks]
  · unfold moeAwareMaxForks
    simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    split <;> omega

/-! ### 3. Pressure-Gated In-RAM Grouped-GEMM Silence-Warm Prime Batch -/

def ggPrimeTargetBatch : Nat := 20
def minCoalExclusiveBatch : Nat := 17

def effectiveInramPrimeBatch (planPb pressureLvl : Nat) (ooppPrewarmed : Bool) (capPb : Nat) : Nat :=
  let pb := Nat.max 1 planPb
  let cap := Nat.max 8 capPb
  if ooppPrewarmed || pressureLvl ≥ 1 then Nat.min pb cap else pb

def groupedGemmPrimeBatch (planPb pressureLvl : Nat) (ooppPrewarmed inramStrided : Bool) (ggCap : Nat) : Nat :=
  if inramStrided ∧ pressureLvl = 0 ∧ ggCap ≥ ggPrimeTargetBatch then
    ggPrimeTargetBatch
  else
    effectiveInramPrimeBatch planPb pressureLvl ooppPrewarmed 8

theorem gg_prime_nominal_inram_enters_grouped_gemm (planPb ggCap : Nat) (ooppPw : Bool)
    (hcap : ggCap ≥ 20) :
    groupedGemmPrimeBatch planPb 0 ooppPw true ggCap = 20 ∧
    groupedGemmPrimeBatch planPb 0 ooppPw true ggCap ≥ minCoalExclusiveBatch ∧
    groupedGemmPrimeBatch planPb 0 ooppPw true ggCap ≤ ggCap := by
  unfold groupedGemmPrimeBatch ggPrimeTargetBatch minCoalExclusiveBatch
  simp [hcap]

theorem gg_prime_pressure_fails_closed (planPb pressureLvl ggCap : Nat) (ooppPw inram : Bool)
    (hprs : pressureLvl ≥ 1) :
    groupedGemmPrimeBatch planPb pressureLvl ooppPw inram ggCap ≤ 8 := by
  unfold groupedGemmPrimeBatch effectiveInramPrimeBatch
  have hneq : ¬(inram = true ∧ pressureLvl = 0 ∧ ggCap ≥ ggPrimeTargetBatch) := by omega
  simp [hneq, hprs]
  exact Nat.min_le_right _ _

theorem gg_prime_overram_preserves_legacy (planPb pressureLvl ggCap : Nat) (ooppPw : Bool) :
    groupedGemmPrimeBatch planPb pressureLvl ooppPw false ggCap =
      effectiveInramPrimeBatch planPb pressureLvl ooppPw 8 := by
  unfold groupedGemmPrimeBatch
  simp

end AmortizedTauAndMoeForkGateLaw

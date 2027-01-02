/-
  Unbiased Bernoulli B=2 Calibration, Complete Bucket-4->8 Quantum Fill,
  Aux-Preemption-Aware Entropy-Aligned Prefetch Coherence, and Std.Decoding SSOT Law.

  Pure Lean 4 (fully mechanized, zero unproven assumptions, -DwarningAsError=true).

  Grounds:
    1. `std/decoding/objects.ss` (Tier-1 Pure Std.Decoding SSOT):
       - `std-decoding-unbiased-b2-cal-q16`
       - `std-decoding-adaptive-quantum-ratio-bps`
       - `std-decoding-quantum-fill-width`
       - `std-decoding-prefetch-h-cap-mbits`
       - `std-decoding-prefetch-launch-admissible?`
    2. `runtime/epistemic-collapse/dflash-tree-builder.ss`
    3. `runtime/epistemic-collapse/dflash-governance-policy.ss`
    4. `runtime/epistemic-collapse/dflash-block-drafter.ss`
    5. `runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver.ss`
-/

namespace Kontinuum.UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw

-- ============================================================================
-- Section 1: Unbiased Bernoulli r=1 (B=2) Calibration Law
-- ============================================================================

def calQ16Min : Nat := 65536         -- 1.00x
def calB2UnbiasedInit : Nat := 75366 -- 1.15x
def calB2UnbiasedMax : Nat := 95027  -- 1.45x
def calLegacyRcMax : Nat := 147456   -- 2.25x (legacy right-censored ratchet cap)
def calObsFloor : Nat := 55705       -- 0.85x

/-- Clamp `x` into `[lo, hi]`. -/
def clampNat (lo hi x : Nat) : Nat :=
  max lo (min hi x)

theorem clampNat_bounds (lo hi x : Nat) (h : lo ≤ hi) :
    lo ≤ clampNat lo hi x ∧ clampNat lo hi x ≤ hi := by
  unfold clampNat
  omega

/-- Unbiased Bernoulli `r = 1` (`B = 2`) Laplace-smoothed Q16 calibration update.
    Slot `r = 1` acceptance is an uncensored Bernoulli event `acc1 in {0, 1}`
    (`realAcc >= 2 ? 1 : 0`), NEVER right-censored; eliminates the legacy `+8192`
    ratchet that inflated `B = 2` to `2.25x` and starved `B = 8`. -/
def stdDecodingUnbiasedB2CalQ16 (prevQ16 realAcc p1Milli propWidth : Nat) : Nat :=
  let pq := clampNat calQ16Min calB2UnbiasedMax prevQ16
  if propWidth < 2 then
    pq
  else
    let acc1Milli := if realAcc >= 2 then 1000 else 0
    let p1Clamped := min 1000 p1Milli
    let num := (acc1Milli + 250) * 65536
    let den := p1Clamped + 250
    let obs := (num + den / 2) / den
    let oc  := clampNat calObsFloor calB2UnbiasedMax obs
    let nxt := (3 * pq + oc) / 4
    clampNat calQ16Min calB2UnbiasedMax nxt

/-- Theorem 1: Unbiased B=2 calibration is always bounded in `[1.00x, 1.45x]`. -/
theorem unbiased_b2_cal_bounds (prevQ16 realAcc p1Milli propWidth : Nat) :
    calQ16Min ≤ stdDecodingUnbiasedB2CalQ16 prevQ16 realAcc p1Milli propWidth ∧
    stdDecodingUnbiasedB2CalQ16 prevQ16 realAcc p1Milli propWidth ≤ calB2UnbiasedMax := by
  have hLe : calQ16Min ≤ calB2UnbiasedMax := by unfold calQ16Min calB2UnbiasedMax; omega
  unfold stdDecodingUnbiasedB2CalQ16
  split
  · exact clampNat_bounds calQ16Min calB2UnbiasedMax prevQ16 hLe
  · exact clampNat_bounds calQ16Min calB2UnbiasedMax _ hLe

/-- Theorem 2: Unbiased B=2 calibration stays strictly below the legacy `2.25x` ratchet ceiling. -/
theorem unbiased_b2_cal_strictly_below_legacy_ratchet (prevQ16 realAcc p1Milli propWidth : Nat) :
    stdDecodingUnbiasedB2CalQ16 prevQ16 realAcc p1Milli propWidth < calLegacyRcMax := by
  have h := (unbiased_b2_cal_bounds prevQ16 realAcc p1Milli propWidth).2
  unfold calB2UnbiasedMax calLegacyRcMax at *
  omega

/-- Theorem 3: Non-speculative waves (`propWidth < 2`) leave clamped B=2 calibration invariant. -/
theorem unbiased_b2_cal_invariant_on_b1 (prevQ16 realAcc p1Milli propWidth : Nat)
    (hB1 : propWidth < 2) :
    stdDecodingUnbiasedB2CalQ16 prevQ16 realAcc p1Milli propWidth =
    clampNat calQ16Min calB2UnbiasedMax prevQ16 := by
  unfold stdDecodingUnbiasedB2CalQ16
  simp [hB1]

/-- Theorem 4: Zero upward drift on an already-calibrated `p1 = 1.00` hit (`acc1 = 1`),
    directly refuting the legacy `+8192` right-censored ratchet. -/
theorem unbiased_b2_cal_zero_ratchet_when_calibrated (prevQ16 realAcc propWidth : Nat)
    (hPrevLo : calQ16Min ≤ prevQ16) (hPrevHi : prevQ16 ≤ calB2UnbiasedMax)
    (hAcc : realAcc ≥ 2) (hW : propWidth ≥ 2) :
    stdDecodingUnbiasedB2CalQ16 prevQ16 realAcc 1000 propWidth ≤ prevQ16 := by
  unfold stdDecodingUnbiasedB2CalQ16 clampNat calQ16Min calB2UnbiasedMax calObsFloor at *
  have hW' : ¬ propWidth < 2 := by omega
  simp only [hW', ↓reduceIte, hAcc]
  have hPq : max 65536 (min 95027 prevQ16) = prevQ16 := by omega
  have hMin : min 1000 1000 = 1000 := by omega
  rw [hMin]
  have hOc : max 55705 (min 95027
      (((1000 + 250) * 65536 + (1000 + 250) / 2) / (1000 + 250))) = 65536 := by
    omega
  rw [hPq, hOc]
  omega

/-- Theorem 5: Strict monotonic retreat toward `1.00x` on a first-slot miss (`realAcc <= 1`)
    whenever `prevQ16 > calQ16Min`. -/
theorem unbiased_b2_cal_monotone_retreat_on_miss (prevQ16 realAcc p1Milli propWidth : Nat)
    (hPrevLo : calQ16Min < prevQ16) (hPrevHi : prevQ16 ≤ calB2UnbiasedMax)
    (hMiss : realAcc < 2) (hW : propWidth ≥ 2) :
    stdDecodingUnbiasedB2CalQ16 prevQ16 realAcc p1Milli propWidth < prevQ16 := by
  unfold stdDecodingUnbiasedB2CalQ16 clampNat calQ16Min calB2UnbiasedMax calObsFloor at *
  have hW' : ¬ propWidth < 2 := by omega
  have hM' : ¬ realAcc ≥ 2 := by omega
  simp only [hW', hM', ↓reduceIte]
  have hPq : max 65536 (min 95027 prevQ16) = prevQ16 := by omega
  have hNum : (0 + 250) * 65536 + (min 1000 p1Milli + 250) / 2 <
      (min 1000 p1Milli + 250) * 65537 := by omega
  have hObsLe : ((0 + 250) * 65536 + (min 1000 p1Milli + 250) / 2) /
      (min 1000 p1Milli + 250) ≤ 65536 :=
    Nat.le_of_lt_succ (Nat.div_lt_of_lt_mul hNum)
  rw [hPq]
  generalize hEq : max 55705 (min 95027
      (((0 + 250) * 65536 + (min 1000 p1Milli + 250) / 2) /
        (min 1000 p1Milli + 250))) = oc
  have hOcLe : oc ≤ 65536 := by rw [← hEq]; omega
  omega

/-- Theorem 6: Witness refutation of the `B = 2` starvation trap on silicon-measured flat
    `tau(2) = 1.08`, `tau(8) = 1.72`, `c_obs = 0.10`, `p1 = 0.55`, `E[N(8)] = 2.95`:
    honest `calB2 <= 1.45x` (`el2 <= 1.797`) strictly selects `B = 8` over `B = 2`,
    whereas legacy `2.25x` (`el2 = 2.000` saturated) falsely chose `B = 2`. -/
theorem b8_dominates_honest_b2_at_flat_tau :
    let tau2 := 1080
    let tau8 := 1720
    let cObs := 100
    let el8  := 2950
    let el2HonestMax := 1000 + (550 * calB2UnbiasedMax) / 65536
    let el2LegacySat := 2000
    el8 * (tau2 + cObs) > el2HonestMax * (tau8 + cObs) ∧
    el2LegacySat * (tau8 + cObs) > el8 * (tau2 + cObs) := by
  dsimp only [calB2UnbiasedMax]
  omega

-- ============================================================================
-- Section 2: Complete Bucket-4 -> Bucket-8 Adaptive Quantum Fill Law
-- ============================================================================

def hwTauBucket (b : Nat) : Nat :=
  if b ≤ 2 then 2
  else if b ≤ 4 then 4
  else if b ≤ 8 then 8
  else 16

def stdDecodingQuantumCeiling (k added : Nat) : Nat :=
  if 3 ≤ k ∧ k ≤ 8 then min added 8
  else if 9 ≤ k ∧ k ≤ 16 then min added 16
  else k

/-- Complete bucket-aligned quantum-fill ratio ceiling in bps:
    - Same hardware bucket: `10800` bps (`1.08x`).
    - Any bucket-4 (`k in {3, 4}`) -> bucket-8 (`ceil in {5..8}`): `11800` bps (`1.18x`).
    - All other cross-tier jumps: `10800` bps (`1.08x`). -/
def stdDecodingAdaptiveQuantumRatioBps (bestK ceilK : Nat) : Nat :=
  if hwTauBucket bestK = hwTauBucket ceilK then 10800
  else if hwTauBucket bestK = 4 ∧ hwTauBucket ceilK = 8 then 11800
  else 10800

/-- Exact integer Renewal-Reward quantum dark-slot fill selector. -/
def stdDecodingQuantumFillWidth
    (bestK added tauBestM tauCeilM elBestM elCeilM cObsM : Nat) : Nat :=
  let qCeil := stdDecodingQuantumCeiling bestK added
  let rBps  := stdDecodingAdaptiveQuantumRatioBps bestK qCeil
  if qCeil > bestK ∧
     tauCeilM * 10000 ≤ tauBestM * rBps ∧
     elCeilM * (tauBestM + cObsM) > elBestM * (tauCeilM + cObsM) then
    qCeil
  else
    bestK

/-- Theorem 7: Both `k = 3` and `k = 4` share identical hardware bucket 4 and receive `11800` bps
    when upgrading to `ceilK = 8`. -/
theorem quantum_ratio_bps_covers_both_3_and_4_to_8 :
    stdDecodingAdaptiveQuantumRatioBps 3 8 = 11800 ∧
    stdDecodingAdaptiveQuantumRatioBps 4 8 = 11800 ∧
    stdDecodingAdaptiveQuantumRatioBps 8 16 = 10800 := by
  simp [stdDecodingAdaptiveQuantumRatioBps, hwTauBucket]

/-- Theorem 8: Over-RAM tier spikes (`tauCeil / tauBest > 1.18`) are strictly rejected. -/
theorem quantum_fill_rejects_overram_spike
    (bestK added tauBestM tauCeilM elBestM elCeilM cObsM : Nat)
    (hSpike : tauCeilM * 10000 > tauBestM * 11800) :
    stdDecodingQuantumFillWidth bestK added tauBestM tauCeilM elBestM elCeilM cObsM = bestK := by
  unfold stdDecodingQuantumFillWidth
  have hR : stdDecodingAdaptiveQuantumRatioBps bestK (stdDecodingQuantumCeiling bestK added) ≤ 11800 := by
    unfold stdDecodingAdaptiveQuantumRatioBps
    split
    · omega
    · split <;> omega
  have hNotLe : ¬ tauCeilM * 10000 ≤
      tauBestM * stdDecodingAdaptiveQuantumRatioBps bestK (stdDecodingQuantumCeiling bestK added) := by
    have hMul : tauBestM * stdDecodingAdaptiveQuantumRatioBps bestK (stdDecodingQuantumCeiling bestK added) ≤
        tauBestM * 11800 := Nat.mul_le_mul_left tauBestM hR
    omega
  simp [hNotLe]

/-- Theorem 9: Whenever quantum fill upgrades `bestK`, Renewal-Reward strictly improves and
    width stays within `[bestK, added]`. -/
theorem quantum_fill_strictly_improves_renewal_reward
    (bestK added tauBestM tauCeilM elBestM elCeilM cObsM : Nat)
    (hLeAdded : bestK ≤ added)
    (hUp : stdDecodingQuantumFillWidth bestK added tauBestM tauCeilM elBestM elCeilM cObsM ≠ bestK) :
    elCeilM * (tauBestM + cObsM) > elBestM * (tauCeilM + cObsM) ∧
    stdDecodingQuantumFillWidth bestK added tauBestM tauCeilM elBestM elCeilM cObsM ≤ added := by
  unfold stdDecodingQuantumFillWidth at *
  dsimp only at *
  split at hUp
  · rename_i hCond
    refine ⟨hCond.2.2, ?_⟩
    split
    · unfold stdDecodingQuantumCeiling
      split
      · omega
      · split <;> omega
    · contradiction
  · contradiction

-- ============================================================================
-- Section 3: Aux-Preemption-Aware & Entropy-Aligned Prefetch Coherence Law
-- ============================================================================

def prefetchStaticHCapMbits : Nat := 1950

/-- Monotone pre-draft Shannon entropy ceiling in `tau(2)` (milli-units). -/
def shannonPredraftHCapMbits (tau2Milli : Nat) : Nat :=
  if tau2Milli ≤ 1350 then 2100
  else if tau2Milli ≥ 1500 then 1750
  else 2100 - ((tau2Milli - 1350) * 350) / 150

/-- Entropy-aligned prefetch ceiling: `min(1950, shannonPredraftHCapMbits(tau2Milli))`.
    Guarantees commit-time prefetch is NEVER admitted when Wave `t+1`'s pre-draft
    entropy gate would immediately reject it. -/
def stdDecodingPrefetchHCapMbits (tau2Milli : Nat) : Nat :=
  min prefetchStaticHCapMbits (shannonPredraftHCapMbits tau2Milli)

/-- Aux-preemption-aware & entropy-aligned prefetch launch gate. -/
def stdDecodingPrefetchLaunchAdmissible
    (preemptedByAux liveHValid : Bool) (liveHMbits tau2Milli : Nat) : Bool :=
  (!preemptedByAux) &&
  ((!liveHValid) || (liveHMbits ≤ stdDecodingPrefetchHCapMbits tau2Milli))

/-- Theorem 10: Aux-preempted waves (`suffix`/`trace-jit`/`ec`) NEVER launch wasted diffusion prefetch. -/
theorem aux_preempted_never_launches_prefetch (liveHValid : Bool) (liveHMbits tau2Milli : Nat) :
    stdDecodingPrefetchLaunchAdmissible true liveHValid liveHMbits tau2Milli = false := by
  rfl

/-- Theorem 11: Prefetch admission strictly implies next-wave pre-draft entropy admissibility
    (zero self-inflicted commit-then-skip FIFO drain). -/
theorem prefetch_gate_implies_predraft_admissible
    (preemptedByAux : Bool) (liveHMbits tau2Milli : Nat)
    (hAdm : stdDecodingPrefetchLaunchAdmissible preemptedByAux true liveHMbits tau2Milli = true) :
    liveHMbits ≤ shannonPredraftHCapMbits tau2Milli := by
  unfold stdDecodingPrefetchLaunchAdmissible stdDecodingPrefetchHCapMbits at hAdm
  cases preemptedByAux <;> simp at hAdm
  omega

/-- Theorem 12: Prefetch entropy ceiling is antitone (monotone non-increasing) in `tau(2)`. -/
theorem prefetch_h_cap_antitone_in_tau2 (t1 t2 : Nat) (hLe : t1 ≤ t2) :
    stdDecodingPrefetchHCapMbits t2 ≤ stdDecodingPrefetchHCapMbits t1 := by
  unfold stdDecodingPrefetchHCapMbits shannonPredraftHCapMbits prefetchStaticHCapMbits
  by_cases h1 : t1 ≤ 1350 <;> by_cases h2 : t1 ≥ 1500 <;>
    by_cases h3 : t2 ≤ 1350 <;> by_cases h4 : t2 ≥ 1500 <;>
    simp only [h1, h2, h3, h4, ↓reduceIte] <;> omega

-- ============================================================================
-- Section 4: Std.Decoding SSOT Layer-Purity Conservation
-- ============================================================================

def planeRank : Nat → Nat
  | 0 => 0 -- Std
  | 1 => 1 -- Kernel
  | 2 => 2 -- Runtime
  | _ => 3 -- Models/Server

def stdDecodingImportAllowed (ownerPlane depPlane : Nat) : Bool :=
  planeRank depPlane ≤ planeRank ownerPlane

/-- Theorem 13: Every Std.Decoding SSOT module (plane 0) admits only Std imports (plane 0)
    and rejects Kernel (1), Runtime (2), and Models/Server (3). -/
theorem std_decoding_ssot_purity :
    stdDecodingImportAllowed 0 0 = true ∧
    stdDecodingImportAllowed 0 1 = false ∧
    stdDecodingImportAllowed 0 2 = false ∧
    stdDecodingImportAllowed 0 3 = false := by
  decide

end Kontinuum.UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw

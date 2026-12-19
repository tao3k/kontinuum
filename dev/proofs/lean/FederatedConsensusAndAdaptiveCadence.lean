/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum ADR-0074 Phase 37: Multi-Peer Sybil-Capped Federated Consensus,
  Bounded Adaptive Cadence Dilation, and Fail-Closed Wave-Latency SLA Guard.

  Standalone zero-import Lean 4 proof suite (`-DwarningAsError=true`), modularly
  split from `FederatedEvolutionShadowSafety.lean` (keeping every file `< 800` lines).
  Total ADR-0074 Lean 4 theorem count: 30 + 18 + 4 = 52 verified theorems.
-/

namespace Kontinuum.Adr0074.FederatedConsensusAndAdaptiveCadence

/-- Clamp any raw peer utility ratio into the closed safe interval `[50, 200]`. -/
def clampUtility (u : Nat) : Nat :=
  Nat.max 50 (Nat.min 200 u)

/-- Per-peer Sybil-capped evidence contribution `min(n, max(1, cap))`. -/
def cappedEvidence (n cap : Nat) : Nat :=
  Nat.min n (Nat.max 1 cap)

/-- Total Sybil-capped evidence across `M` distinct peers. -/
def totalCappedEvidence (xs : List (Nat × Nat)) (cap : Nat) : Nat :=
  match xs with
  | [] => 0
  | (_, n) :: rest => cappedEvidence n cap + totalCappedEvidence rest cap

/-- Weighted sum of clamped peer utilities across `M` distinct peers. -/
def weightedUtilitySum (xs : List (Nat × Nat)) (cap : Nat) : Nat :=
  match xs with
  | [] => 0
  | (u, n) :: rest => cappedEvidence n cap * clampUtility u + weightedUtilitySum rest cap

/-- Pooled evidence-weighted empirical utility matching `pool-peer-evidence-x100`. -/
def pooledUtility (xs : List (Nat × Nat)) (cap : Nat) : Nat :=
  let tot := totalCappedEvidence xs cap
  if tot = 0 then 100 else weightedUtilitySum xs cap / tot

/-- Theorem 1 (Per-Peer Sybil Evidence Cap Bound):
    Across any `M` distinct peers, total pooled evidence never exceeds `M * max(1, cap)`,
    preventing any single outlier or Sybil node from flooding cluster weight. -/
theorem capped_peer_evidence_sybil_bound (xs : List (Nat × Nat)) (cap : Nat) :
    totalCappedEvidence xs cap ≤ xs.length * Nat.max 1 cap := by
  induction xs with
  | nil => simp [totalCappedEvidence]
  | cons p rest ih =>
    rcases p with ⟨u, n⟩
    simp only [totalCappedEvidence, List.length_cons, Nat.succ_mul]
    have hCap : cappedEvidence n cap ≤ Nat.max 1 cap := Nat.min_le_right _ _
    omega

theorem clampUtility_bounds (u : Nat) :
    50 ≤ clampUtility u ∧ clampUtility u ≤ 200 := by
  unfold clampUtility
  exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨by omega, Nat.min_le_left _ _⟩⟩

theorem weightedUtilitySum_bounds (xs : List (Nat × Nat)) (cap : Nat) :
    50 * totalCappedEvidence xs cap ≤ weightedUtilitySum xs cap ∧
    weightedUtilitySum xs cap ≤ 200 * totalCappedEvidence xs cap := by
  induction xs with
  | nil => simp [totalCappedEvidence, weightedUtilitySum]
  | cons p rest ih =>
    rcases p with ⟨u, n⟩
    simp only [totalCappedEvidence, weightedUtilitySum, Nat.mul_add]
    have ⟨hLo, hHi⟩ := clampUtility_bounds u
    have h1 : 50 * cappedEvidence n cap ≤ cappedEvidence n cap * clampUtility u := by
      rw [Nat.mul_comm]; exact Nat.mul_le_mul_left _ hLo
    have h2 : cappedEvidence n cap * clampUtility u ≤ 200 * cappedEvidence n cap := by
      rw [Nat.mul_comm 200]; exact Nat.mul_le_mul_left _ hHi
    omega

theorem weightedUtilitySum_le_100 (xs : List (Nat × Nat)) (cap : Nat)
    (hAll : ∀ p ∈ xs, p.1 ≤ 100) :
    weightedUtilitySum xs cap ≤ 100 * totalCappedEvidence xs cap := by
  induction xs with
  | nil => simp [totalCappedEvidence, weightedUtilitySum]
  | cons p rest ih =>
    rcases p with ⟨u, n⟩
    have hHead : u ≤ 100 := hAll (u, n) (List.Mem.head rest)
    have hTail : ∀ q ∈ rest, q.1 ≤ 100 := fun q hq => hAll q (List.Mem.tail _ hq)
    have hRest := ih hTail
    have hU : clampUtility u ≤ 100 := by
      unfold clampUtility
      exact Nat.max_le.mpr ⟨by omega, Nat.le_trans (Nat.min_le_right _ _) hHead⟩
    simp only [totalCappedEvidence, weightedUtilitySum, Nat.mul_add]
    have h1 : cappedEvidence n cap * clampUtility u ≤ 100 * cappedEvidence n cap := by
      rw [Nat.mul_comm 100]; exact Nat.mul_le_mul_left _ hU
    omega

/-- Theorem 2 (Multi-Peer Pooled Utility Closure & Consensus Anti-Poisoning):
    For ANY list of peers and Sybil cap:
    1. `pooledUtility` stays strictly closed inside `[50, 200]`.
    2. Whenever all peers report degrading or neutral utility (`≤ 100`), the pooled
       consensus utility is strictly `≤ 100` (never hallucinates positive speedup). -/
theorem pooled_peer_utility_closed_and_consensus_safe
    (xs : List (Nat × Nat)) (cap : Nat) :
    50 ≤ pooledUtility xs cap ∧
    pooledUtility xs cap ≤ 200 ∧
    ((∀ p ∈ xs, p.1 ≤ 100) → pooledUtility xs cap ≤ 100) := by
  unfold pooledUtility
  dsimp only
  by_cases hZ : totalCappedEvidence xs cap = 0
  · simp [hZ]
  · simp only [hZ, ↓reduceIte]
    have hPos : 0 < totalCappedEvidence xs cap := by omega
    have ⟨hLo, hHi⟩ := weightedUtilitySum_bounds xs cap
    refine ⟨?_, ?_, ?_⟩
    · rw [Nat.le_div_iff_mul_le hPos]
      exact hLo
    · apply Nat.div_le_of_le_mul
      rw [Nat.mul_comm]
      exact hHi
    · intro hAll
      apply Nat.div_le_of_le_mul
      rw [Nat.mul_comm]
      exact weightedUtilitySum_le_100 xs cap hAll

/-- Phase 37: Bounded exponential adaptive cadence period matching `compute-adaptive-cadence-period`. -/
def computeAdaptiveCadencePeriod (baseEvery steadyStreak maxEvery : Nat) : Nat :=
  let b := Nat.max 1 baseEvery
  let hi := Nat.max b maxEvery
  let sh := Nat.min 4 steadyStreak
  Nat.min hi (b * (2 ^ sh))

/-- Theorem 3 (Adaptive Cadence Boundedness & Zero-Lag Snap-Back):
    1. Always bounded inside `[max(1, baseEvery), max(max(1, baseEvery), maxEvery)]`
       (never spins faster than `baseEvery`, never stalls to infinity).
    2. When `steadyStreak = 0` (any active promotion/rollback/regime change), snaps
       immediately back to `max(1, baseEvery)`. -/
theorem adaptive_cadence_period_bounded_and_snapback
    (baseEvery steadyStreak maxEvery : Nat) :
    Nat.max 1 baseEvery ≤ computeAdaptiveCadencePeriod baseEvery steadyStreak maxEvery ∧
    computeAdaptiveCadencePeriod baseEvery steadyStreak maxEvery ≤
      Nat.max (Nat.max 1 baseEvery) maxEvery ∧
    computeAdaptiveCadencePeriod baseEvery 0 maxEvery = Nat.max 1 baseEvery := by
  unfold computeAdaptiveCadencePeriod
  dsimp only
  refine ⟨?_, ?_, ?_⟩
  · have hPow : 1 ≤ 2 ^ Nat.min 4 steadyStreak := Nat.one_le_two_pow
    have hMul : Nat.max 1 baseEvery ≤ Nat.max 1 baseEvery * 2 ^ Nat.min 4 steadyStreak := by
      simpa using Nat.mul_le_mul_left (Nat.max 1 baseEvery) hPow
    exact Nat.le_min.mpr ⟨Nat.le_max_left _ _, hMul⟩
  · exact Nat.min_le_left _ _
  · have hMin0 : Nat.min 4 0 = 0 := rfl
    rw [hMin0]
    simp only [Nat.pow_zero, Nat.mul_one]
    exact Nat.min_eq_right (Nat.le_max_left _ _)

/-- Phase 37: Fail-closed wave-latency SLA guard matching `wave-latency-sla-allow?`. -/
def waveLatencySlaAllow (maxWaveUs avgWaveUs : Nat) : Bool :=
  if maxWaveUs = 0 then true else decide (avgWaveUs ≤ maxWaveUs)

/-- Theorem 4 (Wave-Latency SLA Tail Guard Fail-Closed Safety):
    1. Whenever `maxWaveUs > 0` and `avgWaveUs > maxWaveUs`, fails closed (`false`).
    2. When disabled (`maxWaveUs = 0`), passes unconditionally (`true`).
    3. Whenever `avgWaveUs ≤ maxWaveUs`, passes (`true`). -/
theorem wave_latency_sla_guard_fail_closed (maxWaveUs avgWaveUs : Nat) :
    (maxWaveUs > 0 → avgWaveUs > maxWaveUs → waveLatencySlaAllow maxWaveUs avgWaveUs = false) ∧
    (maxWaveUs = 0 → waveLatencySlaAllow maxWaveUs avgWaveUs = true) ∧
    (avgWaveUs ≤ maxWaveUs → waveLatencySlaAllow maxWaveUs avgWaveUs = true) := by
  unfold waveLatencySlaAllow
  refine ⟨?_, ?_, ?_⟩
  · intro hPos hBreach
    have hNe : maxWaveUs ≠ 0 := by omega
    simp [hNe]
    omega
  · intro hZ
    simp [hZ]
  · intro hLe
    by_cases hZ : maxWaveUs = 0
    · simp [hZ]
    · simp [hZ, hLe]

/-- Phase 38: Absolute difference on `Nat`. -/
def absDiff (a b : Nat) : Nat :=
  if a ≥ b then a - b else b - a

/-- Weighted absolute deviation sum relative to `center`. -/
def weightedAbsDevSum (xs : List (Nat × Nat)) (cap center : Nat) : Nat :=
  match xs with
  | [] => 0
  | (u, n) :: rest => cappedEvidence n cap * absDiff (clampUtility u) center + weightedAbsDevSum rest cap center

/-- Weighted Mean Absolute Deviation across peers. -/
def weightedMad (xs : List (Nat × Nat)) (cap : Nat) : Nat :=
  let tot := totalCappedEvidence xs cap
  if tot = 0 then 0 else weightedAbsDevSum xs cap (pooledUtility xs cap) / tot

/-- Dispersion-penalized Lower Confidence Bound (LCB) pooled utility matching `pool-peer-evidence-lcb-x100`. -/
def lcbPooledUtility (xs : List (Nat × Nat)) (cap beta : Nat) : Nat :=
  let uPool := pooledUtility xs cap
  let b := Nat.min 100 beta
  let pen := (b * weightedMad xs cap) / 100
  Nat.max 50 (uPool - pen)

theorem weightedAbsDevSum_zero_when_unanimous
    (xs : List (Nat × Nat)) (cap u0 : Nat)
    (hUnan : ∀ p ∈ xs, clampUtility p.1 = u0) :
    weightedAbsDevSum xs cap u0 = 0 := by
  induction xs with
  | nil => rfl
  | cons p rest ih =>
    rcases p with ⟨u, n⟩
    have hHead : clampUtility u = u0 := hUnan (u, n) (List.Mem.head rest)
    have hTail : ∀ q ∈ rest, clampUtility q.1 = u0 := fun q hq => hUnan q (List.Mem.tail _ hq)
    simp only [weightedAbsDevSum, hHead, absDiff]
    simp [ih hTail]

theorem weightedUtilitySum_eq_when_unanimous
    (xs : List (Nat × Nat)) (cap u0 : Nat)
    (hUnan : ∀ p ∈ xs, clampUtility p.1 = u0) :
    weightedUtilitySum xs cap = totalCappedEvidence xs cap * u0 := by
  induction xs with
  | nil => simp [weightedUtilitySum, totalCappedEvidence]
  | cons p rest ih =>
    rcases p with ⟨u, n⟩
    have hHead : clampUtility u = u0 := hUnan (u, n) (List.Mem.head rest)
    have hTail : ∀ q ∈ rest, clampUtility q.1 = u0 := fun q hq => hUnan q (List.Mem.tail _ hq)
    simp only [weightedUtilitySum, totalCappedEvidence, hHead, ih hTail, Nat.add_mul]

theorem pooledUtility_eq_when_unanimous
    (xs : List (Nat × Nat)) (cap u0 : Nat)
    (hPos : totalCappedEvidence xs cap > 0)
    (hUnan : ∀ p ∈ xs, clampUtility p.1 = u0) :
    pooledUtility xs cap = u0 := by
  have hSum := weightedUtilitySum_eq_when_unanimous xs cap u0 hUnan
  unfold pooledUtility
  dsimp only
  have hNe : totalCappedEvidence xs cap ≠ 0 := by omega
  simp only [hNe, ↓reduceIte, hSum]
  exact Nat.mul_div_cancel_left u0 hPos

/-- Theorem 5 (Dispersion-Penalized LCB Conservatism, Closure & Unanimous Zero-Distortion):
    1. Strictly closed inside `[50, 200]` and ALWAYS conservative (`lcbPooledUtility ≤ pooledUtility`).
    2. When `beta = 0`, LCB equals the exact pooled mean.
    3. Under unanimous peer agreement (`∀ p ∈ xs, clampUtility p.1 = u0`), MAD is 0 and
       LCB preserves exact unanimous consensus with zero distortion. -/
theorem lcb_pooled_utility_conservative_and_closed
    (xs : List (Nat × Nat)) (cap beta : Nat) :
    50 ≤ lcbPooledUtility xs cap beta ∧
    lcbPooledUtility xs cap beta ≤ pooledUtility xs cap ∧
    pooledUtility xs cap ≤ 200 ∧
    lcbPooledUtility xs cap 0 = pooledUtility xs cap ∧
    (∀ u0, totalCappedEvidence xs cap > 0 →
      (∀ p ∈ xs, clampUtility p.1 = u0) →
      lcbPooledUtility xs cap beta = pooledUtility xs cap) := by
  have ⟨hLo, hHi, _⟩ := pooled_peer_utility_closed_and_consensus_safe xs cap
  refine ⟨?_, ?_, hHi, ?_, ?_⟩
  · unfold lcbPooledUtility; exact Nat.le_max_left 50 _
  · unfold lcbPooledUtility; dsimp only
    exact Nat.max_le.mpr ⟨hLo, Nat.sub_le _ _⟩
  · unfold lcbPooledUtility; dsimp only
    have h0 : Nat.min 100 0 = 0 := rfl
    simp only [h0, Nat.zero_mul, Nat.zero_div, Nat.sub_zero]
    exact Nat.max_eq_right hLo
  · intro u0 hPos hUnan
    have hEq : pooledUtility xs cap = u0 := pooledUtility_eq_when_unanimous xs cap u0 hPos hUnan
    have hMad : weightedMad xs cap = 0 := by
      unfold weightedMad; dsimp only
      have hNe : totalCappedEvidence xs cap ≠ 0 := by omega
      simp only [hNe, ↓reduceIte, hEq, weightedAbsDevSum_zero_when_unanimous xs cap u0 hUnan, Nat.zero_div]
    unfold lcbPooledUtility; dsimp only
    simp only [hMad, Nat.mul_zero, Nat.zero_div, Nat.sub_zero]
    exact Nat.max_eq_right hLo

/-- Phase 38: Bounded AMX prefill chunk ceiling matching `compute-safe-amx-prefill-chunk-cap`. -/
def safeAmxPrefillChunkCap (laneBytes bytesPerTok minChunk maxChunk hostPressure : Nat) : Nat :=
  let lo := Nat.max 32 minChunk
  let hi := Nat.max lo maxChunk
  let raw := if hostPressure ≥ 2 ∨ bytesPerTok = 0 then 0 else laneBytes / bytesPerTok
  Nat.min hi (Nat.max lo raw)

/-- Theorem 6 (5th-Lane AMX Prefill Chunk Ceiling Bounds & Critical Pressure Collapse):
    1. Always bounded inside `[max(32, minChunk), max(max(32, minChunk), maxChunk)]`.
    2. Collapses immediately to `max(32, minChunk)` under critical host pressure (`hostPressure ≥ 2`). -/
theorem amx_prefill_chunk_cap_safe_and_crit_yield
    (laneBytes bytesPerTok minChunk maxChunk hostPressure : Nat) :
    Nat.max 32 minChunk ≤ safeAmxPrefillChunkCap laneBytes bytesPerTok minChunk maxChunk hostPressure ∧
    safeAmxPrefillChunkCap laneBytes bytesPerTok minChunk maxChunk hostPressure ≤
      Nat.max (Nat.max 32 minChunk) maxChunk ∧
    (hostPressure ≥ 2 →
      safeAmxPrefillChunkCap laneBytes bytesPerTok minChunk maxChunk hostPressure = Nat.max 32 minChunk) := by
  unfold safeAmxPrefillChunkCap
  dsimp only
  refine ⟨?_, ?_, ?_⟩
  · exact Nat.le_min.mpr ⟨Nat.le_max_left _ _, Nat.le_max_left _ _⟩
  · exact Nat.min_le_left _ _
  · intro hCrit
    have hCond : hostPressure ≥ 2 ∨ bytesPerTok = 0 := Or.inl hCrit
    simp only [hCond, ↓reduceIte]
    have hMax0 : Nat.max (Nat.max 32 minChunk) 0 = Nat.max 32 minChunk := by simp [Nat.max_def]
    rw [hMax0]
    exact Nat.min_eq_right (Nat.le_max_left _ _)

/-- Theorem 7 (Content-Addressed Disjoint Pools Independently Preserve LCB & Sybil Invariants):
    Partitioning proposals into arbitrary disjoint content-addressed pools preserves both
    the `[50, 200]` LCB closure and per-pool Sybil evidence bound for every pool. -/
theorem content_key_disjoint_pools_preserve_safety
    (pools : List (List (Nat × Nat))) (cap beta : Nat) :
    ∀ pool ∈ pools,
      50 ≤ lcbPooledUtility pool cap beta ∧
      lcbPooledUtility pool cap beta ≤ 200 ∧
      totalCappedEvidence pool cap ≤ pool.length * Nat.max 1 cap := by
  intro pool _
  have ⟨hLo, hLe, hHi, _, _⟩ := lcb_pooled_utility_conservative_and_closed pool cap beta
  exact ⟨hLo, Nat.le_trans hLe hHi, capped_peer_evidence_sybil_bound pool cap⟩

/-- Phase 39: Single-step conservative shift between any dynamic donor `d` and target `t`. -/
def conservativeDynamicShift (dVal tVal deltaPct minFloor : Nat) : Nat × Nat :=
  let eff := Nat.min deltaPct (dVal - minFloor)
  (dVal - eff, tVal + eff)

/-- Theorem 8 (Dynamic Richest-Donor Homeostasis: Sum Conservation, Floor Safety & Strict Recovery Progress):
    When dynamically selecting ANY non-target donor lane with `dVal > minFloor` and `deltaPct > 0`:
    1. Exact sum conservation: `d' + t' = dVal + tVal`.
    2. Donor floor safety: `minFloor ≤ d'`.
    3. Strict recovery progress: `tVal < t'` (breaking the one-way donor starvation ratchet). -/
theorem richest_donor_shift_conserves_sum_and_floor
    (dVal tVal deltaPct minFloor : Nat)
    (hSurplus : dVal > minFloor)
    (hDelta : deltaPct > 0) :
    let res := conservativeDynamicShift dVal tVal deltaPct minFloor
    res.1 + res.2 = dVal + tVal ∧
    minFloor ≤ res.1 ∧
    tVal < res.2 := by
  unfold conservativeDynamicShift
  dsimp only
  have hMin : Nat.min deltaPct (dVal - minFloor) ≤ dVal - minFloor := Nat.min_le_right _ _
  have hPos : 0 < Nat.min deltaPct (dVal - minFloor) := by
    simp only [Nat.min_def]
    split <;> omega
  omega

/-- Phase 39: Content-addressed taboo lookup matching `%taboo-active?` on `(name, contentKey)`. -/
def contentTabooActive (bannedName bannedKey candName candKey : Nat) (curGen expiry : Nat) : Bool :=
  decide (candName = bannedName ∧ candKey = bannedKey ∧ (expiry = 0 ∨ curGen < expiry))

/-- Theorem 9 (Content-Addressed Local Taboo Isolation):
    1. Exact `(bannedName, bannedKey)` re-selection is strictly blocked while active (`curGen < expiry`).
    2. Any distinct content vector `candKey ≠ bannedKey` sharing the SAME rule name (`candName = bannedName`)
       is NEVER falsely banned (`false`), eliminating same-name false-taboo deadlocks. -/
theorem content_addressed_taboo_isolation
    (bannedName bannedKey candName candKey curGen expiry : Nat) :
    (candName = bannedName → candKey = bannedKey → curGen < expiry →
      contentTabooActive bannedName bannedKey candName candKey curGen expiry = true) ∧
    (candKey ≠ bannedKey →
      contentTabooActive bannedName bannedKey candName candKey curGen expiry = false) := by
  unfold contentTabooActive
  refine ⟨?_, ?_⟩
  · intro hN hK hT
    simp [hN, hK, hT]
  · intro hNe
    simp [hNe]

/-- Theorem 10 (Zero-Sum Bidirectional Homeostasis Reversibility):
    A conservative shift `d -> t` followed by an equal-magnitude reverse shift `t -> d`
    restores the exact original `(dVal, tVal)` allocation with zero headroom leakage. -/
theorem zero_sum_homeostasis_reversibility
    (dVal tVal deltaPct minFloor : Nat)
    (hD : minFloor ≤ dVal)
    (hT : minFloor ≤ tVal) :
    let eff := Nat.min deltaPct (dVal - minFloor)
    let fwd := (dVal - eff, tVal + eff)
    let rev := conservativeDynamicShift fwd.2 fwd.1 eff minFloor
    rev.1 = tVal ∧ rev.2 = dVal := by
  unfold conservativeDynamicShift
  dsimp only
  have hEffLe : Nat.min deltaPct (dVal - minFloor) ≤ dVal - minFloor := Nat.min_le_right _ _
  have hRevEff : Nat.min (Nat.min deltaPct (dVal - minFloor)) (tVal + Nat.min deltaPct (dVal - minFloor) - minFloor) =
      Nat.min deltaPct (dVal - minFloor) := Nat.min_eq_left (by omega)
  rw [hRevEff]
  omega

/-- Phase 40: Multi-donor iterative water-filling reallocation step over arbitrary donor list. -/
def waterfillStep (donors : List Nat) (target rem minFloor : Nat) : List Nat × Nat :=
  match donors with
  | [] => ([], target)
  | d :: rest =>
    if rem = 0 then (d :: rest, target)
    else
      let eff := Nat.min rem (d - minFloor)
      let (rest', t') := waterfillStep rest (target + eff) (rem - eff) minFloor
      ((d - eff) :: rest', t')

/-- Theorem 11 (Full-Graph Multi-Donor Water-Filling: Exact Sum Conservation, Floor Safety & Monotonic Gain):
    Across ANY finite sequence of donor lanes, iterative water-filling strictly preserves:
    1. Exact total sum (`donors'.sum + target' = donors.sum + target`).
    2. Every donor's floor (`∀ d' ∈ donors', minFloor ≤ d'`) whenever all donors start `≥ minFloor`.
    3. Monotonic target gain (`target ≤ target'`). -/
theorem waterfill_multi_donor_sum_floor_and_monotonicity
    (donors : List Nat) (target rem minFloor : Nat)
    (hFloors : ∀ d ∈ donors, minFloor ≤ d) :
    let res := waterfillStep donors target rem minFloor
    res.1.sum + res.2 = donors.sum + target ∧
    (∀ d' ∈ res.1, minFloor ≤ d') ∧
    target ≤ res.2 := by
  induction donors generalizing target rem with
  | nil => simp [waterfillStep]
  | cons d rest ih =>
    have hD : minFloor ≤ d := hFloors d (List.Mem.head rest)
    have hRest : ∀ x ∈ rest, minFloor ≤ x := fun x hx => hFloors x (List.Mem.tail _ hx)
    unfold waterfillStep
    by_cases hR : rem = 0
    · simp only [hR, ↓reduceIte]
      exact ⟨trivial, hFloors, Nat.le_refl target⟩
    · simp only [hR, ↓reduceIte]
      have hEffLe : Nat.min rem (d - minFloor) ≤ d - minFloor := Nat.min_le_right _ _
      have hRec := ih (target + Nat.min rem (d - minFloor)) (rem - Nat.min rem (d - minFloor)) hRest
      refine ⟨?_, ?_, ?_⟩
      · simp only [List.sum_cons]
        omega
      · intro x hx
        cases hx with
        | head => omega
        | tail _ hIn => exact hRec.2.1 x hIn
      · omega

/-- Phase 40: Residual-tracking N-lane actuator dispatch matching `dispatch-named-lane-actuators!`. -/
def dispatchResidualLoop (wants : List Nat) (rem : Nat) : List Nat :=
  match wants with
  | [] => []
  | w :: rest =>
    let give := Nat.min w rem
    give :: dispatchResidualLoop rest (rem - give)

def dispatchAllActuators (wants : List Nat) (safeHeadroom hostPressure : Nat) : List Nat :=
  let initRem := if hostPressure ≥ 2 then 0 else safeHeadroom
  dispatchResidualLoop wants initRem

theorem dispatchResidualLoop_sum_le (wants : List Nat) (rem : Nat) :
    (dispatchResidualLoop wants rem).sum ≤ rem := by
  induction wants generalizing rem with
  | nil => simp [dispatchResidualLoop]
  | cons w rest ih =>
    simp only [dispatchResidualLoop, List.sum_cons]
    have hGive : Nat.min w rem ≤ rem := Nat.min_le_right w rem
    have hSub := ih (rem - Nat.min w rem)
    omega

/-- Theorem 12 (5/5 Production Actuator Residual Dispatch Conservation & Critical Pressure Total Yield):
    For ANY open list of N physical lane actuators (including all 5 production lanes):
    1. Total dispatched bytes NEVER exceeds `safeHeadroom`.
    2. Under critical host pressure (`hostPressure ≥ 2`), total dispatched bytes is strictly `0`. -/
theorem five_lane_full_actuation_budget_conservation
    (wants : List Nat) (safeHeadroom hostPressure : Nat) :
    (dispatchAllActuators wants safeHeadroom hostPressure).sum ≤ safeHeadroom ∧
    (hostPressure ≥ 2 → (dispatchAllActuators wants safeHeadroom hostPressure).sum = 0) := by
  unfold dispatchAllActuators
  dsimp only
  refine ⟨?_, ?_⟩
  · by_cases hC : hostPressure ≥ 2
    · simp only [hC, ↓reduceIte]
      have h0 := dispatchResidualLoop_sum_le wants 0
      omega
    · simp only [hC, ↓reduceIte]
      exact dispatchResidualLoop_sum_le wants safeHeadroom
  · intro hC
    simp only [hC, ↓reduceIte]
    have h0 := dispatchResidualLoop_sum_le wants 0
    omega

/-- Phase 41: Contextual Regime Champion Memory update matching `.record-confirmed!`.
    Clamps empirical utility into `[50, 200]`, rejects any unsafe candidate (`!ulp0Clean`,
    `reserve < minReserve`, or invalid lane weights), and updates monotonically iff `u ≥ oldU`. -/
def clampRegimeUtility (u : Nat) : Nat := Nat.max 50 (Nat.min 200 u)

def updateRegimeChampion
    (oldU oldRes : Nat) (oldSafe : Bool)
    (candU candRes minReserve : Nat) (candUlp0 candWeightsValid : Bool) : Nat × Nat × Bool :=
  let u := clampRegimeUtility candU
  if candUlp0 && decide (minReserve ≤ candRes) && candWeightsValid then
    if oldU ≤ u then (u, candRes, true) else (oldU, oldRes, oldSafe)
  else
    (oldU, oldRes, oldSafe)

/-- Theorem 13 (Contextual Regime Champion Monotonicity & Safety Preservation):
    Recording a confirmed strategy into any open workload-regime slot NEVER lowers the
    stored champion utility, ALWAYS stays bounded in `≤ 200`, and NEVER stores a champion
    whose host reserve falls below `minReserve`. -/
theorem regime_champion_update_monotonic_and_safe
    (oldU oldRes : Nat) (oldSafe : Bool)
    (candU candRes minReserve : Nat) (candUlp0 candWeightsValid : Bool)
    (hOldRes : oldSafe = true → minReserve ≤ oldRes)
    (hOldU : oldU ≤ 200) :
    let res := updateRegimeChampion oldU oldRes oldSafe candU candRes minReserve candUlp0 candWeightsValid
    oldU ≤ res.1 ∧
    res.1 ≤ 200 ∧
    (res.2.2 = true → minReserve ≤ res.2.1) := by
  unfold updateRegimeChampion clampRegimeUtility
  dsimp only
  by_cases hAdm : (candUlp0 && decide (minReserve ≤ candRes) && candWeightsValid) = true
  · simp only [hAdm, ↓reduceIte]
    have hRes : minReserve ≤ candRes := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
      exact hAdm.1.2
    by_cases hUp : oldU ≤ Nat.max 50 (Nat.min 200 candU)
    · simp only [hUp, ↓reduceIte]
      have hMin : Nat.min 200 candU ≤ 200 := Nat.min_le_left 200 candU
      have hMax : Nat.max 50 (Nat.min 200 candU) ≤ 200 := Nat.max_le.mpr ⟨by omega, hMin⟩
      exact ⟨trivial, hMax, fun _ => hRes⟩
    · simp only [hUp, ↓reduceIte]
      exact ⟨Nat.le_refl oldU, hOldU, hOldRes⟩
  · simp only [hAdm]
    exact ⟨Nat.le_refl oldU, hOldU, hOldRes⟩

/-- Phase 41: Contextual Regime Champion Recall admission predicate matching `.propose`. -/
def regimeRecallAdmissible
    (champUlp0 champWeightsValid sameAsIncumbent : Bool)
    (champRes minReserve champCd minCd : Nat) : Bool :=
  champUlp0 &&
  decide (minReserve ≤ champRes) &&
  decide (minCd ≤ champCd) &&
  champWeightsValid &&
  (!sameAsIncumbent)

/-- Theorem 14 (Contextual Regime Recall Fail-Closed Admission & Anti-Noop Gate):
    Any recalled regime champion emitted by `make-regime-champion-memory` is guaranteed to be
    0-ULP clean, satisfy current `minReserve` and `minCd`, have valid lane weights, and differ
    from the currently active incumbent (preventing vacuous self-recall churn). -/
theorem regime_recall_preserves_safety_gate
    (champUlp0 champWeightsValid sameAsIncumbent : Bool)
    (champRes minReserve champCd minCd : Nat)
    (hAdm : regimeRecallAdmissible champUlp0 champWeightsValid sameAsIncumbent
              champRes minReserve champCd minCd = true) :
    champUlp0 = true ∧
    minReserve ≤ champRes ∧
    minCd ≤ champCd ∧
    champWeightsValid = true ∧
    sameAsIncumbent = false := by
  unfold regimeRecallAdmissible at hAdm
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hAdm
  exact ⟨hAdm.1.1.1.1, hAdm.1.1.1.2, hAdm.1.1.2, hAdm.1.2, hAdm.2⟩

/-- Phase 42: Contextual regime rollback invalidation matching `.invalidate-on-rollback!`.
    When the rolled-back candidate's content identity matches the stored regime champion,
    the stale slot is strictly cleared to `none`; distinct champions remain intact. -/
def invalidateRegimeSlot (storedId : Option Nat) (failedId : Nat) : Option Nat :=
  match storedId with
  | none => none
  | some cid => if cid = failedId then none else some cid

/-- Theorem 15 (Rollback Self-Invalidation Breaks Stale Champion Lock-In):
    1. If a recalled/promoted champion matching the stored regime slot rolls back,
       invalidation strictly clears the slot to `none`.
    2. If the stored champion is a distinct strategy (`cid ≠ failedId`), invalidation leaves it untouched. -/
theorem regime_rollback_invalidation_clears_stale_champion
    (cid failedId : Nat) :
    invalidateRegimeSlot (some cid) cid = none ∧
    (cid ≠ failedId → invalidateRegimeSlot (some cid) failedId = some cid) := by
  refine ⟨?_, ?_⟩
  · simp [invalidateRegimeSlot]
  · intro hNe
    simp [invalidateRegimeSlot, hNe]

/-- Phase 42: Cross-restart persisted regime champion restoration matching `.restore-hash!` / `.load-json!`. -/
def restorePersistedRegimeChampion
    (oldU oldRes oldCd : Nat) (oldSafe : Bool)
    (diskU diskRes diskCd newMinRes newMinCd : Nat)
    (diskUlp0 diskWeightsValid : Bool) : Nat × Nat × Nat × Bool :=
  let u := clampRegimeUtility diskU
  if diskUlp0 && decide (newMinRes ≤ diskRes) && decide (newMinCd ≤ diskCd) && diskWeightsValid then
    if oldU ≤ u then (u, diskRes, diskCd, true) else (oldU, oldRes, oldCd, oldSafe)
  else
    (oldU, oldRes, oldCd, oldSafe)

/-- Theorem 16 (Cross-Restart Fail-Closed Restoration Safety):
    Restoring persisted regime champions onto any target machine `(newMinRes, newMinCd)`
    NEVER lowers stored utility, keeps utility `≤ 200`, and guarantees that any active
    restored champion strictly satisfies current-host `newMinRes ≤ res` and `newMinCd ≤ cd`. -/
theorem regime_cross_restart_restore_preserves_host_safety
    (oldU oldRes oldCd : Nat) (oldSafe : Bool)
    (diskU diskRes diskCd newMinRes newMinCd : Nat)
    (diskUlp0 diskWeightsValid : Bool)
    (hOldSafe : oldSafe = true → newMinRes ≤ oldRes ∧ newMinCd ≤ oldCd)
    (hOldU : oldU ≤ 200) :
    let res := restorePersistedRegimeChampion
                 oldU oldRes oldCd oldSafe diskU diskRes diskCd newMinRes newMinCd diskUlp0 diskWeightsValid
    oldU ≤ res.1 ∧
    res.1 ≤ 200 ∧
    (res.2.2.2 = true → newMinRes ≤ res.2.1 ∧ newMinCd ≤ res.2.2.1) := by
  unfold restorePersistedRegimeChampion clampRegimeUtility
  dsimp only
  by_cases hAdm :
    (diskUlp0 && decide (newMinRes ≤ diskRes) && decide (newMinCd ≤ diskCd) && diskWeightsValid) = true
  · simp only [hAdm, ↓reduceIte]
    have hBounds : newMinRes ≤ diskRes ∧ newMinCd ≤ diskCd := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
      exact ⟨hAdm.1.1.2, hAdm.1.2⟩
    by_cases hUp : oldU ≤ Nat.max 50 (Nat.min 200 diskU)
    · simp only [hUp, ↓reduceIte]
      have hMin : Nat.min 200 diskU ≤ 200 := Nat.min_le_left 200 diskU
      have hMax : Nat.max 50 (Nat.min 200 diskU) ≤ 200 := Nat.max_le.mpr ⟨by omega, hMin⟩
      exact ⟨trivial, hMax, fun _ => hBounds⟩
    · simp only [hUp, ↓reduceIte]
      exact ⟨Nat.le_refl oldU, hOldU, hOldSafe⟩
  · simp only [hAdm]
    exact ⟨Nat.le_refl oldU, hOldU, hOldSafe⟩

/-- Phase 42: Cross-node zero-shot federated regime seeding matching `.seed-federated-champion!`. -/
def seedFederatedRegimeSlot
    (oldU oldRes oldCd : Nat) (oldSafe : Bool)
    (shrunkU peerRes peerCd minRes minCd : Nat)
    (hasRegime peerUlp0 peerWeightsValid : Bool) : Nat × Nat × Nat × Bool :=
  let u := clampRegimeUtility shrunkU
  if hasRegime && decide (100 < u) && peerUlp0 &&
     decide (minRes ≤ peerRes) && decide (minCd ≤ peerCd) && peerWeightsValid then
    if oldU < u then (u, peerRes, peerCd, true) else (oldU, oldRes, oldCd, oldSafe)
  else
    (oldU, oldRes, oldCd, oldSafe)

/-- Theorem 17 (Zero-Shot Federated Regime Seeding Anti-Poisoning & Local Safety):
    1. Any degrading or neutral remote proposal (`shrunkU ≤ 100`) is STRICTLY REJECTED
       and leaves the local regime slot completely unmodified (anti-poisoning).
    2. Whenever accepted, stored utility strictly improves (`oldU ≤ res.1 ≤ 200`),
       and the resulting active champion satisfies local `minRes` and `minCd`. -/
theorem federated_regime_seed_blocks_poisoning_and_preserves_safety
    (oldU oldRes oldCd : Nat) (oldSafe : Bool)
    (shrunkU peerRes peerCd minRes minCd : Nat)
    (hasRegime peerUlp0 peerWeightsValid : Bool)
    (hOldSafe : oldSafe = true → minRes ≤ oldRes ∧ minCd ≤ oldCd)
    (hOldU : oldU ≤ 200) :
    let res := seedFederatedRegimeSlot
                 oldU oldRes oldCd oldSafe shrunkU peerRes peerCd minRes minCd
                 hasRegime peerUlp0 peerWeightsValid
    oldU ≤ res.1 ∧
    res.1 ≤ 200 ∧
    (res.2.2.2 = true → minRes ≤ res.2.1 ∧ minCd ≤ res.2.2.1) ∧
    (shrunkU ≤ 100 → res = (oldU, oldRes, oldCd, oldSafe)) := by
  unfold seedFederatedRegimeSlot clampRegimeUtility
  dsimp only
  by_cases hAdm :
    (hasRegime && decide (100 < Nat.max 50 (Nat.min 200 shrunkU)) && peerUlp0 &&
     decide (minRes ≤ peerRes) && decide (minCd ≤ peerCd) && peerWeightsValid) = true
  · simp only [hAdm, ↓reduceIte]
    have hGt100 : 100 < Nat.max 50 (Nat.min 200 shrunkU) := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
      exact hAdm.1.1.1.1.2
    have hBounds : minRes ≤ peerRes ∧ minCd ≤ peerCd := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
      exact ⟨hAdm.1.1.2, hAdm.1.2⟩
    have hNotLe : ¬ (shrunkU ≤ 100) := by
      intro hLe
      have hMinLe : Nat.min 200 shrunkU ≤ 100 := Nat.le_trans (Nat.min_le_right 200 shrunkU) hLe
      have hMaxLe : Nat.max 50 (Nat.min 200 shrunkU) ≤ 100 := Nat.max_le.mpr ⟨by omega, hMinLe⟩
      omega
    by_cases hUp : oldU < Nat.max 50 (Nat.min 200 shrunkU)
    · simp only [hUp, ↓reduceIte]
      have hMin : Nat.min 200 shrunkU ≤ 200 := Nat.min_le_left 200 shrunkU
      have hMax : Nat.max 50 (Nat.min 200 shrunkU) ≤ 200 := Nat.max_le.mpr ⟨by omega, hMin⟩
      exact ⟨by omega, hMax, fun _ => hBounds, fun hLe => False.elim (hNotLe hLe)⟩
    · simp only [hUp, ↓reduceIte]
      exact ⟨Nat.le_refl oldU, hOldU, hOldSafe, fun _ => trivial⟩
  · simp only [hAdm]
    exact ⟨Nat.le_refl oldU, hOldU, hOldSafe, fun _ => rfl⟩

/-- Phase 43: Bounded round-robin Anti-Entropy Regime Catalog emission count matching
    `make-federated-gossip-stage` (`k = min(catalogSize, budget)`). -/
def antiEntropyTickPublishCount (catalogSize budget : Nat) : Nat :=
  Nat.min catalogSize budget

/-- Theorem 18 (Anti-Entropy Bandwidth Bound & Zero-Waste Progress):
    1. Every anti-entropy tick publishes AT MOST `budget` AND AT MOST `catalogSize` proposals.
    2. Whenever both `catalogSize > 0` and `budget > 0`, strict forward progress (`≥ 1`) is guaranteed. -/
theorem anti_entropy_publish_strictly_bounded (catalogSize budget : Nat) :
    antiEntropyTickPublishCount catalogSize budget ≤ budget ∧
    antiEntropyTickPublishCount catalogSize budget ≤ catalogSize ∧
    (0 < catalogSize → 0 < budget → 0 < antiEntropyTickPublishCount catalogSize budget) := by
  unfold antiEntropyTickPublishCount
  refine ⟨Nat.min_le_right catalogSize budget, Nat.min_le_left catalogSize budget, ?_⟩
  intro hC hB
  exact Nat.lt_min.mpr ⟨hC, hB⟩

/-- Phase 43: Byzantine-resilient quorum negative-evidence suppression matching
    `.suppress-federated-champion!`. Enforces effective quorum `max(2, minQuorum)`. -/
def suppressChampionByQuorum
    (storedId : Option Nat) (targetId : Nat)
    (shrunkU corroboratingPeers minQuorum : Nat) (hasRegime : Bool) : Option Nat :=
  let effQ := Nat.max 2 minQuorum
  if hasRegime && decide (shrunkU < 100) && decide (effQ ≤ corroboratingPeers) then
    invalidateRegimeSlot storedId targetId
  else
    storedId

/-- Theorem 19 (Single-Byzantine-Peer Non-Eviction Immunity):
    No single peer (`corroboratingPeers ≤ 1`), regardless of how low its claimed utility `shrunkU`
    is, can EVER evict a stored regime champion (even if caller passes `minQuorum = 0` or `1`). -/
theorem byzantine_single_peer_cannot_suppress_champion
    (storedId : Option Nat) (targetId shrunkU corroboratingPeers minQuorum : Nat) (hasRegime : Bool)
    (hSingle : corroboratingPeers ≤ 1) :
    suppressChampionByQuorum storedId targetId shrunkU corroboratingPeers minQuorum hasRegime = storedId := by
  unfold suppressChampionByQuorum
  dsimp only
  have hGe2 : 2 ≤ Nat.max 2 minQuorum := Nat.le_max_left 2 minQuorum
  have hNotQ : ¬ (Nat.max 2 minQuorum ≤ corroboratingPeers) := by omega
  have hDec : decide (Nat.max 2 minQuorum ≤ corroboratingPeers) = false := decide_eq_false hNotQ
  simp [hDec]

/-- Theorem 20 (Quorum Negative-Evidence Cluster Immunization & Identity Isolation):
    When `corroboratingPeers ≥ max(2, minQuorum)` distinct verified peers report `shrunkU < 100`
    for a non-empty regime:
    1. Any stored champion matching `targetId` is strictly evicted (`none`), immunizing the node.
    2. Any distinct stored champion (`cid ≠ targetId`) remains completely untouched (`some cid`). -/
theorem quorum_negative_evidence_suppresses_matching_champion
    (cid targetId shrunkU corroboratingPeers minQuorum : Nat)
    (hNeg : shrunkU < 100)
    (hQuorum : Nat.max 2 minQuorum ≤ corroboratingPeers) :
    suppressChampionByQuorum (some cid) cid shrunkU corroboratingPeers minQuorum true = none ∧
    (cid ≠ targetId →
      suppressChampionByQuorum (some cid) targetId shrunkU corroboratingPeers minQuorum true = some cid) := by
  unfold suppressChampionByQuorum
  dsimp only
  have hD1 : decide (shrunkU < 100) = true := decide_eq_true hNeg
  have hD2 : decide (Nat.max 2 minQuorum ≤ corroboratingPeers) = true := decide_eq_true hQuorum
  refine ⟨?_, ?_⟩
  · simp [hD1, hD2, invalidateRegimeSlot]
  · intro hNe
    simp [hD1, hD2, invalidateRegimeSlot, hNe]

end Kontinuum.Adr0074.FederatedConsensusAndAdaptiveCadence

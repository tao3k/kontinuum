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

end Kontinuum.Adr0074.FederatedConsensusAndAdaptiveCadence

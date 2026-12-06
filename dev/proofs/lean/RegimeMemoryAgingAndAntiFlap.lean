/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum ADR-0074 (Phase 44): Formal Safety & Liveness Proofs for
  Contextual Regime Memory Neutral-Mean Aging, Anti-Flapping Suppression
  Cooldown, and Sybil-Bounded Evidence-Weighted Anti-Entropy Sync
  (`runtime/evolution/regime-champion-memory.ss` & `federated-strategy-gossip.ss`).

  Standalone Lean 4 core module (zero external packages, `-DwarningAsError=true`).
-/

namespace Kontinuum.Adr0074.RegimeMemoryAgingAndAntiFlap

def clampRegimeU (u : Nat) : Nat := Nat.max 50 (Nat.min 200 u)

/-- Phase 44: Pure-integer neutral-mean utility aging matching `age-utility-toward-neutral-x100`.
    Contracts clamped utility `uc ∈ [50, 200]` monotonically toward neutral `100` as logical
    generations elapse, preventing ancient stale champions from permanently locking out fresh ones. -/
def ageUtilityTowardNeutral (u elapsed halfLife : Nat) : Nat :=
  let uc := clampRegimeU u
  if elapsed = 0 ∨ halfLife = 0 ∨ uc = 100 then uc
  else if 100 ≤ uc then
    100 + ((uc - 100) * halfLife) / (halfLife + elapsed)
  else
    100 - ((100 - uc) * halfLife) / (halfLife + elapsed)

private theorem div_mul_halfLife_le (a halfLife elapsed : Nat) :
    (a * halfLife) / (halfLife + elapsed) ≤ a := by
  by_cases hDen : halfLife + elapsed = 0
  · simp [hDen]
  · exact Nat.div_le_of_le_mul (by
      calc a * halfLife
          ≤ a * (halfLife + elapsed) := Nat.mul_le_mul_left a (Nat.le_add_right halfLife elapsed)
        _ = (halfLife + elapsed) * a := Nat.mul_comm _ _)

/-- Theorem 1 (Neutral-Mean Utility Aging Convex Contraction, Bounds & Exact Idempotence):
    For ALL `u`, `elapsed`, and `halfLife`:
    1. Aged utility stays strictly inside the convex hull `[min(uc, 100), max(uc, 100)]`.
    2. Aged utility stays strictly bounded inside `[50, 200]`.
    3. Zero elapsed time (`elapsed = 0`) is exact identity (`= uc`).
    4. Neutral utility (`u = 100`) is a fixed point (`= 100`). -/
theorem age_utility_convex_contraction_and_idempotence (u elapsed halfLife : Nat) :
    let uc := clampRegimeU u
    let res := ageUtilityTowardNeutral u elapsed halfLife
    Nat.min uc 100 ≤ res ∧
    res ≤ Nat.max uc 100 ∧
    50 ≤ res ∧
    res ≤ 200 ∧
    ageUtilityTowardNeutral u 0 halfLife = uc ∧
    ageUtilityTowardNeutral 100 elapsed halfLife = 100 := by
  dsimp only
  have hUcLo : 50 ≤ clampRegimeU u := Nat.le_max_left 50 _
  have hUcHi : clampRegimeU u ≤ 200 := by
    unfold clampRegimeU
    exact Nat.max_le.mpr ⟨by omega, Nat.min_le_left 200 u⟩
  have hId0 : ageUtilityTowardNeutral u 0 halfLife = clampRegimeU u := by
    unfold ageUtilityTowardNeutral
    simp
  have hFix100 : ageUtilityTowardNeutral 100 elapsed halfLife = 100 := by
    unfold ageUtilityTowardNeutral clampRegimeU
    simp
  refine ⟨?_, ?_, ?_, ?_, hId0, hFix100⟩
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact Nat.min_le_left _ _
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (Nat.min_le_right _ _) (Nat.le_add_right 100 _)
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (100 - clampRegimeU u) halfLife elapsed
        have hMin : Nat.min (clampRegimeU u) 100 ≤ clampRegimeU u := Nat.min_le_left _ _
        omega
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact Nat.le_max_left _ _
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (clampRegimeU u - 100) halfLife elapsed
        have hMax : clampRegimeU u ≤ Nat.max (clampRegimeU u) 100 := Nat.le_max_left _ _
        omega
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (Nat.sub_le 100 _) (Nat.le_max_right _ _)
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact hUcLo
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (by decide : 50 ≤ 100) (Nat.le_add_right 100 _)
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (100 - clampRegimeU u) halfLife elapsed
        omega
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact hUcHi
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (clampRegimeU u - 100) halfLife elapsed
        omega
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (Nat.sub_le 100 _) (by decide : 100 ≤ 200)

/-- Phase 44: Anti-flapping suppression cooldown gate on federated seeding matching
    `.seed-federated-champion!` in `regime-champion-memory.ss`. -/
def seedWithAntiFlapCooldown
    (oldId : Option Nat) (peerId : Nat)
    (curGen expiryGen shrunkU : Nat) (safe : Bool) : Option Nat × Bool :=
  if decide (curGen < expiryGen) then
    (oldId, true)
  else if safe && decide (100 < shrunkU) then
    (some peerId, false)
  else
    (oldId, false)

/-- Theorem 2 (Anti-Flapping Suppression Cooldown Blocks Lagging Re-Seed & Guarantees Finite Liveness):
    1. While `curGen < expiryGen`, lagging peer Anti-Entropy re-seeding is STRICTLY BLOCKED
       (returning `(oldId, blocked = true)`), eliminating seed <-> suppress ping-pong livelock.
    2. Once `expiryGen ≤ curGen`, any safe strictly positive proposal (`100 < shrunkU`) recovers
       cleanly (`(some peerId, blocked = false)`). -/
theorem antiflap_cooldown_blocks_lagging_reseed_and_recovers
    (oldId : Option Nat) (peerId curGen expiryGen shrunkU : Nat) (safe : Bool) :
    (curGen < expiryGen →
      seedWithAntiFlapCooldown oldId peerId curGen expiryGen shrunkU safe = (oldId, true)) ∧
    (expiryGen ≤ curGen → safe = true → 100 < shrunkU →
      seedWithAntiFlapCooldown oldId peerId curGen expiryGen shrunkU safe = (some peerId, false)) := by
  refine ⟨?_, ?_⟩
  · intro hLt
    unfold seedWithAntiFlapCooldown
    have hD : decide (curGen < expiryGen) = true := decide_eq_true hLt
    simp [hD]
  · intro hGe hSafe hGt
    unfold seedWithAntiFlapCooldown
    have hNotLt : ¬ (curGen < expiryGen) := by omega
    have hD1 : decide (curGen < expiryGen) = false := decide_eq_false hNotLt
    have hD2 : decide (100 < shrunkU) = true := decide_eq_true hGt
    simp [hD1, hSafe, hD2]

/-- Phase 44: Sybil-bounded evidence count emitted by evidence-weighted Anti-Entropy sync. -/
def clampAntiEntropyEvidence (rawEn maxPeerEvidence : Nat) : Nat :=
  Nat.max 1 (Nat.min (Nat.max 1 maxPeerEvidence) rawEn)

/-- Theorem 3 (Evidence-Weighted Anti-Entropy Sybil Cap & Positive Progress):
    Every Anti-Entropy champion proposal carries an evidence count strictly within
    `[1, max(1, maxPeerEvidence)]`, preserving statistical weight without Sybil amplification. -/
theorem evidence_weighted_anti_entropy_sybil_bounded (rawEn maxPeerEvidence : Nat) :
    1 ≤ clampAntiEntropyEvidence rawEn maxPeerEvidence ∧
    clampAntiEntropyEvidence rawEn maxPeerEvidence ≤ Nat.max 1 maxPeerEvidence := by
  unfold clampAntiEntropyEvidence
  refine ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨Nat.le_max_left 1 maxPeerEvidence, Nat.min_le_left _ _⟩⟩

end Kontinuum.Adr0074.RegimeMemoryAgingAndAntiFlap

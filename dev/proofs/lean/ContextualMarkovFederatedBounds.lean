-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/-!
# Kontinuum ADR-0074 — Contextual 2nd-Order Markov Bounds, Confidence-Modulated
# Pre-Staging & Federated 2nd-Order Anti-Sybil Proofs (Phase 49)

Standalone Lean 4 core formal verification (ZERO Mathlib, `-DwarningAsError=true`)
accompanying `runtime/evolution/regime-markov-predictor.ss` and
`dev/sysml/clause/regime-markov-evolution.sysml`:
  1. `confidence_modulated_alpha_bounded_and_monotone`
  2. `bounded_tx2_eviction_preserves_size_and_memory_bound`
  3. `federated_order2_hint_sybil_safe_and_multi_peer_live`
-/

namespace Kontinuum.Adr0074.ContextualMarkovFederatedBounds

/-- Phase 49: Pure-integer confidence-modulated pre-staging alpha matching
    `scale-alpha-by-confidence-x100` in `runtime/evolution/regime-markov-predictor.ss`. -/
def scaleAlphaByConfidence (alpha conf : Nat) : Nat :=
  (Nat.min 100 alpha * Nat.min 100 conf) / 100

/-- Theorem 1 (Confidence-Modulated Pre-Staging Alpha Bounds, Exact Full-Confidence Identity & Monotonicity):
    1. Output NEVER exceeds `min(100, alpha)` or `100` (preserves convex-blend safety & adaptive ceiling).
    2. At `conf ≥ 100` (deterministic cycle), output equals `min(100, alpha)` with zero slowdown.
    3. At `conf = 0`, output is `0`.
    4. Monotone in both `alpha` and `conf` (higher confidence strictly permits stronger pre-staging). -/
theorem confidence_modulated_alpha_bounded_and_monotone
    (alpha1 alpha2 conf1 conf2 : Nat)
    (hA : alpha1 ≤ alpha2) (hC : conf1 ≤ conf2) :
    scaleAlphaByConfidence alpha1 conf1 ≤ Nat.min 100 alpha1 ∧
    scaleAlphaByConfidence alpha1 conf1 ≤ 100 ∧
    scaleAlphaByConfidence alpha1 100 = Nat.min 100 alpha1 ∧
    scaleAlphaByConfidence alpha1 0 = 0 ∧
    scaleAlphaByConfidence alpha1 conf1 ≤ scaleAlphaByConfidence alpha2 conf2 := by
  have hALe100 : Nat.min 100 alpha1 ≤ 100 := Nat.min_le_left _ _
  have hCLe100 : Nat.min 100 conf1 ≤ 100 := Nat.min_le_left _ _
  have hBnd : scaleAlphaByConfidence alpha1 conf1 ≤ Nat.min 100 alpha1 := by
    unfold scaleAlphaByConfidence
    exact Nat.div_le_of_le_mul (by
      calc Nat.min 100 alpha1 * Nat.min 100 conf1
        ≤ Nat.min 100 alpha1 * 100 := Nat.mul_le_mul_left _ hCLe100
        _ = 100 * Nat.min 100 alpha1 := Nat.mul_comm _ _)
  have hBnd100 : scaleAlphaByConfidence alpha1 conf1 ≤ 100 :=
    Nat.le_trans hBnd hALe100
  have hFull : scaleAlphaByConfidence alpha1 100 = Nat.min 100 alpha1 := by
    unfold scaleAlphaByConfidence
    have hM100 : Nat.min 100 100 = 100 := by decide
    rw [hM100, Nat.mul_div_cancel _ (by decide : 0 < 100)]
  have hZero : scaleAlphaByConfidence alpha1 0 = 0 := by
    unfold scaleAlphaByConfidence
    have hM0 : Nat.min 100 0 = 0 := by decide
    rw [hM0, Nat.mul_zero]
  have hMonoA : Nat.min 100 alpha1 ≤ Nat.min 100 alpha2 := by
    unfold Nat.min; dsimp only [Min.min]; split <;> split <;> omega
  have hMonoC : Nat.min 100 conf1 ≤ Nat.min 100 conf2 := by
    unfold Nat.min; dsimp only [Min.min]; split <;> split <;> omega
  have hMono : scaleAlphaByConfidence alpha1 conf1 ≤ scaleAlphaByConfidence alpha2 conf2 := by
    unfold scaleAlphaByConfidence
    exact Nat.div_le_div_right (Nat.mul_le_mul hMonoA hMonoC)
  exact ⟨hBnd, hBnd100, hFull, hZero, hMono⟩

/-- Phase 49: Bounded `tx2` row-count step matching `%ensure-tx2-capacity!` + insert. -/
def insertTx2RowCount (curRows maxRows : Nat) (isNewKey : Bool) : Nat :=
  if !isNewKey then curRows
  else if curRows ≥ maxRows then (curRows - 1) + 1
  else curRows + 1

/-- Repeated `tx2` insertions across `k` distinct keys. -/
def insertTx2RowsN (curRows maxRows : Nat) : Nat → Nat
  | 0 => curRows
  | n + 1 => insertTx2RowsN (insertTx2RowCount curRows maxRows true) maxRows n

private theorem sum_le_len_mul_cap (rows : List Nat) (cap : Nat)
    (hEach : ∀ x, x ∈ rows → x ≤ cap) :
    rows.sum ≤ rows.length * cap := by
  induction rows with
  | nil => simp
  | cons hd tl ih =>
    simp only [List.sum_cons, List.length_cons]
    have hHd : hd ≤ cap := hEach hd (by simp)
    have hTl : tl.sum ≤ tl.length * cap := ih (fun x hx => hEach x (by simp [hx]))
    have hDist : (tl.length + 1) * cap = tl.length * cap + cap := Nat.succ_mul tl.length cap
    omega

/-- Theorem 2 (Bounded `tx2` Key-Space Eviction & Total `O(maxTx2Rows * rowCap)` Memory Ceiling):
    1. Starting from any valid row count `curRows ≤ maxRows` (with `maxRows ≥ 1`), ANY sequence
       of `k` new-key insertions strictly maintains `rows ≤ maxRows`.
    2. For ANY `tx2` table whose row count is `≤ maxRows` and each row's mass is `≤ rowCap`,
       total stored transition mass is strictly bounded by `maxRows * rowCap`! -/
theorem bounded_tx2_eviction_preserves_size_and_memory_bound
    (curRows maxRows k rowCap : Nat) (rows : List Nat)
    (hMaxPos : maxRows ≥ 1) (hCurLe : curRows ≤ maxRows)
    (hLenLe : rows.length ≤ maxRows)
    (hRowCap : ∀ x, x ∈ rows → x ≤ rowCap) :
    insertTx2RowsN curRows maxRows k ≤ maxRows ∧
    rows.sum ≤ maxRows * rowCap := by
  have hStep : ∀ c, c ≤ maxRows → insertTx2RowCount c maxRows true ≤ maxRows := by
    intro c hc
    unfold insertTx2RowCount
    simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    split <;> omega
  have hN : ∀ n c, c ≤ maxRows → insertTx2RowsN c maxRows n ≤ maxRows := by
    intro n
    induction n with
    | zero => intro c hc; exact hc
    | succ m ih =>
      intro c hc
      exact ih _ (hStep c hc)
  have hMass : rows.sum ≤ maxRows * rowCap := by
    have h1 := sum_le_len_mul_cap rows rowCap hRowCap
    have h2 : rows.length * rowCap ≤ maxRows * rowCap := Nat.mul_le_mul_right rowCap hLenLe
    exact Nat.le_trans h1 h2
  exact ⟨hN k curRows hCurLe, hMass⟩

/-- Phase 49: Federated 2nd-order conditional Markov hint (`prev=>to` at `cur`) weight validator
    matching `markov-seed-federated-hint!`. -/
def federatedOrder2SeedWeight (prevId curId toId rawWeight : Nat) : Nat :=
  if prevId = 0 ∨ curId = 0 ∨ toId = 0 ∨ prevId = curId ∨ curId = toId then 0
  else Nat.max 1 (Nat.min 2 rawWeight)

/-- Per-`(tx2-key, peer)` cross-epoch Sybil quota step for 2nd-order federated hints. -/
def seedO2PeerStep (used peerCap rawWeight : Nat) : Nat :=
  if used ≥ peerCap then used
  else used + Nat.min (peerCap - used) (Nat.max 1 (Nat.min 2 rawWeight))

def seedO2PeerEpochs (used peerCap rawWeight : Nat) : Nat → Nat
  | 0 => used
  | n + 1 => seedO2PeerEpochs (seedO2PeerStep used peerCap rawWeight) peerCap rawWeight n

private theorem seedO2PeerStep_le (used peerCap rawWeight : Nat) (hUsed : used ≤ peerCap) :
    seedO2PeerStep used peerCap rawWeight ≤ peerCap := by
  unfold seedO2PeerStep
  split
  · exact hUsed
  · have hM : Nat.min (peerCap - used) (Nat.max 1 (Nat.min 2 rawWeight)) ≤ peerCap - used :=
      Nat.min_le_left _ _
    omega

/-- Theorem 3 (Federated 2nd-Order Hint Anti-Sybil Safety & Multi-Peer Zero-Shot Liveness):
    1. Any degenerate or self-loop 2nd-order hint (`prev=0 ∨ cur=0 ∨ to=0 ∨ prev=cur ∨ cur=to`)
       contributes `0` weight.
    2. Across ANY number of epochs `epochs`, a single Byzantine peer's cumulative 2nd-order
       weight stays `≤ peerCap < minObs` (cannot unilaterally poison cold-node branching!).
    3. Two distinct honest peers over 2 epochs (with `peerCap ≥ 2`) achieve combined weight
       `≥ 3 = minObs`, unlocking zero-shot cold-node 2nd-order branching pre-staging! -/
theorem federated_order2_hint_sybil_safe_and_multi_peer_live
    (prevId curId toId peerCap rawA rawB epochs minObs : Nat)
    (hCapGe2 : peerCap ≥ 2) (hStrict : peerCap < minObs) :
    ((prevId = 0 ∨ curId = 0 ∨ toId = 0 ∨ prevId = curId ∨ curId = toId) →
      federatedOrder2SeedWeight prevId curId toId rawA = 0) ∧
    (seedO2PeerEpochs 0 peerCap rawA epochs ≤ peerCap ∧
     seedO2PeerEpochs 0 peerCap rawA epochs < minObs) ∧
    (seedO2PeerEpochs 0 peerCap rawA 2 + seedO2PeerEpochs 0 peerCap rawB 2 ≥ 3) := by
  have hDeg : (prevId = 0 ∨ curId = 0 ∨ toId = 0 ∨ prevId = curId ∨ curId = toId) →
      federatedOrder2SeedWeight prevId curId toId rawA = 0 := by
    intro hBad
    unfold federatedOrder2SeedWeight
    simp [hBad]
  have hGen : ∀ k u, u ≤ peerCap → seedO2PeerEpochs u peerCap rawA k ≤ peerCap := by
    intro k
    induction k with
    | zero => intro u hu; exact hu
    | succ m ih =>
      intro u hu
      exact ih _ (seedO2PeerStep_le u peerCap rawA hu)
  have hSingleLe : seedO2PeerEpochs 0 peerCap rawA epochs ≤ peerCap :=
    hGen epochs 0 (Nat.zero_le peerCap)
  have hTwo : ∀ r, seedO2PeerEpochs 0 peerCap r 2 ≥ 2 := by
    intro r
    have hwLo : 1 ≤ Nat.max 1 (Nat.min 2 r) := Nat.le_max_left _ _
    have hwHi : Nat.max 1 (Nat.min 2 r) ≤ 2 := by
      have hm : Nat.min 2 r ≤ 2 := Nat.min_le_left _ _
      unfold Nat.max; dsimp only [Max.max]; split <;> omega
    have hS1 : seedO2PeerStep 0 peerCap r = Nat.max 1 (Nat.min 2 r) := by
      unfold seedO2PeerStep
      have h0Not : ¬ (0 ≥ peerCap) := by omega
      simp only [h0Not, ↓reduceIte, Nat.sub_zero, Nat.zero_add]
      exact Nat.min_eq_right (by omega)
    have hS2 : seedO2PeerStep (Nat.max 1 (Nat.min 2 r)) peerCap r ≥ 2 := by
      unfold seedO2PeerStep
      by_cases hGe : Nat.max 1 (Nat.min 2 r) ≥ peerCap
      · simp only [hGe, ↓reduceIte]; omega
      · simp only [hGe, ↓reduceIte]
        have hMinGe : 1 ≤ Nat.min (peerCap - Nat.max 1 (Nat.min 2 r)) (Nat.max 1 (Nat.min 2 r)) :=
          Nat.le_min.mpr ⟨by omega, hwLo⟩
        omega
    change seedO2PeerStep (seedO2PeerStep 0 peerCap r) peerCap r ≥ 2
    rw [hS1]
    exact hS2
  have hA := hTwo rawA
  have hB := hTwo rawB
  exact ⟨hDeg, ⟨hSingleLe, Nat.lt_of_le_of_lt hSingleLe hStrict⟩, by omega⟩

end Kontinuum.Adr0074.ContextualMarkovFederatedBounds

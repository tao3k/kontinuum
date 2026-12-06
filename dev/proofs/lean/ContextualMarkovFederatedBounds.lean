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
  4. `lfu_lru_eviction_prefers_stale_over_fresh_and_weak_over_heavy`
  5. `full_memory_subsystem_strict_o1_bound`
  6. `local_authority_shield_preserves_settled_branch_and_admits_cold_or_agreeing`
  7. `phase50_unified_convergence_safety_and_boundedness`
  8. `drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety`
  9. `emmu_thrash_rule_trigger_and_waterfill_conservation`
  10. `phase51_closed_loop_drift_thaw_and_emmu_safety`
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

/-- Phase 50: LFU-LRU eviction comparator matching `%ensure-table-capacity!` and `ensure-ch!`:
    strictly prefers evicting smaller total weight (LFU), breaking ties by older touch stamp
    (LRU — zero lexicographic newcomer thrashing!), and finally by key order for determinism. -/
def lfuLruEvictFirst (totA ageA keyA totB ageB keyB : Nat) : Bool :=
  decide (totA < totB) ||
  (decide (totA = totB) && decide (ageA < ageB)) ||
  (decide (totA = totB) && decide (ageA = ageB) && decide (keyA < keyB))

/-- Theorem 4 (LFU-LRU Anti-Thrashing Order & Asymmetry):
    1. Strictly weaker row (`totA < totB`) is ALWAYS evicted ahead of heavier backbone (`totB`).
    2. On equal weight (`totA = totB`), strictly staler row (`ageA < ageB`) is ALWAYS evicted
       ahead of freshly-touched newcomer (`ageB`), completely independent of `keyA` vs `keyB`.
    3. Comparator is strictly asymmetric (`A < B → ¬(B < A)`). -/
theorem lfu_lru_eviction_prefers_stale_over_fresh_and_weak_over_heavy
    (totA ageA keyA totB ageB keyB : Nat) :
    (totA < totB → lfuLruEvictFirst totA ageA keyA totB ageB keyB = true) ∧
    (totA = totB ∧ ageA < ageB → lfuLruEvictFirst totA ageA keyA totB ageB keyB = true) ∧
    (lfuLruEvictFirst totA ageA keyA totB ageB keyB = true →
     lfuLruEvictFirst totB ageB keyB totA ageA keyA = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hLt
    unfold lfuLruEvictFirst
    simp [hLt]
  · rintro ⟨hEq, hAge⟩
    unfold lfuLruEvictFirst
    simp [hEq, hAge]
  · intro hAB
    unfold lfuLruEvictFirst at hAB ⊢
    simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at hAB
    simp only [Bool.or_eq_false_iff, Bool.and_eq_false_iff, decide_eq_false_iff_not]
    rcases hAB with (hT | ⟨hEq, hAge⟩) | ⟨⟨hEq, hAgeEq⟩, hKey⟩
    · refine ⟨⟨by omega, Or.inl (by omega)⟩, Or.inl (Or.inl (by omega))⟩
    · refine ⟨⟨by omega, Or.inr (by omega)⟩, Or.inl (Or.inr (by omega))⟩
    · refine ⟨⟨by omega, Or.inr (by omega)⟩, Or.inr (by omega)⟩

/-- Theorem 5 (Full-Subsystem Strict `O(1)` Memory Closure across `tx1`, `tx2`, and `champs`):
    Across ANY unbounded sequence of insertions `(k1, k2, kC)` and arbitrary table contents
    whose rows respect `rowCap`, the entire regime-evolution memory subsystem satisfies:
    `|tx1| ≤ maxTx1`, `|tx2| ≤ maxTx2`, `|champs| ≤ maxChamps`, AND combined memory footprint
    `rows1.sum + rows2.sum + curC ≤ (maxTx1 + maxTx2) * rowCap + maxChamps`! -/
theorem full_memory_subsystem_strict_o1_bound
    (cur1 cur2 curC maxTx1 maxTx2 maxChamps k1 k2 kC rowCap : Nat)
    (rows1 rows2 : List Nat)
    (hM1 : maxTx1 ≥ 1) (hM2 : maxTx2 ≥ 1) (hMC : maxChamps ≥ 1)
    (hC1 : cur1 ≤ maxTx1) (hC2 : cur2 ≤ maxTx2) (hCC : curC ≤ maxChamps)
    (hL1 : rows1.length ≤ maxTx1) (hL2 : rows2.length ≤ maxTx2)
    (hR1 : ∀ x, x ∈ rows1 → x ≤ rowCap) (hR2 : ∀ x, x ∈ rows2 → x ≤ rowCap) :
    insertTx2RowsN cur1 maxTx1 k1 ≤ maxTx1 ∧
    insertTx2RowsN cur2 maxTx2 k2 ≤ maxTx2 ∧
    insertTx2RowsN curC maxChamps kC ≤ maxChamps ∧
    rows1.sum + rows2.sum + curC ≤ (maxTx1 + maxTx2) * rowCap + maxChamps := by
  have h1 := bounded_tx2_eviction_preserves_size_and_memory_bound
    cur1 maxTx1 k1 rowCap rows1 hM1 hC1 hL1 hR1
  have h2 := bounded_tx2_eviction_preserves_size_and_memory_bound
    cur2 maxTx2 k2 rowCap rows2 hM2 hC2 hL2 hR2
  have h3 := bounded_tx2_eviction_preserves_size_and_memory_bound
    curC maxChamps kC rowCap [] hMC hCC (by simp) (by intro _ hx; simp at hx)
  have hDist : (maxTx1 + maxTx2) * rowCap = maxTx1 * rowCap + maxTx2 * rowCap :=
    Nat.add_mul maxTx1 maxTx2 rowCap
  refine ⟨h1.1, h2.1, h3.1, ?_⟩
  omega

/-- Phase 50: Local-Authority Heterogeneous Conflict Shield matching `%local-authority-conflicts?`:
    blocks a remote federated hint `remoteToId` iff local evidence on that row is ALREADY settled
    (`localTot ≥ authMinObs`, `localBest * 100 ≥ 80 * localTot`) AND contradicts `remoteToId`. -/
def localAuthorityShieldBlocks
    (localBest localTot authMinObs localBestId remoteToId : Nat) : Bool :=
  decide (0 < localTot) &&
  decide (authMinObs ≤ localTot) &&
  decide (80 * localTot ≤ localBest * 100) &&
  decide (localBestId ≠ remoteToId)

/-- Theorem 6 (Local-Authority Conflict Shield Soundness & Cold/Agreeing Liveness):
    1. Settled local authority (`0 < localTot`, `localTot ≥ authMinObs`, `localBest * 100 ≥ 80 * localTot`)
       strictly blocks contradicting remote hints (`localBestId ≠ remoteToId`) — zero dilution!
    2. Cold nodes (`localTot < authMinObs`) are NEVER blocked (preserves 100% zero-shot learning).
    3. Agreeing peers (`localBestId = remoteToId`) are NEVER blocked.
    4. Uncertain local nodes (`localBest * 100 < 80 * localTot`) are NEVER blocked. -/
theorem local_authority_shield_preserves_settled_branch_and_admits_cold_or_agreeing
    (localBest localTot authMinObs localBestId remoteToId : Nat) :
    ((0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ localBestId ≠ remoteToId) →
      localAuthorityShieldBlocks localBest localTot authMinObs localBestId remoteToId = true) ∧
    (localTot < authMinObs →
      localAuthorityShieldBlocks localBest localTot authMinObs localBestId remoteToId = false) ∧
    (localBestId = remoteToId →
      localAuthorityShieldBlocks localBest localTot authMinObs localBestId remoteToId = false) ∧
    (localBest * 100 < 80 * localTot →
      localAuthorityShieldBlocks localBest localTot authMinObs localBestId remoteToId = false) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · rintro ⟨hPos, hObs, hConf, hNe⟩
    unfold localAuthorityShieldBlocks
    simp [hPos, hObs, hConf, hNe]
  · intro hCold
    unfold localAuthorityShieldBlocks
    have hNot : ¬ (authMinObs ≤ localTot) := by omega
    simp [hNot]
  · intro hEq
    unfold localAuthorityShieldBlocks
    simp [hEq]
  · intro hUnc
    unfold localAuthorityShieldBlocks
    have hNot : ¬ (80 * localTot ≤ localBest * 100) := by omega
    simp [hNot]

/-- Theorem 7 (Phase 50 Master Composition — Unified Convergence Safety, Anti-Sybil & O(1) Boundedness):
    Composes confidence-modulated pre-staging safety, cross-epoch 2nd-order anti-Sybil + 2-peer
    liveness, LFU-LRU stale-over-fresh eviction, and local-authority conflict immunity in one theorem. -/
theorem phase50_unified_convergence_safety_and_boundedness
    (alpha conf peerCap rawA rawB epochs minObs totStale ageStale ageFresh keyS keyF
     localBest localTot authMinObs bestId conflictId : Nat)
    (hCap : peerCap ≥ 2) (hStrict : peerCap < minObs) (hAge : ageStale < ageFresh)
    (hSettled : 0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ bestId ≠ conflictId) :
    scaleAlphaByConfidence alpha conf ≤ Nat.min 100 alpha ∧
    seedO2PeerEpochs 0 peerCap rawA epochs < minObs ∧
    seedO2PeerEpochs 0 peerCap rawA 2 + seedO2PeerEpochs 0 peerCap rawB 2 ≥ 3 ∧
    lfuLruEvictFirst totStale ageStale keyS totStale ageFresh keyF = true ∧
    localAuthorityShieldBlocks localBest localTot authMinObs bestId conflictId = true ∧
    localAuthorityShieldBlocks localBest 0 authMinObs bestId conflictId = false := by
  have hConf := confidence_modulated_alpha_bounded_and_monotone alpha alpha conf conf (Nat.le_refl _) (Nat.le_refl _)
  have hFed := federated_order2_hint_sybil_safe_and_multi_peer_live 1 2 3 peerCap rawA rawB epochs minObs hCap hStrict
  have hLfu := lfu_lru_eviction_prefers_stale_over_fresh_and_weak_over_heavy totStale ageStale keyS totStale ageFresh keyF
  have hSh := local_authority_shield_preserves_settled_branch_and_admits_cold_or_agreeing localBest localTot authMinObs bestId conflictId
  have hCold := local_authority_shield_preserves_settled_branch_and_admits_cold_or_agreeing localBest 0 authMinObs bestId conflictId
  have hColdFalse : localAuthorityShieldBlocks localBest 0 authMinObs bestId conflictId = false := by
    by_cases hA : authMinObs = 0
    · unfold localAuthorityShieldBlocks; simp
    · exact hCold.2.1 (by omega)
  exact ⟨hConf.1, hFed.2.1.2, hFed.2.2, hLfu.2.1 ⟨rfl, hAge⟩, hSh.1 hSettled, hColdFalse⟩

/-- Phase 51: Drift-aware self-thawing local-authority shield matching `%seed-table-with-quota!`:
    locks contradicting remote hints while steady (`localDrifting = false`), and self-thaws
    when closed-loop alpha has damped (`curAlpha < maxAlpha`, `localDrifting = true`). -/
def driftAwareShieldBlocks
    (localBest localTot authMinObs localBestId remoteToId : Nat) (localDrifting : Bool) : Bool :=
  !localDrifting && localAuthorityShieldBlocks localBest localTot authMinObs localBestId remoteToId

/-- Theorem 8 (Drift-Aware Self-Thawing Shield & Unconditional Sybil Safety):
    1. While steady (`localDrifting = false`), settled contradicting remote hints are strictly blocked.
    2. While actively drifting (`localDrifting = true`), the shield self-thaws (`false`) to let
       corroborated cluster peers accelerate regime switchover.
    3. Even when thawed, cross-epoch per-peer Sybil quota STILL blocks 1 Byzantine peer (`< minObs`)
       while 2 honest peers achieve `≥ 3`! -/
theorem drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety
    (localBest localTot authMinObs localBestId remoteToId peerCap rawA rawB epochs minObs : Nat)
    (hCap : peerCap ≥ 2) (hStrict : peerCap < minObs)
    (hSettled : 0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ localBestId ≠ remoteToId) :
    driftAwareShieldBlocks localBest localTot authMinObs localBestId remoteToId false = true ∧
    driftAwareShieldBlocks localBest localTot authMinObs localBestId remoteToId true = false ∧
    seedO2PeerEpochs 0 peerCap rawA epochs < minObs ∧
    seedO2PeerEpochs 0 peerCap rawA 2 + seedO2PeerEpochs 0 peerCap rawB 2 ≥ 3 := by
  have hBase := (local_authority_shield_preserves_settled_branch_and_admits_cold_or_agreeing
    localBest localTot authMinObs localBestId remoteToId).1 hSettled
  have hSteady : driftAwareShieldBlocks localBest localTot authMinObs localBestId remoteToId false = true := by
    unfold driftAwareShieldBlocks
    simp [hBase]
  have hThaw : driftAwareShieldBlocks localBest localTot authMinObs localBestId remoteToId true = false := by
    unfold driftAwareShieldBlocks
    simp
  have hFed := federated_order2_hint_sybil_safe_and_multi_peer_live 1 2 3 peerCap rawA rawB epochs minObs hCap hStrict
  exact ⟨hSteady, hThaw, hFed.2.1.2, hFed.2.2⟩

/-- Phase 51: EMMU 32 GiB Expert-VM eviction thrash rule predicate matching Rule #8
    `emmu-expert-vm-thrash-boost` in `runtime/evolution/workload-feedback-mutator.ss`. -/
def emmuThrashRuleMatches (evictions prefetchHits : Nat) : Bool :=
  decide (0 < evictions) && decide (prefetchHits < evictions)

/-- Conserving single-step donor-to-lookahead transfer with floor `minFloor`. -/
def emmuLookaheadTransfer (donor target delta minFloor : Nat) : Nat × Nat :=
  let avail := if donor > minFloor then donor - minFloor else 0
  let moved := Nat.min delta avail
  (donor - moved, target + moved)

/-- Theorem 9 (EMMU Expert-VM Thrash Rule Soundness & Floor/Sum Conservation):
    1. Rule fires iff `evictions > 0 ∧ evictions > prefetchHits` (never fires on idle or prefetch-dominated waves).
    2. Whenever fired, reallocation into `'lookahead-ring` strictly conserves sum (`d' + t' = donor + target`),
       preserves donor floor (`donor ≥ minFloor → d' ≥ minFloor`), and never decreases target (`target ≤ t'`). -/
theorem emmu_thrash_rule_trigger_and_waterfill_conservation
    (evictions prefetchHits donor target delta minFloor : Nat)
    (hFloor : minFloor ≤ donor) :
    (emmuThrashRuleMatches evictions prefetchHits = true ↔ (0 < evictions ∧ prefetchHits < evictions)) ∧
    let out := emmuLookaheadTransfer donor target delta minFloor
    out.1 + out.2 = donor + target ∧
    minFloor ≤ out.1 ∧
    target ≤ out.2 := by
  have hIff : emmuThrashRuleMatches evictions prefetchHits = true ↔ (0 < evictions ∧ prefetchHits < evictions) := by
    unfold emmuThrashRuleMatches
    simp [Bool.and_eq_true, decide_eq_true_eq]
  unfold emmuLookaheadTransfer
  dsimp only
  split
  · have hLe : Nat.min delta (donor - minFloor) ≤ donor - minFloor := Nat.min_le_right _ _
    exact ⟨hIff, by omega, by omega, by omega⟩
  · have hM0 : Nat.min delta 0 = 0 := by
      unfold Nat.min; dsimp only [Min.min]; split <;> omega
    exact ⟨hIff, by omega, by omega, by omega⟩

/-- Theorem 10 (Phase 51 Master Composition — Closed-Loop Alpha Drift Thaw + EMMU Safety):
    Couples `curAlpha < maxAlpha` drift detection directly to shield self-thawing while preserving
    steady-state conflict isolation, anti-Sybil bounds, and EMMU waterfill floor/sum conservation. -/
theorem phase51_closed_loop_drift_thaw_and_emmu_safety
    (curAlpha maxAlpha localBest localTot authMinObs bestId conflictId
     peerCap rawA rawB epochs minObs donor target delta minFloor : Nat)
    (hMax : 0 < maxAlpha) (hDrift : curAlpha < maxAlpha)
    (hCap : peerCap ≥ 2) (hStrict : peerCap < minObs) (hFloor : minFloor ≤ donor)
    (hSettled : 0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ bestId ≠ conflictId) :
    let isDrifting := decide (0 < maxAlpha) && decide (curAlpha < maxAlpha)
    isDrifting = true ∧
    driftAwareShieldBlocks localBest localTot authMinObs bestId conflictId isDrifting = false ∧
    driftAwareShieldBlocks localBest localTot authMinObs bestId conflictId false = true ∧
    seedO2PeerEpochs 0 peerCap rawA epochs < minObs ∧
    (emmuLookaheadTransfer donor target delta minFloor).1 +
      (emmuLookaheadTransfer donor target delta minFloor).2 = donor + target := by
  have hIsD : (decide (0 < maxAlpha) && decide (curAlpha < maxAlpha)) = true := by
    simp [hMax, hDrift]
  have hSh := drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety
    localBest localTot authMinObs bestId conflictId peerCap rawA rawB epochs minObs hCap hStrict hSettled
  have hEmmu := emmu_thrash_rule_trigger_and_waterfill_conservation 10 2 donor target delta minFloor hFloor
  dsimp only
  rw [hIsD]
  exact ⟨rfl, hSh.2.1, hSh.1, hSh.2.2.1, hEmmu.2.1⟩

/-- Phase 52: Per-row-key scoped drift shield predicate.
    Only the specific Markov row key `(prev, from)` or `from` that actually experienced a
    local prediction miss enters `rowDrifting = true`; unrelated settled rows stay locked. -/
def rowScopedShieldBlocks
    (localBest localTot authMinObs localBestId remoteToId : Nat)
    (rowDrifting : Bool) : Bool :=
  driftAwareShieldBlocks localBest localTot authMinObs localBestId remoteToId rowDrifting

/-- Theorem 11 (Per-Row-Key Scoped Drift Self-Thawing & Cross-Row Isolation):
    When two distinct Markov rows `R1` and `R2` are both locally settled, a local prediction
    miss on `R1` (`rowDrifting1 = true`) self-thaws ONLY `R1` while keeping unrelated row `R2`
    (`rowDrifting2 = false`) strictly locked against contradicting peers — and even on the
    thawed row `R1`, single-peer Sybil flooding remains strictly bounded `< minObs` while
    2 honest peers retain quorum liveness. -/
theorem per_row_drift_thaw_isolates_stable_rows_and_thaws_drifting_row
    (best1 tot1 best2 tot2 authMinObs bestId1 conflictId1 bestId2 conflictId2
     peerCap rawA rawB epochs minObs : Nat)
    (hCap : peerCap ≥ 2) (hStrict : peerCap < minObs)
    (hSettled1 : 0 < tot1 ∧ authMinObs ≤ tot1 ∧ 80 * tot1 ≤ best1 * 100 ∧ bestId1 ≠ conflictId1)
    (hSettled2 : 0 < tot2 ∧ authMinObs ≤ tot2 ∧ 80 * tot2 ≤ best2 * 100 ∧ bestId2 ≠ conflictId2) :
    rowScopedShieldBlocks best1 tot1 authMinObs bestId1 conflictId1 true = false ∧
    rowScopedShieldBlocks best2 tot2 authMinObs bestId2 conflictId2 false = true ∧
    seedO2PeerEpochs 0 peerCap rawA epochs < minObs ∧
    seedO2PeerEpochs 0 peerCap rawA 2 + seedO2PeerEpochs 0 peerCap rawB 2 ≥ 3 := by
  have h1 := drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety
    best1 tot1 authMinObs bestId1 conflictId1 peerCap rawA rawB epochs minObs hCap hStrict hSettled1
  have h2 := drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety
    best2 tot2 authMinObs bestId2 conflictId2 peerCap rawA rawB epochs minObs hCap hStrict hSettled2
  exact ⟨h1.2.1, h2.1, h1.2.2.1, h1.2.2.2⟩

/-- Phase 52: Physical EMMU Expert-VM residency budget cap calculation matching
    `compute-safe-emmu-vm-budget-bytes` in `runtime/residency/lane-actuators.ss`. -/
def computeEmmuVmBudgetCap
    (laneBytes pinnedBytes minBudget maxBudget hostPressure : Nat) : Nat :=
  let floor := Nat.max minBudget pinnedBytes
  let safeHi := Nat.max maxBudget floor
  let raw := if hostPressure ≥ 2 then floor else laneBytes
  Nat.min (Nat.max raw floor) safeHi

/-- Theorem 12 (EMMU Expert-VM Physical Budget Actuator Safety & CRIT Collapse):
    1. Never truncates `pinnedBytes` regardless of `laneBytes` or `hostPressure`.
    2. Stays strictly within `[minBudget, maxBudget]` whenever `minBudget ≤ maxBudget` and
       `pinnedBytes ≤ maxBudget`.
    3. Under critical host pressure (`critPressure ≥ 2`), collapses immediately to
       `Nat.max minBudget pinnedBytes`, which never exceeds the normal-pressure allocation. -/
theorem emmu_vm_budget_actuator_safe_bounds_and_crit_yield
    (laneBytes pinnedBytes minBudget maxBudget normalPressure critPressure : Nat)
    (hMinMax : minBudget ≤ maxBudget)
    (hPinMax : pinnedBytes ≤ maxBudget)
    (hCrit : critPressure ≥ 2) :
    let normalOut := computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget normalPressure
    let critOut := computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget critPressure
    pinnedBytes ≤ normalOut ∧
    minBudget ≤ normalOut ∧
    normalOut ≤ maxBudget ∧
    critOut = Nat.max minBudget pinnedBytes ∧
    critOut ≤ normalOut := by
  dsimp only
  have hFloorLeMax : Nat.max minBudget pinnedBytes ≤ maxBudget :=
    Nat.max_le.mpr ⟨hMinMax, hPinMax⟩
  have hSafeHi : Nat.max maxBudget (Nat.max minBudget pinnedBytes) = maxBudget :=
    Nat.max_eq_left hFloorLeMax
  have hFloorLeNormal : Nat.max minBudget pinnedBytes ≤
      computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget normalPressure := by
    unfold computeEmmuVmBudgetCap
    dsimp only
    exact Nat.le_min.mpr ⟨Nat.le_max_right _ _, Nat.le_max_right _ _⟩
  have hNormalLeMax :
      computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget normalPressure ≤ maxBudget := by
    unfold computeEmmuVmBudgetCap
    dsimp only
    rw [hSafeHi]
    exact Nat.min_le_right _ _
  have hCritEq :
      computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget critPressure =
        Nat.max minBudget pinnedBytes := by
    unfold computeEmmuVmBudgetCap
    dsimp only
    simp only [hCrit, ite_true]
    exact Nat.le_antisymm
      (Nat.le_trans (Nat.min_le_left _ _) (Nat.max_le.mpr ⟨Nat.le_refl _, Nat.le_refl _⟩))
      (Nat.le_min.mpr ⟨Nat.le_max_right _ _, Nat.le_max_right _ _⟩)
  refine ⟨Nat.le_trans (Nat.le_max_right _ _) hFloorLeNormal,
          Nat.le_trans (Nat.le_max_left _ _) hFloorLeNormal,
          hNormalLeMax, hCritEq, ?_⟩
  rw [hCritEq]
  exact hFloorLeNormal

/-- Theorem 13 (Phase 52 Master Composition — Row-Scoped Drift Isolation + EMMU Closed Loop):
    Unites per-row-key scoped drift self-thawing (Thm 11), EMMU Expert-VM physical budget
    actuator non-truncation & CRIT collapse (Thm 12), and EMMU thrash rule waterfill sum/floor
    conservation (Thm 9) into one closed-loop safety certificate. -/
theorem phase52_emmu_closed_loop_and_row_scoped_isolation
    (best1 tot1 best2 tot2 authMinObs bestId1 conflictId1 bestId2 conflictId2
     peerCap rawA rawB epochs minObs
     laneBytes pinnedBytes minBudget maxBudget normalPressure critPressure
     donor target delta minFloor : Nat)
    (hCap : peerCap ≥ 2) (hStrict : peerCap < minObs)
    (hSettled1 : 0 < tot1 ∧ authMinObs ≤ tot1 ∧ 80 * tot1 ≤ best1 * 100 ∧ bestId1 ≠ conflictId1)
    (hSettled2 : 0 < tot2 ∧ authMinObs ≤ tot2 ∧ 80 * tot2 ≤ best2 * 100 ∧ bestId2 ≠ conflictId2)
    (hMinMax : minBudget ≤ maxBudget) (hPinMax : pinnedBytes ≤ maxBudget)
    (hCrit : critPressure ≥ 2) (hFloor : minFloor ≤ donor) :
    rowScopedShieldBlocks best1 tot1 authMinObs bestId1 conflictId1 true = false ∧
    rowScopedShieldBlocks best2 tot2 authMinObs bestId2 conflictId2 false = true ∧
    seedO2PeerEpochs 0 peerCap rawA epochs < minObs ∧
    pinnedBytes ≤ computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget normalPressure ∧
    computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget critPressure =
      Nat.max minBudget pinnedBytes ∧
    (emmuLookaheadTransfer donor target delta minFloor).1 +
      (emmuLookaheadTransfer donor target delta minFloor).2 = donor + target := by
  have hIso := per_row_drift_thaw_isolates_stable_rows_and_thaws_drifting_row
    best1 tot1 best2 tot2 authMinObs bestId1 conflictId1 bestId2 conflictId2
    peerCap rawA rawB epochs minObs hCap hStrict hSettled1 hSettled2
  have hAct := emmu_vm_budget_actuator_safe_bounds_and_crit_yield
    laneBytes pinnedBytes minBudget maxBudget normalPressure critPressure hMinMax hPinMax hCrit
  have hEmmu := emmu_thrash_rule_trigger_and_waterfill_conservation 18 4 donor target delta minFloor hFloor
  exact ⟨hIso.1, hIso.2.1, hIso.2.2.1, hAct.1, hAct.2.2.2.1, hEmmu.2.1⟩

/-- Phase 53: Bounded drift-epoch TTL predicate matching `markov-row-drifting?` in
    `runtime/evolution/regime-markov-predictor.ss`. -/
def driftRowActiveAt (nowSeq expirySeq : Nat) : Bool :=
  decide (nowSeq < expirySeq)

/-- Theorem 14 (Bounded Drift-Epoch TTL Auto-Relock):
    1. Immediately upon marking (`nowSeq = markSeq`) with `ttl ≥ 1`, the row enters active thaw.
    2. For ANY `nowSeq ≥ markSeq + ttl`, even with zero subsequent hits or LFU-LRU evictions,
       the row automatically expires (`false`) and a locally settled branch fail-closed re-locks
       against contradicting remote peer hints! -/
theorem drift_ttl_auto_relocks_stale_row_after_horizon
    (markSeq ttl curSeq localBest localTot authMinObs bestId conflictId : Nat)
    (hTtl : 1 ≤ ttl)
    (hExpired : markSeq + ttl ≤ curSeq)
    (hSettled : 0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ bestId ≠ conflictId) :
    driftRowActiveAt markSeq (markSeq + ttl) = true ∧
    driftRowActiveAt curSeq (markSeq + ttl) = false ∧
    rowScopedShieldBlocks localBest localTot authMinObs bestId conflictId
      (driftRowActiveAt curSeq (markSeq + ttl)) = true := by
  have hActive : driftRowActiveAt markSeq (markSeq + ttl) = true := by
    unfold driftRowActiveAt
    simp [decide_eq_true_eq]
    omega
  have hExp : driftRowActiveAt curSeq (markSeq + ttl) = false := by
    unfold driftRowActiveAt
    simp [decide_eq_false_iff_not]
    omega
  have hLock := (drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety
    localBest localTot authMinObs bestId conflictId 2 1 1 1 3 (by omega) (by omega) hSettled).1
  refine ⟨hActive, hExp, ?_⟩
  rw [hExp]
  exact hLock

/-- Phase 53: Live C11 `kont_emmu_vm_set_budget` post-reclaim resident expert byte model.
    Only QSBR-safe (`cpuSafe > retire ∧ gpuFence > retire`) non-pinned cold slabs contribute
    to `reclaimableSafe`; pinned backbone bytes are disjoint and never evicted. -/
def emmuVmSetBudgetPost (residentBefore newBudget reclaimableSafe : Nat) : Nat :=
  residentBefore - Nat.min (residentBefore - newBudget) reclaimableSafe

/-- Theorem 15 (Live C11 EMMU Expert-VM Hot Budget Resize, CRIT Collapse & QSBR Non-Eviction):
    1. Post-resize resident bytes never exceed `residentBefore` (no inflation/underflow).
    2. Whenever sufficient QSBR-safe cold slabs exist (`residentBefore - newBudget ≤ reclaimableSafe`),
       `residentAfter ≤ newBudget` — including `newBudget = 0` CRIT collapse (`residentAfter = 0`).
    3. Whenever zero slabs are QSBR-safe (`reclaimableSafe = 0`, e.g., GPU fence in-flight or
       only pinned backbone remains), zero slabs are evicted (`residentAfter = residentBefore`). -/
theorem emmu_vm_hot_budget_resize_preserves_pinned_and_qsbr_reclaim
    (residentBefore newBudget reclaimableSafe : Nat) :
    emmuVmSetBudgetPost residentBefore newBudget reclaimableSafe ≤ residentBefore ∧
    (residentBefore - newBudget ≤ reclaimableSafe →
      emmuVmSetBudgetPost residentBefore newBudget reclaimableSafe ≤ newBudget) ∧
    (residentBefore ≤ reclaimableSafe →
      emmuVmSetBudgetPost residentBefore 0 reclaimableSafe = 0) ∧
    emmuVmSetBudgetPost residentBefore newBudget 0 = residentBefore := by
  refine ⟨Nat.sub_le _ _, ?_, ?_, ?_⟩
  · intro hSuff
    unfold emmuVmSetBudgetPost
    have hEq : Nat.min (residentBefore - newBudget) reclaimableSafe = residentBefore - newBudget :=
      Nat.le_antisymm (Nat.min_le_left _ _) (Nat.le_min.mpr ⟨Nat.le_refl _, hSuff⟩)
    rw [hEq]
    omega
  · intro hAll
    unfold emmuVmSetBudgetPost
    have hSub0 : residentBefore - 0 = residentBefore := Nat.sub_zero _
    rw [hSub0]
    have hEq : Nat.min residentBefore reclaimableSafe = residentBefore :=
      Nat.le_antisymm (Nat.min_le_left _ _) (Nat.le_min.mpr ⟨Nat.le_refl _, hAll⟩)
    rw [hEq, Nat.sub_self]
  · unfold emmuVmSetBudgetPost
    have hMin0 : Nat.min (residentBefore - newBudget) 0 = 0 := by
      exact Nat.le_antisymm (Nat.min_le_right _ _) (Nat.zero_le _)
    rw [hMin0, Nat.sub_zero]

/-- Theorem 16 (Phase 53 Master Composition — 6/6 Live EMMU Closed Loop + Bounded Drift TTL):
    Unites live C11 `kont_emmu_vm_set_budget` CRIT collapse & QSBR non-eviction (Thm 15),
    actuator pinned-backbone non-truncation (Thm 12), bounded drift-epoch TTL auto-relock
    (Thm 14), and unconditional single-peer anti-Sybil safety (Thm 11). -/
theorem phase53_six_lane_emmu_live_closed_loop_and_bounded_drift_ttl
    (markSeq ttl curSeq localBest localTot authMinObs bestId conflictId
     peerCap rawA epochs minObs
     laneBytes pinnedBytes minBudget maxBudget normalPressure critPressure
     residentBefore newBudget reclaimableSafe : Nat)
    (hTtl : 1 ≤ ttl) (hExpired : markSeq + ttl ≤ curSeq)
    (hCap : peerCap ≥ 2) (hStrict : peerCap < minObs)
    (hSettled : 0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ bestId ≠ conflictId)
    (hMinMax : minBudget ≤ maxBudget) (hPinMax : pinnedBytes ≤ maxBudget)
    (hCrit : critPressure ≥ 2)
    (hSuff : residentBefore - newBudget ≤ reclaimableSafe) :
    driftRowActiveAt curSeq (markSeq + ttl) = false ∧
    rowScopedShieldBlocks localBest localTot authMinObs bestId conflictId
      (driftRowActiveAt curSeq (markSeq + ttl)) = true ∧
    seedO2PeerEpochs 0 peerCap rawA epochs < minObs ∧
    pinnedBytes ≤ computeEmmuVmBudgetCap laneBytes pinnedBytes minBudget maxBudget normalPressure ∧
    emmuVmSetBudgetPost residentBefore newBudget reclaimableSafe ≤ newBudget ∧
    emmuVmSetBudgetPost residentBefore newBudget 0 = residentBefore := by
  have hDrift := drift_ttl_auto_relocks_stale_row_after_horizon
    markSeq ttl curSeq localBest localTot authMinObs bestId conflictId hTtl hExpired hSettled
  have hAct := emmu_vm_budget_actuator_safe_bounds_and_crit_yield
    laneBytes pinnedBytes minBudget maxBudget normalPressure critPressure hMinMax hPinMax hCrit
  have hVm := emmu_vm_hot_budget_resize_preserves_pinned_and_qsbr_reclaim
    residentBefore newBudget reclaimableSafe
  have hSyb := (drift_aware_shield_blocks_steady_thaws_drifting_and_keeps_sybil_safety
    localBest localTot authMinObs bestId conflictId peerCap rawA 1 epochs minObs hCap hStrict hSettled).2.2.1
  exact ⟨hDrift.2.1, hDrift.2.2, hSyb, hAct.1, hVm.2.1 hSuff, hVm.2.2.2⟩

/-- Phase 54: Pure-integer pressure-adaptive stratum threshold matching
    `compute-pressure-adaptive-stratum-bps` in `runtime/residency/composable-residency-mesh.ss`. -/
def computeAdaptiveStratumMinBps (baseBps hostPressure headroomX100 : Nat) : Nat :=
  let base := if baseBps ≤ 10000 then baseBps else 10000
  let hr := if headroomX100 ≤ 100 then headroomX100 else 100
  if hostPressure ≥ 2 then 10000
  else
    let hPen := if hr < 50 then (50 - hr) * 60 else 0
    let wPen := if hostPressure = 1 then 2000 else 0
    let raw := base + hPen + wPen
    if raw ≤ 10000 then raw else 10000

/-- Open-stratum classification under pressure: pinned hot experts ALWAYS stay in
    `0 = NativeZeroCopyStratum.`, regardless of pressure or adaptive threshold! -/
def classifyExpertUnderPressure
    (hitBps baseBps hostPressure headroomX100 : Nat) (isPinnedHot : Bool) : Nat :=
  if isPinnedHot then 0
  else if hitBps ≥ computeAdaptiveStratumMinBps baseBps hostPressure headroomX100 then 0
  else 1

/-- Theorem 17 (ADR-0074 Milestone #100 — Pressure-Adaptive Strata Monotonicity & Pinned Invariance):
    1. Bounded strictly in `[baseBps, 10000]` whenever `baseBps ≤ 10000`.
    2. Monotone non-decreasing with host pressure: `p=0 ≤ p=1 ≤ p=2 = 10000`.
    3. Monotone non-increasing with headroom (`hr1 ≤ hr2 → thresh(hr2) ≤ thresh(hr1)`).
    4. Pinned hot experts (`isPinnedHot = true`) are NEVER downgraded under any pressure. -/
theorem pressure_adaptive_stratum_threshold_monotone_and_pinned_invariant
    (hitBps baseBps hostPressure hr1 hr2 : Nat)
    (hBase : baseBps ≤ 10000) (hHr : hr1 ≤ hr2) :
    (baseBps ≤ computeAdaptiveStratumMinBps baseBps hostPressure hr1 ∧
     computeAdaptiveStratumMinBps baseBps hostPressure hr1 ≤ 10000) ∧
    (computeAdaptiveStratumMinBps baseBps 0 hr1 ≤ computeAdaptiveStratumMinBps baseBps 1 hr1 ∧
     computeAdaptiveStratumMinBps baseBps 1 hr1 ≤ computeAdaptiveStratumMinBps baseBps 2 hr1 ∧
     computeAdaptiveStratumMinBps baseBps 2 hr1 = 10000) ∧
    computeAdaptiveStratumMinBps baseBps hostPressure hr2 ≤
      computeAdaptiveStratumMinBps baseBps hostPressure hr1 ∧
    classifyExpertUnderPressure hitBps baseBps hostPressure hr1 true = 0 := by
  have hBounds : baseBps ≤ computeAdaptiveStratumMinBps baseBps hostPressure hr1 ∧
      computeAdaptiveStratumMinBps baseBps hostPressure hr1 ≤ 10000 := by
    unfold computeAdaptiveStratumMinBps; dsimp only
    repeat (first | split | omega)
  have hPress : computeAdaptiveStratumMinBps baseBps 0 hr1 ≤ computeAdaptiveStratumMinBps baseBps 1 hr1 ∧
      computeAdaptiveStratumMinBps baseBps 1 hr1 ≤ computeAdaptiveStratumMinBps baseBps 2 hr1 ∧
      computeAdaptiveStratumMinBps baseBps 2 hr1 = 10000 := by
    unfold computeAdaptiveStratumMinBps; dsimp only
    repeat (first | split | omega)
  have hHead : computeAdaptiveStratumMinBps baseBps hostPressure hr2 ≤
      computeAdaptiveStratumMinBps baseBps hostPressure hr1 := by
    unfold computeAdaptiveStratumMinBps; dsimp only
    repeat (first | split | omega)
  have hPin : classifyExpertUnderPressure hitBps baseBps hostPressure hr1 true = 0 := by
    unfold classifyExpertUnderPressure; rfl
  exact ⟨hBounds, hPress, hHead, hPin⟩

/-- Phase 54: Non-cannibalizing dual-target conserving waterfill matching
    `shift-lane-weight-multi-target-waterfill` in `runtime/evolution/workload-feedback-mutator.ss`. -/
def dualTargetWaterfill (donor t1 t2 delta minFloor : Nat) : Nat × Nat × Nat :=
  let q2 := delta / 2
  let q1 := delta - q2
  let avail1 := if donor > minFloor then donor - minFloor else 0
  let m1 := if q1 ≤ avail1 then q1 else avail1
  let d1 := donor - m1
  let avail2 := if d1 > minFloor then d1 - minFloor else 0
  let m2 := if q2 ≤ avail2 then q2 else avail2
  (d1 - m2, t1 + m1, t2 + m2)

/-- Theorem 18 (#101 — Multi-Target Waterfill Sum/Floor Conservation & Non-Cannibalization):
    Splitting `delta` across co-targeted lanes (e.g. `'emmu-vm` + `'lookahead-ring`) strictly:
    1. Conserves exact total sum (`d' + t1' + t2' = donor + t1 + t2`),
    2. Preserves donor floor (`minFloor ≤ donor → minFloor ≤ d'`),
    3. Guarantees non-cannibalization (`t1 ≤ t1' ∧ t2 ≤ t2'`). -/
theorem multi_target_waterfill_conserves_sum_floors_and_non_cannibalization
    (donor t1 t2 delta minFloor : Nat) (hFloor : minFloor ≤ donor) :
    let out := dualTargetWaterfill donor t1 t2 delta minFloor
    out.1 + out.2.1 + out.2.2 = donor + t1 + t2 ∧
    minFloor ≤ out.1 ∧
    t1 ≤ out.2.1 ∧
    t2 ≤ out.2.2 := by
  unfold dualTargetWaterfill; dsimp only
  repeat (first | split | omega)

/-- Theorem 19 (#102 — Phase 54 Century Master Composition):
    Unites pressure-adaptive open strata demotion & pinned invariance (Thm 17 / #100),
    non-cannibalizing multi-target waterfill (Thm 18 / #101), C11 EMMU hot budget resize &
    QSBR race protection (Thm 15), and bounded drift-epoch TTL auto-relock (Thm 14). -/
theorem phase54_century_closed_loop_strata_and_multi_target_waterfill
    (hitBps baseBps hostPressure hr1 hr2 donor t1 t2 delta minFloor
     residentBefore newBudget reclaimableSafe markSeq ttl curSeq
     localBest localTot authMinObs bestId conflictId : Nat)
    (hBase : baseBps ≤ 10000) (hHr : hr1 ≤ hr2) (hFloor : minFloor ≤ donor)
    (hSuff : residentBefore - newBudget ≤ reclaimableSafe)
    (hTtl : 1 ≤ ttl) (hExpired : markSeq + ttl ≤ curSeq)
    (hSettled : 0 < localTot ∧ authMinObs ≤ localTot ∧ 80 * localTot ≤ localBest * 100 ∧ bestId ≠ conflictId) :
    classifyExpertUnderPressure hitBps baseBps hostPressure hr1 true = 0 ∧
    computeAdaptiveStratumMinBps baseBps hostPressure hr2 ≤
      computeAdaptiveStratumMinBps baseBps hostPressure hr1 ∧
    (dualTargetWaterfill donor t1 t2 delta minFloor).1 +
      (dualTargetWaterfill donor t1 t2 delta minFloor).2.1 +
      (dualTargetWaterfill donor t1 t2 delta minFloor).2.2 = donor + t1 + t2 ∧
    emmuVmSetBudgetPost residentBefore newBudget reclaimableSafe ≤ newBudget ∧
    rowScopedShieldBlocks localBest localTot authMinObs bestId conflictId
      (driftRowActiveAt curSeq (markSeq + ttl)) = true := by
  have h17 := pressure_adaptive_stratum_threshold_monotone_and_pinned_invariant
    hitBps baseBps hostPressure hr1 hr2 hBase hHr
  have h18 := multi_target_waterfill_conserves_sum_floors_and_non_cannibalization
    donor t1 t2 delta minFloor hFloor
  have h15 := emmu_vm_hot_budget_resize_preserves_pinned_and_qsbr_reclaim
    residentBefore newBudget reclaimableSafe
  have h14 := drift_ttl_auto_relocks_stale_row_after_horizon
    markSeq ttl curSeq localBest localTot authMinObs bestId conflictId hTtl hExpired hSettled
  exact ⟨h17.2.2.2, h17.2.2.1, h18.1, h15.2.1 hSuff, h14.2.2⟩

end Kontinuum.Adr0074.ContextualMarkovFederatedBounds

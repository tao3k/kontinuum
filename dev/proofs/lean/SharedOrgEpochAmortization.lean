-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.SharedOrgEpochAmortization

/-!
  Model 1: Peer-to-Peer Shared `Org-mode as Context` (Zero Main/Sub-Agent Hierarchy).

  Red-Team / Blue-Team formalization of cross-agent prefix caching over a single
  shared 1,000–10,000-owner Org/ASP structural context:
    1. Siloed Main/Sub-Agent chats duplicate cold prefix `P` across all `A` agents.
    2. Naive mutable shared prefix self-sabotages: `A` concurrent peer writers
       invalidate the shared prefix every turn (`A * R * P` recomputed tokens).
    3. Frozen `L0/L1` Epoch Snapshot + ASCENT Scope-Filtered `L2/L3` Delta Tail
       amortizes one `P` build across all `A` peers and `R` rounds.
    4. Exact Discrete Global Optimality Theorem: exact integer compaction period
       `R*` minimizing per-round amortized cost over ALL `R ≥ 1` (no calculus gaps).
    5. Red-Team Falsifier: when scoped churn exceeds `2 * P` (100% overlap /
       root thrashing), `R* = 1` and frozen epochs collapse to rebuilding every round.
    6. Symmetric Peer CAS Claiming: zero Main Agent needed; at most one peer wins
       an unclaimed Org task, preventing duplicate work and stale-epoch split-brain.
-/

-- ============================================================================
-- 1. Cost Functions (Scaled by 2 to Stay Exact in `Nat` Without Division)
-- ============================================================================

/-- Twice the total variable tokens (excluding fixed per-turn `L3` work common
    to both policies) across an epoch of `R` rounds by `A` peer agents:
      - 1 frozen `L0/L1` backbone prefill of `P` tokens (shared by all `A` peers)
      - Cumulative ASCENT scope-filtered delta tail: `A * dScope * R * (R - 1) / 2`. -/
def epochVar2 (A P dScope R : Nat) : Nat :=
  2 * P + A * dScope * R * (R - 1)

/-- Twice the total tokens (including common per-turn active `L3` slice) across
    `R` rounds of `A` peer agents under the Frozen Epoch policy. -/
def epochTotal2 (A P L3 dScope R : Nat) : Nat :=
  epochVar2 A P dScope R + 2 * A * R * L3

/-- Twice the total tokens under Naive Mutable Shared Prefix (every peer write
    mutates `L0/L1` in place, invalidating the shared prefix for every peer turn). -/
def mutableTotal2 (A P L3 R : Nat) : Nat :=
  2 * A * R * (P + L3)

/-- Twice the total tokens under Siloed Main/Sub-Agent private transcripts where
    each of the `A` agents builds its own cold prefix `P` and accumulates its
    own private transcript delta `dPriv` across `R` rounds (zero cross-agent sharing). -/
def siloedTotal2 (A P L3 dPriv R : Nat) : Nat :=
  2 * A * P + A * dPriv * R * (R - 1) + 2 * A * R * L3

-- ============================================================================
-- 2. Exact Advantage vs Naive Mutable Prefix & Siloed Main/Sub-Agent Hierarchy
-- ============================================================================

/-- Frozen `L0/L1` Epoch strictly beats Naive Mutable Shared Prefix iff the
    single cold backbone build plus cumulative scoped deltas is strictly smaller
    than re-prefilling `P` on all `A * R` turns. -/
theorem frozen_beats_mutable_iff (A P L3 dScope R : Nat) :
    epochTotal2 A P L3 dScope R < mutableTotal2 A P L3 R ↔
      2 * P + A * dScope * R * (R - 1) < 2 * A * R * P := by
  unfold epochTotal2 epochVar2 mutableTotal2
  have h : 2 * A * R * (P + L3) = 2 * A * R * P + 2 * A * R * L3 := by
    rw [Nat.mul_add]
  rw [h]
  omega

/-- Exact 10× gate against Naive Mutable Shared Prefix (including cold build
    and all `L3` active work!). -/
theorem tenfold_vs_mutable_iff (A P L3 dScope R : Nat) :
    10 * epochTotal2 A P L3 dScope R ≤ mutableTotal2 A P L3 R ↔
      10 * (2 * P + A * dScope * R * (R - 1)) + 18 * A * R * L3 ≤ 2 * A * R * P := by
  unfold epochTotal2 epochVar2 mutableTotal2
  have h : 2 * A * R * (P + L3) = 2 * A * R * P + 2 * A * R * L3 := Nat.mul_add ..
  have h18 : 18 * A * R * L3 = 9 * (2 * A * R * L3) := by
    change (9 * 2) * A * R * L3 = 9 * (2 * A * R * L3)
    ac_rfl
  rw [h, h18]
  omega

/-- Against Siloed Main/Sub-Agent transcripts (even when private delta equals
    scoped delta), sharing ONE frozen `L0/L1` backbone across `A` peer agents
    saves exactly `(A - 1) * P` cold-prefix tokens per epoch (and more when
    private transcripts also bloat with summarization hops!). -/
theorem shared_beats_siloed (A P L3 dScope dPriv R : Nat)
    (hA : 1 ≤ A) (hd : dScope ≤ dPriv) :
    epochTotal2 A P L3 dScope R + 2 * (A - 1) * P ≤ siloedTotal2 A P L3 dPriv R := by
  unfold epochTotal2 epochVar2 siloedTotal2
  have h1 : 2 * P + 2 * (A - 1) * P = 2 * A * P := by
    have ha : 1 + (A - 1) = A := by omega
    calc
      2 * P + 2 * (A - 1) * P = 2 * (1 * P) + 2 * ((A - 1) * P) := by
        simp [Nat.mul_assoc]
      _ = 2 * ((1 + (A - 1)) * P) := by
        rw [Nat.add_mul, Nat.mul_add]
      _ = 2 * A * P := by
        rw [ha, Nat.mul_assoc]
  have h2 : A * dScope * R * (R - 1) ≤ A * dPriv * R * (R - 1) := by
    apply Nat.mul_le_mul_right
    apply Nat.mul_le_mul_right
    exact Nat.mul_le_mul_left A hd
  omega

-- ============================================================================
-- 3. Exact Discrete Global Optimality of the Epoch Compaction Period `R*`
-- ============================================================================

/-- Compare amortized per-round variable cost of period `R1` vs period `R2`:
    `(epochVar2 R1) / (2 * R1) ≤ (epochVar2 R2) / (2 * R2)` written exactly
    via cross-multiplication without rational rounding. -/
def avgCostLeq (A P dScope R1 R2 : Nat) : Prop :=
  R2 * epochVar2 A P dScope R1 ≤ R1 * epochVar2 A P dScope R2

private theorem step_algebra (A P dScope R : Nat) (hR : 1 ≤ R) :
    R * epochVar2 A P dScope (R + 1) =
      2 * R * P + A * dScope * (R - 1) * R * (R + 1) + A * dScope * R * (R + 1) ∧
    (R + 1) * epochVar2 A P dScope R =
      2 * R * P + A * dScope * (R - 1) * R * (R + 1) + 2 * P := by
  unfold epochVar2
  have hsub1 : R + 1 - 1 = R := by omega
  rw [hsub1]
  have hr : (R - 1) + 1 = R := by omega
  constructor
  · have t1 : R * (2 * P) = 2 * R * P := by ac_rfl
    have t2 : R * (A * dScope * (R + 1) * R) = ((R - 1) + 1) * (A * dScope * R * (R + 1)) := by
      rw [hr]; ac_rfl
    have t3 : ((R - 1) + 1) * (A * dScope * R * (R + 1)) =
        A * dScope * (R - 1) * R * (R + 1) + A * dScope * R * (R + 1) := by
      rw [Nat.add_mul, Nat.one_mul]
      have c : (R - 1) * (A * dScope * R * (R + 1)) = A * dScope * (R - 1) * R * (R + 1) := by ac_rfl
      rw [c]
    rw [Nat.mul_add, t1, t2, t3]
    omega
  · have t1 : (R + 1) * (2 * P) = 2 * R * P + 2 * P := by
      rw [Nat.add_mul, Nat.one_mul]
      have c : R * (2 * P) = 2 * R * P := by ac_rfl
      rw [c]
    have t2 : (R + 1) * (A * dScope * R * (R - 1)) = A * dScope * (R - 1) * R * (R + 1) := by
      ac_rfl
    rw [Nat.mul_add, t1, t2]
    omega

/-- Exact discrete first-difference identity: stepping from `R` to `R + 1`
    decreases amortized per-round cost iff `A * dScope * R * (R + 1) ≤ 2 * P`. -/
theorem step_right_iff (A P dScope R : Nat) (hR : 1 ≤ R) :
    avgCostLeq A P dScope (R + 1) R ↔ A * dScope * R * (R + 1) ≤ 2 * P := by
  unfold avgCostLeq
  obtain ⟨hl, hr⟩ := step_algebra A P dScope R hR
  rw [hl, hr]
  omega

/-- Exact reverse step: `R` beats `R + 1` iff `2 * P ≤ A * dScope * R * (R + 1)`. -/
theorem step_left_iff (A P dScope R : Nat) (hR : 1 ≤ R) :
    avgCostLeq A P dScope R (R + 1) ↔ 2 * P ≤ A * dScope * R * (R + 1) := by
  unfold avgCostLeq
  obtain ⟨hl, hr⟩ := step_algebra A P dScope R hR
  rw [hl, hr]
  omega

/-- Transitivity of cross-multiplied average cost comparison on positive periods. -/
theorem avgCostLeq_trans (A P dScope R1 R2 R3 : Nat) (h2 : 0 < R2)
    (h12 : avgCostLeq A P dScope R1 R2) (h23 : avgCostLeq A P dScope R2 R3) :
    avgCostLeq A P dScope R1 R3 := by
  unfold avgCostLeq at *
  have m1 : R3 * (R2 * epochVar2 A P dScope R1) ≤ R3 * (R1 * epochVar2 A P dScope R2) :=
    Nat.mul_le_mul_left R3 h12
  have m2 : R1 * (R3 * epochVar2 A P dScope R2) ≤ R1 * (R2 * epochVar2 A P dScope R3) :=
    Nat.mul_le_mul_left R1 h23
  have eqMid : R3 * (R1 * epochVar2 A P dScope R2) = R1 * (R3 * epochVar2 A P dScope R2) := by
    rw [← Nat.mul_assoc, Nat.mul_comm R3 R1, Nat.mul_assoc]
  have chain : R2 * (R3 * epochVar2 A P dScope R1) ≤ R2 * (R1 * epochVar2 A P dScope R3) := by
    have l : R2 * (R3 * epochVar2 A P dScope R1) = R3 * (R2 * epochVar2 A P dScope R1) := by
      rw [← Nat.mul_assoc, Nat.mul_comm R2 R3, Nat.mul_assoc]
    have r : R2 * (R1 * epochVar2 A P dScope R3) = R1 * (R2 * epochVar2 A P dScope R3) := by
      rw [← Nat.mul_assoc, Nat.mul_comm R2 R1, Nat.mul_assoc]
    rw [l, r]
    exact Nat.le_trans m1 (eqMid ▸ m2)
  exact Nat.le_of_mul_le_mul_left chain h2

/-- Global Discrete Optimality Theorem:
    Any positive integer `R*` satisfying the exact discrete bracketing condition
      `A * dScope * (R* - 1) * R* ≤ 2 * P ≤ A * dScope * R* * (R* + 1)`
    achieves the GLOBAL minimum amortized per-round cost over ALL `R ≥ 1`! -/
theorem optimal_epoch_period_global (A P dScope Rstar : Nat)
    (hStar : 1 ≤ Rstar)
    (hLo : A * dScope * (Rstar - 1) * Rstar ≤ 2 * P)
    (hHi : 2 * P ≤ A * dScope * Rstar * (Rstar + 1)) :
    ∀ R, 1 ≤ R → avgCostLeq A P dScope Rstar R := by
  intro R hR
  by_cases hle : Rstar ≤ R
  · -- Walk upward from Rstar to R = Rstar + k
    obtain ⟨k, rfl⟩ := Nat.exists_eq_add_of_le hle
    induction k with
    | zero =>
      unfold avgCostLeq
      exact Nat.le_refl _
    | succ k ih =>
      have hStep : avgCostLeq A P dScope (Rstar + k) (Rstar + k + 1) := by
        rw [step_left_iff _ _ _ _ (by omega)]
        have mono : Rstar * (Rstar + 1) ≤ (Rstar + k) * (Rstar + k + 1) :=
          Nat.mul_le_mul (by omega) (by omega)
        have mono2 : A * dScope * Rstar * (Rstar + 1) ≤
            A * dScope * (Rstar + k) * (Rstar + k + 1) := by
          simpa [Nat.mul_assoc] using Nat.mul_le_mul_left (A * dScope) mono
        exact Nat.le_trans hHi mono2
      exact avgCostLeq_trans A P dScope Rstar (Rstar + k) (Rstar + k + 1) (by omega)
        (ih (by omega) (by omega)) hStep
  · -- Walk downward from Rstar to R (so R < Rstar, write Rstar = R + k + 1)
    have hlt : R < Rstar := by omega
    obtain ⟨k, hk⟩ := Nat.exists_eq_add_of_le (Nat.succ_le_of_lt hlt)
    have walkDown : ∀ d, R + d ≤ Rstar → avgCostLeq A P dScope (R + d) R := by
      intro d hd
      induction d with
      | zero =>
        unfold avgCostLeq
        exact Nat.le_refl _
      | succ d ih =>
        have hStep : avgCostLeq A P dScope (R + d + 1) (R + d) := by
          rw [step_right_iff _ _ _ _ (by omega)]
          have mono : (R + d) * (R + d + 1) ≤ (Rstar - 1) * Rstar :=
            Nat.mul_le_mul (by omega) (by omega)
          have mono2 : A * dScope * (R + d) * (R + d + 1) ≤
              A * dScope * (Rstar - 1) * Rstar := by
            simpa [Nat.mul_assoc] using Nat.mul_le_mul_left (A * dScope) mono
          exact Nat.le_trans mono2 hLo
        exact avgCostLeq_trans A P dScope (R + d + 1) (R + d) R (by omega)
          hStep (ih (by omega))
    have := walkDown (k + 1) (by omega)
    have eqR : R + (k + 1) = Rstar := by omega
    simpa [eqR] using this

/-- Red-Team Falsifier (High-Overlap / Root-Churn Collapse):
    When scoped delta per round across the fleet satisfies `A * dScope ≥ P`,
    then `R* = 1` is globally optimal — frozen epochs CANNOT beat rebuilding
    every single round! -/
theorem high_churn_collapses_to_r1 (A P dScope : Nat) (hChurn : P ≤ A * dScope) :
    ∀ R, 1 ≤ R → avgCostLeq A P dScope 1 R := by
  apply optimal_epoch_period_global A P dScope 1 (Nat.le_refl 1)
  · simp
  · omega

-- ============================================================================
-- 4. Symmetric Peer CAS Task Claiming (Zero Main-Agent Hierarchy, Zero Split-Brain)
-- ============================================================================

structure OrgTaskSlot where
  claimedBy : Option Nat
  epoch     : Nat
  done      : Bool
  deriving DecidableEq, Repr

/-- Atomic peer CAS claim: succeeds iff the task is currently unclaimed, not
    done, and the peer's observed `expectedEpoch` matches `slot.epoch`. -/
def peerCasClaim (slot : OrgTaskSlot) (peer expectedEpoch : Nat) : OrgTaskSlot × Bool :=
  if slot.claimedBy.isNone && !slot.done && slot.epoch == expectedEpoch then
    (⟨some peer, slot.epoch + 1, false⟩, true)
  else
    (slot, false)

/-- Two symmetric peers read the same unclaimed Org `WAIT` task at `e0` and
    race to claim it via CAS: regardless of arrival order, the first wins and
    the second MUST fail without duplicating execution! -/
theorem peer_cas_at_most_one_winner (slot : OrgTaskSlot) (p1 p2 e0 : Nat)
    (unclaimed : slot.claimedBy = none) (openTask : slot.done = false)
    (matchEpoch : slot.epoch = e0) :
    let (s1, ok1) := peerCasClaim slot p1 e0
    let (s2, ok2) := peerCasClaim s1 p2 e0
    ok1 = true ∧ ok2 = false ∧ s2 = s1 ∧ s1.claimedBy = some p1 := by
  simp [peerCasClaim, unclaimed, openTask, matchEpoch]

/-- Stale fencing-epoch settlement rejection: a peer holding an old epoch
    cannot commit completion after another peer or steering cut advanced the epoch. -/
def peerCommitDone (slot : OrgTaskSlot) (peer heldEpoch : Nat) : OrgTaskSlot × Bool :=
  if slot.claimedBy == some peer && !slot.done && slot.epoch == heldEpoch then
    (⟨some peer, slot.epoch + 1, true⟩, true)
  else
    (slot, false)

theorem stale_peer_commit_rejected (slot : OrgTaskSlot) (peer heldEpoch : Nat)
    (stale : heldEpoch ≠ slot.epoch) :
    (peerCommitDone slot peer heldEpoch).2 = false := by
  simp [peerCommitDone, Ne.symm stale]

-- Concrete calibrated witnesses checked by the Lean kernel:
-- 16 peer agents, shared L0/L1 backbone P = 8000 tokens, L3 = 400 tokens,
-- ASCENT scoped delta dScope = 20 tokens/round (vs global unscoped 320 tokens/round).
-- Bracket check for R* = 7: 16*20*6*7 = 13440 ≤ 16000 ≤ 16*20*7*8 = 17920!
example :
    16 * 20 * 6 * 7 ≤ 2 * 8000 ∧
    2 * 8000 ≤ 16 * 20 * 7 * 8 ∧
    -- At R* = 7: Frozen Epoch total (scaled by 2) = 16000 + 13440 + 89600 = 119040
    -- Naive Mutable total (scaled by 2)          = 2 * 16 * 7 * 8400   = 1881600
    -- Speedup ratio: 1881600 / 119040 = 15.80x (> 10x gate!)
    10 * epochTotal2 16 8000 400 20 7 ≤ mutableTotal2 16 8000 400 7 ∧
    -- High-churn collapse witness: dScope = 500 => A*dScope = 8000 ≥ P => R* = 1!
    epochVar2 16 8000 500 1 = 16000 := by
  decide

end Kontinuum.SharedOrgEpochAmortization

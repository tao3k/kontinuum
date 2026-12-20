/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Mechanical Proofs for S-Tile-Lang Phase 6 (`STileLangNpuThreeStageRingLaw`):
  - **Theorem 14a** (`three_stage_cross_core_ring_zero_deadlock_zero_war_clobber`):
    For EVERY wave count `W >= 1`, the 3-stage bidirectional cross-core ring
    (`AIV0_Prologue <-> AIC_Cube <-> AIV1_Epilogue`) using 2-slot ping-pong
    input-unpack workspaces (`inWs[0..1]`), 2-slot ping-pong output-epilogue
    workspaces (`outWs[0..1]`), and 8 directed cross-core flag channels
    (`proRaw[0..1]`, `proWar[0..1]`, `epiRaw[0..1]`, `epiWar[0..1]`) starts
    and terminates in `emptyRingState` with zero unmatched waits, zero flag
    re-entrancy, zero leaked flags, zero uninitialized reads, and zero WAR
    buffer clobber on BOTH input and output workspaces.
  - **Theorem 14b** (`missing_pro_war_causes_unpack_clobber`):
    Negative necessity witness proving that if `AIV0` writes `inWs[0]` on a
    subsequent wave before `AIC` has consumed and released `inWs[0]` via
    `proWar[0]`, the operational semantics immediately faults (`none`).
  - **Theorem 15a** (`quantized_3stage_ring_strictly_dominates_fp16`):
    Roofline bandwidth-amplification dominance theorem proving that in the
    HBM-weight-bound regime (`tCube, tEpi < tHbmFp16`), when compressed HBM
    load (`Q4_0`/`Q2_LM64`), L2 workspace transfer, and AIV0 256B SIMD bitplane
    unpack each take strictly less time than FP16 HBM weight load, the 3-stage
    quantized ring has strictly shorter steady-state period and strictly lower
    total makespan for all wave counts above the exact pipeline-fill threshold.
  - **Theorem 15b** (`unpack_bound_regime_inverts_quant_advantage`):
    Converse phase-boundary theorem proving that on vector-weak SKUs where AIV0
    unpack exceeds `max(tHbmFp16, tCube, tEpi)`, the 3-stage quantized ring is
    strictly slower than FP16 for every wave count `W >= 1`.
  - **Theorem 15c** (`q2_strictly_beats_q4_strictly_beats_fp16_in_hbm_regime`):
    Strict 3-tier hierarchy (`tSteadyQ2 < tSteadyQ4 < tSteadyFp16`) when Q2_LM64
    HBM read and unpack both lie strictly below the Q4_0 HBM ceiling.

Zero external imports (Lean 4 core only), `-DwarningAsError=true`,
0 `sorry`, 0 `axiom`.
-/

namespace Kontinuum.STileLang.NpuThreeStageRingLaw

/-! ### Part 1: 3-Stage Bidirectional Cross-Core Ring Operational Semantics -/

/-- Exact 12-bit operational state of the 3-stage `1 AIC : 2 AIV` ring:
    - `proRaw0/1`: `AIV0 -> AIC` unpacked FP16 weight ready flags (`fid 0, 1`)
    - `proWar0/1`: `AIC -> AIV0` input-workspace WAR release flags (`fid 2, 3`)
    - `epiRaw0/1`: `AIC -> AIV1` FP32 Cube output ready flags (`fid 4, 5`)
    - `epiWar0/1`: `AIV1 -> AIC` output-workspace WAR release flags (`fid 6, 7`)
    - `inWs0/1`:   liveness bits for `inWs[0..1]` (live = unread by `AIC`)
    - `outWs0/1`:  liveness bits for `outWs[0..1]` (live = unread by `AIV1`) -/
structure RingState where
  proRaw0 : Bool
  proRaw1 : Bool
  proWar0 : Bool
  proWar1 : Bool
  epiRaw0 : Bool
  epiRaw1 : Bool
  epiWar0 : Bool
  epiWar1 : Bool
  inWs0   : Bool
  inWs1   : Bool
  outWs0  : Bool
  outWs1  : Bool
  deriving DecidableEq, Repr

def emptyRingState : RingState :=
  { proRaw0 := false, proRaw1 := false,
    proWar0 := false, proWar1 := false,
    epiRaw0 := false, epiRaw1 := false,
    epiWar0 := false, epiWar1 := false,
    inWs0   := false, inWs1   := false,
    outWs0  := false, outWs1  := false }

/-- Steady-state WAR token configuration for two ping-pong slots (`proWar` & `epiWar`). -/
def warTokenState (w0 w1 : Bool) : RingState :=
  { emptyRingState with
    proWar0 := w0, proWar1 := w1,
    epiWar0 := w0, epiWar1 := w1 }

inductive RingAction where
  | aiv0WaitProWar (slot : Bool)
  | aiv0WriteInWs  (slot : Bool)
  | aiv0SetProRaw  (slot : Bool)
  | aicWaitProRaw  (slot : Bool)
  | aicReadInWs    (slot : Bool)
  | aicSetProWar   (slot : Bool)
  | aicWaitEpiWar  (slot : Bool)
  | aicWriteOutWs  (slot : Bool)
  | aicSetEpiRaw   (slot : Bool)
  | aiv1WaitEpiRaw (slot : Bool)
  | aiv1ReadOutWs  (slot : Bool)
  | aiv1SetEpiWar  (slot : Bool)
  deriving DecidableEq, Repr

/-- Fail-closed transition function: returns `none` on ANY unmatched wait
    (deadlock), flag re-entrancy, uninitialized read, or WAR buffer clobber. -/
def stepRing (st : RingState) (act : RingAction) : Option RingState :=
  match act with
  | .aiv0WaitProWar false =>
      if st.proWar0 then some { st with proWar0 := false } else none
  | .aiv0WaitProWar true =>
      if st.proWar1 then some { st with proWar1 := false } else none
  | .aiv0WriteInWs false =>
      if !st.inWs0 then some { st with inWs0 := true } else none
  | .aiv0WriteInWs true =>
      if !st.inWs1 then some { st with inWs1 := true } else none
  | .aiv0SetProRaw false =>
      if !st.proRaw0 then some { st with proRaw0 := true } else none
  | .aiv0SetProRaw true =>
      if !st.proRaw1 then some { st with proRaw1 := true } else none
  | .aicWaitProRaw false =>
      if st.proRaw0 then some { st with proRaw0 := false } else none
  | .aicWaitProRaw true =>
      if st.proRaw1 then some { st with proRaw1 := false } else none
  | .aicReadInWs false =>
      if st.inWs0 then some { st with inWs0 := false } else none
  | .aicReadInWs true =>
      if st.inWs1 then some { st with inWs1 := false } else none
  | .aicSetProWar false =>
      if !st.proWar0 then some { st with proWar0 := true } else none
  | .aicSetProWar true =>
      if !st.proWar1 then some { st with proWar1 := true } else none
  | .aicWaitEpiWar false =>
      if st.epiWar0 then some { st with epiWar0 := false } else none
  | .aicWaitEpiWar true =>
      if st.epiWar1 then some { st with epiWar1 := false } else none
  | .aicWriteOutWs false =>
      if !st.outWs0 then some { st with outWs0 := true } else none
  | .aicWriteOutWs true =>
      if !st.outWs1 then some { st with outWs1 := true } else none
  | .aicSetEpiRaw false =>
      if !st.epiRaw0 then some { st with epiRaw0 := true } else none
  | .aicSetEpiRaw true =>
      if !st.epiRaw1 then some { st with epiRaw1 := true } else none
  | .aiv1WaitEpiRaw false =>
      if st.epiRaw0 then some { st with epiRaw0 := false } else none
  | .aiv1WaitEpiRaw true =>
      if st.epiRaw1 then some { st with epiRaw1 := false } else none
  | .aiv1ReadOutWs false =>
      if st.outWs0 then some { st with outWs0 := false } else none
  | .aiv1ReadOutWs true =>
      if st.outWs1 then some { st with outWs1 := false } else none
  | .aiv1SetEpiWar false =>
      if !st.epiWar0 then some { st with epiWar0 := true } else none
  | .aiv1SetEpiWar true =>
      if !st.epiWar1 then some { st with epiWar1 := true } else none

def runRing (st : RingState) : List RingAction → Option RingState
  | [] => some st
  | a :: as =>
      match stepRing st a with
      | none => none
      | some st' => runRing st' as

theorem runRing_append (st st1 : RingState) (xs ys : List RingAction)
    (h1 : runRing st xs = some st1) :
    runRing st (xs ++ ys) = runRing st1 ys := by
  induction xs generalizing st with
  | nil =>
      simp only [List.nil_append, runRing] at h1 ⊢
      cases h1
      rfl
  | cons a as ih =>
      simp only [List.cons_append, runRing] at h1 ⊢
      cases hs : stepRing st a with
      | none =>
          rw [hs] at h1
          cases h1
      | some st' =>
          rw [hs] at h1
          exact ih st' h1

/-- Exact causal trace for wave `i` out of `W` total waves in the 2-slot
    3-stage ring (`AIV0_Prologue -> AIC_Cube -> AIV1_Epilogue`). -/
def ringWaveActions (i W : Nat) : List RingAction :=
  let s : Bool := decide (i % 2 = 1)
  let needWar : Bool := decide (2 ≤ i)
  let emitWar : Bool := decide (i + 2 < W)
  (if needWar then [.aiv0WaitProWar s] else []) ++
  [.aiv0WriteInWs s, .aiv0SetProRaw s,
   .aicWaitProRaw s, .aicReadInWs s] ++
  (if emitWar then [.aicSetProWar s] else []) ++
  (if needWar then [.aicWaitEpiWar s] else []) ++
  [.aicWriteOutWs s, .aicSetEpiRaw s,
   .aiv1WaitEpiRaw s, .aiv1ReadOutWs s] ++
  (if emitWar then [.aiv1SetEpiWar s] else [])

def ringScheduleFrom : Nat → Nat → Nat → List RingAction
  | _, 0, _ => []
  | i, n + 1, W => ringWaveActions i W ++ ringScheduleFrom (i + 1) n W

def ringSchedule (W : Nat) : List RingAction :=
  ringScheduleFrom 0 W W

private theorem ringWave_even_transition (i W : Nat) (w0 w1 : Bool)
    (heven : i % 2 = 0)
    (hpre : w0 = decide (2 ≤ i)) :
    runRing (warTokenState w0 w1) (ringWaveActions i W) =
      some (warTokenState (decide (i + 2 < W)) w1) := by
  have hs : decide (i % 2 = 1) = false := by
    simp [heven]
  unfold ringWaveActions
  rw [hs]
  subst hpre
  cases hneed : decide (2 ≤ i) <;> cases hemit : decide (i + 2 < W) <;>
    cases w1 <;> rfl

private theorem ringWave_odd_transition (i W : Nat) (w0 w1 : Bool)
    (hodd : i % 2 = 1)
    (hpre : w1 = decide (2 ≤ i)) :
    runRing (warTokenState w0 w1) (ringWaveActions i W) =
      some (warTokenState w0 (decide (i + 2 < W))) := by
  have hs : decide (i % 2 = 1) = true := by
    simp [hodd]
  unfold ringWaveActions
  rw [hs]
  subst hpre
  cases hneed : decide (2 ≤ i) <;> cases hemit : decide (i + 2 < W) <;>
    cases w0 <;> rfl

/-- Exact invariant for the `k`-wave prefix of `ringSchedule W`:
    after completing waves `0 .. k - 1`, slot `0`'s WAR bits are `true` iff
    the next even wave (`>= k`) is still `< W` and an earlier even wave emitted it;
    similarly for slot `1`. -/
private def slot0WarAfter (k W : Nat) : Bool :=
  if k % 2 = 0 then decide (1 ≤ k ∧ k < W) else decide (1 ≤ k ∧ k + 1 < W)

private def slot1WarAfter (k W : Nat) : Bool :=
  if k % 2 = 1 then decide (2 ≤ k ∧ k < W) else decide (2 ≤ k ∧ k + 1 < W)

private theorem ringScheduleFrom_invariant (i n W : Nat) (hbound : i + n ≤ W) :
    runRing (warTokenState (slot0WarAfter i W) (slot1WarAfter i W))
            (ringScheduleFrom i n W) =
      some (warTokenState (slot0WarAfter (i + n) W) (slot1WarAfter (i + n) W)) := by
  induction n generalizing i with
  | zero =>
      simp [ringScheduleFrom, runRing]
  | succ m ih =>
      unfold ringScheduleFrom
      by_cases hev : i % 2 = 0
      · have hpre : slot0WarAfter i W = decide (2 ≤ i) := by
          unfold slot0WarAfter
          simp only [hev, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr
          simp only [decide_eq_true_eq]
          omega
        have hstep := ringWave_even_transition i W (slot0WarAfter i W) (slot1WarAfter i W) hev hpre
        have h1ne0 : ¬ (i + 1) % 2 = 0 := by omega
        have h1odd : (i + 1) % 2 = 1 := by omega
        have h0ne1 : ¬ i % 2 = 1 := by omega
        have hs0 : decide (i + 2 < W) = slot0WarAfter (i + 1) W := by
          unfold slot0WarAfter
          simp only [h1ne0, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr
          simp only [decide_eq_true_eq]
          omega
        have hs1 : slot1WarAfter i W = slot1WarAfter (i + 1) W := by
          unfold slot1WarAfter
          simp only [h0ne1, h1odd, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr
          simp only [decide_eq_true_eq]
          omega
        rw [runRing_append _ _ _ _ hstep]
        rw [hs0, hs1]
        have hrec := ih (i + 1) (by omega)
        have hidx : i + 1 + m = i + (m + 1) := by omega
        rw [hidx] at hrec
        exact hrec
      · have hodd : i % 2 = 1 := by omega
        have hpre : slot1WarAfter i W = decide (2 ≤ i) := by
          unfold slot1WarAfter
          simp only [hodd, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr
          simp only [decide_eq_true_eq]
          omega
        have hstep := ringWave_odd_transition i W (slot0WarAfter i W) (slot1WarAfter i W) hodd hpre
        have h1ev : (i + 1) % 2 = 0 := by omega
        have h1ne1 : ¬ (i + 1) % 2 = 1 := by omega
        have hs0 : slot0WarAfter i W = slot0WarAfter (i + 1) W := by
          unfold slot0WarAfter
          simp only [hev, h1ev, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr
          simp only [decide_eq_true_eq]
          omega
        have hs1 : decide (i + 2 < W) = slot1WarAfter (i + 1) W := by
          unfold slot1WarAfter
          simp only [h1ne1, ↓reduceIte]
          apply Bool.eq_iff_iff.mpr
          simp only [decide_eq_true_eq]
          omega
        rw [runRing_append _ _ _ _ hstep]
        rw [hs0, hs1]
        have hrec := ih (i + 1) (by omega)
        have hidx : i + 1 + m = i + (m + 1) := by omega
        rw [hidx] at hrec
        exact hrec

/-- **Theorem 14a (3-Stage Bidirectional Cross-Core Ring Zero-Deadlock &
    Zero-WAR-Clobber Safety)**: For EVERY wave count `W >= 1`, the 2-slot
    `AIV0_Prologue <-> AIC_Cube <-> AIV1_Epilogue` ring starts and terminates
    in `emptyRingState` with zero unmatched waits, zero flag re-entrancy, zero
    leaked flags, zero uninitialized reads, and zero WAR buffer clobber on both
    input-unpack and output-epilogue workspaces. -/
theorem three_stage_cross_core_ring_zero_deadlock_zero_war_clobber
    (W : Nat) (_hW : 1 ≤ W) :
    runRing emptyRingState (ringSchedule W) = some emptyRingState := by
  have h0 : warTokenState (slot0WarAfter 0 W) (slot1WarAfter 0 W) = emptyRingState := by
    simp [warTokenState, slot0WarAfter, slot1WarAfter, emptyRingState]
  have hW' : warTokenState (slot0WarAfter W W) (slot1WarAfter W W) = emptyRingState := by
    have hs0 : slot0WarAfter W W = false := by
      unfold slot0WarAfter
      split <;> simp <;> omega
    have hs1 : slot1WarAfter W W = false := by
      unfold slot1WarAfter
      split <;> simp <;> omega
    simp [warTokenState, hs0, hs1, emptyRingState]
  have hmain := ringScheduleFrom_invariant 0 W W (by omega)
  simp only [Nat.zero_add] at hmain
  rw [h0, hW'] at hmain
  exact hmain

/-- **Theorem 14b (Necessity of `proWar` Barrier)**: If `AIV0` omits
    `aiv0WaitProWar` and writes `inWs[0]` while `AIC` has not yet consumed the
    previous unpacked weight tile, the ring immediately faults (`none`). -/
theorem missing_pro_war_causes_unpack_clobber :
    runRing emptyRingState
      [.aiv0WriteInWs false, .aiv0SetProRaw false, .aiv0WriteInWs false] = none := by
  rfl

/-! ### Part 2: Quantized 3-Stage Ring Roofline & Bandwidth Amplification Laws -/

/-- Steady-state per-wave period of an FP16 2-stage kernel (`AIC -> AIV`). -/
def steadyFp16Period (tHbmFp16 tCube tEpi : Nat) : Nat :=
  Nat.max tHbmFp16 (Nat.max tCube tEpi)

/-- Steady-state per-wave period of the quantized 3-stage ring
    (`AIV0_Unpack -> AIC_Cube -> AIV1_Epilogue`). -/
def steadyQuantRingPeriod (tHbmQuant tUnpack tL2Ws tCube tEpi : Nat) : Nat :=
  Nat.max tHbmQuant (Nat.max tUnpack (Nat.max tL2Ws (Nat.max tCube tEpi)))

def makespanFp16 (W tHbmFp16 tCube tEpi : Nat) : Nat :=
  W * steadyFp16Period tHbmFp16 tCube tEpi

def makespanQuantRing (W tFill tHbmQuant tUnpack tL2Ws tCube tEpi : Nat) : Nat :=
  tFill + W * steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi

private theorem nat_max_lt {a b c : Nat} (ha : a < c) (hb : b < c) : Nat.max a b < c := by
  simp only [Nat.max_def]
  split <;> omega

/-- **Theorem 15a (Quantized 3-Stage Ring Bandwidth Amplification Dominance)**:
    In the HBM-weight-bound regime (`tCube < tHbmFp16`, `tEpi < tHbmFp16`),
    whenever quantized HBM weight transfer, AIV0 256B SIMD bitplane unpack, and
    L2 workspace handoff each take strictly less time than FP16 HBM weight load,
    the quantized 3-stage ring achieves a strictly shorter steady-state period,
    and strictly lower total makespan for every wave count above the fill threshold. -/
theorem quantized_3stage_ring_strictly_dominates_fp16
    (W tFill tHbmFp16 tHbmQuant tUnpack tL2Ws tCube tEpi : Nat)
    (hCube : tCube < tHbmFp16)
    (hEpi : tEpi < tHbmFp16)
    (hHbmQ : tHbmQuant < tHbmFp16)
    (hUnpack : tUnpack < tHbmFp16)
    (hL2 : tL2Ws < tHbmFp16)
    (hFill : tFill < W * (steadyFp16Period tHbmFp16 tCube tEpi -
                          steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi)) :
    steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi <
      steadyFp16Period tHbmFp16 tCube tEpi ∧
    makespanQuantRing W tFill tHbmQuant tUnpack tL2Ws tCube tEpi <
      makespanFp16 W tHbmFp16 tCube tEpi := by
  have hQuantLt :
      steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi < tHbmFp16 :=
    nat_max_lt hHbmQ (nat_max_lt hUnpack (nat_max_lt hL2 (nat_max_lt hCube hEpi)))
  have hFp16Ge : tHbmFp16 ≤ steadyFp16Period tHbmFp16 tCube tEpi :=
    Nat.le_max_left _ _
  have hPeriod :
      steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi <
      steadyFp16Period tHbmFp16 tCube tEpi :=
    Nat.lt_of_lt_of_le hQuantLt hFp16Ge
  constructor
  · exact hPeriod
  · unfold makespanQuantRing makespanFp16
    have hmul :
        W * (steadyFp16Period tHbmFp16 tCube tEpi -
             steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi) =
        W * steadyFp16Period tHbmFp16 tCube tEpi -
        W * steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi :=
      Nat.mul_sub_left_distrib W _ _
    have hle :
        W * steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi ≤
        W * steadyFp16Period tHbmFp16 tCube tEpi :=
      Nat.mul_le_mul_left W (Nat.le_of_lt hPeriod)
    omega

/-- **Theorem 15b (Unpack-Bound Phase Boundary Inversion)**:
    Conversely, on vector-weak NPU SKUs where AIV0 bitplane unpack is strictly
    slower than FP16 HBM load, Cube, and Epilogue, the quantized 3-stage ring
    is strictly slower than FP16 for EVERY wave count `W >= 1`. -/
theorem unpack_bound_regime_inverts_quant_advantage
    (W tFill tHbmFp16 tHbmQuant tUnpack tL2Ws tCube tEpi : Nat)
    (hW : 1 ≤ W)
    (hSlowHbm : tHbmFp16 < tUnpack)
    (hSlowCube : tCube < tUnpack)
    (hSlowEpi : tEpi < tUnpack) :
    steadyFp16Period tHbmFp16 tCube tEpi <
      steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi ∧
    makespanFp16 W tHbmFp16 tCube tEpi <
      makespanQuantRing W tFill tHbmQuant tUnpack tL2Ws tCube tEpi := by
  have hFp16Lt : steadyFp16Period tHbmFp16 tCube tEpi < tUnpack :=
    nat_max_lt hSlowHbm (nat_max_lt hSlowCube hSlowEpi)
  have hUnpackLe :
      tUnpack ≤ steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi :=
    Nat.le_trans (Nat.le_max_left _ _) (Nat.le_max_right _ _)
  have hPeriod :
      steadyFp16Period tHbmFp16 tCube tEpi <
      steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi :=
    Nat.lt_of_lt_of_le hFp16Lt hUnpackLe
  constructor
  · exact hPeriod
  · unfold makespanFp16 makespanQuantRing
    have hmul :
        W * steadyFp16Period tHbmFp16 tCube tEpi <
        W * steadyQuantRingPeriod tHbmQuant tUnpack tL2Ws tCube tEpi :=
      Nat.mul_lt_mul_of_pos_left hPeriod (by omega)
    omega

/-- **Theorem 15c (Three-Tier Quantization Hierarchy: `Q2_LM64 < Q4_0 < FP16`)**:
    When `Q4_0` is still HBM-bound (`tUnpackQ4, tL2Ws, tCube, tEpi < tHbmQ4 < tHbmFp16`)
    and `Q2_LM64` cuts HBM load further while keeping its bitplane unpack below
    `tHbmQ4`, `Q2_LM64` strictly dominates `Q4_0`, which strictly dominates `FP16`. -/
theorem q2_strictly_beats_q4_strictly_beats_fp16_in_hbm_regime
    (tHbmFp16 tHbmQ4 tHbmQ2 tUnpackQ4 tUnpackQ2 tL2Ws tCube tEpi : Nat)
    (hQ2ltQ4 : tHbmQ2 < tHbmQ4)
    (hQ4ltFp16 : tHbmQ4 < tHbmFp16)
    (hUq4 : tUnpackQ4 < tHbmQ4)
    (hUq2 : tUnpackQ2 < tHbmQ4)
    (hL2 : tL2Ws < tHbmQ4)
    (hCube : tCube < tHbmQ4)
    (hEpi : tEpi < tHbmQ4) :
    steadyQuantRingPeriod tHbmQ2 tUnpackQ2 tL2Ws tCube tEpi <
      steadyQuantRingPeriod tHbmQ4 tUnpackQ4 tL2Ws tCube tEpi ∧
    steadyQuantRingPeriod tHbmQ4 tUnpackQ4 tL2Ws tCube tEpi <
      steadyFp16Period tHbmFp16 tCube tEpi := by
  have hQ2_lt_Q4 :
      steadyQuantRingPeriod tHbmQ2 tUnpackQ2 tL2Ws tCube tEpi < tHbmQ4 :=
    nat_max_lt hQ2ltQ4 (nat_max_lt hUq2 (nat_max_lt hL2 (nat_max_lt hCube hEpi)))
  have hQ4_le :
      tHbmQ4 ≤ steadyQuantRingPeriod tHbmQ4 tUnpackQ4 tL2Ws tCube tEpi :=
    Nat.le_max_left _ _
  have hQ4_lt_Fp16 :
      steadyQuantRingPeriod tHbmQ4 tUnpackQ4 tL2Ws tCube tEpi < tHbmFp16 :=
    nat_max_lt hQ4ltFp16
      (nat_max_lt (Nat.lt_trans hUq4 hQ4ltFp16)
        (nat_max_lt (Nat.lt_trans hL2 hQ4ltFp16)
          (nat_max_lt (Nat.lt_trans hCube hQ4ltFp16) (Nat.lt_trans hEpi hQ4ltFp16))))
  have hFp16_le : tHbmFp16 ≤ steadyFp16Period tHbmFp16 tCube tEpi :=
    Nat.le_max_left _ _
  exact ⟨Nat.lt_of_lt_of_le hQ2_lt_Q4 hQ4_le, Nat.lt_of_lt_of_le hQ4_lt_Fp16 hFp16_le⟩

end Kontinuum.STileLang.NpuThreeStageRingLaw

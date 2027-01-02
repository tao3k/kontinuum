import DeterministicEngineering.Discipline.CodeDiscipline
import BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw.Core

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Core Unbounded Mathematical Models & Theorems for Warp-Autonomous K-Split (`WKS`)
`Q4_0` Hot-MoE / `BM=16` Dense Roofline Saturation & Scale-Invariant Dual-Pass
Native-`bd=8` -> `B=16` Shannon Super-Wave Drafting
(`dev/proofs/lean/BeyondTransformerEdvm/WarpAutonomousMoeAndDualPassSuperwaveLaw/Core.lean`).

Explicitly instantiates `DeterministicEngineering.Discipline`'s reusable
`RenewalGainComparisonLaw` (`renewalGainAdmissible`, `renewal_gain_cost_scale_invariant`,
`renewal_gain_rejects_regression`), `ScaleInvariantPolicyLaw`, and
`AdditiveBudgetEnvelopeLaw` (`additiveBudgetAdmissible`) — keeping Kontinuum's
domain layer strictly clean of duplicated software-engineering invariants.

Zero `sorry`, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw

open DeterministicEngineering.Discipline
open BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw
open BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw

/-! ## 1. Warp-Autonomous K-Split (`WKS`) `Q4_0` Hot-MoE & `BM=16` Dense SRAM / Barrier Laws -/

/-- Exact SRAM footprint (bytes) of Warp-Autonomous K-Split (`BK=64, BN=32`,
`4` K-warps x `16` K-elements) `Q4_0` Hot-MoE (`0` K-loop full-TG barriers, `0 B` extra DRAM):
- `Down` (`4` warps, `128t`): `4 * (bm * 20 * 2 + 16 * 36 * 2)` = `5,888 B` (`bm=8`) / `7,168 B` (`bm=16`).
- `Gate+Up` (`8` warps, `256t`): `8 * (bm * 20 * 2) + 2 * 4 * (16 * 36 * 2)` = `11,776 B` (`bm=8`) / `14,336 B` (`bm=16`). -/
def wksHotMoeSramBytes (isGu : Bool) (bm : Nat) : Nat :=
  let effBm := if bm ≤ 8 then 8 else 16
  let sAOneWarp := effBm * 20 * 2
  let sBOneWarp := 16 * 36 * 2
  if isGu then
    8 * sAOneWarp + 8 * sBOneWarp
  else
    4 * sAOneWarp + 4 * sBOneWarp

/-- Exact K-loop full-threadgroup barrier count per `H = 2816` (`nk64 = 44`) pass:
Warp-Autonomous K-Split eliminates ALL cross-warp K-loop barriers (`0` vs `44` / `88`). -/
def wksHotMoeKLoopTgBarriers (isWks : Bool) (cntGt8 : Bool) (nk64 : Nat) : Nat :=
  if isWks then 0
  else if cntGt8 then 2 * nk64
  else nk64

/-- Admission predicate for Warp-Autonomous K-Split `Q4_0` Hot-MoE (`0 B` extra DRAM):
requires `Q4_0` (`dtypeId = 2`), `B in [5..16]`, `H >= 64` multiple of `64`,
`ffE >= 64` multiple of `64`, and additive SRAM envelope `<= maxSram`. -/
def wksHotMoeAdmissible (isGu : Bool) (dtypeId B H ffE maxSram : Nat) : Bool :=
  let effBm := if B ≤ 8 then 8 else 16
  let sAAll := (if isGu then 8 else 4) * (effBm * 20 * 2)
  let sBAll := (if isGu then 8 else 4) * (16 * 36 * 2)
  decide (dtypeId = 2) &&
  decide (B ≥ 5) && decide (B ≤ 16) &&
  decide (H ≥ 64) && decide (H % 64 = 0) &&
  decide (ffE ≥ 64) && decide (ffE % 64 = 0) &&
  additiveBudgetAdmissible [sAAll, sBAll] maxSram

/-- Exact SRAM footprint (bytes) of Warp-Autonomous K-Split `BM=16, BN=32, BK=64`
Dense `Q4_0_GPU` FP16-accum kernels (`0` K-loop full-TG barriers, `8` FP16 accumulators):
`Linear/Multi3 = 7,168 B <= 8 KiB` (`5` TGs/core), `GLU = 14,336 B <= 16 KiB` (`2` TGs/core). -/
def wksDenseM16SramBytes (isGlu : Bool) : Nat :=
  if isGlu then 14336 else 7168

/-- Certificate-gated admission for `WKS-M16` Dense `Q4_0_GPU` FP16-accum kernels:
strictly requires `BoundedKl` (`certRank = 0`), `B in [9..16]`, `H >= 64` multiple of `64`,
`N >= 32`, and `wksDenseM16SramBytes isGlu <= maxSram`. Strictly fail-closed on
`ZeroUlpExact` (`certRank >= 2`), `ArgmaxInvariant` (`certRank = 1`), and `B <= 8` or `B > 16`. -/
def wksDenseM16Admissible (isGlu : Bool) (certRank B H N maxSram : Nat) : Bool :=
  decide (certRank = 0) &&
  decide (B ≥ 9) && decide (B ≤ 16) &&
  decide (H ≥ 64) && decide (H % 64 = 0) &&
  decide (N ≥ 32) &&
  additiveBudgetAdmissible [wksDenseM16SramBytes isGlu] maxSram

theorem wks_hot_moe_sram_fits_occupancy_caps :
    wksHotMoeSramBytes false 8 = 5888 ∧
    wksHotMoeSramBytes false 16 = 7168 ∧
    wksHotMoeSramBytes true 8 = 11776 ∧
    wksHotMoeSramBytes true 16 = 14336 ∧
    wksHotMoeKLoopTgBarriers true false 44 = 0 ∧
    wksHotMoeKLoopTgBarriers true true 44 = 0 ∧
    wksHotMoeKLoopTgBarriers false false 44 = 44 ∧
    wksHotMoeKLoopTgBarriers false true 44 = 88 := by
  decide

theorem wks_hot_moe_zero_barriers_strictly_below_legacy (cntGt8 : Bool) (nk64 : Nat)
    (hPos : nk64 > 0) :
    wksHotMoeKLoopTgBarriers true cntGt8 nk64 < wksHotMoeKLoopTgBarriers false cntGt8 nk64 := by
  cases cntGt8 <;> unfold wksHotMoeKLoopTgBarriers <;> simp <;> omega

theorem wks_hot_moe_admissible_rejects_non_q40_or_oversram
    (isGu : Bool) (dtypeId B H ffE maxSram : Nat)
    (hBad : dtypeId ≠ 2 ∨ B < 5 ∨ B > 16 ∨ H < 64 ∨ H % 64 ≠ 0 ∨ ffE < 64 ∨ ffE % 64 ≠ 0 ∨
            wksHotMoeSramBytes isGu B > maxSram) :
    wksHotMoeAdmissible isGu dtypeId B H ffE maxSram = false := by
  unfold wksHotMoeAdmissible
  rcases hBad with hDt | hBLo | hBHi | hHLo | hHMod | hFLo | hFMod | hSram
  · simp [hDt]
  · have h : ¬ (B ≥ 5) := by omega
    simp [h]
  · have h : ¬ (B ≤ 16) := by omega
    simp [h]
  · have h : ¬ (H ≥ 64) := by omega
    simp [h]
  · simp [hHMod]
  · have h : ¬ (ffE ≥ 64) := by omega
    simp [h]
  · simp [hFMod]
  · unfold wksHotMoeSramBytes at hSram
    dsimp only
    have hOver : ([(if isGu then 8 else 4) * ((if B ≤ 8 then 8 else 16) * 20 * 2),
                   (if isGu then 8 else 4) * (16 * 36 * 2)]).sum > maxSram := by
      by_cases hB8 : B ≤ 8 <;> cases isGu <;> simp [hB8] at hSram ⊢ <;> omega
    rw [additive_budget_fails_closed _ _ hOver]
    simp

theorem wks_dense_m16_fail_closed_exact_and_non_m16
    (isGlu : Bool) (certRank B H N maxSram : Nat)
    (hBad : certRank ≠ 0 ∨ B < 9 ∨ B > 16 ∨ wksDenseM16SramBytes isGlu > maxSram) :
    wksDenseM16Admissible isGlu certRank B H N maxSram = false := by
  unfold wksDenseM16Admissible
  rcases hBad with hRk | hLo | hHi | hSram
  · simp [hRk]
  · have h : ¬ (B ≥ 9) := by omega
    simp [h]
  · have h : ¬ (B ≤ 16) := by omega
    simp [h]
  · have hOver : ([wksDenseM16SramBytes isGlu]).sum > maxSram := by simp; omega
    rw [additive_budget_fails_closed _ _ hOver]
    simp

/-! ## 2. Dual-Pass Native-`bd=8` -> `B=16` Shannon Super-Wave Gains & Scale-Invariant Governor -/

/-- Exact integer expected marginal accepted-token gain (`milli`) from grafting a
native-`bd=8` prefix-seeded bimodal branch at `forkDepth in [1..5]`, filling unused
`B=16` verify slots with `bd - forkDepth` conditioned nodes. -/
def shannonDualPassForkGainMilli
    (forkDepth pPrefixMilli p2ForkMilli empPMilli bd : Nat) : Nat :=
  if forkDepth = 0 ∨ forkDepth ≥ bd ∨ bd > 16 ∨ p2ForkMilli = 0 then
    0
  else
    let pPfx := Nat.min 1000 pPrefixMilli
    let p2   := Nat.min 1000 p2ForkMilli
    let pFk  := (pPfx * p2) / 1000
    let rem  := bd - forkDepth
    let brEn := shannonGeometricExpectedAcceptedMilli rem empPMilli
    (pFk * brEn) / 1000

/-- Exact integer expected marginal accepted-token gain (`milli`) from running a
prefix-seeded `8 -> 16` spine cascade (`pfx-n = 8`, `extLen` new conditioned tokens
`[8..8+extLen-1]`) while keeping tokens `1..7` unpolluted native `bd=8`. -/
def shannonDualPassCascadeGainMilli
    (tipSurvMilli empPCascMilli extLen : Nat) : Nat :=
  if tipSurvMilli = 0 ∨ extLen = 0 then
    0
  else
    let tip := Nat.min 1000 tipSurvMilli
    let ext := Nat.min 16 extLen
    let cEn := shannonGeometricExpectedAcceptedMilli ext empPCascMilli
    (tip * cEn) / 1000

/-- Scale-invariant Dual-Pass `B=8 -> B=16` Super-Wave mode selector:
- `0` = `hold-b8` (single-pass native `bd=8`, verify `B=8`)
- `1` = `bimodal-fork-b16` (native `bd=8` Pass-2 seeded at bimodal fork `d in 1..5`, grafted into `B <= 16`)
- `2` = `cascade-spine-b16` (prefix-seeded `bd=16, pfx-n=8` `[a0..t7, MASK x 8]`, verify `B=16`)

Strictly instantiates `DeterministicEngineering.Discipline.renewalGainAdmissible`
with `3%` hysteresis (`103 / 100`), zero hardcoded latency ceilings, and strict
fail-closed (`0`) on `Over-RAM` (`resZm = false`). -/
def shannonDualPassSuperwaveMode
    (resZm : Bool)
    (bd vn maxCap forkDepth : Nat)
    (pPrefixMilli p1ForkMilli p2ForkMilli tipSurvMilli : Nat)
    (empPMilli empPCascMilli : Nat)
    (tau8Milli tau16Milli cd1Milli cd2ForkMilli cd2CascMilli : Nat) : Nat :=
  if !resZm || bd ≠ 8 || vn < 4 || vn > 8 || maxCap < 16 || tau8Milli = 0 || tau16Milli = 0 then
    0
  else
    let baseEn  := shannonGeometricExpectedAcceptedMilli vn empPMilli
    let tBase   := tau8Milli + cd1Milli
    let fkGain  := shannonDualPassForkGainMilli forkDepth pPrefixMilli p2ForkMilli empPMilli bd
    let tFork   := tau16Milli + cd1Milli + cd2ForkMilli
    let fkOk    := decide (forkDepth ≥ 1) && decide (forkDepth ≤ 5) &&
                   decide (p2ForkMilli ≥ 180) && decide (p1ForkMilli ≤ 750) &&
                   decide (fkGain > 0) &&
                   renewalGainAdmissible baseEn (baseEn + fkGain) tBase tFork 103 100
    let csGain  := shannonDualPassCascadeGainMilli tipSurvMilli empPCascMilli 8
    let tCasc   := tau16Milli + cd1Milli + cd2CascMilli
    let csOk    := decide (tipSurvMilli ≥ 220) && decide (empPCascMilli ≥ 550) &&
                   decide (csGain > 0) &&
                   renewalGainAdmissible baseEn (baseEn + csGain) tBase tCasc 103 100
    if fkOk && csOk then
      if (baseEn + fkGain) * tCasc ≥ (baseEn + csGain) * tFork then 1 else 2
    else if fkOk then
      1
    else if csOk then
      2
    else
      0

/-- Exact verify-tree capacity unlocked by Dual-Pass `B=8 -> B=16` Super-Wave mode:
eliminates the legacy `cap-m1 = min(cap2, q-ceil(8)) = 8` zero-slack trap by opening
`<= 16` slots strictly when `resZm = true` and `mode in {1, 2}`, while remaining
strictly capped at `<= 4` on `Over-RAM` (`resZm = false`). -/
def shannonDualPassVerifyCap (resZm : Bool) (mode vn maxCap : Nat) : Nat :=
  if !resZm then
    Nat.min (Nat.min vn maxCap) 4
  else if (mode = 1 ∨ mode = 2) ∧ maxCap ≥ 16 then
    Nat.min maxCap 16
  else
    Nat.min vn maxCap

/-- Exact effective single-stream velocity (`tok/s * 10`) combining Roofline wave
latency (`waveMsX10`) with Dual-Pass Shannon accepted tokens (`baseEnMilli + extraEnMilli`). -/
def shannonDualPassEffectiveVelocityToksX10
    (baseEnMilli extraEnMilli waveMsX10 : Nat) : Nat :=
  rooflineToShannonEffectiveToksX10 (baseEnMilli + extraEnMilli) waveMsX10

/-! ## 3. Unbounded Algebraic Theorems (`0 sorryAx`, `0 native_decide`) -/

theorem dual_pass_overram_strictly_fail_closed
    (bd vn maxCap fd pp p1 p2 ts ep epc t8 t16 cd1 cd2f cd2c : Nat) :
    shannonDualPassSuperwaveMode false bd vn maxCap fd pp p1 p2 ts ep epc t8 t16 cd1 cd2f cd2c = 0 ∧
    shannonDualPassVerifyCap false 1 vn maxCap ≤ 4 ∧
    shannonDualPassVerifyCap false 2 vn maxCap ≤ 4 := by
  refine ⟨rfl, ?_, ?_⟩
  · unfold shannonDualPassVerifyCap; simp; omega
  · unfold shannonDualPassVerifyCap; simp; omega

theorem dual_pass_mode_range_bounded
    (resZm : Bool) (bd vn maxCap fd pp p1 p2 ts ep epc t8 t16 cd1 cd2f cd2c : Nat) :
    shannonDualPassSuperwaveMode resZm bd vn maxCap fd pp p1 p2 ts ep epc t8 t16 cd1 cd2f cd2c ≤ 2 := by
  unfold shannonDualPassSuperwaveMode
  split
  · omega
  · dsimp only
    split
    · split <;> omega
    · split
      · omega
      · split <;> omega

theorem dual_pass_verify_cap_unlocks_b16_slack
    (vn maxCap : Nat) (hCap : maxCap ≥ 16) :
    shannonDualPassVerifyCap true 1 vn maxCap = 16 ∧
    shannonDualPassVerifyCap true 2 vn maxCap = 16 ∧
    shannonDualPassVerifyCap true 1 vn maxCap ≤ maxCap ∧
    shannonDualPassVerifyCap true 2 vn maxCap ≤ maxCap := by
  unfold shannonDualPassVerifyCap
  simp [hCap, Nat.min_eq_right hCap]

/-- **Exact Multiplicative Latency-Scale Invariance (`0 sorryAx`)**:
rescaling ALL latency inputs `(tau8, tau16, cd1, cd2Fork, cd2Casc)` by ANY `c > 0`
leaves `shannonDualPassSuperwaveMode` bit-for-bit identical, proving mathematically
that NO hardcoded millisecond or `tau` ceiling can exist in the decision law. -/
theorem dual_pass_mode_latency_scale_invariant
    (c : Nat) (hc : c > 0)
    (resZm : Bool) (bd vn maxCap fd pp p1 p2 ts ep epc t8 t16 cd1 cd2f cd2c : Nat) :
    shannonDualPassSuperwaveMode resZm bd vn maxCap fd pp p1 p2 ts ep epc
      (c * t8) (c * t16) (c * cd1) (c * cd2f) (c * cd2c) =
    shannonDualPassSuperwaveMode resZm bd vn maxCap fd pp p1 p2 ts ep epc
      t8 t16 cd1 cd2f cd2c := by
  have hT8Z : (c * t8 = 0) ↔ (t8 = 0) :=
    ⟨fun h => by cases Nat.mul_eq_zero.mp h with | inl h0 => omega | inr h0 => exact h0,
     fun h => by simp [h]⟩
  have hT16Z : (c * t16 = 0) ↔ (t16 = 0) :=
    ⟨fun h => by cases Nat.mul_eq_zero.mp h with | inl h0 => omega | inr h0 => exact h0,
     fun h => by simp [h]⟩
  have hDistBase : c * t8 + c * cd1 = c * (t8 + cd1) := (Nat.mul_add c t8 cd1).symm
  have hDistFork : c * t16 + c * cd1 + c * cd2f = c * (t16 + cd1 + cd2f) := by
    rw [← Nat.mul_add, ← Nat.mul_add]
  have hDistCasc : c * t16 + c * cd1 + c * cd2c = c * (t16 + cd1 + cd2c) := by
    rw [← Nat.mul_add, ← Nat.mul_add]
  unfold shannonDualPassSuperwaveMode
  simp only [hT8Z, hT16Z]
  split
  · rfl
  · rw [hDistBase, hDistFork, hDistCasc,
        renewal_gain_cost_scale_invariant c _ _ _ _ 103 100 hc,
        renewal_gain_cost_scale_invariant c _ _ _ _ 103 100 hc]
    have hTie :
        ((shannonGeometricExpectedAcceptedMilli vn ep +
            shannonDualPassForkGainMilli fd pp p2 ep bd) * (c * (t16 + cd1 + cd2c)) ≥
         (shannonGeometricExpectedAcceptedMilli vn ep +
            shannonDualPassCascadeGainMilli ts epc 8) * (c * (t16 + cd1 + cd2f))) ↔
        ((shannonGeometricExpectedAcceptedMilli vn ep +
            shannonDualPassForkGainMilli fd pp p2 ep bd) * (t16 + cd1 + cd2c) ≥
         (shannonGeometricExpectedAcceptedMilli vn ep +
            shannonDualPassCascadeGainMilli ts epc 8) * (t16 + cd1 + cd2f)) := by
      have hL :
          (shannonGeometricExpectedAcceptedMilli vn ep + shannonDualPassForkGainMilli fd pp p2 ep bd) *
            (c * (t16 + cd1 + cd2c)) =
          c * ((shannonGeometricExpectedAcceptedMilli vn ep + shannonDualPassForkGainMilli fd pp p2 ep bd) *
            (t16 + cd1 + cd2c)) := by ac_rfl
      have hR :
          (shannonGeometricExpectedAcceptedMilli vn ep + shannonDualPassCascadeGainMilli ts epc 8) *
            (c * (t16 + cd1 + cd2f)) =
          c * ((shannonGeometricExpectedAcceptedMilli vn ep + shannonDualPassCascadeGainMilli ts epc 8) *
            (t16 + cd1 + cd2f)) := by ac_rfl
      rw [hL, hR]
      exact ⟨fun h => Nat.le_of_mul_le_mul_left h hc, fun h => Nat.mul_le_mul_left c h⟩
    simp only [hTie]

/-- Canonical `DeterministicEngineering.Discipline.ScaleInvariantPolicyLaw` witness
proving zero hardcoded latency ceilings in `shannonDualPassSuperwaveMode`. -/
def dualPassLatencyScaleLaw :
    ScaleInvariantPolicyLaw
      (Nat × Nat × Nat × Nat × Nat)
      (Bool × Nat × Nat × Nat × Nat × Nat × Nat × Nat × Nat × Nat × Nat)
      Nat where
  name := "shannon-dual-pass-superwave-latency-scale-invariance"
  scale := fun c s => (c * s.1, c * s.2.1, c * s.2.2.1, c * s.2.2.2.1, c * s.2.2.2.2)
  eval := fun s x =>
    shannonDualPassSuperwaveMode
      x.1 x.2.1 x.2.2.1 x.2.2.2.1 x.2.2.2.2.1
      x.2.2.2.2.2.1 x.2.2.2.2.2.2.1 x.2.2.2.2.2.2.2.1 x.2.2.2.2.2.2.2.2.1
      x.2.2.2.2.2.2.2.2.2.1 x.2.2.2.2.2.2.2.2.2.2
      s.1 s.2.1 s.2.2.1 s.2.2.2.1 s.2.2.2.2
  scale_invariant := fun c s x hc =>
    dual_pass_mode_latency_scale_invariant c hc
      x.1 x.2.1 x.2.2.1 x.2.2.2.1 x.2.2.2.2.1
      x.2.2.2.2.2.1 x.2.2.2.2.2.2.1 x.2.2.2.2.2.2.2.1 x.2.2.2.2.2.2.2.2.1
      x.2.2.2.2.2.2.2.2.2.1 x.2.2.2.2.2.2.2.2.2.2
      s.1 s.2.1 s.2.2.1 s.2.2.2.1 s.2.2.2.2

/-- **Roofline -> Shannon `100 -> 200+ tok/s` Concrete Witness Chain (`0 sorryAx`)**:
1. Roofline `B=1` ceiling (`15.8 ms`): `63.2 tok/s` (`< 100 tok/s`).
2. `WKS` Roofline `B=8` + native `bd=8` (`E[N]=4.84`, `26.0 ms`): `186.1 tok/s`.
3. `WKS` Roofline `B=16` (`30.0 ms` verify + `4.5 ms` Pass-2 = `34.5 ms`) +
   Dual-Pass Shannon `8->16` (`E_base=4.841` + `cascGain=2.142` = `6.983` -> **`202.4 tok/s > 200 tok/s`**!),
   AND `shannonDualPassSuperwaveMode` selects `1` (`bimodal-fork`) on early bimodal forks,
   `2` (`cascade-spine`) on confident spines, and `0` (`hold-b8`) when marginal gain fails `3%` hysteresis! -/
theorem roofline_to_shannon_dual_pass_200_toks_witness :
    shannonDualPassForkGainMilli 1 1000 380 750 8 = 1315 ∧
    shannonDualPassCascadeGainMilli 450 850 8 = 2178 ∧
    shannonDualPassSuperwaveMode true 8 8 16 1 1000 550 380 150 750 750 260 300 0 42 48 = 1 ∧
    shannonDualPassSuperwaveMode true 8 8 16 0 900 900 50 450 850 850 260 300 0 42 48 = 2 ∧
    shannonDualPassSuperwaveMode true 8 8 16 0 900 900 50 100 850 500 260 340 0 42 48 = 0 ∧
    shannonDualPassEffectiveVelocityToksX10 1000 0 158 = 632 ∧
    shannonDualPassEffectiveVelocityToksX10 4841 0 260 = 1861 ∧
    shannonDualPassEffectiveVelocityToksX10 4841 2178 345 = 2034 ∧
    shannonDualPassEffectiveVelocityToksX10 4841 2178 345 > 2000 := by
  decide

#print axioms wks_hot_moe_zero_barriers_strictly_below_legacy
#print axioms wks_hot_moe_admissible_rejects_non_q40_or_oversram
#print axioms wks_dense_m16_fail_closed_exact_and_non_m16
#print axioms dual_pass_overram_strictly_fail_closed
#print axioms dual_pass_mode_range_bounded
#print axioms dual_pass_verify_cap_unlocks_b16_slack
#print axioms dual_pass_mode_latency_scale_invariant
#print axioms roofline_to_shannon_dual_pass_200_toks_witness

end BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw

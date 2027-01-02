import DeterministicEngineering.Discipline.CodeDiscipline
import BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Core Roofline & Shannon Renewal Laws for Aligned `uint32` Quad-Shuffle `Q4_0`
Hot-MoE, Single-Barrier FP32 Hot-MoE, Hyper-Calm Union/Shortlist Contraction,
& Scale-Invariant Geometric Renewal-Reward Super-Wave
(`dev/proofs/lean/BeyondTransformerEdvm/QuadShuffleRooflineAndRenewalVelocityLaw/Core.lean`).

Zero `sorry`, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw

open DeterministicEngineering.Discipline
open BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw
open BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw
open BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw

/-! ## 1. Aligned `uint32` Quad-Shuffle `Q4_0` Hot-MoE & 1-Barrier FP32 Admission -/

/-- Exact global load instruction count per row for a `36 B` `K = 64` `Q4_0` block pair:
    `9` aligned `uint32` quad loads (`4 + 4 + 1` via warp-shuffle) vs `24` legacy `ushort` loads. -/
def q40QuadShuffleLoadsPerRow (isQuad : Bool) : Nat :=
  if isQuad then 9 else 24

/-- Admission predicate for `0 B`-extra-SRAM aligned `uint32` quad-load + warp-shuffle
    `Q4_0` Hot-MoE loader: strictly requires `Q4_0` (`dtypeId = 2`), `K >= 64` multiple of `64`,
    `4`-byte aligned base address (`addrAlignMod4 % 4 == 0`), and `v16` hot-MoE family. -/
def q40QuadShuffleAdmissible
    (dtypeId K addrAlignMod4 : Nat) (isV16Hot : Bool) : Bool :=
  isV16Hot && dtypeId == 2 && K >= 64 && K % 64 == 0 && addrAlignMod4 % 4 == 0

/-- Admission predicate routing `ZeroUlpExact` & `ArgmaxInvariant` `B in [5..16]` `Q4_0`
    Hot-MoE onto 1-barrier double-buffered `sA` `v16_f32` kernels (`88 -> 45` barriers/layer,
    `0-ULP` FP32 accumulation, `0 B` extra SRAM). -/
def hotMoeFp32SingleBarrierAdmissible (dtypeId B H ffE : Nat) : Bool :=
  dtypeId == 2 && B >= 5 && B <= 16 && H >= 64 && H % 64 == 0 && ffE >= 64 && ffE % 64 == 0

theorem q40_quad_shuffle_reduces_loads_267x :
    q40QuadShuffleLoadsPerRow true = 9 ∧
    q40QuadShuffleLoadsPerRow false = 24 ∧
    q40QuadShuffleLoadsPerRow true * 8 < q40QuadShuffleLoadsPerRow false * 4 ∧
    q40QuadShuffleAdmissible 2 2816 0 true = true ∧
    q40QuadShuffleAdmissible 2 704 0 true = true := by
  decide

theorem q40_quad_shuffle_rejects_unaligned_and_non_q40
    (dtypeId K addrMod : Nat) (isV16 : Bool)
    (hBad : dtypeId ≠ 2 ∨ addrMod % 4 ≠ 0 ∨ isV16 = false) :
    q40QuadShuffleAdmissible dtypeId K addrMod isV16 = false := by
  unfold q40QuadShuffleAdmissible
  rcases hBad with hDt | hAl | hV
  · have hNe : (dtypeId == 2) = false := beq_false_of_ne hDt
    simp [hNe]
  · have hNe : (addrMod % 4 == 0) = false := beq_false_of_ne hAl
    simp [hNe]
  · simp [hV]

theorem hot_moe_fp32_single_barrier_admits_gemma26b :
    hotMoeFp32SingleBarrierAdmissible 2 8 2816 704 = true ∧
    hotMoeFp32SingleBarrierAdmissible 2 16 2816 704 = true ∧
    hotMoeFp32SingleBarrierAdmissible 2 4 2816 704 = false ∧
    hotMoeFp32SingleBarrierAdmissible 12 8 2816 704 = false := by
  decide

/-! ## 2. Hyper-Calm Shannon Union Cap, `FR-Spec 8192` & Exact Geometric Renewal-Reward -/

/-- Hyper-calm Shannon speculative MoE union-cap percentage (`0..500%`):
    Row `0` keeps `100%` exact `Q4_0`; tightens `B=8 -> 125%` (`10` experts) and
    `B=16 -> 150%` (`12` experts) strictly under resident zero-miss `BoundedKl` with
    `liveH <= 350` mbits & `empP >= 820`, fail-closed on `ZeroUlpExact`, `ArgmaxInvariant`,
    and `Over-RAM`. -/
def shannonHyperCalmUnionCapPct
    (B certRank : Nat) (resZeroMiss liveHValid : Bool)
    (liveHMbits empPMilli basePct : Nat) : Nat :=
  if certRank ≥ 2 || basePct == 0 || B ≤ 1 || B > 32 then
    0
  else
    let ul := shannonUltraLowEntropyUnionCapPct B certRank resZeroMiss liveHValid liveHMbits empPMilli basePct
    if resZeroMiss && certRank == 0 && liveHValid && liveHMbits ≤ 350 && empPMilli ≥ 820 then
      let hc :=
        if B == 2 then 125
        else if B ≤ 4 then 125
        else if B ≤ 8 then 125
        else if B ≤ 16 then 150
        else 225
      Nat.min ul hc
    else
      ul

theorem shannon_hyper_calm_ucap_monotone_le_ultra_low
    (B certRank liveH empP basePct : Nat) (resZm lhv : Bool) :
    shannonHyperCalmUnionCapPct B certRank resZm lhv liveH empP basePct ≤
      shannonUltraLowEntropyUnionCapPct B certRank resZm lhv liveH empP basePct := by
  unfold shannonHyperCalmUnionCapPct
  split
  · exact Nat.zero_le _
  · split
    · exact Nat.min_le_left _ _
    · exact Nat.le_refl _

theorem shannon_hyper_calm_ucap_zero_ulp_exact
    (B certRank liveH empP basePct : Nat) (resZm lhv : Bool) (hRank : certRank ≥ 2) :
    shannonHyperCalmUnionCapPct B certRank resZm lhv liveH empP basePct = 0 := by
  unfold shannonHyperCalmUnionCapPct
  simp [hRank]

theorem shannon_hyper_calm_ucap_overram_and_argmax_unchanged
    (B certRank liveH empP basePct : Nat) (resZm lhv : Bool)
    (hGuard : resZm = false ∨ certRank ≥ 1) :
    shannonHyperCalmUnionCapPct B certRank resZm lhv liveH empP basePct =
      shannonUltraLowEntropyUnionCapPct B certRank resZm lhv liveH empP basePct := by
  unfold shannonHyperCalmUnionCapPct
  by_cases hEarly : certRank ≥ 2 || basePct == 0 || B ≤ 1 || B > 32
  · simp only [hEarly, ite_true]
    unfold shannonUltraLowEntropyUnionCapPct
    simp [hEarly]
  · simp only [hEarly]
    rcases hGuard with hOver | hRk
    · simp [hOver]
    · have hNe : (certRank == 0) = false := beq_false_of_ne (Nat.ne_of_gt hRk)
      simp [hNe]

/-- Hyper-calm Shannon `FR-Spec` frequency-sorted shortlist prefix (`0 B` repack):
    contracts `16384 -> 8192` strictly under `BoundedKl` (`certRank == 0`), zero OOV
    (`recentOov == 0`), `liveH <= 350` mbits, and `empP >= 850`; strictly fail-closed
    to `baseK` on `ZeroUlpExact` (`certRank >= 2`) or ANY OOV (`recentOov > 0`). -/
def shannonHyperCalmFrspecK
    (certRank liveHMbits empPMilli recentOov baseK : Nat) : Nat :=
  if certRank ≥ 2 || recentOov > 0 || baseK ≤ 8192 then
    baseK
  else if certRank == 0 && liveHMbits ≤ 350 && empPMilli ≥ 850 then
    Nat.min baseK 8192
  else
    shannonAdaptiveFrSpecK certRank liveHMbits empPMilli recentOov baseK

theorem shannon_hyper_calm_frspec_oov_and_zero_ulp_fail_closed
    (certRank liveH empP recentOov baseK : Nat)
    (hFail : certRank ≥ 2 ∨ recentOov > 0) :
    shannonHyperCalmFrspecK certRank liveH empP recentOov baseK = baseK := by
  unfold shannonHyperCalmFrspecK
  rcases hFail with hRk | hOov
  · simp [hRk]
  · simp [hOov]

theorem shannon_hyper_calm_frspec_8192_under_hyper_calm :
    shannonHyperCalmFrspecK 0 250 860 0 65536 = 8192 ∧
    shannonHyperCalmFrspecK 0 250 860 1 65536 = 65536 ∧
    shannonHyperCalmFrspecK 2 250 860 0 65536 = 65536 ∧
    shannonHyperCalmFrspecK 1 250 860 0 65536 = 65536 ∧
    shannonHyperCalmFrspecK 0 600 860 0 65536 = 16384 := by
  decide

/-- Tail-recursive integer truncation recurrence for exact finite geometric expectation
    `1000 * sum_{k=0}^{w-1} (p/1000)^k`. -/
def shannonGeoLoop : Nat → Nat → Nat → Nat → Nat
  | 0, _, _, acc => acc
  | rem + 1, p, term, acc =>
      let nxt := (term * p) / 1000
      shannonGeoLoop rem p nxt (acc + nxt)

/-- Exact integer finite geometric expected accepted tokens per wave (`milli`, `0..32000`). -/
def shannonGeometricExpectedAcceptedMilli (width empPMilli : Nat) : Nat :=
  let w := Nat.min 32 width
  let p := Nat.min 1000 empPMilli
  if w == 0 then 0 else shannonGeoLoop (w - 1) p 1000 1000

theorem shannon_geo_loop_ge_acc (rem p term acc : Nat) :
    acc ≤ shannonGeoLoop rem p term acc := by
  induction rem generalizing term acc with
  | zero => exact Nat.le_refl _
  | succ r ih =>
      simp only [shannonGeoLoop]
      exact Nat.le_trans (Nat.le_add_right acc _) (ih _ _)

theorem shannon_geometric_expected_accepted_pos (width empP : Nat) (hW : width ≥ 1) :
    shannonGeometricExpectedAcceptedMilli width empP ≥ 1000 := by
  unfold shannonGeometricExpectedAcceptedMilli
  have hLe : 1 ≤ Nat.min 32 width := Nat.le_min.mpr ⟨by decide, hW⟩
  have hMinPos : Nat.min 32 width ≠ 0 := Nat.ne_of_gt hLe
  have hBeq : (Nat.min 32 width == 0) = false := beq_false_of_ne hMinPos
  simp only [hBeq, Bool.false_eq_true, ite_false]
  exact shannon_geo_loop_ge_acc _ _ 1000 1000

theorem shannon_geometric_expected_accepted_benchmarks :
    shannonGeometricExpectedAcceptedMilli 1 900 = 1000 ∧
    shannonGeometricExpectedAcceptedMilli 8 800 = 4157 ∧
    shannonGeometricExpectedAcceptedMilli 8 850 = 4841 ∧
    shannonGeometricExpectedAcceptedMilli 16 850 = 6140 ∧
    shannonGeometricExpectedAcceptedMilli 16 900 = 8128 := by
  decide

/-- Scale-invariant exact geometric renewal-reward super-wave width governor
    (`blk = 8 <-> 16`, Over-RAM fail-closed `<= 4`):
    Eliminates hardcoded `tau16 <= 1950` ceilings by comparing pure throughput ratios:
      `E[N(16, p)] * (t8 + cd8) * 100 >= E[N(8, p)] * (t16 + cd16) * 103`. -/
def shannonRenewalSuperwaveBlock
    (resZeroMiss : Bool)
    (curBlk maxBlk empPMilli tauB8Milli tauB16Milli cdB8Milli cdB16Milli : Nat) : Nat :=
  let ep     := Nat.min 1000 empPMilli
  let c8     := tauB8Milli + cdB8Milli
  let c16    := tauB16Milli + cdB16Milli
  let capped := Nat.min curBlk maxBlk
  let en8    := shannonGeometricExpectedAcceptedMilli 8 ep
  let en16   := shannonGeometricExpectedAcceptedMilli 16 ep
  if !resZeroMiss then
    Nat.min capped 4
  else if maxBlk ≥ 16 && ep ≥ 780 && tauB8Milli > 0 && tauB16Milli > 0 &&
          c8 > 0 && c16 > 0 &&
          en16 * c8 * 100 ≥ en8 * c16 * 103 then
    16
  else if maxBlk ≥ 8 && capped > 8 && tauB8Milli > 0 && tauB16Milli > 0 &&
          c8 > 0 && c16 > 0 &&
          en16 * c8 ≤ en8 * c16 then
    8
  else if maxBlk ≥ 8 && capped > 8 && ep < 780 then
    8
  else if maxBlk ≥ 8 && capped < 8 && ep ≥ 400 then
    8
  else
    capped

theorem shannon_renewal_superwave_overram_fail_closed
    (curBlk maxBlk empP t8 t16 cd8 cd16 : Nat) :
    shannonRenewalSuperwaveBlock false curBlk maxBlk empP t8 t16 cd8 cd16 ≤ 4 := by
  unfold shannonRenewalSuperwaveBlock
  simp only [Bool.not_false, ite_true]
  exact Nat.min_le_right _ 4

private theorem mul_pos_iff_pos_left (c x : Nat) (hc : c > 0) :
    (c * x > 0) ↔ (x > 0) := by
  constructor
  · intro h
    cases x with
    | zero => simp at h
    | succ k => exact Nat.succ_pos k
  · intro h
    exact Nat.mul_pos hc h

/-- **Exact Scale-Invariance Theorem (`0 sorryAx`)**: multiplying ALL latency costs
    `(tau8, tau16, cd8, cd16)` by ANY positive hardware clock/baseline scaling factor `c > 0`
    leaves `shannonRenewalSuperwaveBlock` 100% invariant (mathematically impossible with any
    hardcoded `tau16 <= 1950` constant!). -/
theorem shannon_renewal_superwave_scale_invariant
    (resZm : Bool) (cb mb ep t8 t16 cd8 cd16 c : Nat) (hc : c > 0) :
    shannonRenewalSuperwaveBlock resZm cb mb ep (c * t8) (c * t16) (c * cd8) (c * cd16) =
      shannonRenewalSuperwaveBlock resZm cb mb ep t8 t16 cd8 cd16 := by
  unfold shannonRenewalSuperwaveBlock
  have ht8 : (c * t8 > 0) ↔ (t8 > 0) := mul_pos_iff_pos_left c t8 hc
  have ht16 : (c * t16 > 0) ↔ (t16 > 0) := mul_pos_iff_pos_left c t16 hc
  have hadd8 : c * t8 + c * cd8 = c * (t8 + cd8) := (Nat.mul_add c t8 cd8).symm
  have hadd16 : c * t16 + c * cd16 = c * (t16 + cd16) := (Nat.mul_add c t16 cd16).symm
  have hc8 : (c * t8 + c * cd8 > 0) ↔ (t8 + cd8 > 0) := by
    rw [hadd8]; exact mul_pos_iff_pos_left c (t8 + cd8) hc
  have hc16 : (c * t16 + c * cd16 > 0) ↔ (t16 + cd16 > 0) := by
    rw [hadd16]; exact mul_pos_iff_pos_left c (t16 + cd16) hc
  have hProm :
      (shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (c * t8 + c * cd8) * 100 ≥
       shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (c * t16 + c * cd16) * 103) ↔
      (shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (t8 + cd8) * 100 ≥
       shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (t16 + cd16) * 103) := by
    rw [hadd8, hadd16]
    have hL : shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (c * (t8 + cd8)) * 100 =
              c * (shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (t8 + cd8) * 100) := by
      ac_rfl
    have hR : shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (c * (t16 + cd16)) * 103 =
              c * (shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (t16 + cd16) * 103) := by
      ac_rfl
    rw [hL, hR]
    exact Nat.mul_le_mul_left_iff hc
  have hDem :
      (shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (c * t8 + c * cd8) ≤
       shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (c * t16 + c * cd16)) ↔
      (shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (t8 + cd8) ≤
       shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (t16 + cd16)) := by
    rw [hadd8, hadd16]
    have hL : shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (c * (t8 + cd8)) =
              c * (shannonGeometricExpectedAcceptedMilli 16 (Nat.min 1000 ep) * (t8 + cd8)) := by
      ac_rfl
    have hR : shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (c * (t16 + cd16)) =
              c * (shannonGeometricExpectedAcceptedMilli 8 (Nat.min 1000 ep) * (t16 + cd16)) := by
      ac_rfl
    rw [hL, hR]
    exact Nat.mul_le_mul_left_iff hc
  simp only [ht8, ht16, hc8, hc16, hProm, hDem]

/-- Instantiation of `DeterministicEngineering.Discipline.ScaleInvariantPolicyLaw`
    for `shannonRenewalSuperwaveBlock`. -/
def qsrRenewalScaleInvariantLaw :
    ScaleInvariantPolicyLaw (Nat × Nat × Nat × Nat) (Bool × Nat × Nat × Nat) Nat where
  name := "kontinuum-shannon-renewal-superwave-scale-invariance"
  scale := fun c (t8, t16, cd8, cd16) => (c * t8, c * t16, c * cd8, c * cd16)
  eval := fun (t8, t16, cd8, cd16) (zm, cb, mb, ep) =>
    shannonRenewalSuperwaveBlock zm cb mb ep t8 t16 cd8 cd16
  scale_invariant := fun c (t8, t16, cd8, cd16) (zm, cb, mb, ep) hc =>
    shannon_renewal_superwave_scale_invariant zm cb mb ep t8 t16 cd8 cd16 c hc

/-- Instantiation of `DeterministicEngineering.Discipline.HysteresisBandLaw`
    proving zero ping-pong oscillation between `blk = 8 <-> 16` (`103/100 > 1/1`). -/
def qsrRenewalHysteresisLaw : HysteresisBandLaw where
  name := "kontinuum-shannon-renewal-blk8-16-hysteresis"
  promoteNum := 103
  promoteDen := 100
  demoteNum := 1
  demoteDen := 1
  promoteDen_pos := by decide
  demoteDen_pos := by decide
  strict_band := by decide

/-- Exact combined Roofline -> Shannon renewal velocity (`tok/s * 10`). -/
def shannonRenewalVelocityToksX10 (width empPMilli waveMsX10 : Nat) : Nat :=
  rooflineToShannonEffectiveToksX10
    (shannonGeometricExpectedAcceptedMilli width empPMilli)
    waveMsX10

/-- **Constructive 4-Level Roofline -> Shannon `100 -> 200+ tok/s` Ladder**:
    - Level 0 (`B = 1` physical roofline): `97.0 < 100 tok/s` DRAM ceiling.
    - Level 1 (`B = 8` Quad-Shuffle + WKS/FP16 AMX, `33.5 ms`, `p = 0.80`): `124.0 >= 120 tok/s`.
    - Level 2 (`B = 8` Hyper-Calm `125%` + `FR-Spec 8K`, `30.0 ms`, `p = 0.85`): `161.3 >= 160 tok/s`.
    - Level 3 (`B = 16` Scale-Invariant Renewal Super-Wave `150%`, `38.5 ms`, `p = 0.90`): `210.8 >= 210 > 200 tok/s`. -/
theorem roofline_to_shannon_renewal_200_toks_ladder :
    shannonRenewalVelocityToksX10 1 900 103 < 1000 ∧
    shannonRenewalVelocityToksX10 8 800 335 ≥ 1200 ∧
    shannonRenewalVelocityToksX10 8 850 300 ≥ 1600 ∧
    shannonRenewalVelocityToksX10 16 900 385 ≥ 2100 ∧
    shannonRenewalSuperwaveBlock true 8 16 850 1700 2040 320 380 = 16 ∧
    shannonRenewalSuperwaveBlock true 16 16 850 1700 2600 320 380 = 8 := by
  decide

end BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw

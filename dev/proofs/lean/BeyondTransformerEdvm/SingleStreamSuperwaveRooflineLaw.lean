import BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw.Core

namespace BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw

open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open LeanPoo.Quint
open BeyondTransformerEdvm.AcceptancePreservingUnionCapAndSunkCostSpecLaw

/-! ## 5. Occupancy-Aware Router AMX, Wide-Verify `pk_v32`, Concurrent 4-Bucket Compressed Split & Resident Multi-Width Sunk-Cost Rescue -/

/-- Occupancy-aware router AMX admission: `mg_router_proj_amx_b` (`BM=32, BN=32`)
    requires either wide verify/prefill (`B >= 17`) or very large expert tables
    (`E >= 512`) so threadgroup count never starves GPU cores on narrow `B <= 16`.
    Strictly dyadic-class invariant across `[1..2]`, `[3..4]`, `[5..8]`, `[9..16]`, `[17..32]`. -/
def routerProjAmxOccupancyAdmissible (B E H : Nat) : Bool :=
  H > 0 && H % 32 == 0 && (B >= 17 || (B >= 5 && E >= 512))

theorem router_proj_amx_rejects_underoccupied_narrow_batch
    (B E H : Nat) (hB : B ≤ 16) (hE : E < 512) :
    routerProjAmxOccupancyAdmissible B E H = false := by
  unfold routerProjAmxOccupancyAdmissible
  have h1 : (B >= 17) = false := by simp; omega
  have h2 : (E >= 512) = false := by simp; omega
  simp [h1, h2]

theorem router_proj_amx_admits_wide_batch
    (B E H : Nat) (hB : B ≥ 17) (hH : H > 0) (hDiv : H % 32 = 0) :
    routerProjAmxOccupancyAdmissible B E H = true := by
  unfold routerProjAmxOccupancyAdmissible
  simp [hB, hH, hDiv]

theorem router_proj_amx_occupancy_dyadic_invariant
    (B1 B2 E H : Nat)
    (hSame : (B1 ≤ 4 ∧ B2 ≤ 4) ∨ (5 ≤ B1 ∧ B1 ≤ 16 ∧ 5 ≤ B2 ∧ B2 ≤ 16) ∨ (17 ≤ B1 ∧ 17 ≤ B2)) :
    routerProjAmxOccupancyAdmissible B1 E H = routerProjAmxOccupancyAdmissible B2 E H := by
  unfold routerProjAmxOccupancyAdmissible
  rcases hSame with ⟨h1, h2⟩ | ⟨h1a, h1b, h2a, h2b⟩ | ⟨h1, h2⟩
  · have a1 : (B1 >= 17) = false := by simp; omega
    have a2 : (B2 >= 17) = false := by simp; omega
    have b1 : (B1 >= 5) = false := by simp; omega
    have b2 : (B2 >= 5) = false := by simp; omega
    simp [a1, a2, b1, b2]
  · have a1 : (B1 >= 17) = false := by simp; omega
    have a2 : (B2 >= 17) = false := by simp; omega
    have b1 : (B1 >= 5) = true := by simp; omega
    have b2 : (B2 >= 5) = true := by simp; omega
    simp [a1, a2, b1, b2]
  · have a1 : (B1 >= 17) = true := by simp; omega
    have a2 : (B2 >= 17) = true := by simp; omega
    simp [a1, a2]

/-- Super-wave wide-verify `B = 17..32` `pk_v32` admission: avoids 50% `BM = 32` MMA row
    waste on `B <= 16` (`kmajor_m16` stays strictly optimal on `B <= 16`); `GLU` uses FP32
    `0-ULP` accumulation, whereas `Linear` FP16 accumulation is strictly forbidden under
    `reqZeroUlp = true`. -/
def wideVerifyPk32Admissible (isGlu reqZeroUlp : Bool) (B H N : Nat) : Bool :=
  17 <= B && B <= 32 && H >= 64 && H % 64 == 0 && N >= 32 && (isGlu || !reqZeroUlp)

theorem wide_verify_pk32_linear_preserves_zero_ulp (B H N : Nat) :
    wideVerifyPk32Admissible false true B H N = false := by
  simp [wideVerifyPk32Admissible]

theorem wide_verify_pk32_glu_allows_zero_ulp_superwave :
    wideVerifyPk32Admissible true true 24 2816 2112 = true := by
  decide

theorem wide_verify_pk32_rejects_narrow_batch
    (isGlu reqZeroUlp : Bool) (B H N : Nat) (hB : B ≤ 16) :
    wideVerifyPk32Admissible isGlu reqZeroUlp B H N = false := by
  unfold wideVerifyPk32Admissible
  have h1 : (17 <= B) = false := by simp; omega
  simp [h1]

/-- Concurrent-DAG 4-bucket compressed cold-split admission (`split_q2 = 1` on `B <= 16`):
    routes `cnt == 1` `Q3_NU32`/`Q2_0_OPT` experts onto 0-SRAM `64t`/`128t` cold kernels
    in parallel with `Q4_COLD`, `Q4_HOT`, and `Q3Q2_HOT` (`0` extra DAG barriers!). -/
def compressedColdSplitAdmissible (emitQ2 q3MmaReady coldPsosReady : Bool) (B : Nat) : Bool :=
  emitQ2 && q3MmaReady && coldPsosReady && 2 <= B && B <= 16

def compressedColdSplitDispatchCount (emitQ2 q3MmaReady coldPsosReady : Bool) (B : Nat) : Nat :=
  if !emitQ2 then 6
  else if compressedColdSplitAdmissible emitQ2 q3MmaReady coldPsosReady B then 10
  else if q3MmaReady then 8
  else 6

theorem compressed_cold_split_dispatches_bounded
    (emitQ2 q3MmaReady coldPsosReady : Bool) (B : Nat) :
    let n := compressedColdSplitDispatchCount emitQ2 q3MmaReady coldPsosReady B
    (n = 6 ∨ n = 8 ∨ n = 10) ∧
    (n = 10 ↔ compressedColdSplitAdmissible emitQ2 q3MmaReady coldPsosReady B = true) := by
  dsimp only
  unfold compressedColdSplitDispatchCount compressedColdSplitAdmissible
  cases emitQ2 <;> cases q3MmaReady <;> cases coldPsosReady <;>
    by_cases h2 : 2 ≤ B <;> by_cases h16 : B ≤ 16 <;> simp [h2, h16]

theorem compressed_cold_split_off_above_16
    (emitQ2 q3MmaReady coldPsosReady : Bool) (B : Nat) (hB : B > 16) :
    compressedColdSplitAdmissible emitQ2 q3MmaReady coldPsosReady B = false := by
  unfold compressedColdSplitAdmissible
  have h16 : (B <= 16) = false := by simp; omega
  simp [h16]

/-- Resident zero-miss multi-width sunk-cost rescue (`1 | 2 | 4`): rescues post-diffusion
    `vn = 1` blocks on 100% resident zero-miss topologies (`InRamStrided` / `FullPyramidZeroMiss`)
    whenever calibrated `B = 2` OR conservative geometric `B = 4` beats `B = 1` by `>= 2%`.
    Strictly fail-closed (`1`) on partial Over-RAM. -/
def residentSunkCostRescueWidth
    (resZm postDiffSunk : Bool)
    (availWidth p1Milli empPMilli calB2Q16 tau2Milli tau4Milli cObsMilli : Nat) : Nat :=
  if !resZm || !postDiffSunk || availWidth < 2 || p1Milli < 200 || tau2Milli < 1000 then
    1
  else
    let effCal := Nat.max 32768 (Nat.min 81920 calB2Q16)
    let calP1 := Nat.min 1000 ((p1Milli * effCal) / 65536)
    if (1000 + calP1) * (1000 + cObsMilli) >= 1020 * (tau2Milli + cObsMilli) then
      2
    else if availWidth >= 4 && p1Milli >= 250 && empPMilli >= 550 && tau4Milli >= 1000 then
      let ep := Nat.min 920 empPMilli
      let s2 := (calP1 * ep) / 1000
      let s3 := (s2 * ep) / 1000
      let el4 := Nat.min 4000 (1000 + calP1 + s2 + s3)
      if el4 * (1000 + cObsMilli) >= 1020 * (tau4Milli + cObsMilli) then 4 else 1
    else
      1

theorem resident_sunk_cost_rescue_overram_fail_closed
    (postDiffSunk : Bool)
    (availWidth p1Milli empPMilli calB2Q16 tau2Milli tau4Milli cObsMilli : Nat) :
    residentSunkCostRescueWidth false postDiffSunk availWidth p1Milli empPMilli calB2Q16 tau2Milli tau4Milli cObsMilli = 1 := by
  simp [residentSunkCostRescueWidth]

theorem resident_sunk_cost_rescue_bounded
    (resZm postDiffSunk : Bool)
    (availWidth p1Milli empPMilli calB2Q16 tau2Milli tau4Milli cObsMilli : Nat) :
    let w := residentSunkCostRescueWidth resZm postDiffSunk availWidth p1Milli empPMilli calB2Q16 tau2Milli tau4Milli cObsMilli
    (w = 1 ∨ w = 2 ∨ w = 4) ∧ w ≤ Nat.max 1 availWidth := by
  dsimp only
  unfold residentSunkCostRescueWidth
  dsimp only
  by_cases hPre : (!resZm || !postDiffSunk || decide (availWidth < 2) || decide (p1Milli < 200) || decide (tau2Milli < 1000)) = true
  · rw [if_pos hPre]
    exact ⟨Or.inl rfl, Nat.le_max_left 1 availWidth⟩
  · rw [if_neg hPre]
    have hAv2 : availWidth ≥ 2 := by
      simp only [Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq, not_or] at hPre
      omega
    by_cases h2 : (1000 + Nat.min 1000 (p1Milli * Nat.max 32768 (Nat.min 81920 calB2Q16) / 65536)) * (1000 + cObsMilli) ≥ 1020 * (tau2Milli + cObsMilli)
    · rw [if_pos h2]
      exact ⟨Or.inr (Or.inl rfl), Nat.le_trans hAv2 (Nat.le_max_right 1 availWidth)⟩
    · rw [if_neg h2]
      by_cases hB4 : (decide (availWidth ≥ 4) && decide (p1Milli ≥ 250) && decide (empPMilli ≥ 550) && decide (tau4Milli ≥ 1000)) = true
      · rw [if_pos hB4]
        have hAv4 : availWidth ≥ 4 := by
          simp only [Bool.and_eq_true, decide_eq_true_eq] at hB4
          exact hB4.1.1.1
        split
        · exact ⟨Or.inr (Or.inr rfl), Nat.le_trans hAv4 (Nat.le_max_right 1 availWidth)⟩
        · exact ⟨Or.inl rfl, Nat.le_max_left 1 availWidth⟩
      · rw [if_neg hB4]
        exact ⟨Or.inl rfl, Nat.le_max_left 1 availWidth⟩

theorem resident_sunk_cost_rescue_witness_b4_q3_full_pyramid :
    residentSunkCostRescueWidth true true 16 350 780 75000 1600 1950 250 = 4 := by
  decide

/-! ## 6. Executable Quint Model Specification (`LeanPoo.Quint`) -/

def superwaveRooflineQntSpec : QntSpec :=
  QntSpec.stack
    [ projectThreatInvariants
        [ ("batch_or_bitmask_oob",
            QntExpr.or
              (QntExpr.lt (.var "batchWidth") (.int 2))
              (QntExpr.gt (.var "batchWidth") (.int 32)))
        , ("hot_chunks_exceed_64",
            QntExpr.gt (.var "hotChunksUpper") (.int 64))
        , ("zero_ulp_capped",
            QntExpr.and
              (QntExpr.ge (.var "certRank") (.int 2))
              (QntExpr.gt (.var "uCapExperts") (.int 0)))
        , ("overram_not_fail_closed",
            QntExpr.and
              (QntExpr.eq (.var "residentZeroMiss") (.bool false))
              (QntExpr.or
                (QntExpr.gt (.var "dualMode") (.int 0))
                (QntExpr.or
                  (QntExpr.gt (.var "hybridCap") (.int 4))
                  (QntExpr.gt (.var "rescueWidth") (.int 1)))))
        , ("hybrid_cap_exceeds_32",
            QntExpr.gt (.var "hybridCap") (.int 32))
        , ("router_amx_underoccupied",
            QntExpr.and
              (QntExpr.eq (.var "routerAmxActive") (.bool true))
              (QntExpr.le (.var "batchWidth") (.int 16)))
        , ("split_q2_invalid_dispatch_count",
            QntExpr.or
              (QntExpr.lt (.var "moeDispatches") (.int 6))
              (QntExpr.gt (.var "moeDispatches") (.int 10))) ]
    , QntSpec.addActions
        [ { name := "stepResidentNarrowM8"
            guards := []
            updates :=
              [ ("residentZeroMiss", .bool true)
              , ("superwaveReady", .bool true)
              , ("certRank", .int 0)
              , ("batchWidth", .int 4)
              , ("uCapExperts", .int 18)
              , ("dualMode", .int 0)
              , ("hybridCap", .int 8)
              , ("hotChunksUpper", .int 20)
              , ("routerAmxActive", .bool false)
              , ("moeDispatches", .int 10)
              , ("rescueWidth", .int 4) ] }
        , { name := "stepResidentB16Fork"
            guards := []
            updates :=
              [ ("residentZeroMiss", .bool true)
              , ("superwaveReady", .bool true)
              , ("certRank", .int 0)
              , ("batchWidth", .int 16)
              , ("uCapExperts", .int 32)
              , ("dualMode", .int 1)
              , ("hybridCap", .int 16)
              , ("hotChunksUpper", .int 40)
              , ("routerAmxActive", .bool false)
              , ("moeDispatches", .int 10)
              , ("rescueWidth", .int 2) ] }
        , { name := "stepResidentSuperwave32"
            guards := []
            updates :=
              [ ("residentZeroMiss", .bool true)
              , ("superwaveReady", .bool true)
              , ("certRank", .int 1)
              , ("batchWidth", .int 32)
              , ("uCapExperts", .int 40)
              , ("dualMode", .int 2)
              , ("hybridCap", .int 32)
              , ("hotChunksUpper", .int 56)
              , ("routerAmxActive", .bool true)
              , ("moeDispatches", .int 8)
              , ("rescueWidth", .int 1) ] }
        , { name := "stepResidentZeroUlpExact"
            guards := []
            updates :=
              [ ("residentZeroMiss", .bool true)
              , ("superwaveReady", .bool true)
              , ("certRank", .int 2)
              , ("batchWidth", .int 16)
              , ("uCapExperts", .int 0)
              , ("dualMode", .int 0)
              , ("hybridCap", .int 16)
              , ("hotChunksUpper", .int 8)
              , ("routerAmxActive", .bool false)
              , ("moeDispatches", .int 6)
              , ("rescueWidth", .int 2) ] }
        , { name := "stepOverRamFailClosed"
            guards := []
            updates :=
              [ ("residentZeroMiss", .bool false)
              , ("superwaveReady", .bool false)
              , ("certRank", .int 0)
              , ("batchWidth", .int 4)
              , ("uCapExperts", .int 16)
              , ("dualMode", .int 0)
              , ("hybridCap", .int 4)
              , ("hotChunksUpper", .int 18)
              , ("routerAmxActive", .bool false)
              , ("moeDispatches", .int 10)
              , ("rescueWidth", .int 1) ] } ]
    , QntSpec.addVars
        [ { name := "residentZeroMiss", ty := .bool, init := .bool true }
        , { name := "superwaveReady",   ty := .bool, init := .bool true }
        , { name := "certRank",         ty := .int,  init := .int 0 }
        , { name := "batchWidth",       ty := .int,  init := .int 8 }
        , { name := "uCapExperts",      ty := .int,  init := .int 22 }
        , { name := "dualMode",         ty := .int,  init := .int 0 }
        , { name := "hybridCap",        ty := .int,  init := .int 8 }
        , { name := "hotChunksUpper",   ty := .int,  init := .int 26 }
        , { name := "routerAmxActive",  ty := .bool, init := .bool false }
        , { name := "moeDispatches",    ty := .int,  init := .int 6 }
        , { name := "rescueWidth",      ty := .int,  init := .int 1 } ]
    ] (QntSpec.empty "single_stream_superwave")

theorem superwave_qnt_frame_covers_all_vars :
    ∀ act ∈ superwaveRooflineQntSpec.actions, ∀ v ∈ superwaveRooflineQntSpec.vars,
      v.name ∈ act.updatedVars ∨ v.name ∈ superwaveRooflineQntSpec.frameVars act := by
  intro act _ v hv
  exact frameVars_cover_all_vars superwaveRooflineQntSpec act v hv

#guard strictNonSmtQuintProfile.includeApalache == false
#guard (superwaveRooflineQntSpec.emitModule.splitOn "module single_stream_superwave").length > 1
#guard (superwaveRooflineQntSpec.emitModule.splitOn "no_hot_chunks_exceed_64").length > 1
#guard (superwaveRooflineQntSpec.emitModule.splitOn "no_router_amx_underoccupied").length > 1

/-! ## 7. TCB Axiom Hygiene Verification (`0 sorryAx`, `0 native_decide`) -/

#print axioms kmajor_double_buffer_warp_private_safe
#print axioms kmajor_m8_linear_fits_8kib
#print axioms kmajor_m16_glu_fits_16kib
#print axioms superwave_bitmask_shift_safe
#print axioms superwave_b_le_16_preserves_acp_exact
#print axioms superwave_union_cap_monotone_in_b
#print axioms superwave_hot_chunks_fit_64
#print axioms superwave_u_cap_le_40_at_k8
#print axioms conditional_survival_monotone_bounded
#print axioms conditional_survival_overram_invariant
#print axioms conditional_survival_bimodal_conservative
#print axioms legacy_marginal_cap_truncation_refuted
#print axioms sunk_cost_flat_tile_fill_bounded_and_reward_dominant
#print axioms dual_block_pass_overram_fail_closed
#print axioms superwave_hybrid_cap_bounds
#print axioms router_proj_amx_rejects_underoccupied_narrow_batch
#print axioms router_proj_amx_admits_wide_batch
#print axioms router_proj_amx_occupancy_dyadic_invariant
#print axioms wide_verify_pk32_linear_preserves_zero_ulp
#print axioms wide_verify_pk32_glu_allows_zero_ulp_superwave
#print axioms wide_verify_pk32_rejects_narrow_batch
#print axioms compressed_cold_split_dispatches_bounded
#print axioms compressed_cold_split_off_above_16
#print axioms resident_sunk_cost_rescue_overram_fail_closed
#print axioms resident_sunk_cost_rescue_bounded
#print axioms resident_sunk_cost_rescue_witness_b4_q3_full_pyramid
#print axioms superwave_qnt_frame_covers_all_vars

end BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw

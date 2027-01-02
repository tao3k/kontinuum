-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/-
  # Contiguous `Q6_K_GPU` Shortlist Arena, Dual-Slot Prewarm Parity,
    Width-Normalized Confidence & Contiguous-Roofline `B=16` Velocity
    Business Contracts, 5-Backend Parity & SSOT Quint Projection
    (`ContiguousQ6kShortlistAndDualSlotRooflineLaw`)

  Zero `sorryAx`, zero `native_decide`, zero SMT in the proof TCB.
  Zero hand-written `.qnt` files: emits SSOT Quint specification & 6 targeted
  mutants via `LeanPoo.Quint.Spec` / `LeanPoo.Quint.Emit`.
-/

import DeterministicEngineering.Discipline.CodeDiscipline
import DeterministicEngineering.Discipline.AbiAndIsaExtractors
import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Projection
import LeanPoo.Challenge.Synthesis
import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw.Core
import BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw.ProtocolDiscovery

namespace BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw

open DeterministicEngineering.Discipline
open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Verification
open LeanPoo.Challenge
open LeanPoo.Challenge.Generators
open LeanPoo.Quint

/-! ## 1. 5-Backend S-Tile-Lang Coverage Parity (`Q6_K_GPU` Shortlist Family) -/

def q6slFiveBackendPrimitives : List String :=
  [ "mg_pack_frspec_q6k_gpu"
  , "mg_lmhead_q6kgpu_frspec_m8"
  , "mg_lmhead_q6kgpu_frspec_m16" ]

def q6slFiveBackendCoverageSpecs : List BackendCoverageSpec :=
  mkUniformBackendCoverageSpecs
    "contiguous-q6k-gpu-shortlist"
    "metal"
    ["cuda", "rocm", "vulkan", "ascend"]
    q6slFiveBackendPrimitives

theorem q6sl_five_backend_coverage_clean :
    q6slFiveBackendCoverageSpecs.all (fun s => (checkBackendCoverage s).isEmpty) = true :=
  uniform_backend_coverage_passes _ _ _ _

/-! ## 2. `BusinessSpec`, `CheckedSystem` & `DiscriminationWitness` (`6` Business Mutants) -/

structure Q6kShortlistAuditState where
  resZeroMiss    : Bool
  pressureLevel  : Nat
  activeTurns    : Nat
  q6Packed       : Bool
  q6Published    : Bool
  certRank       : Nat
  empPMilli      : Nat
  effConfMilli   : Nat
  swizRefreshes  : Nat
  slot0Warmed    : Bool
  slot1Warmed    : Bool
  deriving DecidableEq, Repr

inductive Q6kShortlistAuditAction where
  | stepPackAndPublishInRam
  | stepBeginCalmTurnB16
  | stepZeroUlpExactWithQ6kGpu
  | stepQuiescentSwizzleRefresh
  | stepPressureDisableArena
  | stepOverRamFailClosed
  deriving DecidableEq, Repr

private def q6slSafeInv (s : Q6kShortlistAuditState) : Bool :=
  (!s.q6Published || s.q6Packed) &&
  (s.resZeroMiss || !s.q6Published) &&
  (s.pressureLevel == 0 || !s.q6Published) &&
  ((s.certRank == 0 && s.resZeroMiss) || s.effConfMilli == min s.empPMilli 1000) &&
  (s.swizRefreshes <= 2) &&
  (s.slot0Warmed == s.slot1Warmed)

def q6slInitState : Q6kShortlistAuditState :=
  { resZeroMiss := true, pressureLevel := 0, activeTurns := 0,
    q6Packed := true, q6Published := true, certRank := 0,
    empPMilli := 590, effConfMilli := 860, swizRefreshes := 0,
    slot0Warmed := true, slot1Warmed := true }

def safeQ6slStep (_s : Q6kShortlistAuditState) :
    List (Q6kShortlistAuditAction × Q6kShortlistAuditState) :=
  [ (.stepPackAndPublishInRam, q6slInitState)
  , (.stepBeginCalmTurnB16, { q6slInitState with activeTurns := 1 })
  , (.stepZeroUlpExactWithQ6kGpu,
      { q6slInitState with activeTurns := 1, certRank := 2, effConfMilli := 590 })
  , (.stepQuiescentSwizzleRefresh,
      { q6slInitState with activeTurns := 0, swizRefreshes := 1 })
  , (.stepPressureDisableArena,
      { q6slInitState with pressureLevel := 1, q6Packed := false, q6Published := false })
  , (.stepOverRamFailClosed,
      { resZeroMiss := false, pressureLevel := 0, activeTurns := 0,
        q6Packed := false, q6Published := false, certRank := 0,
        empPMilli := 590, effConfMilli := 590, swizRefreshes := 0,
        slot0Warmed := true, slot1Warmed := true }) ]

def q6slBusinessSpec : BusinessSpec Q6kShortlistAuditState Q6kShortlistAuditAction where
  name := "contiguous_q6k_shortlist_and_dual_slot_controller"
  protocol :=
    { inv := fun s => q6slSafeInv s = true
      authorized := fun _ _ => True
      transition := fun s a s' => (a, s') ∈ safeQ6slStep s
      step_sound := by
        intro s a s' _ _ hStep
        simp only [safeQ6slStep, List.mem_cons, List.not_mem_nil, or_false] at hStep
        rcases hStep with h1 | h2 | h3 | h4 | h5 | h6
        · cases h1; decide
        · cases h2; decide
        · cases h3; decide
        · cases h4; decide
        · cases h5; decide
        · cases h6; decide }
  threats :=
    [ { name := "publish_without_pack"
        isAttack := fun s => s.q6Published && !s.q6Packed }
    , { name := "overram_q6k_arena_leak"
        isAttack := fun s => !s.resZeroMiss && s.q6Published }
    , { name := "pressure_q6k_arena_leak"
        isAttack := fun s => s.pressureLevel > 0 && s.q6Published }
    , { name := "zero_ulp_width_norm_conf_leak"
        isAttack := fun s => s.certRank != 0 && s.effConfMilli != min s.empPMilli 1000 }
    , { name := "unbounded_swizzle_refresh_storm"
        isAttack := fun s => s.swizRefreshes > 2 }
    , { name := "single_slot_prewarm_drift"
        isAttack := fun s => s.slot0Warmed != s.slot1Warmed } ]

def safeQ6slCheckedSys : CheckedSystem Q6kShortlistAuditState Q6kShortlistAuditAction :=
  CheckedSystem.ofForwardStep "safe_q6sl_controller" (fun s => s == q6slInitState) safeQ6slStep

private def mkQ6slMutantSys (nm : String) (a : Q6kShortlistAuditAction) (bad : Q6kShortlistAuditState) :
    CheckedSystem Q6kShortlistAuditState Q6kShortlistAuditAction :=
  CheckedSystem.ofForwardStep nm (fun s => s == q6slInitState) (fun _ => [(a, bad)])

def mutantPublishBeforePackSys :=
  mkQ6slMutantSys "mutant_publish_before_pack" .stepPackAndPublishInRam
    { q6slInitState with q6Packed := false, q6Published := true }
def mutantOverRamQ6kArenaSys :=
  mkQ6slMutantSys "mutant_overram_q6k_arena" .stepOverRamFailClosed
    { q6slInitState with resZeroMiss := false, q6Published := true }
def mutantPressureQ6kArenaSys :=
  mkQ6slMutantSys "mutant_pressure_q6k_arena" .stepPressureDisableArena
    { q6slInitState with pressureLevel := 1, q6Published := true }
def mutantZeroUlpWidthNormConfSys :=
  mkQ6slMutantSys "mutant_zero_ulp_width_norm_conf" .stepZeroUlpExactWithQ6kGpu
    { q6slInitState with certRank := 2, effConfMilli := 860 }
def mutantSwizzleRefreshStormSys :=
  mkQ6slMutantSys "mutant_swizzle_refresh_storm" .stepQuiescentSwizzleRefresh
    { q6slInitState with swizRefreshes := 3 }
def mutantSingleSlotPrewarmDriftSys :=
  mkQ6slMutantSys "mutant_single_slot_prewarm_drift" .stepPackAndPublishInRam
    { q6slInitState with slot0Warmed := true, slot1Warmed := false }

private def posQ6slTrace : AttackTrace Q6kShortlistAuditState Q6kShortlistAuditAction :=
  { initial := q6slInitState
    steps := [ (.stepBeginCalmTurnB16, { q6slInitState with activeTurns := 1 }) ] }

private def mkQ6slDisc (a : Q6kShortlistAuditAction) (bad : Q6kShortlistAuditState) :
    DiscriminationWitness Q6kShortlistAuditState Q6kShortlistAuditAction :=
  { positiveTrace := posQ6slTrace, attackTrace := { initial := q6slInitState, steps := [(a, bad)] } }

theorem q6sl_spec_discriminates_all_six_business_mutants :
    verifyDiscrimination q6slBusinessSpec safeQ6slCheckedSys mutantPublishBeforePackSys
      (mkQ6slDisc .stepPackAndPublishInRam { q6slInitState with q6Packed := false, q6Published := true }) = true ∧
    verifyDiscrimination q6slBusinessSpec safeQ6slCheckedSys mutantOverRamQ6kArenaSys
      (mkQ6slDisc .stepOverRamFailClosed { q6slInitState with resZeroMiss := false, q6Published := true }) = true ∧
    verifyDiscrimination q6slBusinessSpec safeQ6slCheckedSys mutantPressureQ6kArenaSys
      (mkQ6slDisc .stepPressureDisableArena { q6slInitState with pressureLevel := 1, q6Published := true }) = true ∧
    verifyDiscrimination q6slBusinessSpec safeQ6slCheckedSys mutantZeroUlpWidthNormConfSys
      (mkQ6slDisc .stepZeroUlpExactWithQ6kGpu { q6slInitState with certRank := 2, effConfMilli := 860 }) = true ∧
    verifyDiscrimination q6slBusinessSpec safeQ6slCheckedSys mutantSwizzleRefreshStormSys
      (mkQ6slDisc .stepQuiescentSwizzleRefresh { q6slInitState with swizRefreshes := 3 }) = true ∧
    verifyDiscrimination q6slBusinessSpec safeQ6slCheckedSys mutantSingleSlotPrewarmDriftSys
      (mkQ6slDisc .stepPackAndPublishInRam { q6slInitState with slot0Warmed := true, slot1Warmed := false }) = true := by
  decide

theorem q6sl_six_mutants_refuted :
    ¬ (∀ s, Reachable mutantPublishBeforePackSys.isInit mutantPublishBeforePackSys.stepRel s →
        q6slBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantOverRamQ6kArenaSys.isInit mutantOverRamQ6kArenaSys.stepRel s →
        q6slBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantPressureQ6kArenaSys.isInit mutantPressureQ6kArenaSys.stepRel s →
        q6slBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantZeroUlpWidthNormConfSys.isInit mutantZeroUlpWidthNormConfSys.stepRel s →
        q6slBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantSwizzleRefreshStormSys.isInit mutantSwizzleRefreshStormSys.stepRel s →
        q6slBusinessSpec.anyThreatActive s = false) ∧
    ¬ (∀ s, Reachable mutantSingleSlotPrewarmDriftSys.isInit mutantSingleSlotPrewarmDriftSys.stepRel s →
        q6slBusinessSpec.anyThreatActive s = false) := by
  have h := q6sl_spec_discriminates_all_six_business_mutants
  exact
    ⟨(verifyDiscrimination_separates_systems _ _ _ _ h.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ h.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ h.2.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ h.2.2.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ h.2.2.2.2.1).2,
     (verifyDiscrimination_separates_systems _ _ _ _ h.2.2.2.2.2).2⟩

/-! ## 3. SSOT `LeanPoo.Quint.Spec` Specification & `6` Targeted Quint Mutants -/

def contiguousQ6kShortlistQntSpec : QntSpec :=
  QntSpec.stack
    [ projectThreatInvariants
        [ ("publish_before_pack",
            QntExpr.and (QntExpr.eq (.var "q6Published") (.bool true))
              (QntExpr.eq (.var "q6Packed") (.bool false)))
        , ("overram_q6k_arena",
            QntExpr.and (QntExpr.eq (.var "resZm") (.bool false))
              (QntExpr.eq (.var "q6Published") (.bool true)))
        , ("pressure_q6k_arena",
            QntExpr.and (QntExpr.gt (.var "pressureLevel") (.int 0))
              (QntExpr.eq (.var "q6Published") (.bool true)))
        , ("zero_ulp_conf_lift",
            QntExpr.and (QntExpr.gt (.var "certRank") (.int 0))
              (QntExpr.not (QntExpr.eq (.var "effConfMilli") (.var "empPMilli"))))
        , ("unbounded_swizzle_refreshes",
            QntExpr.gt (.var "swizRefreshes") (.int 2))
        , ("single_slot_prewarm_drift",
            QntExpr.not (QntExpr.eq (.var "slot0Warmed") (.var "slot1Warmed"))) ]
    , QntSpec.addActions
        [ { name := "stepPackAndPublishInRam", guards := []
            updates :=
              [ ("resZm", .bool true), ("pressureLevel", .int 0), ("activeTurns", .int 0),
                ("q6Packed", .bool true), ("q6Published", .bool true), ("certRank", .int 0),
                ("empPMilli", .int 590), ("effConfMilli", .int 860),
                ("swizRefreshes", .int 0), ("slot0Warmed", .bool true), ("slot1Warmed", .bool true) ] }
        , { name := "stepBeginCalmTurnB16", guards := []
            updates :=
              [ ("resZm", .bool true), ("pressureLevel", .int 0), ("activeTurns", .int 1),
                ("q6Packed", .bool true), ("q6Published", .bool true), ("certRank", .int 0),
                ("empPMilli", .int 590), ("effConfMilli", .int 860),
                ("swizRefreshes", .int 0), ("slot0Warmed", .bool true), ("slot1Warmed", .bool true) ] }
        , { name := "stepZeroUlpExactWithQ6kGpu", guards := []
            updates :=
              [ ("resZm", .bool true), ("pressureLevel", .int 0), ("activeTurns", .int 1),
                ("q6Packed", .bool true), ("q6Published", .bool true), ("certRank", .int 2),
                ("empPMilli", .int 590), ("effConfMilli", .int 590),
                ("swizRefreshes", .int 0), ("slot0Warmed", .bool true), ("slot1Warmed", .bool true) ] }
        , { name := "stepQuiescentSwizzleRefresh", guards := []
            updates :=
              [ ("resZm", .bool true), ("pressureLevel", .int 0), ("activeTurns", .int 0),
                ("q6Packed", .bool true), ("q6Published", .bool true), ("certRank", .int 0),
                ("empPMilli", .int 590), ("effConfMilli", .int 860),
                ("swizRefreshes", .int 1), ("slot0Warmed", .bool true), ("slot1Warmed", .bool true) ] }
        , { name := "stepPressureDisableArena", guards := []
            updates :=
              [ ("resZm", .bool true), ("pressureLevel", .int 1), ("activeTurns", .int 0),
                ("q6Packed", .bool false), ("q6Published", .bool false), ("certRank", .int 0),
                ("empPMilli", .int 590), ("effConfMilli", .int 860),
                ("swizRefreshes", .int 0), ("slot0Warmed", .bool true), ("slot1Warmed", .bool true) ] }
        , { name := "stepOverRamFailClosed", guards := []
            updates :=
              [ ("resZm", .bool false), ("pressureLevel", .int 0), ("activeTurns", .int 0),
                ("q6Packed", .bool false), ("q6Published", .bool false), ("certRank", .int 0),
                ("empPMilli", .int 590), ("effConfMilli", .int 590),
                ("swizRefreshes", .int 0), ("slot0Warmed", .bool true), ("slot1Warmed", .bool true) ] } ]
    , QntSpec.addVars
        [ { name := "resZm",         ty := .bool, init := .bool true }
        , { name := "pressureLevel", ty := .int,  init := .int 0 }
        , { name := "activeTurns",   ty := .int,  init := .int 0 }
        , { name := "q6Packed",      ty := .bool, init := .bool true }
        , { name := "q6Published",   ty := .bool, init := .bool true }
        , { name := "certRank",      ty := .int,  init := .int 0 }
        , { name := "empPMilli",     ty := .int,  init := .int 590 }
        , { name := "effConfMilli",  ty := .int,  init := .int 860 }
        , { name := "swizRefreshes", ty := .int,  init := .int 0 }
        , { name := "slot0Warmed",   ty := .bool, init := .bool true }
        , { name := "slot1Warmed",   ty := .bool, init := .bool true } ]
    ] (QntSpec.empty "contiguous_q6k_shortlist_and_dual_slot")

theorem q6sl_qnt_frame_covers_all_vars :
    ∀ act ∈ contiguousQ6kShortlistQntSpec.actions, ∀ v ∈ contiguousQ6kShortlistQntSpec.vars,
      v.name ∈ act.updatedVars ∨ v.name ∈ contiguousQ6kShortlistQntSpec.frameVars act :=
  fun act _ v hv => frameVars_cover_all_vars contiguousQ6kShortlistQntSpec act v hv

def contiguousQ6kShortlistQntMutants : List (String × QntSpec) :=
  [ ("mutant_publish_before_pack",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantPublishBeforePack", guards := []
                updates := [("q6Packed", .bool false), ("q6Published", .bool true)] } ] ]
        contiguousQ6kShortlistQntSpec)
  , ("mutant_overram_q6k_arena",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantOverRamQ6kArena", guards := []
                updates := [("resZm", .bool false), ("q6Published", .bool true)] } ] ]
        contiguousQ6kShortlistQntSpec)
  , ("mutant_pressure_q6k_arena",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantPressureQ6kArena", guards := []
                updates := [("pressureLevel", .int 1), ("q6Published", .bool true)] } ] ]
        contiguousQ6kShortlistQntSpec)
  , ("mutant_zero_ulp_width_norm_conf",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantZeroUlpWidthNormConf", guards := []
                updates := [("certRank", .int 2), ("empPMilli", .int 590), ("effConfMilli", .int 860)] } ] ]
        contiguousQ6kShortlistQntSpec)
  , ("mutant_swizzle_refresh_storm",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantSwizzleRefreshStorm", guards := []
                updates := [("swizRefreshes", .int 3)] } ] ]
        contiguousQ6kShortlistQntSpec)
  , ("mutant_single_slot_prewarm_drift",
      QntSpec.stack
        [ QntSpec.addActions
            [ { name := "stepMutantSingleSlotPrewarmDrift", guards := []
                updates := [("slot0Warmed", .bool true), ("slot1Warmed", .bool false)] } ] ]
        contiguousQ6kShortlistQntSpec) ]

#guard contiguousQ6kShortlistQntMutants.length == 6
#guard (contiguousQ6kShortlistQntSpec.emitModule.splitOn "module contiguous_q6k_shortlist_and_dual_slot").length > 1
#guard (contiguousQ6kShortlistQntSpec.emitModule.splitOn "no_publish_before_pack").length > 1
#guard (contiguousQ6kShortlistQntSpec.emitModule.splitOn "no_single_slot_prewarm_drift").length > 1

#print axioms q6sl_five_backend_coverage_clean
#print axioms q6sl_spec_discriminates_all_six_business_mutants
#print axioms q6sl_six_mutants_refuted
#print axioms q6sl_qnt_frame_covers_all_vars

end BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw

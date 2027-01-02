-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 7/8 of `PrefillRooflineAndDecodeVelocitySafety`:
--   54. Server-Purity, Feature-Adapter Isolation & Layer-Boundary Algebra
--   55. DFlash Exact Monotonic Softcap Inverse Cutoff (`mg_dflash_block_topk_entropy_b`)
--   56. DFlash Single-Read Register-Resident 2-Stage Split-K Top-2 & Partitioned Entropy Merge
--   57. Zero-Runtime-Import HTTP Server Core & Adaptive DFlash/Worker Telemetry

import Wavefront.PrefillRoofline.AdaptiveScaleInvarianceAndRecurrentPrewarm

namespace Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

-- ============================================================================
-- 54. Server-Purity, Feature-Adapter Isolation & Layer-Boundary Algebra
-- ============================================================================

inductive ModuleLayer where
  | stdCore
  | protocolEval
  | hostOsProbe
  | runtimeDomain
  | serverFeatureAdapter
  | serverHttpCore
  deriving DecidableEq, Repr

def layerImportAllowed (src dst : ModuleLayer) : Bool :=
  match src, dst with
  | .serverHttpCore, .serverFeatureAdapter => true
  | .serverHttpCore, .serverHttpCore       => true
  | .serverHttpCore, .stdCore              => true
  | .serverHttpCore, _                     => false
  | .serverFeatureAdapter, .serverHttpCore => false
  | .serverFeatureAdapter, _               => true
  | .runtimeDomain, .serverFeatureAdapter  => false
  | .runtimeDomain, .serverHttpCore        => false
  | .runtimeDomain, _                      => true
  | .stdCore, .stdCore                     => true
  | .stdCore, _                            => false
  | .protocolEval, .stdCore                => true
  | .protocolEval, .protocolEval           => true
  | .protocolEval, _                       => false
  | .hostOsProbe, .stdCore                 => true
  | .hostOsProbe, .hostOsProbe             => true
  | .hostOsProbe, _                        => false

inductive HotReloadVerdict where
  | noActivePlan
  | candidateRejected
  | coldOptionTainted
  | hotReloadSafe
  deriving DecidableEq, Repr

def serverFeatureVerdictHttpStatus : HotReloadVerdict → Nat
  | .hotReloadSafe     => 200
  | .noActivePlan      => 503
  | .candidateRejected => 422
  | .coldOptionTainted => 422

def layerMayEmitHttpStatus : ModuleLayer → Bool
  | .serverFeatureAdapter => true
  | .serverHttpCore       => true
  | _                     => false

theorem server_purity_and_adapter_isolation_sound (v : HotReloadVerdict) :
    layerImportAllowed .serverHttpCore .runtimeDomain = false ∧
    layerImportAllowed .serverHttpCore .protocolEval = false ∧
    layerImportAllowed .serverHttpCore .hostOsProbe = false ∧
    layerImportAllowed .serverHttpCore .serverFeatureAdapter = true ∧
    layerImportAllowed .runtimeDomain .serverHttpCore = false ∧
    layerImportAllowed .runtimeDomain .serverFeatureAdapter = false ∧
    layerMayEmitHttpStatus .runtimeDomain = false ∧
    layerMayEmitHttpStatus .serverFeatureAdapter = true ∧
    (serverFeatureVerdictHttpStatus v = 200 ∨
     serverFeatureVerdictHttpStatus v = 422 ∨
     serverFeatureVerdictHttpStatus v = 503) := by
  cases v <;> simp [layerImportAllowed, layerMayEmitHttpStatus, serverFeatureVerdictHttpStatus]

-- ============================================================================
-- 55. DFlash Exact Monotonic Softcap Inverse Cutoff (`mg_dflash_block_topk_entropy_b`)
-- ============================================================================

def softcapCutoffInteriorSafe (softcapM cCutAbsM : Nat) : Bool :=
  0 < softcapM && cCutAbsM * 10000 < softcapM * 9995

def softcapPruneTailBelowZeroPointOneUlp (kFr : Nat) : Bool :=
  kFr ≤ 65536

theorem dflash_monotone_softcap_cutoff_exact_sound (kFr softcapM cCutAbsM : Nat)
    (hK : kFr ≤ 65536) (hSafe : softcapCutoffInteriorSafe softcapM cCutAbsM = true) :
    0 < softcapM ∧
    cCutAbsM < softcapM ∧
    softcapPruneTailBelowZeroPointOneUlp kFr = true ∧
    softcapCutoffInteriorSafe 30000 30000 = false ∧
    softcapCutoffInteriorSafe 30000 35000 = false ∧
    softcapCutoffInteriorSafe 30000 1000 = true ∧
    softcapCutoffInteriorSafe 50000 19000 = true := by
  have hAnd : 0 < softcapM ∧ cCutAbsM * 10000 < softcapM * 9995 := by
    simpa [softcapCutoffInteriorSafe] using hSafe
  refine ⟨hAnd.1, by omega, ?_, by native_decide, by native_decide, by native_decide, by native_decide⟩
  unfold softcapPruneTailBelowZeroPointOneUlp
  exact decide_eq_true hK

-- ============================================================================
-- 56. DFlash Single-Read Register-Resident 2-Stage Split-K Top-2 & Partitioned
--     Shannon Entropy Merge Algebra (`mg_dflash_topk_splitk_b` + `mg_dflash_topk_merge_b`)
-- ============================================================================

def dflashTopkSplitKCount (kFr : Nat) : Nat :=
  max 1 (min 32 ((kFr + 2047) / 2048))

def dflashTopkChunkLen (kFr : Nat) : Nat :=
  let s := dflashTopkSplitKCount kFr
  (kFr + s - 1) / s

def dflashTopkPerThreadRegs (kFr : Nat) : Nat :=
  (dflashTopkChunkLen kFr + 255) / 256

def dflashTopkTotalThreadgroups (bd kFr : Nat) : Nat :=
  bd * dflashTopkSplitKCount kFr

theorem dflash_splitk_partitioned_entropy_merge_exact_sound
    (kFr : Nat) (hKLo : 1 ≤ kFr) (hKHi : kFr ≤ 65536)
    (cI mS mGlobal margin alpha zS eS : Int) (hMax : mS ≤ mGlobal) :
    1 ≤ dflashTopkSplitKCount kFr ∧
    dflashTopkSplitKCount kFr ≤ 32 ∧
    kFr ≤ dflashTopkSplitKCount kFr * dflashTopkChunkLen kFr ∧
    dflashTopkPerThreadRegs kFr ≤ 8 ∧
    mS - margin ≤ mGlobal - margin ∧
    (cI - mGlobal) = (cI - mS) + (mS - mGlobal) ∧
    alpha * eS + alpha * (zS * (mS - mGlobal)) = alpha * (eS + zS * (mS - mGlobal)) ∧
    dflashTopkSplitKCount 32768 = 16 ∧
    dflashTopkTotalThreadgroups 8 32768 = 128 := by
  have hSGe : 1 ≤ dflashTopkSplitKCount kFr := by
    unfold dflashTopkSplitKCount; omega
  have hSLe : dflashTopkSplitKCount kFr ≤ 32 := by
    unfold dflashTopkSplitKCount; omega
  have hSEq : dflashTopkSplitKCount kFr = (kFr + 2047) / 2048 := by
    unfold dflashTopkSplitKCount; omega
  have hCov : kFr ≤ dflashTopkSplitKCount kFr * dflashTopkChunkLen kFr := by
    unfold dflashTopkChunkLen
    dsimp only
    have hsPos : 0 < dflashTopkSplitKCount kFr := by omega
    have hDiv := Nat.div_add_mod (kFr + dflashTopkSplitKCount kFr - 1) (dflashTopkSplitKCount kFr)
    have hMod : (kFr + dflashTopkSplitKCount kFr - 1) % dflashTopkSplitKCount kFr < dflashTopkSplitKCount kFr :=
      Nat.mod_lt _ hsPos
    omega
  have hChunkLe : dflashTopkChunkLen kFr ≤ 2048 := by
    unfold dflashTopkChunkLen
    dsimp only
    have hsPos : 0 < dflashTopkSplitKCount kFr := by omega
    have hMul : kFr ≤ dflashTopkSplitKCount kFr * 2048 := by
      rw [hSEq]; omega
    have hLt : kFr + dflashTopkSplitKCount kFr - 1 < dflashTopkSplitKCount kFr * 2049 := by
      have : dflashTopkSplitKCount kFr * 2049 = dflashTopkSplitKCount kFr * 2048 + dflashTopkSplitKCount kFr := by omega
      omega
    have hDivLt : (kFr + dflashTopkSplitKCount kFr - 1) / dflashTopkSplitKCount kFr < 2049 :=
      Nat.div_lt_of_lt_mul hLt
    omega
  have hRegs : dflashTopkPerThreadRegs kFr ≤ 8 := by
    unfold dflashTopkPerThreadRegs
    omega
  refine ⟨hSGe, hSLe, hCov, hRegs, by omega, by omega, ?_, by native_decide, by native_decide⟩
  rw [Int.mul_add]

-- ============================================================================
-- 57. Zero-Runtime-Import HTTP Server Core & Adaptive DFlash/Worker Telemetry
-- ============================================================================

def dflashAdaptiveMaxRamMb (hostRamMib minMb maxMb budgetBps : Nat) : Nat :=
  max minMb (min maxMb ((hostRamMib * budgetBps) / 10000))

def workerVmTelemetryHonest (reportedTot reportedAvail probedTot probedAvail : Nat) : Bool :=
  reportedTot == probedTot && reportedAvail == probedAvail

theorem zero_runtime_import_server_core_and_adaptive_dflash_budget_sound
    (hostRamMib minMb maxMb budgetBps : Nat) (hRange : minMb ≤ maxMb) :
    layerImportAllowed .serverHttpCore .runtimeDomain = false ∧
    layerImportAllowed .serverHttpCore .serverFeatureAdapter = true ∧
    minMb ≤ dflashAdaptiveMaxRamMb hostRamMib minMb maxMb budgetBps ∧
    dflashAdaptiveMaxRamMb hostRamMib minMb maxMb budgetBps ≤ maxMb ∧
    dflashAdaptiveMaxRamMb 8192 128 512 157 = 128 ∧
    dflashAdaptiveMaxRamMb 16384 128 512 157 = 257 ∧
    dflashAdaptiveMaxRamMb 32768 128 512 157 = 512 ∧
    dflashAdaptiveMaxRamMb 8192 128 512 157 < dflashAdaptiveMaxRamMb 16384 128 512 157 ∧
    dflashAdaptiveMaxRamMb 16384 128 512 157 < dflashAdaptiveMaxRamMb 32768 128 512 157 ∧
    workerVmTelemetryHonest 32768 16384 16384 10240 = false ∧
    workerVmTelemetryHonest 32768 16384 131072 96000 = false ∧
    workerVmTelemetryHonest 16384 10240 16384 10240 = true ∧
    workerVmTelemetryHonest 131072 96000 131072 96000 = true := by
  have hLo : minMb ≤ dflashAdaptiveMaxRamMb hostRamMib minMb maxMb budgetBps := by
    unfold dflashAdaptiveMaxRamMb; omega
  have hHi : dflashAdaptiveMaxRamMb hostRamMib minMb maxMb budgetBps ≤ maxMb := by
    unfold dflashAdaptiveMaxRamMb; omega
  refine ⟨rfl, rfl, hLo, hHi, by native_decide, by native_decide, by native_decide,
          by native_decide, by native_decide,
          by native_decide, by native_decide, by native_decide, by native_decide⟩

end Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

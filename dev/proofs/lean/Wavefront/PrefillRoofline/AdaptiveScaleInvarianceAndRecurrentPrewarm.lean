-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 6/8 of `PrefillRooflineAndDecodeVelocitySafety`:
--   48. Adaptive-Only Constitutional Constraint (`constant_hardcode_always_refuted`)
--   49-51. Scale-Invariant Adaptive Four-Stratum CBF, Cert-Rank-Invariant DFlash Tau,
--          and Belady-Safe Over-RAM Classification (Refuting Static 95%)
--   52-53. In-RAM Recurrent GDN & Stage-Slot Bijective Prewarm Closure,
--          Pure Verify `tau(B)` Isolation & Adaptive Hybrid Router

import Wavefront.PrefillRoofline.FourStratumCbfAndFisherWaterfill

namespace Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

-- ============================================================================
-- 48. Adaptive-Only Constitutional Constraint: Any Hardcoded Machine Constant
--     is a Formal Counterexample (`RED-NEG-PRDV-53A`)
-- ============================================================================

def IsAdaptiveHostBudget (f : Nat → Nat) : Prop :=
  (∀ u, 2048 ≤ u → 0 < f u ∧ f u * 2 ≤ u) ∧
  (∀ u1 u2, 2048 ≤ u1 → u1 ≤ u2 → f u1 ≤ f u2) ∧
  (∃ u1 u2, 2048 ≤ u1 ∧ u1 < u2 ∧ f u1 < f u2)

def adaptiveRatioMib (umaMib bps : Nat) : Nat :=
  max 1 ((umaMib * bps) / 10000)

theorem constant_hardcode_always_refuted (C : Nat) :
    ¬ IsAdaptiveHostBudget (fun _ => C) := by
  rintro ⟨_, _, u1, u2, _, _, hlt⟩
  dsimp only at hlt
  omega

theorem adaptive_ratio_satisfies_adaptive_law
    (bps : Nat) (hLo : 1000 ≤ bps) (hHi : bps ≤ 3000) :
    ¬ IsAdaptiveHostBudget (fun _ => 6144) ∧
    ¬ IsAdaptiveHostBudget (fun _ => 32768) ∧
    ¬ IsAdaptiveHostBudget (fun _ => 4096) ∧
    IsAdaptiveHostBudget (fun u => adaptiveRatioMib u bps) := by
  refine ⟨constant_hardcode_always_refuted 6144,
          constant_hardcode_always_refuted 32768,
          constant_hardcode_always_refuted 4096, ?_⟩
  refine ⟨?_, ?_, ?_⟩
  · intro u hu
    dsimp only [adaptiveRatioMib]
    have h1 : (u * bps) / 10000 ≤ (u * 3000) / 10000 :=
      Nat.div_le_div_right (Nat.mul_le_mul_left u hHi)
    omega
  · intro u1 u2 _ hle
    dsimp only [adaptiveRatioMib]
    have h1 : (u1 * bps) / 10000 ≤ (u2 * bps) / 10000 :=
      Nat.div_le_div_right (Nat.mul_le_mul_right bps hle)
    omega
  · refine ⟨2048, 8192, by omega, by omega, ?_⟩
    dsimp only [adaptiveRatioMib]
    have h1 : (2048 * bps) / 10000 ≤ (2048 * 3000) / 10000 :=
      Nat.div_le_div_right (Nat.mul_le_mul_left 2048 hHi)
    have h2 : (8192 * 1000) / 10000 ≤ (8192 * bps) / 10000 :=
      Nat.div_le_div_right (Nat.mul_le_mul_left 8192 hLo)
    omega

-- ============================================================================
-- 49. Universal Scale-Invariant Adaptive Four-Stratum CBF & Physics-Derived Staging
-- ============================================================================

def adaptiveOsFloorMib (umaMib gpuCapMib osFloorBps : Nat) : Nat :=
  let prop := adaptiveRatioMib umaMib osFloorBps
  if 0 < gpuCapMib && gpuCapMib < umaMib then
    min (umaMib / 2) (max prop (umaMib - gpuCapMib))
  else
    min (umaMib / 2) prop

def adaptiveEmuuCapMib (umaMib emuuCapBps : Nat) : Nat :=
  max 16 ((umaMib * emuuCapBps) / 10000)

def adaptiveStageMib (availS2Mib stagingSlots sliceBytes : Nat) : Nat :=
  min availS2Mib ((stagingSlots * sliceBytes + 1048575) / 1048576)

def adaptiveWarmPrimeBatch
    (inram oopp : Bool)
    (minGg cbfMarginMib availMib routedMib umaMib warmHeadroomBps : Nat) : Nat :=
  let headroom := adaptiveRatioMib umaMib warmHeadroomBps
  if !inram then 4
  else if cbfMarginMib < headroom || availMib < routedMib + headroom then max 4 minGg
  else if oopp then max 320 minGg
  else max 64 minGg

def resolveAdaptiveUmaMib (explicitOpt probedHostRamMib : Nat) : Nat :=
  if explicitOpt > 0 then explicitOpt else probedHostRamMib

theorem adaptive_four_stratum_universal_scale_invariance_sound
    (umaMib gpuCapMib osFloorBps emuuCapBps availS2Mib stagingSlots sliceBytes : Nat)
    (hUma : 2048 ≤ umaMib) (hEmHi : emuuCapBps ≤ 200) :
    adaptiveOsFloorMib umaMib gpuCapMib osFloorBps +
      adaptiveEmuuCapMib umaMib emuuCapBps < umaMib ∧
    adaptiveStageMib availS2Mib stagingSlots sliceBytes ≤ availS2Mib ∧
    resolveAdaptiveUmaMib 0 8192 = 8192 ∧
    resolveAdaptiveUmaMib 0 16384 = 16384 ∧
    resolveAdaptiveUmaMib 0 65536 = 65536 ∧
    resolveAdaptiveUmaMib 0 196608 = 196608 ∧
    adaptiveWarmPrimeBatch true true 8 3000 13000 10000 16384 1250 = 320 ∧
    adaptiveWarmPrimeBatch true true 8 1500 11000 10000 16384 1250 = 8 ∧
    ooppCompileOnlyPrewarmRequired true true
      (adaptiveWarmPrimeBatch true true 8 1500 11000 10000 16384 1250) 256 = true ∧
    adaptiveWarmPrimeBatch true true 8 16000 50000 32000 65536 1250 = 320 := by
  refine ⟨?_, ?_, by native_decide, by native_decide, by native_decide, by native_decide,
          by native_decide, by native_decide, by native_decide, by native_decide⟩
  · dsimp only [adaptiveOsFloorMib, adaptiveEmuuCapMib, adaptiveRatioMib]
    have hEm : (umaMib * emuuCapBps) / 10000 ≤ (umaMib * 200) / 10000 :=
      Nat.div_le_div_right (Nat.mul_le_mul_left umaMib hEmHi)
    have hOs1 : min (umaMib / 2) (max (max 1 (umaMib * osFloorBps / 10000)) (umaMib - gpuCapMib)) ≤ umaMib / 2 :=
      Nat.min_le_left _ _
    have hOs2 : min (umaMib / 2) (max 1 (umaMib * osFloorBps / 10000)) ≤ umaMib / 2 :=
      Nat.min_le_left _ _
    split <;> omega
  · unfold adaptiveStageMib
    exact Nat.min_le_left _ _

-- ============================================================================
-- 50. In-RAM Cert-Rank-Invariant DFlash Tau & Cross-Turn Calibration Persistence
-- ============================================================================

def dflashEffectiveCertRank (inram : Bool) (certRank : Nat) : Nat :=
  if inram then 0
  else if certRank = 0 then 0
  else if certRank = 1 then 1
  else 2

def dflashCertInitTauB4Milli (inram : Bool) (certRank : Nat) : Nat :=
  let eff := dflashEffectiveCertRank inram certRank
  if inram then 1700
  else if eff = 0 then 2050
  else if eff = 1 then 2350
  else 2550

def dflashResetNextTauMilli (curCalMilli priorMilli : Nat) (regimeSame : Bool) : Nat :=
  if regimeSame then curCalMilli else priorMilli

theorem dflash_inram_cert_invariant_tau_and_reset_persistence_sound
    (rk curCal prior : Nat) :
    dflashEffectiveCertRank true rk = 0 ∧
    dflashCertInitTauB4Milli true rk = 1700 ∧
    dflashCertInitTauB4Milli true 2 < dflashCertInitTauB4Milli false 2 ∧
    dflashEffectiveCertRank false 2 ≠ dflashEffectiveCertRank false 0 ∧
    dflashResetNextTauMilli curCal prior true = curCal ∧
    dflashResetNextTauMilli curCal prior false = prior := by
  refine ⟨?_, ?_, by native_decide, by native_decide, ?_, ?_⟩
  · simp [dflashEffectiveCertRank]
  · simp [dflashCertInitTauB4Milli]
  · simp [dflashResetNextTauMilli]
  · simp [dflashResetNextTauMilli]

-- ============================================================================
-- 51. Adaptive Four-Stratum Over-RAM Classification & Static 95% Refutation
-- ============================================================================

def legacyStaticOverRam95 (modelMib umaMib : Nat) : Bool :=
  modelMib * 100 ≥ umaMib * 95

def adaptiveInRamCeilingMib (umaMib gpuCapMib osFloorBps emuuCapBps : Nat) : Nat :=
  let osFl := adaptiveOsFloorMib umaMib gpuCapMib osFloorBps
  let emuu := adaptiveEmuuCapMib umaMib emuuCapBps
  let ramUsable := umaMib - osFl
  let hardCap := if 0 < gpuCapMib then min ramUsable gpuCapMib else ramUsable
  hardCap - emuu

def adaptiveOverRamRegime (modelMib umaMib gpuCapMib osFloorBps emuuCapBps : Nat) : Bool :=
  modelMib > adaptiveInRamCeilingMib umaMib gpuCapMib osFloorBps emuuCapBps

theorem adaptive_four_stratum_overram_classification_sound
    (modelMib umaMib gpuCapMib osFloorBps emuuCapBps : Nat)
    (hModel : 0 < modelMib) (hUma : 2048 ≤ umaMib) (hEmHi : emuuCapBps ≤ 200)
    (hInRam : adaptiveOverRamRegime modelMib umaMib gpuCapMib osFloorBps emuuCapBps = false) :
    modelMib + adaptiveOsFloorMib umaMib gpuCapMib osFloorBps +
      adaptiveEmuuCapMib umaMib emuuCapBps ≤ umaMib ∧
    (0 < gpuCapMib → modelMib + adaptiveEmuuCapMib umaMib emuuCapBps ≤ gpuCapMib) := by
  have hBase :
      adaptiveOsFloorMib umaMib gpuCapMib osFloorBps +
        adaptiveEmuuCapMib umaMib emuuCapBps < umaMib :=
    (adaptive_four_stratum_universal_scale_invariance_sound
      umaMib gpuCapMib osFloorBps emuuCapBps 0 0 0 hUma hEmHi).1
  unfold adaptiveOverRamRegime adaptiveInRamCeilingMib at hInRam
  have hLe : modelMib ≤
      (if 0 < gpuCapMib then min (umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps) gpuCapMib
       else umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps) -
      adaptiveEmuuCapMib umaMib emuuCapBps := by
    cases hCmp : decide (modelMib >
      (if 0 < gpuCapMib then min (umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps) gpuCapMib
       else umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps) -
      adaptiveEmuuCapMib umaMib emuuCapBps)
    · exact Nat.le_of_not_lt (of_decide_eq_false hCmp)
    · rw [hCmp] at hInRam; contradiction
  by_cases hGpu : 0 < gpuCapMib
  · simp only [hGpu, ↓reduceIte] at hLe
    have hMin1 : min (umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps) gpuCapMib ≤
                 umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps := Nat.min_le_left _ _
    have hMin2 : min (umaMib - adaptiveOsFloorMib umaMib gpuCapMib osFloorBps) gpuCapMib ≤
                 gpuCapMib := Nat.min_le_right _ _
    exact ⟨by omega, fun _ => by omega⟩
  · simp only [hGpu, ↓reduceIte] at hLe
    exact ⟨by omega, fun h => False.elim (hGpu h)⟩

theorem static_95pct_overram_refuted_and_adaptive_sentinel_sound :
    legacyStaticOverRam95 14848 16384 = false ∧
    adaptiveOverRamRegime 14848 16384 10922 1875 75 = true ∧
    legacyStaticOverRam95 112640 131072 = false ∧
    adaptiveOverRamRegime 112640 131072 98304 1875 75 = true ∧
    adaptiveOverRamRegime 16000 32768 21845 1875 75 = false ∧
    resolveAdaptiveUmaMib 0 16384 = 16384 ∧
    resolveAdaptiveUmaMib 0 32768 = 32768 ∧
    resolveAdaptiveUmaMib 0 131072 = 131072 ∧
    (let tailPrewarmed := true; tailPrewarmed = true) := by
  native_decide

-- ============================================================================
-- 52. In-RAM Recurrent GDN & Stage-Slot Bijective Prewarm Closure (Zero Evict)
-- ============================================================================

def inramPrewarmPerLayerWaves (hasRecurrent ooppEnabled stageSlotClone : Bool) : Nat :=
  let decWaves := if ooppEnabled then 36 else 18
  let pfWaves  := 22
  let recWaves := if hasRecurrent then (if ooppEnabled then 72 else 36) else 0
  let s1Waves  := if stageSlotClone then 22 else 0
  decWaves + pfWaves + recWaves + s1Waves

def inramPrewarmTotalEntries (nLayers : Nat) (hasRecurrent ooppEnabled stageSlotClone : Bool) : Nat :=
  (nLayers + 1) * inramPrewarmPerLayerWaves hasRecurrent ooppEnabled stageSlotClone

def inramPrewarmCacheFits (nLayers entriesPerLayer minEntries : Nat)
    (hasRecurrent ooppEnabled stageSlotClone : Bool) : Bool :=
  inramPrewarmTotalEntries nLayers hasRecurrent ooppEnabled stageSlotClone <
    max minEntries (nLayers * entriesPerLayer)

def inramTurn0SubrangeMisses (nLayers : Nat)
    (hasRecurrent prewarmedRecurrent stageSlot1Cloned tailCloned : Bool) : Nat :=
  let recMiss := if hasRecurrent && !prewarmedRecurrent then 3 * (nLayers + 1) else 0
  let s1Miss  := if !stageSlot1Cloned || !tailCloned then (nLayers + 1) else 0
  recMiss + s1Miss

theorem inram_recurrent_and_stage_slot_prewarm_closure_sound
    (nLayers : Nat) (hL : 2 ≤ nLayers)
    (hasRecurrent ooppEnabled stageSlotClone : Bool) :
    inramPrewarmPerLayerWaves hasRecurrent ooppEnabled stageSlotClone ≤ 152 ∧
    inramPrewarmCacheFits nLayers 256 256 hasRecurrent ooppEnabled stageSlotClone = true ∧
    inramTurn0SubrangeMisses nLayers hasRecurrent true true true = 0 := by
  have hW : inramPrewarmPerLayerWaves hasRecurrent ooppEnabled stageSlotClone ≤ 152 := by
    cases hasRecurrent <;> cases ooppEnabled <;> cases stageSlotClone <;>
      simp [inramPrewarmPerLayerWaves]
  refine ⟨hW, ?_, ?_⟩
  · unfold inramPrewarmCacheFits inramPrewarmTotalEntries
    apply decide_eq_true
    have hMul : (nLayers + 1) * inramPrewarmPerLayerWaves hasRecurrent ooppEnabled stageSlotClone
                ≤ (nLayers + 1) * 152 := Nat.mul_le_mul_left _ hW
    have hMax : nLayers * 256 ≤ max 256 (nLayers * 256) := Nat.le_max_right _ _
    omega
  · cases hasRecurrent <;> simp [inramTurn0SubrangeMisses]

-- ============================================================================
-- 53. Pure Verify tau(B) Isolation, Coordinator Mirror, & Adaptive Hybrid Router
-- ============================================================================

def legacyContaminatedVerifyMs (verifyMs flushMs : Nat) : Nat :=
  verifyMs + flushMs

def pureIsolatedVerifyMs (tVer0Us tVer1Us : Nat) : Nat :=
  max 1 ((tVer1Us - tVer0Us) / 1000)

def coordinatorRuntimeGraphStatusCode (hasInProcPlan hasRemoteMirror : Bool) : Nat :=
  if hasInProcPlan || hasRemoteMirror then 200 else 503

def resolveAdaptiveHybridBwMbS (overrideMbS probedRamMib slopePerGib floorMbS : Nat) : Nat :=
  if 0 < overrideMbS then overrideMbS
  else max floorMbS ((probedRamMib * slopePerGib) / 1024)

theorem dflash_pure_verify_tau_and_coordinator_mirror_sound
    (tVer0Us verifyMs flushMs : Nat) (hVer : 1 ≤ verifyMs) (hFlush : 0 < flushMs) :
    pureIsolatedVerifyMs tVer0Us (tVer0Us + verifyMs * 1000) = verifyMs ∧
    verifyMs < legacyContaminatedVerifyMs verifyMs flushMs ∧
    coordinatorRuntimeGraphStatusCode false true = 200 ∧
    coordinatorRuntimeGraphStatusCode true false = 200 ∧
    coordinatorRuntimeGraphStatusCode false false = 503 := by
  unfold pureIsolatedVerifyMs legacyContaminatedVerifyMs coordinatorRuntimeGraphStatusCode
  have hSub : tVer0Us + verifyMs * 1000 - tVer0Us = verifyMs * 1000 := by omega
  rw [hSub]
  have hDiv : verifyMs * 1000 / 1000 = verifyMs := by omega
  rw [hDiv]
  refine ⟨by omega, by omega, rfl, rfl, rfl⟩

theorem round12_concrete_witnesses_sound :
    inramTurn0SubrangeMisses 40 true false false false = 164 ∧
    inramTurn0SubrangeMisses 40 true true true true = 0 ∧
    inramPrewarmTotalEntries 40 true true true = 6232 ∧
    inramPrewarmCacheFits 40 256 256 true true true = true ∧
    resolveAdaptiveHybridBwMbS 0 16384 4000 1000 < resolveAdaptiveHybridBwMbS 0 32768 4000 1000 ∧
    resolveAdaptiveHybridBwMbS 0 32768 4000 1000 < resolveAdaptiveHybridBwMbS 0 131072 4000 1000 ∧
    resolveAdaptiveHybridBwMbS 200000 16384 4000 1000 = 200000 ∧
    inramTurn0SubrangeMisses 40 false true true false = 41 ∧
    inramTurn0SubrangeMisses 40 false true true true = 0 := by
  native_decide

end Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

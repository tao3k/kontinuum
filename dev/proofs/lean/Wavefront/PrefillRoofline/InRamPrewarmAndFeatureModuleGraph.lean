-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 3/8 of `PrefillRooflineAndDecodeVelocitySafety`:
--   24-29. In-RAM Prewarm Closure, UTF-8 BPE Ceiling Skip, Unverified-Block `emp-p-ewma` Isolation,
--          Fine-Grained Pareto Tree Width Admission, In-RAM MTP ROI & Recurrent GDN Key Partition
--   30-33. NixOS-Style Declarative Feature Module Graph & Priority Lattice, 4K/8K OOPP Prewarm Closure,
--          Shared-Mmap Native `blk.40` MTP Admission, and Decoupled Per-Tensor `bit-62` MMap MTP

import Wavefront.PrefillRoofline.DflashDiffusionSplitKAndVerifyTiles

namespace Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

-- ============================================================================
-- 24. Round-5: Complete In-RAM Prewarm & Split-K DFlash Residency Closure
-- ============================================================================

def inramPrewarmBatchCap (inramStrided : Bool) (prefillCap legacyCap : Nat) : Nat :=
  if inramStrided then max legacyCap (min 1024 prefillCap) else legacyCap

def inramWarmPrimeBatch (inramStrided : Bool) (minGgBatch : Nat) : Nat :=
  if inramStrided then max 64 minGgBatch else 4

def dflashWarmSplitkCtx (realMtap : Bool) (maxCtx blockSize : Nat) : Nat :=
  if realMtap && maxCtx ≥ 128 + blockSize then 128 else 0

theorem inram_prewarm_closure_sound (prefillCap legacyCap minGgBatch maxCtx blockSize : Nat) :
    (prefillCap ≥ 512 → inramPrewarmBatchCap true prefillCap legacyCap ≥ 512) ∧
    (inramWarmPrimeBatch true minGgBatch ≥ 64) ∧
    (inramWarmPrimeBatch true minGgBatch ≥ minGgBatch) ∧
    (maxCtx ≥ 128 + blockSize → dflashWarmSplitkCtx true maxCtx blockSize = 128) ∧
    (maxCtx < 128 + blockSize → dflashWarmSplitkCtx true maxCtx blockSize = 0) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · intro h; simp only [inramPrewarmBatchCap, ite_true]; omega
  · simp only [inramWarmPrimeBatch, ite_true]; omega
  · simp only [inramWarmPrimeBatch, ite_true]; omega
  · intro h; simp [dflashWarmSplitkCtx, h]
  · intro h
    have hnot : ¬ (maxCtx ≥ 128 + blockSize) := by omega
    simp [dflashWarmSplitkCtx, hnot]

-- ============================================================================
-- 25. Round-5: Conservative UTF-8 BPE Ceiling Skip & Bounded ICS Grounding
-- ============================================================================

def icsUtf8SkipExactEncodeAdmissible (utf8Bytes templateOverhead encodedCap : Nat) : Bool :=
  utf8Bytes + templateOverhead ≤ encodedCap

/-- For any byte-complete BPE tokenizer (`bpeTokens ≤ utf8Bytes + templateOverhead`),
    skipping redundant full-prompt re-encoding is 100% safe whenever the UTF-8 byte
    upper bound already fits inside `encodedCap`. -/
theorem ics_utf8_cap_skip_sound (bpeTokens utf8Bytes templateOverhead encodedCap : Nat)
    (hBpe : bpeTokens ≤ utf8Bytes + templateOverhead)
    (hSkip : icsUtf8SkipExactEncodeAdmissible utf8Bytes templateOverhead encodedCap = true) :
    bpeTokens ≤ encodedCap := by
  simp only [icsUtf8SkipExactEncodeAdmissible, decide_eq_true_eq] at hSkip
  omega

def icsSalientArchiveBounded (nSnippets totalChars maxSnippets maxChars : Nat) : Bool :=
  nSnippets ≤ maxSnippets && totalChars ≤ maxChars

-- ============================================================================
-- 26. Round-5: Unverified-Block `emp-p-ewma` Isolation & Linear Calibration
-- ============================================================================

/-- Empirical acceptance EWMA MUST update ONLY on verified target waves; an unverified
    entropy-blocked wave MUST leave `empPMilli` untouched (killing the death spiral). -/
def dflashNextEmpPMilli (empPMilli : Nat) (verified : Bool) (obsMilli : Nat) : Nat :=
  if !verified then empPMilli
  else
    let cl := max 250 (min 950 obsMilli)
    (7 * empPMilli + 3 * cl) / 10

/-- Linear net-gain calibration: scales marginal speculative gain `(rawEl - 1)` ONCE
    instead of compounding `calScale^r` exponentially across tree depth `r`. -/
def dflashLinearCalElQ16 (rawElQ16 calScaleMilli : Nat) : Nat :=
  let cs := max 500 (min 1000 calScaleMilli)
  if rawElQ16 ≤ 65536 then 65536
  else 65536 + ((rawElQ16 - 65536) * cs) / 1000

theorem dflash_unverified_block_no_emp_poisoning (empPMilli obsMilli : Nat) :
    dflashNextEmpPMilli empPMilli false obsMilli = empPMilli ∧
    dflashLinearCalElQ16 65536 500 = 65536 ∧
    (∀ a b cs, a ≤ b → dflashLinearCalElQ16 a cs ≤ dflashLinearCalElQ16 b cs) := by
  refine ⟨rfl, by native_decide, ?_⟩
  intro a b cs hab
  simp only [dflashLinearCalElQ16]
  by_cases ha : a ≤ 65536 <;> by_cases hb : b ≤ 65536
  · simp [ha, hb]
  · simp [ha, hb]
  · omega
  · simp only [ha, hb, ite_false]
    have hsub : a - 65536 ≤ b - 65536 := by omega
    have hmul : (a - 65536) * max 500 (min 1000 cs) ≤ (b - 65536) * max 500 (min 1000 cs) :=
      Nat.mul_le_mul_right _ hsub
    have hdiv : ((a - 65536) * max 500 (min 1000 cs)) / 1000 ≤
                ((b - 65536) * max 500 (min 1000 cs)) / 1000 :=
      Nat.div_le_div_right hmul
    omega

-- ============================================================================
-- 27. Round-5: Fine-Grained `B ∈ {2, 3, 4, 6, 8}` Pareto Tree Width Admission
-- ============================================================================

def dflashWidthAdmissibleMilli (elMilli tauMilli obsMilli epsMilli : Nat) : Bool :=
  elMilli * 1000 > (tauMilli + obsMilli) * (1000 + epsMilli)

theorem dflash_narrow_b2_b3_admits_high_p1 :
    dflashWidthAdmissibleMilli 1960 1570 180 30 = true ∧
    dflashWidthAdmissibleMilli 1960 2050 180 30 = false ∧
    dflashWidthAdmissibleMilli 2350 1740 180 30 = true := by
  native_decide

-- ============================================================================
-- 28. Round-5: In-RAM Zero-Cold-Miss MTP ROI & UMA Envelope Admissibility
-- ============================================================================

def inramMtpRoiAdmissible (inramStrided : Bool) (poolCap nExperts minPct : Nat) : Bool :=
  inramStrided || nExperts == 0 || poolCap * 100 ≥ nExperts * minPct

def mtpUmaHeadroomAdmissible (computeMib mtpMib totalRamMib maxRamPct : Nat) : Bool :=
  totalRamMib > 0 && (computeMib + mtpMib) * 100 ≤ totalRamMib * maxRamPct

theorem inram_mtp_roi_sound (poolCap nExperts minPct : Nat) :
    inramMtpRoiAdmissible true poolCap nExperts minPct = true ∧
    inramMtpRoiAdmissible false 64 256 50 = false ∧
    inramMtpRoiAdmissible false 128 256 50 = true := by
  refine ⟨by simp [inramMtpRoiAdmissible], by native_decide, by native_decide⟩

/-- `[RED-NEG-PRDV-25A..29A]`: Concrete Round-5 adversarial counterexamples refuted. -/
theorem red_neg_prdv_round5_refuted :
    inramPrewarmBatchCap true 1024 64 = 1024 ∧
    inramPrewarmBatchCap false 1024 64 = 64 ∧
    inramWarmPrimeBatch true 8 = 64 ∧
    dflashWarmSplitkCtx true 1024 8 = 128 ∧
    dflashWarmSplitkCtx true 64 8 = 0 ∧
    icsUtf8SkipExactEncodeAdmissible 4000 128 7900 = true ∧
    icsUtf8SkipExactEncodeAdmissible 8000 128 7900 = false ∧
    dflashNextEmpPMilli 720 false 250 = 720 ∧
    dflashLinearCalElQ16 128450 860 ≥ 119000 ∧
    dflashWidthAdmissibleMilli 1960 1570 180 30 = true ∧
    dflashWidthAdmissibleMilli 1960 2050 180 30 = false ∧
    inramMtpRoiAdmissible true 64 256 50 = true ∧
    mtpUmaHeadroomAdmissible 19500 500 32768 72 = true ∧
    mtpUmaHeadroomAdmissible 23000 1500 32768 72 = false := by
  native_decide

-- ============================================================================
-- 29. Round-5: Recurrent GDN `ind-cache` Key Partition & `save_recur_in` Propagation
-- ============================================================================

def inramRecurrentSaveFlag (saveRecurIn : Bool) (opEnd nops : Nat) : Nat :=
  if saveRecurIn && opEnd == nops then 1 else 0

def inramRecurrentCacheKeyDistinct (saveR1 gdnRo1 : Nat) (lin1 : Bool)
    (saveR2 gdnRo2 : Nat) (lin2 : Bool) : Bool :=
  (saveR1 != saveR2) || (gdnRo1 != gdnRo2) || (lin1 != lin2)

theorem inram_indcache_recurrent_key_and_save_flag_sound (nops : Nat) :
    inramRecurrentSaveFlag true nops nops = 1 ∧
    inramRecurrentSaveFlag false nops nops = 0 ∧
    inramRecurrentCacheKeyDistinct 1 1 false 1 0 false = true ∧
    inramRecurrentCacheKeyDistinct 1 0 false 0 0 false = true ∧
    inramRecurrentCacheKeyDistinct 0 0 true 0 0 false = true := by
  refine ⟨by simp [inramRecurrentSaveFlag], by simp [inramRecurrentSaveFlag],
          by native_decide, by native_decide, by native_decide⟩

-- ============================================================================
-- 30. Round-6: NixOS-Style Declarative Feature Module Composition & Priority Lattice
-- ============================================================================

/-- NixOS option priority lattice: `default (0) < derived (1) < explicit (2) < force (3)`. -/
def mergeOptionPrioVal (p1 v1 p2 v2 : Nat) : Option (Nat × Nat) :=
  if p1 > p2 then some (p1, v1)
  else if p2 > p1 then some (p2, v2)
  else if v1 == v2 then some (p1, v1)
  else none

/-- Declarative feature module graph soundness:
    every enabled module's required dependencies are enabled, no two conflicting
    modules are simultaneously enabled, and In-RAM strided forbids legacy Over-RAM slab reconcile. -/
def featureModuleGraphAdmissible
    (inram oopp prewarm ics jacobi mtp dflash legacySlab : Bool)
    (warmPrimeB prefillCap moeTmpCap availMib mtpMinMib : Nat)
    (prewarmCompacted : Bool) : Bool :=
  (!mtp || jacobi) &&
  (!dflash || jacobi) &&
  !(mtp && dflash) &&
  !(inram && legacySlab) &&
  (!(inram && oopp && prewarm) || (warmPrimeB > 256 && prewarmCompacted)) &&
  (moeTmpCap ≤ 1024) &&
  (prefillCap ≤ 2048) &&
  (!ics || prefillCap ≥ 64) &&
  (!mtp || (availMib ≥ mtpMinMib && mtpMinMib ≥ 4096))

theorem nixos_feature_module_priority_lattice_sound (p1 v1 p2 v2 : Nat) :
    (p2 > p1 → mergeOptionPrioVal p1 v1 p2 v2 = some (p2, v2)) ∧
    (p1 = p2 → v1 = v2 → mergeOptionPrioVal p1 v1 p2 v2 = some (p1, v1)) ∧
    (p1 = p2 → v1 ≠ v2 → mergeOptionPrioVal p1 v1 p2 v2 = none) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hgt
    have hnot : ¬ (p1 > p2) := by omega
    simp [mergeOptionPrioVal, hnot, hgt]
  · intro hp hv
    subst hp; subst hv
    simp [mergeOptionPrioVal]
  · intro hp hne
    subst hp
    have hbeq : (v1 == v2) = false := beq_false_of_ne hne
    simp [mergeOptionPrioVal, hbeq]

-- ============================================================================
-- 31. Round-6: 4K/8K Prewarm & `ooppCompacted` Inversion Closure
-- ============================================================================

def derivedWarmPrimeBatch (inramStrided ooppEnabled : Bool) (minGgBatch : Nat) : Nat :=
  if inramStrided && ooppEnabled then max 320 minGgBatch
  else if inramStrided then max 64 minGgBatch
  else 4

def derivedPrewarmOoppCompacted (inramStrided ooppEnabled : Bool) : Bool :=
  inramStrided && ooppEnabled

def derivedInramPrefillChunkCap (inramStrided ooppEnabled : Bool) (pressureLevel defaultCap : Nat) : Nat :=
  if inramStrided then
    if pressureLevel ≤ 1 then
      if ooppEnabled then 2048 else 1024
    else 64
  else
    if pressureLevel == 0 then defaultCap else 64

def derivedPrewarmMoeTmpBatch (inramStrided : Bool) (prefillCap legacyCap : Nat) : Nat :=
  if inramStrided then max legacyCap (min 1024 prefillCap)
  else legacyCap

theorem oopp_4k_8k_prewarm_closure_sound (minGgBatch prefillCap legacyCap defaultCap : Nat) :
    derivedWarmPrimeBatch true true minGgBatch > 256 ∧
    derivedPrewarmOoppCompacted true true = true ∧
    derivedInramPrefillChunkCap true true 0 defaultCap = 2048 ∧
    derivedInramPrefillChunkCap true true 1 defaultCap = 2048 ∧
    derivedInramPrefillChunkCap true true 2 defaultCap = 64 ∧
    derivedInramPrefillChunkCap true false 0 defaultCap = 1024 ∧
    (legacyCap ≤ 1024 → derivedPrewarmMoeTmpBatch true prefillCap legacyCap ≤ 1024) := by
  refine ⟨?_, rfl, rfl, rfl, rfl, rfl, ?_⟩
  · simp only [derivedWarmPrimeBatch, Bool.and_self, ite_true]; omega
  · intro hleg
    simp only [derivedPrewarmMoeTmpBatch, ite_true]; omega

-- ============================================================================
-- 32. Round-6: Shared-Mmap Native `blk.40` MTP Admission & Drafter Exclusivity
-- ============================================================================

def sharedMmapMtpMinAvailMib : Nat := 4096

def resolveAuxiliaryDrafterKind (hasNextnMtp hasDflashCkpt : Bool) (availMib minAvailMib : Nat) : Nat :=
  if hasNextnMtp && availMib ≥ minAvailMib && minAvailMib ≥ sharedMmapMtpMinAvailMib then 2
  else if hasDflashCkpt then 1
  else 0

theorem shared_mmap_native_mtp_admission_sound (hasDflashCkpt : Bool) (availMib minAvailMib : Nat) :
    (resolveAuxiliaryDrafterKind true hasDflashCkpt availMib minAvailMib = 2 →
      availMib ≥ sharedMmapMtpMinAvailMib) ∧
    (resolveAuxiliaryDrafterKind true true 10000 4096 = 2) ∧
    (resolveAuxiliaryDrafterKind false true 10000 4096 = 1) ∧
    (resolveAuxiliaryDrafterKind true false 2048 4096 = 0) := by
  refine ⟨?_, by native_decide, by native_decide, by native_decide⟩
  intro h
  unfold resolveAuxiliaryDrafterKind at h
  by_cases hcond : (true && decide (availMib ≥ minAvailMib) && decide (minAvailMib ≥ sharedMmapMtpMinAvailMib)) = true
  · simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
    omega
  · have hf : (true && decide (availMib ≥ minAvailMib) && decide (minAvailMib ≥ sharedMmapMtpMinAvailMib)) = false :=
      Bool.eq_false_iff.mpr hcond
    simp only [hf, Bool.false_eq_true, ↓reduceIte] at h
    cases hasDflashCkpt <;> simp at h

/-- `[RED-NEG-PRDV-31A..34A]`: Concrete Round-6 adversarial counterexamples refuted. -/
theorem red_neg_prdv_round6_refuted :
    mergeOptionPrioVal 1 1024 1 2048 = none ∧
    mergeOptionPrioVal 0 512 1 2048 = some (1, 2048) ∧
    featureModuleGraphAdmissible true true true true false true false false 320 2048 1024 10000 4096 true = false ∧
    featureModuleGraphAdmissible true true true true true false true false 64 2048 1024 10000 4096 false = false ∧
    featureModuleGraphAdmissible true true true true true false true false 320 2048 1024 10000 4096 true = true ∧
    featureModuleGraphAdmissible true true true true true false true false 320 2048 2048 10000 4096 true = false ∧
    featureModuleGraphAdmissible true true true true true true true false 320 2048 1024 10000 4096 true = false ∧
    featureModuleGraphAdmissible true true true true true true false false 320 2048 1024 2048 4096 true = false ∧
    featureModuleGraphAdmissible true true true true true true false false 320 2048 1024 10000 4096 true = true := by
  native_decide

-- ============================================================================
-- 33. Round-6 Silicon Reflection: Decoupled Per-Tensor `bit-62` MMap MTP & Anti-Sliver Tail Split
-- ============================================================================

/-- Decoupled `bit-62` per-tensor zero-copy MMap slice binding (`gpu-prog-bind-file-slice!`):
    maps strictly the `~22` MTP tensors (`sliceSumMib`) instead of registering the whole
    multi-shard GGUF (`wholeFileMib`, e.g., 34 GiB including 14 GiB cold PLE) into `MTLResidencySet`. -/
def mtpResidencyWiredMib (sliceIsolatedMmap : Bool) (wholeFileMib mtpSliceMib : Nat) : Nat :=
  if sliceIsolatedMmap then mtpSliceMib else wholeFileMib

def decoupledMtpAdmissible (sliceIsolatedMmap : Bool) (availMib kvScratchMib : Nat) : Bool :=
  sliceIsolatedMmap && availMib ≥ kvScratchMib

/-- Avoid splitting `1025..1280` into a tiny `1..256`-token sliver + `1024` tail wave
    (which wastes an entire extra 30-layer full-weight forward pass = ~600-800 ms). -/
def ooppTailSplitWaves (lastChunk : Nat) : Nat :=
  if lastChunk > 1280 then 2 else 1

def ooppTailSplitLeadingSliver (lastChunk : Nat) : Nat :=
  if lastChunk > 1280 then lastChunk - 1024 else lastChunk

theorem silicon_reflection_decoupled_mmap_mtp_and_antisliver_sound (lastChunk : Nat) :
    mtpResidencyWiredMib true 34816 512 = 512 ∧
    mtpResidencyWiredMib false 34816 512 = 34816 ∧
    decoupledMtpAdmissible true 2048 256 = true ∧
    decoupledMtpAdmissible false 14000 256 = false ∧
    (lastChunk ≤ 1280 → ooppTailSplitWaves lastChunk = 1) ∧
    (lastChunk > 1280 → ooppTailSplitLeadingSliver lastChunk > 256) := by
  refine ⟨by native_decide, by native_decide, by native_decide, by native_decide, ?_, ?_⟩
  · intro hle
    have hnot : ¬ (lastChunk > 1280) := by omega
    simp [ooppTailSplitWaves, hnot]
  · intro hgt
    simp only [ooppTailSplitLeadingSliver, hgt, ite_true]
    omega

end Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

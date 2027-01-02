-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 4/8 of `PrefillRooflineAndDecodeVelocitySafety`:
--   34-36. Decoupled Sidecar MMap Native MTP & Mixed-Quant `blk.40` Completeness,
--          Zero-Allocation Cached DFlash Diffusion Tape Soundness, and `/warm` Split-K Hook Ordering
--   37-40. OOPP Bin-255 Attention-Sink Conservation, OOPP-Aligned MTP Prefill Sync Window,
--          In-RAM Slab Cert-Bridge Decoupling & DFlash `tau` Priors, and Open-Recursion Fixpoint

import Wavefront.PrefillRoofline.InRamPrewarmAndFeatureModuleGraph

namespace Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

-- ============================================================================
-- 34. Round-7: Decoupled Sidecar MMap Native MTP & Mixed-Quant `blk.40` Completeness
-- ============================================================================

/-- Decoupled MTP source resolution (`resolve-decoupled-mtp-sidecar-path`):
    - `2` = embedded `blk.N` inside main GGUF (`mainHasNextn = true`)
    - `1` = independent sidecar `mtp-<model>.gguf` (`mainHasNextn = false && sidecarExists = true`)
    - `0` = none -/
def resolveMtpSourceKind (mainHasNextn sidecarExists : Bool) : Nat :=
  if mainHasNextn then 2
  else if sidecarExists then 1
  else 0

/-- Independent sidecar `mtp-store` owns its own MMap descriptor and MUST be closed
    on session teardown, while embedded MTP borrows main `store` and MUST NOT double-close it. -/
def mtpOwnsIndependentStore (sourceKind : Nat) : Bool :=
  sourceKind == 1

/-- Sidecar MMap residency wires strictly its own `bit-62` per-tensor slices (`<= sidecarMib`),
    NEVER wiring `mainModelMib` (e.g., 34 GiB) into `mg`'s `MTLResidencySet`. -/
def sidecarMtpWiredMib (sourceKind : Nat) (sliceIsolated : Bool) (mainModelMib sidecarSliceMib : Nat) : Nat :=
  if sourceKind == 1 && sliceIsolated then sidecarSliceMib
  else if sourceKind == 2 && sliceIsolated then sidecarSliceMib
  else mainModelMib

/-- Monolithic 1-layer MTP `B=1` split-MoE kernel dispatch completeness across mixed GGUF quants
    (`Q8_0=8, Q4_K=12, Q5_K=13, IQ4_XS=23` for gate/up; `Q4_0=2, Q8_0=8, Q4_K=12, Q5_K=13, Q6_K=14` for down). -/
def mtpSplitGuQuantSupported (tt : Nat) : Bool :=
  tt == 8 || tt == 12 || tt == 13 || tt == 23

def mtpDownQuantSupported (tt : Nat) : Bool :=
  tt == 2 || tt == 8 || tt == 12 || tt == 13 || tt == 14

theorem decoupled_sidecar_mtp_mmap_and_quant_sound :
    resolveMtpSourceKind false true = 1 ∧
    mtpOwnsIndependentStore (resolveMtpSourceKind false true) = true ∧
    mtpOwnsIndependentStore (resolveMtpSourceKind true true) = false ∧
    sidecarMtpWiredMib 1 true 34816 512 = 512 ∧
    sidecarMtpWiredMib 1 false 34816 512 = 34816 ∧
    mtpSplitGuQuantSupported 12 = true ∧
    mtpDownQuantSupported 14 = true ∧
    mtpSplitGuQuantSupported 23 = true ∧
    mtpDownQuantSupported 12 = true := by
  native_decide

-- ============================================================================
-- 35. Round-7: Zero-Allocation Cached DFlash Diffusion Tape Soundness
-- ============================================================================

/-- Split-K regime bucket for `DFlash` bidirectional sliding-window attention:
    - `0` = non-Split-K (`ctxLen < 64`)
    - `1` = Split-K `nsp = 2` (`64 <= ctxLen < 128`)
    - `2` = Split-K `nsp = 4` (`ctxLen >= 128`)
    Any transition across buckets MUST invalidate/select a distinct cached tape key. -/
def dflashAttnRegimeBucket (realMtap hasSplitK : Bool) (ctxLen : Nat) : Nat :=
  if realMtap && hasSplitK && ctxLen ≥ 128 then 2
  else if realMtap && hasSplitK && ctxLen ≥ 64 then 1
  else 0

def dflashTapeKeyMatches (bd1 reg1 lm1 bd2 reg2 lm2 : Nat) : Bool :=
  bd1 == bd2 && reg1 == reg2 && lm1 == lm2

/-- In-place `ctxLen` patch safety: every recorded patch offset fits strictly within the
    cached tape byte length and leaves dispatch count invariant. -/
def dflashTapePatchSafe (tapeBytes patchOff : Nat) : Bool :=
  patchOff + 4 ≤ tapeBytes

theorem dflash_cached_tape_patch_exact_sound (ctxA ctxB tapeBytes patchOff : Nat) :
    dflashAttnRegimeBucket true true 32 = 0 ∧
    dflashAttnRegimeBucket true true 64 = 1 ∧
    dflashAttnRegimeBucket true true 128 = 2 ∧
    dflashTapeKeyMatches 8 (dflashAttnRegimeBucket true true 63) 1 8 (dflashAttnRegimeBucket true true 64) 1 = false ∧
    dflashTapeKeyMatches 8 (dflashAttnRegimeBucket true true 127) 1 8 (dflashAttnRegimeBucket true true 128) 1 = false ∧
    (ctxA ≥ 128 → ctxB ≥ 128 →
      dflashTapeKeyMatches 8 (dflashAttnRegimeBucket true true ctxA) 1 8 (dflashAttnRegimeBucket true true ctxB) 1 = true) ∧
    (patchOff + 4 ≤ tapeBytes → dflashTapePatchSafe tapeBytes patchOff = true) := by
  refine ⟨by native_decide, by native_decide, by native_decide, by native_decide, by native_decide, ?_, ?_⟩
  · intro ha hb
    simp [dflashAttnRegimeBucket, dflashTapeKeyMatches, ha, hb]
  · intro hle
    simp [dflashTapePatchSafe, hle]

-- ============================================================================
-- 36. Round-7: In-RAM `/warm` Split-K Decoupling & Pre-Warm Hook Ordering Closure
-- ============================================================================

/-- Decouple In-RAM Split-K tape prewarming (`full-splitk?`) from legacy dense synchronous
    Q4GPU arena packing (`allow-sync-pack?`): In-RAM MoE models MUST prewarm `pos0 = 1088`
    Split-K tapes even when `allowSyncPack = false`! -/
def derivedWarmFullSplitK (inramStrided allowSyncPack : Bool) : Bool :=
  inramStrided || allowSyncPack

/-- Turn-1 4K cold miss elimination requires hooks (`dflashTapInstalled`, `prunerAttached`)
    to be bound BEFORE the final `/warm` tape prewarm pass (`prewarmRanAfterHooks = true`). -/
def warmHookOrderingSound (inramStrided fullSplitK prewarmRanAfterHooks : Bool) : Bool :=
  (!inramStrided) || (fullSplitK && prewarmRanAfterHooks)

theorem inram_warm_full_splitk_and_hook_order_closure_sound :
    derivedWarmFullSplitK true false = true ∧
    derivedWarmFullSplitK false false = false ∧
    derivedWarmFullSplitK false true = true ∧
    warmHookOrderingSound true false true = false ∧
    warmHookOrderingSound true true false = false ∧
    warmHookOrderingSound true (derivedWarmFullSplitK true false) true = true := by
  native_decide

-- ============================================================================
-- 37. Round-8: OOPP Bin-255 Attention-Sink Conservation & HC-GDN Router Exactness
-- ============================================================================

/-- Pure bin assignment for `mg_oopp_pyramid_rank_b` (`mode == 0`):
    - Strictly pinned tokens (`isPinned = true`, Attention Sinks / Local Tail / Org Spine)
      exclusively occupy `bin 255`.
    - Unpinned neighbors sharing a 32-token boundary block (`blockHasPinned = true && !isPinned`)
      occupy `bin 254` (preserving contiguous Super32 blocks whenever `tgt > exactPinned`,
      while NEVER inflating `hist[255]` above `pfloor` or evicting Attention Sinks `0..63`!).
    - Unpinned non-boundary blocks occupy `0..253` (`min 253 scoreBin`). -/
def ooppMode0TokenBin (isPinned blockHasPinned : Bool) (scoreBin : Nat) : Nat :=
  if isPinned then 255
  else if blockHasPinned then 254
  else min 253 scoreBin

/-- Under exclusive `bin 255` reservation, `hist[255] = exactPinned ≤ tgt`, so the rightmost
    tie-break `tie_skip` in `bin 255` is ALWAYS `0` — zero Attention Sinks can ever be evicted! -/
def ooppBin255EvictedCount (exactPinned tgt : Nat) : Nat :=
  if exactPinned > tgt then exactPinned - tgt else 0

/-- 4-Stream Hyper-Connections + Recurrent GDN (`pyramid-hc-gdn-moe`) router safety:
    disables MoE depth-skip (`convBps = 0, maxStreak = 0`) and non-Spine router mass
    dropping (`massBps = 10000, kFloor = topK`) so HC 4-stream residual norms and GDN
    recurrent state matrices `S_l` stay strictly exact across compacted layers. -/
def ooppHcGdnRouterParamsSound (isHcGdn : Bool) (convBps massBps kFloor topK maxStreak : Nat) : Bool :=
  (!isHcGdn) || (convBps == 0 && massBps == 10000 && kFloor == topK && maxStreak == 0)

theorem oopp_bin255_sink_preservation_and_hc_router_sound (exactPinned tgt scoreBin : Nat) :
    ooppMode0TokenBin true true scoreBin = 255 ∧
    ooppMode0TokenBin false true scoreBin = 254 ∧
    ooppMode0TokenBin false false scoreBin ≤ 253 ∧
    (exactPinned ≤ tgt → ooppBin255EvictedCount exactPinned tgt = 0) ∧
    ooppHcGdnRouterParamsSound true 3000 8000 4 8 2 = false ∧
    ooppHcGdnRouterParamsSound true 0 8000 4 8 0 = false ∧
    ooppHcGdnRouterParamsSound true 0 10000 8 8 0 = true := by
  refine ⟨by simp [ooppMode0TokenBin], by simp [ooppMode0TokenBin], ?_, ?_,
          by native_decide, by native_decide, by native_decide⟩
  · simp [ooppMode0TokenBin]
    exact Nat.min_le_left 253 scoreBin
  · intro hle
    unfold ooppBin255EvictedCount
    have hnot : ¬ (exactPinned > tgt) := by omega
    simp [hnot]

-- ============================================================================
-- 38. Round-8: OOPP-Aligned Bounded-Tail Native MTP Prefill Sync Window
-- ============================================================================

def mtpOoppFinalLslot (ooppCompacted : Bool) (lastCb bFinal : Nat) : Nat :=
  let eff := if ooppCompacted && bFinal > 0 && bFinal ≤ lastCb then bFinal else lastCb
  if eff > 0 then eff - 1 else 0

def mtpOoppSyncLen (ooppCompacted : Bool) (mc lastCb bFinal maxSyncCap : Nat) : Nat :=
  let lslot := mtpOoppFinalLslot ooppCompacted lastCb bFinal
  min maxSyncCap (min mc lslot)

def mtpOoppSrcOff (ooppCompacted : Bool) (mc lastCb bFinal maxSyncCap : Nat) : Nat :=
  mtpOoppFinalLslot ooppCompacted lastCb bFinal - mtpOoppSyncLen ooppCompacted mc lastCb bFinal maxSyncCap

theorem mtp_prefill_oopp_compacted_window_sound
    (ooppCompacted : Bool) (mc lastCb bFinal maxSyncCap : Nat) :
    mtpOoppFinalLslot true 1081 320 = 319 ∧
    mtpOoppSyncLen true 1080 1081 320 32 = 32 ∧
    mtpOoppSrcOff true 1080 1081 320 32 = 287 ∧
    (bFinal > 0 → bFinal ≤ lastCb →
      mtpOoppSrcOff true mc lastCb bFinal maxSyncCap +
      mtpOoppSyncLen true mc lastCb bFinal maxSyncCap < bFinal) ∧
    (mtpOoppSyncLen ooppCompacted mc lastCb bFinal maxSyncCap ≤ maxSyncCap) := by
  refine ⟨by native_decide, by native_decide, by native_decide, ?_, ?_⟩
  · intro hb hle
    simp only [mtpOoppSrcOff, mtpOoppSyncLen, mtpOoppFinalLslot, hb, hle, decide_true, Bool.and_self, ↓reduceIte]
    omega
  · unfold mtpOoppSyncLen
    dsimp only
    exact Nat.min_le_left _ _

-- ============================================================================
-- 39. Round-8: Declarative In-RAM Slab Cert-Bridge Decoupling & DFlash `tau` Priors
-- ============================================================================

def derivedDecoupleSlabCertBridge (inramStrided thinking : Bool) (callerFloorRank : Nat) : Bool :=
  inramStrided && (!thinking) && (callerFloorRank == 0)

def dflashInitTauB2Milli (inramStrided : Bool) : Nat := if inramStrided then 1250 else 1550
def dflashInitTauB4Milli (inramStrided : Bool) : Nat := if inramStrided then 1700 else 2050
def dflashInitTauB8Milli (inramStrided : Bool) : Nat := if inramStrided then 2400 else 2700

theorem inram_decoupled_slab_bridge_and_dflash_tau_priors_sound (inramStrided : Bool) :
    derivedDecoupleSlabCertBridge true false 0 = true ∧
    derivedDecoupleSlabCertBridge true true 0 = false ∧
    derivedDecoupleSlabCertBridge true false 2 = false ∧
    derivedDecoupleSlabCertBridge false false 0 = false ∧
    1000 < dflashInitTauB2Milli inramStrided ∧
    dflashInitTauB2Milli inramStrided < dflashInitTauB4Milli inramStrided ∧
    dflashInitTauB4Milli inramStrided < dflashInitTauB8Milli inramStrided ∧
    dflashInitTauB8Milli inramStrided ≤ 6000 := by
  cases inramStrided <;> native_decide

-- ============================================================================
-- 40. Round-9: Unified Open-Recursion Module Fixpoint & Cold-Slot Taint Guard
-- ============================================================================

def openRecFixpointAdmissible (nDerived stepsRun : Nat) (converged : Bool) : Bool :=
  converged && (stepsRun ≤ nDerived)

def hotReloadColdTaintSafe (hotSwap coldOptionChanged : Bool) : Bool :=
  (!hotSwap) || (!coldOptionChanged)

theorem open_recursion_fixpoint_and_cold_taint_sound
    (nDerived stepsRun : Nat) (converged hotSwap coldChanged : Bool) :
    openRecFixpointAdmissible 4 5 false = false ∧
    openRecFixpointAdmissible 4 5 true = false ∧
    openRecFixpointAdmissible 4 2 true = true ∧
    (openRecFixpointAdmissible nDerived stepsRun converged = true → stepsRun ≤ nDerived) ∧
    hotReloadColdTaintSafe true true = false ∧
    hotReloadColdTaintSafe true false = true ∧
    hotReloadColdTaintSafe false true = true ∧
    (hotReloadColdTaintSafe hotSwap coldChanged = true → hotSwap = true → coldChanged = false) := by
  refine ⟨by native_decide, by native_decide, by native_decide, ?_,
          by native_decide, by native_decide, by native_decide, ?_⟩
  · intro h
    unfold openRecFixpointAdmissible at h
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    exact h.2
  · intro h hhot
    subst hhot
    unfold hotReloadColdTaintSafe at h
    cases coldChanged <;> simp_all

end Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

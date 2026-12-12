// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #41 (ADR-0033): Zero-Inflation Per-Tensor Heterogeneous
// Mixed-Precision Frontier Safetensors (`OCP MXFP4` + `2D Block-Scaled FP8` +
// `BF16` + `F16` + `F32`).
//
// Models the lifecycle of a per-tensor heterogeneous Safetensors model:
//   1. Structural probe & zero-inflation native dtype resolution (no layer-name
//      hardcoding, fail-closed on missing `.scales` or `weight_scale_inv`).
//   2. Per-expert MoE FP8 row-block GCD refinement preventing cross-expert
//      scale-block aliasing.
//   3. Heterogeneous backend weight upload & per-tensor dispatch across
//      CPU / Metal AMX / CUDA without F32 inflation.
//   4. Clean unload with zero live arena blocks / memory leaks.

module mixed_precision_frontier_safetensors {
  type RawKind = str
  type NativeDtype = str
  type Phase = str

  type TensorSlot = {
    rawKind: RawKind,
    hasScaleCompanion: bool,
    isMoeStacked: bool,
    rowsPerExpert: int,
    nominalBr: int,
    refinedBr: int,
    nativeDtype: NativeDtype,
    nativeBytes: int,
    f32Bytes: int
  }

  var phase: Phase
  var slots: List[TensorSlot]
  var liveArenaBlocks: int
  var dispatchViolations: int
  var f32InflationOccurred: bool

  pure def gcdPos(a: int, b: int): int =
    if (a == 0 or b == 0) 1
    else if (a % b == 0) b
    else if (b % a == 0) a
    else if (a % 64 == 0 and b % 64 == 0) 64
    else if (a % 32 == 0 and b % 32 == 0) 32
    else if (a % 16 == 0 and b % 16 == 0) 16
    else if (a % 8 == 0 and b % 8 == 0) 8
    else 1

  pure def mkSlot(kind: RawKind, hasScale: bool, isMoe: bool, rExp: int, br: int, elems: int): TensorSlot =
    val rBr = if (isMoe) gcdPos(rExp, br) else br
    val natDt: NativeDtype =
      if (kind == "mxfp4_pair" and hasScale) "MXFP4"
      else if (kind == "fp8_e4m3" and hasScale) "FP8_E4M3"
      else if (kind == "bf16") "BF16"
      else if (kind == "f16") "F16"
      else if (kind == "f32") "F32"
      else "UNLOADED"
    val natBytes =
      if (natDt == "MXFP4") (elems / 32) * 17
      else if (natDt == "FP8_E4M3") elems + 64
      else if (natDt == "BF16" or natDt == "F16") elems * 2
      else if (natDt == "F32") elems * 4
      else 0
    {
      rawKind: kind,
      hasScaleCompanion: hasScale,
      isMoeStacked: isMoe,
      rowsPerExpert: rExp,
      nominalBr: br,
      refinedBr: rBr,
      nativeDtype: natDt,
      nativeBytes: natBytes,
      f32Bytes: elems * 4
    }

  pure def slotValid(s: TensorSlot): bool =
    s.nativeDtype != "UNLOADED"

  action init = all {
    phase' = "INIT",
    slots' = [],
    liveArenaBlocks' = 0,
    dispatchViolations' = 0,
    f32InflationOccurred' = false
  }

  // Load a valid 3-zone heterogeneous frontier Safetensors checkpoint
  // (BF16 embed/router + 2D-FP8 attention/MoE + MXFP4 MoE experts).
  action loadValidFrontier(rExp: int, br: int): bool = all {
    phase == "INIT",
    rExp > 0,
    br >= 16,
    val sEmbed = mkSlot("bf16", false, false, 64, br, 1024)
    val sAttn  = mkSlot("fp8_e4m3", true, false, 64, br, 4096)
    val sMoeFp8 = mkSlot("fp8_e4m3", true, true, rExp, br, 4096)
    val sMoeMx4 = mkSlot("mxfp4_pair", true, true, rExp, br, 8192)
    val sF16   = mkSlot("f16", false, false, 64, br, 512)
    val loaded = [sEmbed, sAttn, sMoeFp8, sMoeMx4, sF16]
    all {
      slots' = loaded,
      phase' = "LOADED",
      liveArenaBlocks' = 4,
      dispatchViolations' = 0,
      f32InflationOccurred' = false
    }
  }

  // Fail-closed load when a companion scale tensor is missing or dtype is unknown.
  action loadInvalidFailClosed(kind: RawKind, hasScale: bool): bool = all {
    phase == "INIT",
    not(slotValid(mkSlot(kind, hasScale, false, 64, 64, 1024))),
    phase' = "REJECTED",
    slots' = [],
    liveArenaBlocks' = 0,
    dispatchViolations' = 0,
    f32InflationOccurred' = false
  }

  // Execute per-tensor heterogeneous dispatch on CPU / Metal / CUDA backend.
  action executeMixedStep: bool = all {
    phase == "LOADED" or phase == "EXECUTED",
    slots.indices().forall(i =>
      val s = slots[i]
      s.nativeDtype == "MXFP4" or s.nativeDtype == "FP8_E4M3" or
      s.nativeDtype == "BF16" or s.nativeDtype == "F16" or s.nativeDtype == "F32"
    ),
    phase' = "EXECUTED",
    slots' = slots,
    liveArenaBlocks' = liveArenaBlocks,
    dispatchViolations' = dispatchViolations,
    f32InflationOccurred' = f32InflationOccurred
  }

  // Unload model and verify zero arena slab / block leaks.
  action unloadClean: bool = all {
    phase == "LOADED" or phase == "EXECUTED" or phase == "REJECTED",
    phase' = "UNLOADED",
    slots' = [],
    liveArenaBlocks' = 0,
    dispatchViolations' = 0,
    f32InflationOccurred' = false
  }

  action step = any {
    nondet rExp = oneOf(Set(32, 48, 64, 96, 128))
    nondet br = oneOf(Set(32, 64, 128))
    loadValidFrontier(rExp, br),
    loadInvalidFailClosed("fp8_e4m3", false),
    loadInvalidFailClosed("mxfp4_pair", false),
    loadInvalidFailClosed("unknown", false),
    executeMixedStep,
    unloadClean,
    all {
      phase == "UNLOADED",
      phase' = "INIT",
      slots' = [],
      liveArenaBlocks' = 0,
      dispatchViolations' = 0,
      f32InflationOccurred' = false
    }
  }

  // --- 6 Safety Invariants ---

  // 1. Zero F32 inflation: non-F32 tensors never inflate to F32 and strictly save bytes.
  val invZeroInflationStrict: bool =
    not(f32InflationOccurred) and
    slots.indices().forall(i =>
      val s = slots[i]
      (s.rawKind != "f32" implies (s.nativeDtype != "F32" and s.nativeBytes < s.f32Bytes))
    )

  // 2. FP8 fail-closed: every loaded FP8_E4M3 tensor MUST carry weight_scale_inv.
  val invFp8ScaleFailClosed: bool =
    slots.indices().forall(i =>
      val s = slots[i]
      (s.nativeDtype == "FP8_E4M3" implies s.hasScaleCompanion)
    )

  // 3. MXFP4 pair fail-closed: every loaded MXFP4 tensor MUST carry paired .scales.
  val invMxfp4PairFailClosed: bool =
    slots.indices().forall(i =>
      val s = slots[i]
      (s.nativeDtype == "MXFP4" implies s.hasScaleCompanion)
    )

  // 4. Zero cross-expert scale-block aliasing in stacked MoE FP8 tensors.
  val invNoCrossExpertScaleAliasing: bool =
    slots.indices().forall(i =>
      val s = slots[i]
      (s.isMoeStacked implies (s.refinedBr > 0 and s.refinedBr <= s.nominalBr and (s.rowsPerExpert % s.refinedBr == 0)))
    )

  // 5. Sound backend heterogeneous dispatch (zero unsupported dtype fallthroughs).
  val invBackendDtypeDispatchSound: bool =
    dispatchViolations == 0 and
    (phase == "LOADED" or phase == "EXECUTED" implies
      slots.indices().forall(i => slots[i].nativeDtype != "UNLOADED"))

  // 6. Zero memory/arena leaks on unload or fail-closed rejection.
  val invZeroLeakOnUnload: bool =
    (phase == "UNLOADED" or phase == "REJECTED" or phase == "INIT") implies (liveArenaBlocks == 0)

  val invAll: bool = and {
    invZeroInflationStrict,
    invFp8ScaleFailClosed,
    invMxfp4PairFailClosed,
    invNoCrossExpertScaleAliasing,
    invBackendDtypeDispatchSound,
    invZeroLeakOnUnload
  }
}

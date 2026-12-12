// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuPipelineAndRuntimeDiProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0097: Fused EMMU Super32 Plane-A->Plane-B Pipeline, Async Dual-Engine
  //           CPU-EMMU/GPU-VPT Overlap & Explicit Yuanxu Runtime DI Features
  // ===========================================================================

  requirement def <'REQ-EMMUPIPE-1'> FusedPlaneAPlaneBZeroEscapeReq {
    doc /* Plane-A outward-rounded FP16 [K_min, K_max] interval pruning MUST fuse
           directly into Plane-B batched attention with Weaver tenant equality and
           2-bit Seqlock/DRed cleanliness enforced even on sink/local blocks. */
  }

  requirement def <'REQ-EMMUPIPE-2'> DualEngineAsyncOverlapCausalityReq {
    doc /* CPU-EMMU Super32/GDN waves and GPU-VPT MoE waves MUST only overlap when
           Weaver domain, epoch fence, and disjoint write-region invariants hold,
           achieving wall-time max(T_cpu, T_gpu) <= T_cpu + T_gpu. */
  }

  requirement def <'REQ-EMMUPIPE-3'> ExplicitRuntimeDiFeatureCompositionReq {
    doc /* init.ss ./runtime mount MUST use mode: explicit (zero mode: auto) with
           each independent DI subsystem owning a folder module and composable
           +feature extensions strictly within declared module feature contracts. */
  }

  calc def BlockAdmitted {
    in blkDom : Integer;
    in waveDom : Integer;
    in seqClean : Boolean;
    in isPinned : Boolean;
    in upperMilli : Integer;
    in threshMilli : Integer;
    return ok : Boolean =
      (waveDom > 0) and (blkDom == waveDom) and seqClean and
      (isPinned or (upperMilli >= threshMilli));
  }

  calc def DualEngineOverlapOk {
    in waveDom : Integer;
    in cpuDom : Integer;
    in gpuDom : Integer;
    in waveEpoch : Integer;
    in fenceEpoch : Integer;
    in cpuWriteRegion : Integer;
    in gpuWriteRegion : Integer;
    return ok : Boolean =
      (waveDom > 0) and (cpuDom == waveDom) and (gpuDom == waveDom) and
      (fenceEpoch == waveEpoch) and
      (cpuWriteRegion > 0) and (gpuWriteRegion > 0) and (cpuWriteRegion != gpuWriteRegion);
  }

  calc def ExplicitRuntimeDiOk {
    in isExplicitMode : Boolean;
    in declaredFeatures : Integer;
    in selectedFeatures : Integer;
    in policyBits : Integer;
    return ok : Boolean =
      isExplicitMode and (selectedFeatures >= 0) and (selectedFeatures <= declaredFeatures) and (policyBits == 0);
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = BlockAdmitted(42, 42, true, true, -999, 500);
    attribute p2 : Boolean = BlockAdmitted(42, 42, true, false, 650, 500);
    attribute p3 : Boolean = DualEngineOverlapOk(42, 42, 42, 7, 7, 1, 2);
    attribute p4 : Boolean = DualEngineOverlapOk(9, 9, 9, 100, 100, 3, 4);
    attribute p5 : Boolean = ExplicitRuntimeDiOk(true, 7, 7, 0);
    attribute p6 : Boolean = ExplicitRuntimeDiOk(true, 7, 3, 0);

    // Negative / Red-Team witnesses (6)
    attribute n1 : Boolean = not BlockAdmitted(99, 42, true, true, 999, 500);
    attribute n2 : Boolean = not BlockAdmitted(42, 42, false, true, 999, 500);
    attribute n3 : Boolean = not BlockAdmitted(42, 42, true, false, 499, 500);
    attribute n4 : Boolean = not DualEngineOverlapOk(42, 42, 42, 7, 7, 2, 2);
    attribute n5 : Boolean = not DualEngineOverlapOk(42, 42, 42, 7, 6, 1, 2);
    attribute n6 : Boolean = not ExplicitRuntimeDiOk(false, 7, 7, 0);

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}

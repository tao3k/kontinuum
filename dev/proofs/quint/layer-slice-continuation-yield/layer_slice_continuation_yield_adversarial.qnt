// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `layer_slice_continuation_yield.qnt` (ADR-0062/0063).
// Verifies all 5 injected SRFI-226 continuation, eviction & preemption bugs fail invariants.

module layer_slice_continuation_yield_adversarial {
  import layer_slice_continuation_yield.* from "./layer_slice_continuation_yield"

  action mutDoubleResume: bool = all {
    fiberState' = 2,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = true,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    stepCount' = stepCount + 1,
  }

  action mutEvictWhileInflight: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = 1,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = true,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    stepCount' = stepCount + 1,
  }

  action mutEvictGlobalTensor: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = true,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    stepCount' = stepCount + 1,
  }

  action mutPreemptHotFiber: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = true,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    stepCount' = stepCount + 1,
  }

  action mutSliceCoverageGap: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = 52,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = true,
    stepCount' = stepCount + 1,
  }

  run catchDoubleResumeTest =
    init.then(mutDoubleResume).expect(not(invOneShotAbsorbing))

  run catchEvictWhileInflightTest =
    init.then(mutEvictWhileInflight).expect(not(invEvictOnlyAfterGpuRetire))

  run catchEvictGlobalTensorTest =
    init.then(mutEvictGlobalTensor).expect(not(invGlobalTensorsImmune))

  run catchPreemptHotFiberTest =
    init.then(mutPreemptHotFiber).expect(not(invHotPriorityNeverPreempted))

  run catchSliceCoverageGapTest =
    init.then(mutSliceCoverageGap).expect(not(invSlicePartitionExact))
}

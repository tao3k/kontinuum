// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GpuCrucibleCapabilityAndRaiiScopeSafety {
  private import ScalarValues::*;

  part def GpuCrucibleCapContractPart {
    attribute registered : Boolean;
    attribute liveBufs : Integer;
    attribute freedBufs : Integer;
    attribute lastXferMode : Integer;
    attribute lastDispatchOps : Integer;
  }

  requirement def <R1> DeduplicatedRaiiBufScope {
    doc /* Deduplicate tracked buffer IDs inside gpu-cap-scope-track! so unwind cleanup frees every GPU buffer at most once. */
  }

  requirement def <R2> FailClosedPsoXferAndDispatchBounds {
    doc /* Reject sentinel/empty provider IDs, empty PSO sources, negative/invalid xfer arguments, and short u32 dispatch buffers. */
  }

  part gpuCrucibleCap : GpuCrucibleCapContractPart {
    attribute :>> registered = true;
    attribute :>> liveBufs = 1;
    attribute :>> freedBufs = 0;
    attribute :>> lastXferMode = 1;
    attribute :>> lastDispatchOps = 1;
  }
}

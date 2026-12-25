// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package DeviceSlabLifecycleAndReclaimSafety {
  private import ScalarValues::*;

  requirement def AlignedDisjointSubAllocationReq {
    doc /* `runtime/wavefront/features/device-slab/objects.ss` MUST allocate pairwise
         * disjoint aligned slices bounded within slab capacity under its leaf
         * completion gate and reject all allocations after backing reclaim. */
  }

  requirement def GenerationAbaAndExactOnceReclaimReq {
    doc /* Slice retirement MUST be idempotent, quiesced resets MUST advance the
         * slab generation token to invalidate stale handles, and physical backing
         * reclaim MUST execute strictly once when `live-slices == 0` outside the gate. */
  }

  part def DeviceSlabLifecycleAuthority {
    attribute tier : String = "tier-5-runtime-decode-device-slab";
    attribute sourceModule : String = "runtime/wavefront/features/device-slab/objects.ss";
    attribute zeroUafViolations : Boolean = true;
    attribute zeroDoubleReclaimViolations : Boolean = true;
  }

  part deviceSlabLifecycleAuthority : DeviceSlabLifecycleAuthority;
  requirement alignedDisjointSubAllocationReq : AlignedDisjointSubAllocationReq;
  requirement generationAbaAndExactOnceReclaimReq : GenerationAbaAndExactOnceReclaimReq;

  satisfy alignedDisjointSubAllocationReq by deviceSlabLifecycleAuthority;
  satisfy generationAbaAndExactOnceReclaimReq by deviceSlabLifecycleAuthority;
}

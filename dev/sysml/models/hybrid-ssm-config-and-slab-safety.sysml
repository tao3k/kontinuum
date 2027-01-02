// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HybridSsmConfigAndSlabSafety {
  private import ScalarValues::*;

  requirement def AlignedSsmSnapshotReq {
    doc /* ssm-snapshot-bytes returns a 64-byte aligned size for valid geometry and fails closed to 0 when conv_kernel < 2 or dims <= 0. */
  }

  requirement def StrictKvDtypeAndScheduleReq {
    doc /* kv-slot-bytes-for-dtype admits only q8_0 (32-divisible), f32, f16, bf16; hybrid-slab-bytes rejects invalid schedules and KV dims. */
  }

  part def HybridSsmObjectsModule {
    attribute sourcePath : String = "models/hybrid-ssm/objects.ss";
    attribute alignmentBytes : Integer = 64;
    attribute minConvKernel : Integer = 2;
  }
}

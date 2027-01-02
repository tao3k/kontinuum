// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelSpecAndKernelCapabilityMatrixSafety {
  private import ScalarValues::*;

  requirement def AuditRegimeNonDowngradeReq {
    doc /* `profiles/inference/kernel-capability-matrix.ss` MUST enforce via CLOS
         * `(qualifier around)` that the `audit` dispatch regime NEVER routes to
         * `fast-b1-*` commodity kernels and always preserves `audit-0ulp? = true`. */
  }

  requirement def ModelSpecDimensionAndKvAlignmentReq {
    doc /* `models/spec/objects.ss` MUST reject non-divisible attention dimensions
         * fail-closed and size every KV cache slab aligned to a 64-byte boundary. */
  }

  part def ModelSpecAndMatrixAuthority {
    attribute tier : String = "tier-2-models-and-profiles";
    attribute sourceModule : String = "models/spec/objects.ss";
    attribute zeroAuditDowngrades : Boolean = true;
    attribute zeroUnalignedKvViolations : Boolean = true;
  }

  part modelSpecAndMatrixAuthority : ModelSpecAndMatrixAuthority;
  requirement auditRegimeNonDowngradeReq : AuditRegimeNonDowngradeReq;
  requirement modelSpecDimensionAndKvAlignmentReq : ModelSpecDimensionAndKvAlignmentReq;

  satisfy auditRegimeNonDowngradeReq by modelSpecAndMatrixAuthority;
  satisfy modelSpecDimensionAndKvAlignmentReq by modelSpecAndMatrixAuthority;
}

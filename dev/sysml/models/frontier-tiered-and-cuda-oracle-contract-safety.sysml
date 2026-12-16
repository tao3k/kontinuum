// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package FrontierTieredAndCudaOracleContractSafety {
  private import ScalarValues::*;

  part def FrontierTieredCudaOracleContract {
    attribute kvLen : Integer;
    attribute prefixLen : Integer;
    attribute releasedTrailing : Integer;
    attribute totalAllocated : Integer;
    attribute dK : Integer;
    attribute dV : Integer;
    attribute gdnQ8Allowed : Boolean;
    attribute req0Ulp : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-FTCO-01'> FrontierTieredCudaOracleSafety {
    doc /* Frontier SHA-256, MXFP4, FP8 2D block-size, Tier-3 zero-leak
           prefix assembly, Split-8 Flash-MLA partitioning, and Q8_0 GDN
           admissibility fail closed on negative lengths, sign-cancelled
           dimensions, and overlapping or zero audit-flag masks. */
  }
}

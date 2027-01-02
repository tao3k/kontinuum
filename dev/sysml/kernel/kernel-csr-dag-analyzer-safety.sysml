// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelCsrDagAnalyzerSafety {
  private import ScalarValues::*;

  part def CsrSccGraphAnalyzer {
    attribute zeroUlpExact : Boolean = true;
    attribute failClosedBoundsCheck : Boolean = true;
    attribute acyclicDagCertified : Boolean = true;
  }

  requirement def ZeroCycleOrTruncatedBufferOob {
    doc /* Speculative tree certification verifies buffer length, root=-1,
           parent bounds, acyclicity, and full reachability from root 0;
           op dependency analysis computes exact producer-first topo order
           and transitive dirty recomputation cones. */
  }
}

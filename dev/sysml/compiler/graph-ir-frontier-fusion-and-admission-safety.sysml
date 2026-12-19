// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GraphIrFrontierFusionAndAdmissionSafety {
  private import ScalarValues::*;

  part def GraphIrFrontierContract {
    attribute archKind : Integer;
    attribute nLayers : Integer;
    attribute backendCode : Integer;
    attribute batchSize : Integer;
    attribute audit0Ulp : Boolean;
  }

  requirement def <R1> ClosedArchAndBatchGuard {
    doc /* Reject unknown frontier arch-kinds, negative layer counts, unknown backends, and non-positive batch sizes. */
  }

  requirement def <R2> Layer4CAbiAdmissionGuard {
    doc /* Reject empty artifact IDs, unsupported backends, continuation/COW violations, and unverified fast-math artifacts under Audit0ULP. */
  }

  part graphIrFrontier : GraphIrFrontierContract {
    attribute :>> archKind = 0;
    attribute :>> nLayers = 2;
    attribute :>> backendCode = 2;
    attribute :>> batchSize = 8;
    attribute :>> audit0Ulp = true;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumTileCrucibleFormalCasGateSafety {
  private import ScalarValues::*;

  part def TileCrucibleFormalCasGateBoundary {
    attribute sourceModule : String = "kernel/tile-crucible/formal-cas.ss";
    attribute rejectPathTraversalFingerprint : Boolean = true;
    attribute rejectDuplicateNodeId : Boolean = true;
    attribute rejectEmptyProofFiles : Boolean = true;
    attribute failClosedOnProverTimeout : Boolean = true;
    attribute eagerForcePooPrototypes : Boolean = true;
  }

  requirement def TileCrucibleFormalCasGateSafetyReq {
    doc /* Dual L1/L2 formal FunFlow CAS gate must block fingerprint path
           traversal, reject duplicate node IDs and empty proof-file lists,
           account all runner/premise exceptions, and fail closed on prover timeouts. */
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileDispatchSolverAdmissibilityAndParetoSafety {
  private import ScalarValues::*;

  part def TileDispatchSolverContract {
    attribute batchB : Integer;
    attribute dimN : Integer;
    attribute dimK : Integer;
    attribute coreSramBytes : Integer;
    attribute tileSramBytes : Integer;
    attribute sliceUs : Integer;
    attribute require0UlpBody : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-KERN-TILE-01'> TileDispatchSolverAdmissibilityAndPareto {
    doc /* UnifiedTileEngine enforces strictly positive (B, N, K) dimensions,
           finite positive calibration factors, SRAM and live-MMA register-file
           admissibility bounds, non-negative finite CAKE static penalties, and
           valid VSync microquantum and CPS megakernel wave parameters. */
  }
}

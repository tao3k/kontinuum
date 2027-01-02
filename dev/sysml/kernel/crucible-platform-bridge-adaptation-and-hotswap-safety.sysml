// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CruciblePlatformBridgeAdaptationAndHotswapSafety {
  private import ScalarValues::*;

  part def CruciblePlatformBridgeContract {
    attribute reportAdmitted : Boolean;
    attribute warmupIters : Integer;
    attribute timedIters : Integer;
    attribute jitterPct : Integer;
    attribute weightsId : Integer;
    attribute kvToks : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-KERN-CRUCIBLE-BRIDGE-01'> CruciblePlatformBridgeSafety {
    doc /* Tile Crucible platform-bridge fails closed on non-contract reports
           without slot dereference crashes, rejects non-finite calibration
           factors and out-of-range timing or hot-swap domain arguments, and
           enforces receipt polarity invariants across quiescent epoch swaps. */
  }
}

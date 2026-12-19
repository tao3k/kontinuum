// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileCrucibleCrystallizeEvidenceAndVerdictSafety {
  private import ScalarValues::*;

  part def TileCrucibleCrystallizeContract {
    attribute admitted : Boolean;
    attribute winnerCount : Integer;
    attribute uniqueOpCount : Integer;
    attribute clampLo : Integer;
    attribute clampHi : Integer;
    attribute calFactorMilli : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-TCRUC-CRYS-01'> TileCrucibleCrystallizeFailClosed {
    doc /* Pareto crystallization requires admitted TileCrucibleReportContract,
           finite ordered transform steps, positive calibration factors,
           non-empty content-keys, and valid output module target paths. */
  }
}

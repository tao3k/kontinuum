// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileCrucibleWaveScheduleSolverSafety {
  private import ScalarValues::*;

  part def WaveScheduleSolverPart {
    attribute dpsDisjoint : Boolean;
    attribute sramBytes : Integer;
    attribute icacheOps : Integer;
    attribute slcSpilled : Boolean;
    attribute failoverTail : Integer;
    attribute driftBps : Integer;
  }

  requirement def <R1> FailClosedWaveDimensionsAndCodebook {
    doc /* Reject non-object wave specs, non-positive dimensions, negative SRAM/I-Cache budgets, and NaN/Inf telemetry fail-closed. */
  }

  requirement def <R2> StrictDpsRangeAndFailoverWitnessValidation {
    doc /* Validate every DPS read/write range unconditionally and reject empty lists or non-boolean spoofed failover flags. */
  }

  part waveSolver : WaveScheduleSolverPart {
    attribute :>> dpsDisjoint = true;
    attribute :>> sramBytes = 24576;
    attribute :>> icacheOps = 36;
    attribute :>> slcSpilled = false;
    attribute :>> failoverTail = 5;
    attribute :>> driftBps = 10000;
  }
}

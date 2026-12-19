// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalDefstructAtomicCellAndFifoSafety {
  private import ScalarValues::*;

  part def OneShotAtomicGuardCell {
    doc /* Atomic-fxbox / atomic-box acquire-release swap cell guarding one-shot leases, continuations, native engine handles, slabs, ledgers, and async frame slots. */
    attribute claimed : Boolean;
    attribute winnerCount : Integer;
    attribute attemptCount : Integer;
  }

  part def AtomicTelemetryCell {
    doc /* Wait-free atomic-fxbox / atomic-box counter and high-water active/peak gauge across all defstruct coordinators and HTTP framing. */
    attribute increments : Integer;
    attribute activeConns : Integer;
    attribute peakConns : Integer;
    attribute timedOut : Boolean;
  }

  part def OkasakiAtomicFifoCell {
    doc /* Pure functional two-list Okasaki FIFO published via atomic-box with zero mutable cons-cell mutation. */
    attribute frontLength : Integer;
    attribute backLength : Integer;
  }

  requirement def DefstructAtomicCellAndFifoReq {
    doc /* Every defstruct concurrency cell across all production planes uses native atomic-fxbox or atomic-box primitives with zero raw non-atomic boxes, zero mutable cons-cell serving FIFOs, and zero raw timeout callback boxes. */
    attribute defstructRawBoxFields : Integer = 0;
    attribute mutableServingFifos : Integer = 0;
    attribute timeoutRawBoxes : Integer = 0;
  }

  part globalAtomicPlane {
    part oneShotGuard : OneShotAtomicGuardCell;
    part telemetry : AtomicTelemetryCell;
    part servingFifo : OkasakiAtomicFifoCell;
    satisfy requirement : DefstructAtomicCellAndFifoReq;
  }
}

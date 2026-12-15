// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalPooSlotAtomicCellSafety {
  private import ScalarValues::*;

  part def PooAtomicSlotCell {
    doc /* Release-acquire atomic-box cell backing every mutable POO prototype state slot and struct dot-field across std, reasoning, runtime, and server planes. */
    attribute publishedGeneration : Integer;
    attribute observedGeneration : Integer;
  }

  part def PooTakeOnceHandleCell {
    doc /* Acquire-release atomic-box swap cell guaranteeing at-most-once release of POO engine handles, file descriptors, background threads, and server sockets. */
    attribute live : Boolean;
    attribute claimedCount : Integer;
  }

  part def ServingGovernorAtomicCell {
    doc /* Monotonic policy-version, descriptor-release, scheduler, and drain lifecycle state cells operated through mesh-serving-sync-governor atomic helpers. */
    attribute policyVersion : Integer;
    attribute draining : Boolean;
    attribute inflightRequests : Integer;
    attribute drainedTotal : Integer;
  }

  requirement def GlobalPooSlotAtomicCellReq {
    doc /* All POO prototype state slots, struct dot-fields, and mesh-serving governor helpers use native atomic-box or atomic-fxbox cells with zero raw non-atomic boxes. */
    attribute pooSlotRawBoxes : Integer = 0;
    attribute structDotFieldRawBoxes : Integer = 0;
    attribute governorHelperRawBoxes : Integer = 0;
  }

  part globalPooAtomicPlane {
    part slotCell : PooAtomicSlotCell;
    part handleCell : PooTakeOnceHandleCell;
    part governorCell : ServingGovernorAtomicCell;
    satisfy requirement : GlobalPooSlotAtomicCellReq;
  }
}

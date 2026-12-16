// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ShmSlabRingAndBatchSafety {
  private import ScalarValues::*;

  part def ShmSlabRingEngine {
    attribute pageAlignBytes : Integer = 4096;
    attribute maxSlots : Integer = 65536;
    attribute maxPins : Integer = 16383;
    attribute staleClobberGuard : Boolean = true;
    attribute failClosedUnpinMode : Boolean = true;
  }

  requirement def ZeroStaleClobberOrUaf {
    doc /* Packed 64-bit slot words prevent pinned-slot recycle (No-UAF),
           advance epochs strictly on recycle (No-ABA), and pre-validate
           WRITING+epoch before mutating slot metadata. */
  }
}

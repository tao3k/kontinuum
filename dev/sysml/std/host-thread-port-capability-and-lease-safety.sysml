// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumHostThreadPortCapabilitySafety {
  private import ScalarValues::*;

  part def HostThreadPortCapabilityBoundary {
    attribute sourceModule : String = "std/contracts/host-thread-port-capability.ss";
    attribute sliceName : String = "host.thread";
    attribute maxThreadIdMask : Integer = 1073741822;
    attribute preserveTerminalStateMonotonicity : Boolean = true;
    attribute enforceDenySpawn : Boolean = true;
    attribute requireProcedureThunk : Boolean = true;
  }

  requirement def HostThreadPortCapabilitySafetyReq {
    doc /* Hermetic virtual thread capability engine must enforce monotonic terminal
           state transitions, strict deny-spawn isolation, procedure thunk validation,
           collision-free thread IDs, and atomic CAS FIFO mailboxes. */
  }
}

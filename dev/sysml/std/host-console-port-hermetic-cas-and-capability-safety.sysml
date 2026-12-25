// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HostConsolePortHermeticCasAndCapabilitySafety {
  private import ScalarValues::*;

  part def HostConsolePortContract {
    attribute hermeticActive : Boolean;
    attribute stdoutWrites : Integer;
    attribute stderrWrites : Integer;
    attribute stdinRemaining : Integer;
    attribute nestedDepth : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-STD-CONSOLE-01'> HostConsolePortHermeticSafety {
    doc /* Host console capability port rejects unregistered provider IDs,
           non-procedure handlers, non-string stdin queues, and non-hermetic
           transcript operations, while capturing hermetic stdout/stderr via
           lock-free CAS-COW logs under nested scoped bindings. */
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerSyncGovernorSafety {
  private import ScalarValues::*;

  part def CompilerSyncGovernor {
    attribute memoCap : Integer = 64;
    attribute maxLockDepth : Integer = 1;
    attribute rawCompilerMutexes : Integer = 0;
    attribute monotonicNonNegativeEpoch : Boolean = true;
    attribute acquireReleaseOracles : Boolean = true;
  }

  requirement def ZeroStaleMemoOrNegativeEpoch {
    doc /* Epoch publication and Datalog memo insertion require non-negative
           matching epochs, peer-reserve cell conservation, bounded FIFO
           eviction, and acquire-release tear-free oracle visibility. */
  }
}

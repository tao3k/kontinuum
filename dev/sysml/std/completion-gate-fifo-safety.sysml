// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompletionGateFifoSafety {
  private import ScalarValues::*;

  requirement def ClhFifoMutualExclusionReq {
    doc /* The Tier-0 CLH FIFO completion gate (`std/ops/completion-gate.ss`) MUST
         * guarantee strict mutual exclusion (`owners <= 1`) across arbitrary
         * concurrent callers using only `atomic-box-swap!`, `atomic-box-compare-and-swap!`,
         * and `:std/sync/completion` with zero raw mutexes. */
  }

  requirement def EscapeSafeUnwindHandoffReq {
    doc /* `call-with-completion-fifo-gate` MUST release or hand off ownership
         * via `dynamic-wind` on both normal return and exception unwind,
         * preventing deadlock leaks and double releases under contention. */
  }

  part def CompletionGateAuthority {
    attribute tier : String = "tier-0-std-ops";
    attribute sourceModule : String = "std/ops/completion-gate.ss";
    attribute zeroMutexBreaches : Boolean = true;
    attribute zeroDeadlockLeaks : Boolean = true;
  }

  part completionGateAuthority : CompletionGateAuthority;
  requirement clhFifoMutualExclusionReq : ClhFifoMutualExclusionReq;
  requirement escapeSafeUnwindHandoffReq : EscapeSafeUnwindHandoffReq;

  satisfy clhFifoMutualExclusionReq by completionGateAuthority;
  satisfy escapeSafeUnwindHandoffReq by completionGateAuthority;
}

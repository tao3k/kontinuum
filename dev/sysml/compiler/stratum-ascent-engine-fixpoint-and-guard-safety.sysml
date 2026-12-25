// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StratumAscentEngineFixpointAndGuardSafety {
  private import ScalarValues::*;

  part def AscentEnginePart {
    attribute memoEpoch : Integer;
    attribute memoEntries : Integer;
    attribute activeNodes : Integer;
    attribute invalidatedNodes : Integer;
    attribute picEligible : Integer;
    attribute spineHash : Integer;
  }

  requirement def <R1> EpochFencedMemoAndAtomicReset {
    doc /* Fence wait-free memo hits against concurrent c4-ascent-memo-reset! epoch increments and reset counters inside completion-fifo-gate. */
  }

  requirement def <R2> CanonicalDeduplicatedEdbAndNonNegativeSpine {
    doc /* Reject negative current-spine-hash, empty node/emit/mutated IDs, and negative strata while deduplicating canonical EDB rows. */
  }

  part ascentEngine : AscentEnginePart {
    attribute :>> memoEpoch = 1;
    attribute :>> memoEntries = 0;
    attribute :>> activeNodes = 2;
    attribute :>> invalidatedNodes = 0;
    attribute :>> picEligible = 1;
    attribute :>> spineHash = 42;
  }
}

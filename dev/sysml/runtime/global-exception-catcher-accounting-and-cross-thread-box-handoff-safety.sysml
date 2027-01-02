package GlobalExceptionCatcherAccountingAndCrossThreadBoxHandoffSafetyModel {
  private import ScalarValues::*;

  part def GlobalExceptionCatcherFaultAccountingContract {
    doc /*
     * Living invariant across all production planes:
     * Every exception-catcher boundary (`with-exception-catcher`) returning a
     * typed fallback (`#f`, `0`, `-1`, or `'()`) atomically increments a
     * domain-scoped monotonic fault counter via `atomic-fxbox-fetch-add!`
     * before returning the fallback value. Silent exception swallows are
     * permanently prohibited across all production source trees.
     */
    attribute silentExceptionCatcherSwallows : Integer = 0;
    attribute faultCounterMonotonic : Boolean = true;
    attribute fallbackShapePreserved : Boolean = true;
  }

  part def CrossThreadAtomicBoxHandoffContract {
    doc /*
     * Living invariant for cross-thread handoff and daemon lifecycle boxes:
     * Worker result boxes (`stage0-done`, `sup-box`, `res-box`, `b1-box`,
     * `b2-box`, `coalescer-info-b`, `s1-box`, `s2p-box`, `s2d-box`,
     * `w1-box`..`w4-box`) and server/router lifecycle handles (`thread-box`,
     * `watch-thread-box`, `running-box`, `srv-thread-box`) use acquire/release
     * `atomic-box` or `atomic-fxbox` primitives rather than unsynchronized raw
     * Scheme boxes.
     */
    attribute unsynchronizedCrossThreadBoxes : Integer = 0;
    attribute releaseAcquireOrderingEnforced : Boolean = true;
    attribute exactWorkerCountConservation : Boolean = true;
    attribute cleanTeardownWithoutDanglingThreads : Boolean = true;
  }

  part def ProductionExceptionAndHandoffSafetyEnvelope {
    part exceptionAccounting : GlobalExceptionCatcherFaultAccountingContract;
    part crossThreadHandoffs : CrossThreadAtomicBoxHandoffContract;
  }
}

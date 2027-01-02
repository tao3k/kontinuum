package GlobalProductionFaultAccountingAndAtomicHandoffSafety {
  doc /*
   * Global production fault-accounting and cross-thread atomic handoff contract.
   * Covers all eleven production planes so zero silent void catches remain across
   * cleanup, teardown, socket/port close, thread join, actor stop, and SSE flush
   * boundaries, and enforces acquire/release atomic publication for cross-thread
   * subprocess stdout handoff (`host-os-port-capability.ss`) and worker accept
   * loop shutdown (`remote-moe-worker.ss`).
   */

  part def AccountedFaultBoundary {
    doc /* Monotone atomic-fxbox fault counter with explicit query and reset APIs. */
    attribute faultCount : ScalarValues::Integer;
    attribute silentVoidSwallows : ScalarValues::Integer;
  }

  part def MultiResourceTeardownIsolation {
    doc /* Independent fault accounting across ordered multi-resource cleanup steps. */
    part primaryResource : AccountedFaultBoundary;
    part secondaryResource : AccountedFaultBoundary;
  }

  part def CrossThreadAtomicOutputHandoff {
    doc /* Release-published stdout text box read via acquire load after reader join. */
    attribute published : ScalarValues::Boolean;
    part drainBoundary : AccountedFaultBoundary;
  }

  part def CrossThreadAtomicWorkerRunFlag {
    doc /* Release-cleared atomic-fxbox run flag observed via acquire load in accept loop. */
    attribute runFlag : ScalarValues::Integer;
    part listenerCloseBoundary : AccountedFaultBoundary;
  }

  part def GlobalProductionFaultSafetyFabric {
    part teardownIsolation : MultiResourceTeardownIsolation;
    part hostPortOutputHandoff : CrossThreadAtomicOutputHandoff;
    part remoteMoeWorkerStop : CrossThreadAtomicWorkerRunFlag;
  }

  requirement def ZeroSilentVoidCatchesAcrossProduction {
    doc /* Production Scheme modules must never contain silent `(with-catch void ...)` or `(with-catch (lambda (...) (void)) ...)` forms. */
  }

  requirement def CrossThreadAtomicBoxVisibility {
    doc /* Cross-thread stdout handoff and worker run flags must use acquire/release atomic boxes rather than unsynchronized Scheme boxes. */
  }
}

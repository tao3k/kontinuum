package SingleAuthorityEmmuInlineCounterAndFailClosedTrack {
  private import ScalarValues::*;

  part def SingleAuthorityShortCircuitEmmuState {
    doc /* Typed final runtime state struct `short-circuit-emmu-state` (`rt-state`)
           as the sole state authority of `ShortCircuitEmmu.`, with zero shadow
           mutable hash-table mirror. */
    attribute typedRuntimeStateAuthority : Boolean = true;
    attribute shadowHashTableMirrorPermitted : Boolean = false;
  }

  part def InlineCacheLineIsolatedTcpServerCounters {
    doc /* `tcp-data-server` hot atomic counters including `recv-slabs` placed
           inline beyond 128-byte padding with sequentially-consistent Dekker
           wake synchronization against `rx-wake-slot` and zero heap `atomic-fxbox`. */
    attribute coldHotPaddingBytes : Integer = 128;
    attribute inlineSeqCstRecvSlabs : Boolean = true;
    attribute heapBoxedRecvSlabsPermitted : Boolean = false;
  }

  part def FailClosedVerifyTrackGovernance {
    doc /* Explicit canonical Six-Law verify-track parameters across prefill dispatch
           and OOPP wave planning; legacy `'auto` pseudo-track and fail-open track
           negations are forbidden and all unknown inputs fail closed to 0-ULP exact. */
    attribute legacyAutoPseudoTrackPermitted : Boolean = false;
    attribute unknownTrackFailsClosedToExact : Boolean = true;
    attribute ooppCompactionRequiresExplicitRoutedTrack : Boolean = true;
  }

  part def UnifiedSingleAuthorityInlineCounterTrackContext {
    part emmuState : SingleAuthorityShortCircuitEmmuState;
    part tcpCounters : InlineCacheLineIsolatedTcpServerCounters;
    part verifyTracks : FailClosedVerifyTrackGovernance;
  }
}

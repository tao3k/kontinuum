package AtomicLifecycleClusterStateAndTimelineDag {
  private import ScalarValues::*;

  part def NativeEmmuSingleSourceAtomicLifecycle {
    doc /* Single-source acquire-release atomic lifecycle latches across native
           EMMU-KV arenas, speculative memo-tree indices, epoch continuation rings,
           and DRAM offload sequences with zero non-atomic shadow boolean fields. */
    attribute arenaClosedAtomic : Integer;
    attribute memoIndexClosedAtomic : Integer;
    attribute epochRingClosedAtomic : Integer;
    attribute offloadDestroyedAtomic : Integer;
    attribute offloadCommittedAtomic : Integer;
    attribute dualWriteShadowFieldsPermitted : Boolean = false;
  }

  part def CanonicalClusterPlacementState {
    doc /* Canonical 16-field cluster-state representation with zero dead legacy
           affinity slot; all prefix/session affinity lookups consult the monotonic
           epoch-fenced AffinityDirectory. */
    attribute clusterEpoch : Integer;
    attribute canonicalFieldCount : Integer = 16;
    attribute deadAffinitySlotPresent : Boolean = false;
  }

  part def CanonicalSessionDagPersistence {
    doc /* Fail-closed multi-branch session-DAG disk loader accepting strictly
           envelope-sealed canonical v2 multi-branch records and rejecting legacy
           single-branch v1 snapshot payloads. */
    attribute canonicalEnvelopeFormatVersion : Integer = 2;
    attribute acceptLegacySingleBranchV1 : Boolean = false;
    attribute requireFieldBoundCutSeal : Boolean = true;
  }

  part def UnifiedAtomicLifecycleClusterTimelineContext {
    part nativeLifecycle : NativeEmmuSingleSourceAtomicLifecycle;
    part clusterPlacement : CanonicalClusterPlacementState;
    part sessionDagPersistence : CanonicalSessionDagPersistence;
  }
}

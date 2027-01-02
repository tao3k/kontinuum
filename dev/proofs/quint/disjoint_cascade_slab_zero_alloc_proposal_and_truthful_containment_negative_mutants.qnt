// Red-Blue Model for Disjoint Cascade Slab Ownership, Zero-Alloc Speculative
// Proposal Contracts, and Truthful Fail-Closed Byzantine Transport Containment.
//
// Positive model (`stepPos`) satisfies `InvSafe` across all traces.
// Five negative mutants (`stepMut1..stepMut5`) each re-introduce one excised
// legacy shackle and must be caught by `InvSafe`.

module disjoint_cascade_slab_zero_alloc_proposal_and_truthful_containment_negative_mutants {

  var fanoutActiveWorkers: int
  var activePrivateSlabs: int
  var slabCollisions: int
  var proposalCalls: int
  var consCellAllocs: int
  var legacyProposeSlotHits: int
  var truthfulContainments: int
  var transportFaultsPropagated: int
  var falsifiedMtlsDisconnected: int
  var falsifiedQuorumContained: int
  var falsifiedMetaGovContained: int
  var stepCount: int

  action init = all {
    fanoutActiveWorkers' = 0,
    activePrivateSlabs' = 0,
    slabCollisions' = 0,
    proposalCalls' = 0,
    consCellAllocs' = 0,
    legacyProposeSlotHits' = 0,
    truthfulContainments' = 0,
    transportFaultsPropagated' = 0,
    falsifiedMtlsDisconnected' = 0,
    falsifiedQuorumContained' = 0,
    falsifiedMetaGovContained' = 0,
    stepCount' = 0,
  }

  val InvSafe: bool = and {
    slabCollisions == 0,
    consCellAllocs == 0,
    legacyProposeSlotHits == 0,
    falsifiedMtlsDisconnected == 0,
    falsifiedQuorumContained == 0,
    falsifiedMetaGovContained == 0,
  }

  // Positive: fanout uses pool slabs 0..W-1 while single-request uses caller-owned private slab.
  action actDisjointCascadePropose = all {
    stepCount < 26,
    fanoutActiveWorkers' = 4,
    activePrivateSlabs' = activePrivateSlabs + 1,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Positive: suffix-drafter-propose-into! / latent-propagator-propose-into! allocates 0 cons cells.
  action actZeroAllocProposeInto = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls + 1,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Positive: healthy or already-disconnected peer disconnect completes truthfully.
  action actByzantineContainHealthy = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments + 1,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Positive: faulted transport propagates fail-closed without emitting falsified containment flags.
  action actByzantineContainTransportFaultFailClosed = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated + 1,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  action actIdle = all {
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount,
  }

  action stepPos = any {
    actDisjointCascadePropose,
    actZeroAllocProposeInto,
    actByzantineContainHealthy,
    actByzantineContainTransportFaultFailClosed,
    actIdle,
  }

  // Mutant 1: legacy `spec-cascade-propose-drafts!` aliases worker slab 0 concurrently with fanout.
  action actMut1LegacySlab0Alias = all {
    stepCount < 26,
    fanoutActiveWorkers' = 4,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions + 1,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Mutant 2: legacy list-returning `propose` wrapper allocates cons cells & exposes duplicate POO slot.
  action actMut2LegacyConsListPropose = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls + 1,
    consCellAllocs' = consCellAllocs + 4,
    legacyProposeSlotHits' = legacyProposeSlotHits + 1,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Mutant 3: speculative-mesh `with-catch void` swallows disconnect fault and falsifies `mtls_disconnected`.
  action actMut3SilentSwallowSpecMesh = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected + 1,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Mutant 4: epoch-quorum-consensus `with-catch (lambda (_e) #f)` falsifies `byzantine_contained`.
  action actMut4SilentSwallowQuorum = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained + 1,
    falsifiedMetaGovContained' = falsifiedMetaGovContained,
    stepCount' = stepCount + 1,
  }

  // Mutant 5: federation-meta-governance `(try ... (catch (_e) #f))` falsifies peer containment count.
  action actMut5SilentSwallowMetaGov = all {
    stepCount < 26,
    fanoutActiveWorkers' = fanoutActiveWorkers,
    activePrivateSlabs' = activePrivateSlabs,
    slabCollisions' = slabCollisions,
    proposalCalls' = proposalCalls,
    consCellAllocs' = consCellAllocs,
    legacyProposeSlotHits' = legacyProposeSlotHits,
    truthfulContainments' = truthfulContainments,
    transportFaultsPropagated' = transportFaultsPropagated,
    falsifiedMtlsDisconnected' = falsifiedMtlsDisconnected,
    falsifiedQuorumContained' = falsifiedQuorumContained,
    falsifiedMetaGovContained' = falsifiedMetaGovContained + 1,
    stepCount' = stepCount + 1,
  }

  action stepMut1 = any { stepPos, actMut1LegacySlab0Alias }
  action stepMut2 = any { stepPos, actMut2LegacyConsListPropose }
  action stepMut3 = any { stepPos, actMut3SilentSwallowSpecMesh }
  action stepMut4 = any { stepPos, actMut4SilentSwallowQuorum }
  action stepMut5 = any { stepPos, actMut5SilentSwallowMetaGov }
}

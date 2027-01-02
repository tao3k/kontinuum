package DisjointCascadeSlabZeroAllocProposalTruthfulContainment {
  private import ScalarValues::*;

  part def CascadeWorkerSlabContract {
    attribute explicitCallerOwned : Boolean = true;
    attribute sharedGlobalSlabZeroAllowed : Boolean = false;
    attribute disjointFromFanoutWorkers : Boolean = true;
  }

  part def ZeroAllocSpeculativeProposalContract {
    attribute suffixProposeIntoSoleLinearApi : Boolean = true;
    attribute latentProposeIntoSoleLinearApi : Boolean = true;
    attribute legacyConsListWrappersExcised : Boolean = true;
    attribute consCellsAllocatedPerStep : Integer = 0;
  }

  part def TruthfulByzantineContainmentContract {
    attribute speculativeMeshFailClosed : Boolean = true;
    attribute epochQuorumFailClosed : Boolean = true;
    attribute federationMetaGovFailClosed : Boolean = true;
    attribute silentDisconnectSwallowAllowed : Boolean = false;
  }

  part def DisjointCascadeProposalContainmentArchitecture {
    part cascadeSlab : CascadeWorkerSlabContract;
    part zeroAllocProposal : ZeroAllocSpeculativeProposalContract;
    part truthfulContainment : TruthfulByzantineContainmentContract;
  }

  requirement def DisjointCascadeSlabOwnershipReq {
    doc /* Every direct single-request speculative cascade invocation must supply an explicit caller-owned cascade-worker-slab disjoint from fanout worker pool slab zero. */
  }

  requirement def ZeroAllocLinearProposalAuthorityReq {
    doc /* Suffix automaton and latent micro-propagator linear draft proposals must execute exclusively through zero-allocation s32vector propose-into! contracts with no legacy cons-list wrappers or duplicate POO slots. */
  }

  requirement def TruthfulByzantineTransportContainmentReq {
    doc /* Byzantine peer quarantine and equivocation containment across speculative-mesh, epoch-quorum-consensus, and federation-meta-governance must never silently swallow EnsembleWireTransport disconnect faults or emit falsified disconnect/containment flags. */
  }
}

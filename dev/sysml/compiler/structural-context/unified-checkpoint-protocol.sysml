// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Unified Inference Checkpoint Protocol
// (`dev/sysml/unified-checkpoint-protocol.sysml`).
//
// Jointly specifies the single logical recovery boundary uniting:
//   (continuation prompt tag, KV/MLA/SSM materialized cursor + pending token,
//    Byte-DFA state, sampler/RNG state, fact revision + generation + producer digest,
//    monotonic committed output cursor + external receipt boundary).

package KontinuumUnifiedCheckpointProtocol {
  private import ScalarValues::*;

  part def ContinuationControlBoundary {
    attribute branchId : String;
    attribute incarnation : Integer;
    attribute generation : Integer;
    attribute oneshotClaimed : Boolean;
    attribute revoked : Boolean;
  }

  part def ModelRecurrentStateBoundary {
    attribute stateKind : String; // paged-kv | mla-latent | ssm-snapshot
    attribute materializedKvPos : Integer;
    attribute pendingInputTok : Integer;
    attribute prefixBlockCount : Integer;
    attribute cowDataCopiedBytes : Integer;
    attribute metadataForkOps : Integer;
  }

  part def ParserSamplerBoundary {
    attribute dfaState : Integer;
    attribute samplerSeed : Integer;
    attribute samplerStep : Integer;
    attribute custodyMode : String; // audit-0ulp | fast-commodity
  }

  part def FactAndOutputBoundary {
    attribute factRevision : Integer;
    attribute producerDigest : String;
    attribute committedOutputPos : Integer;
    attribute externalReceiptCount : Integer;
    attribute structuralValid : Boolean;
    attribute semanticValid : Boolean;
  }

  part def UnifiedCheckpointRuntime {
    part control : ContinuationControlBoundary;
    part recurrent : ModelRecurrentStateBoundary;
    part decoder : ParserSamplerBoundary;
    part publication : FactAndOutputBoundary;
  }

  requirement def ReqUnifiedCheckpointBoundary {
    doc /* Capture and restore MUST bind continuation, KV/SSM cursor + pending token,
         * Byte-DFA state, sampler/RNG state, fact revision/generation, and committed
         * output cursor at one coherent logical cut. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqMonotonicOutputAndExternalReceipts {
    doc /* Rollback MUST NEVER retract committedOutputPos or erase externalReceiptCount;
         * external side effects remain outside rollback extent and use idempotent receipts. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqSeparateStructuralAndSemanticCommit {
    doc /* Byte-DFA structural validity MUST NOT alone authorize commit; domain/semantic
         * validation and live (generation, factRevision, producerDigest) checks MUST pass. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqHonestCowMetadataComplexity {
    doc /* Prefix fork copies 0 KV tensor bytes while performing O(prefix_blocks) block-ID
         * and refcount metadata operations (matching csrc/core/arena.c:kont_seq_fork_prefix). */
    attribute admitted : Boolean = true;
  }

  part unifiedCheckpointSystem : UnifiedCheckpointRuntime;
  requirement reqBoundary : ReqUnifiedCheckpointBoundary;
  requirement reqMonotonic : ReqMonotonicOutputAndExternalReceipts;
  requirement reqCommitSep : ReqSeparateStructuralAndSemanticCommit;
  requirement reqCowCost : ReqHonestCowMetadataComplexity;
}

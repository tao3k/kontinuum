// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Portable Cross-Node Unified Checkpoint Migration
// & Semantic Repair (`dev/sysml/compiler/structural-context/portable-checkpoint-migration.sysml`).

package KontinuumPortableCheckpointMigration {
  private import ScalarValues::*;

  part def PortableCheckpointDescriptor {
    attribute protocol : String = "portable-unified-checkpoint-v1";
    attribute materializedKvPos : Integer;
    attribute pendingInputTok : Integer;
    attribute dfaState : Integer;
    attribute custodyMode : String; // "audit-0ulp" | "fast-commodity"
    attribute producerDigest : String;
    attribute factRevision : Integer;
    attribute generation : Integer;
    attribute committedOutputPos : Integer;
    attribute externalReceiptCount : Integer;
    attribute diskPersistedBlocks : Integer;
  }

  part def MigrationTargetShard {
    attribute requires0ULP : Boolean;
    attribute hydratedBlocks : Integer;
    attribute tailReplayedTokens : Integer;
    attribute tokensPerBlock : Integer = 16;
    attribute liveCowSlabsAfter : Integer;
  }

  part def CrossNodeRepairMigration {
    part descriptor : PortableCheckpointDescriptor;
    part destination : MigrationTargetShard;
  }

  requirement def ReqFailClosedBoundaryValidation {
    doc /* Destination shard MUST validate custody non-downgrade, producerDigest,
         * committedOutputPos <= materializedKvPos, monotonic externalReceiptCount,
         * and fresh generation on fact change BEFORE allocating any HBM slab. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqBoundedTailReplayAfterTier3Hydration {
    doc /* After hydrating `floor(materializedKvPos / tokensPerBlock)` verified full
         * blocks of prompt + accepted generated prefix from custody-isolated Tier-3
         * disk, destination replays strictly `materializedKvPos mod tokensPerBlock < tokensPerBlock`
         * tail tokens and jumps directly to `descriptor.dfaState`. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqMigratedCommitSeparatesSyntaxAndSemantics {
    doc /* Cross-node resumed semantic repair MUST independently verify Byte-DFA
         * structural validity and domain semantic validity before commit, and drain
         * all temporary COW slabs (`liveCowSlabsAfter == slabsBefore`). */
    attribute admitted : Boolean = true;
  }

  part migrationSystem : CrossNodeRepairMigration;
  requirement reqValidate : ReqFailClosedBoundaryValidation;
  requirement reqTailBound : ReqBoundedTailReplayAfterTier3Hydration;
  requirement reqCommitSep : ReqMigratedCommitSeparatesSyntaxAndSemantics;
}

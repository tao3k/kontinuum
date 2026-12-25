// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-20 (ADR-0210, Ceiling VII): Confluent Non-Autoregressive Proof-Carrying
// AST & Graph-IR Diff Morphism Still-Slab Engine (`std/algorithms/graph-diff-morphism.ss`).

package GraphDiffMorphismStillSlabSeqlock {
  private import ScalarValues::*;

  requirement def ConfluentTargetConeRequirement {
    attribute maxWaveOps : Integer = 16;
    attribute tornCommitsBound : Integer = 0;
  }

  requirement def AtomicStagedSeqlockRequirement {
    attribute seqlockEvenQuiescent : Boolean = true;
    attribute zeroAllocHotPath : Boolean = true;
  }

  requirement def BoundedRetryFallbackRequirement {
    attribute maxConsecutiveRetries : Integer = 2;
    attribute minTokensPerOp : Integer = 8;
  }

  requirement def ExactUndoAntiReplayRequirement {
    attribute monotonicEpochAdvance : Boolean = true;
    attribute zeroStaleReplay : Boolean = true;
  }

  requirement def CrossEngineCoherenceRequirement {
    attribute fencesCollapseCones : Boolean = true;
    attribute publishesByzantineMeshProof : Boolean = true;
    attribute recordsReversibleCheckpoint : Boolean = true;
  }

  part def GraphDiffMorphismEnginePart {
    attribute defaultNodeCap : Integer = 4096;
    attribute maxWaveOps : Integer = 16;
    attribute minTokensPerOp : Integer = 8;
    attribute maxRetries : Integer = 2;
    attribute auditCachelineBytes : Integer = 128;
    attribute explicitFfiBindings : Integer = 0;
    attribute rawJsonStrings : Integer = 0;
    attribute stdAnyCount : Integer = 0;

    requirement reqGdm1 : ConfluentTargetConeRequirement;
    requirement reqGdm2 : AtomicStagedSeqlockRequirement;
    requirement reqGdm3 : BoundedRetryFallbackRequirement;
    requirement reqGdm4 : ExactUndoAntiReplayRequirement;
    requirement reqGdm5 : CrossEngineCoherenceRequirement;
  }

  part graphDiffMorphismEngine : GraphDiffMorphismEnginePart;

  verification def VerifyConfluentTargetCone {
    subject eng : GraphDiffMorphismEnginePart;
    objective {
      verify graphDiffMorphismEngine.reqGdm1;
    }
  }

  verification def VerifyAtomicStagedSeqlock {
    subject eng : GraphDiffMorphismEnginePart;
    objective {
      verify graphDiffMorphismEngine.reqGdm2;
    }
  }

  verification def VerifyBoundedRetryFallback {
    subject eng : GraphDiffMorphismEnginePart;
    objective {
      verify graphDiffMorphismEngine.reqGdm3;
    }
  }

  verification def VerifyExactUndoAntiReplay {
    subject eng : GraphDiffMorphismEnginePart;
    objective {
      verify graphDiffMorphismEngine.reqGdm4;
    }
  }

  verification def VerifyCrossEngineCoherence {
    subject eng : GraphDiffMorphismEnginePart;
    objective {
      verify graphDiffMorphismEngine.reqGdm5;
    }
  }
}

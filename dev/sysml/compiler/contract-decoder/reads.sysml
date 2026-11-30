// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ClauseReads {
    item def ForcedTokenStep {
        doc /* The original actor wait binds model, numerical policy, tokenizer, root and dependency versions. The shadow cursor also identifies the previous input ID, parser checkpoint and position. Include every eligible ID, even aliases with the same bytes. */
        attribute wait : Integer; attribute position : Integer; attribute parser : Integer;
        attribute inputId : Integer; attribute outputId : Integer; attribute successor : Integer;
        attribute purePreview : Boolean; attribute complete : Boolean; attribute count : Integer;
        attribute atCut : Boolean; attribute stopAfter : Boolean;
    }
    calc def ValidForcedSteps {
        in steps : ForcedTokenStep[0..*] ordered nonunique;
        in wait : Integer; in start : Integer; in parser : Integer; in lastInput : Integer;
        return : Boolean;
        attribute n : Integer = steps->SequenceFunctions::size();
        n > 0 and start >= 0 and (1..n)->ControlFunctions::forAll { in i : Integer;
            item f : ForcedTokenStep = steps#(i);
            f.wait == wait and f.position == start+i-1 and f.purePreview and f.complete and f.count == 1 and
                f.outputId >= 0 and (not f.atCut or f.stopAfter) and (i == n or not f.stopAfter) and
                (if i == 1 ? (f.inputId == lastInput and f.parser == parser)
                 else (f.inputId == steps#(i-1).outputId and f.parser == steps#(i-1).successor))
        }
    }
    private import ScalarValues::*;
    private import GraphIrSnapshots::*;
    private import SequenceFunctions::size;
    private import ControlFunctions::forAll;

    item def DependencyFootprint {
        item sourceVersion : GraphSnapshot;
        item readKeys[0..*];
        item relationQueries[0..*]; // includes empty answers and membership predicates
        item observedInputs[0..*];  // exact model inputs, decoder choices and contract observations
    }
    calc def AdoptStructuredMask {
        doc /* All receipts must match the same branch incarnation, attempt, predecessor step, plan, tokenizer, LR state and POO snapshot. Count distinct owned word ranges. Bits outside the vocabulary and disabled token IDs remain masked. */
        in sameBinding : Boolean; in doneDistinct : Integer; in required : Integer;
        return : Boolean;
        sameBinding and required > 0 and doneDistinct == required
    }
    calc def RequiredShardFlags {
        in shards : Integer; return : Integer;
        if shards <= 0 ? 0 else 2*RequiredShardFlags(shards-1)+1
    }
    calc def AcquiredShardMask {
        doc /* For this seven-worker budget each shard owns one bit in the scoped fixnum. Its release OR follows its final payload write. The owner checks one acquire observation before reading any payload. */
        in observedFlags : Integer; in shards : Integer; in releaseAcquireQualified : Boolean;
        return : Boolean;
        shards >= 1 and shards <= 7 and releaseAcquireQualified and observedFlags == RequiredShardFlags(shards)
    }
    item def MaskDependencies {
        doc /* lrState interns the complete frozen incremental checkpoint, including detokenizer context, pending lexical bytes and parser stack. Equal token positions can have different checkpoints. */
        attribute tokenizerRevision : Integer;
        attribute emissionContext : Integer;
        attribute grammarRevision : Integer;
        attribute lrState : Integer;
        attribute factRevision : Integer;
    }
    enum def TerminalGuardForm { enum twoWholeClasses; enum perToken; }
    item def TerminalGuardPlan {
        doc /* twoWholeClasses lowers finish(q,id) to enable[class(q,id)] followed by a total branch-local checkpoint constructor. Tables retain distinct original IDs including byte aliases. Fact reads inside the byte transition belong to the syntax view. */
        attribute form : TerminalGuardForm; attribute terminalProgram : Integer;
        attribute orderedClasses : Integer;
    }
    item def ForecastMaskSupport {
        doc /* The bound view names the immutable original-ID postings, tokenizer/emission policy, content domain and grammar/fact reads. acceptedClasses is computed from the outgoing edges of this private parser checkpoint. Each accepted ID still advances its own checkpoint. */
        attribute postingsView : Integer;
        attribute checkpoint : Integer;
        attribute acceptedClasses : Integer[0..*] ordered;
        attribute complete : Boolean;
    }
    calc def CanShareSyntax {
        doc /* The compiler supplies complete immutable byte-transition reads within the admitted sharing domain. domainView includes physical ID coverage and content/control classification. byteReads includes any POO fact consulted inside a transition. Each consumer applies its own terminal checks to the original ID and reached state. */
        in item a : MaskDependencies; in item b : MaskDependencies;
        in domainA : Integer; in domainB : Integer; in byteReadsA : Integer; in byteReadsB : Integer;
        in complete : Boolean; return : Boolean;
        complete and domainA == domainB and byteReadsA == byteReadsB and
            a.tokenizerRevision == b.tokenizerRevision and a.emissionContext == b.emissionContext and
            a.grammarRevision == b.grammarRevision and a.lrState == b.lrState
    }
    item def TokenPieceReview {
        doc /* A qualified reviewer starts at predecessor, consumes the exact byte spelling in this tokenizer context and checks the original token ID against the POO snapshot. The successor can carry a partial lexeme. permitsCut belongs to the streaming contract. */
        attribute tokenId : Integer; attribute predecessor : Integer; attribute successor : Integer;
        attribute emitted : Integer[0..*] ordered nonunique;
        attribute completePieceAccepted : Boolean; attribute permitsCut : Boolean;
    }
    calc def SamePieceInput {
        in item review : TokenPieceReview; in retainedToken : Integer; in predecessor : Integer;
        return : Boolean;
        review.tokenId == retainedToken and review.predecessor == predecessor
    }
    calc def CanStagePiece {
        in item review : TokenPieceReview; in stagedBytes : Integer; in payloadLimit : Integer; in atCut : Boolean;
        return : Boolean;
        review.completePieceAccepted and (not atCut or review.permitsCut) and
            review.emitted->forAll { in octet : Integer; octet >= 0 and octet < 256 } and
            stagedBytes >= 0 and stagedBytes + review.emitted->size() <= payloadLimit
    }
    calc def SameMaskDependencies {
        in item issued : MaskDependencies; in item current : MaskDependencies;
        return : Boolean;
        issued.tokenizerRevision == current.tokenizerRevision and issued.emissionContext == current.emissionContext and
            issued.grammarRevision == current.grammarRevision and
            issued.lrState == current.lrState and issued.factRevision == current.factRevision
    }
    calc def UsableGreedyMask {
        doc /* The qualified shard traversal sets exactly the eligible IDs in each owned word, including interior holes and final-word padding. Missing an eligible ID can change the greedy winner. */
        in words : Integer; in physicalRows : Integer; in allowedCount : Integer;
        in allBitsEligible : Boolean; in allEligiblePresent : Boolean;
        return : Boolean;
        physicalRows > 0 and 64*(words-1) < physicalRows and physicalRows <= 64*words and
            allowedCount > 0 and allowedCount <= physicalRows and allBitsEligible and allEligiblePresent
    }
}

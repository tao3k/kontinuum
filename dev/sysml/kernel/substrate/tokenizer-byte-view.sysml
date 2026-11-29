// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package TokenizerByteView {
    private import ScalarValues::*;
    private import InferenceRegion::LoadedModelBinding;
    private import InferenceRegion::SameLoadedModel;

    item def PromptEncodeJob {
        doc /* inputId resolves the exact length-delimited request bytes. policyId binds the input template, normalization, segmentation, special tokens and empty-input policy. leaseId identifies this invocation's mutable storage generation. */
        item model : LoadedModelBinding;
        attribute inputId : Integer; attribute policyId : Integer;
        attribute rowId : Integer; attribute incarnation : Integer; attribute leaseId : Integer;
    }
    calc def SameEncodeJob {
        in item issued : PromptEncodeJob; in item current : PromptEncodeJob;
        return : Boolean;
        SameLoadedModel(issued.model,current.model) and issued.inputId == current.inputId and
            issued.policyId == current.policyId and issued.rowId == current.rowId and
            issued.incarnation == current.incarnation and issued.leaseId == current.leaseId
    }
    item def FrozenPrompt {
        item origin : PromptEncodeJob;
        attribute ids : Integer[1..*] ordered nonunique;
    }
    item def MergeRank {
        attribute priority : Integer; attribute leftId : Integer; attribute rightId : Integer;
        attribute outputId : Integer;
    }
    calc def CanResumePlainChunk {
        doc /* The plugin owns the immutable cut. Check exact loaded rank and byte-ID maps, input policy and offset-zero normalized bytes of this independently segmented ordinary unit. Frozen emitted IDs and one pending-left flag per rank travel together. Only the real end of the unit flushes those flags. Interned identities resolve exact immutable contents. */
        in qualifiedRanks : Boolean; in exactImageAndPolicy : Boolean; in canonicalPlainUnit : Boolean;
        in samePrefixBytes : Boolean; in cutFromProducer : Boolean; in rankCount : Integer; in flags : Integer;
        return : Boolean;
        qualifiedRanks and exactImageAndPolicy and canonicalPlainUnit and samePrefixBytes and
            cutFromProducer and rankCount >= 0 and flags == rankCount
    }
    private calc def SameCarryFrom {
        in a : Boolean[0..*] ordered nonunique; in b : Boolean[0..*] ordered nonunique;
        in i : Integer; return : Boolean;
        if i > a->SequenceFunctions::size() ? true
        else if a#(i) != b#(i) ? false else SameCarryFrom(a,b,i+1)
    }
    calc def CanRestartNativeMerge {
        doc /* The family producer tests a bounded number of suffixes of the normalized source at load-matched rank semantics. Store a certified seed once. The branch can then call the ordinary native merge on seed plus suffix and prepend just the settled IDs. */
        in qualifiedCut : Boolean; in seedEmitted : Integer;
        in stemCarry : Boolean[0..*] ordered nonunique; in seedCarry : Boolean[0..*] ordered nonunique;
        return : Boolean;
        if not qualifiedCut or seedEmitted != 0 or stemCarry->SequenceFunctions::size() != seedCarry->SequenceFunctions::size()
            ? false else SameCarryFrom(stemCarry,seedCarry,1)
    }
    calc def CompletePromptVector {
        doc /* Provider qualification covers every admitted input at this binding. A completed vector includes the declared seed for any admitted empty result. A short buffer, error or unsupported input cannot attest completeness. */
        in canonicalProvider : Boolean; in complete : Boolean; in exclusiveThroughFreeze : Boolean;
        in tokenCount : Integer;
        return : Boolean;
        canonicalProvider and complete and exclusiveThroughFreeze and tokenCount > 0
    }

    item def TokenizerImage {
        doc /* Immutable prepared image. The plugin binds emissionContext to its decoder specialization. storageGeneration distinguishes allocation lifetimes even if a table is reloaded at the same address. */
        attribute revision : Integer; attribute emissionContext : Integer; attribute storageGeneration : Integer;
        attribute physicalRows : Integer;
    }
    calc def SpanFits {
        in offset : Integer; in count : Integer; in capacity : Integer;
        return : Boolean;
        offset >= 0 and offset <= capacity and count >= 0 and count <= capacity-offset
    }
    calc def CanBindImage {
        doc /* Compare every slot with the independent normalized artifact, including presence, content/control policy, length and bytes. A malformed span or an unsupported decoding stage declines the binding. */
        in item image : TokenizerImage; in revision : Integer; in contextKey : Integer; in rows : Integer;
        in exactSlotCoverage : Boolean;
        return : Boolean;
        exactSlotCoverage and rows > 0 and rows == image.physicalRows and
            image.revision == revision and image.emissionContext == contextKey
    }
    calc def LegacyTextExact {
        doc /* Conditions for the inspected Gambit native-char string followed by ordinary UTF-8 encoding of its Scheme characters. The supplied presence and length must come from independent metadata. */
        in mappedContent : Boolean; in storedLength : Integer; in nativeCharCount : Integer; in allAscii : Boolean;
        return : Boolean;
        mappedContent and storedLength >= 0 and storedLength == nativeCharCount and allAscii
    }
    calc def CanReclaimImage {
        in isCurrent : Boolean; in outstandingScopes : Integer;
        return : Boolean;
        not isCurrent and outstandingScopes == 0
    }
}

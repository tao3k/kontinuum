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

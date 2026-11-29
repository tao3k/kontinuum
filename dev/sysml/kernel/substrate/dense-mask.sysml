// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package MetalDenseMask {
    private import ScalarValues::*;
    private import MetalRetirement::MetalSubmissionKey;

    item def DenseSlotBinding {
        item submission : MetalSubmissionKey;
        attribute wordsResource : Integer; attribute flagsResource : Integer;
        attribute wordsBytes : Integer; attribute flagsBytes : Integer;
        attribute strideWords : Integer; attribute vocabRows : Integer;
        attribute sharedStorage : Boolean; attribute exclusiveUntilRetirement : Boolean;
    }
    calc def DenseSlotFits {
        doc /* Dense MSL uses uint row-base products and INT_MAX as an empty-lane index. Allocation success and the lengths of the buffers actually bound to the encoder are supplied by the substrate. */
        in rows : Integer; in vocab : Integer; in strideWords : Integer;
        in wordsBytes : Integer; in flagsBytes : Integer;
        return : Boolean;
        rows > 0 and rows <= 4294967295 and vocab > 0 and vocab <= 2147483647 and
            strideWords > 0 and (strideWords-1)*64 < vocab and vocab <= strideWords*64 and
            (rows-1)*strideWords <= 4294967295 and (rows-1)*vocab <= 4294967295 and
            rows*strideWords*8 <= wordsBytes and rows*4 <= flagsBytes
    }
    calc def DenseCopyFits {
        in ordinal : Integer; in rows : Integer; in strideWords : Integer;
        in sourceWords : Integer; in destinationWord : Integer; in copiedWords : Integer;
        in hasMask : Boolean;
        return : Boolean;
        ordinal >= 0 and ordinal < rows and strideWords > 0 and sourceWords >= strideWords and
            destinationWord == ordinal*strideWords and copiedWords == strideWords and hasMask
    }
    item def MaskPreparationKey {
        doc /* Exclusive CPU write lease obtained before the batch is ready. The generation changes after all CPU borrows drain. Submit epochs belong to the queue and are allocated at commit. */
        attribute queueInstance : Integer; attribute slotId : Integer; attribute generation : Integer;
        attribute wordsResource : Integer; attribute flagsResource : Integer;
    }
    calc def SamePreparation {
        in item issued : MaskPreparationKey; in item held : MaskPreparationKey;
        return : Boolean;
        issued.queueInstance == held.queueInstance and issued.slotId == held.slotId and issued.generation == held.generation and
            issued.wordsResource == held.wordsResource and issued.flagsResource == held.flagsResource
    }
    calc def CanTransferPreparation {
        in item held : MaskPreparationKey; in item image : DenseSlotBinding; in lastCommitted : Integer;
        return : Boolean;
        held.queueInstance == image.submission.queueInstance and held.slotId == image.submission.slotId and
            image.submission.submitEpoch == lastCommitted+1 and held.wordsResource == image.wordsResource and
            held.flagsResource == image.flagsResource and image.wordsResource != image.flagsResource and
            image.sharedStorage and image.exclusiveUntilRetirement
    }
    calc def ClippedWord {
        in j : Integer; in width : Integer; return : Integer;
        if j < width ? j else width
    }
    calc def CompleteShardRanges {
        in ordinal : Integer; in width : Integer; in span : Integer;
        in firstWords : Integer[1..*] ordered nonunique; in stored : Integer[1..*] ordered nonunique;
        return : Boolean;
        attribute n : Integer = firstWords->SequenceFunctions::size();
        ordinal >= 0 and width > 0 and span > 0 and (span-1)*n < width and width <= span*n and
            stored->SequenceFunctions::size() == n and (1..n)->ControlFunctions::forAll { in i : Integer;
                firstWords#(i) == ordinal*width + ClippedWord((i-1)*span,width) and
                stored#(i) == ClippedWord(i*span,width)-ClippedWord((i-1)*span,width)
            }
    }
}

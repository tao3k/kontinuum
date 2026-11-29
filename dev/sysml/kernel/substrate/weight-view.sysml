// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProjectionWeightView {
    private import ScalarValues::*;
    private import InferenceRegion::ProjectionWeight;
    enum def WeightPacking { enum split32; enum scaleFirst32; enum pluginLayout; }
    item def MatrixView {
        doc /* The format plugin interns descriptorId over layout, tensor, dimensions and subrange. The retained resource and generation identify the actual device bytes. capacity and addressLimit are exclusive ends in resource coordinates. */
        attribute descriptorId : Integer; attribute weightsId : Integer; attribute tensorId : Integer;
        attribute allocationId : Integer; attribute generation : Integer;
        attribute packing : WeightPacking; attribute rows : Integer; attribute columns : Integer;
        attribute blocksPerRow : Integer; attribute baseBytes : Integer; attribute extentBytes : Integer;
        attribute capacity : Integer; attribute addressLimit : Integer;
    }
    item def ReadQualification {
        doc /* Produced for a bound reader. sourceBytesExact relates the independent normalized source to the retained bytes. addressLaw covers every logical coordinate and proves the actual ABI reader interprets this descriptor, including endianness and scale offsets. */
        attribute descriptorId : Integer; attribute allocationId : Integer; attribute generation : Integer;
        attribute weightsId : Integer; attribute binaryId : Integer; attribute decodeId : Integer;
        doc /* referenceDecodeId binds the source policy. usedPairsExact establishes equality of decoded words for every pair of code and scale bits present in this image. The binary's reduction still needs independent qualification. */
        attribute referenceDecodeId : Integer; attribute usedPairsExact : Boolean;
        attribute sourceBytesExact : Boolean; attribute addressLaw : Boolean;
    }
    calc def ReadableProjection {
        in item source : ProjectionWeight; in item matrix : MatrixView; in item proof : ReadQualification;
        in weights : Integer; in binary : Integer; in immutableUntilRetired : Boolean;
        return : Boolean;
        source.tensorId == matrix.tensorId and source.rows == matrix.rows and source.columns == matrix.columns and
            matrix.rows > 0 and matrix.columns > 0 and matrix.weightsId == weights and proof.weightsId == weights and
            proof.binaryId == binary and proof.referenceDecodeId == source.decodeId and
            (proof.decodeId == source.decodeId or proof.usedPairsExact) and proof.descriptorId == matrix.descriptorId and
            proof.allocationId == matrix.allocationId and proof.generation == matrix.generation and
            matrix.baseBytes >= 0 and matrix.extentBytes > 0 and matrix.baseBytes+matrix.extentBytes <= matrix.capacity and
            matrix.baseBytes+matrix.extentBytes <= matrix.addressLimit and
            (matrix.packing == WeightPacking::pluginLayout or
                (matrix.blocksPerRow > 0 and matrix.columns == 32*matrix.blocksPerRow and
                 matrix.extentBytes == 18*matrix.rows*matrix.blocksPerRow and
                 (matrix.packing != WeightPacking::split32 or matrix.baseBytes%16 == 0))) and
            proof.addressLaw and proof.sourceBytesExact and immutableUntilRetired
    }
}

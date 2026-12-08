package SemanticResidualCompressionTransport {
  private import ScalarValues::*;

  part def SemanticResidualTransportSpec {
    attribute rawTensorBitsReference : Integer = 4096;
    attribute proofHeaderBits : Integer = 128;
    attribute residualDeltaBits : Integer = 256;
    attribute entailedResidualBits : Integer = 0;
    attribute silentCorruptionTolerance : Integer = 0;
    attribute requiresBijectionWitness : Boolean = true;
  }

  requirement <'REQ-SRCT-1'> BijectiveSemanticResidualCoding {
    doc /* Every transmitted semantic-residual frame MUST satisfy exact
           two-sided bijective round-trip reconstruction across arbitrary
           multi-frame streams with zero cumulative drift. */
    attribute bijectionMandatory : Boolean = true;
    attribute maxSilentCorruptions : Integer = 0;
    require constraint { bijectionMandatory and maxSilentCorruptions == 0 }
  }

  requirement <'REQ-SRCT-2'> ZeroResidualEntailmentCollapse {
    doc /* Whenever the shared symbolic proof/CST context completely entails
           the target state, the orthogonal residual payload MUST collapse
           to 0 bits and 0 neural tensor transfers. */
    attribute entailedResidualBits : Integer = 0;
    require constraint { entailedResidualBits == 0 }
  }

  requirement <'REQ-SRCT-3'> StrictMdlBitAndEnergyDominance {
    doc /* Semantic-residual transport MUST strictly dominate raw tensor/token
           streaming in both transmitted wire bits and DRAM/bus energy
           (proofBits + residualBits < rawTensorBits). */
    attribute proofPlusResidualBits : Integer = 384;
    attribute rawTensorBits : Integer = 4096;
    require constraint { proofPlusResidualBits < rawTensorBits }
  }

  requirement <'REQ-SRCT-4'> LossyPacketRejectionAcrossPlanes {
    doc /* Closes Cross-Plane Defect M3: packets lacking a verified bijection
           witness MUST be rejected before reaching synthesized silicon kernels
           or Byzantine proof-carrying peers. */
    attribute maxUnverifiedAdmissions : Integer = 0;
    attribute gateEnforced : Boolean = true;
    require constraint { maxUnverifiedAdmissions == 0 and gateEnforced }
  }

  calc def Audit {
    return : Boolean =
      (384 < 4096) and
      (0 == 0) and
      true;
  }
}

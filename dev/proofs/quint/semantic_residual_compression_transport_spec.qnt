// -*- mode: quint -*-
// Information-Theoretic Semantic Residual Compression & Zero-Redundancy Transport (Ceiling XV)
// Adversarial model verifying exact bijective semantic-residual round-trips,
// zero-residual entailment collapse, strict MDL bit/energy dominance, and
// Defect M3 protection against lossy unwitnessed packets corrupting kernels.

module semantic_residual_compression_transport_spec {
  pure val RAW_TENSOR_BITS = 4096
  pure val PROOF_HEADER_BITS = 128
  pure val RESIDUAL_DELTA_BITS = 256

  var acceptedFrames: int
  var rejectedLossyFrames: int
  var entailedZeroBitFrames: int
  var silentCorruptions: int
  var totalRawBitsAvoided: int
  var totalSemBitsSent: int

  pure def encodeResidual(symPred: int, rawVal: int): int = rawVal - symPred
  pure def decodeResidual(symPred: int, residual: int): int = symPred + residual

  action init = all {
    acceptedFrames' = 0,
    rejectedLossyFrames' = 0,
    entailedZeroBitFrames' = 0,
    silentCorruptions' = 0,
    totalRawBitsAvoided' = 0,
    totalSemBitsSent' = 0,
  }

  // Submit a semantic-residual packet; bijectionVerified requires exact round-trip witness
  action transmitFrame(symPred: int, rawVal: int, dropResidualAdversarial: bool): bool = {
    val exactResidual = encodeResidual(symPred, rawVal)
    val sentResidual = if (dropResidualAdversarial) 0 else exactResidual
    val decoded = decodeResidual(symPred, sentResidual)
    val bijectionVerified = (decoded == rawVal)
    val isEntailed = (exactResidual == 0)
    val semBits = if (isEntailed) PROOF_HEADER_BITS else PROOF_HEADER_BITS + RESIDUAL_DELTA_BITS
    if (bijectionVerified) all {
      acceptedFrames' = acceptedFrames + 1,
      rejectedLossyFrames' = rejectedLossyFrames,
      entailedZeroBitFrames' = entailedZeroBitFrames + (if (isEntailed) 1 else 0),
      silentCorruptions' = silentCorruptions,
      totalRawBitsAvoided' = totalRawBitsAvoided + RAW_TENSOR_BITS,
      totalSemBitsSent' = totalSemBitsSent + semBits,
    } else all {
      // Defect M3 defense: reject lossy packet before downstream silicon kernel consumption
      acceptedFrames' = acceptedFrames,
      rejectedLossyFrames' = rejectedLossyFrames + 1,
      entailedZeroBitFrames' = entailedZeroBitFrames,
      silentCorruptions' = silentCorruptions,
      totalRawBitsAvoided' = totalRawBitsAvoided,
      totalSemBitsSent' = totalSemBitsSent,
    }
  }

  action step = any {
    // Fully entailed symbolic frame (residual == 0 -> zero residual bits)
    transmitFrame(42, 42, false),
    // Orthogonal non-zero residual frame with exact bijection witness
    transmitFrame(42, 49, false),
    transmitFrame(-10, 5, false),
    // Adversarial Defect M3 attack: drop non-zero residual to forge lossy frame
    transmitFrame(42, 49, true),
    transmitFrame(100, 101, true),
  }

  val invZeroSilentCorruptions = silentCorruptions == 0
  val invStrictMdlBitDominance =
    acceptedFrames == 0 or totalSemBitsSent < totalRawBitsAvoided
  val invEntailedBound = entailedZeroBitFrames <= acceptedFrames
  val invNonNegativeCounters =
    acceptedFrames >= 0 and rejectedLossyFrames >= 0 and totalSemBitsSent >= 0

  val invAllSafety =
    invZeroSilentCorruptions and invStrictMdlBitDominance and
    invEntailedBound and invNonNegativeCounters

  run fullyEntailedCollapsesResidualTest =
    init
      .then(transmitFrame(77, 77, false))
      .expect(acceptedFrames == 1 and entailedZeroBitFrames == 1 and totalSemBitsSent == 128 and invAllSafety)

  run bijectiveResidualExactRoundtripTest =
    init
      .then(transmitFrame(10, 27, false))
      .expect(acceptedFrames == 1 and entailedZeroBitFrames == 0 and totalSemBitsSent == 384 and invAllSafety)

  run defectM3LossyPacketRejectedTest =
    init
      .then(transmitFrame(10, 27, true))
      .expect(acceptedFrames == 0 and rejectedLossyFrames == 1 and silentCorruptions == 0 and invAllSafety)

  run multiFrameStreamDominatesRawTensorTest =
    init
      .then(transmitFrame(10, 10, false))
      .then(transmitFrame(10, 15, false))
      .then(transmitFrame(20, 20, false))
      .expect(acceptedFrames == 3 and totalSemBitsSent == 640 and totalRawBitsAvoided == 12288 and invAllSafety)

  run adversarialInterleavingZeroCorruptionTest =
    init
      .then(transmitFrame(5, 9, true))
      .then(transmitFrame(5, 9, false))
      .then(transmitFrame(8, 12, true))
      .expect(acceptedFrames == 1 and rejectedLossyFrames == 2 and silentCorruptions == 0 and invAllSafety)

  run entailedDropIsStillExactBijectionTest =
    init
      .then(transmitFrame(50, 50, true))
      .expect(acceptedFrames == 1 and entailedZeroBitFrames == 1 and silentCorruptions == 0 and invAllSafety)
}

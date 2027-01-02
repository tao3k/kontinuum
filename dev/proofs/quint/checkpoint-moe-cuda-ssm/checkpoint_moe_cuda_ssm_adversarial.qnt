// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Negative-Control Mutant Suite for `checkpoint_moe_cuda_ssm`:
// Each mutant disables exactly one safety guard and proves the corresponding
// invariant catches the defect immediately.

module checkpoint_moe_cuda_ssm_adversarial {
  import checkpoint_moe_cuda_ssm.* from "./checkpoint_moe_cuda_ssm"

  // Mutant 1: Restore a paged-kv checkpoint onto an ssm-snapshot engine without state-kind check
  action bugRestoreCrossStateKind: bool = all {
    ckptExists,
    ckptStateKind != engineStateKind,
    stateMismatchRestored' = true,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    moeFusedEnabled' = moeFusedEnabled,
    moeFusedParityOk' = moeFusedParityOk,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmSmemBytes' = cudaSsmSmemBytes,
    cudaSsmColumnRace' = cudaSsmColumnRace,
    cudaSsmBatchParityOk' = cudaSsmBatchParityOk,
    keepNullRestored' = keepNullRestored,
    outputRetracted' = outputRetracted,
  }

  // Mutant 2: Admit a 'keep restore after COW sequence handle was cleared
  action bugRestoreKeepWithNullSeq: bool = all {
    keepNullRestored' = true,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    moeFusedEnabled' = moeFusedEnabled,
    moeFusedParityOk' = moeFusedParityOk,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmSmemBytes' = cudaSsmSmemBytes,
    cudaSsmColumnRace' = cudaSsmColumnRace,
    cudaSsmBatchParityOk' = cudaSsmBatchParityOk,
    stateMismatchRestored' = stateMismatchRestored,
    outputRetracted' = outputRetracted,
  }

  // Mutant 3: Roll back strictly behind committed output cursor
  action bugRetractCommittedOutput: bool = all {
    outputRetracted' = true,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    moeFusedEnabled' = moeFusedEnabled,
    moeFusedParityOk' = moeFusedParityOk,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmSmemBytes' = cudaSsmSmemBytes,
    cudaSsmColumnRace' = cudaSsmColumnRace,
    cudaSsmBatchParityOk' = cudaSsmBatchParityOk,
    stateMismatchRestored' = stateMismatchRestored,
    keepNullRestored' = keepNullRestored,
  }

  // Mutant 4: Leak previous COW slab when replacing checkpoint without release
  action bugLeakCowSlabOnReplace: bool = all {
    ckptExists,
    not(ckptReleased),
    ckptHasKvSeq,
    liveCowSlabs' = liveCowSlabs + 1,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    moeFusedEnabled' = moeFusedEnabled,
    moeFusedParityOk' = moeFusedParityOk,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmSmemBytes' = cudaSsmSmemBytes,
    cudaSsmColumnRace' = cudaSsmColumnRace,
    cudaSsmBatchParityOk' = cudaSsmBatchParityOk,
    stateMismatchRestored' = stateMismatchRestored,
    keepNullRestored' = keepNullRestored,
    outputRetracted' = outputRetracted,
  }

  // Mutant 5: Fused Metal MoE reduce+RMSNorm uses non-canonical tree order drifting ULP
  action bugFusedMoeRmsNormDrift: bool = all {
    moeFusedParityOk' = false,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    moeFusedEnabled' = moeFusedEnabled,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmSmemBytes' = cudaSsmSmemBytes,
    cudaSsmColumnRace' = cudaSsmColumnRace,
    cudaSsmBatchParityOk' = cudaSsmBatchParityOk,
    stateMismatchRestored' = stateMismatchRestored,
    keepNullRestored' = keepNullRestored,
    outputRetracted' = outputRetracted,
  }

  // Mutant 6: CUDA DeltaNet allocates unbounded SMEM exceeding 48 KiB on oversized d_k/d_v
  action bugCudaSsmSmemOverflow: bool = all {
    cudaSsmSmemBytes' = 65536,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    moeFusedEnabled' = moeFusedEnabled,
    moeFusedParityOk' = moeFusedParityOk,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmColumnRace' = cudaSsmColumnRace,
    cudaSsmBatchParityOk' = cudaSsmBatchParityOk,
    stateMismatchRestored' = stateMismatchRestored,
    keepNullRestored' = keepNullRestored,
    outputRetracted' = outputRetracted,
  }

  // Mutant 7: CUDA DeltaNet shares columns across warps causing write race & batch drift
  action bugCudaSsmColumnWriteRace: bool = all {
    cudaSsmColumnRace' = true,
    cudaSsmBatchParityOk' = false,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = ckptFactRev,
    ckptGen' = ckptGen,
    ckptReceipts' = ckptReceipts,
    ckptReleased' = ckptReleased,
    ckptRevoked' = ckptRevoked,
    liveProducerDigest' = liveProducerDigest,
    liveFactRev' = liveFactRev,
    liveCommittedPos' = liveCommittedPos,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    moeFusedEnabled' = moeFusedEnabled,
    moeFusedParityOk' = moeFusedParityOk,
    moeSavedDispatches' = moeSavedDispatches,
    cudaSsmDv' = cudaSsmDv,
    cudaSsmDk' = cudaSsmDk,
    cudaSsmTg' = cudaSsmTg,
    cudaSsmSmemBytes' = cudaSsmSmemBytes,
    stateMismatchRestored' = stateMismatchRestored,
    keepNullRestored' = keepNullRestored,
    outputRetracted' = outputRetracted,
  }

  run mutantCrossStateKindRestoreCaughtTest =
    init.then(captureCheckpoint(0, 8))
        .then(switchEngineStateKind(0))
        .then(bugRestoreCrossStateKind)
        .expect(not(invNoCrossStateKindRestore))

  run mutantKeepNullSeqRestoreCaughtTest =
    init.then(bugRestoreKeepWithNullSeq)
        .expect(not(invKeepPolicyRequiresLiveSeq))

  run mutantOutputRetractionCaughtTest =
    init.then(bugRetractCommittedOutput)
        .expect(not(invOutputNeverRetracted))

  run mutantCowSlabLeakCaughtTest =
    init.then(captureCheckpoint(0, 8))
        .then(bugLeakCowSlabOnReplace)
        .expect(not(invCowSlabExactConservation))

  run mutantFusedMoeRmsNormDriftCaughtTest =
    init.then(runFusedMetalMoeLayer(4))
        .then(bugFusedMoeRmsNormDrift)
        .expect(not(invFusedMoeRmsNormZeroUlp))

  run mutantCudaSsmSmemOverflowCaughtTest =
    init.then(dispatchCudaParallelSsm(160, 192))
        .then(bugCudaSsmSmemOverflow)
        .expect(not(invCudaSsmBoundedSmemAndWarpAligned))

  run mutantCudaSsmColumnRaceCaughtTest =
    init.then(dispatchCudaParallelSsm(160, 192))
        .then(bugCudaSsmColumnWriteRace)
        .expect(not(invCudaSsmColumnRaceFreeAndBatchInvariant))

  run canonicalHappyPathTest =
    init.then(captureCheckpoint(0, 8))
        .then(advanceExternalEffect)
        .then(restoreCheckpoint(1))
        .then(runFusedMetalMoeLayer(4))
        .then(dispatchCudaParallelSsm(160, 192))
        .then(releaseCheckpoint)
        .then(captureCheckpoint(1, 16))
        .then(restoreCheckpoint(2))
        .then(releaseCheckpoint)
        .expect(invAll and liveCowSlabs == 0 and moeSavedDispatches == 4)
}

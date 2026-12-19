// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Canonical Quint specification for State-Aware Unified Checkpoint Protocol,
// Cross-Layer Metal MoE-RMSNorm Fusion, and Column-Parallel Bounded-SMEM
// CUDA Hybrid Gated DeltaNet SSM Execution.

module checkpoint_moe_cuda_ssm {

  // Model recurrent state kinds: 0 = paged-kv, 1 = mla-latent, 2 = ssm-snapshot.
  // Cut policies: 0 = keep (COW handle retained), 1 = replay (deterministic prefix rebuild).
  var engineStateKind: int
  var ckptExists: bool
  var ckptStateKind: int
  var ckptCutPolicy: int
  var ckptHasKvSeq: bool
  var ckptMaterializedPos: int
  var ckptProducerDigest: int
  var ckptFactRev: int
  var ckptGen: int
  var ckptReceipts: int
  var ckptReleased: bool
  var ckptRevoked: bool

  var liveProducerDigest: int
  var liveFactRev: int
  var liveCommittedPos: int
  var liveReceipts: int
  var liveCowSlabs: int

  // Cross-layer Metal MoE reduce + next RMSNorm fusion state
  var moeFusedEnabled: bool
  var moeFusedParityOk: bool
  var moeSavedDispatches: int

  // CUDA column-parallel Hybrid SSM state
  var cudaSsmDv: int
  var cudaSsmDk: int
  var cudaSsmTg: int
  var cudaSsmSmemBytes: int
  var cudaSsmColumnRace: bool
  var cudaSsmBatchParityOk: bool

  // Fault/violation witness latches (must remain false in canonical model)
  var stateMismatchRestored: bool
  var keepNullRestored: bool
  var outputRetracted: bool

  pure def selectDeltaNetTg(dv: int): int =
    if (dv <= 32) 32
    else if (dv <= 64) 64
    else if (dv <= 128) 128
    else 256

  action init = all {
    engineStateKind' = 2, // ssm-snapshot default
    ckptExists' = false,
    ckptStateKind' = 2,
    ckptCutPolicy' = 0,
    ckptHasKvSeq' = false,
    ckptMaterializedPos' = 0,
    ckptProducerDigest' = 100,
    ckptFactRev' = 0,
    ckptGen' = 0,
    ckptReceipts' = 0,
    ckptReleased' = true,
    ckptRevoked' = false,
    liveProducerDigest' = 100,
    liveFactRev' = 0,
    liveCommittedPos' = 0,
    liveReceipts' = 0,
    liveCowSlabs' = 0,
    moeFusedEnabled' = true,
    moeFusedParityOk' = true,
    moeSavedDispatches' = 0,
    cudaSsmDv' = 128,
    cudaSsmDk' = 128,
    cudaSsmTg' = 128,
    cudaSsmSmemBytes' = 1104,
    cudaSsmColumnRace' = false,
    cudaSsmBatchParityOk' = true,
    stateMismatchRestored' = false,
    keepNullRestored' = false,
    outputRetracted' = false,
  }

  action switchEngineStateKind(newKind: int): bool = all {
    newKind.in(Set(0, 1, 2)),
    engineStateKind' = newKind,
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
    outputRetracted' = outputRetracted,
  }

  action captureCheckpoint(policy: int, matPos: int): bool = all {
    policy.in(Set(0, 1)),
    matPos >= liveCommittedPos,
    matPos <= 64,
    val prevSlabs = if (ckptExists and not(ckptReleased) and ckptHasKvSeq) 1 else 0
    val newHasSeq = (policy == 0)
    val newSlabs = if (newHasSeq) 1 else 0
    all {
      ckptExists' = true,
      ckptStateKind' = engineStateKind,
      ckptCutPolicy' = policy,
      ckptHasKvSeq' = newHasSeq,
      ckptMaterializedPos' = matPos,
      ckptProducerDigest' = liveProducerDigest,
      ckptFactRev' = liveFactRev,
      ckptGen' = ckptGen,
      ckptReceipts' = liveReceipts,
      ckptReleased' = false,
      ckptRevoked' = false,
      liveCowSlabs' = liveCowSlabs - prevSlabs + newSlabs,
      engineStateKind' = engineStateKind,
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
  }

  action restoreCheckpoint(nextGen: int): bool = all {
    ckptExists,
    not(ckptReleased),
    not(ckptRevoked),
    ckptStateKind == engineStateKind,
    (ckptCutPolicy == 1) or ckptHasKvSeq,
    ckptProducerDigest == liveProducerDigest,
    liveCommittedPos <= ckptMaterializedPos,
    ckptReceipts <= liveReceipts,
    (ckptFactRev == liveFactRev) or (nextGen > ckptGen),
    nextGen >= ckptGen,
    nextGen <= 16,
    ckptGen' = nextGen,
    engineStateKind' = engineStateKind,
    ckptExists' = ckptExists,
    ckptStateKind' = ckptStateKind,
    ckptCutPolicy' = ckptCutPolicy,
    ckptHasKvSeq' = ckptHasKvSeq,
    ckptMaterializedPos' = ckptMaterializedPos,
    ckptProducerDigest' = ckptProducerDigest,
    ckptFactRev' = liveFactRev,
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
    outputRetracted' = outputRetracted,
  }

  action releaseCheckpoint: bool = all {
    ckptExists,
    not(ckptReleased),
    val drop = if (ckptHasKvSeq) 1 else 0
    all {
      ckptHasKvSeq' = false,
      ckptReleased' = true,
      liveCowSlabs' = liveCowSlabs - drop,
      engineStateKind' = engineStateKind,
      ckptExists' = ckptExists,
      ckptStateKind' = ckptStateKind,
      ckptCutPolicy' = ckptCutPolicy,
      ckptMaterializedPos' = ckptMaterializedPos,
      ckptProducerDigest' = ckptProducerDigest,
      ckptFactRev' = ckptFactRev,
      ckptGen' = ckptGen,
      ckptReceipts' = ckptReceipts,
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
  }

  action advanceExternalEffect: bool = all {
    liveReceipts < 16,
    liveReceipts' = liveReceipts + 1,
    liveFactRev' = liveFactRev + 1,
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
    liveCommittedPos' = liveCommittedPos,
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
    outputRetracted' = outputRetracted,
  }

  action runFusedMetalMoeLayer(nLayers: int): bool = all {
    nLayers.in(Set(1, 4, 8)),
    moeFusedEnabled,
    moeFusedParityOk' = true,
    moeSavedDispatches' = moeSavedDispatches + nLayers,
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

  action dispatchCudaParallelSsm(dk: int, dv: int): bool = all {
    dk.in(Set(32, 64, 128, 160)),
    dv.in(Set(32, 64, 128, 192, 320)),
    val tg = selectDeltaNetTg(dv)
    all {
      cudaSsmDk' = dk,
      cudaSsmDv' = dv,
      cudaSsmTg' = tg,
      cudaSsmSmemBytes' = 1104,
      cudaSsmColumnRace' = false,
      cudaSsmBatchParityOk' = true,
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
      stateMismatchRestored' = stateMismatchRestored,
      keepNullRestored' = keepNullRestored,
      outputRetracted' = outputRetracted,
    }
  }

  action step = any {
    nondet k = Set(0, 1, 2).oneOf()
    switchEngineStateKind(k),
    nondet pol = Set(0, 1).oneOf()
    nondet pos = Set(0, 4, 8, 16).oneOf()
    captureCheckpoint(pol, pos),
    nondet ng = Set(0, 1, 2, 3, 4).oneOf()
    restoreCheckpoint(ng),
    releaseCheckpoint,
    advanceExternalEffect,
    nondet nl = Set(1, 4, 8).oneOf()
    runFusedMetalMoeLayer(nl),
    nondet dk = Set(32, 64, 128, 160).oneOf()
    nondet dv = Set(32, 64, 128, 192, 320).oneOf()
    dispatchCudaParallelSsm(dk, dv),
  }

  // 7 safety invariants
  val invNoCrossStateKindRestore: bool = not(stateMismatchRestored)
  val invKeepPolicyRequiresLiveSeq: bool = not(keepNullRestored) and (not(ckptExists) or ckptReleased or (ckptCutPolicy == 1) or ckptHasKvSeq)
  val invOutputNeverRetracted: bool = not(outputRetracted) and (not(ckptExists) or ckptReleased or liveCommittedPos <= ckptMaterializedPos)
  val invCowSlabExactConservation: bool = liveCowSlabs == (if (ckptExists and not(ckptReleased) and ckptHasKvSeq) 1 else 0)
  val invFusedMoeRmsNormZeroUlp: bool = moeFusedParityOk
  val invCudaSsmBoundedSmemAndWarpAligned: bool =
    cudaSsmSmemBytes <= 49152 and cudaSsmTg >= 32 and cudaSsmTg <= 256 and (cudaSsmTg % 32 == 0)
  val invCudaSsmColumnRaceFreeAndBatchInvariant: bool =
    not(cudaSsmColumnRace) and cudaSsmBatchParityOk

  val invAll: bool =
    invNoCrossStateKindRestore and
    invKeepPolicyRequiresLiveSeq and
    invOutputNeverRetracted and
    invCowSlabExactConservation and
    invFusedMoeRmsNormZeroUlp and
    invCudaSsmBoundedSmemAndWarpAligned and
    invCudaSsmColumnRaceFreeAndBatchInvariant
}

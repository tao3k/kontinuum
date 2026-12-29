// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/DelimitedSingleDataplaneConvergenceSpec.lean`.
// POO-unified Delimited-Continuation Single-Dataplane Convergence (`DC-1..DC-4`) + 6 mutants.

module delimited_single_dataplane_convergence_positive {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 0,
    realModelRoutedOutsideGateway' = 0,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 0,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

module neg_cross_actor_callback_clobber {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 0,
    realModelRoutedOutsideGateway' = 0,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 0,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 1,
    siblingAborted' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

module neg_sibling_unwound_by_shared_tag {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 0,
    realModelRoutedOutsideGateway' = 0,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 0,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 0,
    siblingAborted' = 1,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

module neg_forced_think_exit_skips_cert_close {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 0,
    realModelRoutedOutsideGateway' = 0,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 0,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 1,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

module neg_silent_oversized_synthetic_weights {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 1,
    realModelRoutedOutsideGateway' = 0,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 0,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

module neg_real_checkpoint_bypasses_gateway {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 0,
    realModelRoutedOutsideGateway' = 1,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 0,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

module neg_default_f16_kv_rejected {
  var fenceStage: int
  var silentUnhydratedGgufLoads: int
  var defaultF16KvRejections: int
  var realModelRoutedOutsideGateway: int
  var dcStage: int
  var crossActorBleed: int
  var siblingAborted: int
  var thinkExitParityDrift: int

  action init = all {
    fenceStage' = 0,
    silentUnhydratedGgufLoads' = 0,
    defaultF16KvRejections' = 0,
    realModelRoutedOutsideGateway' = 0,
    dcStage' = 0,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    thinkExitParityDrift' = 0,
  }

  action stepRejectOversizedReferenceGguf: bool = all {
    (fenceStage == 0),
    fenceStage' = 1,
    silentUnhydratedGgufLoads' = 0,
    realModelRoutedOutsideGateway' = 0,
    defaultF16KvRejections' = defaultF16KvRejections, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepAdmitReferenceOracleF16Kv: bool = all {
    (fenceStage == 1),
    fenceStage' = 2,
    defaultF16KvRejections' = 1,
    silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, dcStage' = dcStage, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepConcurrentActorAbortIsolated: bool = all {
    (dcStage == 0),
    dcStage' = 1,
    crossActorBleed' = 0,
    siblingAborted' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, thinkExitParityDrift' = thinkExitParityDrift,
  }

  action stepThreeExitThinkCloseParity: bool = all {
    (dcStage == 1),
    dcStage' = 2,
    thinkExitParityDrift' = 0,
    fenceStage' = fenceStage, silentUnhydratedGgufLoads' = silentUnhydratedGgufLoads, defaultF16KvRejections' = defaultF16KvRejections, realModelRoutedOutsideGateway' = realModelRoutedOutsideGateway, crossActorBleed' = crossActorBleed, siblingAborted' = siblingAborted,
  }

  action step = any {
    stepRejectOversizedReferenceGguf,
    stepAdmitReferenceOracleF16Kv,
    stepConcurrentActorAbortIsolated,
    stepThreeExitThinkCloseParity,
  }

  val invZeroSilentUnhydratedGgufLoads = (silentUnhydratedGgufLoads == 0)
  val invZeroDefaultF16KvRejections = (defaultF16KvRejections == 0)
  val invZeroRealModelRoutedOutsideGateway = (realModelRoutedOutsideGateway == 0)
  val invZeroCrossActorBleed = (crossActorBleed == 0)
  val invZeroSiblingAborted = (siblingAborted == 0)
  val invZeroThinkExitParityDrift = (thinkExitParityDrift == 0)

  val invAll = all {
    invZeroSilentUnhydratedGgufLoads,
    invZeroDefaultF16KvRejections,
    invZeroRealModelRoutedOutsideGateway,
    invZeroCrossActorBleed,
    invZeroSiblingAborted,
    invZeroThinkExitParityDrift,
  }

  run runDelimitedSingleDataplaneConvergenceLifecycle =
    init
      .then(init)
      .then(stepConcurrentActorAbortIsolated)
      .then(stepThreeExitThinkCloseParity)
      .then(stepRejectOversizedReferenceGguf)
      .then(stepAdmitReferenceOracleF16Kv)
}

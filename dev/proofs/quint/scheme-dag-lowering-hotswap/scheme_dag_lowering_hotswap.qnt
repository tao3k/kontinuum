// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #47 (ADR-0039): Scheme Execution-DAG Policy Lowering, Refcounted
// Atomic Hot-Swap, Zero C Hot-Path `getenv`, and Gambit-SMP Concurrent Overlap.

module scheme_dag_lowering_hotswap {
  var activePlanId: int
  var activeEpoch: int
  var activeRequire0Ulp: bool
  var activeFastB1: bool
  var activeDigest: int
  var activeOwnerRef: int
  var activePins: int
  var retiredPins: int
  var retiredFreed: bool
  var cHotpathEnvReads: int
  var smpProcs: int
  var lastSerialUs: int
  var lastOverlapUs: int

  action init = all {
    activePlanId' = 1,
    activeEpoch' = 1,
    activeRequire0Ulp' = true,
    activeFastB1' = false,
    activeDigest' = 101,
    activeOwnerRef' = 1,
    activePins' = 0,
    retiredPins' = 0,
    retiredFreed' = true,
    cHotpathEnvReads' = 0,
    smpProcs' = 4,
    lastSerialUs' = 120,
    lastOverlapUs' = 100,
  }

  action hotswapCompiledDag(req0: bool, rawFast: bool, digest: int): bool = all {
    digest > 0,
    retiredFreed,
    activePlanId' = activePlanId + 1,
    activeEpoch' = activeEpoch + 1,
    activeRequire0Ulp' = req0,
    // Fail-closed normalization: Audit0ULP unconditionally clears fastB1Decode.
    activeFastB1' = (not(req0) and rawFast),
    activeDigest' = digest,
    activeOwnerRef' = 1,
    activePins' = 0,
    retiredPins' = activePins,
    retiredFreed' = (activePins == 0),
    cHotpathEnvReads' = cHotpathEnvReads,
    smpProcs' = smpProcs,
    lastSerialUs' = lastSerialUs,
    lastOverlapUs' = lastOverlapUs,
  }

  action pinActiveDag = all {
    activeOwnerRef == 1,
    activePins < 4,
    activePlanId' = activePlanId,
    activeEpoch' = activeEpoch,
    activeRequire0Ulp' = activeRequire0Ulp,
    activeFastB1' = activeFastB1,
    activeDigest' = activeDigest,
    activeOwnerRef' = activeOwnerRef,
    activePins' = activePins + 1,
    retiredPins' = retiredPins,
    retiredFreed' = retiredFreed,
    cHotpathEnvReads' = cHotpathEnvReads,
    smpProcs' = smpProcs,
    lastSerialUs' = lastSerialUs,
    lastOverlapUs' = lastOverlapUs,
  }

  action retireActivePin = all {
    activePins > 0,
    activePlanId' = activePlanId,
    activeEpoch' = activeEpoch,
    activeRequire0Ulp' = activeRequire0Ulp,
    activeFastB1' = activeFastB1,
    activeDigest' = activeDigest,
    activeOwnerRef' = activeOwnerRef,
    activePins' = activePins - 1,
    retiredPins' = retiredPins,
    retiredFreed' = retiredFreed,
    cHotpathEnvReads' = cHotpathEnvReads,
    smpProcs' = smpProcs,
    lastSerialUs' = lastSerialUs,
    lastOverlapUs' = lastOverlapUs,
  }

  action retireOldPin = all {
    retiredPins > 0,
    activePlanId' = activePlanId,
    activeEpoch' = activeEpoch,
    activeRequire0Ulp' = activeRequire0Ulp,
    activeFastB1' = activeFastB1,
    activeDigest' = activeDigest,
    activeOwnerRef' = activeOwnerRef,
    activePins' = activePins,
    retiredPins' = retiredPins - 1,
    retiredFreed' = (retiredPins == 1),
    cHotpathEnvReads' = cHotpathEnvReads,
    smpProcs' = smpProcs,
    lastSerialUs' = lastSerialUs,
    lastOverlapUs' = lastOverlapUs,
  }

  action execSmpWave(tGpu: int, tPrep: int, procs: int): bool = all {
    tGpu > 0,
    tPrep >= 0,
    procs >= 1,
    activePlanId' = activePlanId,
    activeEpoch' = activeEpoch,
    activeRequire0Ulp' = activeRequire0Ulp,
    activeFastB1' = activeFastB1,
    activeDigest' = activeDigest,
    activeOwnerRef' = activeOwnerRef,
    activePins' = activePins,
    retiredPins' = retiredPins,
    retiredFreed' = retiredFreed,
    cHotpathEnvReads' = 0,
    smpProcs' = procs,
    lastSerialUs' = tGpu + tPrep,
    lastOverlapUs' = if (tGpu >= tPrep / procs) tGpu else tPrep / procs,
  }

  action step = any {
    nondet req0 = oneOf(Set(true, false))
    nondet rawFast = oneOf(Set(true, false))
    nondet digest = oneOf(Set(101, 202, 303))
    hotswapCompiledDag(req0, rawFast, digest),
    pinActiveDag,
    retireActivePin,
    retireOldPin,
    nondet tGpu = oneOf(Set(80, 120, 200))
    nondet tPrep = oneOf(Set(20, 60, 160))
    nondet procs = oneOf(Set(1, 2, 4, 8))
    execSmpWave(tGpu, tPrep, procs),
  }

  val invAuditNonDowngrade =
    activeRequire0Ulp implies not(activeFastB1)

  val invZeroHotpathEnv =
    cHotpathEnvReads == 0

  val invActivePlanPositiveRef =
    activeOwnerRef == 1 and activePlanId >= 1 and activeDigest > 0

  val invNoPlanUseAfterFree =
    retiredPins > 0 implies not(retiredFreed)

  val invSmpOverlapBounded =
    smpProcs >= 1 and lastOverlapUs <= lastSerialUs

  val invAll =
    invAuditNonDowngrade and invZeroHotpathEnv and
    invActivePlanPositiveRef and invNoPlanUseAfterFree and invSmpOverlapBounded
}

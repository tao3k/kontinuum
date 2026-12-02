// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module scheme_dag_lowering_hotswap_adversarial {
  import scheme_dag_lowering_hotswap.* from "./scheme_dag_lowering_hotswap"

  run mutant1AuditDowngradedToFastTest =
    init.then(all {
      activePlanId' = 2, activeEpoch' = 2,
      activeRequire0Ulp' = true, activeFastB1' = true,
      activeDigest' = 202, activeOwnerRef' = 1,
      activePins' = 0, retiredPins' = 0, retiredFreed' = true,
      cHotpathEnvReads' = 0, smpProcs' = 4,
      lastSerialUs' = 120, lastOverlapUs' = 100,
    }).expect(not(invAuditNonDowngrade))

  run mutant2CHotpathGetenvDriftTest =
    init.then(all {
      activePlanId' = activePlanId, activeEpoch' = activeEpoch,
      activeRequire0Ulp' = activeRequire0Ulp, activeFastB1' = activeFastB1,
      activeDigest' = activeDigest, activeOwnerRef' = activeOwnerRef,
      activePins' = activePins, retiredPins' = retiredPins, retiredFreed' = retiredFreed,
      cHotpathEnvReads' = 1, smpProcs' = smpProcs,
      lastSerialUs' = lastSerialUs, lastOverlapUs' = lastOverlapUs,
    }).expect(not(invZeroHotpathEnv))

  run mutant3FreePinnedDagPlanTest =
    init.then(all {
      activePlanId' = 2, activeEpoch' = 2,
      activeRequire0Ulp' = true, activeFastB1' = false,
      activeDigest' = 202, activeOwnerRef' = 1,
      activePins' = 0, retiredPins' = 2, retiredFreed' = true,
      cHotpathEnvReads' = 0, smpProcs' = 4,
      lastSerialUs' = 120, lastOverlapUs' = 100,
    }).expect(not(invNoPlanUseAfterFree))

  run mutant4ZeroDigestDagPlanTest =
    init.then(all {
      activePlanId' = 2, activeEpoch' = 2,
      activeRequire0Ulp' = true, activeFastB1' = false,
      activeDigest' = 0, activeOwnerRef' = 1,
      activePins' = 0, retiredPins' = 0, retiredFreed' = true,
      cHotpathEnvReads' = 0, smpProcs' = 4,
      lastSerialUs' = 120, lastOverlapUs' = 100,
    }).expect(not(invActivePlanPositiveRef))

  run mutant5SmpOverlapRegressionTest =
    init.then(all {
      activePlanId' = activePlanId, activeEpoch' = activeEpoch,
      activeRequire0Ulp' = activeRequire0Ulp, activeFastB1' = activeFastB1,
      activeDigest' = activeDigest, activeOwnerRef' = activeOwnerRef,
      activePins' = activePins, retiredPins' = retiredPins, retiredFreed' = retiredFreed,
      cHotpathEnvReads' = 0, smpProcs' = 4,
      lastSerialUs' = 120, lastOverlapUs' = 150,
    }).expect(not(invSmpOverlapBounded))
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial fault-injection & negative-control mutant suite for
// `scheme_dag_lowering.qnt` (7 mutants + 1 clean trace = 8 tests).

module scheme_dag_lowering_adversarial {
  import scheme_dag_lowering.* from "./scheme_dag_lowering"

  // Mutant 1: Admitting FastCommodity DAG under Audit0ULP engine.
  action buggyCustodyDowngrade: bool = all {
    activeBackend' = activeBackend,
    engineAudit0Ulp' = true,
    activeDagId' = activeDagId + 1,
    activeDagRc' = activeDagRc,
    oldDagRc' = oldDagRc,
    inflightOldTickets' = inflightOldTickets,
    inflightNewTickets' = inflightNewTickets,
    dagSchemeOwned' = true,
    dagAudit0Ulp' = false,
    dagDigestValid' = true,
    dagThresholdsValid' = true,
    hotLoopEnvScans' = 0,
    repairMatchesCold' = true,
  }

  // Mutant 2: C backend invokes getenv() inside per-layer hot loop.
  action buggyHotLoopEnvScan: bool = all {
    activeBackend' = activeBackend,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeDagId' = activeDagId,
    activeDagRc' = activeDagRc,
    oldDagRc' = oldDagRc,
    inflightOldTickets' = inflightOldTickets,
    inflightNewTickets' = inflightNewTickets,
    dagSchemeOwned' = true,
    dagAudit0Ulp' = dagAudit0Ulp,
    dagDigestValid' = true,
    dagThresholdsValid' = true,
    hotLoopEnvScans' = 4,
    repairMatchesCold' = true,
  }

  // Mutant 3: Hot-swap frees old DAG while an old ticket is still in flight (UAF).
  action buggyHotSwapUaf: bool = all {
    inflightNewTickets > 0,
    activeBackend' = activeBackend,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeDagId' = activeDagId + 1,
    activeDagRc' = 1,
    oldDagRc' = 0,
    inflightOldTickets' = inflightNewTickets,
    inflightNewTickets' = 0,
    dagSchemeOwned' = true,
    dagAudit0Ulp' = dagAudit0Ulp,
    dagDigestValid' = true,
    dagThresholdsValid' = true,
    hotLoopEnvScans' = 0,
    repairMatchesCold' = true,
  }

  // Mutant 4: Ticket submission leaks active DAG refcount (forgets retain).
  action buggyMissingDagRetain: bool = all {
    activeBackend' = activeBackend,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeDagId' = activeDagId,
    activeDagRc' = activeDagRc,
    oldDagRc' = oldDagRc,
    inflightOldTickets' = inflightOldTickets,
    inflightNewTickets' = inflightNewTickets + 1,
    dagSchemeOwned' = true,
    dagAudit0Ulp' = dagAudit0Ulp,
    dagDigestValid' = true,
    dagThresholdsValid' = true,
    hotLoopEnvScans' = 0,
    repairMatchesCold' = true,
  }

  // Mutant 5: Admitting corrupted/OOB threshold DAG instead of failing closed.
  action buggyAdmitBadThresholds: bool = all {
    activeBackend' = activeBackend,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeDagId' = activeDagId + 1,
    activeDagRc' = activeDagRc,
    oldDagRc' = oldDagRc,
    inflightOldTickets' = inflightOldTickets,
    inflightNewTickets' = inflightNewTickets,
    dagSchemeOwned' = true,
    dagAudit0Ulp' = dagAudit0Ulp,
    dagDigestValid' = false,
    dagThresholdsValid' = false,
    hotLoopEnvScans' = 0,
    repairMatchesCold' = true,
  }

  // Mutant 6: Incremental DAG repair diverges from cold Scheme compilation.
  action buggyIncrementalRepairDrift: bool = all {
    activeBackend' = activeBackend,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeDagId' = activeDagId + 1,
    activeDagRc' = activeDagRc,
    oldDagRc' = oldDagRc,
    inflightOldTickets' = inflightOldTickets,
    inflightNewTickets' = inflightNewTickets,
    dagSchemeOwned' = true,
    dagAudit0Ulp' = dagAudit0Ulp,
    dagDigestValid' = true,
    dagThresholdsValid' = true,
    hotLoopEnvScans' = 0,
    repairMatchesCold' = false,
  }

  // Mutant 7: Backend falls back to shadow C control plane instead of Scheme-owned DAG.
  action buggyShadowCControlPlane: bool = all {
    activeBackend' = activeBackend,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeDagId' = activeDagId,
    activeDagRc' = activeDagRc,
    oldDagRc' = oldDagRc,
    inflightOldTickets' = inflightOldTickets,
    inflightNewTickets' = inflightNewTickets,
    dagSchemeOwned' = false,
    dagAudit0Ulp' = dagAudit0Ulp,
    dagDigestValid' = true,
    dagThresholdsValid' = true,
    hotLoopEnvScans' = 0,
    repairMatchesCold' = true,
  }

  run cleanLifecycleTest =
    init
      .then(submitTicket(1))
      .then(schemeInstallDag(true, true, true))
      .then(submitTicket(2))
      .then(retireOldTicket)
      .then(schemeInstallDag(false, true, true))
      .then(retireActiveTicket)
      .then(submitTicket(0))
      .then(retireActiveTicket)
      .expect(invAll)

  run mutant1CustodyDowngradeCaughtTest =
    init.then(buggyCustodyDowngrade).expect(not(invDagCustodyNonDowngrade))

  run mutant2HotLoopEnvScanCaughtTest =
    init.then(buggyHotLoopEnvScan).expect(not(invHotLoopZeroEnvScans))

  run mutant3HotSwapUafCaughtTest =
    init.then(submitTicket(1)).then(buggyHotSwapUaf).expect(not(invNoDagUseAfterDestroy))

  run mutant4MissingDagRetainCaughtTest =
    init.then(buggyMissingDagRetain).expect(not(invDagRefcountConserved))

  run mutant5AdmitBadThresholdsCaughtTest =
    init.then(buggyAdmitBadThresholds).expect(not(invFailClosedInvalidThreshold))

  run mutant6IncrementalRepairDriftCaughtTest =
    init.then(buggyIncrementalRepairDrift).expect(not(invIncrementalRepairEqualsCold))

  run mutant7ShadowCControlPlaneCaughtTest =
    init.then(buggyShadowCControlPlane).expect(not(invCrossBackendDagApplied))
}

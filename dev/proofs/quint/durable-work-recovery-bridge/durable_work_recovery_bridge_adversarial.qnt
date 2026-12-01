// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant tests verifying that each invariant in
// `durable_work_recovery_bridge` catches deliberate crash-recovery regressions.

module durable_work_recovery_bridge_adversarial {

  import durable_work_recovery_bridge.* from "./durable_work_recovery_bridge"

  // Mutant 1: Unclosed crash attempt ingested as mainline
  action mutantUnclosedMainline = all {
    rootDefeaters' = Set(1),
    detourMode' = "mainline",
    cedarLive' = true,
    mcpHealthy' = true,
    evidenceLive' = true,
    archived' = false,
    snapshotBypassViolations' = snapshotBypassViolations + 1,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  // Mutant 2: Actor archived while unclosed defeaters remain
  action mutantArchiveWhileBlocked = all {
    rootDefeaters' = Set(1),
    detourMode' = "blocker-active",
    cedarLive' = true,
    mcpHealthy' = true,
    evidenceLive' = true,
    archived' = true,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations + 1,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  // Mutant 3: Recovery returns to mainline despite revoked Cedar grant
  action mutantCedarBypass = all {
    rootDefeaters' = Set(),
    detourMode' = "mainline",
    cedarLive' = false,
    mcpHealthy' = true,
    evidenceLive' = true,
    archived' = false,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations + 1,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  // Mutant 4: Actor archived after work-premise-changed retracted evidence
  action mutantRetractedArchive = all {
    rootDefeaters' = Set(),
    detourMode' = "mainline",
    cedarLive' = true,
    mcpHealthy' = true,
    evidenceLive' = false,
    archived' = true,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations + 1,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  // Mutant 5: Recovery of wrong attempt ID clears mainline while another defeater remains
  action mutantWrongAttemptRecovery = all {
    rootDefeaters' = Set(2),
    detourMode' = "mainline",
    cedarLive' = true,
    mcpHealthy' = true,
    evidenceLive' = true,
    archived' = false,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations + 1,
  }

  run snapshotBypassCaughtTest =
    init.then(mutantUnclosedMainline).then(all { assert(not(invSnapshotBlocksDefeaters)), stutter })

  run prematureArchiveCaughtTest =
    init.then(mutantArchiveWhileBlocked).then(all { assert(not(invNoPrematureArchive)), stutter })

  run cedarBypassCaughtTest =
    init.then(mutantCedarBypass).then(all { assert(not(invCedarDominatesRecovery)), stutter })

  run retractedArchiveCaughtTest =
    init.then(mutantRetractedArchive).then(all { assert(not(invRetractedBlocksArchive)), stutter })

  run wrongAttemptCaughtTest =
    init.then(mutantWrongAttemptRecovery).then(all { assert(not(invRecoveryMatchesDefeaters)), stutter })
}

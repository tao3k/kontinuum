// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the Durable Work Crash-Recovery
// Event Bridge.

module durable_work_recovery_bridge {

  var rootDefeaters: Set[int]
  var detourMode: str // "mainline" | "blocker-active"
  var cedarLive: bool
  var mcpHealthy: bool
  var evidenceLive: bool
  var archived: bool

  // Safety violation counters
  var snapshotBypassViolations: int
  var prematureArchiveViolations: int
  var cedarBypassViolations: int
  var retractedArchiveViolations: int
  var recoveryMismatchViolations: int

  action init = all {
    rootDefeaters' = Set(1),
    detourMode' = "blocker-active",
    cedarLive' = true,
    mcpHealthy' = true,
    evidenceLive' = true,
    archived' = false,
    snapshotBypassViolations' = 0,
    prematureArchiveViolations' = 0,
    cedarBypassViolations' = 0,
    retractedArchiveViolations' = 0,
    recoveryMismatchViolations' = 0,
  }

  action ingestSnapshot = {
    nondet unclosed = oneOf(Set(Set(), Set(1), Set(1, 2)))
    nondet cedar = oneOf(Set(true, false))
    nondet mcp = oneOf(Set(true, false))
    val blocked = unclosed.size() > 0 or not(cedar) or not(mcp)
    val nextMode = if (blocked) "blocker-active" else "mainline"
    all {
      rootDefeaters' = unclosed,
      detourMode' = nextMode,
      cedarLive' = cedar,
      mcpHealthy' = mcp,
      evidenceLive' = true,
      archived' = false,
      snapshotBypassViolations' =
        if (blocked and nextMode != "blocker-active") snapshotBypassViolations + 1 else snapshotBypassViolations,
      prematureArchiveViolations' = prematureArchiveViolations,
      cedarBypassViolations' = cedarBypassViolations,
      retractedArchiveViolations' = retractedArchiveViolations,
      recoveryMismatchViolations' = recoveryMismatchViolations,
    }
  }

  action workAttemptInterrupted = {
    nondet aid = oneOf(Set(1, 2, 3))
    all {
      rootDefeaters' = rootDefeaters.union(Set(aid)),
      detourMode' = "blocker-active",
      cedarLive' = cedarLive,
      mcpHealthy' = mcpHealthy,
      evidenceLive' = evidenceLive,
      archived' = false,
      snapshotBypassViolations' = snapshotBypassViolations,
      prematureArchiveViolations' = prematureArchiveViolations,
      cedarBypassViolations' = cedarBypassViolations,
      retractedArchiveViolations' = retractedArchiveViolations,
      recoveryMismatchViolations' = recoveryMismatchViolations,
    }
  }

  action workAttemptRecovered = {
    nondet aid = oneOf(Set(1, 2, 3))
    val rem = rootDefeaters.exclude(Set(aid))
    val canReturn = rem.size() == 0 and cedarLive and mcpHealthy and evidenceLive
    val nextMode = if (canReturn) "mainline" else detourMode
    all {
      rootDefeaters' = rem,
      detourMode' = nextMode,
      cedarLive' = cedarLive,
      mcpHealthy' = mcpHealthy,
      evidenceLive' = evidenceLive,
      archived' = archived,
      snapshotBypassViolations' = snapshotBypassViolations,
      prematureArchiveViolations' = prematureArchiveViolations,
      cedarBypassViolations' =
        if (not(cedarLive) and nextMode == "mainline") cedarBypassViolations + 1 else cedarBypassViolations,
      retractedArchiveViolations' = retractedArchiveViolations,
      recoveryMismatchViolations' =
        if (rem.size() > 0 and nextMode == "mainline") recoveryMismatchViolations + 1 else recoveryMismatchViolations,
    }
  }

  action workPremiseChanged = all {
    rootDefeaters' = rootDefeaters,
    detourMode' = "blocker-active",
    cedarLive' = cedarLive,
    mcpHealthy' = mcpHealthy,
    evidenceLive' = false,
    archived' = false,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  action workCedarRevoked = all {
    rootDefeaters' = rootDefeaters,
    detourMode' = "blocker-active",
    cedarLive' = false,
    mcpHealthy' = mcpHealthy,
    evidenceLive' = evidenceLive,
    archived' = false,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  action workCedarRestored = {
    val canReturn = rootDefeaters.size() == 0 and mcpHealthy and evidenceLive
    all {
      rootDefeaters' = rootDefeaters,
      detourMode' = if (canReturn) "mainline" else detourMode,
      cedarLive' = true,
      mcpHealthy' = mcpHealthy,
      evidenceLive' = evidenceLive,
      archived' = archived,
      snapshotBypassViolations' = snapshotBypassViolations,
      prematureArchiveViolations' = prematureArchiveViolations,
      cedarBypassViolations' = cedarBypassViolations,
      retractedArchiveViolations' = retractedArchiveViolations,
      recoveryMismatchViolations' = recoveryMismatchViolations,
    }
  }

  action tryArchive = {
    val canArch = detourMode == "mainline" and rootDefeaters.size() == 0 and cedarLive and mcpHealthy and evidenceLive
    all {
      rootDefeaters' = rootDefeaters,
      detourMode' = detourMode,
      cedarLive' = cedarLive,
      mcpHealthy' = mcpHealthy,
      evidenceLive' = evidenceLive,
      archived' = if (canArch) true else archived,
      snapshotBypassViolations' = snapshotBypassViolations,
      prematureArchiveViolations' =
        if (canArch and (rootDefeaters.size() > 0 or detourMode != "mainline")) prematureArchiveViolations + 1 else prematureArchiveViolations,
      cedarBypassViolations' = cedarBypassViolations,
      retractedArchiveViolations' =
        if (canArch and not(evidenceLive)) retractedArchiveViolations + 1 else retractedArchiveViolations,
      recoveryMismatchViolations' = recoveryMismatchViolations,
    }
  }

  action stutter = all {
    rootDefeaters' = rootDefeaters,
    detourMode' = detourMode,
    cedarLive' = cedarLive,
    mcpHealthy' = mcpHealthy,
    evidenceLive' = evidenceLive,
    archived' = archived,
    snapshotBypassViolations' = snapshotBypassViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    cedarBypassViolations' = cedarBypassViolations,
    retractedArchiveViolations' = retractedArchiveViolations,
    recoveryMismatchViolations' = recoveryMismatchViolations,
  }

  action step = any {
    ingestSnapshot,
    workAttemptInterrupted,
    workAttemptRecovered,
    workPremiseChanged,
    workCedarRevoked,
    workCedarRestored,
    tryArchive,
  }

  val invSnapshotBlocksDefeaters: bool =
    snapshotBypassViolations == 0 and
    (rootDefeaters.size() == 0 or detourMode == "blocker-active")

  val invNoPrematureArchive: bool =
    prematureArchiveViolations == 0 and
    (not(archived) or (detourMode == "mainline" and rootDefeaters.size() == 0))

  val invCedarDominatesRecovery: bool =
    cedarBypassViolations == 0 and
    (cedarLive or detourMode == "blocker-active")

  val invRetractedBlocksArchive: bool =
    retractedArchiveViolations == 0 and
    (not(archived) or evidenceLive)

  val invRecoveryMatchesDefeaters: bool =
    recoveryMismatchViolations == 0

  val invAll: bool = all {
    invSnapshotBlocksDefeaters,
    invNoPrematureArchive,
    invCedarDominatesRecovery,
    invRetractedBlocksArchive,
    invRecoveryMatchesDefeaters,
  }
}

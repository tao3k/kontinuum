// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint verification for Kontinuum's Complete 10-Slice Physical-World
// Port Architecture:
//   - Slice #9: HostBlockDeviceCap. (`host.block-device`)
//   - Slice #10: HostWakePipeCap. (`host.wake-pipe`)
//   - HostProcessCap. argv/exit trapping
//   - Total 8-Plane Zero `:std/os/*` & Zero Compile-Time OS `cond-expand` Confinement
//
// Positive spec must hold with 0 violations; all 5 negative mutants
// (`NEG_MUTANT_1..5`) MUST be caught (`[NEG-CAUGHT]`).

module total_os_device_wake_pipe_decoupling_negative_mutants {

  var blockOpen: bool
  var blockSharedLocks: int
  var blockExclusiveHeld: bool
  var osFdCount: int
  var wakeOpen: bool
  var wakePending: int
  var fenceReady: bool
  var wakeLostEvents: int
  var osPipeCount: int
  var hermeticVmHalted: bool
  var trappedExitCount: int
  var nonPortStdOsImports: int
  var nonPortCondExpandOs: int

  action init = all {
    blockOpen' = false,
    blockSharedLocks' = 0,
    blockExclusiveHeld' = false,
    osFdCount' = 0,
    wakeOpen' = false,
    wakePending' = 0,
    fenceReady' = false,
    wakeLostEvents' = 0,
    osPipeCount' = 0,
    hermeticVmHalted' = false,
    trappedExitCount' = 0,
    nonPortStdOsImports' = 0,
    nonPortCondExpandOs' = 0,
  }

  // Positive actions (hermetic 10-slice pure-Scheme execution)
  action hermeticBlockOpen = all {
    not(blockOpen),
    blockOpen' = true,
    blockSharedLocks' = 0,
    blockExclusiveHeld' = false,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticBlockAcquireShared = all {
    blockOpen,
    not(blockExclusiveHeld),
    blockSharedLocks < 4,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks + 1,
    blockExclusiveHeld' = false,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticBlockReleaseShared = all {
    blockOpen,
    blockSharedLocks > 0,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks - 1,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticBlockAcquireExclusive = all {
    blockOpen,
    not(blockExclusiveHeld),
    blockSharedLocks == 0,
    blockOpen' = blockOpen,
    blockSharedLocks' = 0,
    blockExclusiveHeld' = true,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticBlockReleaseExclusive = all {
    blockOpen,
    blockExclusiveHeld,
    blockOpen' = blockOpen,
    blockSharedLocks' = 0,
    blockExclusiveHeld' = false,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticBlockClose = all {
    blockOpen,
    blockOpen' = false,
    blockSharedLocks' = 0,
    blockExclusiveHeld' = false,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticWakeOpen = all {
    not(wakeOpen),
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = true,
    wakePending' = 0,
    fenceReady' = false,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticWakeNotify = all {
    wakeOpen,
    wakePending < 8,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending + 1,
    fenceReady' = true,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  // Drain-before-recheck: drains stale pending events, then rechecks fenceReady
  action hermeticWakeDrainAndRecheck = all {
    wakeOpen,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = 0,
    fenceReady' = false,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticWakeClose = all {
    wakeOpen,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = false,
    wakePending' = 0,
    fenceReady' = false,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action hermeticProcessExitTrap = all {
    trappedExitCount < 8,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = false,
    trappedExitCount' = trappedExitCount + 1,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }

  action step = any {
    hermeticBlockOpen,
    hermeticBlockAcquireShared,
    hermeticBlockReleaseShared,
    hermeticBlockAcquireExclusive,
    hermeticBlockReleaseExclusive,
    hermeticBlockClose,
    hermeticWakeOpen,
    hermeticWakeNotify,
    hermeticWakeDrainAndRecheck,
    hermeticWakeClose,
    hermeticProcessExitTrap,
  }

  val InvSafe = all {
    osFdCount == 0,
    not(blockExclusiveHeld and blockSharedLocks > 0),
    osPipeCount == 0,
    wakeLostEvents == 0,
    not(hermeticVmHalted),
    nonPortStdOsImports == 0,
    nonPortCondExpandOs == 0,
  }

  // =========================================================================
  // NEGATIVE MUTANTS (Each MUST fail InvSafe -> [NEG-CAUGHT])
  // =========================================================================

  // NEG_MUTANT_1: Block device bypasses HostBlockDeviceCap. and opens a raw OS FD
  action mutantRawOsFdLeak = all {
    blockOpen' = true,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount + 1,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }
  action stepNegMutant1 = any { step, mutantRawOsFdLeak }

  // NEG_MUTANT_2: Exclusive flock granted while shared readers hold the block device
  action mutantFlockExclusionBreak = all {
    blockOpen,
    blockSharedLocks > 0,
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = true,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }
  action stepNegMutant2 = any { step, mutantFlockExclusionBreak }

  // NEG_MUTANT_3: Wake-pipe leaks OS pipe() syscall or drops fence wakeup
  action mutantWakePipeOsLeak = all {
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = true,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents + 1,
    osPipeCount' = osPipeCount + 1,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }
  action stepNegMutant3 = any { step, mutantWakePipeOsLeak }

  // NEG_MUTANT_4: Raw (exit ...) halts the Scheme VM instead of trapping via HostProcessCap.
  action mutantRawVmExitEscape = all {
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = true,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports,
    nonPortCondExpandOs' = nonPortCondExpandOs,
  }
  action stepNegMutant4 = any { step, mutantRawVmExitEscape }

  // NEG_MUTANT_5: Non-port module imports :std/os/* or embeds compile-time OS cond-expand
  action mutantNonPortOsEscape = all {
    blockOpen' = blockOpen,
    blockSharedLocks' = blockSharedLocks,
    blockExclusiveHeld' = blockExclusiveHeld,
    osFdCount' = osFdCount,
    wakeOpen' = wakeOpen,
    wakePending' = wakePending,
    fenceReady' = fenceReady,
    wakeLostEvents' = wakeLostEvents,
    osPipeCount' = osPipeCount,
    hermeticVmHalted' = hermeticVmHalted,
    trappedExitCount' = trappedExitCount,
    nonPortStdOsImports' = nonPortStdOsImports + 1,
    nonPortCondExpandOs' = nonPortCondExpandOs + 1,
  }
  action stepNegMutant5 = any { step, mutantNonPortOsEscape }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative Mutant Suite for 13-Slice Total Physical-World Decoupling:
// HostConsoleCap (`host.console`), `:std/net/*` Address Isolation, Pure-Scheme
// Lexical Path Expand/Normalize, Executable Resolution, and VM Intrinsics.

module total_console_address_path_runtime_decoupling_negative_mutants {
  // 13 orthogonal capability slices (0..12), slice 12 = host.console
  var activeSliceProvider: int -> int
  var consoleStackDepth: int
  var consoleStderrCount: int
  var consoleStdoutCount: int
  var consoleLastSnapshotCount: int
  var osFdWrites: int

  // Lexical path & network address & executable resolution & VM intrinsics
  var pathNormDepth: int
  var pathHasInteriorDotDot: bool
  var osPathSyscalls: int
  var rawStdNetEscapes: int
  var rawHardcodedOsBinEscapes: int
  var virtualGcCount: int
  var osVmIntrinsicEscapes: int

  val SLICES: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)

  action init = all {
    activeSliceProvider' = SLICES.mapBy(s => 0),
    consoleStackDepth' = 0,
    consoleStderrCount' = 0,
    consoleStdoutCount' = 0,
    consoleLastSnapshotCount' = 0,
    osFdWrites' = 0,
    pathNormDepth' = 0,
    pathHasInteriorDotDot' = false,
    osPathSyscalls' = 0,
    rawStdNetEscapes' = 0,
    rawHardcodedOsBinEscapes' = 0,
    virtualGcCount' = 0,
    osVmIntrinsicEscapes' = 0,
  }

  action pushConsoleScope = all {
    consoleStackDepth < 6,
    consoleStackDepth' = consoleStackDepth + 1,
    activeSliceProvider' = activeSliceProvider.set(12, consoleStackDepth + 1),
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }

  action popConsoleScope = all {
    consoleStackDepth > 0,
    consoleStackDepth' = consoleStackDepth - 1,
    activeSliceProvider' = activeSliceProvider.set(12, consoleStackDepth - 1),
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }

  action emitHermeticStderr = all {
    consoleStderrCount' = consoleStderrCount + 1,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }

  action snapshotHermeticStderr = all {
    consoleLastSnapshotCount' = consoleStderrCount,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    osFdWrites' = osFdWrites,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }

  action normalizeLexicalPathPush = all {
    pathNormDepth < 10,
    pathNormDepth' = pathNormDepth + 1,
    pathHasInteriorDotDot' = false,
    osPathSyscalls' = osPathSyscalls,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }

  action normalizeLexicalPathPop = all {
    pathNormDepth' = if (pathNormDepth > 0) pathNormDepth - 1 else 0,
    pathHasInteriorDotDot' = false,
    osPathSyscalls' = osPathSyscalls,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }

  action triggerHermeticGc = all {
    virtualGcCount' = virtualGcCount + 1,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
  }

  action step = any {
    pushConsoleScope,
    popConsoleScope,
    emitHermeticStderr,
    snapshotHermeticStderr,
    normalizeLexicalPathPush,
    normalizeLexicalPathPop,
    triggerHermeticGc,
  }

  val InvSafe = and {
    // 1. Slice 0..11 orthogonality under console scope mutations
    SLICES.exclude(Set(12)).forall(s => activeSliceProvider.get(s) == 0),
    activeSliceProvider.get(12) == consoleStackDepth,
    // 2. Hermetic console zero OS fd writes + monotonic transcript
    osFdWrites == 0,
    consoleLastSnapshotCount <= consoleStderrCount,
    // 3. Lexical path normalization zero OS syscalls + clean output
    osPathSyscalls == 0,
    not(pathHasInteriorDotDot),
    pathNormDepth >= 0,
    // 4. Zero raw :std/net/* and zero hardcoded OS bin paths
    rawStdNetEscapes == 0,
    rawHardcodedOsBinEscapes == 0,
    // 5. Zero raw VM intrinsics (##gc / ##process-statistics / ##foreign?)
    osVmIntrinsicEscapes == 0,
  }

  // NEG_MUTANT_1: Console stderr write leaks to physical OS fd 2
  action negMutant1ConsoleFdEscape = all {
    osFdWrites' = osFdWrites + 1,
    consoleStderrCount' = consoleStderrCount + 1,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }
  action stepMut1 = any { step, negMutant1ConsoleFdEscape }

  // NEG_MUTANT_2: Console snapshot drains and drops prior transcript (non-monotonic)
  action negMutant2TranscriptDrop = all {
    consoleStderrCount > 0,
    consoleLastSnapshotCount' = consoleStderrCount,
    consoleStderrCount' = 0,
    consoleStdoutCount' = consoleStdoutCount,
    osFdWrites' = osFdWrites,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }
  action stepMut2 = any { step, negMutant2TranscriptDrop }

  // NEG_MUTANT_3: Path normalization calls physical OS realpath() or leaves interior ..
  action negMutant3PathSyscallEscape = all {
    osPathSyscalls' = osPathSyscalls + 1,
    pathHasInteriorDotDot' = true,
    pathNormDepth' = pathNormDepth,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }
  action stepMut3 = any { step, negMutant3PathSyscallEscape }

  // NEG_MUTANT_4: Direct :std/net/address or hardcoded /usr/bin/env escape outside port
  action negMutant4NetOrBinEscape = all {
    rawStdNetEscapes' = rawStdNetEscapes + 1,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes + 1,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    virtualGcCount' = virtualGcCount,
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes,
  }
  action stepMut4 = any { step, negMutant4NetOrBinEscape }

  // NEG_MUTANT_5: Raw ##gc / ##process-statistics escape outside Tier-1 telemetry port
  action negMutant5VmIntrinsicEscape = all {
    osVmIntrinsicEscapes' = osVmIntrinsicEscapes + 1,
    virtualGcCount' = virtualGcCount + 1,
    activeSliceProvider' = activeSliceProvider,
    consoleStackDepth' = consoleStackDepth,
    consoleStderrCount' = consoleStderrCount,
    consoleStdoutCount' = consoleStdoutCount,
    consoleLastSnapshotCount' = consoleLastSnapshotCount,
    osFdWrites' = osFdWrites,
    pathNormDepth' = pathNormDepth,
    pathHasInteriorDotDot' = pathHasInteriorDotDot,
    osPathSyscalls' = osPathSyscalls,
    rawStdNetEscapes' = rawStdNetEscapes,
    rawHardcodedOsBinEscapes' = rawHardcodedOsBinEscapes,
  }
  action stepMut5 = any { step, negMutant5VmIntrinsicEscape }
}

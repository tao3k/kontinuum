// total_stdio_port_and_host_topology_negative_mutants.qnt
//
// Red-Blue adversarial Quint model verifying Kontinuum's 27-slice hermetic
// world closure across:
//   - Gate #46: zero raw `:std/io` imports outside `std/contracts/`
//   - Gate #47: zero raw `close-port` / `close-input-port` / `close-output-port` /
//               `read-subu8vector` / `write-subu8vector` outside `std/contracts/`
//   - Gate #48: zero hardcoded `.cache/` or `.gerbil/` path literals outside `std/contracts/`
//   - Gate #49: zero hardcoded loopback addresses (`127.0.0.1`/`localhost`) outside `std/contracts/`
//   - Gate #50: zero hardcoded host toolchain CLI executables outside `std/contracts/`
//   - Nested LIFO unwind restoration across all 27 capability slices

module total_stdio_port_and_host_topology_negative_mutants {
  pure val TOTAL_SLICES = 27
  pure val PHYSICAL_SLICES = 17
  pure val SUBSTRATE_SLICES = 10
  pure val MAX_NEST = 6

  var rawStdIoEscapes: int
  var rawPortOpEscapes: int
  var hardcodedPathEscapes: int
  var hardcodedLoopbackEscapes: int
  var hardcodedToolchainEscapes: int
  var activeHermeticSlices: int
  var nestDepth: int
  var baselineRestored: bool
  var bufferedWrittenBytes: int
  var bufferedReadBytes: int

  action init = all {
    rawStdIoEscapes' = 0,
    rawPortOpEscapes' = 0,
    hardcodedPathEscapes' = 0,
    hardcodedLoopbackEscapes' = 0,
    hardcodedToolchainEscapes' = 0,
    activeHermeticSlices' = TOTAL_SLICES,
    nestDepth' = 0,
    baselineRestored' = true,
    bufferedWrittenBytes' = 0,
    bufferedReadBytes' = 0,
  }

  // Safe transition 1: Enter nested 27-slice hermetic scope
  action enterHermeticScope = all {
    nestDepth < MAX_NEST,
    nestDepth' = nestDepth + 1,
    activeHermeticSlices' = TOTAL_SLICES,
    baselineRestored' = false,
    rawStdIoEscapes' = rawStdIoEscapes,
    rawPortOpEscapes' = rawPortOpEscapes,
    hardcodedPathEscapes' = hardcodedPathEscapes,
    hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
    hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
    bufferedWrittenBytes' = bufferedWrittenBytes,
    bufferedReadBytes' = bufferedReadBytes,
  }

  // Safe transition 2: Exit nested hermetic scope with exact LIFO restoration
  action exitHermeticScope = all {
    nestDepth > 0,
    nestDepth' = nestDepth - 1,
    activeHermeticSlices' = TOTAL_SLICES,
    baselineRestored' = (nestDepth - 1 == 0),
    rawStdIoEscapes' = rawStdIoEscapes,
    rawPortOpEscapes' = rawPortOpEscapes,
    hardcodedPathEscapes' = hardcodedPathEscapes,
    hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
    hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
    bufferedWrittenBytes' = bufferedWrittenBytes,
    bufferedReadBytes' = bufferedReadBytes,
  }

  // Safe transition 3: Polymorphic hermetic stream/port write & flush
  action writeHermeticStream = all {
    bufferedWrittenBytes < 64,
    bufferedWrittenBytes' = bufferedWrittenBytes + 4,
    bufferedReadBytes' = bufferedReadBytes,
    rawStdIoEscapes' = rawStdIoEscapes,
    rawPortOpEscapes' = rawPortOpEscapes,
    hardcodedPathEscapes' = hardcodedPathEscapes,
    hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
    hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
    activeHermeticSlices' = activeHermeticSlices,
    nestDepth' = nestDepth,
    baselineRestored' = baselineRestored,
  }

  // Safe transition 4: Polymorphic hermetic stream/port read preserving conservation
  action readHermeticStream = all {
    bufferedReadBytes < bufferedWrittenBytes,
    bufferedReadBytes' = bufferedReadBytes + 1,
    bufferedWrittenBytes' = bufferedWrittenBytes,
    rawStdIoEscapes' = rawStdIoEscapes,
    rawPortOpEscapes' = rawPortOpEscapes,
    hardcodedPathEscapes' = hardcodedPathEscapes,
    hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
    hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
    activeHermeticSlices' = activeHermeticSlices,
    nestDepth' = nestDepth,
    baselineRestored' = baselineRestored,
  }

  // Safe transition 5: Resolve virtual cache/runtime/models/loopback/toolchain via HostEndpointsAndPathsCap
  action queryHostTopologyCap = all {
    activeHermeticSlices == TOTAL_SLICES,
    rawStdIoEscapes' = rawStdIoEscapes,
    rawPortOpEscapes' = rawPortOpEscapes,
    hardcodedPathEscapes' = hardcodedPathEscapes,
    hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
    hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
    activeHermeticSlices' = activeHermeticSlices,
    nestDepth' = nestDepth,
    baselineRestored' = baselineRestored,
    bufferedWrittenBytes' = bufferedWrittenBytes,
    bufferedReadBytes' = bufferedReadBytes,
  }

  action step = any {
    enterHermeticScope,
    exitHermeticScope,
    writeHermeticStream,
    readHermeticStream,
    queryHostTopologyCap,
  }

  // Adversarial Negative Mutant 1: Raw `:std/io` import escapes outside `std/contracts/`
  action stepMut1 = any {
    step,
    all {
      rawStdIoEscapes' = rawStdIoEscapes + 1,
      rawPortOpEscapes' = rawPortOpEscapes,
      hardcodedPathEscapes' = hardcodedPathEscapes,
      hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
      hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
      activeHermeticSlices' = activeHermeticSlices,
      nestDepth' = nestDepth,
      baselineRestored' = baselineRestored,
      bufferedWrittenBytes' = bufferedWrittenBytes,
      bufferedReadBytes' = bufferedReadBytes,
    }
  }

  // Adversarial Negative Mutant 2: Raw `close-port`/`read-subu8vector`/`write-subu8vector` escape
  action stepMut2 = any {
    step,
    all {
      rawStdIoEscapes' = rawStdIoEscapes,
      rawPortOpEscapes' = rawPortOpEscapes + 1,
      hardcodedPathEscapes' = hardcodedPathEscapes,
      hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
      hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
      activeHermeticSlices' = activeHermeticSlices,
      nestDepth' = nestDepth,
      baselineRestored' = baselineRestored,
      bufferedWrittenBytes' = bufferedWrittenBytes,
      bufferedReadBytes' = bufferedReadBytes,
    }
  }

  // Adversarial Negative Mutant 3: Hardcoded `.cache/` or `.gerbil/` physical path literal escape
  action stepMut3 = any {
    step,
    all {
      rawStdIoEscapes' = rawStdIoEscapes,
      rawPortOpEscapes' = rawPortOpEscapes,
      hardcodedPathEscapes' = hardcodedPathEscapes + 1,
      hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
      hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
      activeHermeticSlices' = activeHermeticSlices,
      nestDepth' = nestDepth,
      baselineRestored' = baselineRestored,
      bufferedWrittenBytes' = bufferedWrittenBytes,
      bufferedReadBytes' = bufferedReadBytes,
    }
  }

  // Adversarial Negative Mutant 4: Hardcoded loopback IP or host toolchain CLI string escape
  action stepMut4 = any {
    step,
    all {
      rawStdIoEscapes' = rawStdIoEscapes,
      rawPortOpEscapes' = rawPortOpEscapes,
      hardcodedPathEscapes' = hardcodedPathEscapes,
      hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes + 1,
      hardcodedToolchainEscapes' = hardcodedToolchainEscapes + 1,
      activeHermeticSlices' = activeHermeticSlices,
      nestDepth' = nestDepth,
      baselineRestored' = baselineRestored,
      bufferedWrittenBytes' = bufferedWrittenBytes,
      bufferedReadBytes' = bufferedReadBytes,
    }
  }

  // Adversarial Negative Mutant 5: Incomplete world slice coverage (missing Slice #17) or broken LIFO unwind
  action stepMut5 = any {
    step,
    all {
      rawStdIoEscapes' = rawStdIoEscapes,
      rawPortOpEscapes' = rawPortOpEscapes,
      hardcodedPathEscapes' = hardcodedPathEscapes,
      hardcodedLoopbackEscapes' = hardcodedLoopbackEscapes,
      hardcodedToolchainEscapes' = hardcodedToolchainEscapes,
      activeHermeticSlices' = TOTAL_SLICES - 1,
      nestDepth' = 0,
      baselineRestored' = false,
      bufferedWrittenBytes' = bufferedWrittenBytes,
      bufferedReadBytes' = bufferedReadBytes,
    }
  }

  val InvSafe = and {
    rawStdIoEscapes == 0,
    rawPortOpEscapes == 0,
    hardcodedPathEscapes == 0,
    hardcodedLoopbackEscapes == 0,
    hardcodedToolchainEscapes == 0,
    activeHermeticSlices == TOTAL_SLICES,
    PHYSICAL_SLICES + SUBSTRATE_SLICES == TOTAL_SLICES,
    bufferedReadBytes <= bufferedWrittenBytes,
    (nestDepth == 0) implies baselineRestored,
  }
}

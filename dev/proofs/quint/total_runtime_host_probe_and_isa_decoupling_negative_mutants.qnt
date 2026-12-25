// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative-Mutant Quint Model for Total Runtime Host-Probe & ISA
// Capability Port Decoupling + Unified 25-Slice Total Hermetic World.
//
// Positive model (`stepSafe`) preserves `InvSafe` across arbitrary sequences of:
//   - Binding/unwinding the 25-slice `TotalHermeticWorldCap.` (15 physical +
//     8 substrate-control + 2 host-probe/ISA slices) with LIFO depth tracking.
//   - Dynamic CPU-count rebinds updating active `substrate-caps` poolThreads
//     without stale cache drift.
//   - Hermetic host-probe calls with zero OS fork / procfs escapes.
//   - Fail-closed ISA manifest validation (`policyBits == 0`).
//
// 5 Adversarial Negative Mutants (every one MUST be `[NEG-CAUGHT]`):
//   - `stepMut1`: non-substrate `runtime/` module imports `host-os-probe` directly.
//   - `stepMut2`: non-substrate `runtime/` module imports `substrate-bridge` directly.
//   - `stepMut3`: total hermetic world leaves one of the 25 slices native (`< 25`).
//   - `stepMut4`: hermetic host-probe executes an OS fork / procfs escape (`> 0`).
//   - `stepMut5`: ISA capability port accepts stale cached threads or nonzero `policyBits`.

module total_runtime_host_probe_and_isa_decoupling_negative_mutants {
  var worldDepth: int
  var activeHermeticSlices: int
  var savedSlicesStack: List[int]
  var nonSubHostOsProbeImports: int
  var nonSubIsaBridgeImports: int
  var hermeticOsForkEscapes: int
  var hostCpuCount: int
  var activeIsaPoolThreads: int
  var activeIsaPolicyBits: int

  val TOTAL_SLICES: int = 25

  action init = all {
    worldDepth' = 0,
    activeHermeticSlices' = 0,
    savedSlicesStack' = [],
    nonSubHostOsProbeImports' = 0,
    nonSubIsaBridgeImports' = 0,
    hermeticOsForkEscapes' = 0,
    hostCpuCount' = 8,
    activeIsaPoolThreads' = 8,
    activeIsaPolicyBits' = 0,
  }

  action enterTotalHermeticWorld(newCpus: int): bool = all {
    worldDepth < 4,
    newCpus >= 1,
    newCpus <= 64,
    worldDepth' = worldDepth + 1,
    savedSlicesStack' = append(savedSlicesStack, activeHermeticSlices),
    activeHermeticSlices' = TOTAL_SLICES,
    hostCpuCount' = newCpus,
    activeIsaPoolThreads' = newCpus,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    activeIsaPolicyBits' = 0,
  }

  action exitTotalHermeticWorld = all {
    worldDepth > 0,
    length(savedSlicesStack) == worldDepth,
    worldDepth' = worldDepth - 1,
    activeHermeticSlices' = savedSlicesStack[length(savedSlicesStack) - 1],
    savedSlicesStack' = slice(savedSlicesStack, 0, length(savedSlicesStack) - 1),
    hostCpuCount' = hostCpuCount,
    activeIsaPoolThreads' = hostCpuCount,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    activeIsaPolicyBits' = 0,
  }

  action hermeticHostProbeRead = all {
    worldDepth > 0,
    activeHermeticSlices == TOTAL_SLICES,
    worldDepth' = worldDepth,
    activeHermeticSlices' = activeHermeticSlices,
    savedSlicesStack' = savedSlicesStack,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    hostCpuCount' = hostCpuCount,
    activeIsaPoolThreads' = hostCpuCount,
    activeIsaPolicyBits' = 0,
  }

  action stepSafe = any {
    enterTotalHermeticWorld(4),
    enterTotalHermeticWorld(16),
    exitTotalHermeticWorld,
    hermeticHostProbeRead,
  }

  // Mutant 1: non-substrate runtime module directly imports host-os-probe
  action mut1DirectHostOsProbeImport = all {
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports + 1,
    worldDepth' = worldDepth,
    activeHermeticSlices' = activeHermeticSlices,
    savedSlicesStack' = savedSlicesStack,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    hostCpuCount' = hostCpuCount,
    activeIsaPoolThreads' = activeIsaPoolThreads,
    activeIsaPolicyBits' = activeIsaPolicyBits,
  }

  // Mutant 2: non-substrate runtime module directly imports substrate-bridge
  action mut2DirectIsaBridgeImport = all {
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports + 1,
    worldDepth' = worldDepth,
    activeHermeticSlices' = activeHermeticSlices,
    savedSlicesStack' = savedSlicesStack,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    hostCpuCount' = hostCpuCount,
    activeIsaPoolThreads' = activeIsaPoolThreads,
    activeIsaPolicyBits' = activeIsaPolicyBits,
  }

  // Mutant 3: total hermetic world forgets 1 of the 25 slices
  action mut3PartialHermeticWorld = all {
    worldDepth < 4,
    worldDepth' = worldDepth + 1,
    savedSlicesStack' = append(savedSlicesStack, activeHermeticSlices),
    activeHermeticSlices' = TOTAL_SLICES - 1,
    hostCpuCount' = hostCpuCount,
    activeIsaPoolThreads' = hostCpuCount,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    activeIsaPolicyBits' = 0,
  }

  // Mutant 4: hermetic host-probe leaks an OS fork / procfs read
  action mut4HermeticProbeOsForkEscape = all {
    worldDepth > 0,
    hermeticOsForkEscapes' = hermeticOsForkEscapes + 1,
    worldDepth' = worldDepth,
    activeHermeticSlices' = activeHermeticSlices,
    savedSlicesStack' = savedSlicesStack,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hostCpuCount' = hostCpuCount,
    activeIsaPoolThreads' = activeIsaPoolThreads,
    activeIsaPolicyBits' = activeIsaPolicyBits,
  }

  // Mutant 5: ISA capability port drifts with stale poolThreads or nonzero policyBits
  action mut5StaleIsaCacheOrPolicyLeak = all {
    worldDepth > 0,
    activeIsaPolicyBits' = 1,
    activeIsaPoolThreads' = hostCpuCount + 1,
    worldDepth' = worldDepth,
    activeHermeticSlices' = activeHermeticSlices,
    savedSlicesStack' = savedSlicesStack,
    nonSubHostOsProbeImports' = nonSubHostOsProbeImports,
    nonSubIsaBridgeImports' = nonSubIsaBridgeImports,
    hermeticOsForkEscapes' = hermeticOsForkEscapes,
    hostCpuCount' = hostCpuCount,
  }

  action stepMut1 = any { stepSafe, mut1DirectHostOsProbeImport }
  action stepMut2 = any { stepSafe, mut2DirectIsaBridgeImport }
  action stepMut3 = any { stepSafe, mut3PartialHermeticWorld }
  action stepMut4 = any { stepSafe, mut4HermeticProbeOsForkEscape }
  action stepMut5 = any { stepSafe, mut5StaleIsaCacheOrPolicyLeak }

  val InvSafe = and {
    nonSubHostOsProbeImports == 0,
    nonSubIsaBridgeImports == 0,
    hermeticOsForkEscapes == 0,
    activeIsaPolicyBits == 0,
    activeIsaPoolThreads == hostCpuCount,
    length(savedSlicesStack) == worldDepth,
    (worldDepth > 0) implies (activeHermeticSlices == TOTAL_SLICES),
    (worldDepth == 0) implies (activeHermeticSlices == 0),
  }
}

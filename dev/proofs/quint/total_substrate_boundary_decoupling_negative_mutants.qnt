// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative-Mutant Verification for Total Substrate-Bridge &
// Higher-Plane Physical Boundary Decoupling:
//   - Positive protocol: all 8 substrate-control Tier-1 POO capability slices
//     atomically bind and LIFO-unwind hermetically, non-runtime planes hold 0
//     direct imports of `runtime/substrate-bridge/*`, hermetic executable
//     resolution leaks 0 host POSIX search directories, and 0 hardcoded OS
//     install prefix paths exist outside `std/contracts/host-*`.
//   - 5 Negative Mutants (`stepMut1..stepMut5`): each injects a single concrete
//     architectural escape and MUST violate `InvSafe` (`[NEG-CAUGHT]`).

module total_substrate_boundary_decoupling_negative_mutants {
  pure val NUM_SLICES: int = 8
  pure val SLICE_IDS: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7)

  // Provider mode encoding: 0 = nativeDocked, 1 = hermeticVirtual
  var sliceModes: int -> int
  var savedModes: List[int -> int]
  var allHermeticClaimed: bool
  var nonRuntimeSubstrateImports: int
  var hardcodedOsPrefixOutsidePort: int
  var hermeticHostDirLeaks: int

  pure val nativeMap: int -> int =
    SLICE_IDS.mapBy(_ => 0)

  pure val hermeticMap: int -> int =
    SLICE_IDS.mapBy(_ => 1)

  pure def allEightHermetic(m: int -> int): bool =
    SLICE_IDS.forall(i => m.get(i) == 1)

  action init = all {
    sliceModes' = nativeMap,
    savedModes' = List(),
    allHermeticClaimed' = false,
    nonRuntimeSubstrateImports' = 0,
    hardcodedOsPrefixOutsidePort' = 0,
    hermeticHostDirLeaks' = 0,
  }

  // Positive step 1: atomically bind all 8 substrate-control slices hermetically.
  action enterHermeticSubstrateScope = all {
    savedModes.length() < 4,
    savedModes' = savedModes.append(sliceModes),
    sliceModes' = hermeticMap,
    allHermeticClaimed' = true,
    nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
    hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
    hermeticHostDirLeaks' = hermeticHostDirLeaks,
  }

  // Positive step 2: exact LIFO unwind of top substrate scope.
  action exitHermeticSubstrateScope = all {
    savedModes.length() > 0,
    val prev = savedModes[savedModes.length() - 1]
    all {
      sliceModes' = prev,
      savedModes' = savedModes.slice(0, savedModes.length() - 1),
      allHermeticClaimed' = allEightHermetic(prev),
      nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
      hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
      hermeticHostDirLeaks' = hermeticHostDirLeaks,
    }
  }

  // Positive step 3: resolve executable inside active HostProcessCap. (0 host dir leaks when hermetic).
  action resolveExecutableClean = all {
    sliceModes' = sliceModes,
    savedModes' = savedModes,
    allHermeticClaimed' = allHermeticClaimed,
    nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
    hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
    hermeticHostDirLeaks' = hermeticHostDirLeaks,
  }

  // Positive transition relation
  action step = any {
    enterHermeticSubstrateScope,
    exitHermeticSubstrateScope,
    resolveExecutableClean,
  }

  // Negative Mutant 1: models/ or server/ adds a direct import to runtime/substrate-bridge/*.
  action stepMut1 = all {
    sliceModes' = sliceModes,
    savedModes' = savedModes,
    allHermeticClaimed' = allHermeticClaimed,
    nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports + 1,
    hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
    hermeticHostDirLeaks' = hermeticHostDirLeaks,
  }

  // Negative Mutant 2: composite hermetic bind skips slice 7 while claiming all 8 are hermetic.
  action stepMut2 = all {
    savedModes.length() < 4,
    savedModes' = savedModes.append(sliceModes),
    sliceModes' = hermeticMap.set(7, 0),
    allHermeticClaimed' = true,
    nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
    hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
    hermeticHostDirLeaks' = hermeticHostDirLeaks,
  }

  // Negative Mutant 3: LIFO unwind drops saved stack frame and leaves hermetic state leaked.
  action stepMut3 = any {
    enterHermeticSubstrateScope,
    all {
      savedModes.length() > 0,
      sliceModes' = hermeticMap,
      savedModes' = savedModes.slice(0, savedModes.length() - 1),
      allHermeticClaimed' = false,
      nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
      hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
      hermeticHostDirLeaks' = hermeticHostDirLeaks,
    },
  }

  // Negative Mutant 4: hermetic resolveExecutable leaks host POSIX fallback directories.
  action stepMut4 = any {
    enterHermeticSubstrateScope,
    all {
      allHermeticClaimed,
      sliceModes' = sliceModes,
      savedModes' = savedModes,
      allHermeticClaimed' = allHermeticClaimed,
      nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
      hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort,
      hermeticHostDirLeaks' = hermeticHostDirLeaks + 4,
    },
  }

  // Negative Mutant 5: a server/ module embeds a hardcoded OS install prefix path outside host-*.
  action stepMut5 = all {
    sliceModes' = sliceModes,
    savedModes' = savedModes,
    allHermeticClaimed' = allHermeticClaimed,
    nonRuntimeSubstrateImports' = nonRuntimeSubstrateImports,
    hardcodedOsPrefixOutsidePort' = hardcodedOsPrefixOutsidePort + 1,
    hermeticHostDirLeaks' = hermeticHostDirLeaks,
  }

  // Master safety invariant verified across positive and all 5 negative mutants.
  val InvSafe: bool = and {
    nonRuntimeSubstrateImports == 0,
    hardcodedOsPrefixOutsidePort == 0,
    hermeticHostDirLeaks == 0,
    allHermeticClaimed == allEightHermetic(sliceModes),
    (savedModes.length() == 0) implies (not(allEightHermetic(sliceModes))),
  }
}

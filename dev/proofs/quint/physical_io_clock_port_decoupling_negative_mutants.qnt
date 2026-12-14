// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Adversarial Model & 5 Negative Mutants for Complete 7-Slice
// Physical-World I/O, Clock, Storage, Transport & Obsolete-Sidecar Eradication:
//   - 7 Orthogonal Physical Capability Slices (blindGpu, hostEnv, hostProcess,
//     hostTelemetry, hostClock, hostStorage, hostTransport)
//   - Deterministic Virtual Clock Monotonicity & Zero Wall-Clock Escape
//   - Hermetic In-Memory VFS Isolation & Zero Physical Disk Escape
//   - Hermetic Network Transport Zero Physical Socket Escape
//   - Complete Obsolete Sidecar Ghost Eradication

module physical_io_clock_port_decoupling_negative_mutants {
  // Slices:
  //   0=blindGpu, 1=hostEnv, 2=hostProcess, 3=hostTelemetry,
  //   4=hostClock, 5=hostStorage, 6=hostTransport
  // Providers: 0=unregistered, 1=livePhysical, 2=hermeticVirtual
  var slots: int -> int
  var savedSlot: int
  var scopedSlice: int
  var inScope: bool

  var vClockMs: int
  var prevVClockMs: int
  var vfsEntries: int
  var wallClockEscapes: int
  var diskEscapes: int
  var netEscapes: int
  var crossSliceClobbers: int
  var obsoleteSidecarRefs: int

  val SLICES = Set(0, 1, 2, 3, 4, 5, 6)

  action init = all {
    slots' = Map(0 -> 0, 1 -> 1, 2 -> 1, 3 -> 1, 4 -> 1, 5 -> 1, 6 -> 1),
    savedSlot' = 0,
    scopedSlice' = -1,
    inScope' = false,
    vClockMs' = 1000,
    prevVClockMs' = 1000,
    vfsEntries' = 0,
    wallClockEscapes' = 0,
    diskEscapes' = 0,
    netEscapes' = 0,
    crossSliceClobbers' = 0,
    obsoleteSidecarRefs' = 0,
  }

  action enterHermeticScope(s: int): bool = all {
    not(inScope),
    s.in(SLICES),
    savedSlot' = slots.get(s),
    scopedSlice' = s,
    inScope' = true,
    slots' = slots.set(s, 2),
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }

  action exitScope = all {
    inScope,
    slots' = slots.set(scopedSlice, savedSlot),
    savedSlot' = 0,
    scopedSlice' = -1,
    inScope' = false,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }

  action tickVirtualClock(delta: int): bool = all {
    slots.get(4) == 2,
    delta >= 0,
    delta <= 500,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    prevVClockMs' = vClockMs,
    vClockMs' = vClockMs + delta,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }

  action vfsWriteAtomicRename = all {
    slots.get(5) == 2,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries + 1,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }

  action hermeticTransportRpc = all {
    slots.get(6) == 2,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }

  action step = any {
    nondet s = SLICES.oneOf()
    enterHermeticScope(s),
    exitScope,
    nondet d = Set(0, 1, 10, 250).oneOf()
    tickVirtualClock(d),
    vfsWriteAtomicRename,
    hermeticTransportRpc,
  }

  // ── Safety Invariants ──────────────────────────────────────────────────────

  val invZeroWallClockEscape = wallClockEscapes == 0
  val invVirtualClockMonotonic = vClockMs >= prevVClockMs
  val invZeroDiskEscape = diskEscapes == 0
  val invZeroNetEscape = netEscapes == 0
  val invSevenSliceOrthogonality = crossSliceClobbers == 0
  val invZeroObsoleteSidecar = obsoleteSidecarRefs == 0
  val invScopeConsistency =
    (not(inScope) implies scopedSlice == -1) and
    (inScope implies (scopedSlice.in(SLICES) and slots.get(scopedSlice) == 2))

  val invAll = all {
    invZeroWallClockEscape,
    invVirtualClockMonotonic,
    invZeroDiskEscape,
    invZeroNetEscape,
    invSevenSliceOrthogonality,
    invZeroObsoleteSidecar,
    invScopeConsistency,
  }

  // ── 5 Explicit Negative Mutants (All MUST be caught) ──────────────────────

  // NEG_MUTANT_1: Raw wall-clock escape while virtual HostClockCap. is active
  action mutWallClockEscape = all {
    slots.get(4) == 2,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes + 1,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }
  action stepMutant1 = any { step, mutWallClockEscape }

  // NEG_MUTANT_2: Virtual clock regresses backwards (violates monotonicity)
  action mutClockRegression = all {
    slots.get(4) == 2,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    prevVClockMs' = vClockMs,
    vClockMs' = vClockMs - 1,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }
  action stepMutant2 = any { step, mutClockRegression }

  // NEG_MUTANT_3: Physical filesystem write escapes hermetic HostStorageCap.
  action mutDiskEscape = all {
    slots.get(5) == 2,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes + 1,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }
  action stepMutant3 = any { step, mutDiskEscape }

  // NEG_MUTANT_4: Physical TCP/HTTP socket escapes hermetic HostTransportCap.
  action mutNetEscape = all {
    slots.get(6) == 2,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes + 1,
    crossSliceClobbers' = crossSliceClobbers,
    obsoleteSidecarRefs' = obsoleteSidecarRefs,
  }
  action stepMutant4 = any { step, mutNetEscape }

  // NEG_MUTANT_5: Re-introducing obsolete 4-domain sidecar reference or
  // clobbering an orthogonal slice during port switch
  action mutObsoleteSidecarReintroduced = all {
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    vClockMs' = vClockMs,
    prevVClockMs' = prevVClockMs,
    vfsEntries' = vfsEntries,
    wallClockEscapes' = wallClockEscapes,
    diskEscapes' = diskEscapes,
    netEscapes' = netEscapes,
    crossSliceClobbers' = crossSliceClobbers + 1,
    obsoleteSidecarRefs' = obsoleteSidecarRefs + 1,
  }
  action stepMutant5 = any { step, mutObsoleteSidecarReintroduced }
}

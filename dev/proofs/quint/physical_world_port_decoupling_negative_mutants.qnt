// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Adversarial Model & 4 Negative Mutants for Kontinuum's Holistic
// Physical-World Port Decoupling Architecture:
//   - Sole-Edge FFI Confinement (BlindGpuDeviceCap. + blind-gpu-device-adapter)
//   - Unregistered Blind GPU Fail-Closed Sentinel Exactness
//   - Orthogonal Physical Capability Slices (blindGpu, hostEnv, hostProcess, hostTelemetry)
//   - Strict LIFO Scoped Override & Unwind Restoration + Zero Physical Escape

module physical_world_port_decoupling_negative_mutants {
  // Slices: 0=blindGpu, 1=hostEnv, 2=hostProcess, 3=hostTelemetry
  // Providers: 0=unregistered, 1=nativePhysical, 2=hermeticMock
  var slots: int -> int
  var savedSlot: int
  var scopedSlice: int
  var inScope: bool
  var physicalCalls: int
  var lastGpuStatus: int
  var lastGpuProv: int
  var hermeticPhysicalEscape: int
  var directFfiViolations: int
  var crossSliceClobber: int

  val SLICES = Set(0, 1, 2, 3)

  action init = all {
    slots' = Map(0 -> 0, 1 -> 1, 2 -> 1, 3 -> 1),
    savedSlot' = 0,
    scopedSlice' = -1,
    inScope' = false,
    physicalCalls' = 0,
    lastGpuStatus' = -1,
    lastGpuProv' = 0,
    hermeticPhysicalEscape' = 0,
    directFfiViolations' = 0,
    crossSliceClobber' = 0,
  }

  // Dock native physical blind GPU adapter onto slice 0 (sole allowed edge)
  action dockNativeGpu = all {
    not(inScope),
    slots' = slots.set(0, 1),
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    physicalCalls' = physicalCalls,
    lastGpuStatus' = lastGpuStatus,
    lastGpuProv' = lastGpuProv,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    directFfiViolations' = directFfiViolations,
    crossSliceClobber' = crossSliceClobber,
  }

  // Enter hermetic scoped override on any slice s
  action enterHermeticScope(s: int): bool = all {
    not(inScope),
    s.in(SLICES),
    savedSlot' = slots.get(s),
    scopedSlice' = s,
    inScope' = true,
    slots' = slots.set(s, 2),
    physicalCalls' = physicalCalls,
    lastGpuStatus' = lastGpuStatus,
    lastGpuProv' = lastGpuProv,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    directFfiViolations' = directFfiViolations,
    crossSliceClobber' = crossSliceClobber,
  }

  // Invoke slice s while in or out of scope
  action invokeSlice(s: int): bool = all {
    s.in(SLICES),
    val prov = slots.get(s)
    all {
      slots' = slots,
      savedSlot' = savedSlot,
      scopedSlice' = scopedSlice,
      inScope' = inScope,
      physicalCalls' = if (prov == 1) physicalCalls + 1 else physicalCalls,
      lastGpuStatus' =
        if (s == 0) (if (prov == 0) -1 else 0)
        else lastGpuStatus,
      lastGpuProv' = if (s == 0) prov else lastGpuProv,
      hermeticPhysicalEscape' =
        if (inScope and s == scopedSlice and prov == 1)
          hermeticPhysicalEscape + 1
        else hermeticPhysicalEscape,
      directFfiViolations' = directFfiViolations,
      crossSliceClobber' = crossSliceClobber,
    }
  }

  // Normal exit or exception unwind from scoped override: MUST restore savedSlot
  action exitScope = all {
    inScope,
    slots' = slots.set(scopedSlice, savedSlot),
    savedSlot' = 0,
    scopedSlice' = -1,
    inScope' = false,
    physicalCalls' = physicalCalls,
    lastGpuStatus' = lastGpuStatus,
    lastGpuProv' = lastGpuProv,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    directFfiViolations' = directFfiViolations,
    crossSliceClobber' = crossSliceClobber,
  }

  action step = any {
    dockNativeGpu,
    nondet s = SLICES.oneOf()
    enterHermeticScope(s),
    nondet s = SLICES.oneOf()
    invokeSlice(s),
    exitScope,
  }

  // ── Core Safety Invariants ─────────────────────────────────────────────────

  val invZeroDirectFfiBypass = directFfiViolations == 0

  val invUnregisteredGpuFailClosed =
    (lastGpuProv == 0) implies (lastGpuStatus == -1)

  val invScopedSliceIsHermetic =
    inScope implies (slots.get(scopedSlice) == 2)

  val invZeroHermeticPhysicalEscape = hermeticPhysicalEscape == 0

  val invZeroCrossSliceClobber = crossSliceClobber == 0

  val invSafeAll = and {
    invZeroDirectFfiBypass,
    invUnregisteredGpuFailClosed,
    invScopedSliceIsHermetic,
    invZeroHermeticPhysicalEscape,
    invZeroCrossSliceClobber,
  }

  // ── 4 Explicit Red-Blue Negative Mutants (MUST be falsified!) ──────────────

  // NEG_MUTANT_1: Control-plane module imports csrc/ffi directly, bypassing adapter
  action negMutant1DirectFfiBypass = all {
    directFfiViolations' = directFfiViolations + 1,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    physicalCalls' = physicalCalls,
    lastGpuStatus' = lastGpuStatus,
    lastGpuProv' = lastGpuProv,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    crossSliceClobber' = crossSliceClobber,
  }

  // NEG_MUTANT_2: Unregistered GPU returns 0 instead of fail-closed -1
  action negMutant2UnregisteredGpuReturnsZero = all {
    slots.get(0) == 0,
    lastGpuProv' = 0,
    lastGpuStatus' = 0,
    slots' = slots,
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    physicalCalls' = physicalCalls,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    directFfiViolations' = directFfiViolations,
    crossSliceClobber' = crossSliceClobber,
  }

  // NEG_MUTANT_3: Scoped override leaks physical provider while in hermetic scope
  action negMutant3ScopeLeakOnUnwind = all {
    inScope,
    slots' = slots.set(scopedSlice, 1),
    savedSlot' = savedSlot,
    scopedSlice' = scopedSlice,
    inScope' = inScope,
    physicalCalls' = physicalCalls,
    lastGpuStatus' = lastGpuStatus,
    lastGpuProv' = lastGpuProv,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    directFfiViolations' = directFfiViolations,
    crossSliceClobber' = crossSliceClobber,
  }

  // NEG_MUTANT_4: Overriding hostEnv clobbers blindGpu slice (breaks orthogonality)
  action negMutant4CrossSliceClobber = all {
    not(inScope),
    slots' = slots.set(1, 2).set(0, 2),
    savedSlot' = slots.get(1),
    scopedSlice' = 1,
    inScope' = true,
    physicalCalls' = physicalCalls,
    lastGpuStatus' = lastGpuStatus,
    lastGpuProv' = lastGpuProv,
    hermeticPhysicalEscape' = hermeticPhysicalEscape,
    directFfiViolations' = directFfiViolations,
    crossSliceClobber' = crossSliceClobber + 1,
  }

  action stepWithNegMutant1 = any { step, negMutant1DirectFfiBypass }
  action stepWithNegMutant2 = any { step, negMutant2UnregisteredGpuReturnsZero }
  action stepWithNegMutant3 = any { step, negMutant3ScopeLeakOnUnwind }
  action stepWithNegMutant4 = any { step, negMutant4CrossSliceClobber }
}

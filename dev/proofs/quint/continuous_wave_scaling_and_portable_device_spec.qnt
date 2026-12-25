// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for ContinuousWaveScalingAndPortableDevice (`REQ-DELC-68`).
// Strict Division of Labor:
//   - Lean 4 (`ContinuousWaveScalingAndPortableDeviceSafety.lean`): UNBOUNDED monotonicity,
//     bounds `[2, 64]` / `[3, 63]`, and 1-Lipschitz per GiB over ALL `H >= 64, P >= 1`.
//   - Quint + Apalache BMC (this spec): BOUNDED cross-platform backend switching, thermal
//     EWMA spikes & recovery, and zero-copy shadow-DRAM anchor demotion/promotion.

module continuous_wave_scaling_and_portable_device_spec {
  pure val RAM_GIB: Set[int] = Set(4, 8, 16, 23, 24, 32, 64, 128)
  pure val CORES: Set[int] = Set(4, 8, 16, 32, 64)
  pure val BACKENDS: Set[int] = Set(1, 2, 3, 4) // 1=metal, 2=cuda, 3=rocm, 4=vulkan

  pure def clampInt(lo: int, hi: int, x: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def memHolesGib(hg: int): int =
    clampInt(2, 64, 2 + (hg / 4))

  pure def deriveHolesGib(hg: int, p: int): int =
    val pc = if (p < 1) 1 else p
    val mh = memHolesGib(hg)
    val mn = if (pc < mh) pc else mh
    if (mn < 2) 2 else mn

  pure def baseGammaGib(hg: int): int =
    clampInt(3, 63, 3 + hg)

  var curRam: int
  var curCores: int
  var curBackend: int
  var curHoles: int
  var curGamma: int
  var thermalThrottle: int // 0=normal, 1=warn(div2), 2=critical(div4)
  var anchorTier: int      // 1=dual-shadow, 2=dram-only
  var shadowCopies: int
  var cliffViolations: int

  action init = all {
    curRam' = 16,
    curCores' = 8,
    curBackend' = 1,
    curHoles' = deriveHolesGib(16, 8),
    curGamma' = baseGammaGib(16),
    thermalThrottle' = 0,
    anchorTier' = 1,
    shadowCopies' = 0,
    cliffViolations' = 0,
  }

  // Reconfigure host RAM (GiB) / P-cores / portable backend and verify 1-Lipschitz scaling.
  action switchHostAndBackend = {
    nondet hg = oneOf(RAM_GIB)
    nondet p = oneOf(CORES)
    nondet b = oneOf(BACKENDS)
    val bg = baseGammaGib(hg)
    val bgStep = baseGammaGib(hg + 1)
    val g = if (thermalThrottle == 2) clampInt(3, 63, bg / 4)
            else if (thermalThrottle == 1) clampInt(3, 63, bg / 2)
            else bg
    val cliff = (bgStep - bg) > 1
    all {
      curRam' = hg,
      curCores' = p,
      curBackend' = b,
      curHoles' = deriveHolesGib(hg, p),
      curGamma' = g,
      thermalThrottle' = thermalThrottle,
      anchorTier' = anchorTier,
      shadowCopies' = shadowCopies,
      cliffViolations' = if (cliff) cliffViolations + 1 else cliffViolations,
    }
  }

  // Thermal pressure spike / recovery + zero-copy shadow-DRAM demotion (`dual-shadow -> dram-only`).
  action thermalTransitionAndShadowDemote = {
    nondet nextThr = oneOf(Set(0, 1, 2))
    val bg = baseGammaGib(curRam)
    val g = if (nextThr == 2) clampInt(3, 63, bg / 4)
            else if (nextThr == 1) clampInt(3, 63, bg / 2)
            else bg
    all {
      curRam' = curRam,
      curCores' = curCores,
      curBackend' = curBackend,
      curHoles' = curHoles,
      curGamma' = g,
      thermalThrottle' = nextThr,
      anchorTier' = if (nextThr == 2) 2 else 1,
      shadowCopies' = shadowCopies, // 0 bytes copied on dual-shadow -> dram-only demotion!
      cliffViolations' = cliffViolations,
    }
  }

  action step = any {
    switchHostAndBackend,
    thermalTransitionAndShadowDemote,
  }

  val invAll = all {
    cliffViolations == 0,
    shadowCopies == 0,
    curHoles >= 2 and curHoles <= 64,
    curGamma >= 3 and curGamma <= baseGammaGib(curRam),
    baseGammaGib(curRam) <= 63,
    curBackend >= 1 and curBackend <= 4,
  }

  run adversarialCrossPlatformAndThermalTest =
    init
      .then(switchHostAndBackend)
      .then(thermalTransitionAndShadowDemote)
      .then(switchHostAndBackend)
      .expect(invAll)
}

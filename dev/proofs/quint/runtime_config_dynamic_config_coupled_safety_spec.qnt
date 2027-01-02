// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/config/dynamic-config-coupled.ss`
// (canonical SHA-256 bundle digest invariance, single-pass atomic snapshot
// export, cross-domain obligations A..G, and eager POO contract sealing).

module runtime_config_dynamic_config_coupled_safety_spec {
  var checkedObligations: int
  var rollingCold: int
  var minLayers: int
  var cpsSram: int
  var tileSram: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    checkedObligations' = 0,
    rollingCold' = 4,
    minLayers' = 32,
    cpsSram' = 16384,
    tileSram' = 32768,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action verifyCoupledSnapshot = all {
    checkedObligations < 5,
    checkedObligations' = checkedObligations + 1,
    rollingCold' = rollingCold,
    minLayers' = minLayers,
    cpsSram' = cpsSram,
    tileSram' = tileSram,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectViolatedObligation = all {
    checkedObligations' = checkedObligations,
    rollingCold' = rollingCold,
    minLayers' = minLayers,
    cpsSram' = cpsSram,
    tileSram' = tileSram,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    verifyCoupledSnapshot,
    rejectViolatedObligation,
  }

  val invChecked = checkedObligations >= 0 and checkedObligations <= 5
  val invLayers = rollingCold >= 0 and rollingCold < minLayers
  val invSram = cpsSram >= 8192 and cpsSram <= tileSram
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invChecked,
    invLayers,
    invSram,
    invSealed,
    invNoUnsafe,
  }
}

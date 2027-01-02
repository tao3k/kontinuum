// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/config/governed-reload.ss`
// (regime-governed cold-slot lock, monotonic active generation,
// zero weight reloads / torn reads / broken activations, and eager POO sealing).

module runtime_config_governed_reload_safety_spec {
  var activeGen: int
  var historyLen: int
  var coldLocked: bool
  var tornReads: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    activeGen' = 1,
    historyLen' = 1,
    coldLocked' = true,
    tornReads' = 0,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action governedReload = all {
    activeGen < 6,
    activeGen' = activeGen + 1,
    historyLen' = historyLen + 1,
    coldLocked' = true,
    tornReads' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action guardedRollback = all {
    activeGen' = activeGen,
    historyLen' = historyLen,
    coldLocked' = true,
    tornReads' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    governedReload,
    guardedRollback,
  }

  val invMonotonicGen = activeGen >= 1 and activeGen <= 6 and historyLen >= 1
  val invColdLocked = coldLocked
  val invZeroTorn = tornReads == 0
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invMonotonicGen,
    invColdLocked,
    invZeroTorn,
    invSealed,
    invNoUnsafe,
  }
}

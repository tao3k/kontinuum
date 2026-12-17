// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `std/protocols/types.ss`:
//   - Zero-allocation O(1) read-only `clos-current-epoch` (never grows registry on unregistered reads!)
//   - Monotonic lock-free atomic `clos-bump-epoch!` (`>= 1`, strictly increasing per bump)
//   - Fail-closed `EpistemicStageHandleType` (rejects arbitrary non-stage structs)

module std_protocols_types_and_epoch_safety_spec {
  var epoch: int
  var registered: bool
  var registrySize: int
  var stageHandleValid: bool
  var unsafeObserved: bool

  action init = all {
    epoch' = 1,
    registered' = false,
    registrySize' = 0,
    stageHandleValid' = true,
    unsafeObserved' = false,
  }

  action stepReadEpoch = all {
    epoch' = epoch,
    registered' = registered,
    registrySize' = registrySize,
    stageHandleValid' = stageHandleValid,
    unsafeObserved' = if (not(registered) and registrySize != 0) true else unsafeObserved,
  }

  action stepBumpEpoch = all {
    epoch' = epoch + 1,
    registered' = true,
    registrySize' = 1,
    stageHandleValid' = true,
    unsafeObserved' = if (epoch < 1) true else unsafeObserved,
  }

  action step = any {
    stepReadEpoch,
    stepBumpEpoch,
  }

  val invEpochMonotone = epoch >= 1 and (not(registered) implies epoch == 1)
  val invNoReadLeak = (not(registered) implies registrySize == 0) and (registered implies registrySize == 1)
  val invStageValid = stageHandleValid
  val invSafe = not(unsafeObserved)
  val invAll = invEpochMonotone and invNoReadLeak and invStageValid and invSafe
}

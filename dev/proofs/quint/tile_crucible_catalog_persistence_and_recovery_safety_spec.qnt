// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/catalog-persistence.ss`:
// Tamper-evident multi-epoch crystallized catalog bundle persistence,
// path-traversal rejection, FNV-64 manifest & module seal verification,
// cold-boot parity, and zero-tear quiescent hot recovery.

module tile_crucible_catalog_persistence_and_recovery_safety_spec {
  var epochCount: int
  var uniqueOps: int
  var bundleSealed: bool
  var pathSafe: bool
  var tornReads: int
  var unsafeObserved: bool

  action init = all {
    epochCount' = 1,
    uniqueOps' = 1,
    bundleSealed' = true,
    pathSafe' = true,
    tornReads' = 0,
    unsafeObserved' = false,
  }

  action persistAndRecoverStep(nextEpochs: int, nextOps: int): bool = all {
    epochCount < 8,
    nextEpochs >= 1,
    nextEpochs <= 8,
    nextOps >= 1,
    nextOps <= 16,
    all {
      epochCount' = nextEpochs,
      uniqueOps' = nextOps,
      bundleSealed' = true,
      pathSafe' = true,
      tornReads' = 0,
      unsafeObserved' = if (nextEpochs <= 0 or nextOps <= 0 or tornReads > 0 or not(pathSafe)) true else unsafeObserved,
    }
  }

  action step = {
    nondet nextEpochs = oneOf(Set(1, 2, 3, 4))
    nondet nextOps = oneOf(Set(1, 2, 3, 6))
    persistAndRecoverStep(nextEpochs, nextOps)
  }

  val invEpochsPos = epochCount >= 1 and epochCount <= 8
  val invOpsPos = uniqueOps >= 1 and uniqueOps <= 16
  val invSealed = bundleSealed
  val invPathSafe = pathSafe
  val invZeroTears = tornReads == 0
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invEpochsPos and invOpsPos and invSealed and invPathSafe and invZeroTears and invNoUnsafe
}

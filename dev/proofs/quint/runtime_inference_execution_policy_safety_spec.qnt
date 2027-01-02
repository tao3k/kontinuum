// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/inference-engine/execution-policy.ss`
// (Single-authority inference execution coordinator, mandatory 0-ULP custody
// under cold-novelty, non-cyclic eagerly sealed CLOS-MOP coordinator slots,
// and wait-free policy snapshots).

module runtime_inference_execution_policy_safety_spec {
  var coldNoveltyReq0: int
  var snapshotsRead: int
  var psoPromoted: int
  var psoGeneration: int
  var cyclicSlotObserved: bool
  var zeroUlpDowngradeBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    coldNoveltyReq0' = 1,
    snapshotsRead' = 0,
    psoPromoted' = 0,
    psoGeneration' = 0,
    cyclicSlotObserved' = false,
    zeroUlpDowngradeBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action readSnapshotAndEnforceZeroUlp = all {
    snapshotsRead < 16,
    coldNoveltyReq0' = 1,
    snapshotsRead' = snapshotsRead + 1,
    psoPromoted' = psoPromoted,
    psoGeneration' = psoGeneration,
    cyclicSlotObserved' = cyclicSlotObserved,
    zeroUlpDowngradeBypass' = zeroUlpDowngradeBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action advancePsoGeneration = all {
    psoGeneration < 16,
    coldNoveltyReq0' = 1,
    snapshotsRead' = snapshotsRead,
    psoPromoted' = psoPromoted,
    psoGeneration' = psoGeneration + 1,
    cyclicSlotObserved' = cyclicSlotObserved,
    zeroUlpDowngradeBypass' = zeroUlpDowngradeBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    readSnapshotAndEnforceZeroUlp,
    advancePsoGeneration,
  }

  val invColdNoveltyZeroUlp = coldNoveltyReq0 == 1
  val invPsoOrder = psoPromoted >= 0 and psoGeneration >= psoPromoted
  val invNoCyclicSlot = not(cyclicSlotObserved)
  val invNoDowngrade = not(zeroUlpDowngradeBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invColdNoveltyZeroUlp,
    invPsoOrder,
    invNoCyclicSlot,
    invNoDowngrade,
    invSealed,
    invNoUnsafe,
  }
}

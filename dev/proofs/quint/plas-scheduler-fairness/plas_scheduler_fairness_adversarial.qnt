// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `plas_scheduler_fairness.qnt` (ADR-0049).
// Verifies all 5 injected scheduler & Radix LRU bugs break their invariants.

module plas_scheduler_fairness_adversarial {
  import plas_scheduler_fairness.* from "./plas_scheduler_fairness"

  action mutAllowDupProg: bool = all {
    activeIds' = activeIds,
    dupAccepted' = true,
    attWrapped' = attWrapped,
    remBefore' = remBefore,
    remAfter' = remAfter,
    lastPicked' = lastPicked,
    radixU64MaxStuck' = radixU64MaxStuck,
    smpShardOverlap' = smpShardOverlap,
    stepCount' = stepCount + 1,
  }

  action mutAttainedWrap: bool = all {
    activeIds' = activeIds,
    dupAccepted' = dupAccepted,
    attWrapped' = true,
    remBefore' = remBefore,
    remAfter' = remAfter,
    lastPicked' = lastPicked,
    radixU64MaxStuck' = radixU64MaxStuck,
    smpShardOverlap' = smpShardOverlap,
    stepCount' = stepCount + 1,
  }

  action mutRemLeak: bool = all {
    activeIds' = activeIds,
    dupAccepted' = dupAccepted,
    attWrapped' = attWrapped,
    remBefore' = 5,
    remAfter' = 5,
    lastPicked' = 2,
    radixU64MaxStuck' = radixU64MaxStuck,
    smpShardOverlap' = smpShardOverlap,
    stepCount' = stepCount + 1,
  }

  action mutRadixU64MaxStuck: bool = all {
    activeIds' = activeIds,
    dupAccepted' = dupAccepted,
    attWrapped' = attWrapped,
    remBefore' = remBefore,
    remAfter' = remAfter,
    lastPicked' = lastPicked,
    radixU64MaxStuck' = true,
    smpShardOverlap' = smpShardOverlap,
    stepCount' = stepCount + 1,
  }

  action mutSmpShardCollision: bool = all {
    activeIds' = activeIds,
    dupAccepted' = dupAccepted,
    attWrapped' = attWrapped,
    remBefore' = remBefore,
    remAfter' = remAfter,
    lastPicked' = lastPicked,
    radixU64MaxStuck' = radixU64MaxStuck,
    smpShardOverlap' = true,
    stepCount' = stepCount + 1,
  }

  run catchAllowDupProgTest =
    init.then(mutAllowDupProg).expect(not(invNoDupActiveProg))

  run catchAttainedWrapTest =
    init.then(mutAttainedWrap).expect(not(invAttainedMonotone))

  run catchRemLeakTest =
    init.then(mutRemLeak).expect(not(invRemainingConserved))

  run catchRadixU64MaxStuckTest =
    init.then(mutRadixU64MaxStuck).expect(not(invRadixU64MaxEvictable))

  run catchSmpShardCollisionTest =
    init.then(mutSmpShardCollision).expect(not(invSmpShardsDisjoint))
}

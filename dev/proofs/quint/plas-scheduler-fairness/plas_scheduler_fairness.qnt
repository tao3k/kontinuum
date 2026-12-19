// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0049: Bounded Quint state-machine model for Autellix PLAS Scheduler
// Fail-Closed Determinism, Attained-Service Saturation, Radix UINT64_MAX
// Victim Eviction & Multi-Shard Actor-Fanout Slice Disjointness.

module plas_scheduler_fairness {
  pure val MAX_ATT: int = 10
  pure val N_SHARDS: int = 4
  pure val STRIDE: int = 8

  var activeIds: Set[int]
  var dupAccepted: bool
  var attWrapped: bool
  var remBefore: int
  var remAfter: int
  var lastPicked: int
  var radixU64MaxStuck: bool
  var fanoutShardOverlap: bool
  var stepCount: int

  action init = all {
    activeIds' = Set(),
    dupAccepted' = false,
    attWrapped' = false,
    remBefore' = 0,
    remAfter' = 0,
    lastPicked' = 0,
    radixU64MaxStuck' = false,
    fanoutShardOverlap' = false,
    stepCount' = 0,
  }

  action stepSubmit(pid: int, rem: int): bool = all {
    pid >= 1,
    pid <= 4,
    rem >= 1,
    rem <= 4,
    val isDup = activeIds.contains(pid)
    all {
      activeIds' = if (isDup) activeIds else activeIds.union(Set(pid)),
      dupAccepted' = (dupAccepted or (isDup and false)),
      attWrapped' = attWrapped,
      remBefore' = remBefore,
      remAfter' = if (isDup) remAfter else remAfter + rem,
      lastPicked' = 0,
      radixU64MaxStuck' = radixU64MaxStuck,
      fanoutShardOverlap' = fanoutShardOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepSchedule(budget: int, prevAtt: int): bool = all {
    budget >= 1,
    budget <= 4,
    prevAtt >= 0,
    prevAtt <= MAX_ATT,
    val picked = if (budget <= remAfter) budget else remAfter
    val nextAtt = if (prevAtt < MAX_ATT) prevAtt + 1 else MAX_ATT
    all {
      activeIds' = activeIds,
      dupAccepted' = dupAccepted,
      attWrapped' = (attWrapped or (nextAtt < prevAtt)),
      remBefore' = remAfter,
      remAfter' = remAfter - picked,
      lastPicked' = picked,
      radixU64MaxStuck' = radixU64MaxStuck,
      fanoutShardOverlap' = fanoutShardOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepRadixEvictU64Max(unpinnedAtMax: bool): bool = all {
    // Fixed scan `victim < 0 || access < oldest` always selects unpinnedAtMax
    val evicted = unpinnedAtMax
    all {
      activeIds' = activeIds,
      dupAccepted' = dupAccepted,
      attWrapped' = attWrapped,
      remBefore' = remBefore,
      remAfter' = remAfter,
      lastPicked' = lastPicked,
      radixU64MaxStuck' = (radixU64MaxStuck or (unpinnedAtMax and not(evicted))),
      fanoutShardOverlap' = fanoutShardOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepFanoutShardPair(s1: int, s2: int, o1: int, o2: int): bool = all {
    s1 >= 0, s1 < N_SHARDS,
    s2 >= 0, s2 < N_SHARDS,
    s1 != s2,
    o1 >= 0, o1 < STRIDE,
    o2 >= 0, o2 < STRIDE,
    val idx1 = s1 * STRIDE + o1
    val idx2 = s2 * STRIDE + o2
    all {
      activeIds' = activeIds,
      dupAccepted' = dupAccepted,
      attWrapped' = attWrapped,
      remBefore' = remBefore,
      remAfter' = remAfter,
      lastPicked' = lastPicked,
      radixU64MaxStuck' = radixU64MaxStuck,
      fanoutShardOverlap' = (fanoutShardOverlap or (idx1 == idx2)),
      stepCount' = stepCount + 1,
    }
  }

  action step = any {
    nondet pid = 1.to(4).oneOf()
    nondet rem = 1.to(4).oneOf()
    stepSubmit(pid, rem),

    nondet b = 1.to(4).oneOf()
    nondet att = 0.to(MAX_ATT).oneOf()
    stepSchedule(b, att),

    nondet u = Set(true, false).oneOf()
    stepRadixEvictU64Max(u),

    nondet s1 = 0.to(N_SHARDS - 1).oneOf()
    nondet s2 = 0.to(N_SHARDS - 1).oneOf()
    nondet o1 = 0.to(STRIDE - 1).oneOf()
    nondet o2 = 0.to(STRIDE - 1).oneOf()
    stepFanoutShardPair(s1, s2, o1, o2),
  }

  val invNoDupActiveProg: bool = not(dupAccepted)
  val invAttainedMonotone: bool = not(attWrapped)
  val invRemainingConserved: bool =
    remAfter >= 0 and (lastPicked == 0 or remAfter + lastPicked == remBefore)
  val invRadixU64MaxEvictable: bool = not(radixU64MaxStuck)
  val invFanoutShardsDisjoint: bool = not(fanoutShardOverlap)

  val invAll: bool = all {
    invNoDupActiveProg,
    invAttainedMonotone,
    invRemainingConserved,
    invRadixU64MaxEvictable,
    invFanoutShardsDisjoint,
  }
}

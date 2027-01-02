// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `std/telemetry/collector.ss`:
// Fail-closed still-slab telemetry sink capacity, bounds-checked slot indexing,
// 60-bit saturating counter/sum accumulation, and zero-alloc Prometheus export.

module std_telemetry_collector_safety_spec {
  var capacity: int
  var usedSlots: int
  var slotCount: int
  var slotSum: int
  var u60Max: int
  var unsafeObserved: bool

  action init: bool = all {
    capacity' = 4,
    usedSlots' = 1,
    slotCount' = 0,
    slotSum' = 0,
    u60Max' = 1000000,
    unsafeObserved' = false,
  }

  action stepRecord(valIn: int): bool = all {
    valIn >= 0,
    valIn <= u60Max,
    usedSlots <= capacity,
    capacity' = capacity,
    usedSlots' = usedSlots,
    slotCount' = if (slotCount + 1 > u60Max) u60Max else slotCount + 1,
    slotSum' = if (slotSum + valIn > u60Max) u60Max else slotSum + valIn,
    u60Max' = u60Max,
    unsafeObserved' = if (capacity <= 0 or usedSlots > capacity or valIn < 0 or slotCount > u60Max or slotSum > u60Max) true else unsafeObserved,
  }

  action stepRegister: bool = all {
    usedSlots < capacity,
    capacity' = capacity,
    usedSlots' = usedSlots + 1,
    slotCount' = slotCount,
    slotSum' = slotSum,
    u60Max' = u60Max,
    unsafeObserved' = unsafeObserved,
  }

  action stepReset: bool = all {
    capacity' = capacity,
    usedSlots' = usedSlots,
    slotCount' = 0,
    slotSum' = 0,
    u60Max' = u60Max,
    unsafeObserved' = unsafeObserved,
  }

  action step: bool = any {
    stepRecord(42),
    stepRecord(1000000),
    stepRegister,
    stepReset,
  }

  val invCapacity = capacity > 0 and usedSlots >= 0 and usedSlots <= capacity
  val invSaturating = slotCount >= 0 and slotCount <= u60Max and slotSum >= 0 and slotSum <= u60Max
  val invGuard = not(unsafeObserved)
  val invAll = invCapacity and invSaturating and invGuard
}

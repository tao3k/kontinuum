// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for EMMU Demand-Paged Zero-Copy mmap Expert VM
// Governor (`REQ-EMMU-17..18`) with Tri-Domain QSBR & Hard RSS Budget Ceiling.

module epistemic_mmu_expert_vm {
  // Expert states: 0 = COLD_NVME, 1 = RESIDENT, 2 = RETIRED_WAIT_QSBR
  type Slot = {
    pinned: bool,
    state: int,
    bytes: int,
    retireEpoch: int
  }

  pure val SLOTS: Set[int] = Set(0, 1, 2, 3, 4, 5) // slot 0 = pinned backbone
  pure val MAX_EXPERT_BUDGET: int = 300
  pure val SLOT_BYTES: int = 100

  var slots: int -> Slot
  var cpuEpoch: int
  var gpuEpoch: int
  var residentExpertBytes: int
  var pinnedEvictions: int
  var unsafeQsbrEvictions: int

  action init = all {
    slots' = Map(
      0 -> { pinned: true,  state: 1, bytes: 200, retireEpoch: 0 },
      1 -> { pinned: false, state: 0, bytes: SLOT_BYTES, retireEpoch: 0 },
      2 -> { pinned: false, state: 0, bytes: SLOT_BYTES, retireEpoch: 0 },
      3 -> { pinned: false, state: 0, bytes: SLOT_BYTES, retireEpoch: 0 },
      4 -> { pinned: false, state: 0, bytes: SLOT_BYTES, retireEpoch: 0 },
      5 -> { pinned: false, state: 0, bytes: SLOT_BYTES, retireEpoch: 0 }
    ),
    cpuEpoch' = 1,
    gpuEpoch' = 1,
    residentExpertBytes' = 0,
    pinnedEvictions' = 0,
    unsafeQsbrEvictions' = 0,
  }

  // Prefetch / fault-in a cold expert if budget permits
  action admitColdExpert = {
    nondet id = oneOf(Set(1, 2, 3, 4, 5))
    val s = slots.get(id)
    val canAdmit = (not(s.pinned)) and (s.state == 0) and
                   (residentExpertBytes + s.bytes <= MAX_EXPERT_BUDGET)
    all {
      slots' = if (canAdmit) slots.put(id, { pinned: false, state: 1, bytes: s.bytes, retireEpoch: 0 }) else slots,
      cpuEpoch' = cpuEpoch,
      gpuEpoch' = gpuEpoch,
      residentExpertBytes' = if (canAdmit) residentExpertBytes + s.bytes else residentExpertBytes,
      pinnedEvictions' = pinnedEvictions,
      unsafeQsbrEvictions' = unsafeQsbrEvictions,
    }
  }

  // Mark a resident non-pinned expert as retired at current epoch (awaits QSBR)
  action retireExpert = {
    nondet id = oneOf(SLOTS)
    val s = slots.get(id)
    val canRetire = (not(s.pinned)) and (s.state == 1)
    val retEp = if (cpuEpoch >= gpuEpoch) cpuEpoch else gpuEpoch
    all {
      slots' = if (canRetire) slots.put(id, { pinned: false, state: 2, bytes: s.bytes, retireEpoch: retEp }) else slots,
      cpuEpoch' = cpuEpoch,
      gpuEpoch' = gpuEpoch,
      residentExpertBytes' = residentExpertBytes,
      pinnedEvictions' = pinnedEvictions,
      unsafeQsbrEvictions' = unsafeQsbrEvictions,
    }
  }

  // Advance CPU or GPU QSBR epoch
  action advanceEpochs = {
    nondet dc = oneOf(Set(0, 1))
    nondet dg = oneOf(Set(0, 1))
    all {
      slots' = slots,
      cpuEpoch' = cpuEpoch + dc,
      gpuEpoch' = gpuEpoch + dg,
      residentExpertBytes' = residentExpertBytes,
      pinnedEvictions' = pinnedEvictions,
      unsafeQsbrEvictions' = unsafeQsbrEvictions,
    }
  }

  // Reclaim retired expert via inward-aligned MADV_DONTNEED strictly after QSBR clears
  action reclaimRetiredExpert = {
    nondet id = oneOf(SLOTS)
    val s = slots.get(id)
    val canReclaim = (not(s.pinned)) and (s.state == 2) and
                     (cpuEpoch > s.retireEpoch) and (gpuEpoch > s.retireEpoch)
    all {
      slots' = if (canReclaim) slots.put(id, { pinned: false, state: 0, bytes: s.bytes, retireEpoch: 0 }) else slots,
      cpuEpoch' = cpuEpoch,
      gpuEpoch' = gpuEpoch,
      residentExpertBytes' = if (canReclaim) residentExpertBytes - s.bytes else residentExpertBytes,
      pinnedEvictions' = pinnedEvictions,
      unsafeQsbrEvictions' = unsafeQsbrEvictions,
    }
  }

  action step = any {
    admitColdExpert,
    retireExpert,
    advanceEpochs,
    reclaimRetiredExpert,
  }

  val invExpertVmAll: bool =
    pinnedEvictions == 0 and
    unsafeQsbrEvictions == 0 and
    slots.get(0).pinned and
    slots.get(0).state == 1 and
    residentExpertBytes >= 0 and
    residentExpertBytes <= MAX_EXPERT_BUDGET and
    SLOTS.forall(id =>
      not(slots.get(id).pinned) or slots.get(id).state == 1
    )
}

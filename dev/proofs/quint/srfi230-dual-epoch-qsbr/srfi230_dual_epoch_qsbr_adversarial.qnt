// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial transition-rule mutants for `srfi230_dual_epoch_qsbr.qnt`
// (Red-Line B compliant: EVERY mutant weakens an actual transition guard).

module srfi230_dual_epoch_qsbr_adversarial {
  import srfi230_dual_epoch_qsbr.* from "./srfi230_dual_epoch_qsbr"

  // Mutant M1: Reclaim checks ONLY CPU safepoint (ignores in-flight GPU command buffer!).
  action buggyReclaimSkipGpuFence(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 2,
    cpuSafeEpoch > slotRetireEp.get(s),
    slotState' = slotState.set(s, 0),
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp.set(s, -1),
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = (useAfterFree or cpuReadSlot == s or gpuReadSlot == s),
    abaCollision' = abaCollision,
    recycledCount' = recycledCount + 1,
  }

  // Mutant M2: Reclaim checks ONLY GPU fence (ignores active Gambit-SMP Lane-B reader!).
  action buggyReclaimSkipCpuSafe(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 2,
    gpuFenceEpoch > slotRetireEp.get(s),
    slotState' = slotState.set(s, 0),
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp.set(s, -1),
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = (useAfterFree or cpuReadSlot == s or gpuReadSlot == s),
    abaCollision' = abaCollision,
    recycledCount' = recycledCount + 1,
  }

  // Mutant M3: Off-by-one `>=` instead of strict `>` on `slotRetireEp`!
  // A reader entering at epoch E can be concurrent with retire at epoch E while safeEp == E!
  action buggyReclaimGeInsteadOfGt(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 2,
    cpuSafeEpoch >= slotRetireEp.get(s),
    gpuFenceEpoch >= slotRetireEp.get(s),
    slotState' = slotState.set(s, 0),
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp.set(s, -1),
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = (useAfterFree or cpuReadSlot == s or gpuReadSlot == s),
    abaCollision' = abaCollision,
    recycledCount' = recycledCount + 1,
  }

  // Mutant M4: 16-bit generation wrap re-allocates old generation ID (`ABA`!).
  action buggyAllocWrappedGen(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 0,
    slotState' = slotState.set(s, 1),
    slotGen' = slotGen.set(s, 1),
    slotRetireEp' = slotRetireEp.set(s, -1),
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = (abaCollision or 1 <= slotGen.get(s)),
    recycledCount' = recycledCount,
  }

  // Mutant M5: CPU emits premature safepoint while still holding a raw pointer to `cpuReadSlot`!
  action buggyCpuPrematureSafepoint: bool = all {
    cpuReadSlot != -1,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = globalEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  run mutantM1SkipGpuFenceCausesGpuUafTest = {
    init
      .then(allocSlot(0))
      .then(gpuBeginWave(0))
      .then(retireSlot(0))
      .then(cpuIdleSafepoint)
      .then(buggyReclaimSkipGpuFence(0))
      .expect(not(invNoUafOrAba) and not(invGpuReaderSafe))
  }

  run mutantM2SkipCpuSafeCausesCpuUafTest = {
    init
      .then(allocSlot(0))
      .then(cpuEnterRead(0))
      .then(retireSlot(0))
      .then(gpuIdleFence)
      .then(buggyReclaimSkipCpuSafe(0))
      .expect(not(invNoUafOrAba) and not(invCpuReaderSafe))
  }

  // Multi-step subtle bug: cpuIdleSafepoint & gpuIdleFence reach 1, THEN cpu enters at epoch 1,
  // coordinator retires at epoch 1 -> off-by-one `>= 1` frees slot 0 while CPU is reading it!
  run mutantM3OffByOneGeReclaimsActiveReaderTest = {
    init
      .then(allocSlot(0))
      .then(cpuIdleSafepoint)          // cpuSafeEpoch = 1
      .then(gpuIdleFence)              // gpuFenceEpoch = 1
      .then(cpuEnterRead(0))           // enters LIVE slot 0 at globalEpoch = 1
      .then(retireSlot(0))             // retires at slotRetireEp = 1, globalEpoch = 2
      .then(buggyReclaimGeInsteadOfGt(0)) // 1 >= 1 passes -> UAF!
      .expect(not(invNoUafOrAba) and not(invCpuReaderSafe))
  }

  run mutantM4WrappedGenAbaCollisionTest = {
    init
      .then(allocSlot(0))              // gen = 1
      .then(retireSlot(0))
      .then(cpuIdleSafepoint)
      .then(gpuIdleFence)
      .then(reclaimSlot(0))
      .then(buggyAllocWrappedGen(0))   // reuses gen = 1 -> ABA!
      .expect(not(invNoUafOrAba) and abaCollision)
  }

  run mutantM5PrematureCpuSafepointAllowsUafTest = {
    init
      .then(allocSlot(0))
      .then(cpuEnterRead(0))
      .then(retireSlot(0))
      .then(buggyCpuPrematureSafepoint) // advances cpuSafeEpoch while still reading slot 0!
      .then(gpuIdleFence)
      .then(reclaimSlot(0))             // normal reclaimSlot now triggers real UAF!
      .expect(not(invNoUafOrAba))
  }

  // Positive full recycle liveness witness: LIVE(gen=1) -> concurrent CPU+GPU reads ->
  // RETIRED -> dual quiescent barrier -> FREE -> re-allocated LIVE(gen=2) with zero leak.
  run validDualEpochRecycleRoundTripTest = {
    init
      .then(allocSlot(0))
      .then(cpuEnterRead(0))
      .then(gpuBeginWave(0))
      .then(retireSlot(0))
      .then(cpuExitRead)
      .then(gpuEndWave)
      .then(reclaimSlot(0))
      .then(allocSlot(0))
      .expect(invAll and recycledCount == 1 and slotGen.get(0) == 2 and slotState.get(0) == 1)
  }
}

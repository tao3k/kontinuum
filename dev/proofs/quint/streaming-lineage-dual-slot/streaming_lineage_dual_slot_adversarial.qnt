// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial negative-control mutant suite for Quint Spec #15 (Phase K / ADR-0008):
// 7 targeted protocol mutants + 1 clean overlapped dual-slot streaming trace.
module streaming_lineage_dual_slot_adversarial {
  import streaming_lineage_dual_slot.* from "./streaming_lineage_dual_slot"

  // Mutant 1: Overwriting CPU-read slot's buf_logits while CPU is hashing -> violates invDualSlotLogitsIsolated.
  action buggySharedBufLogitsClobber: bool = all {
    cpuReadingSlot == 0,
    slotInFlight' = slotInFlight.set(0, true),
    slotEpoch' = slotEpoch.set(0, submittedEpoch + 1),
    submittedEpoch' = submittedEpoch + 1,
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqPubCursor' = reqPubCursor, reqSlabs' = reqSlabs, reqLastReadKey' = reqLastReadKey,
    slotReqs' = slotReqs, slotLogitsMode' = slotLogitsMode, slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner, slotSlabs' = slotSlabs,
    retiredEpoch' = retiredEpoch, lastRetiredSlot' = lastRetiredSlot,
    cpuReadingSlot' = cpuReadingSlot, poolLen' = poolLen, poolPoisoned' = poolPoisoned,
    slabRefcount' = slabRefcount,
  }

  // Mutant 2: Staging same request in both in-flight slots -> violates invDisjointActiveSlotRequests.
  action buggyDualSlotSameRequestAlias: bool = all {
    slotInFlight.get(0),
    not(slotInFlight.get(1)),
    slotReqs.get(0).contains(1),
    slotInFlight' = slotInFlight.set(1, true),
    slotReqs' = slotReqs.set(1, Set(1)),
    slotEpoch' = slotEpoch.set(1, submittedEpoch + 1),
    submittedEpoch' = submittedEpoch + 1,
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqPubCursor' = reqPubCursor, reqSlabs' = reqSlabs, reqLastReadKey' = reqLastReadKey,
    slotLogitsMode' = slotLogitsMode, slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner, slotSlabs' = slotSlabs,
    retiredEpoch' = retiredEpoch, lastRetiredSlot' = lastRetiredSlot,
    cpuReadingSlot' = cpuReadingSlot, poolLen' = poolLen, poolPoisoned' = poolPoisoned,
    slabRefcount' = slabRefcount,
  }

  // Mutant 3: Retiring Slot 1 before Slot 0 (out-of-order FIFO) -> violates invStrictFifoDualSlotRetire.
  action buggyRetireSlot1BeforeSlot0: bool = all {
    slotInFlight.get(0),
    slotInFlight.get(1),
    slotEpoch.get(1) > slotEpoch.get(0),
    slotInFlight' = slotInFlight.set(1, false),
    retiredEpoch' = slotEpoch.get(1),
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqPubCursor' = reqPubCursor, reqSlabs' = reqSlabs, reqLastReadKey' = reqLastReadKey,
    slotReqs' = slotReqs, slotEpoch' = slotEpoch, slotLogitsMode' = slotLogitsMode,
    slotLogitsK' = slotLogitsK, slotLogitsOwner' = slotLogitsOwner, slotSlabs' = slotSlabs,
    submittedEpoch' = submittedEpoch, lastRetiredSlot' = 1, cpuReadingSlot' = cpuReadingSlot,
    poolLen' = poolLen, poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
  }

  // Mutant 4: Streaming tentative contract tokens into pool -> violates invNoUnverifiedOrTentativeStreamPublish.
  action buggyStreamTentativeContractToken: bool = all {
    reqActive.get(3),
    reqTentativeLen.get(3) > 0,
    reqPubCursor' = reqPubCursor.set(3, reqTentativeLen.get(3)),
    poolPoisoned' = poolPoisoned.set(11, true),
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqSlabs' = reqSlabs, reqLastReadKey' = reqLastReadKey,
    slotInFlight' = slotInFlight, slotReqs' = slotReqs, slotEpoch' = slotEpoch,
    slotLogitsMode' = slotLogitsMode, slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner, slotSlabs' = slotSlabs,
    submittedEpoch' = submittedEpoch, retiredEpoch' = retiredEpoch,
    lastRetiredSlot' = lastRetiredSlot, cpuReadingSlot' = cpuReadingSlot,
    poolLen' = poolLen, slabRefcount' = slabRefcount,
  }

  // Mutant 5: Producer 2 (req 4) reads from Producer 1's salted key 11 -> violates invProducerSaltedStreamPoolIsolation.
  action buggyCrossProducerPoolRead: bool = all {
    reqActive.get(4),
    poolLen.get(11) > 0,
    reqLastReadKey' = reqLastReadKey.set(4, 11),
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqPubCursor' = reqPubCursor, reqSlabs' = reqSlabs,
    slotInFlight' = slotInFlight, slotReqs' = slotReqs, slotEpoch' = slotEpoch,
    slotLogitsMode' = slotLogitsMode, slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner, slotSlabs' = slotSlabs,
    submittedEpoch' = submittedEpoch, retiredEpoch' = retiredEpoch,
    lastRetiredSlot' = lastRetiredSlot, cpuReadingSlot' = cpuReadingSlot,
    poolLen' = poolLen, poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
  }

  // Mutant 6: disable_sharing request streams into pool -> violates invProducerSaltedStreamPoolIsolation.
  action buggyDisableSharingStreamsPool: bool = all {
    reqActive.get(2),
    reqDisableShare.get(2),
    reqCommittedLen.get(2) >= 4,
    reqPubCursor' = reqPubCursor.set(2, 4),
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqSlabs' = reqSlabs, reqLastReadKey' = reqLastReadKey,
    slotInFlight' = slotInFlight, slotReqs' = slotReqs, slotEpoch' = slotEpoch,
    slotLogitsMode' = slotLogitsMode, slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner, slotSlabs' = slotSlabs,
    submittedEpoch' = submittedEpoch, retiredEpoch' = retiredEpoch,
    lastRetiredSlot' = lastRetiredSlot, cpuReadingSlot' = cpuReadingSlot,
    poolLen' = poolLen, poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
  }

  // Mutant 7: Retiring overlapped Slot 0 forgets to decrement deferred slab pin -> violates invExactSlabConservation.
  action buggyDualSlotRetireLeaksSlab: bool = all {
    slotInFlight.get(0),
    slotEpoch.get(0) == retiredEpoch + 1,
    slotInFlight' = slotInFlight.set(0, false),
    slotReqs' = slotReqs.set(0, Set()),
    slotSlabs' = slotSlabs.set(0, Set()),
    retiredEpoch' = retiredEpoch + 1,
    slabRefcount' = slabRefcount, // BUG: forgot decrement!
    reqActive' = reqActive, reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen, reqTentativeLen' = reqTentativeLen,
    reqPubCursor' = reqPubCursor, reqSlabs' = reqSlabs, reqLastReadKey' = reqLastReadKey,
    slotEpoch' = slotEpoch, slotLogitsMode' = slotLogitsMode, slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner, submittedEpoch' = submittedEpoch,
    lastRetiredSlot' = 0, cpuReadingSlot' = cpuReadingSlot,
    poolLen' = poolLen, poolPoisoned' = poolPoisoned,
  }

  // Clean golden trace: overlapped Slot 0 (selective final prefill) + Slot 1 (decode),
  // concurrent CPU readback of Slot 0 while Slot 1 runs, streaming K1 chunk publish,
  // follower salted pool read, and clean drain to 0 slabs.
  run cleanDualSlotStreamingTraceTest = {
    init
      .then(admitReq(1, false, 1))
      .then(admitReq(2, false, 2))
      .then(submitDualSlot(0, Set(1), 2, 1))
      .then(submitDualSlot(1, Set(2), 1, 1))
      .then(retireDualSlot(0))
      .expect(invAll and cpuReadingSlot == 0 and slotInFlight.get(1))
      .then(finishCpuLogitsRead)
      .then(retireDualSlot(1))
      .then(finishCpuLogitsRead)
      .then(submitDualSlot(0, Set(1), 1, 1))
      .then(retireDualSlot(0))
      .then(finishCpuLogitsRead)
      .then(streamPublishChunk(1))
      .then(proposeFromSaltedPool(2))
      .expect(invAll and poolLen.get(11) == 8 and reqLastReadKey.get(2) == 11)
      .then(finishReq(1))
      .then(finishReq(2))
      .expect(invAll and invZeroLeakOnDrain)
  }

  run mutant1ClobberTest = {
    init
      .then(admitReq(1, false, 1))
      .then(submitDualSlot(0, Set(1), 2, 1))
      .then(retireDualSlot(0))
      .then(buggySharedBufLogitsClobber)
      .expect(not(invDualSlotLogitsIsolated))
  }

  run mutant2AliasTest = {
    init
      .then(admitReq(1, false, 1))
      .then(submitDualSlot(0, Set(1), 2, 1))
      .then(buggyDualSlotSameRequestAlias)
      .expect(not(invDisjointActiveSlotRequests))
  }

  run mutant3OutOfOrderRetireTest = {
    init
      .then(admitReq(1, false, 1))
      .then(admitReq(2, false, 2))
      .then(submitDualSlot(0, Set(1), 2, 1))
      .then(submitDualSlot(1, Set(2), 1, 1))
      .then(buggyRetireSlot1BeforeSlot0)
      .expect(not(invStrictFifoDualSlotRetire))
  }

  run mutant4ContractTentativePoisonTest = {
    init
      .then(admitReq(3, false, 3))
      .then(submitDualSlot(0, Set(3), 1, 1))
      .then(retireDualSlot(0))
      .then(finishCpuLogitsRead)
      .then(buggyStreamTentativeContractToken)
      .expect(not(invNoUnverifiedOrTentativeStreamPublish))
  }

  run mutant5CrossProducerLeakTest = {
    init
      .then(admitReq(1, false, 1))
      .then(admitReq(4, false, 4))
      .then(submitDualSlot(0, Set(1), 1, 1))
      .then(retireDualSlot(0))
      .then(finishCpuLogitsRead)
      .then(submitDualSlot(0, Set(1), 1, 1))
      .then(retireDualSlot(0))
      .then(finishCpuLogitsRead)
      .then(streamPublishChunk(1))
      .then(buggyCrossProducerPoolRead)
      .expect(not(invProducerSaltedStreamPoolIsolation))
  }

  run mutant6DisableShareStreamTest = {
    init
      .then(admitReq(2, true, 2))
      .then(submitDualSlot(0, Set(2), 1, 1))
      .then(retireDualSlot(0))
      .then(finishCpuLogitsRead)
      .then(buggyDisableSharingStreamsPool)
      .expect(not(invProducerSaltedStreamPoolIsolation))
  }

  run mutant7RetireLeakSlabTest = {
    init
      .then(admitReq(1, false, 1))
      .then(submitDualSlot(0, Set(1), 2, 1))
      .then(buggyDualSlotRetireLeaksSlab)
      .expect(not(invExactSlabConservation))
  }
}

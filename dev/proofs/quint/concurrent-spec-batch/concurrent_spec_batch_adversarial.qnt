// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Negative-Control Fault-Injection Suite for Quint Spec #10
// (`concurrent_spec_batch.qnt`): 6 deliberate protocol mutants proving that
// `invAll` catches every multi-request coalesced speculative batching hazard.

module concurrent_spec_batch_adversarial {
  import concurrent_spec_batch.* from "./concurrent_spec_batch"

  // Mutant 1: Two concurrent speculative requests alias the same scratch tail slab
  action buggyAliasScratchTail: bool = all {
    batchInFlight,
    batchScratchSlabs' = batchScratchSlabs.set(2, batchScratchSlabs.get(2).union(Set(reqSpecSlab(1)))),
    tailAliased' = true,
    spineLive' = spineLive, reqActive' = reqActive, reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs, batchInFlight' = batchInFlight,
    batchReqs' = batchReqs, slabRefcount' = slabRefcount,
    oracleMatchesSerial' = oracleMatchesSerial, postCancelCommit' = postCancelCommit,
    uafDetected' = uafDetected,
  }

  // Mutant 2: Retire forgets to release speculative scratch tail slab (slab leak)
  action buggyRetireLeaksScratchSlab: bool = all {
    batchInFlight,
    batchInFlight' = false,
    batchReqs' = Set(),
    batchScratchSlabs' = REQS.mapBy(_ => Set()),
    // Bug: fails to decrement slabRefcount for scratch tail slab 5
    slabRefcount' = slabRefcount,
    spineLive' = spineLive, reqActive' = reqActive, reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs,
    oracleMatchesSerial' = oracleMatchesSerial, postCancelCommit' = postCancelCommit,
    tailAliased' = tailAliased, uafDetected' = uafDetected,
  }

  // Mutant 3: Spine eviction zeroes SPINE_SLAB refcount while coalesced GPU batch is in-flight
  action buggyEvictSpineZeroesInflight: bool = all {
    batchInFlight,
    spineLive,
    spineLive' = false,
    slabRefcount' = slabRefcount.set(SPINE_SLAB, 0),
    uafDetected' = true,
    reqActive' = reqActive, reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs, batchInFlight' = batchInFlight,
    batchReqs' = batchReqs, batchScratchSlabs' = batchScratchSlabs,
    oracleMatchesSerial' = oracleMatchesSerial, postCancelCommit' = postCancelCommit,
    tailAliased' = tailAliased,
  }

  // Mutant 4: Coalesced batch commits tokens for a request cancelled mid-verify
  action buggyCommitCancelledReq: bool = all {
    batchInFlight,
    reqCancelled.get(2),
    postCancelCommit' = true,
    spineLive' = spineLive, reqActive' = reqActive, reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs, batchInFlight' = batchInFlight,
    batchReqs' = batchReqs, batchScratchSlabs' = batchScratchSlabs,
    slabRefcount' = slabRefcount, oracleMatchesSerial' = oracleMatchesSerial,
    tailAliased' = tailAliased, uafDetected' = uafDetected,
  }

  // Mutant 5: Non-0-ULP cross-request interference drifts coalesced result from serial oracle
  action buggyOracleDriftInCoalescedBatch: bool = all {
    batchInFlight,
    oracleMatchesSerial' = false,
    spineLive' = spineLive, reqActive' = reqActive, reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs, batchInFlight' = batchInFlight,
    batchReqs' = batchReqs, batchScratchSlabs' = batchScratchSlabs,
    slabRefcount' = slabRefcount, postCancelCommit' = postCancelCommit,
    tailAliased' = tailAliased, uafDetected' = uafDetected,
  }

  // Mutant 6: Draining all requests leaves orphan refcount on SPINE_SLAB
  action buggyDrainLeavesOrphanRef: bool = all {
    not(spineLive),
    not(batchInFlight),
    REQS.forall(r => not(reqActive.get(r))),
    slabRefcount' = slabRefcount.set(SPINE_SLAB, 1),
    spineLive' = spineLive, reqActive' = reqActive, reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs, batchInFlight' = batchInFlight,
    batchReqs' = batchReqs, batchScratchSlabs' = batchScratchSlabs,
    oracleMatchesSerial' = oracleMatchesSerial, postCancelCommit' = postCancelCommit,
    tailAliased' = tailAliased, uafDetected' = uafDetected,
  }

  run mutant1AliasScratchCaughtTest = {
    init.then(admitReq(1)).then(admitReq(2)).then(submitCoalescedSpecBatch(Set(1, 2)))
      .then(buggyAliasScratchTail).expect(not(invNoCrossRequestTailAliasing))
  }

  run mutant2RetireLeakCaughtTest = {
    init.then(admitReq(1)).then(submitCoalescedSpecBatch(Set(1)))
      .then(buggyRetireLeaksScratchSlab).expect(not(invExactCoalescedRefcountConservation))
  }

  run mutant3EvictInflightUafCaughtTest = {
    init.then(admitReq(1)).then(admitReq(2)).then(submitCoalescedSpecBatch(Set(1, 2)))
      .then(buggyEvictSpineZeroesInflight).expect(not(invNoGpuUaf))
  }

  run mutant4PostCancelCommitCaughtTest = {
    init.then(admitReq(1)).then(admitReq(2)).then(submitCoalescedSpecBatch(Set(1, 2)))
      .then(cancelReqMidBatch(2)).then(buggyCommitCancelledReq).expect(not(invNoPostCancelCommit))
  }

  run mutant5OracleDriftCaughtTest = {
    init.then(admitReq(1)).then(admitReq(2)).then(submitCoalescedSpecBatch(Set(1, 2)))
      .then(buggyOracleDriftInCoalescedBatch).expect(not(invCoalescedMatchesSerialOracle))
  }

  run mutant6OrphanRefOnDrainCaughtTest = {
    init.then(admitReq(1)).then(evictSpine).then(finishReq(1))
      .then(buggyDrainLeavesOrphanRef).expect(not(invZeroLeakWhenDrained))
  }
}

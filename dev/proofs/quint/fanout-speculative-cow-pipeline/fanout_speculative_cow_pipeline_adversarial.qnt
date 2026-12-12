// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection Negative-Control Suite (6 Mutants) for
// Kontinuum Quint Spec #7 (`fanout_speculative_cow_pipeline.qnt`).
module fanout_speculative_cow_pipeline_adversarial {
  import fanout_speculative_cow_pipeline.* from "./fanout_speculative_cow_pipeline"

  // Mutant 1: Evicting hierarchical pool prefix forgets to decrement slabRefcount -> leak!
  action buggyEvictPoolWithoutDecRef(s: SlabId): bool = all {
    s.in(poolSlabs),
    poolSlabs' = poolSlabs.exclude(Set(s)),
    slabRefcount' = slabRefcount, // BUG: missing -1!
    sessActive' = sessActive,
    sessSlabs' = sessSlabs,
    sessSpecSlabs' = sessSpecSlabs,
    sessCommittedLen' = sessCommittedLen,
    sessOracleLen' = sessOracleLen,
    sessSpecMatch' = sessSpecMatch,
    chanQueue' = chanQueue,
    emittedLast' = emittedLast,
    fifoOrderOk' = fifoOrderOk,
  }

  // Mutant 2: Pool eviction forcibly zeros refcount while an active session holds a COW share -> UAF!
  action buggyEvictPoolFreesSharedSlab(s: SlabId): bool = all {
    s.in(poolSlabs),
    poolSlabs' = poolSlabs.exclude(Set(s)),
    slabRefcount' = slabRefcount.set(s, 0), // BUG: UAF on active sessions!
    sessActive' = sessActive,
    sessSlabs' = sessSlabs,
    sessSpecSlabs' = sessSpecSlabs,
    sessCommittedLen' = sessCommittedLen,
    sessOracleLen' = sessOracleLen,
    sessSpecMatch' = sessSpecMatch,
    chanQueue' = chanQueue,
    emittedLast' = emittedLast,
    fifoOrderOk' = fifoOrderOk,
  }

  // Mutant 3: Speculative verify accepts a mismatched draft token -> diverges from serial 0-ULP oracle!
  action buggySpecAcceptMismatch(v: SessionId): bool = all {
    sessActive.get(v),
    sessSpecSlabs.get(v).size() == 1,
    val base = sessCommittedLen.get(v)
    val sp = sessSpecSlabs.get(v)
    all {
      sessSlabs' = sessSlabs.set(v, sessSlabs.get(v).union(sp)),
      sessSpecSlabs' = sessSpecSlabs.set(v, Set()),
      sessCommittedLen' = sessCommittedLen.set(v, base + 2),
      sessOracleLen' = sessOracleLen.set(v, base + 1), // BUG: diverged from oracle!
      sessSpecMatch' = sessSpecMatch.set(v, false),
      chanQueue' = chanQueue.set(v, listAppend(listAppend(chanQueue.get(v), base + 1), base + 2)),
      slabRefcount' = slabRefcount,
      poolSlabs' = poolSlabs,
      sessActive' = sessActive,
      emittedLast' = emittedLast,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  // Mutant 4: Speculative mismatch rollback forgets to release rejected tail slab -> leak!
  action buggySpecRejectLeaksTailSlab(v: SessionId): bool = all {
    sessActive.get(v),
    sessSpecSlabs.get(v).size() == 1,
    val base = sessCommittedLen.get(v)
    all {
      sessSpecSlabs' = sessSpecSlabs.set(v, Set()),
      sessCommittedLen' = sessCommittedLen.set(v, base + 1),
      sessOracleLen' = sessOracleLen.set(v, base + 1),
      sessSpecMatch' = sessSpecMatch.set(v, true),
      chanQueue' = chanQueue.set(v, listAppend(chanQueue.get(v), base + 1)),
      slabRefcount' = slabRefcount, // BUG: leaked rejected spec slab!
      poolSlabs' = poolSlabs,
      sessActive' = sessActive,
      sessSlabs' = sessSlabs,
      emittedLast' = emittedLast,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  // Mutant 5: P4 fan-out post-step worker emits token #2 before token #1 -> breaks FIFO SSE ordering!
  action buggyFanoutEmitOutOfOrder(v: SessionId): bool = all {
    sessActive.get(v),
    chanQueue.get(v).length() >= 2,
    val oooTok = chanQueue.get(v)[1]
    all {
      emittedLast' = emittedLast.set(v, oooTok),
      chanQueue' = chanQueue.set(v, [chanQueue.get(v)[0]]),
      fifoOrderOk' = false, // BUG: out-of-order emission!
      poolSlabs' = poolSlabs,
      sessActive' = sessActive,
      sessSlabs' = sessSlabs,
      sessSpecSlabs' = sessSpecSlabs,
      sessCommittedLen' = sessCommittedLen,
      sessOracleLen' = sessOracleLen,
      sessSpecMatch' = sessSpecMatch,
      slabRefcount' = slabRefcount,
    }
  }

  // Mutant 6: Nursery cancel forgets to drain pending channel & in-flight spec slab!
  action buggyCancelForgetsChanAndSlab(v: SessionId): bool = all {
    sessActive.get(v),
    val owned = sessSlabs.get(v)
    all {
      sessActive' = sessActive.set(v, false),
      sessSlabs' = sessSlabs.set(v, Set()),
      sessSpecSlabs' = sessSpecSlabs, // BUG: leaves spec slab attached!
      sessCommittedLen' = sessCommittedLen.set(v, 0),
      sessOracleLen' = sessOracleLen.set(v, 0),
      sessSpecMatch' = sessSpecMatch.set(v, true),
      chanQueue' = chanQueue, // BUG: leaves channel un-drained!
      emittedLast' = emittedLast.set(v, 0),
      slabRefcount' = SLABS.mapBy(s =>
        slabRefcount.get(s) - (if (s.in(owned)) 1 else 0)),
      poolSlabs' = poolSlabs,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  run mutant1EvictPoolLeakyCaughtTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(buggyEvictPoolWithoutDecRef(GLOB_SLAB))
      .expect(not(invHierPrefixRefcountConservation) and not(invZeroLeakWhenDrained))
  }

  run mutant2EvictPoolUafCaughtTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(openSessionWithHierPrefix(1))
      .then(buggyEvictPoolFreesSharedSlab(GLOB_SLAB))
      .expect(not(invNoSlabUseAfterFree))
  }

  run mutant3SpecMismatchCaughtTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(openSessionWithHierPrefix(1))
      .then(stageSpecVerify(1, 3))
      .then(buggySpecAcceptMismatch(1))
      .expect(not(invSpecMatchesSerialOracle))
  }

  run mutant4SpecRollbackLeakCaughtTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(openSessionWithHierPrefix(1))
      .then(stageSpecVerify(1, 3))
      .then(buggySpecRejectLeaksTailSlab(1))
      .expect(not(invHierPrefixRefcountConservation))
  }

  run mutant5FanoutOooEmitCaughtTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(openSessionWithHierPrefix(1))
      .then(stageSpecVerify(1, 3))
      .then(resolveSpecFullAccept(1))
      .then(buggyFanoutEmitOutOfOrder(1))
      .expect(not(invFanoutFifoTokenOrder))
  }

  run mutant6CancelLeakyCaughtTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(openSessionWithHierPrefix(1))
      .then(stageSpecVerify(1, 3))
      .then(buggyCancelForgetsChanAndSlab(1))
      .expect(not(invInactiveSessionDrained) and not(invHierPrefixRefcountConservation))
  }
}

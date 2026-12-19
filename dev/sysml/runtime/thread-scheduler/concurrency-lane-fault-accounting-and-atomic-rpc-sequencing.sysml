// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Specification:
// Concurrency Lane Fault Accounting, Lock-Free Atomic RPC Sequencing, and
// Eager Server Actor POO Prototype Materialization.

package ConcurrencyLaneFaultAccountingAndAtomicRpcSequencing {
  private import ScalarValues::*;

  part def WorkerIoLaneFaultAccounting {
    attribute completionFaultSlot : Integer = 4;
    attribute teardownFaultSlot : Integer = 5;
    attribute drainBeforeStopEnforced : Boolean = true;
    attribute silentCatchFree : Boolean = true;
  }

  part def RaceCancelWakeupIsolation {
    attribute stripeShardCount : Integer = 16;
    attribute wakeFaultsInlineAtomic : Boolean = true;
    attribute nonBlockingLoserLoop : Boolean = true;
  }

  part def OrderedEnsembleTeardownChain {
    attribute teardownStageCount : Integer = 6;
    attribute advancesThroughStageFaults : Boolean = true;
    attribute atomicTeardownFaultCounter : Boolean = true;
  }

  part def AtomicRpcSequencerAndPooMaterialization {
    attribute atomicFetchAddSequencer : Boolean = true;
    attribute eagerForceObjectAtLoad : Boolean = true;
    attribute zeroLazySlotInitRace : Boolean = true;
  }

  requirement def <R_LANE_FAULT_ACCT> WorkerAndSupervisorFaultAccountingReq {
    doc /* Worker I/O lane completion/teardown faults, supervisor lifecycle faults,
         * race-cancel wakeup faults, and ordered ensemble teardown faults MUST be
         * recorded in lock-free atomic counters rather than discarded silently. */
  }

  requirement def <R_ATOMIC_RPC_SEQ> AtomicRpcSequenceMonotonicityReq {
    doc /* Remote FastRPC evaluator sequence IDs MUST advance via lock-free atomic
         * fetch-add so concurrent calls never emit duplicate sequence numbers. */
  }

  requirement def <R_EAGER_ACTOR_PROTO> EagerServerActorPrototypeMaterializationReq {
    doc /* Static POO prototypes in server actor-protocol modules MUST be eagerly
         * materialized with force-object at module load time before concurrent RPCs. */
  }

  part def ConcurrencyLaneAndRpcHardeningSubsystem {
    part ioLane : WorkerIoLaneFaultAccounting;
    part raceWake : RaceCancelWakeupIsolation;
    part ensembleTeardown : OrderedEnsembleTeardownChain;
    part rpcSequencer : AtomicRpcSequencerAndPooMaterialization;
  }
}

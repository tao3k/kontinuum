// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Single-Authority Thread Scheduler, Concurrency Coordination, and Inference Execution Planes

package KontinuumDelcSchedulerConcurrencyInferencePlanes {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-21'> SingleAuthorityThreadSchedulerWorkerPoolRequirement {
        doc /* Single-Authority ThreadScheduler Persistent Actor Worker Pool & Compute-Plane Lifecycle Convergence:
             * (1) `runtime/thread-scheduler/actor-worker-pool.ss` mounted via Yuanxu Feature
             *     `(thread-scheduler +actor-worker-pool)` (`ActorWorkerPoolCoordinator.`,
             *     `ThreadSchedulerActorPoolFeatureContract`) is the sole authoritative persistent
             *     Gerbil actor worker pool, borrow-fenced default-pool lease coordinator, and monotonic
             *     atomic per-lane scratch registry built on native `:std/sync` with strict
             *     `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across
             *     `runtime/thread-scheduler/` and `server/compute-plane/`;
             * (2) Default-pool resize (`ensure-default-actor-pool!`) and shutdown MUST drain every
             *     inflight wave borrow to `inflight == 0` via completion barrier before exact-once
             *     closing any superseded pool (zero Use-After-Free, zero double-close, zero actor leak);
             * (3) Worker-pool creation MUST roll back partially spawned worker actors on startup faults,
             *     and range dispatch MUST unwind-drain all woken worker actors from the completion channel
             *     so no stale epoch token can poison subsequent waves;
             * (4) Async IO lane shutdown MUST block concurrent shutdown callers via completion barrier
             *     until all worker actors are joined (zero busy-spin, zero premature return), and
             *     continuation-lane resume/drain MUST fail closed once the scheduler closes;
             * (5) Per-lane scratch registries MUST grow monotonically under acquire/release atomic
             *     publication, preserving previously published slot references without torn reads. */
    }

    requirement <'REQ-DELC-21'> reqDelc21 : SingleAuthorityThreadSchedulerWorkerPoolRequirement;

    calc def SingleAuthorityThreadSchedulerSafe {
        in parallelServerWorkerPools : Integer;
        in rawUnguardedMutexCount : Integer;
        in threadSchedulerFeatureMounted : Boolean;
        in borrowDrainBeforePoolClose : Boolean;
        in partialSpawnRollbackSafe : Boolean;
        in unwindBarrierDrainSafe : Boolean;
        in completionDrainedIoShutdown : Boolean;
        in postCloseFiberResumeRejected : Boolean;
        in monotonicAtomicLaneRegistry : Boolean;
        in uafResizeCloseCount : Integer;
        in leakedSpawnThreads : Integer;
        in staleEpochTokens : Integer;
        in prematureIoShutdownReturns : Integer;
        in postCloseFiberResumes : Integer;
        in activeWorkers : Integer;
        in maxWorkersCap : Integer;
        in closedPoolRejectsDispatch : Boolean;
        return ok : Boolean =
            (parallelServerWorkerPools == 0) and
            (rawUnguardedMutexCount == 0) and
            threadSchedulerFeatureMounted and
            borrowDrainBeforePoolClose and
            partialSpawnRollbackSafe and
            unwindBarrierDrainSafe and
            completionDrainedIoShutdown and
            postCloseFiberResumeRejected and
            monotonicAtomicLaneRegistry and
            (uafResizeCloseCount == 0) and
            (leakedSpawnThreads == 0) and
            (staleEpochTokens == 0) and
            (prematureIoShutdownReturns == 0) and
            (postCloseFiberResumes == 0) and
            (maxWorkersCap >= 1) and
            (activeWorkers >= 1) and
            (activeWorkers <= maxWorkersCap) and
            closedPoolRejectsDispatch;
    }

    requirement def <'REQ-DELC-25'> SingleAuthorityConcurrencyCoordinationRequirement {
        doc /* Single-Authority Runtime Concurrency Actor-Coordination Plane & Zero-Raw-Mutex Convergence:
             * (1) `runtime/concurrency/actor-coordination.ss` mounted via Yuanxu Feature
             *     `(concurrency +actor-coordination)` (`ActorConcurrencyCoordinator.`,
             *     `ConcurrencyActorCoordinationFeatureContract`) is the sole authoritative
             *     Gerbil actor coordination plane built natively on `:std/sync` with strict
             *     `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across all modules in
             *     `runtime/concurrency/`;
             * (2) Default work-stealing actor pool resize and shutdown MUST drain every active
             *     synchronous and asynchronous wave borrow to `inflight == 0` via completion barrier
             *     before exact-once closing any superseded pool, roll back partially spawned worker
             *     actors on startup faults, unwind-drain all woken workers on dispatch exceptions,
             *     and reset broker sleep state on wait unwind;
             * (3) Streaming race arbitration MUST validate non-negative shard indices and publish
             *     winner payloads via two-phase atomic publication strictly BEFORE exposing a
             *     non-negative winner index (zero torn-payload reads, zero duplicate winners),
             *     while cancellation fanout MUST isolate dead-actor send failures;
             * (4) Four-dimensional credit stock MUST preserve exact `free + leased == total`
             *     conservation, compensate late QSBR epoch reattach if a lease released or
             *     re-hibernated concurrently (zero orphan epoch pins), and unlink prior home-node
             *     flight buckets on overwrite;
             * (5) Topic directory membership mutations MUST obey strict lock ordering
             *     (`meta -> stripe -> bucket`) keeping `node-keys` and `key-ct` consistent with
             *     acquire/release atomic wait-free reader snapshots, while affinity directories MUST
             *     scrub node indices on delete/move and reject epoch regression. */
    }

    requirement <'REQ-DELC-25'> reqDelc25 : SingleAuthorityConcurrencyCoordinationRequirement;

    calc def SingleAuthorityConcurrencyCoordinationSafe {
        in parallelServerConcurrencyEngines : Integer;
        in rawUnguardedMutexCount : Integer;
        in concurrencyFeatureMounted : Boolean;
        in borrowDrainedWsPoolClose : Boolean;
        in twoPhaseWinnerPayloadSafe : Boolean;
        in rehydratePinCompensatedSafe : Boolean;
        in topicMembershipLockOrdered : Boolean;
        in affinityLeakAndEpochSafe : Boolean;
        in wsPoolUafCloseCount : Integer;
        in tornWinnerPayloadCount : Integer;
        in orphanEpochPinCount : Integer;
        in ghostFlightCount : Integer;
        in topicMembershipDriftCount : Integer;
        in affinityEpochRegressCount : Integer;
        in creditTotal : Integer;
        in creditFree : Integer;
        in creditLeased : Integer;
        return ok : Boolean =
            (parallelServerConcurrencyEngines == 0) and
            (rawUnguardedMutexCount == 0) and
            concurrencyFeatureMounted and
            borrowDrainedWsPoolClose and
            twoPhaseWinnerPayloadSafe and
            rehydratePinCompensatedSafe and
            topicMembershipLockOrdered and
            affinityLeakAndEpochSafe and
            (wsPoolUafCloseCount == 0) and
            (tornWinnerPayloadCount == 0) and
            (orphanEpochPinCount == 0) and
            (ghostFlightCount == 0) and
            (topicMembershipDriftCount == 0) and
            (affinityEpochRegressCount == 0) and
            (creditFree >= 0) and
            (creditLeased >= 0) and
            ((creditFree + creditLeased) == creditTotal);
    }

    requirement def <'REQ-DELC-27'> SingleAuthorityInferenceEngineExecutionPolicyRequirement {
        doc /* Single-Authority Inference Engine Execution-Policy & Zero-Raw-Mutex Convergence:
             * (1) `runtime/inference-engine/execution-policy.ss` mounted via Yuanxu Feature
             *     `(inference-engine +execution-policy)` (`InferenceExecutionCoordinator.`,
             *     `InferenceExecutionPolicyFeatureContract`) is the sole authoritative inference
             *     execution and policy plane built natively on Gerbil Actor and `:std/sync` with
             *     strict `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across all
             *     modules in `runtime/inference-engine/`;
             * (2) `execution-engine.ss` MUST enforce exact owning-engine identity on
             *     `engine-batch-await!` (failing closed `-1` on foreign tickets with zero inflight
             *     underflow and exact 3-way conservation `created == active + retired + reclaimed`),
             *     synchronize weak-index lookup/insert unwind-safely, publish active plans and
             *     ticket results through acquire/release atomics;
             * (3) `plan-policy.ss` MUST decode default WBT entries using exact u16 role-id and
             *     byte offsets (`+2/+3/+4`) matching the canonical wire packer so default WBT
             *     self-validation holds, reject negative policy fields across WBT/KDT/DAG/Plan
             *     validators, and publish active WBT/KDT snapshots wait-free over atomic boxes;
             * (4) `metal-evaluator.ss` MUST confine shader family identifiers strictly to safe
             *     alphanumeric names (zero path traversal), synchronize generated MSL caches,
             *     fence PSO promotion against concurrent rollback via monotonic rollback epochs
             *     with atomic `(table, generation)` updates, and bounds-check capability buffer/
             *     dispatch parameters under unwind-safe scoped mutex guards;
             * (5) `bpe-tokenizer.ss` MUST claim handle teardown linearizably exact-once via
             *     atomic-box swap and verify exact cache-cell identity before decrementing shared
             *     cache refcounts (zero double-destroy underflow, zero stale cell eviction). */
    }

    requirement <'REQ-DELC-27'> reqDelc27 : SingleAuthorityInferenceEngineExecutionPolicyRequirement;

    calc def SingleAuthorityInferenceEngineExecutionPolicySafe {
        in parallelServerInferenceEngines : Integer;
        in rawUnguardedMutexCount : Integer;
        in executionPolicyFeatureMounted : Boolean;
        in foreignTicketRejectedSafe : Boolean;
        in defaultWbtWireParitySafe : Boolean;
        in psoRollbackEpochFencedSafe : Boolean;
        in shaderFamilyPathConfined : Boolean;
        in tokenizerExactOnceAtomicDestroy : Boolean;
        in foreignTicketUnderflowCount : Integer;
        in negativePolicyFieldBypassCount : Integer;
        in stalePsoPromoteCount : Integer;
        in tokenizerDoubleDecrementCount : Integer;
        in plansCreated : Integer;
        in plansActive : Integer;
        in plansRetired : Integer;
        in plansReclaimed : Integer;
        return ok : Boolean =
            (parallelServerInferenceEngines == 0) and
            (rawUnguardedMutexCount == 0) and
            executionPolicyFeatureMounted and
            foreignTicketRejectedSafe and
            defaultWbtWireParitySafe and
            psoRollbackEpochFencedSafe and
            shaderFamilyPathConfined and
            tokenizerExactOnceAtomicDestroy and
            (foreignTicketUnderflowCount == 0) and
            (negativePolicyFieldBypassCount == 0) and
            (stalePsoPromoteCount == 0) and
            (tokenizerDoubleDecrementCount == 0) and
            (plansActive >= 0) and
            (plansActive <= 1) and
            (plansRetired >= 0) and
            (plansReclaimed >= 0) and
            ((plansActive + plansRetired + plansReclaimed) == plansCreated);
    }

    calc def Audit {
        attribute p21SingleAuthorityThreadScheduler : Boolean =
            SingleAuthorityThreadSchedulerSafe(0, 0, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 4, 16, true);
        attribute p25SingleAuthorityConcurrencyCoordination : Boolean =
            SingleAuthorityConcurrencyCoordinationSafe(0, 0, true, true, true, true, true, true, 0, 0, 0, 0, 0, 0, 1024, 640, 384);
        attribute p27SingleAuthorityInferenceEngineExecutionPolicy : Boolean =
            SingleAuthorityInferenceEngineExecutionPolicySafe(0, 0, true, true, true, true, true, true, 0, 0, 0, 0, 12, 1, 2, 9);

        attribute n42RejectParallelServerPoolOrRawMutex : Boolean =
            not SingleAuthorityThreadSchedulerSafe(1, 10, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 4, 16, true);
        attribute n43RejectPoolUafResizeOrOrphanSpawnLeak : Boolean =
            not SingleAuthorityThreadSchedulerSafe(0, 0, true, false, false, false, true, true, true, 1, 2, 1, 0, 0, 4, 16, true);
        attribute n44RejectPrematureIoReturnOrPostCloseFiberResume : Boolean =
            not SingleAuthorityThreadSchedulerSafe(0, 0, true, true, true, true, false, false, false, 0, 0, 0, 1, 1, 4, 16, true);
        attribute n51RejectRawConcurrencyMutexOrParallelEngine : Boolean =
            not SingleAuthorityConcurrencyCoordinationSafe(1, 88, true, true, true, true, true, true, 0, 0, 0, 0, 0, 0, 1024, 640, 384);
        attribute n52RejectWsPoolUafOrTornRacePayload : Boolean =
            not SingleAuthorityConcurrencyCoordinationSafe(0, 0, true, false, false, true, true, true, 1, 1, 0, 0, 0, 0, 1024, 640, 384);
        attribute n53RejectOrphanPinOrTopicDriftOrCreditLeak : Boolean =
            not SingleAuthorityConcurrencyCoordinationSafe(0, 0, true, true, true, false, false, false, 0, 0, 1, 1, 1, 1, 1024, 600, 384);
        attribute n56RejectRawInferenceMutexOrParallelEngine : Boolean =
            not SingleAuthorityInferenceEngineExecutionPolicySafe(1, 34, true, true, true, true, true, true, 0, 0, 0, 0, 12, 1, 2, 9);
        attribute n57RejectForeignTicketSpoofOrCorruptDefaultWbt : Boolean =
            not SingleAuthorityInferenceEngineExecutionPolicySafe(0, 0, true, false, false, true, true, true, 1, 1, 0, 0, 12, 1, 2, 10);
        attribute n58RejectStalePsoRollbackOrTokenizerDoubleDestroy : Boolean =
            not SingleAuthorityInferenceEngineExecutionPolicySafe(0, 0, true, true, true, false, false, false, 0, 0, 1, 1, 12, 1, 2, 9);

        return passed : Boolean =
            p21SingleAuthorityThreadScheduler and p25SingleAuthorityConcurrencyCoordination and p27SingleAuthorityInferenceEngineExecutionPolicy and
            n42RejectParallelServerPoolOrRawMutex and n43RejectPoolUafResizeOrOrphanSpawnLeak and n44RejectPrematureIoReturnOrPostCloseFiberResume and
            n51RejectRawConcurrencyMutexOrParallelEngine and n52RejectWsPoolUafOrTornRacePayload and n53RejectOrphanPinOrTopicDriftOrCreditLeak and
            n56RejectRawInferenceMutexOrParallelEngine and n57RejectForeignTicketSpoofOrCorruptDefaultWbt and n58RejectStalePsoRollbackOrTokenizerDoubleDestroy;
    }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Single-Authority EMMU-KV, Strata Residency, Lineage Pool, and Decode Speculative Planes

package KontinuumDelcKvLineageDecodePlanes {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-13'> SingleAuthorityEmmuKvConvergenceRequirement {
        doc /* Single-Authority EMMU-KV Architectural Constraint:
             * (1) `runtime/emmu-kv/` (with explicit Yuanxu Feature `(emmu-kv +kv-planner)`
             *     under `runtime/emmu-kv/features/kv-planner/`) is the sole authoritative
             *     KV engine. Every KV tiering, paging, and EMUU-KV serving solution MUST
             *     bind to the existing EMMU-KV contracts (`EmmuKvTierDramBankEngine.`,
             *     `DelcZeroTrustEnsembleEngine.`, `DelcRightAffineEngine.`, and
             *     `EmmuKvPlannerFeatureContract`) as hard architectural constraints rather
             *     than introducing parallel KV planners or engines (`externalKvPlanners == 0`).
             * (2) Serving adapters (`runtime/emmu-kv/features/kv-tiering-projection/`) MUST delegate Sink-Tail
             *     certification (`total * 100 >= retained * 395`) to
             *     `delc-zero-trust-ensemble.ss`, Def-Use selective refresh (`< 8%`) to
             *     `delc-right-affine-algebra.ss`, and sliced offload/restore ownership
             *     exclusion plus bounded cursor advance to `tier-dram-bank.ss`.
             * (3) Serving adapters MUST execute lock sections through `:std/sync/mutex-guard`,
             *     accumulate latency via wait-free monotonic atomic microseconds, and enforce
             *     exact-once close fences failing closed on post-close ingress or compilation. */
    }

    requirement <'REQ-DELC-13'> reqDelc13 : SingleAuthorityEmmuKvConvergenceRequirement;

    calc def SingleAuthorityEmmuKvConvergenceSafe {
        in externalKvPlanners : Integer;
        in boundToEmmuKvSinkTailContract : Boolean;
        in boundToEmmuKvDefUseContract : Boolean;
        in boundToEmmuKvDramSliceContract : Boolean;
        in unguardedAdapterLocks : Integer;
        in nonAtomicLatencyAccumulators : Integer;
        in exactOnceCloseFenceSafe : Boolean;
        in offloadSliceActive : Boolean;
        in restoreSliceActive : Boolean;
        in totalPages : Integer;
        in retainedPages : Integer;
        in sinkTailCertified : Boolean;
        in totalNodes : Integer;
        in invalidatedNodes : Integer;
        in defUseSelectiveAdmitted : Boolean;
        return ok : Boolean =
            (externalKvPlanners == 0) and
            boundToEmmuKvSinkTailContract and
            boundToEmmuKvDefUseContract and
            boundToEmmuKvDramSliceContract and
            (unguardedAdapterLocks == 0) and
            (nonAtomicLatencyAccumulators == 0) and
            exactOnceCloseFenceSafe and
            not (offloadSliceActive and restoreSliceActive) and
            (totalPages > 0) and
            (retainedPages >= 1) and
            (retainedPages <= totalPages) and
            ((not sinkTailCertified) or ((totalPages * 100) >= (retainedPages * 395))) and
            (totalNodes > 0) and
            (invalidatedNodes >= 0) and
            (invalidatedNodes <= totalNodes) and
            ((not defUseSelectiveAdmitted) or ((invalidatedNodes * 100) < (totalNodes * 8)));
    }

    requirement def <'REQ-DELC-14'> SingleAuthorityStrataResidencyRequirement {
        doc /* Single-Authority EMMU-KV Sparse MoE Strata Residency Architectural Constraint:
             * (1) `runtime/emmu-kv/moe-strata-engine.ss` coupled with `runtime/emmu-kv/lazy-overclock.ss`
             *     and mounted via Yuanxu Feature `(emmu-kv +strata-residency)` under
             *     `runtime/emmu-kv/features/strata-residency/` (`EmmuKvStrataResidencyFeatureContract`,
             *     `EmmuKvStrataResidencyEngine.`) is the sole authoritative sparse MoE expert
             *     strata residency engine (`externalStrataEngines == 0`, `runtimeImportsServer == 0`).
             * (2) Lookahead pinning MUST return exact caller-owned pin receipts so failed pins
             *     never unpin or steal another concurrent wave's pin, and MUST advance per-slot
             *     44-bit epochs monotonically (`nextEpoch >= prevEpoch`).
             * (3) Both capacity-pressure hot eviction and idle reclamation MUST enforce full
             *     Tri-Domain QSBR (`cpuSafeEpoch > slotEpoch`, `gpuFenceEpoch > slotEpoch`,
             *     and `minParkedEpoch > slotEpoch` whenever bound), coupling directly to
             *     `lazy-overclock-ctx` GPU fences when attached.
             * (4) Speculative expert window break-even admission MUST reject negative traffic
             *     operands and enforce `bShared + uUniq * bExpert + bDraft < accepted * (bShared + kActive * bExpert)`.
             * (5) Lifecycle teardown MUST enforce an exact-once atomic close fence failing closed
             *     on post-close pins/evictions while allowing safe drain of held receipts, and
             *     serving adapters (`runtime/emmu-kv/features/kv-tiering-projection/moe-strata-cache.ss`) MUST stay thin
             *     leaf callers with zero raw unguarded mutexes. */
    }

    requirement <'REQ-DELC-14'> reqDelc14 : SingleAuthorityStrataResidencyRequirement;

    calc def SingleAuthorityStrataResidencySafe {
        in externalStrataEngines : Integer;
        in runtimeImportsServer : Integer;
        in boundToStrataFeatureContract : Boolean;
        in callerOwnedPinReceipts : Boolean;
        in monotonicSlotEpoch : Boolean;
        in triDomainQsbrHotEvictSafe : Boolean;
        in exactOnceCloseFenceSafe : Boolean;
        in unguardedAdapterLocks : Integer;
        in hotCount : Integer;
        in hotCap : Integer;
        in warmCount : Integer;
        in warmCap : Integer;
        in pinnedHot : Integer;
        in uUniq : Integer;
        in accepted : Integer;
        in kActive : Integer;
        in bShared : Integer;
        in bExpert : Integer;
        in bDraft : Integer;
        in windowAdmitted : Boolean;
        return ok : Boolean =
            (externalStrataEngines == 0) and
            (runtimeImportsServer == 0) and
            boundToStrataFeatureContract and
            callerOwnedPinReceipts and
            monotonicSlotEpoch and
            triDomainQsbrHotEvictSafe and
            exactOnceCloseFenceSafe and
            (unguardedAdapterLocks == 0) and
            (hotCount >= 0) and
            (hotCount <= hotCap) and
            (warmCount >= 0) and
            (warmCount <= warmCap) and
            (pinnedHot >= 0) and
            (pinnedHot <= hotCount) and
            ((not windowAdmitted) or
             ((uUniq >= 0) and (accepted > 0) and (kActive >= 0) and
              (bShared >= 0) and (bExpert >= 0) and (bDraft >= 0) and
              ((bShared + (uUniq * bExpert) + bDraft) < (accepted * (bShared + (kActive * bExpert))))));
    }

    requirement def <'REQ-DELC-16'> SingleAuthorityLineagePoolTrajectoryRequirement {
        doc /* Single-Authority Lineage Pool & Speculative Trajectory Session Convergence:
             * (1) `std/algorithms/lineage-pool*.ss` mounted via Yuanxu Feature `(algorithms +lineage-pool)`
             *     (`LineagePoolDrafter.`, `StdLineagePoolFeatureContract`) is the sole authoritative
             *     lineage-shared trajectory drafter, Ascent lineage-graph acyclicity/quarantine store,
             *     and per-request trajectory session ledger (`lineage-pool-core.ss`, `lineage-pool-session.ss`,
             *     `lineage-pool.ss`), with ZERO raw unguarded mutexes across `runtime/emmu-kv/features/kv-tiering-projection/`
             *     and `std/algorithms/lineage-pool*.ss`;
             * (2) Lock-free Seqlock trajectory reads MUST dual-fence policy epoch, quarantine count,
             *     parent count, close flag, and even slot parity across read entry and commit so
             *     concurrent quarantine or parent-link mutations never leak poisoned drafts;
             * (3) Parent-link cycle detection and transitive quarantine closure MUST walk the full
             *     finite lineage graph without fixed depth truncation;
             * (4) Every Seqlock write section MUST restore even quiescent sequence parity on both
             *     normal completion and unwind, and exact-once atomic close MUST reject all subsequent
             *     mutations and drafts fail-closed;
             * (5) Per-request streaming publication cursors MUST advance monotonically with exact
             *     single-token bigram seam overlap under serialized session-ledger ownership, and
             *     request completion MUST clean all per-request session records and evict uncommitted
             *     mid-stream chunks on aborted completion without leak. */
    }

    requirement <'REQ-DELC-16'> reqDelc16 : SingleAuthorityLineagePoolTrajectoryRequirement;

    calc def SingleAuthorityLineagePoolSafe {
        in parallelServerLineageEngines : Integer;
        in rawUnguardedMutexCount : Integer;
        in lineageFeatureMounted : Boolean;
        in seqlockDualPolicyFenced : Boolean;
        in fullGraphAcyclicAndQuarantined : Boolean;
        in seqlockUnwindEvenParity : Boolean;
        in exactOnceCloseFence : Boolean;
        in quarantinedDraftLeakCount : Integer;
        in policyEpochBefore : Integer;
        in policyEpochAfter : Integer;
        in slotSeqAfterWrite : Integer;
        in prevStreamCursor : Integer;
        in nextStreamCursor : Integer;
        in streamStride : Integer;
        in seamOverlapTokens : Integer;
        in activeLineages : Integer;
        in maxLineages : Integer;
        in closedPoolRejectsOps : Boolean;
        return ok : Boolean =
            (parallelServerLineageEngines == 0) and
            (rawUnguardedMutexCount == 0) and
            lineageFeatureMounted and
            seqlockDualPolicyFenced and
            fullGraphAcyclicAndQuarantined and
            seqlockUnwindEvenParity and
            exactOnceCloseFence and
            (quarantinedDraftLeakCount == 0) and
            (policyEpochBefore >= 0) and
            (policyEpochAfter >= policyEpochBefore) and
            (slotSeqAfterWrite >= 0) and
            ((slotSeqAfterWrite % 2) == 0) and
            (prevStreamCursor >= 0) and
            (streamStride >= 1) and
            (nextStreamCursor >= prevStreamCursor + streamStride) and
            ((prevStreamCursor == 0 and seamOverlapTokens == 0) or
             (prevStreamCursor > 0 and seamOverlapTokens == 1)) and
            (activeLineages >= 0) and
            (activeLineages <= maxLineages) and
            closedPoolRejectsOps;
    }

    requirement def <'REQ-DELC-19'> SingleAuthorityDecodeSpeculativeDraftRequirement {
        doc /* Single-Authority DecodeEngine Speculative Draft Coordinator & Borrow-Fenced Resource Lifecycle Convergence:
             * (1) `runtime/epistemic-collapse/speculative-draft-engine.ss` mounted via Yuanxu Feature `(decode +speculative-draft)`
             *     (`SpeculativeDraftCoordinator.`, `DecodeSpeculativeDraftFeatureContract`) is the sole authoritative
             *     speculative draft coordinator, adaptive window/branch/compatibility policy engine, closed-set L2
             *     ranker owner, lock-free lineage scratch pool, and borrow-fenced resource lease cell (`spec-lease-slot`),
             *     with strict `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across `runtime/decode/`
             *     and `server/scheduler-plane/features/speculative-cascade/`;
             * (2) Every native resource swap, reset, or shutdown (`external-draft` context and `spec-memo-index`)
             *     MUST drain all inflight borrows to `inflight == 0` via completion barrier before exact-once
             *     destruction (zero Use-After-Free, zero double-destroy, zero concurrent-swap resource leak);
             * (3) External draft provider registration and unregistration MUST be generation-fenced so a stale
             *     teardown cannot unregister a newer generation provider, and closed coordinators reject all
             *     subsequent registrations and mutations fail-closed;
             * (4) Incremental KV prefix rollback MUST fail closed if physical prefix-fork allocation returns
             *     failure, preserving exact equality between cached length and physical sequence length;
             * (5) Adaptive top-K confidence pruning and latency-cost EWMA updates MUST guard against non-finite
             *     flonum observations and keep draft window and cooldown strictly within declared bounds. */
    }

    requirement <'REQ-DELC-19'> reqDelc19 : SingleAuthorityDecodeSpeculativeDraftRequirement;

    calc def SingleAuthorityDecodeSpeculativeSafe {
        in parallelServerDraftEngines : Integer;
        in rawUnguardedMutexCount : Integer;
        in decodeSpecFeatureMounted : Boolean;
        in borrowDrainBeforeDestroy : Boolean;
        in generationFencedProviderRegistry : Boolean;
        in failClosedForkPrefixRollback : Boolean;
        in finiteFlonumEwmaGuarded : Boolean;
        in exactOnceCloseFence : Boolean;
        in uafDestroyWhileBorrowedCount : Integer;
        in leakedSwapResourceCount : Integer;
        in inflightBeforeDestroy : Integer;
        in activeScratchSlots : Integer;
        in maxScratchSlots : Integer;
        in adaptiveWindowOut : Integer;
        in maxWindowCap : Integer;
        in cooldownOut : Integer;
        in cooldownMax : Integer;
        in closedCoordinatorRejectsOps : Boolean;
        return ok : Boolean =
            (parallelServerDraftEngines == 0) and
            (rawUnguardedMutexCount == 0) and
            decodeSpecFeatureMounted and
            borrowDrainBeforeDestroy and
            generationFencedProviderRegistry and
            failClosedForkPrefixRollback and
            finiteFlonumEwmaGuarded and
            exactOnceCloseFence and
            (uafDestroyWhileBorrowedCount == 0) and
            (leakedSwapResourceCount == 0) and
            (inflightBeforeDestroy == 0) and
            (maxScratchSlots >= 1) and
            (activeScratchSlots >= 0) and
            (activeScratchSlots <= maxScratchSlots) and
            (maxWindowCap >= 0) and
            (adaptiveWindowOut >= 0) and
            (adaptiveWindowOut <= maxWindowCap) and
            (cooldownMax >= 1) and
            (cooldownOut >= 0) and
            (cooldownOut <= cooldownMax) and
            closedCoordinatorRejectsOps;
    }

    calc def Audit {
        attribute p13SingleAuthorityEmmuKv : Boolean =
            SingleAuthorityEmmuKvConvergenceSafe(0, true, true, true, 0, 0, true, false, true, 256, 32, true, 100, 5, true);
        attribute p14SingleAuthorityStrataResidency : Boolean =
            SingleAuthorityStrataResidencySafe(0, 0, true, true, true, true, true, 0, 12, 16, 20, 32, 4, 10, 4, 8, 1024, 512, 256, true);
        attribute p16SingleAuthorityLineagePool : Boolean =
            SingleAuthorityLineagePoolSafe(0, 0, true, true, true, true, true, 0, 4, 5, 12, 4, 8, 4, 1, 16, 32, true);
        attribute p19SingleAuthorityDecodeSpeculative : Boolean =
            SingleAuthorityDecodeSpeculativeSafe(0, 0, true, true, true, true, true, true, 0, 0, 0, 2, 8, 4, 8, 0, 4, true);

        attribute n22RejectParallelServerKvWheel : Boolean =
            not SingleAuthorityEmmuKvConvergenceSafe(1, true, true, true, 0, 0, true, false, false, 256, 32, true, 100, 5, true);
        attribute n23RejectUnwiredServerPlannerBypass : Boolean =
            not SingleAuthorityEmmuKvConvergenceSafe(0, false, true, true, 0, 0, true, false, false, 256, 32, true, 100, 5, true);
        attribute n24RejectConcurrentSliceClobberOrRawMutex : Boolean =
            not SingleAuthorityEmmuKvConvergenceSafe(0, true, true, true, 1, 0, true, true, true, 256, 32, true, 100, 5, true);
        attribute n25RejectParallelServerStrataEngine : Boolean =
            not SingleAuthorityStrataResidencySafe(1, 0, true, true, true, true, true, 0, 12, 16, 20, 32, 4, 10, 4, 8, 1024, 512, 256, true);
        attribute n26RejectStolenPinOrGpuFenceBypass : Boolean =
            not SingleAuthorityStrataResidencySafe(0, 0, true, false, false, false, true, 0, 12, 16, 20, 32, 4, 10, 4, 8, 1024, 512, 256, true);
        attribute n27RejectNegativeTrafficWindowOrPinnedDrift : Boolean =
            not SingleAuthorityStrataResidencySafe(0, 0, true, true, true, true, true, 0, 12, 16, 20, 32, -1, -5, 1, 8, 1024, 512, 256, true);
        attribute n30RejectParallelServerLineageOrRawMutex : Boolean =
            not SingleAuthorityLineagePoolSafe(1, 8, true, true, true, true, true, 0, 4, 5, 12, 4, 8, 4, 1, 16, 32, true);
        attribute n31RejectSeqlockQuarantineLeakOrOddParity : Boolean =
            not SingleAuthorityLineagePoolSafe(0, 0, true, false, true, false, true, 1, 4, 5, 11, 4, 8, 4, 1, 16, 32, true);
        attribute n32RejectCursorRegressionOrTruncatedCycleCheck : Boolean =
            not SingleAuthorityLineagePoolSafe(0, 0, true, true, false, true, true, 0, 4, 5, 12, 8, 6, 4, 0, 16, 32, true);
        attribute n37RejectParallelServerDraftOrRawMutex : Boolean =
            not SingleAuthorityDecodeSpeculativeSafe(1, 19, true, true, true, true, true, true, 0, 0, 0, 2, 8, 4, 8, 0, 4, true);
        attribute n38RejectUafDestroyWhileBorrowedOrSwapLeak : Boolean =
            not SingleAuthorityDecodeSpeculativeSafe(0, 0, true, false, true, true, true, true, 1, 1, 2, 2, 8, 4, 8, 0, 4, true);
        attribute n39RejectStalePrefixRollbackOrUnboundedWindow : Boolean =
            not SingleAuthorityDecodeSpeculativeSafe(0, 0, true, true, false, false, false, true, 0, 0, 0, 2, 8, 12, 8, 5, 4, true);

        return passed : Boolean =
            p13SingleAuthorityEmmuKv and p14SingleAuthorityStrataResidency and p16SingleAuthorityLineagePool and
            p19SingleAuthorityDecodeSpeculative and n22RejectParallelServerKvWheel and n23RejectUnwiredServerPlannerBypass and
            n24RejectConcurrentSliceClobberOrRawMutex and n25RejectParallelServerStrataEngine and n26RejectStolenPinOrGpuFenceBypass and
            n27RejectNegativeTrafficWindowOrPinnedDrift and n30RejectParallelServerLineageOrRawMutex and n31RejectSeqlockQuarantineLeakOrOddParity and
            n32RejectCursorRegressionOrTruncatedCycleCheck and n37RejectParallelServerDraftOrRawMutex and n38RejectUafDestroyWhileBorrowedOrSwapLeak and
            n39RejectStalePrefixRollbackOrUnboundedWindow;
    }
}

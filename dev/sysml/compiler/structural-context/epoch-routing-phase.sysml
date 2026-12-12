// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GraphKvEpochAndRouter {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;
    private import GraphKvCachePolicy::NonPrefixKvAdmitted;
    private import KontinuumMetalEnginePhase13::Phase13FlashAndFenceBoundary;
    private import KontinuumLeverageGatedArchitecture::LeverageGatedArchitectureBoundary;
    private import KontinuumGerbilActorFanoutPhase15::Phase15ActorFanoutBoundary;
    private import KontinuumDistributedActorClusterPhase16::Phase16ClusterBoundary;

    // -------------------------------------------------------------------------
    // Architectural Ownership & Verification Triad Requirements
    // -------------------------------------------------------------------------

    requirement <'REQ-SINGLE-SEARCH-OWNER'> singleSearchEngineOwnership : 'KontinuumInvariant' {
        doc /* Marlin (`marlin-agent-core`) owns structural search, Org Elements / GQL / ASP AST projection, dual-digest evidence chains, DE01/ATMS/Dusa signals, and Tarjan SCC graphs. Kontinuum consumes ONLY a thin bound Graph-KV interface and MUST NOT duplicate a search engine or source-world domain layer. */
    }

    requirement <'REQ-FORMAL-TRIAD-SPLIT'> formalVerificationTriadSplit : 'KontinuumInvariant' {
        doc /* Formal verification follows a non-overlapping triad: SysML v2 owns architectural ownership, requirements, and cross-plane admission boundaries; Lean 4 owns unbounded algebraic, cache-simulation, DAG-semantic, and phase-diagram theorems; Quint owns stateful concurrent protocol transitions, interleavings, and negative mutants without duplicating Lean arithmetic. */
    }

    requirement <'REQ-PEER-ORG-EPOCH'> peerSharedOrgEpochAndCas : 'KontinuumInvariant' {
        doc /* Peer agents share one immutable L0/L1 Org-mode epoch cut with ASCENT scope-filtered L2/L3 delta tails and lock-free CAS claiming (zero Main/Sub-Agent hierarchy). Compaction cadence follows the Lean discrete global optimum (SharedOrgEpochAmortization.lean) and collapses to R*=1 under root churn. Concurrent peer CAS races and rollover are checked in shared_org_epoch_cas.qnt. */
    }

    requirement <'REQ-DECOUPLED-SHARED-CONSULT'> decoupledSharedContextConsultation : 'KontinuumInvariant' {
        doc /* Unlike prompt-level vLLM Semantic Routing, BOTH open-weight local Kontinuum peers and closed Frontier models share ONE decoupled Org-mode as Context and Marlin evidence chain. Local peers first accumulate and distill M1 evidence into a compact slice; Frontier consultation is triggered by evidence-chain hazards (epistemic_conflict, active defeater, open frontiers, competing worlds) OR Frontier capability classes (worldKnowledge, deepCodeAudit, adversarialRedTeam). Frontier feedback writes back into shared Org context as epoch-fenced M2-frontier-advisory (Anti-LWW: never silently overwriting M1) and upgrades to M1 only via sound oracle verification (StructuralSemanticRouter.lean, structural_semantic_router.qnt). */
    }

    requirement <'REQ-ENGINE-LEVERAGE-CONTRACT'> engineGraphKvLeverageContract : 'KontinuumInvariant' {
        doc /* Against the core-proposition strongest adversarial baseline — Marlin (search + topology sort + dual-digest) + vLLM/SGLang (APC/Radix + Session Handle + LRU + ngram spec-decode) — Kontinuum separates 0-ULP proactive zombie-KV HBM reclamation (subject to GPU-fence and shared-prefix refcount custody, zombie_kv_hbm_reclaim.qnt) from explicit ModelSpec DAG-Attention + Tree-RoPE non-prefix reuse, and gates end-to-end 10x claims by the measured raw kernel latency ratio kappa (GraphKvLeveragePhaseDiagram.lean). */
    }

    requirement <'REQ-SINGLE-WRITER-LIVE-RECLAIM'> singleWriterLiveSessionReclaim : 'KontinuumInvariant' {
        doc /* Live `kontinuum-serve` session tables (`session-seqs`) and C11 `kont_radix_t` have a single writer: the GPU scheduler thread. HTTP `/v1/graph-kv/reconcile` threads enqueue invalidated session IDs onto a mutex-guarded handoff queue; the scheduler drains that queue at the post-wave safe point while C11 atomic COW refcounts protect in-flight Metal forks and surviving peer prefixes (zombie_kv_hbm_reclaim.qnt::schedulerQueueSingleWriterAndCowFenceTest). */
    }

    requirement <'REQ-METAL-0ULP-BANDWIDTH'> metalZeroUlpBandwidthContract : 'KontinuumInvariant' {
        doc /* Apple Silicon Metal Q4_0 bandwidth optimizations MUST preserve 100% 0-ULP batch and chunked-prefill invariance: Static-Shape Split-K partition count depends strictly on static layer dimensions (N, K, H) and never on dynamic batch B; decode-only LM-head GEMV (`compute_logits == 1`) executes an identical 8-lane tree reduction for every row; fused `w_gate + w_up + SwiGLU` uses dual threadgroup buffers (`sWg`/`sWu`) with exact `(g / (1 + exp(-g))) * u`; and uniform Split-32 4-lane exact-tree FlashGQA remains strictly isolated from Split-8 eval and `strict_qwen_f16` reference pipelines. */
    }

    requirement <'REQ-MARLIN-NATIVE-DRIFT-BRIDGE'> marlinNativeOpenEdbDriftBridge : 'KontinuumInvariant' {
        doc /* Marlin's `SearchGatewayService` bridges workspace edits to Kontinuum `/v1/graph-kv/reconcile` using native `WorkspaceSearchIndex::project_prefiltered_edb` line-number-independent structural signatures (zero ad hoc regex parsers) and fail-closed loopback environment configuration (`KONTINUUM_GRAPH_KV_URL`). Comment/whitespace-only edits emit zero invalidations; structural AST mutations push exact drifted paths. */
    }

    requirement <'REQ-MULTI-PEER-COW-BATCH-0ULP'> multiPeerConcurrentCowBatchAndDriftSync : 'KontinuumInvariant' {
        doc /* Concurrent multi-peer Metal continuous batching MUST preserve bit-exact 0-ULP output parity between batched B>=3 weight-sharing LM-head GEMV (`pso_gemv_q4_0ulp_b4`) and solo B=1 (`pso_gemv_q4_0ulp`) as well as between batched Split-32 COW FlashGQA and solo 1-row FlashGQA; share read-only frozen Org COW prefix slabs across peers; require explicit epoch task registration (`ingest`) prior to peer CAS claim and fenced `commit`; and preserve Marlin's structural baseline on any reconcile failure so subsequent `search_step` calls fail closed and retry without losing drift. */
    }

    requirement <'REQ-PHASE5-ASYNC-PREFILL-0ULP'> phase5AsyncOverlapAndPrefillZeroUlp : 'KontinuumInvariant' {
        doc /* Phase 5 prefill acceleration and async Frontier overlap MUST enforce: (1) fail-closed `KONTINUUM_QUANT` parsing (`q4`/`q4_0` vs `f16`/`fp16`, rejecting unknown values instead of silently falling back to FP16); (2) 0-ULP bit-exact `64x64` fused Q4_0 Gate+Up+SwiGLU (`B > 32`) matching `8x64`/`32x64`; (3) FP16-MMA Split-32 D=64 FlashGQA (`1row == cow8 == 2slab` `memcmp == 0`) with host-verified monotonic uniform-sequence guard for 2-slab prefill and strict FP16 pipeline isolation; and (4) causally ordered Marlin distillation + Scenario A TTL coalescing prior to spawning non-blocking Frontier calls whose writeback remains epoch-fenced under Anti-LWW. */
    }

    requirement <'REQ-PHASE6-QUALITY-GATE-AND-D128'> phase6ScaleFreeSiliconAndQualityGate : 'KontinuumInvariant' {
        doc /* Phase 6 Scale-Free Silicon, Oracle Promotion & Quality-Equivalence Contract: (1) `head_dim=128` FP16-MMA Split-32 FlashGQA MUST keep threadgroup memory <= 16 KB and preserve 0-ULP (`1row == cow8 == uni`) across B=1..16; (2) Q4_0 Split-K eligibility MUST use the scale-free aspect-ratio law (`K >= 4 * N`) rather than hardcoded 0.5B width ceilings (`N <= 1024`); (3) Marlin's `AnthropicFrontierConsultClient` MUST fail closed on missing text blocks and never self-certify `oracle_verified`, delegating `M2 -> M1` promotion and dynamic `R*` compaction to `EpochCompactionGovernor`; and (4) COW sharing, 4->3 selective cancel, local 0-ULP, and Anti-LWW are NON-SUBSTITUTABLE infrastructure checks that NEVER prove task quality equivalence — Campaign adoption requires passing an independent heterogeneous quality gate (>= 90% section recall, 2/2 planted defects, 0 escalation false negatives) plus explicit local GPU-hour shadow-rate disclosure. */
    }

    requirement <'REQ-PHASE7-GROUNDED-ROUTING-AND-BREAKEVEN'> phase7GroundedRoutingAndBreakeven : 'KontinuumInvariant' {
        doc /* Phase 7 Scale-Free 1-SG Zero-Barrier Silicon, Neuro-Symbolic Grounding & Arm 2 Break-Even Contract: (1) single-simdgroup zero-barrier Q4_0 decode kernels (`1sg_8x16`, `1sg_8x8`) and pre-converted FP16-A prefill kernels (`64x64_f16a`, `64x32_f16a`) MUST eliminate hardcoded output-width thresholds (`N <= 2048`) and maintain bit-exact `memcmp == 0` 0-ULP parity; (2) deterministic metadata lookups MUST bypass neural inference (`DeterministicM1Bypass`), while local neural synthesis MUST attach immutable verbatim M1 citations and verify semantic coverage via `VerbatimEvidenceGrounder`; (3) any missing critical fact or low-coverage local summary MUST escalate to Cloud carrying immutable raw evidence spans (never trapping Cloud inside a lossy local summary, verified by `structural_semantic_router.qnt::groundedEscalationAndRawPullThroughTest`); and (4) conditional adoption MUST be anchored against Arm 2 (Frozen Org All-Cloud) with explicit shadow GPU-hour break-even rate, latency budget, task-class/model-version scoping, benchmark-scoped defect reporting ("0 missed in benchmark suite"), and full-path rejection for 0.5B (restricted strictly to source-verified candidate extraction). */
    }

    requirement <'REQ-PHASE8-DYNAMIC-DRIFT-AND-PRECISION-GATE'> phase8DynamicCompactionAndPrecisionGate : 'KontinuumInvariant' {
        doc /* Phase 8 Overlaid 4-SG D=128 Silicon, Closed-Loop Grounded Orchestration, Mid-Flight Dynamic Compaction & Red-Herring Decoy Precision Contract: (1) 4-SG overlaid-sPh/sP D=128 FlashGQA (`uni4_d128`, `cow4_d128`) and low-register bit-trick `gemv_q4_0ulp_b4` MUST maintain bit-exact `memcmp == 0` 0-ULP parity across B=1..512 and end-to-end token parity; (2) Marlin's `GroundedConsultationExecutor` MUST close the full routing -> verbatim grounding -> raw-evidence pull-through -> live Frontier -> Anti-LWW M2 writeback -> oracle M1 promotion -> dynamic `R*` compaction loop fail-closed with zero silent fallbacks; (3) mid-flight structural edits triggering dynamic `R*` compaction (Epoch 1 -> Epoch 2) MUST reject stale pre-compaction writebacks (`rejected_stale_epoch`) and charge honest post-compaction re-priming costs to BOTH Arm 2 and Hybrid arms; and (4) quality admission MUST enforce BOTH multi-defect recall (including 3-hop defect chains) AND false-positive control on clean red-herring decoys (`benchmark_decoys_falsely_flagged <= max_benchmark_decoy_false_positives`) with strictly benchmark-scoped wording. */
    }

    requirement <'REQ-PHASE9-DELTA-TAIL-AND-COMPONENT-AUDIT'> phase9DeltaTailAndComponentParallelAudit : 'KontinuumInvariant' {
        doc /* Phase 9 Prefix-Stable Chronological Delta-Tail & Marlin EDB Connected-Component Parallel Audit Contract: (1) under standard dense-causal weights (`NonPrefixKvAdmitted(0) == false`), mid-flight Epoch-2 structural edits with `delta_tail_count + 1 < R*` MUST append scoped deltas chronologically onto immutable `frozen_l0_l1` (`POST /v1/graph-kv/epoch` `action="render_context"`) to preserve 100% byte-for-byte prefix identity and dense-causal 0-ULP COW KV reuse, triggering backbone compaction and stale-epoch writeback fencing once `delta_tail_count + 1 >= R*`; (2) Epoch-2 supersession accuracy MUST be verified independently on the delta-tailed context with zero stale Epoch-1 leakage; (3) Frontier deep audits MUST partition target modules dynamically along Marlin Open EDB dependency edges into disjoint connected components executed concurrently via Tokio `JoinSet`, while explicitly disclosing that hidden runtime couplings absent from the EDB require periodic global fallback; and (4) benchmarks MUST log directly measured per-request latency timestamps (zero indirect attribution), compare against BOTH `Arm 2-InPlace` and the strongest adversarial Cloud control `Arm 2-Delta-Tail`, and explicitly disclose signed cost deltas at `$0.00 / $0.50 / $2.00` per GPU-hour. */
    }

    requirement <'REQ-PHASE10-SCHEME-POLICY-PIPELINED-FALLBACK'> phase10SchemePolicyPipelinedAndFallback : 'KontinuumInvariant' {
        doc /* Phase 10 Scheme-First Policy Consolidation, Pipelined Escalation & Bounded Global-Coupling Fallback Contract: (1) ALL Graph-KV routing, verbatim grounding, Open-EDB connected-component partitioning, bounded global-coupling fallback triggering, R* compaction policy, and Arm 2 break-even disposition logic MUST live in Marlin Gerbil Scheme (`scheme/policy/graph-kv-routing.ss`, zero JSON in Scheme, `StyleCostTuple = (0 0 0)`), while Rust `crates/marlin-agent-tooling` MUST remain strictly a thin zero-JSON `RootedSchemeObject` value projection and native Tokio/HTTP/gRPC effect boundary with zero duplicated policy engines; (2) raw-evidence escalations MAY overlap asynchronously behind subsequent local Metal waves ONLY when every in-flight escalation carries its exact `consult_epoch` and Anti-LWW fences stale pre-compaction writebacks (`rejected_stale_epoch`); (3) consecutive multi-delta chronological appends (`D1 < R*`, `D2 < R*`) MUST preserve inductive prefix stability (`c2.startswith(c1)`) and report honest raw 3B supersession probes alongside deterministic M1 citation coverage; and (4) unmodeled runtime edges absent from static EDB MUST be covered by Marlin Scheme's bounded global-coupling fallback (`Periodic` / `OnSuspectUnmodeledEdges`), with fallback API USD and per-request wall-ms charged honestly against BOTH `Arm 2-InPlace` and `Arm 2-Delta-Tail`. */
    }

    requirement <'REQ-PHASE11-PURE-ENGINE-AND-WEAVER-SEPARATION'> pureEngineFocusAndWeaverBoundary : 'KontinuumInvariant' {
        doc /* Phase 11 Pure Inference-Engine Focus & Three-Layer Ecosystem Separation Contract: (1) Governance (Cedar Zero-Trust policy, budgets, provider routing, retries, and Frontier dispatch) is removed from Kontinuum and Marlin and owned strictly by Agent Gateway / WEAVER; Kontinuum owns pure inference-engine execution, 0-ULP kernels, COW KV/Radix custody, and SRFI-226 continuations, while Marlin owns the Scheme-first Agent Core; (2) Phase 11 Metal Q4_0 kernels (`1sg_8x16_f16a`, `4sg_64x64_bk64_f16a`) and static Split-K (`s2` square `K>=N`, `s8` wide-K `K>=4*N` via deterministic 8-way binary-tree `splitk_reduce`) MUST remain strictly independent of dynamic batch size `B` and pass bit-exact `memcmp == 0` 0-ULP parity across `B=1..64` and `dim=896,2048`; and (3) any ablated kernel candidate that regresses throughput or breaks 0-ULP MUST be pruned before merge. */
    }

    // -------------------------------------------------------------------------
    // Cross-Plane Boundary Records
    // -------------------------------------------------------------------------

    item def PeerEpochCut {
        doc /* Peer-to-peer Org-mode task slot at a shared epoch cut.
           claimedByPeer == 0 represents an unclaimed task. */
        attribute contextId : Integer;
        attribute epoch : Integer;
        attribute claimedByPeer : Integer;
        attribute done : Boolean;
    }

    item def ConsultationSignals {
        doc /* Decoupled shared-context consultation boundary:
           capabilityKind: 0 = structuralLocal, 1 = worldKnowledge,
           2 = deepCodeAudit, 3 = adversarialRedTeam. */
        attribute capabilityKind : Integer;
        attribute requiresRepoContext : Boolean;
        attribute m1Converged : Boolean;
        attribute de01Clean : Boolean;
        attribute uniqueDeduction : Boolean;
        attribute epistemicConflict : Boolean;
        attribute activeDefeater : Boolean;
        attribute openFrontiersNonEmpty : Boolean;
        attribute competingWorlds : Boolean;
        attribute distilledPacketReady : Boolean;
    }

    item def FrontierWritebackEnvelope {
        doc /* Epoch-fenced Frontier feedback writeback into shared Org context. */
        attribute consultEpoch : Integer;
        attribute currentEpoch : Integer;
        attribute contradictsM1 : Boolean;
        attribute oracleVerified : Boolean;
    }

    item def TtlWindowPolicy {
        doc /* Scenario A closed-API prompt-cache TTL window coalescer state.
           Prevents the sparse-escalation cold-write TTL trap while guaranteeing
           zero starvation for urgent or max-wait-expired requests. */
        attribute nowMs : Integer;
        attribute cacheExpiresAtMs : Integer;
        attribute queuedCount : Integer;
        attribute batchTarget : Integer;
        attribute oldestAgeMs : Integer;
        attribute maxWaitMs : Integer;
        attribute urgent : Boolean;
    }

    item def ZombieSlabCustody {
        doc /* Physical custody state for proactive HBM zombie-KV reclamation.
           Proactive reclaim MUST NOT fire while a logical session holds the
           slab, a GPU command ticket is in flight, or shared prefix refs > 0. */
        attribute invalidatedBySource : Boolean;
        attribute logicalLive : Boolean;
        attribute gpuInflight : Boolean;
        attribute sharedPrefixRefs : Integer;
    }

    item def LiveSessionReleaseHandoff {
        doc /* Cross-thread ownership contract between HTTP `/v1/graph-kv/reconcile`
           and the single-writer GPU scheduler thread in `kontinuum-serve`. */
        attribute httpEnqueuesOnly : Boolean;
        attribute schedulerDrainsPostWave : Boolean;
        attribute cowRefcountProtectsActive : Boolean;
        attribute unsharedRadixCheck : Boolean;
    }

    item def MetalZeroUlpKernelContract {
        doc /* Apple Silicon Metal Q4_0 bandwidth optimization contract:
           enforces batch-independent Static-Shape Split-K, decode-only LM-head
           GEMV, exact fused Gate+Up+SwiGLU, uniform Split-32 FlashGQA, and
           strict-reference FP16/Split-8 pipeline isolation. */
        attribute staticSplitKBatchIndependent : Boolean;
        attribute decodeOnlyLmHeadGemv : Boolean;
        attribute fusedGateUpExactSwiglu : Boolean;
        attribute flashSplitsUniformNonStrict : Boolean;
        attribute strictReferenceIsolated : Boolean;
    }

    item def MultiPeerBatchContract {
        doc /* Phase 4 multi-peer concurrent Metal batching and Marlin drift-sync contract. */
        attribute weightSharingGemvRowIndependent : Boolean;
        attribute cowPrefixSharedReadOnly : Boolean;
        attribute casEpochIngestRequiredBeforeClaim : Boolean;
        attribute autoDriftFailClosedPreservesBaseline : Boolean;
        attribute sharedWritebackInheritedByAllPeers : Boolean;
    }

    item def Phase5AsyncPrefillContract {
        doc /* Phase 5 fail-closed quant config, 0-ULP prefill kernels, and async Frontier overlap contract. */
        attribute quantConfigFailClosed : Boolean;
        attribute fusedGateUp64x64ZeroUlp : Boolean;
        attribute h16TwoSlabUniformPtMonotonicGuard : Boolean;
        attribute marlinDistillsBeforeAsyncSpawn : Boolean;
        attribute asyncWritebackEpochFenced : Boolean;
    }

    item def CampaignQualityGateContract {
        doc /* Non-substitutable Phase 6 Campaign adoption contract separating
           infrastructure checks (COW, selective cancel, local 0-ULP, Anti-LWW),
           scale-free D=128/Split-K silicon, oracle-gated M2->M1 promotion,
           independent task quality-equivalence, and shadow-rate disclosure. */
        attribute infraCowAndSelectiveCancelVerified : Boolean;
        attribute localZeroUlpAndAntiLwwVerified : Boolean;
        attribute d128ZeroUlpAndScaleFreeSplitK : Boolean;
        attribute oracleGatedM1AndDynamicRStar : Boolean;
        attribute independentQualityRecallPassed : Boolean;
        attribute zeroEscalationFalseNegatives : Boolean;
        attribute shadowRateExplicitlyDisclosed : Boolean;
    }

    item def GroundedHybridAdoptionContract {
        doc /* Phase 7 Arm 2-anchored conditional adoption contract requiring
           100% critical-fact preservation, immutable raw-evidence pull-through
           on escalation, scale-free 1-SG/FP16-A 0-ULP silicon, TTL keepalive
           wiring, latency budget compliance, and shadow GPU-hour rate <= Arm 2
           break-even. */
        attribute zeroBarrier1SgAndF16AZeroUlp : Boolean;
        attribute deterministicM1CriticalComplete : Boolean;
        attribute rawEvidencePullThroughEnabled : Boolean;
        attribute benchmarkSuiteDefectsAllCaught : Boolean;
        attribute withinArm2LatencyBudget : Boolean;
        attribute shadowRateWithinArm2Breakeven : Boolean;
        attribute ttlKeepaliveAndCompactionFenced : Boolean;
    }

    item def DynamicMultiDefectContract {
        doc /* Phase 8 dynamic mid-flight compaction and multi-defect recall +
           red-herring decoy precision admission contract. */
        attribute overlaid4SgFlashAndLowRegGemvZeroUlp : Boolean;
        attribute groundedExecutorClosedLoopFailClosed : Boolean;
        attribute midFlightCompactionFencesStaleWriteback : Boolean;
        attribute reprimeCostChargedToBothArms : Boolean;
        attribute multiDefectIncluding3HopAllCaught : Boolean;
        attribute zeroRedHerringDecoyFalsePositives : Boolean;
        attribute shadowRateWithinArm2Breakeven : Boolean;
    }

    item def DeltaTailComponentAuditContract {
        doc /* Phase 9 prefix-stable chronological delta-tail + Marlin Open-EDB
           connected-component parallel audit admission contract. */
        attribute chronologicalDeltaTailPrefixExact : Boolean;
        attribute epoch2SupersessionZeroStaleLeak : Boolean;
        attribute rStarCompactionFencesStaleEpoch : Boolean;
        attribute edbComponentPartitionPreservesKnownEdges : Boolean;
        attribute unmodeledEdgeGlobalFallbackDisclosed : Boolean;
        attribute directPerRequestLatencyTelemetryLogged : Boolean;
        attribute comparedAgainstBothArm2InPlaceAndDeltaTail : Boolean;
        attribute shadowRateSignedDeltaDisclosed : Boolean;
    }

    item def Phase10SchemePipelinedFallbackContract {
        doc /* Phase 10 single-source-of-truth Scheme policy ownership, thin Rust
           effect boundary, pipelined escalation fencing, multi-delta prefix
           induction, and bounded global-coupling fallback admission contract. */
        attribute schemeSingleSourceOfTruthPolicy : Boolean;
        attribute rustThinProjectionAndEffectBoundaryOnly : Boolean;
        attribute pipelinedEscalationEpochFenced : Boolean;
        attribute multiDeltaChronologicalPrefixInductive : Boolean;
        attribute boundedGlobalFallbackRescuesUnmodeledEdges : Boolean;
        attribute fallbackCostAndWallChargedHonestly : Boolean;
    }

    item def Phase11EngineSiliconAndBoundaryContract {
        doc /* Phase 11 pure inference-engine silicon & 3-layer ecosystem
           separation contract (Kontinuum Engine -> Marlin Agent Core |
           Separated Agent Gateway & WEAVER). */
        attribute governanceRemovedToWeaverGateway : Boolean;
        attribute kontinuumPureInferenceEngineOnly : Boolean;
        attribute staticSplitKS2S8BatchIndependent : Boolean;
        attribute metal1sgF16aAnd4sgBk64ZeroUlp : Boolean;
        attribute regressiveAblationCandidatesPruned : Boolean;
    }

    item def Phase12SeqFmaAndFusedEpilogueContract {
        doc /* Phase 12 Zero-TG Sequential-FMA 0-ULP Q4_0 B=1 decode, 4-in-1
           Split-K+Residual+RMSNorm+FP16A epilogue fusion, direct-FP16IO FFN,
           fused FlashGQA FP16A merge, and B>4 COW8 D=128 dispatch contract. */
        attribute startupSiliconSeqFmaProbeVerified : Boolean;
        attribute fusedEpilogueBitExactNoBufferAlias : Boolean;
        attribute directF16IoGateUpAndMergeZeroUlp : Boolean;
        attribute cow8D128DispatchedForMultiPeerGt4 : Boolean;
        attribute regressiveCandidatesPrunedByAblation : Boolean;
    }

    // -------------------------------------------------------------------------
    // Cross-Plane Admission Boundary Predicates
    // -------------------------------------------------------------------------

    calc def MayClaimPeerTask {
        doc /* Lock-free peer CAS claim admission: succeeds only on an open,
           unclaimed task whose epoch matches the peer's observed cut. */
        in item slot : PeerEpochCut;
        in expectedEpoch : Integer;
        return : Boolean;
        slot.claimedByPeer == 0 and not slot.done and slot.epoch == expectedEpoch
    }

    calc def MayCommitPeerTask {
        doc /* Stale-epoch fencing on task settlement: only the claiming peer
           holding the current authoritative epoch may commit completion. */
        in item slot : PeerEpochCut;
        in peer : Integer;
        in heldEpoch : Integer;
        return : Boolean;
        peer > 0 and slot.claimedByPeer == peer and not slot.done and slot.epoch == heldEpoch
    }

    calc def SelectConsultationAction {
        doc /* Decoupled Shared-Context Consultation dispatch:
           0 = bypassM1 (clean structuralLocal only),
           1 = localAccumulate (local open peer executes or distills evidence first),
           2 = consultFrontier (send distilled evidence packet or stateless query). */
        in item s : ConsultationSignals;
        return : Integer;
        if s.capabilityKind == 1 and not s.requiresRepoContext ? 2
        else if (s.epistemicConflict or s.activeDefeater or s.openFrontiersNonEmpty or
                 s.competingWorlds or s.capabilityKind == 1 or s.capabilityKind == 2 or
                 s.capabilityKind == 3) ?
            (if s.distilledPacketReady ? 2 else 1)
        else if s.m1Converged and s.de01Clean and s.uniqueDeduction ? 0
        else 1
    }

    calc def ClassifyFrontierWriteback {
        doc /* Anti-LWW epoch-fenced writeback classification:
           0 = rejectedStaleEpoch, 1 = epistemicConflict,
           2 = m2FrontierAdvisory, 3 = m1VerifiedPromoted. */
        in item w : FrontierWritebackEnvelope;
        return : Integer;
        if w.consultEpoch != w.currentEpoch ? 0
        else if w.contradictsM1 ? 1
        else if w.oracleVerified ? 3
        else 2
    }

    calc def TtlWindowAction {
        doc /* Scenario A TTL window coalescing decision:
           0 = enqueue_wait (coalesce into next warm burst),
           1 = flush_warm_hit (closed-API prefix cache is currently warm),
           2 = flush_cold_window (urgent, batch full, or maxWait reached). */
        in item p : TtlWindowPolicy;
        return : Integer;
        if p.nowMs < p.cacheExpiresAtMs ? 1
        else if p.urgent or p.queuedCount >= p.batchTarget or p.oldestAgeMs >= p.maxWaitMs ? 2
        else 0
    }

    calc def MayProactivelyReclaimSlab {
        doc /* Proactive HBM zombie-KV reclaim boundary (Lever B, 0-ULP):
           reclaim is legal ONLY after source invalidation, logical detachment,
           GPU ticket retirement, and zero remaining shared-prefix references. */
        in item c : ZombieSlabCustody;
        return : Boolean;
        c.invalidatedBySource and not c.logicalLive and not c.gpuInflight and c.sharedPrefixRefs == 0
    }

    calc def LiveSessionReleaseSafety {
        doc /* Admits live Metal session reclamation ONLY under single-writer
           scheduler queue drain with COW refcount and shared-radix guards. */
        in item h : LiveSessionReleaseHandoff;
        return : Boolean;
        h.httpEnqueuesOnly and h.schedulerDrainsPostWave and
            h.cowRefcountProtectsActive and h.unsharedRadixCheck
    }

    calc def MetalZeroUlpKernelAdmitted {
        doc /* Admits Phase 3 Metal Q4_0 bandwidth kernels ONLY when every
           0-ULP batch-invariance and strict-reference isolation guard holds. */
        in item k : MetalZeroUlpKernelContract;
        return : Boolean;
        k.staticSplitKBatchIndependent and k.decodeOnlyLmHeadGemv and
            k.fusedGateUpExactSwiglu and k.flashSplitsUniformNonStrict and
            k.strictReferenceIsolated
    }

    calc def MultiPeerBatchAdmitted {
        doc /* Admits Phase 4 multi-peer concurrent batching and automated
           Marlin drift synchronization ONLY when all 5 safety invariants hold. */
        in item m : MultiPeerBatchContract;
        return : Boolean;
        m.weightSharingGemvRowIndependent and m.cowPrefixSharedReadOnly and
            m.casEpochIngestRequiredBeforeClaim and m.autoDriftFailClosedPreservesBaseline and
            m.sharedWritebackInheritedByAllPeers
    }

    calc def Phase5AsyncPrefillAdmitted {
        doc /* Admits Phase 5 prefill kernels and async Frontier overlap ONLY when
           all 5 fail-closed, 0-ULP, causal distillation, and epoch-fencing guards hold. */
        in item p5 : Phase5AsyncPrefillContract;
        return : Boolean;
        p5.quantConfigFailClosed and p5.fusedGateUp64x64ZeroUlp and
            p5.h16TwoSlabUniformPtMonotonicGuard and p5.marlinDistillsBeforeAsyncSpawn and
            p5.asyncWritebackEpochFenced
    }

    calc def CampaignDispositionAdmitted {
        doc /* Admits a Hybrid Campaign arm ONLY when all non-substitutable
           infrastructure, scale-free silicon, oracle-promotion, independent
           quality-equivalence, and shadow-rate disclosure gates pass. */
        in item c : CampaignQualityGateContract;
        return : Boolean;
        c.infraCowAndSelectiveCancelVerified and c.localZeroUlpAndAntiLwwVerified and
            c.d128ZeroUlpAndScaleFreeSplitK and c.oracleGatedM1AndDynamicRStar and
            c.independentQualityRecallPassed and c.zeroEscalationFalseNegatives and
            c.shadowRateExplicitlyDisclosed
    }

    calc def GroundedHybridAdmitted {
        doc /* Admits a Phase 7 Grounded Hybrid arm conditionally ONLY when
           all 7 silicon, critical-fact completeness, raw-evidence pull-through,
           Arm 2 latency/break-even, and TTL/compaction guards hold. */
        in item g : GroundedHybridAdoptionContract;
        return : Boolean;
        g.zeroBarrier1SgAndF16AZeroUlp and g.deterministicM1CriticalComplete and
            g.rawEvidencePullThroughEnabled and g.benchmarkSuiteDefectsAllCaught and
            g.withinArm2LatencyBudget and g.shadowRateWithinArm2Breakeven and
            g.ttlKeepaliveAndCompactionFenced
    }

    calc def DynamicMultiDefectAdmitted {
        doc /* Admits a Phase 8 Dynamic Grounded Hybrid arm ONLY when overlaid
           4-SG D=128 & low-reg GEMV 0-ULP, fail-closed GroundedConsultationExecutor,
           mid-flight stale-epoch fencing, symmetric Epoch-2 re-prime accounting,
           all planted multi-hop defects, zero red-herring decoy false positives,
           and Arm 2 break-even compliance all hold. */
        in item d : DynamicMultiDefectContract;
        return : Boolean;
        d.overlaid4SgFlashAndLowRegGemvZeroUlp and d.groundedExecutorClosedLoopFailClosed and
            d.midFlightCompactionFencesStaleWriteback and d.reprimeCostChargedToBothArms and
            d.multiDefectIncluding3HopAllCaught and d.zeroRedHerringDecoyFalsePositives and
            d.shadowRateWithinArm2Breakeven
    }

    calc def DeltaTailComponentAuditAdmitted {
        doc /* Admits a Phase 9 Prefix-Stable Delta-Tail + EDB Component Parallel
           Audit deployment ONLY when prefix-stable 0-ULP append, zero-leak
           Epoch-2 supersession, R* compaction fencing, EDB component preservation,
           explicit unmodeled-edge fallback disclosure, direct per-request latency
           telemetry, symmetric Arm 2-InPlace + Arm 2-Delta-Tail controls, and
           signed shadow-rate delta disclosure all hold. */
        in item p : DeltaTailComponentAuditContract;
        return : Boolean;
        p.chronologicalDeltaTailPrefixExact and p.epoch2SupersessionZeroStaleLeak and
            p.rStarCompactionFencesStaleEpoch and p.edbComponentPartitionPreservesKnownEdges and
            p.unmodeledEdgeGlobalFallbackDisclosed and p.directPerRequestLatencyTelemetryLogged and
            p.comparedAgainstBothArm2InPlaceAndDeltaTail and p.shadowRateSignedDeltaDisclosed
    }

    calc def Phase10SchemePipelinedFallbackAdmitted {
        doc /* Admits Phase 10 ONLY when Marlin Scheme owns all Graph-KV policy
           logic, Rust tooling remains a thin zero-JSON projection + Tokio effect
           boundary, pipelined escalations are epoch-fenced against compaction,
           multi-delta appends preserve prefix induction, and bounded global
           fallback rescues unmodeled runtime edges with honest cost accounting. */
        in item p : Phase10SchemePipelinedFallbackContract;
        return : Boolean;
        p.schemeSingleSourceOfTruthPolicy and p.rustThinProjectionAndEffectBoundaryOnly and
            p.pipelinedEscalationEpochFenced and p.multiDeltaChronologicalPrefixInductive and
            p.boundedGlobalFallbackRescuesUnmodeledEdges and p.fallbackCostAndWallChargedHonestly
    }

    calc def Phase11EngineBoundaryAdmitted {
        doc /* Admits Phase 11 ONLY when Governance is separated to Agent Gateway
           / WEAVER, Kontinuum remains strictly a pure inference engine, static
           s2/s8 Split-K and Metal Q4_0 kernels preserve batch-independent 0-ULP
           parity, and regressive ablated candidates are pruned. */
        in item p : Phase11EngineSiliconAndBoundaryContract;
        return : Boolean;
        p.governanceRemovedToWeaverGateway and p.kontinuumPureInferenceEngineOnly and
            p.staticSplitKS2S8BatchIndependent and p.metal1sgF16aAnd4sgBk64ZeroUlp and
            p.regressiveAblationCandidatesPruned
    }

    calc def Phase12EngineKernelAdmitted {
        doc /* Admits Phase 12 ONLY when zero-TG sequential-FMA B=1 decode is
           gated by startup silicon 0-ULP verification, 4-in-1 epilogue fusions
           avoid buffer aliasing, direct-FP16IO gate+up and FlashGQA merge pass
           memcmp==0, B>4 COW decode uses cow8_d128, and slow candidates are pruned. */
        in item p : Phase12SeqFmaAndFusedEpilogueContract;
        return : Boolean;
        p.startupSiliconSeqFmaProbeVerified and p.fusedEpilogueBitExactNoBufferAlias and
            p.directF16IoGateUpAndMergeZeroUlp and p.cow8D128DispatchedForMultiPeerGt4 and
            p.regressiveCandidatesPrunedByAblation
    }

    calc def UnifiedSystemBoundary {
        doc /* Cross-plane admission witness exercising positive and negative
           controls across Peer Org-mode CAS, Decoupled Shared-Context
           Consultation + Anti-LWW Writeback, Proactive HBM Zombie-KV Custody,
           and ModelSpec DAG-Attention. */
        return : Boolean;
        item openSlot : PeerEpochCut {
            attribute :>> contextId = 1;
            attribute :>> epoch = 7;
            attribute :>> claimedByPeer = 0;
            attribute :>> done = false;
        }
        item claimedSlot : PeerEpochCut {
            attribute :>> contextId = 1;
            attribute :>> epoch = 8;
            attribute :>> claimedByPeer = 3;
            attribute :>> done = false;
        }
        item cleanBypass : ConsultationSignals {
            attribute :>> capabilityKind = 0;
            attribute :>> requiresRepoContext = true;
            attribute :>> m1Converged = true;
            attribute :>> de01Clean = true;
            attribute :>> uniqueDeduction = true;
            attribute :>> epistemicConflict = false;
            attribute :>> activeDefeater = false;
            attribute :>> openFrontiersNonEmpty = false;
            attribute :>> competingWorlds = false;
            attribute :>> distilledPacketReady = true;
        }
        item auditPreDistill : ConsultationSignals {
            attribute :>> capabilityKind = 2;
            attribute :>> requiresRepoContext = true;
            attribute :>> m1Converged = false;
            attribute :>> de01Clean = true;
            attribute :>> uniqueDeduction = false;
            attribute :>> epistemicConflict = false;
            attribute :>> activeDefeater = false;
            attribute :>> openFrontiersNonEmpty = false;
            attribute :>> competingWorlds = false;
            attribute :>> distilledPacketReady = false;
        }
        item auditDistilled : ConsultationSignals {
            attribute :>> capabilityKind = 2;
            attribute :>> requiresRepoContext = true;
            attribute :>> m1Converged = true;
            attribute :>> de01Clean = true;
            attribute :>> uniqueDeduction = true;
            attribute :>> epistemicConflict = false;
            attribute :>> activeDefeater = false;
            attribute :>> openFrontiersNonEmpty = false;
            attribute :>> competingWorlds = false;
            attribute :>> distilledPacketReady = true;
        }
        item statelessWorldKnowledge : ConsultationSignals {
            attribute :>> capabilityKind = 1;
            attribute :>> requiresRepoContext = false;
            attribute :>> m1Converged = false;
            attribute :>> de01Clean = true;
            attribute :>> uniqueDeduction = false;
            attribute :>> epistemicConflict = false;
            attribute :>> activeDefeater = false;
            attribute :>> openFrontiersNonEmpty = false;
            attribute :>> competingWorlds = false;
            attribute :>> distilledPacketReady = false;
        }
        item advisoryWb : FrontierWritebackEnvelope {
            attribute :>> consultEpoch = 8;
            attribute :>> currentEpoch = 8;
            attribute :>> contradictsM1 = false;
            attribute :>> oracleVerified = false;
        }
        item promotedWb : FrontierWritebackEnvelope {
            attribute :>> consultEpoch = 8;
            attribute :>> currentEpoch = 8;
            attribute :>> contradictsM1 = false;
            attribute :>> oracleVerified = true;
        }
        item conflictWb : FrontierWritebackEnvelope {
            attribute :>> consultEpoch = 8;
            attribute :>> currentEpoch = 8;
            attribute :>> contradictsM1 = true;
            attribute :>> oracleVerified = true;
        }
        item staleWb : FrontierWritebackEnvelope {
            attribute :>> consultEpoch = 7;
            attribute :>> currentEpoch = 8;
            attribute :>> contradictsM1 = false;
            attribute :>> oracleVerified = true;
        }
        item ttlWait : TtlWindowPolicy {
            attribute :>> nowMs = 500;
            attribute :>> cacheExpiresAtMs = 300;
            attribute :>> queuedCount = 1;
            attribute :>> batchTarget = 3;
            attribute :>> oldestAgeMs = 10;
            attribute :>> maxWaitMs = 200;
            attribute :>> urgent = false;
        }
        item ttlWarm : TtlWindowPolicy {
            attribute :>> nowMs = 200;
            attribute :>> cacheExpiresAtMs = 300;
            attribute :>> queuedCount = 1;
            attribute :>> batchTarget = 3;
            attribute :>> oldestAgeMs = 10;
            attribute :>> maxWaitMs = 200;
            attribute :>> urgent = false;
        }
        item ttlUrgent : TtlWindowPolicy {
            attribute :>> nowMs = 500;
            attribute :>> cacheExpiresAtMs = 300;
            attribute :>> queuedCount = 1;
            attribute :>> batchTarget = 3;
            attribute :>> oldestAgeMs = 10;
            attribute :>> maxWaitMs = 200;
            attribute :>> urgent = true;
        }
        item safeZombie : ZombieSlabCustody {
            attribute :>> invalidatedBySource = true;
            attribute :>> logicalLive = false;
            attribute :>> gpuInflight = false;
            attribute :>> sharedPrefixRefs = 0;
        }
        item gpuPinnedZombie : ZombieSlabCustody {
            attribute :>> invalidatedBySource = true;
            attribute :>> logicalLive = false;
            attribute :>> gpuInflight = true;
            attribute :>> sharedPrefixRefs = 0;
        }
        item sharedPrefixSlab : ZombieSlabCustody {
            attribute :>> invalidatedBySource = true;
            attribute :>> logicalLive = false;
            attribute :>> gpuInflight = false;
            attribute :>> sharedPrefixRefs = 2;
        }
        item safeLiveHandoff : LiveSessionReleaseHandoff {
            attribute :>> httpEnqueuesOnly = true;
            attribute :>> schedulerDrainsPostWave = true;
            attribute :>> cowRefcountProtectsActive = true;
            attribute :>> unsharedRadixCheck = true;
        }
        item unsafeDirectHttpHandoff : LiveSessionReleaseHandoff {
            attribute :>> httpEnqueuesOnly = false;
            attribute :>> schedulerDrainsPostWave = true;
            attribute :>> cowRefcountProtectsActive = true;
            attribute :>> unsharedRadixCheck = true;
        }
        item safeMetalKernelContract : MetalZeroUlpKernelContract {
            attribute :>> staticSplitKBatchIndependent = true;
            attribute :>> decodeOnlyLmHeadGemv = true;
            attribute :>> fusedGateUpExactSwiglu = true;
            attribute :>> flashSplitsUniformNonStrict = true;
            attribute :>> strictReferenceIsolated = true;
        }
        item unsafeDynamicBatchSplitK : MetalZeroUlpKernelContract {
            attribute :>> staticSplitKBatchIndependent = false;
            attribute :>> decodeOnlyLmHeadGemv = true;
            attribute :>> fusedGateUpExactSwiglu = true;
            attribute :>> flashSplitsUniformNonStrict = true;
            attribute :>> strictReferenceIsolated = true;
        }
        item safeMultiPeerContract : MultiPeerBatchContract {
            attribute :>> weightSharingGemvRowIndependent = true;
            attribute :>> cowPrefixSharedReadOnly = true;
            attribute :>> casEpochIngestRequiredBeforeClaim = true;
            attribute :>> autoDriftFailClosedPreservesBaseline = true;
            attribute :>> sharedWritebackInheritedByAllPeers = true;
        }
        item unsafeDropBaselineOn503 : MultiPeerBatchContract {
            attribute :>> weightSharingGemvRowIndependent = true;
            attribute :>> cowPrefixSharedReadOnly = true;
            attribute :>> casEpochIngestRequiredBeforeClaim = true;
            attribute :>> autoDriftFailClosedPreservesBaseline = false;
            attribute :>> sharedWritebackInheritedByAllPeers = true;
        }
        item safePhase5Contract : Phase5AsyncPrefillContract {
            attribute :>> quantConfigFailClosed = true;
            attribute :>> fusedGateUp64x64ZeroUlp = true;
            attribute :>> h16TwoSlabUniformPtMonotonicGuard = true;
            attribute :>> marlinDistillsBeforeAsyncSpawn = true;
            attribute :>> asyncWritebackEpochFenced = true;
        }
        item unsafeSilentQuantFallback : Phase5AsyncPrefillContract {
            attribute :>> quantConfigFailClosed = false;
            attribute :>> fusedGateUp64x64ZeroUlp = true;
            attribute :>> h16TwoSlabUniformPtMonotonicGuard = true;
            attribute :>> marlinDistillsBeforeAsyncSpawn = true;
            attribute :>> asyncWritebackEpochFenced = true;
        }
        item unsafeAsyncUnfencedWriteback : Phase5AsyncPrefillContract {
            attribute :>> quantConfigFailClosed = true;
            attribute :>> fusedGateUp64x64ZeroUlp = true;
            attribute :>> h16TwoSlabUniformPtMonotonicGuard = true;
            attribute :>> marlinDistillsBeforeAsyncSpawn = true;
            attribute :>> asyncWritebackEpochFenced = false;
        }
        item admittedArm4b3B : CampaignQualityGateContract {
            attribute :>> infraCowAndSelectiveCancelVerified = true;
            attribute :>> localZeroUlpAndAntiLwwVerified = true;
            attribute :>> d128ZeroUlpAndScaleFreeSplitK = true;
            attribute :>> oracleGatedM1AndDynamicRStar = true;
            attribute :>> independentQualityRecallPassed = true;
            attribute :>> zeroEscalationFalseNegatives = true;
            attribute :>> shadowRateExplicitlyDisclosed = true;
        }
        item rejectedArm4a05BLowRecall : CampaignQualityGateContract {
            attribute :>> infraCowAndSelectiveCancelVerified = true;
            attribute :>> localZeroUlpAndAntiLwwVerified = true;
            attribute :>> d128ZeroUlpAndScaleFreeSplitK = true;
            attribute :>> oracleGatedM1AndDynamicRStar = true;
            attribute :>> independentQualityRecallPassed = false;
            attribute :>> zeroEscalationFalseNegatives = true;
            attribute :>> shadowRateExplicitlyDisclosed = true;
        }
        item rejectedUndisclosedShadowRate : CampaignQualityGateContract {
            attribute :>> infraCowAndSelectiveCancelVerified = true;
            attribute :>> localZeroUlpAndAntiLwwVerified = true;
            attribute :>> d128ZeroUlpAndScaleFreeSplitK = true;
            attribute :>> oracleGatedM1AndDynamicRStar = true;
            attribute :>> independentQualityRecallPassed = true;
            attribute :>> zeroEscalationFalseNegatives = true;
            attribute :>> shadowRateExplicitlyDisclosed = false;
        }
        item admittedPhase7Grounded3B : GroundedHybridAdoptionContract {
            attribute :>> zeroBarrier1SgAndF16AZeroUlp = true;
            attribute :>> deterministicM1CriticalComplete = true;
            attribute :>> rawEvidencePullThroughEnabled = true;
            attribute :>> benchmarkSuiteDefectsAllCaught = true;
            attribute :>> withinArm2LatencyBudget = true;
            attribute :>> shadowRateWithinArm2Breakeven = true;
            attribute :>> ttlKeepaliveAndCompactionFenced = true;
        }
        item rejectedMissedCriticalFact : GroundedHybridAdoptionContract {
            attribute :>> zeroBarrier1SgAndF16AZeroUlp = true;
            attribute :>> deterministicM1CriticalComplete = false;
            attribute :>> rawEvidencePullThroughEnabled = true;
            attribute :>> benchmarkSuiteDefectsAllCaught = true;
            attribute :>> withinArm2LatencyBudget = true;
            attribute :>> shadowRateWithinArm2Breakeven = true;
            attribute :>> ttlKeepaliveAndCompactionFenced = true;
        }
        item rejectedNoRawPullThrough : GroundedHybridAdoptionContract {
            attribute :>> zeroBarrier1SgAndF16AZeroUlp = true;
            attribute :>> deterministicM1CriticalComplete = true;
            attribute :>> rawEvidencePullThroughEnabled = false;
            attribute :>> benchmarkSuiteDefectsAllCaught = true;
            attribute :>> withinArm2LatencyBudget = true;
            attribute :>> shadowRateWithinArm2Breakeven = true;
            attribute :>> ttlKeepaliveAndCompactionFenced = true;
        }
        item rejectedAboveArm2Breakeven : GroundedHybridAdoptionContract {
            attribute :>> zeroBarrier1SgAndF16AZeroUlp = true;
            attribute :>> deterministicM1CriticalComplete = true;
            attribute :>> rawEvidencePullThroughEnabled = true;
            attribute :>> benchmarkSuiteDefectsAllCaught = true;
            attribute :>> withinArm2LatencyBudget = true;
            attribute :>> shadowRateWithinArm2Breakeven = false;
            attribute :>> ttlKeepaliveAndCompactionFenced = true;
        }
        item admittedPhase8Dynamic3B : DynamicMultiDefectContract {
            attribute :>> overlaid4SgFlashAndLowRegGemvZeroUlp = true;
            attribute :>> groundedExecutorClosedLoopFailClosed = true;
            attribute :>> midFlightCompactionFencesStaleWriteback = true;
            attribute :>> reprimeCostChargedToBothArms = true;
            attribute :>> multiDefectIncluding3HopAllCaught = true;
            attribute :>> zeroRedHerringDecoyFalsePositives = true;
            attribute :>> shadowRateWithinArm2Breakeven = true;
        }
        item rejectedDecoyFalsePositive : DynamicMultiDefectContract {
            attribute :>> overlaid4SgFlashAndLowRegGemvZeroUlp = true;
            attribute :>> groundedExecutorClosedLoopFailClosed = true;
            attribute :>> midFlightCompactionFencesStaleWriteback = true;
            attribute :>> reprimeCostChargedToBothArms = true;
            attribute :>> multiDefectIncluding3HopAllCaught = true;
            attribute :>> zeroRedHerringDecoyFalsePositives = false;
            attribute :>> shadowRateWithinArm2Breakeven = true;
        }
        item rejectedUnfencedMidFlightStaleWriteback : DynamicMultiDefectContract {
            attribute :>> overlaid4SgFlashAndLowRegGemvZeroUlp = true;
            attribute :>> groundedExecutorClosedLoopFailClosed = true;
            attribute :>> midFlightCompactionFencesStaleWriteback = false;
            attribute :>> reprimeCostChargedToBothArms = true;
            attribute :>> multiDefectIncluding3HopAllCaught = true;
            attribute :>> zeroRedHerringDecoyFalsePositives = true;
            attribute :>> shadowRateWithinArm2Breakeven = true;
        }
        item rejectedUnchargedReprimeCost : DynamicMultiDefectContract {
            attribute :>> overlaid4SgFlashAndLowRegGemvZeroUlp = true;
            attribute :>> groundedExecutorClosedLoopFailClosed = true;
            attribute :>> midFlightCompactionFencesStaleWriteback = true;
            attribute :>> reprimeCostChargedToBothArms = false;
            attribute :>> multiDefectIncluding3HopAllCaught = true;
            attribute :>> zeroRedHerringDecoyFalsePositives = true;
            attribute :>> shadowRateWithinArm2Breakeven = true;
        }
        item admittedPhase9DeltaTail3B : DeltaTailComponentAuditContract {
            attribute :>> chronologicalDeltaTailPrefixExact = true;
            attribute :>> epoch2SupersessionZeroStaleLeak = true;
            attribute :>> rStarCompactionFencesStaleEpoch = true;
            attribute :>> edbComponentPartitionPreservesKnownEdges = true;
            attribute :>> unmodeledEdgeGlobalFallbackDisclosed = true;
            attribute :>> directPerRequestLatencyTelemetryLogged = true;
            attribute :>> comparedAgainstBothArm2InPlaceAndDeltaTail = true;
            attribute :>> shadowRateSignedDeltaDisclosed = true;
        }
        item rejectedStaleEpoch1SupersessionLeak : DeltaTailComponentAuditContract {
            attribute :>> chronologicalDeltaTailPrefixExact = true;
            attribute :>> epoch2SupersessionZeroStaleLeak = false;
            attribute :>> rStarCompactionFencesStaleEpoch = true;
            attribute :>> edbComponentPartitionPreservesKnownEdges = true;
            attribute :>> unmodeledEdgeGlobalFallbackDisclosed = true;
            attribute :>> directPerRequestLatencyTelemetryLogged = true;
            attribute :>> comparedAgainstBothArm2InPlaceAndDeltaTail = true;
            attribute :>> shadowRateSignedDeltaDisclosed = true;
        }
        item rejectedUnmodeledEdgeWithoutFallback : DeltaTailComponentAuditContract {
            attribute :>> chronologicalDeltaTailPrefixExact = true;
            attribute :>> epoch2SupersessionZeroStaleLeak = true;
            attribute :>> rStarCompactionFencesStaleEpoch = true;
            attribute :>> edbComponentPartitionPreservesKnownEdges = true;
            attribute :>> unmodeledEdgeGlobalFallbackDisclosed = false;
            attribute :>> directPerRequestLatencyTelemetryLogged = true;
            attribute :>> comparedAgainstBothArm2InPlaceAndDeltaTail = true;
            attribute :>> shadowRateSignedDeltaDisclosed = true;
        }
        item rejectedIndirectLatencyAttribution : DeltaTailComponentAuditContract {
            attribute :>> chronologicalDeltaTailPrefixExact = true;
            attribute :>> epoch2SupersessionZeroStaleLeak = true;
            attribute :>> rStarCompactionFencesStaleEpoch = true;
            attribute :>> edbComponentPartitionPreservesKnownEdges = true;
            attribute :>> unmodeledEdgeGlobalFallbackDisclosed = true;
            attribute :>> directPerRequestLatencyTelemetryLogged = false;
            attribute :>> comparedAgainstBothArm2InPlaceAndDeltaTail = true;
            attribute :>> shadowRateSignedDeltaDisclosed = true;
        }
        item admittedPhase10SchemePipelined : Phase10SchemePipelinedFallbackContract {
            attribute :>> schemeSingleSourceOfTruthPolicy = true;
            attribute :>> rustThinProjectionAndEffectBoundaryOnly = true;
            attribute :>> pipelinedEscalationEpochFenced = true;
            attribute :>> multiDeltaChronologicalPrefixInductive = true;
            attribute :>> boundedGlobalFallbackRescuesUnmodeledEdges = true;
            attribute :>> fallbackCostAndWallChargedHonestly = true;
        }
        item rejectedDuplicatedRustPolicy : Phase10SchemePipelinedFallbackContract {
            attribute :>> schemeSingleSourceOfTruthPolicy = true;
            attribute :>> rustThinProjectionAndEffectBoundaryOnly = false;
            attribute :>> pipelinedEscalationEpochFenced = true;
            attribute :>> multiDeltaChronologicalPrefixInductive = true;
            attribute :>> boundedGlobalFallbackRescuesUnmodeledEdges = true;
            attribute :>> fallbackCostAndWallChargedHonestly = true;
        }
        item rejectedUnfencedPipelinedEscalation : Phase10SchemePipelinedFallbackContract {
            attribute :>> schemeSingleSourceOfTruthPolicy = true;
            attribute :>> rustThinProjectionAndEffectBoundaryOnly = true;
            attribute :>> pipelinedEscalationEpochFenced = false;
            attribute :>> multiDeltaChronologicalPrefixInductive = true;
            attribute :>> boundedGlobalFallbackRescuesUnmodeledEdges = true;
            attribute :>> fallbackCostAndWallChargedHonestly = true;
        }
        item rejectedUnchargedFallbackCost : Phase10SchemePipelinedFallbackContract {
            attribute :>> schemeSingleSourceOfTruthPolicy = true;
            attribute :>> rustThinProjectionAndEffectBoundaryOnly = true;
            attribute :>> pipelinedEscalationEpochFenced = true;
            attribute :>> multiDeltaChronologicalPrefixInductive = true;
            attribute :>> boundedGlobalFallbackRescuesUnmodeledEdges = true;
            attribute :>> fallbackCostAndWallChargedHonestly = false;
        }
        item admittedPhase11PureEngine : Phase11EngineSiliconAndBoundaryContract {
            attribute :>> governanceRemovedToWeaverGateway = true;
            attribute :>> kontinuumPureInferenceEngineOnly = true;
            attribute :>> staticSplitKS2S8BatchIndependent = true;
            attribute :>> metal1sgF16aAnd4sgBk64ZeroUlp = true;
            attribute :>> regressiveAblationCandidatesPruned = true;
        }
        item rejectedEngineEmbeddedGovernance : Phase11EngineSiliconAndBoundaryContract {
            attribute :>> governanceRemovedToWeaverGateway = false;
            attribute :>> kontinuumPureInferenceEngineOnly = true;
            attribute :>> staticSplitKS2S8BatchIndependent = true;
            attribute :>> metal1sgF16aAnd4sgBk64ZeroUlp = true;
            attribute :>> regressiveAblationCandidatesPruned = true;
        }
        item rejectedBatchDependentSplitK : Phase11EngineSiliconAndBoundaryContract {
            attribute :>> governanceRemovedToWeaverGateway = true;
            attribute :>> kontinuumPureInferenceEngineOnly = true;
            attribute :>> staticSplitKS2S8BatchIndependent = false;
            attribute :>> metal1sgF16aAnd4sgBk64ZeroUlp = true;
            attribute :>> regressiveAblationCandidatesPruned = true;
        }
        item admittedPhase12SeqFmaAndFused : Phase12SeqFmaAndFusedEpilogueContract {
            attribute :>> startupSiliconSeqFmaProbeVerified = true;
            attribute :>> fusedEpilogueBitExactNoBufferAlias = true;
            attribute :>> directF16IoGateUpAndMergeZeroUlp = true;
            attribute :>> cow8D128DispatchedForMultiPeerGt4 = true;
            attribute :>> regressiveCandidatesPrunedByAblation = true;
        }
        item rejectedUnverifiedSeqFma : Phase12SeqFmaAndFusedEpilogueContract {
            attribute :>> startupSiliconSeqFmaProbeVerified = false;
            attribute :>> fusedEpilogueBitExactNoBufferAlias = true;
            attribute :>> directF16IoGateUpAndMergeZeroUlp = true;
            attribute :>> cow8D128DispatchedForMultiPeerGt4 = true;
            attribute :>> regressiveCandidatesPrunedByAblation = true;
        }
        item rejectedAliasedFusedEpilogue : Phase12SeqFmaAndFusedEpilogueContract {
            attribute :>> startupSiliconSeqFmaProbeVerified = true;
            attribute :>> fusedEpilogueBitExactNoBufferAlias = false;
            attribute :>> directF16IoGateUpAndMergeZeroUlp = true;
            attribute :>> cow8D128DispatchedForMultiPeerGt4 = true;
            attribute :>> regressiveCandidatesPrunedByAblation = true;
        }
        MayClaimPeerTask(openSlot, 7) and
            not MayClaimPeerTask(openSlot, 6) and
            not MayClaimPeerTask(claimedSlot, 8) and
            MayCommitPeerTask(claimedSlot, 3, 8) and
            not MayCommitPeerTask(claimedSlot, 3, 7) and
            not MayCommitPeerTask(claimedSlot, 4, 8) and
            SelectConsultationAction(cleanBypass) == 0 and
            SelectConsultationAction(auditPreDistill) == 1 and
            SelectConsultationAction(auditDistilled) == 2 and
            SelectConsultationAction(statelessWorldKnowledge) == 2 and
            ClassifyFrontierWriteback(advisoryWb) == 2 and
            ClassifyFrontierWriteback(promotedWb) == 3 and
            ClassifyFrontierWriteback(conflictWb) == 1 and
            ClassifyFrontierWriteback(staleWb) == 0 and
            TtlWindowAction(ttlWait) == 0 and
            TtlWindowAction(ttlWarm) == 1 and
            TtlWindowAction(ttlUrgent) == 2 and
            MayProactivelyReclaimSlab(safeZombie) and
            not MayProactivelyReclaimSlab(gpuPinnedZombie) and
            not MayProactivelyReclaimSlab(sharedPrefixSlab) and
            LiveSessionReleaseSafety(safeLiveHandoff) and
            not LiveSessionReleaseSafety(unsafeDirectHttpHandoff) and
            MetalZeroUlpKernelAdmitted(safeMetalKernelContract) and
            not MetalZeroUlpKernelAdmitted(unsafeDynamicBatchSplitK) and
            MultiPeerBatchAdmitted(safeMultiPeerContract) and
            not MultiPeerBatchAdmitted(unsafeDropBaselineOn503) and
            Phase5AsyncPrefillAdmitted(safePhase5Contract) and
            not Phase5AsyncPrefillAdmitted(unsafeSilentQuantFallback) and
            not Phase5AsyncPrefillAdmitted(unsafeAsyncUnfencedWriteback) and
            CampaignDispositionAdmitted(admittedArm4b3B) and
            not CampaignDispositionAdmitted(rejectedArm4a05BLowRecall) and
            not CampaignDispositionAdmitted(rejectedUndisclosedShadowRate) and
            GroundedHybridAdmitted(admittedPhase7Grounded3B) and
            not GroundedHybridAdmitted(rejectedMissedCriticalFact) and
            not GroundedHybridAdmitted(rejectedNoRawPullThrough) and
            not GroundedHybridAdmitted(rejectedAboveArm2Breakeven) and
            DynamicMultiDefectAdmitted(admittedPhase8Dynamic3B) and
            not DynamicMultiDefectAdmitted(rejectedDecoyFalsePositive) and
            not DynamicMultiDefectAdmitted(rejectedUnfencedMidFlightStaleWriteback) and
            not DynamicMultiDefectAdmitted(rejectedUnchargedReprimeCost) and
            DeltaTailComponentAuditAdmitted(admittedPhase9DeltaTail3B) and
            not DeltaTailComponentAuditAdmitted(rejectedStaleEpoch1SupersessionLeak) and
            not DeltaTailComponentAuditAdmitted(rejectedUnmodeledEdgeWithoutFallback) and
            not DeltaTailComponentAuditAdmitted(rejectedIndirectLatencyAttribution) and
            Phase10SchemePipelinedFallbackAdmitted(admittedPhase10SchemePipelined) and
            not Phase10SchemePipelinedFallbackAdmitted(rejectedDuplicatedRustPolicy) and
            not Phase10SchemePipelinedFallbackAdmitted(rejectedUnfencedPipelinedEscalation) and
            not Phase10SchemePipelinedFallbackAdmitted(rejectedUnchargedFallbackCost) and
            Phase11EngineBoundaryAdmitted(admittedPhase11PureEngine) and
            not Phase11EngineBoundaryAdmitted(rejectedEngineEmbeddedGovernance) and
            not Phase11EngineBoundaryAdmitted(rejectedBatchDependentSplitK) and
            Phase12EngineKernelAdmitted(admittedPhase12SeqFmaAndFused) and
            not Phase12EngineKernelAdmitted(rejectedUnverifiedSeqFma) and
            not Phase12EngineKernelAdmitted(rejectedAliasedFusedEpilogue) and
            Phase13FlashAndFenceBoundary() and
            LeverageGatedArchitectureBoundary() and
            Phase15ActorFanoutBoundary() and
            Phase16ClusterBoundary() and
            not NonPrefixKvAdmitted(0, true, 0, 2, 50, true, true) and
            NonPrefixKvAdmitted(2, true, 0, 2, 50, true, true) and
            not NonPrefixKvAdmitted(2, false, 0, 2, 50, true, true)
    }
}

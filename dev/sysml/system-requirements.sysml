// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumRequirements {
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-CONT-COW'> 'zeroCopyContinuationFork' : 'KontinuumInvariant' {
        doc /* Multi-shot delimited continuation fork and structured thread / ActorNursery cancellation MUST share and reclaim ancestor KV/MLA/SSM blocks in O(1) with exact C11 atomic refcount conservation and zero leaked slabs. */
    }
    requirement <'REQ-CONTROL-ATOMIC-SAFETY'> controlAndActorAtomicity : 'KontinuumInvariant' {
        doc /* Kontinuum's runtime execution plane MUST uphold the formal control, atomic, and actor-nursery invariants bridged from upstream runtime proofs: (1) lock-free 3-state one-shot CAS (live -> consumed single-winner; consumed absorbing; live -> multishot COW promotion with no single-wait branch commit authority); (2) non-destructive pre-CAS validation of continuation barriers and prompt availability so rejected invocations leave live one-shot cells unconsumed; (3) unified Gerbil thread nursery and ActorNursery non-zero refill CAS (active == 0 absorbing -> zero orphaned threads), continuable-exception preservation, strictly-once teardown, and preserved device pin custody across suspend/unwind; (4) zero-hop DirectReplyPeer actor-call / actor-call-async ABA late-reply safety via Completion abandonment and actor-context mark survival across suspension. */
    }
    requirement <'REQ-COMPILER-CONTRACT'> 'semanticGraphAndExtensionAdmission' : 'KontinuumInvariant' {
        doc /* Every compiler/kernel extension MUST declare machine-checkable Requirements, Effects, Invalidation scope, and Evidence receipts; Gerbil-Ascent MUST enforce admissibility at compile/regime-shift boundaries (never in the per-token hot path), and POO local incremental repair MUST preserve unaffected IR nodes equivalently to cold compilation. */
    }
    requirement <'REQ-MODEL-REFINEMENT'> modelParametricExecution : 'KontinuumInvariant' {
        doc /* For each load, the format and ModelSpec adapters qualify lowering on its actual operands. An exact ordered cover by qualified regions must give the same observations as the source on those weights and initial state, under the declared numerical policy. Each region may reuse its law across the full domain of that law. Runtime adoption remains scoped to the original bound invocation. A service guarantee uses this load's state, tokenizer domain, eligible entries and resource bounds. Model names and parameter counts serve as provenance for concrete integration witnesses. */
    }
    requirement <'REQ-POO-PARSER'> 'structuralAndSemanticRollback' : 'KontinuumInvariant' {
        doc /* Gerbil-Parser LR checkpoints MUST mask syntactically illegal tokens via arbitrary-size vocab bitsets pre-sample. A Gerbil-POO ObjectContract violation revokes the rejected suffix immediately. Physical KV reuse requires all branch, checkpoint and device leases to retire. */
    }
    requirement <'REQ-DUAL-SPEED-SCHED'> 'fastPathPlasAndAsyncAscent' : 'KontinuumInvariant' {
        doc /* Per-token batch formation MUST execute in a sub-50us Fast-Path using Token-Budget coalescing and Autellix PLAS program-level fairness, while a retained Gerbil-Ascent Slow-Path incrementally derives Radix-TTL tiering, ETA prefetch, and cross-node spillover plans. */
    }
    requirement <'REQ-NO-HOTPATH-MIDDLEWARE'> 'directGambitToNativeAbi' : 'KontinuumInvariant' {
        doc /* Per-token control flow, unified Gerbil Scheme thread and :std/actor scheduling (zero Fiber/Actor abstraction split), safetensors mmap loading, and off-heap slab/ring submission MUST run directly in native Gerbil/Gambit -> audited C11/Accelerate/Metal/CUDA ABI with ZERO Rust/Tokio sidecar or Python/IPC middleware (ADR-0002 sealed). */
    }
    requirement <'REQ-BATCH-INVARIANCE'> 'deterministicEvidenceGate' : 'KontinuumInvariant' {
        doc /* Kernel optimizations and RLVR/GRPO rollout modes MUST guarantee 0-ULP batch-invariant deterministic reductions (RMSNorm and fixed-tile GEMM) gated by reproducible evidence. */
    }
    requirement <'REQ-ONLINE-TREE-PRUNING'> onlineTreeCancellationAndRadixRelease : 'KontinuumInvariant' {
        doc /* Online multi-branch tree orchestration (`POST /v1/tree/generate`) MUST elect at most one first-accept cancellation trigger via lock-free `:std/sync/atomic` CAS, abort losing sibling branches on the next Metal wave while preserving 0-ULP winner parity, guard `kont_radix_release` against peer active sessions sharing `phash`, and guarantee `live_cow_slabs == 0` upon quiescent teardown. */
    }
    requirement <'REQ-GATEWAY-ENGINE-SEPARATION'> strictGatewayInferenceSeparation : 'KontinuumInvariant' {
        doc /* Kontinuum MUST remain a pure continuation-native LLM inference engine strictly decoupled from the external Agent Gateway (Weaver, ADR-0015). Routing, virtual model resolution, Cedar policy evaluation/minting, Trust Lattice endorsement/promotion, Zero-Trust authority ledgers, budget settlement, durable workflow recovery, memory promotion banks, epistemic consolidation, and multi-actor/sandbox orchestration belong exclusively in Weaver or the upstream Agent Runtime and MUST NOT be hosted in Kontinuum `server/` or `bin/`. Kontinuum enforces only inference-coupled boundary invariants: the sealed 5-route OpenAI surface, opaque 4-tuple `kv_scope` physical KV slab non-aliasing, C4 Graph-KV, bi-temporal KV invalidation, `ProducerDigest` weight/PSO epoch fencing, and Byte-DFA/semantic rollback. */
    }
    requirement <'REQ-UNIFIED-SPEC-FRONTIER'> unifiedSpecFrontierExecution : 'KontinuumInvariant' {
        doc /* All decode, linear speculation, coalesced multi-request verification, Looped `RESUME_CORE1` dynamic-depth (`entry_stage`/`target_pass`), and multi-branch Spec-Tree execution MUST execute through ONE unified forest-shaped `SpecFrontier` kernel (`parent[i] < i`, `parent[i] >= 0 => req_id[parent[i]] == req_id[i]`, fail-closed `-1` pre-mutation / `-2` post-mutation custody) with zero dual-track legacy verifier engines retained (ADR-0071 Step 1). */
    }
    requirement <'REQ-SPARSE-SSM-CHECKPOINT'> compactAndSparseSsmCheckpointing : 'KontinuumInvariant' {
        doc /* Hybrid-SSM arenas MUST allocate logical slots strictly for `active_passes` (eliminating dead `max_passes` tail slots, e.g., 72 vs 84 on 27B T=3 = -14.3%), capture speculative SSM ring checkpoints sparsely at stride `S` (`ceil(W / S)` checkpoints with deterministic 0-ULP replay distance `< S`), perform O(1) sole-owner move-borrow without full branch clones, and unconditionally advise idle ring/coda ranges after wave commit (ADR-0071 Step 1). */
    }
    requirement <'REQ-DRAFT-PROVIDER-ACTIVE-PARAMS'> pluggableDraftProviderAndSparseActiveParams : 'KontinuumInvariant' {
        doc /* Throughput scaling beyond the measured dense AMX roofline (`3.56 TFLOPS`, `148.9 GB/s` on 19-core M2 Pro) MUST target active parameters per token and cold draft traffic via pluggable `DraftProvider` modules emitting `SpecFrontier` (`LineageSuffix`, `ExternalTinyDraft`/`MTPHead` reducing 27B cold traffic from 30.0 GB to ~8.6 GB, `SelfSpecTopKTree`), per-node mixed depth `T=1 <-> T=3`, and live HTTP hot-path sparse MoE strata caching (`moe-strata-cache.ss`). Disproved micro-kernel rewrites (ALU-only `PTQ1_0` unpack, 2.0 bpw `.q2t` sidecars, Metal `T-MAC` activation-LUT) are rejected (ADR-0071 Step 2). */
    }
    requirement <'REQ-SINGLE-SOURCE-KERNEL-CODEGEN'> singleSourceBuildTimeKernelCodegen : 'KontinuumInvariant' {
        doc /* Migrated Metal/CUDA kernel headers MUST be generated at build time from the single authoritative Scheme AST (`kernel/tile-pipeline/` + `compiler/abi/c/`) with digest equality between generated AST and compiled header; the corresponding hand-written `csrc/backends/metal/shaders_*.h` shadow header MUST be physically deleted in the same change (`shadow_handwritten_count == 0`) (ADR-0071 Step 3). */
    }
    requirement <'REQ-DOMAIN-DECOUPLED-FFI'> domainDecoupledFfiImports : 'KontinuumInvariant' {
        doc /* Server modules MUST import narrow domain FFI modules directly rather than a monolithic umbrella `csrc/ffi` re-export, and C ABI headers MUST stay split strictly below the 800-line `csrc/` ceiling to bound incremental rebuild blast radius (ADR-0071 Step 0; implemented in parallel sibling session). */
    }
    requirement <'REQ-NO-UNWIRED-HOTPATH-SILOS'> noUnwiredHotPathSilos : 'KontinuumInvariant' {
        doc /* Architecture specs and status claims MUST NOT declare a runtime lever live on the HTTP serving path unless `hot_path_callers >= 1` in active request execution (`server/scheduler-core.ss` / `bin/kontinuum-serve.ss`), distinct from `server/metrics-routes.ss`-only telemetry or unit-test imports (ADR-0071). */
    }
    requirement <'REQ-OPEN-CADENCE-FEDERATED-EVOLUTION'> openCadenceAndFederatedEvolution : 'KontinuumInvariant' {
        doc /* Headroom overclocking, causal expert residency, and live self-evolution MUST derive physical floor dynamically from loaded tensors (zero hardcoded GiB floor), operate over an open composable N-stage orchestrator (`runtime/residency/cadence-orchestrator.ss`, zero hardcoded cadence count), partition headroom across arbitrary N named lanes (`lane-weights` sum <= 100, `C4LazyExpertOverclockSafety.lean` Thm 29), accept runtime-registered mutators and fail-closed guards (`self-evolution-loop.ss`, Thm 30), verify remote peer strategy gossip fail-closed against FNV-64 integrity, freshness, local host reserve, and Byzantine quarantine (`FederatedEvolutionShadowSafety.lean` Thms 1--3), maintain `RUNTIME_IMPORTS_SERVER=0`, and wire cleanly into `bin/kontinuum-serve.ss` with idempotent zero-leak teardown (Thm 4). */
    }
    requirement <'REQ-EMMU-KV-SINGLE-AUTHORITY'> singleAuthorityEmmuKvContract : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` is the sole authoritative KV storage, physical tiering, Sink-Tail paging (`delc-zero-trust-ensemble.ss`), AST Def-Use selective refresh (`delc-right-affine-algebra.ss`), Tier-2 Host-DRAM bank (`tier-dram-bank.ss`), Tier-3 disk persistence (`tier-disk-store.ss`), sparse MoE strata residency and lookahead pinning (`moe-strata-engine.ss`, `lazy-overclock.ss`, Yuanxu Feature `(emmu-kv +strata-residency)`), and DELC-GraphKV epistemic memory engine (`epistemic-arena.ss`, `delc-graph-session.ss`). Existing EMMU-KV contracts bind every architectural increment: `server/kv-tiering-plane/` MUST delegate 100% of KV planning, Sink-Tail paging, Def-Use refresh gating, sliced ownership invariants, and sparse MoE strata residency directly to `runtime/emmu-kv/`, forbidding parallel KV or strata engines outside `runtime/emmu-kv/`. */
    }
    requirement <'REQ-LINEAGE-POOL-SINGLE-AUTHORITY'> singleAuthorityLineagePoolContract : 'KontinuumInvariant' {
        doc /* `std/algorithms/lineage-pool*.ss` mounted via Yuanxu Feature `(algorithms +lineage-pool)` (`LineagePoolDrafter.`, `StdLineagePoolFeatureContract`) is the sole authoritative lineage-shared speculative trajectory drafter, Ascent lineage-graph quarantine/acyclicity store, and per-request trajectory session ledger (`lineage-pool-core.ss`, `lineage-pool-session.ss`, `lineage-pool.ss`). Existing lineage-pool contracts bind serving callers: `server/kv-tiering-plane/lineage-pool.ss` MUST delegate 100% of trajectory pooling, incremental history caching, monotonic streaming seam publication, speculative phase control, and opt-out state directly to `std/algorithms/lineage-pool`, achieving zero raw unguarded mutexes across `server/kv-tiering-plane/` and `std/algorithms/lineage-pool*.ss`. */
    }
    requirement <'REQ-DECODE-SPECULATIVE-SINGLE-AUTHORITY'> singleAuthorityDecodeSpeculativeContract : 'KontinuumInvariant' {
        doc /* `runtime/decode/` (`DecodeEngine`, `runtime/decode/speculative-draft-engine.ss`) mounted via Yuanxu Feature `(decode +speculative-draft)` (`SpeculativeDraftCoordinator.`, `DecodeSpeculativeDraftFeatureContract`) is the sole authoritative speculative draft coordinator, adaptive window/branch/compatibility/VSync policy engine, closed-set L2 ranker owner, lock-free lineage scratch pool, and inflight-borrow-fenced native resource lease slot (`spec-lease-slot`) with strict `RUNTIME_IMPORTS_SERVER=0`. Existing decode contracts bind serving callers: `server/speculative-plane/` MUST delegate coordinator registry, generation-fenced provider attach/detach, L2 closed-set ranking, adaptive policies, scratch slots, and borrow-drained teardown directly to `runtime/decode/`, achieving zero raw unguarded mutexes across `runtime/decode/` and `server/speculative-plane/`. */
    }
    requirement <'REQ-THREAD-SCHEDULER-SINGLE-AUTHORITY'> singleAuthorityThreadSchedulerContract : 'KontinuumInvariant' {
        doc /* `runtime/thread-scheduler/` (`ThreadScheduler`, `runtime/thread-scheduler/actor-worker-pool.ss`) mounted via Yuanxu Feature `(thread-scheduler +actor-worker-pool)` (`ActorWorkerPoolCoordinator.`, `ThreadSchedulerActorPoolFeatureContract`) is the sole authoritative persistent Gerbil actor worker pool, borrow-fenced default-pool lease slot, unwind-safe epoch barrier, and monotonic atomic per-lane scratch registry built on native `:std/sync` with strict `RUNTIME_IMPORTS_SERVER=0`. Existing thread-scheduler contracts bind serving compute-plane callers: `server/compute-plane/` MUST delegate actor worker-pool lifecycle, borrow-drained default-pool resizing/shutdown, and lane scratch allocation directly to `runtime/thread-scheduler/`, enforce completion-drained concurrent IO shutdown and post-close continuation resume gating, and achieve zero raw unguarded mutexes across `runtime/thread-scheduler/` and `server/compute-plane/`. */
    }
    requirement <'REQ-CONCURRENCY-SINGLE-AUTHORITY'> singleAuthorityConcurrencyContract : 'KontinuumInvariant' {
        doc /* `runtime/concurrency/` (`Concurrency`, `runtime/concurrency/actor-coordination.ss`) mounted via Yuanxu Feature `(concurrency +actor-coordination)` (`ActorConcurrencyCoordinator.`, `ConcurrencyActorCoordinationFeatureContract`) is the sole authoritative Gerbil actor coordination plane for lock-free micro-streaming, borrow-fenced work-stealing actor pools, conserved four-dimensional credit ledgers, two-phase linearizable race arbiters, CALM quorum collectors, lock-ordered wait-free topic/affinity directories, and parked continuation registries built directly on native `:std/sync` with strict `RUNTIME_IMPORTS_SERVER=0` and zero raw unguarded mutexes across `runtime/concurrency/`. */
    }
}

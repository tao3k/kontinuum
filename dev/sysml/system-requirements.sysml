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
}

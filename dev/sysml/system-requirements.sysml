// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumRequirements {
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-CONT-COW'> 'zeroCopyContinuationFork' : 'KontinuumInvariant' {
        doc /* Multi-shot continuation fork and structured Fiber nursery cancellation MUST share/reclaim ancestor KV/MLA/SSM blocks in O(1) with exact C11 atomic refcount conservation. */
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
        doc /* Per-token control flow, Fiber/Actor scheduling, safetensors mmap loading, and off-heap slab/ring submission MUST run directly in native Gambit-SMP -> audited C11/Accelerate/Metal/CUDA ABI with ZERO Rust/Tokio sidecar or Python/IPC middleware (ADR-0002 sealed). */
    }
    requirement <'REQ-BATCH-INVARIANCE'> 'deterministicEvidenceGate' : 'KontinuumInvariant' {
        doc /* Kernel optimizations and RLVR/GRPO rollout modes MUST guarantee 0-ULP batch-invariant deterministic reductions (RMSNorm and fixed-tile GEMM) gated by reproducible evidence. */
    }
}

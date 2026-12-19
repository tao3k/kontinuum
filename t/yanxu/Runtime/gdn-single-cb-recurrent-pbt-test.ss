;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Counterexample Tests for:
;;;   1. Recurrent-Safe Single-CB Split-MoE Indirect Admission, 3-Tensor Unbind,
;;;      and Post-Attn Recovery Bounds (`GdnSingleCbRecurrentExactness.lean`);
;;;   2. Module-Owned Feature POO Policies (`SlabConvergencePolicy.`,
;;;      `EmmuKvMemoryPolicy.`, `PrefillFoldingPolicy.`, `PrefixLifecyclePolicy.`);
;;;   3. Clean Namespace Separation (zero `std/algorithms/chat-*` pollution).

(import :std/test
        (only-in :clan/poo/object .@ .call object?)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/prefill-folding-policy
        :tao3k/kontinuum/runtime/residency/features/prompt-prefix-cache/prefix-lifecycle
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-hot-reload
                 expert-slab-b1-safe-floor-q16)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists?))

(export gdn-single-cb-recurrent-pbt-test)

(def gdn-single-cb-recurrent-pbt-test
  (test-suite "Recurrent-Safe Single-CB Split-MoE & Module-Owned Feature POO PBT"
    (test-case "Recurrent-safe Single-CB admission & [RED-NEG-RSPLIT-1..6]"
      ;; Positive: Qwen4-35B-A3B (`123/256 = 48% >= 32%`) with gated recurrent PSOs ready
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 1 123 256 39322 0 32 75) => #t)
      ;; Positive: Gemma-4-26B-A4B (`47/128 = 36.7% >= 32%`) non-recurrent
      (check (live-recurrent-split-single-cb-admissible? #f #f #t #f 1 47 128 39322 0 32 75) => #t)
      ;; [RED-NEG-RSPLIT-3]: B > 1 batch/prefill MUST fail closed
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 2 123 256 39322 0 32 75) => #f)
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 8 256 256 39322 0 32 75) => #f)
      ;; [RED-NEG-RSPLIT-5]: Low residency 25% (< 32%) MUST fail closed
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 1 64 256 39322 0 32 75) => #f)
      ;; [RED-NEG-RSPLIT-6]: Recurrent graph without gated PSOs MUST fail closed
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #f 1 123 256 39322 0 32 75) => #f)
      ;; Strict ZeroUlpExact requires >= 75% residency even on recurrent split Single-CB
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 1 123 256 65536 0 32 75) => #f)
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 1 192 256 65536 0 32 75) => #t)
      ;; Closed table or active cooldown rejected
      (check (live-recurrent-split-single-cb-admissible? #t #t #t #t 1 123 256 39322 0 32 75) => #f)
      (check (live-recurrent-split-single-cb-admissible? #f #t #t #t 1 123 256 39322 1 32 75) => #f))

    (test-case "3-tensor unbind-before-free (S4) & post-A_m recovery bounds (S2/S3)"
      ;; [RED-NEG-RSPLIT-4]: Partial zeroing before unbind rejected
      (check (live-recurrent-split-unbind-order-safe? #t #t #t #t) => #t)
      (check (live-recurrent-split-unbind-order-safe? #t #f #t #t) => #f)
      (check (live-recurrent-split-unbind-order-safe? #f #t #t #t) => #f)
      (check (live-recurrent-split-unbind-order-safe? #t #t #f #t) => #f)
      (check (live-recurrent-split-unbind-order-safe? #f #f #f #f) => #t)
      ;; Recovery bounds: moeEntryOp MUST be strictly > prevEndOp (never re-runs A_m!)
      (check (live-recurrent-split-recovery-bounds 1 10 14 20 800) => #t)
      (check (live-recurrent-split-recovery-bounds 10 10 14 20 800) => #f)
      (check (live-recurrent-split-recovery-bounds 1 15 14 20 800) => #f)
      (check (live-recurrent-split-recovery-bounds 1 10 14 14 800) => #f))

    (test-case "Safe floor alignment: 25% clamped to Argmax, 36.7%/48% admitted at BoundedKl"
      (check (expert-slab-b1-safe-floor-q16 'bounded-kl 39322 64 256) => 52429)
      (check (expert-slab-b1-safe-floor-q16 'bounded-kl 39322 47 128) => 39322)
      (check (expert-slab-b1-safe-floor-q16 'bounded-kl 39322 123 256) => 39322)
      (check (expert-slab-b1-safe-floor-q16 'zero-ulp-exact 65536 123 256) => 65536))

    (test-case "Module-owned POO feature policies & zero std/algorithms/chat-* pollution"
      (check (object? SlabConvergencePolicy.) => #t)
      (check (object? EmmuKvMemoryPolicy.) => #t)
      (check (object? PrefillFoldingPolicy.) => #t)
      (check (object? PrefixLifecyclePolicy.) => #t)
      (check (.@ SlabConvergencePolicy. feature-name) => 'elastic-wavefront-moe/slab-convergence)
      (check (.@ EmmuKvMemoryPolicy. feature-name) => 'idwr-context-folding/ics-kv-memory-policy)
      (check (.@ PrefillFoldingPolicy. feature-name) => 'idwr-context-folding/prefill-folding-policy)
      (check (.@ PrefixLifecyclePolicy. feature-name) => 'prompt-prefix-cache/prefix-lifecycle)
      ;; POO method dispatch works cleanly
      (check (.call PrefillFoldingPolicy. .resolve-max-seq 16384) => 8192)
      (check (.call SlabConvergencePolicy. .recurrent-split-single-cb-admissible? #f #t #t #t 1 123 256 39322 0) => #t)
      ;; Zero std/algorithms/chat-* files exist
      (check (host-storage-file-exists? "std/algorithms/chat-wave-convergence-policy.ss") => #f)
      (check (host-storage-file-exists? "std/algorithms/chat-ics-kv-memory-policy.ss") => #f)
      (check (host-storage-file-exists? "std/algorithms/chat-context-prefill-policy.ss") => #f)
      (check (host-storage-file-exists? "std/algorithms/chat-turn-lifecycle-policy.ss") => #f))))

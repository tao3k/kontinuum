;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test for Independent Top-Level `Runtime.BeyondTransformer` Module
;;; (`BeyondTransformerRuntimeComponentLaw.lean`, Laws `BT-1..BT-4`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/beyond-transformer/types
        :tao3k/kontinuum/runtime/beyond-transformer/objects
        :tao3k/kontinuum/runtime/beyond-transformer/interface)

(export beyond-transformer-component-pbt-test)

(def beyond-transformer-component-pbt-test
  (test-suite "Runtime.BeyondTransformer First-Class Top-Level Module Laws (BT-1..BT-4)"
    (test-case "Yuanxu top-level Runtime module & POO prototype sealed, composes RateDistortionContractMixin"
      (check (beyond-transformer-component-sealed?) => #t)
      (check (.@ BeyondTransformer identity) => 'beyond-transformer)
      (check (.@ BeyondTransformerComponent. feature-name) => 'runtime-beyond-transformer)
      (check (.call BeyondTransformerComponent. entropy-stratum 39322 #t 400) => 'ultra-calm)
      (check (.call BeyondTransformerComponent. entropy-stratum 39322 #t 1200) => 'calm))

    (test-case "BT-1: Exact-lossless and JSON-constrained turns fail-closed (never fold)"
      (reset-beyond-transformer-metrics!)
      (check (bt-think-fold-admissible? #t #f #t #t #f 500 48 160 10 3 8 200 900 3000 1500 10 100) => #f)
      (check (bt-think-fold-admissible? #f #t #t #t #f 500 48 160 10 3 8 200 900 3000 1500 10 100) => #f)
      (check (bt-think-fold-admissible? #f #f #f #t #f 500 48 160 10 3 8 200 900 3000 1500 10 100) => #f)
      (check (bt-think-fold-admissible? #f #f #t #f #f 500 48 160 10 3 8 200 900 3000 1500 10 100) => #f)
      (check (bt-think-fold-admissible? #f #f #t #t #t 500 48 160 10 3 8 200 900 3000 1500 10 100) => #f)
      (let* ((s-json (create-beyond-transformer-session #t #t))
             (v1     (beyond-transformer-observe-wave! s-json 80 #t #t #t 200 3000 10 128)))
        (check (beyond-transformer-verdict-action v1) => 'bypass)
        (check (beyond-transformer-verdict-should-close? v1) => #f))
      (let* ((pol-ex (create-beyond-transformer-policy mode: 'exact-lossless))
             (s-ex   (create-beyond-transformer-session #t #f policy: pol-ex))
             (v2     (beyond-transformer-observe-wave! s-ex 200 #t #t #t 200 3000 10 128)))
        (check (beyond-transformer-verdict-action v2) => 'bypass)
        (check (beyond-transformer-verdict-should-close? v2) => #f)))

    (test-case "BT-2 & BT-3: Active reasoning preserved (< min-think); spin-loop & conformal convergence emit <= 2KB Lemma Capsule exact-once"
      (reset-beyond-transformer-metrics!)
      (let* ((s1 (create-beyond-transformer-session #t #f))
             (v0 (beyond-transformer-observe-wave! s1 16 #t #t #t 200 3000 10 64))
             (v1 (beyond-transformer-observe-wave! s1 16 #t #t #t 200 3000 10 80)))
        (check (beyond-transformer-verdict-should-close? v0) => #f)
        (check (beyond-transformer-verdict-should-close? v1) => #f)
        (let ((v2 (beyond-transformer-observe-wave! s1 16 #t #t #t 200 3000 10 96)))
          (check (beyond-transformer-verdict-action v2) => 'fold-close-think)
          (check (beyond-transformer-verdict-reason v2) => 'spin-loop)
          (check (beyond-transformer-verdict-should-close? v2) => #t)
          (let ((cap (beyond-transformer-verdict-lemma-opt v2)))
            (check (beyond-transformer-lemma-capsule? cap) => #t)
            (check (bt-lemma-capsule-bytes-bounded? (beyond-transformer-lemma-capsule-capsule-bytes cap)) => #t)))
        (let ((v3 (beyond-transformer-observe-wave! s1 16 #t #t #t 200 3000 10 112)))
          (check (beyond-transformer-verdict-should-close? v3) => #f)))
      (let* ((s2 (create-beyond-transformer-session #t #f)))
        ;; Healthy confident reasoning (`info-exhausted? = #f`) does not fold at 68..160 tokens.
        (check (beyond-transformer-verdict-should-close?
                 (beyond-transformer-observe-wave! s2 80 #t #t #f 200 4000 0 100
                                                   boundary-safe?: #t info-exhausted?: #f)) => #f)
        (check (beyond-transformer-verdict-should-close?
                 (beyond-transformer-observe-wave! s2 80 #t #t #f 200 4000 0 180
                                                   boundary-safe?: #t info-exhausted?: #f)) => #f)
        ;; Conformal convergence requires mature horizon (>= 256), info-exhausted?, >= 6 calm waves, and low risk.
        (check (beyond-transformer-verdict-should-close?
                 (beyond-transformer-observe-wave! s2 32 #t #t #f 40 2200 30 212
                                                   boundary-safe?: #t info-exhausted?: #t)) => #f)
        (check (beyond-transformer-verdict-should-close?
                 (beyond-transformer-observe-wave! s2 32 #t #t #f 40 2200 30 244
                                                   boundary-safe?: #t info-exhausted?: #t)) => #f)
        (check (beyond-transformer-verdict-should-close?
                 (beyond-transformer-observe-wave! s2 32 #t #t #f 40 2200 150 276
                                                   boundary-safe?: #t info-exhausted?: #t)) => #f)
        (let ((vc (beyond-transformer-observe-wave! s2 32 #t #t #f 40 2200 40 308
                                                    boundary-safe?: #t info-exhausted?: #t)))
          (check (beyond-transformer-verdict-should-close? vc) => #t)
          (check (beyond-transformer-verdict-reason vc) => 'conformal-converged))))

    (test-case "BT-6: Code-fence parity, mid-statement protection, and soft/hard budget separation"
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #t #f 68  48 512 0 3 8 200 900 4000 1500 0 100) => #f)
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #t #f 160 48 512 0 3 8 200 900 4000 1500 0 100) => #f)
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #f #t 512 48 512 0 3 8 40  900 4000 1500 0 100) => #f)
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #t #f 512 48 512 0 3 0 1800 900 500 1500 0 100) => #t)
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #f #f 640 48 512 0 3 0 1800 900 500 1500 0 100) => #t)
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #f #f 64  48 512 3 3 0 1800 900 500 1500 0 100) => #f)
      (check (bt-boundary-safe-think-fold-admissible? #f #f #t #t #f #f #f 64  48 512 5 3 0 1800 900 500 1500 0 100) => #t)
      (let ((s3 (create-beyond-transformer-session #t #f)))
        ;; Split backticks opening a code fence block soft budget even on newline inside the fence.
        (check (beyond-transformer-observe-piece! s3 "``") => #f)
        (check (beyond-transformer-observe-piece! s3 "`python\ndef inc(self):\n") => #f)
        (check (beyond-transformer-session-boundary-safe? s3) => #f)
        (check (beyond-transformer-verdict-should-close?
                 (beyond-transformer-observe-wave! s3 512 #t #t #f 40 4000 0 512
                                                   info-exhausted?: #t)) => #f)
        ;; Closing the fence and terminating the clause unlocks clean budget fold.
        (check (beyond-transformer-observe-piece! s3 "```\n") => #t)
        (check (beyond-transformer-session-boundary-safe? s3) => #t)
        (let ((vb (beyond-transformer-observe-wave! s3 4 #t #t #f 40 4000 0 516
                                                    info-exhausted?: #f)))
          (check (beyond-transformer-verdict-should-close? vb) => #t)
          (check (beyond-transformer-verdict-reason vb) => 'budget-bound))))

    (test-case "BT-4: Margin-Certified Depth Exit (REQ-MCDE-1..4) & Interface Dispatch"
      (reset-beyond-transformer-metrics!)
      (let* ((comp default-beyond-transformer-component)
             (sess (BeyondTransformerComponentIface-create-session comp #t #f)))
        (check (bt-depth-exit-admissible? #f 32 40 4200 3000) => #t)
        (check (bt-depth-exit-admissible? #t 32 40 4200 3000) => #f)
        (check (bt-depth-exit-admissible? #f 40 40 4200 3000) => #f)
        (check (BeyondTransformerComponentIface-certify-depth-exit! comp sess 32 40 4200 3000) => #t)
        (check (BeyondTransformerComponentIface-certify-depth-exit! comp sess 32 40 2000 3000) => #f)
        (let ((m (BeyondTransformerComponentIface-metrics comp)))
          (check (cdr (assq 'depth-exits-cert m)) => 1))))

    (test-case "BT-5: Live Margin-Certified Upper-Layer Routed-MoE Compaction (MCDE-MoE)"
      (check (bt-mcde-moe-admissible? #f #f #t 120 8500) => #t)
      (check (bt-mcde-moe-admissible? #t #f #t 120 8500) => #f)
      (check (bt-mcde-moe-admissible? #f #t #t 120 8500) => #f)
      (check (bt-mcde-moe-admissible? #f #f #t 500 8500) => #f)
      (check (bt-mcde-moe-admissible? #f #f #t 120 4200) => #f)
      (let ((s-ok (create-beyond-transformer-session #t #f))
            (s-js (create-beyond-transformer-session #f #t)))
        (check (beyond-transformer-evaluate-mcde-moe! s-ok 120 8500) => #t)
        (check (beyond-transformer-evaluate-mcde-moe! s-ok 500 8500) => #f)
        (check (beyond-transformer-evaluate-mcde-moe! s-js 120 8500) => #f)))

    (test-case "BT-7..BT-9: On-chip latent period-2 bifurcation, tri-epoch DFlash handoff, and PCIe-vs-UMA minimax offload"
      (check (.@ BeyondTransformerComponent. max-latent-loop-steps) => 6)
      (check (.@ BeyondTransformerComponent. engram-gpu-vram-bytes) => 0)
      ;; Frozen backbone outside RMS sphere -> immediate discrete token fallback
      (check (bt-latent-loop-step-verdict #f 2850 1150 1 6 12 -12 12 -12 2 2400 900)
             => 'fallback-discrete-token)
      ;; Period-2 oscillation `[12, -12, 12, -12]` at step 2 -> immediate M-Cone bifurcation!
      (check (bt-latent-loop-step-verdict #f 1040 1150 2 6 12 -12 12 -12 2 2400 900)
             => 'bifurcate-mcone)
      ;; Calm entropy collapse -> exit directly to DFlash block crystallization
      (check (bt-latent-loop-step-verdict #t 1400 1150 1 6 18 5 -9 3 2 600 900)
             => 'exit-to-dflash)
      ;; Atomic tri-epoch conservation across DFlash 16-token block acceptance
      (check (bt-dflash-tri-epoch-handoff '(128 128 128) 16) => '(144 144 144))
      ;; Hardware-blind S2 minimax offload: beneficial over PCIe DMA (1330 us), suppressed on UMA (0 DMA, 190 us bus tax)
      (check (bt-minimax-cold-expert-offload? 1 420 1330 35 220 0) => #t)
      (check (bt-minimax-cold-expert-offload? 1 420 0 35 220 190) => #f))))

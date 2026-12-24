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
        (check (beyond-transformer-verdict-should-close? (beyond-transformer-observe-wave! s2 16 #t #t #f 500 2200 30 100)) => #f)
        (check (beyond-transformer-verdict-should-close? (beyond-transformer-observe-wave! s2 16 #t #t #f 500 2200 30 116)) => #f)
        (check (beyond-transformer-verdict-should-close? (beyond-transformer-observe-wave! s2 16 #t #t #f 500 2200 30 132)) => #f)
        (check (beyond-transformer-verdict-should-close? (beyond-transformer-observe-wave! s2 16 #t #t #f 500 2200 150 148)) => #f)
        (let ((vc (beyond-transformer-observe-wave! s2 16 #t #t #f 500 2200 40 164)))
          (check (beyond-transformer-verdict-should-close? vc) => #t)
          (check (beyond-transformer-verdict-reason vc) => 'conformal-converged))))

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
        (check (beyond-transformer-evaluate-mcde-moe! s-js 120 8500) => #f)))))

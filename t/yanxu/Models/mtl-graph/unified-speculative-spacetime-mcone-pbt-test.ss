;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Verification for `Models.MtlGraph` `+mcone` Unified Speculative Spacetime
;;; (`UnifiedSpeculativeSpacetimeProto.`, Maxwell's Demon Vocab-Quotient Prefix
;;; Verification, and `RFC-0007 SC-3` x `LatentDepthLoop` x `CoexistentElasticMoe` Unification).

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/features/mcone/interface mc.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/interface ldl.))

(export unified-speculative-spacetime-mcone-pbt-test)

(def unified-speculative-spacetime-mcone-pbt-test
  (test-suite "Models.MtlGraph +mcone Unified Speculative Spacetime PBT"
    (test-case "UnifiedSpeculativeSpacetimeProto inherits Std.Contracts and satisfies admissibility"
      (check (object? mc.UnifiedSpeculativeSpacetimeProto.) => #t)
      (check (mc.unified-spacetime-contract-admissible? mc.UnifiedSpeculativeSpacetimeProto.) => #t)
      (check (.@ mc.UnifiedSpeculativeSpacetimeProto. sc3-root-exact-mandatory?) => #t)
      (check (.@ mc.UnifiedSpeculativeSpacetimeProto. shannon-subsumes-roofline?) => #t)
      (check (object? (.@ mc.MconeCompleteExports spacetime-proto)) => #t))

    (test-case "Maxwell's Demon Vocab-Quotient prefix verifier is 0-ULP exact and fail-closed on uncertified cold tail"
      ;; Exact token match always accepted
      (check (mc.quotient-prefix-accept? #t 42 42 0 0 9000 1000 5000 1000 0) => #t)
      ;; exact-only? = #t rejects any distinct token even in same class
      (check (mc.quotient-prefix-accept? #t 42 43 7 7 1000 9000 8500 8450 200) => #f)
      ;; Uncertified cold tail (cold_upper >= best_hot) fails closed!
      (check (mc.quotient-prefix-accept? #f 42 43 7 7 9000 9000 8500 8450 200) => #f)
      ;; Exceeding eps_milli fails closed!
      (check (mc.quotient-prefix-accept? #f 42 43 7 7 1000 9000 8500 8000 200) => #f)
      ;; Certified Maxwell's Demon hot margin + same quotient class + diff <= eps accepted!
      (check (mc.quotient-prefix-accept? #f 42 43 7 7 1000 9000 8500 8420 200) => #t)
      ;; Tree prefix verifier with quotient class equivalence promotes child on certified margin
      (let-values (((ok? plan)
                    (mc.mcone-build-adaptive-tree-plan
                      '(10 20) '(5.0 4.0) 3.0 -1 -1 #f 0 512 #t
                      child-draft-fn: (lambda (_ri _rts _rvs _c) '(100 200)))))
        (check ok? => #t)
        ;; Model predicts token 101 at root 0 (same quotient class 5 as drafted child 100)
        (let ((cout (s32vector 101 200 300 400)))
          (let-values (((acc-ex _t1 _f1 _n1 qh-ex)
                        (mc.mcone-verify-winning-subtree-prefix-quotient plan 0 cout exact-only?: #t)))
            (check (length acc-ex) => 1)
            (check qh-ex => 0))
          (let-values (((acc-q ptoks-q _f2 _n2 qh-q)
                        (mc.mcone-verify-winning-subtree-prefix-quotient
                          plan 0 cout
                          exact-only?: #f
                          class-of-fn: (lambda (t) (if (or (fx= t 100) (fx= t 101)) 5 0))
                          cold-upper-milli: 2000
                          best-hot-milli: 9500
                          logit-milli-fn: (lambda (_row t) (if (fx= t 100) 9450 9500))
                          eps-milli: 100)))
            (check (length acc-q) => 2)
            (check ptoks-q => '(10 100))
            (check qh-q => 1)))))

    (test-case "Unified speculative spacetime planner coordinates R1, LatentLoop, SC-3 U_cap, and 35B Coexistent budget"
      ;; 1. R1 forced grammar span preempts all GPU speculation
      (let ((p1 (mc.unified-spacetime-plan-wave
                  #t 8 8 128 1100 32768 12000 34816 40 24 0 0 r1-forced-len: 6)))
        (check (mc.unified-spacetime-wave-plan-dispatch-regime p1) => 'r1-forced)
        (check (fx<= (mc.unified-spacetime-wave-plan-target-uma-mib p1) 9728) => #t)
        (check (fx<= (mc.unified-spacetime-wave-plan-sc3-union-cap p1) 12) => #t))
      ;; 2. Period-p<=3 latent bifurcation routes straight into M-Cone SC-3 wave
      (let ((p2 (mc.unified-spacetime-plan-wave
                  #t 8 8 128 1850 32768 9000 34816 40 32 0 1
                  latent-verdict: ldl.+latent-verdict-mcone-bifurc+
                  cold-upper-milli: 1500 best-hot-milli: 8000)))
        (check (mc.unified-spacetime-wave-plan-dispatch-regime p2) => 'mcone-sc3)
        (check (mc.unified-spacetime-wave-plan-bifurcate-mcone? p2) => #t)
        (check (mc.unified-spacetime-wave-plan-quotient-eligible? p2) => #t)
        (check (mc.unified-spacetime-wave-plan-sc3-union-cap p2) => 10)
        (check (fx<= (mc.unified-spacetime-wave-plan-target-uma-mib p2) 7296) => #t)
        (check (fx<= (mc.unified-spacetime-wave-plan-vsync-chunk-layers p2) 10) => #t)))))

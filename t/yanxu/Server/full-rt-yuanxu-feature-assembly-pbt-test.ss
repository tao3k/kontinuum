;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT verifying NixOS-style Yuanxu Feature Assembly (`def-feature-assembly`)
;;; over canonical Yuanxu `Feature` refinements (`FullRtWorkerFeatures.`),
;;; `enable?` toggling, fail-closed rejection, and `think-oopp` live-stream guard.

(import :std/test
        (only-in :clan/poo/object .o .@ .has? .slot? object?)
        :tao3k/kontinuum/std/protocols/syntax
        (rename-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/interface
                   (Feature IdwrContextFoldingFeature))
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/interface
                   (Feature ThinkOoppFeature))
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc
                 FullRtWorkerFeatures. make-full-rt-direct-host)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/worker-acceleration-telemetry
                 worker-collect-acceleration-json worker-decode-acceleration-json))

(export full-rt-yuanxu-feature-assembly-pbt-test)

(def-feature-assembly %SampleToggledHost.
  base: (.o (role := 'sample-http-host))
  enable:
    ((idwr-context-folding IdwrContextFoldingFeature #t)
     (think-oopp           ThinkOoppFeature          #f)))

(def full-rt-yuanxu-feature-assembly-pbt-test
  (test-suite "NixOS-Style Yuanxu Feature Assembly & Think-OOPP Stream Guard PBT"
    (test-case "FA-1: FullRtWorkerFeatures. declaratively enables all 6 canonical Yuanxu features"
      (check (object? FullRtWorkerFeatures.) => #t)
      (check (.@ FullRtWorkerFeatures. role) => 'idwr-full-rt-worker)
      (for-each
        (lambda (slot)
          (check (feature-assembly-enabled? FullRtWorkerFeatures. slot) => #t)
          (check (.slot? FullRtWorkerFeatures. slot) => #t))
        '(idwr-context-folding idwr-tape-prewarm idwr-natural-fork
          idwr-nodecode-collapse idwr-span-stream bpat-wave-solver silence-warm
          think-oopp jacobi-lookahead
          dynamical-stability cjk-stability causal-anti-collapse))
      (check (object? (.@ FullRtWorkerFeatures. module-graph)) => #t)
      (let ((host (make-full-rt-direct-host '())))
        (check (eq? (.@ host features) FullRtWorkerFeatures.) => #t)
        (check (equal? (.@ host enabled-features)
                       '(idwr-context-folding idwr-tape-prewarm idwr-natural-fork
                         idwr-nodecode-collapse idwr-span-stream bpat-wave-solver silence-warm
                         think-oopp jacobi-lookahead
                         dynamical-stability cjk-stability causal-anti-collapse))
               => #t)))

    (test-case "FA-2: NixOS-style enable?: #f cleanly omits disabled Yuanxu feature"
      (check (feature-assembly-enabled? %SampleToggledHost. 'idwr-context-folding) => #t)
      (check (feature-assembly-enabled? %SampleToggledHost. 'think-oopp) => #f)
      (check (.has? %SampleToggledHost. think-oopp) => #f)
      (check (equal? (feature-assembly-enabled-list %SampleToggledHost.)
                     '(idwr-context-folding))
             => #t))

    (test-case "RED-NEG-FA-1: Fail-closed rejection on malformed Yuanxu Feature or missing slot"
      (let ((bad-feat (.o (requires := '()))))
        (check-exception (apply-yuanxu-feature 'neg-host 'bad bad-feat #t (.o)) error?))
      (let ((wrong-slot-feat (.o (refine := (lambda (inh) (.o (:: self inh) (other := 1)))))))
        (check-exception (apply-yuanxu-feature 'neg-host 'expected wrong-slot-feat #t (.o)) error?)))

    (test-case "FA-3: think-oopp feature stream guard model-blind delimiter & budget transitions"
      (let* ((to-feat (.@ FullRtWorkerFeatures. think-oopp))
             (mk-g    (.@ to-feat create-stream-guard))
             (obs!    (.@ to-feat observe-token!))
             (in-th?  (.@ to-feat in-think-phase?))
             (fc-rdy? (.@ to-feat force-close-ready?))
             ;; Synthetic chat template: think ends with [10, 11], no-think ends with [10, 11, 99, 100]
             (probe   (lambda (th?) (if th? '(1 2 10 11) '(1 2 10 11 99 100))))
             (dec-fn  (lambda (toks) (if (equal? toks '(99)) "</think>" "\n")))
             (g1      (mk-g #f #t 1 probe dec-fn max-think-budget-opt: 16)))
        (check (in-th? g1) => #t)
        (check (fc-rdy? g1) => #f)
        ;; Natural `</think>` token `99` transitions cleanly out of think phase
        (check (obs! g1 42) => #f)
        (check (in-th? g1) => #t)
        (check (obs! g1 99) => #t)
        (check (in-th? g1) => #f)
        (check (fc-rdy? g1) => #f)
        ;; Budget exhaustion triggers force-close-ready? cleanly
        (let ((g2 (mk-g #f #t 1 probe dec-fn max-think-budget-opt: 4)))
          (obs! g2 50) (obs! g2 51) (obs! g2 52)
          (check (fc-rdy? g2) => #f)
          (obs! g2 53)
          (check (fc-rdy? g2) => #t))))

    (test-case "FA-4: jacobi-lookahead pb-begin-turn! export and worker telemetry yuanxu_features"
      (let ((jl (.@ FullRtWorkerFeatures. jacobi-lookahead)))
        (check (procedure? (.@ jl pb-begin-turn!)) => #t)
        (check (procedure? (.@ jl pb-step!)) => #t)
        (check (procedure? (.@ jl create-epistemic-session)) => #t))
      (let* ((u8 (worker-collect-acceleration-json #f #f #f 0 0 -1 0 #f 0 0 #f #f #f #f #f #f
                   (feature-assembly-enabled-list FullRtWorkerFeatures.)))
             (ht (worker-decode-acceleration-json u8)))
        (check (hash-table? ht) => #t)
        (check (equal? (hash-get ht "yuanxu_features")
                       '("idwr-context-folding" "idwr-tape-prewarm" "idwr-natural-fork"
                         "idwr-nodecode-collapse" "idwr-span-stream" "bpat-wave-solver" "silence-warm"
                         "think-oopp" "jacobi-lookahead"
                         "dynamical-stability" "cjk-stability" "causal-anti-collapse"))
               => #t)))

    (test-case "FA-5: Cross-feature cohesion exports & wave_session telemetry"
      (check (procedure? (.@ (.@ FullRtWorkerFeatures. think-oopp) close-toks)) => #t)
      (check (procedure? (.@ (.@ FullRtWorkerFeatures. idwr-context-folding) focal-texts)) => #t)
      (check (procedure? (.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) make-sub-ms-slot)) => #t)
      (check (procedure? (.@ (.@ FullRtWorkerFeatures. jacobi-lookahead) pb-stats)) => #t)
      (let* ((u8 (worker-collect-acceleration-json #f #f #f 0 0 -1 0 #f 0 0 #f #f #f #f #f #f
                   (feature-assembly-enabled-list FullRtWorkerFeatures.)
                   '((total-waves . 4) (total-tokens . 18) (tok-per-wave . 4.5)
                     (tree-branch-waves . 2) (tree-branch-wins . 2) (trace-jit-waves . 1)
                     (epistemic-ctx . ((pruner-seeds-applied . 3))))))
             (ht (worker-decode-acceleration-json u8))
             (ws (and (hash-table? ht) (hash-get ht "wave_session"))))
        (check (hash-table? ws) => #t)
        (check (hash-get ws "total_waves") => 4)
        (check (hash-get ws "total_tokens") => 18)
        (check (hash-get ws "tree_branch_wins") => 2)
        (check (hash-get ws "ctx_pruner_seeds") => 3)))))

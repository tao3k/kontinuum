;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Persistent Multi-Stage Wave Graphs (`layer-wave-graph.ss`),
;;; `STilePersistentLayerSuperwaveSpec.` (`s-tile-lang-superwave-specs.ss`),
;;; and Proof-Carrying Evolution POO Extension (`superwave-mixin.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-superwave-specs
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/objects
        "../../../../reasoning/evolution/features/optimizer/superwave-mixin.ss")

(export persistent-layer-and-evolution-pbt-test)

(def persistent-layer-and-evolution-pbt-test
  (test-suite "s-tile-lang-persistent-layer-and-evolution-pbt"

    (test-case "Persistent 3-stage decoder layers certify across Hybrid GDN+MoE, DeepSeek MLA+MoE, and Dense GQA+SwiGLU"
      (for-each
        (lambda (arch)
          (let* ((cert (.call STileLang. .compile-persistent-layer
                              (.o layer-arch: arch
                                  npu-profile: 'ascend-910c
                                  quant-dtype: 'q4_0
                                  m-dim: 128 n-dim: 128 k-dim: 256)))
                 (h    (persistent-layer-certificate->hash cert)))
            (check (.@ cert admitted?) => #t)
            (check (.@ cert reason) => 'certified-persistent-layer)
            (check (.@ cert all-stages-certified?) => #t)
            (check (.@ cert cross-stage-arena-valid?) => #t)
            (check (.@ cert stage-count) => 3)
            (check (.@ cert persistent-launches) => 1)
            (check (.@ cert eliminated-launches) => 2)
            (check (< (.@ cert persistent-hbm-bytes) (.@ cert unfused-hbm-bytes)) => #t)
            (check (> (.@ cert hbm-reduction-x) 1.0) => #t)
            (check (> (.@ cert layer-speedup-x) 1.0) => #t)
            (check (> (.@ cert layer-sram-saved-bytes) 0) => #t)
            (check (> (.@ cert layer-sram-compression-x) 1.5) => #t)
            (check (hash-ref h "admitted") => #t)))
        '(hybrid-gdn-moe deepseek-mla-moe dense-gqa-swiglu)))

    (test-case "Persistent layer super-wave adapts cleanly to non-16 decode M=1, prefill S=1000, and tiny XDNA2 UB"
      (let* ((dec   (.call STileLang. .compile-persistent-layer
                           (.o layer-arch: 'deepseek-mla-moe npu-profile: 'ascend-910c
                               quant-dtype: 'q4_0 m-dim: 1 n-dim: 128 k-dim: 256)))
             (pre   (.call STileLang. .compile-persistent-layer
                           (.o layer-arch: 'hybrid-gdn-moe npu-profile: 'ascend-910b
                               quant-dtype: 'q4_0 m-dim: 1000 n-dim: 128 k-dim: 256)))
             (xdna2 (.call STileLang. .compile-persistent-layer
                           (.o layer-arch: 'dense-gqa-swiglu npu-profile: 'xdna2
                               quant-dtype: 'q4_0 m-dim: 37 n-dim: 128 k-dim: 256))))
        (check (.@ dec admitted?) => #t)
        (check (.@ pre admitted?) => #t)
        (check (.@ xdna2 admitted?) => #t)
        (check (> (.@ xdna2 layer-sram-compression-x) 1.5) => #t)))

    (test-case "Evolution.Optimizing POO subclass optimizes STilePersistentLayerSuperwaveSpec monotonically"
      (check (s-tile-lang-superwave-specs-sealed?) => #t)
      (check (superwave-optimizer-sealed?) => #t)
      (let-values (((sess summary)
                    (run-superwave-counterfactual-evolution!
                      STilePersistentLayerSuperwaveSpec.
                      proposer: SuperwaveFactorGuidedOptimizer.
                      max-iters: 5
                      parallel?: #f)))
        (let* ((base-us  (cdr (assq 'baseline-us summary)))
               (champ-us (cdr (assq 'champion-us summary)))
               (speedup  (cdr (assq 'speedup summary)))
               (proms    (cdr (assq 'promotions summary)))
               (untried  (list-untried-single-factor-moves sess 10))
               (prompt   (optimizer-build-prompt SuperwaveOpenAiAgentOptimizer. sess)))
          (check (> base-us 0.0) => #t)
          (check (<= champ-us base-us) => #t)
          (check (> speedup 1.0) => #t)
          (check (>= proms 1) => #t)
          (check (list? untried) => #t)
          (check (pair? untried) => #t)
          (check (string-contains prompt "Proof-Carrying Super-Wave Constraints") ? number?)
          (check (string-contains prompt "Untried Non-Taboo Single-Factor Moves") ? number?))))

    (test-case "Parallel Chase-Lev WSDeque wave runner executes SuperwaveFactorGuidedOptimizer cleanly"
      (let-values (((_sess summary)
                    (run-superwave-counterfactual-evolution!
                      STilePersistentLayerSuperwaveSpec.
                      proposer: SuperwaveFactorGuidedOptimizer.
                      max-iters: 4
                      parallel?: #t
                      max-workers: 2)))
        (check (<= (cdr (assq 'champion-us summary))
                   (cdr (assq 'baseline-us summary))) => #t)
        (check (>= (cdr (assq 'promotions summary)) 1) => #t)))))

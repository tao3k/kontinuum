;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Loader ownership and multi-window t/yanxu/<Mount>/<owner>/ layout gate.
(import :std/test
        :clan/poo/object
        (only-in :std/source this-source-file)
        (only-in "../../harness/run-kontinuum-tests.ss" admit-kontinuum-test-layout!)
        (only-in "../../../init.ss" tao3k/kontinuum.init.exports))
(export kontinuum-loader-ownership-test)

(def tests-root
  (path-normalize (path-expand "../.." (path-directory (this-source-file)))))

(def kontinuum-loader-ownership-test
  (test-suite "Kontinuum Yuanxu Loader test ownership and t/yanxu/ layout admission"

    (test-case "admit-module-test-layout! enforces every local Loader owner across all mounts and rejects flat t/ suites"
      (def published (admit-kontinuum-test-layout!))
      (check (pair? published) => #t)
      ;; All 43 local Yuanxu owners across Profiles, Runtime, Compiler, Kernel, Models, Scenarios, Proofs.Quint
      (check (>= (length published) 43) => #t)
      ;; Zero stray *-test.ss files directly under t/
      (check (filter (lambda (name) (string-suffix? "-test.ss" name))
                     (directory-files tests-root))
             => '()))

    (test-case "single root gerbil.pkg hygiene (zero nested sub-directory gerbil.pkg)"
      (def repo-root (path-normalize (path-expand ".." tests-root)))
      (def (find-pkg-files dir)
        (let lp ((entries (directory-files dir)) (acc '()))
          (if (null? entries)
            acc
            (let* ((name (car entries))
                   (full (path-expand name dir)))
              (cond
               ((or (string=? name ".git") (string=? name ".gerbil")
                    (string=? name ".cache") (string=? name ".data"))
                (lp (cdr entries) acc))
               ((string=? name "gerbil.pkg")
                (lp (cdr entries) (cons full acc)))
               ((eq? (file-type full) 'directory)
                (lp (cdr entries) (append (find-pkg-files full) acc)))
               (else
                (lp (cdr entries) acc)))))))
      (check (find-pkg-files repo-root)
             => (list (path-expand "gerbil.pkg" repo-root))))

    (test-case "cold qualification discovery resolves exact t/yanxu/<Mount>/<owner>/ suites"
      (def qualification (.get tao3k/kontinuum.init.exports tests qualification))
      (def owners
        '(tao3k/kontinuum/profiles/inference/interface
          tao3k/kontinuum/profiles/platforms/interface
          tao3k/kontinuum/runtime/continuation/interface
          tao3k/kontinuum/runtime/fiber-scheduler/interface
          tao3k/kontinuum/runtime/batch-coalescer/interface
          tao3k/kontinuum/runtime/recurrent-state/interface
          tao3k/kontinuum/runtime/inference-engine/interface
          tao3k/kontinuum/reasoning/temporal-causality/interface
          tao3k/kontinuum/reasoning/evidence/interface
          tao3k/kontinuum/reasoning/lineage/interface
          tao3k/kontinuum/reasoning/evolution/interface
          tao3k/kontinuum/runtime/evolution/interface
          tao3k/kontinuum/compiler/contract-decoder/interface
          tao3k/kontinuum/compiler/ascent-scheduler/interface
          tao3k/kontinuum/compiler/graph-ir/interface
          tao3k/kontinuum/compiler/stratum-graph-kv/interface
          tao3k/kontinuum/compiler/extension-registry/interface
          tao3k/kontinuum/compiler/live-evolution/interface
          tao3k/kontinuum/kernel/tile-schedule/interface
          tao3k/kontinuum/kernel/tile-pipeline/interface
          tao3k/kontinuum/kernel/ring-buffer/interface
          tao3k/kontinuum/kernel/substrate/interface
          tao3k/kontinuum/models/spec/interface
          tao3k/kontinuum/models/qwen/interface
          tao3k/kontinuum/models/gemma/interface
          tao3k/kontinuum/models/llama/interface
          tao3k/kontinuum/models/mla-moe/interface
          tao3k/kontinuum/models/hybrid-ssm/interface
          tao3k/kontinuum/scenarios/bootstrap-baseline/interface
          tao3k/kontinuum/scenarios/concurrency-verification/interface
          tao3k/kontinuum/dev/paper/interface
          tao3k/kontinuum/server/delimited-control/interface
          tao3k/kontinuum/server/idwr-mesh/interface
          tao3k/kontinuum/server/actor-protocol/interface
          tao3k/kontinuum/server/delta-strata/interface
          tao3k/kontinuum/server/scheduler-plane/interface
          tao3k/kontinuum/server/emmu-kv-tiering-plane/interface
          tao3k/kontinuum/server/continuation-plane/interface
          tao3k/kontinuum/server/speculative-plane/interface
          tao3k/kontinuum/server/compute-plane/interface
          tao3k/kontinuum/server/epistemic-plane/interface
          tao3k/kontinuum/server/http-plane/interface
          tao3k/kontinuum/profiles/config/interface
          tao3k/kontinuum/runtime/config/interface
          tao3k/kontinuum/dev/proofs/quint/continuation-kv-lifecycle/interface
          tao3k/kontinuum/dev/proofs/quint/tile-task-effect-safety/interface
          tao3k/kontinuum/dev/proofs/quint/transactional-plan-rollback/interface
          tao3k/kontinuum/dev/proofs/quint/async-metal-pipeline/interface
          tao3k/kontinuum/dev/proofs/quint/engine-plugin-dispatch/interface
          tao3k/kontinuum/dev/proofs/quint/c4-graph-kv-cache/interface
          tao3k/kontinuum/dev/proofs/quint/fanout-speculative-cow-pipeline/interface
          tao3k/kontinuum/dev/proofs/quint/cow-speculative-tree-verifier/interface
          tao3k/kontinuum/dev/proofs/quint/lineage-batched-attention/interface
          tao3k/kontinuum/dev/proofs/quint/concurrent-spec-batch/interface
          tao3k/kontinuum/dev/proofs/quint/execution-mode-selector/interface
          tao3k/kontinuum/dev/proofs/quint/lineage-trajectory-speculator/interface
          tao3k/kontinuum/dev/proofs/quint/match-guided-spec-scheduler/interface
          tao3k/kontinuum/dev/proofs/quint/single-flight-coalesced-prefill/interface
          tao3k/kontinuum/dev/proofs/quint/streaming-lineage-dual-slot/interface
          tao3k/kontinuum/dev/proofs/quint/adaptive-prefill-chunking/interface
          tao3k/kontinuum/dev/proofs/quint/kv-tiering-closed-loop-itl/interface
          tao3k/kontinuum/dev/proofs/quint/async-prefetch-envelope-itl/interface
          tao3k/kontinuum/dev/proofs/quint/cost-gated-prefetch-longctx/interface
          tao3k/kontinuum/dev/proofs/quint/dram-slab-pool-lifecycle/interface
          tao3k/kontinuum/dev/proofs/quint/cow-dram-dedup-tiering/interface
          tao3k/kontinuum/dev/proofs/quint/speculative-coexec-dfa-sampling/interface
          tao3k/kontinuum/dev/proofs/quint/sliced-pipelined-kv-tiering/interface
          tao3k/kontinuum/dev/proofs/quint/multi-choice-cow-fanout/interface
          tao3k/kontinuum/dev/proofs/quint/parametric-quant-tile-dispatch/interface
          tao3k/kontinuum/dev/proofs/quint/grouped-amx-mla-moe/interface
          tao3k/kontinuum/dev/proofs/quint/hybrid-ssm-cow-checkpoint/interface
          tao3k/kontinuum/dev/proofs/quint/speculative-hybrid-ssm-ring/interface
          tao3k/kontinuum/dev/proofs/quint/state-aware-prefix-boundary/interface
          tao3k/kontinuum/dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/interface
          tao3k/kontinuum/dev/proofs/quint/checkpoint-moe-cuda-ssm/interface
          tao3k/kontinuum/dev/proofs/quint/portable-state-moe-parallel/interface
          tao3k/kontinuum/dev/proofs/quint/parallel-attention-and-fusion/interface
          tao3k/kontinuum/dev/proofs/quint/scheme-dag-lowering/interface
          tao3k/kontinuum/dev/proofs/quint/closed-loop-dag-and-splitk/interface
          tao3k/kontinuum/dev/proofs/quint/fanout-batch-sampler-and-cuda-ptq1/interface
          tao3k/kontinuum/dev/proofs/quint/fanout-spec-coexec-and-cuda-looped-selective/interface
          tao3k/kontinuum/dev/proofs/quint/fanout-tokenizer-and-cuda-q2t-gdn/interface
          tao3k/kontinuum/dev/proofs/quint/mmap-decoupled-ssm-pool/interface
          tao3k/kontinuum/dev/proofs/quint/looped-self-spec-dynamic-depth/interface
          tao3k/kontinuum/dev/proofs/quint/container-safety-cuda-lineage-and-fanout-c4/interface
          tao3k/kontinuum/dev/proofs/quint/q2t-mmap-and-prelude-skip/interface
          tao3k/kontinuum/dev/proofs/quint/frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/interface
          tao3k/kontinuum/dev/proofs/quint/dfa-lockfree-cas-lineage-mla-and-format-bounds/interface
          tao3k/kontinuum/dev/proofs/quint/ptq1-q2t-b1-tglut-custody/interface
          tao3k/kontinuum/dev/proofs/quint/composable-continuation-program-and-plan-ir/interface
          tao3k/kontinuum/dev/proofs/quint/spec-mask-and-dag-fusion/interface
          tao3k/kontinuum/benchmarks/decision-collapse/interface
          tao3k/kontinuum/benchmarks/decision-head/interface
          tao3k/kontinuum/benchmarks/temporal-causality/interface))
      (def selected (.call qualification .select owners))
      ;; Owners may publish multiple modular *-test.ss suites (e.g. Compiler/graph-ir
      ;; splits graph-ir-test.ss and sampler-and-ptq1-oracle-test.ss to stay compact);
      ;; verify every owner resolves at least one test file and passes admission.
      (check (>= (length (.get selected spec)) (length owners)) => #t)
      (check (let lp ((xs owners))
               (or (null? xs)
                   (and (pair? (.get (.call qualification .select (list (car xs))) spec))
                        (lp (cdr xs)))))
             => #t)
      ((.get selected admit-current)))))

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
      ;; All 23 local Yuanxu owners across Profiles, Runtime, Compiler, Kernel, Server, Scenarios, Proofs.Quint
      (check (>= (length published) 23) => #t)
      ;; Zero stray *-test.ss files directly under t/
      (check (filter (lambda (name) (string-suffix? "-test.ss" name))
                     (directory-files tests-root))
             => '()))

    (test-case "cold qualification discovery resolves exact t/yanxu/<Mount>/<owner>/ suites"
      (def qualification (.get tao3k/kontinuum.init.exports tests qualification))
      (def owners
        '(tao3k/kontinuum/profiles/inference-profiles/interface
          tao3k/kontinuum/runtime/concurrency/interface
          tao3k/kontinuum/runtime/continuation/interface
          tao3k/kontinuum/runtime/thread-scheduler/interface
          tao3k/kontinuum/runtime/batch-coalescer/interface
          tao3k/kontinuum/runtime/recurrent-state/interface
          tao3k/kontinuum/runtime/inference-engine/interface
          tao3k/kontinuum/runtime/temporal-causality/interface
          tao3k/kontinuum/runtime/evidence/interface
          tao3k/kontinuum/runtime/evolution/interface
          tao3k/kontinuum/compiler/contract-decoder/interface
          tao3k/kontinuum/compiler/ascent-scheduler/interface
          tao3k/kontinuum/compiler/graph-kv-bridge/interface
          tao3k/kontinuum/compiler/graph-ir/interface
          tao3k/kontinuum/compiler/extension-registry/interface
          tao3k/kontinuum/compiler/live-evolution/interface
          tao3k/kontinuum/kernel/tile-schedule/interface
          tao3k/kontinuum/kernel/tile-pipeline/interface
          tao3k/kontinuum/kernel/ring-buffer/interface
          tao3k/kontinuum/kernel/substrate/interface
          tao3k/kontinuum/server/http-gateway/interface
          tao3k/kontinuum/scenarios/mvp-phase0/interface
          tao3k/kontinuum/scenarios/concurrency-verification/interface
          tao3k/kontinuum/dev/proofs/quint/continuation-kv-lifecycle/interface
          tao3k/kontinuum/dev/proofs/quint/tile-task-effect-safety/interface
          tao3k/kontinuum/dev/proofs/quint/transactional-plan-rollback/interface
          tao3k/kontinuum/dev/proofs/quint/async-metal-pipeline/interface))
      (def selected (.call qualification .select owners))
      (check (= (length (.get selected spec)) (length owners)) => #t)
      ((.get selected admit-current)))))

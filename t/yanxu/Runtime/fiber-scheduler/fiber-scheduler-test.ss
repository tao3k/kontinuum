;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export fiber-scheduler-test)

(def fiber-scheduler-test
  (test-suite "Runtime.fiber-scheduler"
    (test-case "Structured nursery cancellation reclaims 100% of C11 COW KV slabs with zero leak"
      (let* ((mod (.get Runtime fiber-scheduler))
             (rep ((.get mod run-nursery-cow-cancellation-scenario) 64 20)))
        (check (pair? (memq ((.get mod fiber-backend-symbol))
                            '(smp-unified-threads smp-work-stealing cooperative-portable)))
               => #t)
        (check ((.get mod fiber-nursery-report-spawned) rep) => 64)
        (check (> ((.get mod fiber-nursery-report-cancelled) rep) 0) => #t)
        (check ((.get mod fiber-nursery-report-live-blocks-after) rep) => 0)
        (check ((.get mod fiber-nursery-report-zero-leak?) rep) => #t)))

    (test-case "Batched COW prefix-shared Transformer decode honors grammar bitmasks with zero leak"
      (let* ((mod (.get Runtime fiber-scheduler))
             (rep ((.get mod run-fiber-cow-decode-batch) 8 4)))
        (check ((.get mod fiber-decode-batch-report-branches) rep) => 8)
        (check ((.get mod fiber-decode-batch-report-tokens-generated) rep) => 32)
        (check ((.get mod fiber-decode-batch-report-mask-compliant?) rep) => #t)
        (check ((.get mod fiber-decode-batch-report-cow-saved-blocks) rep) => 8)
        (check ((.get mod fiber-decode-batch-report-live-blocks-after) rep) => 0)))

    (test-case "Structured Fiber <-> Actor tool RPC preserves continuation trace context"
      (let* ((mod (.get Runtime fiber-scheduler))
             (rep ((.get mod run-fiber-actor-tool-rpc) 32)))
        (check ((.get mod fiber-actor-rpc-report-calls) rep) => 32)
        (check ((.get mod fiber-actor-rpc-report-completed) rep) => 32)
        (check ((.get mod fiber-actor-rpc-report-context-preserved?) rep) => #t)))))

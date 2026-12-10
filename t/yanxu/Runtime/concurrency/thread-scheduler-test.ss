;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export thread-scheduler-test)

(def thread-scheduler-test
  (test-suite "Runtime.thread-scheduler"
    (test-case "Unified N:M thread nursery cancellation reclaims 100% of C11 COW KV slabs with zero leak"
      (let* ((mod (.get (.get Runtime concurrency) thread-scenarios))
             (rep ((.get mod run-nursery-cow-cancellation-scenario) 64 20)))
        (check (pair? (memq ((.get mod thread-backend-symbol))
                            '(unified-threads portable-threads)))
               => #t)
        (check ((.get mod thread-nursery-report-spawned) rep) => 64)
        (check (> ((.get mod thread-nursery-report-cancelled) rep) 0) => #t)
        (check ((.get mod thread-nursery-report-live-blocks-after) rep) => 0)
        (check ((.get mod thread-nursery-report-zero-leak?) rep) => #t)))

    (test-case "Batched COW prefix-shared Transformer decode on unified N:M threads honors bitmasks with zero leak"
      (let* ((mod (.get (.get Runtime concurrency) thread-scenarios))
             (rep ((.get mod run-thread-cow-decode-batch) 8 4)))
        (check ((.get mod thread-decode-batch-report-branches) rep) => 8)
        (check ((.get mod thread-decode-batch-report-tokens-generated) rep) => 32)
        (check ((.get mod thread-decode-batch-report-mask-compliant?) rep) => #t)
        (check ((.get mod thread-decode-batch-report-cow-saved-blocks) rep) => 8)
        (check ((.get mod thread-decode-batch-report-live-blocks-after) rep) => 0)))

    (test-case "Unified N:M thread channel RPC preserves SRFI-226 trace marks with zero Fiber/Actor split"
      (let* ((mod (.get (.get Runtime concurrency) thread-scenarios))
             (rep ((.get mod run-thread-rpc-scenario) 32)))
        (check ((.get mod thread-rpc-report-calls) rep) => 32)
        (check ((.get mod thread-rpc-report-completed) rep) => 32)
        (check ((.get mod thread-rpc-report-context-preserved?) rep) => #t)
        (check ((.get mod thread-rpc-report-unified-thread-model?) rep) => #t)))

    (test-case "Work-stealing parallel COW scoring converges with SRFI-230 atomic reduction and zero leak"
      (let* ((mod (.get (.get Runtime concurrency) thread-scenarios))
             (rep ((.get mod run-parallel-cow-scoring) 64)))
        (check ((.get mod thread-parallel-report-tasks) rep) => 64)
        (check ((.get mod thread-parallel-report-completed) rep) => 64)
        ;; sum(1..64) = 64 * 65 / 2 = 2080
        (check ((.get mod thread-parallel-report-sum-check) rep) => 2080)
        (check ((.get mod thread-parallel-report-live-blocks-after) rep) => 0)
        (check ((.get mod thread-parallel-report-zero-leak?) rep) => #t)))))

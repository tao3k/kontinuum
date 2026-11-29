;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export concurrency-verification-test)

(def concurrency-verification-test
  (test-suite "Scenarios.concurrency-verification"
    (test-case "ActorNursery COW storm achieves 100% sync/async RPC completion, zero orphans, and zero COW slab leak"
      (let* ((mod (.get Scenarios concurrency-verification))
             (rep ((.get mod run-actor-nursery-cow-storm) 16 64)))
        (check ((.get mod actor-nursery-report-actors-spawned) rep) => 16)
        (check ((.get mod actor-nursery-report-sync-rpcs-completed) rep) => 64)
        (check ((.get mod actor-nursery-report-async-rpcs-completed) rep) => 64)
        (check ((.get mod actor-nursery-report-timed-out-abandoned) rep) => 4)
        (check ((.get mod actor-nursery-report-context-preserved?) rep) => #t)
        (check ((.get mod actor-nursery-report-zero-orphans?) rep) => #t)
        (check ((.get mod actor-nursery-report-zero-leak?) rep) => #t)))

    (test-case "Control + atomic stress enforces single-winner one-shot CAS, absorbing consumed state, barrier fence, and zero-leak COW effects"
      (let* ((mod (.get Scenarios concurrency-verification))
             (rep ((.get mod run-control-atomic-stress) 32 8)))
        (check ((.get mod control-atomic-report-oneshot-winners) rep) => 1)
        (check ((.get mod control-atomic-report-oneshot-rejected) rep) => 31)
        (check ((.get mod control-atomic-report-consumed-promotion-blocked?) rep) => #t)
        (check ((.get mod control-atomic-report-barrier-blocked-capture?) rep) => #t)
        (check ((.get mod control-atomic-report-multishot-cow-branches) rep) => 8)
        (check ((.get mod control-atomic-report-tail-effects-executed) rep) => 16)
        (check ((.get mod control-atomic-report-zero-leak?) rep) => #t)))

    (test-case "One-shot barrier precheck probe returns a valid typed verdict"
      (let* ((mod (.get Scenarios concurrency-verification))
             (rep ((.get mod probe-oneshot-barrier-precheck)))
             (verdict ((.get mod barrier-precheck-report-verdict) rep)))
        (check (pair? (memq verdict
                            '(preserves-live
                              burned-before-barrier-check
                              portable-skip)))
               => #t)))))

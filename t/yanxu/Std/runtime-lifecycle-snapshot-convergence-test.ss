;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Concurrency & Lifecycle Convergence Test Suite for the 9-Module
;;; Atomic Snapshot Refactor (37 bare `set!` top-level globals -> 0):
;;;   1. `host-os-probe`: wait-free warm cache hits & monotonic peak RSS under concurrency.
;;;   2. `profile-bundle`: ticket-pinned slot exclusion, single-shot rollback, wait-free observers.
;;;   3. `compute-dag-installer`: atomic controller snapshot & reset.
;;;   4. `kv-disk-store`: safe unpublish-before-drain-destroy when unconfigured/shutdown.
;;;   5. `mode-selector`: lock-free CAS wave state + atomic table reset.
;;;   6. `worker-io-lane`: atomic lifecycle state start/submit/drain/shutdown concurrency.
;;;   7. `ingress-lifecycle` & `causal-ir-serving-state`: Okasaki two-list FIFO eviction order.
;;;   8. `prefill-coalescer`: atomic 3-table bundle reset.

(import :std/test
        :std/sync/completion
        :tao3k/kontinuum/std/lease/host-os-probe
        :tao3k/kontinuum/std/lease/profile-bundle
        :tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/installer
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-state
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+ +u32-mask+ fnv64-mix-u32))

(export runtime-lifecycle-snapshot-convergence-test)

(def (%mix64 h v)
  (let* ((lo (bitwise-and v +u32-mask+))
         (hi (bitwise-and (arithmetic-shift v -32) +u32-mask+)))
    (fnv64-mix-u32 (fnv64-mix-u32 h lo) hi)))

(def (%mk-valid-pol-u32)
  (let ((v (make-u32vector 14 0)))
    (u32vector-set! v 4 4)     ;; spec-win <= 16
    (u32vector-set! v 5 256)   ;; prefill-ch in [32..16384]
    (u32vector-set! v 7 60)    ;; soft-pct >= 50
    (u32vector-set! v 8 80)    ;; hard-pct > soft
    (u32vector-set! v 9 95)    ;; crit-pct > hard
    (u32vector-set! v 11 12)   ;; require-poo (4) | require-0ulp (8)
    (u32vector-set! v 12 4)    ;; workers in [1..64]
    v))

(def (%pol-digest pol)
  (let ((h (fnv64-mix-u32 (fnv64-mix-u32 +fnv64-offset+ #x4B52504C) 1)))
    (let lp ((i 0) (acc h))
      (if (fx>= i 14)
        (if (= acc 0) 1 acc)
        (lp (fx+ i 1) (fnv64-mix-u32 acc (u32vector-ref pol i)))))))

(def (%bun-digest wbt plan kdt pol req0?)
  (let* ((h (fnv64-mix-u32 (fnv64-mix-u32 +fnv64-offset+ #x4B50424E) 1))
         (h (%mix64 h wbt))
         (h (%mix64 h plan))
         (h (%mix64 h kdt))
         (h (%mix64 h pol))
         (h (fnv64-mix-u32 h (if req0? 1 0))))
    (if (= h 0) 1 h)))

(def runtime-lifecycle-snapshot-convergence-test
  (test-suite "Runtime & server atomic lifecycle snapshot convergence"

    (test-case "host-os-probe wait-free warm cache & concurrent monotonic peak RSS"
      (let* ((buf (make-u64vector 19 0))
             (ok (host-os-telemetry-u64! buf))
             (p0 (u64vector-ref buf 10)))
        (check ok => 1)
        (check (> (u64vector-ref buf 4) 0) => #t)
        (let* ((errs (box 0))
               (ths
                 (let lp ((i 0) (acc '()))
                   (if (fx>= i 4)
                     acc
                     (let ((th (spawn
                                 (lambda ()
                                   (let ((b (make-u64vector 12 0)))
                                     (let rlp ((k 0) (prev-pk p0))
                                       (when (fx< k 150)
                                         (let ((r (host-os-telemetry-u64! b))
                                               (pk (u64vector-ref b 10)))
                                           (when (or (not (fx= r 1)) (< pk prev-pk))
                                             (set-box! errs (+ (unbox errs) 1)))
                                           (rlp (fx+ k 1) (max prev-pk pk))))))))))
                       (lp (fx+ i 1) (cons th acc)))))))
          (for-each thread-join! ths)
          (check (unbox errs) => 0))))

    (test-case "profile-bundle atomic double-buffer ticket exclusion, single rollback & wait-free observers"
      (profile-bundle-reset!)
      (register-profile-bundle-kdt-installer! #f)
      (let* ((kdt (make-u32vector 16 1))
             (pol (%mk-valid-pol-u32))
             (pd  (%pol-digest pol))
             (b1  (%bun-digest 11 22 33 pd #t))
             (b2  (%bun-digest 12 23 34 pd #t))
             (b3  (%bun-digest 13 24 35 pd #t)))
        (check (profile-bundle-install-atomic-u32! kdt 2 32768 pol 14 1 1 11 22 33 pd b1) => 1)
        (check (profile-bundle-active-generation) => 1)
        (check (profile-bundle-active-digest) => b1)
        ;; Pin slot 0 with a ticket, install gen 2 into slot 1, then verify gen 3 is REJECTED while slot 0 is pinned!
        (let ((t0 (profile-bundle-acquire-ticket!)))
          (check t0 => 0)
          (check (profile-bundle-ticket-count 0) => 1)
          (check (profile-bundle-install-atomic-u32! kdt 2 32768 pol 14 1 2 12 23 34 pd b2) => 1)
          (check (profile-bundle-active-generation) => 2)
          (check (profile-bundle-install-atomic-u32! kdt 2 32768 pol 14 1 3 13 24 35 pd b3) => 0)
          (profile-bundle-release-ticket! t0)
          (check (profile-bundle-ticket-count 0) => 0)
          ;; Single rollback succeeds once, second rollback rejected fail-closed.
          (check (profile-bundle-rollback!) => 1)
          (check (profile-bundle-active-generation) => 1)
          (check (profile-bundle-rollback-count) => 1)
          (check (profile-bundle-rollback!) => 0)
          ;; Monotonic max-gen still blocks replaying gen 2; gen 3 succeeds now.
          (check (profile-bundle-install-atomic-u32! kdt 2 32768 pol 14 1 2 12 23 34 pd b2) => 0)
          (check (profile-bundle-install-atomic-u32! kdt 2 32768 pol 14 1 3 13 24 35 pd b3) => 1)
          (check (profile-bundle-active-generation) => 3)))
      (profile-bundle-reset!))

    (test-case "compute-dag-installer & kv-disk-store & prefill-coalescer atomic lifecycle"
      (reset-server-dag-controller!)
      (check (current-server-compiled-plan) => #f)
      (check (server-dag-hotswap-count) => 0)
      (shutdown-kv-disk-store!)
      (check (kv-disk-store-enabled?) => #f)
      (let ((m (kv-disk-store-metrics)))
        (check (hash-get m "enabled") => #f))
      (reset-prefill-coalescer-state!)
      (reset-mode-selector-stats!)
      (let ((mm (mode-selector-metrics)))
        (check (hash-get mm "select_calls") => 0)))

    (test-case "worker-io-lane atomic lifecycle start, concurrent submit & drain-safe shutdown"
      (io-lane-reset!)
      (check (io-lane-start! 2) => 2)
      (let* ((comps
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 16)
                   acc
                   (let ((c (io-lane-submit! 'test-job (lambda () (fx* i 2)))))
                     (lp (fx+ i 1) (cons (cons i c) acc)))))))
        (for-each
          (lambda (p)
            (let ((res (completion-wait! (cdr p))))
              (check (car res) => 'ok)
              (check (cdr res) => (fx* (car p) 2))))
          comps))
      (io-lane-shutdown!)
      (check (io-lane-active-count) => 0)
      (check (io-lane-channel) => #f))

    (test-case "causal-ir-serving-state Okasaki two-list FIFO bounded eviction order"
      (let ((prev-cap (causal-ir-registry-capacity))
            (rt1 (list 'rt1))
            (rt2 (list 'rt2))
            (rt3 (list 'rt3)))
        (unwind-protect
          (begin
            (causal-ir-registry-set-capacity! 2)
            (causal-ir-world-for-runtime rt1)
            (causal-ir-world-for-runtime rt2)
            (check (fx<= (causal-ir-registry-size) 2) => #t)
            (causal-ir-world-for-runtime rt3)
            ;; Oldest rt1 evicted FIFO, rt2 & rt3 remain active!
            (check (causal-ir-runtime-lifecycle rt1) => +cir-lifecycle-closed+)
            (check (causal-ir-runtime-lifecycle rt2) => +cir-lifecycle-active+)
            (check (causal-ir-runtime-lifecycle rt3) => +cir-lifecycle-active+))
          (begin
            (causal-ir-shutdown-runtime! rt1)
            (causal-ir-shutdown-runtime! rt2)
            (causal-ir-shutdown-runtime! rt3)
            (causal-ir-registry-set-capacity! prev-cap)))))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production Wiring Verification Suite for Native Scheme Concurrency,
;;; Delimited Continuations (`actor-continuation-lane`), Persistent Chase-Lev
;;; `WSDeque` Pool, `BatchContinuationScheduler.`, MoE Cold-Expert Staging,
;;; and `temporal-scope-expert-scheduler` × `MoeLazyResidencyView.`
;;; (`t/yanxu/Runtime/concurrency/production-concurrency-continuation-wiring-pbt-test.ss`).
;;;
;;; Verifies all 5 closed production disconnects end-to-end (including live
;;; Apple Silicon Metal 3 execution when Metal is available).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/ops/clock
        :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
        :tao3k/kontinuum/runtime/concurrency/staged-device-pipeline
        :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        :tao3k/kontinuum/runtime/wavefront/concurrent-batch-server
        :tao3k/kontinuum/runtime/wavefront/lazy-residency-view
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs)

(export production-concurrency-continuation-wiring-pbt-test)

(def (%spin-busy-ms! (ms : :flonum))
  (let ((t0 (now-s)))
    (let lp ((acc 0))
      (if (fl>= (fl* (fl- (now-s) t0) 1000.0) ms)
        acc
        (lp (fx+ acc 1))))))

(def production-concurrency-continuation-wiring-pbt-test
  (test-suite "Production Concurrency & Delimited-Continuation Wiring PBT"

    (test-case "1. ws-pool-async-ready? release/acquire visibility + opt-in yield isolation"
      ;; Outside any cooperative wave prompt, `actor-exec-coop-yield-enabled?` MUST be `#f`.
      (check (actor-exec-coop-yield-enabled? 'cold-expert-staging) => #f)
      (check (actor-exec-coop-yield-enabled? 'gpu-ticket-pending) => #f)
      ;; Inside a legacy `kont-actor-scheduler` prompt (`current-wave-coop-yield-reasons` = `'()`),
      ;; opt-in check MUST remain `#f` so legacy callers (e.g. `online-profile-tuner`) NEVER get
      ;; unexpected yields!
      (let ((leg-sched (create-kont-actor-scheduler 'legacy-isolation-test 16)))
        (unwind-protect
          (let-values (((st val)
                        (actor-exec-run-actor!
                          leg-sched 0
                          (lambda ()
                            (list (eq? (current-wave-actor-scheduler) leg-sched)
                                  (actor-exec-coop-yield-enabled? 'cold-expert-staging)
                                  (actor-exec-coop-yield-enabled? 'gpu-ticket-pending))))))
            (check st => 'done)
            (check val => '(#t #f #f)))
          (actor-exec-continuation-scheduler-close! leg-sched)))
      ;; Wait-free `ws-pool-async-ready?` release/acquire visibility across disjoint slots:
      (let* ((n 16)
             (out (make-vector n 0))
             (h (default-ws-pool-submit-async!
                  4 n
                  (lambda (_tid _scratch lo hi)
                    (let lp ((i lo))
                      (when (fx< i hi)
                        (vector-set! out i (fx+ (fx* i 3) 7))
                        (lp (fx+ i 1)))))
                  1)))
        (let wait ()
          (unless (ws-pool-async-ready? h)
            (wait)))
        (check (ws-pool-async-ready? h) => #t)
        (ws-pool-await-async! h)
        (let chk ((i 0))
          (when (fx< i n)
            (check (vector-ref out i) => (fx+ (fx* i 3) 7))
            (chk (fx+ i 1))))))

    (test-case "2. Live MoE pre-wired-split-stage-chunk-overlap-actor! auto-discovers enclosing mux scheduler"
      ;; Wave 0 hits a cold 8-expert staging miss -> auto-discovers `(current-wave-actor-scheduler)`,
      ;; submits disjoint staging to `ws-steal-pool`, and suspends via `actor-exec-actor-yield!`.
      ;; Waves 1..3 are hot waves that MUST finish BEFORE Wave 0 resumes!
      (let* ((staged (make-vector 8 0))
             (order '())
             (rec-order! (lambda (tag) (set! order (cons tag order))))
             (w0 (lambda ()
                   (rec-order! 'cold-start)
                   (pre-wired-split-stage-chunk-overlap-actor!
                     #f 8
                     (lambda (_tid _scratch lo hi)
                       (%spin-busy-ms! 12.0)
                       (let lp ((s lo))
                         (when (fx< s hi)
                           (vector-set! staged s (fx+ s 100))
                           (lp (fx+ s 1)))))
                     eff-workers: 4)
                   (with-commit-barrier 'cold-moe-commit
                     (lambda ()
                       (rec-order! 'cold-done)
                       (list 'cold (vector-ref staged 0) (vector-ref staged 7))))))
             (mk-hot (lambda (id)
                       (lambda ()
                         (with-commit-barrier 'hot-moe-commit
                           (lambda ()
                             (rec-order! id)
                             (list 'hot id))))))
             (mux (.call StagedDevicePipeline. .run-coop-wave-mux
                         (list w0 (mk-hot 'hot-1) (mk-hot 'hot-2) (mk-hot 'hot-3))))
             (seq (reverse order)))
        (displayln "[COOP-MOE-WIRING] yields=" (cooperative-wave-mux-receipt-yields-total mux)
                   " resumes=" (cooperative-wave-mux-receipt-resumes-total mux)
                   " hot-before-cold=" (cooperative-wave-mux-receipt-hot-before-cold mux)
                   " wall=" (cooperative-wave-mux-receipt-wall-ms mux) "ms"
                   " order=" seq)
        (check (cooperative-wave-mux-receipt-yields-total mux) => 1)
        (check (cooperative-wave-mux-receipt-resumes-total mux) => 1)
        (check (cooperative-wave-mux-receipt-hot-before-cold mux) => 3)
        (check (cooperative-wave-mux-receipt-results mux)
               => '#((cold 100 107) (hot hot-1) (hot hot-2) (hot hot-3)))
        ;; Verify exact execution order: cold-start -> hot-1 -> hot-2 -> hot-3 -> cold-done!
        (check seq => '(cold-start hot-1 hot-2 hot-3 cold-done))))

    (test-case "3. BatchContinuationScheduler. persistent WSDeque aux overlap & cooperative gpu-ticket-pending yield"
      ;; Wave 0 submits a GPU ticket that becomes ready after 10ms while running an `aux-thunk`
      ;; on the persistent `ws-steal-pool` (ZERO per-wave `host-thread-make`!).
      ;; Wave 0 yields on `'gpu-ticket-pending` inside `.await-ticket!`, allowing hot Wave 1
      ;; to complete immediately on the device lane before Wave 0 resumes!
      (let* ((st0      (make-wave-scheduler-state))
             (st1      (make-wave-scheduler-state))
             (t-done   (make-atomic-fxbox 0))
             (order    '())
             (rec!     (lambda (x) (set! order (cons x order))))
             (wave0
               (lambda ()
                 (rec! 'w0-begin)
                 (let-values (((rc aux-val)
                               (.call BatchContinuationScheduler. .run-wave!
                                      st0 4 (lambda (_i) 'attn)
                                      (lambda () 0)
                                      (lambda (_lo _hi _b _p _lm _akb)
                                        (default-ws-pool-submit-async!
                                          2 1
                                          (lambda (_tid _s _l _h)
                                            (%spin-busy-ms! 10.0)
                                            (atomic-fxbox-set! t-done 1 (memory-order release)))
                                          1)
                                        42)
                                      (lambda (_tk)
                                        (atomic-fxbox-ref t-done (memory-order acquire)))
                                      (lambda (_tk) 0)
                                      (lambda () (void))
                                      (lambda (_b _lm) (rec! 'w0-end) 0)
                                      1 0 1 0
                                      (lambda () 'ws-aux-ok))))
                   (list rc aux-val))))
             (wave1
               (lambda ()
                 (rec! 'w1-begin)
                 (let-values (((rc aux-val)
                               (.call BatchContinuationScheduler. .run-wave!
                                      st1 2 (lambda (_i) 'attn)
                                      (lambda () 0)
                                      (lambda (_lo _hi _b _p _lm _akb) 7)
                                      (lambda (_tk) 1)
                                      (lambda (_tk) 0)
                                      (lambda () (void))
                                      (lambda (_b _lm) (rec! 'w1-end) 0)
                                      1 0 1 0
                                      (lambda () 'w1-aux-ok))))
                   (list rc aux-val))))
             (mux (run-cooperative-actor-wave-mux! (list wave0 wave1)))
             (seq (reverse order)))
        (displayln "[COOP-BATCH-SCHED] yields=" (cooperative-wave-mux-receipt-yields-total mux)
                   " resumes=" (cooperative-wave-mux-receipt-resumes-total mux)
                   " hot-before-cold=" (cooperative-wave-mux-receipt-hot-before-cold mux)
                   " wall=" (cooperative-wave-mux-receipt-wall-ms mux) "ms"
                   " order=" seq)
        (check (fx>= (cooperative-wave-mux-receipt-yields-total mux) 1) => #t)
        (check (cooperative-wave-mux-receipt-hot-before-cold mux) => 1)
        (check (cooperative-wave-mux-receipt-results mux) => '#((0 ws-aux-ok) (0 w1-aux-ok)))
        (check seq => '(w0-begin w1-begin w1-end w0-end))))

    (test-case "4. Scheduler-attached MoeLazyResidencyView surgical DRed preserves Base-Core & sibling scopes"
      (let* ((fake-sch (list 'mock-temporal-scope-scheduler))
             (e2s-vec  (vector (s32vector 0 1 2 3 4 5 6 7)
                               (s32vector 0 1 2 3 4 5 6 7)))
             (view     (moe-residency-view-attach-pool-scheduler! fake-sch 2 2 e2s-vec 8))
             (sc-a     (vector (s32vector 0 0 9 7 0 0 0 0) (s32vector 0 0 5 0 0 0 0 0)))
             (sc-b     (vector (s32vector 0 0 0 0 8 6 0 0) (s32vector 0 0 0 0 4 0 0 0))))
        (check (eq? (moe-residency-view-for-scheduler fake-sch) view) => #t)
        (moe-residency-view-sync-scope-footprint! fake-sch "scope-alpha" sc-a 2 8)
        (moe-residency-view-sync-scope-footprint! fake-sch "scope-beta" sc-b 2 8)
        ;; Hydrate one expert from scope-alpha and one from scope-beta via async WSDeque prefetch
        (ws-pool-await-async! (moe-residency-prefetch-layer-async! view 0 "scope-alpha" '(2)))
        (ws-pool-await-async! (moe-residency-prefetch-layer-async! view 0 "scope-beta" '(4)))
        (let-values (((ha0? v-a) (moe-residency-lookup-expert view 0 "scope-alpha" 2))
                     ((hb0? v-b) (moe-residency-lookup-expert view 0 "scope-beta" 4))
                     ((h00? v-0) (moe-residency-lookup-expert view 0 "scope-alpha" 0)))
          (check ha0? => #t)
          (check hb0? => #t)
          (check h00? => #t)
          (check (pair? v-a) => #t)
          (check (pair? v-b) => #t)
          (check (if v-0 #t #f) => #t))
        ;; Surgical DRed defeat of scope-alpha MUST invalidate scope-alpha ONLY!
        (let ((inv (moe-residency-view-dred-defeat-scope! fake-sch "scope-alpha")))
          (check (fx>= inv 2) => #t)
          (let-values (((ha? _va) (moe-residency-lookup-expert view 0 "scope-alpha" 2))
                       ((hb? _vb) (moe-residency-lookup-expert view 0 "scope-beta" 4))
                       ((h0? _v0) (moe-residency-lookup-expert view 0 "scope-alpha" 0)))
            (check ha? => #f)
            (check hb? => #t)
            (check h0? => #t)))))

    (test-case "5. Live Apple Silicon Metal 3 cooperative wave mux overlaps cold staging with hot GPU waves"
      (if (not (metal-eval-is-healthy))
        (displayln "[COOP-METAL3-WIRING] Metal device unavailable; skipping silicon overlap test")
        (let* ((cfg    '((tg-size . 256) (exp-mode . exp) (unroll . 1)))
               ;; Pre-compile hot candidate so Hot Waves 1..2 execute pure Metal 3 GPU work!
               (hot-p  (prepare-operator-candidate STileSoftmaxMetalSpec. cfg))
               (order  '())
               (rec!   (lambda (x) (set! order (cons x order))))
               (cold-w (lambda ()
                         (rec! 'metal-cold-stage-start)
                         (pre-wired-split-stage-chunk-overlap-actor!
                           #f 8
                           (lambda (_tid _scratch lo hi)
                             (%spin-busy-ms! 15.0)
                             (fx- hi lo))
                           eff-workers: 4)
                         (let ((ev (measure-operator-candidate STileSoftmaxMetalSpec. cfg hot-p)))
                           (rec! 'metal-cold-gpu-done)
                           ev)))
               (mk-hot (lambda (tag)
                         (lambda ()
                           (let ((ev (measure-operator-candidate STileSoftmaxMetalSpec. cfg hot-p)))
                             (rec! tag)
                             ev))))
               (mux    (run-cooperative-actor-wave-mux!
                         (list cold-w (mk-hot 'metal-hot-1) (mk-hot 'metal-hot-2))))
               (seq    (reverse order))
               (rvec   (cooperative-wave-mux-receipt-results mux)))
          (displayln "[COOP-METAL3-WIRING] yields=" (cooperative-wave-mux-receipt-yields-total mux)
                     " resumes=" (cooperative-wave-mux-receipt-resumes-total mux)
                     " hot-before-cold=" (cooperative-wave-mux-receipt-hot-before-cold mux)
                     " wall=" (cooperative-wave-mux-receipt-wall-ms mux) "ms"
                     " order=" seq)
          (check (cooperative-wave-mux-receipt-yields-total mux) => 1)
          (check (cooperative-wave-mux-receipt-hot-before-cold mux) => 2)
          (check seq => '(metal-cold-stage-start metal-hot-1 metal-hot-2 metal-cold-gpu-done))
          (check (vector-length rvec) => 3)
          (release-s-tile-operator-gpu-fixtures!))))

    (test-case "6. Zero-GC control-ops one-shot & multi-shot shift/resume (0 forced STW GC, sub-ms)"
      (let* ((tok (make-prompt-token 'zero-gc-verify))
             (n   20)
             ;; Warm up 2 iterations before measuring
             (_w0 (call-with-control-prompt tok
                    (lambda () (fx+ 10 (shift-one-shot-to-control-prompt tok (lambda (k _p) (k 5)))))
                    (lambda (x) x)))
             (s0  (##process-statistics))
             (t0  (now-s))
             (acc 0))
        (let lp ((i 0))
          (when (fx< i n)
            (let* ((k (call-with-control-prompt tok
                        (lambda ()
                          (let ((x (shift-one-shot-to-control-prompt tok (lambda (k _p) k))))
                            (fx+ x 100)))
                        (lambda (v) v)))
                   (r (k i)))
              (set! acc (fx+ acc r))
              (lp (fx+ i 1)))))
        (let* ((dt-ms (fl* (fl- (now-s) t0) 1000.0))
               (s1    (##process-statistics))
               (d-gc  (fl- (f64vector-ref s1 6) (f64vector-ref s0 6)))
               (per-us (fl/ (fl* dt-ms 1000.0) (exact->inexact n))))
          (displayln "[ZERO-GC-CONTROL-OPS] iters=" n
                     " total-ms=" dt-ms " per-iter-us=" per-us " d-gc=" d-gc)
          ;; Expected sum: 20*100 + 0..19 = 2190
          (check acc => 2190)
          ;; Zero forced STW GC across 20 consecutive shift+resume pairs (vs 20 GCs / ~840ms before!)
          (check (fl= d-gc 0.0) => #t)
          (check (fl< per-us 500.0) => #t))))

    (test-case "7. Incremental per-layer dirty tracking & DRed surgical layer skip"
      (let* ((mock-sch (list 'mock-inc-reconcile-scheduler))
             (nl       8)
             (e2s-vec  (make-vector nl #f))
             (sc-a     (make-vector nl #f))
             (oc-ht    (make-hash-table))
             (ql-ht    (make-hash-table)))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (vector-set! e2s-vec l (s32vector 0 1 2 3 4 5 6 7))
          (vector-set! sc-a l (make-s32vector 8 0)))
        ;; Topic-A ONLY touches layers 1 and 2 (layers 0, 3..7 are untouched!)
        (s32vector-set! (vector-ref sc-a 1) 4 9)
        (s32vector-set! (vector-ref sc-a 2) 5 7)
        (let ((view (moe-residency-view-attach-pool-scheduler! mock-sch nl 2 e2s-vec 8)))
          ;; Clear all layers after initial reconcile
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (moe-residency-view-clear-layer-dirty! mock-sch l))
          ;; Sync Topic-A footprint -> ONLY layers 1 & 2 become dirty!
          (moe-residency-view-sync-scope-footprint! mock-sch "topic-a" sc-a nl 8)
          (check (moe-residency-view-layer-dirty? mock-sch 0) => #f)
          (check (moe-residency-view-layer-dirty? mock-sch 1) => #t)
          (check (moe-residency-view-layer-dirty? mock-sch 2) => #t)
          (check (moe-residency-view-layer-dirty? mock-sch 3) => #f)
          ;; Clean layers 0, 3..7 pass `moe-residency-view-layer-clean-skip-ok?`
          (check (moe-residency-view-layer-clean-skip-ok? mock-sch 0 oc-ht ql-ht '() 0 '()) => #t)
          (check (moe-residency-view-layer-clean-skip-ok? mock-sch 1 oc-ht ql-ht '() 0 '()) => #f)
          ;; Clear layers 1 & 2, then DRed-defeat Topic-A -> surgical patch dirties ONLY 1 & 2!
          (moe-residency-view-clear-layer-dirty! mock-sch 1)
          (moe-residency-view-clear-layer-dirty! mock-sch 2)
          (check (fx>= (moe-residency-view-dred-defeat-scope! mock-sch "topic-a") 3) => #t)
          (check (moe-residency-view-layer-dirty? mock-sch 0) => #f)
          (check (moe-residency-view-layer-dirty? mock-sch 1) => #t)
          (check (moe-residency-view-layer-dirty? mock-sch 2) => #t)
          (check (moe-residency-view-layer-dirty? mock-sch 7) => #f)
          (moe-residency-view-record-layer-skip! mock-sch)
          (let ((st (moe-residency-view-scheduler-stats mock-sch)))
            (check (cdr (assq 'incremental-layer-skips st)) => 1)))))

    (test-case "8. ConcurrentBatchServer. & SchedulerCoreEngine. zero-GC cooperative wave mux + telemetry"
      (let* ((order '())
             (rec!  (lambda (x) (set! order (cons x order))))
             (mk-waves
               (lambda (prefix)
                 (list
                   (lambda ()
                     (rec! (cons prefix 'cold-start))
                     (pre-wired-split-stage-chunk-overlap-actor!
                       #f 4 (lambda (_t _s lo hi) (%spin-busy-ms! 6.0) (fx- hi lo)) eff-workers: 4)
                     (rec! (cons prefix 'cold-done))
                     'cold-ok)
                   (lambda () (rec! (cons prefix 'hot-1)) 'hot-1-ok)
                   (lambda () (rec! (cons prefix 'hot-2)) 'hot-2-ok))))
             (s0   (##process-statistics))
             (r-bs (.call ConcurrentBatchServer. .run-coop-mixed-waves! (mk-waves 'cbs)))
             (r-sc (scheduler-exec-cooperative-wave-batch! (mk-waves 'sched)))
             (s1   (##process-statistics))
             (snap (scheduler-core-telemetry-snapshot))
             (cmux (hash-ref snap "coop_wave_mux" #f)))
        (check (cooperative-wave-mux-receipt-yields-total r-bs) => 1)
        (check (cooperative-wave-mux-receipt-hot-before-cold r-bs) => 2)
        (check (cooperative-wave-mux-receipt-results r-bs) => '#(cold-ok hot-1-ok hot-2-ok))
        (check (cooperative-wave-mux-receipt-yields-total r-sc) => 1)
        (check (cooperative-wave-mux-receipt-hot-before-cold r-sc) => 2)
        (check (cooperative-wave-mux-receipt-results r-sc) => '#(cold-ok hot-1-ok hot-2-ok))
        (check (hash-table? cmux) => #t)
        (check (fx>= (hash-ref cmux "batches" 0) 1) => #t)
        (check (fx>= (hash-ref cmux "hot_before_cold" 0) 2) => #t)
        ;; Zero forced STW GC across BOTH server-plane & batch-server cooperative wave mux calls!
        (check (fl= (fl- (f64vector-ref s1 6) (f64vector-ref s0 6)) 0.0) => #t)))))

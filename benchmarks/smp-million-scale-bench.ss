;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum Hardware-Adaptive True-SMP Fiber, Actor & SRFI-226 Continuation
;;; Parallel Scheduler & Multi-Baseline Stress Suite.
;;;
;;; Replaces hardcoded million-scale constants with live hardware probing
;;; (`P-cores`, `E-cores`, `RAM`, `L2 cache`, `cacheline`), per-class ~15 ms
;;; single-core calibration, L2-sized wave scheduling, GC/sys telemetry, and
;;; apples-to-apples Multi-Shot COW Fork baselines:
;;;   [1] Hardware-Adaptive Parallel COW Fibers (L2-sized waves, zero-leak slabs)
;;;   [2] Adaptive SRFI-226 Multi-Shot COW Forks vs. Eager-KV-Copy & Green-Thread Baselines
;;;   [3] Adaptive Parallel Sharded Fiber <-> Actor Messages (`->`) + Kernel Sys Telemetry
;;;   [4] Adaptive Simultaneously Live Suspended Fibers (RAM-bounded, Zero Lost-Wakeup)

(import :std/sync/atomic
        :std/sync/fiber
        :std/actor
        :kontinuum-substrate/ffi
        :kontinuum-bench/common
        :kontinuum-bench/adaptive-scheduler
        :kontinuum-bench/smp-fork-baselines)
(export main)

(def proto:/kont-million-rpc "/tao3k/kontinuum/million-rpc/v1")

;;; -------------------------------------------------------------------------
;;; [1] Hardware-Adaptive Parallel COW Fibers (L2-Sized Waves, Per-Tenant Roots)
;;; -------------------------------------------------------------------------
(def (bench-adaptive-cow-fibers hw workers budget-ms)
  (let* ((max-p 64)
         (hist (make-proc-hist max-p))
         (per-wave (plan-l2-wave-size hw workers 256 128 1024))
         (arena (c-kont-arena-create (* workers 2048) 128))
         (roots (make-vector workers #f)))
    (let ri ((i 0))
      (when (fx< i workers)
        (let ((r (c-kont-seq-create arena 4)))
          (c-kont-seq-append-new-block r)
          (vector-set! roots i r))
        (ri (fx+ i 1))))
    ;; Calibrate 1-core COW fiber spawn + retain/release throughput (~15 ms)
    (let* ((probe-root (vector-ref roots 0))
           (rate-1c (calibrate-workload-rate
                     (lambda (n)
                       (run-fibers
                        (lambda ()
                          (with-nursery
                           (lambda (wn)
                             (let loop ((i 0))
                               (when (fx< i n)
                                 (fiber-spawn
                                  (lambda ()
                                    (let ((s (c-kont-seq-fork probe-root)))
                                      (c-kont-seq-release-all s)))
                                  wn)
                                 (loop (fx+ i 1)))))))
                        workers: 1))
                     512 65536))
           (align (* workers per-wave))
           (plan (plan-adaptive-units hw workers rate-1c 384
                                      budget-ms 4 (* workers per-wave 4) 4000000 align))
           (total-fibers (car plan))
           (waves-per-worker (max 1 (quotient total-fibers align)))
           (actual-total (* workers waves-per-worker per-wave))
           (done (make-atomic-fxbox 0))
           (gc0 (read-gc-stats))
           (t0 (now-s)))
      (run-fibers
       (lambda ()
         (with-nursery
          (lambda (top-n)
            (let ploop ((p 0))
              (when (fx< p workers)
                (let ((my-root (vector-ref roots p)))
                  (fiber-spawn
                   (lambda ()
                     (let wloop ((w 0))
                       (when (fx< w waves-per-worker)
                         (with-nursery
                          (lambda (wn)
                            (let floop ((i 0))
                              (when (fx< i per-wave)
                                (fiber-spawn
                                 (lambda ()
                                   (let* ((pid (current-proc-slot max-p))
                                          (seq (c-kont-seq-fork my-root)))
                                     (atomic-fxbox-fetch-add! (vector-ref hist pid) 1 (memory-order relaxed))
                                     (c-kont-seq-release-all seq)
                                     (atomic-fxbox-fetch-add! done 1 (memory-order relaxed))))
                                 wn)
                                (floop (fx+ i 1))))))
                         (wloop (fx+ w 1)))))
                   top-n))
                (ploop (fx+ p 1)))))))
       workers: workers)
      (let* ((elapsed (max 0.000001 (- (now-s) t0)))
             (gc1 (read-gc-stats))
             (completed (atomic-fxbox-ref done (memory-order acquire)))
             (active-p (proc-hist-count-active hist))
             (m-per-s (/ (/ (exact->inexact completed) 1000000.0) elapsed))
             (gc-ms (* (- (caddr gc1) (caddr gc0)) 1000.0))
             (nb-gc (- (cadddr gc1) (cadddr gc0)))
             (live-with-roots (c-kont-arena-live-blocks arena)))
        (let rf ((i 0)) (when (fx< i workers) (c-kont-seq-release-all (vector-ref roots i)) (rf (fx+ i 1))))
        (let ((live-after (c-kont-arena-live-blocks arena)))
          (c-kont-arena-destroy arena)
          (unless (and (fx= completed actual-total) (fx= live-with-roots workers) (fx= live-after 0))
            (error "Adaptive COW fibers invariant failed" completed actual-total live-with-roots live-after))
          (displayln "  [1] Adaptive Parallel COW Fibers (" completed " fibers, wave=" per-wave
                     " [L2-sized], " workers "c):")
          (displayln "      " (fmt-fixed m-per-s 3) " M fibers/s (" (fmt-fixed (* elapsed 1000.0) 1)
                     " ms, 1c-cal=" (fmt-fixed (/ rate-1c 1000000.0) 2) "M/s, active-os="
                     active-p "/" workers ", gc=" (fmt-fixed gc-ms 1) "ms/" nb-gc ", zero-leak=#t)"))))))

;;; -------------------------------------------------------------------------
;;; [3] Hardware-Adaptive Sharded Fiber -> Actor Messages (`->`)
;;; -------------------------------------------------------------------------
(def (run-actor-storm-once workers nactors msgs-per-actor)
  (let ((done-actors (make-atomic-fxbox 0)))
    (with-actor-nursery
     (lambda (an)
       (let ((actors (make-vector nactors #f)))
         (let sloop ((i 0))
           (when (fx< i nactors)
             (vector-set! actors i
               (nursery-spawn-actor/name an (list 'storm-actor i)
                 (lambda ()
                   (let recv ((cnt 0) (acc 0))
                     (if (fx< cnt msgs-per-actor)
                       (<- protocol: proto:/kont-million-rpc
                           (['tick v]
                            (recv (fx+ cnt 1) (fx+ acc v))))
                       (begin
                         (atomic-fxbox-fetch-add! done-actors 1 (memory-order release))
                         (<- protocol: proto:/kont-million-rpc
                             ('done (--> acc)))))))))
             (sloop (fx+ i 1))))
         (run-fibers
          (lambda ()
            (with-nursery
             (lambda (fn)
               (let floop ((i 0))
                 (when (fx< i nactors)
                   (let ((target (vector-ref actors i)))
                     (fiber-spawn
                      (lambda ()
                        (let send ((k 0))
                          (when (fx< k msgs-per-actor)
                            (-> target ['tick 1] proto:/kont-million-rpc)
                            (send (fx+ k 1))))
                        (let ((res (fiber-actor-call target 'done proto:/kont-million-rpc timeout: 30)))
                          (unless (fx= res msgs-per-actor)
                            (error "Actor storm message loss!" res msgs-per-actor))))
                      fn))
                   (floop (fx+ i 1)))))))
          workers: workers)
         (actor-nursery-cancel! an))))
    (unless (fx= (atomic-fxbox-ref done-actors (memory-order acquire)) nactors)
      (error "Actor storm incomplete"))))

(def (bench-adaptive-actor-storm hw workers budget-ms)
  (let* ((nactors (* workers 4))
         (rate-1c (calibrate-workload-rate
                   (lambda (n) (run-actor-storm-once 1 4 (max 64 (quotient n 4))))
                   2048 32768))
         ;; Use conservative 1x time estimate for Actor sends since upstream __thread-locals-mutex
         ;; serializes multi-core `->` sends (Section 31 Root Cause C).
         (plan (plan-adaptive-units hw 1 rate-1c 128
                                    budget-ms 2 (* nactors 500) 1000000 nactors))
         (total-msgs (car plan))
         (msgs-per-actor (max 250 (quotient total-msgs nactors)))
         (actual-msgs (* nactors msgs-per-actor))
         (gc0 (read-gc-stats))
         (t0 (now-s)))
    (run-actor-storm-once workers nactors msgs-per-actor)
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (gc1 (read-gc-stats))
           (kmsgs (/ (/ (exact->inexact actual-msgs) 1000.0) elapsed))
           (sys-ms (* (- (cadr gc1) (cadr gc0)) 1000.0))
           (gc-ms (* (- (caddr gc1) (caddr gc0)) 1000.0)))
      (displayln "  [3] Adaptive Parallel Fiber->Actor Messages (" actual-msgs " msgs, "
                 nactors " actors, " workers "c):")
      (displayln "      " (fmt-fixed kmsgs 1) " k msg/s (" (fmt-fixed (* elapsed 1000.0) 1)
                 " ms, 1c-cal=" (fmt-fixed (/ rate-1c 1000.0) 1) "k/s, sys=" (fmt-fixed sys-ms 1)
                 "ms, gc=" (fmt-fixed gc-ms 1) "ms, 0 lost)"))))

;;; -------------------------------------------------------------------------
;;; [4] Hardware-Adaptive Simultaneously Live Suspended Fibers (RAM-Bounded)
;;; -------------------------------------------------------------------------
(def (bench-adaptive-live-suspended hw workers budget-ms)
  (let* ((rate-1c (calibrate-workload-rate
                   (lambda (n)
                     (run-fibers
                      (lambda ()
                        (with-nursery
                         (lambda (wn)
                           (let loop ((i 0))
                             (when (fx< i n)
                               (fiber-spawn (lambda () (fiber-yield) (fiber-yield)) wn)
                               (loop (fx+ i 1)))))))
                      workers: 1))
                   512 16384))
         ;; Each live suspended fiber holds ~2.5 KB live continuation+heap state.
         ;; Bound single-nursery simultaneous live fibers to fit cleanly inside the
         ;; young-generation budget (<= 48,000 by default, overridable via KONTINUUM_MAX_LIVE_FIBERS
         ;; for explicit upstream Major-GC Remark stress testing).
         (env-max-live (getenv "KONTINUUM_MAX_LIVE_FIBERS" #f))
         (max-live (or (and env-max-live (string->number env-max-live)) 48000))
         (plan (plan-adaptive-units hw workers rate-1c 2560
                                    budget-ms 2 (* workers 2000) max-live workers))
         (total (car plan))
         (per-producer (max 500 (quotient total workers)))
         (actual-total (* workers per-producer))
         (yielded (make-atomic-fxbox 0))
         (resumed (make-atomic-fxbox 0))
         (gc0 (read-gc-stats))
         (t0 (now-s)))
    (run-fibers
     (lambda ()
       (with-nursery
        (lambda (top-n)
          (let ploop ((p 0))
            (when (fx< p workers)
              (fiber-spawn
               (lambda ()
                 (with-nursery
                  (lambda (n)
                    (let floop ((i 0))
                      (when (fx< i per-producer)
                        (fiber-spawn
                         (lambda ()
                           (atomic-fxbox-fetch-add! yielded 1 (memory-order relaxed))
                           (fiber-yield)
                           (fiber-yield)
                           (atomic-fxbox-fetch-add! resumed 1 (memory-order relaxed)))
                         n)
                        (floop (fx+ i 1)))))))
               top-n)
              (ploop (fx+ p 1)))))))
     workers: workers)
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (gc1 (read-gc-stats))
           (y (atomic-fxbox-ref yielded (memory-order acquire)))
           (r (atomic-fxbox-ref resumed (memory-order acquire)))
           (k-per-s (/ (/ (exact->inexact actual-total) 1000.0) elapsed))
           (gc-ms (* (- (caddr gc1) (caddr gc0)) 1000.0))
           (nb-gc (- (cadddr gc1) (cadddr gc0))))
      (unless (and (fx= y actual-total) (fx= r actual-total))
        (error "Adaptive live suspended fibers lost wakeup!" y r actual-total))
      (displayln "  [4] Adaptive Live Suspended Fibers (" actual-total " live, 2x yield, RAM-bounded <=2%):")
      (displayln "      " (fmt-fixed k-per-s 1) " k fibers/s (" (fmt-fixed (* elapsed 1000.0) 1)
                 " ms, 1c-cal=" (fmt-fixed (/ rate-1c 1000.0) 1) "k/s, gc="
                 (fmt-fixed gc-ms 1) "ms/" nb-gc ", lost-wakeups=0)"))))

(def (main . _args)
  (let* ((hw (probe-host-hardware))
         (vm-procs (hw-ref hw 'vm-procs))
         (env-w (getenv "KONTINUUM_WORKERS" #f))
         (env-b (getenv "KONTINUUM_BUDGET_MS" #f))
         (env-policy (getenv "KONTINUUM_CORE_POLICY" #f))
         (policy (if (and env-policy (string=? env-policy "full"))
                   'full-heterogeneous
                   'p-core-optimal))
         (workers (or (and env-w (string->number env-w))
                      (recommend-worker-tier hw vm-procs policy)))
         (budget-ms (or (and env-b (string->number env-b)) 450)))
    (displayln "=== Kontinuum Hardware-Adaptive True-SMP Fiber, Actor & Continuation Suite ===")
    (print-hardware-plan hw workers budget-ms)
    (bench-adaptive-cow-fibers hw workers budget-ms)
    (bench-multishot-cow-vs-baselines hw workers budget-ms)
    (bench-adaptive-actor-storm hw workers budget-ms)
    (bench-adaptive-live-suspended hw workers budget-ms)
    (displayln "=== HARDWARE-ADAPTIVE TRUE-SMP SUITE PASS ===")))

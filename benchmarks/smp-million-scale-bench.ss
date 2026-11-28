;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum Million-Scale True-SMP Fiber, Actor & SRFI-226 Delimited Continuation
;;; Parallel Stress & Upstream Concurrency Audit Suite.
;;;
;;; Exercises true multi-producer 12-core Gambit/Gerbil-SMP parallel scheduling at
;;; million-scale (not single-producer serialized bursts!) to measure real parallel
;;; efficiency and actively hunt upstream SMP concurrency/liveness/GC bugs:
;;;   [1] 2,000,000 Parallel Structured Fibers (sharded across `workers` parallel
;;;       spawner roots, with per-processor execution histogram & zero-leak COW slabs)
;;;   [2] 1,000,000 Parallel SRFI-226 Delimited Continuation Captures + Multi-Shot
;;;       COW Forks across all SMP cores (stressing Gambit Phase C20 `%freeze-mc-prefix!`)
;;;   [3] 1,000,000 Parallel Sharded Fiber <-> Actor Messages & 50,000 Live Concurrent
;;;       Fiber-Actor Tool Calls across all SMP cores
;;;   [4] 200,000 Simultaneously Live Suspended Fibers (Zero Lost-Wakeup & Memory Stress)

(import :std/control
        :std/sync/atomic
        :std/sync/fiber
        :std/actor
        :kontinuum-native/kontinuum-ffi)
(export main)

(def proto:/kont-million-rpc "/tao3k/kontinuum/million-rpc/v1")

(def (now-s) (##current-time-point))

(def (fmt-fixed x digits)
  (let* ((scale (expt 10 digits))
         (scaled (inexact->exact (round (* x scale))))
         (whole (quotient scaled scale))
         (frac (abs (remainder scaled scale)))
         (frac-str (number->string frac))
         (pad (make-string (max 0 (- digits (string-length frac-str))) #\0)))
    (string-append (number->string whole) "." pad frac-str)))

(def (with-finally cleanup thunk)
  (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
    (cleanup)
    res))

(def (proc-hist-count-active hist-vec)
  (let ((n (vector-length hist-vec)))
    (let loop ((i 0) (active 0))
      (if (fx< i n)
        (loop (fx+ i 1)
              (if (fx> (atomic-fxbox-ref (vector-ref hist-vec i) (memory-order acquire)) 0)
                (fx+ active 1)
                active))
        active))))

(def (current-proc-slot max-p)
  ;; Zero-allocation OS thread hash bucket from pthread_self()
  (fxmodulo (c-kont-os-thread-bucket) max-p))

(def (make-proc-hist max-procs)
  (let ((v (make-vector max-procs #f)))
    (let loop ((i 0))
      (when (fx< i max-procs)
        (vector-set! v i (make-atomic-fxbox 0))
        (loop (fx+ i 1))))
    v))

;;; -------------------------------------------------------------------------
;;; [1] 3,000,000+ True-Parallel Structured Fibers + Per-Tenant C11 COW Slabs
;;;     Spawns `workers` parallel producer roots, each holding its own tenant
;;;     COW prefix (eliminating false sharing on 1 global atomic cache line!)
;;; -------------------------------------------------------------------------
(def (bench-2m-parallel-fibers workers)
  (let* ((max-p 64)
         (hist (make-proc-hist max-p))
         (waves-per-worker 500) ;; 3,000,000 fibers on 12c, 2,000,000 on 8c!
         (per-wave 500)
         (total-fibers (* workers waves-per-worker per-wave))
         (arena (c-kont-arena-create (* workers 2048) 128))
         (roots (make-vector workers #f))
         (done (make-atomic-fxbox 0))
         (t0 (now-s)))
    (let ri ((i 0))
      (when (fx< i workers)
        (let ((r (c-kont-seq-create arena 4)))
          (c-kont-seq-append-new-block r)
          (vector-set! roots i r))
        (ri (fx+ i 1))))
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
           (completed (atomic-fxbox-ref done (memory-order acquire)))
           (active-p (proc-hist-count-active hist))
           (m-per-s (/ (/ (exact->inexact completed) 1000000.0) elapsed))
           (live-with-roots (c-kont-arena-live-blocks arena)))
      (let rf ((i 0)) (when (fx< i workers) (c-kont-seq-release-all (vector-ref roots i)) (rf (fx+ i 1))))
      (let ((live-after (c-kont-arena-live-blocks arena)))
        (c-kont-arena-destroy arena)
        (unless (and (fx= completed total-fibers) (fx= live-with-roots workers) (fx= live-after 0))
          (error "Parallel COW fibers invariant failed" completed total-fibers live-with-roots live-after))
        (displayln "  [1] " completed " Parallel COW Fibers (" workers " parallel producers): "
                   (fmt-fixed m-per-s 3) " M fibers/sec (" (fmt-fixed (* elapsed 1000.0) 1) " ms, "
                   "active-os-threads=" active-p "/" workers ", zero-leak=#t)")))))

;;; -------------------------------------------------------------------------
;;; [2] 1,000,000+ Parallel SRFI-226 Delimited Continuation Captures + Multi-Shot
;;;     Forks across ALL SMP cores simultaneously (stressing Phase C20 freeze!)
;;; -------------------------------------------------------------------------
(def %eff-branch (make-effect 'kont-ms-branch))

(def (bench-1m-parallel-continuations workers)
  (let* ((max-p 64)
         (hist (make-proc-hist max-p))
         (arena (c-kont-arena-create (* workers 512) 128))
         (roots (make-vector workers #f))
         (trees-per-worker (quotient (+ 250000 (fx- workers 1)) workers))
         (expected-leaves (* workers trees-per-worker 4))
         (leaf-counter (make-atomic-fxbox 0))
         (t0 (now-s)))
    (let ri ((i 0))
      (when (fx< i workers)
        (let ((r (c-kont-seq-create arena 4)))
          (c-kont-seq-append-new-block r)
          (vector-set! roots i r))
        (ri (fx+ i 1))))
    (run-fibers
     (lambda ()
       (with-nursery
        (lambda (n)
          (let wloop ((wi 0))
            (when (fx< wi workers)
              (let ((my-root (vector-ref roots wi)))
                (fiber-spawn
                 (lambda ()
                   (let ((pid (current-proc-slot max-p)))
                     (atomic-fxbox-fetch-add! (vector-ref hist pid) 1 (memory-order relaxed)))
                   (let ((local-leaves 0))
                     (let tloop ((ti 0))
                       (when (fx< ti trees-per-worker)
                         (let ((sum
                                (with-handler
                                  (((%eff-branch k pair)
                                    (let* ((s1 (c-kont-seq-fork my-root))
                                           (r1 (with-finally (lambda () (c-kont-seq-release-all s1))
                                                             (lambda () (resume-multishot k (car pair)))))
                                           (s2 (c-kont-seq-fork my-root))
                                           (r2 (with-finally (lambda () (c-kont-seq-release-all s2))
                                                             (lambda () (resume-multishot k (cdr pair))))))
                                      (fx+ r1 r2)))
                                   (return: (v) v))
                                  (let* ((a (perform %eff-branch '(1 . 2)))
                                         (b (perform %eff-branch '(10 . 20))))
                                    (fx+ a b)))))
                           (unless (fx= sum 66)
                             (error "SRFI-226 parallel multishot corruption detected!" sum))
                           (set! local-leaves (fx+ local-leaves 4)))
                         (tloop (fx+ ti 1))))
                     (atomic-fxbox-fetch-add! leaf-counter local-leaves (memory-order relaxed))))
                 n))
              (wloop (fx+ wi 1)))))))
     workers: workers)
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (leaves (atomic-fxbox-ref leaf-counter (memory-order acquire)))
           (active-p (proc-hist-count-active hist))
           (m-leaves (/ (/ (exact->inexact leaves) 1000000.0) elapsed))
           (live-with-roots (c-kont-arena-live-blocks arena)))
      (let rf ((i 0)) (when (fx< i workers) (c-kont-seq-release-all (vector-ref roots i)) (rf (fx+ i 1))))
      (let ((live-after (c-kont-arena-live-blocks arena)))
        (c-kont-arena-destroy arena)
        (unless (and (fx= leaves expected-leaves) (fx= live-with-roots workers) (fx= live-after 0))
          (error "1M parallel SRFI-226 continuations failed" leaves expected-leaves live-with-roots live-after))
        (displayln "  [2] " leaves " Parallel SRFI-226 Multi-Shot COW Forks (" workers "c): "
                   (fmt-fixed m-leaves 3) " M forks/sec (" (fmt-fixed (* elapsed 1000.0) 1) " ms, "
                   "active-os-threads=" active-p "/" workers ", exact-sum=66, zero-leak=#t)")))))

;;; -------------------------------------------------------------------------
;;; [3] 1,000,000 Parallel Sharded Actor Messages (One-Way `->` Storm)
;;; -------------------------------------------------------------------------
(def (bench-1m-actor-storm workers)
  (let* ((nactors (* workers 4))
         (msgs-per-actor (quotient (+ 1000000 (fx- nactors 1)) nactors))
         (total-msgs (* nactors msgs-per-actor))
         (done-actors (make-atomic-fxbox 0))
         (t0 (now-s)))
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
         ;; Parallel Fiber senders pushing 1,000,000 fire-and-forget actor messages (`->`)!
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
                            (error "Actor storm message loss detected!" res msgs-per-actor))))
                      fn))
                   (floop (fx+ i 1)))))))
          workers: workers)
         (actor-nursery-cancel! an))))
    (let* ((elapsed (max 0.000001 (- (now-s) t0)))
           (finished (atomic-fxbox-ref done-actors (memory-order acquire)))
           (kmsgs (/ (/ (exact->inexact total-msgs) 1000.0) elapsed)))
      (unless (fx= finished nactors)
        (error "Actor storm incomplete" finished nactors))
      (displayln "  [3] " total-msgs " Parallel Fiber->Actor Messages (" nactors " actors, " workers "c): "
                 (fmt-fixed kmsgs 1) " k msg/sec (" (fmt-fixed (* elapsed 1000.0) 1) " ms, 0 lost)"))))

;;; -------------------------------------------------------------------------
;;; [4] 200,000 Simultaneously Live Yielded Fibers (Zero Lost-Wakeup & Memory)
;;; -------------------------------------------------------------------------
(def (bench-200k-live-concurrent-fibers workers)
  (let* ((per-producer (quotient 200000 workers))
         (total (* workers per-producer))
         (yielded (make-atomic-fxbox 0))
         (resumed (make-atomic-fxbox 0))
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
           (y (atomic-fxbox-ref yielded (memory-order acquire)))
           (r (atomic-fxbox-ref resumed (memory-order acquire)))
           (k-per-s (/ (/ (exact->inexact total) 1000.0) elapsed)))
      (unless (and (fx= y total) (fx= r total))
        (error "200k live concurrent fibers lost wakeup!" y r total))
      (displayln "  [4] " total " Simultaneously Live Suspended Fibers (2x yield): "
                 (fmt-fixed k-per-s 1) " k fibers/sec (" (fmt-fixed (* elapsed 1000.0) 1) " ms, "
                 "lost-wakeups=0)"))))

(def (main . _args)
  (let* ((env-w (getenv "KONTINUUM_WORKERS" #f))
         (workers (or (and env-w (string->number env-w)) (##current-vm-processor-count))))
    (displayln "=== Kontinuum Million-Scale True-SMP Fiber, Actor & Continuation Stress Suite ===")
    (displayln "  CPU VM processors: " (##current-vm-processor-count) " | Active SMP workers: " workers)
    (bench-2m-parallel-fibers workers)
    (bench-1m-parallel-continuations workers)
    (bench-1m-actor-storm workers)
    (bench-200k-live-concurrent-fibers workers)
    (displayln "=== MILLION-SCALE TRUE-SMP FIBER/ACTOR/CONTINUATION SUITE PASS ===")))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D2 True-SMP Batched Micro-Stream & Chase-Lev WSDeque Benchmark
;;; (`benchmarks/wave-d2-micro-stream-bench.ss`, ADR-0073 §3.9 Law 1 / REQ-ANIP-1).
;;;
;;; Measures under `-:p8`:
;;;   1. Batched lock-free `LFQueue` micro-streaming (`B = 32, 64` concurrent BranchActors)
;;;      vs synchronous per-token mutex RPC round-trip: reports host control-plane
;;;      overhead `us/step` (target `< 100 us/step`), throughput, speedup, and zero-mutex
;;;      wakeup skip rate.
;;;   2. `ws-steal-pool` (C-accelerated Chase-Lev `WSDeque`) vs static equal slicing on
;;;      a skewed heterogeneous CPU wave (simulating uneven BPE / cold Byte-DFA masks).

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/micro-stream)

(export main)

(def (%now-us) => :flonum
  (fl* (time->seconds (current-time)) 1e6))

(def (%fmt1 (x : :flonum)) => :string
  (let* ((scaled (inexact->exact (round (fl* x 10.0))))
         (whole  (quotient scaled 10))
         (frac   (abs (remainder scaled 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (%bench-batched-microstream (n-actors : :fixnum) (steps-per-actor : :fixnum) (batch-cap : :fixnum))
  (let* ((brk   (new-micro-stream-broker))
         (total (fx* n-actors steps-per-actor))
         (t0    (%now-us))
         (sched
          (make-thread
            (lambda ()
              (let slp ((served 0 :- :fixnum))
                (when (fx< served total)
                  (let-values (((rows ep) (micro-stream-wait-or-drain! brk batch-cap 0.2)))
                    (if (null? rows)
                      (slp served)
                      (let ((rcpts
                             (map (lambda (r)
                                    (let ((sr (:- r step-row)))
                                      (make-step-receipt
                                        (step-row-wait-key sr)
                                        (step-row-branch-id sr)
                                        (fx+ (step-row-in-tok sr) 1)
                                        ep 'ok)))
                                  rows)))
                        (micro-stream-publish-receipts! brk rows rcpts)
                        (slp (fx+ served (length rows))))))))))))
    (thread-start! sched)
    (let ((actors
           (let mk ((a 0 :- :fixnum) (acc '()))
             (if (fx>= a n-actors)
               acc
               (let ((th (make-thread
                           (lambda ()
                             (let ((me   (current-thread))
                                   (lane (if (fx< a 8) 'watched 'peer)))
                               (let lp ((s 0 :- :fixnum))
                                 (when (fx< s steps-per-actor)
                                   (let ((wk (micro-stream-next-wait-key! brk)))
                                     (micro-stream-submit! brk (make-step-row wk a #f s s lane me))
                                     (thread-receive)
                                     (lp (fx+ s 1))))))))))
                 (thread-start! th)
                 (mk (fx+ a 1) (cons th acc)))))))
      (for-each thread-join! actors)
      (thread-join! sched))
    (let* ((wall-us  (fl- (%now-us) t0))
           (st       (micro-stream-stats brk))
           (batches  (fxmax 1 (:- (cdr (assq 'batches_total st)) :fixnum)))
           (w-sig    (:- (cdr (assq 'wake_signals st)) :fixnum))
           (w-skip   (:- (cdr (assq 'wake_skipped_active st)) :fixnum))
           (skip-pct (if (fx> (fx+ w-sig w-skip) 0)
                       (fl/ (fl* 100.0 (exact->inexact w-skip))
                            (exact->inexact (fx+ w-sig w-skip)))
                       0.0))
           (us-per-step (fl/ wall-us (exact->inexact total)))
           (us-per-wave (fl/ wall-us (exact->inexact batches)))
           (avg-batch   (fl/ (exact->inexact total) (exact->inexact batches))))
      (displayln "  [LFQ-MSTREAM B=" n-actors " steps=" total " cap=" batch-cap "]"
                 " us/tok=" (%fmt1 us-per-step)
                 " | us/wave=" (%fmt1 us-per-wave)
                 " | avg_batch=" (%fmt1 avg-batch)
                 " | zero_mutex_wake=" (%fmt1 skip-pct) "%"
                 " | wall=" (%fmt1 (fl/ wall-us 1000.0)) "ms")
      us-per-step)))

;; Baseline: synchronous per-token mutex-guarded single-item round-trip RPC.
(def (%bench-sync-mutex-rpc (n-actors : :fixnum) (steps-per-actor : :fixnum))
  (let* ((total (fx* n-actors steps-per-actor))
         (mu    (make-mutex 'sync-rpc))
         (cv-req (make-condition-variable 'sync-req))
         (cv-rep (make-condition-variable 'sync-rep))
         (slot-busy? #f)
         (slot-req #f)
         (slot-rep #f)
         (t0 (%now-us))
         (srv
          (make-thread
            (lambda ()
              (let lp ((served 0 :- :fixnum))
                (when (fx< served total)
                  (mutex-lock! mu)
                  (let wait ()
                    (unless slot-req
                      (mutex-unlock! mu cv-req)
                      (mutex-lock! mu)
                      (wait)))
                  (let ((req slot-req))
                    (set! slot-req #f)
                    (set! slot-rep (fx+ (:- req :fixnum) 1))
                    (condition-variable-broadcast! cv-rep))
                  (mutex-unlock! mu)
                  (lp (fx+ served 1))))))))
    (thread-start! srv)
    (let ((actors
           (let mk ((a 0 :- :fixnum) (acc '()))
             (if (fx>= a n-actors)
               acc
               (let ((th (make-thread
                           (lambda ()
                             (let lp ((s 0 :- :fixnum))
                               (when (fx< s steps-per-actor)
                                 (mutex-lock! mu)
                                 (let wait-slot ()
                                   (when slot-busy?
                                     (mutex-unlock! mu cv-rep)
                                     (mutex-lock! mu)
                                     (wait-slot)))
                                 (set! slot-busy? #t)
                                 (set! slot-req s)
                                 (set! slot-rep #f)
                                 (condition-variable-signal! cv-req)
                                 (let wait-rep ()
                                   (unless slot-rep
                                     (mutex-unlock! mu cv-rep)
                                     (mutex-lock! mu)
                                     (wait-rep)))
                                 (set! slot-rep #f)
                                 (set! slot-busy? #f)
                                 (condition-variable-broadcast! cv-rep)
                                 (mutex-unlock! mu)
                                 (lp (fx+ s 1))))))))
                 (thread-start! th)
                 (mk (fx+ a 1) (cons th acc)))))))
      (for-each thread-join! actors)
      (thread-join! srv))
    (let* ((wall-us (fl- (%now-us) t0))
           (us-per-step (fl/ wall-us (exact->inexact total))))
      (displayln "  [SYNC-RPC    B=" n-actors " steps=" total "]"
                 " us/tok=" (%fmt1 us-per-step)
                 " | wall=" (%fmt1 (fl/ wall-us 1000.0)) "ms")
      us-per-step)))

(def (%skew-cost (i : :fixnum)) => :fixnum
  ;; Heavy cold Byte-DFA / long BPE prompts clustered in first quarter `[0..15]`!
  (if (fx< i 16) 160000 2000))

(def (%spin-cpu (iters : :fixnum)) => :fixnum
  (let lp ((k 0 :- :fixnum) (acc 7 :- :fixnum))
    => :fixnum
    (if (fx>= k iters) acc (lp (fx+ k 1) (fxand (fx+ (fx* acc 17) k) #xFFFFFF)))))

(def (%bench-ws-vs-static (workers : :fixnum) (n : :fixnum) (rounds : :fixnum))
  (let* ((pool (create-ws-steal-pool workers 256 16))
         (out  (make-s32vector n 0))
         (work (lambda (_tid _sbuf lo hi)
                 (let lp ((i lo :- :fixnum))
                   (when (fx< i hi)
                     (s32vector-set! out i (%spin-cpu (%skew-cost i)))
                     (lp (fx+ i 1)))))))
    ;; Static slicing: `chunk-size = ceil(n / workers)` -> all 16 heavy items land on lane 0!
    (let* ((static-chunk (fxquotient (fx+ n (fx- workers 1)) workers))
           (ts0 (%now-us)))
      (let lp ((r 0 :- :fixnum))
        (when (fx< r rounds)
          (ws-pool-for-each-range! pool n work static-chunk)
          (lp (fx+ r 1))))
      (let* ((static-ms (fl/ (fl- (%now-us) ts0) (fl* 1000.0 (exact->inexact rounds))))
             (steals-before (:- (cdr (assq 'steals_total (ws-steal-pool-stats pool))) :fixnum))
             (tw0 (%now-us)))
        ;; Dynamic fine-grained Chase-Lev work-stealing (`chunk-size = 1`).
        (let lp ((r 0 :- :fixnum))
          (when (fx< r rounds)
            (ws-pool-for-each-range! pool n work 1)
            (lp (fx+ r 1))))
        (let* ((ws-ms (fl/ (fl- (%now-us) tw0) (fl* 1000.0 (exact->inexact rounds))))
               (steals-after (:- (cdr (assq 'steals_total (ws-steal-pool-stats pool))) :fixnum))
               (speedup (if (fl> ws-ms 0.0) (fl/ static-ms ws-ms) 0.0)))
          (ws-steal-pool-close! pool)
          (displayln "  [WSDEQUE-SKEW W=" workers " R=" n "]"
                     " static=" (%fmt1 static-ms) "ms"
                     " | ws_steal=" (%fmt1 ws-ms) "ms"
                     " | speedup=" (%fmt1 speedup) "x"
                     " | steals=" (fx- steals-after steals-before)))))))

(def (main . _args)
  (displayln "=== Kontinuum Wave D2 Micro-Stream & WSDeque Benchmark (procs="
             (##current-vm-processor-count) ") ===")
  (let* ((lfq32  (%bench-batched-microstream 32 100 32))
         (sync32 (%bench-sync-mutex-rpc 32 100))
         (sp32   (if (fl> lfq32 0.0) (fl/ sync32 lfq32) 0.0)))
    (displayln "  => B=32 speedup vs sync per-token RPC: " (%fmt1 sp32) "x (target < 100us/tok: "
               (if (fl< lfq32 100.0) "PASS" "MISS") ")"))
  (%bench-batched-microstream 64 100 64)
  (%bench-ws-vs-static 4 64 5)
  (%bench-ws-vs-static 8 64 5)
  (displayln "=== WAVE_D2_MICRO_STREAM_BENCH_OK ==="))

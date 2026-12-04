;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D4 True-SMP Streaming Tree-Race `<= 1` Token Cancel & CALM Quorum Benchmark
;;; (`benchmarks/wave-d4-streaming-race-bench.ss`, ADR-0073 §3.9 Law 3 / `REQ-ANIP-3`).

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/race-coordinator)

(export main)

(def (%now-ms) => :flonum
  (fl* (time->seconds (current-time)) 1000.0))

(def (%fmt1 (x : :flonum)) => :string
  (let* ((scaled (inexact->exact (round (fl* x 10.0))))
         (whole  (quotient scaled 10))
         (frac   (abs (remainder scaled 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (%wait-ms (ms : :real))
  (let ((mu (make-mutex 'd4-bw))
        (cv (make-condition-variable 'd4-bw-cv)))
    (mutex-lock! mu)
    (mutex-unlock! mu cv (/ (exact->inexact ms) 1000.0))))

(def (%bench-tree-race (k-shards : :fixnum) (budget : :fixnum) (win-step : :fixnum))
  (let* ((rf         (new-race-cancel-fence 64))
         (rid        (string-append "bench-r-" (number->string k-shards)))
         (ep         1)
         (tok-total  (make-fx-counter 0))
         (max-after  (make-fx-counter 0))
         (slabs-live (make-fx-counter 0))
         (cancel-ms  (box 0.0))
         (arb        (new-stream-race-arbiter rid ep k-shards
                       (lambda (_w _p)
                         (let ((tc0 (%now-ms)))
                           (race-cancel-with-epoch! rf rid ep)
                           (set-box! cancel-ms (fl- (%now-ms) tc0))))))
         (t0         (%now-ms))
         (ths
          (let mk ((i 0 :- :fixnum) (acc '()))
            (if (fx>= i k-shards)
              acc
              (let ((th (make-thread
                          (lambda ()
                            (let ((cbox (race-acquire-fence-box! rf rid))
                                  (after 0))
                              (fx-counter-add! slabs-live 4)
                              (unwind-protect
                                (let slp ((st 0 :- :fixnum))
                                  (unless (or (fx>= st budget)
                                              (race-box-cancelled-at-epoch? cbox ep))
                                    (let ((pre-c? (race-box-cancelled-at-epoch? cbox ep)))
                                      (%wait-ms (if (fx= i 0) 1.0 2.0))
                                      (fx-counter-add! tok-total 1)
                                      (when pre-c? (set! after (fx+ after 1)))
                                      (if (and (fx= i 0) (fx= st win-step))
                                        (stream-race-propose! arb i ep 'win)
                                        (slp (fx+ st 1))))))
                                (fx-counter-add! slabs-live -4))
                              (fx-counter-max! max-after after)
                              (stream-race-record-done! arb))))))
                (thread-start! th)
                (mk (fx+ i 1) (cons th acc)))))))
    (let-values (((_st widx _pl _wep) (stream-race-await-winner! arb 10.0)))
      (let ((win-ms (fl- (%now-ms) t0)))
        (stream-race-await-drained! arb)
        (for-each thread-join! ths)
        (let* ((emitted   (fx-counter-ref tok-total))
               (no-cancel (fx+ (fx+ win-step 1) (fx* (fx- k-shards 1) budget)))
               (saved-pct (fl/ (fl* 100.0 (exact->inexact (fxmax 0 (fx- no-cancel emitted))))
                               (exact->inexact (fxmax 1 no-cancel)))))
          (unless (and (fx= widx 0)
                       (fx= (fx-counter-ref slabs-live) 0)
                       (fx<= (fx-counter-ref max-after) 1))
            (error "tree-race bench invariant failure"))
          (displayln "  [STREAM-RACE K=" k-shards " budget=" budget "]"
                     " win=" (%fmt1 win-ms) "ms"
                     " | cancel_bcast=" (%fmt1 (fl* (:- (unbox cancel-ms) :flonum) 1000.0)) "us"
                     " | emitted=" emitted "/" no-cancel
                     " | saved=" (%fmt1 saved-pct) "%"
                     " | max_lag=" (fx-counter-ref max-after)
                     " | leaked_slabs=" (fx-counter-ref slabs-live)))))))

(def (%bench-calm-quorum (label : :string) (k : :fixnum) (delays-ms : :list))
  (let* ((mk-jobs
          (lambda ()
            (let lp ((ds delays-ms) (i 0) (acc '()))
              (if (null? ds)
                (reverse acc)
                (let ((d (:- (car ds) :fixnum)) (id i))
                  (lp (cdr ds) (fx+ i 1)
                      (cons (cons id (lambda (cbox)
                                       (let wlp ((rem d))
                                         (when (and (fx> rem 0) (fx= (fx-counter-ref cbox) 0))
                                           (%wait-ms (fxmin 4 rem))
                                           (wlp (fx- rem 4))))
                                       id))
                            acc)))))))
         (tm0 (%now-ms)))
    (let-values (((st-m _rm _cm join-m _stm) (calm-quorum-run! k #t (mk-jobs) 5.0)))
      (let ((mono-ms (fl- (%now-ms) tm0)))
        (join-m)
        (let ((tb0 (%now-ms)))
          (let-values (((st-b _rb _cb join-b _stb) (calm-quorum-run! k #f (mk-jobs) 5.0)))
            (let* ((full-ms (fl- (%now-ms) tb0))
                   (saved   (flmax 0.0 (fl- full-ms mono-ms)))
                   (sp      (if (fl> mono-ms 0.0) (fl/ full-ms mono-ms) 0.0)))
              (join-b)
              (unless (and (eq? st-m 'quorum-met) (eq? st-b 'quorum-met))
                (error "calm bench failed"))
              (displayln "  [CALM " label "] monotone_wake=" (%fmt1 mono-ms) "ms"
                         " | full_barrier=" (%fmt1 full-ms) "ms"
                         " | tail_saved=" (%fmt1 saved) "ms"
                         " | speedup=" (%fmt1 sp) "x"))))))))

(def (main . _args)
  (displayln "=== Kontinuum Wave D4 Streaming Tree-Race & CALM Benchmark (procs="
             (##current-vm-processor-count) ") ===")
  (%bench-tree-race 8 64 3)
  (%bench-tree-race 16 64 3)
  (%bench-calm-quorum "2-of-3 (4,8,80ms)" 2 '(4 8 80))
  (%bench-calm-quorum "3-of-5 (4,6,8,60,90ms)" 3 '(4 6 8 60 90))
  (displayln "=== WAVE_D4_STREAMING_RACE_BENCH_OK ==="))

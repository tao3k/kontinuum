;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D1 True-SMP Actor Watch-Index & O(1) Epoch Benchmark
;;; (`benchmarks/continuation-actor-watch-bench.ss`, ADR-0073 §3.9 Law 4 & REQ-ANIP-7).
;;;
;;; Measures under `-:p8`:
;;;   1. `registry-invalidate-facts-fast!` (`O(|lost| + |cone| + |opaque|)`) vs
;;;      full-scan `registry-invalidate-facts!` (`return-immune-ids? = #t`, `O(N)`)
;;;      at `N = 10,000` and `N = 50,000` parked continuations (`K = 4` affected).
;;;   2. Wait-free `registry-min-parked-epoch` and `registry-watches-fact?` miss (ns/call).
;;;   3. Tri-state QSBR lease `detach` + `reattach` throughput (ns/pair).
;;;   4. Live `M = 4,000` concurrent Gambit green-thread Actors (`WATCH-ONLY` +
;;;      zero-hop `make-mailbox-wake-fn` push delivery; `4` hit, `3,996` immune).

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry)

(export main)

(def (%now-us) => :flonum
  (fl* (time->seconds (current-time)) 1e6))

(def (%mk-demand-1 (key : :string)) => frame-demand-descriptor
  (make-frame-demand-descriptor
    (list key) #f 0 0 0 "bench" 1 '() (list (cons key 8))))

(def (%fmt1 (x : :flonum)) => :string
  (let* ((scaled (inexact->exact (round (fl* x 10.0))))
         (whole  (quotient scaled 10))
         (frac   (abs (remainder scaled 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (%bench-scale (n : :fixnum) (k-hot : :fixnum) (trials : :fixnum))
  (let* ((reg (make-parked-continuation-registry))
         (ids (make-vector n 0))
         (hot-wakes (make-fx-counter 0))
         (imm-wakes (make-fx-counter 0))
         (sf (lambda () +CONT-STATE-PENDING+))
         (iv (lambda () #t))
         (af (lambda () #f))
         (t0 (%now-us)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let* ((hot? (fx< i k-hot))
               (key  (if hot? "HOT-FACT" (string-append "F-" (number->string i))))
               (ep   (fx+ 100 (fxand i 1023)))
               (wfn  (if hot?
                       (lambda (_) (fx-counter-add! hot-wakes 1))
                       (lambda (_) (fx-counter-add! imm-wakes 1))))
               (e    (registry-register! reg i ep (%mk-demand-1 key) sf iv af 0 3 -1 wfn #t)))
          (vector-set! ids i (parked-cont-entry-id e))
          (lp (fx+ i 1)))))
    (let* ((reg-ms (fl/ (fl- (%now-us) t0) 1000.0))
           ;; Fast inverted push invalidation (`O(|lost| + |cone| + |opaque|)`).
           (tf0 (%now-us)))
      (let lp ((t 0 :- :fixnum))
        (when (fx< t trials)
          (let-values (((decs imm _m) (registry-invalidate-facts-fast! reg '("HOT-FACT"))))
            (unless (and (fx= (length decs) k-hot) (fx= imm (fx- n k-hot)))
              (error "fast invalidation mismatch" (length decs) imm)))
          (lp (fx+ t 1))))
      (let* ((fast-us (fl/ (fl- (%now-us) tf0) (exact->inexact trials)))
             ;; Baseline O(N) scan (`return-immune-ids? = #t`).
             (scan-trials 5)
             (ts0 (%now-us)))
        (let lp ((t 0 :- :fixnum))
          (when (fx< t scan-trials)
            (let-values (((decs imm _m) (registry-invalidate-facts! reg '("HOT-FACT"))))
              (unless (and (fx= (length decs) k-hot) (fx= (length imm) (fx- n k-hot)))
                (error "full scan mismatch" (length decs) (length imm))))
            (lp (fx+ t 1))))
        (let* ((scan-us (fl/ (fl- (%now-us) ts0) (exact->inexact scan-trials)))
               (speedup (if (fl> fast-us 0.0) (fl/ scan-us fast-us) 0.0))
               ;; Wait-free O(1) `registry-min-parked-epoch` (100k calls).
               (ep-iters 100000)
               (te0 (%now-us))
               (ep-sink 0))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i ep-iters)
              (set! ep-sink (:- (registry-min-parked-epoch reg) :fixnum))
              (lp (fx+ i 1))))
          (let* ((ep-ns (fl/ (fl* (fl- (%now-us) te0) 1000.0) (exact->inexact ep-iters)))
                 ;; Wait-free miss probe (100k calls).
                 (tm0 (%now-us))
                 (miss-hits 0))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i ep-iters)
                (when (registry-watches-fact? reg "UNWATCHED-KEY")
                  (set! miss-hits (fx+ miss-hits 1)))
                (lp (fx+ i 1))))
            (let* ((miss-ns (fl/ (fl* (fl- (%now-us) tm0) 1000.0) (exact->inexact ep-iters)))
                   ;; Tri-state lease detach+reattach pair latency (10k pairs).
                   (lease-iters 10000)
                   (id0 (vector-ref ids 0))
                   (tl0 (%now-us)))
              (let lp ((i 0 :- :fixnum))
                (when (fx< i lease-iters)
                  (registry-detach-epoch-pin! reg id0)
                  (registry-reattach-epoch-pin! reg id0 200)
                  (lp (fx+ i 1))))
              (let ((lease-ns (fl/ (fl* (fl- (%now-us) tl0) 1000.0) (exact->inexact lease-iters))))
                ;; Clean teardown.
                (let lp ((i 0 :- :fixnum))
                  (when (fx< i n)
                    (registry-unregister! reg (vector-ref ids i))
                    (lp (fx+ i 1))))
                (let ((st (registry-stats reg)))
                  (unless (and (fx= (registry-live-count reg) 0)
                               (fx= (cdr (assq 'watch_keys_count st)) 0)
                               (fx= (fx-counter-ref hot-wakes) k-hot)
                               (fx= (fx-counter-ref imm-wakes) 0)
                               (fx= miss-hits 0)
                               (fx= ep-sink 100))
                    (error "post-bench invariant failure" st))
                  (displayln "  [N=" n " K=" k-hot "] reg=" (%fmt1 reg-ms) "ms"
                             " | fast_inv=" (%fmt1 fast-us) "us"
                             " | full_scan=" (%fmt1 scan-us) "us"
                             " | speedup=" (%fmt1 speedup) "x"
                             " | min_ep=" (%fmt1 ep-ns) "ns"
                             " | miss_probe=" (%fmt1 miss-ns) "ns"
                             " | lease_pair=" (%fmt1 lease-ns) "ns"
                             " | hot_wakes=" (fx-counter-ref hot-wakes)
                             " | imm_wakes=" (fx-counter-ref imm-wakes)))))))))))

(def (%bench-live-actors (m : :fixnum) (k-hot : :fixnum))
  (let* ((reg       (make-parked-continuation-registry))
         (ready     (make-fx-counter 0))
         (woken-hot (make-fx-counter 0))
         (woken-imm (make-fx-counter 0))
         (threads   (make-vector m #f))
         (sf        (lambda () +CONT-STATE-PENDING+))
         (iv        (lambda () #t))
         (af        (lambda () #f))
         (ts0       (%now-us)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i m)
        (let* ((hot? (fx< i k-hot))
               (key  (if hot? "ACTOR-HOT" (string-append "A-" (number->string i))))
               (th   (make-thread
                       (lambda ()
                         (let ((e (registry-register!
                                    reg i 1 (%mk-demand-1 key) sf iv af 0 3 -1
                                    (make-mailbox-wake-fn (current-thread))
                                    #f)))
                           (fx-counter-add! ready 1)
                           (let ((msg (thread-receive)))
                             (when (and (pair? msg) (eq? (car msg) 'kont-fact-invalidated))
                               (if hot?
                                 (fx-counter-add! woken-hot 1)
                                 (fx-counter-add! woken-imm 1))))
                           (registry-unregister! reg (parked-cont-entry-id e)))))))
          (vector-set! threads i th)
          (thread-start! th)
          (lp (fx+ i 1)))))
    (let wait-r ()
      (when (fx< (fx-counter-ref ready) m)
        (thread-yield!) (wait-r)))
    (let ((spawn-ms (fl/ (fl- (%now-us) ts0) 1000.0))
          (tw0 (%now-us)))
      (let-values (((decs imm _m) (registry-invalidate-facts-fast! reg '("ACTOR-HOT"))))
        (let wait-w ()
          (when (fx< (fx-counter-ref woken-hot) k-hot)
            (thread-yield!) (wait-w)))
        (let ((e2e-us (fl- (%now-us) tw0)))
          (let stop-lp ((i k-hot :- :fixnum))
            (when (fx< i m)
              (thread-send (vector-ref threads i) 'stop)
              (stop-lp (fx+ i 1))))
          (let join-lp ((i 0 :- :fixnum))
            (when (fx< i m)
              (thread-join! (vector-ref threads i))
              (join-lp (fx+ i 1))))
          (unless (and (fx= (length decs) k-hot)
                       (fx= imm (fx- m k-hot))
                       (fx= (fx-counter-ref woken-hot) k-hot)
                       (fx= (fx-counter-ref woken-imm) 0)
                       (fx= (registry-live-count reg) 0))
            (error "live actor bench mismatch"))
          (displayln "  [LIVE-ACTORS M=" m " K=" k-hot "] spawn+park=" (%fmt1 spawn-ms) "ms"
                     " | push_e2e_wake=" (%fmt1 e2e-us) "us"
                     " | woken=" (fx-counter-ref woken-hot) "/" k-hot
                     " | imm_msgs=" (fx-counter-ref woken-imm)
                     " | live_after=" (registry-live-count reg)))))))

(def (main . _args)
  (displayln "=== Kontinuum Wave D1 Actor Watch-Index Benchmark (procs="
             (##current-vm-processor-count) ") ===")
  (%bench-scale 10000 4 50)
  (%bench-scale 50000 4 50)
  (%bench-live-actors 4000 4)
  (displayln "=== WAVE_D1_ACTOR_WATCH_BENCH_OK ==="))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/adaptive_supervised_actor_spec.qnt` directly to REAL
;;; production Gerbil modules:
;;;   - `runtime/concurrency/features/adaptive-actor-plan/plan.ss`
;;;   - `runtime/concurrency/features/adaptive-actor-supervisor/actor-types.ss`
;;;   - `runtime/concurrency/features/adaptive-actor-supervisor/supervisor.ss`
;;;   - `runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime.ss`
;;;
;;; Replays every Quint-generated ITF trace (`--batch-traces` ready) against a
;;; live `adaptive-actor-supervisor`, verifying exact hardware-adaptive plan
;;; generation monotonicity, restart-window escalation, `one-for-one` /
;;; `rest-for-one` isolation, and credit conservation; plus runs boundary &
;;; multi-thread concurrency probes emitting `[REFUTE-PROBE]` attestations.

(import (only-in :std/encoding/json/util read-json json->alist)
        :std/actor
        :std/control
        :std/misc/ports
        :std/sync/atomic
        :std/sync/completion
        :gerbil/runtime/thread
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime)

(include "itf-harness.ss")

(def (make-trace-supervisor strat)
  (start-adaptive-actor-supervisor!
    hardware-sample: (make-adaptive-hardware-sample 2 2 4 4096 16384 4096 64 0)
    strategy: strat
    max-restarts: 3
    restart-window-ms: 60000))

(def (replay-itf-trace! path)
  (let* ((states    (read-itf-states path))
         (sup       (make-trace-supervisor 'one-for-one))
         (prev-p    0)
         (prev-gen  1)
         (prev-rst  0)
         (prev-win  0)
         (prev-esc  #f)
         (prev-strat "one_for_one")
         (prev-comp 0))
    (unwind-protect
      (let loop ((xs states) (idx 0))
        (unless (null? xs)
          (let* ((st      (car xs))
                 (q-p     (jint (jref st "pressureLevel")))
                 (q-gen   (jint (jref st "planGen")))
                 (q-rst   (jint (jref st "totalRestarts")))
                 (q-win   (length (jlist (jref st "restartTimestamps"))))
                 (q-esc   (if (jref st "escalated") #t #f))
                 (q-strat (or (jref st "strategy") "one_for_one"))
                 (q-comp  (jint (jref st "totalCompleted")))
                 (q-inf   (jint (jref st "totalInflight"))))
            ;; Switch supervision strategy when Quint transitions at quiescent inflight=0
            (when (and (not (equal? q-strat prev-strat)) (not prev-esc))
              (stop-adaptive-actor-supervisor! sup)
              (set! sup (make-trace-supervisor
                          (if (equal? q-strat "rest_for_one") 'rest-for-one 'one-for-one)))
              (set! prev-gen 1)
              (set! prev-rst 0)
              (set! prev-win 0)
              (set! prev-p 0))
            ;; Hardware pressure rescale -> verify plan.gen increments strictly & shard count scales
            (when (> q-gen prev-gen)
              (let* ((before-gen (adaptive-actor-plan-gen (adaptive-actor-supervisor-plan sup)))
                     (pl (adaptive-actor-reconfigure-from-metrics! sup 2 2 4096 4096 q-p)))
                (assert-eq! (list 'plan-gen-inc idx) (adaptive-actor-plan-gen pl) (+ before-gen 1))
                (assert-eq! (list 'plan-pressure idx) (adaptive-actor-plan-pressure-level pl) q-p)
                (assert-true! (list 'plan-shards-pos idx) (>= (adaptive-actor-plan-shard-count pl) 1))))
            ;; Shard restart or fail-closed escalation -> drive real supervision budget
            (when (or (> q-rst prev-rst) (and q-esc (not prev-esc)))
              ;; If Quint's logical sliding window expired older timestamps, refresh the
              ;; wall-clock supervisor window so logical & real restart budgets stay aligned.
              (when (and (not q-esc) (<= q-win prev-win))
                (stop-adaptive-actor-supervisor! sup)
                (set! sup (make-trace-supervisor
                            (if (equal? q-strat "rest_for_one") 'rest-for-one 'one-for-one))))
              (let ((dec (adaptive-actor-trigger-shard-fault! sup 0 'itf-fault)))
                (if q-esc
                  (begin
                    ;; Drain remaining budget if needed so real supervisor enters escalated state
                    (let drain-esc ((k 0))
                      (when (and (< k 5) (not (adaptive-actor-supervisor-escalated? sup)))
                        (adaptive-actor-trigger-shard-fault! sup 0 'itf-storm)
                        (drain-esc (+ k 1))))
                    (assert-eq! (list 'sup-escalated idx) (adaptive-actor-supervisor-escalated? sup) #t)
                    ;; Post-escalation call MUST shed fail-closed with zero leaked credit
                    (let ((sh (adaptive-actor-dispatch-call! sup (lambda () 'never))))
                      (assert-eq! (list 'post-esc-shed idx) (actor-backpressure-shed? sh) #t)
                      (assert-eq! (list 'post-esc-reason idx) (actor-backpressure-shed-reason sh) 'escalated)))
                  (assert-eq! (list 'sup-restarted idx) dec 'restarted))))
            ;; Completed RPC -> execute live dispatch-call and verify exact inflight return to 0
            (when (and (> q-comp prev-comp) (not (adaptive-actor-supervisor-escalated? sup)))
              (let ((res (adaptive-actor-dispatch-call! sup (lambda () (+ idx 100)))))
                (assert-eq! (list 'rpc-ok idx) res (+ idx 100))
                (assert-eq! (list 'rpc-credit-zero idx) (adaptive-actor-supervisor-inflight sup) 0)))
            (assert-true! (list 'q-inflight-nonneg idx) (>= q-inf 0))
            (set! prev-p q-p)
            (set! prev-gen q-gen)
            (set! prev-rst q-rst)
            (set! prev-win q-win)
            (set! prev-esc q-esc)
            (set! prev-strat q-strat)
            (set! prev-comp q-comp)
            (loop (cdr xs) (+ idx 1)))))
      (stop-adaptive-actor-supervisor! sup))))

(def (run-adversarial-probes!)
  ;; Probe 1 (boundary): hardware sizing laws, serving-runtime burst actor, effects, batch/cast/nursery
  (reset-adaptive-actor-telemetry!)
  (let* ((p0 (compute-adaptive-actor-plan 4 4 8192 8192 0))
         (p1 (compute-adaptive-actor-plan 4 4 8192 8192 1))
         (p2 (compute-adaptive-actor-plan 4 4 8192 8192 2))
         (ph (compute-adaptive-actor-plan 4 4 8192 8192 0 tier: 'full-heterogeneous)))
    (assert-true! 'shards-antitone
      (and (>= (adaptive-actor-plan-shard-count p0) (adaptive-actor-plan-shard-count p1))
           (>= (adaptive-actor-plan-shard-count p1) (adaptive-actor-plan-shard-count p2))))
    (assert-true! 'mb-antitone
      (and (>= (adaptive-actor-plan-mailbox-capacity p0) (adaptive-actor-plan-mailbox-capacity p1))
           (>= (adaptive-actor-plan-mailbox-capacity p1) (adaptive-actor-plan-mailbox-capacity p2))))
    (assert-true! 'het-more-cores (> (adaptive-actor-plan-active-cores ph) (adaptive-actor-plan-active-cores p0)))
    (assert-eq! 'max-inf-exact (adaptive-actor-plan-max-inflight p0)
                (* (adaptive-actor-plan-shard-count p0) (adaptive-actor-plan-mailbox-capacity p0)))
    (assert-eq! 'wave-size-exact (adaptive-actor-plan-wave-size p0) 256)
    (assert-eq! 'plan-avail-mib-preserved (adaptive-actor-plan-avail-mib p0) 8192)
    (let ((p-lowq (compute-adaptive-actor-plan 4 4 8192 64 2)))
      (assert-true! 'plan-min-quantum-floor (>= (adaptive-actor-plan-reduction-quantum p-lowq) 16)))
    (let ((hw (probe-adaptive-actor-hardware)))
      (assert-true! 'hw-cache-line-bounded
        (and (>= (adaptive-hardware-sample-cacheline-bytes hw) 64)
             (< (adaptive-hardware-sample-cacheline-bytes hw) 256)))
      (when (> (adaptive-hardware-sample-total-cores hw) (adaptive-hardware-sample-pcores hw))
        (assert-true! 'hw-ecores-positive (> (adaptive-hardware-sample-ecores hw) 0))))
    (assert-true! 'plan-alist (pair? (adaptive-actor-plan->alist p0)))
    (assert-true! 'plan-iface (and (make-adaptive-actor-plan-iface) #t)))
  ;; Coordinator / distiller sizing antitonicity, memory-bound clamp & serving-mesh resolver
  (let ((c0 (compute-adaptive-coordinator-shards 8 8192 0 64))
        (c5 (compute-adaptive-coordinator-shards 8 8192 50 64))
        (c7 (compute-adaptive-coordinator-shards 8 8192 75 64))
        (c9 (compute-adaptive-coordinator-shards 8 8192 90 64))
        (d0 (compute-adaptive-distiller-shards 8 8192 0 64)))
    (assert-true! 'coord-antitone (and (>= c0 c5) (>= c5 c7) (>= c7 c9) (>= c9 1)))
    (assert-true! 'dist-bound (and (>= d0 1) (<= d0 c0)))
    (assert-eq! 'coord-mem-bound (compute-adaptive-coordinator-shards 8 256 0 64) 1)
    (let-values (((nc nd _hw)
                  (resolve-adaptive-serving-mesh-shards
                    ServingSupervisorPolicy.
                    (make-adaptive-hardware-sample 4 4 8 4096 16384 4096 64 0)))
                 ((nc1 _nd1 _hw1)
                  (resolve-adaptive-serving-mesh-shards
                    ServingSupervisorPolicy.
                    (make-adaptive-hardware-sample 1 0 1 4096 16384 4096 64 0))))
      (assert-true! 'resolve-mesh-avail-not-crushed (and (>= nc 2) (>= nd 1)))
      (assert-eq! 'resolve-mesh-1core-min-clamp nc1 1)))
  (let* ((seen  (make-atomic-fxbox 0))
         (gate  (make-completion 'burst-gate))
         (armed (make-completion 'burst-armed))
         (done  (make-completion 'burst-done))
         (ba    (spawn-event-burst-actor!
                  'itf-burst-actor
                  (lambda (m)
                    (when (eq? m 'm1)
                      (completion-try-post! armed #t)
                      (completion-wait! gate))
                    (when (= (atomic-fxbox-fetch-add! seen 1 (memory-order acquire-release)) 2)
                      (completion-try-post! done #t)))
                  burst-limit: 4)))
    (thread-send-fast! (event-burst-actor-thread ba) 'm1)
    (completion-wait! armed)
    (thread-send-fast! (event-burst-actor-thread ba) 'm2)
    (thread-send-fast! (event-burst-actor-thread ba) 'm3)
    (completion-try-post! gate #t)
    (completion-wait! done)
    (stop-event-burst-actor! ba)
    (stop-event-burst-actor! ba)
    (assert-eq! 'burst-processed (atomic-fxbox-ref seen (memory-order acquire)) 3)
    (assert-eq! 'burst-single-batch (atomic-fxbox-ref (event-burst-actor-bursts ba) (memory-order acquire)) 1))
  ;; Live supervisor: batch, task with effects, cast, nursery fanout, fault isolation, rest-for-one
  (let ((sup (make-trace-supervisor 'rest-for-one)))
    (unwind-protect
      (begin
        (assert-eq! 'batch-res
          (vector->list (adaptive-actor-dispatch-batch! sup (list (lambda () 10) (lambda () 20) (lambda () 30))))
          '(10 20 30))
        ;; Exercise `fx-actor-telemetry` in BOTH isolated task handler (`actor-types.ss`)
        ;; and shard-persistent handler (`supervisor.ss`), plus backpressure reroute & shard epoch bump!
        (let ((before-c (cdr (assq 'casts-admitted (adaptive-actor-telemetry-snapshot))))
              (before-r (cdr (assq 'bp-reroutes (adaptive-actor-telemetry-snapshot)))))
          (assert-eq! 'task-effect-res
            (adaptive-actor-dispatch-task! sup
              (lambda ()
                (let ((r (actor-reduce-step! 2)))
                  (assert-eq! 'quantum-not-clamped-to-one r 'ok)
                  (perform fx-actor-telemetry 2 7)
                  'task-ok)))
            'task-ok)
          (assert-eq! 'call-effect-telemetry
            (adaptive-actor-dispatch-call! sup
              (lambda ()
                (let ((r1 (actor-reduce-step! 2))
                      (r2 (actor-reduce-step! 1000000)))
                  (assert-eq! 'shard-reduce-ok r1 'ok)
                  (assert-eq! 'shard-reduce-yield r2 'yielded)
                  (perform fx-actor-telemetry 6 3)
                  'call-tel-ok)))
            'call-tel-ok)
          (let ((snap (adaptive-actor-telemetry-snapshot)))
            (assert-eq! 'task-tel-delta (- (cdr (assq 'casts-admitted snap)) before-c) 7)
            (assert-eq! 'shard-tel-delta (- (cdr (assq 'bp-reroutes snap)) before-r) 3)))
        ;; Exercise backpressure reroute + yield-and-retry handlers, quantum reset & rpc-yield (`actor-types.ss`)
        (let* ((before-rr (adaptive-actor-supervisor-reroutes-total sup))
               (act (with-adaptive-actor-backpressure-handler sup
                      (lambda () (perform fx-actor-backpressure 0 8 8 0)))))
          (assert-true! 'bp-reroute-pair (and (pair? act) (eq? (car act) 'reroute) (not (= (cdr act) 0))))
          (assert-eq! 'bp-reroute-count (adaptive-actor-supervisor-reroutes-total sup) (+ before-rr 1)))
        (let ((red-seq (with-adaptive-actor-effects sup
                         (lambda ()
                           (list (actor-reduce-step! 1)
                                 (actor-reduce-step! 1)
                                 (actor-reduce-step! 1)))
                         quantum: 2)))
          (assert-eq! 'reduce-quantum-reset red-seq '(ok yielded ok)))
        (let ((y0 (cdr (assq 'yields-total (adaptive-actor-supervisor-stats sup)))))
          (with-catch void
            (lambda ()
              (with-adaptive-actor-effects sup
                (lambda () (perform fx-actor-rpc #f 'ping "p" 0.01))
                quantum: 1)))
          (assert-true! 'rpc-effect-yields (> (cdr (assq 'yields-total (adaptive-actor-supervisor-stats sup))) y0)))
        (let ((sup-yr (start-adaptive-actor-supervisor!
                        hardware-sample: (make-adaptive-hardware-sample 2 2 4 4096 16384 4096 64 0)
                        overload-policy: 'yield-and-retry)))
          (unwind-protect
            (let ((r0 (with-adaptive-actor-backpressure-handler sup-yr
                        (lambda () (perform fx-actor-backpressure 0 8 8 0))))
                  (r4 (with-adaptive-actor-backpressure-handler sup-yr
                        (lambda () (perform fx-actor-backpressure 0 8 8 4)))))
              (assert-eq! 'bp-yield-retry-ok r0 '(retry . 0))
              (assert-eq! 'bp-yield-retry-shed (actor-backpressure-shed? r4) #t))
            (stop-adaptive-actor-supervisor! sup-yr)))
        ;; Power-of-two-choices shard picker MUST distribute across >1 shard thread when `nsh > 1`
        (let* ((ths (vector->list
                      (adaptive-actor-dispatch-batch!
                        sup
                        (let mk ((k 0) (acc '()))
                          (if (>= k 16) acc (mk (+ k 1) (cons (lambda () (current-thread)) acc)))))))
               (uniq (let lp ((xs ths) (u '()))
                       (cond ((null? xs) u)
                             ((memq (car xs) u) (lp (cdr xs) u))
                             (else (lp (cdr xs) (cons (car xs) u)))))))
          (assert-true! 'p2c-uses-multiple-shards (>= (length uniq) 2)))
        (let ((cast-c (make-completion 'cast-ok)))
          (assert-eq! 'cast-ok
            (adaptive-actor-dispatch-cast! sup (lambda () (completion-try-post! cast-c 'done)))
            #t)
          (assert-eq! 'cast-ran (completion-wait! cast-c) 'done))
        (assert-eq! 'nursery-res
          (vector->list (adaptive-actor-nursery-fanout! sup '(1 2 3) (lambda (x) (* x 2))))
          '(2 4 6))
        ;; Fault isolation on call returns actor-fault-reply, bumps faulted shard epoch & preserves zero leaked credit
        (let* ((eps-before (cdr (assq 'shard-epochs (adaptive-actor-supervisor-stats sup))))
               (fr         (adaptive-actor-dispatch-call! sup (lambda () (error "shard-boom")))))
          (assert-eq! 'fault-reply? (actor-fault-reply? fr) #t)
          (assert-eq! 'inflight-after-fault (adaptive-actor-supervisor-inflight sup) 0)
          (let* ((fid   (actor-fault-reply-shard-index fr))
                 (ep0   (list-ref eps-before fid))
                 (ep-after
                   (let spin ((k 0))
                     (let ((cur (list-ref (cdr (assq 'shard-epochs (adaptive-actor-supervisor-stats sup))) fid)))
                       (if (or (> cur ep0) (>= k 4000))
                         cur
                         (begin (thread-yield!) (spin (+ k 1))))))))
            (assert-true! 'shard-epoch-bumped (> ep-after ep0))))
        (let* ((st (adaptive-actor-supervisor-stats sup))
               (max-sh (cdr (assq 'max-shards-allocated st)))
               (big-pl (adaptive-actor-reconfigure-from-metrics! sup 32 0 65536 32768 0)))
          (assert-true! 'stats-alist (pair? st))
          (assert-true! 'max-inflight-tracked (>= (adaptive-actor-supervisor-max-inflight sup) 1))
          (assert-eq! 'rescale-clamps-to-max-shards (adaptive-actor-plan-shard-count big-pl) max-sh))
        (assert-true! 'sup-iface (and (make-adaptive-actor-supervisor-iface) #t))
        ;; Verify `stop-adaptive-actor-supervisor!` actually stops shard actors (`supervisor.ss` stop loop)
        (let* ((sup-stop (make-trace-supervisor 'one-for-one))
               (sh-th    (adaptive-actor-dispatch-call! sup-stop (lambda () (current-thread)))))
          (assert-eq! 'stop-sub-first (stop-adaptive-actor-supervisor! sup-stop) #t)
          (assert-true! 'stop-terminates-shard-thread
            (not (eq? (with-catch (lambda (_e) 'terminated)
                        (lambda () (thread-join! sh-th 2.0 'still-alive)))
                      'still-alive)))))
      (begin
        (assert-eq! 'stop-first (stop-adaptive-actor-supervisor! sup) #t)
        (assert-eq! 'stop-second (stop-adaptive-actor-supervisor! sup) #f)
        (assert-eq! 'closed-after-stop (adaptive-actor-supervisor-closed? sup) #t))))
  (emit-refute-probe! "boundary" "adaptive-supervised-actor:sizing-antitonicity-restart-escalation-and-burst-actor")

  ;; Probe 2 (concurrency): 4 threads concurrently CAS-rescaling `plan.gen` + racing async calls
  (let* ((sup  (make-trace-supervisor 'one-for-one))
         (gens (make-vector 40 0))
         (ts   (map (lambda (tid)
                      (spawn
                        (lambda ()
                          (let lp ((i 0))
                            (when (< i 10)
                              (let ((pl (adaptive-actor-reconfigure-from-metrics!
                                          sup 2 2 4096 4096 (modulo (+ tid i) 3))))
                                (vector-set! gens (+ (* tid 10) i) (adaptive-actor-plan-gen pl)))
                              (let ((fut (adaptive-actor-dispatch-call-async! sup (lambda () (+ tid i)))))
                                (assert-eq! 'conc-async-res (adaptive-actor-future-await! fut) (+ tid i)))
                              (lp (+ i 1)))))))
                    '(0 1 2 3))))
    (unwind-protect
      (begin
        (for-each thread-join! ts)
        ;; Every single one of 40 concurrent rescales MUST observe a unique generation and final gen == 41!
        (assert-eq! 'cas-plan-gen-exact
          (adaptive-actor-plan-gen (adaptive-actor-supervisor-plan sup))
          41)
        (let ((seen-tbl (make-hash-table)))
          (do ((k 0 (+ k 1))) ((>= k 40))
            (let ((g (vector-ref gens k)))
              (assert-true! 'gen-in-range (and (>= g 2) (<= g 41)))
              (assert-eq! 'gen-unique (hash-get seen-tbl g) #f)
              (hash-put! seen-tbl g #t))))
        (assert-eq! 'conc-inflight-zero (adaptive-actor-supervisor-inflight sup) 0))
      (stop-adaptive-actor-supervisor! sup)))
  (emit-refute-probe! "concurrency" "adaptive-supervised-actor:concurrent-cas-rescale-monotonic-gen-and-credit-conservation"))

(def (main . args)
  (run-itf-batch! args replay-itf-trace! run-adversarial-probes!))

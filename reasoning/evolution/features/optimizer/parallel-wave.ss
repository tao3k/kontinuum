;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lock-Free N:M Green-Thread Parallel Wave Evaluator for `(evolution +optimizer)`
;;; (`reasoning/evolution/features/optimizer/parallel-wave.ss`).
;;;
;;; Native Scheme Pillar 2:
;;;   - Evaluates a wave of `K` independent optimization proposals concurrently
;;;     across lightweight Gerbil N:M green-thread Actors (`host-thread-spawn/name`).
;;;   - Publishes each worker's evaluated report into pre-allocated `:std/sync/atomic`
;;;     boxes using explicit `release -> acquire` ordering (ZERO coarse mutexes,
;;;     ZERO shared mutable table contention).
;;;   - Commits the entire wave deterministically in canonical proposal order
;;;     into the session's monotone non-regression champion ledger and
;;;     ceteris-paribus taboo table, preserving exact sequential semantics while
;;;     accelerating wall-clock exploration.
;;;
;;; Strictly ZERO `kernel/` or `runtime/` upward imports, ZERO C/FFI, ZERO raw
;;; mutexes, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/operator-bench
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!)
        "types.ss"
        "objects.ss")

(export
  (struct-out opt-parallel-wave-receipt)
  opt-generate-ablation-proposals
  opt-evaluate-wave-parallel!
  opt-run-parallel-ablation-wave!)

(defstruct opt-parallel-wave-receipt
  ((wave-size         : :fixnum)
   (workers-used      : :fixnum)
   (promotions        : :fixnum)
   (rejections        : :fixnum)
   (wall-ms           : :flonum)
   (sum-worker-ms     : :flonum)
   (parallel-speedup  : :flonum)
   (step-records      : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#opt-parallel-wave-receipt)

(def (%sexpr->key-str x)
  (call-with-output-string (lambda (p) (write x p))))

;; Enumerate all untried, non-taboo single-axis ceteris-paribus proposals
;; around the session's current incumbent config (bounded by `max-candidates`).
(def (opt-generate-ablation-proposals (sess : opt-session)
                                      (max-candidates : :fixnum := 8))
  => :list
  (let* ((spec    (opt-session-spec sess))
         (axes    (.@ spec factor-axes))
         (inc-cfg (opt-session-incumbent-config sess))
         (tried   (opt-session-tried-configs-ht sess))
         (attrs   (opt-session-attributions sess))
         (ordered-axes
          (if (pair? attrs)
            (filter (lambda (x) x)
                    (map (lambda (a)
                           (let ((nm (OperatorFactorAttribution-factor-name a)))
                             (let lp ((xs axes))
                               (cond
                                 ((null? xs) #f)
                                 ((eq? (OperatorFactorAxis-name (car xs)) nm) (car xs))
                                 (else (lp (cdr xs)))))))
                         attrs))
            axes)))
    (let lp-ax ((axs ordered-axes) (acc '()) (cnt 0))
      (if (or (null? axs) (fx>= cnt max-candidates))
        (reverse acc)
        (let* ((ax  (car axs))
               (nm  (OperatorFactorAxis-name ax))
               (cur (operator-config-ref inc-cfg nm #f))
               (dom (OperatorFactorAxis-domain ax)))
          (let lp-v ((vs dom) (a acc) (c cnt))
            (if (or (null? vs) (fx>= c max-candidates))
              (lp-ax (cdr axs) a c)
              (let ((v (car vs)))
                (if (or (equal? v cur) (opt-session-taboo? sess nm v))
                  (lp-v (cdr vs) a c)
                  (let* ((cand-cfg (operator-config-merge axes inc-cfg (list (cons nm v))))
                         (ckey     (%sexpr->key-str cand-cfg)))
                    (if (hash-key? tried ckey)
                      (lp-v (cdr vs) a c)
                      (let ((prop (make-opt-proposal
                                    'parallel-ablation-wave
                                    (list (cons nm v))
                                    (string-append "parallel ceteris-paribus wave on "
                                                   (symbol->string nm))
                                    "" #t)))
                        (lp-v (cdr vs) (cons prop a) (fx+ c 1))))))))))))))

;; Evaluate a batch of `proposals` concurrently across N:M green threads using
;; lock-free `:std/sync/atomic` `release -> acquire` publication slots, then
;; commit all evaluated reports deterministically in original proposal order.
(def (opt-evaluate-wave-parallel! (sess : opt-session)
                                  (proposals : :list)
                                  max-workers: (max-workers : :fixnum := 4))
  => opt-parallel-wave-receipt
  (let* ((k    (length proposals))
         (t0   (now-s)))
    (if (fx= k 0)
      (make-opt-parallel-wave-receipt 0 0 0 0 0.0 0.0 1.0 '())
      (let* ((spec      (opt-session-spec sess))
             (axes      (.@ spec factor-axes))
             (inc-cfg   (opt-session-incumbent-config sess))
             (n-workers (fxmax 1 (fxmin k (fxmax 1 max-workers))))
             (prop-vec  (list->vector proposals))
             (cfg-vec   (make-vector k #f))
             ;; Wait-free atomic publication boxes: each holds `(cons report elapsed-ms)`
             (res-boxes (let ((v (make-vector k #f)))
                          (let lp ((i 0))
                            (when (fx< i k)
                              (vector-set! v i (make-atomic-box #f))
                              (lp (fx+ i 1))))
                          v))
             ;; Atomic work-stealing cursor so N:M green threads balance dynamically
             (cursor-b  (make-atomic-fxbox 0)))
        ;; Precompute canonical candidate configs before spawning workers
        (let lp ((i 0))
          (when (fx< i k)
            (let* ((p   (vector-ref prop-vec i))
                   (ovs (opt-proposal-factor-overrides p)))
              (when (and (opt-proposal-valid-proposal? p)
                         (operator-config-valid? axes ovs))
                (vector-set! cfg-vec i (operator-config-merge axes inc-cfg ovs))))
            (lp (fx+ i 1))))
        ;; Worker loop: wait-free fetch-add steals next candidate index, evaluates,
        ;; and publishes `(cons report dt-ms)` via explicit `(memory-order release)`.
        (def (run-worker!)
          (let lp ()
            (let ((idx (atomic-fxbox-fetch-add! cursor-b 1 (memory-order acquire-release))))
              (when (fx< idx k)
                (let ((cfg (vector-ref cfg-vec idx)))
                  (when cfg
                    (let* ((wt0 (now-s))
                           (rep (with-catch
                                  (lambda (e)
                                    (make-operator-eval-report
                                      (.@ spec operator-name) (.@ spec backend) cfg
                                      compile-ok?: #f audit-ok?: #f parity-ok?: #f
                                      latency-us: 0.0
                                      diagnostics: (string-append "parallel-worker-error: "
                                                                  (%sexpr->key-str e))))
                                  (lambda ()
                                    (evaluate-operator-candidate spec cfg))))
                           (wdt (fl* (fl- (now-s) wt0) 1000.0)))
                      (atomic-box-set! (vector-ref res-boxes idx)
                                       (cons rep wdt)
                                       (memory-order release)))))
                (lp)))))
        ;; Spawn `n-workers - 1` green-thread Actors and also participate on caller thread
        (let ((threads
               (let ls ((w 1) (ts '()))
                 (if (fx>= w n-workers)
                   (reverse ts)
                   (ls (fx+ w 1)
                       (cons (host-thread-spawn/name
                               (string->symbol (string-append "opt-wave-actor-" (number->string w)))
                               run-worker!)
                             ts))))))
          (run-worker!)
          (for-each host-thread-join! threads))
        ;; Deterministic acquire & commit phase in canonical proposal order
        (let ((prom-before (opt-session-promotions sess))
              (rej-before  (opt-session-rejections sess)))
          (let lp ((i 0) (recs '()) (sum-ms 0.0))
            (if (fx>= i k)
              (let* ((wall-ms (flmax 0.001 (fl* (fl- (now-s) t0) 1000.0)))
                     (sp      (fl/ (flmax wall-ms sum-ms) wall-ms)))
                (make-opt-parallel-wave-receipt
                  k n-workers
                  (fx- (opt-session-promotions sess) prom-before)
                  (fx- (opt-session-rejections sess) rej-before)
                  wall-ms sum-ms sp (reverse recs)))
              (let* ((prop (vector-ref prop-vec i))
                     (cfg  (vector-ref cfg-vec i))
                     (pub  (atomic-box-ref (vector-ref res-boxes i) (memory-order acquire))))
                (if (and cfg (pair? pub))
                  (let* ((rep (car pub))
                         (wdt (cdr pub))
                         (rec (opt-commit-evaluated-step! sess prop cfg rep)))
                    (lp (fx+ i 1) (cons rec recs) (fl+ sum-ms wdt)))
                  (let ((rec (opt-step! sess prop)))
                    (lp (fx+ i 1) (cons rec recs) sum-ms)))))))))))

;; Convenience wave driver: generates all untried ceteris-paribus ablations and
;; evaluates them across N:M green threads in one lock-free wave.
(def (opt-run-parallel-ablation-wave! (sess : opt-session)
                                      max-candidates: (max-candidates : :fixnum := 8)
                                      max-workers: (max-workers : :fixnum := 4))
  => opt-parallel-wave-receipt
  (let ((props (opt-generate-ablation-proposals sess max-candidates)))
    (opt-evaluate-wave-parallel! sess props max-workers: max-workers)))

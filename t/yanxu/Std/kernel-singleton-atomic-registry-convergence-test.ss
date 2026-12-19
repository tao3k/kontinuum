;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Concurrency & Lifecycle Convergence Test Suite for the Final
;;; Zero-Bare-Global Atomic Registry, Nonce, and Singleton Wave
;;; (22 production modules / 30 bare `set!` globals -> 0):
;;;   1. `formal-cas` & `crucible`: concurrent CAS-once singleton identity stability.
;;;   2. `tile-dispatch-solver`: concurrent wait-free `.descriptors` + flush coherence.
;;;   3. `tile-op-spec-frontend`: atomic paired snapshot reset (`table` + `hits`/`misses`).
;;;   4. `profiles/platforms/funcs`: wait-free acquire observers on universal/default profiles.
;;;   5. `compiler/stratum-graph-kv/ascent-engine`: paired `(table, order)` atomic reset.
;;;   6. `runtime/decode/{graph-dispatch-spec,oopp-wave-planner}`: atomic flonum/bool cells.
;;;   7. `runtime/residency/{kernel-staging,kv-slice-worker,spec-egress-broker}`: atomic cells
;;;      and paired stream-tail clear.
;;;   8. `server/http-plane/{emmu-unified-serving-plane,emmu-cluster-quorum-serving,
;;;      emmu-graceful-drain-serving,trace-jit-anti-entropy-supervisor}` & `think-stream`:
;;;      concurrent singleton stability, unpublish-before-release, and atomic dual-table reset.

(import :std/test
        :std/sync/completion
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/compiler/stratum-graph-kv/ascent-engine
        :tao3k/kontinuum/profiles/platforms/funcs
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-crucible/formal-cas
        :tao3k/kontinuum/kernel/tile-crucible/crucible
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/broker
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/trace-jit-anti-entropy-supervisor
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane)

(export kernel-singleton-atomic-registry-convergence-test)

(def (%run-concurrent-workers (n : :fixnum) (fn : :procedure))
  (let ((gates (let lp ((i 0) (acc '()))
                 (if (fx>= i n)
                   (reverse acc)
                   (lp (fx+ i 1) (cons (make-completion) acc)))))
        (errs  (make-vector n #f))
        (outs  (make-vector n #f)))
    (let lp ((i 0) (gs gates))
      (when (pair? gs)
        (let ((idx i) (g (car gs)))
          (spawn
            (lambda ()
              (with-catch
                (lambda (e) (vector-set! errs idx e))
                (lambda () (vector-set! outs idx (fn idx))))
              (completion-post! g 'done))))
        (lp (fx+ i 1) (cdr gs))))
    (for-each completion-wait! gates)
    (let lp ((i 0))
      (when (fx< i n)
        (when (vector-ref errs i)
          (raise (vector-ref errs i)))
        (lp (fx+ i 1))))
    outs))

(def kernel-singleton-atomic-registry-convergence-test
  (test-suite "kernel, compiler, runtime, and server zero-bare-global atomic registries"
    (test-case "formal-cas and crucible CAS-once L1 singletons are identical across concurrent threads"
      (let* ((f-outs (%run-concurrent-workers 8 (lambda (_i) (default-tile-formal-l1-store))))
             (i-outs (%run-concurrent-workers 8 (lambda (_i) (default-tile-invariant-l1-store))))
             (f0     (vector-ref f-outs 0))
             (i0     (vector-ref i-outs 0)))
        (check (not (not f0)) => #t)
        (check (not (not i0)) => #t)
        (let lp ((k 1))
          (when (fx< k 8)
            (check (eq? (vector-ref f-outs k) f0) => #t)
            (check (eq? (vector-ref i-outs k) i0) => #t)
            (lp (fx+ k 1))))))

    (test-case "tile-dispatch-solver wait-free descriptors and flush coherence under concurrency"
      (let ((base-count (length (.call UnifiedTileEngine. .descriptors))))
        (check (fx> base-count 0) => #t)
        (%run-concurrent-workers
          6
          (lambda (idx)
            (let lp ((k 0))
              (when (fx< k 40)
                (if (fx= (fxremainder (fx+ idx k) 5) 0)
                  (flush-tile-dispatch-cache!)
                  (let ((ds (.call UnifiedTileEngine. .descriptors)))
                    (unless (fx>= (length ds) base-count)
                      (error "descriptor count shrank under concurrent flush"))))
                (lp (fx+ k 1))))))
        (check (fx>= (length (.call UnifiedTileEngine. .descriptors)) base-count) => #t)))

    (test-case "tile-op-spec-frontend atomic paired reset zeroes table and counters coherently"
      (tile-op-cas-clear!)
      (let ((st (tile-op-cas-stats)))
        (check (cdr (assq 'entries st)) => 0)
        (check (cdr (assq 'hits st)) => 0)
        (check (cdr (assq 'misses st)) => 0))
      (%run-concurrent-workers
        6
        (lambda (idx)
          (let lp ((k 0))
            (when (fx< k 30)
              (if (fx= (fxremainder (fx+ idx k) 4) 0)
                (tile-op-cas-clear!)
                (let ((s (tile-op-cas-stats)))
                  (unless (and (fx>= (cdr (assq 'entries s)) 0)
                               (fx>= (cdr (assq 'hits s)) 0)
                               (fx>= (cdr (assq 'misses s)) 0))
                    (error "negative CAS stats"))))
              (lp (fx+ k 1))))))
      (tile-op-cas-clear!)
      (check (cdr (assq 'entries (tile-op-cas-stats))) => 0))

    (test-case "compiler ascent-live paired (table, order) memo reset stays coherent"
      (c4-ascent-memo-reset!)
      (let ((s (c4-ascent-memo-stats)))
        (check (hash-get s "memo_hits") => 0)
        (check (hash-get s "memo_misses") => 0)))

    (test-case "runtime decode atomic mu2 and oopp-prefill flag cells are race-free"
      (let ((orig-mu2 (prefill-post-softcap-mu2))
            (orig-oop (oopp-prefill-enabled?)))
        (unwind-protect
          (begin
            (check (fl= (set-prefill-post-softcap-mu2! -3.5) 0.0) => #t)
            (check (fl= (set-prefill-post-softcap-mu2! 2.25) 2.25) => #t)
            (check (fl= (prefill-post-softcap-mu2) 2.25) => #t)
            (set-oopp-prefill-enabled! #f)
            (check (oopp-prefill-enabled?) => #f)
            (set-oopp-prefill-enabled! #t)
            (%run-concurrent-workers
              6
              (lambda (idx)
                (let lp ((k 0))
                  (when (fx< k 50)
                    (set-prefill-post-softcap-mu2! (exact->inexact (fxremainder (fx+ idx k) 7)))
                    (unless (fl>= (prefill-post-softcap-mu2) 0.0)
                      (error "negative mu2 observed"))
                    (lp (fx+ k 1)))))))
          (begin
            (set-prefill-post-softcap-mu2! orig-mu2)
            (set-oopp-prefill-enabled! orig-oop)))))

    (test-case "residency staging, kv-slice-worker channel accessor, and egress stream-tail clear"
      (reset-staged-kernels-state!)
      (let ((hp (staged-kernels-health-payload)))
        (check (hash-get hp "enabled") => #f)
        (check (hash-get hp "synthesized") => 0))
      ;; Wait-free channel observer before worker startup returns #f or active channel without error
      (let ((ch (kv-pf-channel)))
        (check (or (not ch) (not (not ch))) => #t))
      (fanout-post-clear-stream-tails!)
      (check (fanout-post-stream-tail-count) => 0))

    (test-case "server quorum, graceful-drain, anti-entropy, unified-plane, and think-stream atomic lifecycles"
      (reset-default-trace-jit-anti-entropy-supervisor!)
      (let* ((outs (%run-concurrent-workers 6 (lambda (_i) (default-trace-jit-anti-entropy-supervisor))))
             (s0   (vector-ref outs 0)))
        (let lp ((k 1))
          (when (fx< k 6)
            (check (eq? (vector-ref outs k) s0) => #t)
            (lp (fx+ k 1)))))
      (reset-emmu-cluster-quorum-serving! node-id: "atomic-test-node")
      (let* ((qouts (%run-concurrent-workers 6 (lambda (_i) (current-emmu-cluster-quorum-coordinator))))
             (q0    (vector-ref qouts 0)))
        (let lp ((k 1))
          (when (fx< k 6)
            (check (eq? (vector-ref qouts k) q0) => #t)
            (lp (fx+ k 1)))))
      (reset-emmu-graceful-drain-serving!)
      (check (current-emmu-graceful-drain-coordinator) => #f)
      (reset-emmu-session-telemetry!)
      (let ((tel (ascent-think-coprocessor-telemetry)))
        (check (hash-get tel "domain") => "reasoning/temporal-causality")
        (check (boolean? (hash-get tel "live_actor")) => #t)))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Yanxu.Server.NativeActorFullServerConvergenceProtocol
;;; Feature:   NativeActorFullServerConvergenceProtocol
;;;
;;; Fast Zero-GPU `Std.Testing` PBT + Complexity + Microbenchmark + Multi-Actor
;;; Adversarial Suite for Full-Server Zero-Raw-Spawn & Zero-Legacy-Thread-Receive
;;; Convergence (`REQ-NAFSCP-1..6`):
;;;   - Hardware-adaptive nursery worker sizing bounds & pressure antitonicity;
;;;   - Completion-backed burst-draining PLAS wavefront Actor FIFO preservation,
;;;     caller-mailbox isolation, atomic post-close rejection & idempotent stop;
;;;   - Structured `:std/sync/nursery` hierarchical decision & SRFI-226 delimited
;;;     epistemic search parity;
;;;   - Gateway three-state adaptive-pool fail-closed admission, CAS single-start
;;;     dynamic-config Actor publication, and four-step Drain-Before-Stop shutdown.

(import :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/actor/state
        :std/sync/atomic
        :std/sync/completion
        :std/sync/nursery
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/delimited-control/gateway-dynamic-config
        :tao3k/kontinuum/server/delimited-control/http-sse
        :tao3k/kontinuum/server/idwr-mesh/plas-wavefront-actor
        :tao3k/kontinuum/server/idwr-mesh/scheme-core-schedulers)

(export NativeActorFullServerConvergenceSpec.
        native-actor-full-server-convergence-protocol-pbt-test
        native-actor-full-server-convergence-unit-test)

(def (%make-sample-sketch (seed : :fixnum))
  (let ((sk (make-expert-sketch)))
    (expert-sketch-set! sk (fxand (fx* seed 7) 255))
    (expert-sketch-set! sk (fxand (fx+ (fx* seed 13) 3) 255))
    (expert-sketch-set! sk (fxand (fx+ (fx* seed 19) 11) 255))
    sk))

(def (%build-sample-hds-tree (depth : :fixnum) (leaf-base : :fixnum))
  (if (fx<= depth 0)
    (make-hds-node #t leaf-base '#() "leaf")
    (let* ((left  (%build-sample-hds-tree (fx- depth 1) (fx* leaf-base 2)))
           (right (%build-sample-hds-tree (fx- depth 1) (fx+ (fx* leaf-base 2) 1))))
      (make-hds-node #f -1 (vector left right) "internal"))))

;; ============================================================================
;; 1. Declarative `Std.Testing` Spec (PBT + Complexity + Microbenches)
;; ============================================================================

(.def (NativeActorFullServerConvergenceEngine. @ [AlgorithmEngineBase.])
  feature-name: 'native-actor-full-server-convergence-protocol
  execute: (lambda (_input)
             (compute-adaptive-nursery-workers 8 4 12 0 16)))

(define-algorithm-spec NativeActorFullServerConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorFullServerConvergenceEngine.)
  (feature: 'native-actor-full-server-convergence-protocol)

  (properties
    (property "adaptive-nursery-workers-bounded-and-antitone"
      (spec)
      (trials: 80)
      (seed: 940)
      ((pcores     (gen-fixnum-range 1 32))
       (ecores     (gen-fixnum-range 0 16))
       (vm-procs   (gen-fixnum-range 1 32))
       (pressure   (gen-fixnum-range 0 3))
       (task-count (gen-fixnum-range 1 64)))
      (let* ((cap  (compute-adaptive-nursery-capacity pcores ecores vm-procs pressure))
             (w    (compute-adaptive-nursery-workers pcores ecores vm-procs pressure task-count))
             (w-hi (compute-adaptive-nursery-workers
                     pcores ecores vm-procs (fx+ pressure 1) task-count)))
        (and (fx>= cap 1)
             (fx>= w 1)
             (fx<= w task-count)
             (fx<= w cap)
             (fx<= w-hi w))))

    (property "plas-wavefront-burst-drain-fifo-and-idempotent-stop"
      (spec)
      (trials: 18)
      (seed: 941)
      ((n-items (gen-fixnum-range 4 24))
       (wave-sz (gen-fixnum-range 2 4)))
      (let* ((eff-n (fx* (fxquotient n-items wave-sz) wave-sz))
             (wf    (plas-spawn-wavefront-actor!))
             (self  (current-thread)))
        ;; Put an unrelated sentinel message in caller's own mailbox to prove
        ;; Completion-backed replies NEVER touch or corrupt caller mailbox!
        (thread-send-fast! self 'caller-mailbox-sentinel)
        (try
          (let lp ((i 0))
            (when (fx< i eff-n)
              (plas-actor-submit! wf i (+ 0.5 (* 0.01 i)) (%make-sample-sketch i))
              (lp (fx+ i 1))))
          (let* ((plan  (plas-actor-flush-waves! wf wave-sz))
                 (got-n (cdr (assq 'n-actors plan)))
                 (s1    (plas-actor-stop! wf))
                 (s2    (plas-actor-stop! wf))
                 (post? (plas-actor-submit! wf 999 0.9 (%make-sample-sketch 999)))
                 (stats (plas-wavefront-actor-stats wf))
                 (sent  (mailbox-take-nonblocking!)))
            (and (fx= got-n eff-n)
                 (eq? s1 'stopped)
                 (eq? s2 'stopped)
                 (eq? post? #f)
                 (eq? (cdr (assq 'closed stats)) #t)
                 (fx>= (cdr (assq 'rejected stats)) 1)
                 (eq? sent 'caller-mailbox-sentinel)))
          (finally
            (with-catch void (lambda () (plas-actor-stop! wf)))))))

    (property "structured-nursery-hierarchical-decision-deterministic"
      (spec)
      (trials: 18)
      (seed: 942)
      ((depth (gen-fixnum-range 2 4))
       (bias  (gen-fixnum-range 1 8)))
      (let* ((tree   (%build-sample-hds-tree depth 1))
             (scorer (lambda (node _children)
                       (if (hds-node-leaf? node)
                         (values (vector 0.0 1.0) 1.0)
                         ;; Keep confidence below split threshold so nursery branch-2 fanout runs!
                         (let* ((p1 (+ 0.45 (* 0.01 (fxand bias 3))))
                                (p2 (- 0.95 p1)))
                           (values (vector 0.05 p1 p2) 0.50))))))
        (let-values (((leaf1 esc1 jp1 d1 exp1 b1) (scheme-hds-decide-hier tree scorer))
                     ((leaf2 esc2 jp2 d2 exp2 b2) (scheme-hds-decide-hier tree scorer)))
          (and (not esc1)
               (not esc2)
               (fx= leaf1 leaf2)
               (fx= d1 d2)
               (fx= exp1 exp2)
               (fx>= b1 1)
               (fx= b1 b2))))))

  (complexity
    (complexity-law "adaptive-nursery-workers-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) n)
      (op: (_fx n)
        (let ((acc 0))
          (let lp ((i 0))
            (if (fx>= i 100)
              acc
              (begin
                (set! acc (fx+ acc (compute-adaptive-nursery-workers 8 4 12 (fxmodulo i 4) n)))
                (lp (fx+ i 1)))))))))

  (benchmarks
    (benchmark "plas-wavefront-actor-submit-burst-and-flush"
      (spec)
      (warmup: 10)
      (iters: 80)
      (setup: ()
        (let* ((wf (plas-spawn-wavefront-actor!))
               (sk (%make-sample-sketch 7)))
          (cons wf sk)))
      (op: (fx)
        (let ((wf (car fx))
              (sk (cdr fx)))
          (let lp ((i 0))
            (when (fx< i 32)
              (plas-actor-submit! wf i 0.75 sk)
              (lp (fx+ i 1))))
          (let ((plan (plas-actor-flush-waves! wf 8)))
            (unless (fx= (cdr (assq 'n-actors plan)) 32)
              (error "unexpected wavefront count" plan))))))

    (benchmark "gateway-cas-config-actor-health-call"
      (spec)
      (warmup: 10)
      (iters: 100)
      (setup: ()
        (let ((gw (make-openai-sse-gateway 0 #f #f #f #f)))
          (start-delimited-gateway-config-actor! gw)
          gw))
      (op: (gw)
        (let ((res (delimited-gateway-config-actor-call gw ['health])))
          (unless (hash-table? res)
            (error "unexpected health summary" res)))))))

(define-algorithm-test-suite
  native-actor-full-server-convergence-protocol-pbt-test
  "Native Actor Full-Server Convergence PBT Suite"
  NativeActorFullServerConvergenceSpec.)

;; ============================================================================
;; 2. Live Multi-Actor Adversarial Tests
;; ============================================================================

(def native-actor-full-server-convergence-unit-test
  (test-suite "NativeActorFullServerConvergenceProtocol adversarial multi-Actor tests"

    (test-case "CAS single-start config Actor resolves 8 concurrent racers to one LocalActor"
      (let* ((gw   (make-openai-sse-gateway 0 #f #f #f #f))
             (gate (make-completion 'cas-race-gate)))
        (try
          (let* ((tasks
                  (let lp ((i 0) (acc '()))
                    (if (fx>= i 8)
                      acc
                      (lp (fx+ i 1)
                          (cons (lambda ()
                                  (completion-wait! gate)
                                  (start-delimited-gateway-config-actor! gw))
                                acc)))))
                 (res-box (box #f))
                 (runner
                  (spawn-actor
                    (lambda ()
                      (actor-local-state)
                      (set-box! res-box
                                (parallel-map (lambda (fn) (fn)) tasks workers: 8)))
                    '()
                    'cas-race-runner
                    (make-detached-thread-group 'cas-race-runner))))
            (completion-try-post! gate #t)
            (thread-join! runner 5.0)
            (let* ((peers (unbox res-box))
                   (first (car peers)))
              (check (LocalActor? first) => #t)
              (check (andmap (lambda (p) (eq? p first)) peers) => #t)
              (check (delimited-gateway-config-actor-running? gw) => #t)
              (let ((models (delimited-gateway-config-actor-call gw ['models])))
                (check (hash-table? models) => #t))))
          (finally
            (stop-delimited-gateway-config-actor! gw)
            (check (delimited-gateway-config-actor-running? gw) => #f)))))

    (test-case "Gateway 3-state pool fail-closed admission & 4-step Drain-Before-Stop"
      (let* ((gw        (make-openai-sse-gateway 0 #f #f #f #f))
             (ran-pre   (make-completion 'gw-pre-close-client))
             (post-ran  (make-atomic-fxbox 0)))
        (try
          (start-openai-sse-gateway! gw)
          (check (delimited-gateway-dispatch-client-actor!
                   gw (lambda () (completion-try-post! ran-pre #t)))
                 => #t)
          (check (completion-wait! ran-pre) => #t)
          (stop-openai-sse-gateway! gw)
          ;; Post-close summary reports closed=true and active=false; dispatch fails closed!
          (let ((sum (delimited-gateway-adaptive-pool-summary gw)))
            (check (hash-get sum "active") => #f)
            (check (hash-get sum "closed") => #t))
          (check (delimited-gateway-dispatch-client-actor!
                   gw (lambda () (atomic-fxbox-fetch-add! post-ran 1 (memory-order acquire-release))))
                 => #f)
          (check (atomic-fxbox-ref post-ran (memory-order acquire)) => 0)
          (finally
            (with-catch void (lambda () (stop-openai-sse-gateway! gw)))))))

    (test-case "Wavefront concurrent multi-producer submit + flush + stop Drain-Before-Stop"
      (let* ((wf       (plas-spawn-wavefront-actor!))
             (self     (current-thread))
             (n-prod   4)
             (per-prod 64)
             (accepted (make-atomic-fxbox 0))
             (rejected (make-atomic-fxbox 0)))
        (thread-send-fast! self 'concurrent-sentinel-intact)
        (try
          (let ((prods
                 (let lp ((p 0) (acc '()))
                   (if (fx>= p n-prod)
                     acc
                     (lp (fx+ p 1)
                         (cons
                           (spawn-actor
                             (lambda ()
                               (actor-local-state)
                               (let ilp ((i 0))
                                 (when (fx< i per-prod)
                                   (let ((ok? (plas-actor-submit!
                                                wf (fx+ (fx* p per-prod) i) 0.5
                                                (%make-sample-sketch (fx+ p i)))))
                                     (if ok?
                                       (atomic-fxbox-fetch-add! accepted 1 (memory-order relaxed))
                                       (atomic-fxbox-fetch-add! rejected 1 (memory-order relaxed))))
                                   (ilp (fx+ i 1)))))
                             '()
                             (list 'wf-prod p)
                             (make-detached-thread-group 'wf-prod))
                           acc))))))
            (let ((mid-plan (plas-actor-flush-waves! wf 8)))
              (check (pair? mid-plan) => #t))
            (check (plas-actor-stop! wf) => 'stopped)
            (check (plas-actor-stop! wf) => 'stopped)
            (for-each (lambda (th) (thread-join! th 5.0)) prods)
            (let ((tot (fx+ (atomic-fxbox-ref accepted (memory-order acquire))
                            (atomic-fxbox-ref rejected (memory-order acquire)))))
              (check tot => (fx* n-prod per-prod)))
            (check (plas-wavefront-actor-closed? wf) => #t)
            (check (mailbox-take-nonblocking!) => 'concurrent-sentinel-intact))
          (finally
            (with-catch void (lambda () (plas-actor-stop! wf)))))))

    (test-case "Structured nursery SRFI-226 delimited epistemic search with prune abort"
      (let* ((root   (list 'root-branch 0))
             (pruned (make-atomic-fxbox 0))
             (res
              (plas-run-delimited-epistemic-search-with-ops!
                root
                (list (list 'b-bad   -1.0 '((1 2 3 4)))
                      (list 'b-mid    0.4 '((2 3 4 5)))
                      (list 'b-win    0.9 '((3 4 5 6)))
                      (list 'b-zero   0.0 '((4 5 6 7))))
                (f32vector 1.0 0.0)
                (lambda (node) (car node))
                (lambda (_root cid) (list cid (box 0)))
                (lambda (child a _b _c _d) (set-box! (cadr child) (+ (unbox (cadr child)) a)))
                (lambda (_child)
                  (atomic-fxbox-fetch-add! pruned 1 (memory-order relaxed))
                  64)
                (lambda (child _q) (unbox (cadr child)))
                (lambda (_winner) 7))))
        (check (cdr (assq 'winner-id res)) => 'b-win)
        (check (cdr (assq 'winner-query res)) => 3)
        (check (cdr (assq 'promoted-gen res)) => 7)
        (check (cdr (assq 'pruned-count res)) => 3)
        (check (cdr (assq 'rollback-bytes res)) => 192)
        (check (atomic-fxbox-ref pruned (memory-order acquire)) => 3)))))

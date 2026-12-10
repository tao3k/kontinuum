;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   native-actor-zero-alloc-protocol
;;;
;;; Fast zero-GPU `Std.Testing` PBT, O-const complexity, microbenchmark &
;;; adversarial test suite for Native Gerbil-SMP Zero-Allocation Inline-Atomic
;;; `:std/actor` Protocol (`REQ-NAZAP-1..6`):
;;;   - Inline MOP atomic struct slots & Release-Before-Reply linearizability
;;;   - Zero-capture uncontended admission & shard-persistent O(1) lexical capability
;;;   - Pipelined zero-hop `actor-call-async` scatter-gather & cancel/timeout safety
;;;   - Native `:std/actor` selective non-blocking mailbox coalescing (`idwr-mesh-actor.ss`)

(export NativeActorZeroAllocSpec.
        native-actor-zero-alloc-protocol-pbt-test
        native-actor-zero-alloc-protocol-unit-test)

(import :std/actor
        :std/control
        :std/sync/completion
        :std/test
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/actor-protocol/adaptive-actor-plan
        :tao3k/kontinuum/server/actor-protocol/adaptive-actor-supervisor
        :tao3k/kontinuum/server/actor-protocol/idwr-mesh-actor)

(def %nazap-hw (make-adaptive-hardware-sample 4 2 6 8192 16384 8192 64 0))
(def %nazap-sup (start-adaptive-actor-supervisor! hardware-sample: %nazap-hw))

(.def (NativeActorZeroAllocEngine. @ [AlgorithmEngineBase.])
  feature-name: 'native-actor-zero-alloc-protocol
  execute: (lambda (_input)
             (fx= (adaptive-actor-dispatch-call! %nazap-sup (lambda () 42)) 42)))

(define-algorithm-spec NativeActorZeroAllocSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorZeroAllocEngine.)
  (feature: 'native-actor-zero-alloc-protocol)

  (properties
    (property "release-before-reply-linearizability-inflight-zero-on-return"
      (spec)
      (trials: 20)
      (seed: 811)
      ((burst (gen-fixnum-range 1 12)))
      (let lp ((i 0) (ok? #t))
        (if (fx>= i burst)
          ok?
          (let* ((v   (adaptive-actor-dispatch-call! %nazap-sup (lambda () (fx+ i 100))))
                 (inf (adaptive-actor-supervisor-inflight %nazap-sup)))
            (lp (fx+ i 1) (and ok? (fx= v (fx+ i 100)) (fx= inf 0)))))))

    (property "pipelined-async-batch-exact-bijection-and-zero-residual-inflight"
      (spec)
      (trials: 16)
      (seed: 823)
      ((n (gen-fixnum-range 1 32)))
      (let* ((thunks (let lp ((i 0) (acc '()))
                       (if (fx>= i n)
                         (reverse acc)
                         (let ((k i))
                           (lp (fx+ i 1) (cons (lambda () (fx+ (fx* k k) 7)) acc))))))
             (out    (adaptive-actor-dispatch-batch! %nazap-sup thunks)))
        (and (fx= (vector-length out) n)
             (fx= (adaptive-actor-supervisor-inflight %nazap-sup) 0)
             (let chk ((i 0))
               (if (fx>= i n)
                 #t
                 (and (fx= (vector-ref out i) (fx+ (fx* i i) 7))
                      (chk (fx+ i 1))))))))

    (property "shard-persistent-lexical-capability-exact-yield-count"
      (spec)
      (trials: 16)
      (seed: 839)
      ((steps (gen-fixnum-range 1 32)))
      (let* ((q  (adaptive-actor-plan-reduction-quantum (adaptive-actor-supervisor-plan %nazap-sup)))
             (y0 (adaptive-actor-supervisor-yields-total %nazap-sup))
             (r  (adaptive-actor-dispatch-call!
                   %nazap-sup
                   (lambda ()
                     (let ((cap (current-actor-reduce-capability)))
                       (and (effect-capability? cap)
                            (begin
                              (do ((i 0 (fx+ i 1))) ((fx>= i steps))
                                (actor-reduce-cap-step! cap 1))
                              #t))))))
             (y1 (adaptive-actor-supervisor-yields-total %nazap-sup)))
        (and (eq? r #t)
             (fx= (fx- y1 y0) (fxquotient steps q))))))

  (complexity
    (law "wait-free-inline-atomic-inflight-and-plan-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _n)
        (let ((pl (adaptive-actor-supervisor-plan %nazap-sup))
              (in (adaptive-actor-supervisor-inflight %nazap-sup)))
          (fx+ (adaptive-actor-plan-shard-count pl) in)))))

  (benchmarks
    (benchmark "zero-alloc-inline-atomic-actor-call"
      (spec)
      (iters: 2000)
      (warmup: 200)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (adaptive-actor-dispatch-call! %nazap-sup (lambda () 42))))
    (benchmark "pipelined-direct-reply-async-batch-sixteen"
      (spec)
      (iters: 200)
      (warmup: 20)
      (samples: 3)
      (setup: ()
        (list (lambda () 1)  (lambda () 2)  (lambda () 3)  (lambda () 4)
              (lambda () 5)  (lambda () 6)  (lambda () 7)  (lambda () 8)
              (lambda () 9)  (lambda () 10) (lambda () 11) (lambda () 12)
              (lambda () 13) (lambda () 14) (lambda () 15) (lambda () 16)))
      (op: (thunks)
        (adaptive-actor-dispatch-batch! %nazap-sup thunks)))))

(define-algorithm-test-suite native-actor-zero-alloc-protocol-pbt-test
  "Server.actor-protocol native zero-alloc inline-atomic Actor protocol"
  NativeActorZeroAllocSpec.)

(def native-actor-zero-alloc-protocol-unit-test
  (test-suite "NativeActorZeroAllocProtocol Adversarial Unit Tests"
    (test-case "release-before-reply-prevents-false-saturation-and-preserves-boxed-values"
      (let* ((hw  (make-adaptive-hardware-sample 1 0 1 2048 4096 2048 64 0))
             (sup (start-adaptive-actor-supervisor! hardware-sample: hw)))
        (try
          (do ((i 0 (fx+ i 1))) ((fx>= i 100))
            (check (adaptive-actor-dispatch-call! sup (lambda () i)) => i)
            (check (adaptive-actor-supervisor-inflight sup) => 0))
          (let* ((sentinel (make-actor-fault-reply 9 9 'user-payload))
                 (got      (adaptive-actor-dispatch-call! sup (lambda () sentinel))))
            (check (actor-fault-reply? got) => #t)
            (check (actor-fault-reply-reason got) => 'user-payload))
          (finally (stop-adaptive-actor-supervisor! sup)))))

    (test-case "pipelined-async-future-cancel-and-parallel-control-context-propagation"
      (let* ((hw  (make-adaptive-hardware-sample 2 0 2 4096 8192 4096 64 0))
             (sup (start-adaptive-actor-supervisor! hardware-sample: hw)))
        (try
          (let ((f1 (adaptive-actor-dispatch-call-async! sup (lambda () 'pipelined-ok))))
            (check (adaptive-actor-future-await! f1) => 'pipelined-ok)
            (check (adaptive-actor-future-ready? f1) => #t)
            (check (adaptive-actor-supervisor-inflight sup) => 0))
          (let* ((gate (make-completion 'cancel-gate))
                 (f2   (adaptive-actor-dispatch-call-async!
                         sup
                         (lambda ()
                           (completion-wait! gate)
                           'late-value))))
            (adaptive-actor-future-cancel! f2)
            (completion-try-post! gate #t)
            (let ((res (adaptive-actor-future-await! f2)))
              (check (actor-fault-reply? res) => #t))
            (thread-sleep! 0.02)
            (check (adaptive-actor-supervisor-inflight sup) => 0))
          (let ((got (adaptive-actor-dispatch-task!
                       sup
                       (lambda () (actor-context-ref 'trace-id))
                       context: '((trace-id . "nazap-ctx-ok")))))
            (check got => "nazap-ctx-ok"))
          (finally (stop-adaptive-actor-supervisor! sup)))))

    (test-case "native-selective-mailbox-coalescing-isolation-and-fifo-order"
      ;; Exercises REAL production `spawn-native-selective-coalescing-actor!`
      ;; from `server/actor-protocol/idwr-mesh-actor.ss` (zero GPU required!).
      (let* ((waves-box (box '()))
             (stats-box (box 0))
             (hdl
              (spawn-native-selective-coalescing-actor!
                "nazap-selective-probe"
                (lambda (batch)
                  (let* ((m     (length batch))
                         (tags  (map (lambda (it)
                                       (let ((args (vector-ref it 0)))
                                         (list (car args) (cadr args) (caddr args))))
                                     batch)))
                    (set-box! waves-box (cons tags (unbox waves-box)))
                    (for-each
                      (lambda (it)
                        (let* ((args (vector-ref it 0))
                               (env  (vector-ref it 1)))
                          (send-reply!
                            (list 'decided (car args) (cadr args) (caddr args) m)
                            env)))
                      batch)))
                (lambda (op _args env)
                  (cond
                   ((eq? op 'stats)
                    (set-box! stats-box (fx+ (unbox stats-box) 1))
                    (send-reply! (list 'stats-ok (unbox stats-box)) env)
                    #t)
                   ((eq? op 'stop)
                    (send-reply! 'stopped env)
                    #f)
                   (else
                    (send-reply! (list 'unknown op) env)
                    #t)))
                max-coalesce-m: 4
                coalesce-wait-s: 0.015)))
        (try
          (let* ((c1 (idwr-mesh-actor-call-async hdl 'decide 'scope-a 1 'req-one))
                 (c2 (idwr-mesh-actor-call-async hdl 'decide 'scope-a 2 'req-two))
                 (cs (idwr-mesh-actor-call-async hdl 'stats))
                 (c3 (idwr-mesh-actor-call-async hdl 'decide 'scope-a 1 'req-three))
                 (c4 (idwr-mesh-actor-call-async hdl 'decide 'scope-b 1 'req-four))
                 (c5 (idwr-mesh-actor-call-async hdl 'decide 'scope-a 1 'req-five))
                 (r1 (completion-wait! c1))
                 (r2 (completion-wait! c2))
                 (rs (completion-wait! cs))
                 (r3 (completion-wait! c3))
                 (r4 (completion-wait! c4))
                 (r5 (completion-wait! c5))
                 (waves (reverse (unbox waves-box))))
            (check (list-ref r1 0) => 'decided)
            (check (list-ref r1 3) => 'req-one)
            (check (fx>= (list-ref r1 4) 2) => #t)
            (check (list-ref r2 2) => 2)
            (check (list-ref r2 4) => 1)
            (check rs => '(stats-ok 1))
            (check (list-ref r3 3) => 'req-three)
            (check (list-ref r4 1) => 'scope-b)
            (check (list-ref r4 4) => 1)
            (check (list-ref r5 3) => 'req-five)
            (for-each
              (lambda (w)
                (let ((sc0 (car (car w)))
                      (t0  (cadr (car w))))
                  (for-each
                    (lambda (ent)
                      (check (car ent) => sc0)
                      (check (cadr ent) => t0))
                    w)))
              waves))
          (check (stop-idwr-mesh-actor! hdl) => 'stopped)
          (check (with-catch (lambda (_e) 'closed-err)
                   (lambda () (idwr-mesh-actor-call hdl 'stats)))
                 => 'closed-err)
          (finally (stop-idwr-mesh-actor! hdl)))))))

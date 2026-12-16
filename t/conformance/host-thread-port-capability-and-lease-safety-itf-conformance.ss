;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-thread-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-thread-port-capability)

(include "conformance-funflow-runner.ss")

(.def (HostThreadPortCapabilitySpec. @ ConformanceFunflowSpec.)
  target-name:          "host-thread-port-capability-and-lease-safety"
  source-path:          "std/contracts/host-thread-port-capability.ss"
  boundary-probe-id:    "host-thread-port-capability-and-lease-safety:vthread-lifecycle-mailbox-deny-spawn-and-id-bounds"
  concurrency-probe-id: "host-thread-port-capability-and-lease-safety:concurrent-8thread-hermetic-vthread-and-mailbox-storm"
  attack-probe-id:      "host-thread-port-capability-and-lease-safety:attack:terminal-state-regression-deny-spawn-or-bad-thunk-bypass"
  worker-threads:       8
  worker-iters:         10

  replay-state!:
  (lambda (st)
    (let ((mid   (cf-jint (cf-jref st "mainThreadId")))
          (sc    (cf-jint (cf-jref st "spawnedCount")))
          (yc    (cf-jint (cf-jref st "yieldCount")))
          (mb    (cf-jint (cf-jref st "mailboxDepth")))
          (deny? (cf-jbool (cf-jref st "denySpawnActive"))))
      (cf-assert-true! "trace-mid-pos" (fx>= mid 1))
      (let ((cap (make-hermetic-host-thread-capability 'trace-cap main-thread-id: mid deny-spawn?: #f)))
        (with-host-thread-capability cap
          (lambda ()
            (cf-assert-eq! "trace-cur-id" (host-thread-current-id) mid)
            (let lp ((i 0))
              (when (fx< i sc)
                (let ((vt (host-thread-spawn (lambda (x) (fx+ x 1)) i)))
                  (cf-assert-eq! "trace-join-val" (host-thread-join! vt) (fx+ i 1))
                  (cf-assert-eq! "trace-state-norm" (host-thread-state vt) 'normally-terminated))
                (lp (fx+ i 1))))
            (let lp ((i 0))
              (when (fx< i yc)
                (host-thread-yield!)
                (lp (fx+ i 1))))
            (let ((self (host-thread-current)))
              (let lp ((i 0))
                (when (fx< i mb)
                  (host-thread-send self (list 'msg i))
                  (lp (fx+ i 1))))
              (let lp ((i 0))
                (when (fx< i mb)
                  (cf-assert-eq! "trace-mb-fifo" (host-thread-receive) (list 'msg i))
                  (lp (fx+ i 1)))))
            (cf-assert-eq! "trace-spawn-cnt" (hermetic-host-thread-spawn-count cap) sc)
            (cf-assert-eq! "trace-yield-cnt" (hermetic-host-thread-yield-count cap) yc))))
      (when deny?
        (let ((dcap (make-hermetic-host-thread-capability 'trace-deny deny-spawn?: #t)))
          (with-host-thread-capability dcap
            (lambda ()
              (cf-assert-true! "trace-deny-blocks"
                (cf-rejects-error? (lambda () (host-thread-spawn (lambda () 1)))))))))))

  boundary-check!:
  (lambda ()
    ;; 1. Capability predicates, fail-closed counts on non-hermetic caps, native ID & override checks
    (cf-assert-true! "default-cap-valid" (host-thread-capability? DefaultHostThreadCap.))
    (cf-assert-eq! "default-spawn-cnt-0" (hermetic-host-thread-spawn-count DefaultHostThreadCap.) 0)
    (cf-assert-eq! "default-yield-cnt-0" (hermetic-host-thread-yield-count DefaultHostThreadCap.) 0)
    ;; Native host-thread-current-id on fresh OS threads must return distinct serial > 1
    (let* ((t-a (spawn (lambda () (host-thread-current-id))))
           (t-b (spawn (lambda () (host-thread-current-id))))
           (id-a (thread-join! t-a))
           (id-b (thread-join! t-b)))
      (cf-assert-true! "native-tids-gt1" (and (fx> id-a 1) (fx> id-b 1)))
      (cf-assert-true! "native-tids-distinct" (not (fx= id-a id-b))))
    (cf-assert-true! "reject-non-obj-overrides"
      (cf-rejects-error? (lambda () (make-host-thread-capability 'bad-cap 42))))
    (let ((custom (make-host-thread-capability 'custom-cap (.o))))
      (cf-assert-true! "custom-cap-valid" (host-thread-capability? custom)))

    ;; Exact active-capability current-thread-id preservation (kills fx> -> fx< mutant!)
    (let ((cap77 (make-hermetic-host-thread-capability 'cap-77 main-thread-id: 77)))
      (with-host-thread-capability cap77
        (lambda ()
          (cf-assert-eq! "cap77-exact-tid" (host-thread-current-id) 77))))

    ;; 2. Full virtual thread lifecycle, terminal state monotonicity, mailbox FIFO, ID isolation
    (let ((cap (make-hermetic-host-thread-capability 'boundary-cap main-thread-id: #x3FFFFFFF)))
      (cf-assert-true! "hermetic-cap-valid" (host-thread-capability? cap))
      (with-host-thread-capability cap
        (lambda ()
          (let ((mid (host-thread-current-id)))
            (cf-assert-eq! "mid-clamped-exact" mid #x3FFFFFFE)
            ;; Normal make -> alive -> start -> join -> normally-terminated -> terminate! MUST NOT regress!
            (let ((vt1 (host-thread-make (lambda () 42) 'worker-1)))
              (cf-assert-true! "vt1-is-vth" (hermetic-virtual-thread? vt1))
              (cf-assert-true! "vt1-id-distinct-from-main" (not (fx= (hermetic-virtual-thread-id vt1) mid)))
              (cf-assert-eq! "vt1-name" (hermetic-virtual-thread-name vt1) 'worker-1)
              (cf-assert-eq! "vt1-created" (host-thread-state vt1) 'created)
              (cf-assert-eq! "vt1-alive" (host-thread-alive? vt1) #t)
              (cf-assert-eq! "vt1-not-term" (host-thread-terminated? vt1) #f)
              (host-thread-start! vt1)
              (cf-assert-eq! "vt1-join" (host-thread-join! vt1) 42)
              (cf-assert-eq! "vt1-norm" (host-thread-state vt1) 'normally-terminated)
              ;; Regression guard: terminating an already normally-terminated thread must preserve state!
              (host-thread-terminate! vt1)
              (cf-assert-eq! "vt1-monotonic-norm" (host-thread-state vt1) 'normally-terminated)
              (cf-assert-eq! "vt1-still-returns-42" (host-thread-join! vt1) 42))
            ;; Terminating unstarted thread -> abnormally-terminated, join without default raises real error, with default returns default
            (let ((vt2 (host-thread-make (lambda () 'never) 'worker-2)))
              (host-thread-terminate! vt2)
              (cf-assert-eq! "vt2-abnorm" (host-thread-state vt2) 'abnormally-terminated)
              (cf-assert-eq! "vt2-dead" (host-thread-alive? vt2) #f)
              (cf-assert-eq! "vt2-term" (host-thread-terminated? vt2) #t)
              (cf-assert-eq! "vt2-join-default" (host-thread-join! vt2 0 'fallback) 'fallback)
              (cf-assert-true! "vt2-join-raises" (cf-rejects-error? (lambda () (host-thread-join! vt2)))))
            ;; Thunk raising error -> abnormally-terminated & propagated on join!
            (let ((vt3 (host-thread-spawn/name 'worker-err (lambda () (error "boom")))))
              (cf-assert-eq! "vt3-abnorm" (host-thread-state vt3) 'abnormally-terminated)
              (cf-assert-true! "vt3-join-propagates" (cf-rejects-error? (lambda () (host-thread-join! vt3)))))
            ;; Non-procedure thunk rejected fail-closed before incrementing spawns-box
            (let ((before-spawns (hermetic-host-thread-spawn-count cap)))
              (cf-assert-true! "reject-bad-make-thunk"
                (cf-rejects-error? (lambda () (host-thread-make 'not-a-proc))))
              (cf-assert-true! "reject-bad-spawn-fn"
                (cf-rejects-error? (lambda () (host-thread-spawn 123))))
              (cf-assert-true! "reject-bad-spawn-name-fn"
                (cf-rejects-error? (lambda () (host-thread-spawn/name 'bad 123))))
              (cf-assert-eq! "spawns-unchanged-on-bad" (hermetic-host-thread-spawn-count cap) before-spawns))
            ;; Mailbox FIFO + empty default + empty error
            (let ((self (host-thread-current)))
              (host-thread-send self 'a)
              (host-thread-send self 'b)
              (cf-assert-eq! "mb-a" (host-thread-receive) 'a)
              (cf-assert-eq! "mb-b" (host-thread-receive) 'b)
              (cf-assert-eq! "mb-empty-default" (host-thread-receive 0 'empty) 'empty)
              (cf-assert-true! "mb-empty-err" (cf-rejects-error? (lambda () (host-thread-receive)))))
            ;; Non-vth fallback accessors
            (cf-assert-eq! "non-vth-id" (hermetic-virtual-thread-id 'x) 1)
            (cf-assert-eq! "non-vth-name" (hermetic-virtual-thread-name 'x) 'unknown)
            (cf-assert-eq! "non-vth-state" (hermetic-virtual-thread-state 'x) 'unknown))))))

  properties:
  (list
    (cf-property 'spawned-vthread-ids-always-positive-and-distinct-from-main
      (gen-fixnum-range 1 10000)
      (lambda (_spec mid)
        (let ((cap (make-hermetic-host-thread-capability 'pbt-id main-thread-id: mid)))
          (with-host-thread-capability cap
            (lambda ()
              (let* ((m  (host-thread-current-id))
                     (t1 (host-thread-spawn (lambda () 1)))
                     (t2 (host-thread-spawn (lambda () 2)))
                     (i1 (hermetic-virtual-thread-id t1))
                     (i2 (hermetic-virtual-thread-id t2)))
                (and (fx> m 0) (fx> i1 0) (fx> i2 0)
                     (not (fx= i1 m)) (not (fx= i2 m)) (not (fx= i1 i2))))))))
      trials: 30 seed: 30501)
    (cf-property 'deny-spawn-always-blocks-make-and-spawn
      (gen-fixnum-range 1 500)
      (lambda (_spec mid)
        (let ((cap (make-hermetic-host-thread-capability 'pbt-deny main-thread-id: mid deny-spawn?: #t)))
          (with-host-thread-capability cap
            (lambda ()
              (and (cf-rejects-error? (lambda () (host-thread-make (lambda () 1))))
                   (cf-rejects-error? (lambda () (host-thread-spawn (lambda () 1))))
                   (fx= (hermetic-host-thread-spawn-count cap) 0))))))
      trials: 30 seed: 30502))

  worker-setup:
  (lambda ()
    (make-hermetic-host-thread-capability 'shared-worker-cap main-thread-id: 500))

  worker-step!:
  (lambda (cap tid k)
    (with-host-thread-capability cap
      (lambda ()
        (let ((vt (host-thread-spawn/name 'w-vth (lambda (a b) (fx+ a b)) tid k)))
          (cf-assert-eq! "w-join" (host-thread-join! vt) (fx+ tid k))
          (host-thread-terminate! vt)
          (cf-assert-eq! "w-monotonic-term" (host-thread-state vt) 'normally-terminated)
          (host-thread-yield!)))))

  attack-check!:
  (lambda (_final-st _doc)
    (let ((dcap (make-hermetic-host-thread-capability 'atk-deny deny-spawn?: #t))
          (ncap (make-hermetic-host-thread-capability 'atk-norm)))
      (and
        (with-host-thread-capability dcap
          (lambda ()
            (cf-rejects-error? (lambda () (host-thread-spawn (lambda () 1))))))
        (with-host-thread-capability ncap
          (lambda ()
            (let ((vt (host-thread-spawn (lambda () 77))))
              (host-thread-terminate! vt)
              (and (eq? (host-thread-state vt) 'normally-terminated)
                   (cf-rejects-error? (lambda () (host-thread-make 'bad-thunk)))))))))))

(def (main . args)
  (conformance-funflow-main! HostThreadPortCapabilitySpec. args))

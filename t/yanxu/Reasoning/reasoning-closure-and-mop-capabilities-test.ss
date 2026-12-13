;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for Reasoning Closure & POO CLOS-MOP Capabilities:
;;;   1. Tier-1 `std/ops/event-latch-ops` SSOT promotion + compatibility facade
;;;      + multi-thread broadcast & idempotent close.
;;;   2. Authentic `:clan/poo/mop` `EvolutionHwActuatorCap.` CLOS `contract-and`
;;;      enforcement, 3-tier precedence, `unwind-protect` restoration, and live
;;;      `evolution-engine` integration.
;;;   3. Authentic `:clan/poo/mop` `SemanticScorerCap.` fail-closed guard,
;;;      registration, and scoped override restoration.
;;;   4. Canonical `reasoning/lineage/long-horizon-coordinator` polymorphic POO
;;;      `(.@ emmu default-trust-radius)` dispatch & `runtime/emmu-kv` SSOT facade.

(import :std/test
        (only-in :clan/poo/object .o .@ .mix)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/capability-mop
        :tao3k/kontinuum/std/contracts/evolution-hw-capability
        :tao3k/kontinuum/std/contracts/semantic-scorer-capability
        :tao3k/kontinuum/std/ops/event-latch-ops
        (prefix-in :tao3k/kontinuum/runtime/concurrency/features/event-latch/objects rt-latch.)
        :tao3k/kontinuum/reasoning/evolution/engine
        :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/long-horizon-coordinator rt-lh.))

(export reasoning-closure-and-mop-capabilities-test)

(def reasoning-closure-and-mop-capabilities-test
  (test-suite "Reasoning Closure & Authentic POO CLOS-MOP Capabilities"

    (test-case "Tier-1 EventLatch SSOT identity, CLOS-MOP coordinator & zero-lost-wakeup broadcast"
      (check (eq? create-event-latch rt-latch.create-event-latch) => #t)
      (check (eq? EventLatchCoordinator. rt-latch.EventLatchCoordinator.) => #t)
      (let* ((latch (create-event-latch 'tier1-mop-test))
             (ep0   (event-latch-epoch latch))
             (caps  (engine-capabilities EventLatchCoordinator.)))
        (check ep0 => 0)
        (check (and (memq 'zero-thread-sleep-polling caps) #t) => #t)
        (let* ((r1 (box 'pending))
               (r2 (box 'pending))
               (t1 (spawn (lambda () (set-box! r1 (latch-await-epoch! EventLatchCoordinator. latch ep0 2.0)))))
               (t2 (spawn (lambda () (set-box! r2 (event-latch-wait-since! latch ep0 2.0)))))
               (ep1 (latch-notify! EventLatchCoordinator. latch)))
          (thread-join! t1)
          (thread-join! t2)
          (check ep1 => 1)
          (check (unbox r1) => 'signaled)
          (check (unbox r2) => 'signaled))
        (check (latch-shutdown! EventLatchCoordinator. latch) => #t)
        (check (latch-shutdown! EventLatchCoordinator. latch) => #f)
        (check (event-latch-closed? latch) => #t)
        (check (event-latch-wait-since! latch (event-latch-epoch latch) 1.0) => 'closed)))

    (test-case "EvolutionHwActuatorCap. CLOS contract-and, 3-tier precedence & unwind-protect"
      (unregister-evolution-hw-actuator!)
      (check (eq? (resolve-evolution-hw-actuator) DefaultNoopEvolutionHwActuator.) => #t)
      (check (engine-contract-admissible? DefaultNoopEvolutionHwActuator. 'test) => #t)
      (check (and (memq 'clos-mop-evolution-hw-actuator
                        (engine-capabilities DefaultNoopEvolutionHwActuator.))
                  #t)
             => #t)
      ;; Malformed actuator (non-procedure slot) MUST be rejected by CLOS contract-and
      (check-exception
        (make-evolution-hw-actuator-capability 'bad-hw 'not-a-proc void void void void)
        true)
      (let ((unreg (.mix (.o provider-id: 'unreg registered?: #f) DefaultNoopEvolutionHwActuator.)))
        (check (engine-contract-admissible? unreg 'test) => #f)
        (check-exception (register-evolution-hw-actuator! unreg) true))
      ;; 3-tier precedence: scoped > registered > DefaultNoop
      (let* ((reg-gen (box 7))
             (scp-gen (box 42))
             (reg-cap (make-evolution-hw-actuator-capability
                        'registered-mock-hw
                        (lambda () #f)
                        (lambda (_o _s _f _d _b _t) (hash ("worker_healthy" #t)))
                        (lambda (_o _s _f _d _b) 1)
                        (lambda () (set-box! reg-gen (fx+ (unbox reg-gen) 1)))
                        (lambda () (unbox reg-gen))))
             (scp-cap (make-evolution-hw-actuator
                        (lambda () #f)
                        (lambda (_o _s _f _d _b _t) (hash ("worker_healthy" #t)))
                        (lambda (_o _s _f _d _b) 1)
                        (lambda () (void))
                        (lambda () (unbox scp-gen)))))
        (register-evolution-hw-actuator! reg-cap)
        (check (.@ (resolve-evolution-hw-actuator) provider-id) => 'registered-mock-hw)
        (check (evolution-hw-cap-pso-generation) => 7)
        ;; Scoped override shadows registered cap and restores on exception unwind!
        (check-exception
          (with-evolution-hw-actuator scp-cap
            (lambda ()
              (check (evolution-hw-cap-pso-generation) => 42)
              (error "boom-inside-scoped-hw")))
          true)
        (check (evolution-hw-cap-pso-generation) => 7)
        ;; Live evolution engine binds resolved CLOS-MOP actuator cleanly
        (let* ((eng  (make-live-evolution-engine 16 4))
               (snap (evolution-engine-epoch-snapshot eng))
               (rst  (evolution-engine-reset-worker! eng)))
          (check (hash-get snap "metal_pso_generation") => 7)
          (check (hash-get rst "status") => "reset-ok")
          (check (hash-get rst "metal_pso_generation") => 8))
        (unregister-evolution-hw-actuator!)
        (check (eq? (resolve-evolution-hw-actuator) DefaultNoopEvolutionHwActuator.) => #t)))

    (test-case "SemanticScorerCap. fail-closed guard, registration & scoped override"
      (unregister-semantic-scorer-capability!)
      ;; Unregistered scorer MUST fail closed
      (check-exception
        (semantic-scorer-cap-score-session! 'h 's "st" "q" '("a") #f 1 1)
        true)
      ;; Malformed scorer MUST be rejected by CLOS contract-and
      (check-exception
        (make-semantic-scorer-capability 'bad-scorer 123)
        true)
      ;; Register via compatible `register-semantic-decision-head-scorer!`
      (register-semantic-decision-head-scorer!
        (lambda (_h _s _st _q _opts _pc _mt _tmp)
          (values 0 '(9000) '(1.0) 1 2)))
      (let-values (((idx probs _l _hm _tm)
                    (semantic-scorer-cap-score-session! 'h 's "st" "q" '("a") #f 1 1)))
        (check idx => 0)
        (check probs => '(9000)))
      ;; Scoped override restores prior scorer even on unwind
      (let ((alt (make-semantic-scorer-capability
                   'scoped-alt-scorer
                   (lambda (_h _s _st _q _opts _pc _mt _tmp)
                     (values 2 '(1000 2000 7000) '(0.1 0.2 0.7) 1 2)))))
        (check-exception
          (with-semantic-scorer-capability alt
            (lambda ()
              (let-values (((idx _p _l _hm _tm)
                            (semantic-scorer-cap-score-session! 'h 's "st" "q" '("a" "b" "c") #f 1 1)))
                (check idx => 2))
              (error "boom-inside-scoped-scorer")))
          true)
        (let-values (((idx _p _l _hm _tm)
                      (semantic-scorer-cap-score-session! 'h 's "st" "q" '("a") #f 1 1)))
          (check idx => 0)))
      (unregister-semantic-scorer-capability!))

    (test-case "Canonical Reasoning.lineage long-horizon-coordinator polymorphic POO emmu dispatch"
      (check (eq? make-long-horizon-coordinator rt-lh.make-long-horizon-coordinator) => #t)
      (check (eq? lh-coord-epistemic-step! rt-lh.lh-coord-epistemic-step!) => #t)
      (let* ((coord (make-long-horizon-coordinator))
             (installed-radius (box -1))
             (mock-emmu
               (.o default-trust-radius: 24
                   translate: (lambda (_eva)
                                (values (.o level-name: 'l2-epistemic-fault) -1 #f))
                   install-l0!: (lambda (_slot _eva _proc _flag radius _rid _gid)
                                  (set-box! installed-radius radius)
                                  #t)))
             (res (lh-coord-epistemic-step!
                    coord mock-emmu 101 'ctx 1 1 #t 3
                    (lambda (_eva _ctx) (values 'resolved (lambda (x) x) 11 22)))))
        (check (.@ res level) => 'l2-epistemic-fault)
        (check (.@ res value) => 'resolved)
        (check (.@ res step-ok?) => #t)
        (check (unbox installed-radius) => 24)))))

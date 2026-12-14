;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Live Evolution Hardware Actuator Capability
;;; (`std/contracts/evolution-hw-capability.ss`).
;;;
;;; Built natively on `:tao3k/kontinuum/std/contracts/capability-mop`:
;;;   - Open POO prototype `EvolutionHwActuatorCap.` inheriting `CapabilitySliceBase.`
;;;     with checked `:clan/poo/type` `Record` `ProcedureType` contract
;;;     (`EvolutionHwActuatorContract`) enforced via CLOS `contract-and`.
;;;   - `DefaultNoopEvolutionHwActuator.` inheriting `[EvolutionHwActuatorCap.]`
;;;     as deterministic fail-closed fallback when no live hardware bridge is docked.
;;;   - Wait-free atomic persistent-map registry (`CapabilityRegistry.`) and
;;;     `unwind-protect` scoped override (`with-evolution-hw-actuator`), formally
;;;     proven in `ReasoningClosureAndMopCapabilitiesSafety.lean` (Theorem 3).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  EvolutionHwActuatorContract
  EvolutionHwActuatorCap.
  DefaultNoopEvolutionHwActuator.
  make-evolution-hw-actuator-capability
  evolution-hw-actuator-capability?
  register-evolution-hw-actuator!
  unregister-evolution-hw-actuator!
  active-evolution-hw-actuator
  resolve-evolution-hw-actuator
  with-evolution-hw-actuator
  ;; Direct CLOS-MOP instance dispatchers
  evolution-hw-metal-available?
  evolution-hw-eval-candidate
  evolution-hw-promote-pso!
  evolution-hw-rollback-reset!
  evolution-hw-pso-generation
  ;; Blind registry-resolved dispatchers
  evolution-hw-cap-metal-available?
  evolution-hw-cap-eval-candidate
  evolution-hw-cap-promote-pso!
  evolution-hw-cap-rollback-reset!
  evolution-hw-cap-pso-generation)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Checked POO Contract & Open Prototype Hierarchy ─────────────────────

(define-type EvolutionHwActuatorContract
  (.mix (Record metal-available?: [ProcedureType]
                eval-candidate:   [ProcedureType]
                promote-pso!:     [ProcedureType]
                rollback-reset!:  [ProcedureType]
                pso-generation:   [ProcedureType])
        CapabilitySliceContract))

(.def (EvolutionHwActuatorCap. self [CapabilitySliceBase.])
  feature-name: 'evolution-hw-actuator-capability
  slice-name:   'evolution.hw-actuator
  .contract:    EvolutionHwActuatorContract)

(.def (DefaultNoopEvolutionHwActuator. self [EvolutionHwActuatorCap.])
  implementation-name: 'clos-mop-default-noop-evolution-hw-actuator
  provider-id:         'default-noop-evolution-hw
  registered?:         #t
  metal-available?:    (lambda () #f)
  eval-candidate:      (lambda (_op _src _fn _dim _bs _ts)
                         (hash ("status" "no-hw-actuator")
                               ("exact_0ulp" #f)
                               ("weight_intact" #t)
                               ("worker_healthy" #t)
                               ("compile_us" 0)
                               ("baseline_us" 0)
                               ("candidate_us" 0)
                               ("isolated_subprocess" #f)))
  promote-pso!:        (lambda (_op _src _fn _dim _bs) 0)
  rollback-reset!:     (lambda () (void))
  pso-generation:      (lambda () 0))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype EvolutionHwActuatorCap.)))
      (qualifier policy-append)
      '(clos-mop-evolution-hw-actuator
        checked-5-op-procedure-contract
        deterministic-three-tier-precedence))))

(def (make-evolution-hw-actuator-capability
       (id : :symbol)
       %metal-available?
       %eval-candidate
       %promote-pso!
       %rollback-reset!
       %pso-generation)
  (let ((cap (.mix (.o provider-id:      id
                       registered?:      #t
                       metal-available?: %metal-available?
                       eval-candidate:   %eval-candidate
                       promote-pso!:     %promote-pso!
                       rollback-reset!:  %rollback-reset!
                       pso-generation:   %pso-generation)
                   EvolutionHwActuatorCap.)))
    (.call cap .validate!)
    cap))

(def (evolution-hw-actuator-capability? x) => :boolean
  (capability-slice-instance? x EvolutionHwActuatorCap.))

;; ── 2. Wait-Free Registry & Deterministic 3-Tier Precedence ────────────────

(def (register-evolution-hw-actuator! cap)
  (unless (evolution-hw-actuator-capability? cap)
    (error "register-evolution-hw-actuator!: expected EvolutionHwActuatorCap." cap))
  (register-capability-slice! 'evolution.hw-actuator cap))

(def (unregister-evolution-hw-actuator!)
  (unregister-capability-slice! 'evolution.hw-actuator))

(def (active-evolution-hw-actuator)
  (active-capability-slice 'evolution.hw-actuator))

;; Deterministic precedence: scopedOverride > registeredCap > DefaultNoopEvolutionHwActuator.
(def (resolve-evolution-hw-actuator)
  (let ((cap (resolve-capability-slice 'evolution.hw-actuator)))
    (if (and (evolution-hw-actuator-capability? cap) (.@ cap registered?))
      cap
      DefaultNoopEvolutionHwActuator.)))

(def (with-evolution-hw-actuator cap thunk)
  (unless (evolution-hw-actuator-capability? cap)
    (error "with-evolution-hw-actuator: expected EvolutionHwActuatorCap." cap))
  (with-capability-slice 'evolution.hw-actuator cap thunk))

;; ── 3. Open CLOS-MOP Dispatchers (Direct Instance & Registry-Resolved) ─────

(def (evolution-hw-metal-available? hw)
  (capability-invoke hw 'metal-available? '()))

(def (evolution-hw-eval-candidate hw op src fn dim bs timeout-s)
  (capability-invoke hw 'eval-candidate (list op src fn dim bs timeout-s)))

(def (evolution-hw-promote-pso! hw op src fn dim bs)
  (capability-invoke hw 'promote-pso! (list op src fn dim bs)))

(def (evolution-hw-rollback-reset! hw)
  (capability-invoke hw 'rollback-reset! '()))

(def (evolution-hw-pso-generation hw)
  (capability-invoke hw 'pso-generation '()))

(def (evolution-hw-cap-metal-available?)
  (evolution-hw-metal-available? (resolve-evolution-hw-actuator)))

(def (evolution-hw-cap-eval-candidate op src fn dim bs timeout-s)
  (evolution-hw-eval-candidate (resolve-evolution-hw-actuator) op src fn dim bs timeout-s))

(def (evolution-hw-cap-promote-pso! op src fn dim bs)
  (evolution-hw-promote-pso! (resolve-evolution-hw-actuator) op src fn dim bs))

(def (evolution-hw-cap-rollback-reset!)
  (evolution-hw-rollback-reset! (resolve-evolution-hw-actuator)))

(def (evolution-hw-cap-pso-generation)
  (evolution-hw-pso-generation (resolve-evolution-hw-actuator)))

(for-each materialize-capability-slice! (list EvolutionHwActuatorCap. DefaultNoopEvolutionHwActuator.))

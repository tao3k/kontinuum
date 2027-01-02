;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Live Evolution Controller Capability Slice
;;; (`std/contracts/evolution-controller-capability.ss`).
;;;
;;; Replaces the non-atomic `(box #f)` `*live-server-evo-ctrl*` global in
;;; `server/scheduler-plane/cadence-evolution-bootstrap.ss` with Kontinuum's
;;; native `:clan/poo/mop` capability protocol enforcing strict algebraic handle
;;; admissibility (`(Or StructRecordType Object)`, ZERO `Any`), atomic
;;; release-acquire `Std.Contracts` publication, explicit `#f` unregistration,
;;; and actor-scoped `unwind-protect` / `parameterize` override isolation.
;;;
;;; Proven in `ServerMopAndBijectiveBuildSpecSafety.lean` (Theorems 1 & 4) and
;;; `server_mop_and_bijective_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Object Or)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  EvolutionControllerHandleType
  EvolutionControllerContract
  EvolutionControllerCap.
  make-evolution-controller-capability
  evolution-controller-capability?
  register-evolution-controller-capability!
  unregister-evolution-controller-capability!
  active-evolution-controller-capability
  with-evolution-controller-capability
  active-evolution-controller-handle)

(declare (block) (standard-bindings) (extended-bindings))

(define-type EvolutionControllerHandleType
  (Or StructRecordType Object))

(define-type EvolutionControllerContract
  (.mix (Record controller: [EvolutionControllerHandleType])
        CapabilitySliceContract))

(.def (EvolutionControllerCap. self [CapabilitySliceBase.])
  feature-name: 'evolution-controller-capability
  slice-name:   'server.evolution-controller
  .contract:    EvolutionControllerContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype EvolutionControllerCap.)))
      (qualifier policy-append)
      '(clos-mop-live-evolution-controller
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-evolution-controller-capability (id : :symbol) %controller)
  (let ((cap (.mix (.o provider-id: id
                       registered?: #t
                       controller:  %controller)
                   EvolutionControllerCap.)))
    (.call cap .validate!)
    cap))

(def (evolution-controller-capability? x) => :boolean
  (if (capability-slice-instance? x EvolutionControllerCap.) #t #f))

(def (register-evolution-controller-capability! cap)
  (unless (evolution-controller-capability? cap)
    (error "register-evolution-controller-capability!: expected EvolutionControllerCap." cap))
  (register-capability-slice! 'server.evolution-controller cap))

(def (unregister-evolution-controller-capability!) => :void
  (unregister-capability-slice! 'server.evolution-controller))

(def (active-evolution-controller-capability)
  (active-capability-slice 'server.evolution-controller))

(def (with-evolution-controller-capability cap thunk)
  (unless (evolution-controller-capability? cap)
    (error "with-evolution-controller-capability: expected EvolutionControllerCap." cap))
  (with-capability-slice 'server.evolution-controller cap thunk))

(def (active-evolution-controller-handle)
  (let ((cap (active-capability-slice 'server.evolution-controller)))
    (and cap (.@ cap controller))))

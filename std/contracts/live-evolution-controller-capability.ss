;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Live Evolution Controller Capability Slice
;;; (`std/contracts/live-evolution-controller-capability.ss`).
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
  LiveEvolutionControllerHandleType
  LiveEvolutionControllerContract
  LiveEvolutionControllerCap.
  make-live-evolution-controller-capability
  live-evolution-controller-capability?
  register-live-evolution-controller-capability!
  unregister-live-evolution-controller-capability!
  active-live-evolution-controller-capability
  with-live-evolution-controller-capability
  active-live-evolution-controller-handle)

(declare (block) (standard-bindings) (extended-bindings))

(define-type LiveEvolutionControllerHandleType
  (Or StructRecordType Object))

(define-type LiveEvolutionControllerContract
  (.mix (Record controller: [LiveEvolutionControllerHandleType])
        CapabilitySliceContract))

(.def (LiveEvolutionControllerCap. self [CapabilitySliceBase.])
  feature-name: 'live-evolution-controller-capability
  slice-name:   'server.live-evolution-controller
  .contract:    LiveEvolutionControllerContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype LiveEvolutionControllerCap.)))
      (qualifier policy-append)
      '(clos-mop-live-evolution-controller
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-live-evolution-controller-capability (id : :symbol) %controller)
  (let ((cap (.mix (.o provider-id: id
                       registered?: #t
                       controller:  %controller)
                   LiveEvolutionControllerCap.)))
    (.call cap .validate!)
    cap))

(def (live-evolution-controller-capability? x) => :boolean
  (if (capability-slice-instance? x LiveEvolutionControllerCap.) #t #f))

(def (register-live-evolution-controller-capability! cap)
  (unless (live-evolution-controller-capability? cap)
    (error "register-live-evolution-controller-capability!: expected LiveEvolutionControllerCap." cap))
  (register-capability-slice! 'server.live-evolution-controller cap))

(def (unregister-live-evolution-controller-capability!) => :void
  (unregister-capability-slice! 'server.live-evolution-controller))

(def (active-live-evolution-controller-capability)
  (active-capability-slice 'server.live-evolution-controller))

(def (with-live-evolution-controller-capability cap thunk)
  (unless (live-evolution-controller-capability? cap)
    (error "with-live-evolution-controller-capability: expected LiveEvolutionControllerCap." cap))
  (with-capability-slice 'server.live-evolution-controller cap thunk))

(def (active-live-evolution-controller-handle)
  (let ((cap (active-capability-slice 'server.live-evolution-controller)))
    (and cap (.@ cap controller))))

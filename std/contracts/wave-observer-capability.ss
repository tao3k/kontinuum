;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Live Wave Observer Capability Slice
;;; (`std/contracts/wave-observer-capability.ss`).
;;;
;;; Replaces the raw `*pkdt-wave-observer*` atomic box in
;;; `runtime/residency/features/pareto-kdt-governor/governor.ss` with
;;; Kontinuum's native `:clan/poo/mop` capability protocol enforcing
;;; `ProcedureType` contract validation, strict `(batch-size > 0 ∧ wave-us >= 0)`
;;; domain admission on dispatch, atomic release-acquire `Std.Contracts`
;;; publication, and actor-scoped `unwind-protect` override isolation.
;;;
;;; Proven in `RuntimeCompletionMopAndFullBuildSpecSafety.lean` (Theorems 1, 3)
;;; and `runtime_completion_mop_and_full_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  WaveObserverContract
  WaveObserverCap.
  make-wave-observer-capability
  wave-observer-capability?
  register-wave-observer-capability!
  unregister-wave-observer-capability!
  active-wave-observer-capability
  with-wave-observer-capability
  invoke-wave-observer-cap!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type WaveObserverContract
  (.mix (Record observe-wave!: [ProcedureType])
        CapabilitySliceContract))

(.def (WaveObserverCap. self [CapabilitySliceBase.])
  feature-name: 'wave-observer-capability
  slice-name:   'residency.live-wave-observer
  .contract:    WaveObserverContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype WaveObserverCap.)))
      (qualifier policy-append)
      '(clos-mop-live-wave-observer
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-wave-observer-capability (id : :symbol) %observe-wave!)
  (let ((cap (.mix (.o provider-id:   id
                       registered?:   #t
                       observe-wave!: %observe-wave!)
                   WaveObserverCap.)))
    (.call cap .validate!)
    cap))

(def (wave-observer-capability? x) => :boolean
  (capability-slice-instance? x WaveObserverCap.))

(def (register-wave-observer-capability! cap)
  (unless (wave-observer-capability? cap)
    (error "register-wave-observer-capability!: expected WaveObserverCap." cap))
  (register-capability-slice! 'residency.live-wave-observer cap))

(def (unregister-wave-observer-capability!)
  (unregister-capability-slice! 'residency.live-wave-observer))

(def (active-wave-observer-capability)
  (active-capability-slice 'residency.live-wave-observer))

(def (with-wave-observer-capability cap thunk)
  (unless (wave-observer-capability? cap)
    (error "with-wave-observer-capability: expected WaveObserverCap." cap))
  (with-capability-slice 'residency.live-wave-observer cap thunk))

(def (invoke-wave-observer-cap! (batch-size : :fixnum) (wave-us : :fixnum)) => :void
  (when (and (fx> batch-size 0) (fx>= wave-us 0))
    (let ((cap (active-capability-slice 'residency.live-wave-observer)))
      (when cap
        ((.@ cap observe-wave!) batch-size wave-us))))
  (void))

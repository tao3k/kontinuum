;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Live Wave Observer Capability Slice
;;; (`std/contracts/live-wave-observer-capability.ss`).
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
  LiveWaveObserverContract
  LiveWaveObserverCap.
  make-live-wave-observer-capability
  live-wave-observer-capability?
  register-live-wave-observer-capability!
  unregister-live-wave-observer-capability!
  active-live-wave-observer-capability
  with-live-wave-observer-capability
  invoke-live-wave-observer-cap!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type LiveWaveObserverContract
  (.mix (Record observe-wave!: [ProcedureType])
        CapabilitySliceContract))

(.def (LiveWaveObserverCap. self [CapabilitySliceBase.])
  feature-name: 'live-wave-observer-capability
  slice-name:   'residency.live-wave-observer
  .contract:    LiveWaveObserverContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype LiveWaveObserverCap.)))
      (qualifier policy-append)
      '(clos-mop-live-wave-observer
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-live-wave-observer-capability (id : :symbol) %observe-wave!)
  (let ((cap (.mix (.o provider-id:   id
                       registered?:   #t
                       observe-wave!: %observe-wave!)
                   LiveWaveObserverCap.)))
    (.call cap .validate!)
    cap))

(def (live-wave-observer-capability? x) => :boolean
  (capability-slice-instance? x LiveWaveObserverCap.))

(def (register-live-wave-observer-capability! cap)
  (unless (live-wave-observer-capability? cap)
    (error "register-live-wave-observer-capability!: expected LiveWaveObserverCap." cap))
  (register-capability-slice! 'residency.live-wave-observer cap))

(def (unregister-live-wave-observer-capability!)
  (unregister-capability-slice! 'residency.live-wave-observer))

(def (active-live-wave-observer-capability)
  (active-capability-slice 'residency.live-wave-observer))

(def (with-live-wave-observer-capability cap thunk)
  (unless (live-wave-observer-capability? cap)
    (error "with-live-wave-observer-capability: expected LiveWaveObserverCap." cap))
  (with-capability-slice 'residency.live-wave-observer cap thunk))

(def (invoke-live-wave-observer-cap! (batch-size : :fixnum) (wave-us : :fixnum)) => :void
  (when (and (fx> batch-size 0) (fx>= wave-us 0))
    (let ((cap (active-capability-slice 'residency.live-wave-observer)))
      (when cap
        ((.@ cap observe-wave!) batch-size wave-us))))
  (void))

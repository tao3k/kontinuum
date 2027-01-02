;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Lazy Wave Recording Hook Capability Slice
;;; (`std/contracts/lazy-wave-hook-capability.ss`).
;;;
;;; Replaces the raw `*lazy-wave-hook-b*` atomic box in
;;; `runtime/inference-engine/execution-engine.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol backed by atomic release-acquire
;;; `Std.Contracts` slice publication and actor-scoped `unwind-protect`
;;; override isolation.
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
  LazyWaveHookContract
  LazyWaveHookCap.
  make-lazy-wave-hook-capability
  lazy-wave-hook-capability?
  register-lazy-wave-hook-capability!
  unregister-lazy-wave-hook-capability!
  active-lazy-wave-hook-capability
  with-lazy-wave-hook-capability
  invoke-lazy-wave-hook-cap!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type LazyWaveHookContract
  (.mix (Record on-lazy-wave!: [ProcedureType])
        CapabilitySliceContract))

(.def (LazyWaveHookCap. self [CapabilitySliceBase.])
  feature-name: 'lazy-wave-hook-capability
  slice-name:   'runtime.lazy-wave-hook
  .contract:    LazyWaveHookContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype LazyWaveHookCap.)))
      (qualifier policy-append)
      '(clos-mop-lazy-wave-hook
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-lazy-wave-hook-capability (id : :symbol) %on-lazy-wave!)
  (let ((cap (.mix (.o provider-id:   id
                       registered?:   #t
                       on-lazy-wave!: %on-lazy-wave!)
                   LazyWaveHookCap.)))
    (.call cap .validate!)
    cap))

(def (lazy-wave-hook-capability? x) => :boolean
  (capability-slice-instance? x LazyWaveHookCap.))

(def (register-lazy-wave-hook-capability! cap)
  (unless (lazy-wave-hook-capability? cap)
    (error "register-lazy-wave-hook-capability!: expected LazyWaveHookCap." cap))
  (register-capability-slice! 'runtime.lazy-wave-hook cap))

(def (unregister-lazy-wave-hook-capability!)
  (unregister-capability-slice! 'runtime.lazy-wave-hook))

(def (active-lazy-wave-hook-capability)
  (active-capability-slice 'runtime.lazy-wave-hook))

(def (with-lazy-wave-hook-capability cap thunk)
  (unless (lazy-wave-hook-capability? cap)
    (error "with-lazy-wave-hook-capability: expected LazyWaveHookCap." cap))
  (with-capability-slice 'runtime.lazy-wave-hook cap thunk))

(def (invoke-lazy-wave-hook-cap! model backend-name)
  (let ((cap (active-capability-slice 'runtime.lazy-wave-hook)))
    (if cap
      ((.@ cap on-lazy-wave!) model backend-name)
      (void))))

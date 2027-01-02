;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Sparse Expert Residency Controller Capability Slice
;;; (`std/contracts/sparse-expert-controller-capability.ss`).
;;;
;;; Replaces the raw `*sparse-expert-controller-b*` atomic box in
;;; `runtime/inference-engine/execution-engine.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol enforcing strict algebraic handle
;;; admissibility (`(Or StructRecordType Object)`, ZERO `Any`), atomic
;;; release-acquire `Std.Contracts` publication, explicit `#f` unregistration,
;;; and actor-scoped `unwind-protect` override isolation.
;;;
;;; Proven in `RuntimeCompletionMopAndFullBuildSpecSafety.lean` (Theorems 1, 2, 3)
;;; and `runtime_completion_mop_and_full_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Object Or)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  SparseExpertControllerHandleType
  SparseExpertControllerContract
  SparseExpertControllerCap.
  make-sparse-expert-controller-capability
  sparse-expert-controller-capability?
  register-sparse-expert-controller-capability!
  unregister-sparse-expert-controller-capability!
  active-sparse-expert-controller-capability
  with-sparse-expert-controller-capability
  active-sparse-expert-controller-handle)

(declare (block) (standard-bindings) (extended-bindings))

(define-type SparseExpertControllerHandleType
  (Or StructRecordType Object))

(define-type SparseExpertControllerContract
  (.mix (Record controller: [SparseExpertControllerHandleType])
        CapabilitySliceContract))

(.def (SparseExpertControllerCap. self [CapabilitySliceBase.])
  feature-name: 'sparse-expert-controller-capability
  slice-name:   'runtime.sparse-expert-controller
  .contract:    SparseExpertControllerContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype SparseExpertControllerCap.)))
      (qualifier policy-append)
      '(clos-mop-sparse-expert-controller
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-sparse-expert-controller-capability (id : :symbol) %controller)
  (let ((cap (.mix (.o provider-id: id
                       registered?: #t
                       controller:  %controller)
                   SparseExpertControllerCap.)))
    (.call cap .validate!)
    cap))

(def (sparse-expert-controller-capability? x) => :boolean
  (capability-slice-instance? x SparseExpertControllerCap.))

(def (register-sparse-expert-controller-capability! cap)
  (unless (sparse-expert-controller-capability? cap)
    (error "register-sparse-expert-controller-capability!: expected SparseExpertControllerCap." cap))
  (register-capability-slice! 'runtime.sparse-expert-controller cap))

(def (unregister-sparse-expert-controller-capability!)
  (unregister-capability-slice! 'runtime.sparse-expert-controller))

(def (active-sparse-expert-controller-capability)
  (active-capability-slice 'runtime.sparse-expert-controller))

(def (with-sparse-expert-controller-capability cap thunk)
  (unless (sparse-expert-controller-capability? cap)
    (error "with-sparse-expert-controller-capability: expected SparseExpertControllerCap." cap))
  (with-capability-slice 'runtime.sparse-expert-controller cap thunk))

(def (active-sparse-expert-controller-handle)
  (let ((cap (active-capability-slice 'runtime.sparse-expert-controller)))
    (and cap (.@ cap controller))))

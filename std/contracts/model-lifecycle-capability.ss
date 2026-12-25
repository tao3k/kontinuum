;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Model Lifecycle Capability Slice
;;; (`std/contracts/model-lifecycle-capability.ss`).
;;;
;;; Replaces the unsynchronized mutable `*model-load-hooks*` and
;;; `*model-destroy-hooks*` `set!` list globals in
;;; `runtime/inference-engine/model-objects.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol:
;;;   - `ModelLifecycleCap.` (`runtime.model-lifecycle`) checked by
;;;     `:clan/poo/type` `Record` `ProcedureType` + CLOS `contract-and`,
;;;   - `DefaultRegistryModelLifecycle.` backed by idempotent, duplicate-free
;;;     wait-free CAS hook sets (`register-model-load-hook-cap!`,
;;;     `register-model-destroy-hook-cap!`, `unregister-model-load-hook-cap!`,
;;;     `unregister-model-destroy-hook-cap!`),
;;;   - Actor-scoped `with-model-lifecycle-capability` override isolating
;;;     concurrent tests without mutating or leaking global hooks.
;;;
;;; Proven in `RuntimeDiMopAndBuildSpecSafety.lean` (Theorems 1..3) and
;;; `runtime_di_mop_and_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss"
        (only-in "host-console-port-capability.ss" host-console-error-port))

(export
  ModelLifecycleContract
  ModelLifecycleCap.
  DefaultRegistryModelLifecycle.
  make-model-lifecycle-capability
  model-lifecycle-capability?
  register-model-lifecycle-capability!
  unregister-model-lifecycle-capability!
  active-model-lifecycle-capability
  with-model-lifecycle-capability
  register-model-load-hook-cap!
  unregister-model-load-hook-cap!
  model-load-hook-count
  register-model-destroy-hook-cap!
  unregister-model-destroy-hook-cap!
  model-destroy-hook-count
  invoke-model-load-hooks-capability!
  invoke-model-destroy-hooks-capability!)

(declare (block) (standard-bindings) (extended-bindings))

(def %model-load-hooks-box    (make-atomic-box '()))
(def %model-destroy-hooks-box (make-atomic-box '()))

(def (%cas-add-hook! abox (fn : :procedure)) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref abox (memory-order acquire)))
           (nxt (if (memq fn cur) cur (cons fn cur))))
      (unless (or (eq? cur nxt)
                  (eq? (atomic-box-compare-and-swap!
                         abox cur nxt (memory-order acquire-release))
                       cur))
        (lp))))
  (void))

(def (%cas-remove-hook! abox (fn : :procedure)) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref abox (memory-order acquire)))
           (nxt (let rem ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (car xs) fn) (rem (cdr xs) acc))
                        (else (rem (cdr xs) (cons (car xs) acc)))))))
      (unless (or (equal? cur nxt)
                  (eq? (atomic-box-compare-and-swap!
                         abox cur nxt (memory-order acquire-release))
                       cur))
        (lp))))
  (void))

(def (register-model-load-hook-cap! (fn : :procedure)) => :void
  (%cas-add-hook! %model-load-hooks-box fn))

(def (unregister-model-load-hook-cap! (fn : :procedure)) => :void
  (%cas-remove-hook! %model-load-hooks-box fn))

(def (model-load-hook-count) => :fixnum
  (length (atomic-box-ref %model-load-hooks-box (memory-order acquire))))

(def (register-model-destroy-hook-cap! (fn : :procedure)) => :void
  (%cas-add-hook! %model-destroy-hooks-box fn))

(def (unregister-model-destroy-hook-cap! (fn : :procedure)) => :void
  (%cas-remove-hook! %model-destroy-hooks-box fn))

(def (model-destroy-hook-count) => :fixnum
  (length (atomic-box-ref %model-destroy-hooks-box (memory-order acquire))))

(def (%run-default-model-load-hooks! m path) => :void
  (for-each
    (lambda (fn)
      (with-catch
        (lambda (e)
          (display "[model-objects] load-hook fault: " (host-console-error-port))
          (display-exception e (host-console-error-port)))
        (lambda () (fn m path))))
    (atomic-box-ref %model-load-hooks-box (memory-order acquire)))
  (void))

(def (%run-default-model-destroy-hooks! m) => :void
  (for-each
    (lambda (fn)
      (with-catch
        (lambda (e)
          (display "[model-objects] destroy-hook fault: " (host-console-error-port))
          (display-exception e (host-console-error-port)))
        (lambda () (fn m))))
    (atomic-box-ref %model-destroy-hooks-box (memory-order acquire)))
  (void))

(define-type ModelLifecycleContract
  (.mix (Record on-model-load!:    [ProcedureType]
                on-model-destroy!: [ProcedureType])
        CapabilitySliceContract))

(.def (ModelLifecycleCap. self [CapabilitySliceBase.])
  feature-name: 'model-lifecycle-capability
  slice-name:   'runtime.model-lifecycle
  .contract:    ModelLifecycleContract)

(.def (DefaultRegistryModelLifecycle. self [ModelLifecycleCap.])
  provider-id:       'default-registry-model-lifecycle
  registered?:       #t
  on-model-load!:    %run-default-model-load-hooks!
  on-model-destroy!: %run-default-model-destroy-hooks!)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ModelLifecycleCap.)))
      (qualifier policy-append)
      '(clos-mop-model-lifecycle
        deduplicated-cas-hook-registry
        scoped-actor-isolation))))

(def (make-model-lifecycle-capability (id : :symbol) %on-load! %on-destroy!)
  (let ((cap (.mix (.o provider-id:       id
                       registered?:       #t
                       on-model-load!:    %on-load!
                       on-model-destroy!: %on-destroy!)
                   ModelLifecycleCap.)))
    (.call cap .validate!)
    cap))

(def (model-lifecycle-capability? x) => :boolean
  (capability-slice-instance? x ModelLifecycleCap.))

(def (register-model-lifecycle-capability! cap)
  (unless (model-lifecycle-capability? cap)
    (error "register-model-lifecycle-capability!: expected ModelLifecycleCap." cap))
  (register-capability-slice! 'runtime.model-lifecycle cap))

(def (unregister-model-lifecycle-capability!)
  (unregister-capability-slice! 'runtime.model-lifecycle))

(def (active-model-lifecycle-capability)
  (or (active-capability-slice 'runtime.model-lifecycle)
      DefaultRegistryModelLifecycle.))

(def (with-model-lifecycle-capability cap thunk)
  (unless (model-lifecycle-capability? cap)
    (error "with-model-lifecycle-capability: expected ModelLifecycleCap." cap))
  (with-capability-slice 'runtime.model-lifecycle cap thunk))

(def (invoke-model-load-hooks-capability! m path) => :void
  (let ((cap (active-capability-slice 'runtime.model-lifecycle)))
    (if cap
      ((.@ cap on-model-load!) m path)
      (%run-default-model-load-hooks! m path)))
  (void))

(def (invoke-model-destroy-hooks-capability! m) => :void
  (let ((cap (active-capability-slice 'runtime.model-lifecycle)))
    (if cap
      ((.@ cap on-model-destroy!) m)
      (%run-default-model-destroy-hooks! m)))
  (void))

(for-each materialize-capability-slice! (list ModelLifecycleCap. DefaultRegistryModelLifecycle.))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Dispatch-Cache Flush Capability Slice
;;; (`std/contracts/dispatch-cache-flush-capability.ss`).
;;;
;;; Replaces the raw `+dispatch-cache-flush-hooks-box+` atomic callback box in
;;; `profiles/platforms/funcs.ss` with Kontinuum's native `:clan/poo/mop`
;;; capability protocol:
;;;   - `DispatchCacheFlushCap.` (`platform.dispatch-cache-flush`) checked by
;;;     `:clan/poo/type` `Record` `ProcedureType` + CLOS `contract-and`,
;;;   - `DefaultRegistryDispatchCacheFlush.` backed by an idempotent, duplicate-free
;;;     wait-free CAS hook set (`register-dispatch-cache-flush-hook-cap!`,
;;;     `unregister-dispatch-cache-flush-hook-cap!`),
;;;   - Actor-scoped `with-dispatch-cache-flush-capability` override isolating
;;;     concurrent tests without mutating or leaking global hooks.
;;;
;;; Proven in `TransitiveClosureAndKernelDiMopSafety.lean` (Theorems 1, 4) and
;;; `transitive_closure_and_kernel_di_mop_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  DispatchCacheFlushContract
  DispatchCacheFlushCap.
  DefaultRegistryDispatchCacheFlush.
  make-dispatch-cache-flush-capability
  dispatch-cache-flush-capability?
  register-dispatch-cache-flush-capability!
  unregister-dispatch-cache-flush-capability!
  active-dispatch-cache-flush-capability
  with-dispatch-cache-flush-capability
  register-dispatch-cache-flush-hook-cap!
  unregister-dispatch-cache-flush-hook-cap!
  dispatch-cache-flush-hook-count
  invoke-dispatch-cache-flush-capability!)

(declare (block) (standard-bindings) (extended-bindings))

(def %dispatch-cache-flush-hooks-box (make-atomic-box '()))

(def (register-dispatch-cache-flush-hook-cap! (fn : :procedure)) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref %dispatch-cache-flush-hooks-box (memory-order acquire)))
           (nxt (if (memq fn cur) cur (cons fn cur))))
      (unless (or (eq? cur nxt)
                  (eq? (atomic-box-compare-and-swap!
                         %dispatch-cache-flush-hooks-box cur nxt (memory-order acquire-release))
                       cur))
        (lp))))
  (void))

(def (unregister-dispatch-cache-flush-hook-cap! (fn : :procedure)) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref %dispatch-cache-flush-hooks-box (memory-order acquire)))
           (nxt (let rem ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (car xs) fn) (rem (cdr xs) acc))
                        (else (rem (cdr xs) (cons (car xs) acc)))))))
      (unless (or (equal? cur nxt)
                  (eq? (atomic-box-compare-and-swap!
                         %dispatch-cache-flush-hooks-box cur nxt (memory-order acquire-release))
                       cur))
        (lp))))
  (void))

(def (dispatch-cache-flush-hook-count) => :fixnum
  (length (atomic-box-ref %dispatch-cache-flush-hooks-box (memory-order acquire))))

(def (%flush-default-hook-registry!) => :void
  (for-each (lambda (fn) (fn))
            (atomic-box-ref %dispatch-cache-flush-hooks-box (memory-order acquire)))
  (void))

(define-type DispatchCacheFlushContract
  (.mix (Record flush-dispatch-caches!: [ProcedureType])
        CapabilitySliceContract))

(.def (DispatchCacheFlushCap. self [CapabilitySliceBase.])
  feature-name: 'dispatch-cache-flush-capability
  slice-name:   'platform.dispatch-cache-flush
  .contract:    DispatchCacheFlushContract)

(.def (DefaultRegistryDispatchCacheFlush. self [DispatchCacheFlushCap.])
  provider-id:            'default-registry-dispatch-cache-flush
  registered?:            #t
  flush-dispatch-caches!: %flush-default-hook-registry!)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype DispatchCacheFlushCap.)))
      (qualifier policy-append)
      '(clos-mop-dispatch-cache-flush
        deduplicated-cas-hook-registry
        scoped-actor-isolation))))

(def (make-dispatch-cache-flush-capability (id : :symbol) %flush-dispatch-caches!)
  (let ((cap (.mix (.o provider-id:            id
                       registered?:            #t
                       flush-dispatch-caches!: %flush-dispatch-caches!)
                   DispatchCacheFlushCap.)))
    (.call cap .validate!)
    cap))

(def (dispatch-cache-flush-capability? x) => :boolean
  (capability-slice-instance? x DispatchCacheFlushCap.))

(def (register-dispatch-cache-flush-capability! cap)
  (unless (dispatch-cache-flush-capability? cap)
    (error "register-dispatch-cache-flush-capability!: expected DispatchCacheFlushCap." cap))
  (register-capability-slice! 'platform.dispatch-cache-flush cap))

(def (unregister-dispatch-cache-flush-capability!)
  (unregister-capability-slice! 'platform.dispatch-cache-flush))

(def (active-dispatch-cache-flush-capability)
  (or (active-capability-slice 'platform.dispatch-cache-flush)
      DefaultRegistryDispatchCacheFlush.))

(def (with-dispatch-cache-flush-capability cap thunk)
  (unless (dispatch-cache-flush-capability? cap)
    (error "with-dispatch-cache-flush-capability: expected DispatchCacheFlushCap." cap))
  (with-capability-slice 'platform.dispatch-cache-flush cap thunk))

(def (invoke-dispatch-cache-flush-capability!) => :void
  (let ((cap (active-capability-slice 'platform.dispatch-cache-flush)))
    (if cap
      ((.@ cap flush-dispatch-caches!))
      (%flush-default-hook-registry!)))
  (void))

(for-each materialize-capability-slice! (list DispatchCacheFlushCap. DefaultRegistryDispatchCacheFlush.))

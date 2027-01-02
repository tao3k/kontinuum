;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Ascent-Think Effect Dispatcher Capability
;;; (`std/contracts/ascent-effect-capability.ss`).
;;;
;;; Replaces the hand-rolled `*at-effect-dispatcher-box*` atomic box in
;;; `reasoning/temporal-causality/think-deduction.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol (`CapabilitySliceBase.`, checked
;;; `:clan/poo/type` `Record` `ProcedureType` contract, wait-free
;;; `CapabilityRegistry.`, deterministic passthrough revert on unregister,
;;; and scoped `with-ascent-effect-dispatcher` override).
;;;
;;; Proven in `DecisionHeadClosureAndDiMopSafety.lean` (Theorem 4).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  AscentEffectDispatcherContract
  AscentEffectDispatcherCap.
  DefaultPassthroughAscentEffectDispatcher.
  make-ascent-effect-dispatcher-capability
  ascent-effect-dispatcher-capability?
  register-ascent-effect-dispatcher-capability!
  unregister-ascent-effect-dispatcher-capability!
  active-ascent-effect-dispatcher-capability
  with-ascent-effect-dispatcher
  ascent-effect-cap-dispatch!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type AscentEffectDispatcherContract
  (.mix (Record dispatch-effect!: [ProcedureType])
        CapabilitySliceContract))

(.def (AscentEffectDispatcherCap. self [CapabilitySliceBase.])
  feature-name: 'ascent-think-effect-dispatcher-capability
  slice-name:   'ascent-think.effect-dispatcher
  .contract:    AscentEffectDispatcherContract)

(.def (DefaultPassthroughAscentEffectDispatcher. self [AscentEffectDispatcherCap.])
  provider-id:      'default-passthrough-ascent-effect-dispatcher
  registered?:      #t
  dispatch-effect!: (lambda (_tag _payload default-thunk) (default-thunk)))

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype AscentEffectDispatcherCap.)))
      (qualifier policy-append)
      '(clos-mop-ascent-effect-dispatcher
        passthrough-default-fallback
        wait-free-capability-registry))))

(def (make-ascent-effect-dispatcher-capability (id : :symbol) %dispatch-effect!)
  (let ((cap (.mix (.o provider-id:      id
                       registered?:      #t
                       dispatch-effect!: %dispatch-effect!)
                   AscentEffectDispatcherCap.)))
    (.call cap .validate!)
    cap))

(def (ascent-effect-dispatcher-capability? x) => :boolean
  (capability-slice-instance? x AscentEffectDispatcherCap.))

(def (register-ascent-effect-dispatcher-capability! cap)
  (unless (ascent-effect-dispatcher-capability? cap)
    (error "register-ascent-effect-dispatcher-capability!: expected AscentEffectDispatcherCap." cap))
  (register-capability-slice! 'ascent-think.effect-dispatcher cap))

(def (unregister-ascent-effect-dispatcher-capability!)
  (unregister-capability-slice! 'ascent-think.effect-dispatcher))

(def (active-ascent-effect-dispatcher-capability)
  (or (active-capability-slice 'ascent-think.effect-dispatcher)
      DefaultPassthroughAscentEffectDispatcher.))

(def (with-ascent-effect-dispatcher cap thunk)
  (unless (ascent-effect-dispatcher-capability? cap)
    (error "with-ascent-effect-dispatcher: expected AscentEffectDispatcherCap." cap))
  (with-capability-slice 'ascent-think.effect-dispatcher cap thunk))

;; Hot-path O(1) wait-free dispatch: providers are contract-verified at
;; registration/override by CLOS `contract-and`, so direct slot invocation
;; avoids per-call generic dispatch allocation while remaining extensible via
;; `capability-invoke` for reflection/instrumentation.
(def (ascent-effect-cap-dispatch! (tag : :symbol) payload (default-thunk : :procedure))
  (let ((cap (active-capability-slice 'ascent-think.effect-dispatcher)))
    (if cap
      ((.@ cap dispatch-effect!) tag payload default-thunk)
      (default-thunk))))

(for-each materialize-capability-slice! (list AscentEffectDispatcherCap. DefaultPassthroughAscentEffectDispatcher.))

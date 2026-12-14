;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Active Dynamic Config Runtime Capability Slice
;;; (`std/contracts/active-dynamic-config-capability.ss`).
;;;
;;; Replaces the raw non-atomic `(box #f)` `*active-serve-dynamic-config*`
;;; global in `runtime/config/cli-bridge.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol enforcing strict algebraic handle
;;; admissibility (`(Or StructRecordType Object)`, ZERO `Any`), atomic
;;; release-acquire `Std.Contracts` publication, explicit `#f` unregistration,
;;; and actor-scoped `unwind-protect` / `parameterize` override isolation.
;;;
;;; Proven in `ZeroRawBoxAndAtomicMopSafety.lean` (Theorems 1 & 2) and
;;; `zero_raw_box_and_atomic_mop_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Object Or)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ActiveDynamicConfigHandleType
  ActiveDynamicConfigContract
  ActiveDynamicConfigCap.
  make-active-dynamic-config-capability
  active-dynamic-config-capability?
  register-active-dynamic-config-capability!
  unregister-active-dynamic-config-capability!
  active-dynamic-config-capability
  with-active-dynamic-config-capability
  active-dynamic-config-handle)

(declare (block) (standard-bindings) (extended-bindings))

(define-type ActiveDynamicConfigHandleType
  (Or StructRecordType Object))

(define-type ActiveDynamicConfigContract
  (.mix (Record runtime-handle: [ActiveDynamicConfigHandleType])
        CapabilitySliceContract))

(.def (ActiveDynamicConfigCap. self [CapabilitySliceBase.])
  feature-name: 'active-dynamic-config-capability
  slice-name:   'runtime.active-dynamic-config
  .contract:    ActiveDynamicConfigContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ActiveDynamicConfigCap.)))
      (qualifier policy-append)
      '(clos-mop-active-dynamic-config
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-active-dynamic-config-capability (id : :symbol) %runtime-handle)
  (let ((cap (.mix (.o provider-id:    id
                       registered?:    #t
                       runtime-handle: %runtime-handle)
                   ActiveDynamicConfigCap.)))
    (.call cap .validate!)
    cap))

(def (active-dynamic-config-capability? x) => :boolean
  (if (capability-slice-instance? x ActiveDynamicConfigCap.) #t #f))

(def (register-active-dynamic-config-capability! cap)
  (unless (active-dynamic-config-capability? cap)
    (error "register-active-dynamic-config-capability!: expected ActiveDynamicConfigCap." cap))
  (register-capability-slice! 'runtime.active-dynamic-config cap))

(def (unregister-active-dynamic-config-capability!) => :void
  (unregister-capability-slice! 'runtime.active-dynamic-config))

(def (active-dynamic-config-capability)
  (active-capability-slice 'runtime.active-dynamic-config))

(def (with-active-dynamic-config-capability cap thunk)
  (unless (active-dynamic-config-capability? cap)
    (error "with-active-dynamic-config-capability: expected ActiveDynamicConfigCap." cap))
  (with-capability-slice 'runtime.active-dynamic-config cap thunk))

(def (active-dynamic-config-handle)
  (let ((cap (active-capability-slice 'runtime.active-dynamic-config)))
    (and cap (.@ cap runtime-handle))))

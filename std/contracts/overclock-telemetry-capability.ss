;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Overclock & Self-Evolution Telemetry Capability Slice
;;; (`std/contracts/overclock-telemetry-capability.ss`).
;;;
;;; Replaces the non-atomic `(box #f)` provider cell in
;;; `runtime/residency/overclock-telemetry.ss` with Kontinuum's native
;;; `:clan/poo/mop` capability protocol backed by atomic acquire-release
;;; `Std.Contracts` slice publication and actor-scoped `unwind-protect`
;;; override isolation.
;;;
;;; Proven in `RuntimeDiMopAndBuildSpecSafety.lean` (Theorems 1, 4) and
;;; `runtime_di_mop_and_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  OverclockTelemetryContract
  OverclockTelemetryCap.
  make-overclock-telemetry-capability
  overclock-telemetry-capability?
  register-overclock-telemetry-capability!
  unregister-overclock-telemetry-capability!
  active-overclock-telemetry-capability
  with-overclock-telemetry-capability
  invoke-overclock-telemetry-snapshot-cap!)

(declare (block) (standard-bindings) (extended-bindings))

(define-type OverclockTelemetryContract
  (.mix (Record telemetry-snapshot: [ProcedureType])
        CapabilitySliceContract))

(.def (OverclockTelemetryCap. self [CapabilitySliceBase.])
  feature-name: 'overclock-telemetry-capability
  slice-name:   'residency.overclock-telemetry
  .contract:    OverclockTelemetryContract)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype OverclockTelemetryCap.)))
      (qualifier policy-append)
      '(clos-mop-overclock-telemetry
        atomic-release-acquire-publication
        scoped-actor-isolation))))

(def (make-overclock-telemetry-capability (id : :symbol) %telemetry-snapshot)
  (let ((cap (.mix (.o provider-id:        id
                       registered?:        #t
                       telemetry-snapshot: %telemetry-snapshot)
                   OverclockTelemetryCap.)))
    (.call cap .validate!)
    cap))

(def (overclock-telemetry-capability? x) => :boolean
  (capability-slice-instance? x OverclockTelemetryCap.))

(def (register-overclock-telemetry-capability! cap)
  (unless (overclock-telemetry-capability? cap)
    (error "register-overclock-telemetry-capability!: expected OverclockTelemetryCap." cap))
  (register-capability-slice! 'residency.overclock-telemetry cap))

(def (unregister-overclock-telemetry-capability!)
  (unregister-capability-slice! 'residency.overclock-telemetry))

(def (active-overclock-telemetry-capability)
  (active-capability-slice 'residency.overclock-telemetry))

(def (with-overclock-telemetry-capability cap thunk)
  (unless (overclock-telemetry-capability? cap)
    (error "with-overclock-telemetry-capability: expected OverclockTelemetryCap." cap))
  (with-capability-slice 'residency.overclock-telemetry cap thunk))

(def (invoke-overclock-telemetry-snapshot-cap! fallback-fn)
  (let ((cap (active-capability-slice 'residency.overclock-telemetry)))
    (if cap
      ((.@ cap telemetry-snapshot))
      (fallback-fn))))

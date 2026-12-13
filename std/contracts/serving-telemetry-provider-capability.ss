;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Serving Telemetry & Health Provider Capability Slices
;;; (`std/contracts/serving-telemetry-provider-capability.ss`).
;;;
;;; Replaces the non-atomic `(box #f)` globals `%ensemble-health-provider` and
;;; `%decision-head-telemetry-provider` in `server/wire/metrics-hooks.ss` with
;;; Kontinuum's native `:clan/poo/mop` capability protocol:
;;;   - Slice `'server.ensemble-health-provider` (fallback `(hash ("enabled" #f))`)
;;;   - Slice `'server.decision-head-telemetry-provider` (fallback `(hash ("mounted" #f))`)
;;;   - Wait-free atomic release-acquire `Std.Contracts` publication
;;;   - Fail-closed validation on registration (rejects non-procedure/non-`#f`)
;;;     and fail-closed payload validation (provider must return a `hash-table?`)
;;;   - Actor-scoped `unwind-protect` / `parameterize` override isolation.
;;;
;;; Proven in `ServerMopAndBijectiveBuildSpecSafety.lean` (Theorems 1 & 2) and
;;; `server_mop_and_bijective_build_spec_negative_mutants.qnt` (6/6 NEG).
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record)
        (only-in :clan/poo/mop .defmethod prototype)
        "types.ss"
        "protocols.ss"
        "capability-mop.ss")

(export
  ServingTelemetryProviderContract
  ServingTelemetryProviderCap.
  EnsembleHealthProviderCap.
  DecisionHeadTelemetryProviderCap.
  make-ensemble-health-provider-capability
  make-decision-head-telemetry-provider-capability
  serving-telemetry-provider-capability?
  register-ensemble-health-provider-capability!
  unregister-ensemble-health-provider-capability!
  active-ensemble-health-provider-capability
  with-ensemble-health-provider-capability
  query-ensemble-health-payload
  register-decision-head-telemetry-provider-capability!
  unregister-decision-head-telemetry-provider-capability!
  active-decision-head-telemetry-provider-capability
  with-decision-head-telemetry-provider-capability
  query-decision-head-telemetry-payload)

(declare (block) (standard-bindings) (extended-bindings))

(define-type ServingTelemetryProviderContract
  (.mix (Record query-payload: [ProcedureType])
        CapabilitySliceContract))

(.def (ServingTelemetryProviderCap. self [CapabilitySliceBase.])
  feature-name: 'serving-telemetry-provider-capability
  slice-name:   'server.telemetry-provider
  .contract:    ServingTelemetryProviderContract)

(.def (EnsembleHealthProviderCap. self [ServingTelemetryProviderCap.])
  feature-name: 'ensemble-health-provider-capability
  slice-name:   'server.ensemble-health-provider)

(.def (DecisionHeadTelemetryProviderCap. self [ServingTelemetryProviderCap.])
  feature-name: 'decision-head-telemetry-provider-capability
  slice-name:   'server.decision-head-telemetry-provider)

(without-observation
  (lambda ()
    (.defmethod (engine-capabilities (cap (prototype ServingTelemetryProviderCap.)))
      (qualifier policy-append)
      '(clos-mop-serving-telemetry-provider
        atomic-release-acquire-publication
        fail-closed-hash-payload
        scoped-actor-isolation))
    (.defmethod (engine-capabilities (cap (prototype EnsembleHealthProviderCap.)))
      (qualifier policy-append)
      '(ensemble-health-probe))
    (.defmethod (engine-capabilities (cap (prototype DecisionHeadTelemetryProviderCap.)))
      (qualifier policy-append)
      '(decision-head-telemetry-probe))))

(def (make-ensemble-health-provider-capability (id : :symbol) query-fn)
  (unless (procedure? query-fn)
    (error "make-ensemble-health-provider-capability: expected procedure" query-fn))
  (let ((cap (.mix (.o provider-id:   id
                       registered?:   #t
                       query-payload: query-fn)
                   EnsembleHealthProviderCap.)))
    (.call cap .validate!)
    cap))

(def (make-decision-head-telemetry-provider-capability (id : :symbol) query-fn)
  (unless (procedure? query-fn)
    (error "make-decision-head-telemetry-provider-capability: expected procedure" query-fn))
  (let ((cap (.mix (.o provider-id:   id
                       registered?:   #t
                       query-payload: query-fn)
                   DecisionHeadTelemetryProviderCap.)))
    (.call cap .validate!)
    cap))

(def (serving-telemetry-provider-capability? x) => :boolean
  (if (capability-slice-instance? x ServingTelemetryProviderCap.) #t #f))

(def (register-ensemble-health-provider-capability! cap)
  (unless (capability-slice-instance? cap EnsembleHealthProviderCap.)
    (error "register-ensemble-health-provider-capability!: expected EnsembleHealthProviderCap." cap))
  (register-capability-slice! 'server.ensemble-health-provider cap))

(def (unregister-ensemble-health-provider-capability!) => :void
  (unregister-capability-slice! 'server.ensemble-health-provider))

(def (active-ensemble-health-provider-capability)
  (active-capability-slice 'server.ensemble-health-provider))

(def (with-ensemble-health-provider-capability cap thunk)
  (unless (capability-slice-instance? cap EnsembleHealthProviderCap.)
    (error "with-ensemble-health-provider-capability: expected EnsembleHealthProviderCap." cap))
  (with-capability-slice 'server.ensemble-health-provider cap thunk))

(def (query-ensemble-health-payload)
  (let ((cap (active-capability-slice 'server.ensemble-health-provider)))
    (if cap
      (let ((res ((.@ cap query-payload))))
        (unless (hash-table? res)
          (error "query-ensemble-health-payload: provider returned non-hash-table payload" res))
        res)
      (hash ("enabled" #f)))))

(def (register-decision-head-telemetry-provider-capability! cap)
  (unless (capability-slice-instance? cap DecisionHeadTelemetryProviderCap.)
    (error "register-decision-head-telemetry-provider-capability!: expected DecisionHeadTelemetryProviderCap." cap))
  (register-capability-slice! 'server.decision-head-telemetry-provider cap))

(def (unregister-decision-head-telemetry-provider-capability!) => :void
  (unregister-capability-slice! 'server.decision-head-telemetry-provider))

(def (active-decision-head-telemetry-provider-capability)
  (active-capability-slice 'server.decision-head-telemetry-provider))

(def (with-decision-head-telemetry-provider-capability cap thunk)
  (unless (capability-slice-instance? cap DecisionHeadTelemetryProviderCap.)
    (error "with-decision-head-telemetry-provider-capability: expected DecisionHeadTelemetryProviderCap." cap))
  (with-capability-slice 'server.decision-head-telemetry-provider cap thunk))

(def (query-decision-head-telemetry-payload)
  (let ((cap (active-capability-slice 'server.decision-head-telemetry-provider)))
    (if cap
      (let ((res ((.@ cap query-payload))))
        (unless (hash-table? res)
          (error "query-decision-head-telemetry-payload: provider returned non-hash-table payload" res))
        res)
      (hash ("mounted" #f)))))

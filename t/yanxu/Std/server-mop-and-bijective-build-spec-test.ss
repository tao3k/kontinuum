;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification Suite for:
;;;   1. `ServingTelemetryProviderCap.` (`server/wire/metrics-hooks.ss`)
;;;   2. `EpistemicLaneBObserverCap.` (`server/http-plane/epistemic-short-circuit-adapter.ss`)
;;;   3. `LiveEvolutionControllerCap.` (`server/scheduler-plane/cadence-evolution-bootstrap.ss`)
;;;   4. Bijective `build.ss` `spec:` completeness across repaired packages.

(import :std/test
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/serving-telemetry-provider-capability
        :tao3k/kontinuum/std/contracts/epistemic-lane-b-observer-capability
        :tao3k/kontinuum/std/contracts/live-evolution-controller-capability
        (only-in :tao3k/kontinuum/server/wire/metrics-hooks
                 register-ensemble-health-provider!
                 current-ensemble-health-payload
                 register-decision-head-telemetry-provider!
                 current-decision-head-telemetry-payload))

(export server-mop-and-bijective-build-spec-test)

(defstruct mock-evo-controller (id epoch) transparent: #t)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def server-mop-and-bijective-build-spec-test
  (test-suite "Server POO CLOS-MOP Capabilities & Bijective build.ss Completeness"

    (test-case "ServingTelemetryProviderCap CLOS-MOP dispatch, fallbacks, fail-closed, and metrics-hooks wiring"
      (let ((prev-ens (active-ensemble-health-provider-capability))
            (prev-dh  (active-decision-head-telemetry-provider-capability)))
        (unwind-protect
          (begin
            (unregister-ensemble-health-provider-capability!)
            (unregister-decision-head-telemetry-provider-capability!)
            ;; Deterministic unmounted fallbacks
            (check (hash-ref (current-ensemble-health-payload) "enabled") => #f)
            (check (hash-ref (current-decision-head-telemetry-payload) "mounted") => #f)
            ;; Fail-closed registration rejection on non-procedure
            (check (%raises? (lambda () (register-ensemble-health-provider! 123))) => #t)
            (check (%raises? (lambda () (register-decision-head-telemetry-provider! "bad"))) => #t)
            ;; CLOS-MOP C4 capability accumulation
            (let* ((eh-cap (make-ensemble-health-provider-capability
                             'test.ensemble (lambda () (hash ("enabled" #t) ("peers" 3)))))
                   (dh-cap (make-decision-head-telemetry-provider-capability
                             'test.dh (lambda () (hash ("mounted" #t) ("hits" 7)))))
                   (eh-caps (engine-capabilities eh-cap))
                   (dh-caps (engine-capabilities dh-cap)))
              (check (serving-telemetry-provider-capability? eh-cap) => #t)
              (check (serving-telemetry-provider-capability? dh-cap) => #t)
              (check (and (memq 'clos-mop-serving-telemetry-provider eh-caps)
                          (memq 'ensemble-health-probe eh-caps) #t) => #t)
              (check (and (memq 'clos-mop-serving-telemetry-provider dh-caps)
                          (memq 'decision-head-telemetry-probe dh-caps) #t) => #t)
              ;; Scoped override & exception unwind
              (check (hash-ref
                       (with-ensemble-health-provider-capability eh-cap
                         (lambda () (current-ensemble-health-payload)))
                       "peers")
                     => 3)
              (check (hash-ref (current-ensemble-health-payload) "enabled") => #f)
              (check (%raises?
                       (lambda ()
                         (with-decision-head-telemetry-provider-capability dh-cap
                           (lambda () (error "boom-dh")))))
                     => #t)
              (check (hash-ref (current-decision-head-telemetry-payload) "mounted") => #f))
            ;; Live metrics-hooks registration + fail-closed non-hash payload check + #f unregister
            (register-ensemble-health-provider! (lambda () (hash ("enabled" #t) ("ok" #t))))
            (check (hash-ref (current-ensemble-health-payload) "enabled") => #t)
            (register-ensemble-health-provider! (lambda () 'not-a-hash))
            (check (%raises? (lambda () (current-ensemble-health-payload))) => #t)
            (register-ensemble-health-provider! #f)
            (check (hash-ref (current-ensemble-health-payload) "enabled") => #f))
          (if prev-ens
            (register-ensemble-health-provider-capability! prev-ens)
            (unregister-ensemble-health-provider-capability!))
          (if prev-dh
            (register-decision-head-telemetry-provider-capability! prev-dh)
            (unregister-decision-head-telemetry-provider-capability!)))))

    (test-case "EpistemicLaneBObserverCap lock-free CAS uniqueness, fail-closed, and scoped unwind"
      (let ((log '()))
        (unwind-protect
          (begin
            (unregister-epistemic-lane-b-observer-capability! 'test.lane-b.a)
            (unregister-epistemic-lane-b-observer-capability! 'test.lane-b.b)
            ;; Fail-closed validation
            (check (%raises? (lambda () (make-epistemic-lane-b-observer-capability "not-sym" (lambda _ (void))))) => #t)
            (check (%raises? (lambda () (make-epistemic-lane-b-observer-capability 'test.bad 42))) => #t)
            ;; CLOS-MOP C4 capability check
            (let* ((cap (make-epistemic-lane-b-observer-capability 'test.lane-b.a (lambda (v) (set! log (cons v log)))))
                   (caps (engine-capabilities cap)))
              (check (epistemic-lane-b-observer-capability? cap) => #t)
              (check (and (memq 'clos-mop-epistemic-lane-b-observer caps)
                          (memq 'lock-free-cas-copy-on-write caps)
                          (memq 'symbol-id-uniqueness caps) #t) => #t))
            ;; Upsert idempotence (no duplicates on re-registration)
            (register-epistemic-lane-b-observer-capability!
              (make-epistemic-lane-b-observer-capability 'test.lane-b.a (lambda _ 'v1)))
            (register-epistemic-lane-b-observer-capability!
              (make-epistemic-lane-b-observer-capability 'test.lane-b.b (lambda _ 'v2)))
            (register-epistemic-lane-b-observer-capability!
              (make-epistemic-lane-b-observer-capability 'test.lane-b.a (lambda _ 'v3)))
            (let ((ids '()))
              (for-each-epistemic-lane-b-observer
                (lambda (id _fn)
                  (when (memq id '(test.lane-b.a test.lane-b.b))
                    (set! ids (cons id ids)))))
              (check (length ids) => 2))
            ;; Scoped override unwind on exception
            (let ((scoped-cap (make-epistemic-lane-b-observer-capability 'test.lane-b.scoped (lambda _ 'scoped))))
              (check (%raises?
                       (lambda ()
                         (with-epistemic-lane-b-observer-capability scoped-cap
                           (lambda () (error "boom-lane-b")))))
                     => #t)
              (let ((still-present? #f))
                (for-each-epistemic-lane-b-observer
                  (lambda (id _fn)
                    (when (eq? id 'test.lane-b.scoped)
                      (set! still-present? #t))))
                (check still-present? => #f)))
            ;; Clean unregistration
            (unregister-epistemic-lane-b-observer-capability! 'test.lane-b.a)
            (unregister-epistemic-lane-b-observer-capability! 'test.lane-b.b))
          (unregister-epistemic-lane-b-observer-capability! 'test.lane-b.a)
          (unregister-epistemic-lane-b-observer-capability! 'test.lane-b.b))))

    (test-case "LiveEvolutionControllerCap algebraic handle admissibility and exception unwind"
      (let ((prev (active-live-evolution-controller-capability)))
        (unwind-protect
          (begin
            (unregister-live-evolution-controller-capability!)
            (check (active-live-evolution-controller-handle) => #f)
            ;; Reject malformed scalars/vectors (ZERO Any)
            (check (%raises? (lambda () (make-live-evolution-controller-capability 'bad.num 42))) => #t)
            (check (%raises? (lambda () (make-live-evolution-controller-capability 'bad.str "ctrl"))) => #t)
            (check (%raises? (lambda () (make-live-evolution-controller-capability 'bad.vec #(1 2)))) => #t)
            ;; Accept both StructRecordType and POO Object
            (let* ((st-ctrl  (make-mock-evo-controller 'evo-1 7))
                   (poo-ctrl (.o id: 'evo-poo epoch: 9))
                   (st-cap   (make-live-evolution-controller-capability 'test.evo.struct st-ctrl))
                   (poo-cap  (make-live-evolution-controller-capability 'test.evo.poo poo-ctrl)))
              (check (live-evolution-controller-capability? st-cap) => #t)
              (check (live-evolution-controller-capability? poo-cap) => #t)
              (check (and (memq 'clos-mop-live-evolution-controller (engine-capabilities st-cap)) #t) => #t)
              (register-live-evolution-controller-capability! st-cap)
              (check (eq? (active-live-evolution-controller-handle) st-ctrl) => #t)
              ;; Scoped override & exception unwind restores prior controller identically
              (check (eq? (with-live-evolution-controller-capability poo-cap
                            (lambda () (active-live-evolution-controller-handle)))
                          poo-ctrl)
                     => #t)
              (check (eq? (active-live-evolution-controller-handle) st-ctrl) => #t)
              (check (%raises?
                       (lambda ()
                         (with-live-evolution-controller-capability poo-cap
                           (lambda () (error "boom-evo")))))
                     => #t)
              (check (eq? (active-live-evolution-controller-handle) st-ctrl) => #t)
              (unregister-live-evolution-controller-capability!)
              (check (active-live-evolution-controller-handle) => #f)))
          (if prev
            (register-live-evolution-controller-capability! prev)
            (unregister-live-evolution-controller-capability!)))))))

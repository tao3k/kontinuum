;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0134:
;;;   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure (`HTTP 429`)
;;;   & Async-Signal-Safe OS Signal Auto-Drain.
;;;
;;; Exposes 5 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/http-plane/features/microkernel-gateway/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 + strict SSE `unified-http-listener.ss`):
;;;   - `GET  /v1/emmu/healthz`
;;;   - `GET  /v1/emmu/readyz`
;;;   - `GET  /v1/emmu/metrics`
;;;   - `POST /v1/emmu/sessions/quota/admit`
;;;   - `POST /v1/emmu/sessions/signal/trigger`
;;; Synchronized with:
;;;   - `docs/40-49-specs/46.01-single-host-silicon-overlap-and-vsync-serving.org`
;;;   - `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ +rc-max-ts-ms+ rc-opt-exact-int rc-any-invalid?)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export dispatch-emmu-observability-quota-route
        reset-emmu-observability-quota-serving!
        current-emmu-observability-quota-controller
        oqd-route-admitted?
        oqd-quota-action-admitted?
        oqd-parse-signal-kind
        EmmuObservabilityQuotaServingContract.
        emmu-observability-quota-serving-sealed?)

(def *oqd-serving-cell* (create-serving-singleton-cell 'oqd-serving-state 0))

(def +oqd-quota-actions-lut+
  (hash ("admit"     'admit)
        ("configure" 'configure)
        ("release"   'release)))

(def +oqd-signals-lut+
  (hash ("SIGTERM" 'sigterm)
        ("sigterm" 'sigterm)
        ("SIGINT"  'sigint)
        ("sigint"  'sigint)))

(def (oqd-route-admitted? (method : :string) (path : :string)) => :boolean
  (cond
   ((string=? method "GET")
    (or (string=? path "/v1/emmu/healthz")
        (string=? path "/v1/emmu/readyz")
        (string=? path "/v1/emmu/metrics")))
   ((string=? method "POST")
    (or (string=? path "/v1/emmu/sessions/quota/admit")
        (string=? path "/v1/emmu/sessions/signal/trigger")))
   (else #f)))

(def (oqd-quota-action-admitted? action) => :boolean
  (and (string? action) (hash-key? +oqd-quota-actions-lut+ action)))

(def (oqd-parse-signal-kind sig-str)
  (if (string? sig-str)
    (hash-ref +oqd-signals-lut+ sig-str 'invalid)
    'invalid))

;; Zero-copy JSON envelope helper (caller always supplies a fresh local hash).
(def (%oqd-json (ok? : :boolean) (code : :fixnum) ht)
  (hash-put! ht "ok" ok?)
  (values code "application/json" (tl-to-json ht)))

(def (current-emmu-observability-quota-controller)
  (serving-cell-get-or-init!
    *oqd-serving-cell*
    make-observability-quota-controller
    valid?: ObservabilityQuotaController?))

(def (reset-emmu-observability-quota-serving!
       max-sessions: (max-sessions 4)
       max-bytes: (max-bytes (* 64 1024 1024))
       max-tokens: (max-tokens 16384))
  (reset-emmu-signal-latch!)
  (serving-cell-swap!
    *oqd-serving-cell*
    (make-observability-quota-controller
      max-sessions: max-sessions
      max-bytes: max-bytes
      max-tokens: max-tokens)
    valid?: ObservabilityQuotaController?)
  (void))

(def (%probe->hash probe)
  (hash ("hardware_oqd_caps" (observability-quota-drain-caps))
        ("liveness_ok" (cdr (assq 'liveness-ok? probe)))
        ("liveness_http" (cdr (assq 'liveness-http probe)))
        ("readiness_ok" (cdr (assq 'readiness-ok? probe)))
        ("readiness_http" (cdr (assq 'readiness-http probe)))
        ("probe_status" (symbol->string (cdr (assq 'probe-status probe))))
        ("should_trigger_auto_drain" (cdr (assq 'should-trigger-auto-drain? probe)))
        ("signal_state" (symbol->string (cdr (assq 'signal-state probe))))
        ("signal_count" (cdr (assq 'signal-count probe)))
        ("drain_state" (symbol->string (cdr (assq 'drain-state probe))))
        ("lock_held" (cdr (assq 'lock-held? probe)))
        ("bank_conservation_ok" (cdr (assq 'bank-conservation-ok? probe)))))

(def (%quota->hash qinfo)
  (hash ("hardware_oqd_caps" (observability-quota-drain-caps))
        ("admitted" (cdr (assq 'admitted? qinfo)))
        ("status" (symbol->string (cdr (assq 'status qinfo))))
        ("http_status" (cdr (assq 'http-status qinfo)))
        ("retry_after_secs" (cdr (assq 'retry-after-secs qinfo)))
        ("tenant_domain" (cdr (assq 'tenant-domain qinfo)))
        ("active_sessions" (cdr (assq 'active-sessions qinfo)))
        ("used_bytes" (cdr (assq 'used-bytes qinfo)))
        ("used_tokens" (cdr (assq 'used-tokens qinfo)))
        ("max_sessions" (cdr (assq 'max-sessions qinfo)))
        ("max_bytes" (cdr (assq 'max-bytes qinfo)))
        ("max_tokens" (cdr (assq 'max-tokens qinfo)))))

(def (dispatch-emmu-observability-quota-route (method : :string)
                                              (path : :string)
                                              (body : :string)
                                              firewall-quarantined?-fn: (fw-q? #f))
  ;; direct path zero-singleton-touch exit on unmatched routes!
  (if (not (oqd-route-admitted? method path))
    #f
    (cond
     ;; 1. GET /v1/emmu/healthz — Separated Liveness Probe (200 while alive, even draining)
     ((and (string=? method "GET") (string=? path "/v1/emmu/healthz"))
      (let* ((ctrl  (current-emmu-observability-quota-controller))
             (coord (current-emmu-graceful-drain-coordinator))
             (bank  (current-emmu-resumable-silicon-bank))
             (probe (evaluate-emmu-probes ctrl coord bank probe-kind: 'healthz))
             (http  (cdr (assq 'liveness-http probe)))
             (ok?   (cdr (assq 'liveness-ok? probe))))
        (%oqd-json ok? http (%probe->hash probe))))

     ;; 2. GET /v1/emmu/readyz — Separated Readiness Probe (200 active+locked+armed, else 503)
     ((and (string=? method "GET") (string=? path "/v1/emmu/readyz"))
      (let* ((ctrl  (current-emmu-observability-quota-controller))
             (coord (current-emmu-graceful-drain-coordinator))
             (bank  (current-emmu-resumable-silicon-bank))
             (probe (evaluate-emmu-probes ctrl coord bank probe-kind: 'readyz))
             (http  (cdr (assq 'readiness-http probe)))
             (ok?   (cdr (assq 'readiness-ok? probe))))
        (%oqd-json ok? http (%probe->hash probe))))

     ;; 3. GET /v1/emmu/metrics — Live Prometheus 0.0.4 Metrics Exposition
     ((and (string=? method "GET") (string=? path "/v1/emmu/metrics"))
      (let ((ctrl  (current-emmu-observability-quota-controller))
            (coord (current-emmu-graceful-drain-coordinator))
            (store (current-emmu-durable-checkpoint-store))
            (bank  (current-emmu-resumable-silicon-bank)))
        (values 200
                "text/plain; version=0.0.4; charset=utf-8"
                (render-emmu-prometheus-metrics ctrl coord store bank))))

     ;; 4. POST /v1/emmu/sessions/quota/admit — Per-Tenant Quota Admit / Release / Configure
     ((and (string=? method "POST") (string=? path "/v1/emmu/sessions/quota/admit"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%oqd-json #f 400 (hash ("error" "invalid-json-body")))
          (let* ((tenant   (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+))
                 (raw-act  (hash-ref j "action" #f))
                 (action   (if (not raw-act) "admit" raw-act))
                 (act-sym  (and (string? action) (hash-get +oqd-quota-actions-lut+ action))))
            (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%oqd-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((and (procedure? fw-q?) (fw-q? tenant))
              (%oqd-json #f 403 (hash ("error" "tenant-quarantined")
                                      ("tenant_domain" tenant))))
             ((not act-sym)
              (%oqd-json #f 400 (hash ("error" "invalid-quota-action"))))
             ((eq? act-sym 'configure)
              (let ((ctrl (current-emmu-observability-quota-controller))
                    (ms   (rc-opt-exact-int j "max_sessions" 4 0 +rc-max-ts-ms+))
                    (mb   (rc-opt-exact-int j "max_bytes" (* 64 1024 1024) 0 +rc-max-ts-ms+))
                    (mt   (rc-opt-exact-int j "max_tokens" 16384 0 +rc-max-ts-ms+)))
                (if (or (rc-any-invalid? (list ms mb mt))
                        (not (configure-tenant-quota-limits! ctrl ms mb mt)))
                  (%oqd-json #f 400 (hash ("error" "invalid-quota-limits")))
                  (%oqd-json #t 200
                             (hash ("action" "configure")
                                   ("tenant_domain" tenant)
                                   ("max_sessions" ms)
                                   ("max_bytes" mb)
                                   ("max_tokens" mt))))))
             ((eq? act-sym 'release)
              (let ((ctrl (current-emmu-observability-quota-controller))
                    (rs   (rc-opt-exact-int j "rel_sessions" 1 0 +rc-max-ts-ms+))
                    (rb   (rc-opt-exact-int j "rel_bytes" 0 0 +rc-max-ts-ms+))
                    (rt   (rc-opt-exact-int j "rel_tokens" 0 0 +rc-max-ts-ms+)))
                (if (rc-any-invalid? (list rs rb rt))
                  (%oqd-json #f 400 (hash ("error" "invalid-quota-params")))
                  (let ((rinfo (release-tenant-silicon-quota! ctrl tenant rs rb rt)))
                    (%oqd-json #t 200
                               (hash ("action" "release")
                                     ("tenant_domain" tenant)
                                     ("active_sessions" (cdr (assq 'active-sessions rinfo)))
                                     ("used_bytes" (cdr (assq 'used-bytes rinfo)))
                                     ("used_tokens" (cdr (assq 'used-tokens rinfo)))
                                     ("underflow_clamped" (cdr (assq 'underflow-clamped? rinfo)))))))))
             (else
              (let ((ctrl  (current-emmu-observability-quota-controller))
                    (coord (current-emmu-graceful-drain-coordinator))
                    (rs    (rc-opt-exact-int j "req_sessions" 1 0 +rc-max-ts-ms+))
                    (rb    (rc-opt-exact-int j "req_bytes" 4096 0 +rc-max-ts-ms+))
                    (rt    (rc-opt-exact-int j "req_tokens" 64 0 +rc-max-ts-ms+)))
                (if (rc-any-invalid? (list rs rb rt))
                  (%oqd-json #f 400 (hash ("error" "invalid-quota-params")))
                  (let-values (((ok? code qinfo)
                                (admit-tenant-silicon-quota! ctrl coord tenant rs rb rt)))
                    (%oqd-json ok? code (%quota->hash qinfo)))))))))))

     ;; 5. POST /v1/emmu/sessions/signal/trigger — Real POSIX SIGTERM/SIGINT Auto-Drain
     ((and (string=? method "POST") (string=? path "/v1/emmu/sessions/signal/trigger"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%oqd-json #f 400 (hash ("error" "invalid-json-body")))
          (let* ((tenant  (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+))
                 (raw-sig (hash-ref j "signal" #f))
                 (sig-str (if (not raw-sig) "SIGTERM" raw-sig))
                 (sig-sym (oqd-parse-signal-kind sig-str)))
            (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%oqd-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
             ((and (procedure? fw-q?) (fw-q? tenant))
              (%oqd-json #f 403 (hash ("error" "tenant-quarantined")
                                      ("tenant_domain" tenant))))
             ((eq? sig-sym 'invalid)
              (%oqd-json #f 400 (hash ("error" "invalid-signal-kind")
                                      ("signal_state" (symbol->string (poll-emmu-signal-state))))))
             (else
              (let ((ctrl  (current-emmu-observability-quota-controller))
                    (coord (current-emmu-graceful-drain-coordinator))
                    (store (current-emmu-durable-checkpoint-store))
                    (bank  (current-emmu-resumable-silicon-bank)))
                (let-values (((ok? code info)
                              (trigger-signal-auto-drain! ctrl coord store bank sig-kind: sig-sym)))
                  (if (not ok?)
                    (%oqd-json #f code
                               (hash ("error" (let ((p (assq 'error info)))
                                                (if p (cdr p) "auto-drain-failed")))
                                     ("signal_state" (symbol->string (poll-emmu-signal-state)))))
                    (let* ((dres (let ((p (assq 'drain-result info))) (and p (cdr p))))
                           (tkt  (and dres (let ((p (assq 'ticket dres))) (and p (cdr p)))))
                           (post (let ((p (assq 'post-probe info))) (and p (cdr p)))))
                      (%oqd-json
                        #t code
                        (hash ("tenant_domain" tenant)
                              ("auto_drained" #t)
                              ("signal_state" (symbol->string (poll-emmu-signal-state)))
                              ("signal_count" (emmu-signal-count))
                              ("post_readiness_http" (if post (cdr (assq 'readiness-http post)) 503))
                              ("post_liveness_http" (if post (cdr (assq 'liveness-http post)) 200))
                              ("sealed_sessions_count" (if dres (cdr (assq 'sealed-sessions-count dres)) 0))
                              ("remaining_active_slots" (if dres (cdr (assq 'remaining-active-slots dres)) 0))
                              ("remaining_open_handles" (if dres (cdr (assq 'remaining-open-handles dres)) 0))
                              ("handoff_ticket" (if (GracefulHandoffTicket? tkt)
                                                  (handoff-ticket->hash tkt)
                                                  #f))))))))))))))

     (else #f))))

;; Eagerly sealed POO contract facade (`p8` multicore safe, zero lazy init race).
(.def (EmmuObservabilityQuotaServingContract. self)
  contract-version:        'emmu-observability-quota-serving-v2
  route-count:             5
  quota-action-count:      3
  signal-kind-count:       2
  fail-closed-zero-tenant?: #t
  fail-closed-action?:     #t
  fail-closed-signal?:     #t)

(force-object EmmuObservabilityQuotaServingContract.)

(def (emmu-observability-quota-serving-sealed?) => :boolean
  (and (eq? (.@ EmmuObservabilityQuotaServingContract. contract-version) 'emmu-observability-quota-serving-v2)
       (fx= (.@ EmmuObservabilityQuotaServingContract. route-count) 5)
       (fx= (.@ EmmuObservabilityQuotaServingContract. quota-action-count) (hash-length +oqd-quota-actions-lut+))
       (fx= (.@ EmmuObservabilityQuotaServingContract. signal-kind-count) 2)
       (eq? (.@ EmmuObservabilityQuotaServingContract. fail-closed-zero-tenant?) #t)
       (eq? (.@ EmmuObservabilityQuotaServingContract. fail-closed-action?) #t)
       (eq? (.@ EmmuObservabilityQuotaServingContract. fail-closed-signal?) #t)))

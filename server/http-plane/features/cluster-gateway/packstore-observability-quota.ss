;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Production Observability & Tenant Quota Governance —
;;; Prometheus `/metrics` Text Exposition (`text/plain; version=0.0.4`),
;;; Per-Tenant PackStore Cluster Quota & `HTTP 429` Backpressure Gate
;;; (`--max-clusters-per-tenant N`), and Runtime Online Diagnostics Snapshot
;;; (`GET /v1/8d/diagnostics`) (`server/http-plane/features/cluster-gateway/packstore-observability-quota.ss`,
;;; `REQ-IDWR-89`, 254-Mutant / 36th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json` for JSON, explicit CLI args).

(export MeshPackstoreObservabilityQuota.
        observability-error-hash
        observability-status-line
        observability-format-prometheus-metrics
        observability-diagnostics-json-hash
        observability-try-http-route!
        packstore-observability-quota-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/paged-multiturn-bank
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon)

(.def (MeshPackstoreObservabilityQuota. self)
  cache-engine: 'emmu-cache
  role:         'packstore-observability-quota-governance)

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (observability-status-line code)
  (cond ((= code 401) "401 Unauthorized")
        ((= code 403) "403 Forbidden")
        ((= code 404) "404 Not Found")
        ((= code 409) "409 Conflict")
        ((= code 429) "429 Too Many Requests")
        ((= code 503) "503 Service Unavailable")
        (else "400 Bad Request")))

(def (observability-error-hash res)
  (let* ((code (%aref res 'status 400))
         (base `(("ok"           . #f)
                 ("error"        . ,(%aref res 'error "request_failed"))
                 ("cache_engine" . "emmu-cache"))))
    (cond
     ((and (= code 429) (assoc 'retry-after res))
      (list->hash-table
        (append base
                `(("tenant_domain"    . ,(%aref res 'tenant-domain 0))
                  ("retry_after_sec"  . ,(%aref res 'retry-after 1))
                  ("rate_limit_rpm"   . ,(%aref res 'rate-limit-rpm 0))
                  ("rate_limit_burst" . ,(%aref res 'rate-limit-burst 0))))))
     ((= code 429)
      (list->hash-table
        (append base
                `(("tenant_domain"           . ,(%aref res 'tenant-domain 0))
                  ("current_clusters"        . ,(%aref res 'current-clusters 0))
                  ("max_clusters_per_tenant" . ,(%aref res 'max-clusters-per-tenant 0))))))
     ((and (= code 403) (assoc 'tenant-domain res))
      (list->hash-table
        (append base `(("tenant_domain" . ,(%aref res 'tenant-domain 0))))))
     (else
      (list->hash-table base)))))

(def (%prom-metric name mtype help val)
  (string-append "# HELP " name " " help "\n"
                 "# TYPE " name " " mtype "\n"
                 name " " (number->string val) "\n"))

(def (%prom-tenant-lines tenant-counts)
  (let ((out (open-output-string)))
    (display "# HELP kontinuum_idwr_tenant_clusters Live PackStore and RAM clusters per tenant domain\n" out)
    (display "# TYPE kontinuum_idwr_tenant_clusters gauge\n" out)
    (for-each
      (lambda (entry)
        (display "kontinuum_idwr_tenant_clusters{tenant_domain=\"" out)
        (display (number->string (car entry)) out)
        (display "\"} " out)
        (display (number->string (cdr entry)) out)
        (display "\n" out))
      tenant-counts)
    (get-output-string out)))

;; Lock-free Prometheus 0.0.4 text exposition (`GET /metrics`).
(def (observability-format-prometheus-metrics gw t)
  (let* ((ec  (.@ gw emmu-cache))
         (ps  (emmu-cache-pack-stats-alist ec))
         (tcs (paged-multiturn-all-tenant-counts (.@ gw paged-bank))))
    (string-append
      (%prom-metric "kontinuum_idwr_requests_total" "counter"
                    "Total OpenAI chat completion requests served"
                    (%aref t 'total-requests 0))
      (%prom-metric "kontinuum_idwr_tokens_streamed_total" "counter"
                    "Total BPE tokens emitted across co-resident models"
                    (%aref t 'total-tokens-streamed 0))
      (%prom-metric "kontinuum_idwr_endo_early_exits_total" "counter"
                    "Total endogenous self-gated early exits"
                    (%aref t 'endo-early-exits 0))
      (%prom-metric "kontinuum_idwr_phys_footprint_mib" "gauge"
                    "Peak Darwin physical memory footprint in MiB"
                    (%aref t 'peak-phys-mb 0))
      (%prom-metric "kontinuum_idwr_resident_mib" "gauge"
                    "Last Darwin resident set size in MiB"
                    (%aref t 'last-resident-mb 0))
      (%prom-metric "kontinuum_idwr_metal_alloc_mib" "gauge"
                    "Peak Metal GPU allocation in MiB"
                    (%aref t 'peak-mtl-mb 0))
      (%prom-metric "kontinuum_idwr_darwin_headroom_mib" "gauge"
                    "Minimum observed Darwin memory headroom in MiB"
                    (%aref t 'darwin-headroom-mb 0))
      (%prom-metric "kontinuum_idwr_packstore_generation" "gauge"
                    "Current crash-atomic Tier-3 PackStore generation"
                    (%aref ps 'generation 0))
      (%prom-metric "kontinuum_idwr_packstore_live_entries" "gauge"
                    "Current live entries in Tier-3 Single-mmap PackStore"
                    (%aref ps 'live-entries 0))
      (%prom-metric "kontinuum_idwr_packstore_retracted_entries" "gauge"
                    "Current DRed retracted tombstones awaiting compaction"
                    (%aref ps 'retracted-entries 0))
      (%prom-metric "kontinuum_idwr_packstore_restore_syscalls_total" "counter"
                    "Total syscalls consumed during PackStore recall (invariant: 0)"
                    (%aref t 'pack-restore-syscalls 0))
      (%prom-metric "kontinuum_idwr_auto_compactions_total" "counter"
                    "Total automatic PackStore threshold compactions completed"
                    (%aref t 'auto-compactions 0))
      (%prom-metric "kontinuum_idwr_inflight_requests" "gauge"
                    "Current in-flight HTTP requests"
                    (%aref t 'inflight-requests 0))
      (%prom-metric "kontinuum_idwr_drain_503_total" "counter"
                    "Total requests rejected with 503 during graceful drain"
                    (%aref t 'drain-503-rejects 0))
      (%prom-metric "kontinuum_idwr_tenant_quota_rejects_total" "counter"
                    "Total requests rejected with HTTP 429 due to per-tenant cluster quota"
                    (%aref t 'tenant-quota-rejects 0))
      (%prom-metric "kontinuum_idwr_max_clusters_per_tenant" "gauge"
                    "Configured per-tenant cluster quota cap (0 = unlimited)"
                    (%aref t 'max-clusters-per-tenant 0))
      (%prom-metric "kontinuum_idwr_writer_lock_held" "gauge"
                    "Whether the cross-process flock single-writer lock is held (1/0)"
                    (%aref t 'writer-lock-held 0))
      (%prom-metric "kontinuum_idwr_draining" "gauge"
                    "Whether the gateway is draining for graceful shutdown (1/0)"
                    (%aref t 'gateway-draining 0))
      (%prom-metric "kontinuum_idwr_auth_policy_active" "gauge"
                    "Whether multi-tenant Bearer token auth policy is active (1/0)"
                    (%aref t 'auth-policy-active 0))
      (%prom-metric "kontinuum_idwr_auth_policy_version" "gauge"
                    "Active multi-tenant auth policy version number"
                    (%aref t 'auth-policy-version 0))
      (%prom-metric "kontinuum_idwr_auth_policy_reloads_total" "counter"
                    "Total successful zero-downtime auth policy hot reloads"
                    (%aref t 'auth-policy-reloads 0))
      (%prom-metric "kontinuum_idwr_auth_policy_reload_rejects_total" "counter"
                    "Total invalid auth policy hot reload attempts rejected with HTTP 409"
                    (%aref t 'auth-policy-rejects 0))
      (%prom-metric "kontinuum_idwr_auth_401_total" "counter"
                    "Total HTTP 401 unauthorized bearer token rejections"
                    (%aref t 'auth-401-rejects 0))
      (%prom-metric "kontinuum_idwr_auth_403_total" "counter"
                    "Total HTTP 403 forbidden tenant-domain or non-admin rejections"
                    (%aref t 'auth-403-rejects 0))
      (%prom-metric "kontinuum_idwr_rate_limit_429_total" "counter"
                    "Total HTTP 429 per-token token-bucket rate-limit rejections"
                    (%aref t 'rate-limit-429-rejects 0))
      (%prom-metric "kontinuum_idwr_audit_log_enabled" "gauge"
                    "Whether append-only JSONL security/admin audit trail is enabled (1/0)"
                    (%aref t 'audit-log-enabled 0))
      (%prom-metric "kontinuum_idwr_audit_events_total" "counter"
                    "Total structured JSONL security/admin audit events persisted"
                    (%aref t 'audit-events-total 0))
      (%prom-metric "kontinuum_idwr_audit_rotations_total" "counter"
                    "Total atomic size-threshold audit log rotations completed"
                    (%aref t 'audit-rotations-total 0))
      (%prom-metric "kontinuum_idwr_audit_chain_seq" "gauge"
                    "Latest SHA-256 hash-chained audit sequence number"
                    (%aref t 'audit-chain-seq 0))
      (%prom-metric "kontinuum_idwr_audit_tamper_detected_total" "counter"
                    "Total audit hash-chain verification failures returning HTTP 409"
                    (%aref t 'audit-tamper-detected 0))
      (%prom-metric "kontinuum_idwr_server_sleeping" "gauge"
                    "Whether the server is in vLLM-compatible sleep state (1/0)"
                    (%aref t 'server-sleeping 0))
      (%prom-metric "kontinuum_idwr_tenant_concurrency_503_total" "counter"
                    "Total HTTP 503 rejections due to per-tenant max_inflight concurrency cap"
                    (%aref t 'tenant-concurrency-503 0))
      (%prom-metric "kontinuum_idwr_responses_cross_model_transfers_total" "counter"
                    "Total OpenAI /v1/responses cross-model spectral EMMU state transfers"
                    (%aref t 'responses-cross-model 0))
      ;; Kubernetes Gateway API Inference Extension (GIE / EPP), vLLM & SGLang standard metrics
      (%prom-metric "vllm:num_requests_running" "gauge"
                    "Number of requests currently running on the server (GIE/EPP standard)"
                    (%aref t 'inflight-requests 0))
      (%prom-metric "vllm:num_requests_waiting" "gauge"
                    "Number of requests waiting in queue (GIE/EPP standard)"
                    0)
      (%prom-metric "vllm:gpu_cache_usage_perc" "gauge"
                    "GPU unified cache allocation ratio relative to 512 MiB budget (GIE/EPP standard)"
                    (/ (exact->inexact (min 512 (%aref t 'peak-mtl-mb 0))) 512.0))
      (let* ((hits   (%aref t 'responses-cache-hits 0))
             (misses (%aref t 'responses-cache-misses 0))
             (tot    (+ hits misses))
             (ratio  (if (> tot 0) (/ (exact->inexact hits) (exact->inexact tot)) 0.0)))
        (string-append
          (%prom-metric "vllm:prefix_cache_hit_rate" "gauge"
                        "EMMU/PackStore stateful cache hit rate across /v1/responses (vLLM standard)"
                        ratio)
          (%prom-metric "sglang:cache_hit_rate" "gauge"
                        "EMMU/PackStore stateful cache hit rate across /v1/responses (SGLang standard)"
                        ratio)))
      (%prom-tenant-lines tcs))))

;; Runtime online diagnostics snapshot (`GET /v1/8d/diagnostics`, 100% `:std/encoding/json`).
(def (observability-diagnostics-json-hash gw t)
  (let* ((ec  (.@ gw emmu-cache))
         (ps  (emmu-cache-pack-stats-alist ec))
         (tcs (paged-multiturn-all-tenant-counts (.@ gw paged-bank)))
         (th  (make-hash-table)))
    (for-each (lambda (entry) (hash-put! th (number->string (car entry)) (cdr entry))) tcs)
    (list->hash-table
      `(("status"             . ,(if (= (%aref t 'gateway-draining 0) 1) "draining" "ok"))
        ("cache_engine"       . "emmu-cache")
        ("co_resident_models" . ,(%aref t 'co-resident-models 0))
        ("co_resident_gb"     . ,(%aref t 'co-resident-gb 0.0))
        ("models"             . ,(%aref t 'configured-models '()))
        ("memory"
         . ,(list->hash-table
              `(("peak_phys_mb"       . ,(%aref t 'peak-phys-mb 0))
                ("last_resident_mb"   . ,(%aref t 'last-resident-mb 0))
                ("peak_mtl_mb"        . ,(%aref t 'peak-mtl-mb 0))
                ("darwin_headroom_mb" . ,(%aref t 'darwin-headroom-mb 0))
                ("aux_router_ram_mb"  . 0)
                ("total_nan_inf"      . ,(%aref t 'total-nan-inf 0)))))
        ("packstore"
         . ,(list->hash-table
              `(("pack_path"         . ,(.@ ec pack-path))
                ("generation"        . ,(%aref ps 'generation 0))
                ("live_entries"      . ,(%aref ps 'live-entries 0))
                ("retracted_entries" . ,(%aref ps 'retracted-entries 0))
                ("restore_syscalls"  . ,(%aref t 'pack-restore-syscalls 0))
                ("auto_compactions"  . ,(%aref t 'auto-compactions 0))
                ("writer_lock_held"  . ,(%aref t 'writer-lock-held 0))
                ("draining"          . ,(= (%aref t 'gateway-draining 0) 1)))))
        ("quota"
         . ,(list->hash-table
              `(("max_clusters_per_tenant" . ,(%aref t 'max-clusters-per-tenant 0))
                ("tenant_quota_rejects"    . ,(%aref t 'tenant-quota-rejects 0))
                ("per_tenant_clusters"     . ,th))))
        ("signals"
         . ,(list->hash-table
              `(("stop_signal"       . ,(cloud-daemon-stop-signal))
                ("inflight_requests" . ,(%aref t 'inflight-requests 0)))))
        ("auth_policy"
         . ,(list->hash-table
              `(("active"         . ,(= (%aref t 'auth-policy-active 0) 1))
                ("version"        . ,(%aref t 'auth-policy-version 0))
                ("reloads"        . ,(%aref t 'auth-policy-reloads 0))
                ("sighup_reloads" . ,(%aref t 'auth-policy-sighups 0))
                ("reload_rejects" . ,(%aref t 'auth-policy-rejects 0))
                ("auth_401"       . ,(%aref t 'auth-401-rejects 0))
                ("auth_403"       . ,(%aref t 'auth-403-rejects 0)))))
        ("rate_limit"
         . ,(list->hash-table
              `(("rate_limit_429" . ,(%aref t 'rate-limit-429-rejects 0)))))
        ("audit_trail"
         . ,(list->hash-table
              `(("enabled"         . ,(= (%aref t 'audit-log-enabled 0) 1))
                ("max_bytes"       . ,(%aref t 'audit-max-bytes 0))
                ("rotations"       . ,(%aref t 'audit-rotations-total 0))
                ("chain_seq"       . ,(%aref t 'audit-chain-seq 0))
                ("tamper_detected" . ,(%aref t 'audit-tamper-detected 0))
                ("total_events"    . ,(%aref t 'audit-events-total 0))
                ("errors"          . ,(%aref t 'audit-errors-total 0)))))))))

(def (observability-try-http-route! gw rl telemetry-thunk)
  (cond
   ((http-rl-match? rl "GET" "/v1/8d/diagnostics")
    (cons "200 OK" (observability-diagnostics-json-hash gw (telemetry-thunk))))
   (else #f)))

(def (packstore-observability-quota-contract-admitted?
      native-only planes-disjoint metrics-200 metrics-ct metrics-series
      diag-200 diag-json crashes deadlocks
      q429 qrej at-q-rec other-200 rel-200 counts-ok
      surv-rec rec-sys disk-gguf cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint metrics-200 metrics-ct metrics-series
                      diag-200 diag-json crashes deadlocks
                      q429 qrej at-q-rec other-200 rel-200 counts-ok
                      surv-rec rec-sys disk-gguf cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-packstore-observability-quota-admitted v) 1)))

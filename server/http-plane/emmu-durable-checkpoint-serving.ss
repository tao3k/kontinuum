;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Streaming Adapter for ADR-0132:
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`server/http-plane/emmu-durable-checkpoint-serving.ss`).
;;;
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/http-plane/features/microkernel-gateway/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 + strict JSON-string-aware SSE `unified-http-listener.ss`):
;;;   - `POST /v1/emmu/sessions/durable-stream/start`
;;;   - `POST /v1/emmu/sessions/durable-stream/resume`
;;;   - `POST /v1/emmu/sessions/durable-stream/rehydrate`
;;;   - `GET  /v1/emmu/sessions/durable-stream/telemetry`
;;; Synchronized with:
;;;   - `docs/40-49-specs/48.01-emmu-federation-and-distributed-protocols.org`
;;;   - `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ +rc-max-ts-ms+ rc-opt-exact-int rc-any-invalid?)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-cache-subpath))

(export dispatch-emmu-durable-checkpoint-route
        dsc-route-admitted?
        reset-emmu-durable-checkpoint-serving!
        simulate-durable-checkpoint-restart!
        current-emmu-durable-checkpoint-store
        EmmuDurableCheckpointServingContract.
        emmu-durable-checkpoint-serving-sealed?)

;; Closed 4-route O(1) admission LUT: rejects unknown method/path BEFORE touching singleton store.
(def +dsc-routes-lut+
  (hash ("/v1/emmu/sessions/durable-stream/telemetry" "GET")
        ("/v1/emmu/sessions/durable-stream/start"     "POST")
        ("/v1/emmu/sessions/durable-stream/resume"    "POST")
        ("/v1/emmu/sessions/durable-stream/rehydrate" "POST")))

(def (dsc-route-admitted? method path) => :boolean
  (if (and (string? method) (string? path))
    (let ((want (hash-get +dsc-routes-lut+ path)))
      (and (string? want) (string=? want method)))
    #f))

(def +dsc-default-store-dir+ (host-cache-subpath "emmu-durable-checkpoints"))

(def *dsc-serving-cell* (create-serving-singleton-cell 'dsc-serving-state 1))

(def (%dsc-pair? v)
  (and (pair? v) (serving-valid-dir-path? (car v)) (cdr v) #t))

(def (%current-dsc-dir)
  (let ((cur (serving-cell-peek *dsc-serving-cell*)))
    (if (%dsc-pair? cur) (car cur) +dsc-default-store-dir+)))

(def (%ensure-dsc-store!)
  (cdr (serving-cell-get-or-init!
         *dsc-serving-cell*
         (lambda ()
           (cons +dsc-default-store-dir+
                 (make-durable-checkpoint-store +dsc-default-store-dir+)))
         valid?: %dsc-pair?)))

(def (current-emmu-durable-checkpoint-store)
  (%ensure-dsc-store!))

(def (reset-emmu-durable-checkpoint-serving! store-dir: (dir #f) store: (custom-store #f))
  (when (and dir (not (serving-valid-dir-path? dir)))
    (error "reset-emmu-durable-checkpoint-serving!: invalid store directory path" dir))
  (serving-cell-reset-with!
    *dsc-serving-cell*
    (lambda (prev)
      (let* ((effective-dir (or dir
                                (if (%dsc-pair? prev) (car prev) +dsc-default-store-dir+)))
             (next-store (or custom-store (make-durable-checkpoint-store effective-dir))))
        (cons effective-dir next-store)))
    valid?: %dsc-pair?)
  (void))

;; Simulates a hard server process crash/restart: drains the resident Metal 3 +
;; ARM64 I8MM DualSiliconBank to zero open handles and drops ALL in-memory
;; streaming sessions, preserving ONLY the durable Dual-Slot A/B disk store.
(def (simulate-durable-checkpoint-restart! bank: (new-bank #f))
  (let* ((dir  (%current-dsc-dir))
         (bank (current-emmu-resumable-silicon-bank))
         (drained (dual-silicon-bank-drain! bank)))
    (reset-emmu-resumable-silicon-serving! bank: new-bank)
    (reset-emmu-durable-checkpoint-serving! store-dir: dir)
    drained))

;; Zero-copy JSON response helper (all callers pass freshly constructed hash tables).
(def (%dsc-json (ok? : :boolean) (code : :fixnum) ht)
  (hash-put! ht "ok" ok?)
  (values code "application/json" (tl-to-json ht)))

(def (%dsc-parse-body body)
  (and (string? body) (tl-parse-json body)))

(def (%json-bool j k default)
  (if (hash-key? j k)
    (if (hash-get j k) #t #f)
    default))

(def (%dsc-tel->hash tel)
  (hash ("hardware_dsc_caps" (cdr (assq 'hardware-dsc-caps tel)))
        ("store_dir" (cdr (assq 'store-dir tel)))
        ("live_session_count" (cdr (assq 'live-session-count tel)))
        ("seals_written" (cdr (assq 'seals-written tel)))
        ("rotations_promoted" (cdr (assq 'rotations-promoted tel)))
        ("rotations_blocked_poison" (cdr (assq 'rotations-blocked-poison tel)))
        ("recoveries_primary" (cdr (assq 'recoveries-primary tel)))
        ("recoveries_fallback" (cdr (assq 'recoveries-fallback tel)))
        ("primary_self_heals" (cdr (assq 'primary-self-heals tel)))
        ("tamper_rejections" (cdr (assq 'tamper-rejections tel)))
        ("tenant_rejections" (cdr (assq 'tenant-rejections tel)))
        ("expiry_rejections" (cdr (assq 'expiry-rejections tel)))
        ("geometry_rejections" (cdr (assq 'geometry-rejections tel)))
        ("cursor_rejections" (cdr (assq 'cursor-rejections tel)))
        ("quarantine_latches_preserved" (cdr (assq 'quarantine-latches-preserved tel)))))

(def (%err-alist->hash res)
  (let ((ht (hash ("error" (let ((p (assq 'error res))) (if p (cdr p) "durable-checkpoint-error"))))))
    (for-each
      (lambda (pair)
        (let ((k (car pair)) (v (cdr pair)))
          (cond
           ((eq? k 'recovery-status) (hash-put! ht "recovery_status" (symbol->string v)))
           ((eq? k 'slot-a-status)   (hash-put! ht "slot_a_status" (symbol->string v)))
           ((eq? k 'slot-b-status)   (hash-put! ht "slot_b_status" (symbol->string v)))
           ((eq? k 'rotation-action) (hash-put! ht "rotation_action" (symbol->string v))))))
      res)
    ht))

(def (dispatch-emmu-durable-checkpoint-route
       method path body
       firewall-quarantined?-fn: (fw-fn #f))
  (if (not (dsc-route-admitted? method path))
    #f
    (cond
     ;; GET /v1/emmu/sessions/durable-stream/telemetry
     ((string=? path "/v1/emmu/sessions/durable-stream/telemetry")
      (let* ((store (%ensure-dsc-store!))
             (tel   (durable-checkpoint-store-telemetry store)))
        (%dsc-json #t 200 (%dsc-tel->hash tel))))

     ;; POST /v1/emmu/sessions/durable-stream/start
     ((string=? path "/v1/emmu/sessions/durable-stream/start")
      (let ((j (%dsc-parse-body body)))
      (if (not (hash-table? j))
        (%dsc-json #f 400 (hash ("error" "invalid-json-body")))
        (let* ((store   (%ensure-dsc-store!))
               (bank    (current-emmu-resumable-silicon-bank))
               (tenant  (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+))
               (sid     (let ((s (hash-get j "session_id"))) (and (string? s) (> (string-length s) 0) s)))
               (nl      (rc-opt-exact-int j "n_layers" 16 1 +rc-max-u32+))
               (ne      (rc-opt-exact-int j "n_experts" 128 1 +rc-max-u32+))
               (hd      (rc-opt-exact-int j "hidden_dim" 512 1 +rc-max-u32+))
               (exf     (rc-opt-exact-int j "sffn" 256 1 +rc-max-u32+))
               (shf     (rc-opt-exact-int j "shffn" 256 1 +rc-max-u32+))
               (vs      (rc-opt-exact-int j "vocab_size" 32768 1 +rc-max-u32+))
               (tk      (rc-opt-exact-int j "top_k" 4 1 +rc-max-u32+))
               (nh      (rc-opt-exact-int j "n_hot" 48 0 +rc-max-u32+))
               (cc      (rc-opt-exact-int j "cand_count" 256 1 +rc-max-u32+))
               (tot     (rc-opt-exact-int j "total_tokens" 1024 1 +rc-max-u32+))
               (ctok    (rc-opt-exact-int j "chunk_tokens" 256 1 +rc-max-u32+))
               (ttl     (rc-opt-exact-int j "ttl_ms" +dsc-default-ttl-ms+ 1 +rc-max-ts-ms+)))
          (cond
           ((eq? tenant 'invalid)
            (%dsc-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
           ((rc-any-invalid? (list nl ne hd exf shf vs tk nh cc tot ctok ttl))
            (%dsc-json #f 400 (hash ("error" "invalid-durable-checkpoint-params"))))
           (else
            (let* ((audit?  (%json-bool j "audit_exact" #f))
                   (fw-ovr? (%json-bool j "firewall_quarantined" #f))
                   (fw-live? (and (procedure? fw-fn) (> tenant 0) (fw-fn tenant)))
                   (fw-q?   (or fw-ovr? fw-live?)))
              (let-values (((ok? code res)
                            (start-durable-streaming-wave!
                              store bank tenant
                              session-id: sid
                              n-layers: nl n-experts: ne hidden-dim: hd
                              sffn: exf shffn: shf vocab-size: vs
                              top-k: tk n-hot: nh cand-count: cc
                              total-tokens: tot chunk-tokens: ctok ttl-ms: ttl
                              audit-exact?: audit? firewall-quarantined?: fw-q?)))
                (if ok?
                  (values 200 "text/event-stream" (cdr (assq 'sse-body res)))
                  (%dsc-json #f code (%err-alist->hash res)))))))))))

     ;; POST /v1/emmu/sessions/durable-stream/resume
     ((string=? path "/v1/emmu/sessions/durable-stream/resume")
      (let ((j (%dsc-parse-body body)))
      (if (not (hash-table? j))
        (%dsc-json #f 400 (hash ("error" "invalid-json-body")))
        (let* ((store   (%ensure-dsc-store!))
               (bank    (current-emmu-resumable-silicon-bank))
               (sid     (or (hash-get j "session_id") (hash-get j "checkpoint_id") ""))
               (tenant  (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+))
               (cursor  (rc-opt-exact-int j "resume_cursor" 0 0 +rc-max-u32+))
               (nl      (rc-opt-exact-int j "n_layers" 16 1 +rc-max-u32+))
               (ne      (rc-opt-exact-int j "n_experts" 128 1 +rc-max-u32+))
               (hd      (rc-opt-exact-int j "hidden_dim" 512 1 +rc-max-u32+))
               (exf     (rc-opt-exact-int j "sffn" 256 1 +rc-max-u32+))
               (shf     (rc-opt-exact-int j "shffn" 256 1 +rc-max-u32+))
               (vs      (rc-opt-exact-int j "vocab_size" 32768 1 +rc-max-u32+))
               (tk      (rc-opt-exact-int j "top_k" 4 1 +rc-max-u32+))
               (now-ov  (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+)))
          (cond
           ((eq? tenant 'invalid)
            (%dsc-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
           ((rc-any-invalid? (list cursor nl ne hd exf shf vs tk now-ov))
            (%dsc-json #f 400 (hash ("error" "invalid-durable-checkpoint-params"))))
           ((not (and (string? sid) (> (string-length sid) 0)))
            (%dsc-json #f 400 (hash ("error" "missing-session-id"))))
           (else
            (let* ((fw-ovr? (%json-bool j "firewall_quarantined" #f))
                   (fw-live? (and (procedure? fw-fn) (> tenant 0) (fw-fn tenant)))
                   (fw-q?   (or fw-ovr? fw-live?))
                   (fdisk?  (%json-bool j "force_disk_rehydrate" #f)))
              (let-values (((ok? code res)
                            (resume-durable-streaming-wave!
                              store bank sid tenant cursor
                              n-layers: nl n-experts: ne hidden-dim: hd
                              sffn: exf shffn: shf vocab-size: vs top-k: tk
                              firewall-quarantined?: fw-q?
                              force-disk-rehydrate?: fdisk?
                              now-ms: now-ov)))
                (if ok?
                  (values 200 "text/event-stream" (cdr (assq 'sse-body res)))
                  (%dsc-json #f code (%err-alist->hash res)))))))))))

     ;; POST /v1/emmu/sessions/durable-stream/rehydrate
     ((string=? path "/v1/emmu/sessions/durable-stream/rehydrate")
      (let ((j (%dsc-parse-body body)))
      (if (not (hash-table? j))
        (%dsc-json #f 400 (hash ("error" "invalid-json-body")))
        (let* ((store   (%ensure-dsc-store!))
               (tenant  (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+))
               (nl      (rc-opt-exact-int j "n_layers" 16 1 +rc-max-u32+))
               (ne      (rc-opt-exact-int j "n_experts" 128 1 +rc-max-u32+))
               (hd      (rc-opt-exact-int j "hidden_dim" 512 1 +rc-max-u32+))
               (exf     (rc-opt-exact-int j "sffn" 256 1 +rc-max-u32+))
               (shf     (rc-opt-exact-int j "shffn" 256 1 +rc-max-u32+))
               (vs      (rc-opt-exact-int j "vocab_size" 32768 1 +rc-max-u32+))
               (tk      (rc-opt-exact-int j "top_k" 4 1 +rc-max-u32+))
               (now-ov  (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+)))
          (cond
           ((or (eq? tenant 'invalid) (<= tenant 0))
            (%dsc-json #f 403 (hash ("error" "forbidden-zero-tenant-domain"))))
           ((rc-any-invalid? (list nl ne hd exf shf vs tk now-ov))
            (%dsc-json #f 400 (hash ("error" "invalid-durable-checkpoint-params"))))
           (else
            (let* ((fw-ovr? (%json-bool j "firewall_quarantined" #f))
                   (fw-live? (and (procedure? fw-fn) (fw-fn tenant)))
                   (gdig    (compute-dsc-geometry-digest nl ne hd shf exf vs tk))
                   (summary (rehydrate-durable-checkpoint-dir!
                              store tenant gdig
                              live-firewall-quarantined?: (or fw-ovr? fw-live?)
                              now-ms: now-ov)))
              (%dsc-json #t 200
                         (hash ("tenant_domain" tenant)
                               ("geometry_digest" (number->string gdig))
                               ("verified_count" (cdr (assq 'verified-count summary)))
                               ("self_healed_count" (cdr (assq 'self-healed-count summary)))
                               ("rejected_count" (cdr (assq 'rejected-count summary)))
                               ("session_ids" (cdr (assq 'session-ids summary))))))))))))

     (else #f))))

(.def (EmmuDurableCheckpointServingContract. self)
  contract-version: 'server-http-plane-emmu-durable-checkpoint-serving-contract
  route-count:      4
  fail-closed-body?: #t
  zero-hash-copy?:  #t)

(force-object EmmuDurableCheckpointServingContract.)

(def (emmu-durable-checkpoint-serving-sealed?) => :boolean
  (and (eq? (.@ EmmuDurableCheckpointServingContract. contract-version)
            'server-http-plane-emmu-durable-checkpoint-serving-contract)
       (fx= (.@ EmmuDurableCheckpointServingContract. route-count) (hash-length +dsc-routes-lut+))
       (eq? (.@ EmmuDurableCheckpointServingContract. fail-closed-body?) #t)
       (eq? (.@ EmmuDurableCheckpointServingContract. zero-hash-copy?) #t)))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Streaming Adapter for ADR-0132:
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`server/http-plane/emmu-durable-checkpoint-serving.ss`).
;;;
;;; Exposes 4 composable IoC routes (routed via `emmu-unified-serving-plane.ss`,
;;; Island-2 of `server/delta-strata/microkernel-serving.ss`, and live loopback
;;; TCP/HTTP1.1 + strict JSON-string-aware SSE `unified-http-listener.ss`):
;;;   - `POST /v1/emmu/sessions/durable-stream/start`
;;;   - `POST /v1/emmu/sessions/durable-stream/resume`
;;;   - `POST /v1/emmu/sessions/durable-stream/rehydrate`
;;;   - `GET  /v1/emmu/sessions/durable-stream/telemetry`

(import :tao3k/kontinuum/runtime/emmu/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu/durable-streaming-checkpoint
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export dispatch-emmu-durable-checkpoint-route
        reset-emmu-durable-checkpoint-serving!
        simulate-durable-checkpoint-restart!
        current-emmu-durable-checkpoint-store)

(def +dsc-default-store-dir+ ".cache/emmu-durable-checkpoints")

(def *dsc-serving-mu* (make-mutex 'dsc-serving-state))
(def *dsc-serving-store* #f)
(def *dsc-serving-dir* +dsc-default-store-dir+)

(def (%ensure-dsc-store!)
  (mutex-lock! *dsc-serving-mu*)
  (with-catch
    (lambda (e) (mutex-unlock! *dsc-serving-mu*) (raise e))
    (lambda ()
      (unless *dsc-serving-store*
        (set! *dsc-serving-store* (make-durable-checkpoint-store *dsc-serving-dir*)))
      (let ((s *dsc-serving-store*))
        (mutex-unlock! *dsc-serving-mu*)
        s))))

(def (current-emmu-durable-checkpoint-store)
  (%ensure-dsc-store!))

(def (reset-emmu-durable-checkpoint-serving! store-dir: (dir #f) store: (custom-store #f))
  (mutex-lock! *dsc-serving-mu*)
  (with-catch
    (lambda (e) (mutex-unlock! *dsc-serving-mu*) (raise e))
    (lambda ()
      (when (and (string? dir) (> (string-length dir) 0))
        (set! *dsc-serving-dir* dir))
      (set! *dsc-serving-store*
        (or custom-store (make-durable-checkpoint-store *dsc-serving-dir*)))
      (mutex-unlock! *dsc-serving-mu*))))

;; Simulates a hard server process crash/restart: drains the resident Metal 3 +
;; ARM64 I8MM DualSiliconBank to zero open handles and drops ALL in-memory
;; streaming sessions, preserving ONLY the durable Dual-Slot A/B disk store.
(def (simulate-durable-checkpoint-restart! bank: (new-bank #f))
  (let* ((bank (current-emmu-resumable-silicon-bank))
         (drained (dual-silicon-bank-drain! bank)))
    (reset-emmu-resumable-silicon-serving! bank: new-bank)
    (reset-emmu-durable-checkpoint-serving! store-dir: *dsc-serving-dir*)
    drained))

(def (%dsc-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%json-int j k default)
  (let ((v (hash-get j k)))
    (if (and (integer? v) (exact? v)) v default)))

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
  (cond
   ;; GET /v1/emmu/sessions/durable-stream/telemetry
   ((and (equal? method "GET")
         (string=? path "/v1/emmu/sessions/durable-stream/telemetry"))
    (let* ((store (%ensure-dsc-store!))
           (tel   (durable-checkpoint-store-telemetry store)))
      (%dsc-json #t 200 (%dsc-tel->hash tel))))

   ;; POST /v1/emmu/sessions/durable-stream/start
   ((and (equal? method "POST")
         (string=? path "/v1/emmu/sessions/durable-stream/start"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%dsc-json #f 400 (hash ("error" "invalid-json-body")))
        (let* ((store   (%ensure-dsc-store!))
               (bank    (current-emmu-resumable-silicon-bank))
               (tenant  (%json-int j "tenant_domain" 0))
               (sid     (let ((s (hash-get j "session_id"))) (and (string? s) (> (string-length s) 0) s)))
               (nl      (%json-int j "n_layers" 16))
               (ne      (%json-int j "n_experts" 128))
               (hd      (%json-int j "hidden_dim" 512))
               (exf     (%json-int j "sffn" 256))
               (shf     (%json-int j "shffn" 256))
               (vs      (%json-int j "vocab_size" 32768))
               (tk      (%json-int j "top_k" 4))
               (nh      (%json-int j "n_hot" 48))
               (cc      (%json-int j "cand_count" 256))
               (tot     (%json-int j "total_tokens" 1024))
               (ctok    (%json-int j "chunk_tokens" 256))
               (ttl     (%json-int j "ttl_ms" +dsc-default-ttl-ms+))
               (audit?  (%json-bool j "audit_exact" #f))
               (fw-ovr? (%json-bool j "firewall_quarantined" #f))
               (fw-live? (and (procedure? fw-fn) (fw-fn tenant)))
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
              (%dsc-json #f code (%err-alist->hash res))))))))

   ;; POST /v1/emmu/sessions/durable-stream/resume
   ((and (equal? method "POST")
         (string=? path "/v1/emmu/sessions/durable-stream/resume"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%dsc-json #f 400 (hash ("error" "invalid-json-body")))
        (let* ((store   (%ensure-dsc-store!))
               (bank    (current-emmu-resumable-silicon-bank))
               (sid     (or (hash-get j "session_id") (hash-get j "checkpoint_id") ""))
               (tenant  (%json-int j "tenant_domain" 0))
               (cursor  (%json-int j "resume_cursor" 0))
               (nl      (%json-int j "n_layers" 16))
               (ne      (%json-int j "n_experts" 128))
               (hd      (%json-int j "hidden_dim" 512))
               (exf     (%json-int j "sffn" 256))
               (shf     (%json-int j "shffn" 256))
               (vs      (%json-int j "vocab_size" 32768))
               (tk      (%json-int j "top_k" 4))
               (fw-ovr? (%json-bool j "firewall_quarantined" #f))
               (fw-live? (and (procedure? fw-fn) (fw-fn tenant)))
               (fw-q?   (or fw-ovr? fw-live?))
               (fdisk?  (%json-bool j "force_disk_rehydrate" #f))
               (now-ov  (let ((v (hash-get j "now_ms")))
                          (and (integer? v) (exact? v) (>= v 0) v))))
          (if (not (and (string? sid) (> (string-length sid) 0)))
            (%dsc-json #f 400 (hash ("error" "missing-session-id")))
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
                (%dsc-json #f code (%err-alist->hash res)))))))))

   ;; POST /v1/emmu/sessions/durable-stream/rehydrate
   ((and (equal? method "POST")
         (string=? path "/v1/emmu/sessions/durable-stream/rehydrate"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%dsc-json #f 400 (hash ("error" "invalid-json-body")))
        (let* ((store   (%ensure-dsc-store!))
               (tenant  (%json-int j "tenant_domain" 0))
               (nl      (%json-int j "n_layers" 16))
               (ne      (%json-int j "n_experts" 128))
               (hd      (%json-int j "hidden_dim" 512))
               (exf     (%json-int j "sffn" 256))
               (shf     (%json-int j "shffn" 256))
               (vs      (%json-int j "vocab_size" 32768))
               (tk      (%json-int j "top_k" 4))
               (fw-ovr? (%json-bool j "firewall_quarantined" #f))
               (fw-live? (and (procedure? fw-fn) (fw-fn tenant)))
               (now-ov  (let ((v (hash-get j "now_ms")))
                          (and (integer? v) (exact? v) (>= v 0) v)))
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
                           ("session_ids" (cdr (assq 'session-ids summary)))))))))

   (else #f)))

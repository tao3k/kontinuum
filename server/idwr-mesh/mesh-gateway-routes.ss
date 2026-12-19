;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   MeshGatewayRoutes
;;;
;;; Exception-safe EMMU admin routing, fail-closed chat/SSE routing, bounded-admission
;;; HTTP client dispatcher, and four-state CAS TCP server lifecycle (`start-mesh-gateway-http!`,
;;; `stop-mesh-gateway-http!`).
;;; Pure-Scheme, ZERO raw mutex locking, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export mesh-gateway-handle-emmu-route!
        mesh-gateway-handle-dynamic-config-route!
        coordinator-runtime-graph-status-response
        mesh-gateway-handle-chat-route!
        mesh-gateway-handle-client!
        start-mesh-gateway-http!
        stop-mesh-gateway-http!
        mesh-gateway-routes-fault-count reset-mesh-gateway-routes-fault-count!)

(import (only-in :clan/poo/object .@ .has? object?)
        (only-in :tao3k/kontinuum/runtime/config/dynamic-config
                 dynamic-config-runtime?
                 make-dynamic-config-http-dispatch)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 eval-feature-module-graph
                 feature-module-plan?
                 feature-module-plan-option
                 feature-module-plan-enabled?
                 feature-module-plan-error-reason)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
                 build-idwr-runtime-module-specs
                 adaptive-os-floor-mib
                 adaptive-emuu-cap-mib
                 adaptive-ratio-mib
                 four-stratum-use-inram?
                 active-idwr-runtime-module-plan
                 active-idwr-runtime-module-plan-gen
                 idwr-runtime-graph-hot-reload-check
                 idwr-plan->json-hash)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/feedback
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-escape
        :tao3k/kontinuum/server/idwr-mesh/mesh-wormhole-attractor
        :tao3k/kontinuum/server/idwr-mesh/mesh-predictive-stress
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/universal-spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/cross-model-emmu-transfer
        :tao3k/kontinuum/server/idwr-mesh/spectral-cluster-router
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank
        :tao3k/kontinuum/server/idwr-mesh/packstore-restart-recovery
        :tao3k/kontinuum/server/idwr-mesh/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/idwr-mesh/packstore-cloud-daemon
        :tao3k/kontinuum/server/idwr-mesh/packstore-observability-quota
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit
        :tao3k/kontinuum/server/idwr-mesh/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/idwr-mesh/plas-serving-router
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-protocol
        (except-in :tao3k/kontinuum/server/wire/features/route-dispatch/interface Feature)
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-codec
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-state
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-exec
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-make host-thread-start!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops)

(def *mesh-gateway-routes-fault-count* (make-atomic-fxbox 0))
(def (mesh-gateway-routes-fault-count) (atomic-fxbox-ref *mesh-gateway-routes-fault-count* (memory-order acquire)))
(def (reset-mesh-gateway-routes-fault-count!) (atomic-fxbox-set! *mesh-gateway-routes-fault-count* 0 (memory-order release)) (void))
(def (%mesh-gateway-routes-record-fault-false! _e) (atomic-fxbox-fetch-add! *mesh-gateway-routes-fault-count* 1 (memory-order relaxed)) #f)

(declare (block) (standard-bindings) (extended-bindings))

(def (%req-key a k)
  (let ((p (assoc k a)))
    (if p (cdr p) (error "mesh-gateway missing key" k))))

(def (%status-line-for-code code)
  (case code
    ((200) "200 OK")
    ((403) "403 Forbidden")
    ((404) "404 Not Found")
    ((409) "409 Conflict")
    ((422) "422 Unprocessable Entity")
    (else  "400 Bad Request")))

;; Pure Lean-bound two-process coordinator `runtime-graph/status` response builder
;; (`dflash_pure_verify_tau_and_coordinator_mirror_sound`):
;; serves `200 OK` from in-process active plan OR mirrored remote worker `"runtime_graph"`
;; telemetry (zero duplicate silos, zero `runtime -> server` reverse deps), and fails
;; closed `503 Service Unavailable` when neither is published.
(def (coordinator-runtime-graph-status-response cur-plan (active-gen : :fixnum) remote-mirror-ht)
  (cond
    ((feature-module-plan? cur-plan)
     (let ((h (idwr-plan->json-hash cur-plan)))
       (hash-put! h "has_active_plan" #t)
       (hash-put! h "active_gen" active-gen)
       (hash-put! h "source" "in-process")
       (cons "200 OK" h)))
    ((hash-table? remote-mirror-ht)
     (let ((h (make-hash-table)))
       (hash-for-each (lambda (k v) (hash-put! h k v)) remote-mirror-ht)
       (hash-put! h "ok" #t)
       (hash-put! h "has_active_plan" #t)
       (hash-put! h "source" "remote-worker")
       (cons "200 OK" h)))
    (else
     (cons "503 Service Unavailable"
           (list->hash-table
             '(("ok" . #f) ("error" . "no_active_runtime_plan") ("has_active_plan" . #f)))))))

;; Admin-gated `/v1/admin/config/*` route dispatcher bridged directly into `Runtime.config`.
;; On any successful mutation (`200 OK`), immediately syncs the gateway's active model catalog.
(def (mesh-gateway-handle-dynamic-config-route! gw rl body auth)
  (let* ((parts  (string-split rl #\space))
         (method (if (pair? parts) (car parts) ""))
         (path   (if (and (pair? parts) (pair? (cdr parts))) (cadr parts) "")))
    (if (not (and (fx>= (string-length path) 16)
                  (string=? (substring path 0 16) "/v1/admin/config")))
      #f
      (let ((is-admin? (and (list? auth)
                            (let ((p (assoc 'is-admin auth)))
                              (and p (cdr p) #t)))))
        (if (not is-admin?)
          (cons "403 Forbidden"
                (list->hash-table '(("ok" . #f) ("error" . "admin_required"))))
          (cond
            ((and (string=? method "GET")
                  (string=? path "/v1/admin/config/runtime-graph/status"))
             ;; Live published active Four-Stratum runtime module graph plan (`0` duplicate silos),
             ;; mirroring remote worker `"runtime_graph"` on 0-MB-GPU two-process `idwr-sse` coordinators.
             (let* ((cur (active-idwr-runtime-module-plan))
                    (gen (active-idwr-runtime-module-plan-gen))
                    (rem (and (not (feature-module-plan? cur))
                              (object? gw)
                              (.has? gw last-accel-telem-atomic)
                              (let ((ac (atomic-box-ref (.@ gw last-accel-telem-atomic) (memory-order acquire))))
                                (and (hash-table? ac) (hash-get ac "runtime_graph"))))))
               (coordinator-runtime-graph-status-response cur gen rem)))
            ((and (string=? method "POST")
                  (or (string=? path "/v1/admin/config/runtime-graph/plan")
                      (string=? path "/v1/admin/config/runtime-graph/hot-reload-check")))
             ;; Unified NixOS-style POO Open-Recursion Four-Stratum dry-run planner &
             ;; transitive cold-taint hot-reload diff verifier (`live_runtime_graph_hot_reload_diff_sound`).
             (let* ((hr?      (string=? path "/v1/admin/config/runtime-graph/hot-reload-check"))
                    (cur      (and hr? (active-idwr-runtime-module-plan)))
                    (obj      (if (and (string? body) (fx> (string-length body) 0))
                                (with-catch (lambda (_e) (make-hash-table)) (lambda () (http-json-parse body)))
                                (make-hash-table)))
                    (gfix     (lambda (k d)
                                (let ((v (and (hash-table? obj) (hash-get obj k))))
                                  (if (fixnum? v) (:- v :fixnum) d))))
                    (gbool    (lambda (k d)
                                (if (and (hash-table? obj) (hash-key? obj k))
                                  (let ((v (hash-get obj k)))
                                    (if (boolean? v) v d))
                                  d)))
                    (cur-opt  (lambda (sym d)
                                (if (feature-module-plan? cur)
                                  (let ((v (feature-module-plan-option cur sym d)))
                                    (if (fixnum? v) (:- v :fixnum) d))
                                  d)))
                    (cur-en?  (lambda (sym d)
                                (if (feature-module-plan? cur)
                                  (feature-module-plan-enabled? cur sym)
                                  d)))
                    (tel      (host-os-detailed-memory-telemetry))
                    (live-uma (fxmax 2048 (host-memory-telemetry-total-ram-mib tel)))
                    (live-gc  (fxmax 0 (host-memory-telemetry-gpu-working-set-cap-mib tel)))
                    (uma-mib  (gfix "uma_ceiling_mib" (cur-opt 'uma-ceiling-mib live-uma)))
                    (os-fl    (gfix "os_floor_mib"    (cur-opt 'os-floor-mib (adaptive-os-floor-mib uma-mib live-gc))))
                    (sp-mib   (gfix "spine_mib"       (cur-opt 'spine-mib (adaptive-ratio-mib uma-mib 800))))
                    (em-mib   (gfix "emuu_cap_mib"    (cur-opt 'emuu-cap-mib (adaptive-emuu-cap-mib uma-mib))))
                    (rt-mib   (gfix "routed_full_mib" (cur-opt 'routed-full-mib (adaptive-ratio-mib uma-mib 5000))))
                    (en-mib   (gfix "engram_disk_mib" (cur-opt 'engram-disk-mib 0)))
                    (n-lays   (gfix "n_layers"        40))
                    (n-exps   (gfix "n_experts"       128))
                    (top-k    (gfix "top_k"           8))
                    (auto-ir? (four-stratum-use-inram? uma-mib os-fl sp-mib em-mib rt-mib))
                    (ir?      (gbool "inram_strided" auto-ir?))
                    (specs    (build-idwr-runtime-module-specs
                                inram-strided?: ir?
                                oopp-enabled?: (gbool "oopp_enabled" (cur-en? 'oopp-prefill #t))
                                prewarm-enabled?: (gbool "prewarm_enabled" (cur-en? 'idwr-tape-prewarm #t))
                                ics-enabled?: (gbool "ics_enabled" (cur-en? 'idwr-context-folding #t))
                                jacobi-enabled?: (gbool "jacobi_enabled" (cur-en? 'jacobi-lookahead #t))
                                has-nextn-mtp?: (gbool "has_nextn_mtp" (cur-en? 'native-blk40-mtp #f))
                                has-dflash-ckpt?: (gbool "has_dflash_ckpt" (cur-en? 'dflash-speculation #f))
                                abliterated?: (gbool "abliterated" (cur-en? 'dynamical-stability #f))
                                uma-ceiling-mib: uma-mib
                                os-floor-mib: os-fl
                                spine-mib: sp-mib
                                emuu-cap-mib: em-mib
                                routed-full-mib: rt-mib
                                engram-disk-mib: en-mib
                                n-layers: n-lays
                                n-experts: n-exps
                                top-k: top-k)))
               (if hr?
                 (let-values (((_dec code h) (idwr-runtime-graph-hot-reload-check specs)))
                   (cons (cond ((fx= code 200) "200 OK")
                               ((fx= code 503) "503 Service Unavailable")
                               (else "422 Unprocessable Entity"))
                         h))
                 (let-values (((ok? plan) (eval-feature-module-graph specs)))
                   (if ok?
                     (cons "200 OK" (idwr-plan->json-hash plan))
                     (cons "422 Unprocessable Entity"
                           (list->hash-table
                             `(("ok" . #f)
                               ("error" . "runtime_module_graph_rejected")
                               ("detail" . ,(with-output-to-string
                                              (lambda () (write (feature-module-plan-error-reason plan)))))))))))))
            (else
             (let* ((ctrl (and gw (.@ gw ctrl)))
                    (rt   (and ctrl (mesh-gateway-dynamic-config ctrl))))
               (if (not (dynamic-config-runtime? rt))
                 (cons "503 Service Unavailable"
                       (list->hash-table '(("ok" . #f) ("error" . "dynamic_config_not_attached"))))
                 (let ((dispatch (make-dynamic-config-http-dispatch rt)))
                   (call-with-values
                     (lambda () (dispatch method path body))
                     (lambda res
                       (if (or (null? res) (not (car res)))
                         #f
                         (let ((code      (car res))
                               (resp-json (caddr res)))
                           (when (and (fixnum? code) (fx= code 200))
                             (mesh-gateway-sync-dynamic-config! ctrl))
                           (cons (%status-line-for-code code)
                                 (http-json-parse resp-json))))))))))))))))

;; Exception-safe, input-validated EMMU route dispatcher returning `(status-line . json-hash)` or `#f`.
(def (mesh-gateway-handle-emmu-route! gw rl obj req-dom)
  (cond
   ((http-rl-match? rl "POST" "/v1/8d/emmu/fork")
    (let* ((psid (http-json-extract-str obj "parent_session_id" "default-8d-session"))
           (csid (http-json-extract-str obj "child_session_id" "fork-8d-session")))
      (if (not (and (mesh-gateway-id-safe? psid) (mesh-gateway-id-safe? csid)))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-fork-session! (.@ gw emmu-cache) psid csid req-dom))))
               (code (%req-key res 'status)))
          (if (%req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("child_session_id"       . ,(%req-key res 'child-session))
                  ("slot_idx"               . ,(%req-key res 'slot-idx))
                  ("epoch_gen"              . ,(%req-key res 'epoch-gen))
                  ("parent_cap_gen"         . ,(%req-key res 'parent-cap-gen))
                  ("h_spine"                . ,(%req-key res 'h-spine-hex))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/park")
    (let ((sid (http-json-extract-str obj "session_id" "default-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-park-session! (.@ gw emmu-cache) sid req-dom))))
               (code (%req-key res 'status)))
          (if (%req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("phase"                  . "symbolic")
                  ("dedup_hits"             . ,(%req-key res 'dedup-hits))
                  ("dedup_saved_bytes"      . ,(%req-key res 'dedup-saved-bytes))
                  ("live_entries"           . ,(%req-key res 'live-entries))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/recall")
    (let ((sid (http-json-extract-str obj "session_id" "default-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-recall-session! (.@ gw emmu-cache) sid req-dom))))
               (code (%req-key res 'status)))
          (if (%req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("phase"                  . "liquid")
                  ("restore_syscalls"       . ,(%req-key res 'restore-syscalls))
                  ("h_spine"                . ,(%req-key res 'h-spine-hex))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/compact")
    (let ((sid (http-json-extract-str obj "retract_session_id" "fork-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-cache-compact-session! (.@ gw emmu-cache) sid req-dom))))
               (code (%req-key res 'status)))
          (if (%req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                . #t)
                  ("cache_engine"      . "emmu-cache")
                  ("generation"        . ,(%req-key res 'generation))
                  ("live_entries"      . ,(%req-key res 'live-entries))
                  ("retracted_entries" . ,(%req-key res 'retracted-entries)))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/feedback")
    (let* ((sid (http-json-extract-str obj "session_id" "default-8d-session"))
           (vrd (http-json-extract-str obj "verdict" "absorb")))
      (cond
       ((not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id")))))
       ((not (mesh-gateway-verdict-valid? vrd))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_feedback_verdict")))))
       (else
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda ()
                        (if (string=? vrd "reject")
                          (emmu-feedback-reject-rollback! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid req-dom)
                          (emmu-feedback-absorb! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid req-dom)))))
               (code (%req-key res 'status)))
          (if (%req-key res 'ok)
            (cons "200 OK"
              (if (string=? (%req-key res 'verdict) "reject")
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("verdict"                . "reject")
                    ("dred_epoch"             . ,(%req-key res 'dred-epoch))
                    ("firewall_rollbacks"     . ,(%req-key res 'firewall-rollbacks))
                    ("restore_syscalls"       . ,(%req-key res 'restore-syscalls))
                    ("restored_h_spine"       . ,(%req-key res 'restored-h-spine-hex))
                    ("emmu_cache_native_only" . 1)))
                (list->hash-table
                  `(("ok"                     . #t)
                    ("cache_engine"           . "emmu-cache")
                    ("verdict"                . "absorb")
                    ("epoch_gen"              . ,(%req-key res 'epoch-gen))
                    ("anchor_unique"          . ,(%req-key res 'anchor-unique))
                    ("novel_unique"           . ,(%req-key res 'novel-unique))
                    ("disk_gguf_reads"        . 0)
                    ("h_spine"                . ,(%req-key res 'h-spine-hex))
                    ("emmu_cache_native_only" . 1)))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res))))))))

   ((http-rl-match? rl "POST" "/v1/8d/emmu/super32-prune")
    (let ((sid (http-json-extract-str obj "session_id" "default-8d-session")))
      (if (not (mesh-gateway-id-safe? sid))
        (cons "400 Bad Request" (list->hash-table '(("ok" . #f) ("error" . "invalid_session_id"))))
        (let* ((res (mesh-gateway-with-gpu-lock gw
                      (lambda () (emmu-feedback-super32-prune! (.@ gw emmu-cache) (.@ gw emmu-feedback) sid req-dom 0.0))))
               (code (%req-key res 'status)))
          (if (%req-key res 'ok)
            (cons "200 OK"
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("scanned"                . ,(%req-key res 'scanned))
                  ("eligible"               . ,(%req-key res 'eligible))
                  ("kept"                   . ,(%req-key res 'kept))
                  ("pruned"                 . ,(%req-key res 'pruned))
                  ("sink_local_kept"        . ,(%req-key res 'sink-local-kept))
                  ("iso_excluded"           . ,(%req-key res 'iso-excluded))
                  ("neon_scalar_parity"     . ,(%req-key res 'neon-scalar-parity))
                  ("emmu_cache_native_only" . 1))))
            (cons (if (= code 403) "403 Forbidden" "400 Bad Request")
                  (mesh-gateway-error-hash res)))))))

   (else #f)))

(def (mesh-gateway-handle-chat-route! gw conn rl obj bearer req-dom eff-quota)
  (let ((slp (standard-sleep-check-503! gw)))
    (if slp
      (http-write-json-response conn (car slp) (cadr slp) extra-headers: (caddr slp))
      (let ((val (mesh-gateway-validate-chat-request
                   obj default-model: (mesh-gateway-default-model-id (.@ gw ctrl)))))
        (if (not (mesh-gateway-alist-ref val 'ok #f))
          (http-write-json-response conn "400 Bad Request" (mesh-gateway-error-hash val))
          (let* ((model   (%req-key val 'model))
                 (prompt  (%req-key val 'prompt))
                 (max-tok (%req-key val 'max-tokens))
                 (stream? (%req-key val 'stream?))
                 (sess    (%req-key val 'session-id))
                 (paged?  (%req-key val 'paged?))
                 (k-cap   (%req-key val 'k-cap)))
            (if stream?
              (let* ((hdr-sent (make-atomic-box #f))
                     (ensure-sse-hdr!
                       (lambda ()
                         (when (atomic-box-try-set-once! hdr-sent #t)
                           (display "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n" conn)
                           (force-output conn))))
                     (res (mesh-gateway-execute-inference!
                            gw model prompt max-tok sess req-dom
                            (lambda (piece idx)
                              (ensure-sse-hdr!)
                              (display "data: " conn)
                              (display (http-json-encode
                                         (list->hash-table
                                           `(("id"      . ,(string-append "chatcmpl-" (number->string idx)))
                                             ("object"  . "chat.completion.chunk")
                                             ("model"   . ,model)
                                             ("choices" . ,(list (list->hash-table
                                                                   `(("index" . 0)
                                                                     ("delta" . ,(list->hash-table `(("content" . ,piece)))))))))))
                                       conn)
                              (display "\n\n" conn)
                              (force-output conn))
                            paged-bank?: paged? k-max-cap: k-cap
                            max-clusters-per-tenant: eff-quota)))
                (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                  (let ((code (%req-key res 'status)))
                    (when (= code 429)
                      (audit-trail-record-event! gw "quota_429" 429 rl bearer req-dom (%req-key res 'error)))
                    (unless (atomic-box-ref hdr-sent)
                      (http-write-json-response conn (observability-status-line code) (observability-error-hash res))))
                  (begin
                    (ensure-sse-hdr!)
                    (display "data: " conn)
                    (display (http-json-encode
                               (list->hash-table
                                 `(("id"           . "chatcmpl-meta")
                                   ("object"       . "chat.completion.chunk")
                                   ("model"        . ,(%req-key res 'model))
                                   ("choices"      . ,(list (list->hash-table
                                                              `(("index"         . 0)
                                                                ("delta"         . ,(make-hash-table))
                                                                ("finish_reason" . "stop")))))
                                   ("x_idwr_8d_meta" . ,(mesh-gateway-meta-hash res)))))
                             conn)
                    (display "\n\ndata: [DONE]\n\n" conn)
                    (force-output conn))))
              (let ((res (mesh-gateway-execute-inference!
                           gw model prompt max-tok sess req-dom #f
                           paged-bank?: paged? k-max-cap: k-cap
                           max-clusters-per-tenant: eff-quota)))
                (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
                  (let ((code (%req-key res 'status)))
                    (when (= code 429)
                      (audit-trail-record-event! gw "quota_429" 429 rl bearer req-dom (%req-key res 'error)))
                    (http-write-json-response conn (observability-status-line code) (observability-error-hash res)))
                  (http-write-json-response conn "200 OK"
                    (list->hash-table
                      `(("id"           . "chatcmpl-sync")
                        ("object"       . "chat.completion")
                        ("model"        . ,(%req-key res 'model))
                        ("choices"      . ,(list (list->hash-table
                                                   `(("index"         . 0)
                                                     ("message"       . ,(list->hash-table
                                                                           `(("role"    . "assistant")
                                                                             ("content" . ,(%req-key res 'text)))))
                                                     ("finish_reason" . "stop")))))
                        ("x_idwr_8d_meta" . ,(mesh-gateway-meta-hash res))))))))))))))

(def (mesh-gateway-handle-client! gw conn)
  (with-exception-catcher
    (lambda (e)
      (display-exception e (host-console-error-port))
      (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-port-close! conn))))
    (lambda ()
      (let ((req (http-read-request conn))
            (lc  (.@ gw lifecycle)))
        (when req
          (let ((rl0 (car req)))
            (cond
             ((not (http-rl-valid-target? rl0))
              (http-write-json-response conn "400 Bad Request"
                (list->hash-table '(("ok" . #f) ("error" . "invalid_request_target")))))
             ((http-rl-match? rl0 "GET" "/healthz")
              (let ((hz (cloud-daemon-healthz-response gw)))
                (http-write-json-response conn (car hz) (cdr hz))))
             ((http-rl-match? rl0 "GET" "/readyz")
              (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
              (let ((rz (cloud-daemon-readyz-response gw telemetry: (mesh-gateway-telemetry-alist gw))))
                (http-write-json-response conn (car rz) (cdr rz))))
             ((http-rl-match? rl0 "GET" "/metrics")
              (http-write-text-response conn "200 OK"
                "text/plain; version=0.0.4; charset=utf-8"
                (observability-format-prometheus-metrics gw (mesh-gateway-telemetry-alist gw))))
             ((not (gateway-lifecycle-enter-request! lc))
              (http-write-json-response conn "503 Service Unavailable"
                (list->hash-table
                  '(("ok"           . #f)
                    ("error"        . "gateway_draining")
                    ("cache_engine" . "emmu-cache")))))
             (else
              (dynamic-wind
                (lambda () #f)
                (lambda ()
                  (let* ((rl     rl0)
                         (body   (cadr req))
                         (obj    (http-json-parse body))
                         (bearer (http-req-bearer-token req))
                         (auth   (tenant-auth-authorize-request! gw rl obj bearer)))
                    (if (not (%req-key auth 'ok))
                      (let ((ra (assoc 'retry-after auth)))
                        (http-write-json-response conn
                          (observability-status-line (%req-key auth 'status))
                          (observability-error-hash auth)
                          extra-headers: (if ra (list (cons "Retry-After" (cdr ra))) '())))
                      (let ((conc (standard-concurrency-try-enter! gw rl auth)))
                        (if (not (%req-key conc 'ok))
                          (http-write-json-response conn "503 Service Unavailable" (observability-error-hash conc)
                            extra-headers: '(("Retry-After" . "1")))
                          (dynamic-wind (lambda () #f)
                            (lambda ()
                              (let* ((eff-quota (%req-key auth 'effective-quota))
                                     (req-dom   (http-resolve-tenant-domain obj auth))
                                     (sp (and req-dom
                                              (standard-protocol-try-http-route! gw rl body auth
                                                (lambda (m p mt s d q cb)
                                                  (mesh-gateway-execute-inference!
                                                    gw m p mt s d cb paged-bank?: #t k-max-cap: 2 max-clusters-per-tenant: q))
                                                (lambda ()
                                                  (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
                                                  (mesh-gateway-telemetry-alist gw)) conn: conn))))
                                (cond
                                 ((not req-dom)
                                  (http-write-json-response conn "403 Forbidden"
                                    (list->hash-table '(("ok" . #f) ("error" . "invalid_tenant_domain")))))
                                 ((eq? sp 'streamed) #t)
                                 (sp (http-write-json-response conn (car sp) (cadr sp) extra-headers: (caddr sp)))
                                 ((http-rl-match? rl "GET" "/health")
                                  (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
                                  (http-write-json-response conn "200 OK"
                                    (mesh-gateway-health-json (mesh-gateway-active-models (.@ gw ctrl)))))
                                 ((http-rl-match? rl "GET" "/v1/models")
                                  (mesh-gateway-sync-dynamic-config! (.@ gw ctrl))
                                  (http-write-json-response conn "200 OK"
                                    (mesh-gateway-models-json (mesh-gateway-active-models (.@ gw ctrl)))))
                                 ((http-rl-match? rl "GET" "/v1/profiles")
                                  (http-write-json-response conn "200 OK"
                                    (mesh-gateway-supported-profiles-json)))
                                 ((mesh-gateway-handle-dynamic-config-route! gw rl body auth)
                                  => (lambda (dcr)
                                       (http-write-json-response conn (car dcr) (cdr dcr))))
                                 ((http-rl-match? rl "GET" "/v1/8d/telemetry")
                                  (http-write-json-response conn "200 OK"
                                    (http-format-mesh-telemetry-json (mesh-gateway-telemetry-alist gw))
                                    extra-headers: (standard-deprecation-headers rl)))
                                 ((http-rl-match? rl "POST" "/v1/chat/completions")
                                  (unified-dispatch-canonical-chat!
                                    "POST" "/v1/chat/completions" body obj
                                    (lambda (_valid)
                                      (mesh-gateway-handle-chat-route! gw conn rl obj bearer req-dom eff-quota))
                                    (lambda (verdict)
                                      (http-write-json-response conn
                                        (%status-line-for-code (route-ingress-verdict-http-status verdict))
                                        (hash ("error" (route-ingress-verdict-error-code verdict))
                                              ("message" (route-ingress-verdict-reason verdict)))))))
                                 (else
                                  (let ((emmu-r (mesh-gateway-handle-emmu-route! gw rl obj req-dom)))
                                    (if emmu-r
                                      (http-write-json-response conn (car emmu-r) (cdr emmu-r))
                                      (let* ((sid (http-json-extract-str obj "session_id" "default-8d-session"))
                                             (dom req-dom)
                                             (mdl (http-json-extract-str obj "model"
                                                    (or (mesh-gateway-default-model-id (.@ gw ctrl)) "default-model")))
                                             (prm (http-json-extract-str obj "prompt" "SysML CBMC Z3 formal proof."))
                                             (er  (or (emmu-escape-try-http-route!
                                                        rl sid dom (.@ gw emmu-cache) (.@ gw emmu-feedback)
                                                        (.@ gw emmu-escape) (.@ gw gpu-mutex))
                                                      (wormhole-try-http-route! gw rl mdl prm sid dom)
                                                      (predictive-try-http-route! gw rl mdl prm)
                                                      (universal-basis-try-http-route! gw rl body sid dom)
                                                      (cross-model-transfer-try-http-route! gw rl body sid dom)
                                                      (spectral-cluster-try-http-route! gw rl body sid dom)
                                                      (paged-multiturn-try-http-route! gw rl body auth)
                                                      (packstore-restart-try-http-route! gw rl body)
                                                      (cloud-daemon-try-http-route! gw rl body)
                                                      (observability-try-http-route! gw rl (lambda () (mesh-gateway-telemetry-alist gw)))
                                                      (tenant-auth-try-http-route! gw rl body)
                                                      (plas-try-http-route! gw rl body)
                                                      (ratelimit-audit-try-http-route! gw rl))))
                                        (if er
                                          (http-write-json-response conn (car er) (cdr er)
                                            extra-headers: (standard-deprecation-headers rl))
                                          (http-write-json-response conn "404 Not Found"
                                            (list->hash-table '(("error" . "not_found"))))))))))))
                            (lambda () (standard-concurrency-leave! gw conc))))))))
                (lambda () (gateway-lifecycle-leave-request! lc))))))))
      (host-port-close! conn))))

(def (start-mesh-gateway-http! gw)
  (let ((ctrl (.@ gw ctrl)))
    ;; Four-state CAS prevents double-start listener leaks and post-close resurrection.
    (if (not (mesh-gateway-try-begin-start! ctrl))
      gw
      (with-exception-catcher
        (lambda (e)
          (mesh-gateway-abort-start! ctrl)
          (raise e))
        (lambda ()
          (let* ((port (.@ gw port))
                 (srv  (host-transport-open-tcp-server (list port-number: port reuse-address: #t char-encoding: 'UTF-8))))
            (atomic-box-set! (.@ gw server-box) srv)
            (atomic-box-set! (.@ gw running-box) #t)
            (if (not (mesh-gateway-finish-start! ctrl))
              (begin
                (atomic-box-set! (.@ gw running-box) #f)
                (atomic-box-set! (.@ gw server-box) #f)
                (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-port-close! srv)))
                gw)
              (let ((th (host-thread-start!
                          (host-thread-make
                            (lambda ()
                              (let lp ()
                                (when (fx= (mesh-gateway-phase ctrl) +mesh-gateway-phase-running+)
                                  (let ((conn (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (read srv)))))
                                    (when conn
                                      (if (mesh-gateway-try-enter-conn! ctrl)
                                        (host-thread-start!
                                          (host-thread-make
                                            (lambda ()
                                              (dynamic-wind
                                                (lambda () #f)
                                                (lambda () (mesh-gateway-handle-client! gw conn))
                                                (lambda () (mesh-gateway-leave-conn! ctrl))))))
                                        (with-exception-catcher %mesh-gateway-routes-record-fault-false!
                                          (lambda ()
                                            (http-write-json-response conn "503 Service Unavailable"
                                              (list->hash-table '(("ok" . #f) ("error" . "gateway_overloaded")))
                                              extra-headers: '(("Retry-After" . "1")))
                                            (host-port-close! conn))))
                                      (lp))))))))))
                (atomic-box-set! (.@ gw thread-box) th)
                gw))))))))

(def (stop-mesh-gateway-http! gw)
  (let ((ctrl (.@ gw ctrl)))
    (when (mesh-gateway-try-begin-stop! ctrl)
      (atomic-box-set! (.@ gw running-box) #f)
      (let ((srv (atomic-box-take! (.@ gw server-box))))
        (when srv
          (with-exception-catcher %mesh-gateway-routes-record-fault-false! (lambda () (host-port-close! srv)))))
      (mesh-gateway-wait-drain! ctrl 200)
      (mesh-gateway-finish-stop! ctrl))))

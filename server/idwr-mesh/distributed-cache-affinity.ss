;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: JSON-Prototype-Driven Distributed Cache-Affinity Routing
;;; & OpenAI `/v1/responses` Native SSE Streaming (`server/idwr-mesh/distributed-cache-affinity.ss`,
;;; `REQ-IDWR-94`, 269-Mutant / 41st SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).
;;;
;;; Connects the declarative `json-proto` POO protocol registry (`protocol-registry.ss`)
;;; directly into the live HTTP serving plane:
;;;   1. `GET /v1/protocols` & `GET /v1/protocols/{id}` — live discovery of all
;;;      composed standard & cloud-platform JSON protocol prototypes.
;;;   2. `POST /admin/protocols/load` — admin-gated runtime loading of external
;;;      JSON extension files (`{"path": ...}`) or inline specs (`{"spec": ...}`)
;;;      with strict `ServingProtocolContract` validation and atomic registration.
;;;   3. `POST /v1/routing/cache-affinity` + prototype-driven affinity headers
;;;      (`X-Cache-Affinity-Key`, `X-Cache-Node-ID`, `X-EMMU-Cluster-Fingerprint`)
;;;      aligned with SGLang Router / K8s GIE EPP / Mooncake cache-aware routing.
;;;   4. Native OpenAI `/v1/responses` SSE streaming (`event: response.created`,
;;;      `event: response.output_text.delta`, `event: response.completed`,
;;;      `data: [DONE]`) supporting both same-model recall & cross-model spectral
;;;      bridge continuation.

(export MeshDistributedCacheAffinity.
        gateway-protocol-registry
        gateway-node-id
        gateway-set-node-id!
        distributed-affinity-headers
        distributed-write-responses-sse!
        distributed-try-http-route!
        json-proto-distributed-serving-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/idwr-mesh/gateway-feature-assembly
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-protocol
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-try-set-once!))

(.def (MeshDistributedCacheAffinity. self)
  cache-engine: 'emmu-cache
  role:         'json-proto-distributed-cache-affinity-and-sse)

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def (%default-model-id)
  (let* ((cfg-feat (.@ IdwrMeshGatewayFeatures. governed-reload))
         (mid      ((.@ cfg-feat active-default-model-id) "")))
    (if (and (string? mid) (> (string-length mid) 0))
      mid
      "qwen4-35b-a3b")))

(def (%model-family s)
  (if (and (string? s) (http-str-find-sub (string-downcase s) "gemma" 0)) "gemma" "qwen"))

(def (%canonical-model s)
  (cond
   ((or (not (string? s)) (= (string-length s) 0)) (%default-model-id))
   ((string=? (string-downcase s) "gemma") "gemma-4-26b-a4b")
   ((string=? (string-downcase s) "qwen")  "qwen4-35b-a3b")
   (else s)))

(def (%sha256-prefix16 text)
  (let ((h (audit-sha256-hex text)))
    (if (>= (string-length h) 16) (substring h 0 16) "0000000000000000")))

(def (gateway-protocol-registry gw)
  (mesh-program-singleton-get-or-compile!
    (.@ (.@ gw lifecycle) protocol-registry-box)
    make-protocol-registry))

(def (gateway-node-id gw)
  (let ((nid (atomic-box-ref (.@ (.@ gw lifecycle) node-id-box))))
    (if (and (string? nid) (> (string-length nid) 0))
      nid
      (string-append "kontinuum-node-" (number->string (.@ gw port))))))

(def (gateway-set-node-id! gw nid)
  (when (and (string? nid) (> (string-length nid) 0))
    (atomic-box-set! (.@ (.@ gw lifecycle) node-id-box) nid)))

(def (%cluster-fingerprint gw dom sid)
  (let* ((ps  (emmu-cache-pack-stats-alist (.@ gw emmu-cache)))
         (gen (%aref ps 'generation 0)))
    (%sha256-prefix16
      (string-append "emmu:d" (number->string dom)
                     ":g" (number->string gen)
                     ":s" sid))))

(def (distributed-affinity-headers gw dom rid sid cache-key)
  (let* ((reg     (gateway-protocol-registry gw))
         (proto   (protocol-registry-active-responses-proto reg))
         (aff-hdr (.ref proto 'cache-affinity-header))
         (nod-hdr (.ref proto 'cache-node-header))
         (cls-hdr (.ref proto 'cache-cluster-header))
         (aff-key (string-append "t" (number->string dom) ":"
                                 (if (> (string-length cache-key) 0) cache-key rid))))
    `((,aff-hdr . ,aff-key)
      (,nod-hdr . ,(gateway-node-id gw))
      (,cls-hdr . ,(%cluster-fingerprint gw dom sid)))))

(def (%write-sse-event! conn ev-name payload-hash)
  (display (string-append "event: " ev-name "\n"
                          "data: " (http-json-encode payload-hash) "\n\n")
           conn)
  (force-output conn))

(def (%nth-or xs idx dflt)
  (let lp ((ys xs) (i 0))
    (cond ((null? ys) dflt)
          ((= i idx) (car ys))
          (else (lp (cdr ys) (+ i 1))))))

;; Native OpenAI `/v1/responses` SSE streaming driven by the active POO prototype.
(def (distributed-write-responses-sse! gw conn hdrs rid model prev-id created-at run-fn on-complete-fn)
  (let* ((reg        (gateway-protocol-registry gw))
         (proto      (protocol-registry-active-responses-proto reg))
         (evs        (.ref proto 'sse-events))
         (ev-created (%nth-or evs 0 "response.created"))
         (ev-delta   (%nth-or evs 1 "response.output_text.delta"))
         (ev-done    (%nth-or evs 2 "response.completed"))
         (done-mark  (.ref proto 'sse-done-sentinel))
         (lc         (.@ gw lifecycle))
         (mtx        (.@ lc mtx))
         (hdr-sent   (make-atomic-box #f))
         (ensure-hdr!
           (lambda ()
             (when (atomic-box-try-set-once! hdr-sent #t)
               (let ((extra-str
                       (let lp ((xs hdrs) (acc ""))
                         (if (null? xs) acc
                           (lp (cdr xs)
                               (string-append acc (caar xs) ": " (cdar xs) "\r\n"))))))
                 (display (string-append "HTTP/1.1 200 OK\r\n"
                                         "Content-Type: text/event-stream\r\n"
                                         "Cache-Control: no-cache\r\n"
                                         extra-str
                                         "Connection: close\r\n\r\n")
                          conn)
                 (force-output conn)
                 (let ((init-resp
                         (list->hash-table
                           (append `(("id"         . ,rid)
                                     ("object"     . "response")
                                     ("created_at" . ,created-at)
                                     ("status"     . "in_progress")
                                     ("model"      . ,model)
                                     ("output"     . ()))
                                   (if (> (string-length prev-id) 0)
                                     `(("previous_response_id" . ,prev-id))
                                     '())))))
                   (%write-sse-event! conn ev-created
                     (list->hash-table
                       `(("type"     . ,ev-created)
                         ("response" . ,init-resp)))))))))
         (res (run-fn
                (lambda (piece idx)
                  (ensure-hdr!)
                  (%write-sse-event! conn ev-delta
                    (list->hash-table
                      `(("type"           . ,ev-delta)
                        ("response_id"    . ,rid)
                        ("output_index"   . 0)
                        ("content_index"  . 0)
                        ("sequence_number" . ,idx)
                        ("delta"          . ,piece))))))))
    (if (let ((okp (assoc 'ok res))) (and okp (not (cdr okp))))
      (let ((code (%aref res 'status 500)))
        (if (atomic-box-ref hdr-sent)
          (begin
            (display (string-append "data: " done-mark "\n\n") conn)
            (force-output conn)
            'streamed)
          (list (cond ((= code 429) "429 Too Many Requests")
                      ((= code 403) "403 Forbidden")
                      (else "400 Bad Request"))
                (list->hash-table
                  `(("error" . ,(list->hash-table
                                  `(("type"    . "invalid_request_error")
                                    ("code"    . ,(%aref res 'error "inference_failed"))
                                    ("message" . ,(%aref res 'error "inference_failed")))))))
                '())))
      (let ((final-resp (on-complete-fn res)))
        (ensure-hdr!)
        (mesh-with-owned-lock mtx
          (lambda ()
            (atomic-box-update! (.@ lc responses-sse-count-box) (lambda (cur) (+ cur 1)))))
        (%write-sse-event! conn ev-done
          (list->hash-table
            `(("type"     . ,ev-done)
              ("response" . ,final-resp))))
        (display (string-append "data: " done-mark "\n\n") conn)
        (force-output conn)
        'streamed))))

(def (%find-tenant-affinity-record lc dom is-admin? prev-id cache-key)
  (mesh-with-owned-lock (.@ lc mtx)
    (lambda ()
      (let ((store (atomic-box-ref (.@ lc responses-store-box))))
        (cond
         ((> (string-length prev-id) 0)
          (let ((rec (hash-get store prev-id)))
            (and rec (or is-admin? (= (%aref rec 'tenant-domain -1) dom)) rec)))
         ((> (string-length cache-key) 0)
          (let ((found #f))
            (hash-for-each
              (lambda (_k rec)
                (when (and (not found)
                           (string=? (%aref rec 'prompt-cache-key "") cache-key)
                           (or is-admin? (= (%aref rec 'tenant-domain -1) dom)))
                  (set! found rec)))
              store)
            found))
         (else #f))))))

(def (%handle-cache-affinity-probe! gw body auth)
  (let* ((lc        (.@ gw lifecycle))
         (mtx       (.@ lc mtx))
         (reg       (gateway-protocol-registry gw))
         (rproto    (protocol-registry-active-router-proto reg))
         (obj       (http-json-parse body))
         (model     (%canonical-model (http-json-extract-str obj "model" (%default-model-id))))
         (prev-id   (http-json-extract-str obj "previous_response_id" ""))
         (cache-key (http-json-extract-str obj "prompt_cache_key" ""))
         (dom       (http-resolve-tenant-domain obj auth))
         (is-admin? (%aref auth 'is-admin #f)))
    (if (not dom)
      (list "403 Forbidden"
            (list->hash-table '(("ok" . #f) ("error" . "invalid_tenant_domain")))
            '())
      (let* ((rec       (%find-tenant-affinity-record lc dom is-admin? prev-id cache-key))
             (ps        (emmu-cache-pack-stats-alist (.@ gw emmu-cache)))
             (sleeping? (fx> (atomic-fxbox-ref (.@ lc sleep-word-atomic) 'acquire) 0))
             (inflight  (atomic-box-ref (.@ lc inflight-box))))
        (mesh-with-owned-lock mtx
          (lambda ()
            (atomic-box-update! (.@ lc affinity-probes-box) (lambda (cur) (+ cur 1)))))
        (let* ((same-fam? (and rec (string=? (%model-family (%aref rec 'model "")) (%model-family model))))
               (xm?       (and rec (not same-fam?)))
               (resident? (if rec #t #f))
               (locality  (cond (same-fam? "hot_emmu_resident")
                                (xm?       "cross_model_spectral_bridge")
                                (else      "cold_miss")))
               (score     (cond (sleeping? 0.0)
                                (same-fam? 1.0)
                                (xm?       0.85)
                                (else      0.0)))
               (action    (cond (sleeping? "route_other_sleeping")
                                (same-fam? "route_local")
                                (xm?       "route_local_spectral_bridge")
                                (else      "route_any")))
               (aff-key   (if rec
                            (string-append "t" (number->string dom) ":"
                                           (if (> (string-length cache-key) 0) cache-key (%aref rec 'id "")))
                            ""))
               (fp        (if rec (%cluster-fingerprint gw dom (%aref rec 'session-id "")) ""))
               (hdrs      (if rec
                            (distributed-affinity-headers gw dom (%aref rec 'id "")
                                                          (%aref rec 'session-id "") cache-key)
                            `((,(.ref rproto 'cache-node-header) . ,(gateway-node-id gw))))))
          (list "200 OK"
                (list->hash-table
                  `(("ok"                  . #t)
                    ("protocol_id"         . ,(.ref rproto 'protocol-id))
                    ("cache_engine"        . "emmu-cache")
                    ("node_id"             . ,(gateway-node-id gw))
                ("model"               . ,model)
                ("resident"            . ,resident?)
                ("locality"            . ,locality)
                ("affinity_score"      . ,score)
                ("recommended_action"  . ,action)
                ("cache_affinity_key"  . ,aff-key)
                ("cluster_fingerprint" . ,fp)
                ("pack_generation"     . ,(%aref ps 'generation 0))
                ("active_inflight"     . ,inflight)
                ("is_sleeping"         . ,sleeping?)
                ("handoff_eligible"    . ,(and resident? sleeping?))
                ("tenant_domain"       . ,(if rec (%aref rec 'tenant-domain 0) 0))))
            hdrs))))))

(def (%handle-admin-protocol-load! gw rl body)
  (let* ((reg  (gateway-protocol-registry gw))
         (obj  (http-json-parse body))
         (path (http-json-extract-str obj "path" ""))
         (spec (hash-get obj "spec"))
         (res  (cond
                ((> (string-length path) 0)
                 (protocol-registry-load-json-file! reg path))
                ((hash-table? spec)
                 (protocol-registry-load-json-datum! reg spec source: "admin-http"))
                (else
                 `((ok . #f) (status . 400) (error . "missing_path_or_spec"))))))
    (if (%aref res 'ok #f)
      (begin
        (audit-trail-record-event! gw "protocol_load" 200 rl "admin-http" 0
                                   (%aref res 'protocol-id ""))
        (list "200 OK"
              (list->hash-table
                `(("ok"               . #t)
                  ("cache_engine"     . "emmu-cache")
                  ("protocol_id"      . ,(%aref res 'protocol-id ""))
                  ("extends"          . ,(%aref res 'extends ""))
                  ("registry_version" . ,(%aref res 'registry-version 1))
                  ("protocol"         . ,(%aref res 'proto-json (make-hash-table)))))
              '()))
      (begin
        (audit-trail-record-event! gw "protocol_load_400" 400 rl "admin-http" 0
                                   (%aref res 'error "invalid_protocol"))
        (list "400 Bad Request"
              (list->hash-table
                `(("ok"           . #f)
                  ("cache_engine" . "emmu-cache")
                  ("error"        . ,(%aref res 'error "invalid_protocol"))))
              '())))))

(def (distributed-try-http-route! gw rl path body auth)
  (let ((get?  (string-prefix? "GET " rl))
        (post? (string-prefix? "POST " rl)))
    (cond
     ((and get? (string=? path "/v1/protocols"))
      (list "200 OK" (protocol-registry-discovery-json (gateway-protocol-registry gw)) '()))
     ((and get? (> (string-length path) 14)
           (string-prefix? "/v1/protocols/" path))
      (let* ((pid  (substring path 14 (string-length path)))
             (item (protocol-registry-item-json (gateway-protocol-registry gw) pid)))
        (if item
          (list "200 OK"
                (list->hash-table
                  `(("ok"       . #t)
                    ("protocol" . ,item)))
                '())
          (list "404 Not Found"
                (list->hash-table
                  '(("ok"    . #f)
                    ("error" . "protocol_not_found")))
                '()))))
     ((and post? (string=? path "/admin/protocols/load"))
      (%handle-admin-protocol-load! gw rl body))
     ((and post? (string=? path "/v1/routing/cache-affinity"))
      (%handle-cache-affinity-probe! gw body auth))
     (else
      (state-handoff-try-http-route! gw (gateway-protocol-registry gw) rl path body)))))

(def (json-proto-distributed-serving-contract-admitted?
      native-only planes-disjoint builtin-protos inherit-ok disc-200 item-200
      ext-200 ext-400 ext-403 crashes deadlocks
      sse-created sse-deltas sse-completed sse-done sse-xm
      aff-hdrs aff-hot aff-xm aff-xtenant rec-sys
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint builtin-protos inherit-ok disc-200 item-200
                      ext-200 ext-400 ext-403 crashes deadlocks
                      sse-created sse-deltas sse-completed sse-done sse-xm
                      aff-hdrs aff-hot aff-xm aff-xtenant rec-sys
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-json-proto-distributed-serving-admitted v) 1)))

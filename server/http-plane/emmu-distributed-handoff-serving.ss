;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0141:
;;;   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
;;;   Epoch Fencing & Live Dual-Node TCP Failover Closure.
;;;
;;; Exposes unified `json-proto` handoff endpoints on Island-2:
;;;   - `GET  /v1/protocols/handoff/telemetry`   (mesh epoch/transfer/fencing counters)
;;;   - `POST /v1/protocols/handoff/export`      (F12 u32 tenant-sealed, allowed while draining!)
;;;   - `POST /v1/protocols/handoff/accept`      (F12 u32 tenant-sealed, SHA-256 + epoch fence)
;;;   - `POST /v1/protocols/handoff/select-peer` (F12 u32 tenant-sealed, deterministic peer score)
;;;
;;; Also provides `make-emmu-distributed-handoff-node-bundle` and
;;; `make-emmu-distributed-node-dispatcher` so multi-node integration suites can
;;; launch completely isolated Node-A & Node-B live loopback TCP servers with
;;; zero shared global mutable state.

(import (only-in :std/sync/atomic
                 make-atomic-box atomic-box-ref atomic-box-set! memory-order)
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-verify
                 %has-prefix?)
        :tao3k/kontinuum/runtime/emmu/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu/distributed-handoff-mesh
        :tao3k/kontinuum/server/idwr-mesh/protocol-registry
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export EmmuDistributedNodeBundle
        EmmuDistributedNodeBundle?
        EmmuDistributedNodeBundle-node-id
        EmmuDistributedNodeBundle-mesh
        EmmuDistributedNodeBundle-bridge
        EmmuDistributedNodeBundle-drain-coord
        EmmuDistributedNodeBundle-quota-ctrl
        EmmuDistributedNodeBundle-audit-ctrl
        EmmuDistributedNodeBundle-registry
        make-emmu-distributed-handoff-node-bundle
        release-emmu-distributed-handoff-node-bundle!
        make-emmu-distributed-node-dispatcher
        reset-emmu-distributed-handoff-serving!
        current-emmu-distributed-handoff-mesh
        dispatch-emmu-distributed-handoff-route)

(def *dhm-serving-mu* (make-mutex 'dhm-serving-state))
(def *dhm-serving-mesh-box* (make-atomic-box #f))

(defstruct EmmuDistributedNodeBundle
  (node-id
   dir
   store
   bank
   mesh
   bridge
   drain-coord
   quota-ctrl
   audit-ctrl
   registry)
  transparent: #t)

(def (%dhm-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%dhm-ensure-global-mesh!)
  (let ((cur (atomic-box-ref *dhm-serving-mesh-box* (memory-order acquire))))
    (if (DistributedHandoffMesh? cur)
      cur
      ;; Resolve upstream bridge strictly outside `*dhm-serving-mu*` (flat lock depth <= 1).
      (let* ((br      (current-emmu-distributed-protocol-bridge))
             (node-id (if (DistributedProtocolBridge? br)
                        (DistributedProtocolBridge-node-id br)
                        "kontinuum-emmu-node")))
        (with-owned-mutex-wait *dhm-serving-mu*
          (let ((cur2 (atomic-box-ref *dhm-serving-mesh-box* (memory-order acquire))))
            (if (DistributedHandoffMesh? cur2)
              cur2
              (let ((m (make-distributed-handoff-mesh node-id)))
                (atomic-box-set! *dhm-serving-mesh-box* m (memory-order release))
                m))))))))

(def (current-emmu-distributed-handoff-mesh)
  (%dhm-ensure-global-mesh!))

(def (reset-emmu-distributed-handoff-serving!
       node-id: (node-id "kontinuum-emmu-node")
       max-handoff-hops: (max-hops 4))
  (let ((m (make-distributed-handoff-mesh node-id max-handoff-hops: max-hops)))
    (with-owned-mutex-wait *dhm-serving-mu*
      (atomic-box-set! *dhm-serving-mesh-box* m (memory-order release))
      m)))

(def (make-emmu-distributed-handoff-node-bundle
       (node-id : :string)
       (dir : :string)
       max-sessions: (max-sessions 8)
       max-handoff-hops: (max-hops 4)
       policy-epoch: (policy-epoch 1))
  (create-directory* dir)
  (let* ((store (make-durable-checkpoint-store dir))
         (bank  (make-dual-silicon-bank))
         (mesh  (make-distributed-handoff-mesh node-id max-handoff-hops: max-hops))
         (br    (make-distributed-protocol-bridge node-id))
         (coord (let-values (((_ok _st c) (acquire-graceful-drain-coordinator! dir)))
                  c))
         (quota (make-observability-quota-controller max-sessions: max-sessions))
         (audit (make-audit-chain-policy-controller dir
                  policy-epoch: policy-epoch
                  max-sessions: max-sessions))
         (reg   (make-protocol-registry)))
    (make-EmmuDistributedNodeBundle node-id dir store bank mesh br coord quota audit reg)))

(def (release-emmu-distributed-handoff-node-bundle! (b : EmmuDistributedNodeBundle))
  (let ((c (EmmuDistributedNodeBundle-drain-coord b)))
    (when (GracefulDrainCoordinator? c)
      (release-graceful-drain-coordinator! c)))
  #t)

(def (%dash->underscore (s : :string))
  (let* ((len0 (string-length s))
         (n    (if (and (> len0 0) (char=? (string-ref s (- len0 1)) #\?))
                 (- len0 1)
                 len0))
         (out  (make-string n)))
    (let lp ((i 0))
      (if (< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (+ i 1)))
        out))))

(def (%dhm-telemetry-hash mesh)
  (let ((al (distributed-handoff-mesh-telemetry mesh))
        (ht (make-hash-table)))
    (for-each
      (lambda (kv)
        (let ((k (symbol->string (car kv)))
              (v (cdr kv)))
          (hash-put! ht (%dash->underscore k) v)))
      al)
    ht))

(def (%dhm-handle-export mesh drain-coord audit-ctrl body)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%dhm-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td     (hash-get j "tenant_domain"))
             (sid    (hash-get j "session_id"))
             (dst    (hash-get j "target_node_id"))
             (tkt    (or (hash-get j "ticket_digest_hex") ""))
             (ov-hop (hash-get j "override_hop_count")))
        (cond
         ((or (not (integer? td)) (<= td 0))
          (%dhm-json #f 403 (hash ("error" "invalid-tenant-domain")
                                  ("reason" "invalid-tenant"))))
         ((or (not (string? sid)) (= (string-length sid) 0))
          (%dhm-json #f 400 (hash ("error" "missing-session-id"))))
         ((or (not (string? dst)) (= (string-length dst) 0))
          (%dhm-json #f 400 (hash ("error" "missing-target-node-id"))))
         (else
          (let-values (((ok? status reason env)
                        (distributed-handoff-mesh-export!
                          mesh sid td dst
                          ticket-digest-hex: (if (string? tkt) tkt "")
                          drain-coord: drain-coord
                          audit-ctrl: audit-ctrl
                          override-hop-count: (if (integer? ov-hop) ov-hop #f))))
            (if ok?
              (%dhm-json #t 200
                (hash ("phase" "exported")
                      ("reason" "ok")
                      ("node_id" (DistributedHandoffMesh-node-id mesh))
                      ("hardware_dhm_caps" (distributed-handoff-mesh-caps))
                      ("envelope" (handoff-envelope->hash env))))
              (%dhm-json #f status
                (hash ("phase" "rejected")
                      ("reason" (symbol->string reason))
                      ("node_id" (DistributedHandoffMesh-node-id mesh))
                      ("session_id" sid)))))))))))

(def (%dhm-handle-accept mesh drain-coord quota-ctrl bridge audit-ctrl body)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%dhm-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((env    (if (hash-table? (hash-get j "envelope")) (hash-get j "envelope") j))
             (td     (or (hash-get j "tenant_domain") (hash-get env "tenant_domain")))
             (sid    (hash-get env "session_id"))
             (src    (hash-get env "source_node_id"))
             (src-ep (hash-get env "source_epoch"))
             (inc-ep (or (hash-get env "target_epoch") (hash-get env "incoming_epoch")))
             (hops   (hash-get env "hop_count"))
             (ckpts  (rc-opt-exact-int env "checkpoint_count" 1 1 +rc-max-u32+))
             (mid    (or (hash-get env "model_id") "emmu-runtime-model"))
             (tkt    (or (hash-get env "ticket_digest_hex") ""))
             (seal   (or (hash-get env "envelope_seal_hex") "")))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%dhm-json #f 403 (hash ("error" "invalid-tenant-domain")
                                  ("reason" "invalid-tenant"))))
         ((or (not (string? sid)) (= (string-length sid) 0)
              (not (string? src)) (= (string-length src) 0)
              (not (exact-integer? src-ep)) (< src-ep 0)
              (not (exact-integer? inc-ep)) (< inc-ep 0)
              (not (exact-integer? hops)) (< hops 0)
              (eq? ckpts 'invalid))
          (%dhm-json #f 400 (hash ("error" "malformed-handoff-envelope"))))
         (else
          (let-values (((ok? status reason new-ep)
                        (distributed-handoff-mesh-accept!
                          mesh sid td src src-ep inc-ep hops
                          ckpts
                          (if (string? tkt) tkt "")
                          (if (string? seal) seal "")
                          model-id: (if (string? mid) mid "emmu-runtime-model")
                          drain-coord: drain-coord
                          quota-ctrl: quota-ctrl
                          protocol-bridge: bridge
                          audit-ctrl: audit-ctrl)))
            (if ok?
              (%dhm-json #t 200
                (hash ("phase" "accepted")
                      ("reason" "ok")
                      ("node_id" (DistributedHandoffMesh-node-id mesh))
                      ("session_id" sid)
                      ("tenant_domain" td)
                      ("source_node_id" src)
                      ("new_local_epoch" new-ep)
                      ("ownership_transferred" #t)
                      ("hardware_dhm_caps" (distributed-handoff-mesh-caps))))
              (%dhm-json #f status
                (hash ("phase" "rejected")
                      ("reason" (symbol->string reason))
                      ("node_id" (DistributedHandoffMesh-node-id mesh))
                      ("session_id" sid)
                      ("local_epoch" new-ep)
                      ("ownership_transferred" #f)))))))))))

(def (%dhm-handle-select-peer mesh body)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%dhm-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td    (hash-get j "tenant_domain"))
             (src   (or (hash-get j "source_node_id") (DistributedHandoffMesh-node-id mesh)))
             (peers (hash-get j "candidates")))
        (cond
         ((or (not (integer? td)) (<= td 0))
          (%dhm-json #f 403 (hash ("error" "invalid-tenant-domain")
                                  ("reason" "invalid-tenant"))))
         ((not (list? peers))
          (%dhm-json #f 400 (hash ("error" "missing-candidates-list"))))
         (else
          (let-values (((sel? status reason best eligible)
                        (distributed-handoff-mesh-select-peer!
                          mesh td (if (string? src) src "") peers)))
            (if sel?
              (%dhm-json #t 200
                (hash ("phase" "peer_selected")
                      ("reason" "ok")
                      ("selected_peer" best)
                      ("eligible_count" eligible)
                      ("hardware_dhm_caps" (distributed-handoff-mesh-caps))))
              (%dhm-json #f status
                (hash ("phase" "rejected")
                      ("reason" (symbol->string reason))
                      ("eligible_count" eligible)))))))))))

(def (dispatch-emmu-distributed-handoff-route
       (method : :string)
       (path : :string)
       (body : :string)
       mesh: (mesh-opt #f)
       drain-coord: (drain-opt #f)
       quota-ctrl: (quota-opt #f)
       bridge: (bridge-opt #f)
       audit-ctrl: (audit-opt #f)
       firewall-quarantined?-fn: (_fw-fn #f))
  (let ((mesh  (or mesh-opt (%dhm-ensure-global-mesh!)))
        (drain (or drain-opt (current-emmu-graceful-drain-coordinator)))
        (quota (or quota-opt (current-emmu-observability-quota-controller)))
        (br    (or bridge-opt (current-emmu-distributed-protocol-bridge)))
        (audit (or audit-opt (current-emmu-audit-policy-controller))))
    (cond
     ((and (string=? method "GET")
           (string=? path "/v1/protocols/handoff/telemetry"))
      (%dhm-json #t 200 (%dhm-telemetry-hash mesh)))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/handoff/export"))
      (%dhm-handle-export mesh drain audit body))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/handoff/accept"))
      (%dhm-handle-accept mesh drain quota br audit body))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/handoff/select-peer"))
      (%dhm-handle-select-peer mesh body))
     (else #f))))

;; Isolated per-node live HTTP dispatcher for multi-node dual-TCP failover!
;; Handles:
;;   - `/v1/protocols/handoff/*` (export, accept, select-peer, telemetry)
;;   - `/v1/protocols` & `/v1/protocols/{id}` (using bundle's own protocol registry)
;;   - `/v1/routing/cache-affinity` (using bundle's own bridge + drain + quota)
;;   - `/v1/emmu/sessions/durable-stream/drain/begin` (using bundle's own drain coord)
;;   - `/v1/emmu/audit/verify` (using bundle's own SHA-256 audit chain)
(def (make-emmu-distributed-node-dispatcher (b : EmmuDistributedNodeBundle))
  (let ((mesh  (EmmuDistributedNodeBundle-mesh b))
        (br    (EmmuDistributedNodeBundle-bridge b))
        (drain (EmmuDistributedNodeBundle-drain-coord b))
        (quota (EmmuDistributedNodeBundle-quota-ctrl b))
        (audit (EmmuDistributedNodeBundle-audit-ctrl b))
        (reg   (EmmuDistributedNodeBundle-registry b)))
    (lambda (method path body)
      (cond
       ((or (string=? path "/v1/protocols/handoff/telemetry")
            (string=? path "/v1/protocols/handoff/export")
            (string=? path "/v1/protocols/handoff/accept")
            (string=? path "/v1/protocols/handoff/select-peer"))
        (dispatch-emmu-distributed-handoff-route
          method path body
          mesh: mesh drain-coord: drain quota-ctrl: quota
          bridge: br audit-ctrl: audit))
       ((and (string=? method "GET") (string=? path "/v1/protocols"))
        (let ((d (protocol-registry-discovery-json reg)))
          (hash-put! d "node_id" (EmmuDistributedNodeBundle-node-id b))
          (hash-put! d "hardware_dhm_caps" (distributed-handoff-mesh-caps))
          (%dhm-json #t 200 d)))
       ((and (string=? method "GET")
             (fx> (string-length path) 14)
             (%has-prefix? "/v1/protocols/" path))
        (let* ((pid (substring path 14 (string-length path)))
               (item (protocol-registry-item-json reg pid)))
          (if item
            (%dhm-json #t 200 (hash ("protocol" item) ("node_id" (EmmuDistributedNodeBundle-node-id b))))
            (%dhm-json #f 404 (hash ("error" "protocol-not-found") ("protocol_id" pid))))))
       ((and (string=? method "POST") (string=? path "/v1/routing/cache-affinity"))
        (let ((j (tl-parse-json body)))
          (if (not (hash-table? j))
            (%dhm-json #f 400 (hash ("error" "invalid-json-body")))
            (let ((td (rc-opt-exact-int j "tenant_domain" 'invalid 1 +rc-max-u32+)))
              (if (eq? td 'invalid)
                (%dhm-json #f 403 (hash ("error" "invalid-tenant-domain")
                                        ("reason" "invalid-tenant")))
                (let* ((sid  (or (hash-get j "session_id") (hash-get j "cache_affinity_key") ""))
                       (mid  (or (hash-get j "model") (hash-get j "model_id") "emmu-runtime-model"))
                       (res  (distributed-protocol-bridge-probe-affinity!
                               br
                               td
                               (if (string? mid) mid "emmu-runtime-model")
                               session-id: (if (string? sid) sid "")
                               drain-coord: drain
                               quota-ctrl: quota))
                       (ht   (make-hash-table)))
                  (for-each
                    (lambda (kv)
                      (let ((k (symbol->string (car kv)))
                            (v (cdr kv)))
                        (hash-put! ht (%dash->underscore k)
                                   (if (symbol? v) (symbol->string v) v))))
                    res)
                  (hash-put! ht "node_id" (EmmuDistributedNodeBundle-node-id b))
                  (%dhm-json #t 200 ht)))))))
       ((and (string=? method "POST")
             (string=? path "/v1/emmu/sessions/durable-stream/drain/begin"))
        (let-values (((ok? status dres)
                      (begin-graceful-drain-and-seal!
                        drain
                        (EmmuDistributedNodeBundle-store b)
                        (EmmuDistributedNodeBundle-bank b))))
          (if ok?
            (let ((ticket (cdr (assq 'ticket dres))))
              (%dhm-json #t 200
                (hash ("node_id" (EmmuDistributedNodeBundle-node-id b))
                      ("drain_state" (symbol->string (GracefulDrainCoordinator-drain-state drain)))
                      ("ticket_seal_sha256"
                       (if (GracefulHandoffTicket? ticket)
                         (GracefulHandoffTicket-seal-sha256 ticket)
                         "")))))
            (%dhm-json #f status (hash ("error" "drain-begin-failed"))))))
       ((and (string=? method "GET") (string=? path "/v1/emmu/audit/verify"))
        (let* ((v     (verify-emmu-audit-chain audit))
               (valid (cdr (assq 'valid? v)))
               (code  (cdr (assq 'http-status v)))
               (cnt   (cdr (assq 'entries-verified v)))
               (head  (cdr (assq 'tail-hash v))))
          (%dhm-json valid code
            (hash ("valid" valid)
                  ("entries_verified" cnt)
                  ("tail_hash" head)
                  ("node_id" (EmmuDistributedNodeBundle-node-id b))))))
       (else #f)))))

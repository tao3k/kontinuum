;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0145:
;;;   EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
;;;   Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach.
;;;
;;; Exposes unified `json-proto` reconciliation endpoints on Island-2:
;;;   - `GET  /v1/protocols/reconcile/telemetry`
;;;   - `POST /v1/protocols/reconcile/evacuate-batch`
;;;   - `POST /v1/protocols/reconcile/split-brain`
;;;   - `POST /v1/protocols/reconcile/stream-reattach`

(import (only-in :std/sync/atomic
                 make-atomic-box atomic-box-ref atomic-box-set! memory-order)
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        :tao3k/kontinuum/runtime/emmu/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/emmu/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export EmmuFederatedReconcilerNodeBundle
        EmmuFederatedReconcilerNodeBundle?
        EmmuFederatedReconcilerNodeBundle-node-id
        EmmuFederatedReconcilerNodeBundle-quorum-bundle
        EmmuFederatedReconcilerNodeBundle-reconciler
        make-emmu-federated-reconciler-node-bundle
        release-emmu-federated-reconciler-node-bundle!
        make-emmu-federated-reconciler-node-dispatcher
        reset-emmu-federated-reconciler-serving!
        current-emmu-federated-reconciler
        dispatch-emmu-federated-reconciler-route)

(def *fqr-serving-mu* (make-mutex 'fqr-serving-state))
(def *fqr-serving-rec-box* (make-atomic-box #f))

(defstruct EmmuFederatedReconcilerNodeBundle
  (node-id
   quorum-bundle
   reconciler)
  transparent: #t)

(def (%fqr-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%fqr-ensure-global-rec!)
  (let ((cur (atomic-box-ref *fqr-serving-rec-box* (memory-order acquire))))
    (if (FederatedQuorumReconciler? cur)
      cur
      ;; Resolve upstream bridge strictly outside `*fqr-serving-mu*` (flat lock depth <= 1).
      (let* ((br      (current-emmu-distributed-protocol-bridge))
             (node-id (if (DistributedProtocolBridge? br)
                        (DistributedProtocolBridge-node-id br)
                        "kontinuum-emmu-node")))
        (with-owned-mutex-wait *fqr-serving-mu*
          (let ((cur2 (atomic-box-ref *fqr-serving-rec-box* (memory-order acquire))))
            (if (FederatedQuorumReconciler? cur2)
              cur2
              (let ((r (make-federated-quorum-reconciler node-id)))
                (atomic-box-set! *fqr-serving-rec-box* r (memory-order release))
                r))))))))

(def (current-emmu-federated-reconciler)
  (%fqr-ensure-global-rec!))

(def (reset-emmu-federated-reconciler-serving!
       node-id: (node-id "kontinuum-emmu-node"))
  ;; Resolve upstream audit controller strictly outside `*fqr-serving-mu*`.
  (let* ((audit-ctrl (current-emmu-audit-policy-controller))
         (r          (make-federated-quorum-reconciler
                       node-id
                       audit-controller: audit-ctrl)))
    (with-owned-mutex-wait *fqr-serving-mu*
      (atomic-box-set! *fqr-serving-rec-box* r (memory-order release))
      r)))

(def (make-emmu-federated-reconciler-node-bundle
       node-id
       checkpoint-dir
       cluster-size: (cluster-size 3)
       lease-ttl-ms: (lease-ttl-ms 15000)
       failure-threshold: (failure-threshold 2)
       cooldown-ms: (cooldown-ms 5000))
  (let* ((qb (make-emmu-cluster-quorum-node-bundle
              node-id checkpoint-dir
              cluster-size: cluster-size
              lease-ttl-ms: lease-ttl-ms
              failure-threshold: failure-threshold
              cooldown-ms: cooldown-ms))
         (hb (EmmuClusterQuorumNodeBundle-handoff-bundle qb))
         (rec (make-federated-quorum-reconciler
               node-id
               audit-controller: (EmmuDistributedNodeBundle-audit-ctrl hb))))
    (make-EmmuFederatedReconcilerNodeBundle node-id qb rec)))

(def (release-emmu-federated-reconciler-node-bundle! bundle)
  (release-emmu-cluster-quorum-node-bundle!
   (EmmuFederatedReconcilerNodeBundle-quorum-bundle bundle)))

(def (%fqr-telemetry->hash rec)
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! ht (symbol->string (car kv)) (cdr kv)))
      (federated-reconciler-telemetry rec))
    (hash-put! ht "protocol_id" "kontinuum-emmu-federated-reconciler-v1")
    (hash-put! ht "extends" "kontinuum-emmu-quorum-failover-v1")
    ht))

(def (%fqr-parse-peers peers-raw)
  (if (not (list? peers-raw))
    (values '() 0 0 0 (make-hash-table))
    (let ((peer-map (make-hash-table)))
      (let loop ((xs peers-raw) (healthy '()) (drain 0) (open-c 0) (total 0))
        (if (null? xs)
          (values (reverse healthy) drain open-c total peer-map)
          (let ((p (car xs)))
            (if (not (hash-table? p))
              (loop (cdr xs) healthy drain open-c total)
              (let* ((nid (hash-get p "node_id"))
                     (draining? (and (hash-get p "draining") #t))
                     (open? (and (hash-get p "circuit_open") #t))
                     (healthy-flag (let ((h (hash-get p "healthy")))
                                     (if (boolean? h) h #t))))
                (when (and (string? nid) (> (string-length nid) 0))
                  (hash-put! peer-map nid p))
                (cond
                 (draining?
                  (loop (cdr xs) healthy (+ drain 1) open-c (+ total 1)))
                 (open?
                  (loop (cdr xs) healthy drain (+ open-c 1) (+ total 1)))
                 ((and healthy-flag (string? nid) (> (string-length nid) 0))
                  (loop (cdr xs) (cons nid healthy) drain open-c (+ total 1)))
                 (else
                  (loop (cdr xs) healthy drain open-c (+ total 1))))))))))))

(def (%fqr-peer-http-post host port path payload-ht)
  (let* ((body (tl-to-json payload-ht))
         (res (router-backend-http-request
               `((host . ,host) (port . ,port))
               "POST" path body ""))
         (ok? (and (pair? res) (cdr (assoc 'ok res))))
         (status (if (and (pair? res) (assoc 'status res)) (cdr (assoc 'status res)) 503))
         (rbody (if (and (pair? res) (assoc 'body res)) (cdr (assoc 'body res)) ""))
         (parsed (if (and (string? rbody) (> (string-length rbody) 0))
                   (tl-parse-json rbody)
                   #f)))
    (values ok? status parsed)))

(def (%fqr-execute-live-assignment
       td session-id target-node-id source-meta peer-ht quorum-term)
  (let* ((src-id (or (hash-get source-meta "node_id") "source-node"))
         (src-host (or (hash-get source-meta "host") "127.0.0.1"))
         (src-port-v (rc-opt-exact-int source-meta "port" 0 0 +rc-max-port+))
         (src-port (if (exact-integer? src-port-v) src-port-v 0))
         (ticket-hex (or (hash-get source-meta "ticket_digest_hex") ""))
         (dst-host (if (hash-table? peer-ht) (or (hash-get peer-ht "host") "127.0.0.1") "127.0.0.1"))
         (dst-port-v (if (hash-table? peer-ht) (rc-opt-exact-int peer-ht "port" 0 0 +rc-max-port+) 0))
         (dst-port (if (exact-integer? dst-port-v) dst-port-v 0))
         (orch-host (or (hash-get source-meta "orchestrator_host") src-host))
         (orch-port-v (rc-opt-exact-int source-meta "orchestrator_port" src-port 0 +rc-max-port+))
         (orch-port (if (exact-integer? orch-port-v) orch-port-v src-port))
         (req-ht (hash
                  ("tenant_domain" td)
                  ("session_id" session-id)
                  ("tx_id" (string-append "tx-evac-" session-id))
                  ("source_node_id" src-id)
                  ("source_host" src-host)
                  ("source_port" src-port)
                  ("ticket_digest_hex" ticket-hex)
                  ("proposed_term" quorum-term)
                  ("cluster_size" 3)
                  ("votes_granted" 2)
                  ("simulate_lost_ack" #t)
                  ("peers"
                   (list (hash ("node_id" target-node-id)
                               ("host" dst-host)
                               ("port" dst-port)
                               ("draining" #f)
                               ("ready" #t)))))))
    (let-values (((ok? code parsed)
                  (%fqr-peer-http-post
                   orch-host orch-port "/v1/protocols/quorum/failover-orchestrate" req-ht)))
      (hash
       ("session_id" session-id)
       ("target_node_id" target-node-id)
       ("target_host" dst-host)
       ("target_port" dst-port)
       ("http_status" (if (fixnum? code) code 503))
       ("live_ok" (and ok? (fixnum? code) (= code 200)
                       (hash-table? parsed) (equal? (hash-get parsed "ok") #t)))
       ("winner_node_id" (if (hash-table? parsed) (or (hash-get parsed "target_node_id") (hash-get parsed "winner_node_id") "") ""))
       ("tx_phase" (if (hash-table? parsed) (or (hash-get parsed "phase") (hash-get parsed "tx_phase") "") ""))))))

(def (%fqr-handle-evacuate-batch rec body firewall-quarantined?-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%fqr-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (batch-id (or (hash-get j "batch_id") "batch-evac"))
             (sids (hash-get j "session_ids"))
             (peers-raw (hash-get j "peers"))
             (max-pp (rc-opt-exact-int j "max_sessions_per_peer" 8 1 +rc-max-u32+))
             (src-drain (let ((d (hash-get j "source_draining")))
                          (if (boolean? d) d #t)))
             (exec-live? (and (hash-get j "execute_live") #t))
             (source-meta (or (hash-get j "source") (make-hash-table)))
             (base-term (rc-opt-exact-int j "quorum_term" 1 0 +rc-max-u32+))
             (src-port-chk (if (hash-table? source-meta)
                             (rc-opt-exact-int source-meta "port" 0 0 +rc-max-port+)
                             'invalid))
             (orch-port-chk (if (hash-table? source-meta)
                              (rc-opt-exact-int source-meta "orchestrator_port" 0 0 +rc-max-port+)
                              'invalid)))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%fqr-json #f 403 (hash ("error" "forbidden-zero-tenant"))))
         ((and (procedure? firewall-quarantined?-fn) (firewall-quarantined?-fn td))
          (%fqr-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
         ((not (list? sids))
          (%fqr-json #f 400 (hash ("error" "session-ids-must-be-list"))))
         ((rc-any-invalid? (list max-pp base-term src-port-chk orch-port-chk))
          (%fqr-json #f 400 (hash ("error" "invalid-reconciler-parameter"))))
         (else
          (let-values (((healthy-ids drain-n open-n total-n peer-map) (%fqr-parse-peers peers-raw)))
            (let-values (((admitted? code status assignments deferred ceil)
                          (federated-reconciler-plan-evacuation!
                           rec batch-id td sids healthy-ids
                           total-peers: total-n
                           draining-peers: drain-n
                           open-circuit-peers: open-n
                           max-sessions-per-peer: max-pp
                           source-draining?: src-drain)))
              (let* ((assign-objs
                      (map (lambda (kv)
                             (let* ((p (hash-get peer-map (cdr kv)))
                                    (pv (if (hash-table? p) (rc-opt-exact-int p "port" 0 0 +rc-max-port+) 0)))
                               (hash ("session_id" (car kv))
                                     ("target_node_id" (cdr kv))
                                     ("target_host" (if (hash-table? p) (or (hash-get p "host") "") ""))
                                     ("target_port" (if (exact-integer? pv) pv 0)))))
                           assignments))
                     (live-receipts
                      (if (and admitted? exec-live?)
                        (let loop ((as assignments) (idx 0) (acc '()))
                          (if (null? as)
                            (reverse acc)
                            (let* ((sid (caar as))
                                   (dst (cdar as))
                                   (p (hash-get peer-map dst)))
                              (loop (cdr as) (+ idx 1)
                                    (cons (%fqr-execute-live-assignment
                                           td sid dst source-meta p
                                           (+ base-term idx))
                                          acc)))))
                        '()))
                     (resp (hash
                            ("batch_id" batch-id)
                            ("tenant_domain" td)
                            ("evac_status" (symbol->string status))
                            ("requested_sessions" (length sids))
                            ("assigned_count" (length assignments))
                            ("deferred_count" (length deferred))
                            ("per_peer_ceiling" ceil)
                            ("healthy_peers" (length healthy-ids))
                            ("draining_peers" drain-n)
                            ("open_circuit_peers" open-n)
                            ("assignments" assign-objs)
                            ("deferred_sessions" deferred)
                            ("live_executed" (and admitted? exec-live?))
                            ("live_receipts" live-receipts))))
                (%fqr-json admitted? code resp))))))))))

(def (%fqr-handle-split-brain rec body firewall-quarantined?-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%fqr-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (sid (hash-get j "session_id"))
             (ca (hash-get j "claim_a"))
             (cb (hash-get j "claim_b")))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%fqr-json #f 403 (hash ("error" "forbidden-zero-tenant"))))
         ((and (procedure? firewall-quarantined?-fn) (firewall-quarantined?-fn td))
          (%fqr-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
         ((or (not (string? sid)) (= (string-length sid) 0)
              (not (hash-table? ca)) (not (hash-table? cb)))
          (%fqr-json #f 400 (hash ("error" "missing-session-or-claims"))))
         (else
          (let ((ca-term (rc-opt-exact-int ca "quorum_term" 0 0 +rc-max-u32+))
                (ca-ep   (rc-opt-exact-int ca "fencing_epoch" 0 0 +rc-max-u32+))
                (cb-term (rc-opt-exact-int cb "quorum_term" 0 0 +rc-max-u32+))
                (cb-ep   (rc-opt-exact-int cb "fencing_epoch" 0 0 +rc-max-u32+)))
            (if (rc-any-invalid? (list ca-term ca-ep cb-term cb-ep))
              (%fqr-json #f 400 (hash ("error" "invalid-reconciler-parameter")))
              (let-values (((admitted? code outcome winner-node winner-term winner-epoch)
                            (federated-reconciler-reconcile-split-brain!
                             rec sid td
                             (or (hash-get ca "node_id") "node-a")
                             ca-term
                             ca-ep
                             (or (hash-get ca "tx_phase") "idle")
                             (or (hash-get ca "digest_hex") "")
                             (or (hash-get cb "node_id") "node-b")
                             cb-term
                             cb-ep
                             (or (hash-get cb "tx_phase") "idle")
                             (or (hash-get cb "digest_hex") ""))))
                (%fqr-json admitted? code
                           (hash
                            ("session_id" sid)
                            ("tenant_domain" td)
                            ("outcome" (symbol->string outcome))
                            ("winner_node_id" winner-node)
                            ("winner_term" winner-term)
                            ("winner_epoch" winner-epoch)
                            ("quarantined" (eq? outcome 'quarantine)))))))))))))

(def (%fqr-format-reattach-sse sid next-seq replay-count chunks)
  (let* ((header-frame
          (string-append
           "event: reattach\n"
           "data: "
           (tl-to-json (hash ("session_id" sid)
                             ("next_chunk_seq" next-seq)
                             ("replay_count" replay-count)))
           "\n\n"))
         (chunk-frames
          (let loop ((cs chunks) (acc ""))
            (if (null? cs)
              acc
              (let ((c (car cs)))
                (loop (cdr cs)
                      (string-append
                       acc
                       "event: token\n"
                       "data: "
                       (tl-to-json (hash ("seq" (car c)) ("text" (cdr c))))
                       "\n\n")))))))
    (string-append header-frame chunk-frames "data: [DONE]\n\n")))

(def (%fqr-handle-stream-reattach rec body firewall-quarantined?-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%fqr-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (sid (hash-get j "session_id"))
             (t-term (hash-get j "token_term"))
             (t-epoch (hash-get j "token_epoch"))
             (ack-seq (hash-get j "client_last_acked_seq"))
             (seal (hash-get j "reattach_seal_hex"))
             (want-sse? (and (hash-get j "stream") #t)))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%fqr-json #f 403 (hash ("error" "forbidden-zero-tenant"))))
         ((and (procedure? firewall-quarantined?-fn) (firewall-quarantined?-fn td))
          (%fqr-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
         ((or (not (string? sid)) (= (string-length sid) 0)
              (not (exact-integer? t-term))
              (not (exact-integer? t-epoch))
              (not (exact-integer? ack-seq))
              (not (string? seal)))
          (%fqr-json #f 400 (hash ("error" "missing-reattach-fields"))))
         (else
          (let-values (((admitted? code status next-seq replay-count chunks)
                        (federated-reconciler-validate-stream-reattach!
                         rec sid td t-term t-epoch ack-seq seal)))
            (if (and admitted? want-sse?)
              (values 200 "text/event-stream"
                      (%fqr-format-reattach-sse sid next-seq replay-count chunks))
              (%fqr-json admitted? code
                         (hash
                          ("session_id" sid)
                          ("tenant_domain" td)
                          ("reattach_status" (symbol->string status))
                          ("next_chunk_seq" next-seq)
                          ("replay_count" replay-count)
                          ("replayed_chunks"
                           (map (lambda (c) (hash ("seq" (car c)) ("text" (cdr c))))
                                chunks))))))))))))

(def (dispatch-emmu-federated-reconciler-route
       method path body
       reconciler: (rec-opt #f)
       firewall-quarantined?-fn: (fw-fn #f))
  (let ((rec (or rec-opt (%fqr-ensure-global-rec!))))
    (cond
     ((and (string=? method "GET")
           (string=? path "/v1/protocols/reconcile/telemetry"))
      (%fqr-json #t 200 (%fqr-telemetry->hash rec)))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/reconcile/evacuate-batch"))
      (%fqr-handle-evacuate-batch rec body fw-fn))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/reconcile/split-brain"))
      (%fqr-handle-split-brain rec body fw-fn))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/reconcile/stream-reattach"))
      (%fqr-handle-stream-reattach rec body fw-fn))
     (else #f))))

(def (make-emmu-federated-reconciler-node-dispatcher
       bundle
       firewall-quarantined?-fn: (fw-fn #f))
  (let ((rec (EmmuFederatedReconcilerNodeBundle-reconciler bundle))
        (quorum-disp (make-emmu-cluster-quorum-node-dispatcher
                      (EmmuFederatedReconcilerNodeBundle-quorum-bundle bundle)
                      firewall-quarantined?-fn: fw-fn)))
    (lambda (method path body)
      (cond
       ((or (string=? path "/v1/protocols/reconcile/telemetry")
            (string=? path "/v1/protocols/reconcile/evacuate-batch")
            (string=? path "/v1/protocols/reconcile/split-brain")
            (string=? path "/v1/protocols/reconcile/stream-reattach"))
        (dispatch-emmu-federated-reconciler-route
         method path body
         reconciler: rec
         firewall-quarantined?-fn: fw-fn))
       (else
        (quorum-disp method path body))))))

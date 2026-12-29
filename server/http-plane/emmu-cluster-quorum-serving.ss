;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0143:
;;;   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
;;;   Per-Node Circuit Breaker, Idempotent Two-Phase Handoff & Automatic
;;;   Multi-Node Live TCP Failover Orchestration.
;;;
;;; Exposes unified `json-proto` quorum failover endpoints on Island-2:
;;;   - `GET  /v1/protocols/quorum/telemetry`
;;;   - `POST /v1/protocols/quorum/lease`
;;;   - `POST /v1/protocols/quorum/circuit/step`
;;;   - `POST /v1/protocols/quorum/tx/step`
;;;   - `POST /v1/protocols/quorum/failover-orchestrate`

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-codec
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))

(export EmmuClusterQuorumNodeBundle
        EmmuClusterQuorumNodeBundle?
        EmmuClusterQuorumNodeBundle-node-id
        EmmuClusterQuorumNodeBundle-handoff-bundle
        EmmuClusterQuorumNodeBundle-quorum-coord
        make-emmu-cluster-quorum-node-bundle
        release-emmu-cluster-quorum-node-bundle!
        make-emmu-cluster-quorum-node-dispatcher
        reset-emmu-cluster-quorum-serving!
        current-emmu-cluster-quorum-coordinator
        dispatch-emmu-cluster-quorum-route)

(def *cqf-serving-mu* (make-completion-fifo-gate 'cqf-serving-state))
(def *cqf-serving-coord-box* (make-atomic-box #f))

(defstruct EmmuClusterQuorumNodeBundle
  (node-id
   handoff-bundle
   quorum-coord)
  transparent: #t)

(def (%cqf-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%cqf-ensure-global-coord!)
  (let ((cur (atomic-box-ref *cqf-serving-coord-box* (memory-order acquire))))
    (if (ClusterQuorumFailoverCoordinator? cur)
      cur
      (with-completion-fifo-gate *cqf-serving-mu*
        (let ((existing (atomic-box-ref *cqf-serving-coord-box* (memory-order acquire))))
          (if (ClusterQuorumFailoverCoordinator? existing)
            existing
            (let* ((br (current-emmu-distributed-protocol-bridge))
                   (c  (make-cluster-quorum-failover-coordinator
                         (if (DistributedProtocolBridge? br)
                           (DistributedProtocolBridge-node-id br)
                           "kontinuum-emmu-node"))))
              (atomic-box-set! *cqf-serving-coord-box* c (memory-order release))
              c)))))))

(def (current-emmu-cluster-quorum-coordinator)
  (%cqf-ensure-global-coord!))

(def (reset-emmu-cluster-quorum-serving!
       node-id: (node-id "kontinuum-emmu-node")
       cluster-size: (cluster-size 3)
       lease-ttl-ms: (lease-ttl-ms 15000)
       failure-threshold: (failure-threshold 2)
       cooldown-ms: (cooldown-ms 5000))
  (with-completion-fifo-gate *cqf-serving-mu*
    (let ((c (make-cluster-quorum-failover-coordinator
               node-id
               cluster-size: cluster-size
               lease-ttl-ms: lease-ttl-ms
               failure-threshold: failure-threshold
               cooldown-ms: cooldown-ms)))
      (atomic-box-set! *cqf-serving-coord-box* c (memory-order release))
      c)))

(def (make-emmu-cluster-quorum-node-bundle
       (node-id : :string)
       (dir : :string)
       cluster-size: (cluster-size 3)
       max-sessions: (max-sessions 8)
       max-handoff-hops: (max-hops 4)
       lease-ttl-ms: (lease-ttl-ms 15000)
       failure-threshold: (failure-threshold 2)
       cooldown-ms: (cooldown-ms 5000))
  (let* ((hb (make-emmu-distributed-handoff-node-bundle
               node-id dir
               max-sessions: max-sessions
               max-handoff-hops: max-hops))
         (qc (make-cluster-quorum-failover-coordinator
               node-id
               cluster-size: cluster-size
               lease-ttl-ms: lease-ttl-ms
               failure-threshold: failure-threshold
               cooldown-ms: cooldown-ms)))
    (make-EmmuClusterQuorumNodeBundle node-id hb qc)))

(def (release-emmu-cluster-quorum-node-bundle! (b : EmmuClusterQuorumNodeBundle))
  (release-emmu-distributed-handoff-node-bundle!
    (EmmuClusterQuorumNodeBundle-handoff-bundle b)))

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

(def (%sym-or-str->sym v fallback)
  (cond
    ((symbol? v) v)
    ((string? v) (string->symbol v))
    (else fallback)))

(def (%handle-quorum-telemetry coord)
  (let ((al (cluster-quorum-telemetry coord))
        (ht (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! ht (%dash->underscore (symbol->string (car kv))) (cdr kv)))
      al)
    (%cqf-json #t 200 ht)))

(def (%handle-quorum-lease coord body audit-ctrl firewall-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%cqf-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (sid (or (hash-get j "session_id") ""))
             (cand (or (hash-get j "candidate_node_id") ""))
             (votes (rc-opt-exact-int j "votes_granted" 0 0 +rc-max-u32+))
             (pterm (rc-opt-exact-int j "proposed_term" 0 0 +rc-max-u32+))
             (cs (rc-opt-exact-int j "cluster_size" #f 1 +rc-max-u32+))
             (cv (rc-opt-exact-int j "conflicting_votes" 0 0 +rc-max-u32+))
             (cht (and (hash-get j "conflicting_higher_term") #t))
             (now-ms (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+))
             (ttl (rc-opt-exact-int j "lease_ttl_ms" #f 1 +rc-max-ts-ms+)))
        (cond
          ((not (exact-integer? td))
           (%cqf-json #f 400 (hash ("error" "invalid-tenant-domain"))))
          ((and firewall-fn (> td 0) (firewall-fn td))
           (%cqf-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
          ((rc-any-invalid? (list votes pterm cs cv now-ms ttl))
           (%cqf-json #f 400 (hash ("error" "invalid-quorum-parameter"))))
          (else
           (let-values (((ok? code lstatus reason rec qneeded)
                         (cluster-quorum-acquire-lease!
                           coord sid td cand votes pterm
                           cluster-size: cs
                           conflicting-votes: cv
                           conflicting-higher-term?: cht
                           now-ms: now-ms
                           lease-ttl-ms: ttl
                           audit-ctrl: audit-ctrl)))
             (%cqf-json ok? code
               (hash ("lease_status" (symbol->string lstatus))
                     ("reason" (symbol->string reason))
                     ("quorum_needed" qneeded)
                     ("quorum_caps" (cluster-quorum-failover-caps))
                     ("granted_term" (if rec (QuorumLeaseRecord-quorum-term rec) 0))
                     ("owner_node_id" (if rec (QuorumLeaseRecord-owner-node-id rec) ""))
                     ("expires_at_ms" (if rec (QuorumLeaseRecord-expires-at-ms rec) 0)))))))))))

(def (%handle-quorum-circuit-step coord body firewall-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%cqf-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (pid (or (hash-get j "peer_id") ""))
             (ev (%sym-or-str->sym (hash-get j "event") 'invalid))
             (now-ms (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+))
             (ft (rc-opt-exact-int j "failure_threshold" #f 1 +rc-max-u32+))
             (cd (rc-opt-exact-int j "cooldown_ms" #f 0 +rc-max-ts-ms+)))
        (cond
          ((and (exact-integer? td) (> td 0) firewall-fn (firewall-fn td))
           (%cqf-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
          ((= (string-length pid) 0)
           (%cqf-json #f 400 (hash ("error" "missing-peer-id"))))
          ((rc-any-invalid? (list now-ms ft cd))
           (%cqf-json #f 400 (hash ("error" "invalid-quorum-parameter"))))
          (else
           (let-values (((allow? code nstate reason cb)
                         (cluster-quorum-step-circuit!
                           coord pid ev
                           now-ms: now-ms
                           failure-threshold: ft
                           cooldown-ms: cd)))
             (%cqf-json allow? code
               (hash ("peer_id" pid)
                     ("allow_traffic" allow?)
                     ("circuit_state" (symbol->string nstate))
                     ("failures" (PeerCircuitBreaker-failures cb))
                     ("probe_inflight" (PeerCircuitBreaker-probe-inflight? cb))
                     ("reason" (symbol->string reason))
                     ("quorum_caps" (cluster-quorum-failover-caps)))))))))))

(def (%handle-quorum-tx-step coord body audit-ctrl firewall-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%cqf-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (txid (or (hash-get j "tx_id") ""))
             (sid (or (hash-get j "session_id") ""))
             (src (or (hash-get j "source_node_id") ""))
             (dst (or (hash-get j "target_node_id") ""))
             (act (%sym-or-str->sym (hash-get j "action") 'invalid))
             (rterm (rc-opt-exact-int j "quorum_term" 0 0 +rc-max-u32+))
             (dhi (rc-opt-exact-int j "digest_hi" 0 0 +rc-max-ts-ms+))
             (dlo (rc-opt-exact-int j "digest_lo" 0 0 +rc-max-ts-ms+))
             (seal (or (hash-get j "seal_hex") ""))
             (now-ms (rc-opt-exact-int j "now_ms" #f 0 +rc-max-ts-ms+)))
        (cond
          ((not (exact-integer? td))
           (%cqf-json #f 400 (hash ("error" "invalid-tenant-domain"))))
          ((and firewall-fn (> td 0) (firewall-fn td))
           (%cqf-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
          ((rc-any-invalid? (list rterm dhi dlo now-ms))
           (%cqf-json #f 400 (hash ("error" "invalid-quorum-parameter"))))
          (else
           (let-values (((ok? code phase replay? reason _rec)
                         (cluster-quorum-step-tx!
                           coord txid sid td src dst act rterm dhi dlo seal
                           now-ms: now-ms
                           audit-ctrl: audit-ctrl)))
             (%cqf-json ok? code
               (hash ("tx_id" txid)
                     ("session_id" sid)
                     ("phase" (symbol->string phase))
                     ("idempotent_replay" replay?)
                     ("reason" (symbol->string reason))
                     ("quorum_caps" (cluster-quorum-failover-caps)))))))))))

(def (%peer-http-post host port path payload-ht)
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

(def (%orchestrate-2pc-on-target
       coord td sid txid src-id dst-id dst-host dst-port
       pterm qneeded dhi dlo exj now-ms sim-lost-ack? audit-ctrl)
  (let* ((prep-seal (cluster-quorum-compute-tx-seal
                      td sid src-id dst-id pterm dhi dlo 'prepare))
         (commit-seal (cluster-quorum-compute-tx-seal
                        td sid src-id dst-id pterm dhi dlo 'commit))
         (abort-seal (cluster-quorum-compute-tx-seal
                       td sid src-id dst-id pterm dhi dlo 'abort))
         (prep-payload
          (hash ("tenant_domain" td)
                ("tx_id" txid)
                ("session_id" sid)
                ("source_node_id" src-id)
                ("target_node_id" dst-id)
                ("action" "prepare")
                ("quorum_term" pterm)
                ("digest_hi" dhi)
                ("digest_lo" dlo)
                ("seal_hex" prep-seal)
                ("now_ms" now-ms)))
         (commit-payload
          (hash ("tenant_domain" td)
                ("tx_id" txid)
                ("session_id" sid)
                ("source_node_id" src-id)
                ("target_node_id" dst-id)
                ("action" "commit")
                ("quorum_term" pterm)
                ("digest_hi" dhi)
                ("digest_lo" dlo)
                ("seal_hex" commit-seal)
                ("now_ms" now-ms)))
         (abort-payload
          (hash ("tenant_domain" td)
                ("tx_id" txid)
                ("session_id" sid)
                ("source_node_id" src-id)
                ("target_node_id" dst-id)
                ("action" "abort")
                ("quorum_term" pterm)
                ("digest_hi" dhi)
                ("digest_lo" dlo)
                ("seal_hex" abort-seal)
                ("now_ms" now-ms))))
    (let-values (((pok? pcode _pj)
                  (%peer-http-post dst-host dst-port "/v1/protocols/quorum/tx/step" prep-payload)))
      (if (not (and pok? (= pcode 200)))
        (begin
          (cluster-quorum-step-circuit! coord dst-id 'failure now-ms: now-ms)
          (%cqf-json #f 503 (hash ("stage" "tx-prepare") ("target_status" pcode))))
        (let* ((env (hash-get exj "envelope"))
               (accept-body (hash ("tenant_domain" td) ("envelope" env))))
          (let-values (((acok? accode acj)
                        (%peer-http-post dst-host dst-port "/v1/protocols/handoff/accept" accept-body)))
            (if (not (and acok? (= accode 200)))
              ;; Compensating 2PC abort on target & coordinator when
              ;; target-accept fails after tx-prepare (zero orphan prepared tx!).
              (let-values (((abok? abcode _abj)
                            (%peer-http-post dst-host dst-port "/v1/protocols/quorum/tx/step" abort-payload)))
                (cluster-quorum-step-tx!
                  coord txid sid td src-id dst-id 'prepare pterm dhi dlo prep-seal
                  now-ms: now-ms audit-ctrl: audit-ctrl)
                (cluster-quorum-step-tx!
                  coord txid sid td src-id dst-id 'abort pterm dhi dlo abort-seal
                  now-ms: now-ms audit-ctrl: audit-ctrl)
                (cluster-quorum-step-circuit! coord dst-id 'failure now-ms: now-ms)
                (%cqf-json #f accode
                  (hash ("stage" "target-accept")
                        ("target_status" accode)
                        ("compensated_abort" (and abok? (= abcode 200))))))
              (let-values (((cok? ccode _cj)
                            (%peer-http-post dst-host dst-port "/v1/protocols/quorum/tx/step" commit-payload)))
                (if (not (and cok? (= ccode 200)))
                  (begin
                    (cluster-quorum-step-circuit! coord dst-id 'failure now-ms: now-ms)
                    (%cqf-json #f 503 (hash ("stage" "tx-commit") ("target_status" ccode))))
                  (let ((replay-ok? #f)
                        (replay-idemp? #f))
                    (when sim-lost-ack?
                      (let-values (((rok? rcode rj)
                                    (%peer-http-post dst-host dst-port "/v1/protocols/quorum/tx/step"
                                      commit-payload)))
                        (set! replay-ok? (and rok? (= rcode 200)))
                        (set! replay-idemp?
                          (and (hash-table? rj)
                               (eq? (hash-get rj "idempotent_replay") #t)))))
                    (cluster-quorum-step-circuit! coord dst-id 'success now-ms: now-ms)
                    (cluster-quorum-step-tx!
                      coord txid sid td src-id dst-id 'prepare pterm dhi dlo prep-seal
                      now-ms: now-ms audit-ctrl: audit-ctrl)
                    (cluster-quorum-step-tx!
                      coord txid sid td src-id dst-id 'commit pterm dhi dlo commit-seal
                      now-ms: now-ms audit-ctrl: audit-ctrl)
                    (%cqf-json #t 200
                      (hash ("tx_id" txid)
                            ("session_id" sid)
                            ("source_node_id" src-id)
                            ("target_node_id" dst-id)
                            ("quorum_term" pterm)
                            ("quorum_needed" qneeded)
                            ("phase" "committed")
                            ("target_epoch" (let ((te (and (hash-table? env)
                                                           (rc-opt-exact-int env "target_epoch" 0 0 +rc-max-u32+))))
                                              (if (exact-integer? te) te 0)))
                            ("lost_ack_replay_verified" (and replay-ok? replay-idemp?))
                            ("quorum_caps" (cluster-quorum-failover-caps))))))))))))))

(def (%cqf-filter pred xs)
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      (reverse acc)
      (let ((x (car rest)))
        (lp (cdr rest) (if (pred x) (cons x acc) acc))))))

(def (%handle-failover-orchestrate coord body audit-ctrl firewall-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%cqf-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (sid (or (hash-get j "session_id") ""))
             (txid (or (hash-get j "tx_id") (string-append "tx-" sid)))
             (src-id (or (hash-get j "source_node_id") ""))
             (src-host (or (hash-get j "source_host") (host-default-loopback-address)))
             (src-port (rc-opt-exact-int j "source_port" 0 0 +rc-max-port+))
             (pterm (rc-opt-exact-int j "proposed_term" 1 0 +rc-max-u32+))
             (cs (rc-opt-exact-int j "cluster_size" 3 1 +rc-max-u32+))
             (votes (rc-opt-exact-int j "votes_granted" 2 0 +rc-max-u32+))
             (peers (or (hash-get j "peers") '()))
             (ticket-hex (or (hash-get j "ticket_digest_hex") ""))
             (sim-lost-ack? (and (hash-get j "simulate_lost_ack") #t)))
        (cond
          ((not (exact-integer? td))
           (%cqf-json #f 400 (hash ("error" "invalid-tenant-domain"))))
          ((<= td 0)
           (%cqf-json #f 403 (hash ("error" "tenant-zero"))))
          ((and firewall-fn (firewall-fn td))
           (%cqf-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
          ((or (not (list? peers)) (rc-any-invalid? (list src-port pterm cs votes)))
           (%cqf-json #f 400 (hash ("error" "invalid-quorum-parameter"))))
          ((or (= (string-length sid) 0) (= (string-length src-id) 0) (<= src-port 0))
           (%cqf-json #f 400 (hash ("error" "missing-source-or-session"))))
          (else
           (let* ((now-ms (cluster-quorum-now-ms))
                  (eligible
                   (%cqf-filter
                     (lambda (p)
                       (and (hash-table? p)
                            (let ((pid (or (hash-get p "node_id") ""))
                                  (pport (rc-opt-exact-int p "port" 0 0 +rc-max-port+))
                                  (draining? (and (hash-get p "draining") #t))
                                  (ready? (not (eq? (hash-get p "ready") #f))))
                              (and (string? pid) (> (string-length pid) 0)
                                   (exact-integer? pport) (> pport 0)
                                   (not (string=? pid src-id))
                                   (not draining?)
                                   ready?
                                   (cluster-quorum-peer-allowed? coord pid now-ms: now-ms)))))
                     peers)))
             (if (null? eligible)
               (%cqf-json #f 503
                 (hash ("error" "no-eligible-quorum-peer")
                       ("reason" "circuit-open-or-draining")))
               (let* ((winner (car eligible))
                      (dst-id (hash-get winner "node_id"))
                      (dst-host (or (hash-get winner "host") (host-default-loopback-address)))
                      (dst-port (hash-get winner "port"))
                      (dhi (cluster-quorum-hash-id (string-append sid ":" src-id ":" dst-id)))
                      (dlo (cluster-quorum-hash-id (string-append txid ":" (number->string pterm)))))
                 (let-values (((lok? lcode _lst lreason _lrec qneeded)
                               (cluster-quorum-acquire-lease!
                                 coord sid td dst-id votes pterm
                                 cluster-size: cs now-ms: now-ms audit-ctrl: audit-ctrl)))
                   (if (not lok?)
                     (%cqf-json #f lcode
                       (hash ("stage" "quorum-lease")
                             ("reason" (symbol->string lreason))
                             ("quorum_needed" qneeded)))
                     (let-values (((tlok? tlcode _tlj)
                                   (%peer-http-post dst-host dst-port "/v1/protocols/quorum/lease"
                                     (hash ("tenant_domain" td)
                                           ("session_id" sid)
                                           ("candidate_node_id" dst-id)
                                           ("votes_granted" votes)
                                           ("proposed_term" pterm)
                                           ("cluster_size" cs)
                                           ("now_ms" now-ms)))))
                       (if (not (and tlok? (= tlcode 200)))
                         (begin
                           (cluster-quorum-step-circuit! coord dst-id 'failure now-ms: now-ms)
                           (%cqf-json #f 503 (hash ("stage" "target-lease-rpc") ("target_status" tlcode))))
                         (let-values (((exok? excode exj)
                                       (%peer-http-post src-host src-port "/v1/protocols/handoff/export"
                                         (hash ("tenant_domain" td)
                                               ("session_id" sid)
                                               ("target_node_id" dst-id)
                                               ("ticket_digest_hex" ticket-hex)))))
                           (if (not (and exok? (= excode 200) (hash-table? exj)))
                             (%cqf-json #f (if (= excode 200) 503 excode)
                               (hash ("stage" "source-export") ("source_status" excode)))
                             (%orchestrate-2pc-on-target
                               coord td sid txid src-id dst-id dst-host dst-port
                               pterm qneeded dhi dlo exj now-ms sim-lost-ack? audit-ctrl))))))))))))))))

(def (dispatch-emmu-cluster-quorum-route
       (method : :string)
       (path : :string)
       (body : :string)
       coord: (coord-opt #f)
       audit-ctrl: (audit-opt #f)
       firewall-quarantined?-fn: (firewall-fn #f))
  (let ((coord (or coord-opt (%cqf-ensure-global-coord!)))
        (audit (or audit-opt (current-emmu-audit-policy-controller))))
    (cond
      ((and (string=? method "GET") (string=? path "/v1/protocols/quorum/telemetry"))
       (%handle-quorum-telemetry coord))
      ((and (string=? method "POST") (string=? path "/v1/protocols/quorum/lease"))
       (%handle-quorum-lease coord body audit firewall-fn))
      ((and (string=? method "POST") (string=? path "/v1/protocols/quorum/circuit/step"))
       (%handle-quorum-circuit-step coord body firewall-fn))
      ((and (string=? method "POST") (string=? path "/v1/protocols/quorum/tx/step"))
       (%handle-quorum-tx-step coord body audit firewall-fn))
      ((and (string=? method "POST") (string=? path "/v1/protocols/quorum/failover-orchestrate"))
       (%handle-failover-orchestrate coord body audit firewall-fn))
      (else #f))))

(def (make-emmu-cluster-quorum-node-dispatcher
       (bundle : EmmuClusterQuorumNodeBundle)
       firewall-quarantined?-fn: (firewall-fn #f))
  (let* ((hb (EmmuClusterQuorumNodeBundle-handoff-bundle bundle))
         (qc (EmmuClusterQuorumNodeBundle-quorum-coord bundle))
         (ac (EmmuDistributedNodeBundle-audit-ctrl hb))
         (base-disp (make-emmu-distributed-node-dispatcher hb)))
    (lambda (method path body)
      (or (dispatch-emmu-cluster-quorum-route
            method path body
            coord: qc
            audit-ctrl: ac
            firewall-quarantined?-fn: firewall-fn)
          (base-disp method path body)))))

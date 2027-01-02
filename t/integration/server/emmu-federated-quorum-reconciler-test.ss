;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Three-Node Isolated Loopback TCP Integration, SSE Stream Re-Attach,
;;; Split-Brain Quarantine Red-Team & 8-Thread Actor-Fanout Concurrency Suite
;;; for ADR-0145 (`Runtime.emmu +federated-quorum-reconciler`).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/emmu-kv/features/federated-quorum-reconciler/types
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export emmu-federated-quorum-reconciler-test)

(def (%tcp-req port method path body)
  (let* ((res (router-backend-http-request
                `((host . "127.0.0.1") (port . ,port))
                method path body ""))
         (status (if (and (pair? res) (assoc 'status res)) (cdr (assoc 'status res)) 0))
         (rbody  (if (and (pair? res) (assoc 'body res)) (cdr (assoc 'body res)) "")))
    (values status rbody)))

(def (%str-contains? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
     ((= nlen 0) #t)
     ((> nlen hlen) #f)
     (else
      (let loop ((i 0))
        (cond
         ((> (+ i nlen) hlen) #f)
         ((string=? (substring hay i (+ i nlen)) needle) #t)
         (else (loop (+ i 1)))))))))

(def (%flip-hex-char s)
  (let ((c (string-ref s 0)))
    (string-append (if (char=? c #\0) "1" "0")
                   (substring s 1 (string-length s)))))

(def (%mk-reconciler-node-listener bundle)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-fqr" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-fqr" "src-model" "dst-model" cbank coord tbl)))
        (let* ((disp (make-emmu-federated-reconciler-node-dispatcher bundle))
               (gw   (new-unified-serving-gateway
                       (new-async-microkernel-wave-table env)
                       emmu-dispatcher: disp)))
          (start-unified-serving-http-listener! gw port: 0))))))

(def emmu-federated-quorum-reconciler-test
  (test-suite "ADR-0145 EMMU Federated Batch Evacuation, Split-Brain Reconciliation & Live SSE Re-Attach"

    (test-case "Plane-1 C11 caps, explicit POO enum contracts & 6-level json-proto inheritance"
      (check (federated-quorum-reconciler-caps) => 31)
      (check (emmu-has-federated-quorum-reconciler?) => #t)
      ;; Verify 6-level POO inheritance:
      ;; ServingProtocolBase -> OpenAIResponses -> KontinuumResponses ->
      ;; KontinuumSiliconControl -> KontinuumHandoffMesh -> KontinuumQuorumFailover ->
      ;; KontinuumFederatedReconciler
      (check (.@ KontinuumFederatedReconcilerProfile. protocol-id)
             => "kontinuum-emmu-federated-reconciler-v1")
      (check (.@ KontinuumFederatedReconcilerProfile. extends)
             => "kontinuum-emmu-quorum-failover-v1")
      (check (.@ KontinuumFederatedReconcilerProfile. backpressure-status) => 503)
      (let ((reg (make-protocol-registry)))
        (check (>= (length (protocol-registry-ids reg)) 9) => #t)
        (check (not (not (protocol-registry-get reg "kontinuum-emmu-federated-reconciler-v1"))) => #t))
      ;; Verify explicit POO enum types (positive & negative, ZERO Any)
      (check ((.ref EvacuationStatusType '.element?) 'planned) => #t)
      (check ((.ref EvacuationStatusType '.element?) 'partial) => #t)
      (check ((.ref EvacuationStatusType '.element?) 'bogus-evac) => #f)
      (check ((.ref ReconcileOutcomeType '.element?) 'quarantine) => #t)
      (check ((.ref ReconcileOutcomeType '.element?) 'converged) => #t)
      (check ((.ref ReconcileOutcomeType '.element?) 'bogus-rec) => #f)
      (check ((.ref StreamReattachStatusType '.element?) 'granted) => #t)
      (check ((.ref StreamReattachStatusType '.element?) 'bad-seal) => #t)
      (check ((.ref StreamReattachStatusType '.element?) 'bogus-reattach) => #f))

    (test-case "Live Three-Node Loopback TCP: Multi-Session Batch Evacuation, Split-Brain Quarantine & Live SSE Stream Transparent Re-Attach"
      (let* ((pid   (number->string (##os-getpid)))
             (dir-a (string-append "/tmp/kont-adr0145-node-a-" pid))
             (dir-b (string-append "/tmp/kont-adr0145-node-b-" pid))
             (dir-c (string-append "/tmp/kont-adr0145-node-c-" pid))
             (bnd-a (make-emmu-federated-reconciler-node-bundle "emmu-rec-alpha" dir-a cluster-size: 3))
             (bnd-b (make-emmu-federated-reconciler-node-bundle "emmu-rec-beta"  dir-b cluster-size: 3))
             (bnd-c (make-emmu-federated-reconciler-node-bundle "emmu-rec-gamma" dir-c cluster-size: 3))
             (lst-a #f)
             (lst-b #f)
             (lst-c #f))
        (unwind-protect
          (begin
            (set! lst-a (%mk-reconciler-node-listener bnd-a))
            (set! lst-b (%mk-reconciler-node-listener bnd-b))
            (set! lst-c (%mk-reconciler-node-listener bnd-c))
            (let* ((port-a (unified-serving-http-listener-port lst-a))
                   (port-b (unified-serving-http-listener-port lst-b))
                   (port-c (unified-serving-http-listener-port lst-c))
                   (qb-a   (EmmuFederatedReconcilerNodeBundle-quorum-bundle bnd-a))
                   (hb-a   (EmmuClusterQuorumNodeBundle-handoff-bundle qb-a))
                   (qb-b   (EmmuFederatedReconcilerNodeBundle-quorum-bundle bnd-b))
                   (hb-b   (EmmuClusterQuorumNodeBundle-handoff-bundle qb-b))
                   (rec-b  (EmmuFederatedReconcilerNodeBundle-reconciler bnd-b))
                   (td     4096)
                   (ticket-seal ""))
              (check (and (> port-a 0) (> port-b 0) (> port-c 0)
                          (not (= port-a port-b)) (not (= port-b port-c))) => #t)

              ;; 1. Register 2 live sessions on Node-A and initiate graceful drain over TCP
              (distributed-handoff-mesh-register-owned!
                (EmmuDistributedNodeBundle-mesh hb-a) "sess-evac-one" td epoch: 1)
              (distributed-handoff-mesh-register-owned!
                (EmmuDistributedNodeBundle-mesh hb-a) "sess-evac-two" td epoch: 1)
              (let-values (((dst dbody)
                            (%tcp-req port-a "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                              (tl-to-json (hash ("tenant_domain" td))))))
                (check dst => 200)
                (let ((dj (tl-parse-json dbody)))
                  (set! ticket-seal (or (hash-get dj "ticket_seal_sha256") ""))
                  (check (= (string-length ticket-seal) 64) => #t)))

              ;; 2. Live multi-session batch evacuation over real TCP:
              ;;    skips draining Node-A & circuit-OPEN Node-D, distributes 2 sessions across Node-B & Node-C,
              ;;    and executes real 2PC quorum failover over loopback TCP for each session!
              (let-values (((est ebody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/evacuate-batch"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("batch_id" "batch-live-tcp")
                                      ("session_ids" (list "sess-evac-one" "sess-evac-two"))
                                      ("max_sessions_per_peer" 2)
                                      ("source_draining" #t)
                                      ("execute_live" #t)
                                      ("quorum_term" 1)
                                      ("source"
                                       (hash ("node_id" "emmu-rec-alpha")
                                             ("host" "127.0.0.1")
                                             ("port" port-a)
                                             ("ticket_digest_hex" ticket-seal)))
                                      ("peers"
                                       (list
                                         (hash ("node_id" "emmu-rec-alpha") ("host" "127.0.0.1") ("port" port-a) ("draining" #t))
                                         (hash ("node_id" "emmu-rec-beta")  ("host" "127.0.0.1") ("port" port-b) ("draining" #f) ("healthy" #t))
                                         (hash ("node_id" "emmu-rec-gamma") ("host" "127.0.0.1") ("port" port-c) ("draining" #f) ("healthy" #t))
                                         (hash ("node_id" "emmu-rec-open")  ("host" "127.0.0.1") ("port" 1)      ("circuit_open" #t)))))))))
                (check est => 200)
                (let ((ej (tl-parse-json ebody)))
                  (check (hash-get ej "ok") => #t)
                  (check (hash-get ej "evac_status") => "planned")
                  (check (hash-get ej "assigned_count") => 2)
                  (check (hash-get ej "deferred_count") => 0)
                  (check (hash-get ej "healthy_peers") => 2)
                  (check (hash-get ej "draining_peers") => 1)
                  (check (hash-get ej "open_circuit_peers") => 1)
                  (check (hash-get ej "live_executed") => #t)
                  (let ((receipts (hash-get ej "live_receipts")))
                    (check (length receipts) => 2)
                    (for-each
                      (lambda (r)
                        (check (hash-get r "http_status") => 200)
                        (check (hash-get r "live_ok") => #t)
                        (check (hash-get r "tx_phase") => "committed"))
                      receipts))))

              ;; 3. Partial capacity conservation & fail-closed red-team checks over TCP
              (let-values (((pst pbody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/evacuate-batch"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("batch_id" "batch-partial")
                                      ("session_ids" (list "s1" "s2" "s3" "s4" "s5"))
                                      ("max_sessions_per_peer" 2)
                                      ("peers"
                                       (list
                                         (hash ("node_id" "emmu-rec-beta")  ("healthy" #t))
                                         (hash ("node_id" "emmu-rec-gamma") ("healthy" #t)))))))))
                (check pst => 200)
                (let ((pj (tl-parse-json pbody)))
                  (check (hash-get pj "evac_status") => "partial")
                  (check (hash-get pj "assigned_count") => 4)
                  (check (hash-get pj "deferred_count") => 1)
                  (check (= (+ (hash-get pj "assigned_count") (hash-get pj "deferred_count")) 5) => #t)))

              ;; Zero healthy peers -> 503 fail-closed, all 3 deferred (zero drop)
              (let-values (((ust ubody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/evacuate-batch"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("batch_id" "batch-no-healthy")
                                      ("session_ids" (list "d1" "d2" "d3"))
                                      ("max_sessions_per_peer" 4)
                                      ("peers"
                                       (list
                                         (hash ("node_id" "emmu-rec-alpha") ("draining" #t))
                                         (hash ("node_id" "emmu-rec-open")  ("circuit_open" #t)))))))))
                (check ust => 503)
                (let ((uj (tl-parse-json ubody)))
                  (check (hash-get uj "evac_status") => "deferred-none")
                  (check (hash-get uj "deferred_count") => 3)))

              ;; Zero tenant -> 403 forbidden
              (let-values (((fst _fbody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/evacuate-batch"
                              (tl-to-json
                                (hash ("tenant_domain" 0)
                                      ("session_ids" (list "z1"))
                                      ("peers" (list (hash ("node_id" "emmu-rec-beta") ("healthy" #t)))))))))
                (check fst => 403))

              ;; 4. Post-Partition Split-Brain Reconciliation over real TCP
              ;; (a) Higher term dominates
              (let-values (((rst rbody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/split-brain"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("session_id" "sess-sb-term")
                                      ("claim_a" (hash ("node_id" "emmu-rec-beta")  ("quorum_term" 5) ("fencing_epoch" 2) ("tx_phase" "committed") ("digest_hex" "aaaa")))
                                      ("claim_b" (hash ("node_id" "emmu-rec-alpha") ("quorum_term" 3) ("fencing_epoch" 9) ("tx_phase" "committed") ("digest_hex" "bbbb"))))))))
                (check rst => 200)
                (let ((rj (tl-parse-json rbody)))
                  (check (hash-get rj "outcome") => "select-a")
                  (check (hash-get rj "winner_node_id") => "emmu-rec-beta")
                  (check (hash-get rj "winner_term") => 5)))

              ;; (b) Equal term, higher epoch dominates
              (let-values (((rst rbody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/split-brain"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("session_id" "sess-sb-epoch")
                                      ("claim_a" (hash ("node_id" "emmu-rec-alpha") ("quorum_term" 4) ("fencing_epoch" 2) ("tx_phase" "committed") ("digest_hex" "aaaa")))
                                      ("claim_b" (hash ("node_id" "emmu-rec-gamma") ("quorum_term" 4) ("fencing_epoch" 7) ("tx_phase" "committed") ("digest_hex" "bbbb"))))))))
                (check rst => 200)
                (let ((rj (tl-parse-json rbody)))
                  (check (hash-get rj "outcome") => "select-b")
                  (check (hash-get rj "winner_node_id") => "emmu-rec-gamma")
                  (check (hash-get rj "winner_epoch") => 7)))

              ;; (c) Identical (term, epoch, committed, digest) converges cleanly (200)
              (let-values (((rst rbody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/split-brain"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("session_id" "sess-sb-conv")
                                      ("claim_a" (hash ("node_id" "emmu-rec-beta")  ("quorum_term" 4) ("fencing_epoch" 7) ("tx_phase" "committed") ("digest_hex" "same-digest")))
                                      ("claim_b" (hash ("node_id" "emmu-rec-gamma") ("quorum_term" 4) ("fencing_epoch" 7) ("tx_phase" "committed") ("digest_hex" "same-digest"))))))))
                (check rst => 200)
                (check (hash-get (tl-parse-json rbody) "outcome") => "converged"))

              ;; (d) Red-Team Dual-Commit Conflicting Digests at SAME (term, epoch) -> 409 QUARANTINE!
              (let-values (((qst qbody)
                            (%tcp-req port-b "POST" "/v1/protocols/reconcile/split-brain"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("session_id" "sess-sb-quarantine")
                                      ("claim_a" (hash ("node_id" "emmu-rec-beta")  ("quorum_term" 4) ("fencing_epoch" 7) ("tx_phase" "committed") ("digest_hex" "digest-left")))
                                      ("claim_b" (hash ("node_id" "emmu-rec-gamma") ("quorum_term" 4) ("fencing_epoch" 7) ("tx_phase" "committed") ("digest_hex" "digest-right"))))))))
                (check qst => 409)
                (let ((qj (tl-parse-json qbody)))
                  (check (hash-get qj "outcome") => "quarantine")
                  (check (hash-get qj "quarantined") => #t))
                (check (federated-reconciler-session-quarantined? rec-b "sess-sb-quarantine") => #t))

              ;; 5. Live SSE Stream Transparent Re-Attach over real TCP (`strict-sse?: #t`)
              (federated-reconciler-register-stream!
                rec-b "sess-stream-live" td 5 2
                min-retained-seq: 0
                initial-chunks: (list "tok-one" "tok-two" "tok-three" "tok-four" "tok-five"))
              (let* ((good-seal (federated-reconciler-compute-reattach-seal
                                  td "sess-stream-live" "emmu-rec-beta" 5 2 2))
                     (bad-seal  (%flip-hex-char good-seal)))
                (check (= (string-length good-seal) 64) => #t)

                ;; (a) 1-bit tampered FIPS 180-4 SHA-256 resume seal -> 422
                (let-values (((bst bbody)
                              (%tcp-req port-b "POST" "/v1/protocols/reconcile/stream-reattach"
                                (tl-to-json
                                  (hash ("tenant_domain" td)
                                        ("session_id" "sess-stream-live")
                                        ("token_term" 5)
                                        ("token_epoch" 2)
                                        ("client_last_acked_seq" 2)
                                        ("reattach_seal_hex" bad-seal)
                                        ("stream" #t))))))
                  (check bst => 422)
                  (check (hash-get (tl-parse-json bbody) "reattach_status") => "bad-seal"))

                ;; (b) Tenant mismatch -> 403
                (let* ((other-seal (federated-reconciler-compute-reattach-seal
                                     9999 "sess-stream-live" "emmu-rec-beta" 5 2 2)))
                  (let-values (((mst _mbody)
                                (%tcp-req port-b "POST" "/v1/protocols/reconcile/stream-reattach"
                                  (tl-to-json
                                    (hash ("tenant_domain" 9999)
                                          ("session_id" "sess-stream-live")
                                          ("token_term" 5)
                                          ("token_epoch" 2)
                                          ("client_last_acked_seq" 2)
                                          ("reattach_seal_hex" other-seal))))))
                    (check mst => 403)))

                ;; (c) Stale term -> 409 stale-fence
                (let* ((stale-seal (federated-reconciler-compute-reattach-seal
                                     td "sess-stream-live" "emmu-rec-beta" 4 2 2)))
                  (let-values (((sst sbody)
                                (%tcp-req port-b "POST" "/v1/protocols/reconcile/stream-reattach"
                                  (tl-to-json
                                    (hash ("tenant_domain" td)
                                          ("session_id" "sess-stream-live")
                                          ("token_term" 4)
                                          ("token_epoch" 2)
                                          ("client_last_acked_seq" 2)
                                          ("reattach_seal_hex" stale-seal))))))
                    (check sst => 409)
                    (check (hash-get (tl-parse-json sbody) "reattach_status") => "stale-fence")))

                ;; (d) Future sequence beyond server head -> 409 seq-conflict
                (let* ((fut-seal (federated-reconciler-compute-reattach-seal
                                   td "sess-stream-live" "emmu-rec-beta" 5 2 99)))
                  (let-values (((cst cbody)
                                (%tcp-req port-b "POST" "/v1/protocols/reconcile/stream-reattach"
                                  (tl-to-json
                                    (hash ("tenant_domain" td)
                                          ("session_id" "sess-stream-live")
                                          ("token_term" 5)
                                          ("token_epoch" 2)
                                          ("client_last_acked_seq" 99)
                                          ("reattach_seal_hex" fut-seal))))))
                    (check cst => 409)
                    (check (hash-get (tl-parse-json cbody) "reattach_status") => "seq-conflict")))

                ;; (e) Valid live SSE stream re-attach (`stream: #t`) over real TCP:
                ;;     zero duplicates (no tok-one/tok-two), zero drops (exact tok-three..five + [DONE])!
                (let-values (((okst sse-body)
                              (%tcp-req port-b "POST" "/v1/protocols/reconcile/stream-reattach"
                                (tl-to-json
                                  (hash ("tenant_domain" td)
                                        ("session_id" "sess-stream-live")
                                        ("token_term" 5)
                                        ("token_epoch" 2)
                                        ("client_last_acked_seq" 2)
                                        ("reattach_seal_hex" good-seal)
                                        ("stream" #t))))))
                  (check okst => 200)
                  (check (%str-contains? sse-body "event: reattach") => #t)
                  (check (%str-contains? sse-body "\"next_chunk_seq\":3") => #t)
                  (check (%str-contains? sse-body "\"replay_count\":3") => #t)
                  (check (%str-contains? sse-body "tok-three") => #t)
                  (check (%str-contains? sse-body "tok-four") => #t)
                  (check (%str-contains? sse-body "tok-five") => #t)
                  (check (%str-contains? sse-body "tok-one") => #f)
                  (check (%str-contains? sse-body "tok-two") => #f)
                  (check (%str-contains? sse-body "data: [DONE]") => #t)))

              ;; (f) Quarantined session blocks re-attach with 409 quarantined!
              (federated-reconciler-register-stream!
                rec-b "sess-sb-quarantine" td 4 7
                min-retained-seq: 0
                initial-chunks: (list "q-tok-1"))
              (let ((q-seal (federated-reconciler-compute-reattach-seal
                              td "sess-sb-quarantine" "emmu-rec-beta" 4 7 0)))
                (let-values (((qrst qrbody)
                              (%tcp-req port-b "POST" "/v1/protocols/reconcile/stream-reattach"
                                (tl-to-json
                                  (hash ("tenant_domain" td)
                                        ("session_id" "sess-sb-quarantine")
                                        ("token_term" 4)
                                        ("token_epoch" 7)
                                        ("client_last_acked_seq" 0)
                                        ("reattach_seal_hex" q-seal))))))
                  (check qrst => 409)
                  (check (hash-get (tl-parse-json qrbody) "reattach_status") => "quarantined")))

              ;; 6. Telemetry + Tamper-Evident SHA-256 Audit Chain verification
              (let-values (((tst tbody) (%tcp-req port-b "GET" "/v1/protocols/reconcile/telemetry" "")))
                (check tst => 200)
                (let ((tj (tl-parse-json tbody)))
                  (check (hash-get tj "capabilities_mask") => 31)
                  (check (hash-get tj "protocol_id") => "kontinuum-emmu-federated-reconciler-v1")
                  (check (>= (hash-get tj "evac_planned_total") 1) => #t)
                  (check (>= (hash-get tj "reconcile_quarantined_total") 1) => #t)
                  (check (>= (hash-get tj "reattach_granted_total") 1) => #t)))
              (let ((ver (verify-emmu-audit-chain (EmmuDistributedNodeBundle-audit-ctrl hb-b))))
                (check (cdr (assq 'valid? ver)) => #t)
                (check (cdr (assq 'http-status ver)) => 200))))
          (begin
            (when lst-a (stop-unified-serving-http-listener! lst-a))
            (when lst-b (stop-unified-serving-http-listener! lst-b))
            (when lst-c (stop-unified-serving-http-listener! lst-c))
            (release-emmu-federated-reconciler-node-bundle! bnd-a)
            (release-emmu-federated-reconciler-node-bundle! bnd-b)
            (release-emmu-federated-reconciler-node-bundle! bnd-c)))))

    (test-case "8-Thread Actor-Fanout Concurrent Reconciliation & Stream Re-Attach Stress (200 ops)"
      (let* ((rec (make-federated-quorum-reconciler "fanout-reconciler-node"))
             (td  8192))
        (federated-reconciler-register-stream!
          rec "fanout-stream" td 10 4
          min-retained-seq: 0
          initial-chunks: (list "c1" "c2" "c3" "c4"))
        (let* ((seal (federated-reconciler-compute-reattach-seal
                       td "fanout-stream" "fanout-reconciler-node" 10 4 1))
               (threads
                (let loop ((t 0) (acc '()))
                  (if (= t 8)
                    acc
                    (loop (+ t 1)
                          (cons
                            (spawn
                              (lambda ()
                                (let lp ((i 0) (ok 0))
                                  (if (= i 25)
                                    ok
                                    (let-values (((ok1 _c1 _s1 _a1 _d1 _p1)
                                                  (federated-reconciler-plan-evacuation!
                                                    rec (string-append "b-" (number->string t) "-" (number->string i))
                                                    td (list "s1" "s2" "s3") (list "p1" "p2")
                                                    max-sessions-per-peer: 4))
                                                 ((ok2 _c2 _o2 _w2 _wt2 _we2)
                                                  (federated-reconciler-reconcile-split-brain!
                                                    rec (string-append "r-" (number->string t) "-" (number->string i))
                                                    td "p1" 5 2 'committed "d1" "p2" 3 1 'committed "d2"))
                                                 ((ok3 _c3 _rs3 nxt3 rep3 _ch3)
                                                  (federated-reconciler-validate-stream-reattach!
                                                    rec "fanout-stream" td 10 4 1 seal)))
                                      (lp (+ i 1)
                                          (if (and ok1 ok2 ok3 (= nxt3 2) (= rep3 3))
                                            (+ ok 1)
                                            ok)))))))
                            acc))))))
          (let ((total-ok (apply + (map thread-join! threads))))
            (check total-ok => 200)))))))

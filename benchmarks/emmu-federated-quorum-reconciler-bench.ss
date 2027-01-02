;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0145:
;;;   EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
;;;   Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach
;;;   (`Runtime.emmu +federated-quorum-reconciler`).

(import :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(def (%mk-bench-listener bundle)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-fqr-bench" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-fqr-bench" "src-model" "dst-model" cbank coord tbl)))
        (let* ((disp (make-emmu-federated-reconciler-node-dispatcher bundle))
               (gw   (new-unified-serving-gateway
                       (new-async-microkernel-wave-table env)
                       emmu-dispatcher: disp)))
          (start-unified-serving-http-listener! gw port: 0))))))

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

(def (%fmt2 x)
  (let* ((scaled (inexact->exact (round (* x 100.0))))
         (whole (quotient scaled 100))
         (frac  (abs (remainder scaled 100))))
    (string-append (number->string whole) "."
                   (if (< frac 10) "0" "")
                   (number->string frac))))

(def (%tcp-req port method path body)
  (let* ((res (router-backend-http-request
                `((host . "127.0.0.1") (port . ,port))
                method path body ""))
         (status (if (and (pair? res) (assoc 'status res)) (cdr (assoc 'status res)) 0))
         (rbody  (if (and (pair? res) (assoc 'body res)) (cdr (assoc 'body res)) "")))
    (values status rbody)))

(def (main)
  (displayln "=== ADR-0145 Apple Silicon M2 Pro Federated Quorum Reconciler Benchmark ===")
  (let ((caps (federated-quorum-reconciler-caps))
        (n-iters 2000))
    ;; [0] Plane-1 C11 FIPS 180-4 SHA-256 Re-Attach Seal + Constant-Time Verify
    (let* ((t0 (%now-us))
           (verified
            (let lp ((i 0) (acc 0))
              (if (= i n-iters)
                acc
                (let* ((seal (federated-reconciler-compute-reattach-seal
                               4096 "bench-stream" "bench-node-b" 5 2 i))
                       (ok?  (federated-reconciler-verify-reattach-seal
                               4096 "bench-stream" "bench-node-b" 5 2 i seal)))
                  (lp (+ i 1) (if ok? (+ acc 1) acc))))))
           (dt-us (max 1 (- (%now-us) t0))))
      (displayln "[0] Plane-1 C11 FIPS 180-4 SHA-256 Re-Attach Seal+Verify (" n-iters "x): "
                 (%fmt2 (/ (* 1.0 dt-us) n-iters)) " us/pair (verified=" verified ", caps=" caps ")"))

    ;; [1] Pure Scheme Batch-Evac + Split-Brain + Stream-Reattach Cycle
    (let* ((t0 (%now-us))
           (admitted
            (let lp ((i 0) (acc 0))
              (if (= i n-iters)
                acc
                (let-values (((p1 _s1 _e1 _a1 _d1 _c1) (federated-reconciler-plan-batch-evac-pure 4096 12 4 2 1 1 8))
                             ((p2 _s2 _o2 _q2 _t2 _ep2) (federated-reconciler-reconcile-split-brain-pure 4096 5 2 2 3 9 2 #f))
                             ((p3 _s3 _r3 _n3 _rc3) (federated-reconciler-validate-stream-reattach-pure 4096 4096 #t #f 5 5 2 2 2 0 7)))
                  (lp (+ i 1) (if (and p1 p2 p3) (+ acc 1) acc))))))
           (dt-us (max 1 (- (%now-us) t0))))
      (displayln "[1] Pure Scheme BatchEvac+SplitBrain+Reattach (" n-iters "x): "
                 (%fmt2 (/ (* 1.0 dt-us) n-iters)) " us/cycle (admitted=" admitted ")"))

    ;; [2] Live 3-Node Isolated Loopback TCP Batch Evacuation + Split-Brain + Live SSE Re-Attach
    (let* ((pid   (number->string (##os-getpid)))
           (dir-a (string-append "/tmp/kont-adr0145-bench-a-" pid))
           (dir-b (string-append "/tmp/kont-adr0145-bench-b-" pid))
           (dir-c (string-append "/tmp/kont-adr0145-bench-c-" pid))
           (bnd-a (make-emmu-federated-reconciler-node-bundle "bench-rec-a" dir-a cluster-size: 3))
           (bnd-b (make-emmu-federated-reconciler-node-bundle "bench-rec-b" dir-b cluster-size: 3))
           (bnd-c (make-emmu-federated-reconciler-node-bundle "bench-rec-c" dir-c cluster-size: 3))
           (lst-a #f) (lst-b #f) (lst-c #f))
      (unwind-protect
        (begin
          (set! lst-a (%mk-bench-listener bnd-a))
          (set! lst-b (%mk-bench-listener bnd-b))
          (set! lst-c (%mk-bench-listener bnd-c))
          (let* ((pa (unified-serving-http-listener-port lst-a))
                 (pb (unified-serving-http-listener-port lst-b))
                 (pc (unified-serving-http-listener-port lst-c))
                 (hb-a (EmmuClusterQuorumNodeBundle-handoff-bundle
                         (EmmuFederatedReconcilerNodeBundle-quorum-bundle bnd-a)))
                 (rec-b (EmmuFederatedReconcilerNodeBundle-reconciler bnd-b))
                 (td 4096)
                 (ticket ""))
            (distributed-handoff-mesh-register-owned!
              (EmmuDistributedNodeBundle-mesh hb-a) "bench-evac-1" td epoch: 1)
            (distributed-handoff-mesh-register-owned!
              (EmmuDistributedNodeBundle-mesh hb-a) "bench-evac-2" td epoch: 1)
            (let-values (((_st dbody)
                          (%tcp-req pa "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                            (tl-to-json (hash ("tenant_domain" td))))))
              (set! ticket (or (hash-get (tl-parse-json dbody) "ticket_seal_sha256") "")))
            (federated-reconciler-register-stream!
              rec-b "bench-sse" td 5 2
              min-retained-seq: 0
              initial-chunks: (list "t1" "t2" "t3" "t4" "t5"))
            (let* ((seal (federated-reconciler-compute-reattach-seal
                           td "bench-sse" "bench-rec-b" 5 2 2))
                   (t0 (%now-us)))
              (let-values (((est ebody)
                            (%tcp-req pb "POST" "/v1/protocols/reconcile/evacuate-batch"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("batch_id" "bench-batch")
                                      ("session_ids" (list "bench-evac-1" "bench-evac-2"))
                                      ("max_sessions_per_peer" 2)
                                      ("execute_live" #t)
                                      ("quorum_term" 1)
                                      ("source"
                                       (hash ("node_id" "bench-rec-a")
                                             ("host" "127.0.0.1")
                                             ("port" pa)
                                             ("ticket_digest_hex" ticket)))
                                      ("peers"
                                       (list
                                         (hash ("node_id" "bench-rec-a") ("host" "127.0.0.1") ("port" pa) ("draining" #t))
                                         (hash ("node_id" "bench-rec-b") ("host" "127.0.0.1") ("port" pb) ("healthy" #t))
                                         (hash ("node_id" "bench-rec-c") ("host" "127.0.0.1") ("port" pc) ("healthy" #t))))))))
                           ((sst sbody)
                            (%tcp-req pb "POST" "/v1/protocols/reconcile/split-brain"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("session_id" "bench-sb")
                                      ("claim_a" (hash ("node_id" "bench-rec-b") ("quorum_term" 5) ("fencing_epoch" 2) ("tx_phase" "committed") ("digest_hex" "aa")))
                                      ("claim_b" (hash ("node_id" "bench-rec-c") ("quorum_term" 3) ("fencing_epoch" 1) ("tx_phase" "committed") ("digest_hex" "bb")))))))
                           ((rst _rbody)
                            (%tcp-req pb "POST" "/v1/protocols/reconcile/stream-reattach"
                              (tl-to-json
                                (hash ("tenant_domain" td)
                                      ("session_id" "bench-sse")
                                      ("token_term" 5)
                                      ("token_epoch" 2)
                                      ("client_last_acked_seq" 2)
                                      ("reattach_seal_hex" seal)
                                      ("stream" #t))))))
                (let ((dt-ms (/ (* 1.0 (max 1 (- (%now-us) t0))) 1000.0))
                      (ej (tl-parse-json ebody))
                      (sj (tl-parse-json sbody)))
                  (displayln "[2] Live 3-Node Loopback TCP BatchEvac(2 sessions)+SplitBrain+SSE ReAttach: "
                             (%fmt2 dt-ms) " ms (evac=" est " assigned=" (hash-get ej "assigned_count")
                             " sb=" sst "/" (hash-get sj "outcome") " sse=" rst ")"))))))
        (begin
          (when lst-a (stop-unified-serving-http-listener! lst-a))
          (when lst-b (stop-unified-serving-http-listener! lst-b))
          (when lst-c (stop-unified-serving-http-listener! lst-c))
          (release-emmu-federated-reconciler-node-bundle! bnd-a)
          (release-emmu-federated-reconciler-node-bundle! bnd-b)
          (release-emmu-federated-reconciler-node-bundle! bnd-c)))))
  (displayln "BENCH_ADR0145_FEDERATED_QUORUM_RECONCILER_OK"))

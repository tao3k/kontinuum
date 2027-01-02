;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Dual-Node Loopback TCP Failover, Anti-Split-Brain Epoch Fencing,
;;; 4-Level POO json-proto Inheritance, Red-Team Tamper/Replay/Loop 508,
;;; Cluster Router Wire Interop & 8-Thread Actor-Fanout Concurrency Suite
;;; for ADR-0141 (`Runtime.emmu +distributed-handoff-mesh`).

(import :std/test
        (only-in :clan/poo/object .ref)
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-codec
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export emmu-distributed-handoff-mesh-test)

(def (%mk-isolated-node-listener bundle)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-dhm" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-dhm" "src-model" "dst-model" cbank coord tbl)))
        (let* ((disp (make-emmu-distributed-node-dispatcher bundle))
               (gw   (new-unified-serving-gateway
                       (new-async-microkernel-wave-table env)
                       emmu-dispatcher: disp)))
          (start-unified-serving-http-listener! gw port: 0))))))

(def (%tcp-req port method path (body ""))
  (let* ((resp (router-backend-http-request
                 `((host . "127.0.0.1") (port . ,port))
                 method path body ""))
         (ok?  (and (pair? resp) (cdr (assq 'ok resp))))
         (st   (if (pair? resp) (cdr (assq 'status resp)) 0))
         (bdy  (if (pair? resp) (cdr (assq 'body resp)) "")))
    (if ok? (values st bdy) (values 0 ""))))

(def (%flip-first-hex-char s)
  (let ((c (string-ref s 0)))
    (string-append (if (char=? c #\0) "1" "0")
                   (substring s 1 (string-length s)))))

(def emmu-distributed-handoff-mesh-test
  (test-suite "ADR-0141 EMMU Distributed json-proto Multi-Node Handoff Mesh & Dual-Node TCP Failover"

    (test-case "4-level POO inheritance in KontinuumHandoffMeshProfile and Plane-1 C11 cap mask"
      (check (distributed-handoff-mesh-caps) => 31)
      (check (emmu-has-distributed-handoff-mesh?) => #t)
      (check (.ref KontinuumHandoffMeshProfile. 'protocol-id) => "kontinuum-emmu-handoff-mesh-v1")
      (check (.ref KontinuumHandoffMeshProfile. 'extends) => "kontinuum-emmu-silicon-control-v1")
      (check (.ref KontinuumHandoffMeshProfile. 'sse-streaming) => #t)
      (check (.ref KontinuumHandoffMeshProfile. 'cross-model-spectral-bridge) => #t)
      (check (.ref KontinuumHandoffMeshProfile. 'cache-affinity-routing) => #t)
      (check (.ref KontinuumHandoffMeshProfile. 'backpressure-status) => 429)
      (let ((reg (make-protocol-registry)))
        (check (>= (length (protocol-registry-ids reg)) 7) => #t)
        (check (not (not (protocol-registry-get reg "kontinuum-emmu-handoff-mesh-v1"))) => #t)))

    (test-case "Live Dual-Node Loopback TCP Failover: Node-A drain -> select-peer -> SHA-256 export -> Node-B fenced accept + red-team tamper/replay/loop"
      (let* ((pid   (number->string (##os-getpid)))
             (dir-a (string-append "/tmp/kont-adr0141-node-a-" pid))
             (dir-b (string-append "/tmp/kont-adr0141-node-b-" pid))
             (bnd-a (make-emmu-distributed-handoff-node-bundle "emmu-node-alpha" dir-a max-sessions: 4 max-handoff-hops: 4))
             (bnd-b (make-emmu-distributed-handoff-node-bundle "emmu-node-beta"  dir-b max-sessions: 4 max-handoff-hops: 4))
             (lst-a #f)
             (lst-b #f))
        (unwind-protect
          (begin
            (set! lst-a (%mk-isolated-node-listener bnd-a))
            (set! lst-b (%mk-isolated-node-listener bnd-b))
            (let ((port-a (unified-serving-http-listener-port lst-a))
                  (port-b (unified-serving-http-listener-port lst-b))
                  (sid    "sess-dual-failover-alpha")
                  (td     1001))
              (check (and (> port-a 0) (> port-b 0) (not (= port-a port-b))) => #t)

              ;; 1. Unified json-proto discovery on both live nodes reports 7+ profiles incl. handoff mesh
              (let-values (((st body) (%tcp-req port-a "GET" "/v1/protocols")))
                (check st => 200)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "ok") => #t)
                  (check (>= (hash-get j "count") 7) => #t)
                  (check (hash-get j "node_id") => "emmu-node-alpha")
                  (check (hash-get j "hardware_dhm_caps") => 31)))

              (let-values (((st body) (%tcp-req port-b "GET" "/v1/protocols/kontinuum-emmu-handoff-mesh-v1")))
                (check st => 200)
                (let* ((j (tl-parse-json body))
                       (p (hash-get j "protocol")))
                  (check (hash-get j "ok") => #t)
                  (check (hash-get p "sse-streaming") => #t)
                  (check (hash-get p "backpressure-status") => 429)))

              ;; 2. Register session hot on Node-A (epoch 1) & verify initial cluster affinity split
              (distributed-handoff-mesh-register-owned!
                (EmmuDistributedNodeBundle-mesh bnd-a) sid td epoch: 1 checkpoint-count: 3)
              (distributed-protocol-bridge-register-session!
                (EmmuDistributedNodeBundle-bridge bnd-a) sid td "emmu-runtime-model" checkpoint-epoch: 1)

              (let-values (((st-a b-a) (%tcp-req port-a "POST" "/v1/routing/cache-affinity"
                                         (tl-to-json (hash ("tenant_domain" td) ("session_id" sid)))))
                           ((st-b b-b) (%tcp-req port-b "POST" "/v1/routing/cache-affinity"
                                         (tl-to-json (hash ("tenant_domain" td) ("session_id" sid))))))
                (check st-a => 200)
                (check st-b => 200)
                (let ((ja (tl-parse-json b-a))
                      (jb (tl-parse-json b-b)))
                  (check (hash-get ja "locality") => "hot-emmu-resident")
                  (check (hash-get ja "score_milli") => 1000)
                  (check (hash-get ja "is_sleeping") => #f)
                  (check (hash-get jb "locality") => "cold-miss")
                  (check (hash-get jb "score_milli") => 0)))

              ;; 3. Trigger live graceful drain on Node-A -> returns ADR-0133 72B SHA-256 ticket seal
              (let ((ticket-seal ""))
                (let-values (((st body) (%tcp-req port-a "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                                          (tl-to-json (hash ("tenant_domain" td))))))
                  (check st => 200)
                  (let ((j (tl-parse-json body)))
                    (check (hash-get j "ok") => #t)
                    (set! ticket-seal (or (hash-get j "ticket_seal_sha256") ""))
                    (check (= (string-length ticket-seal) 64) => #t)))

                ;; Node-A affinity immediately flips to is_sleeping=#t, score_milli=0!
                (let-values (((st body) (%tcp-req port-a "POST" "/v1/routing/cache-affinity"
                                          (tl-to-json (hash ("tenant_domain" td) ("session_id" sid))))))
                  (check st => 200)
                  (let ((j (tl-parse-json body)))
                    (check (hash-get j "is_sleeping") => #t)
                    (check (hash-get j "score_milli") => 0)
                    (check (hash-get j "action") => "route-other-draining")))

                ;; 4. Deterministic failover peer selection excludes draining Node-A & quota-saturated Node-C
                (let-values (((st body) (%tcp-req port-a "POST" "/v1/protocols/handoff/select-peer"
                                          (tl-to-json
                                            (hash ("tenant_domain" td)
                                                  ("source_node_id" "emmu-node-alpha")
                                                  ("candidates"
                                                   (list (hash ("node_id" "emmu-node-alpha") ("ready" #t) ("draining" #t) ("quota_ok" #t) ("headroom_milli" 950) ("load_milli" 100))
                                                         (hash ("node_id" "emmu-node-gamma") ("ready" #t) ("draining" #f) ("quota_ok" #f) ("headroom_milli" 990) ("load_milli" 50))
                                                         (hash ("node_id" "emmu-node-beta")  ("ready" #t) ("draining" #f) ("quota_ok" #t) ("headroom_milli" 900) ("load_milli" 200)))))))))
                  (check st => 200)
                  (let* ((j   (tl-parse-json body))
                         (sel (hash-get j "selected_peer")))
                    (check (hash-get j "ok") => #t)
                    (check (hash-get j "eligible_count") => 1)
                    (check (hash-get sel "node_id") => "emmu-node-beta")
                    (check (hash-get sel "score_milli") => 870)))

                ;; 5. Export sealed FIPS 180-4 SHA-256 handoff envelope from DRAINING Node-A (anti-deadlock 200!)
                (let ((env #f))
                  (let-values (((st body) (%tcp-req port-a "POST" "/v1/protocols/handoff/export"
                                            (tl-to-json
                                              (hash ("tenant_domain" td)
                                                    ("session_id" sid)
                                                    ("target_node_id" "emmu-node-beta")
                                                    ("ticket_digest_hex" ticket-seal))))))
                    (check st => 200)
                    (let ((j (tl-parse-json body)))
                      (check (hash-get j "ok") => #t)
                      (check (hash-get j "phase") => "exported")
                      (set! env (hash-get j "envelope"))
                      (check (hash-get env "source_epoch") => 1)
                      (check (hash-get env "target_epoch") => 2)
                      (check (hash-get env "hop_count") => 1)
                      (check (hash-get env "exported_while_draining") => #t)
                      (check (= (string-length (hash-get env "envelope_seal_hex")) 64) => #t)))

                  ;; 6. Red-Team attacks against LIVE Node-B TCP port:
                  ;; 6a. 1-bit flipped envelope_seal_hex -> 422 (zero mutation!)
                  (let ((bad-env (hash-copy env)))
                    (hash-put! bad-env "envelope_seal_hex" (%flip-first-hex-char (hash-get env "envelope_seal_hex")))
                    (let-values (((st body) (%tcp-req port-b "POST" "/v1/protocols/handoff/accept"
                                              (tl-to-json (hash ("tenant_domain" td) ("envelope" bad-env))))))
                      (check st => 422)
                      (let ((j (tl-parse-json body)))
                        (check (hash-get j "reason") => "envelope-seal-tampered")
                        (check (hash-get j "ownership_transferred") => #f))))

                  ;; 6b. Zero tenant_domain -> 403 (F12 u32 seal)
                  (let-values (((st _b) (%tcp-req port-b "POST" "/v1/protocols/handoff/accept"
                                          (tl-to-json (hash ("tenant_domain" 0) ("envelope" env))))))
                    (check st => 403))

                  ;; 6c. Self-handoff (source == target == emmu-node-beta) -> 400
                  (let ((self-env (hash-copy env)))
                    (hash-put! self-env "source_node_id" "emmu-node-beta")
                    (let-values (((st _b) (%tcp-req port-b "POST" "/v1/protocols/handoff/accept"
                                            (tl-to-json (hash ("tenant_domain" td) ("envelope" self-env))))))
                      (check st => 400)))

                  ;; 6d. Hop-loop attack (hop_count = 9 > max_handoff_hops = 4) -> 508 Loop Detected!
                  (let ((loop-env (hash-copy env)))
                    (hash-put! loop-env "hop_count" 9)
                    (let-values (((st body) (%tcp-req port-b "POST" "/v1/protocols/handoff/accept"
                                              (tl-to-json (hash ("tenant_domain" td) ("envelope" loop-env))))))
                      (check st => 508)
                      (check (hash-get (tl-parse-json body) "reason") => "hop-loop-detected")))

                  ;; 7. Genuine sealed envelope accepted by Node-B -> 200, epoch 2 acquired!
                  (let-values (((st body) (%tcp-req port-b "POST" "/v1/protocols/handoff/accept"
                                            (tl-to-json (hash ("tenant_domain" td) ("envelope" env))))))
                    (check st => 200)
                    (let ((j (tl-parse-json body)))
                      (check (hash-get j "ok") => #t)
                      (check (hash-get j "phase") => "accepted")
                      (check (hash-get j "new_local_epoch") => 2)
                      (check (hash-get j "ownership_transferred") => #t)))

                  ;; 8. Anti-split-brain replay attack: re-sending exact epoch-2 envelope -> 409!
                  (let-values (((st body) (%tcp-req port-b "POST" "/v1/protocols/handoff/accept"
                                            (tl-to-json (hash ("tenant_domain" td) ("envelope" env))))))
                    (check st => 409)
                    (let ((j (tl-parse-json body)))
                      (check (hash-get j "reason") => "stale-epoch")
                      (check (hash-get j "ownership_transferred") => #f)))

                  ;; 9. Post-failover live affinity flip: Node-B is now HOT (1000), Node-A stays sleeping (0)!
                  (let-values (((st-a b-a) (%tcp-req port-a "POST" "/v1/routing/cache-affinity"
                                             (tl-to-json (hash ("tenant_domain" td) ("session_id" sid)))))
                               ((st-b b-b) (%tcp-req port-b "POST" "/v1/routing/cache-affinity"
                                             (tl-to-json (hash ("tenant_domain" td) ("session_id" sid))))))
                    (check st-a => 200)
                    (check st-b => 200)
                    (let ((ja (tl-parse-json b-a))
                          (jb (tl-parse-json b-b)))
                      (check (hash-get ja "is_sleeping") => #t)
                      (check (hash-get ja "score_milli") => 0)
                      (check (hash-get jb "is_sleeping") => #f)
                      (check (hash-get jb "locality") => "hot-emmu-resident")
                      ;; 1000 hot residency - 100 * 1 active admitted session on Node-B = 900!
                      (check (hash-get jb "score_milli") => 900)))

                  ;; 10. Both nodes pass tamper-evident FIPS 180-4 SHA-256 audit verification & telemetry!
                  (let-values (((sa ba) (%tcp-req port-a "GET" "/v1/emmu/audit/verify"))
                               ((sb bb) (%tcp-req port-b "GET" "/v1/emmu/audit/verify"))
                               ((ta tba) (%tcp-req port-a "GET" "/v1/protocols/handoff/telemetry"))
                               ((tb tbb) (%tcp-req port-b "GET" "/v1/protocols/handoff/telemetry")))
                    (check sa => 200)
                    (check sb => 200)
                    (check ta => 200)
                    (check tb => 200)
                    (check (hash-get (tl-parse-json ba) "valid") => #t)
                    (check (hash-get (tl-parse-json bb) "valid") => #t)
                    (check (hash-get (tl-parse-json tba) "exports_total") => 1)
                    (check (hash-get (tl-parse-json tbb) "accepts_total") => 1)
                    (check (>= (hash-get (tl-parse-json tbb) "tamper_rejects_total") 1) => #t)
                    (check (>= (hash-get (tl-parse-json tbb) "loop_rejects_total") 1) => #t))))))
          (begin
            (when lst-a (stop-unified-serving-http-listener! lst-a))
            (when lst-b (stop-unified-serving-http-listener! lst-b))
            (release-emmu-distributed-handoff-node-bundle! bnd-a)
            (release-emmu-distributed-handoff-node-bundle! bnd-b)))))

    (test-case "8-thread Actor-Fanout concurrent export, fenced accept, replay fence & peer selection"
      (let* ((mesh-a (make-distributed-handoff-mesh "fanout-node-a" max-handoff-hops: 4))
             (mesh-b (make-distributed-handoff-mesh "fanout-node-b" max-handoff-hops: 4))
             (threads
               (let lp ((i 0) (acc '()))
                 (if (= i 8)
                   (reverse acc)
                   (let ((tid (+ i 1)))
                     (lp (+ i 1)
                         (cons
                           (spawn
                             (lambda ()
                               (let ((sid (string-append "fanout-sess-" (number->string tid)))
                                     (td  (+ 2000 tid)))
                                 (distributed-handoff-mesh-register-owned! mesh-a sid td epoch: 1)
                                 (let-values (((eok? est _er env)
                                               (distributed-handoff-mesh-export! mesh-a sid td "fanout-node-b")))
                                   (unless (and eok? (= est 200))
                                     (error "fanout export failed"))
                                   (let-values (((aok? ast _ar nep)
                                                 (distributed-handoff-mesh-accept!
                                                   mesh-b sid td "fanout-node-a"
                                                   (DistributedHandoffEnvelope-source-epoch env)
                                                   (DistributedHandoffEnvelope-target-epoch env)
                                                   (DistributedHandoffEnvelope-hop-count env)
                                                   (DistributedHandoffEnvelope-checkpoint-count env)
                                                   (DistributedHandoffEnvelope-ticket-digest-hex env)
                                                   (DistributedHandoffEnvelope-envelope-seal-hex env))))
                                     (unless (and aok? (= ast 200) (= nep 2))
                                       (error "fanout accept failed"))
                                     ;; Replay MUST be fenced with 409
                                     (let-values (((rok? rst rrsn _rep)
                                                   (distributed-handoff-mesh-accept!
                                                     mesh-b sid td "fanout-node-a"
                                                     (DistributedHandoffEnvelope-source-epoch env)
                                                     (DistributedHandoffEnvelope-target-epoch env)
                                                     (DistributedHandoffEnvelope-hop-count env)
                                                     (DistributedHandoffEnvelope-checkpoint-count env)
                                                     (DistributedHandoffEnvelope-ticket-digest-hex env)
                                                     (DistributedHandoffEnvelope-envelope-seal-hex env))))
                                       (unless (and (not rok?) (= rst 409) (eq? rrsn 'stale-epoch))
                                         (error "fanout replay fence failed"))))))))
                           acc)))))))
        (for-each thread-join! threads)
        (let ((ta (distributed-handoff-mesh-telemetry mesh-a))
              (tb (distributed-handoff-mesh-telemetry mesh-b)))
          (check (cdr (assq 'exports-total ta)) => 8)
          (check (cdr (assq 'owned-sessions ta)) => 0)
          (check (cdr (assq 'accepts-total tb)) => 8)
          (check (cdr (assq 'owned-sessions tb)) => 8)
          (check (cdr (assq 'fenced-rejects-total tb)) => 8))))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gate-2 Live Loopback TCP/HTTP1.1 + Unified Distributed json-proto Protocol
;;; Discovery (3-Level & 4-Level POO Inheritance) + K8s GIE EPP / Cluster Router
;;; Interop (`cluster-router-policy.ss`) + Zero Cross-Tenant Residency Leakage +
;;; Graceful Drain Failover (`is_sleeping=true` / `503`) + Anti-Deadlock Drain
;;; Handoff & SHA-256 Audit Verification + 8-Thread Actor-Fanout Concurrency Test
;;; for ADR-0139 (`Runtime.emmu +distributed-protocol`).

(import :std/test
        (only-in :clan/poo/object .ref)
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-codec
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export emmu-distributed-protocol-bridge-test)

(def (%str-find hay needle (start 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (= nn 0)
        start
        (let lp ((i start))
          (cond
           ((> (+ i nn) hn) #f)
           ((string=? (substring hay i (+ i nn)) needle) i)
           (else (lp (+ i 1))))))))

(def (%read-port-all-str p)
  (let ((buf (make-u8vector 4096 0)))
    (let lp ((chunks '()))
      (let ((k (read-subu8vector buf 0 4096 p)))
        (if (or (not (integer? k)) (<= k 0))
            (bytes->string (apply u8vector-append (reverse chunks)))
            (lp (cons (subu8vector buf 0 k) chunks)))))))

(def (%parse-status stline)
  (let ((sp1 (%str-find stline " " 0)))
    (if (not sp1)
        0
        (let* ((s (+ sp1 1))
               (sp2 (or (%str-find stline " " s) (string-length stline))))
          (or (string->number (substring stline s sp2)) 0)))))

(def (%tcp-roundtrip port method target (body ""))
  (let* ((bbytes (string->bytes body))
         (req (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Connection: close\r\n"
                "Content-Type: application/json\r\n"
                "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n\r\n"
                body))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (unwind-protect
      (begin
        (write-subu8vector (string->bytes req) 0 (u8vector-length (string->bytes req)) p)
        (force-output p)
        (let* ((raw (%read-port-all-str p))
               (sep (%str-find raw "\r\n\r\n" 0))
               (hdr (if sep (substring raw 0 sep) raw))
               (bdy (if sep (substring raw (+ sep 4) (string-length raw)) ""))
               (eol (or (%str-find hdr "\r\n" 0) (string-length hdr)))
               (st  (%parse-status (substring hdr 0 eol))))
          (values st bdy)))
      (with-catch (lambda (_) #f) (lambda () (close-port p))))))

(def (%mk-live-listener)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-dpb" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-dpb" "src-model" "dst-model" cbank coord tbl)))
        (let ((gw (new-unified-serving-gateway (new-async-microkernel-wave-table env))))
          (start-unified-serving-http-listener! gw port: 0))))))

(def emmu-distributed-protocol-bridge-test
  (test-suite "ADR-0139 EMMU Unified Distributed json-proto Protocol Bridge & Cluster Affinity"

    (test-case "3-level POO inheritance in KontinuumSiliconControlProfile and Plane-1 C11 cap mask"
      (check (distributed-protocol-bridge-caps) => 31)
      (check (emmu-has-distributed-protocol-bridge?) => #t)
      (check (.ref KontinuumSiliconControlProfile. 'protocol-id) => "kontinuum-emmu-silicon-control-v1")
      (check (.ref KontinuumSiliconControlProfile. 'extends) => "kontinuum-emmu-responses-v1")
      (check (.ref KontinuumSiliconControlProfile. 'sse-streaming) => #t)
      (check (.ref KontinuumSiliconControlProfile. 'cross-model-spectral-bridge) => #t)
      (check (.ref KontinuumSiliconControlProfile. 'cache-affinity-routing) => #t)
      (check (.ref KontinuumSiliconControlProfile. 'cache-affinity-header) => "X-Cache-Affinity-Key")
      (check (.ref KontinuumSiliconControlProfile. 'backpressure-status) => 429))

    (test-case "Live TCP unified json-proto discovery, 4-level POO load, affinity probe, EPP interop, drain failover & SHA-256 audit"
      (let* ((dir  (string-append "/tmp/kont-adr0139-live-" (number->string (##os-getpid))))
             (lst  #f))
        (create-directory* dir)
        (reset-emmu-session-telemetry!)
        (reset-emmu-durable-checkpoint-serving! store-dir: dir)
        (acquire-emmu-graceful-drain-serving! dir)
        (reset-emmu-observability-quota-serving! max-sessions: 2)
        (reset-emmu-audit-policy-serving! audit-dir: dir policy-epoch: 1 max-sessions: 2)
        (reset-emmu-distributed-protocol-serving! node-id: "emmu-silicon-node-alpha" max-protocols: 16)
        (unwind-protect
          (begin
            (set! lst (%mk-live-listener))
            (let ((port (unified-serving-http-listener-port lst)))
              ;; 1. GET /v1/protocols returns all 6 built-in profiles incl. kontinuum-emmu-silicon-control-v1
              (let-values (((st body) (%tcp-roundtrip port "GET" "/v1/protocols")))
                (check st => 200)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "ok") => #t)
                  (check (>= (hash-get j "count") 6) => #t)
                  (check (hash-get j "node_id") => "emmu-silicon-node-alpha")
                  (check (hash-get j "hardware_dpb_caps") => 31)))

              ;; 2. GET /v1/protocols/{id} (200 hit & 404 miss)
              (let-values (((st body) (%tcp-roundtrip port "GET" "/v1/protocols/kontinuum-emmu-silicon-control-v1")))
                (check st => 200)
                (let* ((j (tl-parse-json body))
                       (p (hash-get j "protocol")))
                  (check (hash-get j "ok") => #t)
                  (check (hash-get p "sse-streaming") => #t)
                  (check (hash-get p "cross-model-spectral-bridge") => #t)
                  (check (hash-get p "backpressure-status") => 429)))

              (let-values (((st _body) (%tcp-roundtrip port "GET" "/v1/protocols/nonexistent-proto")))
                (check st => 404))

              ;; 3. POST /v1/protocols/load: F12 tenant 403, invalid parent 400, valid 4-level POO extension 200
              (let-values (((st _b) (%tcp-roundtrip port "POST" "/v1/protocols/load"
                                      (tl-to-json (hash ("tenant_domain" 0)
                                                        ("spec" (hash ("protocol-id" "bad"))))))))
                (check st => 403))

              (let-values (((st _b) (%tcp-roundtrip port "POST" "/v1/protocols/load"
                                      (tl-to-json (hash ("tenant_domain" 1001)
                                                        ("spec" (hash ("protocol-id" "cloud-ext")
                                                                      ("extends" "no-such-parent"))))))))
                (check st => 400))

              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/protocols/load"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("spec" (hash ("protocol-id" "cloud-tenant-emmu-v1")
                                                                        ("extends" "kontinuum-emmu-silicon-control-v1")
                                                                        ("vendor" "cloud-partner"))))))))
                (check st => 200)
                (let* ((j (tl-parse-json body))
                       (p (hash-get j "protocol")))
                  (check (hash-get j "ok") => #t)
                  (check (hash-get j "protocol_id") => "cloud-tenant-emmu-v1")
                  (check (hash-get p "sse-streaming") => #t)
                  (check (hash-get p "cross-model-spectral-bridge") => #t)
                  (check (hash-get p "backpressure-status") => 429)
                  (check (> (hash-get j "audit_seq") 0) => #t)))

              ;; 4. POST /v1/protocols/negotiate: register session, fail-closed 422 missing caps, 404 unknown proto
              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("protocol_id" "cloud-tenant-emmu-v1")
                                                          ("operation" "session-register")
                                                          ("required_caps" 31)
                                                          ("session_id" "resp-alpha-one")
                                                          ("model" "familya-moe-active")
                                                          ("prompt_cache_key" "pk-alpha")
                                                          ("checkpoint_epoch" 3))))))
                (check st => 200)
                (let* ((j (tl-parse-json body))
                       (r (hash-get j "result")))
                  (check (hash-get j "verdict") => "admitted")
                  (check (hash-get r "registered") => #t)
                  (check (hash-get r "model_family") => "familya")
                  (check (= (string-length (hash-get r "cluster_fingerprint")) 16) => #t)))

              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("protocol_id" "cloud-tenant-emmu-v1")
                                                          ("operation" "audit-verify")
                                                          ("required_caps" 64))))))
                (check st => 422)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "verdict") => "rejected-caps")
                  (check (hash-get j "missing_caps") => 64)))

              (let-values (((st _b) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate"
                                      (tl-to-json (hash ("tenant_domain" 1001)
                                                        ("protocol_id" "missing-proto")
                                                        ("operation" "audit-verify"))))))
                (check st => 404))

              ;; 5. POST /v1/routing/cache-affinity:
              ;;    5a. Same-model hot hit via real cluster-router-policy.ss HTTP backend client!
              (let* ((backend (router-parse-backend-spec (cons "127.0.0.1" port) 0))
                     (payload (tl-to-json (hash ("tenant_domain" 1001)
                                                ("model" "familya-moe-active")
                                                ("previous_response_id" "resp-alpha-one")
                                                ("prompt_cache_key" "pk-alpha"))))
                     (res     (router-backend-http-request backend "POST" "/v1/routing/cache-affinity" payload #f)))
                (check (router-aref res 'ok #f) => #t)
                (check (router-aref res 'status 0) => 200)
                (let ((j (tl-parse-json (router-aref res 'body ""))))
                  (check (hash-get j "resident") => #t)
                  (check (hash-get j "is_sleeping") => #f)
                  (check (hash-get j "locality") => "hot_emmu_resident")
                  (check (hash-get j "score_milli") => 1000)
                  (check (hash-get j "recommended_action") => "route_local")
                  (check (= (string-length (hash-get j "cluster_fingerprint")) 16) => #t)))

              ;;    5b. Cross-model spectral bridge hit (different model family, same tenant)
              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/routing/cache-affinity"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("model" "familyb-hybrid-active")
                                                          ("previous_response_id" "resp-alpha-one"))))))
                (check st => 200)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "resident") => #t)
                  (check (hash-get j "locality") => "cross_model_spectral_bridge")
                  (check (hash-get j "score_milli") => 850)
                  (check (hash-get j "recommended_action") => "route_local_spectral_bridge")))

              ;;    5c. Cross-tenant probe by Tenant 2002 -> strict cold_miss (ZERO residency leakage!)
              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/routing/cache-affinity"
                                        (tl-to-json (hash ("tenant_domain" 2002)
                                                          ("model" "familya-moe-active")
                                                          ("previous_response_id" "resp-alpha-one"))))))
                (check st => 200)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "resident") => #f)
                  (check (hash-get j "locality") => "cold_miss")
                  (check (hash-get j "score_milli") => 0)
                  (check (hash-get j "cluster_fingerprint") => "")))

              ;; 6. Graceful Drain Convergence: trigger drain -> affinity reports is_sleeping=#t,
              ;;    new session-register returns 503, while drain-handoff & audit-verify remain 200!
              (let-values (((st _b) (%tcp-roundtrip port "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                                      (tl-to-json (hash ("tenant_domain" 1001))))))
                (check st => 200))

              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/routing/cache-affinity"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("model" "familya-moe-active")
                                                          ("previous_response_id" "resp-alpha-one"))))))
                (check st => 200)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "is_sleeping") => #t)
                  (check (hash-get j "resident") => #f)
                  (check (hash-get j "locality") => "draining_unavailable")
                  (check (hash-get j "score_milli") => 0)
                  (check (hash-get j "recommended_action") => "route_other_draining")))

              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("protocol_id" "kontinuum-emmu-silicon-control-v1")
                                                          ("operation" "session-register")
                                                          ("session_id" "blocked-while-draining"))))))
                (check st => 503)
                (check (hash-get (tl-parse-json body) "verdict") => "rejected-draining"))

              (let-values (((st body) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate"
                                        (tl-to-json (hash ("tenant_domain" 1001)
                                                          ("protocol_id" "kontinuum-emmu-silicon-control-v1")
                                                          ("operation" "audit-verify"))))))
                (check st => 200)
                (let* ((j (tl-parse-json body))
                       (r (hash-get j "result")))
                  (check (hash-get r "valid") => #t)
                  (check (>= (hash-get r "entries_verified") 5) => #t)))

              ;; 7. GET /v1/protocols/telemetry confirms all counters
              (let-values (((st body) (%tcp-roundtrip port "GET" "/v1/protocols/telemetry")))
                (check st => 200)
                (let ((j (tl-parse-json body)))
                  (check (hash-get j "ok") => #t)
                  (check (>= (hash-get j "probes-total") 4) => #t)
                  (check (>= (hash-get j "cross-tenant-blocked-total") 1) => #t)
                  (check (>= (hash-get j "drain-failovers-total") 1) => #t)
                  (check (>= (hash-get j "protocol_count") 7) => #t)))))
          (begin
            (when lst (stop-unified-serving-http-listener! lst))
            (reset-emmu-graceful-drain-serving!)))))

    (test-case "8-Thread Actor-Fanout concurrent cache-affinity probes & negotiations preserve audit chain integrity"
      (let* ((dir   (string-append "/tmp/kont-adr0139-fanout-" (number->string (##os-getpid))))
             (br    (make-distributed-protocol-bridge "emmu-fanout-node"))
             (audit (make-audit-chain-policy-controller dir)))
        (create-directory* dir)
        (distributed-protocol-bridge-register-session! br "fanout-sess" 1001 "familya-core" prompt-cache-key: "pk-fanout")
        (let ((threads
               (let loop ((i 0) (acc '()))
                 (if (>= i 8)
                   (reverse acc)
                   (let ((tid (+ 1001 (modulo i 2))))
                     (loop (+ i 1)
                           (cons
                             (spawn
                               (lambda ()
                                 (let lp ((k 0))
                                   (when (< k 4)
                                     (let ((pr (distributed-protocol-bridge-probe-affinity!
                                                 br tid "familya-core"
                                                 session-id: "fanout-sess"
                                                 audit-ctrl: audit)))
                                       (when (= tid 2002)
                                         (unless (not (cdr (assq 'resident? pr)))
                                           (error "cross-tenant leak"))))
                                     (distributed-protocol-bridge-negotiate!
                                       br tid #t 'audit-verify
                                       required-caps: 31
                                       audit-ctrl: audit)
                                     (lp (+ k 1))))))
                             acc)))))))
          (for-each thread-join! threads)
          (let ((tel (distributed-protocol-bridge-telemetry br))
                (ver (verify-emmu-audit-chain audit)))
            (check (cdr (assq 'probes-total tel)) => 32)
            (check (cdr (assq 'negotiations-admitted tel)) => 32)
            (check (cdr (assq 'valid? ver)) => #t)
            (check (cdr (assq 'entries-verified ver)) => 32)))))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0139:
;;;   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
;;;   Probe & Cloud Control-Plane Convergence.

(import :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-codec
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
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

(export main)

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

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

(def (main . _args)
  (let* ((dir   (string-append "/tmp/kont-adr0139-bench-" (number->string (##os-getpid))))
         (br    (make-distributed-protocol-bridge "emmu-bench-node"))
         (reg   (make-protocol-registry))
         (n-aff 2000)
         (n-neg 2000)
         (n-dsc 1000))
    (create-directory* dir)
    (distributed-protocol-bridge-register-session! br "bench-sess" 1001 "familya-moe" prompt-cache-key: "pk-bench")

    ;; [0] Plane-1 C11 Cache-Affinity Probe + FIPS 180-4 SHA-256 Cluster Fingerprint
    (let ((t0 (%now-us))
          (last-fp ""))
      (let lp ((i 0))
        (when (< i n-aff)
          (let ((pr (distributed-protocol-bridge-probe-affinity!
                      br 1001 "familya-moe" session-id: "bench-sess")))
            (set! last-fp (cdr (assq 'cluster-fingerprint pr))))
          (lp (+ i 1))))
      (let* ((dt (max 1 (- (%now-us) t0)))
             (per (/ (exact->inexact dt) n-aff)))
        (displayln "[0] Plane-1 C11 Affinity Probe + FIPS 180-4 SHA-256 Fingerprint (" n-aff "x): "
                   per " us/probe (fp=" last-fp " caps=" (distributed-protocol-bridge-caps) ")")))

    ;; [1] Plane-1 C11 Capability Negotiation Gate
    (let ((t0 (%now-us))
          (adm 0))
      (let lp ((i 0))
        (when (< i n-neg)
          (let ((res (distributed-protocol-bridge-negotiate!
                       br 1001 #t 'checkpoint-telemetry required-caps: 31)))
            (when (cdr (assq 'admitted? res))
              (set! adm (+ adm 1))))
          (lp (+ i 1))))
      (let* ((dt (max 1 (- (%now-us) t0)))
             (per (/ (exact->inexact dt) n-neg)))
        (displayln "[1] Plane-1 C11 Protocol Capability Negotiation (" n-neg "x): "
                   per " us/negotiate (admitted=" adm ")")))

    ;; [2] Declarative json-proto Registry Discovery Projection (6 Composed POO Profiles)
    (let ((t0 (%now-us))
          (cnt 0))
      (let lp ((i 0))
        (when (< i n-dsc)
          (let ((d (protocol-registry-discovery-json reg)))
            (set! cnt (hash-get d "count")))
          (lp (+ i 1))))
      (let* ((dt (max 1 (- (%now-us) t0)))
             (per (/ (exact->inexact dt) n-dsc)))
        (displayln "[2] Declarative json-proto Discovery Projection (" n-dsc "x): "
                   per " us/discovery (profiles=" cnt ")")))

    ;; [3] Live Loopback TCP/HTTP1.1 Unified json-proto Discovery + Affinity + Negotiate
    (reset-emmu-session-telemetry!)
    (reset-emmu-durable-checkpoint-serving! store-dir: dir)
    (acquire-emmu-graceful-drain-serving! dir)
    (reset-emmu-observability-quota-serving! max-sessions: 8)
    (reset-emmu-audit-policy-serving! audit-dir: dir policy-epoch: 1 max-sessions: 8)
    (reset-emmu-distributed-protocol-serving! node-id: "emmu-bench-tcp")
    (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
           (tbl   (make-empty-trap-syscall-table))
           (lst   (let-values (((_oc _cc coord)
                                (new-lookahead-prefetch-coordinator
                                  12 8 42 "pol-dpb-b" "src-model" slack-budget-us: 50000)))
                    (let-values (((_oe _ce env)
                                  (new-epistemic-microkernel-env
                                    42 "pol-dpb-b" "src-model" "dst-model" cbank coord tbl)))
                      (let ((gw (new-unified-serving-gateway (new-async-microkernel-wave-table env))))
                        (start-unified-serving-http-listener! gw port: 0))))))
      (unwind-protect
        (let* ((port (unified-serving-http-listener-port lst))
               (t0   (%now-us)))
          (let-values (((st1 _b1) (%tcp-roundtrip port "GET" "/v1/protocols"))
                       ((st2 _b2) (%tcp-roundtrip port "POST" "/v1/protocols/negotiate"
                                    (tl-to-json (hash ("tenant_domain" 1001)
                                                      ("protocol_id" "kontinuum-emmu-silicon-control-v1")
                                                      ("operation" "session-register")
                                                      ("required_caps" 31)
                                                      ("session_id" "tcp-bench-sess")
                                                      ("model" "familya-moe")))))
                       ((st3 b3)  (%tcp-roundtrip port "POST" "/v1/routing/cache-affinity"
                                    (tl-to-json (hash ("tenant_domain" 1001)
                                                      ("model" "familya-moe")
                                                      ("previous_response_id" "tcp-bench-sess"))))))
            (let* ((dt-ms (/ (exact->inexact (- (%now-us) t0)) 1000.0))
                   (j3    (tl-parse-json b3)))
              (displayln "[3] Live TCP Unified json-proto 3-Step Flow (discover+negotiate+affinity): "
                         dt-ms " ms (http=" st1 "/" st2 "/" st3
                         " locality=" (hash-get j3 "locality")
                         " score_milli=" (hash-get j3 "score_milli") ")"))))
        (begin
          (stop-unified-serving-http-listener! lst)
          (reset-emmu-graceful-drain-serving!))))
    (displayln "BENCH_ADR0139_DISTRIBUTED_PROTOCOL_BRIDGE_OK")))

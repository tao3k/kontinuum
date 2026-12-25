;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live HTTP/TCP End-to-End Test for `POST /v1/emmu/gossip/trace-jit/reconcile`
;;; mounted on BOTH:
;;;   1) `server/http-plane/byzantine-gossip-peer-client.ss` (live TCP peer listener), AND
;;;   2) `server/http-plane/emmu-unified-serving-plane.ss` (`dispatch-emmu-unified-wave-route`).
;;;
;;; Verifies Lean 4 Theorem 37 & Quint `[NEG 12]` invariants end-to-end over real
;;; loopback TCP sockets with 5x deterministic repeatability:
;;;   - Malformed JSON (`400`), zero/quarantined tenant (`403`), empty/oversized (`> 16`)
;;;     peer list (`400`), invalid peer port (`400`), invalid timeout (`400`).
;;;   - Live 3-peer concurrent TCP reconcile across Honest Peer A + Byzantine Mixed Peer B
;;;     + Partitioned HTTP-500 Peer D -> exact convergence to 3 honest cartridges, zero
;;;     active-table poison, explicit `peer_errors`, idempotent 2nd pass, and post-compaction
;;;     zero-prefix relocatable hits.

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/server/wire/http-framing
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export trace-jit-http-reconcile-route-test)

(def trace-jit-http-reconcile-route-test
  (test-suite "HTTP POST /v1/emmu/gossip/trace-jit/reconcile Unified Plane & TCP E2E"

    (test-case "1. Firewall (403), Peer-Cap/Schema Guards (400) & Live 3-Peer TCP + Unified-Plane Reconcile (5x)"
      (let* ((model-fp #x55AA33CC7711)
             (other-fp #x22446688AABB)
             (a1       (u32vector 11 12 13 14 15 16))
             (m1       (u32vector 21 22 23 24 25 26 27 28 29 30))
             (a2       (u32vector 31 32 33 34 35 36))
             (m2       (u32vector 41 42 43 44 45 46 47 48 49 50))
             (a3       (u32vector 51 52 53 54 55 56))
             (m3       (u32vector 61 62 63 64 65 66 67 68 69 70))
             ;; Peer A: honest producer listener with 2 promoted cartridges
             (jit-a    (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
             (rw-a     (create-trace-jit-replay-window 64))
             (lst-a    (start-byzantine-gossip-peer-listener!
                         trace-jit-opt: jit-a
                         trace-jit-replay-window-opt: rw-a
                         port: 0))
             (port-a   (byzantine-gossip-peer-listener-port lst-a)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 8))
          (trace-jit-record-verified-span! jit-a a1 m1 session-id: i)
          (trace-jit-record-verified-span! jit-a a2 m2 session-id: i))

        ;; Peer B: Byzantine mixed peer (4 poison frames + 1 valid distinct cartridge #3)
        (let* ((jit-bsrc (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
               (_warm-b  (do ((i 0 (fx+ i 1))) ((fx>= i 8))
                           (trace-jit-record-verified-span! jit-bsrc a3 m3 session-id: i)))
               (cart-b3  (hash-get (epistemic-trace-jit-active jit-bsrc) (trace-jit-anchor-hash a3 6)))
               (u8-b3    (trace-jit-encode-gossip-frame model-fp cart-b3))
               (env-b3   (trace-jit-gossip-frame->wire-hash model-fp u8-b3))
               (env-bad-crc (let ((h (hash-copy env-b3)))
                              (hash-put! h "frame_crc32c" (+ (hash-get h "frame_crc32c") 3))
                              h))
               (env-oversz  (hash ("wire_version" 1)
                                  ("model_digest" model-fp)
                                  ("frame_bytes"  272)
                                  ("frame_hex"    (make-string 544 #\a))
                                  ("frame_crc32c" 12345)))
               (env-forged  (let ((f (u8vector-copy u8-b3)))
                              (u8vector-set! f 28 (bitwise-xor (u8vector-ref f 28) #x55))
                              (trace-jit-gossip-frame->wire-hash model-fp f)))
               (env-wrongfp (let* ((oc (make-trace-cartridge
                                         (trace-jit-anchor-hash (u32vector 801 802 803 804 805 806) 6)
                                         m3 8 8 0 0 #f #f))
                                   (ou (trace-jit-encode-gossip-frame other-fp oc)))
                              (trace-jit-gossip-frame->wire-hash other-fp ou)))
               (byz-json    (tl-to-json
                              (hash ("ok" #t)
                                    ("wire_version" 1)
                                    ("model_digest" model-fp)
                                    ("frame_count"  5)
                                    ("envelopes"    (list env-bad-crc env-oversz env-forged env-wrongfp env-b3)))))
               (srv-b       (start-byte-framed-loopback-server!
                              (lambda (method path _body)
                                (if (and (string=? method "GET")
                                         (string=? path "/v1/emmu/gossip/trace-jit/export"))
                                  (values 200 "application/json" byz-json)
                                  (make-http-error-response 404 'not-found)))
                              0))
               (port-b      (vector-ref srv-b 1))
               ;; Peer D: partitioned HTTP 500 peer
               (srv-d       (start-byte-framed-loopback-server!
                              (lambda (_m _p _b)
                                (values 500 "application/json" "{\"ok\":false,\"error\":\"partitioned\"}"))
                              0))
               (port-d      (vector-ref srv-d 1))
               (peers-all   (list (hash ("host" "127.0.0.1") ("port" port-a))
                                  (hash ("host" "127.0.0.1") ("port" port-b))
                                  (hash ("host" "127.0.0.1") ("port" port-d))))
               (peers-ok    (list (hash ("host" "127.0.0.1") ("port" port-a))
                                  (hash ("host" "127.0.0.1") ("port" port-b))))
               (peers-17    (let lp ((i 0) (acc '()))
                              (if (fx>= i 17) acc
                                (lp (fx+ i 1)
                                    (cons (hash ("host" "127.0.0.1") ("port" port-a)) acc))))))
          (unwind-protect
            (begin
              ;; 1. Verify unified serving plane rejects bad requests & mounts reconcile cleanly!
              (reset-trace-jit-gossip-wire-default-replay!)
              (let-values (((c-bad _ct1 _b1)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile" "not-json"))
                           ((c-t0 _ct2 _b2)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                              (tl-to-json (hash ("tenant_domain" 0) ("peers" peers-ok)))))
                           ((c-empty _ct3 _b3)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                              (tl-to-json (hash ("tenant_domain" 1) ("peers" '())))))
                           ((c-over _ct4 _b4)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                              (tl-to-json (hash ("tenant_domain" 1) ("peers" peers-17)))))
                           ((c-port _ct5 _b5)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                              (tl-to-json (hash ("tenant_domain" 1)
                                                ("peers" (list (hash ("host" "127.0.0.1") ("port" 70000))))))))
                           ((c-to _ct6 _b6)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                              (tl-to-json (hash ("tenant_domain" 1)
                                                ("peers" peers-ok)
                                                ("timeout_sec" 99.0))))))
                (check c-bad => 400)
                (check c-t0 => 403)
                (check c-empty => 400)
                (check c-over => 400)
                (check c-port => 400)
                (check c-to => 400))

              ;; Live call through unified serving plane against Peer A & Peer D!
              (let-values (((c-uni _ctu body-u)
                            (dispatch-emmu-unified-wave-route
                              "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                              (tl-to-json (hash ("tenant_domain" 1)
                                                ("peers" (list (hash ("host" "127.0.0.1") ("port" port-a))
                                                               (hash ("host" "127.0.0.1") ("port" port-d))))
                                                ("timeout_sec" 2.5))))))
                (check c-uni => 200)
                (let ((ju (tl-parse-json body-u)))
                  (check (hash-table? ju) => #t)
                  (check (hash-get ju "ok") => #f)
                  (check (hash-get ju "peers_total") => 2)
                  (check (hash-get ju "peers_healthy") => 1)
                  (check (hash-get ju "peers_failed") => 1)
                  (check (hash-get ju "admitted") => 2)))

              ;; 2. 5x deterministic repeatability over real loopback TCP against Node C's HTTP endpoint!
              (do ((run 0 (fx+ run 1))) ((fx>= run 5))
                (let* ((jit-c (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
                       (rw-c  (create-trace-jit-replay-window 32))
                       (lst-c (start-byzantine-gossip-peer-listener!
                                trace-jit-opt: jit-c
                                trace-jit-replay-window-opt: rw-c
                                firewall-quarantined?-fn: (lambda (t) (fx= t 99))
                                port: 0))
                       (port-c (byzantine-gossip-peer-listener-port lst-c)))
                  (unwind-protect
                    (begin
                      ;; Quarantined tenant (99) -> 403 over live TCP, zero table mutations!
                      (let-values (((cq pq _rq)
                                    (byzantine-gossip-http-exchange
                                      "127.0.0.1" port-c "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                                      body: (tl-to-json (hash ("tenant_domain" 99) ("peers" peers-all))))))
                        (check cq => 403)
                        (check (hash-get pq "error") => "tenant-firewall-quarantined")
                        (check (hash-length (epistemic-trace-jit-active jit-c)) => 0))

                      ;; Oversized peer list (`17 > 16`) -> 400 over live TCP!
                      (let-values (((co po _ro)
                                    (byzantine-gossip-http-exchange
                                      "127.0.0.1" port-c "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                                      body: (tl-to-json (hash ("tenant_domain" 1) ("peers" peers-17))))))
                        (check co => 400)
                        (check (hash-get po "error") => "peers-count-out-of-bounds"))

                      ;; Pass 1 over live TCP: Node C reconciles [Peer A, Peer B, Peer D]
                      (let-values (((c1 p1 _r1)
                                    (byzantine-gossip-http-exchange
                                      "127.0.0.1" port-c "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                                      body: (tl-to-json (hash ("tenant_domain" 1)
                                                              ("peers" peers-all)
                                                              ("timeout_sec" 2.5))))))
                        (check c1 => 200)
                        (check (hash-get p1 "ok") => #f)
                        (check (hash-get p1 "peers_total") => 3)
                        (check (hash-get p1 "peers_healthy") => 2)
                        (check (hash-get p1 "peers_failed") => 1)
                        (check (hash-get p1 "admitted") => 3)
                        (check (hash-get p1 "malformed") => 2)
                        (check (hash-get p1 "rejected") => 2)
                        (check (hash-length (epistemic-trace-jit-active jit-c)) => 3))

                      ;; Pass 2 over live TCP against healthy [Peer A, Peer B]: idempotent (`ok=#t`, 0 new, 3 replays)
                      (let-values (((c2 p2 _r2)
                                    (byzantine-gossip-http-exchange
                                      "127.0.0.1" port-c "POST" "/v1/emmu/gossip/trace-jit/reconcile"
                                      body: (tl-to-json (hash ("tenant_domain" 1)
                                                              ("peers" peers-ok))))))
                        (check c2 => 200)
                        (check (hash-get p2 "ok") => #t)
                        (check (hash-get p2 "peers_failed") => 0)
                        (check (hash-get p2 "admitted") => 0)
                        (check (hash-get p2 "replays") => 3)
                        (check (hash-length (epistemic-trace-jit-active jit-c)) => 3))

                      ;; Post-compaction zero-prefix relocatable hits on all 3 converged cartridges!
                      (for-each
                        (lambda (pair)
                          (let ((hit (trace-jit-propose-macro-draft jit-c (car pair) max-len: 10)))
                            (check (u32vector? hit) => #t)
                            (check (equal? hit (cdr pair)) => #t)))
                        (list (cons a1 m1) (cons a2 m2) (cons a3 m3))))
                    (stop-byzantine-gossip-peer-listener! lst-c)))))
            (begin
              (stop-byte-framed-loopback-server! srv-d)
              (stop-byte-framed-loopback-server! srv-b)
              (stop-byzantine-gossip-peer-listener! lst-a))))))))

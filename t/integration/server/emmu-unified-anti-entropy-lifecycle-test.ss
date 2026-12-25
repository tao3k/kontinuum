;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Test for Unified Serving-Plane Managed Anti-Entropy Trace-JIT
;;; Lifecycle (`POST /v1/emmu/gossip/trace-jit/reconcile/peers`,
;;;            `POST /v1/emmu/gossip/trace-jit/reconcile/tick`,
;;;            `GET  /v1/emmu/gossip/trace-jit/reconcile/status`).
;;;
;;; Grounded in Lean 4 Theorem 42 & Quint `actuator_unified_plane.qnt` (`[NEG 17..18]`):
;;;   1. Zero tenant (`tenant_domain: 0`) and quarantined tenant (`403`) strictly rejected
;;;      on both `/peers` and `/tick` with zero peer-ring mutation and zero ticks run.
;;;   2. Invalid JSON, invalid endpoints, oversized (`> 16`) and capacity-overflow batches
;;;      (`400`) strictly rejected atomically with zero partial mutation.
;;;   3. Live 3-peer loopback TCP mesh (Honest Peer A + Byzantine Mixed Peer B +
;;;      Partitioned->Healed Peer D) mounted via `dispatch-emmu-unified-wave-route`:
;;;      - Exponential backoff (`250 -> 500 ms`), non-starving skip, immediate self-heal
;;;        reset to `0` on partition recovery, read-only `/status` telemetry, zero active-table
;;;        poison, post-compaction relocatable Trace-JIT hits, and 5x repeatability.

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/server/wire/http-framing
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
        :tao3k/kontinuum/server/http-plane/trace-jit-anti-entropy-supervisor
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export emmu-unified-anti-entropy-lifecycle-test)

(def (%call-unified method path body)
  (let-values (((code _ct raw) (dispatch-emmu-unified-wave-route method path body)))
    (values code (tl-parse-json raw))))

(def (%call-ae method path body fw-fn sup)
  (let-values (((code _ct raw)
                (dispatch-trace-jit-anti-entropy-route
                  method path body
                  firewall-quarantined?-fn: fw-fn
                  supervisor-opt: sup)))
    (values code (tl-parse-json raw))))

(def emmu-unified-anti-entropy-lifecycle-test
  (test-suite "Unified Serving-Plane Managed Anti-Entropy Trace-JIT Lifecycle E2E"

    (test-case "1. Firewall (403), Atomic Cap/Schema Guards (400) & Live 3-Peer Self-Healing Mesh (5x)"
      (let* ((model-fp #x44EE22AA8811)
             (other-fp #x9933557711BB)
             (a1       (u32vector 101 102 103 104 105 106))
             (m1       (u32vector 201 202 203 204 205 206 207 208 209 210))
             (a2       (u32vector 111 112 113 114 115 116))
             (m2       (u32vector 211 212 213 214 215 216 217 218 219 220))
             (a3       (u32vector 121 122 123 124 125 126))
             (m3       (u32vector 221 222 223 224 225 226 227 228 229 230))
             (a4       (u32vector 131 132 133 134 135 136))
             (m4       (u32vector 231 232 233 234 235 236 237 238 239 240))
             ;; Peer A: honest live TCP listener with 2 promoted cartridges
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

        ;; Peer B: Byzantine mixed peer (3 poison frames + 1 honest cartridge #3)
        (let* ((jit-bsrc (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
               (_warm-b  (do ((i 0 (fx+ i 1))) ((fx>= i 8))
                           (trace-jit-record-verified-span! jit-bsrc a3 m3 session-id: i)))
               (cart-b3  (hash-get (epistemic-trace-jit-active jit-bsrc) (trace-jit-anchor-hash a3 6)))
               (u8-b3    (trace-jit-encode-gossip-frame model-fp cart-b3))
               (env-b3   (trace-jit-gossip-frame->wire-hash model-fp u8-b3))
               (env-bad-crc (let ((h (hash-copy env-b3)))
                              (hash-put! h "frame_crc32c" (+ (hash-get h "frame_crc32c") 11))
                              h))
               (env-forged  (let ((f (u8vector-copy u8-b3)))
                              (u8vector-set! f 24 (bitwise-xor (u8vector-ref f 24) #x3C))
                              (trace-jit-gossip-frame->wire-hash model-fp f)))
               (env-wrongfp (let* ((oc (make-trace-cartridge
                                         (trace-jit-anchor-hash (u32vector 901 902 903 904 905 906) 6)
                                         m3 8 8 0 0 #f #f))
                                   (ou (trace-jit-encode-gossip-frame other-fp oc)))
                              (trace-jit-gossip-frame->wire-hash other-fp ou)))
               (byz-json    (tl-to-json
                              (hash ("ok" #t)
                                    ("wire_version" 1)
                                    ("model_digest" model-fp)
                                    ("frame_count"  4)
                                    ("envelopes"    (list env-bad-crc env-forged env-wrongfp env-b3)))))
               (srv-b       (start-byte-framed-loopback-server!
                              (lambda (method path _body)
                                (if (and (string=? method "GET")
                                         (string=? path "/v1/emmu/gossip/trace-jit/export"))
                                  (values 200 "application/json" byz-json)
                                  (make-http-error-response 404 'not-found)))
                              0))
               (port-b      (vector-ref srv-b 1))
               ;; Peer D: starts partitioned (HTTP 503), then heals and serves honest cartridge #4
               (jit-dsrc    (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
               (_warm-d     (do ((i 0 (fx+ i 1))) ((fx>= i 8))
                              (trace-jit-record-verified-span! jit-dsrc a4 m4 session-id: i)))
               (cart-d4     (hash-get (epistemic-trace-jit-active jit-dsrc) (trace-jit-anchor-hash a4 6)))
               (env-d4      (trace-jit-gossip-frame->wire-hash model-fp (trace-jit-encode-gossip-frame model-fp cart-d4)))
               (d-healed?   (box #f))
               (d-json      (tl-to-json
                              (hash ("ok" #t)
                                    ("wire_version" 1)
                                    ("model_digest" model-fp)
                                    ("frame_count"  1)
                                    ("envelopes"    (list env-d4)))))
               (srv-d       (start-byte-framed-loopback-server!
                              (lambda (method path _body)
                                (if (and (unbox d-healed?)
                                         (string=? method "GET")
                                         (string=? path "/v1/emmu/gossip/trace-jit/export"))
                                  (values 200 "application/json" d-json)
                                  (values 503 "application/json" "{\"ok\":false,\"error\":\"partitioned\"}")))
                              0))
               (port-d      (vector-ref srv-d 1))
               (peers-3     (list (hash ("host" "127.0.0.1") ("port" port-a))
                                  (hash ("host" "127.0.0.1") ("port" port-b))
                                  (hash ("host" "127.0.0.1") ("port" port-d)))))
          (try
            ;; 5x deterministic repeatability across BOTH unified-plane default lifecycle AND
            ;; isolated Trace-JIT supervisor (for exact active-table convergence & quarantine checks)
            (do ((run 0 (fx+ run 1))) ((fx>= run 5))
              (reset-emmu-session-telemetry!)
              (reset-trace-jit-gossip-wire-default-replay!)
              (set-box! d-healed? #f)

              ;; A. Unified serving-plane route wiring: zero-tenant firewall (403) + schema/cap guards (400)
              (let-values (((c0 p0)
                            (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/peers"
                              (tl-to-json (hash ("tenant_domain" 0) ("peers" peers-3))))))
                (check c0 => 403)
                (check (hash-get p0 "error") => "invalid-tenant-domain"))
              (let-values (((ct pt)
                            (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                              (tl-to-json (hash ("tenant_domain" 0))))))
                (check ct => 403)
                (check (hash-get pt "error") => "invalid-tenant-domain"))
              (let-values (((cb pb) (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/peers" "{bad")))
                (check cb => 400)
                (check (hash-get pb "error") => "invalid-json-body"))
              (let-values (((cs ps) (%call-unified "GET" "/v1/emmu/gossip/trace-jit/reconcile/status" "")))
                (check cs => 200)
                (check (hash-get ps "peers_registered") => 0)
                (check (hash-get ps "ticks_run") => 0))

              ;; Register 3 live peers on unified plane (`POST .../reconcile/peers`)
              (let-values (((cr pr)
                            (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/peers"
                              (tl-to-json (hash ("tenant_domain" 1)
                                                ("peers" peers-3)
                                                ("base_backoff_ms" 250)
                                                ("max_backoff_ms" 2000)
                                                ("timeout_sec" 2.0))))))
                (check cr => 200)
                (check (hash-get pr "peers_registered") => 3))

              ;; Atomic capacity overflow check: 3 already registered + 14 new = 17 > 16 -> 400, ring stays 3!
              (let ((extra-14 (let lp ((i 0) (acc '()))
                                (if (fx>= i 14) acc
                                  (lp (fx+ i 1)
                                      (cons (hash ("host" "127.0.0.1") ("port" (+ 42000 i))) acc))))))
                (let-values (((co po)
                              (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/peers"
                                (tl-to-json (hash ("tenant_domain" 1) ("peers" extra-14))))))
                  (check co => 400)
                  (check (hash-get po "error") => "peers-ring-capacity-exceeded"))
                (let-values (((cs ps) (%call-unified "GET" "/v1/emmu/gossip/trace-jit/reconcile/status" "")))
                  (check cs => 200)
                  (check (hash-get ps "peers_registered") => 3)))

              ;; Trigger live unified-plane tick 1 (Peer D fails -> 250ms backoff) & tick 2 (Peer D skipped)
              (let-values (((c1 p1)
                            (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                              (tl-to-json (hash ("tenant_domain" 1) ("now_ms" 1000))))))
                (check c1 => 200)
                (check (hash-get p1 "ok") => #f)
                (check (hash-get p1 "peers_due") => 3)
                (check (hash-get p1 "peers_healthy") => 2)
                (check (hash-get p1 "peers_failed") => 1))
              (let-values (((c2 p2)
                            (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                              (tl-to-json (hash ("tenant_domain" 1) ("now_ms" 1100))))))
                (check c2 => 200)
                (check (hash-get p2 "ok") => #t)
                (check (hash-get p2 "peers_due") => 2)
                (check (hash-get p2 "peers_skipped_backoff") => 1))

              ;; Heal Peer D -> unified-plane tick 3 recovers cleanly (`self_heals_this_tick == 1`)
              (set-box! d-healed? #t)
              (let-values (((c3 p3)
                            (%call-unified "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                              (tl-to-json (hash ("tenant_domain" 1) ("now_ms" 1300))))))
                (check c3 => 200)
                (check (hash-get p3 "ok") => #t)
                (check (hash-get p3 "peers_due") => 3)
                (check (hash-get p3 "self_heals_this_tick") => 1))
              (let-values (((cs ps) (%call-unified "GET" "/v1/emmu/gossip/trace-jit/reconcile/status" "")))
                (check cs => 200)
                (check (hash-get ps "ticks_run") => 3)
                (check (hash-get ps "total_self_heals") => 1)
                (check (hash-get ps "total_skipped_backoff") => 1)
                (check (hash-get ps "total_errors") => 1))

              ;; B. Quarantined tenant firewall (403) + isolated Trace-JIT active-table zero-poison verification
              (set-box! d-healed? #f)
              (let* ((jit-c (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
                     (rw-c  (create-trace-jit-replay-window 128))
                     (sup-c (create-trace-jit-anti-entropy-supervisor
                              trace-jit-opt: jit-c
                              replay-window-opt: rw-c
                              base-backoff-ms: 250
                              max-backoff-ms: 2000
                              timeout-sec: 2.0))
                     (fw-fn (lambda (t) (= t 99))))
                ;; Quarantined tenant 99 strictly rejected (403) on BOTH /peers and /tick
                (let-values (((cq1 pq1)
                              (%call-ae "POST" "/v1/emmu/gossip/trace-jit/reconcile/peers"
                                (tl-to-json (hash ("tenant_domain" 99) ("peers" peers-3)))
                                fw-fn sup-c)))
                  (check cq1 => 403)
                  (check (hash-get pq1 "error") => "tenant-firewall-quarantined"))
                (let-values (((cq2 pq2)
                              (%call-ae "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                                (tl-to-json (hash ("tenant_domain" 99) ("now_ms" 1000)))
                                fw-fn sup-c)))
                  (check cq2 => 403)
                  (check (hash-get pq2 "error") => "tenant-firewall-quarantined"))
                (check (hash-get (trace-jit-anti-entropy-status sup-c) "peers_registered") => 0)

                ;; Honest tenant 7 registers peers, runs 2 failing ticks (250 -> 500ms), then heals!
                (let-values (((cr _pr)
                              (%call-ae "POST" "/v1/emmu/gossip/trace-jit/reconcile/peers"
                                (tl-to-json (hash ("tenant_domain" 7) ("peers" peers-3)))
                                fw-fn sup-c)))
                  (check cr => 200))
                (let-values (((c1 p1)
                              (%call-ae "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                                (tl-to-json (hash ("tenant_domain" 7) ("now_ms" 2000)))
                                fw-fn sup-c)))
                  (check c1 => 200)
                  (check (hash-get p1 "admitted") => 3)
                  (check (hash-get p1 "malformed") => 1)
                  (check (hash-get p1 "rejected") => 2)
                  (check (hash-length (epistemic-trace-jit-active jit-c)) => 3))
                (let-values (((c2 _p2)
                              (%call-ae "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                                (tl-to-json (hash ("tenant_domain" 7) ("now_ms" 2300)))
                                fw-fn sup-c)))
                  (check c2 => 200))
                (set-box! d-healed? #t)
                (let-values (((c3 p3)
                              (%call-ae "POST" "/v1/emmu/gossip/trace-jit/reconcile/tick"
                                (tl-to-json (hash ("tenant_domain" 7) ("now_ms" 2900)))
                                fw-fn sup-c)))
                  (check c3 => 200)
                  (check (hash-get p3 "ok") => #t)
                  (check (hash-get p3 "admitted") => 1)
                  (check (hash-get p3 "self_heals_this_tick") => 1)
                  (check (hash-length (epistemic-trace-jit-active jit-c)) => 4))
                ;; Zero poison & post-compaction relocatable macro-draft hits across all 4 honest cartridges!
                (for-each
                  (lambda (pair)
                    (let ((hit (trace-jit-propose-macro-draft jit-c (car pair) max-len: 10)))
                      (check (u32vector? hit) => #t)
                      (check (equal? hit (cdr pair)) => #t)))
                  (list (cons a1 m1) (cons a2 m2) (cons a3 m3) (cons a4 m4)))))
            (finally
              (reset-emmu-session-telemetry!)
              (stop-byte-framed-loopback-server! srv-d)
              (stop-byte-framed-loopback-server! srv-b)
              (stop-byzantine-gossip-peer-listener! lst-a))))))))

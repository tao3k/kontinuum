;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Node Loopback TCP E2E Test for Adaptive Anti-Entropy Trace-JIT
;;; Mesh Supervisor (`server/http-plane/trace-jit-anti-entropy-supervisor.ss`).
;;;
;;; Grounded in Lean 4 Theorem 40 & Quint `[NEG 14]`:
;;;   1. Bounded exponential backoff curve `0, base, 2*base, ..., max` (overflow-safe)
;;;      and strict peer-ring cap (`<= +trace-jit-reconcile-max-peers+`).
;;;   2. Live 3-peer TCP partition & automatic self-healing across 5x repeatability:
;;;      - Peer A: honest live `byzantine-gossip-peer-listener` (`c1, c2`).
;;;      - Peer B: Byzantine mixed peer (4 poison frames + 1 honest `c3`).
;;;      - Peer D: starts partitioned (HTTP 500), backs off exponentially
;;;        (`250 ms -> 500 ms`), is skipped while cooled down without starving
;;;        healthy peers, then heals to serve `c4` -> automatic admission,
;;;        immediate backoff reset to `0`, `self_heals == 1`, zero poison,
;;;        `GET /v1/emmu/gossip/trace-jit/reconcile/status` telemetry check,
;;;        and post-compaction zero-prefix relocatable hits across all 4 cartridges.

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/server/wire/http-framing
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
        :tao3k/kontinuum/server/http-plane/trace-jit-anti-entropy-supervisor
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export trace-jit-anti-entropy-self-heal-test)

(def (%find-peer-status peers host port)
  (let lp ((xs peers))
    (cond
      ((null? xs) #f)
      ((and (string=? (hash-get (car xs) "host") host)
            (fx= (hash-get (car xs) "port") port))
       (car xs))
      (else (lp (cdr xs))))))

(def trace-jit-anti-entropy-self-heal-test
  (test-suite "Adaptive Anti-Entropy Trace-JIT Mesh Supervisor & Self-Healing TCP E2E"

    (test-case "1. Bounded Exponential Backoff & Peer-Ring Capacity Enforcement (Lean 4 Theorem 40)"
      (check (anti-entropy-backoff-ms 250 1000 0) => 0)
      (check (anti-entropy-backoff-ms 250 1000 1) => 250)
      (check (anti-entropy-backoff-ms 250 1000 2) => 500)
      (check (anti-entropy-backoff-ms 250 1000 3) => 1000)
      (check (anti-entropy-backoff-ms 250 1000 4) => 1000)
      (check (anti-entropy-backoff-ms 250 1000 1000) => 1000)
      (let ((sup (create-trace-jit-anti-entropy-supervisor base-backoff-ms: 100 max-backoff-ms: 1000)))
        (do ((i 1 (fx+ i 1))) ((fx> i +trace-jit-reconcile-max-peers+))
          (check (trace-jit-anti-entropy-add-peer! sup "127.0.0.1" (fx+ 20000 i)) => #t))
        ;; Idempotent re-add succeeds; 17th distinct peer strictly rejected
        (check (trace-jit-anti-entropy-add-peer! sup "127.0.0.1" 20001) => #t)
        (check (trace-jit-anti-entropy-add-peer! sup "127.0.0.1" 29999) => #f)
        (check (trace-jit-anti-entropy-remove-peer! sup "127.0.0.1" 20001) => #t)
        (check (trace-jit-anti-entropy-add-peer! sup "127.0.0.1" 29999) => #t)))

    (test-case "2. Live 3-Peer TCP Partition, Backoff Skip, Self-Healing Convergence & Status Route (5x)"
      (let* ((model-fp #x66BB44DD8822)
             (other-fp #x1133557799BB)
             (a1 (u32vector 101 102 103 104 105 106))
             (m1 (u32vector 201 202 203 204 205 206 207 208 209 210))
             (a2 (u32vector 111 112 113 114 115 116))
             (m2 (u32vector 211 212 213 214 215 216 217 218 219 220))
             (a3 (u32vector 121 122 123 124 125 126))
             (m3 (u32vector 221 222 223 224 225 226 227 228 229 230))
             (a4 (u32vector 131 132 133 134 135 136))
             (m4 (u32vector 231 232 233 234 235 236 237 238 239 240))
             ;; Peer A: honest listener with c1, c2
             (jit-a  (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
             (rw-a   (create-trace-jit-replay-window 64))
             (lst-a  (start-byzantine-gossip-peer-listener!
                       trace-jit-opt: jit-a
                       trace-jit-replay-window-opt: rw-a
                       port: 0))
             (port-a (byzantine-gossip-peer-listener-port lst-a)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 8))
          (trace-jit-record-verified-span! jit-a a1 m1)
          (trace-jit-record-verified-span! jit-a a2 m2))

        ;; Build Peer B (Byzantine mixed + c3) and Peer D (partitioned -> healed with c4)
        (let* ((jit-src (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
               (_warm   (do ((i 0 (fx+ i 1))) ((fx>= i 8))
                          (trace-jit-record-verified-span! jit-src a3 m3)
                          (trace-jit-record-verified-span! jit-src a4 m4)))
               (cart-b3 (hash-get (epistemic-trace-jit-active jit-src) (trace-jit-anchor-hash a3 6)))
               (u8-b3   (trace-jit-encode-gossip-frame model-fp cart-b3))
               (env-b3  (trace-jit-gossip-frame->wire-hash model-fp u8-b3))
               (env-bad-crc (let ((h (hash-copy env-b3)))
                              (hash-put! h "frame_crc32c" (+ (hash-get h "frame_crc32c") 7))
                              h))
               (env-oversz  (hash ("wire_version" 1)
                                  ("model_digest" model-fp)
                                  ("frame_bytes"  300)
                                  ("frame_hex"    (make-string 600 #\b))
                                  ("frame_crc32c" 9999)))
               (env-forged  (let ((f (u8vector-copy u8-b3)))
                              (u8vector-set! f 28 (bitwise-xor (u8vector-ref f 28) #x33))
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
                                    ("frame_count"  5)
                                    ("envelopes"    (list env-bad-crc env-oversz env-forged env-wrongfp env-b3)))))
               (cart-d4 (hash-get (epistemic-trace-jit-active jit-src) (trace-jit-anchor-hash a4 6)))
               (u8-d4   (trace-jit-encode-gossip-frame model-fp cart-d4))
               (env-d4  (trace-jit-gossip-frame->wire-hash model-fp u8-d4))
               (d-healed-json (tl-to-json
                                (hash ("ok" #t)
                                      ("wire_version" 1)
                                      ("model_digest" model-fp)
                                      ("frame_count"  1)
                                      ("envelopes"    (list env-d4)))))
               (d-healed-box (box #f))
               (srv-b   (start-byte-framed-loopback-server!
                          (lambda (method path _body)
                            (if (and (string=? method "GET")
                                     (string=? path "/v1/emmu/gossip/trace-jit/export"))
                              (values 200 "application/json" byz-json)
                              (make-http-error-response 404 'not-found)))
                          0))
               (port-b  (vector-ref srv-b 1))
               (srv-d   (start-byte-framed-loopback-server!
                          (lambda (method path _body)
                            (if (and (unbox d-healed-box)
                                     (string=? method "GET")
                                     (string=? path "/v1/emmu/gossip/trace-jit/export"))
                              (values 200 "application/json" d-healed-json)
                              (values 500 "application/json" "{\"ok\":false,\"error\":\"partitioned\"}")))
                          0))
               (port-d  (vector-ref srv-d 1)))
          (try
            ;; 5x deterministic repeatability of full partition -> backoff -> self-heal lifecycle
            (do ((rep 0 (fx+ rep 1))) ((fx>= rep 5))
              (set-box! d-healed-box #f)
              (let* ((jit-c (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
                     (rw-c  (create-trace-jit-replay-window 128))
                     (sup   (create-trace-jit-anti-entropy-supervisor
                              peers: (list (cons "127.0.0.1" port-a)
                                           (cons "127.0.0.1" port-b)
                                           (cons "127.0.0.1" port-d))
                              trace-jit-opt: jit-c
                              replay-window-opt: rw-c
                              base-backoff-ms: 250
                              max-backoff-ms: 1000
                              timeout-sec: 2.0)))

                ;; Tick 1 (t=1000): A & B admit c1,c2,c3 (zero poison); D fails -> 250ms backoff (next=1250)
                (let-values (((ok1 r1) (trace-jit-anti-entropy-tick! sup now-ms: 1000)))
                  (check ok1 => #f)
                  (check (hash-get r1 "peers_total") => 3)
                  (check (hash-get r1 "peers_due") => 3)
                  (check (hash-get r1 "peers_skipped_backoff") => 0)
                  (check (hash-get r1 "peers_healthy") => 2)
                  (check (hash-get r1 "peers_failed") => 1)
                  (check (hash-get r1 "admitted") => 3)
                  (check (hash-get r1 "self_heals_this_tick") => 0)
                  (check (hash-length (epistemic-trace-jit-active jit-c)) => 3))

                ;; Tick 2 (t=1100 < 1250): D skipped in backoff; A & B probed cleanly without starvation
                (let-values (((ok2 r2) (trace-jit-anti-entropy-tick! sup now-ms: 1100)))
                  (check ok2 => #t)
                  (check (hash-get r2 "peers_due") => 2)
                  (check (hash-get r2 "peers_skipped_backoff") => 1)
                  (check (hash-get r2 "peers_healthy") => 2)
                  (check (hash-get r2 "peers_failed") => 0)
                  (check (hash-get r2 "admitted") => 0)
                  (check (hash-get r2 "replays") => 3))

                ;; Tick 3 (t=1300 >= 1250, D still partitioned): D fails again -> 500ms backoff (next=1800)
                (let-values (((ok3 r3) (trace-jit-anti-entropy-tick! sup now-ms: 1300)))
                  (check ok3 => #f)
                  (check (hash-get r3 "peers_due") => 3)
                  (check (hash-get r3 "peers_failed") => 1)
                  (let* ((st (trace-jit-anti-entropy-status sup))
                         (pd (%find-peer-status (hash-get st "peers") "127.0.0.1" port-d)))
                    (check (hash-get pd "consecutive_failures") => 2)
                    (check (hash-get pd "last_backoff_ms") => 500)
                    (check (hash-get pd "next_eligible_ms") => 1800)))

                ;; Partition heals! Tick 4 (t=1900 >= 1800): D automatically recovers, admits c4, resets backoff=0
                (set-box! d-healed-box #t)
                (let-values (((ok4 r4) (trace-jit-anti-entropy-tick! sup now-ms: 1900)))
                  (check ok4 => #t)
                  (check (hash-get r4 "peers_due") => 3)
                  (check (hash-get r4 "peers_healthy") => 3)
                  (check (hash-get r4 "peers_failed") => 0)
                  (check (hash-get r4 "admitted") => 1)
                  (check (hash-get r4 "self_heals_this_tick") => 1)
                  (check (hash-length (epistemic-trace-jit-active jit-c)) => 4))

                ;; Read-only HTTP status route reports exact supervisor & self-heal telemetry
                (let-values (((c503 _ct0 _b0)
                              (dispatch-trace-jit-gossip-wire-route
                                "GET" "/v1/emmu/gossip/trace-jit/reconcile/status" "")))
                  (check c503 => 503))
                (let-values (((c200 _ct1 body1)
                              (dispatch-trace-jit-gossip-wire-route
                                "GET" "/v1/emmu/gossip/trace-jit/reconcile/status" ""
                                reconcile-status-fn: (lambda () (trace-jit-anti-entropy-status sup)))))
                  (check c200 => 200)
                  (let* ((parsed (tl-parse-json body1))
                         (pd     (%find-peer-status (hash-get parsed "peers") "127.0.0.1" port-d)))
                    (check (hash-get parsed "ok") => #t)
                    (check (hash-get parsed "ticks_run") => 4)
                    (check (hash-get parsed "total_admitted") => 4)
                    (check (hash-get parsed "total_errors") => 2)
                    (check (hash-get parsed "total_self_heals") => 1)
                    (check (hash-get parsed "total_skipped_backoff") => 1)
                    (check (hash-get pd "consecutive_failures") => 0)
                    (check (hash-get pd "last_backoff_ms") => 0)
                    (check (hash-get pd "total_self_heals") => 1)))

                ;; Post-compaction zero-prefix relocatable hits across all 4 converged cartridges
                (for-each
                  (lambda (am)
                    (let* ((anc (car am))
                           (mac (cdr am))
                           (ctx (u32vector-append (u32vector 9901 9902 9903) anc))
                           (hit (trace-jit-propose-macro-draft jit-c ctx max-len: 10)))
                      (check (u32vector? hit) => #t)
                      (check (equal? hit mac) => #t)))
                  (list (cons a1 m1) (cons a2 m2) (cons a3 m3) (cons a4 m4)))))
            (finally
              (stop-byte-framed-loopback-server! srv-d)
              (stop-byte-framed-loopback-server! srv-b)
              (stop-byzantine-gossip-peer-listener! lst-a))))))))

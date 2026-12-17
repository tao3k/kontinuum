;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 3-Peer Concurrent Loopback TCP Partition-Recovery E2E Test for
;;; Byzantine Relocatable Epistemic Trace-JIT Mesh Reconciliation
;;; (`server/http-plane/byzantine-gossip-peer-client.ss` + `trace-jit-gossip-wire.ss`):
;;;   - Peer A (Honest producer): exports 2 promoted <= 256B cartridges (`>= 8` hits).
;;;   - Peer B (Byzantine mixed peer): exports 6 distinct poison frames (bad CRC32C,
;;;     bad wire_version, oversized > 256B, forged FNV-63 seal, wrong model_digest,
;;;     insufficient k-anonymity) + 1 duplicate of Peer A + 1 valid distinct cartridge.
;;;   - Peer D (Partitioned / failing peer): responds HTTP 500 to simulate partition.
;;;   - Consumer C (Recovering node): runs `byzantine-gossip-peer-reconcile-trace-jit-ring!`
;;;     concurrently across `[Peer A, Peer B, Peer D]`, proving:
;;;       1. Exact convergence to the 3 honest cartridges with ZERO poison pollution.
;;;       2. Explicit peer-error accounting (`peers_failed == 1`, zero silent swallowing).
;;;       3. Cross-peer replay deduplication + bounded replay window + idempotent 2nd pass.
;;;       4. Post-compaction zero-prefix relocatable hits on all 3 converged cartridges
;;;          across 5x deterministic repeatability runs.

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/server/wire/http-framing
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export trace-jit-byzantine-partition-recovery-test)

(def trace-jit-byzantine-partition-recovery-test
  (test-suite "3-Peer Concurrent TCP Byzantine Trace-JIT Partition-Recovery E2E"

    (test-case "1. Concurrent Mixed Honest/Byzantine/Failing Peer Ring Recovery & 5x Determinism"
      (let* ((model-fp #x77CC44229911)
             (other-fp #x112233445566)
             (a1       (u32vector 101 102 103 104 105 106))
             (m1       (u32vector 201 202 203 204 205 206 207 208 209 210))
             (a2       (u32vector 301 302 303 304 305 306))
             (m2       (u32vector 401 402 403 404 405 406 407 408 409 410))
             (a3       (u32vector 501 502 503 504 505 506))
             (m3       (u32vector 601 602 603 604 605 606 607 608 609 610))
             ;; Peer A: honest listener with 2 promoted cartridges
             (jit-a    (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
             (rw-a     (create-trace-jit-replay-window 64))
             (lst-a    (start-byzantine-gossip-peer-listener!
                         trace-jit-opt: jit-a
                         trace-jit-replay-window-opt: rw-a
                         port: 0))
             (port-a   (byzantine-gossip-peer-listener-port lst-a)))
        ;; Warm 2 honest cartridges on Peer A (`>= 8` distinct sessions)
        (do ((i 0 (fx+ i 1))) ((fx>= i 8))
          (trace-jit-record-verified-span! jit-a a1 m1 session-id: i)
          (trace-jit-record-verified-span! jit-a a2 m2 session-id: i))

        ;; Build Peer B's mixed Byzantine + honest payload
        (let* ((cart-a1  (hash-get (epistemic-trace-jit-active jit-a) (trace-jit-anchor-hash a1 6)))
               (u8-a1    (trace-jit-encode-gossip-frame model-fp cart-a1))
               (env-dup  (trace-jit-gossip-frame->wire-hash model-fp u8-a1))
               ;; Valid distinct cartridge #3
               (jit-bsrc (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
               (_warm-b  (do ((i 0 (fx+ i 1))) ((fx>= i 8))
                           (trace-jit-record-verified-span! jit-bsrc a3 m3 session-id: i)))
               (cart-b3  (hash-get (epistemic-trace-jit-active jit-bsrc) (trace-jit-anchor-hash a3 6)))
               (u8-b3    (trace-jit-encode-gossip-frame model-fp cart-b3))
               (env-b3   (trace-jit-gossip-frame->wire-hash model-fp u8-b3))
               ;; 6 Red-Team poison envelopes:
               (env-bad-crc (let ((h (hash-copy env-b3)))
                              (hash-put! h "frame_crc32c" (+ (hash-get h "frame_crc32c") 7))
                              h))
               (env-bad-ver (let ((h (hash-copy env-b3)))
                              (hash-put! h "wire_version" 9)
                              h))
               (env-oversz  (hash ("wire_version" 1)
                                  ("model_digest" model-fp)
                                  ("frame_bytes"  264)
                                  ("frame_hex"    (make-string 528 #\b))
                                  ("frame_crc32c" 99999)))
               (env-forged  (let ((f (u8vector-copy u8-b3)))
                              (u8vector-set! f 30 (bitwise-xor (u8vector-ref f 30) #xAA))
                              (trace-jit-gossip-frame->wire-hash model-fp f)))
               (env-wrongfp (let* ((oc (make-trace-cartridge
                                         (trace-jit-anchor-hash (u32vector 911 912 913 914 915 916) 6)
                                         m3 8 8 0 0 #f #f))
                                   (ou (trace-jit-encode-gossip-frame other-fp oc)))
                              (trace-jit-gossip-frame->wire-hash other-fp ou)))
               (env-lowk    (let* ((lc (make-trace-cartridge
                                         (trace-jit-anchor-hash (u32vector 921 922 923 924 925 926) 6)
                                         m3 2 2 0 0 #f #f))
                                   (lu (trace-jit-encode-gossip-frame model-fp lc)))
                              (trace-jit-gossip-frame->wire-hash model-fp lu)))
               (byz-payload (tl-to-json
                              (hash ("ok" #t)
                                    ("wire_version" 1)
                                    ("model_digest" model-fp)
                                    ("frame_count"  8)
                                    ("envelopes"    (list env-bad-crc env-bad-ver env-oversz
                                                          env-forged env-wrongfp env-lowk
                                                          env-dup env-b3)))))
               (srv-b       (start-byte-framed-loopback-server!
                              (lambda (method path _body)
                                (if (and (string=? method "GET")
                                         (string=? path "/v1/emmu/gossip/trace-jit/export"))
                                  (values 200 "application/json" byz-payload)
                                  (make-http-error-response 404 'not-found)))
                              0))
               (port-b      (vector-ref srv-b 1))
               ;; Peer D: partitioned / failing HTTP 500 server
               (srv-d       (start-byte-framed-loopback-server!
                              (lambda (_method _path _body)
                                (values 500 "application/json" "{\"ok\":false,\"error\":\"partitioned\"}"))
                              0))
               (port-d      (vector-ref srv-d 1))
               (ring        (list (cons "127.0.0.1" port-a)
                                  (cons "127.0.0.1" port-b)
                                  (cons "127.0.0.1" port-d))))
          (unwind-protect
            ;; 5x deterministic repeatability across fresh recovering consumers
            (do ((run 0 (fx+ run 1))) ((fx>= run 5))
              (let ((jit-c (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
                    (rw-c  (create-trace-jit-replay-window 32)))
                ;; Pass 1: Concurrent partition-recovery pull from [Peer A, Peer B, Peer D]
                (let-values (((all-ok? rep1)
                              (byzantine-gossip-peer-reconcile-trace-jit-ring!
                                ring trace-jit-opt: jit-c replay-window-opt: rw-c)))
                  (check all-ok? => #f) ;; Peer D failed -> explicitly surfaced!
                  (check (hash-get rep1 "peers_total") => 3)
                  (check (hash-get rep1 "peers_healthy") => 2)
                  (check (hash-get rep1 "peers_failed") => 1)
                  (check (length (hash-get rep1 "peer_errors")) => 1)
                  (check (hash-get (car (hash-get rep1 "peer_errors")) "port") => port-d)
                  (check (hash-get (car (hash-get rep1 "peer_errors")) "http_status") => 500)
                  (check (hash-get rep1 "admitted") => 3)
                  (check (hash-get rep1 "replays") => 1)
                  (check (hash-get rep1 "malformed") => 3)
                  (check (hash-get rep1 "rejected") => 3)
                  (check (hash-length (epistemic-trace-jit-active jit-c)) => 3)
                  (check (<= (hash-length (trace-jit-replay-window-seen rw-c)) 32) => #t))

                ;; Pass 2: Idempotent re-sync yields 0 new admissions & 4 replays
                (let-values (((all-ok2? rep2)
                              (byzantine-gossip-peer-reconcile-trace-jit-ring!
                                ring trace-jit-opt: jit-c replay-window-opt: rw-c)))
                  (check all-ok2? => #f)
                  (check (hash-get rep2 "admitted") => 0)
                  (check (hash-get rep2 "replays") => 4)
                  (check (hash-length (epistemic-trace-jit-active jit-c)) => 3))

                ;; Post-compaction zero-prefix relocatable hit on all 3 converged cartridges!
                (for-each
                  (lambda (pair)
                    (let* ((anc (car pair))
                           (exp (cdr pair))
                           (hit (trace-jit-propose-macro-draft jit-c anc max-len: 10)))
                      (check (u32vector? hit) => #t)
                      (check (equal? hit exp) => #t)))
                  (list (cons a1 m1) (cons a2 m2) (cons a3 m3)))))
            (begin
              (stop-byte-framed-loopback-server! srv-d)
              (stop-byte-framed-loopback-server! srv-b)
              (stop-byzantine-gossip-peer-listener! lst-a))))))))

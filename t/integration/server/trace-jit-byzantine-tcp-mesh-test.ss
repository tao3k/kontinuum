;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dual-Node Loopback TCP E2E Test for Relocatable Epistemic Trace-JIT Gossip
;;; (`server/http-plane/trace-jit-gossip-wire.ss` + `byzantine-gossip-peer-client.ss`
;;;  + `server/scheduler-plane/features/speculative-cascade/spec-wave-cascade.ss`):
;;;   1) Live `spec-cascade-record-committed!` warms a `<= 256 B` cartridge on Node A.
;;;   2) Red-Team adversarial frames over live loopback TCP (corrupted CRC32C,
;;;      bad wire version, oversized > 256B, forged FNV-63 seal, wrong model_digest,
;;;      low k-anonymity, quarantined tenant) are strictly rejected fail-closed
;;;      (400 / 403 / 422) without mutating Node B's active table.
;;;   3) Valid push over live TCP admits on Node B (200) + replay returns 409.
;;;   4) Remote pull-sync over live TCP into fresh Node C yields 100% relocatable
;;;      post-compaction (zero-prefix, zero KV splice) hit across 5x deterministic runs.

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade
        :tao3k/kontinuum/server/http-plane/trace-jit-gossip-wire
        :tao3k/kontinuum/server/http-plane/byzantine-gossip-peer-client
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export trace-jit-byzantine-tcp-mesh-test)

(def (%u32->s32-concat prefix anchor macro)
  (let* ((np (u32vector-length prefix))
         (na (u32vector-length anchor))
         (nm (u32vector-length macro))
         (out (make-s32vector (fx+ np na nm) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i np)) (s32vector-set! out i (u32vector-ref prefix i)))
    (do ((i 0 (fx+ i 1))) ((fx>= i na)) (s32vector-set! out (fx+ np i) (u32vector-ref anchor i)))
    (do ((i 0 (fx+ i 1))) ((fx>= i nm)) (s32vector-set! out (fx+ np na i) (u32vector-ref macro i)))
    out))

(def trace-jit-byzantine-tcp-mesh-test
  (test-suite "Dual-Node Loopback TCP Epistemic Trace-JIT Byzantine Gossip Mesh E2E"

    (test-case "1. Live TCP Red-Team Fail-Closed Gates, Replay 409 & Post-Compaction 5x Repeatability"
      (reset-spec-memo-index!)
      (reset-trace-jit-gossip-wire-default-replay!)
      (let* ((model-fp #x55AA12345678)
             (other-fp #x99EE87654321)
             (anchor   (u32vector 701 702 703 704 705 706))
             (macro    (u32vector 811 812 813 814 815 816 817 818 819 820 821 822))
             (hist-1   (%u32->s32-concat (u32vector) anchor macro))
             (hist-2   (%u32->s32-concat (u32vector) anchor macro))
             ;; Node A uses live `spec-wave-cascade` + dedicated peer listener
             ;; Node B and Node C have completely isolated `epistemic-trace-jit` + replay windows
             (jit-a    (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
             (jit-b    (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
             (jit-c    (create-epistemic-trace-jit model-fingerprint: model-fp anchor-window: 6 promote-hits: 2))
             (rw-a     (create-trace-jit-replay-window 128))
             (rw-b     (create-trace-jit-replay-window 128))
             (rw-c     (create-trace-jit-replay-window 128))
             (lst-a    (start-byzantine-gossip-peer-listener!
                         trace-jit-opt: jit-a
                         trace-jit-replay-window-opt: rw-a
                         port: 0))
             (lst-b    (start-byzantine-gossip-peer-listener!
                         trace-jit-opt: jit-b
                         trace-jit-replay-window-opt: rw-b
                         firewall-quarantined?-fn: (lambda (t) (= t 99))
                         port: 0))
             (port-a   (byzantine-gossip-peer-listener-port lst-a))
             (port-b   (byzantine-gossip-peer-listener-port lst-b)))
        (unwind-protect
          (begin
            ;; Warm cartridge in live `spec-wave-cascade` AND on Node A's listener JIT
            ;; (`>= 8` verified observations to satisfy `KernelHardwareEnvelope.min-k-anonymity`)
            (do ((i 0 (fx+ i 1))) ((fx>= i 8))
              (spec-cascade-record-committed! model-fp 1 hist-1 (s32vector-length hist-1) session-id: i)
              (trace-jit-record-verified-span! jit-a anchor macro session-id: i))

            (let ((frame-u8 (spec-cascade-export-trace-gossip model-fp anchor)))
              (check (u8vector? frame-u8) => #t)
              (check (<= (u8vector-length frame-u8) 256) => #t)

              ;; --- Red-Team 1: Corrupted CRC32C over live TCP -> HTTP 400 ---
              (let ((bad-crc (trace-jit-gossip-frame->wire-hash model-fp frame-u8)))
                (hash-put! bad-crc "frame_crc32c" (+ (hash-get bad-crc "frame_crc32c") 1))
                (let-values (((code parsed _raw)
                              (byzantine-gossip-http-exchange
                                "127.0.0.1" port-b "POST" "/v1/emmu/gossip/trace-jit/admit"
                                body: (tl-to-json (hash ("tenant_domain" 1) ("envelope" bad-crc))))))
                  (check code => 400)
                  (check (hash-get parsed "admitted") => #f)
                  (check (hash-get parsed "status") => "wire-crc32c-mismatch")
                  (check (hash-length (epistemic-trace-jit-active jit-b)) => 0)))

              ;; --- Red-Team 2: Bad wire_version over live TCP -> HTTP 400 ---
              (let ((bad-ver (trace-jit-gossip-frame->wire-hash model-fp frame-u8)))
                (hash-put! bad-ver "wire_version" 2)
                (let-values (((code parsed _raw)
                              (byzantine-gossip-http-exchange
                                "127.0.0.1" port-b "POST" "/v1/emmu/gossip/trace-jit/admit"
                                body: (tl-to-json (hash ("tenant_domain" 1) ("envelope" bad-ver))))))
                  (check code => 400)
                  (check (hash-get parsed "status") => "wire-version-unsupported")
                  (check (hash-length (epistemic-trace-jit-active jit-b)) => 0)))

              ;; --- Red-Team 3: Oversized > 256 B frame over live TCP -> HTTP 400 ---
              (let ((big-env (hash ("wire_version" 1)
                                   ("model_digest" model-fp)
                                   ("frame_bytes" 260)
                                   ("frame_hex" (make-string 520 #\a))
                                   ("frame_crc32c" 12345))))
                (let-values (((code parsed _raw)
                              (byzantine-gossip-http-exchange
                                "127.0.0.1" port-b "POST" "/v1/emmu/gossip/trace-jit/admit"
                                body: (tl-to-json (hash ("tenant_domain" 1) ("envelope" big-env))))))
                  (check code => 400)
                  (check (hash-get parsed "status") => "wire-frame-size-exceeds-256b")
                  (check (hash-length (epistemic-trace-jit-active jit-b)) => 0)))

              ;; --- Red-Team 4: Forged FNV-63 seal (valid wire CRC32C!) -> HTTP 422 ---
              (let ((forged (u8vector-copy frame-u8)))
                (u8vector-set! forged 30 (bitwise-xor (u8vector-ref forged 30) #xFF))
                (let-values (((code parsed _raw)
                              (byzantine-gossip-peer-push-trace-jit-frame!
                                "127.0.0.1" port-b model-fp forged)))
                  (check code => 422)
                  (check (hash-get parsed "admitted") => #f)
                  (check (hash-get parsed "status") => "seal-integrity-mismatch")
                  (check (hash-length (epistemic-trace-jit-active jit-b)) => 0)))

              ;; --- Red-Team 5: Wrong model_digest (valid seal for other model) -> HTTP 422 ---
              (let* ((other-cart (make-trace-cartridge
                                   (trace-jit-anchor-hash anchor 6) macro 3 3 0 0 #f #f))
                     (other-u8   (trace-jit-encode-gossip-frame other-fp other-cart)))
                (let-values (((code parsed _raw)
                              (byzantine-gossip-peer-push-trace-jit-frame!
                                "127.0.0.1" port-b other-fp other-u8)))
                  (check code => 422)
                  (check (hash-get parsed "admitted") => #f)
                  (check (hash-get parsed "status") => "model-fingerprint-mismatch")
                  (check (hash-length (epistemic-trace-jit-active jit-b)) => 0)))

              ;; --- Red-Team 6: Insufficient k-anonymity (< min_k) -> HTTP 422 ---
              (let* ((lowk-cart (make-trace-cartridge
                                  (trace-jit-anchor-hash anchor 6) macro 1 1 0 0 #f #f))
                     (lowk-u8   (trace-jit-encode-gossip-frame model-fp lowk-cart)))
                (let-values (((code parsed _raw)
                              (byzantine-gossip-peer-push-trace-jit-frame!
                                "127.0.0.1" port-b model-fp lowk-u8)))
                  (check code => 422)
                  (check (hash-get parsed "admitted") => #f)
                  (check (hash-get parsed "status") => "insufficient-k-anonymity")
                  (check (hash-length (epistemic-trace-jit-active jit-b)) => 0)))

              ;; --- Red-Team 7: Quarantined tenant firewall -> HTTP 403 ---
              (let-values (((code parsed _raw)
                            (byzantine-gossip-peer-push-trace-jit-frame!
                              "127.0.0.1" port-b model-fp frame-u8 tenant-domain: 99)))
                (check code => 403)
                (check (hash-get parsed "error") => "tenant-firewall-quarantined")
                (check (hash-length (epistemic-trace-jit-active jit-b)) => 0))

              ;; --- Blue-Team 1: Valid <= 256B push over live TCP -> HTTP 200 ---
              (let-values (((code parsed _raw)
                            (byzantine-gossip-peer-push-trace-jit-frame!
                              "127.0.0.1" port-b model-fp frame-u8)))
                (check code => 200)
                (check (hash-get parsed "admitted") => #t)
                (check (hash-get parsed "status") => "admitted")
                (check (hash-length (epistemic-trace-jit-active jit-b)) => 1))

              ;; --- Blue-Team 2: Replay of exact same frame over TCP -> HTTP 409 ---
              (let-values (((code parsed _raw)
                            (byzantine-gossip-peer-push-trace-jit-frame!
                              "127.0.0.1" port-b model-fp frame-u8)))
                (check code => 409)
                (check (hash-get parsed "admitted") => #f)
                (check (hash-get parsed "status") => "replay-duplicate")
                (check (hash-length (epistemic-trace-jit-active jit-b)) => 1)))

            ;; --- Blue-Team 3: Remote pull-sync from Node A over live TCP into fresh Node C ---
            (let-values (((ok? code rep)
                          (byzantine-gossip-peer-sync-trace-jit-from-remote!
                            "127.0.0.1" port-a
                            trace-jit-opt: jit-c
                            replay-window-opt: rw-c)))
              (check ok? => #t)
              (check code => 200)
              (check (hash-get rep "admitted") => 1)
              (check (hash-get rep "rejected") => 0)
              (check (hash-get rep "malformed") => 0)
              ;; Re-pulling immediately triggers replay dedup (idempotent)
              (let-values (((ok2? code2 rep2)
                            (byzantine-gossip-peer-sync-trace-jit-from-remote!
                              "127.0.0.1" port-a
                              trace-jit-opt: jit-c
                              replay-window-opt: rw-c)))
                (check ok2? => #t)
                (check code2 => 200)
                (check (hash-get rep2 "admitted") => 0)
                (check (hash-get rep2 "replays") => 1)))

            ;; --- Blue-Team 4: Post-compaction zero-prefix relocatable hit across 5x deterministic runs ---
            (do ((iter 0 (fx+ iter 1))) ((fx>= iter 5))
              (let ((draft-b (trace-jit-propose-macro-draft jit-b anchor max-len: 12))
                    (draft-c (trace-jit-propose-macro-draft jit-c anchor max-len: 12)))
                (check (u32vector? draft-b) => #t)
                (check (u32vector? draft-c) => #t)
                (check (equal? draft-b macro) => #t)
                (check (equal? draft-c macro) => #t))))
          (begin
            (stop-byzantine-gossip-peer-listener! lst-a)
            (stop-byzantine-gossip-peer-listener! lst-b)
            (reset-spec-memo-index!)
            (reset-trace-jit-gossip-wire-default-replay!)))))))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gate-2 Live Loopback TCP/HTTP1.1 + Real POSIX SIGHUP Zero-Downtime Policy
;;; Hot-Reload (429 -> 200) + FIPS 180-4 SHA-256 Hash-Chained Audit Trail +
;;; Atomic `.1` Rotation Continuity + Red-Team 1-Bit Tamper Detection (422) +
;;; 8-Thread Actor-Fanout Concurrent Chain Integrity Integration Test for ADR-0136:
;;;   `Runtime.emmu +audit-chain-policy-reload`.

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(export emmu-audit-chain-policy-reload-test)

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
        (let* ((raw  (%read-port-all-str p))
               (sep  (%str-find raw "\r\n\r\n" 0))
               (hdr  (if sep (substring raw 0 sep) raw))
               (bstr (if sep (substring raw (+ sep 4) (string-length raw)) ""))
               (eol  (or (%str-find hdr "\r\n" 0) (string-length hdr)))
               (st   (%parse-status (substring hdr 0 eol))))
          (values st hdr bstr)))
      (with-catch (lambda (_) #f) (lambda () (close-port p))))))

(def (%clean-dir! dir)
  (when (file-exists? dir)
    (with-catch
      (lambda (_) #f)
      (lambda ()
        (for-each
          (lambda (f)
            (with-catch (lambda (_) #f)
              (lambda () (delete-file (string-append dir "/" f)))))
          (directory-files (list path: dir ignore-hidden: #f)))))))

(def (%make-live-gw)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-acpr" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-acpr" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (%flip-one-char-in-file! path target-str replacement-str)
  (let* ((raw (call-with-input-file path
                (lambda (p) (read-line p #f))))
         (pos (%str-find raw target-str 0)))
    (unless pos
      (error "tamper target not found" path target-str))
    (let ((patched (string-append
                     (substring raw 0 pos)
                     replacement-str
                     (substring raw (+ pos (string-length target-str)) (string-length raw)))))
      (call-with-output-file [path: path create: 'maybe truncate: #t]
        (lambda (p)
          (display patched p)
          (force-output p)))
      raw)))

(def emmu-audit-chain-policy-reload-test
  (test-suite "ADR-0136 EMMU FIPS 180-4 SHA-256 Hash-Chained Audit & SIGHUP Zero-Downtime Policy Hot-Reload"

    (test-case "Plane-1 caps=31, POSIX sigaction self-SIGHUP monotone counter & restore"
      (check (audit-chain-policy-reload-caps) => 31)
      (check (emmu-has-audit-chain-policy-reload?) => #t)
      (reset-emmu-sighup-count!)
      (check (poll-emmu-sighup-count) => 0)
      (check (install-emmu-sighup-handler!) => #t)
      (unwind-protect
        (begin
          (check (raise-emmu-sighup-self!) => #t)
          (check (poll-emmu-sighup-count) => 1)
          (check (raise-emmu-sighup-self!) => #t)
          (check (poll-emmu-sighup-count) => 2)
          (reset-emmu-sighup-count!)
          (check (poll-emmu-sighup-count) => 0))
        (restore-emmu-sighup-handler!)))

    (test-case "Live Loopback TCP/HTTP1.1 zero-downtime hot-reload (429->200), POSIX SIGHUP, .1 rotation & red-team 1-bit tamper 422"
      (let* ((dir  (string-append "/tmp/kont-adr0136-live-" (number->string (##os-getpid))))
             (gw   (%make-live-gw))
             (srv  #f))
        (%clean-dir! dir)
        (reset-emmu-session-telemetry!)
        (reset-emmu-durable-checkpoint-serving! store-dir: dir)
        (reset-emmu-observability-quota-serving!
          max-sessions: 1
          max-bytes: (* 64 1024 1024)
          max-tokens: 16384)
        (reset-emmu-audit-policy-serving!
          audit-dir: dir
          policy-epoch: 1
          max-sessions: 1
          max-bytes: (* 64 1024 1024)
          max-tokens: 16384
          max-audit-bytes: 4096)
        (acquire-emmu-graceful-drain-serving! dir)
        (unwind-protect
          (begin
            (set! srv (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
            (let ((port (unified-serving-http-listener-port srv)))
              ;; 1. F12 zero-tenant guard on mutating routes -> 403
              (let-values (((st _h _b)
                            (%tcp-roundtrip port "POST" "/v1/emmu/audit/append"
                                            "{\"tenant_domain\":0,\"detail\":\"bad\"}")))
                (check st => 403))
              (let-values (((st _h _b)
                            (%tcp-roundtrip port "POST" "/v1/emmu/policy/reload"
                                            "{\"tenant_domain\":0,\"policy_epoch\":2}")))
                (check st => 403))

              ;; 2. Tenant 4201 hits quota cap (1st=200, 2nd=429)
              (let-values (((st1 _h1 b1)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":4201,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check st1 => 200)
                (check (hash-get (tl-parse-json b1) "admitted") => #t))
              (let-values (((st2 _h2 b2)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":4201,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check st2 => 429)
                (check (hash-get (tl-parse-json b2) "status") => "reject-sessions"))

              ;; 3. Fail-closed stale epoch (409) & zero limits (400) preserve active policy
              (let-values (((st-stale _hs bs)
                            (%tcp-roundtrip port "POST" "/v1/emmu/policy/reload"
                                            "{\"tenant_domain\":4201,\"policy_epoch\":1,\"max_sessions\":5}")))
                (check st-stale => 409)
                (let ((j (tl-parse-json bs)))
                  (check (hash-get j "applied") => #f)
                  (check (hash-get j "status") => "stale-epoch")
                  (check (hash-get j "max_sessions") => 1)))
              (let-values (((st-bad _hb bb)
                            (%tcp-roundtrip port "POST" "/v1/emmu/policy/reload"
                                            "{\"tenant_domain\":4201,\"policy_epoch\":2,\"max_sessions\":0}")))
                (check st-bad => 400)
                (let ((j (tl-parse-json bb)))
                  (check (hash-get j "applied") => #f)
                  (check (hash-get j "status") => "invalid-limits")
                  (check (hash-get j "max_sessions") => 1)))

              ;; 4. Valid zero-downtime hot-reload (epoch 1 -> 2, max_sessions 1 -> 3)
              (let-values (((st-ok _ho bo)
                            (%tcp-roundtrip port "POST" "/v1/emmu/policy/reload"
                                            "{\"tenant_domain\":4201,\"policy_epoch\":2,\"max_sessions\":3,\"detail\":\"scale-up-sessions\"}")))
                (check st-ok => 200)
                (let ((j (tl-parse-json bo)))
                  (check (hash-get j "applied") => #t)
                  (check (hash-get j "policy_epoch") => 2)
                  (check (hash-get j "max_sessions") => 3)))

              ;; 5. Immediately admit 2nd session for tenant 4201 -> NOW 200 OK (zero restart!)
              (let-values (((st-admit _ha ba)
                            (%tcp-roundtrip port "POST" "/v1/emmu/sessions/quota/admit"
                                            "{\"tenant_domain\":4201,\"req_sessions\":1,\"req_bytes\":4096,\"req_tokens\":128}")))
                (check st-admit => 200)
                (let ((j (tl-parse-json ba)))
                  (check (hash-get j "admitted") => #t)
                  (check (hash-get j "active_sessions") => 2)
                  (check (hash-get j "max_sessions") => 3)))

              ;; 6. Real POSIX raise(SIGHUP) zero-downtime hot-reload (epoch 2 -> 3, max_audit_bytes -> 900)
              (let-values (((st-hup _hh bh)
                            (%tcp-roundtrip port "POST" "/v1/emmu/policy/reload"
                                            "{\"tenant_domain\":4201,\"trigger_sighup\":true,\"max_sessions\":6,\"max_audit_bytes\":900}")))
                (check st-hup => 200)
                (let ((j (tl-parse-json bh)))
                  (check (hash-get j "applied") => #t)
                  (check (hash-get j "sighup_triggered") => #t)
                  (check (>= (hash-get j "sighup_count") 1) => #t)
                  (check (hash-get j "policy_epoch") => 3)
                  (check (hash-get j "max_sessions") => 6)
                  (check (hash-get j "max_audit_bytes") => 900)))

              ;; 7. Append entries to trigger atomic `.1` rotation & verify full cross-file chain
              (let loop ((i 1))
                (when (<= i 6)
                  (let-values (((st-ap _hap bap)
                                (%tcp-roundtrip port "POST" "/v1/emmu/audit/append"
                                                (string-append
                                                  "{\"tenant_domain\":4201,\"event_kind\":\"operator-note\",\"detail\":\"rot-marker-"
                                                  (number->string i) "\"}"))))
                    (check st-ap => 200)
                    (check (= (string-length (hash-get (tl-parse-json bap) "entry_hash")) 64) => #t))
                  (loop (+ i 1))))

              (let-values (((st-tel _ht bt)
                            (%tcp-roundtrip port "GET" "/v1/emmu/policy/telemetry")))
                (check st-tel => 200)
                (let ((jt (tl-parse-json bt)))
                  (check (hash-get jt "hardware_acpr_caps") => 31)
                  (check (hash-get jt "policy_epoch") => 3)
                  (check (>= (hash-get jt "rotations_total") 1) => #t)
                  (check (>= (hash-get jt "entries_total") 10) => #t)))

              (check (file-exists? (path-expand "emmu-audit.jsonl.1" dir)) => #t)
              (check (file-exists? (path-expand "emmu-audit.jsonl" dir)) => #t)

              ;; Online verification across `.1` + active JSONL -> 200 OK
              (let-values (((st-v1 _hv1 bv1)
                            (%tcp-roundtrip port "GET" "/v1/emmu/audit/verify")))
                (check st-v1 => 200)
                (let ((jv (tl-parse-json bv1)))
                  (check (hash-get jv "valid") => #t)
                  (check (hash-get jv "status") => "ok")
                  (check (>= (hash-get jv "entries_verified") 2) => #t)))

              ;; 8. Red-Team 1-bit tamper on disk -> FAIL CLOSED HTTP 422!
              (let* ((active-p (path-expand "emmu-audit.jsonl" dir))
                     (orig     (%flip-one-char-in-file! active-p "rot-marker-6" "rot-marker-X")))
                (unwind-protect
                  (let-values (((st-v2 _hv2 bv2)
                                (%tcp-roundtrip port "GET" "/v1/emmu/audit/verify")))
                    (check st-v2 => 422)
                    (let ((jv (tl-parse-json bv2)))
                      (check (hash-get jv "valid") => #f)
                      (check (hash-get jv "status") => "hash-tamper")
                      (check (> (hash-get jv "failed_seq") 0) => #t)))
                  (call-with-output-file [path: active-p create: 'maybe truncate: #t]
                    (lambda (p) (display orig p) (force-output p)))))

              ;; Restored file verifies 200 OK again
              (let-values (((st-v3 _hv3 bv3)
                            (%tcp-roundtrip port "GET" "/v1/emmu/audit/verify")))
                (check st-v3 => 200)
                (check (hash-get (tl-parse-json bv3) "valid") => #t))))
          (begin
            (when srv (stop-unified-serving-http-listener! srv))
            (reset-emmu-graceful-drain-serving!)
            (restore-emmu-sighup-handler!)
            (%clean-dir! dir)))))

    (test-case "Actor-Fanout 8-thread concurrent audit append preserves unbroken 32-entry SHA-256 chain"
      (let* ((dir  (string-append "/tmp/kont-adr0136-fanout-" (number->string (##os-getpid))))
             (ctrl (begin (%clean-dir! dir)
                          (make-audit-chain-policy-controller dir max-audit-bytes: (* 1024 1024)))))
        (unwind-protect
          (let ((threads
                  (let mk ((tid 0) (acc '()))
                    (if (>= tid 8)
                      (reverse acc)
                      (mk (+ tid 1)
                          (cons (spawn
                                  (lambda ()
                                    (let lp ((k 0))
                                      (when (< k 4)
                                        (append-emmu-audit-entry!
                                          ctrl (+ 5000 tid) 'quota-admit 200
                                          (string-append "fanout-t" (number->string tid) "-k" (number->string k)))
                                        (lp (+ k 1))))))
                                acc))))))
            (for-each thread-join! threads)
            (let ((tel (audit-chain-policy-telemetry ctrl))
                  (ver (verify-emmu-audit-chain ctrl)))
              (check (cdr (assq 'entries-total tel)) => 32)
              (check (cdr (assq 'last-seq tel)) => 32)
              (check (cdr (assq 'valid? ver)) => #t)
              (check (cdr (assq 'http-status ver)) => 200)
              (check (cdr (assq 'entries-verified ver)) => 32)))
          (%clean-dir! dir))))))

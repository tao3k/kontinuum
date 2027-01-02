;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0136:
;;;   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
;;;   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload.

(import :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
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
                    12 8 42 "pol-acpr-bench" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-acpr-bench" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (main . _args)
  (let* ((dir  (string-append "/tmp/kont-adr0136-bench-" (number->string (##os-getpid))))
         (ctrl (begin (%clean-dir! dir)
                      (make-audit-chain-policy-controller dir max-audit-bytes: (* 16 1024 1024))))
         (qctrl (make-observability-quota-controller)))
    (unwind-protect
      (begin
        ;; [0] Hash-chained audit append (500 entries with disk persistence + FIPS SHA-256)
        (let* ((n-app 500)
               (t0    (%now-us)))
          (let lp ((i 0))
            (when (< i n-app)
              (append-emmu-audit-entry! ctrl 7701 'quota-admit 200 "bench-audit-entry")
              (lp (+ i 1))))
          (let* ((dt (max 1 (- (%now-us) t0)))
                 (us (/ (* dt 1.0) n-app)))
            (displayln "[0] FIPS 180-4 SHA-256 Hash-Chained Append (" n-app "x): "
                       us " us/entry (caps=" (audit-chain-policy-reload-caps) ")")))

        ;; [1] Full 500-entry chain verification across disk JSONL
        (let* ((t0  (%now-us))
               (ver (verify-emmu-audit-chain ctrl))
               (dt  (max 1 (- (%now-us) t0)))
               (cnt (cdr (assq 'entries-verified ver))))
          (displayln "[1] Full 500-Entry SHA-256 Chain Verification: "
                     (/ dt 1000.0) " ms (" (/ (* dt 1.0) cnt) " us/entry, valid="
                     (cdr (assq 'valid? ver)) ")"))

        ;; [2] Zero-downtime monotone policy reload (1000 reloads updating live quota controller)
        (let* ((n-rel 1000)
               (t0    (%now-us)))
          (let lp ((i 0))
            (when (< i n-rel)
              (apply-emmu-policy-reload!
                ctrl 7701 (+ 2 i) (+ 4 (modulo i 8)) (* 64 1024 1024) 16384 (* 16 1024 1024)
                quota-ctrl: qctrl detail: "bench-reload")
              (lp (+ i 1))))
          (let* ((dt (max 1 (- (%now-us) t0)))
                 (us (/ (* dt 1.0) n-rel)))
            (displayln "[2] Zero-Downtime Policy Hot-Reload + Audit (" n-rel "x): "
                       us " us/reload (epoch=" (AuditChainPolicyController-policy-epoch ctrl) ")")))

        ;; [3] Live Loopback TCP/HTTP1.1 Real POSIX SIGHUP Hot-Reload roundtrip
        (let* ((dir2 (string-append dir "-tcp"))
               (gw   (%make-live-gw))
               (srv  #f))
          (%clean-dir! dir2)
          (reset-emmu-observability-quota-serving! max-sessions: 2)
          (reset-emmu-audit-policy-serving! audit-dir: dir2 policy-epoch: 1 max-sessions: 2)
          (unwind-protect
            (begin
              (set! srv (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
              (let* ((port (unified-serving-http-listener-port srv))
                     (t0   (%now-us)))
                (let-values (((st _h b)
                              (%tcp-roundtrip port "POST" "/v1/emmu/policy/reload"
                                              "{\"tenant_domain\":7701,\"trigger_sighup\":true,\"max_sessions\":16}")))
                  (let* ((dt (max 1 (- (%now-us) t0)))
                         (j  (tl-parse-json b)))
                    (displayln "[3] Live TCP Real POSIX SIGHUP Hot-Reload: "
                               (/ dt 1000.0) " ms (http=" st
                               ", epoch=" (hash-get j "policy_epoch")
                               ", max_sessions=" (hash-get j "max_sessions")
                               ", sighup_count=" (hash-get j "sighup_count") ")")))))
            (begin
              (when srv (stop-unified-serving-http-listener! srv))
              (restore-emmu-sighup-handler!)
              (%clean-dir! dir2))))

        (displayln "BENCH_ADR0136_AUDIT_CHAIN_POLICY_RELOAD_OK"))
      (%clean-dir! dir))))

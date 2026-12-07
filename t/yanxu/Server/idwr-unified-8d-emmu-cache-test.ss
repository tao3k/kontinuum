;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Verification Harness for `REQ-IDWR-73`:
;;;   Production 8D Dual-Model (`42.66 GiB`) Serving Gateway × Native EMMU Cache
;;;   (Pure Native EMMU Cache, 128B-Disjoint Dual-Plane EMMU Arena,
;;;    ARM64 NEON Ghost Resonance, SRFI-226 Virtual Capability Fork,
;;;    Tier-3 Single-mmap PackStore Park/Dedup/0-Syscall Recall/DRed Compact,
;;;    Weaver Tenant Isolation, Concurrent Multi-Client HTTP/1.1 + SSE!).

(import :tao3k/kontinuum/server/idwr-mesh/unified-8d-gateway
        :tao3k/kontinuum/server/idwr-mesh/unified-8d-emmu-cache)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "req73-test missing key" k))))

(def (%str-contains hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (> nn hn)
      #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%count-sub hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0) (c 0))
      (cond ((> (+ i nn) hn) c)
            ((string=? (substring hay i (+ i nn)) needle) (lp (+ i nn) (+ c 1)))
            (else (lp (+ i 1) c))))))

(def (%http-call port method path body)
  (let* ((conn (open-tcp-client (list server-address: "127.0.0.1"
                                      port-number: port
                                      char-encoding: 'UTF-8)))
         (hdr  (string-append method " " path " HTTP/1.1\r\n"
                              "Host: 127.0.0.1\r\n"
                              "Content-Type: application/json\r\n"
                              "Content-Length: " (number->string (string-length body)) "\r\n"
                              "Connection: close\r\n\r\n"
                              body)))
    (display hdr conn)
    (force-output conn)
    (let ((out (open-output-string)))
      (let lp ()
        (let ((ch (read-char conn)))
          (unless (eof-object? ch)
            (write-char ch out)
            (lp))))
      (close-port conn)
      (get-output-string out))))

(def (main)
  (let* ((port  19473)
         (qgguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (qkidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (ggguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (gkidx "/tmp/idwr_p24_gemma26b.kidx")
         (ppath "/tmp/idwr_8d_emmu_cache_req73.kpack")
         (gw    (open-unified-8d-gateway! qgguf qkidx ggguf gkidx
                                          port: port wave: 32 k-max: 4 pack-path: ppath)))
    (start-unified-8d-gateway-http! gw)
    (thread-sleep! 0.08)
    (try
      (let* (;; 1. Qwen4 Turn-1 SSE -> auto-publishes into Dual-Plane EMMU Cache (slot 0, liquid)
             (r-t1  (%http-call port "POST" "/v1/chat/completions"
                      "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"emmu-qwen-root\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Kontinuum EMMU Cache Split-Merkle state lifecycle.\"}]}"))
             (t1-ok (and (%str-contains r-t1 "200 OK")
                         (%str-contains r-t1 "\"cache_engine\":\"emmu-cache\"")
                         (%str-contains r-t1 "\"emmu_cache_native_only\":1")
                         (%str-contains r-t1 "data: [DONE]")))
             ;; 2. Qwen4 Turn-2 SSE (same domain/topic) -> triggers ARM64 NEON Ghost Resonance hit!
             (r-t2  (%http-call port "POST" "/v1/chat/completions"
                      "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"emmu-qwen-root\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Kontinuum EMMU Cache Split-Merkle state lifecycle.\"}]}"))
             (t2-ok (and (%str-contains r-t2 "200 OK") (%str-contains r-t2 "data: [DONE]")))
             ;; 3. O(1) SRFI-226 Virtual Capability Fork -> emmu-qwen-fork
             (r-fk  (%http-call port "POST" "/v1/8d/emmu/fork"
                      "{\"parent_session_id\":\"emmu-qwen-root\",\"child_session_id\":\"emmu-qwen-fork\",\"tenant_domain\":1001}"))
             (fk-ok (and (%str-contains r-fk "200 OK") (%str-contains r-fk "\"ok\":true")))
             ;; 4. Park BOTH parent & forked child into Tier-3 Single-mmap PackStore (dedup_hits >= 8!)
             (r-pk1 (%http-call port "POST" "/v1/8d/emmu/park"
                      "{\"session_id\":\"emmu-qwen-root\",\"tenant_domain\":1001}"))
             (r-pk2 (%http-call port "POST" "/v1/8d/emmu/park"
                      "{\"session_id\":\"emmu-qwen-fork\",\"tenant_domain\":1001}"))
             (pk-ok (and (%str-contains r-pk1 "200 OK") (%str-contains r-pk1 "\"phase\":\"symbolic\"")
                         (%str-contains r-pk2 "200 OK") (%str-contains r-pk2 "\"phase\":\"symbolic\"")))
             ;; 5. Cross-tenant attack -> MUST BE REJECTED with 403 Forbidden!
             (r-bad (%http-call port "POST" "/v1/8d/emmu/recall"
                      "{\"session_id\":\"emmu-qwen-root\",\"tenant_domain\":9999}"))
             (bad-ok (%str-contains r-bad "403 Forbidden"))
             ;; 6. Legitimate Zero-Syscall Recall (restore_syscalls == 0!)
             (r-rc  (%http-call port "POST" "/v1/8d/emmu/recall"
                      "{\"session_id\":\"emmu-qwen-root\",\"tenant_domain\":1001}"))
             (rc-ok (and (%str-contains r-rc "200 OK")
                         (%str-contains r-rc "\"phase\":\"liquid\"")
                         (%str-contains r-rc "\"restore_syscalls\":0")))
             ;; 7. DRed Retraction + Crash-Atomic PackStore Compaction on forked session
             (r-cp  (%http-call port "POST" "/v1/8d/emmu/compact"
                      "{\"retract_session_id\":\"emmu-qwen-fork\",\"tenant_domain\":1001}"))
             (cp-ok (and (%str-contains r-cp "200 OK")
                         (%str-contains r-cp "\"generation\":2")
                         (%str-contains r-cp "\"retracted_entries\":0")))
             ;; 8. CONCURRENT Dual-Model (42.66 GiB) Multi-Client HTTP/1.1 + SSE Burst + Lock-Free Telemetry!
             (b-qwen (box ""))
             (b-gem  (box ""))
             (b-tel  (box ""))
             (th-q (thread-start!
                     (make-thread
                       (lambda ()
                         (set-box! b-qwen
                           (%http-call port "POST" "/v1/chat/completions"
                             "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"emmu-qwen-root\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Resumed from PackStore after zero-syscall EMMU recall.\"}]}"))))))
             (th-g (thread-start!
                     (make-thread
                       (lambda ()
                         (set-box! b-gem
                           (%http-call port "POST" "/v1/chat/completions"
                             "{\"model\":\"gemma-4-26b-a4b\",\"session_id\":\"emmu-gemma-live\",\"tenant_domain\":2002,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Concurrent Gemma-4 26B hot switch under EMMU Cache.\"}]}"))))))
             (th-t (thread-start!
                     (make-thread
                       (lambda ()
                         (thread-sleep! 0.02)
                         (set-box! b-tel (%http-call port "GET" "/v1/8d/telemetry" ""))))))
             (_    (thread-join! th-q))
             (_    (thread-join! th-g))
             (_    (thread-join! th-t))
             (cq-ok (and (%str-contains (unbox b-qwen) "200 OK") (%str-contains (unbox b-qwen) "data: [DONE]")))
             (cg-ok (and (%str-contains (unbox b-gem)  "200 OK") (%str-contains (unbox b-gem)  "data: [DONE]")))
             (ct-ok (and (%str-contains (unbox b-tel)  "200 OK") (%str-contains (unbox b-tel)  "\"cache_engine\":\"emmu-cache\"")))
             (conc-ok (+ (if cq-ok 1 0) (if cg-ok 1 0)))
             ;; 9. Final Telemetry & Formal C11 Contract Admission (`REQ-IDWR-73`)
             (tel   (unified-8d-gateway-telemetry-alist gw))
             (adm?  (unified-8d-emmu-cache-contract-admitted?
                      (%alist-ref tel 'emmu-cache-native-only)
                      (%alist-ref tel 'planes-disjoint)
                      (%alist-ref tel 'emmu-publishes)
                      (%alist-ref tel 'emmu-ghost-hits)
                      (%alist-ref tel 'emmu-forks)
                      (%alist-ref tel 'emmu-parks)
                      (%alist-ref tel 'emmu-recalls)
                      (%alist-ref tel 'pack-dedup-hits)
                      (%alist-ref tel 'pack-restore-syscalls)
                      (%alist-ref tel 'pack-compacts)
                      (%alist-ref tel 'pack-generation)
                      (%alist-ref tel 'pack-retracted-after)
                      (%alist-ref tel 'tenant-rejects)
                      conc-ok
                      (%alist-ref tel 'distinct-models-served)
                      (%alist-ref tel 'model-reload-count)
                      (%alist-ref tel 'aux-router-ram-mb)
                      (%alist-ref tel 'peak-phys-mb)
                      (%alist-ref tel 'peak-mtl-mb)
                      (%alist-ref tel 'darwin-headroom-mb))))
        (displayln "=== REQ-IDWR-73: 8D Dual-Model (42.66 GiB) Gateway × Native EMMU Cache ===")
        (displayln "  EMMU Lifecycle HTTP : t1=" t1-ok " t2=" t2-ok " fork=" fk-ok
                   " park2=" pk-ok " cross_tenant_403=" bad-ok " recall0=" rc-ok " compact=" cp-ok)
        (displayln "  Concurrent Burst    : qwen_sse=" cq-ok " gemma_sse=" cg-ok
                   " lockfree_tel=" ct-ok " conc_clients_ok=" conc-ok)
        (displayln "  EMMU Cache Stats    : engine=" (%alist-ref tel 'cache-engine)
                   " native_only=" (%alist-ref tel 'emmu-cache-native-only)
                   " planes_disjoint=" (%alist-ref tel 'planes-disjoint)
                   " publishes=" (%alist-ref tel 'emmu-publishes)
                   " ghost_hits=" (%alist-ref tel 'emmu-ghost-hits)
                   " forks=" (%alist-ref tel 'emmu-forks))
        (displayln "  PackStore Tier-3    : parks=" (%alist-ref tel 'emmu-parks)
                   " recalls=" (%alist-ref tel 'emmu-recalls)
                   " dedup_hits=" (%alist-ref tel 'pack-dedup-hits)
                   " dedup_saved_bytes=" (%alist-ref tel 'pack-dedup-saved-bytes)
                   " restore_syscalls=" (%alist-ref tel 'pack-restore-syscalls)
                   " compacts=" (%alist-ref tel 'pack-compacts)
                   " gen=" (%alist-ref tel 'pack-generation)
                   " retracted_after=" (%alist-ref tel 'pack-retracted-after)
                   " tenant_rejects=" (%alist-ref tel 'tenant-rejects))
        (displayln "  4-Metric Darwin Mem : peak_phys=" (%alist-ref tel 'peak-phys-mb)
                   " MiB | resident=" (%alist-ref tel 'last-resident-mb)
                   " MiB | peak_mtl=" (%alist-ref tel 'peak-mtl-mb)
                   " MiB | headroom=" (%alist-ref tel 'darwin-headroom-mb)
                   " MiB | reloads=" (%alist-ref tel 'model-reload-count)
                   " | aux_ram=" (%alist-ref tel 'aux-router-ram-mb) " MiB")
        (displayln "  C11 Contract REQ-73 : admitted=" adm?)
        (unless (and t1-ok t2-ok fk-ok pk-ok bad-ok rc-ok cp-ok cq-ok cg-ok ct-ok adm?)
          (error "REQ-IDWR-73 live EMMU Cache verification failed!"))
        (displayln "HARNESS-OK | req73=#t | emmu_cache_native_only=1 | nan=" (%alist-ref tel 'total-nan-inf)))
      (finally
        (close-unified-8d-gateway! gw)))))


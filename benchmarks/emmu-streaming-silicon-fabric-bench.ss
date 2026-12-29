;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Hardware Benchmark for ADR-0119:
;;;   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
;;;   over a REAL Loopback TCP/HTTP1.1 + Strict JSON-String-Aware SSE Socket
;;;   (`unified-http-listener.ss` + live Metal 3 MoE Ring + ARM64 I8MM Q6_K Sparse LM-Head).

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric
        :tao3k/kontinuum/server/http-plane/emmu-resumable-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener)

(def (%now-s) (time->seconds (current-time)))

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

(def (%read-port-all p)
  (let ((buf (make-u8vector 8192 0)))
    (let lp ((chunks '()))
      (let ((k (read-subu8vector buf 0 8192 p)))
        (if (or (not (integer? k)) (<= k 0))
            (bytes->string (apply u8vector-append (reverse chunks)))
            (lp (cons (subu8vector buf 0 k) chunks)))))))

(def (%tcp-req port method target (body ""))
  (let* ((bb (string->bytes body))
         (hdr (string-append
                method " " target " HTTP/1.1\r\n"
                "Host: 127.0.0.1\r\n"
                "Connection: close\r\n"
                (if (> (u8vector-length bb) 0)
                    (string-append "Content-Type: application/json\r\n"
                                   "Content-Length: " (number->string (u8vector-length bb)) "\r\n")
                    "")
                "\r\n"))
         (hb (string->bytes hdr))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector hb 0 (u8vector-length hb) p)
      (when (> (u8vector-length bb) 0)
        (write-subu8vector bb 0 (u8vector-length bb) p))
      (force-output p)
      (let* ((raw (%read-port-all p))
             (sep (%str-find raw "\r\n\r\n" 0)))
        (if (not sep)
            (values 0 raw)
            (let* ((h (substring raw 0 sep))
                   (b (substring raw (+ sep 4) (string-length raw)))
                   (sp1 (%str-find h " " 0))
                   (sp2 (and sp1 (%str-find h " " (+ sp1 1))))
                   (code (if (and sp1 sp2) (or (string->number (substring h (+ sp1 1) sp2)) 0) 0)))
              (values code b))))
      (finally (close-port p)))))

(def (%first-sse-json sse)
  (let ((idx (%str-find sse "data: " 0)))
    (and idx
         (let* ((s (+ idx 6))
                (e (or (%str-find sse "\n" s) (string-length sse))))
           (tl-parse-json (substring sse s e))))))

(def (%make-gw)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-bench" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-bench" "src-model" "dst-model" cbank coord tbl)))
        (new-unified-serving-gateway (new-async-microkernel-wave-table env))))))

(def (main)
  (let* ((n-layers 16) (n-experts 128) (hdim 512) (sffn 256) (shffn 256)
         (b-log 64) (top-k 4) (vocab 32768) (n-reqs 4) (cands 256)
         (total-tokens 1024) (chunk-tokens 256)
         (tenant 7001)
         (slot-bytes (estimate-dual-substrate-slot-bytes
                       n-layers n-experts hdim sffn shffn vocab n-reqs cands))
         (bk (make-dual-silicon-bank max-slots: 4))
         (reg (make-streaming-silicon-fabric-registry
                max-sessions: 32
                static-cap-bytes: (* 512 1024 1024)))
         (gw (%make-gw))
         (lst #f))
    (reset-emmu-session-telemetry!)
    (reset-emmu-resumable-silicon-serving! bank: bk)
    (reset-emmu-streaming-silicon-serving! registry: reg)
    (set! lst (start-unified-serving-http-listener! gw port: 0 strict-sse?: #t))
    (let ((port (unified-serving-http-listener-port lst)))
      (dynamic-wind
        void
        (lambda ()
          (let-values (((_ct bt) (%tcp-req port "GET" "/v1/emmu/sessions/streaming-fabric/telemetry")))
            (let ((jt (tl-parse-json bt)))
              (displayln "=== ADR-0119 Live Apple M2 Pro Streaming Silicon Fabric Benchmark ===")
              (displayln "Config: 16L x 128E, H=512, SFFN=256, ShFFN=256, K=4, V=32768, |U|=256, total=1024 tok (4x256 SSE chunks)")
              (displayln "Live UMA & Byte Budget: probe_ok=" (hash-get jt "live_probe_ok")
                         " avail_mib=" (hash-get jt "live_avail_mib")
                         " os_press=" (hash-get jt "live_pressure_level")
                         " eff_budget_mib=" (inexact->exact (quotient (hash-get jt "effective_byte_budget") 1048576))
                         " slot_mib=" (inexact->exact (quotient slot-bytes 1048576))
                         " ssf_caps=" (hash-get jt "hardware_ssf_caps"))))

          ;; [1] Cold Dual-Substrate Open+Exec+Close baseline
          (let* ((t0 (%now-s))
                 (cold-bk (make-dual-silicon-bank max-slots: 2))
                 (req-cold (tl-to-json
                             (hash ("tenant_domain" tenant)
                                   ("total_tokens" 256) ("chunk_tokens" 256)
                                   ("n_layers" n-layers) ("n_experts" n-experts)
                                   ("hidden_dim" hdim) ("sffn" sffn) ("shffn" shffn)
                                   ("b_logical" b-log) ("top_k" top-k)
                                   ("vocab_size" vocab) ("n_reqs" n-reqs) ("cand_count" cands)
                                   ("override_uma" #t) ("override_avail_mib" 16384)
                                   ("override_pressure_level" 0)))))
            (let-values (((_ok _code lease)
                          (dual-silicon-bank-acquire!
                            cold-bk tenant n-layers n-experts hdim sffn shffn
                            b-log top-k vocab n-reqs cands)))
              (dual-silicon-bank-release! cold-bk lease)
              (dual-silicon-bank-drain! cold-bk))
            (let ((cold-open-ms (* (- (%now-s) t0) 1000.0)))
              ;; Warm resident bank slot via 1st live TCP stream (chunk 1 opens handle)
              (let-values (((c-w0 b-w0) (%tcp-req port "POST" "/v1/emmu/sessions/resumable-wave/stream" req-cold)))
                (unless (= c-w0 200) (error "warmup-failed" c-w0 b-w0)))
              (displayln "[1] Cold Dual-Substrate Open+Close Baseline: open_close_ms="
                         (/ (round (* cold-open-ms 100.0)) 100.0))

              ;; [2] Warm Resident 4-Chunk Live Loopback TCP/HTTP1.1 Strict SSE Stream (1,024 tok)
              (let* ((ts0 (%now-s))
                     (req-s (tl-to-json
                              (hash ("tenant_domain" tenant)
                                    ("total_tokens" total-tokens) ("chunk_tokens" chunk-tokens)
                                    ("n_layers" n-layers) ("n_experts" n-experts)
                                    ("hidden_dim" hdim) ("sffn" sffn) ("shffn" shffn)
                                    ("b_logical" b-log) ("top_k" top-k)
                                    ("vocab_size" vocab) ("n_reqs" n-reqs) ("cand_count" cands)
                                    ("candidate_think_elide" 640) ("candidate_jump_fwd" 192)
                                    ("raw_neural_tok_s" 50943)
                                    ("override_uma" #t) ("override_avail_mib" 16384)
                                    ("override_pressure_level" 0))))
                     (cid #f)
                     (hits 0)
                     (emitted 0))
                (let-values (((cs bs) (%tcp-req port "POST" "/v1/emmu/sessions/resumable-wave/stream" req-s)))
                  (unless (= cs 200) (error "stream-start-failed" cs bs))
                  (let ((j (%first-sse-json bs)))
                    (set! cid (hash-get j "checkpoint_id"))
                    (when (hash-get j "cache_hit") (set! hits (+ hits 1)))
                    (set! emitted (+ emitted (hash-get j "emit_count")))))
                (for-each
                  (lambda (cur)
                    (let* ((rr (tl-to-json
                                 (hash ("tenant_domain" tenant)
                                       ("checkpoint_id" cid)
                                       ("resume_cursor" cur)
                                       ("override_uma" #t) ("override_avail_mib" 16384)
                                       ("override_pressure_level" 0)))))
                      (let-values (((cr br) (%tcp-req port "POST" "/v1/emmu/sessions/resumable-wave/resume/stream" rr)))
                        (unless (= cr 200) (error "stream-resume-failed" cr br))
                        (let ((j (%first-sse-json br)))
                          (when (hash-get j "cache_hit") (set! hits (+ hits 1)))
                          (set! emitted (+ emitted (hash-get j "emit_count")))))))
                  '(256 512 768))
                (let* ((warm-ms (* (- (%now-s) ts0) 1000.0))
                       (speedup (/ cold-open-ms (max 0.01 warm-ms))))
                  (displayln "[2] Warm Resident 4-Chunk Live TCP Strict SSE (1024 tok): total_tcp_sse_ms="
                             (/ (round (* warm-ms 100.0)) 100.0)
                             " cache_hits=" hits "/4 emitted=" emitted
                             " speedup_vs_cold_open=" (/ (round (* speedup 100.0)) 100.0) "x")))

              ;; [3] Mid-Stream UMA Critical Pressure Auto-Park + Cross-Thread Live TCP Resume
              (let* ((tp0 (%now-s))
                     (req-p (tl-to-json
                              (hash ("tenant_domain" tenant)
                                    ("total_tokens" 512) ("chunk_tokens" 256)
                                    ("n_layers" n-layers) ("n_experts" n-experts)
                                    ("hidden_dim" hdim) ("sffn" sffn) ("shffn" shffn)
                                    ("b_logical" b-log) ("top_k" top-k)
                                    ("vocab_size" vocab) ("n_reqs" n-reqs) ("cand_count" cands)
                                    ("override_uma" #t) ("override_avail_mib" 2048)
                                    ("override_pressure_level" 2)))))
                (let-values (((cp bp) (%tcp-req port "POST" "/v1/emmu/sessions/resumable-wave/stream" req-p)))
                  (let* ((park-ms (* (- (%now-s) tp0) 1000.0))
                         (jp (%first-sse-json bp))
                         (cid (hash-get jp "checkpoint_id"))
                         (tr0 (%now-s))
                         (th (thread-start!
                               (make-thread
                                 (lambda ()
                                   (%tcp-req port "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                     (tl-to-json
                                       (hash ("tenant_domain" tenant)
                                             ("checkpoint_id" cid)
                                             ("resume_cursor" 0)
                                             ("override_uma" #t) ("override_avail_mib" 16384)
                                             ("override_pressure_level" 0))))))))
                         (res-r (call-with-values (lambda () (thread-join! th)) list))
                         (res-ms (* (- (%now-s) tr0) 1000.0))
                         ;; [4] Mid-Park Causal Firewall Quarantine Downgrade over Live TCP SSE
                         (tf0 (%now-s)))
                    (let-values (((cf bf)
                                  (%tcp-req port "POST" "/v1/emmu/sessions/resumable-wave/resume/stream"
                                    (tl-to-json
                                      (hash ("tenant_domain" tenant)
                                            ("checkpoint_id" cid)
                                            ("resume_cursor" 256)
                                            ("firewall_quarantined" #t)
                                            ("override_uma" #t) ("override_avail_mib" 16384)
                                            ("override_pressure_level" 0))))))
                      (let ((fw-ms (* (- (%now-s) tf0) 1000.0)))
                        (displayln "[3] Mid-Stream UMA Pressure Park + Cross-Thread Live TCP Resume: park_ms="
                                   (/ (round (* park-ms 100.0)) 100.0)
                                   " pinned=" (hash-get jp "pinned_leases")
                                   " evicted_idle=" (hash-get jp "evicted_idle_slots")
                                   " -> cross_thread_resume_ms=" (/ (round (* res-ms 100.0)) 100.0)
                                   " http=" (car res-r))
                        (displayln "[4] Mid-Park Causal Firewall Quarantine Live TCP SSE: http=" cf
                                   " rollback_event=" (not (not (%str-find bf "event: quarantine-rollback")))
                                   " done=" (not (not (%str-find bf "[DONE]")))
                                   " fw_ms=" (/ (round (* fw-ms 100.0)) 100.0))))))))))
        (lambda ()
          (let ((ltel (unified-serving-http-listener-telemetry lst)))
            (stop-unified-serving-http-listener! lst drain-bank?: #t)
            (dual-silicon-bank-drain! bk)
            (let ((btel (dual-silicon-bank-telemetry bk))
                  (stel (streaming-silicon-fabric-telemetry reg)))
              (displayln "Bank Conservation: opened=" (cdr (assq 'opened-total btel))
                         " closed=" (cdr (assq 'closed-total btel))
                         " conservation_ok=" (cdr (assq 'conservation-ok? btel))
                         " strict_sse_502=" (hash-get ltel "sse_strict_502")
                         " bare_sanitized=" (hash-get ltel "sse_bare_sanitized")
                         " emitted_total=" (cdr (assq 'emitted-tokens-total stel)))
              (displayln "BENCH_ADR0119_STREAMING_SILICON_FABRIC_OK"))
            (reset-emmu-session-telemetry!)))))))

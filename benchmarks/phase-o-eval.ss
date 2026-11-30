;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase O Pure-Gerbil Live Silicon & Adversarial Benchmark Suite (ADR-0011):
;;;   Exp O-A: 3-Way Prefetch Gate Ablation (`Sync(M)` vs `Blind-Defer(N)` vs `Cost-Gated(O1)`):
;;;            Part 1 (Streaming-Victim ITL Protection): Live 48-token SSE stream hit by
;;;              staggered 4K DRAM->HBM restores; measures victim SSE ITL p50/p95/MAX,
;;;              `cost_defers_victim`, critical-path stall, and 3/3 0-ULP parity.
;;;            Part 2 (Fast Non-Streaming 8-Session / 16-Turn 4K Batch Throughput):
;;;              Proves `Cost-Gated(O1)` bypasses wasteful 1-wave boundary defers when
;;;              `2 * T_copy < T_wave` (`cost_bypasses_fast > 0`), recovering Blind-Defer(N)'s
;;;              unified-memory wall overhead with 16/16 0-ULP & HBM=0/DRAM=0 on drain.
;;;   Exp O-B: Live 12K Long-Context (`max_seq_len=16384`, `arena_blocks=1600`) Multi-Tenant
;;;            Tight-HBM (4 distinct ~12K sessions = 1.9x HBM) 3-Way Comparison:
;;;            `Hard-Evict` vs `Sync-TwoTier(M)` vs `Cost-Gated-O1(12K)`.
;;;            Verifies automatic heavy-copy `2 * T_copy >= T_wave` async overlap on 12K
;;;            without any streaming flag, 4/4 12K 0-ULP output + 152k logits parity,
;;;            0 OOMs, HBM=0/DRAM=0 on drain, and separated memory accounting.
;;; Zero Python dependencies — strictly sealed 5-route OpenAI HTTP/1.1 + SSE API.

(import :std/encoding/json
        :std/misc/ports)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (now-ms) (* (time->seconds (current-time)) 1000.0))
(def (r1 x) (/ (round (* x 10.0)) 10.0))
(def (r2 x) (/ (round (* x 100.0)) 100.0))
(def (r4 x) (/ (round (* x 10000.0)) 10000.0))

(def (str-join xs sep)
  (if (null? xs) ""
    (let lp ((rest (cdr xs)) (acc (car xs)))
      (if (null? rest) acc (lp (cdr rest) (string-append acc sep (car rest)))))))

(def (str-repeat s n)
  (let lp ((k n) (acc '()))
    (if (<= k 0) (apply string-append acc) (lp (- k 1) (cons s acc)))))

(def (str-idx s ch start)
  (let ((n (string-length s)))
    (let lp ((i start))
      (cond ((>= i n) #f) ((char=? (string-ref s i) ch) i) (else (lp (+ i 1)))))))

(def (hget h k (default #f))
  (if (hash-table? h) (hash-ref h k default) default))

(def (hpath h . keys)
  (let lp ((cur h) (ks keys))
    (cond ((null? ks) cur)
          ((not (hash-table? cur)) #f)
          (else (lp (hash-get cur (car ks)) (cdr ks))))))

(def (sort-nums xs)
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (if (or (null? ys) (<= x (car ys))) (cons x ys) (cons (car ys) (ins (cdr ys))))))))))

(def (percentile sorted-xs pct)
  (if (null? sorted-xs)
    0.0
    (let* ((n (length sorted-xs))
           (idx (min (- n 1) (max 0 (inexact->exact (floor (* (/ pct 100.0) (- n 1))))))))
      (list-ref sorted-xs idx))))

(def (pick-free-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (port (socket-info-port-number (tcp-server-socket-info srv))))
    (close-port srv)
    port))

(def (host-uptime)
  (with-catch (lambda (_e) "unknown")
    (lambda ()
      (let* ((p (open-process (list path: "/usr/bin/uptime" stdout-redirection: #t)))
             (ln (read-line p)))
        (process-status p) (close-port p)
        (if (string? ln) ln "unknown")))))

(def (http-json port method path (payload #f))
  (let* ((body-str (if payload (json->string payload) ""))
         (body-bytes (string->utf8 body-str))
         (hdrs (append
                 (list (string-append method " " path " HTTP/1.1")
                       (string-append "Host: 127.0.0.1:" (number->string port))
                       "Connection: close")
                 (if payload
                   (list "Content-Type: application/json"
                         (string-append "Content-Length: " (number->string (u8vector-length body-bytes))))
                   '())))
         (req-bytes (string->utf8 (string-append (str-join hdrs "\r\n") "\r\n\r\n")))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (begin
        (write-subu8vector req-bytes 0 (u8vector-length req-bytes) p)
        (when (> (u8vector-length body-bytes) 0)
          (write-subu8vector body-bytes 0 (u8vector-length body-bytes) p))
        (force-output p)
        (let* ((raw-str (utf8->string (read-all-as-u8vector p)))
               (n (string-length raw-str))
               (sep (let lp ((i 0))
                      (cond ((> (+ i 4) n) #f)
                            ((string=? (substring raw-str i (+ i 4)) "\r\n\r\n") i)
                            (else (lp (+ i 1))))))
               (head (if sep (substring raw-str 0 sep) raw-str))
               (body (if sep (substring raw-str (+ sep 4) n) ""))
               (sp1 (str-idx head #\space 0))
               (sp2 (and sp1 (str-idx head #\space (+ sp1 1))))
               (status (if (and sp1 sp2) (or (string->number (substring head (+ sp1 1) sp2)) 0) 0))
               (parsed (with-catch (lambda (_e) (hash ("raw" body)))
                         (lambda () (if (> (string-length body) 0) (string->json body %json-opts) (hash))))))
          (values status parsed)))
      (finally (close-port p)))))

(def (http-sse-stream port path payload)
  (let* ((body-str (json->string payload))
         (body-bytes (string->utf8 body-str))
         (hdrs (list (string-append "POST " path " HTTP/1.1")
                     (string-append "Host: 127.0.0.1:" (number->string port))
                     "Connection: close"
                     "Content-Type: application/json"
                     (string-append "Content-Length: " (number->string (u8vector-length body-bytes)))))
         (req-bytes (string->utf8 (string-append (str-join hdrs "\r\n") "\r\n\r\n")))
         (p (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
         (t-start (now-ms))
         (tok-times '())
         (pieces '())
         (logits-hash #f))
    (try
      (begin
        (write-subu8vector req-bytes 0 (u8vector-length req-bytes) p)
        (write-subu8vector body-bytes 0 (u8vector-length body-bytes) p)
        (force-output p)
        (let hdr-lp ()
          (let ((ln (read-line p)))
            (when (and (string? ln) (not (string=? ln "")) (not (string=? ln "\r")))
              (hdr-lp))))
        (let sse-lp ()
          (let ((ln (read-line p)))
            (when (string? ln)
              (let* ((n (string-length ln))
                     (clean (if (and (> n 0) (char=? (string-ref ln (- n 1)) #\return))
                              (substring ln 0 (- n 1)) ln)))
                (when (and (>= (string-length clean) 6)
                           (string=? (substring clean 0 6) "data: "))
                  (let ((d (substring clean 6 (string-length clean))))
                    (unless (string=? d "[DONE]")
                      (let ((obj (with-catch (lambda (_e) #f)
                                   (lambda () (string->json d %json-opts)))))
                        (when (hash-table? obj)
                          (let* ((chs (hget obj "choices"))
                                 (txt (and (pair? chs)
                                           (or (hpath (car chs) "delta" "content")
                                               (hget (car chs) "text"))))
                                 (kmeta (hget obj "kontinuum")))
                            (when (and (string? txt) (> (string-length txt) 0))
                              (set! tok-times (cons (now-ms) tok-times))
                              (set! pieces (cons txt pieces)))
                            (when (hash-table? kmeta)
                              (let ((lh (hget kmeta "logits_chain_fnv64")))
                                (when (string? lh) (set! logits-hash lh))))))))))
                (sse-lp)))))
        (let* ((ts (reverse tok-times))
               (ttft (if (pair? ts) (- (car ts) t-start) 0.0))
               (itls (let lp ((xs ts) (acc '()))
                       (if (or (null? xs) (null? (cdr xs)))
                         (reverse acc)
                         (lp (cdr xs) (cons (- (cadr xs) (car xs)) acc)))))
               (text (apply string-append (reverse pieces)))
               (wall (- (now-ms) t-start)))
          (hash ("wall_ms" wall) ("ttft_ms" ttft) ("itls" itls)
                ("n_chunks" (length ts)) ("text" text) ("logits" logits-hash))))
      (finally (close-port p)))))

(def (kill-pid! pid)
  (with-catch void
    (lambda ()
      (let ((p (open-process (list path: "/bin/kill" arguments: (list "-TERM" (number->string pid))
                                   stderr-redirection: #t))))
        (process-status p) (close-port p)))))

(def (wait-health port proc timeout-s)
  (let ((deadline (+ (time->seconds (current-time)) timeout-s)))
    (let lp ()
      (if (> (time->seconds (current-time)) deadline)
        (begin
          (kill-pid! (process-pid proc))
          (let ((out (with-catch (lambda (_e) "") (lambda () (read-line proc #f)))))
            (error "server health timeout" port out)))
        (let ((ok (with-catch (lambda (_e) #f)
                    (lambda ()
                      (let-values (((st body) (http-json port "GET" "/health" #f)))
                        (and (= st 200) (equal? (hget body "status") "ok")))))))
          (if ok #t (begin (thread-sleep! 0.15) (lp))))))))

(def (launch-serve serve-bin port model-dir dtype arena-blocks max-seq extra-env)
  (let* ((base-env
           (list (string-append "KONTINUUM_PORT=" (number->string port))
                 (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                 (string-append "KONTINUUM_DTYPE=" dtype)
                 "KONTINUUM_FORMAT=auto"
                 "KONTINUUM_BACKEND=metal"
                 "KONTINUUM_MAX_BATCH=16"
                 (string-append "KONTINUUM_MAX_SEQ_LEN=" (number->string max-seq))
                 "KONTINUUM_PREFILL_CHUNK_MODE=adaptive"
                 "KONTINUUM_PREFILL_CHUNK=64"
                 "KONTINUUM_PREFILL_CHUNK_MAX=256"
                 (string-append "KONTINUUM_ARENA_BLOCKS=" (number->string arena-blocks))
                 "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                 "PATH=/usr/bin:/bin:/opt/homebrew/bin"))
         (proc (open-process
                 (list path: serve-bin
                       arguments: '("-:p8,max-heap=2G")
                       environment: (append base-env extra-env)
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (wait-health port proc 180)
    proc))

(def (make-tenant-doc prefix idx repeat-k)
  (let* ((tag (string-append prefix "_T" (number->string idx)))
         (unit (string-append
                 "[" tag "] epoch=" (number->string (+ 300 idx))
                 " policy=cost_gated_async_prefetch invariant=victim_itl_and_0ulp "
                 "audit_sig=O" (number->string (* 43 (+ 1 idx)))
                 " accounting=separate_rss_hbm_dram_and_cumulative_kv_reads.\n")))
    (string-append "TENANT DOCUMENT FOR " tag ":\n" (str-repeat unit repeat-k))))

;; ============================================================================
;; Exp O-A: 3-Way Prefetch Gate Ablation (Sync vs Blind-Defer vs Cost-Gated O1)
;;   Part 1: Active SSE Streaming Victim ITL Protection (4K restores mid-stream)
;;   Part 2: Fast Non-Streaming Batch 8-Session / 16-Turn 4K Throughput
;; ============================================================================
(def (run-exp-oa serve-bin model-dir dtype label extra-env ref-victim ref-batch)
  (let* ((port (pick-free-port))
         (proc (launch-serve serve-bin port model-dir dtype 760 8192
                             (append '("KONTINUUM_KV_OFFLOAD=1") extra-env)))
         (pid (process-pid proc)))
    (try
      (let* ((n-sess 8)
             (docs (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (make-tenant-doc "OA4K" i 72) acc)))))
             (sids (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (string-append "oa-s" (number->string i)) acc)))))
             (t1-ptoks 0))
        ;; Populate 8 distinct ~4K sessions (~2,000 slabs vs 760 HBM => 5+ offloaded to DRAM!).
        (let lp ((i 0))
          (when (< i n-sess)
            (let-values (((st body)
                          (http-json port "POST" "/v1/completions"
                            (hash ("prompt" (string-append (list-ref docs i)
                                                           "\nTurn 1: Confirm tenant epoch in 1 short line.\n"))
                                  ("max_tokens" 8) ("session_id" (list-ref sids i))
                                  ("tool_ttl_ms" 600000) ("verify_logits_hash" #t)))))
              (unless (= st 200) (error "Exp O-A Turn 1 failed" label i st body))
              (set! t1-ptoks (or (hpath body "usage" "prompt_tokens") t1-ptoks)))
            (lp (+ i 1))))
        ;; ---- Part 1: Streaming-Victim ITL Protection (SSE stream hit by 2 offloaded 4K restores!) ----
        (let* ((m-pre-v (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
               (crit-pre-v (or (hpath m-pre-v "kv_tiering" "restore_ms_total") 0.0))
               (v-th
                (spawn
                  (lambda ()
                    (http-sse-stream port "/v1/completions"
                      (hash ("prompt" "Explain cost-gated async KV prefetch and streaming ITL protection in 3 sentences.")
                            ("max_tokens" 48) ("stream" #t)
                            ("disable_sharing" #t) ("verify_logits_hash" #t))))))
               (r1-th
                (spawn
                  (lambda ()
                    (thread-sleep! 0.06)
                    (let-values (((st body)
                                  (http-json port "POST" "/v1/completions"
                                    (hash ("prompt" (string-append (list-ref docs 0)
                                                                   "\nTurn 1: Confirm tenant epoch in 1 short line.\n"
                                                                   "Turn 2: Emit concise JSON victim-check receipt.\n"))
                                          ("max_tokens" 8) ("session_id" (list-ref sids 0))
                                          ("tool_ttl_ms" 600000) ("verify_logits_hash" #t)))))
                      (unless (= st 200) (error "Exp O-A victim resume 1 failed" label st body))
                      body))))
               (r2-th
                (spawn
                  (lambda ()
                    (thread-sleep! 0.20)
                    (let-values (((st body)
                                  (http-json port "POST" "/v1/completions"
                                    (hash ("prompt" (string-append (list-ref docs 1)
                                                                   "\nTurn 1: Confirm tenant epoch in 1 short line.\n"
                                                                   "Turn 2: Emit concise JSON victim-check receipt.\n"))
                                          ("max_tokens" 8) ("session_id" (list-ref sids 1))
                                          ("tool_ttl_ms" 600000) ("verify_logits_hash" #t)))))
                      (unless (= st 200) (error "Exp O-A victim resume 2 failed" label st body))
                      body))))
               (v-res (thread-join! v-th))
               (_r1-body (thread-join! r1-th))
               (_r2-body (thread-join! r2-th))
               (v-itls (sort-nums (hget v-res "itls")))
               (v-n (length v-itls))
               (v-p50 (percentile v-itls 50))
               (v-p95 (percentile v-itls 95))
               (v-max (if (> v-n 0) (list-ref v-itls (- v-n 1)) 0.0))
               (m-post-v (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
               (kt-v (hget m-post-v "kv_tiering"))
               (v-crit-ms (- (or (hget kt-v "restore_ms_total") 0.0) crit-pre-v))
               (def-vic (or (hget kt-v "async_prefetch_cost_defers_victim") 0))
               ;; ---- Part 2: Non-Streaming Batch 8-Session / 16-Turn 4K Throughput ----
               (crit-pre-b (or (hget kt-v "restore_ms_total") 0.0))
               (b-resumes (make-vector 16 #f))
               (t-b0 (now-ms)))
          (let rlp ((turn 0))
            (when (< turn 16)
              (let* ((idx (modulo (+ turn 2) n-sess))
                     (round-no (+ 2 (quotient turn n-sess)))
                     (doc (list-ref docs idx))
                     (sid (list-ref sids idx))
                     (p-res (if (= round-no 2)
                              (string-append doc "\nTurn 1: Confirm tenant epoch in 1 short line.\n"
                                             "Turn 2: Emit concise JSON batch receipt.\n")
                              (string-append doc "\nTurn 1: Confirm tenant epoch in 1 short line.\n"
                                             "Turn 2: Emit concise JSON batch receipt.\n"
                                             "Turn 3: Confirm zero-drift OK.\n")))
                     ;; Non-streaming concurrent GPU wave (`stream: false`)!
                     (bg-th
                      (spawn
                        (lambda ()
                          (let-values (((st _b)
                                        (http-json port "POST" "/v1/completions"
                                          (hash ("prompt" (string-append "Batch wave " (number->string turn)
                                                                         ": brief summary of COW slabs."))
                                                ("max_tokens" 12) ("disable_sharing" #t)))))
                            st))))
                     (_ (thread-sleep! 0.015)))
                (let-values (((st body)
                              (http-json port "POST" "/v1/completions"
                                (hash ("prompt" p-res) ("max_tokens" 10) ("session_id" sid)
                                      ("tool_ttl_ms" (if (= round-no 3) 1200 600000))
                                      ("verify_logits_hash" #t)))))
                  (unless (= st 200) (error "Exp O-A batch resume failed" label turn st body))
                  (thread-join! bg-th)
                  (let* ((txt (or (hget (car (hget body "choices")) "text") ""))
                         (lh (or (hpath body "kontinuum" "logits_chain_fnv64") "")))
                    (vector-set! b-resumes turn (hash ("text" txt) ("logits" lh))))))
              (rlp (+ turn 1))))
          (let* ((b-wall (- (now-ms) t-b0))
                 (m-pre (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                 (_ (thread-sleep! 1.4))
                 (_ping (http-json port "POST" "/v1/completions"
                          (hash ("prompt" "Drain check.") ("max_tokens" 1) ("disable_sharing" #t))))
                 (m-end (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                 (kt (hget m-pre "kv_tiering"))
                 (kt-end (hget m-end "kv_tiering"))
                 (b-crit-ms (- (or (hget kt "restore_ms_total") 0.0) crit-pre-b))
                 (v-ok (if (and ref-victim
                                (equal? (hget v-res "text") (hget ref-victim "text"))
                                (equal? (hget v-res "logits") (hget ref-victim "logits")))
                         1 (if ref-victim 0 1)))
                 (b-ok (if ref-batch
                         (let lp ((i 0) (n 0))
                           (if (>= i 16) n
                             (lp (+ i 1)
                                 (if (and (equal? (hget (vector-ref b-resumes i) "text")
                                                  (hget (vector-ref ref-batch i) "text"))
                                          (equal? (hget (vector-ref b-resumes i) "logits")
                                                  (hget (vector-ref ref-batch i) "logits")))
                                   (+ n 1) n))))
                         16))
                 (byp-fast (or (hget kt "async_prefetch_cost_bypasses_fast") 0))
                 (def-hvy  (or (hget kt "async_prefetch_cost_defers_heavy") 0))
                 (rate     (or (hget kt "copy_ms_per_slab_ewma") 0.0))
                 (hbm-end  (or (hget m-end "live_cow_slabs") -1))
                 (dram-end (or (hget kt-end "dram_live_slabs") -1))
                 (ooms     (or (hget m-pre "oom_rejected_requests") 0)))
            (displayln "  [Exp O-A " label "] SSE-Victim ITL p50=" (r1 v-p50) " p95=" (r1 v-p95)
                       " MAX=" (r1 v-max) "ms (v_crit=" (r2 v-crit-ms) "ms, def_vic=" def-vic
                       ", v0ulp=" v-ok "/1)"
                       " | Batch16T Wall=" (r1 b-wall) "ms (b_crit=" (r2 b-crit-ms) "ms, byp_fast=" byp-fast
                       ", def_hvy=" def-hvy ", rate=" (r4 rate) "ms/blk, 0-ULP=" b-ok "/16)"
                       " | ooms=" ooms " Drain HBM=" hbm-end " DRAM=" dram-end)
            (force-output)
            (hash ("v_res" v-res) ("v_p95" v-p95) ("v_max" v-max) ("v_crit" v-crit-ms)
                  ("v_ok" v-ok) ("def_vic" def-vic)
                  ("b_resumes" b-resumes) ("b_wall" b-wall) ("b_crit" b-crit-ms)
                  ("b_ok" b-ok) ("byp_fast" byp-fast) ("def_hvy" def-hvy) ("rate" rate)
                  ("ooms" ooms) ("hbm_end" hbm-end) ("dram_end" dram-end)))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

;; ============================================================================
;; Exp O-B: Live 12K Long-Context Multi-Tenant Tight-HBM (`max_seq=16384`, `arena=1600`)
;;   3-Way: `Hard-Evict` vs `Sync-TwoTier(M)` vs `Cost-Gated-O1(12K)`
;; ============================================================================
(def (run-exp-ob serve-bin model-dir dtype label extra-env ref-t2)
  (let* ((port (pick-free-port))
         (proc (launch-serve serve-bin port model-dir dtype 1600 16384 extra-env))
         (pid (process-pid proc)))
    (try
      (let* ((n-sess 4)
             ;; repeat-k=216 => ~11,950 tokens (~747 slabs/sess => 4 sessions = ~2,988 slabs = 1.87x HBM!).
             (docs (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (make-tenant-doc "OB12K" i 216) acc)))))
             (sids '("ob12k-1" "ob12k-2" "ob12k-3" "ob12k-4"))
             (t1-ptoks 0)
             (t2-res (make-vector 4 #f))
             (t-p1 (now-ms)))
        ;; Phase 1: Populate 4 distinct ~12K sessions.
        (let lp ((i 0))
          (when (< i n-sess)
            (let-values (((st body)
                          (http-json port "POST" "/v1/completions"
                            (hash ("prompt" (string-append (list-ref docs i)
                                                           "\nTurn 1: Acknowledge 12K tenant epoch in 1 line.\n"))
                                  ("max_tokens" 6) ("session_id" (list-ref sids i))
                                  ("tool_ttl_ms" 600000) ("verify_logits_hash" #t)))))
              (unless (= st 200) (error "Exp O-B 12K Turn 1 failed" label i st body))
              (set! t1-ptoks (or (hpath body "usage" "prompt_tokens") t1-ptoks)))
            (lp (+ i 1))))
        (let* ((p1-ms (- (now-ms) t-p1))
               ;; Phase 2: 4 GPU-Overlapped 12K Turn-2 Resumes (non-streaming bg wave => tests 2*T_copy >= T_wave!).
               (t-p2 (now-ms))
               (tot-cached 0)
               (tot-ptoks 0))
          (let lp2 ((i 0))
            (when (< i n-sess)
              (let* ((doc (list-ref docs i))
                     (sid (list-ref sids i))
                     (p2 (string-append doc
                                        "\nTurn 1: Acknowledge 12K tenant epoch in 1 line.\n"
                                        "Turn 2: Emit concise JSON 12K audit receipt.\n"))
                     (bg-th
                      (spawn
                        (lambda ()
                          (let-values (((st _b)
                                        (http-json port "POST" "/v1/completions"
                                          (hash ("prompt" (string-append "12K bg wave " (number->string i)
                                                                         ": brief summary of dual-tier KV."))
                                                ("max_tokens" 12) ("disable_sharing" #t)))))
                            st))))
                     (_ (thread-sleep! 0.02)))
                (let-values (((st body)
                              (http-json port "POST" "/v1/completions"
                                (hash ("prompt" p2) ("max_tokens" 12) ("session_id" sid)
                                      ("tool_ttl_ms" 1200) ("verify_logits_hash" #t)))))
                  (unless (= st 200) (error "Exp O-B 12K Turn 2 failed" label i st body))
                  (thread-join! bg-th)
                  (let* ((txt (or (hget (car (hget body "choices")) "text") ""))
                         (kmeta (hget body "kontinuum"))
                         (lh (or (hget kmeta "logits_chain_fnv64") ""))
                         (cached (or (hget kmeta "radix_ttl_cached_tokens") 0))
                         (pt (or (hpath body "usage" "prompt_tokens") 0)))
                    (set! tot-cached (+ tot-cached cached))
                    (set! tot-ptoks (+ tot-ptoks pt))
                    (vector-set! t2-res i (hash ("text" txt) ("logits" lh))))))
              (lp2 (+ i 1))))
          (let* ((p2-ms (- (now-ms) t-p2))
                 (m-pre (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                 (_ (thread-sleep! 1.4))
                 (_ping (http-json port "POST" "/v1/completions"
                          (hash ("prompt" "12K drain check.") ("max_tokens" 1) ("disable_sharing" #t))))
                 (m-end (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                 (kt (hget m-pre "kv_tiering"))
                 (kt-end (hget m-end "kv_tiering"))
                 (eq-cnt (if ref-t2
                           (let lp3 ((i 0) (n 0))
                             (if (>= i 4) n
                               (lp3 (+ i 1)
                                    (if (and (equal? (hget (vector-ref t2-res i) "text")
                                                     (hget (vector-ref ref-t2 i) "text"))
                                             (equal? (hget (vector-ref t2-res i) "logits")
                                                     (hget (vector-ref ref-t2 i) "logits")))
                                      (+ n 1) n))))
                           4))
                 (crit-ms  (or (hget kt "restore_ms_total") 0.0))
                 (bg-ms    (or (hget kt "async_prefetch_bg_copy_ms_total") 0.0))
                 (pf-st    (or (hget kt "async_prefetch_started") 0))
                 (pf-cm    (or (hget kt "async_prefetch_commits") 0))
                 (pf-zst   (or (hget kt "async_prefetch_zero_stall_hits") 0))
                 (def-hvy  (or (hget kt "async_prefetch_cost_defers_heavy") 0))
                 (rate     (or (hget kt "copy_ms_per_slab_ewma") 0.0))
                 (rss-mb   (r1 (/ (or (hget m-pre "rss_kb") 0) 1024.0)))
                 (peak-rss (r1 (/ (or (hget m-pre "peak_rss_kb") 0) 1024.0)))
                 (peak-sl  (or (hget m-pre "peak_cow_slabs") 0))
                 (hbm-pk   (r1 (/ (or (hget m-pre "hbm_peak_bytes") 0) 1048576.0)))
                 (off-blks (or (hget kt "offloaded_blocks_total") 0))
                 (rst-blks (or (hget kt "restored_blocks_total") 0))
                 (hbm-end  (or (hget m-end "live_cow_slabs") -1))
                 (dram-end (or (hget kt-end "dram_live_slabs") -1))
                 (ooms     (or (hget m-pre "oom_rejected_requests") 0))
                 (dedup-gb (r2 (/ (or (hget m-pre "lineage_kv_bytes_saved") 0) 1073741824.0))))
            (displayln "  [Exp O-B " label "] T1_4x12K=" (r1 p1-ms) "ms (~" t1-ptoks " tok/sess)"
                       " | T2_4x12K=" (r1 p2-ms) "ms (cached=" tot-cached "/" tot-ptoks
                       ", crit_stall=" (r2 crit-ms) "ms, bg_copy=" (r2 bg-ms) "ms)"
                       (if ref-t2
                         (string-append " | 0-ULP=" (number->string eq-cnt) "/4 out+log")
                         " | (REF)")
                       " | PF=" pf-st "/" pf-cm "/0st=" pf-zst " def_hvy=" def-hvy
                       " rate=" (r4 rate) "ms/blk | ooms=" ooms)
            (displayln "    Memory [separated]: RSS=" rss-mb "MB (peak=" peak-rss "MB)"
                       " | HBM peak=" peak-sl "/1600 slabs (" hbm-pk "MB)"
                       " | DRAM off=" off-blks " rst=" rst-blks " blks"
                       " | Drain HBM=" hbm-end " DRAM=" dram-end
                       " | CumulAvoidedKVRead=" dedup-gb "GB")
            (force-output)
            (hash ("t2_ms" p2-ms) ("t2_res" t2-res) ("eq" eq-cnt)
                  ("crit_ms" crit-ms) ("bg_ms" bg-ms) ("pf_st" pf-st) ("pf_cm" pf-cm)
                  ("def_hvy" def-hvy) ("ooms" ooms) ("hbm_end" hbm-end) ("dram_end" dram-end)
                  ("t1_ptoks" t1-ptoks)))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-model-suite serve-bin name model-dir dtype)
  (displayln "\n====================================================================")
  (displayln "Phase O Eval: " name " (" dtype ") | Host: " (host-uptime))
  (displayln "====================================================================")
  (force-output)
  ;; Exp O-A: 3-way ablation on Streaming Victim ITL + Fast 4K Batch Throughput.
  (let* ((oa-sync  (run-exp-oa serve-bin model-dir dtype "Sync(M)"
                               '("KONTINUUM_KV_ASYNC_PREFETCH=0") #f #f))
         (oa-blind (run-exp-oa serve-bin model-dir dtype "Blind-Defer(N)"
                               '("KONTINUUM_KV_ASYNC_PREFETCH=1" "KONTINUUM_KV_PREFETCH_GATE=always")
                               (hget oa-sync "v_res") (hget oa-sync "b_resumes")))
         (oa-cost  (run-exp-oa serve-bin model-dir dtype "Cost-Gated(O1)"
                               '("KONTINUUM_KV_ASYNC_PREFETCH=1" "KONTINUUM_KV_PREFETCH_GATE=cost")
                               (hget oa-sync "v_res") (hget oa-sync "b_resumes"))))
    (displayln "  => Exp O-A Summary: Victim MAX ITL Sync=" (r1 (hget oa-sync "v_max")) "ms"
               " -> Cost-Gated=" (r1 (hget oa-cost "v_max")) "ms (v_crit "
               (r2 (hget oa-sync "v_crit")) "->" (r2 (hget oa-cost "v_crit")) "ms, def_vic=" (hget oa-cost "def_vic") ")"
               " | Batch16T Wall Sync=" (r1 (hget oa-sync "b_wall")) "ms"
               " Blind=" (r1 (hget oa-blind "b_wall")) "ms"
               " Cost-Gated=" (r1 (hget oa-cost "b_wall")) "ms (byp_fast=" (hget oa-cost "byp_fast") ")"
               " | 0-ULP=" (hget oa-cost "v_ok") "/1 & " (hget oa-cost "b_ok") "/16")
    (unless (and (= (hget oa-blind "v_ok") 1) (= (hget oa-blind "b_ok") 16)
                 (= (hget oa-cost "v_ok") 1)  (= (hget oa-cost "b_ok") 16)
                 (= (hget oa-sync "ooms") 0) (= (hget oa-blind "ooms") 0) (= (hget oa-cost "ooms") 0)
                 (= (hget oa-cost "hbm_end") 0) (= (hget oa-cost "dram_end") 0))
      (error "Exp O-A invariant failed!" name oa-sync oa-blind oa-cost)))
  ;; Exp O-B: Live 12K Long-Context Multi-Tenant Tight-HBM (1,600 slabs, 4x12K = 1.9x HBM).
  (let* ((ob-evict (run-exp-ob serve-bin model-dir dtype "Hard-Evict(12K)"
                               '("KONTINUUM_KV_OFFLOAD=0") #f))
         (ob-sync  (run-exp-ob serve-bin model-dir dtype "Sync-TwoTier(12K)"
                               '("KONTINUUM_KV_OFFLOAD=1" "KONTINUUM_KV_ASYNC_PREFETCH=0")
                               (hget ob-evict "t2_res")))
         (ob-cost  (run-exp-ob serve-bin model-dir dtype "Cost-Gated-O1(12K)"
                               '("KONTINUUM_KV_OFFLOAD=1" "KONTINUUM_KV_ASYNC_PREFETCH=1" "KONTINUUM_KV_PREFETCH_GATE=cost")
                               (hget ob-evict "t2_res"))))
    (displayln "  => Exp O-B 12K Summary (~" (hget ob-cost "t1_ptoks") " tok/sess): Turn-2 Speedup="
               (r2 (/ (hget ob-evict "t2_ms") (max 1.0 (hget ob-cost "t2_ms")))) "x"
               " (" (r1 (hget ob-evict "t2_ms")) "ms -> " (r1 (hget ob-cost "t2_ms")) "ms)"
               " | Crit Stall " (r2 (hget ob-sync "crit_ms")) "ms -> " (r2 (hget ob-cost "crit_ms")) "ms"
               " (PF=" (hget ob-cost "pf_st") "/" (hget ob-cost "pf_cm") ", def_hvy=" (hget ob-cost "def_hvy") ")"
               " | 12K 0-ULP=" (hget ob-cost "eq") "/4 | Drain HBM=" (hget ob-cost "hbm_end")
               " DRAM=" (hget ob-cost "dram_end"))
    (unless (and (= (hget ob-sync "eq") 4) (= (hget ob-cost "eq") 4)
                 (= (hget ob-cost "ooms") 0)
                 (= (hget ob-cost "hbm_end") 0) (= (hget ob-cost "dram_end") 0)
                 (>= (hget ob-cost "pf_st") 1))
      (error "Exp O-B 12K invariant failed!" name ob-evict ob-sync ob-cost)))
  (force-output))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (only (getenv "PHASE_O_ONLY" #f)))
    (displayln "=== Kontinuum Phase O Live Silicon & Adversarial Eval (Pure Gerbil) ===")
    (displayln "Start Host Load: " (host-uptime))
    (force-output)
    (unless (equal? only "3b")
      (run-model-suite serve-bin "Qwen2.5-0.5B-F16" ".cache/models/Qwen2.5-0.5B-Instruct" "fp16"))
    (unless (equal? only "0.5b")
      (run-model-suite serve-bin "Qwen2.5-3B-Q4_0" ".cache/models/Qwen2.5-3B-Instruct" "q4_0"))
    (displayln "\nEnd Host Load: " (host-uptime))
    (displayln "=== PHASE O SILICON EVAL COMPLETE ===")))

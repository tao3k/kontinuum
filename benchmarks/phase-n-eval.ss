;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase N Pure-Gerbil Live Silicon & Adversarial Benchmark Suite (ADR-0010 Part II):
;;;   Exp N-A: Adversarial 3x Noisy-Startup ITL Budget Fault Injection
;;;            (`KONTINUUM_ITL_CALIB_STRESS_MULT=3.0`) comparing:
;;;              1) Static-NoHeal (`KONTINUUM_ITL_SELF_HEAL=0`)
;;;              2) N1-SelfHeal   (`KONTINUUM_ITL_SELF_HEAL=1`, online min-envelope T_1)
;;;              3) Operator-Pinned (`KONTINUUM_ITL_BUDGET_MS=pinned` + self-heal ON ->
;;;                 verifies Quint #18 `invOperatorPinnedBudgetImmutable` live on silicon!)
;;;            Measures healed T_1 envelope, B_itl, 4xSSE + 6.4K storm ITL p50/p95/MAX,
;;;            4/4 0-ULP output + 152k logits FNV-64 parity, and 0 HBM slab leaks.
;;;   Exp N-B: True-SMP Disjoint-Slab Async DRAM->HBM Prefetch Overlap vs Sync Restore
;;;            + 8-Session / 16-Turn Long-Horizon Tight-HBM Zero-Drift & Zero-Leak Stress
;;;            (`arena_blocks=760`, 8 distinct ~4K sessions = ~2,100 slabs = 2.8x HBM!).
;;;            Overlaps DRAM->HBM memcpy with BPE tokenization AND concurrent Metal GPU waves,
;;;            verifying 16/16 0-ULP output + 152k logits parity, reduced critical-path
;;;            restore stall, 0 OOMs, and HBM live=0 & DRAM live=0 after clean drain.
;;; Zero Python dependencies — strictly sealed 5-route OpenAI HTTP/1.1 + SSE API.

(import :std/encoding/json
        :std/misc/ports)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (now-ms) (* (time->seconds (current-time)) 1000.0))
(def (r1 x) (/ (round (* x 10.0)) 10.0))
(def (r2 x) (/ (round (* x 100.0)) 100.0))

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
                 "KONTINUUM_KV_OFFLOAD=1"
                 "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                 "PATH=/usr/bin:/bin:/opt/homebrew/bin"))
         (proc (open-process
                 (list path: serve-bin
                       arguments: '("-:p8,max-heap=2G")
                       environment: (append base-env extra-env)
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (wait-health port proc 120)
    proc))

;; Build distinct ~4.1K-token tenant session documents (zero cross-session prefix overlap).
(def (make-distinct-session-doc idx repeat-k)
  (let* ((tag (string-append "PHASE_N_TENANT_" (number->string idx)))
         (unit (string-append
                 "[" tag "] epoch=" (number->string (+ 200 idx))
                 " async_prefetch=disjoint_slab_smp invariant=zero_uaf_zero_drift "
                 "audit_sig=S" (number->string (* 41 (+ 1 idx)))
                 " accounting=separate_rss_hbm_dram_and_cumulative_kv_reads.\n")))
    (string-append "TENANT CONTEXT FOR " tag ":\n" (str-repeat unit repeat-k))))

;; ============================================================================
;; Exp N-A: Adversarial 3x Noisy-Startup ITL Budget Fault Injection
;; ============================================================================
(def (run-exp-na serve-bin model-dir dtype label self-heal? pinned-ms ref-sse)
  (let* ((port (pick-free-port))
         (extra (append
                  (list "KONTINUUM_ITL_CALIB_STRESS_MULT=3.0"
                        (string-append "KONTINUUM_ITL_SELF_HEAL=" (if self-heal? "1" "0")))
                  (if pinned-ms
                    (list (string-append "KONTINUUM_ITL_BUDGET_MS=" (number->string pinned-ms)))
                    '())))
         (proc (launch-serve serve-bin port model-dir dtype 2048 8192 extra))
         (pid (process-pid proc)))
    (try
      (let* ((m0 (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
             (cfg0 (hpath m0 "prefill_coalescer" "adaptive_chunk_config"))
             (t1-start (or (hget cfg0 "t1_startup_ms") 0.0))
             (b-start  (or (hget cfg0 "itl_budget_ms") 0.0)))
        ;; Warmup: 2 clean B=1 pure decode requests (16 tok each) so N1 observes real clean T_1 waves.
        (for-each
          (lambda (wp)
            (let-values (((st body) (http-json port "POST" "/v1/completions"
                                               (hash ("prompt" wp) ("max_tokens" 16)
                                                     ("disable_sharing" #t)))))
              (unless (= st 200) (error "Exp N-A warmup failed" label st body))))
          '("Briefly define deterministic KV slab conservation in one sentence."
            "Briefly define online minimum-envelope latency calibration in one sentence."))
        (let* ((m1 (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
               (cfg1 (hpath m1 "prefill_coalescer" "adaptive_chunk_config"))
               (t1-healed (or (hget cfg1 "t1_min_env_ms") 0.0))
               (b-healed  (or (hget cfg1 "itl_budget_ms") 0.0))
               (heals-1   (or (hget cfg1 "itl_heal_events") 0))
               (pinned?   (eq? (hget cfg1 "itl_operator_pinned") #t))
               ;; Live Storm: 4x SSE Streaming Decode (32 tok) hit by unshared 6.4K cold prefill!
               (storm-doc (string-append "Adversarial unshared 6.4K prefill storm (Phase N):\n"
                                         (str-repeat "protocol check: scale_ewma * T_pf(C) + T_dec(R) <= B_itl_healed. " 220)
                                         "\nEmit 1-word status.\n"))
               (sse-prompts
                '("Explain deterministic floating-point reduction and COW slab safety in 2 sentences."
                  "Explain disjoint-slab async DRAM to HBM prefetch overlap in 2 sentences."
                  "Explain online minimum-envelope ITL self-healing under noisy boot in 2 sentences."
                  "Explain C4 topological linearization for agent prompt prefix sharing in 2 sentences."))
               (ts0 (now-ms))
               (sse-ths
                (map (lambda (p)
                       (spawn
                         (lambda ()
                           (http-sse-stream port "/v1/completions"
                             (hash ("prompt" p) ("max_tokens" 32) ("stream" #t)
                                   ("disable_sharing" #t) ("verify_logits_hash" #t))))))
                     sse-prompts))
               (storm-th
                (spawn
                  (lambda ()
                    (thread-sleep! 0.08)
                    (let-values (((st body) (http-json port "POST" "/v1/completions"
                                                       (hash ("prompt" storm-doc) ("max_tokens" 8)
                                                             ("disable_sharing" #t) ("verify_logits_hash" #t)))))
                      (unless (= st 200) (error "Exp N-A storm failed" label st body))
                      body))))
               (sse-res (map thread-join! sse-ths))
               (_storm-body (thread-join! storm-th))
               (storm-ms (- (now-ms) ts0))
               (all-itls (sort-nums (apply append (map (lambda (r) (hget r "itls")) sse-res))))
               (n-itls (length all-itls))
               (_ (unless (> n-itls 0) (error "Exp N-A captured 0 SSE ITL samples" label)))
               (p50 (percentile all-itls 50))
               (p95 (percentile all-itls 95))
               (mx  (list-ref all-itls (- n-itls 1)))
               (m2  (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
               (pc2 (hget m2 "prefill_coalescer"))
               (cfg2 (hget pc2 "adaptive_chunk_config"))
               (heals-end (or (hget cfg2 "itl_heal_events") 0))
               (b-end     (or (hget cfg2 "itl_budget_ms") 0.0))
               (t1-end    (or (hget cfg2 "t1_min_env_ms") 0.0))
               (live-end  (or (hget m2 "live_cow_slabs") -1))
               (sse-ok (if ref-sse
                         (let lp ((a sse-res) (b ref-sse) (n 0))
                           (if (null? a) n
                             (lp (cdr a) (cdr b)
                                 (if (and (equal? (hget (car a) "text") (hget (car b) "text"))
                                          (equal? (hget (car a) "logits") (hget (car b) "logits")))
                                   (+ n 1) n))))
                         4)))
          (displayln "  [Exp N-A " label "] T1=" (r2 t1-start) "->" (r2 t1-healed) "->" (r2 t1-end) "ms"
                     " | B_itl=" (r1 b-start) "->" (r1 b-healed) "->" (r1 b-end) "ms"
                     " (heals=" heals-1 "/" heals-end ", pinned=" pinned? ")"
                     " | 4xSSE+6.4K ITL p50=" (r1 p50) " p95=" (r1 p95) " MAX=" (r1 mx) "ms"
                     " | StormWall=" (r1 storm-ms) "ms | 0-ULP=" sse-ok "/4 | live_slabs=" live-end
                     " | clamp=" (or (hget pc2 "adaptive_chunk_waves_clamped") 0)
                     "/" (or (hget pc2 "adaptive_chunk_waves_total") 0))
          (force-output)
          (hash ("t1_start" t1-start) ("t1_healed" t1-healed) ("t1_end" t1-end)
                ("b_start" b-start) ("b_healed" b-healed) ("b_end" b-end)
                ("heals" heals-end) ("pinned" pinned?)
                ("p50" p50) ("p95" p95) ("max" mx) ("storm_ms" storm-ms)
                ("sse_res" sse-res) ("sse_ok" sse-ok) ("live_end" live-end))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

;; ============================================================================
;; Exp N-B: True-SMP Async DRAM->HBM Prefetch Overlap + 8-Session / 16-Turn Stress
;; ============================================================================
(def (run-exp-nb serve-bin model-dir dtype label async-pf? ref-resumes)
  (let* ((port (pick-free-port))
         ;; arena_blocks=760 holds ~2.9 sessions of ~260 slabs (1 active GPU + 1 disjoint async prefetch!).
         (extra (list (string-append "KONTINUUM_KV_ASYNC_PREFETCH=" (if async-pf? "1" "0"))))
         (proc (launch-serve serve-bin port model-dir dtype 760 8192 extra))
         (pid (process-pid proc)))
    (try
      (let* ((n-sess 8)
             (docs (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (make-distinct-session-doc i 72) acc)))))
             (sids (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (string-append "sess-n" (number->string i)) acc)))))
             (t1-ptoks 0)
             (resumes (make-vector 16 #f)))
        ;; Phase 1: Populate 8 distinct ~4.1K sessions (~2,100 slabs vs 760 HBM => >= 5 offloaded to DRAM!).
        (let ((t-p1 (now-ms)))
          (let lp ((i 0))
            (when (< i n-sess)
              (let* ((doc (list-ref docs i))
                     (sid (list-ref sids i))
                     (p1 (string-append doc "\nTurn 1: Confirm tenant epoch in 1 short line.\n"))
                     (pl (hash ("prompt" p1) ("max_tokens" 8) ("session_id" sid)
                               ("tool_ttl_ms" 600000) ("verify_logits_hash" #t))))
                (let-values (((st body) (http-json port "POST" "/v1/completions" pl)))
                  (unless (= st 200) (error "Exp N-B Turn 1 failed" label sid st body))
                  (set! t1-ptoks (or (hpath body "usage" "prompt_tokens") t1-ptoks))))
              (lp (+ i 1))))
          (let* ((p1-ms (- (now-ms) t-p1))
                 ;; Phase 2: 16-Turn Interleaved GPU-Overlapped Resume Pipeline (2 full rounds x 8 sessions).
                 (t-p2 (now-ms))
                 (tot-cached 0)
                 (tot-ptoks 0)
                 (tot-restores 0)
                 (tot-rest-ms 0.0)
                 (bg-ok 0))
            (let rlp ((turn 0))
              (when (< turn 16)
                (let* ((idx (modulo turn n-sess))
                       (round-no (+ 2 (quotient turn n-sess)))
                       (doc (list-ref docs idx))
                       (sid (list-ref sids idx))
                       (p-resume
                        (if (= round-no 2)
                          (string-append doc
                                         "\nTurn 1: Confirm tenant epoch in 1 short line.\n"
                                         "Turn 2: Emit concise JSON audit receipt.\n")
                          (string-append doc
                                         "\nTurn 1: Confirm tenant epoch in 1 short line.\n"
                                         "Turn 2: Emit concise JSON audit receipt.\n"
                                         "Turn 3: Confirm zero-drift conservation OK.\n")))
                       ;; Concurrent GPU decode worker on disjoint slabs so async DRAM->HBM memcpy
                       ;; genuinely overlaps BOTH BPE tokenization AND live Metal GPU waves!
                       (bg-th
                        (spawn
                          (lambda ()
                            (let-values (((st _b)
                                          (http-json port "POST" "/v1/completions"
                                            (hash ("prompt" (string-append "Background wave " (number->string turn)
                                                                           ": summarize COW slab isolation briefly."))
                                                  ("max_tokens" 12) ("disable_sharing" #t)))))
                              st))))
                       (_ (thread-sleep! 0.015))
                       (ts0 (now-ms)))
                  (let-values (((st body)
                                (http-json port "POST" "/v1/completions"
                                  (hash ("prompt" p-resume) ("max_tokens" 12) ("session_id" sid)
                                        ("tool_ttl_ms" (if (= round-no 3) 1200 600000))
                                        ("verify_logits_hash" #t)))))
                    (unless (= st 200) (error "Exp N-B Resume failed" label turn sid st body))
                    (let* ((dt (- (now-ms) ts0))
                           (bg-st (thread-join! bg-th))
                           (txt (or (hget (car (hget body "choices")) "text") ""))
                           (kmeta (hget body "kontinuum"))
                           (lh (or (hget kmeta "logits_chain_fnv64") ""))
                           (cached (or (hget kmeta "radix_ttl_cached_tokens") 0))
                           (rest? (eq? (hget kmeta "dram_restored") #t))
                           (rms (or (hget kmeta "dram_restore_ms") 0.0))
                           (pt (or (hpath body "usage" "prompt_tokens") 0)))
                      (when (= bg-st 200) (set! bg-ok (+ bg-ok 1)))
                      (set! tot-cached (+ tot-cached cached))
                      (set! tot-ptoks (+ tot-ptoks pt))
                      (when rest? (set! tot-restores (+ tot-restores 1)))
                      (set! tot-rest-ms (+ tot-rest-ms rms))
                      (vector-set! resumes turn
                                   (hash ("text" txt) ("logits" lh) ("ms" dt)
                                         ("cached" cached) ("restored" rest?) ("rms" rms))))))
                (rlp (+ turn 1))))
            (let* ((p2-ms (- (now-ms) t-p2))
                   (m-pre (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                   ;; Phase 3: Sealed-5-route TTL expiration drain (Round-2 pinned tool_ttl_ms=1200ms)
                   ;; followed by a 1-token unshared ping to trigger scheduler `sweep-expired-sessions!`.
                   (_ (thread-sleep! 1.4))
                   (_ping (let-values (((st _b) (http-json port "POST" "/v1/completions"
                                                  (hash ("prompt" "Drain check.")
                                                        ("max_tokens" 1) ("disable_sharing" #t)))))
                            (unless (= st 200) (error "Exp N-B drain ping failed" label st))))
                   (m-end (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                   (out-eq 0)
                   (log-eq 0))
              (when ref-resumes
                (let lp3 ((i 0))
                  (when (< i 16)
                    (when (equal? (hget (vector-ref resumes i) "text")
                                  (hget (vector-ref ref-resumes i) "text"))
                      (set! out-eq (+ out-eq 1)))
                    (when (equal? (hget (vector-ref resumes i) "logits")
                                  (hget (vector-ref ref-resumes i) "logits"))
                      (set! log-eq (+ log-eq 1)))
                    (lp3 (+ i 1)))))
              (let* ((kt (hget m-pre "kv_tiering"))
                     (kt-end (hget m-end "kv_tiering"))
                     (rss-mb (r1 (/ (or (hget m-pre "rss_kb") 0) 1024.0)))
                     (peak-rss-mb (r1 (/ (or (hget m-pre "peak_rss_kb") 0) 1024.0)))
                     (peak-slabs (or (hget m-pre "peak_cow_slabs") 0))
                     (hbm-peak-mb (r1 (/ (or (hget m-pre "hbm_peak_bytes") 0) 1048576.0)))
                     (dram-live-pre (or (hget kt "dram_live_slabs") 0))
                     (dram-mb-pre (r1 (/ (or (hget kt "dram_live_bytes") 0) 1048576.0)))
                     (off-blks (or (hget kt "offloaded_blocks_total") 0))
                     (rst-blks (or (hget kt "restored_blocks_total") 0))
                     (rest-ev  (or (hget kt "restore_events") 0))
                     (rest-crit-ms (or (hget kt "restore_ms_total") 0.0))
                     (pf-hints (or (hget kt "async_prefetch_hints") 0))
                     (pf-start (or (hget kt "async_prefetch_started") 0))
                     (pf-comm  (or (hget kt "async_prefetch_commits") 0))
                     (pf-zst   (or (hget kt "async_prefetch_zero_stall_hits") 0))
                     (pf-pwa   (or (hget kt "async_prefetch_partial_waits") 0))
                     (pf-bg-ms (or (hget kt "async_prefetch_bg_copy_ms_total") 0.0))
                     (ooms     (or (hget m-pre "oom_rejected_requests") 0))
                     (hbm-after  (or (hget m-end "live_cow_slabs") -1))
                     (dram-after (or (hget kt-end "dram_live_slabs") -1))
                     (dedup-gb (r2 (/ (or (hget m-pre "lineage_kv_bytes_saved") 0) 1073741824.0))))
                (displayln "  [Exp N-B " label "] T1_8x4K=" (r1 p1-ms) "ms (~" t1-ptoks " tok/sess)"
                           " | 16-TurnResume=" (r1 p2-ms) "ms (cached=" tot-cached "/" tot-ptoks
                           ", restores=" tot-restores "/" rest-ev
                           ", crit_stall=" (r2 rest-crit-ms) "ms, bg_copy=" (r2 pf-bg-ms) "ms)"
                           (if ref-resumes
                             (string-append " | 0-ULP=" (number->string out-eq) "/16 out "
                                            (number->string log-eq) "/16 log")
                             " | (REF)")
                           " | bg_gpu=" bg-ok "/16 | ooms=" ooms)
                (displayln "    AsyncPF: hints=" pf-hints " started=" pf-start " commits=" pf-comm
                           " zero_stall=" pf-zst " partial_wait=" pf-pwa
                           " | DrainCheck: HBM_live=" hbm-after " DRAM_live=" dram-after)
                (displayln "    Memory [separated]: RSS=" rss-mb "MB (peak=" peak-rss-mb "MB)"
                           " | HBM peak=" peak-slabs "/760 slabs (" hbm-peak-mb "MB)"
                           " | DRAM pre-drain=" dram-live-pre " slabs (" dram-mb-pre "MB; off=" off-blks
                           " rst=" rst-blks " blks) | CumulAvoidedKVRead=" dedup-gb "GB")
                (force-output)
                (hash ("p2_ms" p2-ms) ("resumes" resumes) ("out_eq" out-eq) ("log_eq" log-eq)
                      ("crit_ms" rest-crit-ms) ("bg_ms" pf-bg-ms)
                      ("pf_start" pf-start) ("pf_comm" pf-comm) ("pf_zst" pf-zst) ("pf_pwa" pf-pwa)
                      ("ooms" ooms) ("hbm_after" hbm-after) ("dram_after" dram-after)
                      ("restores" rest-ev)))))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-model-suite serve-bin name model-dir dtype pinned-sla-ms)
  (displayln "\n====================================================================")
  (displayln "Phase N Eval: " name " (" dtype ") | Host: " (host-uptime))
  (displayln "====================================================================")
  (force-output)
  ;; Exp N-A: 3x Noisy-Startup ITL Budget Fault Injection (Static vs N1-SelfHeal vs Operator-Pinned).
  (let* ((na-stat (run-exp-na serve-bin model-dir dtype "Static-NoHeal" #f #f #f))
         (na-heal (run-exp-na serve-bin model-dir dtype "N1-SelfHeal" #t #f (hget na-stat "sse_res")))
         (na-pin  (run-exp-na serve-bin model-dir dtype "Operator-Pinned" #t pinned-sla-ms (hget na-stat "sse_res"))))
    (displayln "  => Exp N-A Summary: B_itl Static=" (r1 (hget na-stat "b_end")) "ms"
               " vs N1-SelfHeal=" (r1 (hget na-heal "b_start")) "->" (r1 (hget na-heal "b_end")) "ms"
               " (heals=" (hget na-heal "heals") ")"
               " | MAX ITL " (r1 (hget na-stat "max")) "ms -> " (r1 (hget na-heal "max")) "ms"
               " (" (r2 (/ (hget na-stat "max") (max 1.0 (hget na-heal "max")))) "x)"
               " | Operator-Pinned=" (r1 (hget na-pin "b_end")) "ms (heals=" (hget na-pin "heals") ")"
               " | 0-ULP=" (hget na-heal "sse_ok") "/4 & " (hget na-pin "sse_ok") "/4")
    (unless (and (= (hget na-stat "heals") 0)
                 (> (hget na-heal "heals") 0)
                 (< (hget na-heal "t1_end") (hget na-heal "t1_start"))
                 (= (hget na-pin "heals") 0)
                 (hget na-pin "pinned")
                 (< (abs (- (hget na-pin "b_end") (exact->inexact pinned-sla-ms))) 0.5)
                 (= (hget na-heal "sse_ok") 4)
                 (= (hget na-pin "sse_ok") 4)
                 (= (hget na-stat "live_end") 0)
                 (= (hget na-heal "live_end") 0)
                 (= (hget na-pin "live_end") 0))
      (error "Exp N-A invariant failed!" name na-stat na-heal na-pin)))
  ;; Exp N-B: Sync Restore (M) vs True-SMP Disjoint-Slab Async Prefetch (N) across 8 sessions / 16 turns.
  (let* ((nb-sync  (run-exp-nb serve-bin model-dir dtype "Sync-Restore(M)" #f #f))
         (nb-async (run-exp-nb serve-bin model-dir dtype "Async-Prefetch(N)" #t (hget nb-sync "resumes"))))
    (displayln "  => Exp N-B Summary: Critical-Path Restore Stall "
               (r2 (hget nb-sync "crit_ms")) "ms -> " (r2 (hget nb-async "crit_ms")) "ms"
               " (" (r2 (/ (max 0.01 (hget nb-sync "crit_ms")) (max 0.01 (hget nb-async "crit_ms")))) "x reduction)"
               " | AsyncPF started=" (hget nb-async "pf_start") " commits=" (hget nb-async "pf_comm")
               " zero_stall=" (hget nb-async "pf_zst") " bg_copy=" (r2 (hget nb-async "bg_ms")) "ms"
               " | 16-Turn Wall " (r1 (hget nb-sync "p2_ms")) "ms -> " (r1 (hget nb-async "p2_ms")) "ms"
               " | 0-ULP=" (hget nb-async "out_eq") "/16 out " (hget nb-async "log_eq") "/16 log"
               " | Drain HBM=" (hget nb-async "hbm_after") " DRAM=" (hget nb-async "dram_after"))
    (unless (and (= (hget nb-async "out_eq") 16)
                 (= (hget nb-async "log_eq") 16)
                 (= (hget nb-sync "ooms") 0)
                 (= (hget nb-async "ooms") 0)
                 (= (hget nb-sync "hbm_after") 0)
                 (= (hget nb-sync "dram_after") 0)
                 (= (hget nb-async "hbm_after") 0)
                 (= (hget nb-async "dram_after") 0)
                 (>= (hget nb-async "pf_start") 8)
                 (>= (hget nb-async "pf_comm") 8))
      (error "Exp N-B invariant failed!" name nb-sync nb-async)))
  (force-output))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (only (getenv "PHASE_N_ONLY" #f)))
    (displayln "=== Kontinuum Phase N Live Silicon & Adversarial Eval (Pure Gerbil) ===")
    (displayln "Start Host Load: " (host-uptime))
    (force-output)
    (unless (equal? only "3b")
      (run-model-suite serve-bin "Qwen2.5-0.5B-F16" ".cache/models/Qwen2.5-0.5B-Instruct" "fp16" 90))
    (unless (equal? only "0.5b")
      (run-model-suite serve-bin "Qwen2.5-3B-Q4_0" ".cache/models/Qwen2.5-3B-Instruct" "q4_0" 140))
    (displayln "\nEnd Host Load: " (host-uptime))
    (displayln "=== PHASE N SILICON EVAL COMPLETE ===")))

;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase M Pure-Gerbil Live Silicon & Adversarial Benchmark Suite (ADR-0010):
;;;   Exp M-A: Tight-HBM Two-Tier HBM<->DRAM Cold-KV Offload, Lossless Multi-Turn
;;;            Resume & Concurrent Slab Admission Backpressure Storm (`arena_blocks=360`,
;;;            4 distinct ~4K sessions = ~1,000 slabs = 2.8x HBM capacity!).
;;;            Compares Hard-Evict (`KONTINUUM_KV_OFFLOAD=0`) vs Two-Tier (`=1`),
;;;            verifying 4/4 bit-exact 0-ULP output & 152k logits FNV-64 parity,
;;;            0 OOM rejections under 4-way concurrent burst, and clean separated
;;;            memory reporting (RSS / Peak Active HBM Slabs / DRAM Offloaded Bytes /
;;;            Cumulative Avoided KV-Read Bytes).
;;;   Exp M-B: Online Closed-Loop Mixed-Wave ITL EWMA Self-Calibration ablation:
;;;            Open-Loop (Phase L, `KONTINUUM_PREFILL_CLOSED_LOOP=0`) vs Closed-Loop
;;;            (Phase M, `KONTINUUM_PREFILL_CLOSED_LOOP=1`) on 4x SSE Streaming Decode
;;;            + simultaneous 6.4K cold prefill storm + pure 6.5K C4 swarm throughput.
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

(def (launch-serve serve-bin port model-dir dtype arena-blocks max-seq kv-offload closed-loop)
  (let* ((env-pairs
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
                 (string-append "KONTINUUM_KV_OFFLOAD=" (if kv-offload "1" "0"))
                 (string-append "KONTINUUM_PREFILL_CLOSED_LOOP=" (if closed-loop "1" "0"))
                 "PATH=/usr/bin:/bin:/opt/homebrew/bin"))
         (proc (open-process
                 (list path: serve-bin
                       arguments: '("-:p8,max-heap=2G")
                       environment: env-pairs
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (wait-health port proc 120)
    proc))

;; Build 4 completely distinct ~4K-token session documents (zero cross-session prefix overlap).
(def (make-distinct-session-doc idx repeat-k)
  (let* ((tag (string-append "TENANT_" (number->string idx) "_RECORD"))
         (unit (string-append
                 "[" tag "] epoch=" (number->string (+ 100 idx))
                 " slab_tier=hbm_dram_0ulp invariant=dual_tier_conservation "
                 "audit_key=K" (number->string (* 37 (+ 1 idx)))
                 " metrics_policy=separate_rss_peak_slab_dram_and_cumulative_dedup.\n")))
    (string-append "SYSTEM CONTEXT FOR " tag ":\n" (str-repeat unit repeat-k))))

(def (make-c4-long-tasks tag repeat-k)
  (let* ((unit (string-append
                 "module kv_tier_spec: invariant tier_excl = hbm xor dram. "
                 "invariant closed_loop_itl = scale_ewma * t_pf(c) + t_dec(r) <= itl_budget_ms. "
                 "struct slab { uint32_t id; atomic_int32_t rc; uint16_t k[16][64]; uint16_t v[16][64]; }; "))
         (spine (string-append "Kontinuum Phase M ADR-0010 Specification (" tag "):\n" (str-repeat unit repeat-k)))
         (branch-a (string-append "Module A (" tag "): Two-Tier HBM<->DRAM offload + radix release.\n"))
         (branch-b (string-append "Module B (" tag "): Closed-loop mixed-wave ITL EWMA calibration.\n")))
    (list
      (hash ("id" "c4-1") ("prompt" "\nTask 1: Return JSON status.\n")
            ("nodes" (list (hash ("id" (string-append "sp-" tag)) ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("deps" '()) ("payload" spine))
                           (hash ("id" (string-append "ba-" tag)) ("version" 1) ("stratum" 1) ("suffix" #f) ("parents" (list (string-append "sp-" tag))) ("deps" '()) ("payload" branch-a))
                           (hash ("id" (string-append "q1-" tag)) ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" (list (string-append "ba-" tag))) ("deps" '()) ("payload" "Return concise JSON status."))))
            ("root" (string-append "q1-" tag)))
      (hash ("id" "c4-2") ("prompt" "\nTask 2: Return JSON checksum.\n")
            ("nodes" (list (hash ("id" (string-append "sp-" tag)) ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("deps" '()) ("payload" spine))
                           (hash ("id" (string-append "ba-" tag)) ("version" 1) ("stratum" 1) ("suffix" #f) ("parents" (list (string-append "sp-" tag))) ("deps" '()) ("payload" branch-a))
                           (hash ("id" (string-append "q2-" tag)) ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" (list (string-append "ba-" tag))) ("deps" '()) ("payload" "Return concise JSON checksum."))))
            ("root" (string-append "q2-" tag)))
      (hash ("id" "c4-3") ("prompt" "\nTask 3: Return JSON budget.\n")
            ("nodes" (list (hash ("id" (string-append "sp-" tag)) ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("deps" '()) ("payload" spine))
                           (hash ("id" (string-append "bb-" tag)) ("version" 1) ("stratum" 1) ("suffix" #f) ("parents" (list (string-append "sp-" tag))) ("deps" '()) ("payload" branch-b))
                           (hash ("id" (string-append "q3-" tag)) ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" (list (string-append "bb-" tag))) ("deps" '()) ("payload" "Return concise JSON budget."))))
            ("root" (string-append "q3-" tag)))
      (hash ("id" "c4-4") ("prompt" "\nTask 4: Return JSON summary.\n")
            ("nodes" (list (hash ("id" (string-append "sp-" tag)) ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("deps" '()) ("payload" spine))
                           (hash ("id" (string-append "bb-" tag)) ("version" 1) ("stratum" 1) ("suffix" #f) ("parents" (list (string-append "sp-" tag))) ("deps" '()) ("payload" branch-b))
                           (hash ("id" (string-append "q4-" tag)) ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" (list (string-append "bb-" tag))) ("deps" '()) ("payload" "Return concise JSON summary."))))
            ("root" (string-append "q4-" tag))))))

;; Exp M-A: Tight-HBM (360 slabs) 4-Session ~4K Multi-Turn Offload & Resume + 4-Way Concurrent Storm.
(def (run-exp-ma serve-bin model-dir dtype label kv-offload? ref-t2)
  (let* ((port (pick-free-port))
         (proc (launch-serve serve-bin port model-dir dtype 360 8192 kv-offload? #t))
         (pid (process-pid proc)))
    (try
      (let* ((docs (map (lambda (i) (make-distinct-session-doc i 95)) '(1 2 3 4)))
             (sids '("sess-m1" "sess-m2" "sess-m3" "sess-m4"))
             (t1-prompts '())
             (t2-res (make-vector 4 #f)))
        ;; Phase 1: Staggered Turn-1 populate (4 distinct ~4K sessions => ~1,000 slabs vs 360 HBM cap!).
        (let ((t-p1 (now-ms)))
          (let lp ((i 0))
            (when (< i 4)
              (let* ((doc (list-ref docs i))
                     (sid (list-ref sids i))
                     (p1 (string-append doc "\nTurn 1: Acknowledge tenant id in 1 line.\n"))
                     (pl (hash ("prompt" p1) ("max_tokens" 8) ("session_id" sid)
                               ("tool_ttl_ms" 600000) ("verify_logits_hash" #t))))
                (let-values (((st body) (http-json port "POST" "/v1/completions" pl)))
                  (unless (= st 200) (error "Exp M-A Turn 1 failed" label sid st body))
                  (let ((ptoks (or (hpath body "usage" "prompt_tokens") 0)))
                    (set! t1-prompts (cons ptoks t1-prompts)))))
              (lp (+ i 1))))
          (let* ((p1-ms (- (now-ms) t-p1))
                 (m-mid (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                 ;; Phase 2: Turn-2 Multi-Turn Resume across ALL 4 sessions (S1..S4)!
                 (t-p2 (now-ms))
                 (t2-cached 0)
                 (t2-restores 0)
                 (t2-rest-ms 0.0)
                 (t2-ptoks 0))
            (let lp2 ((i 0))
              (when (< i 4)
                (let* ((doc (list-ref docs i))
                       (sid (list-ref sids i))
                       (p2 (string-append doc "\nTurn 1: Acknowledge tenant id in 1 line.\n"
                                          "Turn 2: Emit concise JSON audit receipt for this tenant.\n"))
                       (pl (hash ("prompt" p2) ("max_tokens" 16) ("session_id" sid)
                                 ("tool_ttl_ms" 600000) ("verify_logits_hash" #t)))
                       (ts0 (now-ms)))
                  (let-values (((st body) (http-json port "POST" "/v1/completions" pl)))
                    (unless (= st 200) (error "Exp M-A Turn 2 failed" label sid st body))
                    (let* ((dt (- (now-ms) ts0))
                           (txt (or (hget (car (hget body "choices")) "text") ""))
                           (kmeta (hget body "kontinuum"))
                           (lh (or (hget kmeta "logits_chain_fnv64") ""))
                           (cached (or (hget kmeta "radix_ttl_cached_tokens") 0))
                           (rest? (eq? (hget kmeta "dram_restored") #t))
                           (rms (or (hget kmeta "dram_restore_ms") 0.0))
                           (pt (or (hpath body "usage" "prompt_tokens") 0)))
                      (set! t2-cached (+ t2-cached cached))
                      (set! t2-ptoks (+ t2-ptoks pt))
                      (when rest? (set! t2-restores (+ t2-restores 1)))
                      (set! t2-rest-ms (+ t2-rest-ms rms))
                      (vector-set! t2-res i (hash ("text" txt) ("logits" lh) ("ms" dt)
                                                  ("cached" cached) ("restored" rest?))))))
                (lp2 (+ i 1))))
            (let* ((p2-ms (- (now-ms) t-p2))
                   ;; Phase 3: Adversarial 4-Way Concurrent Tight-HBM Admission Storm (1,000 slabs vs 360 HBM!).
                   (t-st (now-ms))
                   (storm-docs (map (lambda (i) (make-distinct-session-doc (+ 20 i) 95)) '(1 2 3 4)))
                   (storm-ok 0)
                   (ths
                    (map (lambda (i)
                           (spawn
                             (lambda ()
                               (let ((pl (hash ("prompt" (string-append (list-ref storm-docs i)
                                                                        "\nConcurrent Storm: Reply OK.\n"))
                                               ("max_tokens" 8) ("disable_sharing" #t))))
                                 (let-values (((st body) (http-json port "POST" "/v1/completions" pl)))
                                   (cons st body))))))
                         '(0 1 2 3)))
                   (s-res (map thread-join! ths))
                   (storm-ms (- (now-ms) t-st)))
              (for-each (lambda (p) (when (= (car p) 200) (set! storm-ok (+ storm-ok 1)))) s-res)
              (let* ((m-end (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                     (out-eq 0)
                     (log-eq 0))
                (when ref-t2
                  (let lp3 ((i 0))
                    (when (< i 4)
                      (when (equal? (hget (vector-ref t2-res i) "text") (hget (vector-ref ref-t2 i) "text"))
                        (set! out-eq (+ out-eq 1)))
                      (when (equal? (hget (vector-ref t2-res i) "logits") (hget (vector-ref ref-t2 i) "logits"))
                        (set! log-eq (+ log-eq 1)))
                      (lp3 (+ i 1)))))
                (let* ((kt (hget m-end "kv_tiering"))
                       (rss-mb (r1 (/ (or (hget m-end "rss_kb") 0) 1024.0)))
                       (peak-rss-mb (r1 (/ (or (hget m-end "peak_rss_kb") 0) 1024.0)))
                       (live-slabs (or (hget m-end "live_cow_slabs") 0))
                       (peak-slabs (or (hget m-end "peak_cow_slabs") 0))
                       (hbm-peak-mb (r1 (/ (or (hget m-end "hbm_peak_bytes") 0) 1048576.0)))
                       (dram-live (or (hget kt "dram_live_slabs") 0))
                       (dram-mb (r1 (/ (or (hget kt "dram_live_bytes") 0) 1048576.0)))
                       (off-blks (or (hget kt "offloaded_blocks_total") 0))
                       (rst-blks (or (hget kt "restored_blocks_total") 0))
                       (off-ev (or (hget kt "offload_events") 0))
                       (rst-ev (or (hget kt "restore_events") 0))
                       (defers (or (hget kt "admission_defers") 0))
                       (ooms (or (hget m-end "oom_rejected_requests") 0))
                       (dedup-gb (r2 (/ (or (hget m-end "lineage_kv_bytes_saved") 0) 1073741824.0))))
                  (displayln "  [Exp M-A " label "] T1_4x5K=" (r1 p1-ms) "ms (~" (car t1-prompts) " tok/sess)"
                             " | T2_4xResume=" (r1 p2-ms) "ms (cached=" t2-cached "/" t2-ptoks
                             " tok, dram_restores=" t2-restores ", rest_ms=" (r2 t2-rest-ms) "ms)"
                             (if ref-t2
                               (string-append " | 0-ULP=" (number->string out-eq) "/4 out "
                                              (number->string log-eq) "/4 log")
                               " | (REF)")
                             " | Storm4x5K=" storm-ok "/4 OK (" (r1 storm-ms) "ms, ooms=" ooms
                             ", defers=" defers ")")
                  (displayln "    Memory [separated]: RSS=" rss-mb "MB (peak=" peak-rss-mb "MB)"
                             " | HBM live=" live-slabs " peak=" peak-slabs "/360 slabs (" hbm-peak-mb "MB)"
                             " | DRAM=" dram-live " live slabs (" dram-mb "MB; offloaded=" off-blks
                             " blks/" off-ev " ev, restored=" rst-blks " blks/" rst-ev " ev)"
                             " | CumulAvoidedKVRead=" dedup-gb "GB")
                  (force-output)
                  (hash ("t2_ms" p2-ms) ("t2_res" t2-res) ("cached" t2-cached)
                        ("restores" t2-restores) ("storm_ok" storm-ok) ("ooms" ooms)
                        ("defers" defers) ("out_eq" out-eq) ("log_eq" log-eq)
                        ("off_blks" off-blks) ("rst_blks" rst-blks))))))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

;; Exp M-B: Open-Loop (Phase L) vs Closed-Loop EWMA (Phase M) on Pure 6.5K + 4xSSE Mixed Storm.
(def (run-exp-mb serve-bin model-dir dtype label closed-loop? ref-pure ref-sse)
  (let* ((port (pick-free-port))
         (proc (launch-serve serve-bin port model-dir dtype 2048 8192 #t closed-loop?))
         (pid (process-pid proc)))
    (try
      (let* ((c4-tasks (make-c4-long-tasks "m64" 72))
             ;; Part 1: Pure-Prefill 6.5K 4-Agent C4 Swarm (Cold Start).
             (t0 (now-ms))
             (c4-ths
              (map (lambda (t)
                     (spawn
                       (lambda ()
                         (let ((pl (hash ("prompt" (hget t "prompt")) ("max_tokens" 16)
                                         ("execution_mode" "auto") ("verify_logits_hash" #t)
                                         ("context_graph" (hash ("session_id" (string-append "mb-" (hget t "id")))
                                                                ("root_id" (hget t "root"))
                                                                ("nodes" (hget t "nodes")))))))
                           (let-values (((st body) (http-json port "POST" "/v1/completions" pl)))
                             (unless (= st 200) (error "Exp M-B pure C4 failed" label st (json->string body)))
                             (hash ("text" (or (hget (car (hget body "choices")) "text") ""))
                                   ("logits" (or (hpath body "kontinuum" "logits_chain_fnv64") ""))
                                   ("ptoks" (or (hpath body "usage" "prompt_tokens") 0))))))))
                   c4-tasks))
             (c4-res (map thread-join! c4-ths))
             (pure-ms (- (now-ms) t0))
             ;; Part 2: 4x SSE Streaming Decode (32 tok) + simultaneous 6.4K cold prefill storm!
             (storm-doc (string-append "Adversarial unshared 6.4K prefill storm:\n"
                                       (str-repeat "protocol check: scale_ewma * T_pf(C) + T_dec(R) <= B_itl. " 220)
                                       "\nEmit 1-word status.\n"))
             (sse-prompts
              '("Explain deterministic floating-point reduction and COW slab safety in 2 sentences."
                "Explain two-tier HBM to DRAM KV cache tiering and radix refcount release in 2 sentences."
                "Explain closed-loop EWMA inter-token latency control for streaming LLMs in 2 sentences."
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
                    (unless (= st 200) (error "Exp M-B storm failed" label st (json->string body)))
                    body))))
             (sse-res (map thread-join! sse-ths))
             (_storm-body (thread-join! storm-th))
             (storm-ms (- (now-ms) ts0))
             (all-itls (sort-nums (apply append (map (lambda (r) (hget r "itls")) sse-res))))
             (n-itls (length all-itls))
             (_ (unless (> n-itls 0) (error "Exp M-B captured 0 SSE ITL samples" label)))
             (p50 (percentile all-itls 50))
             (p95 (percentile all-itls 95))
             (mx (if (pair? all-itls) (list-ref all-itls (- n-itls 1)) 0.0))
             (m (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
             (pc (hget m "prefill_coalescer"))
             (cfg (hget pc "adaptive_chunk_config"))
             (c4-ok (if ref-pure
                      (let lp ((a c4-res) (b ref-pure) (n 0))
                        (if (null? a) n
                          (lp (cdr a) (cdr b)
                              (if (and (equal? (hget (car a) "text") (hget (car b) "text"))
                                       (equal? (hget (car a) "logits") (hget (car b) "logits")))
                                (+ n 1) n))))
                      4))
             (sse-ok (if ref-sse
                       (let lp ((a sse-res) (b ref-sse) (n 0))
                         (if (null? a) n
                           (lp (cdr a) (cdr b)
                               (if (and (equal? (hget (car a) "text") (hget (car b) "text"))
                                        (equal? (hget (car a) "logits") (hget (car b) "logits")))
                                 (+ n 1) n))))
                       4)))
        (displayln "  [Exp M-B " label "] PureC4(" (hget (car c4-res) "ptoks") "tok)=" (r1 pure-ms) "ms (0-ULP=" c4-ok "/4)"
                   " | 4xSSE+6.4KStorm: ITL p50=" (r1 p50) "ms p95=" (r1 p95) "ms MAX=" (r1 mx) "ms"
                   " (budget=" (r1 (or (hget cfg "itl_budget_ms") 0.0)) "ms)"
                   " | StormWall=" (r1 storm-ms) "ms | SSE 0-ULP=" sse-ok "/4"
                   " | scale_ewma=" (r2 (or (hget cfg "pf_scale_ewma") 1.0))
                   " (fb=" (or (hget cfg "pf_feedback_updates") 0) ")"
                   " | waves=" (or (hget pc "adaptive_chunk_waves_total") 0)
                   " wide=" (or (hget pc "adaptive_chunk_waves_wide") 0)
                   " clamp=" (or (hget pc "adaptive_chunk_waves_clamped") 0))
        (force-output)
        (hash ("pure_ms" pure-ms) ("p50" p50) ("p95" p95) ("max" mx) ("storm_ms" storm-ms)
              ("c4_res" c4-res) ("sse_res" sse-res) ("c4_ok" c4-ok) ("sse_ok" sse-ok)))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-model-suite serve-bin name model-dir dtype)
  (displayln "\n====================================================================")
  (displayln "Phase M Eval: " name " (" dtype ") | Host: " (host-uptime))
  (displayln "====================================================================")
  (force-output)
  ;; Exp M-A: Hard-Evict vs Two-Tier HBM<->DRAM under tight arena_blocks=360.
  (let* ((ma-evict (run-exp-ma serve-bin model-dir dtype "Hard-Evict" #f #f))
         (ma-tier  (run-exp-ma serve-bin model-dir dtype "Two-Tier" #t (hget ma-evict "t2_res"))))
    (displayln "  => Exp M-A Turn-2 Resume Speedup: "
               (r2 (/ (hget ma-evict "t2_ms") (max 1.0 (hget ma-tier "t2_ms")))) "x"
               " (" (r1 (hget ma-evict "t2_ms")) "ms -> " (r1 (hget ma-tier "t2_ms")) "ms)"
               " | 0-ULP=" (hget ma-tier "out_eq") "/4 out " (hget ma-tier "log_eq") "/4 log"
               " | Storm=" (hget ma-tier "storm_ok") "/4 OK (ooms=" (hget ma-tier "ooms")
               ", defers=" (hget ma-tier "defers") ")")
    (unless (and (= (hget ma-tier "out_eq") 4) (= (hget ma-tier "log_eq") 4)
                 (= (hget ma-tier "storm_ok") 4) (= (hget ma-tier "ooms") 0)
                 (> (hget ma-tier "off_blks") 0) (> (hget ma-tier "rst_blks") 0))
      (error "Exp M-A invariant failed!" name ma-tier)))
  ;; Exp M-B: Open-Loop Phase L vs Closed-Loop Phase M EWMA ITL.
  (let* ((mb-open   (run-exp-mb serve-bin model-dir dtype "Open-Loop(L)" #f #f #f))
         (mb-closed (run-exp-mb serve-bin model-dir dtype "Closed-Loop(M)" #t
                                (hget mb-open "c4_res") (hget mb-open "sse_res"))))
    (displayln "  => Exp M-B Mixed-Wave MAX ITL Improvement: "
               (r2 (/ (hget mb-open "max") (max 1.0 (hget mb-closed "max")))) "x tighter"
               " (" (r1 (hget mb-open "max")) "ms -> " (r1 (hget mb-closed "max")) "ms)"
               " | Pure 6.5K delta=" (r1 (- (hget mb-closed "pure_ms") (hget mb-open "pure_ms"))) "ms"
               " | 0-ULP: C4=" (hget mb-closed "c4_ok") "/4 SSE=" (hget mb-closed "sse_ok") "/4")
    (unless (and (= (hget mb-closed "c4_ok") 4) (= (hget mb-closed "sse_ok") 4))
      (error "Exp M-B 0-ULP parity failed!" name mb-closed)))
  (force-output))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (only (getenv "PHASE_M_ONLY" #f)))
    (displayln "=== Kontinuum Phase M Live Silicon & Adversarial Eval (Pure Gerbil) ===")
    (displayln "Start Host Load: " (host-uptime))
    (force-output)
    (unless (equal? only "3b")
      (run-model-suite serve-bin "Qwen2.5-0.5B-F16" ".cache/models/Qwen2.5-0.5B-Instruct" "fp16"))
    (unless (equal? only "0.5b")
      (run-model-suite serve-bin "Qwen2.5-3B-Q4_0" ".cache/models/Qwen2.5-3B-Instruct" "q4_0"))
    (displayln "\nEnd Host Load: " (host-uptime))
    (displayln "=== PHASE M SILICON EVAL COMPLETE ===")))

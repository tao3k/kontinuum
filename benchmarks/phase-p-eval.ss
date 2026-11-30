;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase P Pure-Gerbil ABBA-Interleaved Live Silicon & Adversarial Suite (ADR-0011 Part II):
;;;   Exp P-0: ABBA Interleaved C11 Host-DRAM Slab Pool Transfer Bandwidth Micro-Probe
;;;            (12K geometries: 720x192KB = 135MB [0.5B] and 720x576KB = 405MB [3B], 8 cycles).
;;;   Exp P-A: ABBA Interleaved Live HTTP/SSE `Unpooled(O)` vs `Zero-Fault DRAM Pool(P1)`
;;;            on Tight-HBM (`arena_blocks=760`) 8-Session / 16-Turn 4K Multi-Turn Cycling
;;;            (cancels linear ambient host-load drift per Lean Theorem 68!).
;;;   Exp P-B: ABBA Interleaved Unified 11.5K/12K Long-Context Multi-Agent Convergence
;;;            (`max_seq_len=16384`, `arena_blocks=1600`, 2x11.5K C4 spines x 2 agents = 4 agents
;;;            Turn-1 cold + Turn-2 resume + concurrent 32-tok SSE streaming victim):
;;;            `Baseline(fixed-64, unshared, Hard-Evict, w=0)` vs
;;;            `Unified-Phase-P(C4 Single-Flight + Adaptive Closed-Loop/N1 + O1 Cost-Gated P1 Pool + Auto)`.
;;; Zero Python dependencies — strictly sealed 5-route OpenAI HTTP/1.1 + SSE API.

(import "lib/eval-http.ss"
        (only-in :tao3k/kontinuum/csrc/ffi c-kont-bench-dram-pool-cycles))

(def (launch-serve serve-bin port model-dir dtype arena-blocks max-seq extra-env)
  (launch-serve-env serve-bin port model-dir dtype arena-blocks max-seq extra-env 180))

(def (make-tenant-doc prefix idx repeat-k)
  (let* ((tag (string-append prefix "_T" (number->string idx)))
         (unit (string-append
                 "[" tag "] epoch=" (number->string (+ 400 idx))
                 " policy=zero_fault_dram_pool invariant=abba_drift_free_0ulp "
                 "audit_sig=P" (number->string (* 47 (+ 1 idx)))
                 " accounting=separate_rss_hbm_dram_pool_and_cumulative_kv_reads.\n")))
    (string-append "TENANT DOCUMENT FOR " tag ":\n" (str-repeat unit repeat-k))))

;; ============================================================================
;; Exp P-0: ABBA Interleaved C11 12K-Geometry DRAM Pool Transfer Micro-Probe
;; ============================================================================
(def (run-exp-p0 label n-blocks block-bytes cycles)
  (let* ((total-gb (/ (* 2.0 cycles n-blocks block-bytes) 1073741824.0))
         (run-one
          (lambda (pooled?)
            (let* ((t0 (now-ms))
                   (cs (c-kont-bench-dram-pool-cycles n-blocks block-bytes cycles (if pooled? 1 0)))
                   (dt (- (now-ms) t0)))
              (cons dt cs))))
         ;; ABBA ordering cancels linear ambient host-load drift identically (Lean Theorem 68)!
         (a0 (run-one #f))
         (b1 (run-one #t))
         (b2 (run-one #t))
         (a3 (run-one #f))
         (mean-a (* 0.5 (+ (car a0) (car a3))))
         (mean-b (* 0.5 (+ (car b1) (car b2))))
         (gbps-a (/ total-gb (max 0.0001 (/ mean-a 1000.0))))
         (gbps-b (/ total-gb (max 0.0001 (/ mean-b 1000.0))))
         (spd (/ mean-a (max 0.01 mean-b))))
    (unless (and (= (cdr a0) (cdr b1)) (= (cdr b1) (cdr b2)) (= (cdr b2) (cdr a3)) (> (cdr a0) 0))
      (error "Exp P-0 checksum mismatch!" label a0 b1 b2 a3))
    (displayln "  [Exp P-0 ABBA " label "] (" n-blocks " slabs x " (quotient block-bytes 1024)
               "KB x " cycles " cyc = " (r2 total-gb) "GB moved)")
    (displayln "    Unpooled(A0,A3)=" (r1 (car a0)) "ms, " (r1 (car a3)) "ms -> mean=" (r1 mean-a)
               "ms (" (r2 gbps-a) " GB/s)"
               " | Pooled(B1,B2)=" (r1 (car b1)) "ms, " (r1 (car b2)) "ms -> mean=" (r1 mean-b)
               "ms (" (r2 gbps-b) " GB/s) | Speedup=" (r2 spd) "x | 0-ULP checksum=OK")
    (force-output)
    (hash ("mean_a" mean-a) ("mean_b" mean-b) ("gbps_a" gbps-a) ("gbps_b" gbps-b) ("spd" spd))))

;; ============================================================================
;; Exp P-A: ABBA Live HTTP/SSE Unpooled(O) vs Zero-Fault Pool(P1) (8-Sess / 16-Turn)
;; ============================================================================
(def (run-exp-pa-arm serve-bin model-dir dtype slot-tag pooled? ref-resumes)
  (let* ((port (pick-free-port))
         (extra (list "KONTINUUM_PREFILL_CHUNK_MODE=adaptive"
                      "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                      "KONTINUUM_KV_OFFLOAD=1"
                      "KONTINUUM_KV_ASYNC_PREFETCH=0"
                      (string-append "KONTINUUM_KV_DRAM_POOL=" (if pooled? "1" "0"))))
         (proc (launch-serve serve-bin port model-dir dtype 760 8192 extra))
         (pid (process-pid proc)))
    (try
      (let* ((n-sess 8)
             (docs (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (make-tenant-doc "PA4K" i 72) acc)))))
             (sids (let lp ((i 1) (acc '()))
                     (if (> i n-sess) (reverse acc)
                       (lp (+ i 1) (cons (string-append "pa-s" (number->string i)) acc)))))
             (resumes (make-vector 16 #f)))
        ;; Populate 8 distinct ~4K sessions (~2,000 slabs vs 760 HBM).
        (let lp ((i 0))
          (when (< i n-sess)
            (let-values (((st body)
                          (http-json port "POST" "/v1/completions"
                            (hash ("prompt" (string-append (list-ref docs i)
                                                           "\nTurn 1: Confirm tenant epoch in 1 line.\n"))
                                  ("max_tokens" 6) ("session_id" (list-ref sids i))
                                  ("tool_ttl_ms" 600000) ("verify_logits_hash" #t)))))
              (unless (= st 200) (error "Exp P-A Turn 1 failed" slot-tag i st body)))
            (lp (+ i 1))))
        ;; Measure steady-state 16-turn offload+restore cycling!
        (let* ((m0 (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
               (off0 (or (hpath m0 "kv_tiering" "offload_ms_total") 0.0))
               (rst0 (or (hpath m0 "kv_tiering" "restore_ms_total") 0.0))
               (t0 (now-ms)))
          (let rlp ((turn 0))
            (when (< turn 16)
              (let* ((idx (modulo turn n-sess))
                     (round-no (+ 2 (quotient turn n-sess)))
                     (doc (list-ref docs idx))
                     (sid (list-ref sids idx))
                     (p-res (if (= round-no 2)
                              (string-append doc "\nTurn 1: Confirm tenant epoch in 1 line.\n"
                                             "Turn 2: Emit concise JSON pool receipt.\n")
                              (string-append doc "\nTurn 1: Confirm tenant epoch in 1 line.\n"
                                             "Turn 2: Emit concise JSON pool receipt.\n"
                                             "Turn 3: Confirm zero-fault pool OK.\n"))))
                (let-values (((st body)
                              (http-json port "POST" "/v1/completions"
                                (hash ("prompt" p-res) ("max_tokens" 10) ("session_id" sid)
                                      ("tool_ttl_ms" (if (= round-no 3) 1200 600000))
                                      ("verify_logits_hash" #t)))))
                  (unless (= st 200) (error "Exp P-A Resume failed" slot-tag turn st body))
                  (let* ((txt (or (hget (car (hget body "choices")) "text") ""))
                         (lh (or (hpath body "kontinuum" "logits_chain_fnv64") "")))
                    (vector-set! resumes turn (hash ("text" txt) ("logits" lh))))))
              (rlp (+ turn 1))))
          (let* ((wall (- (now-ms) t0))
                 (m1 (let-values (((_s b) (http-json port "GET" "/metrics" #f))) b))
                 (_ (thread-sleep! 1.4))
                 (_ping (http-json port "POST" "/v1/completions"
                          (hash ("prompt" "Drain check.") ("max_tokens" 1) ("disable_sharing" #t))))
                 (m-end (get-metrics port))
                 (kt (hget m1 "kv_tiering"))
                 (kt-end (hget m-end "kv_tiering"))
                 (off-dt (- (or (hget kt "offload_ms_total") 0.0) off0))
                 (rst-dt (- (or (hget kt "restore_ms_total") 0.0) rst0))
                 (xfer-ms (+ off-dt rst-dt))
                 (hits (or (hget kt "dram_pool_hits") 0))
                 (misses (or (hget kt "dram_pool_misses") 0))
                 (pool-alloc (or (hget kt "dram_pool_alloc_slabs") 0))
                 (pool-free (or (hget kt "dram_pool_free_slabs") 0))
                 (pool-trim-alloc (or (hget kt-end "dram_pool_alloc_slabs") -1))
                 (pool-trim-free (or (hget kt-end "dram_pool_free_slabs") -1))
                 (rate (or (hget kt "copy_ms_per_slab_ewma") 0.0))
                 (rss-mb (r1 (/ (or (hget m1 "rss_kb") 0) 1024.0)))
                 (pk-rss (r1 (/ (or (hget m1 "peak_rss_kb") 0) 1024.0)))
                 (hbm-end (or (hget m-end "live_cow_slabs") -1))
                 (dram-end (or (hget kt-end "dram_live_slabs") -1))
                 (ooms (or (hget m1 "oom_rejected_requests") 0))
                 (eq-n (if ref-resumes
                         (let lp ((i 0) (n 0))
                           (if (>= i 16) n
                             (lp (+ i 1)
                                 (if (and (equal? (hget (vector-ref resumes i) "text")
                                                  (hget (vector-ref ref-resumes i) "text"))
                                          (equal? (hget (vector-ref resumes i) "logits")
                                                  (hget (vector-ref ref-resumes i) "logits")))
                                   (+ n 1) n))))
                         16)))
            (displayln "  [Exp P-A " slot-tag "] 16T_Wall=" (r1 wall) "ms | Xfer(off+rst)=" (r1 xfer-ms)
                       "ms (off=" (r1 off-dt) " rst=" (r1 rst-dt) ", rate=" (r4 rate) "ms/blk)"
                       " | Pool hits=" hits " misses=" misses " warm=" pool-alloc "/" pool-free
                       " trim=" pool-trim-alloc "/" pool-trim-free
                       " | RSS=" rss-mb "/" pk-rss "MB | 0-ULP=" eq-n "/16 | ooms=" ooms
                       " | Drain HBM=" hbm-end " DRAM=" dram-end)
            (force-output)
            (hash ("wall" wall) ("xfer" xfer-ms) ("off" off-dt) ("rst" rst-dt)
                  ("hits" hits) ("misses" misses) ("pool_alloc" pool-alloc) ("pool_free" pool-free)
                  ("pool_trim_alloc" pool-trim-alloc) ("pool_trim_free" pool-trim-free)
                  ("rate" rate) ("resumes" resumes) ("eq" eq-n) ("ooms" ooms)
                  ("hbm_end" hbm-end) ("dram_end" dram-end) ("rss" rss-mb) ("pk_rss" pk-rss)))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

;; ============================================================================
;; Exp P-B: ABBA Unified 11.5K/12K Multi-Agent Convergence + Live SSE Victim
;; ============================================================================
(def (make-12k-c4-agent-tasks)
  (let* ((spine1 (make-tenant-doc "PB12K_REPO1" 1 214))
         (spine2 (make-tenant-doc "PB12K_REPO2" 2 214))
         (mk (lambda (id sp-id spine role q)
               (hash ("id" id) ("sid" (string-append "pb-" id))
                     ("sp_id" sp-id) ("spine" spine) ("role" role) ("q" q)))))
    (list
      (mk "a1" "repo1-sp" spine1 "Agent 1 (Verifier): verify 0-ULP invariants.\n"
          "\nTask A1: Emit concise JSON verification status.\n")
      (mk "a2" "repo1-sp" spine1 "Agent 2 (Auditor): audit slab conservation.\n"
          "\nTask A2: Emit concise JSON audit checksum.\n")
      (mk "a3" "repo2-sp" spine2 "Agent 3 (Planner): plan DRAM pool budget.\n"
          "\nTask A3: Emit concise JSON budget summary.\n")
      (mk "a4" "repo2-sp" spine2 "Agent 4 (Guard): check SSE ITL bounds.\n"
          "\nTask A4: Emit concise JSON guard report.\n"))))

(def (run-exp-pb-arm serve-bin model-dir dtype slot-tag unified? ref-t1 ref-t2 ref-sse)
  (let* ((port (pick-free-port))
         (extra (if unified?
                  '("KONTINUUM_PREFILL_CHUNK_MODE=adaptive"
                    "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                    "KONTINUUM_ITL_SELF_HEAL=1"
                    "KONTINUUM_KV_OFFLOAD=1"
                    "KONTINUUM_KV_DRAM_POOL=1"
                    "KONTINUUM_KV_ASYNC_PREFETCH=1"
                    "KONTINUUM_KV_PREFETCH_GATE=cost")
                  '("KONTINUUM_PREFILL_CHUNK_MODE=fixed"
                    "KONTINUUM_PREFILL_CLOSED_LOOP=0"
                    "KONTINUUM_KV_OFFLOAD=0"
                    "KONTINUUM_KV_DRAM_POOL=0"
                    "KONTINUUM_KV_ASYNC_PREFETCH=0")))
         (proc (launch-serve serve-bin port model-dir dtype 1600 16384 extra))
         (pid (process-pid proc)))
    (try
      (let* ((tasks (make-12k-c4-agent-tasks))
             (build-pl
              (lambda (t turn-suffix ttl-ms)
                (let ((p-tail (string-append (hget t "q") turn-suffix)))
                  (if unified?
                    (hash ("prompt" p-tail) ("max_tokens" 10)
                          ("execution_mode" "auto") ("verify_logits_hash" #t)
                          ("session_id" (hget t "sid")) ("tool_ttl_ms" ttl-ms)
                          ("context_graph"
                           (hash ("session_id" (hget t "sid"))
                                 ("root_id" (string-append "r-" (hget t "id")))
                                 ("nodes"
                                  (list (hash ("id" (hget t "sp_id")) ("version" 1) ("stratum" 0)
                                              ("suffix" #t) ("parents" '()) ("deps" '())
                                              ("payload" (hget t "spine")))
                                        (hash ("id" (string-append "r-" (hget t "id"))) ("version" 1) ("stratum" 1)
                                              ("suffix" #f) ("parents" (list (hget t "sp_id"))) ("deps" '())
                                              ("payload" (hget t "role"))))))))
                    (hash ("prompt" (string-append (hget t "spine") "\n" (hget t "role") p-tail))
                          ("max_tokens" 10) ("execution_mode" "w0")
                          ("disable_sharing" #t) ("verify_logits_hash" #t))))))
             (t-all0 (now-ms))
             ;; Turn 1: 4 concurrent ~11.5K agents (2 distinct repo spines x 2 agents each!) via `:std/sync/wg`.
             (t1-res
              (run-parallel
                (map (lambda (t)
                       (lambda ()
                         (let-values (((st body) (http-json port "POST" "/v1/completions"
                                                            (build-pl t "" 600000))))
                           (unless (= st 200) (error "Exp P-B T1 failed" slot-tag (hget t "id") st body))
                           (hash ("text" (or (hget (car (hget body "choices")) "text") ""))
                                 ("logits" (or (hpath body "kontinuum" "logits_chain_fnv64") ""))
                                 ("ptoks" (or (hpath body "usage" "prompt_tokens") 0))))))
                     tasks)))
             (t1-ms (- (now-ms) t-all0))
             ;; Turn 2: 4 agents resume concurrently WITH a live 32-token SSE streaming victim!
             (t2-0 (now-ms))
             (t2-all
              (run-parallel
                (cons
                  (lambda ()
                    (http-sse-stream port "/v1/completions"
                      (hash ("prompt" "Explain zero-page-fault DRAM slab pooling and C4 prefix sharing in 2 sentences.")
                            ("max_tokens" 32) ("stream" #t)
                            ("disable_sharing" #t) ("verify_logits_hash" #t))))
                  (map (lambda (t)
                         (lambda ()
                           (thread-sleep! 0.05)
                           (let-values (((st body) (http-json port "POST" "/v1/completions"
                                                              (build-pl t "Turn 2: Confirm final status.\n" 1200))))
                             (unless (= st 200) (error "Exp P-B T2 failed" slot-tag (hget t "id") st body))
                             (hash ("text" (or (hget (car (hget body "choices")) "text") ""))
                                   ("logits" (or (hpath body "kontinuum" "logits_chain_fnv64") ""))))))
                       tasks))))
             (sse-res (car t2-all))
             (t2-res (cdr t2-all))
             (t2-ms (- (now-ms) t2-0))
             (wall (+ t1-ms t2-ms))
             (itls (sort-nums (hget sse-res "itls")))
             (n-itls (length itls))
             (v-p50 (percentile itls 50))
             (v-p95 (percentile itls 95))
             (v-max (if (> n-itls 0) (list-ref itls (- n-itls 1)) 0.0))
             (m1 (get-metrics port))
             (_ (thread-sleep! 1.4))
             (_ping (http-json port "POST" "/v1/completions"
                      (hash ("prompt" "Drain check.") ("max_tokens" 1) ("disable_sharing" #t))))
             (m-end (get-metrics port))
             (kt (hget m1 "kv_tiering"))
             (kt-end (hget m-end "kv_tiering"))
             (pc (hget m1 "prefill_coalescer"))
             (sf-forks (or (hget pc "single_flight_follower_forks") 0))
             (gsp-hits (or (hget m1 "global_spine_hits") 0))
             (pool-hits (or (hget kt "dram_pool_hits") 0))
             (pool-warm (or (hget kt "dram_pool_alloc_slabs") 0))
             (pool-trim (or (hget kt-end "dram_pool_alloc_slabs") -1))
             (pf-zst (or (hget kt "async_prefetch_zero_stall_hits") 0))
             (pk-hbm (or (hget m1 "peak_cow_slabs") 0))
             (rss-mb (r1 (/ (or (hget m1 "rss_kb") 0) 1024.0)))
             (pk-rss (r1 (/ (or (hget m1 "peak_rss_kb") 0) 1024.0)))
             (kv-saved-mb (r1 (/ (or (hget m1 "lineage_kv_bytes_saved") 0) 1048576.0)))
             (hbm-end (or (hget m-end "live_cow_slabs") -1))
             (dram-end (or (hget kt-end "dram_live_slabs") -1))
             (ooms (or (hget m1 "oom_rejected_requests") 0))
             (sse-ok (if (and ref-sse
                              (equal? (hget sse-res "text") (hget ref-sse "text"))
                              (equal? (hget sse-res "logits") (hget ref-sse "logits")))
                       1 (if ref-sse 0 1)))
             (cnt-eq (lambda (a b)
                       (if (not b) 4
                         (let lp ((xs a) (ys b) (n 0))
                           (if (null? xs) n
                             (lp (cdr xs) (cdr ys)
                                 (if (and (equal? (hget (car xs) "text") (hget (car ys) "text"))
                                          (equal? (hget (car xs) "logits") (hget (car ys) "logits")))
                                   (+ n 1) n)))))))
             (t1-ok (cnt-eq t1-res ref-t1))
             (t2-ok (cnt-eq t2-res ref-t2)))
        (displayln "  [Exp P-B " slot-tag "] 12K_4Agent(~" (hget (car t1-res) "ptoks") "t): T1=" (r1 t1-ms)
                   "ms T2=" (r1 t2-ms) "ms Total=" (r1 wall) "ms"
                   " | SSE ITL p50=" (r1 v-p50) " p95=" (r1 v-p95) " MAX=" (r1 v-max) "ms"
                   " | sf_forks=" sf-forks " gsp_hits=" gsp-hits " pool_hits=" pool-hits " warm/trim=" pool-warm "/" pool-trim
                   " pf_0st=" pf-zst
                   " | pkHBM=" pk-hbm " RSS=" rss-mb "/" pk-rss "MB kvReadSaved=" kv-saved-mb "MB"
                   " | 0-ULP T1=" t1-ok "/4 T2=" t2-ok "/4 SSE=" sse-ok "/1"
                   " | ooms=" ooms " Drain HBM=" hbm-end " DRAM=" dram-end)
        (force-output)
        (hash ("wall" wall) ("t1_ms" t1-ms) ("t2_ms" t2-ms)
              ("v_p50" v-p50) ("v_p95" v-p95) ("v_max" v-max)
              ("t1_res" t1-res) ("t2_res" t2-res) ("sse_res" sse-res)
              ("t1_ok" t1-ok) ("t2_ok" t2-ok) ("sse_ok" sse-ok)
              ("sf_forks" sf-forks) ("gsp_hits" gsp-hits) ("pool_hits" pool-hits)
              ("pool_warm" pool-warm) ("pool_trim" pool-trim)
              ("pk_hbm" pk-hbm) ("rss" rss-mb) ("pk_rss" pk-rss) ("kv_saved_mb" kv-saved-mb)
              ("ooms" ooms) ("hbm_end" hbm-end) ("dram_end" dram-end)))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-model-suite serve-bin name model-dir dtype)
  (displayln "\n====================================================================")
  (displayln "Phase P ABBA Eval: " name " (" dtype ") | Host: " (host-uptime))
  (displayln "====================================================================")
  (force-output)
  ;; Exp P-A: ABBA (U0 -> P1 -> P2 -> U3) Unpooled vs Zero-Fault Pool on live 8-sess/16-turn cycling!
  (let* ((u0 (run-exp-pa-arm serve-bin model-dir dtype "U0-Unpooled" #f #f))
         (p1 (run-exp-pa-arm serve-bin model-dir dtype "P1-Pooled"   #t (hget u0 "resumes")))
         (p2 (run-exp-pa-arm serve-bin model-dir dtype "P2-Pooled"   #t (hget u0 "resumes")))
         (u3 (run-exp-pa-arm serve-bin model-dir dtype "U3-Unpooled" #f (hget u0 "resumes")))
         (xfer-u (* 0.5 (+ (hget u0 "xfer") (hget u3 "xfer"))))
         (xfer-p (* 0.5 (+ (hget p1 "xfer") (hget p2 "xfer"))))
         (wall-u (* 0.5 (+ (hget u0 "wall") (hget u3 "wall"))))
         (wall-p (* 0.5 (+ (hget p1 "wall") (hget p2 "wall")))))
    (displayln "  => Exp P-A ABBA Summary: DRAM Xfer(off+rst) Unpooled=" (r1 xfer-u) "ms -> Pooled=" (r1 xfer-p)
               "ms (" (r2 (/ xfer-u (max 0.1 xfer-p))) "x faster)"
               " | 16T Wall " (r1 wall-u) "ms -> " (r1 wall-p) "ms"
               " | PoolHits=" (hget p1 "hits") "/" (hget p2 "hits")
               " | 0-ULP=" (hget p1 "eq") "/16 & " (hget p2 "eq") "/16")
    (unless (and (= (hget p1 "eq") 16) (= (hget p2 "eq") 16) (= (hget u3 "eq") 16)
                 (= (hget p1 "ooms") 0) (= (hget p2 "ooms") 0)
                 (= (hget p1 "hbm_end") 0) (= (hget p1 "dram_end") 0)
                 (= (hget p2 "hbm_end") 0) (= (hget p2 "dram_end") 0)
                 (= (hget p1 "pool_trim_alloc") 0) (= (hget p2 "pool_trim_alloc") 0)
                 (> (hget p1 "hits") 0) (> (hget p2 "hits") 0))
      (error "Exp P-A invariant failed!" name u0 p1 p2 u3)))
  ;; Exp P-B: ABBA (Base0 -> Uni1 -> Uni2 -> Base3) Unified 11.5K/12K Multi-Agent Convergence!
  (let* ((b0 (run-exp-pb-arm serve-bin model-dir dtype "Base0"    #f #f #f #f))
         (u1 (run-exp-pb-arm serve-bin model-dir dtype "Unified1" #t #f #f (hget b0 "sse_res")))
         (u2 (run-exp-pb-arm serve-bin model-dir dtype "Unified2" #t (hget u1 "t1_res") (hget u1 "t2_res") (hget b0 "sse_res")))
         (b3 (run-exp-pb-arm serve-bin model-dir dtype "Base3"    #f (hget b0 "t1_res") (hget b0 "t2_res") (hget b0 "sse_res")))
         (wall-b (* 0.5 (+ (hget b0 "wall") (hget b3 "wall"))))
         (wall-u (* 0.5 (+ (hget u1 "wall") (hget u2 "wall"))))
         (max-b  (* 0.5 (+ (hget b0 "v_max") (hget b3 "v_max"))))
         (max-u  (* 0.5 (+ (hget u1 "v_max") (hget u2 "v_max")))))
    (displayln "  => Exp P-B 12K ABBA Summary: Total E2E Base=" (r1 wall-b) "ms -> Unified=" (r1 wall-u)
               "ms (" (r2 (/ wall-b (max 1.0 wall-u))) "x speedup)"
               " | SSE MAX ITL Base=" (r1 max-b) "ms -> Unified=" (r1 max-u) "ms"
               " | sf_forks=" (hget u1 "sf_forks") "/" (hget u2 "sf_forks")
               " | 0-ULP Unified(U1==U2) T1=" (hget u2 "t1_ok") "/4 T2=" (hget u2 "t2_ok")
               "/4 SSE(vs Base)=" (hget u1 "sse_ok") "/1 & " (hget u2 "sse_ok") "/1")
    (unless (and (= (hget u2 "t1_ok") 4) (= (hget u2 "t2_ok") 4)
                 (= (hget b3 "t1_ok") 4) (= (hget b3 "t2_ok") 4)
                 (= (hget u1 "sse_ok") 1) (= (hget u2 "sse_ok") 1)
                 (= (hget u1 "ooms") 0) (= (hget u2 "ooms") 0)
                 (= (hget u1 "hbm_end") 0) (= (hget u1 "dram_end") 0)
                 (= (hget u2 "hbm_end") 0) (= (hget u2 "dram_end") 0)
                 (= (hget u1 "pool_trim") 0) (= (hget u2 "pool_trim") 0)
                 (>= (+ (hget u1 "sf_forks") (hget u1 "gsp_hits")) 2)
                 (>= (+ (hget u2 "sf_forks") (hget u2 "gsp_hits")) 2))
      (error "Exp P-B 12K invariant failed!" name b0 u1 u2 b3)))
  (force-output))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (only (getenv "PHASE_P_ONLY" #f)))
    (displayln "=== Kontinuum Phase P ABBA-Interleaved Live Silicon & Adversarial Eval (Pure Gerbil) ===")
    (displayln "Start Host Load: " (host-uptime))
    (force-output)
    (unless (equal? only "skip-p0")
      (displayln "\n--- Exp P-0: Direct C11 ABBA 12K-Geometry DRAM Slab Pool Bandwidth Micro-Probe ---")
      (run-exp-p0 "0.5B-F16-12K" 720 196608 8)
      (run-exp-p0 "3B-Q4_0-12K"  720 589824 8))
    (unless (equal? only "3b")
      (run-model-suite serve-bin "Qwen2.5-0.5B-F16" ".cache/models/Qwen2.5-0.5B-Instruct" "fp16"))
    (unless (equal? only "0.5b")
      (run-model-suite serve-bin "Qwen2.5-3B-Q4_0" ".cache/models/Qwen2.5-3B-Instruct" "q4_0"))
    (displayln "\nEnd Host Load: " (host-uptime))
    (displayln "=== PHASE P SILICON EVAL COMPLETE ===")))

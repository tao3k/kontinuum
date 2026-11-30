;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase Q Pure-Gerbil ABBA-Interleaved Live Silicon Suite (ADR-0012):
;;;   Exp Q-0: ABBA Interleaved C11 4-Sibling 12K COW-Dedup vs Flat Offload+Restore Micro-Probe
;;;            (4 siblings x [720 shared + 8 priv] slabs x 6 cycles on 0.5B-F16 192KB & 3B-Q4 576KB).
;;;   Exp Q-A: ABBA Interleaved Live HTTP/SSE `Flat-Pool(P1)` vs `COW-Dedup + Group-Spill(Q1+Q2)`
;;;            on Tight-HBM (`arena_blocks=760`) 4-Repo x 3-Agent (12-Session, 24-Turn) 4K Swarm Cycling.
;;;   Exp Q-B: ABBA Interleaved Live HTTP/SSE `Flat-Pool(P1)` vs `COW-Dedup + Group-Spill(Q1+Q2)`
;;;            on Tight-HBM (`arena_blocks=1600`, `max_seq=16384`) 3-Repo x 2-Agent (6-Agent)
;;;            11.6K Oversubscribed Swarm + Live 32-Token SSE Victim.
;;; Zero Python dependencies — strictly sealed 5-route OpenAI HTTP/1.1 + SSE API.

(import "lib/eval-http.ss"
        (only-in :tao3k/kontinuum/csrc/ffi c-kont-bench-cow-dram-dedup))

(def (launch-serve serve-bin port model-dir dtype arena-blocks max-seq extra-env)
  (launch-serve-env serve-bin port model-dir dtype arena-blocks max-seq extra-env 180))

(def (make-repo-spine prefix idx repeat-k)
  (let* ((tag (string-append prefix "_R" (number->string idx)))
         (unit (string-append
                 "[" tag "] rev=" (number->string (+ 700 idx))
                 " protocol=cow_dram_dedup_tiering invariant=reconvergent_0ulp_zero_leak "
                 "audit_sig=Q" (number->string (* 61 (+ 1 idx)))
                 " accounting=separate_rss_hbm_dram_pool_dedup_and_reconverge.\n")))
    (string-append "SHARED REPOSITORY CONTEXT FOR " tag ":\n" (str-repeat unit repeat-k))))

;; ============================================================================
;; Exp Q-0: ABBA C11 4-Sibling 12K COW-Dedup vs Flat Offload+Restore Micro-Probe
;; ============================================================================
(def (run-exp-q0 label n-sib shared-blks priv-blks block-bytes cycles)
  (let* ((flat-gb (/ (* 2.0 cycles n-sib (+ shared-blks priv-blks) block-bytes) 1073741824.0))
         (dedup-gb (/ (* 2.0 cycles (+ shared-blks (* n-sib priv-blks)) block-bytes) 1073741824.0))
         (run-one
          (lambda (dedup?)
            (let* ((t0 (now-ms))
                   (cs (c-kont-bench-cow-dram-dedup n-sib shared-blks priv-blks block-bytes
                                                    cycles (if dedup? 1 0)))
                   (dt (- (now-ms) t0)))
              (cons dt cs))))
         ;; ABBA cancels linear host-load drift identically (Lean Theorem 68).
         (a0 (run-one #f))
         (b1 (run-one #t))
         (b2 (run-one #t))
         (a3 (run-one #f))
         (mean-a (* 0.5 (+ (car a0) (car a3))))
         (mean-b (* 0.5 (+ (car b1) (car b2))))
         (spd (/ mean-a (max 0.01 mean-b))))
    (unless (and (= (cdr a0) (cdr b1)) (= (cdr b1) (cdr b2)) (= (cdr b2) (cdr a3)) (> (cdr a0) 0))
      (error "Exp Q-0 checksum mismatch!" label a0 b1 b2 a3))
    (displayln "  [Exp Q-0 ABBA " label "] (" n-sib " sib x [" shared-blks " sh + " priv-blks " priv] x "
               (quotient block-bytes 1024) "KB x " cycles " cyc | Flat=" (r2 flat-gb) "GB vs Dedup=" (r2 dedup-gb) "GB)")
    (displayln "    FlatPool(A0,A3)=" (r1 (car a0)) "ms, " (r1 (car a3)) "ms -> mean=" (r1 mean-a) "ms"
               " | CowDedup(B1,B2)=" (r1 (car b1)) "ms, " (r1 (car b2)) "ms -> mean=" (r1 mean-b) "ms"
               " | Speedup=" (r2 spd) "x | 0-ULP checksum=OK")
    (force-output)
    (hash ("mean_a" mean-a) ("mean_b" mean-b) ("spd" spd))))

;; ============================================================================
;; Exp Q-A: ABBA Live HTTP/SSE 4-Repo x 3-Agent (12-Sess / 24-Turn) 4K Swarm
;; ============================================================================
(def (make-4k-swarm-agents)
  (let lp-r ((r 1) (acc '()))
    (if (> r 4)
      (reverse acc)
      (let* ((sp-id (string-append "qa-sp-r" (number->string r)))
             (spine (make-repo-spine "QA4K" r 70))
             (roles '("Agent A (Verifier): audit refcount conservation.\n"
                      "Agent B (Planner): verify COW dedup headroom.\n"
                      "Agent C (Guard): confirm 0-ULP logits parity.\n")))
        (let lp-a ((k 0) (sub acc))
          (if (>= k 3)
            (lp-r (+ r 1) sub)
            (let* ((aid (string-append "r" (number->string r) "-a" (number->string (+ k 1))))
                   (item (hash ("id" aid) ("sid" (string-append "qa-" aid))
                               ("repo" r) ("sp_id" sp-id) ("spine" spine)
                               ("role" (list-ref roles k)))))
              (lp-a (+ k 1) (cons item sub)))))))))

(def (build-c4-payload agent turn-prompt max-toks ttl-ms)
  (hash ("prompt" turn-prompt)
        ("max_tokens" max-toks)
        ("execution_mode" "auto")
        ("verify_logits_hash" #t)
        ("session_id" (hget agent "sid"))
        ("tool_ttl_ms" ttl-ms)
        ("context_graph"
         (hash ("session_id" (hget agent "sid"))
               ("root_id" (string-append "node-" (hget agent "id")))
               ("nodes"
                (list (hash ("id" (hget agent "sp_id")) ("version" 1) ("stratum" 0)
                            ("suffix" #t) ("parents" '()) ("deps" '())
                            ("payload" (hget agent "spine")))
                      (hash ("id" (string-append "node-" (hget agent "id"))) ("version" 1) ("stratum" 1)
                            ("suffix" #f) ("parents" (list (hget agent "sp_id"))) ("deps" '())
                            ("payload" (hget agent "role")))))))))

(def (run-exp-qa-arm serve-bin model-dir dtype slot-tag dedup? ref-resumes)
  (let* ((port (pick-free-port))
         (extra (list "KONTINUUM_PREFILL_CHUNK_MODE=adaptive"
                      "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                      "KONTINUUM_KV_OFFLOAD=1"
                      "KONTINUUM_KV_DRAM_POOL=1"
                      "KONTINUUM_KV_ASYNC_PREFETCH=0"
                      (string-append "KONTINUUM_KV_DRAM_COW_DEDUP=" (if dedup? "1" "0"))))
         (proc (launch-serve serve-bin port model-dir dtype 760 8192 extra))
         (pid (process-pid proc)))
    (try
      (let* ((agents (make-4k-swarm-agents))
             (n-ag (length agents))
             (resumes (make-vector (* 2 n-ag) #f)))
        ;; Populate all 4 repos x 3 sibling agents (12 sessions + 4 spines = 16 cached entries).
        (for-each
          (lambda (ag)
            (let-values (((st body)
                          (http-json port "POST" "/v1/completions"
                            (build-c4-payload ag "\nTurn 1: Confirm repo rev in 1 line.\n" 6 600000))))
              (unless (= st 200) (error "Exp Q-A Turn 1 failed" slot-tag (hget ag "id") st body))))
          agents)
        ;; Measure 2 full steady-state rounds (24 resume turns) cycling across all 4 repos x 3 siblings!
        (let* ((m0 (get-metrics port))
               (kt0 (hget m0 "kv_tiering"))
               (off0 (or (hget kt0 "offload_ms_total") 0.0))
               (rst0 (or (hget kt0 "restore_ms_total") 0.0))
               (ob0 (or (hget kt0 "offloaded_blocks_total") 0))
               (rb0 (or (hget kt0 "restored_blocks_total") 0))
               (dd0 (or (hget kt0 "dram_dedup_offload_hits") 0))
               (rc0 (or (hget kt0 "dram_reconverge_restore_hits") 0))
               (t0 (now-ms)))
          (let rlp ((round-no 0))
            (when (< round-no 2)
              (let alp ((i 0))
                (when (< i n-ag)
                  (let* ((ag (list-ref agents i))
                         (turn-idx (+ (* round-no n-ag) i))
                         (p-tail (if (= round-no 0)
                                   "\nTurn 1: Confirm repo rev in 1 line.\nTurn 2: Emit concise JSON status.\n"
                                   "\nTurn 1: Confirm repo rev in 1 line.\nTurn 2: Emit concise JSON status.\nTurn 3: Confirm 0-ULP dedup OK.\n"))
                         (ttl (if (= round-no 1) 1200 600000)))
                    (let-values (((st body)
                                  (http-json port "POST" "/v1/completions"
                                    (build-c4-payload ag p-tail 8 ttl))))
                      (unless (= st 200) (error "Exp Q-A Resume failed" slot-tag turn-idx st body))
                      (vector-set! resumes turn-idx
                                   (hash ("text" (or (hget (car (hget body "choices")) "text") ""))
                                         ("logits" (or (hpath body "kontinuum" "logits_chain_fnv64") ""))))))
                  (alp (+ i 1))))
              (rlp (+ round-no 1))))
          (let* ((wall (- (now-ms) t0))
                 (m1 (get-metrics port))
                 (_ (thread-sleep! 1.4))
                 (_ping (http-json port "POST" "/v1/completions"
                          (hash ("prompt" "Drain check.") ("max_tokens" 1) ("disable_sharing" #t))))
                 (m-end (get-metrics port))
                 (kt (hget m1 "kv_tiering"))
                 (kt-end (hget m-end "kv_tiering"))
                 (off-dt (- (or (hget kt "offload_ms_total") 0.0) off0))
                 (rst-dt (- (or (hget kt "restore_ms_total") 0.0) rst0))
                 (xfer-ms (+ off-dt rst-dt))
                 (phys-off (- (or (hget kt "offloaded_blocks_total") 0) ob0))
                 (phys-rst (- (or (hget kt "restored_blocks_total") 0) rb0))
                 (dedup-hits (- (or (hget kt "dram_dedup_offload_hits") 0) dd0))
                 (reconv-hits (- (or (hget kt "dram_reconverge_restore_hits") 0) rc0))
                 (pool-alloc (or (hget kt "dram_pool_alloc_slabs") 0))
                 (dram-live (or (hget kt "dram_live_slabs") 0))
                 (pool-trim (or (hget kt-end "dram_pool_alloc_slabs") -1))
                 (rss-mb (r1 (/ (or (hget m1 "rss_kb") 0) 1024.0)))
                 (pk-rss (r1 (/ (or (hget m1 "peak_rss_kb") 0) 1024.0)))
                 (hbm-end (or (hget m-end "live_cow_slabs") -1))
                 (dram-end (or (hget kt-end "dram_live_slabs") -1))
                 (ooms (or (hget m1 "oom_rejected_requests") 0))
                 (n-tot (* 2 n-ag))
                 (eq-n (if ref-resumes
                         (let lp ((i 0) (n 0))
                           (if (>= i n-tot) n
                             (lp (+ i 1)
                                 (if (and (equal? (hget (vector-ref resumes i) "text")
                                                  (hget (vector-ref ref-resumes i) "text"))
                                          (equal? (hget (vector-ref resumes i) "logits")
                                                  (hget (vector-ref ref-resumes i) "logits")))
                                   (+ n 1) n))))
                         n-tot)))
            (displayln "  [Exp Q-A " slot-tag "] 24T_Wall=" (r1 wall) "ms | Xfer(off+rst)=" (r1 xfer-ms)
                       "ms (off=" (r1 off-dt) " rst=" (r1 rst-dt) ")"
                       " | PhysBlks off=" phys-off " rst=" phys-rst
                       " | DedupHits=" dedup-hits " ReconvHits=" reconv-hits
                       " | PoolAlloc=" pool-alloc " DramLive=" dram-live " trim=" pool-trim
                       " | RSS=" rss-mb "/" pk-rss "MB | 0-ULP=" eq-n "/24 | ooms=" ooms
                       " | Drain HBM=" hbm-end " DRAM=" dram-end)
            (force-output)
            (hash ("wall" wall) ("xfer" xfer-ms) ("off" off-dt) ("rst" rst-dt)
                  ("phys_off" phys-off) ("phys_rst" phys-rst)
                  ("dedup_hits" dedup-hits) ("reconv_hits" reconv-hits)
                  ("pool_alloc" pool-alloc) ("dram_live" dram-live) ("pool_trim" pool-trim)
                  ("rss" rss-mb) ("pk_rss" pk-rss) ("resumes" resumes) ("eq" eq-n)
                  ("ooms" ooms) ("hbm_end" hbm-end) ("dram_end" dram-end)))))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

;; ============================================================================
;; Exp Q-B: ABBA Live HTTP/SSE 3-Repo x 2-Agent 11.6K Oversubscribed Swarm + SSE Victim
;; ============================================================================
(def (make-12k-3repo-groups)
  (let lp ((r 1) (acc '()))
    (if (> r 3)
      (reverse acc)
      (let* ((sp-id (string-append "qb12k-sp-r" (number->string r)))
             (spine (make-repo-spine "QB12K" r 212))
             (a1 (hash ("id" (string-append "r" (number->string r) "-a1"))
                       ("sid" (string-append "qb-r" (number->string r) "-a1"))
                       ("sp_id" sp-id) ("spine" spine)
                       ("role" "Agent 1 (Verifier): verify 12K COW dedup invariants.\n")))
             (a2 (hash ("id" (string-append "r" (number->string r) "-a2"))
                       ("sid" (string-append "qb-r" (number->string r) "-a2"))
                       ("sp_id" sp-id) ("spine" spine)
                       ("role" "Agent 2 (Auditor): audit 12K reconvergent restore.\n"))))
        (lp (+ r 1) (cons (list a1 a2) acc))))))

(def (run-exp-qb-arm serve-bin model-dir dtype slot-tag dedup? ref-t1 ref-t2 ref-sse)
  (let* ((port (pick-free-port))
         (extra (list "KONTINUUM_PREFILL_CHUNK_MODE=adaptive"
                      "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                      "KONTINUUM_ITL_SELF_HEAL=1"
                      "KONTINUUM_KV_OFFLOAD=1"
                      "KONTINUUM_KV_DRAM_POOL=1"
                      "KONTINUUM_KV_ASYNC_PREFETCH=1"
                      "KONTINUUM_KV_PREFETCH_GATE=cost"
                      (string-append "KONTINUUM_KV_DRAM_COW_DEDUP=" (if dedup? "1" "0"))))
         (proc (launch-serve serve-bin port model-dir dtype 1600 16384 extra))
         (pid (process-pid proc)))
    (try
      (let* ((groups (make-12k-3repo-groups))
             (t-all0 (now-ms))
             ;; Turn 1: Populate 3 repos (each with 2 concurrent sibling agents sharing 11.6K spine).
             (t1-res
              (apply append
                (map (lambda (grp)
                       (run-parallel
                         (map (lambda (ag)
                                (lambda ()
                                  (let-values (((st body)
                                                (http-json port "POST" "/v1/completions"
                                                  (build-c4-payload ag "\nTurn 1: Emit concise 12K repo receipt.\n" 8 600000))))
                                    (unless (= st 200) (error "Exp Q-B T1 failed" slot-tag (hget ag "id") st body))
                                    (hash ("text" (or (hget (car (hget body "choices")) "text") ""))
                                          ("logits" (or (hpath body "kontinuum" "logits_chain_fnv64") ""))
                                          ("ptoks" (or (hpath body "usage" "prompt_tokens") 0))))))
                              grp)))
                     groups)))
             (t1-ms (- (now-ms) t-all0))
             ;; Turn 2: Resume all 3 repos (2 concurrent siblings per repo) CONCURRENTLY with live 32-tok SSE victim!
             (m-pre-t2 (get-metrics port))
             (kt-pre (hget m-pre-t2 "kv_tiering"))
             (off-pre (or (hget kt-pre "offload_ms_total") 0.0))
             (rst-pre (or (hget kt-pre "restore_ms_total") 0.0))
             (t2-0 (now-ms))
             (t2-pair
              (run-parallel
                (list
                  (lambda ()
                    (http-sse-stream port "/v1/completions"
                      (hash ("prompt" "Explain COW-deduplicated DRAM tiering and reconvergent HBM restore in 2 sentences.")
                            ("max_tokens" 32) ("stream" #t)
                            ("disable_sharing" #t) ("verify_logits_hash" #t))))
                  (lambda ()
                    (thread-sleep! 0.05)
                    (apply append
                      (map (lambda (grp)
                             (run-parallel
                               (map (lambda (ag)
                                      (lambda ()
                                        (let-values (((st body)
                                                      (http-json port "POST" "/v1/completions"
                                                        (build-c4-payload ag "\nTurn 1: Emit concise 12K repo receipt.\nTurn 2: Confirm final 12K status.\n" 8 1200))))
                                          (unless (= st 200) (error "Exp Q-B T2 failed" slot-tag (hget ag "id") st body))
                                          (hash ("text" (or (hget (car (hget body "choices")) "text") ""))
                                                ("logits" (or (hpath body "kontinuum" "logits_chain_fnv64") ""))))))
                                    grp)))
                           groups))))))
             (sse-res (car t2-pair))
             (t2-res (cadr t2-pair))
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
             (off-tot (or (hget kt "offload_ms_total") 0.0))
             (rst-tot (or (hget kt "restore_ms_total") 0.0))
             (t2-xfer (+ (- off-tot off-pre) (- rst-tot rst-pre)))
             (tot-xfer (+ off-tot rst-tot))
             (dedup-hits (or (hget kt "dram_dedup_offload_hits") 0))
             (reconv-hits (or (hget kt "dram_reconverge_restore_hits") 0))
             (pool-alloc (or (hget kt "dram_pool_alloc_slabs") 0))
             (pool-trim (or (hget kt-end "dram_pool_alloc_slabs") -1))
             (pk-hbm (or (hget m1 "peak_cow_slabs") 0))
             (rss-mb (r1 (/ (or (hget m1 "rss_kb") 0) 1024.0)))
             (pk-rss (r1 (/ (or (hget m1 "peak_rss_kb") 0) 1024.0)))
             (hbm-end (or (hget m-end "live_cow_slabs") -1))
             (dram-end (or (hget kt-end "dram_live_slabs") -1))
             (ooms (or (hget m1 "oom_rejected_requests") 0))
             (sse-ok (if (and ref-sse
                              (equal? (hget sse-res "text") (hget ref-sse "text"))
                              (equal? (hget sse-res "logits") (hget ref-sse "logits")))
                       1 (if ref-sse 0 1)))
             (cnt-eq (lambda (a b)
                       (if (not b) 6
                         (let lp ((xs a) (ys b) (n 0))
                           (if (null? xs) n
                             (lp (cdr xs) (cdr ys)
                                 (if (and (equal? (hget (car xs) "text") (hget (car ys) "text"))
                                          (equal? (hget (car xs) "logits") (hget (car ys) "logits")))
                                   (+ n 1) n)))))))
             (t1-ok (cnt-eq t1-res ref-t1))
             (t2-ok (cnt-eq t2-res ref-t2)))
        (displayln "  [Exp Q-B " slot-tag "] 12K_3Repo6Ag(~" (hget (car t1-res) "ptoks") "t): T1=" (r1 t1-ms)
                   "ms T2=" (r1 t2-ms) "ms Total=" (r1 wall) "ms | XferTot=" (r1 tot-xfer) "ms (T2=" (r1 t2-xfer) "ms)"
                   " | SSE ITL p50=" (r1 v-p50) " p95=" (r1 v-p95) " MAX=" (r1 v-max) "ms"
                   " | Dedup=" dedup-hits " Reconv=" reconv-hits " PoolAlloc=" pool-alloc " trim=" pool-trim
                   " | pkHBM=" pk-hbm " RSS=" rss-mb "/" pk-rss "MB"
                   " | 0-ULP T1=" t1-ok "/6 T2=" t2-ok "/6 SSE=" sse-ok "/1"
                   " | ooms=" ooms " Drain HBM=" hbm-end " DRAM=" dram-end)
        (force-output)
        (hash ("wall" wall) ("t1_ms" t1-ms) ("t2_ms" t2-ms) ("tot_xfer" tot-xfer) ("t2_xfer" t2-xfer)
              ("v_p50" v-p50) ("v_p95" v-p95) ("v_max" v-max)
              ("t1_res" t1-res) ("t2_res" t2-res) ("sse_res" sse-res)
              ("t1_ok" t1-ok) ("t2_ok" t2-ok) ("sse_ok" sse-ok)
              ("dedup_hits" dedup-hits) ("reconv_hits" reconv-hits)
              ("pool_alloc" pool-alloc) ("pool_trim" pool-trim)
              ("pk_hbm" pk-hbm) ("rss" rss-mb) ("pk_rss" pk-rss)
              ("ooms" ooms) ("hbm_end" hbm-end) ("dram_end" dram-end)))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-model-suite serve-bin name model-dir dtype)
  (displayln "\n====================================================================")
  (displayln "Phase Q ABBA Eval: " name " (" dtype ") | Host: " (host-uptime))
  (displayln "====================================================================")
  (force-output)
  ;; Exp Q-A: ABBA (F0 -> Q1 -> Q2 -> F3) Flat Pool vs COW-Dedup + Group-Spill (4-Repo x 3-Agent 4K)
  (let* ((f0 (run-exp-qa-arm serve-bin model-dir dtype "F0-FlatPool" #f #f))
         (q1 (run-exp-qa-arm serve-bin model-dir dtype "Q1-CowDedup" #t (hget f0 "resumes")))
         (q2 (run-exp-qa-arm serve-bin model-dir dtype "Q2-CowDedup" #t (hget f0 "resumes")))
         (f3 (run-exp-qa-arm serve-bin model-dir dtype "F3-FlatPool" #f (hget f0 "resumes")))
         (xfer-f (* 0.5 (+ (hget f0 "xfer") (hget f3 "xfer"))))
         (xfer-q (* 0.5 (+ (hget q1 "xfer") (hget q2 "xfer"))))
         (wall-f (* 0.5 (+ (hget f0 "wall") (hget f3 "wall"))))
         (wall-q (* 0.5 (+ (hget q1 "wall") (hget q2 "wall"))))
         (pool-f (* 0.5 (+ (hget f0 "pool_alloc") (hget f3 "pool_alloc"))))
         (pool-q (* 0.5 (+ (hget q1 "pool_alloc") (hget q2 "pool_alloc")))))
    (displayln "  => Exp Q-A ABBA Summary: Xfer Flat=" (r1 xfer-f) "ms -> CowDedup=" (r1 xfer-q)
               "ms (" (r2 (/ xfer-f (max 0.1 xfer-q))) "x faster)"
               " | 24T_Wall " (r1 wall-f) "ms -> " (r1 wall-q) "ms (" (r2 (/ wall-f (max 0.1 wall-q))) "x)"
               " | PoolAlloc " (r1 pool-f) " -> " (r1 pool-q) " slabs (" (r2 (/ pool-f (max 1.0 pool-q))) "x smaller)"
               " | Dedup=" (hget q1 "dedup_hits") "/" (hget q2 "dedup_hits")
               " Reconv=" (hget q1 "reconv_hits") "/" (hget q2 "reconv_hits"))
    (unless (and (= (hget q1 "eq") 24) (= (hget q2 "eq") 24) (= (hget f3 "eq") 24)
                 (= (hget q1 "ooms") 0) (= (hget q2 "ooms") 0)
                 (= (hget q1 "hbm_end") 0) (= (hget q1 "dram_end") 0)
                 (= (hget q2 "hbm_end") 0) (= (hget q2 "dram_end") 0)
                 (= (hget q1 "pool_trim") 0) (= (hget q2 "pool_trim") 0)
                 (> (hget q1 "dedup_hits") 0) (> (hget q1 "reconv_hits") 0))
      (error "Exp Q-A invariant failed!" name f0 q1 q2 f3)))
  ;; Exp Q-B: ABBA (F0 -> Q1 -> Q2 -> F3) 3-Repo x 2-Agent 11.6K Oversubscribed + Live 32-tok SSE Victim
  (let* ((f0 (run-exp-qb-arm serve-bin model-dir dtype "F0-Flat12K"  #f #f #f #f))
         (q1 (run-exp-qb-arm serve-bin model-dir dtype "Q1-Dedup12K" #t (hget f0 "t1_res") (hget f0 "t2_res") (hget f0 "sse_res")))
         (q2 (run-exp-qb-arm serve-bin model-dir dtype "Q2-Dedup12K" #t (hget f0 "t1_res") (hget f0 "t2_res") (hget f0 "sse_res")))
         (f3 (run-exp-qb-arm serve-bin model-dir dtype "F3-Flat12K"  #f (hget f0 "t1_res") (hget f0 "t2_res") (hget f0 "sse_res")))
         (xf-f (* 0.5 (+ (hget f0 "tot_xfer") (hget f3 "tot_xfer"))))
         (xf-q (* 0.5 (+ (hget q1 "tot_xfer") (hget q2 "tot_xfer"))))
         (t2-f (* 0.5 (+ (hget f0 "t2_ms") (hget f3 "t2_ms"))))
         (t2-q (* 0.5 (+ (hget q1 "t2_ms") (hget q2 "t2_ms"))))
         (pl-f (* 0.5 (+ (hget f0 "pool_alloc") (hget f3 "pool_alloc"))))
         (pl-q (* 0.5 (+ (hget q1 "pool_alloc") (hget q2 "pool_alloc")))))
    (displayln "  => Exp Q-B ABBA Summary (12K 3-Repo x 2-Agent): XferTot " (r1 xf-f) "ms -> " (r1 xf-q)
               "ms (" (r2 (/ xf-f (max 0.1 xf-q))) "x faster)"
               " | T2_Wall " (r1 t2-f) "ms -> " (r1 t2-q) "ms (" (r2 (/ t2-f (max 0.1 t2-q))) "x)"
               " | PoolAlloc " (r1 pl-f) " -> " (r1 pl-q) " slabs (" (r2 (/ pl-f (max 1.0 pl-q))) "x smaller)"
               " | Dedup=" (hget q1 "dedup_hits") "/" (hget q2 "dedup_hits")
               " Reconv=" (hget q1 "reconv_hits") "/" (hget q2 "reconv_hits"))
    (unless (and (= (hget q1 "t1_ok") 6) (= (hget q1 "t2_ok") 6) (= (hget q1 "sse_ok") 1)
                 (= (hget q2 "t1_ok") 6) (= (hget q2 "t2_ok") 6) (= (hget q2 "sse_ok") 1)
                 (= (hget f3 "t1_ok") 6) (= (hget f3 "t2_ok") 6) (= (hget f3 "sse_ok") 1)
                 (= (hget q1 "ooms") 0) (= (hget q2 "ooms") 0)
                 (= (hget q1 "hbm_end") 0) (= (hget q1 "dram_end") 0)
                 (= (hget q2 "hbm_end") 0) (= (hget q2 "dram_end") 0)
                 (= (hget q1 "pool_trim") 0) (= (hget q2 "pool_trim") 0)
                 (> (hget q1 "dedup_hits") 0) (> (hget q1 "reconv_hits") 0))
      (error "Exp Q-B invariant failed!" name f0 q1 q2 f3)))
  (displayln "  End Host: " (host-uptime))
  (force-output))

(def (main . _args)
  (let ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
        (only (getenv "PHASE_Q_ONLY" #f)))
    (unless (file-exists? serve-bin) (error "Build kontinuum-serve first!" serve-bin))
    (displayln "====================================================================")
    (displayln "Exp Q-0: ABBA C11 4-Sibling 12K COW-Dedup vs Flat Pool | Host: " (host-uptime))
    (displayln "====================================================================")
    (run-exp-q0 "0.5B-F16-12K" 4 720 8 (* 192 1024) 6)
    (run-exp-q0 "3B-Q4-12K"    4 720 8 (* 576 1024) 6)
    (when (and (or (not only) (string=? only "0.5b"))
               (file-exists? ".cache/models/Qwen2.5-0.5B-Instruct/config.json"))
      (run-model-suite serve-bin "Qwen2.5-0.5B-Instruct" ".cache/models/Qwen2.5-0.5B-Instruct" "f16"))
    (when (and (or (not only) (string=? only "3b"))
               (file-exists? ".cache/models/Qwen2.5-3B-Instruct/config.json"))
      (run-model-suite serve-bin "Qwen2.5-3B-Instruct" ".cache/models/Qwen2.5-3B-Instruct" "q4_0"))
    (displayln "\n=== PHASE_Q_EVAL_COMPLETE (ALL ABBA INVARIANTS, 0-ULP PARITY & ZERO-LEAK TRIM VERIFIED) ===")))

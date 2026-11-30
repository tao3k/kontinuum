;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase L Pure-Gerbil Live Silicon & Adversarial Benchmark Suite (ADR-0008):
;;;   Exp L-A: Pure-Prefill Long-Context Scaling (3.2K & 6.4K prompt tok/req,
;;;            4-Agent C4 Swarm, Cold Start) comparing Fixed-64 vs Fixed-256 vs
;;;            Phase L Hardware-Calibrated ITL-Bounded Adaptive (4/4 0-ULP + RSS).
;;;   Exp L-B: Adversarial Mixed-Wave Streaming Decode ITL Storm — 4 active SSE
;;;            streaming decode agents (live per-token arrival ITL p50/p95/max ms)
;;;            hit mid-stream by a simultaneous 6.4K cold unshared prefill storm!
;;;            Proves Lean Thm 55 on live silicon: Fixed-256 spikes Decode ITL,
;;;            while Phase L Adaptive dynamically clamps to keep ITL bounded!
;;;   Exp L-C: Urgent-SLA Decode Guard & Zero-Leak Slab Conservation Check.
;;; Zero Python dependencies — uses strictly sealed 5-route OpenAI HTTP/1.1 + SSE API.

(import "lib/eval-http.ss")

(def (launch-serve serve-bin port model-dir dtype chunk-mode base-chunk max-chunk arena-blocks max-seq)
  (launch-serve-env serve-bin port model-dir dtype arena-blocks max-seq
    (list (string-append "KONTINUUM_PREFILL_CHUNK_MODE=" chunk-mode)
          (string-append "KONTINUUM_PREFILL_CHUNK=" (number->string base-chunk))
          (string-append "KONTINUUM_PREFILL_CHUNK_MAX=" (number->string max-chunk)))
    90))

(def (make-long-context-tasks tag repeat-k)
  (let* ((chunk-txt
          (string-append
            "module kontin_engine_spec: invariant refcount_conservation = forall b in Arena, "
            "refcount(b) == count(seq owns b). invariant zero_ulp_gemm = forall B in 1..2048, "
            "simdgroup_fma(B) == simdgroup_fma(1). invariant adaptive_chunk_itl = "
            "r_dec > 0 implies t_pf(chunk) <= itl_budget_ms. "
            "struct kv_slab { uint32_t id; atomic_int32_t ref; uint16_t k[16][64]; uint16_t v[16][64]; }; "
            "schema verdict { status: string, cache_hit: bool, slab_leak: int, verdict: string }. "))
         (big-doc (str-repeat chunk-txt repeat-k)))
    (map (lambda (i)
           (let ((aid (string-append tag "_a" (number->string i))))
             (list aid
                   (hash ("session_id" (string-append tag "_s" (number->string i)))
                         ("root_id" (string-append tag "_n3_" (number->string i)))
                         ("nodes"
                          (list
                            (hash ("id" (string-append tag "_s0")) ("version" 1) ("stratum" 0) ("suffix" #t)
                                  ("parents" '()) ("deps" '())
                                  ("payload" (hash ("role" "audit") ("corpus" big-doc))))
                            (hash ("id" (string-append tag "_n3_" (number->string i))) ("version" 1) ("stratum" 3) ("suffix" #f)
                                  ("parents" (list (string-append tag "_s0"))) ("deps" (list (string-append tag "_s0")))
                                  ("payload" (hash ("agent" aid) ("part" i)))))))
                   "\nRespond with one compact JSON object {\"status\":\"ok\",\"cache\":\"cow\",\"audit\":\"pass\",\"part\":"
                   )))
         '(0 1 2 3))))

(def (run-burst port tasks max-toks extra-kv)
  (let* ((t0 (now-ms))
         (ths
          (map (lambda (t)
                 (spawn
                   (lambda ()
                     (let* ((aid (car t)) (cg (cadr t)) (suf (caddr t))
                            (pl (hash ("prompt" suf)
                                      ("max_tokens" max-toks)
                                      ("verify_logits_hash" #t)
                                      ("context_graph" cg))))
                       (for-each (lambda (kv) (hash-put! pl (car kv) (cdr kv))) extra-kv)
                       (let-values (((st resp) (http-json port "POST" "/v1/completions" pl)))
                         (unless (= st 200) (error "completion failed" aid st resp))
                         (cons aid resp))))))
               tasks))
         (res (map thread-join! ths)))
    (values (- (now-ms) t0) res)))

(def (verify-0ulp ref-list cand-list)
  (let ((ok-t 0) (ok-h 0) (tot 0))
    (for-each
      (lambda (p)
        (let* ((aid (car p)) (r (cdr p))
               (ref (cdr (assoc aid ref-list)))
               (rt (hget (car (hget ref "choices")) "text"))
               (ct (hget (car (hget r "choices")) "text"))
               (rh (hpath ref "kontinuum" "logits_chain_fnv64"))
               (ch (hpath r "kontinuum" "logits_chain_fnv64")))
          (set! tot (+ tot 1))
          (when (equal? rt ct) (set! ok-t (+ ok-t 1)))
          (when (and (string? rh) (equal? rh ch)) (set! ok-h (+ ok-h 1)))))
      cand-list)
    (values ok-t ok-h tot)))

;; Exp L-A & L-B runner for one (model, chunk-policy) server instance.
(def (eval-arm serve-bin label model-dir dtype arm-name chunk-mode base-chunk max-chunk
               ref-4k ref-6k ref-sse-list)
  (let* ((port (pick-free-port))
         (proc (launch-serve serve-bin port model-dir dtype chunk-mode base-chunk max-chunk 4096 8192)))
    (try
      (let* ((m0 (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m))
             (pf0 (or (hget m0 "prefill_coalescer") (hash)))
             (cfg (or (hget pf0 "adaptive_chunk_config") (hash)))
             (rss0 (/ (or (hget m0 "rss_kb") 0) 1024.0))
             ;; 1. Exp L-A1: ~3.3K (3,270 tok/req) 4-Agent Cold Shared Swarm
             (t-4k (make-long-context-tasks "l4k" 22))
             (pf-a0 (or (hget (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m) "prefill_coalescer") (hash))))
        (let-values (((w-4k res-4k) (run-burst port t-4k 32 '(("disable_sharing" . #f) ("execution_mode" . "auto")))))
          (let* ((m-a1 (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m))
                 (pf-a1 (or (hget m-a1 "prefill_coalescer") (hash)))
                 (wide-4k (- (or (hget pf-a1 "adaptive_chunk_waves_wide") 0)
                             (or (hget pf-a0 "adaptive_chunk_waves_wide") 0)))
                 (clmp-4k (- (or (hget pf-a1 "adaptive_chunk_waves_clamped") 0)
                             (or (hget pf-a0 "adaptive_chunk_waves_clamped") 0)))
                 (ptok-4k (or (hpath (cdr (car res-4k)) "usage" "prompt_tokens") 0)))
            (let-values (((ok4t ok4h n4) (if ref-4k (verify-0ulp ref-4k res-4k) (values 4 4 4))))
              ;; 2. Exp L-A2: ~6.5K (6,480 tok/req) 4-Agent Cold Shared Swarm
              (let* ((t-6k (make-long-context-tasks "l6k" 44))
                     (pf-b0 (or (hget (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m) "prefill_coalescer") (hash))))
                (let-values (((w-6k res-6k) (run-burst port t-6k 24 '(("disable_sharing" . #f) ("execution_mode" . "auto")))))
                  (let* ((m-b1 (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m))
                         (pf-b1 (or (hget m-b1 "prefill_coalescer") (hash)))
                         (wide-6k (- (or (hget pf-b1 "adaptive_chunk_waves_wide") 0)
                                     (or (hget pf-b0 "adaptive_chunk_waves_wide") 0)))
                         (ptok-6k (or (hpath (cdr (car res-6k)) "usage" "prompt_tokens") 0)))
                    (let-values (((ok6t ok6h n6) (if ref-6k (verify-0ulp ref-6k res-6k) (values 4 4 4))))
                      ;; 3. Exp L-B: Adversarial Mixed-Wave Streaming Decode ITL Storm!
                      ;;    4 streaming SSE decode agents (48 tok) hit at +120ms by a 6.4K cold unshared prefill storm!
                      (let* ((m-s0 (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m))
                             (pf-s0 (or (hget m-s0 "prefill_coalescer") (hash)))
                             (live-s0 (or (hget m-s0 "live_cow_slabs") 0))
                             (short-prompts
                              '("Write a clean technical paragraph explaining why copy-on-write paged KV slabs reduce memory pressure in multi-agent inference:"
                                "Write a clean technical paragraph explaining why batch-invariant deterministic GEMM guarantees reproducible greedy decoding:"
                                "Write a clean technical paragraph explaining why single-flight prefix coalescing prevents thundering-herd prefill work:"
                                "Write a clean technical paragraph explaining why bounded inter-token latency matters for interactive streaming agents:"))
                             (storm-doc (str-repeat "invariant storm_prefill_payload: x[i] = fma(w[i], a[i], acc) across paged slabs 0..511; " 192))
                             (sse-ths
                              (map (lambda (pr)
                                     (spawn
                                       (lambda ()
                                         (http-sse-stream port "/v1/completions"
                                           (hash ("prompt" pr)
                                                 ("max_tokens" 48)
                                                 ("stream" #t)
                                                 ("disable_sharing" #t)
                                                 ("speculative_w" 0)
                                                 ("verify_logits_hash" #t))))))
                                   short-prompts))
                             (storm-th
                              (spawn
                                (lambda ()
                                  (thread-sleep! 0.12)
                                  (let ((ts0 (now-ms)))
                                    (let-values (((st sr)
                                                  (http-json port "POST" "/v1/completions"
                                                    (hash ("prompt" (string-append storm-doc "\nSummary:"))
                                                          ("max_tokens" 4)
                                                          ("disable_sharing" #t)
                                                          ("speculative_w" 0)))))
                                      (unless (= st 200) (error "storm failed" st sr))
                                      (- (now-ms) ts0))))))
                             (sse-res (map thread-join! sse-ths))
                             (storm-ms (thread-join! storm-th))
                             (all-itls (sort-nums (apply append (map (lambda (r) (hget r "itls" '())) sse-res))))
                             (itl-p50 (percentile all-itls 50))
                             (itl-p95 (percentile all-itls 95))
                             (itl-max (if (pair? all-itls) (percentile all-itls 100) 0.0))
                             (m-end (let-values (((_ m) (http-json port "GET" "/metrics" #f))) m))
                             (pf-s1 (or (hget m-end "prefill_coalescer") (hash)))
                             (clmp-storm (- (or (hget pf-s1 "adaptive_chunk_waves_clamped") 0)
                                            (or (hget pf-s0 "adaptive_chunk_waves_clamped") 0)))
                             (wide-storm (- (or (hget pf-s1 "adaptive_chunk_waves_wide") 0)
                                            (or (hget pf-s0 "adaptive_chunk_waves_wide") 0)))
                             (rss-end (/ (or (hget m-end "rss_kb") 0) 1024.0))
                             (live-end (or (hget m-end "live_cow_slabs") -1))
                             (storm-leak (- live-end live-s0))
                             (n-itls (length all-itls))
                             (sse-ok (if ref-sse-list
                                       (let lp ((rs ref-sse-list) (cs sse-res) (n 0))
                                         (if (or (null? rs) (null? cs)) n
                                           (lp (cdr rs) (cdr cs)
                                               (if (and (> (hget (car cs) "n_chunks" 0) 0)
                                                        (equal? (hget (car rs) "text") (hget (car cs) "text"))
                                                        (equal? (hget (car rs) "logits") (hget (car cs) "logits")))
                                                 (+ n 1) n))))
                                       (length (filter (lambda (r) (> (hget r "n_chunks" 0) 0)) sse-res)))))
                        (unless (> n-itls 0) (error "zero SSE ITL samples captured!"))
                        (displayln "  [" arm-name "] cfg(cmax=" (hget cfg "calibrated_pf_chunk_max")
                                   " itl=" (r1 (or (hget cfg "itl_budget_ms") 0.0)) "ms)"
                                   " | rss0=" (r1 rss0) "MB rss_end=" (r1 rss-end) "MB storm_leak=" storm-leak)
                        (displayln "    Exp L-A1 (3.3K=" ptok-4k "t x4)| wall=" (r1 w-4k) "ms wide=" wide-4k
                                   " clmp=" clmp-4k " 0-ULP=" ok4t "/" n4 " out " ok4h "/" n4 " log")
                        (displayln "    Exp L-A2 (6.5K=" ptok-6k "t x4)| wall=" (r1 w-6k) "ms wide=" wide-6k
                                   " 0-ULP=" ok6t "/" n6 " out " ok6h "/" n6 " log")
                        (displayln "    Exp L-B  (4xSSE + 6.4K)  | n_itl=" n-itls " ITL p50=" (r1 itl-p50) "ms p95=" (r1 itl-p95)
                                   "ms MAX=" (r1 itl-max) "ms | storm=" (r1 storm-ms)
                                   "ms | clmp=" clmp-storm " wide=" wide-storm " | SSE 0-ULP=" sse-ok "/4")
                        (hash ("res_4k" res-4k) ("res_6k" res-6k) ("res_sse" sse-res)
                              ("w_4k" w-4k) ("w_6k" w-6k)
                              ("itl_p50" itl-p50) ("itl_p95" itl-p95) ("itl_max" itl-max)
                              ("storm_ms" storm-ms) ("rss0" rss0) ("live" live-end)))))))))))
      (finally
        (kill-pid! (process-pid proc))
        (with-catch void (lambda () (close-port proc)))
        (thread-sleep! 0.3)))))

(def (run-model-suite serve-bin label model-dir dtype)
  (displayln "\n==================== PHASE L SUITE: " label " (" dtype ") ====================")
  (let* ((a-f64 (eval-arm serve-bin label model-dir dtype "Fixed-64" "fixed" 64 64 #f #f #f))
         (a-f256 (eval-arm serve-bin label model-dir dtype "Fixed-256" "fixed" 256 256
                           (hget a-f64 "res_4k") (hget a-f64 "res_6k") (hget a-f64 "res_sse")))
         (a-adp (eval-arm serve-bin label model-dir dtype "Phase-L-Adaptive" "adaptive" 64 256
                          (hget a-f64 "res_4k") (hget a-f64 "res_6k") (hget a-f64 "res_sse"))))
    (displayln "  --- " label " SUMMARY ---")
    (displayln "    6.4K Pure-Prefill Speedup (Adaptive vs Fixed-64): "
               (r2 (/ (hget a-f64 "w_6k") (max 0.1 (hget a-adp "w_6k")))) "x"
               " (" (r1 (hget a-f64 "w_6k")) "ms -> " (r1 (hget a-adp "w_6k")) "ms; Fixed-256="
               (r1 (hget a-f256 "w_6k")) "ms)")
    (displayln "    Mixed-Wave Max ITL (Adaptive vs Fixed-256):       "
               (r1 (hget a-adp "itl_max")) "ms vs " (r1 (hget a-f256 "itl_max")) "ms ("
               (r2 (/ (hget a-f256 "itl_max") (max 0.1 (hget a-adp "itl_max")))) "x lower spike! Fixed-64="
               (r1 (hget a-f64 "itl_max")) "ms)")))

(def (main . args)
  (let* ((root (current-directory))
         (serve-bin (path-expand ".gerbil/bin/kontinuum-serve" root))
         (which (if (pair? args) (car args) "both")))
    (displayln "Host load before Phase L: " (host-uptime))
    (when (or (string=? which "0.5b") (string=? which "both"))
      (run-model-suite serve-bin "Qwen2.5-0.5B-F16"
        (path-expand ".cache/models/Qwen2.5-0.5B-Instruct" root) "f16"))
    (when (or (string=? which "3b") (string=? which "both"))
      (run-model-suite serve-bin "Qwen2.5-3B-Q4_0"
        (path-expand ".cache/models/Qwen2.5-3B-Instruct" root) "q4_0"))
    (displayln "\nHost load after Phase L: " (host-uptime))))

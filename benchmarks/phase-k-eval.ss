;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase K Pure-Gerbil Live Silicon & Adversarial Benchmark Suite (ADR-0008):
;;;   Exp K-A: Cold 12-Agent x 3-Repo Burst (56 out tok) — K1 Streaming Incremental
;;;            Lineage Pool (stride=8 across M0..M3) vs Uncached & w=0 (12/12 0-ULP).
;;;   Exp K-B: Rolling Staggered Arrival (4 long decode + 8 mid-decode arrivals) —
;;;            K2 Per-Slot Dual `buf_logits[2]` Async Overlap (12/12 0-ULP).
;;;   Exp K-C: Real ~3.4K–4K Long-Context Multi-Agent Prefix Sharing & Streaming
;;;            Decode (4 concurrent agents, 48 out tok, 4/4 0-ULP).
;;;   Exp K-D: Adversarial Security & Non-Regression Gate:
;;;            (1) Stale ProducerDigest cross-producer isolation (0 cache, 0 pool hits/streams),
;;;            (2) Zero-overlap adversarial prose non-regression (4/4 0-ULP).
;;; Zero Python dependencies — uses strictly sealed 5-route OpenAI HTTP/1.1 API.

(import :std/encoding/json
        :std/misc/ports)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (now-ms) (* (time->seconds (current-time)) 1000.0))

(def (r1 x) (/ (round (* x 10.0)) 10.0))
(def (r2 x) (/ (round (* x 100.0)) 100.0))
(def (r3 x) (/ (round (* x 1000.0)) 1000.0))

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

(def (pick-free-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (port (socket-info-port-number (tcp-server-socket-info srv))))
    (close-port srv)
    port))

(def (host-uptime)
  (with-catch
    (lambda (_e) "unknown")
    (lambda ()
      (let* ((p (open-process (list path: "/usr/bin/uptime" stdout-redirection: #t)))
             (ln (read-line p)))
        (process-status p)
        (close-port p)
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

(def (kill-pid! pid)
  (with-catch void
    (lambda ()
      (let ((p (open-process (list path: "/bin/kill" arguments: (list "-TERM" (number->string pid))
                                   stderr-redirection: #t))))
        (process-status p)
        (close-port p)))))

(def (wait-health port proc timeout-s)
  (let ((deadline (+ (time->seconds (current-time)) timeout-s)))
    (let lp ()
      (cond
        ((> (time->seconds (current-time)) deadline) (error "server health timeout" port))
        (else
          (let ((ok (with-catch (lambda (_e) #f)
                      (lambda ()
                        (let-values (((st body) (http-json port "GET" "/health" #f)))
                          (and (= st 200) (equal? (hget body "status") "ok")))))))
            (if ok #t (begin (thread-sleep! 0.15) (lp)))))))))

(def (launch-serve serve-bin port model-dir dtype prefill-chunk arena-blocks)
  (let* ((env-pairs
           (list (string-append "KONTINUUM_PORT=" (number->string port))
                 (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                 (string-append "KONTINUUM_DTYPE=" dtype)
                 "KONTINUUM_FORMAT=auto"
                 "KONTINUUM_BACKEND=metal"
                 "KONTINUUM_MAX_BATCH=16"
                 "KONTINUUM_MAX_SEQ_LEN=4096"
                 (string-append "KONTINUUM_PREFILL_CHUNK=" (number->string prefill-chunk))
                 (string-append "KONTINUUM_ARENA_BLOCKS=" (number->string arena-blocks))
                 "PATH=/usr/bin:/bin:/opt/homebrew/bin"))
         (proc (open-process
                 (list path: serve-bin
                       arguments: '("-:p8,max-heap=2G")
                       environment: env-pairs
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (wait-health port proc 90.0)
    proc))

(def (get-metrics port)
  (let-values (((st m) (http-json port "GET" "/metrics" #f)))
    (unless (= st 200) (error "GET /metrics failed" st))
    m))

(def (build-12-agent-tasks ns)
  (let* ((org-pad
          (str-repeat
            (string-append
              "Deterministic Agent-Core operating protocol: every sub-agent MUST emit strict JSON "
              "action receipts containing repo, agent_id, turn, status, checks, and next_action. "
              "Never leak unverified tool mutations; enforce COW continuation rollback on invariant drift. "
              "Standard check suite keys: cow_refcount, zero_ulp_gemm, bitset_guard, epoch_pin. ")
            5))
         (s0-id (string-append ns "_org_sink"))
         (s1-id (string-append ns "_org_pol"))
         (g-nodes
           (list (hash ("id" s0-id) ("version" 1) ("stratum" 0) ("suffix" #t)
                       ("parents" '()) ("deps" '())
                       ("payload" (hash ("role" "agent-core-org-sink") ("ns" ns) ("policy" org-pad))))
                 (hash ("id" s1-id) ("version" 1) ("stratum" 1) ("suffix" #t)
                       ("parents" (list s0-id)) ("deps" (list s0-id))
                       ("payload" (hash ("assurance" "0ulp") ("rollback" "cow-srfi226") ("rules" org-pad))))))
         (repos
           (list (cons "repo_alpha" (str-repeat "kernel/arena.c, kernel/speculative.c, metal/shaders_p3b_decode.h, metal/shaders_f16_gemm.h. " 14))
                 (cons "repo_beta"  (str-repeat "compiler/c4_linearize.ss, compiler/ascent_relations.ss, runtime/fiber_scheduler.ss, runtime/batch_coalescer.ss. " 14))
                 (cons "repo_gamma" (str-repeat "proofs/quint/cow_speculative_tree_verifier.qnt, proofs/lean/ContinuationKV.lean, adr/adr-0008.org. " 14))))
         (tasks '()))
    (for-each
      (lambda (rp)
        (let* ((rname (car rp))
               (rbody (cdr rp))
               (r-id (string-append ns "_idx_" rname))
               (r-node (hash ("id" r-id) ("version" 1) ("stratum" 2) ("suffix" #f)
                             ("parents" (list s1-id)) ("deps" (list s1-id))
                             ("payload" (hash ("repository" rname) ("index_summary" rbody))))))
          (let lp ((ai 0))
            (when (< ai 4)
              (let* ((aid (string-append rname "_agent_" (number->string ai)))
                     (tid (string-append ns "_task_" aid))
                     (tmpl (string-append
                             "{\"repo\": \"" rname "\", \"agent_id\": \"" aid
                             "\", \"turn\": 1, \"status\": \"pending\", \"checks\": {\"cow_refcount\": \"pass\", "
                             "\"zero_ulp_gemm\": \"pass\", \"bitset_guard\": \"pass\", \"epoch_pin\": \"pass\"}, "
                             "\"next_action\": \"verify_patch\"}"))
                     (t-node (hash ("id" tid) ("version" 1) ("stratum" 3) ("suffix" #f)
                                   ("parents" (list r-id)) ("deps" (list r-id))
                                   ("payload" (hash ("agent" aid) ("repo" rname) ("template_receipt" tmpl)))))
                     (suf (string-append
                            "\nEmit the Turn 1 JSON receipt for " aid
                            " matching template_receipt with \"status\": \"verified\" (JSON only):\n")))
                (set! tasks (cons (list aid (string-append ns "_" aid) tid (append g-nodes (list r-node t-node)) suf) tasks)))
              (lp (+ ai 1))))))
      repos)
    (reverse tasks)))

(def (run-concurrent-burst port tasks max-toks opts (stagger-first-n 0) (stagger-ms 0.0))
  (let* ((m0 (get-metrics port))
         (pf0 (or (hget m0 "prefill_coalescer") (hash)))
         (lp0 (or (hget m0 "lineage_draft_pool") (hash)))
         (t0 (now-ms))
         (idx 0)
         (ths
           (map (lambda (tk)
                  (let ((my-i idx))
                    (set! idx (+ idx 1))
                    (spawn
                      (lambda ()
                        (when (and (> stagger-first-n 0) (>= my-i stagger-first-n))
                          (thread-sleep! (/ (* (+ 1 (- my-i stagger-first-n)) stagger-ms) 1000.0)))
                        (let* ((aid (car tk))
                               (sid (cadr tk))
                               (rid (caddr tk))
                               (nds (cadddr tk))
                               (suf (car (cddddr tk)))
                               (mt (if (and (> stagger-first-n 0) (< my-i stagger-first-n))
                                     80
                                     max-toks))
                               (body (hash ("prompt" suf)
                                           ("max_tokens" mt)
                                           ("verify_logits_hash" #t)
                                           ("context_graph" (hash ("session_id" sid) ("root_id" rid) ("nodes" nds))))))
                          (for-each (lambda (kv) (hash-put! body (car kv) (cdr kv))) opts)
                          (let ((rt0 (now-ms)))
                            (let-values (((st resp) (http-json port "POST" "/v1/completions" body)))
                              (unless (= st 200) (error "completion failed" aid st resp))
                              (list aid (- (now-ms) rt0) resp))))))))
                tasks))
         (res (map thread-join! ths))
         (wall (- (now-ms) t0))
         (m1 (get-metrics port))
         (pf1 (or (hget m1 "prefill_coalescer") (hash)))
         (lp1 (or (hget m1 "lineage_draft_pool") (hash)))
         (out-tbl (make-hash-table))
         (h-tbl (make-hash-table))
         (tot-in 0) (tot-cached 0) (tot-gen 0) (tot-pass 0))
    (for-each
      (lambda (item)
        (let* ((aid (car item))
               (resp (caddr item))
               (txt (hget (car (hget resp "choices")) "text" ""))
               (k (hget resp "kontinuum" (hash)))
               (u (hget resp "usage" (hash)))
               (sp (hget k "speculative" (hash)))
               (gen (hget u "completion_tokens" 0)))
          (hash-put! out-tbl aid txt)
          (hash-put! h-tbl aid (hget k "logits_chain_fnv64" 0))
          (set! tot-in (+ tot-in (hget u "prompt_tokens" 0)))
          (set! tot-cached (+ tot-cached (hget k "radix_ttl_cached_tokens" 0)))
          (set! tot-gen (+ tot-gen gen))
          (set! tot-pass (+ tot-pass (hget sp "verify_passes" gen)))))
      res)
    (hash ("wall_ms" wall)
          ("tot_in" tot-in)
          ("tot_cached" tot-cached)
          ("tot_gen" tot-gen)
          ("tot_pass" tot-pass)
          ("tau" (if (> tot-pass 0) (/ (* 1.0 tot-gen) tot-pass) 1.0))
          ("sf_forks" (- (hget pf1 "single_flight_follower_forks" 0) (hget pf0 "single_flight_follower_forks" 0)))
          ("coal_w" (- (hget pf1 "coalesced_prefill_waves" 0) (hget pf0 "coalesced_prefill_waves" 0)))
          ("fused_lg" (- (hget pf1 "fused_final_logits_hits" 0) (hget pf0 "fused_final_logits_hits" 0)))
          ("dual_ovl" (- (hget pf1 "dual_slot_logits_overlaps" 0) (hget pf0 "dual_slot_logits_overlaps" 0)))
          ("stream_chunks" (- (hget lp1 "stream_chunks" 0) (hget lp0 "stream_chunks" 0)))
          ("pool_hits" (- (hget lp1 "hits" 0) (hget lp0 "hits" 0)))
          ("gpu_ovl_ms" (- (hget m1 "gpu_overlap_ms_total" 0.0) (hget m0 "gpu_overlap_ms_total" 0.0)))
          ("gpu_cov" (hget m1 "gpu_cmd_time_coverage_pct" 0.0))
          ("rss_mb" (/ (hget m1 "rss_kb" 0) 1024.0))
          ("out_tbl" out-tbl)
          ("h_tbl" h-tbl))))

(def (count-0ulp ref-r cand-r keys)
  (let ((ro (hget ref-r "out_tbl")) (rh (hget ref-r "h_tbl"))
        (co (hget cand-r "out_tbl")) (ch (hget cand-r "h_tbl"))
        (ok-o 0) (ok-l 0))
    (for-each
      (lambda (k)
        (when (equal? (hash-get ro k) (hash-get co k)) (set! ok-o (+ ok-o 1)))
        (when (equal? (hash-get rh k) (hash-get ch k)) (set! ok-l (+ ok-l 1))))
      keys)
    (values ok-o ok-l)))

(def (build-4k-tasks ns)
  (let* ((big-doc
          (str-repeat
            (string-append
              "Architecture invariant ledger: every paged COW KV block enforces atomic refcount conservation, "
              "Split-8 in-register FlashGQA reduction order, 0-ULP step-8 simdgroup_matrix accumulation, "
              "ProducerDigest salt isolation across live-evolution epochs, and zero-leak fence drainage. ")
            13))
         (s0 (string-append ns "_s0"))
         (s1 (string-append ns "_s1"))
         (s2 (string-append ns "_s2"))
         (base
           (list (hash ("id" s0) ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("deps" '())
                       ("payload" (hash ("role" "4k-org-sink") ("spec" big-doc))))
                 (hash ("id" s1) ("version" 1) ("stratum" 1) ("suffix" #t) ("parents" (list s0)) ("deps" (list s0))
                       ("payload" (hash ("policy" big-doc))))
                 (hash ("id" s2) ("version" 1) ("stratum" 2) ("suffix" #f) ("parents" (list s1)) ("deps" (list s1))
                       ("payload" (hash ("repo_index" (string-append big-doc big-doc))))))))
    (let lp ((i 0) (acc '()))
      (if (>= i 4) (reverse acc)
        (let* ((aid (string-append "lc4k_a" (number->string i)))
               (tid (string-append ns "_t_" aid))
               (tmpl (string-append
                       "{\"agent\": \"" aid "\", \"context_tier\": \"4k\", \"status\": \"pending\", "
                       "\"invariants\": {\"cow\": \"pass\", \"zero_ulp\": \"pass\", \"dual_slot\": \"pass\"}}"))
               (tn (hash ("id" tid) ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" (list s2)) ("deps" (list s2))
                         ("payload" (hash ("agent" aid) ("template" tmpl)))))
               (suf (string-append "\nEmit JSON receipt for " aid " matching template with status verified (JSON only):\n")))
          (lp (+ i 1) (cons (list aid (string-append ns "_" aid) tid (append base (list tn)) suf) acc)))))))

(def (run-model-suite serve-bin label model-dir dtype prefill-chunk is-3b?)
  (let* ((port (pick-free-port))
         (proc (launch-serve serve-bin port model-dir dtype prefill-chunk 4096)))
    (try
      (begin
        (let* ((m0 (get-metrics port))
               (ms (hget m0 "mode_selector" (hash)))
               (tw (hget ms "calibrated_t_wave_ms" (hash))))
          (displayln "\n[" label " Startup Calibration] B1=" (r2 (hget tw "B1" 0.0))
                     " B8=" (r2 (hget tw "B8" 0.0)) " B16=" (r2 (hget tw "B16" 0.0))
                     " B60=" (r2 (hget tw "B60" 0.0)) "ms | B_ridge=" (hget ms "calibrated_b_ridge")))

        ;; EXP K-A: Cold 12-Agent x 3-Repo Burst (56 tok) — Streaming Online Lineage Pool Proof!
        (displayln "================ EXP K-A: COLD 12-AGENT BURST + STREAMING POOL (" label ") ================")
        (let* ((t-unc (build-12-agent-tasks "ka_unc"))
               (t-w0  (build-12-agent-tasks "ka_w0"))
               (t-aut (build-12-agent-tasks "ka_auto"))
               ;; Note: `ns` is embedded in node IDs/payloads, so to compare exact 0-ULP across
               ;; uncached vs Phase K Auto on identical prompts, run uncached ref on `t-aut`!
               (r-ref (run-concurrent-burst port t-aut 56 '(("disable_sharing" . #t) ("speculative_w" . 0))))
               (r-w0  (run-concurrent-burst port t-w0  56 '(("disable_sharing" . #f) ("speculative_w" . 0))))
               (r-aut (run-concurrent-burst port t-aut 56 '(("disable_sharing" . #f) ("execution_mode" . "auto"))))
               (aids  (map car t-aut)))
          (let-values (((oko okl) (count-0ulp r-ref r-aut aids)))
            (unless (and (= oko 12) (= okl 12)) (error "Exp K-A 0-ULP mismatch" oko okl))
            (displayln "  Cold Uncached (12x56t)   | wall=" (r1 (hget r-ref "wall_ms")) "ms cached="
                       (hget r-ref "tot_cached") "/" (hget r-ref "tot_in") " rss=" (r1 (hget r-ref "rss_mb")) "MB")
            (displayln "  Cold Phase K w0          | wall=" (r1 (hget r-w0 "wall_ms")) "ms ("
                       (r2 (/ (hget r-ref "wall_ms") (max 1.0 (hget r-w0 "wall_ms")))) "x) sf=" (hget r-w0 "sf_forks")
                       " stream_ch=" (hget r-w0 "stream_chunks") " dual_ovl=" (hget r-w0 "dual_ovl"))
            (displayln "  Cold Phase K Auto (LIVE) | wall=" (r1 (hget r-aut "wall_ms")) "ms ("
                       (r2 (/ (hget r-ref "wall_ms") (max 1.0 (hget r-aut "wall_ms")))) "x vs unc, "
                       (r2 (/ (hget r-w0 "wall_ms") (max 1.0 (hget r-aut "wall_ms")))) "x vs w0) tau="
                       (r2 (hget r-aut "tau")) " stream_ch=" (hget r-aut "stream_chunks")
                       " pool_hits=" (hget r-aut "pool_hits") " sf=" (hget r-aut "sf_forks")
                       " dual_ovl=" (hget r-aut "dual_ovl") " " oko "/12 out " okl "/12 log")))

        ;; EXP K-B: Rolling Staggered Arrivals — Dual-Slot `buf_logits[2]` Async Overlap Proof!
        (displayln "================ EXP K-B: ROLLING DUAL-SLOT BUF_LOGITS OVERLAP (" label ") ================")
        (let* ((t-kb  (build-12-agent-tasks "kb_roll"))
               (stagger (if is-3b? 90.0 35.0))
               (r-ref (run-concurrent-burst port t-kb 32 '(("disable_sharing" . #t) ("speculative_w" . 0)) 4 0.0))
               (r-ovl (run-concurrent-burst port t-kb 32 '(("disable_sharing" . #f) ("execution_mode" . "auto")) 4 stagger))
               (aids  (map car t-kb)))
          (let-values (((oko okl) (count-0ulp r-ref r-ovl aids)))
            (unless (and (= oko 12) (= okl 12)) (error "Exp K-B 0-ULP mismatch" oko okl))
            (displayln "  Rolling Uncached Ref     | wall=" (r1 (hget r-ref "wall_ms")) "ms")
            (displayln "  Rolling Phase K DualSlot | wall=" (r1 (hget r-ovl "wall_ms")) "ms ("
                       (r2 (/ (hget r-ref "wall_ms") (max 1.0 (hget r-ovl "wall_ms")))) "x) dual_ovl="
                       (hget r-ovl "dual_ovl") " fused_lg=" (hget r-ovl "fused_lg")
                       " stream_ch=" (hget r-ovl "stream_chunks") " pool_hits=" (hget r-ovl "pool_hits")
                       " tau=" (r2 (hget r-ovl "tau")) " " oko "/12 out " okl "/12 log")))

        ;; EXP K-C: Real ~3.4K–4K Long-Context Multi-Agent Prefix Sharing & Streaming Decode!
        (displayln "================ EXP K-C: 4K LONG-CONTEXT MULTI-AGENT (" label ") ================")
        (let* ((t-4k  (build-4k-tasks "kc_4k"))
               (r-ref (run-concurrent-burst port t-4k 48 '(("disable_sharing" . #t) ("speculative_w" . 0))))
               (r-k   (run-concurrent-burst port t-4k 48 '(("disable_sharing" . #f) ("execution_mode" . "auto"))))
               (aids  (map car t-4k)))
          (let-values (((oko okl) (count-0ulp r-ref r-k aids)))
            (unless (and (= oko 4) (= okl 4)) (error "Exp K-C 4K 0-ULP mismatch" oko okl))
            (displayln "  4K Cold Uncached (4x48t) | wall=" (r1 (hget r-ref "wall_ms")) "ms prompt_tok/req="
                       (quotient (hget r-ref "tot_in") 4) " rss=" (r1 (hget r-ref "rss_mb")) "MB")
            (displayln "  4K Cold Phase K Auto     | wall=" (r1 (hget r-k "wall_ms")) "ms ("
                       (r2 (/ (hget r-ref "wall_ms") (max 1.0 (hget r-k "wall_ms")))) "x!) cached="
                       (hget r-k "tot_cached") "/" (hget r-k "tot_in") " sf=" (hget r-k "sf_forks")
                       " stream_ch=" (hget r-k "stream_chunks") " pool_hits=" (hget r-k "pool_hits")
                       " tau=" (r2 (hget r-k "tau")) " " oko "/4 out " okl "/4 log")))

        ;; EXP K-D: Adversarial ProducerDigest Isolation & Zero-Overlap Prose Non-Regression!
        (displayln "================ EXP K-D: PRODUCER ISOLATION & PROSE GATE (" label ") ================")
        (let* ((t-iso (car (build-12-agent-tasks "ka_auto")))
               (aid (car t-iso)) (rid (caddr t-iso)) (nds (cadddr t-iso)) (suf (car (cddddr t-iso)))
               (stale-pd (hash ("weights_id" 999) ("prefix_layer" 7) ("numeric_mode" 0) ("kv_layout" 32))))
          (let-values (((s1 r1-resp)
                        (http-json port "POST" "/v1/completions"
                          (hash ("prompt" suf) ("max_tokens" 20) ("disable_sharing" #t) ("speculative_w" 0)
                                ("verify_logits_hash" #t)
                                ("context_graph" (hash ("session_id" "kd_ref") ("root_id" rid) ("nodes" nds)))))))
            (let* ((m0 (get-metrics port))
                   (lp0 (or (hget m0 "lineage_draft_pool") (hash))))
              (let-values (((s2 r2-resp)
                            (http-json port "POST" "/v1/completions"
                              (hash ("prompt" suf) ("max_tokens" 20) ("disable_sharing" #f) ("execution_mode" "auto")
                                    ("verify_logits_hash" #t)
                                    ("context_graph" (hash ("session_id" "kd_stale") ("root_id" rid)
                                                           ("producer_digest" stale-pd) ("nodes" nds)))))))
                (let* ((m1 (get-metrics port))
                       (lp1 (or (hget m1 "lineage_draft_pool") (hash)))
                       (dh (- (hget lp1 "hits" 0) (hget lp0 "hits" 0)))
                       (ds (- (hget lp1 "stream_chunks" 0) (hget lp0 "stream_chunks" 0)))
                       (contam (hpath r2-resp "kontinuum" "c4_graph_kv" "producer_contaminated"))
                       (cached (hpath r2-resp "kontinuum" "radix_ttl_cached_tokens"))
                       (same-o (equal? (hget (car (hget r1-resp "choices")) "text")
                                       (hget (car (hget r2-resp "choices")) "text")))
                       (same-h (equal? (hpath r1-resp "kontinuum" "logits_chain_fnv64")
                                       (hpath r2-resp "kontinuum" "logits_chain_fnv64"))))
                  (unless (and (= s1 200) (= s2 200) contam (= cached 0) (= dh 0) (= ds 0) same-o same-h)
                    (error "Exp K-D ProducerDigest isolation failed" contam cached dh ds same-o same-h))
                  (displayln "  Stale ProducerDigest     | contaminated=" contam " cached=" cached
                             " pool_hits_delta=" dh " stream_delta=" ds " 0-ULP=PASS"))))))
        (let* ((proses
                 '("Explain how deep-sea hydrothermal vents sustain chemosynthetic ecosystems in plain prose:\n"
                   "Describe why alpine glaciers carve U-shaped valleys over geological timescales in clear prose:\n"
                   "Summarize how acoustic resonance shapes violin spruce soundboards in natural prose:\n"
                   "Outline how migratory arctic terns navigate ocean winds across hemispheres in plain prose:\n"))
               (run-prose
                 (lambda (opts)
                   (let ((t0 (now-ms)) (outs '()) (hs '()))
                     (for-each
                       (lambda (pr)
                         (let ((body (hash ("prompt" pr) ("max_tokens" 48) ("verify_logits_hash" #t))))
                           (for-each (lambda (kv) (hash-put! body (car kv) (cdr kv))) opts)
                           (let-values (((st resp) (http-json port "POST" "/v1/completions" body)))
                             (unless (= st 200) (error "prose failed" st))
                             (set! outs (cons (hget (car (hget resp "choices")) "text") outs))
                             (set! hs (cons (hpath resp "kontinuum" "logits_chain_fnv64") hs)))))
                       proses)
                     (values (- (now-ms) t0) (reverse outs) (reverse hs))))))
          (let-values (((ms0 o0 h0) (run-prose '(("speculative_w" . 0))))
                       ((msa oa ha) (run-prose '(("execution_mode" . "auto")))))
            (unless (and (equal? o0 oa) (equal? h0 ha))
              (error "Exp K-D prose 0-ULP mismatch"))
            (displayln "  Adversarial Prose (4x48) | w0=" (r1 ms0) "ms | Auto=" (r1 msa)
                       "ms (" (r3 (/ msa (max 1.0 ms0))) "x) 4/4 0-ULP=PASS"))))
      (finally
        (kill-pid! (process-pid proc))
        (with-catch void (lambda () (close-port proc)))))))

(def (main . args)
  (let* ((sel (if (pair? args) (car args) "both"))
         (root (current-directory))
         (serve-bin (path-expand ".gerbil/bin/kontinuum-serve" root)))
    (displayln "Host load before Phase K: " (host-uptime))
    (when (or (string=? sel "0.5b") (string=? sel "both"))
      (run-model-suite serve-bin "Qwen2.5-0.5B-F16"
                       (path-expand ".cache/models/Qwen2.5-0.5B-Instruct" root) "f16" 128 #f))
    (when (or (string=? sel "3b") (string=? sel "both"))
      (run-model-suite serve-bin "Qwen2.5-3B-Q4_0"
                       (path-expand ".cache/models/Qwen2.5-3B-Instruct" root) "q4_0" 64 #t))
    (displayln "\nHost load after Phase K: " (host-uptime))))

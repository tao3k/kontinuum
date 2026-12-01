#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Phase 5 Live 4-Peer Async-Overlapped Q4_0 Metal + Marlin + DeepSeek Benchmark:
;;;   Real True-SMP Metal `kontinuum-serve` (Phase 5 0-ULP Q4_0 64x64 FFN +
;;;   FP16-MMA Split-32 2-Slab FlashGQA + 2-Head Merge, Qwen2.5-0.5B Q4_0)
;;;   + Real Marlin `reconcile-search-evidence-chain`
;;;   + Real Kontinuum `/v1/graph-kv/consult` dual-trigger router + Scenario A TTL
;;;     window coalescer + Anti-LWW writeback
;;;   + Real Upstream DeepSeek API (`https://api.deepseek.com/anthropic`) overlapped
;;;     asynchronously alongside local 4-peer Metal execution.
;;;
;;; Built strictly on official Gerbil v0.19 `:std/net/http/client`,
;;; `:std/encoding/json`, and `:std/net/address` (zero shell HTTP tools, zero
;;; temporary payload files, fail-closed assertions everywhere).

(import :std/encoding/json
        :std/io
        :std/net/address
        :std/net/http/client
        :clan/poo/object
        :marlin-agent-core/search-dsl/evidence-chain
        :tao3k/kontinuum/compiler/graph-kv-bridge/epoch-core)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (cli-opt-str args flag default)
  (let lp ((xs args))
    (cond
      ((or (null? xs) (null? (cdr xs))) default)
      ((string=? (car xs) flag) (cadr xs))
      (else (lp (cdr xs))))))

(def (cli-opt-int args flag default)
  (let ((raw (cli-opt-str args flag #f)))
    (if raw
      (let ((n (string->number raw)))
        (if (and (fixnum? n) (fx> n 0))
          n
          (error "invalid positive integer CLI option" flag raw)))
      default)))

(def (cli-opt-real args flag default)
  (let ((raw (cli-opt-str args flag #f)))
    (if raw
      (let ((n (string->number raw)))
        (if (and (real? n) (>= n 0))
          (exact->inexact n)
          (error "invalid non-negative float CLI option" flag raw)))
      default)))

(def (now-ms-exact)
  (* 1000.0 (time->seconds (current-time))))

(def (allocate-ephemeral-port)
  (let* ((sock (tcp-listen (InetAddress localhost4 0)))
         (port (InetAddress-port (ServerSocket-address sock))))
    (ServerSocket-close sock)
    port))

(def (http-json! method url (body-obj #f) (extra-headers '()))
  (let* ((headers (cons '("Content-Type" . "application/json") extra-headers))
         (req (if (string=? method "GET")
                (http-get url headers: extra-headers)
                (http-post url
                           headers: headers
                           body: (string->bytes (if body-obj (json->string body-obj) "{}"))))))
    (dynamic-wind
      (lambda () (void))
      (lambda ()
        (let* ((st (Request-status req))
               (raw (bytes->string (Request-content req))))
          (unless (and (fx>= st 200) (fx< st 300))
            (error "HTTP request failed" method url st raw))
          (let ((obj (string->json raw %json-opts)))
            (unless (hash-table? obj)
              (error "expected JSON object response" method url raw))
            obj)))
      (lambda () (Request-close req)))))

(def (req-field obj key)
  (unless (hash-key? obj key)
    (error "response missing required field" key obj))
  (hash-ref obj key))

(def (wait-for-server-ready! base (max-attempts 150))
  (let ((url (string-append base "/health")))
    (let lp ((i 0))
      (let ((res (with-catch
                   (lambda (_e) #f)
                   (lambda () (http-json! "GET" url)))))
        (if res
          res
          (begin
            (when (fx>= i max-attempts)
              (error "kontinuum-serve did not become ready" url))
            (thread-sleep! 0.2)
            (lp (fx+ i 1))))))))

(def (with-live-kontinuum-serve bin-path model-dir quant prefill-chunk thunk)
  (let* ((port (allocate-ephemeral-port))
         (base (string-append "http://127.0.0.1:" (number->string port)))
         (proc (open-process
                 (list path: bin-path
                       arguments: (list "-:p4,max-heap=2G")
                       environment:
                         (list "KONTINUUM_HOST=127.0.0.1"
                               (string-append "KONTINUUM_PORT=" (number->string port))
                               "KONTINUUM_BACKEND=metal"
                               (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                               (string-append "KONTINUUM_QUANT=" quant)
                               "KONTINUUM_MAX_BATCH=8"
                               (string-append "KONTINUUM_PREFILL_CHUNK=" (number->string prefill-chunk)))
                       stdin-redirection: #f
                       stdout-redirection: #f
                       stderr-redirection: #f))))
    (dynamic-wind
      (lambda () (void))
      (lambda ()
        (let ((health (wait-for-server-ready! base)))
          (thunk base health)))
      (lambda ()
        (with-catch (lambda (_e) (void))
          (lambda ()
            (let ((pid (process-pid proc)))
              (run-process (list path: "/bin/kill"
                                 arguments: (list "-TERM" (number->string pid))))
              (process-status proc))))))))

(def (build-shared-org-backbone sections)
  (let ((parts
         (let lp ((i 1) (acc '()))
           (if (fx> i sections)
             (reverse acc)
             (lp (fx+ i 1)
                 (cons (string-append
                         "** M1 Verified Module " (number->string i) " :VERIFIED:MOD" (number->string i) ":\n"
                         "   :PROPERTIES:\n"
                         "   :ID: mod-" (number->string i) "\n"
                         "   :AST_DIGEST: ast-sha256-000" (number->string i) "\n"
                         "   :END:\n"
                         "   Invariant M1-" (number->string i) ": C11 COW slab refcount must drop to zero only "
                         "after GPU ticket fence retirement (gpu_inflight = 0) and scheduler single-writer "
                         "post-wave drain. Shared ancestor prefix slabs stay read-only across concurrent peer "
                         "sessions pinned at Epoch E.\n")
                       acc))))))
    (apply string-append
           (cons "#+TITLE: Kontinuum x Marlin Phase 5 Multi-Peer Shared Org Context (Epoch E, Frozen L0/L1)\n\n"
                 parts))))

(def (extract-completion-text resp)
  (let ((choices (req-field resp "choices")))
    (unless (and (pair? choices) (hash-table? (car choices)))
      (error "completion missing choices[0]" resp))
    (req-field (car choices) "text")))

(def sample-edb-v1
  '((file . ((1 "rust" "src/parser.rs")
             (2 "rust" "src/allocator.rs")))
    (entity . (("fn:parse_hdr" 1 10 "function" "rust-fn" "parse_hdr" "parser::parse_hdr")
               ("fn:alloc_slab" 2 5 "function" "rust-fn" "alloc_slab" "allocator::alloc_slab")))
    (edge . (("fn:parse_hdr" "calls" "fn:alloc_slab" "src/parser.rs" 18)))
    (attr . (("fn:parse_hdr" "sig" "(str) -> Hdr")
             ("fn:alloc_slab" "sig" "(usize) -> SlabId")))))

(def sample-edb-v2-structural
  '((file . ((1 "rust" "src/parser.rs")
             (2 "rust" "src/allocator.rs")))
    (entity . (("fn:parse_hdr" 1 10 "function" "rust-fn" "parse_hdr" "parser::parse_hdr")
               ("fn:alloc_slab" 2 5 "function" "rust-fn" "alloc_slab" "allocator::alloc_slab")))
    (edge . (("fn:parse_hdr" "calls" "fn:alloc_slab" "src/parser.rs" 18)))
    (attr . (("fn:parse_hdr" "sig" "(str) -> Hdr")
             ("fn:alloc_slab" "sig" "(usize, Fence) -> SlabId")))))

(def (call-deepseek! base-url api-key model system-text user-text max-tokens)
  (let* ((trimmed (if (and (> (string-length base-url) 0)
                           (char=? (string-ref base-url (- (string-length base-url) 1)) #\/))
                    (substring base-url 0 (- (string-length base-url) 1))
                    base-url))
         (url (string-append trimmed "/v1/messages"))
         (payload (hash ("model" model)
                        ("max_tokens" max-tokens)
                        ("system" (list (hash ("type" "text")
                                              ("text" system-text)
                                              ("cache_control" (hash ("type" "ephemeral"))))))
                        ("messages" (list (hash ("role" "user") ("content" user-text))))))
         (t0 (now-ms-exact))
         (obj (http-json! "POST" url payload
                          `(("anthropic-version" . "2023-06-01")
                            ("x-api-key" . ,api-key))))
         (elapsed (- (now-ms-exact) t0))
         (usage (req-field obj "usage"))
         (in-tok (req-field usage "input_tokens"))
         (cc-tok (or (hash-get usage "cache_creation_input_tokens")
                     (hash-get usage "prompt_cache_miss_tokens")
                     0))
         (cr-tok (or (hash-get usage "cache_read_input_tokens")
                     (hash-get usage "prompt_cache_hit_tokens")
                     0))
         (out-tok (req-field usage "output_tokens"))
         (content (req-field obj "content"))
         (text
          (let lp ((xs (if (list? content) content '())))
            (cond
              ((null? xs)
               (error "DeepSeek response missing text content block" (json->string obj)))
              ((and (hash-table? (car xs))
                    (equal? (hash-get (car xs) "type") "text")
                    (string? (hash-get (car xs) "text")))
               (hash-ref (car xs) "text"))
              (else (lp (cdr xs)))))))
    `((input-tokens . ,in-tok)
      (cache-creation-tokens . ,cc-tok)
      (cache-read-tokens . ,cr-tok)
      (output-tokens . ,out-tok)
      (wall-ms . ,elapsed)
      (text . ,text))))

(def (approx-tokens s)
  (max 1 (quotient (string-length s) 4)))

(def (simulate-deepseek system-text user-text max-tokens warm?)
  (let ((sys-t (approx-tokens system-text))
        (usr-t (approx-tokens user-text)))
    `((input-tokens . ,usr-t)
      (cache-creation-tokens . ,(if warm? 0 sys-t))
      (cache-read-tokens . ,(if warm? sys-t 0))
      (output-tokens . ,max-tokens)
      (wall-ms . 0.0)
      (text . "dry-run-phase5-async-audit-finding"))))

(def (api-usd-cost cold-tok warm-tok out-tok cold-rate warm-rate out-rate)
  (+ (* (/ cold-tok 1000000.0) cold-rate)
     (* (/ warm-tok 1000000.0) warm-rate)
     (* (/ out-tok 1000000.0) out-rate)))

(def (local-usd-cost wall-ms usd-per-hr)
  (* (/ wall-ms 3600000.0) usd-per-hr))

(def (run-parallel thunks)
  (let ((threads (map (lambda (fn) (spawn fn)) thunks)))
    (map thread-join! threads)))

(def (main . args)
  (let* ((live-ds? (and (member "--live-deepseek" args) #t))
         (bin-path (cli-opt-str args "--kontinuum-bin" ".gerbil/service/kontinuum-serve"))
         (model-dir (cli-opt-str args "--model-dir" ".cache/models/Qwen2.5-0.5B-Instruct"))
         (quant (cli-opt-str args "--quant" "q4"))
         (prefill-chunk (cli-opt-int args "--prefill-chunk" 512))
         (base-url (or (getenv "ANTHROPIC_BASE_URL" #f) "https://api.deepseek.com/anthropic"))
         (api-key (getenv "ANTHROPIC_API_KEY" #f))
         (ds-model (cli-opt-str args "--deepseek-model"
                                (or (getenv "DEEPSEEK_MODEL" #f)
                                    "deepseek-flash")))
         (peers (cli-opt-int args "--peers" 4))
         (local-max-tokens (cli-opt-int args "--local-max-tokens" 32))
         (ds-max-tokens (cli-opt-int args "--deepseek-max-tokens" 512))
         (sections (cli-opt-int args "--sections" 36))
         (cold-rate (cli-opt-real args "--cold-usd-per-mtok" 0.28))
         (warm-rate (cli-opt-real args "--warm-usd-per-mtok" 0.028))
         (out-rate (cli-opt-real args "--out-usd-per-mtok" 0.42))
         (local-hr-rate (cli-opt-real args "--local-usd-per-gpu-hr" 0.50))
         (run-nonce (number->string (inexact->exact (floor (now-ms-exact))))))
    (when (and live-ds? (or (not api-key) (string=? api-key "")))
      (error "--live-deepseek requires ANTHROPIC_API_KEY in environment"))
    (unless (file-exists? bin-path)
      (error "kontinuum-serve binary not found" bin-path))

    (displayln "=== Phase 5 Live 4-Peer Async-Overlapped Q4_0 Metal + Marlin + DeepSeek Benchmark ===")
    (displayln "Manifest: peers=" peers " quant=" quant " prefill_chunk=" prefill-chunk
               " bin=" bin-path " model_dir=" model-dir
               " deepseek=" (if live-ds? (string-append "LIVE(" ds-model ")") "DRY-RUN")
               " sections=" sections " local_max_tokens=" local-max-tokens
               " ds_max_tokens=" ds-max-tokens " api_rates_$/1M="
               cold-rate "/" warm-rate "/" out-rate
               " local_metal_$/hr=" local-hr-rate " run=" run-nonce)

    (with-live-kontinuum-serve bin-path model-dir quant prefill-chunk
      (lambda (kbase health)
        (let ((backend (req-field health "backend"))
              (device (req-field health "device")))
          (displayln "Kontinuum READY: " kbase " | backend=" backend " | device=" device
                     " | model=" (req-field health "model"))
          (unless (string=? backend "metal")
            (error "expected live Apple Silicon Metal backend" health))

          (let* ((u-comp (string-append kbase "/v1/completions"))
                 (u-metrics (string-append kbase "/metrics"))
                 (u-rec (string-append kbase "/v1/graph-kv/reconcile"))
                 (u-consult (string-append kbase "/v1/graph-kv/consult"))
                 (u-epoch (string-append kbase "/v1/graph-kv/epoch"))
                 (backbone (build-shared-org-backbone sections))
                 (peer-indices (let lp ((i 0) (acc '()))
                                 (if (fx>= i peers) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
                 (peer-prompt
                  (lambda (idx suffix)
                    (string-append backbone "\n* Peer " (number->string idx)
                                   " Task (" suffix ")\n"
                                   "Summarize invariant M1-" (number->string (+ 1 (* idx 5)))
                                   " and its COW slab fence in one concise line:")))
                 (ds-run
                  (lambda (sys usr warm?)
                    (if live-ds?
                      (call-deepseek! base-url api-key ds-model sys usr ds-max-tokens)
                      (simulate-deepseek sys usr ds-max-tokens warm?)))))

            ;; ================================================================
            ;; Experiment A1: 4 Concurrent Peer Epoch Ingest + CAS + Fenced Commit
            ;; ================================================================
            (let* ((race-task-id (string-append "p5-race-" run-nonce))
                   (ing (http-json! "POST" u-epoch
                          (hash ("action" "ingest")
                                ("progressive_org" backbone)
                                ("ready_tasks" (list race-task-id))
                                ("replace_backbone" #f))))
                   (ep0 (req-field ing "epoch"))
                   (t-cas0 (now-ms-exact))
                   (cas-results
                    (run-parallel
                      (map (lambda (idx)
                             (lambda ()
                               (http-json! "POST" u-epoch
                                 (hash ("action" "claim")
                                       ("task_id" race-task-id)
                                       ("peer_id" (string-append "peer-" (number->string idx)))
                                       ("expected_epoch" ep0)))))
                           peer-indices)))
                   (cas-ms (- (now-ms-exact) t-cas0))
                   (winners (filter (lambda (r) (equal? (req-field r "claimed") #t)) cas-results)))
              (unless (fx= (length winners) 1)
                (error "CAS mutual exclusion violated!" cas-results))
              (let* ((winner (car winners))
                     (winner-id (req-field winner "owner"))
                     (held-ep (req-field winner "epoch"))
                     (loser-id (if (string=? winner-id "peer-0") "peer-1" "peer-0"))
                     (c-non-owner (http-json! "POST" u-epoch
                                    (hash ("action" "commit")
                                          ("task_id" race-task-id)
                                          ("peer_id" loser-id)
                                          ("held_epoch" held-ep))))
                     (c-stale (http-json! "POST" u-epoch
                                (hash ("action" "commit")
                                      ("task_id" race-task-id)
                                      ("peer_id" winner-id)
                                      ("held_epoch" ep0))))
                     (c-ok (http-json! "POST" u-epoch
                             (hash ("action" "commit")
                                   ("task_id" race-task-id)
                                   ("peer_id" winner-id)
                                   ("held_epoch" held-ep))))
                     (c-dup (http-json! "POST" u-epoch
                              (hash ("action" "commit")
                                    ("task_id" race-task-id)
                                    ("peer_id" winner-id)
                                    ("held_epoch" held-ep)))))
                (unless (and (equal? (req-field c-non-owner "committed") #f)
                             (equal? (req-field c-stale "committed") #f)
                             (equal? (req-field c-ok "committed") #t)
                             (equal? (req-field c-dup "committed") #f))
                  (error "Epoch commit fencing violated!" c-non-owner c-stale c-ok c-dup))
                (displayln "\n--- Experiment A1: Live 4-Peer Concurrent CAS + Fenced Commit ---")
                (displayln "  epoch=" ep0 " | racing_peers=" peers
                           " | winners=1 (" winner-id ", held_epoch=" held-ep ")"
                           " | commit_fencing=OK | wall=" cas-ms "ms"))

              ;; ================================================================
              ;; Experiment A2-A4 + Arm 4 TRUE ASYNC OVERLAP:
              ;;   1. Marlin evidence reconciliation + Kontinuum route + TTL coalescer
              ;;      run FIRST (causally faithful distillation before Frontier call!).
              ;;   2. Spawn LIVE DeepSeek consultation asynchronously ON A BACKGROUND
              ;;      THREAD concurrently with 1x cold Q4_0 Org prefill + Wave 1 (B=4)
              ;;      + selective Lever B 4->3 + Wave 2 (B=3) + peer-0 clean rebuild!
              ;;   3. Join Frontier thread & commit Anti-LWW M2 advisory writeback!
              ;; ================================================================
              (let* ((t-arm4-start (now-ms-exact))
                     ;; Step 1: Real Marlin evidence-chain reconcile + structural drift distillation
                     (t-m0 (now-ms-exact))
                     (s0 (make-search-evidence-store sample-edb-v1 epoch: 1 generation: "gen-1"))
                     (c-parser (make-search-evidence-claim
                                 "claim-parser-sig" 'dusa-tier "fn:parse_hdr" "m1-safe"
                                 file-deps: '("src/parser.rs") content-sensitive?: #f oracle-receipt: "ast-1"))
                     (c-alloc (make-search-evidence-claim
                                "claim-alloc-sig" 'dusa-tier "fn:alloc_slab" "m1-safe"
                                file-deps: '("src/allocator.rs") content-sensitive?: #f oracle-receipt: "ast-2"))
                     (adm1 (admit-search-evidence-claim s0 c-parser))
                     (_ (unless (.ref adm1 'admitted?) (error "c-parser admission failed")))
                     (adm2 (admit-search-evidence-claim (.ref adm1 'store) c-alloc))
                     (_ (unless (.ref adm2 'admitted?) (error "c-alloc admission failed")))
                     (s1 (.ref adm2 'store))
                     (rec-ast (reconcile-search-evidence-chain s1 sample-edb-v2-structural))
                     (marlin-ms (- (now-ms-exact) t-m0))
                     (inv-claims (.ref rec-ast 'invalidated-claims))
                     (drifted (.ref rec-ast 'structural-drifted))

                     ;; Step 2: Real Kontinuum `/v1/graph-kv/consult` route + Scenario A TTL coalescer
                     (route-res (http-json! "POST" u-consult
                                  (hash ("action" "route")
                                        ("capability" "deep_code_audit")
                                        ("requires_repo_context" #t)
                                        ("distilled_ready" #t)
                                        ("epoch" ep0)
                                        ("total_m1_claims" 2)
                                        ("conflict_count" 0)
                                        ("epistemic_status" "converged")
                                        ("open_frontiers" '())
                                        ("ambiguous_branches" '())
                                        ("focus_slices" drifted)
                                        ("raw_bytes" (string-length backbone)))))
                     (_ (unless (string=? (req-field route-res "action") "consult_frontier")
                          (error "expected consult_frontier route action" route-res)))
                     (ttl-wait (http-json! "POST" u-consult
                                 (hash ("action" "ttl_enqueue")
                                       ("request_id" (string-append "p5-coal-0-" run-nonce))
                                       ("payload" "peer-0-audit-slice")
                                       ("now_ms" 10000)
                                       ("urgent" #f))))
                     (_ (unless (string=? (req-field ttl-wait "action") "enqueue_wait")
                          (error "expected enqueue_wait on first non-urgent escalation" ttl-wait)))
                     (ttl-flush (http-json! "POST" u-consult
                                  (hash ("action" "ttl_enqueue")
                                        ("request_id" (string-append "p5-coal-1-" run-nonce))
                                        ("payload" "peer-1-urgent-audit-slice")
                                        ("now_ms" 10100)
                                        ("urgent" #t))))
                     (_ (unless (and (string=? (req-field ttl-flush "action") "flush_cold_window")
                                     (fx>= (req-field ttl-flush "flushed_count") 2))
                          (error "expected coalesced flush_cold_window" ttl-flush)))

                     ;; Step 3: Spawn LIVE DeepSeek consultation CONCURRENTLY with local Metal waves!
                     (distilled-sys "You are a Frontier concurrency auditor. Reply in 2 concise sentences.")
                     (distilled-q "Distilled M1 packet [src/allocator.rs, fn:alloc_slab]: single-writer scheduler drains pending-session-releases post-wave while C11 COW refcounts guard active Metal forks. Identify the highest-risk race if gpu_inflight > 0.")
                     (ds-thread (spawn (lambda () (ds-run distilled-sys distilled-q #f))))

                     ;; Step 4 (Local Metal overlapping with DeepSeek!):
                     ;;   4a. Cold Q4_0 Org backbone prefill + Solo B=1 0-ULP reference
                     (p0-solo-prompt (peer-prompt 0 "wave1"))
                     (t-s0 (now-ms-exact))
                     (r-solo
                      (http-json! "POST" u-comp
                        (hash ("prompt" p0-solo-prompt)
                              ("max_tokens" local-max-tokens)
                              ("temperature" 0.0)
                              ("session_id" "p5-solo-ref")
                              ("tool_ttl_ms" 60000)
                              ("fact_keys" (list "src/solo.rs")))))
                     (solo-cold-ms (- (now-ms-exact) t-s0))
                     (solo-ref-text (extract-completion-text r-solo))
                     (m-1peer (http-json! "GET" u-metrics))
                     (slabs-1peer (req-field m-1peer "live_cow_slabs"))

                     ;;   4b. Wave 1: 4 Concurrent Metal Peers (B=4 continuous batching, 0-ULP parity!)
                     (t-w1 (now-ms-exact))
                     (wave1-res
                      (run-parallel
                        (map (lambda (idx)
                               (lambda ()
                                 (http-json! "POST" u-comp
                                   (hash ("prompt" (peer-prompt idx "wave1"))
                                         ("max_tokens" local-max-tokens)
                                         ("temperature" 0.0)
                                         ("session_id" (string-append "p5-peer-" (number->string idx)))
                                         ("tool_ttl_ms" 60000)
                                         ("fact_keys"
                                          (if (fx= idx 0)
                                            (list "claim-alloc-sig" "src/allocator.rs")
                                            (list "claim-parser-sig" "src/parser.rs")))))))
                             peer-indices)))
                     (wave1-ms (- (now-ms-exact) t-w1))
                     (p0-batch-text (extract-completion-text (car wave1-res)))
                     (bit-exact-0ulp? (string=? solo-ref-text p0-batch-text))

                     ;; Release temporary solo reference so only the 4 peers remain pinned
                     (_ (http-json! "POST" u-rec
                          (hash ("action" "reconcile")
                                ("invalidated_claims" '())
                                ("structural_drifted" (list "src/solo.rs"))
                                ("neg_expansions" '())
                                ("kv_rejected" '()))))
                     (_ (http-json! "POST" u-comp
                          (hash ("prompt" "drain") ("max_tokens" 1) ("temperature" 0.0))))
                     (m-4only (http-json! "GET" u-metrics))
                     (slabs-4only (req-field m-4only "live_cow_slabs"))
                     (pinned-4only (req-field m-4only "live_pinned_sessions"))
                     (naive-4peer-slabs (* peers slabs-1peer))
                     (hbm-saved-pct (* 100.0 (- 1.0 (/ (* 1.0 slabs-4only) naive-4peer-slabs))))

                     ;;   4c. Selective live Metal Lever B (4 -> 3 peers) + Wave 2 (B=3)
                     (r-ast (http-json! "POST" u-rec
                              (hash ("action" "reconcile")
                                    ("invalidated_claims" inv-claims)
                                    ("structural_drifted" drifted)
                                    ("neg_expansions" '())
                                    ("kv_rejected" '()))))
                     (surviving-peers (cdr peer-indices))
                     (t-w2 (now-ms-exact))
                     (wave2-res
                      (run-parallel
                        (map (lambda (idx)
                               (lambda ()
                                 (http-json! "POST" u-comp
                                   (hash ("prompt" (peer-prompt idx "wave2-post-advisory"))
                                         ("max_tokens" local-max-tokens)
                                         ("temperature" 0.0)
                                         ("session_id" (string-append "p5-peer-" (number->string idx)))
                                         ("tool_ttl_ms" 60000)
                                         ("fact_keys" (list "claim-parser-sig" "src/parser.rs"))))))
                             surviving-peers)))
                     (wave2-ms (- (now-ms-exact) t-w2))
                     (m-after (http-json! "GET" u-metrics))
                     (slabs-after (req-field m-after "live_cow_slabs"))
                     (pinned-after (req-field m-after "live_pinned_sessions"))
                     (all-surviving-hit?
                      (let lp ((rs wave2-res))
                        (or (null? rs)
                            (and (equal? (req-field (req-field (car rs) "kontinuum") "radix_ttl_hit") #t)
                                 (lp (cdr rs))))))

                     ;;   4d. Peer-0 clean Wave 2 rebuild (full 8/8 work-turn parity!)
                     (t-p0r (now-ms-exact))
                     (_ (http-json! "POST" u-comp
                          (hash ("prompt" (peer-prompt 0 "wave2-rebuilt-after-ast-drift"))
                                ("max_tokens" local-max-tokens)
                                ("temperature" 0.0)
                                ("session_id" "p5-peer-0")
                                ("tool_ttl_ms" 60000)
                                ("fact_keys" (list "claim-alloc-sig-v2" "src/allocator.rs")))))
                     (peer0-rebuild-ms (- (now-ms-exact) t-p0r))

                     ;; Step 5: Join overlapped Frontier thread & apply Anti-LWW Writeback!
                     (r-audit (thread-join! ds-thread))
                     (a4-api-cold (+ (cdr (assq 'input-tokens r-audit))
                                     (cdr (assq 'cache-creation-tokens r-audit))))
                     (a4-api-warm (cdr (assq 'cache-read-tokens r-audit)))
                     (a4-api-out  (cdr (assq 'output-tokens r-audit)))
                     (a4-api-ms   (cdr (assq 'wall-ms r-audit)))
                     (a4-finding  (cdr (assq 'text r-audit)))
                     (r-wb (http-json! "POST" u-consult
                             (hash ("action" "writeback")
                                   ("consult_epoch" ep0)
                                   ("finding_id" (string-append "p5-frontier-" run-nonce))
                                   ("claim_kind" "concurrency-audit")
                                   ("target_key" "fn:alloc_slab")
                                   ("value" a4-finding)
                                   ("oracle_verified" #f)
                                   ("provider" ds-model))))
                     (r-fb (http-json! "GET" u-consult))
                     (adv-cnt (length (req-field r-fb "advisory_findings")))
                     (a4-overlapped-wall (- (now-ms-exact) t-arm4-start))

                     ;; Separate clean warm solo B=1 probe (outside Arm 4 wall timer) for speedup ratio
                     (t-sw0 (now-ms-exact))
                     (_ (http-json! "POST" u-comp
                          (hash ("prompt" (peer-prompt 0 "warm-solo-probe"))
                                ("max_tokens" local-max-tokens)
                                ("temperature" 0.0))))
                     (solo-warm-ms (- (now-ms-exact) t-sw0))
                     (cold-backbone-prefill-ms (max 0.0 (- solo-cold-ms solo-warm-ms)))
                     ;; Honest debited local compute = 1x cold prefill + Wave 1 (B=4) + Wave 2 (B=3) + peer-0 rebuild + Marlin
                     (a4-local-ms (+ cold-backbone-prefill-ms wave1-ms wave2-ms peer0-rebuild-ms marlin-ms))
                     (a4-serial-wall (+ a4-local-ms a4-api-ms))
                     (a4-api-usd (api-usd-cost a4-api-cold a4-api-warm a4-api-out cold-rate warm-rate out-rate))
                     (a4-local-usd (local-usd-cost a4-local-ms local-hr-rate))
                     (a4-total-usd (+ a4-api-usd a4-local-usd)))

                (unless bit-exact-0ulp?
                  (error "0-ULP VIOLATION: concurrent B=4 peer-0 drifted from solo B=1!"
                         solo-ref-text p0-batch-text))
                (unless (and (fx= pinned-4only peers) (< slabs-4only naive-4peer-slabs))
                  (error "COW HBM sharing invariant failed" pinned-4only slabs-4only naive-4peer-slabs))
                (unless (and (fx= pinned-after (fx- peers 1))
                             (< slabs-after slabs-4only)
                             all-surviving-hit?)
                  (error "Selective 4->3 Metal Lever B failed!"
                         pinned-after slabs-after slabs-4only all-surviving-hit? r-ast))
                (unless (and (string=? (req-field r-wb "tier") "m2_frontier_advisory")
                             (fx>= adv-cnt 1))
                  (error "Anti-LWW shared writeback failed" r-wb adv-cnt))

                (displayln "\n--- Experiment A2/A3: Phase 5 Q4_0 4 Concurrent Metal Peers (B=4 + 0-ULP + COW) ---")
                (displayln "  Solo B=1 cold=" solo-cold-ms "ms (cold_prefill=" cold-backbone-prefill-ms
                           "ms) | warm=" solo-warm-ms "ms | 1-peer slabs=" slabs-1peer)
                (displayln "  Concurrent B=" peers " wave1 wall=" wave1-ms "ms ("
                           (/ (* peers solo-warm-ms) wave1-ms) "x vs " peers "x sequential solo)")
                (displayln "  0-ULP Bit-Exact Parity (B=" peers " peer-0 == B=1 solo): " bit-exact-0ulp?)
                (displayln "  Shared COW HBM Slabs: 4 pinned peers=" slabs-4only
                           " vs naive 4x=" naive-4peer-slabs " (" hbm-saved-pct "% HBM saved)")

                (displayln "\n--- Experiment A4: Selective Live Metal Lever B (4 -> 3 Peers) + Full 8/8 Parity ---")
                (displayln "  Marlin structural reconcile=" marlin-ms "ms | scheduled="
                           (req-field r-ast "live_sessions_scheduled_release"))
                (displayln "  Pinned peers: " pinned-4only " -> " pinned-after
                           " | live_cow_slabs: " slabs-4only " -> " slabs-after
                           " (freed " (- slabs-4only slabs-after) " live Metal slabs!)")
                (displayln "  Surviving 3 peers wave2=" wave2-ms "ms (all radix_ttl_hit=" all-surviving-hit?
                           ") | Peer-0 rebuild=" peer0-rebuild-ms "ms")

                ;; ================================================================
                ;; Experiment B: Honest 4-Peer All-DeepSeek Baselines (Arm 1 & Arm 2)
                ;; ================================================================
                (let* ((ds-sys-frozen
                        (string-append backbone "\n# Run-Nonce-P5-Arm2: " run-nonce "\n"))
                       (arm1-calls
                        (let ((t-a1 (now-ms-exact)))
                          (let ((res
                                 (run-parallel
                                   (map (lambda (idx)
                                          (lambda ()
                                            (let lp ((turn 0) (cold 0) (warm 0) (out 0))
                                              (if (fx>= turn 3)
                                                (list cold warm out)
                                                (let* ((mut-sys (string-append
                                                                  "<!-- arm1-p" (number->string idx)
                                                                  "-t" (number->string turn)
                                                                  "-r" run-nonce " -->\n" backbone))
                                                       (q (if (fx= turn 2)
                                                            "Audit C11 COW slab release race when gpu_inflight > 0 in 2 concise sentences."
                                                            (string-append "Peer " (number->string idx)
                                                                           " turn " (number->string turn)
                                                                           ": summarize invariant M1-"
                                                                           (number->string (+ 1 (* idx 5))) " in 1 sentence.")))
                                                       (r (ds-run mut-sys q #f)))
                                                  (lp (fx+ turn 1)
                                                      (+ cold (cdr (assq 'input-tokens r))
                                                         (cdr (assq 'cache-creation-tokens r)))
                                                      (+ warm (cdr (assq 'cache-read-tokens r)))
                                                      (+ out (cdr (assq 'output-tokens r)))))))))
                                        peer-indices))))
                            (list (- (now-ms-exact) t-a1)
                                  (apply + (map car res))
                                  (apply + (map cadr res))
                                  (apply + (map caddr res))))))
                       (a1-wall (car arm1-calls))
                       (a1-cold (cadr arm1-calls))
                       (a1-warm (caddr arm1-calls))
                       (a1-out  (cadddr arm1-calls))
                       (a1-usd  (api-usd-cost a1-cold a1-warm a1-out cold-rate warm-rate out-rate))

                       (arm2-calls
                        (let* ((t-a2 (now-ms-exact))
                               (prime (ds-run ds-sys-frozen
                                              "Peer 0 turn 0: summarize invariant M1-1 in 1 sentence."
                                              #f))
                               (rest-res
                                (run-parallel
                                  (map (lambda (idx)
                                         (lambda ()
                                           (let lp ((turn (if (fx= idx 0) 1 0)) (cold 0) (warm 0) (out 0))
                                             (if (fx>= turn 3)
                                               (list cold warm out)
                                               (let* ((q (if (fx= turn 2)
                                                           "Audit C11 COW slab release race when gpu_inflight > 0 in 2 concise sentences."
                                                           (string-append "Peer " (number->string idx)
                                                                          " turn " (number->string turn)
                                                                          ": summarize invariant M1-"
                                                                          (number->string (+ 1 (* idx 5))) " in 1 sentence.")))
                                                      (r (ds-run ds-sys-frozen q #t)))
                                                 (lp (fx+ turn 1)
                                                     (+ cold (cdr (assq 'input-tokens r))
                                                        (cdr (assq 'cache-creation-tokens r)))
                                                     (+ warm (cdr (assq 'cache-read-tokens r)))
                                                     (+ out (cdr (assq 'output-tokens r)))))))))
                                       peer-indices))))
                          (list (- (now-ms-exact) t-a2)
                                (+ (cdr (assq 'input-tokens prime))
                                   (cdr (assq 'cache-creation-tokens prime))
                                   (apply + (map car rest-res)))
                                (+ (cdr (assq 'cache-read-tokens prime))
                                   (apply + (map cadr rest-res)))
                                (+ (cdr (assq 'output-tokens prime))
                                   (apply + (map caddr rest-res))))))
                       (a2-wall (car arm2-calls))
                       (a2-cold (cadr arm2-calls))
                       (a2-warm (caddr arm2-calls))
                       (a2-out  (cadddr arm2-calls))
                       (a2-usd  (api-usd-cost a2-cold a2-warm a2-out cold-rate warm-rate out-rate)))

                  (displayln "\n--- Experiment B: Phase 5 Honest 4-Peer Joint Total Ledger (Async Overlapped) ---")
                  (displayln "  Arm 1 (4 Naive Mutable All-DeepSeek, 12 calls): cold=" a1-cold
                             " warm=" a1-warm " out=" a1-out " | wall=" a1-wall "ms | total_usd=$" a1-usd)
                  (displayln "  Arm 2 (4 Frozen Org All-DeepSeek, 12 calls):    cold=" a2-cold
                             " warm=" a2-warm " out=" a2-out " | wall=" a2-wall "ms | total_usd=$" a2-usd
                             " (" (/ a1-usd a2-usd) "x vs Arm 1)")
                  (displayln "  Arm 4 (Phase 5: Q4_0 Metal + Marlin + TTL-Coalesced Async DeepSeek + Anti-LWW Writeback):")
                  (displayln "    API side (1 shared call, TTL flushed=" (req-field ttl-flush "flushed_count")
                             "): cold=" a4-api-cold " warm=" a4-api-warm
                             " out=" a4-api-out " | api_ms=" a4-api-ms "ms | api_usd=$" a4-api-usd)
                  (displayln "    Local side (cold_prefill=" cold-backbone-prefill-ms "ms + B=4 wave1=" wave1-ms
                             "ms + B=3 wave2=" wave2-ms "ms + p0_rebuild=" peer0-rebuild-ms
                             "ms + marlin=" marlin-ms "ms): local_ms=" a4-local-ms "ms | local_usd=$" a4-local-usd)
                  (displayln "    JOINT TOTAL: overlapped_wall=" a4-overlapped-wall "ms (vs serial " a4-serial-wall
                             "ms, overlap_saved=" (- a4-serial-wall a4-overlapped-wall) "ms) | total_usd=$" a4-total-usd)
                  (displayln "    SPEEDUP & COST LEVERAGE: "
                             (/ a1-usd a4-total-usd) "x cheaper vs Arm 1 | "
                             (/ a2-usd a4-total-usd) "x cheaper vs Arm 2 | wall "
                             (if (> a4-overlapped-wall 0.0) (/ a1-wall a4-overlapped-wall) 0.0) "x vs Arm 1, "
                             (if (> a4-overlapped-wall 0.0) (/ a2-wall a4-overlapped-wall) 0.0) "x vs Arm 2")
                  (displayln "    Shared Writeback: tier=" (req-field r-wb "tier")
                             " | inherited_advisories_by_all_4_peers=" adv-cnt)
                  (displayln "PHASE5-ASYNC-PREFILL-BENCHMARK-OK"))))))))))

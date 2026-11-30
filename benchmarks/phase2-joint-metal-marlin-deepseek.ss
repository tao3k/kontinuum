#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Phase 2 Live Joint Hardware Benchmark:
;;;   Real True-SMP Metal `kontinuum-serve` (Qwen2.5 Q4_0)
;;;   + Real Marlin `reconcile-search-evidence-chain`
;;;   + Real Upstream DeepSeek API (`https://api.deepseek.com/anthropic`)
;;;
;;; Built strictly on official Gerbil v0.19 `:std/net/http/client`, `:std/encoding/json`,
;;; and `:std/net/address` (zero `curl`, zero `/tmp/` payload files, fail-closed assertions).
;;;
;;; Exercises two live hardware experiments in one reproducible run:
;;;   1. Experiment A (Live Metal Lever B):
;;;      - Pins two real Metal KV sessions (`sess-parser`, `sess-alloc`) sharing a
;;;        frozen Org backbone via `/v1/completions` (`session_id`, `tool_ttl_ms`, `fact_keys`).
;;;      - Verifies comment-only drift via real Marlin dual-digest leaves 100% of Metal KV intact.
;;;      - Verifies structural AST edit in `src/allocator.rs` triggers real Marlin invalidation
;;;        -> `/v1/graph-kv/reconcile` -> single-writer scheduler Lever B release -> physical
;;;        drop in `/metrics` `live_cow_slabs` and `live_pinned_sessions`, while surviving
;;;        peer `sess-parser` retains `radix_ttl_hit = true` on Metal!
;;;   2. Experiment B (Honest End-to-End Joint Ledger: Wall-ms + Total USD):
;;;      - Debits BOTH real local Metal inference ms/USD + real Marlin reconciliation ms
;;;        AND real upstream DeepSeek API tokens/ms/USD on the exact same 6-turn audit task.
;;;
;;; CLI options (all explicit, zero hidden magic constants):
;;;   --live-deepseek                 Call real DeepSeek API (requires ANTHROPIC_API_KEY)
;;;   --kontinuum-bin PATH            Path to true-SMP kontinuum-serve binary
;;;   --model-dir PATH                Local HuggingFace Qwen2.5 model directory
;;;   --deepseek-model NAME           Upstream model (default: env DEEPSEEK_MODEL or deepseek-flash)
;;;   --local-max-tokens N            Max output tokens per local Metal turn (default: 48)
;;;   --deepseek-max-tokens N         Max output tokens per DeepSeek turn (default: 256)
;;;   --sections N                    Shared Org backbone sections (default: 36)
;;;   --cold-usd-per-mtok FLOAT       Upstream cold input $/1M tokens (default: 0.28)
;;;   --warm-usd-per-mtok FLOAT       Upstream cache-read $/1M tokens (default: 0.028)
;;;   --out-usd-per-mtok FLOAT        Upstream output $/1M tokens (default: 0.42)
;;;   --local-usd-per-gpu-hr FLOAT    Local Apple Silicon hardware amortization $/hr (default: 0.50)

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
            (thread-sleep! 0.1)
            (lp (fx+ i 1))))))))

(def (with-live-kontinuum-serve bin-path model-dir thunk)
  (let* ((port (allocate-ephemeral-port))
         (base (string-append "http://127.0.0.1:" (number->string port)))
         (env (list
                (string-append "KONTINUUM_PORT=" (number->string port))
                (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                "KONTINUUM_QUANT=q4"
                "KONTINUUM_BACKEND=metal"
                "KONTINUUM_ARENA_BLOCKS=1024"
                "KONTINUUM_MAX_SEQ_LEN=4096"
                "KONTINUUM_CROSS_TENANT_DEDUP=1"
                "KONTINUUM_RESULT_CACHE_TTL_MS=0"
                (string-append "PATH=" (or (getenv "PATH" #f) "/usr/bin:/bin"))
                (string-append "HOME=" (or (getenv "HOME" #f) "/tmp"))))
         (proc (open-process
                 (list path: bin-path
                       arguments: '("-:p4,max-heap=2G")
                       environment: env
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (dynamic-wind
      (lambda () (void))
      (lambda ()
        (let ((health (wait-for-server-ready! base)))
          (thunk base health)))
      (lambda ()
        (with-catch (lambda (_e) (void))
          (lambda ()
            (let ((pid (process-pid proc)))
              (when (fixnum? pid)
                (let ((k (open-process (list path: "/bin/kill"
                                             arguments: (list "-TERM" (number->string pid))))))
                  (process-status k))))
            (close-port proc)))))))

(def (build-shared-org-backbone (num-sections : :fixnum))
  (call-with-output-string ""
    (lambda (p)
      (display "* Shared Project Org-mode Context (L0/L1 Frozen Backbone)\n" p)
      (display "#+PROPERTY: CONTEXT_POLICY peer-to-peer-shared-epoch\n" p)
      (let lp ((i 1))
        (when (<= i num-sections)
          (display "** Module " p) (display i p) (display " :compiler:runtime:\n" p)
          (display "   - M1 verified signature: fn_step_" p) (display i p)
          (display "(arena: &mut KontArena, slab: SlabId, fence: GpuTicket) -> Result<ReclaimReceipt>\n" p)
          (display "   - Custody invariant: proactive reclaim requires invalidated && !logical_live && gpu_inflight == 0 && shared_refs == 0.\n" p)
          (lp (+ i 1)))))))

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
      (text . "dry-run-audit-finding"))))

(def (api-usd-cost cold-tok warm-tok out-tok cold-rate warm-rate out-rate)
  (+ (* (/ cold-tok 1000000.0) cold-rate)
     (* (/ warm-tok 1000000.0) warm-rate)
     (* (/ out-tok 1000000.0) out-rate)))

(def (local-usd-cost wall-ms usd-per-hr)
  (* (/ wall-ms 3600000.0) usd-per-hr))

(def (main . args)
  (let* ((live-ds? (and (member "--live-deepseek" args) #t))
         (bin-path (cli-opt-str args "--kontinuum-bin" ".gerbil/service/kontinuum-serve"))
         (model-dir (cli-opt-str args "--model-dir" ".cache/models/Qwen2.5-0.5B-Instruct"))
         (base-url (or (getenv "ANTHROPIC_BASE_URL" #f) "https://api.deepseek.com/anthropic"))
         (api-key (getenv "ANTHROPIC_API_KEY" #f))
         (ds-model (cli-opt-str args "--deepseek-model"
                                (or (getenv "DEEPSEEK_MODEL" #f)
                                    "deepseek-flash")))
         (local-max-tokens (cli-opt-int args "--local-max-tokens" 48))
         (ds-max-tokens (cli-opt-int args "--deepseek-max-tokens" 256))
         (sections (cli-opt-int args "--sections" 36))
         (cold-rate (cli-opt-real args "--cold-usd-per-mtok" 0.28))
         (warm-rate (cli-opt-real args "--warm-usd-per-mtok" 0.028))
         (out-rate (cli-opt-real args "--out-usd-per-mtok" 0.42))
         (local-hr-rate (cli-opt-real args "--local-usd-per-gpu-hr" 0.50))
         (run-nonce (number->string (inexact->exact (floor (now-ms-exact))))))
    (when (and live-ds? (or (not api-key) (string=? api-key "")))
      (error "--live-deepseek requires ANTHROPIC_API_KEY in environment"))
    (unless (file-exists? bin-path)
      (error "kontinuum-serve binary not found; run `just build-server` first" bin-path))

    (displayln "=== Phase 2 Live Joint Hardware Benchmark: Metal kontinuum-serve + Marlin + DeepSeek ===")
    (displayln "Manifest: bin=" bin-path " model_dir=" model-dir
               " deepseek=" (if live-ds? (string-append "LIVE(" ds-model ")") "DRY-RUN")
               " sections=" sections
               " local_max_tokens=" local-max-tokens " ds_max_tokens=" ds-max-tokens
               " api_rates_$/1M=" cold-rate "/" warm-rate "/" out-rate
               " local_metal_$/hr=" local-hr-rate
               " run=" run-nonce)

    (with-live-kontinuum-serve bin-path model-dir
      (lambda (kbase health)
        (let ((backend (req-field health "backend"))
              (device (req-field health "device")))
          (displayln "Kontinuum READY: " kbase " | backend=" backend " | device=" device
                     " | model=" (req-field health "model"))
          (unless (string=? backend "metal")
            (error "expected live Apple Silicon Metal backend" health))

          ;; ================================================================
          ;; Experiment A: Live Metal Lever B Single-Writer Zombie-KV Reclaim
          ;; ================================================================
          (let* ((u-comp (string-append kbase "/v1/completions"))
                 (u-metrics (string-append kbase "/metrics"))
                 (u-rec (string-append kbase "/v1/graph-kv/reconcile"))
                 (u-consult (string-append kbase "/v1/graph-kv/consult"))
                 (u-epoch (string-append kbase "/v1/graph-kv/epoch"))
                 (backbone (build-shared-org-backbone sections))
                 ;; Build REAL Marlin evidence store & admit 2 M1 claims
                 (t-m0 (now-ms-exact))
                 (s0 (make-search-evidence-store sample-edb-v1 epoch: 1 generation: "gen-1"))
                 (c-parser (make-search-evidence-claim
                             "claim-parser-sig" 'dusa-tier "fn:parse_hdr" "m1-safe"
                             file-deps: '("src/parser.rs") content-sensitive?: #f oracle-receipt: "ast-1"))
                 (c-alloc (make-search-evidence-claim
                            "claim-alloc-sig" 'dusa-tier "fn:alloc_slab" "m1-safe"
                            file-deps: '("src/allocator.rs") content-sensitive?: #f oracle-receipt: "ast-2"))
                 (s1 (.ref (admit-search-evidence-claim s0 c-parser edb: sample-edb-v1) 'store))
                 (s2 (.ref (admit-search-evidence-claim s1 c-alloc edb: sample-edb-v1) 'store))
                 (marlin-setup-ms (- (now-ms-exact) t-m0))
                 ;; Pin 2 live Metal KV sessions with distinct private tails (> 1 KV block each)
                 (parser-tail "\n*** Session Parser Focus\nfn parse_hdr(buf: &[u8]) -> Result<Hdr> validates fixed header checksums and alignment invariants across modules 1..18.\nQuestion: Is parse_hdr signature clean? Answer:")
                 (alloc-tail "\n*** Session Allocator Focus\nfn alloc_slab(cap: usize) -> SlabId manages atomic C11 slab allocation and refcount transitions across modules 19..36.\nQuestion: Is alloc_slab signature clean? Answer:")
                 (r-p1 (http-json! "POST" u-comp
                         (hash ("prompt" (string-append backbone parser-tail))
                               ("max_tokens" 12)
                               ("session_id" "sess-parser")
                               ("tool_ttl_ms" 120000)
                               ("fact_keys" (list "claim-parser-sig" "src/parser.rs")))))
                 (r-a1 (http-json! "POST" u-comp
                         (hash ("prompt" (string-append backbone alloc-tail))
                               ("max_tokens" 12)
                               ("session_id" "sess-alloc")
                               ("tool_ttl_ms" 120000)
                               ("fact_keys" (list "claim-alloc-sig" "src/allocator.rs")))))
                 (m-before (http-json! "GET" u-metrics))
                 (slabs-before (req-field m-before "live_cow_slabs"))
                 (pinned-before (req-field m-before "live_pinned_sessions"))
                 ;; Step A1: Comment-only edit on src/allocator.rs -> Marlin proves 0 structural drift!
                 (t-mc0 (now-ms-exact))
                 (rec-comment (reconcile-search-evidence-chain
                                s2 sample-edb-v1
                                content-overrides: '(("src/allocator.rs" . "sha256:comment-edit"))))
                 (marlin-comment-ms (- (now-ms-exact) t-mc0))
                 (krec-comment (http-json! "POST" u-rec
                                 (hash ("action" "reconcile")
                                       ("invalidated_claims" (map car (.ref rec-comment 'invalidated-claims)))
                                       ("structural_drifted" (.ref rec-comment 'structural-drifted)))))
                 (m-after-comment (http-json! "GET" u-metrics))
                 ;; Step A2: Structural AST edit on src/allocator.rs -> Marlin invalidates ONLY claim-alloc-sig!
                 (t-ms0 (now-ms-exact))
                 (rec-struct (reconcile-search-evidence-chain s2 sample-edb-v2-structural))
                 (marlin-struct-ms (- (now-ms-exact) t-ms0))
                 (krec-struct (http-json! "POST" u-rec
                                (hash ("action" "reconcile")
                                      ("invalidated_claims" (map car (.ref rec-struct 'invalidated-claims)))
                                      ("structural_drifted" (.ref rec-struct 'structural-drifted)))))
                 ;; Wait briefly for single-writer scheduler loop to finish sweep tick
                 (_ (let lp ((i 0))
                      (let ((m (http-json! "GET" u-metrics)))
                        (unless (or (fx>= (req-field m "proactive_zombie_releases") 1) (fx>= i 50))
                          (thread-sleep! 0.01)
                          (lp (fx+ i 1))))))
                 (m-after-struct (http-json! "GET" u-metrics))
                 (slabs-after (req-field m-after-struct "live_cow_slabs"))
                 (pinned-after (req-field m-after-struct "live_pinned_sessions"))
                 (z-rel-after (req-field m-after-struct "proactive_zombie_releases"))
                 ;; Step A3: Surviving peer sess-parser STILL gets radix_ttl_hit on Metal!
                 (r-p2 (http-json! "POST" u-comp
                         (hash ("prompt" (string-append backbone parser-tail "\nFollow-up check:"))
                               ("max_tokens" 8)
                               ("session_id" "sess-parser")
                               ("tool_ttl_ms" 120000))))
                 (p2-meta (req-field r-p2 "kontinuum")))
            (unless (and (fx= pinned-before 2)
                         (fx= (req-field m-after-comment "live_pinned_sessions") 2)
                         (fx= (req-field m-after-comment "proactive_zombie_releases") 0)
                         (equal? (req-field krec-struct "live_sessions_scheduled_release") '("sess-alloc"))
                         (fx= z-rel-after 1)
                         (fx= pinned-after 1)
                         (fx< slabs-after slabs-before)
                         (eq? (req-field p2-meta "radix_ttl_hit") #t)
                         (fx> (req-field p2-meta "radix_ttl_cached_tokens") 0))
              (error "Experiment A Live Metal Lever B invariant violated!"
                     `((slabs-before . ,slabs-before) (slabs-after . ,slabs-after)
                       (pinned-before . ,pinned-before) (pinned-after . ,pinned-after)
                       (z-rel . ,z-rel-after) (p2-meta . ,p2-meta))))
            (displayln "\n--- Experiment A: LIVE Apple Silicon Metal Lever B (Real Marlin -> Single-Writer Scheduler) ---")
            (displayln "  Marlin setup=" marlin-setup-ms "ms | comment-drift=" marlin-comment-ms "ms | structural-drift=" marlin-struct-ms "ms")
            (displayln "  Before reconcile:   live_cow_slabs=" slabs-before " live_pinned_sessions=" pinned-before)
            (displayln "  After comment edit: live_cow_slabs=" (req-field m-after-comment "live_cow_slabs")
                       " live_pinned_sessions=" (req-field m-after-comment "live_pinned_sessions")
                       " proactive_zombie_releases=" (req-field m-after-comment "proactive_zombie_releases") " (0 evicted!)")
            (displayln "  After AST edit:     live_cow_slabs=" slabs-after
                       " live_pinned_sessions=" pinned-after
                       " proactive_zombie_releases=" z-rel-after
                       " (freed " (- slabs-before slabs-after) " live Metal HBM slabs!)")
            (displayln "  Surviving peer sess-parser next Metal turn: radix_ttl_hit=" (req-field p2-meta "radix_ttl_hit")
                       " radix_ttl_cached_tokens=" (req-field p2-meta "radix_ttl_cached_tokens"))

            ;; ================================================================
            ;; Experiment B: Honest Joint Total-Ledger (Metal + Marlin + DeepSeek)
            ;; ================================================================
            (let* ((bb-arm2 (string-append "# run=" run-nonce " arm=2-frozen\n" backbone))
                   (peer-prompts
                    (list "Peer-1: Check Module 6 custody invariant. Reply in 1 short sentence."
                          "Peer-2: Check Module 12 custody invariant. Reply in 1 short sentence."
                          "Peer-3: Check Module 24 custody invariant. Reply in 1 short sentence."
                          "Peer-4: Check Module 36 custody invariant. Reply in 1 short sentence."
                          "Peer-5 (DEEP CODE AUDIT): Identify the single highest-risk race if gpu_inflight > 0 during proactive slab reclaim. Reply in 1 short sentence."
                          "Peer-6 (FOLLOW-UP): Confirm remediation rule inherited from Peer-5 audit. Reply in 1 short sentence."))
                   (run-ds-arm
                    (lambda (turns)
                      (let ((c-in 0) (c-cc 0) (c-cr 0) (c-out 0) (ms 0.0) (last-txt ""))
                        (for-each
                          (lambda (tr)
                            (let ((r (if live-ds?
                                       (call-deepseek! base-url api-key ds-model (car tr) (cadr tr) ds-max-tokens)
                                       (simulate-deepseek (car tr) (cadr tr) ds-max-tokens (caddr tr)))))
                              (set! c-in (+ c-in (cdr (assq 'input-tokens r))))
                              (set! c-cc (+ c-cc (cdr (assq 'cache-creation-tokens r))))
                              (set! c-cr (+ c-cr (cdr (assq 'cache-read-tokens r))))
                              (set! c-out (+ c-out (cdr (assq 'output-tokens r))))
                              (set! ms (+ ms (cdr (assq 'wall-ms r))))
                              (set! last-txt (cdr (assq 'text r)))))
                          turns)
                        (let ((usd (api-usd-cost (+ c-in c-cc) c-cr c-out cold-rate warm-rate out-rate)))
                          `((cold-tok . ,(+ c-in c-cc)) (warm-tok . ,c-cr) (out-tok . ,c-out)
                            (api-ms . ,ms) (api-usd . ,usd) (last-text . ,last-txt))))))
                   ;; Arm 1: Naive Mutable Prefix All-DeepSeek
                   (arm1 (run-ds-arm
                           (let lp ((ps peer-prompts) (i 1) (acc '()))
                             (if (null? ps) (reverse acc)
                               (lp (cdr ps) (+ i 1)
                                   (cons (list (string-append "# run=" run-nonce " arm=1 rev=" (number->string i) "\n" backbone)
                                               (car ps) #f)
                                         acc))))))
                   ;; Arm 2: Tier 0 Frozen L0/L1 Org Epoch All-DeepSeek
                   (arm2 (run-ds-arm
                           (let lp ((ps peer-prompts) (i 1) (acc '()))
                             (if (null? ps) (reverse acc)
                               (lp (cdr ps) (+ i 1)
                                   (cons (list bb-arm2
                                               (string-append "[Epoch 1 Delta " (number->string i) "]\n" (car ps))
                                               (> i 1))
                                         acc))))))
                   ;; Arm 4: REAL Hybrid (Local Metal kontinuum-serve for 4 explore + 1 follow-up turns
                   ;;        + Real Kontinuum /v1/graph-kv/{epoch,consult} distillation & Anti-LWW writeback
                   ;;        + 1 Compact Distilled DeepSeek Audit Call!)
                   (_ (http-json! "POST" u-epoch
                        (hash ("action" "ingest")
                              ("progressive_org" bb-arm2)
                              ("ready_tasks" (list "audit-gpu-fence"))
                              ("replace_backbone" #t))))
                   (t-h0 (now-ms-exact))
                   ;; 4 local Metal peer exploration turns reusing frozen Metal session `hybrid-peer`
                   (metal-explore-ms
                    (let lp ((ps (list (list-ref peer-prompts 0) (list-ref peer-prompts 1)
                                       (list-ref peer-prompts 2) (list-ref peer-prompts 3)))
                             (i 1)
                             (acc-ms 0.0))
                      (if (null? ps)
                        acc-ms
                        (let ((t0 (now-ms-exact)))
                          (http-json! "POST" u-comp
                            (hash ("prompt" (string-append backbone "\n[Local Turn " (number->string i) "] " (car ps) "\nAnswer:"))
                                  ("max_tokens" local-max-tokens)
                                  ("session_id" "hybrid-peer")
                                  ("tool_ttl_ms" 120000)))
                          (lp (cdr ps) (+ i 1) (+ acc-ms (- (now-ms-exact) t0)))))))
                   ;; Ask Kontinuum /v1/graph-kv/consult to route & build distilled packet
                   (route-res (http-json! "POST" u-consult
                                (hash ("action" "route")
                                      ("capability" "deep_code_audit")
                                      ("total_m1_claims" 2)
                                      ("reusable_claims" (list "claim-parser-sig" "claim-alloc-sig"))
                                      ("conflict_count" 0)
                                      ("epistemic_status" "converged-evidence")
                                      ("distilled_ready" #t)
                                      ("focus_slices" (list "fn alloc_slab: proactive reclaim requires invalidated && !logical_live && gpu_inflight==0 && shared_refs==0"))
                                      ("raw_bytes" (string-length backbone)))))
                   (pkt (req-field route-res "distilled_packet"))
                   (distilled-sys
                    (string-append "Distilled M1 Audit Packet (epoch="
                                   (number->string (req-field pkt "consult_epoch"))
                                   ", hash=" (req-field pkt "backbone_hash")
                                   ", slice=" (car (req-field pkt "focus_slices")) ")"))
                   ;; 1 compact DeepSeek Frontier audit call
                   (arm4-ds (run-ds-arm (list (list distilled-sys (list-ref peer-prompts 4) #f))))
                   ;; Write Frontier finding back into Kontinuum shared Org context (Anti-LWW!)
                   (wb-res (http-json! "POST" u-consult
                             (hash ("action" "writeback")
                                   ("consult_epoch" (req-field pkt "consult_epoch"))
                                   ("finding_id" "deepseek-audit-1")
                                   ("claim_kind" "audit-finding")
                                   ("target_key" "fn:alloc_slab")
                                   ("value" (cdr (assq 'last-text arm4-ds)))
                                   ("oracle_verified" #f)
                                   ("provider" "deepseek"))))
                   ;; Peer-6 reads shared writeback and runs locally on Metal (0 extra DeepSeek calls!)
                   (fb-read (http-json! "GET" u-consult))
                   (t-f0 (now-ms-exact))
                   (_ (http-json! "POST" u-comp
                        (hash ("prompt" (string-append backbone
                                                       "\n[Inherited Frontier Advisory]: "
                                                       (cdr (assq 'last-text arm4-ds))
                                                       "\n" (list-ref peer-prompts 5) "\nAnswer:"))
                              ("max_tokens" local-max-tokens)
                              ("session_id" "hybrid-peer")
                              ("tool_ttl_ms" 120000))))
                   (metal-followup-ms (- (now-ms-exact) t-f0))
                   (hybrid-total-ms (- (now-ms-exact) t-h0))
                   (metal-total-ms (+ metal-explore-ms metal-followup-ms))
                   (local-usd (local-usd-cost (+ metal-total-ms marlin-setup-ms marlin-struct-ms) local-hr-rate))
                   (arm4-api-usd (cdr (assq 'api-usd arm4-ds)))
                   (arm4-total-usd (+ local-usd arm4-api-usd))
                   (arm1-usd (cdr (assq 'api-usd arm1)))
                   (arm2-usd (cdr (assq 'api-usd arm2))))
              (unless (and (string=? (req-field route-res "action") "consult_frontier")
                           (string=? (req-field wb-res "tier") "m2_frontier_advisory")
                           (>= (length (req-field fb-read "advisory_findings")) 1))
                (error "Experiment B hybrid consultation/writeback invariant violated!"
                       route-res wb-res fb-read))
              (displayln "\n--- Experiment B: Honest End-to-End Joint Ledger (Local Metal + Marlin + DeepSeek API) ---")
              (displayln "  Arm 1 (Naive Mutable All-DeepSeek):  api_cold=" (cdr (assq 'cold-tok arm1))
                         " api_warm=" (cdr (assq 'warm-tok arm1)) " out=" (cdr (assq 'out-tok arm1))
                         " | wall=" (cdr (assq 'api-ms arm1)) "ms | total_usd=$" arm1-usd)
              (displayln "  Arm 2 (Tier 0 Frozen All-DeepSeek):  api_cold=" (cdr (assq 'cold-tok arm2))
                         " api_warm=" (cdr (assq 'warm-tok arm2)) " out=" (cdr (assq 'out-tok arm2))
                         " | wall=" (cdr (assq 'api-ms arm2)) "ms | total_usd=$" arm2-usd
                         " (" (/ arm1-usd (max 1e-12 arm2-usd)) "x cheaper vs Arm 1)")
              (displayln "  Arm 4 (Tier 1B Live Metal + Marlin + 1 Distilled DeepSeek + Writeback):")
              (displayln "    API side:   cold=" (cdr (assq 'cold-tok arm4-ds))
                         " warm=" (cdr (assq 'warm-tok arm4-ds)) " out=" (cdr (assq 'out-tok arm4-ds))
                         " | api_ms=" (cdr (assq 'api-ms arm4-ds)) "ms | api_usd=$" arm4-api-usd)
              (displayln "    Local side: metal_5turns=" metal-total-ms "ms (explore=" metal-explore-ms
                         "ms, followup=" metal-followup-ms "ms) + marlin=" (+ marlin-setup-ms marlin-struct-ms)
                         "ms | local_usd=$" local-usd)
              (displayln "    JOINT TOTAL: wall=" hybrid-total-ms "ms | total_usd=$" arm4-total-usd
                         " (" (/ arm1-usd (max 1e-12 arm4-total-usd)) "x cheaper vs Arm 1, "
                         (/ arm2-usd (max 1e-12 arm4-total-usd)) "x cheaper vs Arm 2)")
              (displayln "    Writeback: tier=" (req-field wb-res "tier")
                         " | peer_inherited_advisories=" (length (req-field fb-read "advisory_findings")))
              (displayln "    Frontier Audit Finding: " (cdr (assq 'last-text arm4-ds)))
              (displayln "PHASE2-JOINT-BENCHMARK-OK"))))))))

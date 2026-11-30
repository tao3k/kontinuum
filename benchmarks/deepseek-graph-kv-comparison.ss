#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Upstream DeepSeek API vs Kontinuum Graph-KV Bridge Comparison Harness.
;;;
;;; Built purely on official Gerbil v0.19 `:std/net/http/client` + `:std/encoding/json`
;;; (zero `curl` subprocesses, zero `/tmp/` body files; API key stays strictly in memory).
;;;
;;; Compares four concrete operating arms over the SAME shared Org-mode + ASP
;;; code-audit workload using Kontinuum's real `Compiler.graph-kv-bridge`
;;; (`epoch-core.ss`):
;;;   Arm 1 (Baseline): All-DeepSeek Naive Mutable Shared Prefix (mutating L0/L1
;;;                     each turn invalidates upstream prefix caching).
;;;   Arm 2 (Tier 0):   Frozen L0/L1 Shared Org Epoch + L2/L3 Delta Tail on
;;;                     DeepSeek API (0 local GPU needed; maximizes DeepSeek's
;;;                     native prompt cache hit rate).
;;;   Arm 3 (Tier 1A):  Structural Semantic Router + Closed-API TTL Window
;;;                     Coalescing (Marlin M1 bypasses clean structural turns;
;;;                     remaining escalations coalesce into 1 isolated warm TTL window).
;;;   Arm 4 (Tier 1B):  Decoupled Shared-Context Consultation + Anti-LWW Writeback
;;;                     (local peers accumulate & distill M1 evidence; ONLY 1
;;;                     compact distilled audit packet goes to DeepSeek; feedback
;;;                     writes back into shared Org context for all peers).
;;;
;;; CLI flags (all parameterized, zero hidden constants):
;;;   --dry-run (default)   Deterministic offline verification (zero API spend)
;;;   --live                Call real upstream DeepSeek API via ANTHROPIC_BASE_URL & ANTHROPIC_API_KEY
;;;   --model NAME          Override model (default: env DEEPSEEK_MODEL or deepseek-flash)
;;;   --sections N          Shared Org backbone sections (default: 48)
;;;   --max-tokens N        Max output tokens per API turn (default: 64)
;;;   --cold-weight W       Effective billing weight for cold input / cache_creation (default: 10)
;;;   --warm-weight W       Effective billing weight for cache_read input (default: 1)
;;;   --ttl-ms MS           Scenario A TTL window duration in ms (default: 300000)
;;;   --ttl-batch N         Scenario A TTL coalescer batch target (default: 3)

(import :std/encoding/json
        :std/net/http/client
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

(def (build-shared-org-backbone (num-sections : :fixnum))
  (call-with-output-string ""
    (lambda (p)
      (display "* Shared Project Org-mode Context (L0/L1 Frozen Backbone)\n" p)
      (display "#+PROPERTY: CONTEXT_POLICY peer-to-peer-shared-epoch\n" p)
      (let lp ((i 1))
        (when (<= i num-sections)
          (display "** Module " p) (display i p) (display " :compiler:runtime:\n" p)
          (display "   :PROPERTIES:\n   :OWNER: tao3k/kontinuum/module-" p) (display i p) (display "\n   :END:\n" p)
          (display "   - M1 verified signature: fn_step_" p) (display i p)
          (display "(arena: &mut KontArena, slab: SlabId, fence: GpuTicket) -> Result<ReclaimReceipt>\n" p)
          (display "   - Custody invariant: proactive reclaim requires invalidated && !logical_live && gpu_inflight == 0 && shared_refs == 0.\n" p)
          (display "   - Evidence anchor: dev/proofs/lean/GraphKvLeveragePhaseDiagram.lean#L138\n" p)
          (lp (+ i 1)))))))

(def (approx-tokens s)
  (max 1 (quotient (string-length s) 4)))

;;; Execute one real Anthropic-compatible DeepSeek Messages request directly via
;;; official Gerbil `:std/net/http/client` (native TLS, in-memory headers, zero temp files).
(def (call-deepseek-anthropic! base-url api-key model system-text user-text max-tokens)
  (let* ((trimmed (if (and (> (string-length base-url) 0)
                           (char=? (string-ref base-url (- (string-length base-url) 1)) #\/))
                    (substring base-url 0 (- (string-length base-url) 1))
                    base-url))
         (url (string-append trimmed "/v1/messages"))
         (sys-block (hash ("type" "text")
                          ("text" system-text)
                          ("cache_control" (hash ("type" "ephemeral")))))
         (payload (hash ("model" model)
                        ("max_tokens" max-tokens)
                        ("system" (list sys-block))
                        ("messages" (list (hash ("role" "user") ("content" user-text))))))
         (body-bytes (string->bytes (json->string payload)))
         (headers `(("Content-Type" . "application/json")
                    ("anthropic-version" . "2023-06-01")
                    ("x-api-key" . ,api-key)))
         (t0 (time->seconds (current-time)))
         (req (http-post url headers: headers body: body-bytes)))
    (dynamic-wind
      (lambda () (void))
      (lambda ()
        (let* ((status (Request-status req))
               (resp-str (bytes->string (Request-content req)))
               (elapsed-ms (* 1000.0 (max 0.000001 (- (time->seconds (current-time)) t0)))))
          (unless (and (fx>= status 200) (fx< status 300))
            (error "DeepSeek HTTP error" status resp-str))
          (let* ((obj (string->json resp-str %json-opts))
                 (err (and (hash-table? obj) (hash-get obj "error"))))
            (when err
              (error "DeepSeek API error" err))
            (let* ((usage (hash-get obj "usage"))
                   (_ (unless (hash-table? usage)
                        (error "DeepSeek API response missing required 'usage' object" obj)))
                   (in-tok (hash-get usage "input_tokens"))
                   (_ (unless (fixnum? in-tok)
                        (error "DeepSeek API usage missing integer 'input_tokens'" usage)))
                   (cc-tok (or (hash-get usage "cache_creation_input_tokens")
                               (hash-get usage "prompt_cache_miss_tokens")
                               0))
                   (cr-tok (or (hash-get usage "cache_read_input_tokens")
                               (hash-get usage "prompt_cache_hit_tokens")
                               0))
                   (out-tok (hash-get usage "output_tokens"))
                   (_ (unless (fixnum? out-tok)
                        (error "DeepSeek API usage missing integer 'output_tokens'" usage)))
                   (content (or (hash-get obj "content") '()))
                   (text (if (and (pair? content) (hash-table? (car content)))
                           (or (hash-get (car content) "text") "")
                           "")))
              `((input-tokens . ,in-tok)
                (cache-creation-tokens . ,cc-tok)
                (cache-read-tokens . ,cr-tok)
                (output-tokens . ,out-tok)
                (wall-ms . ,elapsed-ms)
                (text . ,text))))))
      (lambda () (Request-close req)))))

(def (simulate-turn-usage system-text user-text warm-prefix?)
  (let* ((sys-t (approx-tokens system-text))
         (usr-t (approx-tokens user-text)))
    (if warm-prefix?
      `((input-tokens . ,usr-t)
        (cache-creation-tokens . 0)
        (cache-read-tokens . ,sys-t)
        (output-tokens . 32)
        (wall-ms . 0.0)
        (text . "dry-run-ok"))
      `((input-tokens . ,usr-t)
        (cache-creation-tokens . ,sys-t)
        (cache-read-tokens . 0)
        (output-tokens . 32)
        (wall-ms . 0.0)
        (text . "dry-run-ok")))))

(def (effective-input-units rec cold-weight warm-weight)
  (+ (* cold-weight (+ (cdr (assq 'input-tokens rec))
                       (cdr (assq 'cache-creation-tokens rec))))
     (* warm-weight (cdr (assq 'cache-read-tokens rec)))))

(def (run-arm label live? base-url api-key model max-tokens cold-weight warm-weight turns)
  (let ((sum-in 0) (sum-cc 0) (sum-cr 0) (sum-out 0) (sum-eff 0) (sum-ms 0.0) (api-calls 0)
        (last-text ""))
    (for-each
      (lambda (turn)
        (let ((sys (car turn))
              (usr (cadr turn))
              (warm? (caddr turn)))
          (set! api-calls (+ api-calls 1))
          (let ((rec (if live?
                       (call-deepseek-anthropic! base-url api-key model sys usr max-tokens)
                       (simulate-turn-usage sys usr warm?))))
            (set! sum-in (+ sum-in (cdr (assq 'input-tokens rec))))
            (set! sum-cc (+ sum-cc (cdr (assq 'cache-creation-tokens rec))))
            (set! sum-cr (+ sum-cr (cdr (assq 'cache-read-tokens rec))))
            (set! sum-out (+ sum-out (cdr (assq 'output-tokens rec))))
            (set! sum-eff (+ sum-eff (effective-input-units rec cold-weight warm-weight)))
            (set! sum-ms (+ sum-ms (cdr (assq 'wall-ms rec))))
            (set! last-text (cdr (assq 'text rec))))))
      turns)
    (let* ((total-in (+ sum-in sum-cc sum-cr))
           (hit-pct (if (> total-in 0) (/ (* 100.0 sum-cr) total-in) 0.0)))
      `((label . ,label)
        (api-calls . ,api-calls)
        (input-tokens . ,sum-in)
        (cache-creation-tokens . ,sum-cc)
        (cache-read-tokens . ,sum-cr)
        (output-tokens . ,sum-out)
        (cache-hit-pct . ,hit-pct)
        (effective-bill-units . ,sum-eff)
        (wall-ms . ,sum-ms)
        (last-text . ,last-text)))))

(def (main . args)
  (let* ((live? (and (member "--live" args) #t))
         (base-url (or (getenv "ANTHROPIC_BASE_URL" #f) "https://api.deepseek.com/anthropic"))
         (api-key (getenv "ANTHROPIC_API_KEY" #f))
         (model (cli-opt-str args "--model" (or (getenv "DEEPSEEK_MODEL" #f) "deepseek-flash")))
         (num-sections (cli-opt-int args "--sections" 48))
         (max-tokens (cli-opt-int args "--max-tokens" 64))
         (cold-weight (cli-opt-int args "--cold-weight" 10))
         (warm-weight (cli-opt-int args "--warm-weight" 1))
         (ttl-ms (cli-opt-int args "--ttl-ms" 300000))
         (ttl-batch (cli-opt-int args "--ttl-batch" 3))
         (run-nonce (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000)))))
         (backbone-raw (build-shared-org-backbone num-sections))
         ;; Isolate each arm's upstream DeepSeek prefix cache with its own frozen arm/run header
         ;; so no arm can inherit warm cache entries created by an earlier arm.
         (backbone-arm2 (string-append "# run=" run-nonce " arm=2-frozen-epoch\n" backbone-raw))
         (backbone-arm3 (string-append "# run=" run-nonce " arm=3-ttl-coalesced\n" backbone-raw))
         (coord (create-shared-org-epoch-coordinator 'deepseek-eval-org backbone-arm2))
         (coal (create-ttl-escalation-coalescer ttl-ms ttl-batch 15000 30000))
         (peer-prompts
          (list "Peer-1: Check whether Module 12 signature matches custody invariant. Reply in 1 short sentence."
                "Peer-2: Check whether Module 24 signature matches custody invariant. Reply in 1 short sentence."
                "Peer-3: Check whether Module 36 signature matches custody invariant. Reply in 1 short sentence."
                "Peer-4: Check whether Module 48 signature matches custody invariant. Reply in 1 short sentence."
                "Peer-5 (DEEP CODE AUDIT): Identify the single highest-risk race if gpu_inflight > 0 during proactive slab reclaim. Reply in 1 short sentence."
                "Peer-6 (FOLLOW-UP): Confirm remediation rule inherited from Peer-5 audit. Reply in 1 short sentence.")))
    (when (and live? (or (not api-key) (string=? api-key "")))
      (error "--live requires ANTHROPIC_API_KEY in environment"))
    (displayln "=== DeepSeek Upstream API vs Kontinuum Graph-KV Bridge Comparison ===")
    (displayln "Mode: " (if live? (string-append "LIVE (" base-url ", model=" model ", run=" run-nonce ")") "DRY-RUN (offline contract check)"))
    (displayln "Manifest: sections=" num-sections " max_tokens=" max-tokens
               " billing_weights=" cold-weight ":" warm-weight
               " ttl_ms=" ttl-ms " ttl_batch=" ttl-batch)
    (displayln "Shared L0/L1 Org Backbone: " (string-length backbone-raw) " bytes (~" (approx-tokens backbone-raw) " tokens)")
    (displayln "Optimal Epoch Period R* (A=6, P=" (approx-tokens backbone-raw) ", dScope=30): "
               (compute-optimal-epoch-period 6 (approx-tokens backbone-raw) 30))

    (let* ((arm1-turns
            (let lp ((ps peer-prompts) (i 1) (acc '()))
              (if (null? ps)
                (reverse acc)
                (lp (cdr ps) (+ i 1)
                    (cons (list (string-append "# run=" run-nonce " arm=1 rev=" (number->string i) "\n" backbone-raw)
                                (car ps)
                                #f)
                          acc)))))
           (arm2-turns
            (let lp ((ps peer-prompts) (i 1) (acc '()))
              (if (null? ps)
                (reverse acc)
                (begin
                  (epoch-ingest-dispatch-alist!
                    coord
                    `((progressive-org . ,(string-append "* Delta " (number->string i) "\n"))
                      (ready-tasks . ,(list (string-append "task-" (number->string i)))))
                    #f)
                  (lp (cdr ps) (+ i 1)
                      (cons (list backbone-arm2
                                  (string-append "[Epoch 1, Delta " (number->string i) "]\n" (car ps))
                                  (> i 1))
                            acc))))))
           (clean-rec `((reusable-claims . ("m1-mod12" "m1-mod24" "m1-mod36" "m1-mod48"))
                        (invalidated-claims . ())
                        (neg-expansions . ())
                        (conflicts . ())))
           (arm3-turns
            (let ((out '()) (t 100))
              (for-each
                (lambda (p-idx)
                  (let* ((cap (if (>= p-idx 4) 'deep-code-audit 'structural-local))
                         (sig (receipt-alist->consultation-signals clean-rec cap #t #t))
                         (act (select-consultation-action sig)))
                    (when (eq? act 'consult-frontier)
                      (let* ((urg? (= p-idx 5))
                             (r (ttl-coalescer-enqueue-or-flush! coal p-idx (list-ref peer-prompts p-idx) t urg?))
                             (flushed-n (cdr (assq 'flushed-count r))))
                        (set! t (+ t 50))
                        (when (> flushed-n 0)
                          (for-each
                            (lambda (fid)
                              (set! out (cons (list backbone-arm3
                                                    (list-ref peer-prompts fid)
                                                    (> (length out) 0))
                                              out)))
                            (cdr (assq 'flushed-ids r))))))))
                '(0 1 2 3 4 5))
              (reverse out)))
           (pkt (build-distilled-frontier-packet-from-alist
                  coord clean-rec 'deep-code-audit
                  '("fn_step(arena, slab, fence): reclaim requires invalidated && !logical_live && gpu_inflight==0 && shared_refs==0")
                  0 '()))
           (distilled-sys
            (string-append "Distilled M1 Evidence Packet (epoch="
                           (number->string (distilled-frontier-packet-consult-epoch pkt))
                           ", backbone_hash=" (distilled-frontier-packet-backbone-hash pkt)
                           ", citations=" (call-with-output-string "" (lambda (p) (write (distilled-frontier-packet-m1-citations pkt) p)))
                           ", slice=" (car (distilled-frontier-packet-focus-slices pkt)) ")"))
           (arm4-turns (list (list distilled-sys (list-ref peer-prompts 4) #f)))
           (r1 (run-arm "Arm 1: Baseline All-DeepSeek (Naive Mutable Prefix)" live? base-url api-key model max-tokens cold-weight warm-weight arm1-turns))
           (r2 (run-arm "Arm 2: Tier 0 Frozen L0/L1 Shared Org Epoch (DeepSeek Cache)" live? base-url api-key model max-tokens cold-weight warm-weight arm2-turns))
           (r3 (run-arm "Arm 3: Tier 1A Structural Router + TTL Coalescer" live? base-url api-key model max-tokens cold-weight warm-weight arm3-turns))
           (r4 (run-arm "Arm 4: Tier 1B Decoupled Distilled Audit + Anti-LWW Writeback" live? base-url api-key model max-tokens cold-weight warm-weight arm4-turns))
           (wb-tier (apply-frontier-feedback-writeback!
                      coord (coordinator-current-epoch coord)
                      'deepseek-audit-1 'audit-finding "gpu-fence-reclaim"
                      (cdr (assq 'last-text r4)) #f 'deepseek))
           (shared-fb (peer-read-shared-feedback coord))
           (base-eff (max 1 (cdr (assq 'effective-bill-units r1)))))
      (displayln "\n--- Results ---")
      (for-each
        (lambda (r)
          (let* ((eff (max 1 (cdr (assq 'effective-bill-units r))))
                 (ratio (/ (* 1.0 base-eff) eff)))
            (displayln (cdr (assq 'label r)))
            (displayln "  api_calls=" (cdr (assq 'api-calls r))
                       " input=" (cdr (assq 'input-tokens r))
                       " cache_create=" (cdr (assq 'cache-creation-tokens r))
                       " cache_read=" (cdr (assq 'cache-read-tokens r))
                       " out=" (cdr (assq 'output-tokens r))
                       " cache_hit%=" (cdr (assq 'cache-hit-pct r))
                       " eff_units=" eff
                       " speedup_vs_arm1=" ratio "x"
                       " wall_ms=" (cdr (assq 'wall-ms r)))))
        (list r1 r2 r3 r4))
      (displayln "\nArm 4 Compression: raw_bytes=" (distilled-frontier-packet-raw-bytes pkt)
                 " -> distilled_bytes=" (distilled-frontier-packet-distilled-bytes pkt)
                 " | writeback_tier=" wb-tier
                 " | peer_inherited_advisories=" (length (cdr (assq 'advisory-findings shared-fb)))))))

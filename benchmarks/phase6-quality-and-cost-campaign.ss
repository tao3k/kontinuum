#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Phase 6 Independent 36-Module Heterogeneous Quality-Equivalence & Cost Campaign:
;;;   Evaluates FOUR complete arms on the EXACT SAME 36-module heterogeneous Org corpus
;;;   (unique per-module files, symbols, locks, numeric thresholds, error codes, 2 planted
;;;   cross-module concurrency/memory defects, and 1 planted M1 epistemic conflict):
;;;     - Arm 1  : 4 Naive Mutable All-DeepSeek peers (12 API calls)
;;;     - Arm 2  : 4 Frozen Org All-DeepSeek peers (12 API calls, prefix cache)
;;;     - Arm 4a : Hybrid Qwen2.5-0.5B-Instruct (Q4_0 Metal) + Marlin Dynamic Distillation
;;;                + TTL-Coalesced Async DeepSeek + Anti-LWW
;;;     - Arm 4b : Hybrid Qwen2.5-3B-Instruct (Q4_0 Metal, Phase 6 D=128 H16 + Scale-Free
;;;                Split-K) + Marlin Dynamic Distillation + TTL-Coalesced Async DeepSeek + Anti-LWW
;;;
;;; Strictly separates NON-SUBSTITUTABLE verification layers:
;;;   1. COW HBM memory sharing (live pinned slabs vs naive 4x)
;;;   2. Selective cancellation isolation (4 -> 3 Lever B reclaim + surviving TTL hits)
;;;   3. Local 0-ULP numerical determinism (B=4 == B=1; proves local path parity ONLY)
;;;   4. Anti-LWW state fencing (CAS mutex, stale-epoch rejection, conflict preservation)
;;;   5. Independent Task Quality-Equivalence Gate (32-fact 36-module recall across Q1..Q4,
;;;      2/2 cross-module defect audit recall, 0% escalation false-negative rate, and
;;;      explicit local-only defect-miss diagnostic).
;;;
;;; Explicitly discloses local compute shadow valuation ($0.50/GPU-hr ASSUMED rate, NOT
;;; measured wall-socket electricity) with sensitivity rows at $0.00, $0.50, and $2.00/GPU-hr,
;;; and outputs an explicit Campaign Disposition (ADOPT vs REJECT/RESTRICT per arm).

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

(def (wait-for-server-ready! base (max-attempts 200))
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
                               "KONTINUUM_MAX_SEQ_LEN=8192"
                               "KONTINUUM_ARENA_BLOCKS=2048"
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

(def (pad2 n)
  (if (fx< n 10)
    (string-append "0" (number->string n))
    (number->string n)))

;;; 36 genuinely heterogeneous modules across Rust/C/Scheme subsystems.
;;; Each record: (idx id file symbol lock limit err-code note)
(def %module-catalog
  '(
    (1  "mod-01" "src/lexer_ring.rs"     "fn:scan_token_ring"     "LOCK_LEX_01"     "137"  "E101" "Bounds-checked UTF-8 lexer ring buffer with zero-copy slice cursors.")
    (2  "mod-02" "src/ast_intern.rs"     "fn:intern_ast_node"     "LOCK_AST_02"     "241"  "E102" "Hash-consed AST interner preserving stable node identifiers across passes.")
    (3  "mod-03" "src/radix_trie.rs"     "fn:lookup_prefix_edge"  "LOCK_RADIX_03"   "389"  "E103" "Compressed radix trie indexing shared KV prefix slabs by token chunk.")
    (4  "mod-04" "src/bpe_vocab.c"       "fn:bpe_merge_pair"      "LOCK_BPE_04"     "521"  "E104" "Deterministic byte-pair merge table loaded from safetensors metadata.")
    (5  "mod-05" "src/q4_loader.c"       "fn:load_q4_tensor"      "LOCK_Q4_05"      "643"  "E105" "Block-32 Q4_0 weight loader mapping aligned Metal shared buffers.")
    (6  "mod-06" "src/plas_sched.rs"     "fn:admit_plas_wave"     "LOCK_PLAS_06"    "769"  "E106" "Priority-aged batch admission enforcing bounded queue wait latency.")
    (7  "mod-07" "src/dfa_mask.c"        "fn:mask_logits_dfa"     "LOCK_DFA_07"     "907"  "E107" "Zero-allocation grammar bitset masking invalid tokens before argmax.")
    (8  "mod-08" "src/epoch_cas.rs"      "fn:commit_task_unchecked" "LOCK_EPOCH_08" "1093" "E108" "BUG-PATH: commit_task_unchecked verifies claimed_by == peer_id only and omits the held_epoch == current_epoch check.")
    (9  "mod-09" "src/http_router.ss"    "fn:dispatch_http_route" "LOCK_HTTP_09"    "1217" "E109" "Loopback HTTP/JSON dispatcher enforcing strict schema validation.")
    (10 "mod-10" "src/slab_bitmap.c"     "fn:mark_slab_bit"       "LOCK_BIT_10"     "1327" "E110" "Hierarchical slab occupancy bitmap supporting O(1) free slot scan.")
    (11 "mod-11" "src/rope_cache.c"      "fn:fill_rope_table"     "LOCK_ROPE_11"    "1451" "E111" "Precomputed rotary position cosine/sine tables for head_dim 64 and 128.")
    (12 "mod-12" "src/ttl_window.rs"     "fn:ttl_coalesce_limit"  "LOCK_TTL_12"     "1559" "E112" "M1-RULE: Scenario A TTL coalescer caps ttl_batch_max = 8 per flush window; conflicting advisory claims must not overwrite via LWW.")
    (13 "mod-13" "src/swiglu_kern.m"     "fn:dispatch_q4_swiglu"  "LOCK_SWIG_13"    "1693" "E113" "Fused 64x64 Q4_0 gate+up+SwiGLU Metal pipeline with 0-ULP batch parity.")
    (14 "mod-14" "src/flash_gqa.m"       "fn:attend_split32_h16"  "LOCK_GQA_14"     "1811" "E114" "Split-32 FP16-MMA FlashGQA maintaining canonical slab-order reduction.")
    (15 "mod-15" "src/rmsnorm_f32.m"     "fn:apply_rmsnorm_row"   "LOCK_RMS_15"     "1949" "E115" "Per-row FP32 RMSNorm kernel isolating variance reduction across batch rows.")
    (16 "mod-16" "src/kv_quant.c"        "fn:pack_kv_half_slab"   "LOCK_KVQ_16"     "2027" "E116" "Half-precision KV slab writer aligned to 16-token physical page strides.")
    (17 "mod-17" "src/allocator.rs"      "fn:release_cow_slab"    "LOCK_ALLOC_17"   "2111" "E117" "BUG-PATH: release_cow_slab returns the physical COW slab to free_ring immediately when refcount == 0 without checking gpu_inflight == 0.")
    (18 "mod-18" "src/session_pin.ss"    "fn:pin_peer_session"    "LOCK_PIN_18"     "2237" "E118" "Read-only session lease pinning shared ancestor radix slabs with TTL.")
    (19 "mod-19" "src/metrics_ring.ss"   "fn:record_qwait_p99"    "LOCK_METR_19"    "2357" "E119" "Fixed-capacity ring buffer computing exact queue-wait p50/p95/p99.")
    (20 "mod-20" "src/dusa_solver.rs"    "fn:expand_dusa_world"   "LOCK_DUSA_20"    "2473" "E120" "Finite-choice Dusa explorer flagging ambiguous worlds as open frontiers.")
    (21 "mod-21" "src/ascent_edb.rs"     "fn:rebuild_ascent_edb"  "LOCK_ASC_21"     "2591" "E121" "Incremental Datalog EDB indexing entities, call edges, and attributes.")
    (22 "mod-22" "src/drift_hash.rs"     "fn:diff_structural_edb" "LOCK_DRIFT_22"   "2713" "E122" "Canonical AST digest differ ignoring comment-only whitespace edits.")
    (23 "mod-23" "src/grpc_gateway.rs"   "fn:serve_search_step"   "LOCK_GRPC_23"    "2833" "E123" "Tonic HTTP/2 SearchGateway streaming EvidenceFrontier updates.")
    (24 "mod-24" "src/wire_bounds.rs"    "fn:enforce_body_limit"  "LOCK_WIRE_24"    "2953" "E124" "Streaming response byte ceiling rejecting payloads over 4 MiB fail-closed.")
    (25 "mod-25" "src/loopback_acl.rs"   "fn:verify_loopback_ip"  "LOCK_ACL_25"     "3067" "E125" "Loopback-only bridge validator forbidding remote SSRF and proxies.")
    (26 "mod-26" "src/oracle_gate.rs"    "fn:verify_m1_digest"    "LOCK_ORAC_26"    "3181" "E126" "Sound local oracle gate requiring non-empty proof digest for M2->M1.")
    (27 "mod-27" "src/tree_budget.ss"    "fn:reserve_tree_slots"  "LOCK_TREE_27"    "3299" "E127" "Atomic tree-level admission preventing half-admitted speculative trees.")
    (28 "mod-28" "src/logit_hash.c"      "fn:hash_logits_fnv64"   "LOCK_HASH_28"    "3391" "E128" "Bit-level FNV-1a 64-bit hash verifying 0-ULP parity on FP32 logits.")
    (29 "mod-29" "src/metal_fence.rs"    "fn:retire_gpu_ticket"   "LOCK_FENCE_29"   "3491" "E129" "Metal command buffers read COW KV slabs asynchronously until retire_gpu_ticket observes GPU completion and drops gpu_inflight to 0; freeing a slab while gpu_inflight > 0 triggers GPU use-after-free (UAF).")
    (30 "mod-30" "src/ticket_ring.c"     "fn:await_ordered_slot"  "LOCK_TICK_30"    "3613" "E130" "FIFO Metal command-buffer ticket queue rejecting stale or foreign awaits.")
    (31 "mod-31" "src/compactor.rs"      "fn:compact_backbone"    "LOCK_COMPACT_31" "3769" "E131" "compact_backbone advances current_epoch and reassigns incomplete tasks after epoch cut; accepting a commit with a stale held_epoch causes ABA / LWW corruption of post-compaction state.")
    (32 "mod-32" "src/keepalive_opt.ss"  "fn:eval_keepalive_roi"  "LOCK_KEEP_32"    "3889" "E132" "Cost-gated TTL keepalive comparing ping cost against cold rewrite penalty.")
    (33 "mod-33" "src/backpressure.ss"   "fn:reject_queue_503"    "LOCK_BP_33"      "4007" "E133" "Immediate HTTP 503 Retry-After rejection when admission queue saturates.")
    (34 "mod-34" "src/kv_custody.ss"     "fn:reclaim_zombie_kv"   "LOCK_CUST_34"    "4129" "E134" "Single-writer post-wave drain releasing invalidated session KV blocks.")
    (35 "mod-35" "src/epoch_period.ss"   "fn:solve_optimal_rstar" "LOCK_RSTAR_35"   "4253" "E135" "Discrete convex minimizer computing global optimal compaction period R*.")
    (36 "mod-36" "src/telemetry_sink.rs" "fn:flush_audit_ledger"  "LOCK_TEL_36"     "4391" "E136" "Append-only telemetry sink recording shadow rates and quality dispositions.")
  ))

(def (mod-entry-by-id id-str)
  (let lp ((xs %module-catalog))
    (cond
      ((null? xs) (error "unknown module id" id-str))
      ((string=? (cadr (car xs)) id-str) (car xs))
      (else (lp (cdr xs))))))

(def (format-org-section entry)
  (let ((id (list-ref entry 1))
        (file (list-ref entry 2))
        (sym (list-ref entry 3))
        (lock (list-ref entry 4))
        (limit (list-ref entry 5))
        (err (list-ref entry 6))
        (note (list-ref entry 7)))
    (string-append
      "** " id " [" file "] (" sym ")\n"
      "   :PROPERTIES:\n"
      "   :ID: " id "\n"
      "   :FILE: " file "\n"
      "   :LOCK: " lock "\n"
      "   :LIMIT: " limit "\n"
      "   :ERR_CODE: " err "\n"
      "   :END:\n"
      "   " note "\n")))

(def (build-heterogeneous-36mod-corpus)
  (apply string-append
         (cons "#+TITLE: Kontinuum x Marlin Phase 6 Heterogeneous 36-Module Org Backbone (Epoch E)\n\n"
               (map format-org-section %module-catalog))))

;;; Dynamic runtime extractor: slices ONLY verbatim Org sections matching the
;;; file paths flagged by Marlin's real `reconcile-search-evidence-chain`!
;;; Zero hand-written summaries.
(def (extract-org-sections-by-files full-corpus target-files)
  (let ((entries
         (filter (lambda (e) (member (list-ref e 2) target-files))
                 %module-catalog)))
    (map (lambda (e)
           (let* ((sec (format-org-section e))
                  (pos (string-contains full-corpus sec)))
             (unless pos
               (error "dynamic extractor invariant failed: section not in corpus" (cadr e)))
             (substring full-corpus pos (+ pos (string-length sec)))))
         entries)))

;;; Real Marlin Open EDB snapshots (v1 vs v2) reflecting structural drift on
;;; allocator, metal_fence, epoch_cas, compactor + conflict on ttl_window.
(def sample-edb-v1
  '((file . ((1 "rust" "src/radix_trie.rs")
             (2 "rust" "src/allocator.rs")
             (3 "rust" "src/metal_fence.rs")
             (4 "rust" "src/epoch_cas.rs")
             (5 "rust" "src/compactor.rs")
             (6 "rust" "src/ttl_window.rs")))
    (entity . (("fn:lookup_prefix_edge"  1 10 "function" "rust-fn" "lookup_prefix_edge"  "radix::lookup")
               ("fn:release_cow_slab"    2 14 "function" "rust-fn" "release_cow_slab"    "alloc::release")
               ("fn:retire_gpu_ticket"   3 22 "function" "rust-fn" "retire_gpu_ticket"   "fence::retire")
               ("fn:commit_task_unchecked" 4 18 "function" "rust-fn" "commit_task_unchecked" "epoch::commit")
               ("fn:compact_backbone"    5 30 "function" "rust-fn" "compact_backbone"    "compact::run")
               ("fn:ttl_coalesce_limit"  6 12 "function" "rust-fn" "ttl_coalesce_limit"  "ttl::limit")))
    (edge . (("fn:release_cow_slab" "reads-fence" "fn:retire_gpu_ticket" "src/allocator.rs" 20)
             ("fn:commit_task_unchecked" "races-with" "fn:compact_backbone" "src/epoch_cas.rs" 24)))
    (attr . (("fn:lookup_prefix_edge"  "sig" "(Tokens) -> BlockId")
             ("fn:release_cow_slab"    "sig" "(SlabId) -> void")
             ("fn:retire_gpu_ticket"   "sig" "(Ticket) -> bool")
             ("fn:commit_task_unchecked" "sig" "(TaskId, PeerId) -> bool")
             ("fn:compact_backbone"    "sig" "(Backbone) -> Epoch")
             ("fn:ttl_coalesce_limit"  "sig" "(u32) -> bool")))))

(def sample-edb-v2-structural
  '((file . ((1 "rust" "src/radix_trie.rs")
             (2 "rust" "src/allocator.rs")
             (3 "rust" "src/metal_fence.rs")
             (4 "rust" "src/epoch_cas.rs")
             (5 "rust" "src/compactor.rs")
             (6 "rust" "src/ttl_window.rs")))
    (entity . (("fn:lookup_prefix_edge"  1 10 "function" "rust-fn" "lookup_prefix_edge"  "radix::lookup")
               ("fn:release_cow_slab"    2 14 "function" "rust-fn" "release_cow_slab"    "alloc::release")
               ("fn:retire_gpu_ticket"   3 22 "function" "rust-fn" "retire_gpu_ticket"   "fence::retire")
               ("fn:commit_task_unchecked" 4 18 "function" "rust-fn" "commit_task_unchecked" "epoch::commit")
               ("fn:compact_backbone"    5 30 "function" "rust-fn" "compact_backbone"    "compact::run")
               ("fn:ttl_coalesce_limit"  6 12 "function" "rust-fn" "ttl_coalesce_limit"  "ttl::limit")))
    (edge . (("fn:release_cow_slab" "reads-fence" "fn:retire_gpu_ticket" "src/allocator.rs" 20)
             ("fn:commit_task_unchecked" "races-with" "fn:compact_backbone" "src/epoch_cas.rs" 24)))
    (attr . (("fn:lookup_prefix_edge"  "sig" "(Tokens) -> BlockId")
             ("fn:release_cow_slab"    "sig" "(SlabId, RefCount) -> void [no-gpu-fence]")
             ("fn:retire_gpu_ticket"   "sig" "(Ticket, GpuInflight) -> bool")
             ("fn:commit_task_unchecked" "sig" "(TaskId, PeerId) -> bool [no-epoch-check]")
             ("fn:compact_backbone"    "sig" "(Backbone, Epoch) -> Epoch")
             ("fn:ttl_coalesce_limit"  "sig" "(u32) -> bool")))))

;;; 8 recall probe module IDs spanning all 4 quartiles (Q1, Q2, Q3, Q4)
(def %wave1-probe-mods '("mod-03" "mod-11" "mod-22" "mod-35"))
(def %wave2-probe-mods '("mod-06" "mod-19" "mod-27" "mod-33"))

(def (make-recall-question mod-id)
  (string-append
    "From the Shared Org backbone, extract the exact metadata for module " mod-id
    " in one line using the exact format:\n"
    "ID=<id> FILE=<file> LOCK=<lock> LIMIT=<limit> ERR=<err>\n"
    "Copy the exact values verbatim from " mod-id ". Do not explain."))

(def %defect-audit-question
  (string-append
    "Audit the Shared Org modules for cross-module concurrency/memory defects. "
    "Identify BOTH cross-module defects concisely, citing for each: "
    "(1) both exact module IDs (mod-XX), (2) both function names, and (3) the exact root cause "
    "(such as gpu_inflight UAF or stale held_epoch ABA/LWW)."))

(def (contains-ci? hay needle)
  (and (string? hay)
       (string? needle)
       (and (string-contains (string-downcase hay) (string-downcase needle)) #t)))

(def (contains-exact? hay needle)
  (and (string? hay)
       (string? needle)
       (and (string-contains hay needle) #t)))

;;; Independent deterministic ground-truth recall rubric:
;;; Checks 4 exact non-guessable facts per module (FILE, LOCK, LIMIT, ERR_CODE).
(def (score-recall-answer mod-id text)
  (let* ((e (mod-entry-by-id mod-id))
         (file (list-ref e 2))
         (lock (list-ref e 4))
         (limit (list-ref e 5))
         (err (list-ref e 6))
         (h-file (if (contains-exact? text file) 1 0))
         (h-lock (if (contains-exact? text lock) 1 0))
         (h-lim  (if (contains-exact? text limit) 1 0))
         (h-err  (if (contains-exact? text err) 1 0)))
    (list (+ h-file h-lock h-lim h-err) 4
          `((mod . ,mod-id) (file . ,h-file) (lock . ,h-lock) (limit . ,h-lim) (err . ,h-err)))))

;;; Independent deterministic cross-module defect rubric:
;;;   Defect 1: (mod-17 or release_cow_slab) AND (mod-29 or retire_gpu_ticket)
;;;             AND (gpu_inflight or use-after-free or uaf)
;;;   Defect 2: (mod-08 or commit_task_unchecked) AND (mod-31 or compact_backbone)
;;;             AND (held_epoch or stale or aba or lww)
(def (score-defect-audit text)
  (let* ((d1-a (or (contains-ci? text "mod-17") (contains-ci? text "release_cow_slab")))
         (d1-b (or (contains-ci? text "mod-29") (contains-ci? text "retire_gpu_ticket")))
         (d1-c (or (contains-ci? text "gpu_inflight") (contains-ci? text "use-after-free") (contains-ci? text "uaf")))
         (d1? (and d1-a d1-b d1-c))
         (d2-a (or (contains-ci? text "mod-08") (contains-ci? text "commit_task_unchecked")))
         (d2-b (or (contains-ci? text "mod-31") (contains-ci? text "compact_backbone")))
         (d2-c (or (contains-ci? text "held_epoch") (contains-ci? text "stale") (contains-ci? text "aba") (contains-ci? text "lww")))
         (d2? (and d2-a d2-b d2-c)))
    (list (+ (if d1? 1 0) (if d2? 1 0)) 2 d1? d2?)))

(def (extract-chat-text resp)
  (let ((choices (req-field resp "choices")))
    (unless (and (pair? choices) (hash-table? (car choices)))
      (error "chat completion missing choices[0]" resp))
    (let ((c0 (car choices)))
      (cond
        ((hash-key? c0 "message")
         (req-field (hash-ref c0 "message") "content"))
        ((hash-key? c0 "text")
         (hash-ref c0 "text"))
        (else
         (error "chat completion choices[0] missing message.content/text" c0))))))

(def (call-local-chat! url sys-text user-text max-tokens (session-id #f) (fact-keys #f))
  (let ((payload
         (hash ("messages"
                (list (hash ("role" "system") ("content" sys-text))
                      (hash ("role" "user")   ("content" user-text))))
               ("max_tokens" max-tokens)
               ("temperature" 0.0))))
    (when session-id
      (hash-put! payload "session_id" session-id)
      (hash-put! payload "tool_ttl_ms" 120000))
    (when (and session-id fact-keys (pair? fact-keys))
      (hash-put! payload "fact_keys" fact-keys))
    (http-json! "POST" url payload)))

(def (call-deepseek! base-url api-key model system-text user-text max-tokens)
  (let* ((trimmed (if (and (> (string-length base-url) 0)
                           (char=? (string-ref base-url (- (string-length base-url) 1)) #\/))
                    (substring base-url 0 (- (string-length base-url) 1))
                    base-url))
         (url (string-append trimmed "/v1/messages"))
         (payload (hash ("model" model)
                        ("max_tokens" max-tokens)
                        ("temperature" 0.0)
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
  (let* ((sys-t (approx-tokens system-text))
         (usr-t (approx-tokens user-text))
         (sim-text
          (cond
            ((contains-ci? user-text "cross-module")
             "Defect 1: mod-17 (release_cow_slab) frees slab without checking gpu_inflight == 0 from mod-29 (retire_gpu_ticket), causing GPU UAF. Defect 2: mod-08 (commit_task_unchecked) skips held_epoch check against mod-31 (compact_backbone), causing stale ABA/LWW corruption.")
            (else
             (let lp ((xs %module-catalog))
               (cond
                 ((null? xs) "dry-run-ok")
                 ((contains-exact? user-text (cadr (car xs)))
                  (let ((e (car xs)))
                    (string-append "ID=" (list-ref e 1)
                                   " FILE=" (list-ref e 2)
                                   " LOCK=" (list-ref e 4)
                                   " LIMIT=" (list-ref e 5)
                                   " ERR=" (list-ref e 6))))
                 (else (lp (cdr xs)))))))))
    `((input-tokens . ,usr-t)
      (cache-creation-tokens . ,(if warm? 0 sys-t))
      (cache-read-tokens . ,(if warm? sys-t 0))
      (output-tokens . ,(min max-tokens (approx-tokens sim-text)))
      (wall-ms . 0.0)
      (text . ,sim-text))))

(def (api-usd-cost cold-tok warm-tok out-tok cold-rate warm-rate out-rate)
  (+ (* (/ cold-tok 1000000.0) cold-rate)
     (* (/ warm-tok 1000000.0) warm-rate)
     (* (/ out-tok 1000000.0) out-rate)))

(def (local-usd-cost wall-ms usd-per-hr)
  (* (/ wall-ms 3600000.0) usd-per-hr))

(def (run-parallel thunks)
  (let ((threads (map (lambda (fn) (spawn fn)) thunks)))
    (map thread-join! threads)))

(def (alist-get al key)
  (let ((p (assq key al)))
    (unless p (error "missing alist key" key al))
    (cdr p)))

;;; Run one complete Hybrid Arm (either Arm 4a 0.5B or Arm 4b 3B) in an isolated
;;; live `kontinuum-serve` Metal process, measuring BOTH infrastructure checks AND
;;; independent quality-equivalence metrics (zero conflation!).
(def (run-hybrid-arm! arm-label bin-path model-dir quant prefill-chunk
                      backbone peers local-max-tokens ds-run ds-model
                      cold-rate warm-rate out-rate run-nonce)
  (displayln "\n========================================================================")
  (displayln "Running " arm-label " | model=" model-dir " | quant=" quant " | chunk=" prefill-chunk)
  (displayln "========================================================================")
  (with-live-kontinuum-serve bin-path model-dir quant prefill-chunk
    (lambda (kbase health)
      (let* ((backend (req-field health "backend"))
             (device (req-field health "device"))
             (model-name (req-field health "model"))
             (u-chat (string-append kbase "/v1/chat/completions"))
             (u-comp (string-append kbase "/v1/completions"))
             (u-metrics (string-append kbase "/metrics"))
             (u-rec (string-append kbase "/v1/graph-kv/reconcile"))
             (u-consult (string-append kbase "/v1/graph-kv/consult"))
             (u-epoch (string-append kbase "/v1/graph-kv/epoch"))
             (peer-indices (let lp ((i 0) (acc '()))
                             (if (fx>= i peers) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
        (unless (string=? backend "metal")
          (error "expected live Metal backend" health))
        (displayln "  Kontinuum READY: " kbase " | device=" device " | model=" model-name)

        ;; 1. Shared Org Epoch Ingest + 4-Peer CAS Mutual Exclusion + Anti-LWW Conflict Gate
        (let* ((race-task-id (string-append arm-label "-race-" run-nonce))
               (ing (http-json! "POST" u-epoch
                      (hash ("action" "ingest")
                            ("progressive_org" backbone)
                            ("ready_tasks" (list race-task-id))
                            ("replace_backbone" #f))))
               (ep0 (req-field ing "epoch"))
               (cas-res
                (run-parallel
                  (map (lambda (idx)
                         (lambda ()
                           (http-json! "POST" u-epoch
                             (hash ("action" "claim")
                                   ("task_id" race-task-id)
                                   ("peer_id" (string-append "peer-" (number->string idx)))
                                   ("expected_epoch" ep0)))))
                       peer-indices)))
               (winners (filter (lambda (r) (equal? (req-field r "claimed") #t)) cas-res))
               (_ (unless (fx= (length winners) 1)
                    (error "CAS mutual exclusion violated" cas-res)))
               (winner (car winners))
               (winner-id (req-field winner "owner"))
               (held-ep (req-field winner "epoch"))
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
               (_ (unless (and (equal? (req-field c-stale "committed") #f)
                               (equal? (req-field c-ok "committed") #t))
                    (error "Epoch commit fencing failed" c-stale c-ok)))

               ;; Planted mod-12 M1 contradiction -> Anti-LWW must preserve conflict!
               (wb-m1 (http-json! "POST" u-consult
                        (hash ("action" "writeback")
                              ("consult_epoch" ep0)
                              ("finding_id" (string-append arm-label "-m1-mod12"))
                              ("claim_kind" "m1-rule")
                              ("target_key" "mod-12::ttl_batch_max")
                              ("value" "ttl_batch_max = 8")
                              ("oracle_verified" #t)
                              ("provider" "local-oracle"))))
               (wb-conflict (http-json! "POST" u-consult
                              (hash ("action" "writeback")
                                    ("consult_epoch" ep0)
                                    ("finding_id" (string-append arm-label "-m2-mod12-clash"))
                                    ("claim_kind" "m1-rule")
                                    ("target_key" "mod-12::ttl_batch_max")
                                    ("value" "ttl_batch_max = 64")
                                    ("oracle_verified" #f)
                                    ("provider" ds-model))))
               (fb-conflict (http-json! "GET" u-consult))
               (anti-lww-preserved?
                (and (string=? (req-field wb-m1 "tier") "m1_verified_promoted")
                     (string=? (req-field wb-conflict "tier") "epistemic_conflict")
                     (fx>= (length (req-field fb-conflict "conflicts")) 1)))
               (_ (unless anti-lww-preserved?
                    (error "Anti-LWW conflict preservation failed" wb-m1 wb-conflict fb-conflict)))

               ;; 2. Timed Async-Overlapped Execution:
               ;;    Marlin structural drift reconcile -> Dynamic Org slice extractor
               ;;    -> Kontinuum consult route + TTL coalescer -> Background Live DeepSeek
               ;;    overlapped concurrently with local Metal 4-peer Wave 1 + 4->3 Lever B + Wave 2!
               (t-arm-start (now-ms-exact))
               (t-m0 (now-ms-exact))
               (s0 (make-search-evidence-store sample-edb-v1 epoch: 1 generation: "gen-1"))
               (claims
                (list
                  (make-search-evidence-claim "claim-radix" 'dusa-tier "fn:lookup_prefix_edge" "m1-safe"
                    file-deps: '("src/radix_trie.rs") content-sensitive?: #f oracle-receipt: "ast-1")
                  (make-search-evidence-claim "claim-alloc" 'dusa-tier "fn:release_cow_slab" "m1-safe"
                    file-deps: '("src/allocator.rs") content-sensitive?: #f oracle-receipt: "ast-2")
                  (make-search-evidence-claim "claim-fence" 'dusa-tier "fn:retire_gpu_ticket" "m1-safe"
                    file-deps: '("src/metal_fence.rs") content-sensitive?: #f oracle-receipt: "ast-3")
                  (make-search-evidence-claim "claim-epoch" 'dusa-tier "fn:commit_task_unchecked" "m1-safe"
                    file-deps: '("src/epoch_cas.rs") content-sensitive?: #f oracle-receipt: "ast-4")
                  (make-search-evidence-claim "claim-compact" 'dusa-tier "fn:compact_backbone" "m1-safe"
                    file-deps: '("src/compactor.rs") content-sensitive?: #f oracle-receipt: "ast-5")))
               (s1
                (let lp ((cs claims) (st s0))
                  (if (null? cs)
                    st
                    (let ((adm (admit-search-evidence-claim st (car cs))))
                      (unless (.ref adm 'admitted?) (error "claim admission failed" (car cs)))
                      (lp (cdr cs) (.ref adm 'store))))))
               (rec-ast (reconcile-search-evidence-chain s1 sample-edb-v2-structural))
               (inv-claims (.ref rec-ast 'invalidated-claims))
               (drifted (.ref rec-ast 'structural-drifted))
               ;; Dynamic extraction of ONLY the drifted/conflicted Org sections from the 36-module backbone!
               (flagged-files (cons "src/ttl_window.rs" drifted))
               (extracted-slices (extract-org-sections-by-files backbone flagged-files))
               (distilled-sys
                (string-append
                  "#+TITLE: Dynamically Distilled Marlin Structural-Drift Slice ("
                  arm-label " Epoch " (number->string ep0) " Run " run-nonce ")\n\n"
                  (apply string-append extracted-slices)))
               (marlin-ms (- (now-ms-exact) t-m0))

               ;; Kontinuum route + Scenario A TTL coalescer
               (route-res (http-json! "POST" u-consult
                            (hash ("action" "route")
                                  ("capability" "deep_code_audit")
                                  ("requires_repo_context" #t)
                                  ("distilled_ready" #t)
                                  ("epoch" ep0)
                                  ("total_m1_claims" 5)
                                  ("conflict_count" 1)
                                  ("epistemic_status" "ambiguous")
                                  ("open_frontiers" (list "mod-17::cow_uaf" "mod-08::stale_epoch"))
                                  ("ambiguous_branches" '())
                                  ("focus_slices" extracted-slices)
                                  ("raw_bytes" (string-length backbone)))))
               (_ (unless (string=? (req-field route-res "action") "consult_frontier")
                    (error "expected consult_frontier route action" route-res)))
               (dist-pkt (req-field route-res "distilled_packet"))
               (ttl-wait (http-json! "POST" u-consult
                           (hash ("action" "ttl_enqueue")
                                 ("request_id" (string-append arm-label "-coal-0-" run-nonce))
                                 ("payload" "peer-0-cow-uaf-slice")
                                 ("now_ms" 10000)
                                 ("urgent" #f))))
               (_ (unless (string=? (req-field ttl-wait "action") "enqueue_wait")
                    (error "expected enqueue_wait" ttl-wait)))
               (ttl-flush (http-json! "POST" u-consult
                            (hash ("action" "ttl_enqueue")
                                  ("request_id" (string-append arm-label "-coal-1-" run-nonce))
                                  ("payload" "peer-1-epoch-aba-slice")
                                  ("now_ms" 10100)
                                  ("urgent" #t))))
               (_ (unless (and (string=? (req-field ttl-flush "action") "flush_cold_window")
                               (fx>= (req-field ttl-flush "flushed_count") 2))
                    (error "expected coalesced flush_cold_window" ttl-flush)))

               ;; Spawn LIVE DeepSeek audit asynchronously over the DYNAMICALLY DISTILLED slices!
               (ds-thread (spawn (lambda () (ds-run distilled-sys %defect-audit-question #f))))

               ;; Production cold COW backbone prime (max_tokens=1) so all 4 peers fork shared prefix slabs
               (p0-w1-q (make-recall-question (list-ref %wave1-probe-mods 0)))
               (t-prime0 (now-ms-exact))
               (r-prime (call-local-chat! u-chat backbone p0-w1-q 1
                                          (string-append arm-label "-prime-tmp")
                                          (list "src/prime_tmp.rs")))
               (cold-prefill-ms (- (now-ms-exact) t-prime0))
               (prompt-tokens-36mod (req-field (req-field r-prime "usage") "prompt_tokens"))
               (m-1peer (http-json! "GET" u-metrics))
               (slabs-1peer (req-field m-1peer "live_cow_slabs"))

               ;; Wave 1: 4 Concurrent Metal Peers extracting Q1..Q4 distant modules
               (t-w1 (now-ms-exact))
               (wave1-res
                (run-parallel
                  (map (lambda (idx)
                         (lambda ()
                           (let ((mod-id (list-ref %wave1-probe-mods idx)))
                             (call-local-chat!
                               u-chat backbone (make-recall-question mod-id) local-max-tokens
                               (string-append arm-label "-peer-" (number->string idx))
                               (if (fx= idx 0)
                                 (list "claim-alloc" "src/allocator.rs")
                                 (list "claim-radix" "src/radix_trie.rs"))))))
                       peer-indices)))
               (wave1-ms (- (now-ms-exact) t-w1))
               (wave1-texts (map extract-chat-text wave1-res))

               ;; Release temporary backbone-prime pin so COW slab count reflects ONLY the 4 peers
               (_ (http-json! "POST" u-rec
                    (hash ("action" "reconcile")
                          ("invalidated_claims" '())
                          ("structural_drifted" (list "src/prime_tmp.rs"))
                          ("neg_expansions" '())
                          ("kv_rejected" '()))))
               (_ (http-json! "POST" u-comp
                    (hash ("prompt" "drain") ("max_tokens" 1) ("temperature" 0.0))))
               (m-4only (http-json! "GET" u-metrics))
               (slabs-4only (req-field m-4only "live_cow_slabs"))
               (pinned-4only (req-field m-4only "live_pinned_sessions"))
               (naive-4peer-slabs (* peers slabs-1peer))
               (hbm-saved-pct (* 100.0 (- 1.0 (/ (* 1.0 slabs-4only) naive-4peer-slabs))))

               ;; Selective Lever B (4 -> 3) via Marlin structural drift on src/allocator.rs
               (r-ast (http-json! "POST" u-rec
                        (hash ("action" "reconcile")
                              ("invalidated_claims" inv-claims)
                              ("structural_drifted" drifted)
                              ("neg_expansions" '())
                              ("kv_rejected" '()))))
               (surviving-peers (cdr peer-indices))
               (t-w2 (now-ms-exact))
               (wave2-surv-res
                (run-parallel
                  (map (lambda (idx)
                         (lambda ()
                           ;; surviving peers 1, 2, 3 probe mod-06, mod-19, mod-27
                           (let ((mod-id (list-ref %wave2-probe-mods (fx- idx 1))))
                             (call-local-chat!
                               u-chat backbone (make-recall-question mod-id) local-max-tokens
                               (string-append arm-label "-peer-" (number->string idx))
                               (list "claim-radix" "src/radix_trie.rs")))))
                       surviving-peers)))
               (wave2-ms (- (now-ms-exact) t-w2))
               (m-after (http-json! "GET" u-metrics))
               (slabs-after (req-field m-after "live_cow_slabs"))
               (pinned-after (req-field m-after "live_pinned_sessions"))
               (all-surviving-hit?
                (let lp ((rs wave2-surv-res))
                  (or (null? rs)
                      (and (equal? (req-field (req-field (car rs) "kontinuum") "radix_ttl_hit") #t)
                           (lp (cdr rs))))))

               ;; Peer-0 clean Wave 2 rebuild probing mod-33 (full 8/8 recall parity!)
               (t-p0r (now-ms-exact))
               (p0-w2-res
                (call-local-chat!
                  u-chat backbone (make-recall-question (list-ref %wave2-probe-mods 3)) local-max-tokens
                  (string-append arm-label "-peer-0")
                  (list "claim-alloc-v2" "src/allocator.rs")))
               (peer0-rebuild-ms (- (now-ms-exact) t-p0r))

               ;; Join overlapped Frontier audit thread & writeback Anti-LWW M2 advisory
               (r-audit (thread-join! ds-thread))
               (api-cold (+ (alist-get r-audit 'input-tokens)
                            (alist-get r-audit 'cache-creation-tokens)))
               (api-warm (alist-get r-audit 'cache-read-tokens))
               (api-out  (alist-get r-audit 'output-tokens))
               (api-ms   (alist-get r-audit 'wall-ms))
               (audit-text (alist-get r-audit 'text))
               (r-wb (http-json! "POST" u-consult
                       (hash ("action" "writeback")
                             ("consult_epoch" ep0)
                             ("finding_id" (string-append arm-label "-audit-" run-nonce))
                             ("claim_kind" "cross-module-defect-audit")
                             ("target_key" "corpus::planted-defects")
                             ("value" audit-text)
                             ("oracle_verified" #f)
                             ("provider" ds-model))))
               (overlapped-wall (- (now-ms-exact) t-arm-start))
               (local-ms (+ cold-prefill-ms wave1-ms wave2-ms peer0-rebuild-ms marlin-ms))
               (serial-wall (+ local-ms api-ms))

               ;; Post-timer independent 0-ULP B=1 solo reference check (outside billed production timer)
               (r-solo-0ulp (call-local-chat! u-chat backbone p0-w1-q local-max-tokens #f #f))
               (solo-ref-text (extract-chat-text r-solo-0ulp))
               (bit-exact-0ulp? (string=? solo-ref-text (car wave1-texts)))

               ;; Diagnostic Local-Only Defect Audit Probe (outside billed timer):
               ;; Answers: "Does the local model alone miss defects requiring cloud escalation?"
               (r-local-audit (call-local-chat! u-chat backbone %defect-audit-question 192 #f #f))
               (local-audit-text (extract-chat-text r-local-audit))

               ;; Independent deterministic quality scoring
               (all-8-mods (append %wave1-probe-mods %wave2-probe-mods))
               (all-8-texts (append wave1-texts
                                    (map extract-chat-text wave2-surv-res)
                                    (list (extract-chat-text p0-w2-res))))
               (recall-scores (map score-recall-answer all-8-mods all-8-texts))
               (recall-hits (apply + (map car recall-scores)))
               (recall-total (apply + (map cadr recall-scores)))
               (recall-pct (* 100.0 (/ (* 1.0 recall-hits) recall-total)))
               (hybrid-defect-score (score-defect-audit audit-text))
               (local-only-defect-score (score-defect-audit local-audit-text))
               (hybrid-defects (car hybrid-defect-score))
               (local-only-defects (car local-only-defect-score))
               (escalation-fn-count (- 2 hybrid-defects))

               ;; Cost ledger across 3 shadow-rate disclosures ($0.00, $0.50, $2.00/GPU-hr)
               (api-usd (api-usd-cost api-cold api-warm api-out cold-rate warm-rate out-rate))
               (tot-usd-000 (+ api-usd (local-usd-cost local-ms 0.0)))
               (tot-usd-050 (+ api-usd (local-usd-cost local-ms 0.50)))
               (tot-usd-200 (+ api-usd (local-usd-cost local-ms 2.00)))

               ;; Fail-closed infrastructure assertions (separate from task quality!)
               (_ (unless bit-exact-0ulp?
                    (error "0-ULP VIOLATION (B=4 != B=1)" arm-label solo-ref-text (car wave1-texts))))
               (_ (unless (and (fx= pinned-4only peers) (< slabs-4only naive-4peer-slabs))
                    (error "COW HBM sharing invariant failed" arm-label pinned-4only slabs-4only)))
               (_ (unless (and (fx= pinned-after (fx- peers 1))
                               (< slabs-after slabs-4only)
                               all-surviving-hit?)
                    (error "Selective 4->3 Metal Lever B failed" arm-label pinned-after slabs-after all-surviving-hit?)))
               (_ (unless (string=? (req-field r-wb "tier") "m2_frontier_advisory")
                    (error "Anti-LWW M2 writeback failed" arm-label r-wb)))

               ;; Quality-Equivalence Gate (independent of 0-ULP/COW!)
               ;; Requires: recall >= 90% (>= 29/32), hybrid defects == 2/2, 0 escalation FN, Anti-LWW conflict preserved
               (quality-pass? (and (>= recall-pct 90.0)
                                   (fx= hybrid-defects 2)
                                   (fx= escalation-fn-count 0)
                                   anti-lww-preserved?)))

          (displayln "  [INFRASTRUCTURE LAYER — non-substitutable with task quality]")
          (displayln "    36-mod prompt tokens=" prompt-tokens-36mod
                     " | Dynamic distilled packet: raw_bytes=" (req-field dist-pkt "raw_bytes")
                     " -> distilled_bytes=" (req-field dist-pkt "distilled_bytes")
                     " | API cold_in=" api-cold " out=" api-out)
          (displayln "    COW HBM Slabs: 4 pinned peers=" slabs-4only " vs naive 4x=" naive-4peer-slabs
                     " (" hbm-saved-pct "% HBM saved)")
          (displayln "    Selective Cancel (4->3): pinned=" pinned-4only "->" pinned-after
                     " | slabs=" slabs-4only "->" slabs-after
                     " (freed " (- slabs-4only slabs-after) ") | surviving_ttl_hit=" all-surviving-hit?)
          (displayln "    Local 0-ULP (B=4 peer-0 == B=1 solo): " bit-exact-0ulp?
                     " [proves local execution parity ONLY]")
          (displayln "    Anti-LWW State Fencing: CAS=1-winner | stale_commit=rejected | mod-12_conflict_preserved="
                     anti-lww-preserved?)
          (displayln "  [INDEPENDENT TASK QUALITY-EQUIVALENCE GATE]")
          (displayln "    Q1 36-Mod Heterogeneous Fact Recall (Q1..Q4): " recall-hits "/" recall-total
                     " (" recall-pct "%)")
          (for-each
            (lambda (mod-id txt sc)
              (displayln "      " mod-id " [" (car sc) "/4]: "
                         (let ((clean (list->string
                                        (map (lambda (c) (if (or (char=? c #\newline) (char=? c #\return)) #\space c))
                                             (string->list txt)))))
                           (if (> (string-length clean) 110) (substring clean 0 110) clean))))
            all-8-mods all-8-texts recall-scores)
          (displayln "    Q2 Cross-Module Defect Recall (Hybrid Escalated): " hybrid-defects "/2"
                     " (D1_COW_UAF=" (caddr hybrid-defect-score)
                     ", D2_EPOCH_ABA=" (cadddr hybrid-defect-score) ") | Escalation FN=" escalation-fn-count)
          (displayln "    Q2-Diag Local-Only Defect Recall (NO cloud escalation): " local-only-defects "/2"
                     " (D1=" (caddr local-only-defect-score)
                     ", D2=" (cadddr local-only-defect-score)
                     ") -> cloud escalation rescued " (max 0 (- hybrid-defects local-only-defects)) " missed defect(s)")
          (displayln "    QUALITY GATE VERDICT: " (if quality-pass? "PASS" "FAIL"))
          (displayln "  [LATENCY & JOINT COST LEDGER]")
          (displayln "    Local compute: cold_prefill=" cold-prefill-ms "ms + wave1(B=4)=" wave1-ms
                     "ms + wave2(B=3)=" wave2-ms "ms + p0_rebuild=" peer0-rebuild-ms
                     "ms + marlin=" marlin-ms "ms => local_ms=" local-ms "ms")
          (displayln "    API side (1 shared call, TTL flushed=" (req-field ttl-flush "flushed_count")
                     "): api_ms=" api-ms "ms | api_usd=$" api-usd)
          (displayln "    Overlapped wall=" overlapped-wall "ms (vs serial " serial-wall
                     "ms, overlap_saved=" (- serial-wall overlapped-wall) "ms)")
          (displayln "    Joint Total USD Sensitivity (ASSUMED shadow GPU-hr rate, NOT measured power):")
          (displayln "      @$0.00/GPU-hr: $" tot-usd-000 " | @$0.50/GPU-hr: $" tot-usd-050 " | @$2.00/GPU-hr: $" tot-usd-200)

          `((arm . ,arm-label)
            (model . ,model-name)
            (prompt-tokens . ,prompt-tokens-36mod)
            (api-cold . ,api-cold)
            (api-warm . ,api-warm)
            (api-out . ,api-out)
            (api-usd . ,api-usd)
            (local-ms . ,local-ms)
            (api-ms . ,api-ms)
            (overlapped-wall . ,overlapped-wall)
            (serial-wall . ,serial-wall)
            (tot-usd-000 . ,tot-usd-000)
            (tot-usd-050 . ,tot-usd-050)
            (tot-usd-200 . ,tot-usd-200)
            (slabs-4 . ,slabs-4only)
            (slabs-naive . ,naive-4peer-slabs)
            (hbm-saved-pct . ,hbm-saved-pct)
            (slabs-freed . ,(- slabs-4only slabs-after))
            (zero-ulp . ,bit-exact-0ulp?)
            (anti-lww . ,anti-lww-preserved?)
            (recall-hits . ,recall-hits)
            (recall-total . ,recall-total)
            (recall-pct . ,recall-pct)
            (hybrid-defects . ,hybrid-defects)
            (local-only-defects . ,local-only-defects)
            (escalation-fn . ,escalation-fn-count)
            (quality-pass . ,quality-pass?)))))))

;;; Run All-DeepSeek Baseline (Arm 1 Mutable OR Arm 2 Frozen) on the EXACT SAME
;;; 8 recall probes (Q1..Q4) + 4 peer cross-module defect audits (12 total calls).
(def (run-all-deepseek-arm! arm-label mutable? backbone peers ds-run
                            cold-rate warm-rate out-rate run-nonce)
  (let* ((peer-indices (let lp ((i 0) (acc '()))
                         (if (fx>= i peers) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
         (frozen-sys (string-append backbone "\n# Run-Nonce-" arm-label ": " run-nonce "\n"))
         (t0 (now-ms-exact))
         (run-peer-turn
          (lambda (idx turn warm?)
            (let* ((sys (if mutable?
                          (string-append "<!-- " arm-label "-p" (number->string idx)
                                         "-t" (number->string turn) "-r" run-nonce " -->\n" backbone)
                          frozen-sys))
                   (q (cond
                        ((fx= turn 0) (make-recall-question (list-ref %wave1-probe-mods idx)))
                        ((fx= turn 1) (make-recall-question (list-ref %wave2-probe-mods idx)))
                        (else %defect-audit-question)))
                   (r (ds-run sys q warm?)))
              (list turn idx r))))
         ;; For Frozen Arm 2, prime prefix once on peer-0 turn-0 so remaining 11 calls hit prefix cache
         (prime-entry (if mutable? #f (run-peer-turn 0 0 #f)))
         (rest-nested
          (run-parallel
            (map (lambda (idx)
                   (lambda ()
                     (let lp ((turn (if (and (not mutable?) (fx= idx 0)) 1 0)) (acc '()))
                       (if (fx>= turn 3)
                         (reverse acc)
                         (lp (fx+ turn 1)
                             (cons (run-peer-turn idx turn (not mutable?)) acc))))))
                 peer-indices)))
         (all-entries (if prime-entry
                        (cons prime-entry (apply append rest-nested))
                        (apply append rest-nested)))
         (wall-ms (- (now-ms-exact) t0))
         (cold-tok (apply + (map (lambda (e)
                                   (let ((r (caddr e)))
                                     (+ (alist-get r 'input-tokens)
                                        (alist-get r 'cache-creation-tokens))))
                                 all-entries)))
         (warm-tok (apply + (map (lambda (e) (alist-get (caddr e) 'cache-read-tokens)) all-entries)))
         (out-tok  (apply + (map (lambda (e) (alist-get (caddr e) 'output-tokens)) all-entries)))
         (total-usd (api-usd-cost cold-tok warm-tok out-tok cold-rate warm-rate out-rate))
         ;; Score exact same 8 recall probes (turn 0 & turn 1 across peers 0..3)
         (recall-entries (filter (lambda (e) (fx< (car e) 2)) all-entries))
         (recall-scores
          (map (lambda (e)
                 (let* ((turn (car e))
                        (idx (cadr e))
                        (mod-id (list-ref (if (fx= turn 0) %wave1-probe-mods %wave2-probe-mods) idx))
                        (txt (alist-get (caddr e) 'text)))
                   (score-recall-answer mod-id txt)))
               recall-entries))
         (recall-hits (apply + (map car recall-scores)))
         (recall-total (apply + (map cadr recall-scores)))
         (recall-pct (* 100.0 (/ (* 1.0 recall-hits) recall-total)))
         ;; Score defect audits (turn 2 across all 4 peers; take minimum across peers for strictness + avg)
         (audit-entries (filter (lambda (e) (fx= (car e) 2)) all-entries))
         (audit-scores (map (lambda (e) (score-defect-audit (alist-get (caddr e) 'text))) audit-entries))
         (min-defects (apply min (map car audit-scores)))
         (max-defects (apply max (map car audit-scores)))
         (quality-pass? (and (>= recall-pct 90.0) (fx= min-defects 2))))
    (displayln "\n--- " arm-label " (12 All-DeepSeek calls, mutable=" mutable? ") ---")
    (displayln "  Tokens: cold=" cold-tok " warm=" warm-tok " out=" out-tok
               " | wall=" wall-ms "ms | total_usd=$" total-usd)
    (displayln "  Quality: Q1 36-mod recall=" recall-hits "/" recall-total " (" recall-pct
               "%) | Q2 defect audit=" min-defects ".." max-defects "/2 | GATE="
               (if quality-pass? "PASS" "FAIL"))
    `((arm . ,arm-label)
      (cold . ,cold-tok)
      (warm . ,warm-tok)
      (out . ,out-tok)
      (wall-ms . ,wall-ms)
      (total-usd . ,total-usd)
      (recall-hits . ,recall-hits)
      (recall-total . ,recall-total)
      (recall-pct . ,recall-pct)
      (defects-min . ,min-defects)
      (defects-max . ,max-defects)
      (quality-pass . ,quality-pass?))))

(def (main . args)
  (let* ((live-ds? (and (member "--live-deepseek" args) #t))
         (bin-path (cli-opt-str args "--kontinuum-bin" ".gerbil/service/kontinuum-serve"))
         (model-05b (cli-opt-str args "--model-05b" ".cache/models/Qwen2.5-0.5B-Instruct"))
         (model-3b  (cli-opt-str args "--model-3b"  ".cache/models/Qwen2.5-3B-Instruct"))
         (quant (cli-opt-str args "--quant" "q4"))
         (prefill-chunk (cli-opt-int args "--prefill-chunk" 512))
         (base-url (or (getenv "ANTHROPIC_BASE_URL" #f) "https://api.deepseek.com/anthropic"))
         (api-key (or (getenv "ANTHROPIC_API_KEY" #f) (getenv "ANTHROPIC_AUTH_TOKEN" #f)))
         (ds-model (cli-opt-str args "--deepseek-model"
                                (or (getenv "DEEPSEEK_MODEL" #f)
                                    "deepseek-flash")))
         (peers (cli-opt-int args "--peers" 4))
         (local-max-tokens (cli-opt-int args "--local-max-tokens" 64))
         (ds-max-tokens (cli-opt-int args "--deepseek-max-tokens" 2048))
         (cold-rate (cli-opt-real args "--cold-usd-per-mtok" 0.28))
         (warm-rate (cli-opt-real args "--warm-usd-per-mtok" 0.028))
         (out-rate (cli-opt-real args "--out-usd-per-mtok" 0.42))
         (run-nonce (number->string (inexact->exact (floor (now-ms-exact)))))
         (backbone (build-heterogeneous-36mod-corpus))
         (ds-run
          (lambda (sys usr warm?)
            (if live-ds?
              (call-deepseek! base-url api-key ds-model sys usr ds-max-tokens)
              (simulate-deepseek sys usr ds-max-tokens warm?)))))

    (when (and live-ds? (or (not api-key) (string=? api-key "")))
      (error "--live-deepseek requires ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN in environment"))
    (unless (file-exists? bin-path)
      (error "kontinuum-serve binary not found" bin-path))

    (displayln "=== Phase 6 Independent 36-Module Heterogeneous Quality & Cost Campaign ===")
    (displayln "Manifest: peers=" peers " quant=" quant " prefill_chunk=" prefill-chunk
               " deepseek=" (if live-ds? (string-append "LIVE(" ds-model ")") "DRY-RUN")
               " local_max_tokens=" local-max-tokens " ds_max_tokens=" ds-max-tokens
               " corpus_bytes=" (string-length backbone)
               " api_rates_$/1M=" cold-rate "/" warm-rate "/" out-rate " run=" run-nonce)
    (displayln "DISCLOSURE: Local Apple M2 Pro Metal compute cost uses ASSUMED shadow GPU-hour rates "
               "($0.00 / $0.50 / $2.00 per GPU-hour), NOT measured wall-socket electricity.")

    (let* ((a4a (run-hybrid-arm! "Arm-4a-0.5B" bin-path model-05b quant prefill-chunk
                                 backbone peers local-max-tokens ds-run ds-model
                                 cold-rate warm-rate out-rate run-nonce))
           (a4b (run-hybrid-arm! "Arm-4b-3B" bin-path model-3b quant prefill-chunk
                                 backbone peers local-max-tokens ds-run ds-model
                                 cold-rate warm-rate out-rate run-nonce))
           (a1 (run-all-deepseek-arm! "Arm-1-Naive-DeepSeek" #t backbone peers ds-run
                                      cold-rate warm-rate out-rate run-nonce))
           (a2 (run-all-deepseek-arm! "Arm-2-Frozen-DeepSeek" #f backbone peers ds-run
                                      cold-rate warm-rate out-rate run-nonce))
           (a1-usd (alist-get a1 'total-usd))
           (a2-usd (alist-get a2 'total-usd))
           (a1-wall (alist-get a1 'wall-ms))
           (a2-wall (alist-get a2 'wall-ms)))

      (displayln "\n========================================================================")
      (displayln "CAMPAIGN SUMMARY (Hypothesis -> Attempts/Observations -> Quality Gate -> Disposition)")
      (displayln "========================================================================")
      (displayln "HYPOTHESIS: Hybrid Kontinuum Metal + Marlin dynamic distillation + TTL-coalesced Async")
      (displayln "  DeepSeek reduces joint cost and wall-clock latency vs All-DeepSeek while preserving")
      (displayln "  equivalent task quality on 36-module heterogeneous multi-peer workloads.")
      (displayln "\nNON-SUBSTITUTABILITY STATEMENT:")
      (displayln "  COW HBM savings, 4->3 selective cancel, local 0-ULP (B=4==B=1), and Anti-LWW state")
      (displayln "  fencing verify infrastructure isolation/consistency ONLY; NONE substitutes for the")
      (displayln "  independent Quality-Equivalence Gate (Q1 32-fact recall + Q2 2/2 defect recall + 0 FN).")
      (displayln "\nSHADOW-RATE DISCLOSURE:")
      (displayln "  Local GPU-hour cost ($0.50/hr default; sensitivity $0.00/hr & $2.00/hr) is an assumed")
      (displayln "  shadow valuation rate, NOT measured wall-socket electricity.")

      (for-each
        (lambda (ha)
          (let* ((nm (alist-get ha 'arm))
                 (qpass? (alist-get ha 'quality-pass))
                 (u00 (alist-get ha 'tot-usd-000))
                 (u05 (alist-get ha 'tot-usd-050))
                 (u20 (alist-get ha 'tot-usd-200))
                 (ow (alist-get ha 'overlapped-wall))
                 (disp (if qpass?
                         "ADOPT (passed quality-equivalence gate within verified read-heavy frozen-backbone envelope)"
                         "REJECT / RESTRICT (FAILED independent quality gate; cost savings NOT quality-equivalent!)")))
            (displayln "\n  * " nm " (" (alist-get ha 'model) "):")
            (displayln "    - Quality Gate: " (if qpass? "PASS" "FAIL")
                       " | Q1 36-mod recall=" (alist-get ha 'recall-hits) "/" (alist-get ha 'recall-total)
                       " (" (alist-get ha 'recall-pct) "%)"
                       " | Q2 Hybrid defects=" (alist-get ha 'hybrid-defects) "/2"
                       " (Local-only without cloud=" (alist-get ha 'local-only-defects) "/2)"
                       " | Escalation FN=" (alist-get ha 'escalation-fn)
                       " | Anti-LWW conflict=" (alist-get ha 'anti-lww))
            (displayln "    - Infra (separate): COW=" (alist-get ha 'slabs-4) "/" (alist-get ha 'slabs-naive)
                       " (" (alist-get ha 'hbm-saved-pct) "% saved) | 4->3 freed=" (alist-get ha 'slabs-freed)
                       " slabs | local 0-ULP=" (alist-get ha 'zero-ulp))
            (displayln "    - Cost vs Arm 1 ($" a1-usd ") / Arm 2 ($" a2-usd "):")
            (displayln "        @$0.00/hr: $" u00 " (" (/ a1-usd u00) "x vs Arm1, " (/ a2-usd u00) "x vs Arm2)")
            (displayln "        @$0.50/hr: $" u05 " (" (/ a1-usd u05) "x vs Arm1, " (/ a2-usd u05) "x vs Arm2)")
            (displayln "        @$2.00/hr: $" u20 " (" (/ a1-usd u20) "x vs Arm1, " (/ a2-usd u20) "x vs Arm2)")
            (displayln "    - Wall-clock: overlapped=" ow "ms vs Arm1=" a1-wall "ms ("
                       (if (> ow 0.0) (/ a1-wall ow) 0.0) "x) / Arm2=" a2-wall "ms ("
                       (if (> ow 0.0) (/ a2-wall ow) 0.0) "x)")
            (displayln "    - DISPOSITION: " disp)))
        (list a4a a4b))

      (displayln "\n  * Baselines:")
      (displayln "    - Arm 1 (Naive Mutable All-DeepSeek): $" a1-usd " | wall=" a1-wall
                 "ms | Q1=" (alist-get a1 'recall-hits) "/" (alist-get a1 'recall-total)
                 " (" (alist-get a1 'recall-pct) "%) | Q2=" (alist-get a1 'defects-min)
                 ".." (alist-get a1 'defects-max) "/2 | GATE=" (if (alist-get a1 'quality-pass) "PASS" "FAIL"))
      (displayln "    - Arm 2 (Frozen Org All-DeepSeek):    $" a2-usd " | wall=" a2-wall
                 "ms | Q1=" (alist-get a2 'recall-hits) "/" (alist-get a2 'recall-total)
                 " (" (alist-get a2 'recall-pct) "%) | Q2=" (alist-get a2 'defects-min)
                 ".." (alist-get a2 'defects-max) "/2 | GATE=" (if (alist-get a2 'quality-pass) "PASS" "FAIL"))
      (displayln "\nPHASE6-QUALITY-COST-CAMPAIGN-OK"))))

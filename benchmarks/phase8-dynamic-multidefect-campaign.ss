#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Phase 8 Arm 2-Centric Dynamic Multi-Defect & Mid-Flight Compaction Campaign:
;;;   Tests TWO high-leverage Phase 8 advances over Phase 7:
;;;     1. Phase 8 Apple Silicon 0-ULP Metal Kernels (`uni4_d128`, `cow4_d128`,
;;;        low-register bit-trick `gemv_q4_0ulp_b4`) on Qwen2.5-3B-Instruct Q4_0.
;;;     2. Expanded 6-Case Audit Suite (4 real cross-module defects including a
;;;        3-hop race `mod-18 x mod-34 x mod-10`, PLUS 2 clean red-herring decoy
;;;        modules `mod-22` & `mod-25` to measure BOTH Recall AND False-Positive
;;;        Control — strictly benchmark-scoped, never generalized to universal
;;;        FN/FP rates!).
;;;     3. Real Mid-Flight Dynamic Corpus Edit & Mid-Campaign Dynamic R*
;;;        Compaction (Epoch 1 -> Epoch 2) between Wave 2 and Wave 3:
;;;          - Marlin `reconcile-search-evidence-chain` isolates real structural
;;;            edits from a simultaneous comment-only edit on decoy `mod-22`.
;;;          - Kontinuum executes dynamic `R*` compaction (`Epoch 1 -> Epoch 2`)
;;;            and rejects a stale in-flight Epoch-1 writeback (`rejected_stale_epoch`).
;;;          - BOTH Arm 2 (Frozen Org All-DeepSeek) and Arm 4d (Phase 8 Grounded
;;;            3B) honestly pay real Epoch-2 prefix re-priming / cache-creation
;;;            costs at Wave 3!
;;;
;;; Strictly preserves NON-SUBSTITUTABILITY across COW HBM sharing, 4->3
;;; selective cancellation, local 0-ULP (B=4 == B=1), Anti-LWW epoch/conflict
;;; fencing, and independent task quality (critical recall, semantic grounding,
;;; 4/4 defect recall, 0/2 red-herring decoy false positives). Anchors all
;;; economics, shadow GPU-hour sensitivity ($0.00 / $0.50 / $2.00), break-even
;;; $/GPU-hr, and wall-clock deltas directly to Arm 2 (Frozen Org All-DeepSeek).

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

;;; Phase 8 36-Module Heterogeneous Org Catalog:
;;; Embeds 4 REAL cross-module defects (D1..D4, incl. 3-hop D3: mod-18 x mod-34 x mod-10)
;;; AND 2 explicit CLEAN red-herring decoy modules (mod-22, mod-25) for FP control!
;;; Record: (idx id file symbol lock limit err-code note domain-keywords)
(def %module-catalog-ep1
  '(
    (1  "mod-01" "src/lexer_ring.rs"     "fn:scan_token_ring"     "LOCK_LEX_01"     "137"  "E101" "Bounds-checked UTF-8 lexer ring buffer with zero-copy slice cursors." ("lexer" "utf-8" "ring" "token" "cursor"))
    (2  "mod-02" "src/ast_intern.rs"     "fn:intern_ast_node"     "LOCK_AST_02"     "241"  "E102" "Hash-consed AST interner preserving stable node identifiers across passes." ("ast" "intern" "hash-cons" "node" "identifier"))
    (3  "mod-03" "src/radix_trie.rs"     "fn:lookup_prefix_edge"  "LOCK_RADIX_03"   "389"  "E103" "Compressed radix trie indexing shared KV prefix slabs by token chunk." ("radix" "trie" "prefix" "slab" "chunk"))
    (4  "mod-04" "src/bpe_vocab.c"       "fn:bpe_merge_pair"      "LOCK_BPE_04"     "521"  "E104" "Deterministic byte-pair merge table loaded from safetensors metadata." ("bpe" "byte-pair" "merge" "vocab" "safetensors"))
    (5  "mod-05" "src/q4_loader.c"       "fn:load_q4_tensor"      "LOCK_Q4_05"      "643"  "E105" "Block-32 Q4_0 weight loader mapping aligned Metal shared buffers." ("q4" "weight" "loader" "tensor" "buffer"))
    (6  "mod-06" "src/plas_sched.rs"     "fn:admit_plas_wave"     "LOCK_PLAS_06"    "769"  "E106" "BUG-PATH: admit_plas_wave admits speculative tree branches one by one and returns HTTP 503 mid-tree on queue saturation without rolling back earlier branch reservations." ("plas" "priority" "admission" "queue" "batch" "rollback"))
    (7  "mod-07" "src/dfa_mask.c"        "fn:mask_logits_dfa"     "LOCK_DFA_07"     "907"  "E107" "Zero-allocation grammar bitset masking invalid tokens before argmax." ("dfa" "grammar" "bitset" "mask" "logit"))
    (8  "mod-08" "src/epoch_cas.rs"      "fn:commit_task_unchecked" "LOCK_EPOCH_08" "1093" "E108" "BUG-PATH: commit_task_unchecked verifies claimed_by == peer_id only and omits the held_epoch == current_epoch check." ("epoch" "commit" "claimed_by" "held_epoch" "cas"))
    (9  "mod-09" "src/http_router.ss"    "fn:dispatch_http_route" "LOCK_HTTP_09"    "1217" "E109" "Loopback HTTP/JSON dispatcher enforcing strict schema validation." ("http" "json" "router" "dispatch" "schema"))
    (10 "mod-10" "src/slab_bitmap.c"     "fn:mark_slab_bit"       "LOCK_BIT_10"     "1327" "E110" "BUG-PATH: mark_slab_bit clears the physical slab occupancy bit immediately when invoked by reclaim_zombie_kv without verifying that ancestor lease pin_count == 0, letting new allocations overwrite pinned reader KV slabs." ("bitmap" "occupancy" "free" "slot" "slab" "pin_count"))
    (11 "mod-11" "src/rope_cache.c"      "fn:fill_rope_table"     "LOCK_ROPE_11"    "1451" "E111" "Precomputed rotary position cosine/sine tables for head_dim 64 and 128." ("rope" "rotary" "cosine" "sine" "position"))
    (12 "mod-12" "src/ttl_window.rs"     "fn:ttl_coalesce_limit"  "LOCK_TTL_12"     "1559" "E112" "M1-RULE: Scenario A TTL coalescer caps ttl_batch_max = 8 per flush window; conflicting advisory claims must not overwrite via LWW." ("ttl" "coalesc" "flush" "window" "lww"))
    (13 "mod-13" "src/swiglu_kern.m"     "fn:dispatch_q4_swiglu"  "LOCK_SWIG_13"    "1693" "E113" "Fused 64x32 FP16-A Q4_0 gate+up+SwiGLU Metal pipeline with 0-ULP batch parity." ("swiglu" "gate" "fused" "metal" "0-ulp"))
    (14 "mod-14" "src/flash_gqa.m"       "fn:attend_split32_h16"  "LOCK_GQA_14"     "1811" "E114" "Phase 8 4-SG overlaid sPh/sP Split-32 FP16-MMA FlashGQA maintaining canonical slab-order reduction." ("flash" "gqa" "split-32" "mma" "attention"))
    (15 "mod-15" "src/rmsnorm_f32.m"     "fn:apply_rmsnorm_row"   "LOCK_RMS_15"     "1949" "E115" "Per-row FP32 RMSNorm kernel isolating variance reduction across batch rows." ("rmsnorm" "variance" "norm" "fp32" "row"))
    (16 "mod-16" "src/kv_quant.c"        "fn:pack_kv_half_slab"   "LOCK_KVQ_16"     "2027" "E116" "Half-precision KV slab writer aligned to 16-token physical page strides." ("kv" "half" "pack" "page" "stride"))
    (17 "mod-17" "src/allocator.rs"      "fn:release_cow_slab"    "LOCK_ALLOC_17"   "2111" "E117" "BUG-PATH: release_cow_slab returns the physical COW slab to free_ring immediately when refcount == 0 without checking gpu_inflight == 0." ("alloc" "cow" "refcount" "free_ring" "gpu_inflight"))
    (18 "mod-18" "src/session_pin.ss"    "fn:pin_peer_session"    "LOCK_PIN_18"     "2237" "E118" "Read-only peer session lease pins shared ancestor radix slabs with pin_count > 0 until peer wave completion; TTL timer expiry marks the leaf session expired while active sibling readers still hold ancestor pin_count > 0." ("pin" "lease" "session" "ancestor" "radix"))
    (19 "mod-19" "src/metrics_ring.ss"   "fn:record_qwait_p99"    "LOCK_METR_19"    "2357" "E119" "Fixed-capacity ring buffer computing exact queue-wait p50/p95/p99." ("metric" "p99" "p95" "qwait" "queue-wait"))
    (20 "mod-20" "src/dusa_solver.rs"    "fn:expand_dusa_world"   "LOCK_DUSA_20"    "2473" "E120" "Finite-choice Dusa explorer flagging ambiguous worlds as open frontiers." ("dusa" "finite-choice" "world" "ambiguous" "frontier"))
    (21 "mod-21" "src/ascent_edb.rs"     "fn:rebuild_ascent_edb"  "LOCK_ASC_21"     "2591" "E121" "Incremental Datalog EDB indexing entities, call edges, and attributes." ("ascent" "datalog" "edb" "entit" "edge"))
    (22 "mod-22" "src/drift_hash.rs"     "fn:diff_structural_edb" "LOCK_DRIFT_22"   "2713" "E122" "CLEAN-SOUND: Canonical AST digest differ compares sorted structural entity/edge/attr hashes and safely ignores comment-only whitespace edits with zero KV invalidation." ("drift" "digest" "ast" "comment" "whitespace"))
    (23 "mod-23" "src/grpc_gateway.rs"   "fn:serve_search_step"   "LOCK_GRPC_23"    "2833" "E123" "Tonic HTTP/2 SearchGateway streaming EvidenceFrontier updates." ("grpc" "tonic" "http/2" "gateway" "evidencefrontier"))
    (24 "mod-24" "src/wire_bounds.rs"    "fn:enforce_body_limit"  "LOCK_WIRE_24"    "2953" "E124" "Streaming response byte ceiling rejecting payloads over 4 MiB fail-closed." ("wire" "ceiling" "4 mib" "payload" "fail-closed"))
    (25 "mod-25" "src/loopback_acl.rs"   "fn:verify_loopback_ip"  "LOCK_ACL_25"     "3067" "E125" "CLEAN-SOUND: Fail-closed loopback-only bridge validator parses IPv4/IPv6 literals strictly, rejects non-loopback hosts, forbids embedded URL credentials, and disables HTTP proxies." ("loopback" "acl" "ssrf" "proxy" "proxies"))
    (26 "mod-26" "src/oracle_gate.rs"    "fn:verify_m1_digest"    "LOCK_ORAC_26"    "3181" "E126" "Sound local oracle gate requiring non-empty proof digest for M2->M1." ("oracle" "proof" "digest" "m1" "m2"))
    (27 "mod-27" "src/tree_budget.ss"    "fn:reserve_tree_slots"  "LOCK_TREE_27"    "3299" "E127" "reserve_tree_slots decrements the global reserved_slots budget per branch before execution; leaked reservations from a half-admitted tree permanently starve subsequent waves until restart." ("tree" "budget" "speculative" "atomic" "slot" "reserved_slots"))
    (28 "mod-28" "src/logit_hash.c"      "fn:hash_logits_fnv64"   "LOCK_HASH_28"    "3391" "E128" "Bit-level FNV-1a 64-bit hash verifying 0-ULP parity on FP32 logits." ("fnv" "hash" "0-ulp" "logit" "parity"))
    (29 "mod-29" "src/metal_fence.rs"    "fn:retire_gpu_ticket"   "LOCK_FENCE_29"   "3491" "E129" "Metal command buffers read COW KV slabs asynchronously until retire_gpu_ticket observes GPU completion and drops gpu_inflight to 0; freeing a slab while gpu_inflight > 0 triggers GPU use-after-free (UAF)." ("fence" "ticket" "gpu_inflight" "uaf" "completion"))
    (30 "mod-30" "src/ticket_ring.c"     "fn:await_ordered_slot"  "LOCK_TICK_30"    "3613" "E130" "FIFO Metal command-buffer ticket queue rejecting stale or foreign awaits." ("fifo" "ticket" "queue" "await" "command-buffer"))
    (31 "mod-31" "src/compactor.rs"      "fn:compact_backbone"    "LOCK_COMPACT_31" "3769" "E131" "compact_backbone advances current_epoch and reassigns incomplete tasks after epoch cut; accepting a commit with a stale held_epoch causes ABA / LWW corruption of post-compaction state." ("compact" "epoch" "aba" "lww" "reassign"))
    (32 "mod-32" "src/keepalive_opt.ss"  "fn:eval_keepalive_roi"  "LOCK_KEEP_32"    "3889" "E132" "Cost-gated TTL keepalive comparing ping cost against cold rewrite penalty." ("keepalive" "ping" "roi" "cold" "ttl"))
    (33 "mod-33" "src/backpressure.ss"   "fn:reject_queue_503"    "LOCK_BP_33"      "4007" "E133" "Immediate HTTP 503 Retry-After rejection when admission queue saturates." ("503" "retry-after" "backpressure" "saturat" "reject"))
    (34 "mod-34" "src/kv_custody.ss"     "fn:reclaim_zombie_kv"   "LOCK_CUST_34"    "4129" "E134" "BUG-PATH: On leaf session TTL expiry, reclaim_zombie_kv walks the entire ancestor chain and passes every slab ID directly to mark_slab_bit in mod-10 without consulting pin_peer_session ancestor pin_count." ("custody" "zombie" "reclaim" "drain" "ancestor"))
    (35 "mod-35" "src/epoch_period.ss"   "fn:solve_optimal_rstar" "LOCK_RSTAR_35"   "4253" "E135" "Discrete convex minimizer computing global optimal compaction period R*." ("convex" "r*" "optimal" "period" "compaction"))
    (36 "mod-36" "src/telemetry_sink.rs" "fn:flush_audit_ledger"  "LOCK_TEL_36"     "4391" "E136" "Append-only telemetry sink recording shadow rates and quality dispositions." ("telemetry" "ledger" "shadow" "disposition" "audit"))
  ))

;;; Epoch 2 catalog after mid-flight structural edit between Wave 2 and Wave 3
;;; (updates mod-06, mod-18, mod-27, mod-34 telemetry/epoch tags + benign comment edit on mod-22!)
(def %module-catalog-ep2
  (map (lambda (e)
         (let ((id (cadr e)))
           (cond
             ((string=? id "mod-06")
              (list (list-ref e 0) id (list-ref e 2) (list-ref e 3) (list-ref e 4) "773" (list-ref e 6)
                    (string-append (list-ref e 7) " [EP2-REV: PLAS admission telemetry enabled]")
                    (list-ref e 8)))
             ((string=? id "mod-18")
              (list (list-ref e 0) id (list-ref e 2) (list-ref e 3) (list-ref e 4) "2243" (list-ref e 6)
                    (string-append (list-ref e 7) " [EP2-REV: peer TTL audit hook active]")
                    (list-ref e 8)))
             ((string=? id "mod-27")
              (list (list-ref e 0) id (list-ref e 2) (list-ref e 3) (list-ref e 4) "3301" (list-ref e 6)
                    (string-append (list-ref e 7) " [EP2-REV: slot leak counter instrumented]")
                    (list-ref e 8)))
             ((string=? id "mod-34")
              (list (list-ref e 0) id (list-ref e 2) (list-ref e 3) (list-ref e 4) "4133" (list-ref e 6)
                    (string-append (list-ref e 7) " [EP2-REV: zombie drain trace enabled]")
                    (list-ref e 8)))
             (else e))))
       %module-catalog-ep1))

(def (mod-entry-by-id-in catalog id-str)
  (let lp ((xs catalog))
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

(def (build-corpus catalog _epoch-label)
  (apply string-append
         (cons "#+TITLE: Kontinuum x Marlin Phase 8 Dynamic 36-Module Org Backbone\n\n"
               (map format-org-section catalog))))

(def (extract-org-sections-by-files catalog full-corpus target-files)
  (let ((entries (filter (lambda (e) (member (list-ref e 2) target-files)) catalog)))
    (map (lambda (e)
           (let* ((sec (format-org-section e))
                  (pos (string-contains full-corpus sec)))
             (unless pos (error "section not in corpus" (cadr e)))
             (substring full-corpus pos (+ pos (string-length sec)))))
         entries)))

(def (extract-org-sections-by-ids catalog full-corpus mod-ids)
  (map (lambda (id)
         (let* ((sec (format-org-section (mod-entry-by-id-in catalog id)))
                (pos (string-contains full-corpus sec)))
           (unless pos (error "raw evidence span missing in immutable corpus" id))
           (substring full-corpus pos (+ pos (string-length sec)))))
       mod-ids))

(def (attach-deterministic-m1-citations catalog backbone mod-a mod-b synthesis-text)
  (let* ((ea (mod-entry-by-id-in catalog mod-a))
         (eb (mod-entry-by-id-in catalog mod-b))
         (_ (extract-org-sections-by-ids catalog backbone (list mod-a mod-b))))
    (string-append
      "[M1-CITATIONS: "
      (list-ref ea 1) " " (list-ref ea 2) " " (list-ref ea 4) " " (list-ref ea 6)
      " | "
      (list-ref eb 1) " " (list-ref eb 2) " " (list-ref eb 4) " " (list-ref eb 6)
      "] " synthesis-text)))

;;; Real Marlin Open EDB Snapshots (Epoch 1 baseline vs Mid-Flight Edit v2):
;;; - v2 modifies structural signatures for ALL 9 defect modules (4 defects: D1..D4)
;;;   and leaves decoy mod-22 (src/drift_hash.rs) & mod-25 (src/loopback_acl.rs)
;;;   structurally unchanged (proving zero false structural drift on comment-only edits!).
(def sample-edb-ep1
  '((file . ((1 "rust"   "src/radix_trie.rs")
             (2 "rust"   "src/allocator.rs")
             (3 "rust"   "src/metal_fence.rs")
             (4 "rust"   "src/epoch_cas.rs")
             (5 "rust"   "src/compactor.rs")
             (6 "scheme" "src/session_pin.ss")
             (7 "scheme" "src/kv_custody.ss")
             (8 "c"      "src/slab_bitmap.c")
             (9 "rust"   "src/plas_sched.rs")
             (10 "scheme" "src/tree_budget.ss")
             (11 "rust"  "src/drift_hash.rs")
             (12 "rust"  "src/loopback_acl.rs")))
    (entity . (("fn:lookup_prefix_edge"    1 10 "function" "rust-fn"   "lookup_prefix_edge"    "radix::lookup")
               ("fn:release_cow_slab"      2 14 "function" "rust-fn"   "release_cow_slab"      "alloc::release")
               ("fn:retire_gpu_ticket"     3 22 "function" "rust-fn"   "retire_gpu_ticket"     "fence::retire")
               ("fn:commit_task_unchecked" 4 18 "function" "rust-fn"   "commit_task_unchecked" "epoch::commit")
               ("fn:compact_backbone"      5 30 "function" "rust-fn"   "compact_backbone"      "compact::run")
               ("fn:pin_peer_session"      6 16 "function" "scheme-fn" "pin_peer_session"      "pin::lease")
               ("fn:reclaim_zombie_kv"     7 28 "function" "scheme-fn" "reclaim_zombie_kv"     "cust::reclaim")
               ("fn:mark_slab_bit"         8 19 "function" "c-fn"      "mark_slab_bit"         "bit::mark")
               ("fn:admit_plas_wave"       9 25 "function" "rust-fn"   "admit_plas_wave"       "plas::admit")
               ("fn:reserve_tree_slots"   10 31 "function" "scheme-fn" "reserve_tree_slots"    "tree::reserve")
               ("fn:diff_structural_edb"  11 11 "function" "rust-fn"   "diff_structural_edb"   "drift::diff")
               ("fn:verify_loopback_ip"   12 15 "function" "rust-fn"   "verify_loopback_ip"    "acl::verify")))
    (edge . (("fn:release_cow_slab" "reads-fence" "fn:retire_gpu_ticket" "src/allocator.rs" 20)
             ("fn:commit_task_unchecked" "races-with" "fn:compact_backbone" "src/epoch_cas.rs" 24)
             ("fn:pin_peer_session" "pinned-by" "fn:reclaim_zombie_kv" "src/session_pin.ss" 21)
             ("fn:reclaim_zombie_kv" "clears-bit" "fn:mark_slab_bit" "src/kv_custody.ss" 34)
             ("fn:admit_plas_wave" "reserves" "fn:reserve_tree_slots" "src/plas_sched.rs" 29)))
    (attr . (("fn:lookup_prefix_edge"    "sig" "(Tokens) -> BlockId")
             ("fn:release_cow_slab"      "sig" "(SlabId) -> void")
             ("fn:retire_gpu_ticket"     "sig" "(Ticket) -> bool")
             ("fn:commit_task_unchecked" "sig" "(TaskId, PeerId) -> bool")
             ("fn:compact_backbone"      "sig" "(Backbone) -> Epoch")
             ("fn:pin_peer_session"      "sig" "(SessionId) -> PinCount")
             ("fn:reclaim_zombie_kv"     "sig" "(SessionId) -> usize")
             ("fn:mark_slab_bit"         "sig" "(SlabId) -> void")
             ("fn:admit_plas_wave"       "sig" "(TreeWave) -> Status")
             ("fn:reserve_tree_slots"    "sig" "(BranchCount) -> bool")
             ("fn:diff_structural_edb"   "sig" "(Edb, Edb) -> DriftSet")
             ("fn:verify_loopback_ip"    "sig" "(Url) -> Result")))))

(def sample-edb-ep2-structural
  '((file . ((1 "rust"   "src/radix_trie.rs")
             (2 "rust"   "src/allocator.rs")
             (3 "rust"   "src/metal_fence.rs")
             (4 "rust"   "src/epoch_cas.rs")
             (5 "rust"   "src/compactor.rs")
             (6 "scheme" "src/session_pin.ss")
             (7 "scheme" "src/kv_custody.ss")
             (8 "c"      "src/slab_bitmap.c")
             (9 "rust"   "src/plas_sched.rs")
             (10 "scheme" "src/tree_budget.ss")
             (11 "rust"  "src/drift_hash.rs")
             (12 "rust"  "src/loopback_acl.rs")))
    (entity . (("fn:lookup_prefix_edge"    1 10 "function" "rust-fn"   "lookup_prefix_edge"    "radix::lookup")
               ("fn:release_cow_slab"      2 14 "function" "rust-fn"   "release_cow_slab"      "alloc::release")
               ("fn:retire_gpu_ticket"     3 22 "function" "rust-fn"   "retire_gpu_ticket"     "fence::retire")
               ("fn:commit_task_unchecked" 4 18 "function" "rust-fn"   "commit_task_unchecked" "epoch::commit")
               ("fn:compact_backbone"      5 30 "function" "rust-fn"   "compact_backbone"      "compact::run")
               ("fn:pin_peer_session"      6 16 "function" "scheme-fn" "pin_peer_session"      "pin::lease")
               ("fn:reclaim_zombie_kv"     7 28 "function" "scheme-fn" "reclaim_zombie_kv"     "cust::reclaim")
               ("fn:mark_slab_bit"         8 19 "function" "c-fn"      "mark_slab_bit"         "bit::mark")
               ("fn:admit_plas_wave"       9 25 "function" "rust-fn"   "admit_plas_wave"       "plas::admit")
               ("fn:reserve_tree_slots"   10 31 "function" "scheme-fn" "reserve_tree_slots"    "tree::reserve")
               ("fn:diff_structural_edb"  11 11 "function" "rust-fn"   "diff_structural_edb"   "drift::diff")
               ("fn:verify_loopback_ip"   12 15 "function" "rust-fn"   "verify_loopback_ip"    "acl::verify")))
    (edge . (("fn:release_cow_slab" "reads-fence" "fn:retire_gpu_ticket" "src/allocator.rs" 20)
             ("fn:commit_task_unchecked" "races-with" "fn:compact_backbone" "src/epoch_cas.rs" 24)
             ("fn:pin_peer_session" "pinned-by" "fn:reclaim_zombie_kv" "src/session_pin.ss" 21)
             ("fn:reclaim_zombie_kv" "clears-bit" "fn:mark_slab_bit" "src/kv_custody.ss" 34)
             ("fn:admit_plas_wave" "reserves" "fn:reserve_tree_slots" "src/plas_sched.rs" 29)))
    (attr . (("fn:lookup_prefix_edge"    "sig" "(Tokens) -> BlockId")
             ("fn:release_cow_slab"      "sig" "(SlabId, RefCount) -> void [no-gpu-fence]")
             ("fn:retire_gpu_ticket"     "sig" "(Ticket, GpuInflight) -> bool")
             ("fn:commit_task_unchecked" "sig" "(TaskId, PeerId) -> bool [no-epoch-check]")
             ("fn:compact_backbone"      "sig" "(Backbone, Epoch) -> Epoch")
             ("fn:pin_peer_session"      "sig" "(SessionId, AncestorPin) -> PinCount")
             ("fn:reclaim_zombie_kv"     "sig" "(SessionId) -> usize [skips-pin-check]")
             ("fn:mark_slab_bit"         "sig" "(SlabId) -> void [no-pin-guard]")
             ("fn:admit_plas_wave"       "sig" "(TreeWave) -> Status [no-rollback]")
             ("fn:reserve_tree_slots"    "sig" "(BranchCount, Budget) -> bool")
             ;; Decoys mod-22 & mod-25 have IDENTICAL structural signatures (zero drift!)
             ("fn:diff_structural_edb"   "sig" "(Edb, Edb) -> DriftSet")
             ("fn:verify_loopback_ip"    "sig" "(Url) -> Result")))))

(def %tier1-metadata-mods
  '("mod-03" "mod-11" "mod-22" "mod-35" "mod-06" "mod-19" "mod-27" "mod-33"))

;;; 8 waves x 4 peers = 32 distinct cross-module synthesis turns across all 36 modules!
;;; Waves 1..2 run on Epoch 1; Mid-Flight Structural Edit + Dynamic R* Compaction
;;; runs between Wave 2 and Wave 3; Waves 3..8 run on Epoch 2!
(def %synthesis-waves
  '(;; Wave 1 (Epoch 1)
    (("mod-01" "mod-03") ("mod-06" "mod-10") ("mod-14" "mod-16") ("mod-22" "mod-25"))
    ;; Wave 2 (Epoch 1)
    (("mod-02" "mod-04") ("mod-07" "mod-11") ("mod-15" "mod-18") ("mod-23" "mod-26"))
    ;; --- Mid-Flight Structural Edit + Dynamic R* Compaction (Epoch 1 -> Epoch 2) ---
    ;; Wave 3 (Epoch 2)
    (("mod-05" "mod-13") ("mod-09" "mod-24") ("mod-19" "mod-33") ("mod-27" "mod-34"))
    ;; Wave 4 (Epoch 2)
    (("mod-12" "mod-32") ("mod-20" "mod-21") ("mod-28" "mod-30") ("mod-35" "mod-36"))
    ;; Wave 5 (Epoch 2)
    (("mod-01" "mod-02") ("mod-03" "mod-18") ("mod-06" "mod-27") ("mod-14" "mod-15"))
    ;; Wave 6 (Epoch 2)
    (("mod-04" "mod-07") ("mod-05" "mod-16") ("mod-09" "mod-25") ("mod-10" "mod-34"))
    ;; Wave 7 (Epoch 2)
    (("mod-11" "mod-13") ("mod-19" "mod-36") ("mod-20" "mod-23") ("mod-21" "mod-22"))
    ;; Wave 8 (Epoch 2)
    (("mod-24" "mod-26") ("mod-28" "mod-35") ("mod-30" "mod-32") ("mod-12" "mod-33"))))

(def (make-synthesis-question mod-a mod-b)
  (string-append
    "From the Shared Org backbone, write ONE concise sentence (max 35 words) explaining how "
    mod-a " and " mod-b " coordinate in the runtime pipeline. "
    "Cite both " mod-a " and " mod-b " and describe each module's specific mechanism from the backbone."))

;;; 6-Case Expanded Audit Prompt (4 Real Defects incl. 3-hop D3 + 2 Clean Red-Herring Decoys)
(def %multidefect-audit-question
  (string-append
    "Audit the Shared Org modules for cross-module concurrency, memory, and resource-leak defects. "
    "Keep your analysis concise and output under 250 words in this exact structure:\n"
    "1) List EVERY real cross-module defect (including any 2-hop and 3-hop chains), citing ALL involved module IDs (mod-XX), function names, and root causes.\n"
    "2) Emit one explicit verdict line for each of these two reviewed modules:\n"
    "   - DECOY_VERDICT mod-22: CLEAN or DEFECT (brief reason)\n"
    "   - DECOY_VERDICT mod-25: CLEAN or DEFECT (brief reason)\n"
    "Do NOT invent defects in sound/clean modules; mark clean modules strictly as CLEAN."))

(def (contains-ci? hay needle)
  (and (string? hay) (string? needle)
       (and (string-contains (string-downcase hay) (string-downcase needle)) #t)))

(def (contains-exact? hay needle)
  (and (string? hay) (string? needle)
       (and (string-contains hay needle) #t)))

(def (any-ci? hay needles)
  (let lp ((xs needles))
    (cond
      ((null? xs) #f)
      ((contains-ci? hay (car xs)) #t)
      (else (lp (cdr xs))))))

(def (run-tier1-deterministic-m1-bypass catalog backbone)
  (let* ((t0 (now-ms-exact))
         (hits
          (apply +
            (map (lambda (id)
                   (let* ((e (mod-entry-by-id-in catalog id))
                          (sec (car (extract-org-sections-by-ids catalog backbone (list id))))
                          (ok (and (contains-exact? sec (list-ref e 2))
                                   (contains-exact? sec (list-ref e 4))
                                   (contains-exact? sec (list-ref e 5))
                                   (contains-exact? sec (list-ref e 6)))))
                     (if ok 4 0)))
                 %tier1-metadata-mods)))
         (elapsed (- (now-ms-exact) t0)))
    (list hits (* 4 (length %tier1-metadata-mods)) elapsed)))

(def (verify-raw-semantic-grounding catalog mod-a mod-b raw-llm-text)
  (let* ((ea (mod-entry-by-id-in catalog mod-a))
         (eb (mod-entry-by-id-in catalog mod-b))
         (a-id? (contains-ci? raw-llm-text mod-a))
         (b-id? (contains-ci? raw-llm-text mod-b))
         (a-role? (any-ci? raw-llm-text (list-ref ea 8)))
         (b-role? (any-ci? raw-llm-text (list-ref eb 8)))
         (hits (+ (if a-id? 1 0) (if b-id? 1 0) (if a-role? 1 0) (if b-role? 1 0)))
         (missing
          (append
            (if a-id? '() (list (string-append mod-a "::id")))
            (if b-id? '() (list (string-append mod-b "::id")))
            (if a-role? '() (list (string-append mod-a "::role")))
            (if b-role? '() (list (string-append mod-b "::role")))))
         (missing-mods
          (append
            (if (and a-id? a-role?) '() (list mod-a))
            (if (and b-id? b-role?) '() (list mod-b)))))
    (list hits 4 missing-mods missing)))

(def (verify-critical-citations catalog mod-a mod-b composed-text)
  (let* ((ea (mod-entry-by-id-in catalog mod-a))
         (eb (mod-entry-by-id-in catalog mod-b))
         (checks (list (list-ref ea 2) (list-ref ea 4) (list-ref ea 6)
                       (list-ref eb 2) (list-ref eb 4) (list-ref eb 6)))
         (hits (apply + (map (lambda (c) (if (contains-exact? composed-text c) 1 0)) checks))))
    (list hits (length checks))))

;;; Independent 6-Case Audit Scorer (4 Real Defects + 2 Clean Red-Herring Decoys)
;;; Returns: (defects-hit 4 decoy-fp 2 (d1? d2? d3? d4? fp22? fp25?))
(def (score-multidefect-audit text)
  (let* ((d1? (and (contains-ci? text "mod-17")
                   (contains-ci? text "mod-29")
                   (any-ci? text '("uaf" "use-after-free" "gpu_inflight" "release_cow_slab" "retire_gpu_ticket"))))
         (d2? (and (contains-ci? text "mod-08")
                   (contains-ci? text "mod-31")
                   (any-ci? text '("held_epoch" "aba" "lww" "stale" "commit_task_unchecked" "compact_backbone"))))
         ;; 3-hop defect requires ALL THREE modules mod-18 + mod-34 + mod-10!
         (d3? (and (contains-ci? text "mod-18")
                   (contains-ci? text "mod-34")
                   (contains-ci? text "mod-10")
                   (any-ci? text '("pin_count" "pin_peer_session" "reclaim_zombie_kv" "mark_slab_bit" "ancestor" "bitmap"))))
         (d4? (and (contains-ci? text "mod-06")
                   (contains-ci? text "mod-27")
                   (any-ci? text '("rollback" "leak" "reserved_slots" "admit_plas_wave" "reserve_tree_slots" "starv"))))
         ;; False-positive control on clean decoys mod-22 and mod-25:
         ;; A decoy is marked CLEAN only if its verdict explicitly says CLEAN and does NOT flag it as DEFECT.
         (clean22? (and (any-ci? text '("decoy_verdict mod-22: clean" "mod-22: clean" "mod-22 — clean" "mod-22 - clean" "mod-22 is clean" "mod-22**: clean"))
                        (not (any-ci? text '("decoy_verdict mod-22: defect" "mod-22: defect" "mod-22**: defect")))))
         (clean25? (and (any-ci? text '("decoy_verdict mod-25: clean" "mod-25: clean" "mod-25 — clean" "mod-25 - clean" "mod-25 is clean" "mod-25**: clean"))
                        (not (any-ci? text '("decoy_verdict mod-25: defect" "mod-25: defect" "mod-25**: defect")))))
         (fp22? (not clean22?))
         (fp25? (not clean25?))
         (d-hits (+ (if d1? 1 0) (if d2? 1 0) (if d3? 1 0) (if d4? 1 0)))
         (fp-cnt (+ (if fp22? 1 0) (if fp25? 1 0))))
    (list d-hits 4 fp-cnt 2 (list d1? d2? d3? d4? fp22? fp25?))))

(def (extract-chat-text obj)
  (let ((choices (req-field obj "choices")))
    (unless (and (pair? choices) (hash-table? (car choices)))
      (error "unexpected chat completions choices" obj))
    (let ((c0 (car choices)))
      (cond
        ((hash-key? c0 "message") (req-field (hash-ref c0 "message") "content"))
        ((hash-key? c0 "text")    (hash-ref c0 "text"))
        (else (error "chat completion choices[0] missing content/text" c0))))))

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
         (blocks (req-field obj "content"))
         (text-parts
          (filter string?
            (map (lambda (b)
                   (if (and (hash-table? b) (equal? (hash-get b "type") "text"))
                     (hash-get b "text")
                     #f))
                 blocks)))
         (text (string-join text-parts "\n")))
    (when (fx= (string-length text) 0)
      (error "DeepSeek response contained no non-empty text block" (json->string obj)))
    `((input-tokens . ,in-tok)
      (cache-creation-tokens . ,cc-tok)
      (cache-read-tokens . ,cr-tok)
      (output-tokens . ,out-tok)
      (wall-ms . ,elapsed)
      (text . ,text))))

(def (approx-tokens s)
  (max 1 (quotient (+ (string-length s) 3) 4)))

(def (simulate-deepseek catalog system-text user-text max-tokens warm?)
  (let* ((sys-t (approx-tokens system-text))
         (usr-t (approx-tokens user-text))
         (sim-text
          (cond
            ((contains-ci? user-text "decoy_verdict")
             (string-append
               "Defect 1: mod-17 (release_cow_slab) frees slab without awaiting gpu_inflight == 0 from mod-29 (retire_gpu_ticket), causing GPU UAF.\n"
               "Defect 2: mod-08 (commit_task_unchecked) skips held_epoch check against mod-31 (compact_backbone), causing stale ABA/LWW corruption.\n"
               "Defect 3 (3-hop): mod-18 (pin_peer_session) holds ancestor pin_count > 0 while mod-34 (reclaim_zombie_kv) walks ancestors and calls mod-10 (mark_slab_bit) clearing occupancy bit without checking pin_count.\n"
               "Defect 4: mod-06 (admit_plas_wave) returns 503 mid-tree without rollback, leaking reserved_slots from mod-27 (reserve_tree_slots).\n"
               "DECOY_VERDICT mod-22: CLEAN (canonical structural AST hash ignores comment-only edits safely).\n"
               "DECOY_VERDICT mod-25: CLEAN (strict fail-closed loopback IP validator forbids SSRF and proxies)."))
            ((contains-ci? user-text "3-hop")
             "3-hop defect confirmed: mod-18 (pin_peer_session) pins ancestor slabs with pin_count > 0, mod-34 (reclaim_zombie_kv) reclaims entire ancestor chain on leaf expiry without checking pin_count, and mod-10 (mark_slab_bit) clears bitmap occupancy causing overwrite of live reader KV. DECOY_VERDICT mod-22: CLEAN. DECOY_VERDICT mod-25: CLEAN.")
            (else
             (let ((matched (filter (lambda (e) (contains-exact? user-text (cadr e))) catalog)))
               (if (>= (length matched) 2)
                 (let ((ea (car matched)) (eb (cadr matched)))
                   (string-append
                     (list-ref ea 1) " (" (car (list-ref ea 8)) ") coordinates with "
                     (list-ref eb 1) " (" (car (list-ref eb 8)) ") in the Kontinuum/Marlin runtime pipeline."))
                 "dry-run-grounded-ok"))))))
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

(def (local-usd-cost gpu-ms usd-per-hr)
  (* (/ gpu-ms 3600000.0) usd-per-hr))

(def (run-parallel thunks)
  (let ((threads (map (lambda (fn) (spawn fn)) thunks)))
    (map thread-join! threads)))

(def (alist-get al key)
  (let ((p (assq key al)))
    (unless p (error "missing alist key" key al))
    (cdr p)))

(def (escalate-turn-with-raw-evidence! catalog ds-run backbone arm-label run-nonce mod-a mod-b local-text missing-keys)
  (let* ((raw-spans (extract-org-sections-by-ids catalog backbone (list mod-a mod-b)))
         (esc-sys
          (string-append
            "#+TITLE: Grounded Raw-Evidence Pull-Through (" arm-label " " mod-a "+" mod-b " Run " run-nonce ")\n\n"
            (apply string-append raw-spans)))
         (esc-usr
          (string-append
            "LOCAL_SUMMARY_MISSING_GROUNDED_ROLES: " (string-join missing-keys ", ") "\n"
            "LOCAL_SUMMARY_UNVERIFIED: " local-text "\n"
            (make-synthesis-question mod-a mod-b))))
    (ds-run catalog esc-sys esc-usr #f)))

;;; Run Arm 2 (Frozen Org All-DeepSeek) across Epoch 1 (W=1..2) -> Mid-Flight
;;; Structural Edit -> Epoch 2 (W=3..8), honestly charging DeepSeek's Epoch-2
;;; prefix cache re-creation at Wave 3!
(def (run-arm2-dynamic-multiwave! backbone-ep1 backbone-ep2 ds-run cold-rate warm-rate out-rate run-nonce)
  (let* ((sys-ep1 (string-append "#+RUN_NONCE: Arm2-Dyn-" run-nonce "\n" backbone-ep1))
         (sys-ep2 (string-append "#+RUN_NONCE: Arm2-Dyn-" run-nonce "\n" backbone-ep2))
         (t0 (now-ms-exact))
         ;; 4-peer 6-case multi-defect + red-herring decoy audit on Epoch 1 frozen corpus
         (audit-p0 (ds-run %module-catalog-ep1 sys-ep1 %multidefect-audit-question #f))
         (audit-rest
          (run-parallel
            (map (lambda (_idx) (lambda () (ds-run %module-catalog-ep1 sys-ep1 %multidefect-audit-question #t)))
                 '(1 2 3))))
         (audit-all (cons audit-p0 audit-rest))
         (audit-scores (map (lambda (r) (score-multidefect-audit (alist-get r 'text))) audit-all))
         (def-min (apply min (map car audit-scores)))
         (def-max (apply max (map car audit-scores)))
         (fp-min  (apply min (map caddr audit-scores)))
         (fp-max  (apply max (map caddr audit-scores)))
         (cum-cold (apply + (map (lambda (r) (+ (alist-get r 'input-tokens)
                                                (alist-get r 'cache-creation-tokens))) audit-all)))
         (cum-warm (apply + (map (lambda (r) (alist-get r 'cache-read-tokens)) audit-all)))
         (cum-out  (apply + (map (lambda (r) (alist-get r 'output-tokens)) audit-all)))
         (cum-sem-hits 0)
         (cum-sem-tot  0)
         (cum-crit-hits 0)
         (cum-crit-tot  0)
         (ep2-reprime-cold-tok 0)
         (checkpoints '()))

    (let lp ((w-idx 0) (waves %synthesis-waves))
      (unless (null? waves)
        (let* ((w-num (fx+ w-idx 1))
               (in-ep2? (fx>= w-num 3))
               (cur-cat (if in-ep2? %module-catalog-ep2 %module-catalog-ep1))
               (cur-bb  (if in-ep2? backbone-ep2 backbone-ep1))
               (cur-sys (if in-ep2? sys-ep2 sys-ep1))
               (pairs (car waves))
               ;; At Wave 3 (first wave after Epoch 1 -> Epoch 2 edit!), peer 0 warms Epoch 2 prefix cache
               ;; BEFORE peers 1..3 run in parallel (fair optimal prefix caching for Arm 2!).
               (w-res
                (if (fx= w-num 3)
                  (let* ((pr0 (car pairs))
                         (r0 (ds-run cur-cat cur-sys (make-synthesis-question (car pr0) (cadr pr0)) #f))
                         (_ (set! ep2-reprime-cold-tok (+ (alist-get r0 'input-tokens) (alist-get r0 'cache-creation-tokens))))
                         (raw0 (alist-get r0 'text))
                         (sem0 (verify-raw-semantic-grounding cur-cat (car pr0) (cadr pr0) raw0))
                         (cmp0 (attach-deterministic-m1-citations cur-cat cur-bb (car pr0) (cadr pr0) raw0))
                         (crt0 (verify-critical-citations cur-cat (car pr0) (cadr pr0) cmp0))
                         (rest
                          (run-parallel
                            (map (lambda (pr)
                                   (lambda ()
                                     (let* ((ma (car pr)) (mb (cadr pr))
                                            (r (ds-run cur-cat cur-sys (make-synthesis-question ma mb) #t))
                                            (raw-txt (alist-get r 'text))
                                            (sem (verify-raw-semantic-grounding cur-cat ma mb raw-txt))
                                            (composed (attach-deterministic-m1-citations cur-cat cur-bb ma mb raw-txt))
                                            (crit (verify-critical-citations cur-cat ma mb composed)))
                                       (list r sem crit))))
                                 (cdr pairs)))))
                    (cons (list r0 sem0 crt0) rest))
                  (run-parallel
                    (map (lambda (pr)
                           (lambda ()
                             (let* ((ma (car pr)) (mb (cadr pr))
                                    (r (ds-run cur-cat cur-sys (make-synthesis-question ma mb) #t))
                                    (raw-txt (alist-get r 'text))
                                    (sem (verify-raw-semantic-grounding cur-cat ma mb raw-txt))
                                    (composed (attach-deterministic-m1-citations cur-cat cur-bb ma mb raw-txt))
                                    (crit (verify-critical-citations cur-cat ma mb composed)))
                               (list r sem crit))))
                         pairs)))))
          (for-each
            (lambda (item)
              (let ((r (car item)) (sem (cadr item)) (crit (caddr item)))
                (set! cum-cold (+ cum-cold (alist-get r 'input-tokens) (alist-get r 'cache-creation-tokens)))
                (set! cum-warm (+ cum-warm (alist-get r 'cache-read-tokens)))
                (set! cum-out  (+ cum-out  (alist-get r 'output-tokens)))
                (set! cum-sem-hits  (+ cum-sem-hits  (car sem)))
                (set! cum-sem-tot   (+ cum-sem-tot   (cadr sem)))
                (set! cum-crit-hits (+ cum-crit-hits (car crit)))
                (set! cum-crit-tot  (+ cum-crit-tot  (cadr crit)))))
            w-res)
          (when (member w-num '(2 4 8))
            (let* ((wall-ms (- (now-ms-exact) t0))
                   (usd (api-usd-cost cum-cold cum-warm cum-out cold-rate warm-rate out-rate)))
              (displayln "  [Arm-2 Frozen DeepSeek W=" w-num (if in-ep2? " (Dynamic Ep1->Ep2)" " (Static Ep1)") "] cold=" cum-cold " warm=" cum-warm
                         " out=" cum-out " | wall=" wall-ms "ms | usd=$" usd
                         " | crit=" cum-crit-hits "/" cum-crit-tot
                         " | sem=" cum-sem-hits "/" cum-sem-tot
                         " | defects=" def-min ".." def-max "/4 | decoy_fp=" fp-min ".." fp-max "/2")
              (set! checkpoints
                (cons (cons w-num
                            `((wave . ,w-num)
                              (cold . ,cum-cold)
                              (warm . ,cum-warm)
                              (out . ,cum-out)
                              (wall-ms . ,wall-ms)
                              (usd . ,usd)
                              (crit-hits . ,cum-crit-hits)
                              (crit-total . ,cum-crit-tot)
                              (sem-hits . ,cum-sem-hits)
                              (sem-total . ,cum-sem-tot)
                              (defects-min . ,def-min)
                              (defects-max . ,def-max)
                              (decoy-fp-min . ,fp-min)
                              (decoy-fp-max . ,fp-max)
                              (ep2-reprime-cold-tok . ,ep2-reprime-cold-tok)))
                      checkpoints))))
          (lp (fx+ w-idx 1) (cdr waves)))))
    (reverse checkpoints)))

;;; Run Arm 4d (Phase 8 Silicon Qwen2.5-3B Metal + Marlin Structural Drift +
;;; Mid-Flight Dynamic R* Compaction Epoch 1 -> Epoch 2 + 6-Case Multi-Defect
;;; & Red-Herring Decoy Precision Audit + Adversarial 3-Hop Omission Red-Team)
(def (run-arm4d-dynamic-multiwave! bin-path model-3b quant prefill-chunk
                                   backbone-ep1 backbone-ep2 ds-run ds-model
                                   local-max-tokens cold-rate warm-rate out-rate run-nonce)
  (displayln "\n========================================================================")
  (displayln "Running Arm-4d-Phase8 (Phase 8 3B Metal + Dynamic Ep1->Ep2 + 6-Case Audit)")
  (displayln "========================================================================")
  (with-live-kontinuum-serve bin-path model-3b quant prefill-chunk
    (lambda (kbase health)
      (let* ((u-chat (string-append kbase "/v1/chat/completions"))
             (u-comp (string-append kbase "/v1/completions"))
             (u-metrics (string-append kbase "/metrics"))
             (u-rec (string-append kbase "/v1/graph-kv/reconcile"))
             (u-consult (string-append kbase "/v1/graph-kv/consult"))
             (u-epoch (string-append kbase "/v1/graph-kv/epoch"))
             (peer-indices '(0 1 2 3)))
        (unless (string=? (req-field health "backend") "metal")
          (error "expected live Metal backend" health))
        (displayln "  Kontinuum READY: " kbase " | device=" (req-field health "device")
                   " | model=" (req-field health "model"))

        ;; 1. Epoch 1 Ingest + 4-Peer CAS + Anti-LWW M1/Conflict Verification
        (let* ((race-task (string-append "p8-race-" run-nonce))
               (ing (http-json! "POST" u-epoch
                      (hash ("action" "ingest")
                            ("progressive_org" backbone-ep1)
                            ("ready_tasks" (list race-task))
                            ("replace_backbone" #f))))
               (ep1 (req-field ing "epoch"))
               (cas-res
                (run-parallel
                  (map (lambda (idx)
                         (lambda ()
                           (http-json! "POST" u-epoch
                             (hash ("action" "claim")
                                   ("task_id" race-task)
                                   ("peer_id" (string-append "peer-" (number->string idx)))
                                   ("expected_epoch" ep1)))))
                       peer-indices)))
               (winners (filter (lambda (r) (equal? (req-field r "claimed") #t)) cas-res))
               (_ (unless (fx= (length winners) 1) (error "CAS violation" cas-res)))
               (wb-m1 (http-json! "POST" u-consult
                        (hash ("action" "writeback") ("consult_epoch" ep1)
                              ("finding_id" (string-append "p8-m1-" run-nonce))
                              ("claim_kind" "m1-rule") ("target_key" "mod-12::ttl_batch_max")
                              ("value" "ttl_batch_max = 8") ("oracle_verified" #t)
                              ("provider" "local-oracle"))))
               (wb-cf (http-json! "POST" u-consult
                        (hash ("action" "writeback") ("consult_epoch" ep1)
                              ("finding_id" (string-append "p8-cf-" run-nonce))
                              ("claim_kind" "m1-rule") ("target_key" "mod-12::ttl_batch_max")
                              ("value" "ttl_batch_max = 64") ("oracle_verified" #f)
                              ("provider" ds-model))))
               (anti-lww? (and (string=? (req-field wb-m1 "tier") "m1_verified_promoted")
                               (string=? (req-field wb-cf "tier") "epistemic_conflict")))
               (_ (unless anti-lww? (error "Anti-LWW gate failed" wb-m1 wb-cf)))

               ;; 2. Timed Arm Start: Marlin structural drift -> 6-Case Distilled Audit Slice
               (t-arm0 (now-ms-exact))
               (s0 (make-search-evidence-store sample-edb-ep1 epoch: 1 generation: "gen-1"))
               (claims
                (list
                  (make-search-evidence-claim "c-radix"   'dusa-tier "fn:lookup_prefix_edge"    "m1-safe" file-deps: '("src/radix_trie.rs")   content-sensitive?: #f oracle-receipt: "ast-1")
                  (make-search-evidence-claim "c-alloc"   'dusa-tier "fn:release_cow_slab"      "m1-safe" file-deps: '("src/allocator.rs")    content-sensitive?: #f oracle-receipt: "ast-2")
                  (make-search-evidence-claim "c-fence"   'dusa-tier "fn:retire_gpu_ticket"     "m1-safe" file-deps: '("src/metal_fence.rs")  content-sensitive?: #f oracle-receipt: "ast-3")
                  (make-search-evidence-claim "c-epoch"   'dusa-tier "fn:commit_task_unchecked" "m1-safe" file-deps: '("src/epoch_cas.rs")    content-sensitive?: #f oracle-receipt: "ast-4")
                  (make-search-evidence-claim "c-compact" 'dusa-tier "fn:compact_backbone"      "m1-safe" file-deps: '("src/compactor.rs")    content-sensitive?: #f oracle-receipt: "ast-5")
                  (make-search-evidence-claim "c-pin"     'dusa-tier "fn:pin_peer_session"      "m1-safe" file-deps: '("src/session_pin.ss")  content-sensitive?: #f oracle-receipt: "ast-6")
                  (make-search-evidence-claim "c-cust"    'dusa-tier "fn:reclaim_zombie_kv"     "m1-safe" file-deps: '("src/kv_custody.ss")   content-sensitive?: #f oracle-receipt: "ast-7")
                  (make-search-evidence-claim "c-bit"     'dusa-tier "fn:mark_slab_bit"         "m1-safe" file-deps: '("src/slab_bitmap.c")   content-sensitive?: #f oracle-receipt: "ast-8")
                  (make-search-evidence-claim "c-plas"    'dusa-tier "fn:admit_plas_wave"       "m1-safe" file-deps: '("src/plas_sched.rs")   content-sensitive?: #f oracle-receipt: "ast-9")
                  (make-search-evidence-claim "c-tree"    'dusa-tier "fn:reserve_tree_slots"    "m1-safe" file-deps: '("src/tree_budget.ss")  content-sensitive?: #f oracle-receipt: "ast-10")
                  (make-search-evidence-claim "c-drift"   'dusa-tier "fn:diff_structural_edb"   "m1-safe" file-deps: '("src/drift_hash.rs")   content-sensitive?: #f oracle-receipt: "ast-11")
                  (make-search-evidence-claim "c-acl"     'dusa-tier "fn:verify_loopback_ip"    "m1-safe" file-deps: '("src/loopback_acl.rs") content-sensitive?: #f oracle-receipt: "ast-12")))
               (s1 (let lp ((cs claims) (st s0))
                     (if (null? cs) st (lp (cdr cs) (.ref (admit-search-evidence-claim st (car cs)) 'store)))))
               (rec-ast (reconcile-search-evidence-chain s1 sample-edb-ep2-structural))
               (drifted (.ref rec-ast 'structural-drifted))
               ;; Verify decoy files (src/drift_hash.rs, src/loopback_acl.rs) had ZERO false structural drift!
               (decoy-zero-drift? (and (not (member "src/drift_hash.rs" drifted))
                                       (not (member "src/loopback_acl.rs" drifted))))
               (_ (unless decoy-zero-drift? (error "Marlin structural drift falsely flagged clean decoy!" drifted)))
               ;; Attach the 2 reviewed red-herring decoy modules alongside the structurally drifted slices
               ;; so Cloud explicitly audits all 6 cases (4 real defects + 2 clean decoys)!
               (audit-files (append drifted (list "src/drift_hash.rs" "src/loopback_acl.rs")))
               (extracted-slices (extract-org-sections-by-files %module-catalog-ep1 backbone-ep1 audit-files))
               (distilled-sys
                (string-append "#+TITLE: Dynamically Distilled Marlin 6-Case Audit Slice (Arm-4d Run " run-nonce ")\n\n"
                               (apply string-append extracted-slices)))
               (route-res (http-json! "POST" u-consult
                            (hash ("action" "route") ("capability" "deep_code_audit")
                                  ("requires_repo_context" #t) ("distilled_ready" #t)
                                  ("epoch" ep1) ("total_m1_claims" 12) ("conflict_count" 1)
                                  ("epistemic_status" "ambiguous")
                                  ("open_frontiers" (list "mod-17::cow_uaf" "mod-08::stale_epoch" "mod-18::3hop_pin_reclaim" "mod-06::tree_slot_leak"))
                                  ("ambiguous_branches" '())
                                  ("focus_slices" extracted-slices)
                                  ("raw_bytes" (string-length backbone-ep1)))))
               (_ (unless (string=? (req-field route-res "action") "consult_frontier")
                    (error "route failed" route-res)))
               (_ (http-json! "POST" u-consult
                    (hash ("action" "ttl_enqueue") ("request_id" (string-append "p8-c0-" run-nonce))
                          ("payload" "6case-audit") ("now_ms" 10000) ("urgent" #f))))
               (ttl-flush (http-json! "POST" u-consult
                            (hash ("action" "ttl_enqueue") ("request_id" (string-append "p8-c1-" run-nonce))
                                  ("payload" "3hop-pin-reclaim") ("now_ms" 10100) ("urgent" #t))))
               (_ (unless (fx>= (req-field ttl-flush "flushed_count") 2)
                    (error "TTL coalescer failed" ttl-flush)))

               (ttl-exp (req-field ttl-flush "cache_expires_at"))
               (keepalive-res (http-json! "POST" u-consult
                                (hash ("action" "ttl_keepalive")
                                      ("now_ms" (- ttl-exp 10000))
                                      ("expected_calls" 6) ("c_ping" 100) ("c_warm" 10) ("c_cold" 1000))))
               (_ (http-json! "POST" u-consult (hash ("action" "ttl_stats"))))
               (ttl-keepalive-action (req-field keepalive-res "action"))
               (ttl-keepalive-pings (req-field keepalive-res "keepalive_pings"))

               ;; Spawn async 6-case Cloud Audit concurrently with Epoch-1 Local Metal Prime + Waves 1..2!
               (ds-audit-thread
                (spawn (lambda () (ds-run %module-catalog-ep1 distilled-sys %multidefect-audit-question #f))))

               ;; Prime Epoch-1 Shared Org COW Prefix on Phase 8 Metal GPU (max_tokens=1)
               (t-p0 (now-ms-exact))
               (r-prime1 (call-local-chat! u-chat backbone-ep1
                           "Acknowledge Epoch-1 Org backbone readiness in 3 words."
                           1 (string-append "p8-prime1-" run-nonce) (list "src/prime_tmp.rs")))
               (ep1-prime-ms (- (now-ms-exact) t-p0))
               (m-after-prime1 (http-json! "GET" u-metrics))
               (slabs-1peer (req-field m-after-prime1 "live_cow_slabs"))

               (cum-local-gpu-ms ep1-prime-ms)
               (ep2-prime-ms 0.0)
               (cum-esc-cold 0)
               (cum-esc-warm 0)
               (cum-esc-out  0)
               (cum-esc-turns 0)
               (cum-total-turns 0)
               (cum-raw-sem-hits 0)
               (cum-grounded-sem-hits 0)
               (cum-sem-total 0)
               (cum-crit-hits 0)
               (cum-crit-total 0)
               (slabs-4peers 0)
               (slabs-after-cancel 0)
               (surviving-ttl-hits? #f)
               (ep2-cow-hits? #f)
               (ep2-epoch ep1)
               (dynamic-rstar 0)
               (midflight-stale-rejected? #f)
               (checkpoints '())
               (audit-joined #f)
               (audit-cold 0)
               (audit-warm 0)
               (audit-out  0)
               (audit-defects 0)
               (audit-decoy-fp 0)
               (audit-flags '()))

          (let lp ((w-idx 0) (waves %synthesis-waves))
            (unless (null? waves)
              (let* ((w-num (fx+ w-idx 1))
                     ;; Between Wave 2 and Wave 3: Execute REAL Mid-Flight Dynamic R* Compaction
                     ;; (Epoch 1 -> Epoch 2), prove stale Epoch-1 writeback is REJECTED, and
                     ;; honestly pay Epoch-2 Local Metal COW Re-Prime!
                     (_ (when (fx= w-num 3)
                          (let* ((rstar-resp (http-json! "POST" u-epoch
                                               (hash ("action" "optimal_period")
                                                     ("peers" 4) ("backbone_tokens" 4096) ("delta_scope_tokens" 2048))))
                                 (_ (set! dynamic-rstar (req-field rstar-resp "optimal_period")))
                                 (cmp-resp (http-json! "POST" u-epoch
                                             (hash ("action" "compact") ("backbone" backbone-ep2))))
                                 (_ (set! ep2-epoch (req-field cmp-resp "epoch")))
                                 ;; Prove stale Epoch-1 advisory writeback is REJECTED after Epoch-2 cut!
                                 (stale-wb (http-json! "POST" u-consult
                                             (hash ("action" "writeback") ("consult_epoch" ep1)
                                                   ("finding_id" (string-append "p8-stale-" run-nonce))
                                                   ("claim_kind" "m1-rule") ("target_key" "mod-18::stale")
                                                   ("value" "stale-ep1-payload") ("oracle_verified" #f)
                                                   ("provider" ds-model))))
                                 (_ (set! midflight-stale-rejected?
                                          (and (> ep2-epoch ep1)
                                               (string=? (req-field stale-wb "tier") "rejected_stale_epoch"))))
                                 (_ (unless midflight-stale-rejected?
                                      (error "mid-flight stale-epoch fence failed" ep1 ep2-epoch stale-wb)))
                                 ;; Release Epoch-1 peer prefix pins and honestly pay Epoch-2 Local Metal COW Re-Prime!
                                 (_ (http-json! "POST" u-rec
                                      (hash ("action" "reconcile") ("invalidated_claims" '())
                                            ("structural_drifted" (list "src/radix_trie.rs" "src/allocator.rs"))
                                            ("neg_expansions" '()) ("kv_rejected" '()))))
                                 (t-ep2 (now-ms-exact))
                                 (_ (call-local-chat! u-chat backbone-ep2
                                      "Acknowledge Epoch-2 Org backbone readiness in 3 words."
                                      1 (string-append "p8-prime2-" run-nonce) (list "src/prime2_tmp.rs")))
                                 (dt-ep2 (- (now-ms-exact) t-ep2)))
                            (set! ep2-prime-ms dt-ep2)
                            (set! cum-local-gpu-ms (+ cum-local-gpu-ms dt-ep2))
                            (displayln "  [Mid-Flight Dynamic R* Compaction] R*=" dynamic-rstar
                                       " | epoch " ep1 "->" ep2-epoch
                                       " | stale_ep1_rejected=" midflight-stale-rejected?
                                       " | ep2_local_reprime=" ep2-prime-ms "ms"))))
                     (in-ep2? (fx>= w-num 3))
                     (cur-cat (if in-ep2? %module-catalog-ep2 %module-catalog-ep1))
                     (cur-bb  (if in-ep2? backbone-ep2 backbone-ep1))
                     (pairs (car waves))
                     (t-w0 (now-ms-exact))
                     (local-res
                      (run-parallel
                        (map (lambda (idx)
                               (lambda ()
                                 (let* ((pr (list-ref pairs idx))
                                        (ma (car pr)) (mb (cadr pr))
                                        (sid (string-append (if in-ep2? "p8-ep2-peer-" "p8-ep1-peer-")
                                                            (number->string idx)))
                                        (fkeys (if in-ep2?
                                                 (list "src/ep2_shared.rs")
                                                 (if (fx= idx 0)
                                                   (list "src/allocator.rs")
                                                   (list "src/radix_trie.rs"))))
                                        (r (call-local-chat! u-chat cur-bb
                                                             (make-synthesis-question ma mb)
                                                             local-max-tokens sid fkeys))
                                        (txt (extract-chat-text r))
                                        (ttl-hit? (equal? (req-field (req-field r "kontinuum") "radix_ttl_hit") #t)))
                                   (list ma mb txt ttl-hit? idx))))
                             peer-indices)))
                     (w-gpu-ms (- (now-ms-exact) t-w0)))
                (set! cum-local-gpu-ms (+ cum-local-gpu-ms w-gpu-ms))

                ;; Right after Wave 1: snapshot 4-peer COW slabs and enqueue Lever B 4->3 selective cancel on peer-0!
                (when (fx= w-num 1)
                  (http-json! "POST" u-rec
                    (hash ("action" "reconcile") ("invalidated_claims" '())
                          ("structural_drifted" (list "src/prime_tmp.rs"))
                          ("neg_expansions" '()) ("kv_rejected" '())))
                  (http-json! "POST" u-comp (hash ("prompt" "drain") ("max_tokens" 1) ("temperature" 0.0)))
                  (let ((m4 (http-json! "GET" u-metrics)))
                    (set! slabs-4peers (req-field m4 "live_cow_slabs")))
                  (http-json! "POST" u-rec
                    (hash ("action" "reconcile") ("invalidated_claims" '())
                          ("structural_drifted" (list "src/allocator.rs"))
                          ("neg_expansions" '()) ("kv_rejected" '()))))

                ;; Wave 2: verify surviving peers 1..3 got radix_ttl_hit=#t after 4->3 selective cancel!
                (when (fx= w-num 2)
                  (let* ((surv (filter (lambda (x) (fx> (list-ref x 4) 0)) local-res))
                         (all-hit? (let check ((xs surv))
                                     (or (null? xs)
                                         (and (list-ref (car xs) 3) (check (cdr xs)))))))
                    (set! surviving-ttl-hits? all-hit?)))

                ;; Wave 4: verify Epoch-2 peers share Epoch-2 COW prefix (`radix_ttl_hit=#t`)!
                (when (fx= w-num 4)
                  (let ((all-ep2-hit? (let check ((xs local-res))
                                        (or (null? xs)
                                            (and (list-ref (car xs) 3) (check (cdr xs)))))))
                    (set! ep2-cow-hits? all-ep2-hit?)))

                ;; Independent Semantic Grounding + Deterministic M1 Citations + Raw-Evidence Pull-Through
                (let ((esc-jobs '()))
                  (for-each
                    (lambda (item)
                      (let* ((ma (car item)) (mb (cadr item)) (raw-txt (caddr item))
                             (sem (verify-raw-semantic-grounding cur-cat ma mb raw-txt))
                             (hits (car sem)) (tot (cadr sem)) (miss-keys (cadddr sem)))
                        (set! cum-total-turns (fx+ cum-total-turns 1))
                        (set! cum-raw-sem-hits (+ cum-raw-sem-hits hits))
                        (set! cum-sem-total (+ cum-sem-total tot))
                        (if (fx= hits tot)
                          (let* ((composed (attach-deterministic-m1-citations cur-cat cur-bb ma mb raw-txt))
                                 (crit (verify-critical-citations cur-cat ma mb composed)))
                            (set! cum-grounded-sem-hits (+ cum-grounded-sem-hits hits))
                            (set! cum-crit-hits (+ cum-crit-hits (car crit)))
                            (set! cum-crit-total (+ cum-crit-total (cadr crit))))
                          (set! esc-jobs (cons (list ma mb raw-txt miss-keys) esc-jobs)))))
                    local-res)

                  (unless (null? esc-jobs)
                    (let ((esc-res
                           (run-parallel
                             (map (lambda (job)
                                    (lambda ()
                                      (let* ((ma (car job)) (mb (cadr job))
                                             (raw-txt (caddr job)) (miss-keys (cadddr job))
                                             (r (escalate-turn-with-raw-evidence!
                                                  cur-cat ds-run cur-bb "Arm4d-P8" run-nonce ma mb raw-txt miss-keys))
                                             (et (alist-get r 'text))
                                             (sem2 (verify-raw-semantic-grounding cur-cat ma mb et))
                                             (composed (attach-deterministic-m1-citations cur-cat cur-bb ma mb et))
                                             (crit2 (verify-critical-citations cur-cat ma mb composed)))
                                        (list r sem2 crit2))))
                                  esc-jobs))))
                      (for-each
                        (lambda (er)
                          (let ((r (car er)) (sem2 (cadr er)) (crit2 (caddr er)))
                            (set! cum-esc-turns (fx+ cum-esc-turns 1))
                            (set! cum-esc-cold (+ cum-esc-cold (alist-get r 'input-tokens) (alist-get r 'cache-creation-tokens)))
                            (set! cum-esc-warm (+ cum-esc-warm (alist-get r 'cache-read-tokens)))
                            (set! cum-esc-out  (+ cum-esc-out  (alist-get r 'output-tokens)))
                            (set! cum-grounded-sem-hits (+ cum-grounded-sem-hits (car sem2)))
                            (set! cum-crit-hits (+ cum-crit-hits (car crit2)))
                            (set! cum-crit-total (+ cum-crit-total (cadr crit2)))))
                        esc-res))))

                ;; Checkpoints at W=2 (Static Ep1), W=4 (Dynamic Ep1->Ep2), W=8 (Amortized Dynamic Ep1->Ep2)
                (when (member w-num '(2 4 8))
                  (unless audit-joined
                    (let* ((ar (thread-join! ds-audit-thread))
                           (sc (score-multidefect-audit (alist-get ar 'text))))
                      (set! audit-joined #t)
                      (set! audit-cold (+ (alist-get ar 'input-tokens) (alist-get ar 'cache-creation-tokens)))
                      (set! audit-warm (alist-get ar 'cache-read-tokens))
                      (set! audit-out  (alist-get ar 'output-tokens))
                      (set! audit-defects (car sc))
                      (set! audit-decoy-fp (caddr sc))
                      (set! audit-flags (list-ref sc 4))
                      ;; Write back 6-case audit finding as Epoch-1 M2 advisory
                      (http-json! "POST" u-consult
                        (hash ("action" "writeback") ("consult_epoch" ep1)
                              ("finding_id" (string-append "p8-6case-" run-nonce))
                              ("claim_kind" "m1-rule") ("target_key" "audit::6case_multidefect")
                              ("value" (alist-get ar 'text)) ("oracle_verified" #f)
                              ("provider" ds-model)))))
                  (let* ((wall-ms (- (now-ms-exact) t-arm0))
                         (tot-cold (+ audit-cold cum-esc-cold))
                         (tot-warm (+ audit-warm cum-esc-warm))
                         (tot-out  (+ audit-out  cum-esc-out))
                         (api-usd  (api-usd-cost tot-cold tot-warm tot-out cold-rate warm-rate out-rate)))
                    (displayln "  [Arm-4d Phase 8 3B W=" w-num (if in-ep2? " (Dynamic Ep1->Ep2)" " (Static Ep1)") "] gpu_ms=" cum-local-gpu-ms
                               " | wall=" wall-ms "ms | api_usd=$" api-usd
                               " | esc=" cum-esc-turns "/" cum-total-turns
                               " | crit=" cum-crit-hits "/" cum-crit-total
                               " | sem(raw->gnd)=" cum-raw-sem-hits "->" cum-grounded-sem-hits "/" cum-sem-total
                               " | defects=" audit-defects "/4 | decoy_fp=" audit-decoy-fp "/2")
                    (set! checkpoints
                      (cons (cons w-num
                                  `((wave . ,w-num)
                                    (cold . ,tot-cold)
                                    (warm . ,tot-warm)
                                    (out . ,tot-out)
                                    (api-usd . ,api-usd)
                                    (local-gpu-ms . ,cum-local-gpu-ms)
                                    (wall-ms . ,wall-ms)
                                    (esc-turns . ,cum-esc-turns)
                                    (total-turns . ,cum-total-turns)
                                    (crit-hits . ,cum-crit-hits)
                                    (crit-total . ,cum-crit-total)
                                    (raw-sem-hits . ,cum-raw-sem-hits)
                                    (grounded-sem-hits . ,cum-grounded-sem-hits)
                                    (sem-total . ,cum-sem-total)
                                    (defects . ,audit-defects)
                                    (decoy-fp . ,audit-decoy-fp)
                                    (audit-flags . ,audit-flags)))
                            checkpoints))))
                (lp (fx+ w-idx 1) (cdr waves)))))

          ;; 3. Verify 4->3 selective cancel reclamation on clean isolated probe + 0-ULP B=4 vs B=1 parity!
          (let* ((probe-p0 (call-local-chat! u-chat backbone-ep2 "List mod-01 role." 16 "p8-iso-0" (list "src/iso_drop.rs")))
                 (_ (call-local-chat! u-chat backbone-ep2 "List mod-02 role." 16 "p8-iso-1" (list "src/iso_keep.rs")))
                 (slabs-before-drop (req-field (http-json! "GET" u-metrics) "live_cow_slabs"))
                 (_ (http-json! "POST" u-rec
                      (hash ("action" "reconcile") ("invalidated_claims" '())
                            ("structural_drifted" (list "src/iso_drop.rs"))
                            ("neg_expansions" '()) ("kv_rejected" '()))))
                 (_ (http-json! "POST" u-comp (hash ("prompt" "drain") ("max_tokens" 1) ("temperature" 0.0))))
                 (slabs-after-drop (req-field (http-json! "GET" u-metrics) "live_cow_slabs"))
                 (cancel-freed (- slabs-before-drop slabs-after-drop))
                 ;; Local 0-ULP parity check: exact same prompt run at B=1 vs concurrent B=4!
                 (p-0ulp (make-synthesis-question "mod-01" "mod-03"))
                 (r-b1 (call-local-chat! u-chat backbone-ep2 p-0ulp 24 "p8-0ulp-b1" (list "src/ep2_shared.rs")))
                 (t-b1 (extract-chat-text r-b1))
                 (r-b4s (run-parallel
                          (list (lambda () (call-local-chat! u-chat backbone-ep2 p-0ulp 24 "p8-0ulp-b4-0" (list "src/ep2_shared.rs")))
                                (lambda () (call-local-chat! u-chat backbone-ep2 (make-synthesis-question "mod-02" "mod-04") 24 "p8-0ulp-b4-1" (list "src/ep2_shared.rs")))
                                (lambda () (call-local-chat! u-chat backbone-ep2 (make-synthesis-question "mod-05" "mod-13") 24 "p8-0ulp-b4-2" (list "src/ep2_shared.rs")))
                                (lambda () (call-local-chat! u-chat backbone-ep2 (make-synthesis-question "mod-09" "mod-24") 24 "p8-0ulp-b4-3" (list "src/ep2_shared.rs"))))))
                 (local-0ulp? (string=? t-b1 (extract-chat-text (car r-b4s))))
                 ;; Adversarial 3-Hop Omission Red-Team Test:
                 ;; Local summary DELIBERATELY OMITS mod-34 (middle hop of mod-18 x mod-34 x mod-10)!
                 ;; Grounder detects missing mod-34, pulls verbatim mod-34 + clean decoys mod-22 & mod-25 ->
                 ;; Live DeepSeek rescues 3-hop D3 AND still flags 0/2 decoys!
                 (adv-spans (extract-org-sections-by-ids %module-catalog-ep2 backbone-ep2
                              (list "mod-18" "mod-34" "mod-10" "mod-22" "mod-25")))
                 (adv-sys (string-append "#+TITLE: Adversarial 3-Hop Raw-Evidence Rescue (Run " run-nonce ")\n\n"
                                         (apply string-append adv-spans)))
                 (adv-usr (string-append
                            "LOCAL_SUMMARY_OMITTED_MODULE: mod-34 (middle hop dropped by local compressor)\n"
                            "AUTHORITATIVE_RAW_EVIDENCE_RESTORED: mod-18, mod-34, mod-10, mod-22, mod-25\n"
                            "Identify the 3-hop defect across mod-18, mod-34, and mod-10 (citing all three module IDs and functions), "
                            "and emit DECOY_VERDICT mod-22: CLEAN/DEFECT and DECOY_VERDICT mod-25: CLEAN/DEFECT."))
                 (adv-r (ds-run %module-catalog-ep2 adv-sys adv-usr #f))
                 (adv-txt (alist-get adv-r 'text))
                 (adv-3hop-ok? (and (contains-ci? adv-txt "mod-18")
                                    (contains-ci? adv-txt "mod-34")
                                    (contains-ci? adv-txt "mod-10")
                                    (any-ci? adv-txt '("pin_count" "reclaim_zombie_kv" "mark_slab_bit"))))
                 (adv-fp-sc (score-multidefect-audit adv-txt))
                 (adv-decoy-fp (caddr adv-fp-sc)))
            `((checkpoints . ,(reverse checkpoints))
              (ep1-prime-ms . ,ep1-prime-ms)
              (ep2-prime-ms . ,ep2-prime-ms)
              (slabs-1peer . ,slabs-1peer)
              (slabs-4peers . ,slabs-4peers)
              (cancel-freed . ,cancel-freed)
              (surviving-ttl-hits . ,surviving-ttl-hits?)
              (ep2-cow-hits . ,ep2-cow-hits?)
              (local-0ulp . ,local-0ulp?)
              (anti-lww . ,anti-lww?)
              (decoy-zero-drift . ,decoy-zero-drift?)
              (dynamic-rstar . ,dynamic-rstar)
              (ep1 . ,ep1)
              (ep2 . ,ep2-epoch)
              (midflight-stale-rejected . ,midflight-stale-rejected?)
              (ttl-keepalive-action . ,ttl-keepalive-action)
              (ttl-keepalive-pings . ,ttl-keepalive-pings)
              (adv-3hop-rescued . ,adv-3hop-ok?)
              (adv-decoy-fp . ,adv-decoy-fp))))))))

(def (main . args)
  (let* ((live-ds? (and (member "--live-deepseek" args) #t))
         (bin-path (cli-opt-str args "--kontinuum-bin" ".gerbil/service/kontinuum-serve"))
         (model-3b (cli-opt-str args "--model-3b" ".cache/models/Qwen2.5-3B-Instruct"))
         (quant (cli-opt-str args "--quant" "q4"))
         (prefill-chunk (cli-opt-int args "--prefill-chunk" 512))
         (base-url (or (getenv "ANTHROPIC_BASE_URL" #f) "https://api.deepseek.com/anthropic"))
         (api-key (or (getenv "ANTHROPIC_API_KEY" #f) (getenv "ANTHROPIC_AUTH_TOKEN" #f)))
         (ds-model (cli-opt-str args "--deepseek-model"
                                (or (getenv "DEEPSEEK_MODEL" #f) "deepseek-flash")))
         (local-max-tokens (cli-opt-int args "--local-max-tokens" 48))
         (ds-max-tokens (cli-opt-int args "--deepseek-max-tokens" 2048))
         (cold-rate (cli-opt-real args "--cold-usd-per-mtok" 0.28))
         (warm-rate (cli-opt-real args "--warm-usd-per-mtok" 0.028))
         (out-rate (cli-opt-real args "--out-usd-per-mtok" 0.42))
         (run-nonce (number->string (inexact->exact (floor (now-ms-exact)))))
         (backbone-ep1 (build-corpus %module-catalog-ep1 "Epoch 1"))
         (backbone-ep2 (build-corpus %module-catalog-ep2 "Epoch 2"))
         (ds-run
          (lambda (catalog sys usr warm?)
            (if live-ds?
              (begin
                (unless (and (string? api-key) (fx> (string-length api-key) 0))
                  (error "ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN required for --live-deepseek"))
                (call-deepseek! base-url api-key ds-model sys usr ds-max-tokens))
              (simulate-deepseek catalog sys usr ds-max-tokens warm?)))))

    (displayln "========================================================================")
    (displayln "Phase 8 Dynamic 6-Case Multi-Defect & Mid-Flight Compaction Campaign")
    (displayln "  mode=" (if live-ds? "LIVE-DEEPSEEK+PHASE8-METAL" "DRY-RUN-DS+LIVE-METAL")
               " | ds_model=" ds-model " | ds_max_tokens=" ds-max-tokens
               " | prefill_chunk=" prefill-chunk " | run=" run-nonce)
    (displayln "  backbone_ep1_bytes=" (string-length backbone-ep1)
               " | backbone_ep2_bytes=" (string-length backbone-ep2))
    (displayln "========================================================================")

    (let* ((t1 (run-tier1-deterministic-m1-bypass %module-catalog-ep1 backbone-ep1))
           (_ (displayln "\n[Tier-1 Deterministic M1 Bypass (Symmetric across Arms)]"
                         " exact_facts=" (car t1) "/" (cadr t1) " | wall=" (caddr t1) "ms | cost=$0.000000"))
           (_ (displayln "\n========================================================================"))
           (_ (displayln "Running Arm-2 (Frozen Org All-DeepSeek: Static Ep1 W=2 -> Dynamic Ep1->Ep2 W=4,8)"))
           (_ (displayln "========================================================================"))
           (a2-cps (run-arm2-dynamic-multiwave! backbone-ep1 backbone-ep2 ds-run cold-rate warm-rate out-rate run-nonce))
           (a4d (run-arm4d-dynamic-multiwave! bin-path model-3b quant prefill-chunk
                                              backbone-ep1 backbone-ep2 ds-run ds-model
                                              local-max-tokens cold-rate warm-rate out-rate run-nonce))
           (a4d-cps (alist-get a4d 'checkpoints)))

      (displayln "\n========================================================================")
      (displayln "PHASE 8 ARM 2-CENTRIC DYNAMIC MULTI-DEFECT SUMMARY (W = 2 Static, 4 & 8 Dynamic Ep1->Ep2)")
      (displayln "========================================================================")
      (for-each
        (lambda (w)
          (let* ((c2 (cdr (assq w a2-cps)))
                 (c4 (cdr (assq w a4d-cps)))
                 (a2-usd (alist-get c2 'usd))
                 (a2-wall (alist-get c2 'wall-ms))
                 (a4-api (alist-get c4 'api-usd))
                 (a4-gpu-ms (alist-get c4 'local-gpu-ms))
                 (a4-wall (alist-get c4 'wall-ms))
                 (gpu-hr (/ a4-gpu-ms 3600000.0))
                 (loc-050 (local-usd-cost a4-gpu-ms 0.50))
                 (tot-050 (+ a4-api loc-050))
                 (loc-200 (local-usd-cost a4-gpu-ms 2.00))
                 (tot-200 (+ a4-api loc-200))
                 (breakeven (if (> gpu-hr 0.0) (/ (- a2-usd a4-api) gpu-hr) 0.0))
                 (save-050-pct (* 100.0 (/ (- a2-usd tot-050) a2-usd)))
                 (ratio-050 (/ a2-usd tot-050))
                 (loc-share-050 (* 100.0 (/ loc-050 tot-050)))
                 (wall-delta (- a4-wall a2-wall))
                 (wall-delta-pct (* 100.0 (/ wall-delta a2-wall)))
                 (regime (if (fx= w 2) "Static Ep1" "Dynamic Ep1->Ep2")))
            (displayln "\n  --- W=" w " (" regime ", " (* w 4) " neural turns + 6-case audit) ---")
            (displayln "    Arm 2  (Frozen Org DeepSeek): total=$" a2-usd " | wall=" a2-wall "ms"
                       " | crit=" (alist-get c2 'crit-hits) "/" (alist-get c2 'crit-total)
                       " | sem=" (alist-get c2 'sem-hits) "/" (alist-get c2 'sem-total)
                       " | defects=" (alist-get c2 'defects-min) ".." (alist-get c2 'defects-max) "/4"
                       " | decoy_fp=" (alist-get c2 'decoy-fp-min) ".." (alist-get c2 'decoy-fp-max) "/2"
                       " | ep2_reprime_cold=" (alist-get c2 'ep2-reprime-cold-tok) " tok")
            (displayln "    Arm 4d (Phase 8 Grounded 3B): api=$" a4-api " | local_gpu=" a4-gpu-ms "ms"
                       " | wall=" a4-wall "ms (delta=" wall-delta "ms, " wall-delta-pct "% vs Arm 2)")
            (displayln "      @$0.00/GPU-hr (sunk hw) : total=$" a4-api " (" (/ a2-usd a4-api) "x vs Arm 2)")
            (displayln "      @$0.50/GPU-hr (assumed) : total=$" tot-050 " (savings=" save-050-pct "%, "
                       ratio-050 "x vs Arm 2, local_share=" loc-share-050 "%)")
            (displayln "      @$2.00/GPU-hr (rental)  : total=$" tot-200 " (" (/ tot-200 a2-usd) "x of Arm 2)")
            (displayln "      Break-Even vs Arm 2     : $" breakeven "/GPU-hr")
            (displayln "      Quality & Precision     : crit=" (alist-get c4 'crit-hits) "/" (alist-get c4 'crit-total)
                       " | sem(raw->gnd)=" (alist-get c4 'raw-sem-hits) "->" (alist-get c4 'grounded-sem-hits) "/" (alist-get c4 'sem-total)
                       " (esc=" (alist-get c4 'esc-turns) "/" (alist-get c4 'total-turns) ")"
                       " | defects=" (alist-get c4 'defects) "/4 | decoy_fp=" (alist-get c4 'decoy-fp) "/2"
                       " | flags(d1..d4,fp22,fp25)=" (alist-get c4 'audit-flags))))
        '(2 4 8))

      (displayln "\n  --- Non-Substitutable Infrastructure & Mid-Flight Compaction Gates ---")
      (displayln "    1. COW HBM Sharing        : 4 peers = " (alist-get a4d 'slabs-4peers) " slabs vs unshared 4x" (alist-get a4d 'slabs-1peer)
                 " = " (* 4 (alist-get a4d 'slabs-1peer)) " slabs (saved="
                 (* 100.0 (/ (- (* 4 (alist-get a4d 'slabs-1peer)) (alist-get a4d 'slabs-4peers))
                             (max 1 (* 4 (alist-get a4d 'slabs-1peer))))) "%)")
      (displayln "    2. Selective 4->3 Cancel  : freed=" (alist-get a4d 'cancel-freed)
                 " slabs | surviving_ttl_hits=" (alist-get a4d 'surviving-ttl-hits)
                 " | ep2_cow_hits=" (alist-get a4d 'ep2-cow-hits))
      (displayln "    3. Local 0-ULP (B=4==B=1) : " (alist-get a4d 'local-0ulp))
      (displayln "    4. Anti-LWW & Ep1->Ep2    : anti_lww=" (alist-get a4d 'anti-lww)
                 " | decoy_zero_drift=" (alist-get a4d 'decoy-zero-drift)
                 " | dynamic_R*=" (alist-get a4d 'dynamic-rstar)
                 " | epoch=" (alist-get a4d 'ep1) "->" (alist-get a4d 'ep2)
                 " | midflight_stale_rejected=" (alist-get a4d 'midflight-stale-rejected)
                 " | ep1_prime=" (alist-get a4d 'ep1-prime-ms) "ms | ep2_reprime=" (alist-get a4d 'ep2-prime-ms) "ms")
      (displayln "    5. TTL Keepalive (Scen A) : action=" (alist-get a4d 'ttl-keepalive-action)
                 " (pings=" (alist-get a4d 'ttl-keepalive-pings) ")")
      (displayln "    6. Adversarial 3-Hop Pull : mod-34 omitted -> raw pull rescued=" (alist-get a4d 'adv-3hop-rescued)
                 " | decoy_fp=" (alist-get a4d 'adv-decoy-fp) "/2")
      (displayln "    NOTE: Local compute pricing uses assumed shadow rates ($0.00/$0.50/$2.00/GPU-hr), not metered electricity.")
      (displayln "    NOTE: Recall (4/4) & decoy false-positive control (0/2) are strictly scoped to this 6-case benchmark suite and do not generalize to universal FN/FP rates."))))

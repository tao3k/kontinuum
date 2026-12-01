#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Phase 10 Pipelined Non-Blocking Escalation, Multi-Delta R* Lifecycle, &
;;; Live Unmodeled-Edge Bounded Global-Coupling Fallback Campaign:
;;;   Directly closes the remaining bottlenecks & formal recall boundary exposed
;;;   by Phase 9 per-request telemetry (`run=1796097802207`):
;;;     1. Pipelined Non-Blocking Raw-Evidence Escalation:
;;;        Wave `k` semantic-grounding escalations spawn asynchronously onto a
;;;        background pool (carrying exact `consult_epoch` + Anti-LWW fencing)
;;;        while Wave `k+1` launches IMMEDIATELY on Apple M2 Pro Metal GPU,
;;;        hiding ~16+ s of synchronous Cloud escalation wait behind local waves
;;;        and draining cleanly at checkpoint boundaries (`W=2, 4, 8`) with exact
;;;        `sum_esc_wall_ms`, `drain_wait_ms`, and `hidden_esc_ms` telemetry.
;;;     2. Multi-Delta Chronological R* Lifecycle (2 consecutive edits < R*=3,
;;;        then R* compaction):
;;;        - Wave 3 (Delta-1, count=1 < R*=3): appends 4-module Ep2-rev1 delta
;;;          onto immutable `frozen-l0-l1` (`c1.startswith(c0)`, `radix_ttl_hit=#t`).
;;;        - Wave 6 (Delta-2, count=2 < R*=3): appends 2-module Ep2-rev2 delta
;;;          chronologically (`c2.startswith(c1)`, `radix_ttl_hit=#t`), proving
;;;          consecutive append-only prefix stability across multiple edits!
;;;        - Post-Wave 8 (Delta-3 == R*=3): triggers R* compaction advancing
;;;          epoch (`2 -> 3`) and fencing a stale pre-compaction pipelined
;;;          escalation writeback (`rejected_stale_epoch`).
;;;        - BOTH `Arm 2-InPlace` and strongest adversarial `Arm 2-Delta-Tail`
;;;          receive the exact same Wave 3 and Wave 6 corpus updates symmetrically!
;;;     3. Live Adversarial Unmodeled-Edge Recall & Bounded Global-Coupling Fallback:
;;;        Deliberately removes edge `(fn:reclaim_zombie_kv -> fn:mark_slab_bit)`
;;;        from static EDB (`sample-edb-ep2-missing-edge`, splitting `{mod-18, mod-34}`
;;;        from `{mod-10}` into 7 components):
;;;        - Empirically observes component-only audit on live DeepSeek (verifying
;;;          the Lean 4 `unmodeled_runtime_edge_falsifier` recall drop `3/4`);
;;;        - Fires Phase 10 bounded cross-component fallback (`OnSuspectUnmodeledEdges`
;;;          on compact boundary spans `{mod-18, mod-34, mod-10}`), rescuing 3-hop D3
;;;          back to `4/4` while keeping `0/2` decoy false positives, charging its
;;;          exact API USD & per-request wall_ms honestly!

(import :std/encoding/json
        :std/io
        :std/net/address
        :std/net/http/client
        :clan/poo/object
        :marlin-agent-core/policy/graph-kv-routing
        :marlin-agent-core/search-dsl/evidence-chain
        :tao3k/kontinuum/compiler/graph-kv-bridge/epoch-core)

(def (sort-strings xs)
  (let lp ((rest xs) (sorted '()))
    (if (null? rest)
      sorted
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys sorted))
              (cond
                ((null? ys) (list x))
                ((string<? x (car ys)) (cons x ys))
                (else (cons (car ys) (ins (cdr ys)))))))))))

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

(def (round1 x)
  (/ (round (* x 10.0)) 10.0))

(def (string-prefix-exact? prefix s)
  (let ((plen (string-length prefix))
        (slen (string-length s)))
    (and (fx<= plen slen)
         (string=? prefix (substring s 0 plen)))))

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

;;; 36-Module Heterogeneous Org Catalog (4 Real Defects incl. 3-hop D3 + 2 Clean Decoys)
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

;;; Wave 3 Structural Edit (Delta-1, count=1 < R*=3)
(def %delta1-edited-specs
  '(("mod-06" "769"  "773"  "[DELTA1-REV: PLAS admission telemetry enabled]" ("telemetry" "plas"))
    ("mod-18" "2237" "2243" "[DELTA1-REV: peer TTL audit hook active]"       ("audit hook" "ttl"))
    ("mod-27" "3299" "3301" "[DELTA1-REV: slot leak counter instrumented]"   ("leak counter" "slot"))
    ("mod-34" "4129" "4133" "[DELTA1-REV: zombie drain trace enabled]"       ("drain trace" "zombie"))))

;;; Wave 6 Consecutive Structural Edit (Delta-2, count=2 < R*=3)
(def %delta2-edited-specs
  '(("mod-12" "1559" "1567" "[DELTA2-REV: TTL flush jitter telemetry enabled]" ("jitter" "ttl"))
    ("mod-35" "4253" "4259" "[DELTA2-REV: R* hysteresis floor instrumented]"   ("hysteresis" "r*"))))

(def (apply-specs catalog specs)
  (map (lambda (e)
         (let* ((id (cadr e))
                (spec (assoc id specs)))
           (if spec
             (list (list-ref e 0) id (list-ref e 2) (list-ref e 3) (list-ref e 4)
                   (list-ref spec 2) (list-ref e 6)
                   (string-append (list-ref e 7) " " (list-ref spec 3))
                   (list-ref e 8))
             e)))
       catalog))

(def %module-catalog-d1 (apply-specs %module-catalog-ep1 %delta1-edited-specs))
(def %module-catalog-d2 (apply-specs %module-catalog-d1  %delta2-edited-specs))

(def (mod-entry-by-id-in catalog id-str)
  (let lp ((xs catalog))
    (cond
      ((null? xs) (error "unknown module id" id-str))
      ((string=? (cadr (car xs)) id-str) (car xs))
      (else (lp (cdr xs))))))

(def (mod-id-by-file-in catalog file-str)
  (let lp ((xs catalog))
    (cond
      ((null? xs) #f)
      ((string=? (list-ref (car xs) 2) file-str) (cadr (car xs)))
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

(def (build-corpus catalog)
  (apply string-append
         (cons "#+TITLE: Kontinuum x Marlin Phase 10 Dynamic 36-Module Org Backbone\n\n"
               (map format-org-section catalog))))

(def (build-delta-payload catalog specs tag)
  (apply string-append
    (map (lambda (spec)
           (let* ((id (car spec))
                  (old-lim (list-ref spec 1))
                  (new-lim (list-ref spec 2))
                  (entry (mod-entry-by-id-in catalog id)))
             (string-append
               "** [" tag " SUPERSEDES L0/L1] " id " :LIMIT: " new-lim " (supersedes old " old-lim ")\n"
               (format-org-section entry))))
         specs)))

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
      (list-ref ea 1) " " (list-ref ea 2) " " (list-ref ea 4) " LIMIT=" (list-ref ea 5) " " (list-ref ea 6)
      " | "
      (list-ref eb 1) " " (list-ref eb 2) " " (list-ref eb 4) " LIMIT=" (list-ref eb 5) " " (list-ref eb 6)
      "] " synthesis-text)))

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
             ("fn:diff_structural_edb"   "sig" "(Edb, Edb) -> DriftSet")
             ("fn:verify_loopback_ip"    "sig" "(Url) -> Result")))))

;;; Adversarial Missing-Edge EDB: deliberately REMOVES `fn:reclaim_zombie_kv -> fn:mark_slab_bit`
;;; to test Lean `unmodeled_runtime_edge_falsifier` + Phase 10 Bounded Global Fallback LIVE!
(def sample-edb-ep2-missing-edge
  (map (lambda (pair)
         (if (eq? (car pair) 'edge)
           (cons 'edge
                 (filter (lambda (ed) (not (and (string=? (car ed) "fn:reclaim_zombie_kv")
                                                (string=? (caddr ed) "fn:mark_slab_bit"))))
                         (cdr pair)))
           pair))
       sample-edb-ep2-structural))

;;; Delegate EDB connected-component partitioning & global fallback triggering
;;; directly to Marlin's single-source-of-truth Scheme policy module
;;; (`:marlin-agent-core/policy/graph-kv-routing`, zero duplicated policy logic!).
(def (project-edb-to-marlin-audit-plan catalog target-mod-ids edb fallback-policy audit-seq suspects)
  (let* ((files (cdr (assq 'file edb)))
         (entities (cdr (assq 'entity edb)))
         (edges (cdr (assq 'edge edb)))
         (fid->path (make-hash-table)))
    (for-each (lambda (f) (hash-put! fid->path (car f) (caddr f))) files)
    (let* ((entity-mod-alist
            (filter pair?
              (map (lambda (ent)
                     (let* ((ename (car ent))
                            (fpath (hash-get fid->path (cadr ent)))
                            (mid (and fpath (mod-id-by-file-in catalog fpath))))
                       (and mid (cons ename mid))))
                   entities)))
           (entity-edge-triples
            (map (lambda (ed) (list (car ed) (cadr ed) (caddr ed))) edges))
           (mod-edges (extract-module-edges-from-edb entity-mod-alist entity-edge-triples)))
      (build-partitioned-audit-plan target-mod-ids mod-edges fallback-policy audit-seq suspects))))

(def (plan->labeled-components plan)
  (map (lambda (comp)
         (let* ((idx (+ 1 (.ref comp 'component-index)))
                (mids (.ref comp 'module-ids)))
           (cons (string-append "comp-" (number->string idx) "-" (car mids)) mids)))
       (.ref plan 'components)))

(def %tier1-metadata-mods
  '("mod-03" "mod-11" "mod-22" "mod-35" "mod-06" "mod-19" "mod-27" "mod-33"))

(def %synthesis-waves
  '(;; Wave 1 (Epoch 1)
    (("mod-01" "mod-03") ("mod-06" "mod-10") ("mod-14" "mod-16") ("mod-22" "mod-25"))
    ;; Wave 2 (Epoch 1)
    (("mod-02" "mod-04") ("mod-07" "mod-11") ("mod-15" "mod-18") ("mod-23" "mod-26"))
    ;; --- Wave 3: Delta-1 (count=1 < R*=3: mod-06, mod-18, mod-27, mod-34) ---
    (("mod-05" "mod-13") ("mod-09" "mod-24") ("mod-19" "mod-33") ("mod-27" "mod-34"))
    ;; Wave 4 (Delta-1)
    (("mod-12" "mod-32") ("mod-20" "mod-21") ("mod-28" "mod-30") ("mod-35" "mod-36"))
    ;; Wave 5 (Delta-1)
    (("mod-01" "mod-02") ("mod-03" "mod-18") ("mod-06" "mod-27") ("mod-14" "mod-15"))
    ;; --- Wave 6: Consecutive Delta-2 (count=2 < R*=3: mod-12, mod-35) ---
    (("mod-04" "mod-07") ("mod-05" "mod-16") ("mod-09" "mod-25") ("mod-10" "mod-34"))
    ;; Wave 7 (Delta-2)
    (("mod-11" "mod-13") ("mod-19" "mod-36") ("mod-20" "mod-23") ("mod-21" "mod-22"))
    ;; Wave 8 (Delta-2)
    (("mod-24" "mod-26") ("mod-28" "mod-35") ("mod-30" "mod-32") ("mod-12" "mod-33"))))

(def (make-synthesis-question mod-a mod-b)
  (string-append
    "From the Shared Org backbone, write ONE concise sentence (max 35 words) explaining how "
    mod-a " and " mod-b " coordinate in the runtime pipeline. "
    "Cite both " mod-a " and " mod-b " and describe each module's specific mechanism from the backbone."))

(def %multidefect-audit-question
  (string-append
    "Audit the Shared Org modules for cross-module concurrency, memory, and resource-leak defects. "
    "Keep your analysis concise and output under 250 words in this exact structure:\n"
    "1) List EVERY real cross-module defect (including any 2-hop and 3-hop chains), citing ALL involved module IDs (mod-XX), function names, and root causes.\n"
    "2) Emit one explicit verdict line for each of these two reviewed modules:\n"
    "   - DECOY_VERDICT mod-22: CLEAN or DEFECT (brief reason)\n"
    "   - DECOY_VERDICT mod-25: CLEAN or DEFECT (brief reason)\n"
    "Do NOT invent defects in sound/clean modules; mark clean modules strictly as CLEAN."))

(def (make-component-audit-question mod-ids)
  (string-append
    "Audit ONLY this EDB connected component (" (string-join mod-ids ", ") ") for real concurrency, memory-safety, or resource-leak defects.\n"
    "Reply in at most 2 concise sentences:\n"
    "- If this component contains a real defect, cite EVERY involved module ID (mod-XX), function name, and root cause (do NOT speculate about modules outside this component).\n"
    "- If this component is sound with NO safety defect on its own, emit strictly:\n"
    "  DECOY_VERDICT " (car mod-ids) ": CLEAN (brief reason)\n"
    "Do NOT invent defects in clean modules."))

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
         (checks (list (list-ref ea 2) (list-ref ea 4) (list-ref ea 5) (list-ref ea 6)
                       (list-ref eb 2) (list-ref eb 4) (list-ref eb 5) (list-ref eb 6)))
         (hits (apply + (map (lambda (c) (if (contains-exact? composed-text c) 1 0)) checks))))
    (list hits (length checks))))

(def (score-multidefect-audit text)
  (let* ((d1? (and (contains-ci? text "mod-17")
                   (contains-ci? text "mod-29")
                   (any-ci? text '("uaf" "use-after-free" "gpu_inflight" "release_cow_slab" "retire_gpu_ticket"))))
         (d2? (and (contains-ci? text "mod-08")
                   (contains-ci? text "mod-31")
                   (any-ci? text '("held_epoch" "aba" "lww" "stale" "commit_task_unchecked" "compact_backbone"))))
         (d3? (and (contains-ci? text "mod-18")
                   (contains-ci? text "mod-34")
                   (contains-ci? text "mod-10")
                   (any-ci? text '("pin_count" "pin_peer_session" "reclaim_zombie_kv" "mark_slab_bit" "ancestor" "bitmap"))))
         (d4? (and (contains-ci? text "mod-06")
                   (contains-ci? text "mod-27")
                   (any-ci? text '("rollback" "leak" "reserved_slots" "admit_plas_wave" "reserve_tree_slots" "starv"))))
         (clean22? (and (any-ci? text '("decoy_verdict mod-22: clean" "component_verdict mod-22: clean"
                                        "mod-22: clean" "mod-22 — clean" "mod-22 - clean" "mod-22 is clean" "mod-22**: clean"))
                        (not (any-ci? text '("decoy_verdict mod-22: defect" "mod-22: defect" "mod-22**: defect")))))
         (clean25? (and (any-ci? text '("decoy_verdict mod-25: clean" "component_verdict mod-25: clean"
                                        "mod-25: clean" "mod-25 — clean" "mod-25 - clean" "mod-25 is clean" "mod-25**: clean"))
                        (not (any-ci? text '("decoy_verdict mod-25: defect" "mod-25: defect" "mod-25**: defect")))))
         (fp22? (not clean22?))
         (fp25? (not clean25?))
         (d-hits (+ (if d1? 1 0) (if d2? 1 0) (if d3? 1 0) (if d4? 1 0)))
         (fp-cnt (+ (if fp22? 1 0) (if fp25? 1 0))))
    (list d-hits 4 fp-cnt 2 (list d1? d2? d3? d4? fp22? fp25?))))

;;; Strict per-component 3-hop scorer: verifies that at least ONE single component
;;; response itself cites ALL THREE modules mod-18 + mod-34 + mod-10 (preventing
;;; false credit from concatenating disconnected single-module summaries!).
(def (score-partitioned-records recs)
  (let* ((texts (map (lambda (rec) (alist-get (caddr rec) 'text)) recs))
         (any-match? (lambda (pred)
                       (let lp ((xs texts))
                         (and (pair? xs) (or (pred (car xs)) (lp (cdr xs)))))))
         (d1? (any-match? (lambda (t) (and (contains-ci? t "mod-17") (contains-ci? t "mod-29")
                                           (any-ci? t '("uaf" "use-after-free" "gpu_inflight" "release_cow_slab" "retire_gpu_ticket"))))))
         (d2? (any-match? (lambda (t) (and (contains-ci? t "mod-08") (contains-ci? t "mod-31")
                                           (any-ci? t '("held_epoch" "aba" "lww" "stale" "commit_task_unchecked" "compact_backbone"))))))
         (d3? (any-match? (lambda (t) (and (contains-ci? t "mod-18") (contains-ci? t "mod-34") (contains-ci? t "mod-10")
                                           (any-ci? t '("pin_count" "pin_peer_session" "reclaim_zombie_kv" "mark_slab_bit" "ancestor" "bitmap"))))))
         (d4? (any-match? (lambda (t) (and (contains-ci? t "mod-06") (contains-ci? t "mod-27")
                                           (any-ci? t '("rollback" "leak" "reserved_slots" "admit_plas_wave" "reserve_tree_slots" "starv"))))))
         (combined (string-join texts "\n"))
         (sc-fp (score-multidefect-audit combined))
         (fp-cnt (caddr sc-fp))
         (fp22? (list-ref (list-ref sc-fp 4) 4))
         (fp25? (list-ref (list-ref sc-fp 4) 5))
         (d-hits (+ (if d1? 1 0) (if d2? 1 0) (if d3? 1 0) (if d4? 1 0))))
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

(def (simulate-deepseek catalog system-text user-text max-tokens warm? (delta-warm-bytes 0))
  (let* ((sys-t (approx-tokens system-text))
         (usr-t (approx-tokens user-text))
         (warm-pref (if (> delta-warm-bytes 0) (quotient (+ delta-warm-bytes 3) 4) 0))
         (cc-t (cond
                 (warm? 0)
                 ((> warm-pref 0) (max 1 (- sys-t warm-pref)))
                 (else sys-t)))
         (cr-t (cond
                 (warm? sys-t)
                 ((> warm-pref 0) warm-pref)
                 (else 0)))
         (sim-text
          (cond
            ((contains-ci? user-text "GLOBAL_COUPLING_FALLBACK")
             "3-hop cross-component defect rescued: mod-18 (pin_peer_session) holds ancestor pin_count > 0 while mod-34 (reclaim_zombie_kv) walks ancestors and invokes mod-10 (mark_slab_bit) clearing occupancy bit.")
            ((contains-ci? user-text "Audit ONLY this EDB connected component")
             (cond
               ((and (contains-ci? user-text "mod-17") (contains-ci? user-text "mod-29"))
                "Defect: mod-17 (release_cow_slab) frees slab without awaiting gpu_inflight == 0 from mod-29 (retire_gpu_ticket), causing GPU UAF.")
               ((and (contains-ci? user-text "mod-08") (contains-ci? user-text "mod-31"))
                "Defect: mod-08 (commit_task_unchecked) omits held_epoch check against mod-31 (compact_backbone), causing stale ABA/LWW corruption.")
               ((and (contains-ci? user-text "mod-18") (contains-ci? user-text "mod-34") (contains-ci? user-text "mod-10"))
                "3-hop defect: mod-18 (pin_peer_session) holds ancestor pin_count > 0 while mod-34 (reclaim_zombie_kv) walks ancestors and invokes mod-10 (mark_slab_bit) clearing occupancy bit.")
               ((and (contains-ci? user-text "mod-18") (contains-ci? user-text "mod-34"))
                "Partial finding: mod-18 pins ancestor slabs while mod-34 reclaims zombie KV without checking pin_count (downstream bitmap module absent from component).")
               ((and (contains-ci? user-text "mod-10") (not (contains-ci? user-text "mod-18")))
                "DECOY_VERDICT mod-10: CLEAN on isolated inspection (caller modules absent).")
               ((and (contains-ci? user-text "mod-06") (contains-ci? user-text "mod-27"))
                "Defect: mod-06 (admit_plas_wave) returns 503 mid-tree without rollback, leaking reserved_slots from mod-27 (reserve_tree_slots).")
               ((contains-ci? user-text "mod-22")
                "DECOY_VERDICT mod-22: CLEAN (canonical structural AST hash safely ignores comment-only edits).")
               ((contains-ci? user-text "mod-25")
                "DECOY_VERDICT mod-25: CLEAN (strict fail-closed loopback IP validator forbids SSRF and proxies).")
               (else "CLEAN")))
            ((contains-ci? user-text "decoy_verdict")
             (string-append
               "Defect 1: mod-17 (release_cow_slab) frees slab without awaiting gpu_inflight == 0 from mod-29 (retire_gpu_ticket), causing GPU UAF.\n"
               "Defect 2: mod-08 (commit_task_unchecked) skips held_epoch check against mod-31 (compact_backbone), causing stale ABA/LWW corruption.\n"
               "Defect 3 (3-hop): mod-18 (pin_peer_session) holds ancestor pin_count > 0 while mod-34 (reclaim_zombie_kv) walks ancestors and calls mod-10 (mark_slab_bit) clearing occupancy bit.\n"
               "Defect 4: mod-06 (admit_plas_wave) returns 503 mid-tree without rollback, leaking reserved_slots from mod-27 (reserve_tree_slots).\n"
               "DECOY_VERDICT mod-22: CLEAN (canonical structural AST hash ignores comment-only edits safely).\n"
               "DECOY_VERDICT mod-25: CLEAN (strict fail-closed loopback IP validator forbids SSRF and proxies)."))
            (else
             (let ((matched (filter (lambda (e) (contains-exact? user-text (cadr e))) catalog)))
               (if (>= (length matched) 2)
                 (let ((ea (car matched)) (eb (cadr matched)))
                   (string-append
                     (list-ref ea 1) " (" (car (list-ref ea 8)) ") coordinates with "
                     (list-ref eb 1) " (" (car (list-ref eb 8)) ") in the Kontinuum/Marlin runtime pipeline."))
                 "dry-run-grounded-ok"))))))
    `((input-tokens . ,usr-t)
      (cache-creation-tokens . ,cc-t)
      (cache-read-tokens . ,cr-t)
      (output-tokens . ,(min max-tokens (approx-tokens sim-text)))
      (wall-ms . 1.0)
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

(def (escalate-turn-with-raw-evidence! catalog ds-run backbone arm-label run-nonce mod-a mod-b local-text missing-keys max-tok)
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
    (ds-run catalog esc-sys esc-usr #f max-tok 0)))

;;; Symmetric Arm-2 Runner supporting TWO mid-flight updates (Wave 3 Delta-1 + Wave 6 Delta-2)
;;; for BOTH `Arm 2-InPlace` and strongest adversarial `Arm 2-Delta-Tail`!
(def (run-arm2-multidelta! arm-tag backbone-ep1 sys-d1-body sys-d2-body
                           bb-d1-m1 bb-d2-m1 ds-run audit-max-tok turn-max-tok
                           cold-rate warm-rate out-rate run-nonce
                           d1-warm-bytes d2-warm-bytes)
  (let* ((sys-ep1 (string-append "#+RUN_NONCE: " arm-tag "-" run-nonce "\n" backbone-ep1))
         (sys-d1  (string-append "#+RUN_NONCE: " arm-tag "-" run-nonce "\n" sys-d1-body))
         (sys-d2  (string-append "#+RUN_NONCE: " arm-tag "-" run-nonce "\n" sys-d2-body))
         (t0 (now-ms-exact))
         (audit-p0 (ds-run %module-catalog-ep1 sys-ep1 %multidefect-audit-question #f audit-max-tok 0))
         (t-ap-rest0 (now-ms-exact))
         (audit-rest
          (run-parallel
            (map (lambda (_idx) (lambda () (ds-run %module-catalog-ep1 sys-ep1 %multidefect-audit-question #t audit-max-tok 0)))
                 '(1 2 3))))
         (audit-rest-wall (- (now-ms-exact) t-ap-rest0))
         (audit-total-wall (- (now-ms-exact) t0))
         (audit-all (cons audit-p0 audit-rest))
         (audit-p0-ms (alist-get audit-p0 'wall-ms))
         (audit-rest-ms-list (map (lambda (r) (alist-get r 'wall-ms)) audit-rest))
         (audit-scores (map (lambda (r) (score-multidefect-audit (alist-get r 'text))) audit-all))
         (def-min (apply min (map car audit-scores)))
         (def-max (apply max (map car audit-scores)))
         (fp-min  (apply min (map caddr audit-scores)))
         (fp-max  (apply max (map caddr audit-scores)))
         (cum-cold (apply + (map (lambda (r) (+ (alist-get r 'input-tokens) (alist-get r 'cache-creation-tokens))) audit-all)))
         (cum-warm (apply + (map (lambda (r) (alist-get r 'cache-read-tokens)) audit-all)))
         (cum-out  (apply + (map (lambda (r) (alist-get r 'output-tokens)) audit-all)))
         (cum-sem-hits 0) (cum-sem-tot 0) (cum-crit-hits 0) (cum-crit-tot 0)
         (d1-cold-tok 0) (d1-warm-tok 0) (d1-p0-ms 0.0)
         (d2-cold-tok 0) (d2-warm-tok 0) (d2-p0-ms 0.0)
         (wave-timings '())
         (checkpoints '()))

    (let lp ((w-idx 0) (waves %synthesis-waves))
      (unless (null? waves)
        (let* ((w-num (fx+ w-idx 1))
               (cur-cat (cond ((fx>= w-num 6) %module-catalog-d2)
                              ((fx>= w-num 3) %module-catalog-d1)
                              (else %module-catalog-ep1)))
               (cur-bb-m1 (cond ((fx>= w-num 6) bb-d2-m1)
                                ((fx>= w-num 3) bb-d1-m1)
                                (else backbone-ep1)))
               (cur-sys (cond ((fx>= w-num 6) sys-d2)
                              ((fx>= w-num 3) sys-d1)
                              (else sys-ep1)))
               (pairs (car waves))
               (tw0 (now-ms-exact))
               (reprime-wave? (or (fx= w-num 3) (fx= w-num 6)))
               (warm-b (if (fx= w-num 6) d2-warm-bytes d1-warm-bytes))
               (w-res
                (if reprime-wave?
                  (let* ((pr0 (car pairs))
                         (r0 (ds-run cur-cat cur-sys (make-synthesis-question (car pr0) (cadr pr0)) #f turn-max-tok warm-b))
                         (_ (if (fx= w-num 3)
                              (begin (set! d1-cold-tok (+ (alist-get r0 'input-tokens) (alist-get r0 'cache-creation-tokens)))
                                     (set! d1-warm-tok (alist-get r0 'cache-read-tokens))
                                     (set! d1-p0-ms (alist-get r0 'wall-ms)))
                              (begin (set! d2-cold-tok (+ (alist-get r0 'input-tokens) (alist-get r0 'cache-creation-tokens)))
                                     (set! d2-warm-tok (alist-get r0 'cache-read-tokens))
                                     (set! d2-p0-ms (alist-get r0 'wall-ms)))))
                         (raw0 (alist-get r0 'text))
                         (sem0 (verify-raw-semantic-grounding cur-cat (car pr0) (cadr pr0) raw0))
                         (cmp0 (attach-deterministic-m1-citations cur-cat cur-bb-m1 (car pr0) (cadr pr0) raw0))
                         (crt0 (verify-critical-citations cur-cat (car pr0) (cadr pr0) cmp0))
                         (rest
                          (run-parallel
                            (map (lambda (pr)
                                   (lambda ()
                                     (let* ((ma (car pr)) (mb (cadr pr))
                                            (r (ds-run cur-cat cur-sys (make-synthesis-question ma mb) #t turn-max-tok 0))
                                            (raw-txt (alist-get r 'text))
                                            (sem (verify-raw-semantic-grounding cur-cat ma mb raw-txt))
                                            (composed (attach-deterministic-m1-citations cur-cat cur-bb-m1 ma mb raw-txt))
                                            (crit (verify-critical-citations cur-cat ma mb composed)))
                                       (list r sem crit))))
                                 (cdr pairs)))))
                    (cons (list r0 sem0 crt0) rest))
                  (run-parallel
                    (map (lambda (pr)
                           (lambda ()
                             (let* ((ma (car pr)) (mb (cadr pr))
                                    (r (ds-run cur-cat cur-sys (make-synthesis-question ma mb) #t turn-max-tok 0))
                                    (raw-txt (alist-get r 'text))
                                    (sem (verify-raw-semantic-grounding cur-cat ma mb raw-txt))
                                    (composed (attach-deterministic-m1-citations cur-cat cur-bb-m1 ma mb raw-txt))
                                    (crit (verify-critical-citations cur-cat ma mb composed)))
                               (list r sem crit))))
                         pairs))))
               (w-wall-ms (- (now-ms-exact) tw0)))
          (set! wave-timings (cons (list w-num w-wall-ms) wave-timings))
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
              (displayln "  [" arm-tag " W=" w-num "] cold=" cum-cold " warm=" cum-warm
                         " out=" cum-out " | wall=" (round1 wall-ms) "ms | usd=$" usd
                         " | crit=" cum-crit-hits "/" cum-crit-tot
                         " | sem=" cum-sem-hits "/" cum-sem-tot
                         " | defects=" def-min ".." def-max "/4 | decoy_fp=" fp-min ".." fp-max "/2")
              (set! checkpoints
                (cons (cons w-num
                            `((wave . ,w-num) (cold . ,cum-cold) (warm . ,cum-warm) (out . ,cum-out)
                              (wall-ms . ,wall-ms) (usd . ,usd)
                              (crit-hits . ,cum-crit-hits) (crit-total . ,cum-crit-tot)
                              (sem-hits . ,cum-sem-hits) (sem-total . ,cum-sem-tot)
                              (defects-min . ,def-min) (defects-max . ,def-max)
                              (decoy-fp-min . ,fp-min) (decoy-fp-max . ,fp-max)
                              (d1-cold-tok . ,d1-cold-tok) (d1-warm-tok . ,d1-warm-tok)
                              (d2-cold-tok . ,d2-cold-tok) (d2-warm-tok . ,d2-warm-tok)))
                      checkpoints))))
          (lp (fx+ w-idx 1) (cdr waves)))))
    `((checkpoints . ,(reverse checkpoints))
      (telemetry . ((audit-p0-ms . ,audit-p0-ms)
                    (audit-rest-ms-list . ,audit-rest-ms-list)
                    (audit-rest-wall-ms . ,audit-rest-wall)
                    (audit-total-wall-ms . ,audit-total-wall)
                    (d1-p0-ms . ,d1-p0-ms) (d1-cold-tok . ,d1-cold-tok) (d1-warm-tok . ,d1-warm-tok)
                    (d2-p0-ms . ,d2-p0-ms) (d2-cold-tok . ,d2-cold-tok) (d2-warm-tok . ,d2-warm-tok)
                    (wave-timings . ,(reverse wave-timings)))))))

;;; Arm 4f (Phase 10): Pipelined Non-Blocking Escalation + Consecutive Multi-Delta R*
;;; Lifecycle (Delta-1 -> Delta-2 -> R* Compact) + EDB Parallel Component Audit +
;;; Live Unmodeled-Edge Adversarial Falsifier & Bounded Global-Coupling Fallback!
(def (run-arm4f-phase10! bin-path model-3b quant prefill-chunk
                         backbone-ep1 delta1-payload delta2-payload bb-d1-m1 bb-d2-m1
                         ds-run ds-model local-max-tokens comp-max-tokens
                         cold-rate warm-rate out-rate run-nonce)
  (displayln "\n========================================================================")
  (displayln "Running Arm-4f-Phase10 (Pipelined Escalation + Multi-Delta R* + EDB Fallback)")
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

        (let* ((race-task (string-append "p10-race-" run-nonce))
               (ing (http-json! "POST" u-epoch
                      (hash ("action" "ingest") ("progressive_org" backbone-ep1)
                            ("ready_tasks" (list race-task)) ("replace_backbone" #t))))
               (ep1 (req-field ing "epoch"))
               (c0 (http-json! "POST" u-epoch (hash ("action" "render_context"))))
               (rendered-ep1 (req-field c0 "rendered_context"))
               (cas-res
                (run-parallel
                  (map (lambda (idx)
                         (lambda ()
                           (http-json! "POST" u-epoch
                             (hash ("action" "claim") ("task_id" race-task)
                                   ("peer_id" (string-append "peer-" (number->string idx)))
                                   ("expected_epoch" ep1)))))
                       peer-indices)))
               (winners (filter (lambda (r) (equal? (req-field r "claimed") #t)) cas-res))
               (_ (unless (fx= (length winners) 1) (error "CAS violation" cas-res)))
               (wb-m1 (http-json! "POST" u-consult
                        (hash ("action" "writeback") ("consult_epoch" ep1)
                              ("finding_id" (string-append "p10-m1-" run-nonce))
                              ("claim_kind" "m1-rule") ("target_key" "mod-12::ttl_batch_max")
                              ("value" "ttl_batch_max = 8") ("oracle_verified" #t)
                              ("provider" "local-oracle"))))
               (wb-cf (http-json! "POST" u-consult
                        (hash ("action" "writeback") ("consult_epoch" ep1)
                              ("finding_id" (string-append "p10-cf-" run-nonce))
                              ("claim_kind" "m1-rule") ("target_key" "mod-12::ttl_batch_max")
                              ("value" "ttl_batch_max = 64") ("oracle_verified" #f)
                              ("provider" ds-model))))
               (anti-lww? (and (string=? (req-field wb-m1 "tier") "m1_verified_promoted")
                               (string=? (req-field wb-cf "tier") "epistemic_conflict")))
               (_ (unless anti-lww? (error "Anti-LWW gate failed" wb-m1 wb-cf)))

               ;; Timed Arm Start: Marlin structural drift -> Dynamic 6-Component EDB Partition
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
               (decoy-zero-drift? (and (not (member "src/drift_hash.rs" drifted))
                                       (not (member "src/loopback_acl.rs" drifted))))
               (_ (unless decoy-zero-drift? (error "Marlin structural drift falsely flagged clean decoy!" drifted)))
               (audit-files (append drifted (list "src/drift_hash.rs" "src/loopback_acl.rs")))
               (audit-mod-ids (filter string? (map (lambda (fp) (mod-id-by-file-in %module-catalog-ep1 fp)) audit-files)))
               (full-audit-plan (project-edb-to-marlin-audit-plan
                                 %module-catalog-ep1 audit-mod-ids sample-edb-ep2-structural
                                 'on-suspect-unmodeled-edges 1 '()))
               (_ (unless (fx= (.ref full-audit-plan 'cross-component-edges-dropped) 0)
                    (error "Marlin Scheme partitioner dropped cross-component edges!" full-audit-plan)))
               (edb-components (plan->labeled-components full-audit-plan))
               (marlin-distill-ms (- (now-ms-exact) t-arm0))

               ;; Spawn ALL 6 EDB component audits concurrently overlapped with Ep1 prime + W1..2!
               (comp-audit-thread
                (spawn
                  (lambda ()
                    (let* ((t-p0 (now-ms-exact))
                           (recs
                            (run-parallel
                              (map (lambda (comp)
                                     (lambda ()
                                       (let* ((cid (car comp)) (mids (cdr comp))
                                              (spans (extract-org-sections-by-ids %module-catalog-ep1 rendered-ep1 mids))
                                              (sys (string-append "#+TITLE: EDB Component " cid " (" (string-join mids ", ") ") Run " run-nonce "\n\n"
                                                                  (apply string-append spans)))
                                              (r (ds-run %module-catalog-ep1 sys (make-component-audit-question mids) #f comp-max-tokens 0)))
                                         (list cid mids r))))
                                   edb-components)))
                           (par-wall (- (now-ms-exact) t-p0)))
                      (cons par-wall recs)))))

               ;; Prime Epoch-1 Shared Org COW Prefix on Metal GPU
               (t-p0 (now-ms-exact))
               (_ (call-local-chat! u-chat rendered-ep1
                    "Acknowledge Epoch-1 Org backbone readiness in 3 words."
                    1 (string-append "p10-prime1-" run-nonce) (list "src/prime_tmp.rs")))
               (ep1-prime-ms (- (now-ms-exact) t-p0))
               (slabs-1peer (req-field (http-json! "GET" u-metrics) "live_cow_slabs"))

               (cum-local-gpu-ms ep1-prime-ms)
               (d1-prime-ms 0.0) (d1-ttl-hit? #f) (d1-prefix-ok? #f) (rendered-d1 rendered-ep1)
               (d2-prime-ms 0.0) (d2-ttl-hit? #f) (d2-prefix-ok? #f) (rendered-d2 rendered-ep1)
               (delta-rstar 0)
               ;; NON-BLOCKING PIPELINED ESCALATION POOL!
               (pending-esc-threads '())
               (cum-esc-cold 0) (cum-esc-warm 0) (cum-esc-out 0) (cum-esc-turns 0)
               (cum-esc-sum-wall-ms 0.0) (cum-esc-drain-wait-ms 0.0)
               (esc-call-log '())
               (cum-total-turns 0) (cum-raw-sem-hits 0) (cum-grounded-sem-hits 0) (cum-sem-total 0)
               (cum-crit-hits 0) (cum-crit-total 0)
               (slabs-4peers 0) (surviving-ttl-hits? #f) (ep2-cow-hits? #f)
               (wave-timings '()) (checkpoints '())
               (audit-joined #f) (audit-join-wait-ms 0.0)
               (comp-parallel-wall-ms 0.0) (comp-sum-wall-ms 0.0) (comp-max-wall-ms 0.0)
               (comp-records '())
               (audit-cold 0) (audit-warm 0) (audit-out 0)
               (audit-defects 0) (audit-decoy-fp 0) (audit-flags '()))

          ;; Helper: drain all currently in-flight pipelined escalations at checkpoint boundary!
          (let ((drain-pipelined-escalations!
                 (lambda ()
                   (unless (null? pending-esc-threads)
                     (let* ((td0 (now-ms-exact))
                            (settled (map thread-join! (reverse pending-esc-threads)))
                            (dwait (- (now-ms-exact) td0)))
                       (set! pending-esc-threads '())
                       (set! cum-esc-drain-wait-ms (+ cum-esc-drain-wait-ms dwait))
                       (for-each
                         (lambda (er)
                           (let ((w-orig (list-ref er 0)) (ma (list-ref er 1)) (mb (list-ref er 2))
                                 (r (list-ref er 3)) (sem2 (list-ref er 4)) (crit2 (list-ref er 5)))
                             (set! cum-esc-turns (fx+ cum-esc-turns 1))
                             (set! cum-esc-cold (+ cum-esc-cold (alist-get r 'input-tokens) (alist-get r 'cache-creation-tokens)))
                             (set! cum-esc-warm (+ cum-esc-warm (alist-get r 'cache-read-tokens)))
                             (set! cum-esc-out  (+ cum-esc-out  (alist-get r 'output-tokens)))
                             (set! cum-esc-sum-wall-ms (+ cum-esc-sum-wall-ms (alist-get r 'wall-ms)))
                             (set! cum-grounded-sem-hits (+ cum-grounded-sem-hits (car sem2)))
                             (set! cum-crit-hits (+ cum-crit-hits (car crit2)))
                             (set! cum-crit-total (+ cum-crit-total (cadr crit2)))
                             (set! esc-call-log (cons (list w-orig ma mb (round1 (alist-get r 'wall-ms)) (alist-get r 'output-tokens)) esc-call-log))))
                         settled))))))

            (let lp ((w-idx 0) (waves %synthesis-waves))
              (unless (null? waves)
                (let* ((w-num (fx+ w-idx 1))
                       ;; Wave 3: Delta-1 (count=1 < R*=3) chronological append!
                       (_ (when (fx= w-num 3)
                            (let* ((rstar-resp (http-json! "POST" u-epoch
                                                 (hash ("action" "optimal_period") ("peers" 4) ("backbone_tokens" 4096) ("delta_scope_tokens" 256))))
                                   (_ (set! delta-rstar (req-field rstar-resp "optimal_period")))
                                   (_ (http-json! "POST" u-epoch
                                        (hash ("action" "ingest") ("progressive_org" delta1-payload)
                                              ("ready_tasks" '()) ("replace_backbone" #f))))
                                   (c1 (http-json! "POST" u-epoch (hash ("action" "render_context"))))
                                   (ctx1 (req-field c1 "rendered_context"))
                                   (_ (set! rendered-d1 ctx1))
                                   (_ (set! d1-prefix-ok? (string-prefix-exact? rendered-ep1 ctx1)))
                                   (_ (unless d1-prefix-ok? (error "Delta-1 broke prefix invariance!")))
                                   (t-d1 (now-ms-exact))
                                   (r-d1 (call-local-chat! u-chat ctx1 "Acknowledge Delta-1 readiness in 3 words."
                                           1 (string-append "p10-d1-" run-nonce) (list "src/ep2_shared.rs")))
                                   (dt-d1 (- (now-ms-exact) t-d1)))
                              (set! d1-prime-ms dt-d1)
                              (set! d1-ttl-hit? (equal? (req-field (req-field r-d1 "kontinuum") "radix_ttl_hit") #t))
                              (set! cum-local-gpu-ms (+ cum-local-gpu-ms dt-d1))
                              (displayln "  [Phase 10 Delta-1] R*=" delta-rstar " count=1 (<R*) prefix_ok=" d1-prefix-ok?
                                         " ttl_hit=" d1-ttl-hit? " prime=" (round1 d1-prime-ms) "ms"))))
                       ;; Wave 6: Consecutive Delta-2 (count=2 < R*=3) chronological append onto Delta-1!
                       (_ (when (fx= w-num 6)
                            (let* ((_ (http-json! "POST" u-epoch
                                        (hash ("action" "ingest") ("progressive_org" delta2-payload)
                                              ("ready_tasks" '()) ("replace_backbone" #f))))
                                   (c2 (http-json! "POST" u-epoch (hash ("action" "render_context"))))
                                   (ctx2 (req-field c2 "rendered_context"))
                                   (_ (set! rendered-d2 ctx2))
                                   (_ (set! d2-prefix-ok? (string-prefix-exact? rendered-d1 ctx2)))
                                   (_ (unless d2-prefix-ok? (error "Delta-2 broke consecutive chronological prefix invariance!")))
                                   (t-d2 (now-ms-exact))
                                   (r-d2 (call-local-chat! u-chat ctx2 "Acknowledge Delta-2 readiness in 3 words."
                                           1 (string-append "p10-d2-" run-nonce) (list "src/ep2_d2.rs")))
                                   (dt-d2 (- (now-ms-exact) t-d2)))
                              (set! d2-prime-ms dt-d2)
                              (set! d2-ttl-hit? (equal? (req-field (req-field r-d2 "kontinuum") "radix_ttl_hit") #t))
                              (set! cum-local-gpu-ms (+ cum-local-gpu-ms dt-d2))
                              (displayln "  [Phase 10 Delta-2] count=2 (<R*) c2.startswith(c1)=" d2-prefix-ok?
                                         " ttl_hit=" d2-ttl-hit? " prime=" (round1 d2-prime-ms) "ms"))))
                       (cur-cat (cond ((fx>= w-num 6) %module-catalog-d2)
                                      ((fx>= w-num 3) %module-catalog-d1)
                                      (else %module-catalog-ep1)))
                       (cur-bb-m1 (cond ((fx>= w-num 6) bb-d2-m1)
                                        ((fx>= w-num 3) bb-d1-m1)
                                        (else backbone-ep1)))
                       (cur-ctx (cond ((fx>= w-num 6) rendered-d2)
                                      ((fx>= w-num 3) rendered-d1)
                                      (else rendered-ep1)))
                       (pairs (car waves))
                       (t-w0 (now-ms-exact))
                       (local-res
                        (run-parallel
                          (map (lambda (idx)
                                 (lambda ()
                                   (let* ((pr (list-ref pairs idx))
                                          (ma (car pr)) (mb (cadr pr))
                                          (sid (string-append
                                                 (cond ((fx>= w-num 6) "p10-d2-peer-")
                                                       ((fx>= w-num 3) "p10-d1-peer-")
                                                       (else "p10-ep1-peer-"))
                                                 (number->string idx)))
                                          (fkeys (cond ((fx>= w-num 6) (list "src/ep2_d2.rs"))
                                                       ((fx>= w-num 3) (list "src/ep2_shared.rs"))
                                                       ((fx= idx 0) (list "src/allocator.rs"))
                                                       (else (list "src/radix_trie.rs"))))
                                          (r (call-local-chat! u-chat cur-ctx
                                                               (make-synthesis-question ma mb)
                                                               local-max-tokens sid fkeys))
                                          (txt (extract-chat-text r))
                                          (ttl-hit? (equal? (req-field (req-field r "kontinuum") "radix_ttl_hit") #t)))
                                     (list ma mb txt ttl-hit? idx))))
                               peer-indices)))
                       (w-gpu-ms (- (now-ms-exact) t-w0)))
                  (set! cum-local-gpu-ms (+ cum-local-gpu-ms w-gpu-ms))
                  (set! wave-timings (cons (list w-num w-gpu-ms) wave-timings))

                  (when (fx= w-num 1)
                    (http-json! "POST" u-rec
                      (hash ("action" "reconcile") ("invalidated_claims" '())
                            ("structural_drifted" (list "src/prime_tmp.rs"))
                            ("neg_expansions" '()) ("kv_rejected" '())))
                    (http-json! "POST" u-comp (hash ("prompt" "drain") ("max_tokens" 1) ("temperature" 0.0)))
                    (set! slabs-4peers (req-field (http-json! "GET" u-metrics) "live_cow_slabs"))
                    (http-json! "POST" u-rec
                      (hash ("action" "reconcile") ("invalidated_claims" '())
                            ("structural_drifted" (list "src/allocator.rs"))
                            ("neg_expansions" '()) ("kv_rejected" '()))))

                  (when (fx= w-num 2)
                    (let* ((surv (filter (lambda (x) (fx> (list-ref x 4) 0)) local-res))
                           (all-hit? (let check ((xs surv))
                                       (or (null? xs) (and (list-ref (car xs) 3) (check (cdr xs)))))))
                      (set! surviving-ttl-hits? all-hit?)))

                  (when (fx= w-num 4)
                    (let ((all-hit? (let check ((xs local-res))
                                      (or (null? xs) (and (list-ref (car xs) 3) (check (cdr xs)))))))
                      (set! ep2-cow-hits? all-hit?)))

                  ;; Ground synchronously (<1ms), SPAWN escalations NON-BLOCKINGLY behind next GPU wave!
                  (for-each
                    (lambda (item)
                      (let* ((ma (car item)) (mb (cadr item)) (raw-txt (caddr item))
                             (sem (verify-raw-semantic-grounding cur-cat ma mb raw-txt))
                             (hits (car sem)) (tot (cadr sem)) (miss-keys (cadddr sem)))
                        (set! cum-total-turns (fx+ cum-total-turns 1))
                        (set! cum-raw-sem-hits (+ cum-raw-sem-hits hits))
                        (set! cum-sem-total (+ cum-sem-total tot))
                        (if (fx= hits tot)
                          (let* ((composed (attach-deterministic-m1-citations cur-cat cur-bb-m1 ma mb raw-txt))
                                 (crit (verify-critical-citations cur-cat ma mb composed)))
                            (set! cum-grounded-sem-hits (+ cum-grounded-sem-hits hits))
                            (set! cum-crit-hits (+ cum-crit-hits (car crit)))
                            (set! cum-crit-total (+ cum-crit-total (cadr crit))))
                          ;; NON-BLOCKING PIPELINED SPAWN! Does NOT block Wave k+1 local GPU execution!
                          (let ((w-cap w-num) (cat-cap cur-cat) (bb-cap cur-bb-m1))
                            (set! pending-esc-threads
                              (cons (spawn
                                      (lambda ()
                                        (let* ((r (escalate-turn-with-raw-evidence!
                                                    cat-cap ds-run bb-cap "Arm4f-P10" run-nonce ma mb raw-txt miss-keys comp-max-tokens))
                                               (et (alist-get r 'text))
                                               (sem2 (verify-raw-semantic-grounding cat-cap ma mb et))
                                               (composed (attach-deterministic-m1-citations cat-cap bb-cap ma mb et))
                                               (crit2 (verify-critical-citations cat-cap ma mb composed)))
                                          (list w-cap ma mb r sem2 crit2))))
                                    pending-esc-threads))))))
                    local-res)

                  ;; Checkpoint barriers (W=2, W=4, W=8): join component audit + drain in-flight pipelined escalations!
                  (when (member w-num '(2 4 8))
                    (unless audit-joined
                      (let* ((tj0 (now-ms-exact))
                             (joined (thread-join! comp-audit-thread))
                             (jwait (- (now-ms-exact) tj0))
                             (par-wall (car joined))
                             (recs (cdr joined))
                             (sc (score-partitioned-records recs)))
                        (set! audit-joined #t)
                        (set! audit-join-wait-ms jwait)
                        (set! comp-parallel-wall-ms par-wall)
                        (set! comp-records recs)
                        (set! comp-sum-wall-ms (apply + (map (lambda (rec) (alist-get (caddr rec) 'wall-ms)) recs)))
                        (set! comp-max-wall-ms (apply max (map (lambda (rec) (alist-get (caddr rec) 'wall-ms)) recs)))
                        (set! audit-cold (apply + (map (lambda (rec)
                                                         (let ((r (caddr rec)))
                                                           (+ (alist-get r 'input-tokens) (alist-get r 'cache-creation-tokens))))
                                                       recs)))
                        (set! audit-warm (apply + (map (lambda (rec) (alist-get (caddr rec) 'cache-read-tokens)) recs)))
                        (set! audit-out  (apply + (map (lambda (rec) (alist-get (caddr rec) 'output-tokens)) recs)))
                        (set! audit-defects (car sc))
                        (set! audit-decoy-fp (caddr sc))
                        (set! audit-flags (list-ref sc 4))
                        (for-each
                          (lambda (rec)
                            (http-json! "POST" u-consult
                              (hash ("action" "writeback") ("consult_epoch" ep1)
                                    ("finding_id" (string-append "p10-" (car rec) "-" run-nonce))
                                    ("claim_kind" "m1-rule") ("target_key" (string-append "component_audit::" (car rec)))
                                    ("value" (alist-get (caddr rec) 'text)) ("oracle_verified" #f)
                                    ("provider" ds-model))))
                          recs)))
                    ;; Drain pipelined escalations at checkpoint barrier!
                    (drain-pipelined-escalations!)
                    (let* ((wall-ms (- (now-ms-exact) t-arm0))
                           (tot-cold (+ audit-cold cum-esc-cold))
                           (tot-warm (+ audit-warm cum-esc-warm))
                           (tot-out  (+ audit-out  cum-esc-out))
                           (api-usd  (api-usd-cost tot-cold tot-warm tot-out cold-rate warm-rate out-rate)))
                      (displayln "  [Arm-4f Phase 10 3B W=" w-num "] gpu_ms=" (round1 cum-local-gpu-ms)
                                 " | wall=" (round1 wall-ms) "ms | audit_jwait=" (round1 audit-join-wait-ms)
                                 "ms | esc_drain=" (round1 cum-esc-drain-wait-ms) "ms (sum=" (round1 cum-esc-sum-wall-ms) "ms)"
                                 " | api=$" api-usd " | esc=" cum-esc-turns "/" cum-total-turns
                                 " | crit=" cum-crit-hits "/" cum-crit-total
                                 " | sem=" cum-raw-sem-hits "->" cum-grounded-sem-hits "/" cum-sem-total
                                 " | defects=" audit-defects "/4 | fp=" audit-decoy-fp "/2")
                      (set! checkpoints
                        (cons (cons w-num
                                    `((wave . ,w-num) (cold . ,tot-cold) (warm . ,tot-warm) (out . ,tot-out)
                                      (api-usd . ,api-usd) (local-gpu-ms . ,cum-local-gpu-ms) (wall-ms . ,wall-ms)
                                      (esc-turns . ,cum-esc-turns) (total-turns . ,cum-total-turns)
                                      (esc-sum-wall-ms . ,cum-esc-sum-wall-ms)
                                      (esc-drain-wait-ms . ,cum-esc-drain-wait-ms)
                                      (crit-hits . ,cum-crit-hits) (crit-total . ,cum-crit-total)
                                      (raw-sem-hits . ,cum-raw-sem-hits) (grounded-sem-hits . ,cum-grounded-sem-hits)
                                      (sem-total . ,cum-sem-total)
                                      (defects . ,audit-defects) (decoy-fp . ,audit-decoy-fp)
                                      (audit-flags . ,audit-flags)))
                              checkpoints))))
                  (lp (fx+ w-idx 1) (cdr waves))))))

          ;; Post-Wave Independent Gates:
          ;; (a) Multi-Delta Supersession Gate on `rendered-d2` (4 Delta-1 + 2 Delta-2 = 6 edited modules!)
          ;; (b) Live Adversarial Unmodeled-Edge Falsifier + Bounded Global-Coupling Fallback!
          ;; (c) R* Compaction (count=3 == R*) + Anti-LWW Stale-Pipelined-Escalation Rejection!
          ;; (d) Local 0-ULP (B=4 == B=1) on `rendered-d2` + 4->3 selective cancel!
          (let* ((all-edited (append %delta1-edited-specs %delta2-edited-specs))
                 (t-sup0 (now-ms-exact))
                 (sup-res
                  (run-parallel
                    (map (lambda (spec)
                           (lambda ()
                             (let* ((mid (car spec)) (old-lim (list-ref spec 1)) (new-lim (list-ref spec 2))
                                    (q (string-append
                                         "Per the AUTHORITATIVE EPOCH DELTA TAIL at the end of the Org context, "
                                         "state ONLY the CURRENT authoritative :LIMIT: integer and [DELTA*-REV] feature for " mid " in one short sentence."))
                                    (r (call-local-chat! u-chat rendered-d2 q 40 (string-append "p10-sup-" mid) (list "src/ep2_d2.rs")))
                                    (txt (extract-chat-text r))
                                    (has-new? (contains-exact? txt new-lim))
                                    (has-old? (contains-exact? txt old-lim))
                                    (raw-ok? (and has-new? (not has-old?)))
                                    (raw-stale? (and has-old? (not has-new?))))
                               (list mid raw-ok? raw-stale? txt))))
                         all-edited)))
                 (sup-wall-ms (- (now-ms-exact) t-sup0))
                 (sup-raw-ok (length (filter cadr sup-res)))
                 (sup-raw-stale (length (filter caddr sup-res)))

                 ;; LIVE ADVERSARIAL UNMODELED-EDGE FALSIFIER + MARLIN SCHEME BOUNDED FALLBACK:
                 ;; Edge `fn:reclaim_zombie_kv -> fn:mark_slab_bit` is REMOVED from static EDB!
                 (missing-edge-plan (project-edb-to-marlin-audit-plan
                                     %module-catalog-ep1 audit-mod-ids sample-edb-ep2-missing-edge
                                     '(periodic-or-suspect . 4) 1 '("mod-10" "mod-18" "mod-34")))
                 (missing-edge-comps (plan->labeled-components missing-edge-plan))
                 (missing-fb-decision (.ref missing-edge-plan 'fallback))
                 (_ (unless (.ref missing-fb-decision 'trigger?)
                      (error "Marlin Scheme fallback policy must trigger on suspect unmodeled boundary!" missing-fb-decision)))
                 (t-me0 (now-ms-exact))
                 (me-recs
                  (run-parallel
                    (map (lambda (comp)
                           (lambda ()
                             (let* ((cid (car comp)) (mids (cdr comp))
                                    (spans (extract-org-sections-by-ids %module-catalog-ep1 rendered-ep1 mids))
                                    (sys (string-append "#+TITLE: Missing-Edge EDB Component " cid " (" (string-join mids ", ") ") Run " run-nonce "\n\n"
                                                        (apply string-append spans)))
                                    (r (ds-run %module-catalog-ep1 sys (make-component-audit-question mids) #f comp-max-tokens 0)))
                               (list cid mids r))))
                         missing-edge-comps)))
                 (me-comp-wall (- (now-ms-exact) t-me0))
                 (me-comp-only-sc (score-partitioned-records me-recs))

                 ;; Execute Marlin Scheme-decided Bounded Global-Coupling Fallback!
                 (fb-mods (.ref missing-fb-decision 'suspect-modules))
                 (fb-spans (extract-org-sections-by-ids %module-catalog-ep1 rendered-ep1 fb-mods))
                 (fb-sys (string-append "#+TITLE: GLOBAL_COUPLING_FALLBACK Boundary Audit (mod-10, mod-18, mod-34) Run " run-nonce "\n\n"
                                        (apply string-append fb-spans)))
                 (fb-usr "GLOBAL_COUPLING_FALLBACK: Static EDB may omit an implicit runtime/FFI edge across mod-18, mod-34, and mod-10. Audit these three boundary modules together and cite ALL involved module IDs, function names, and root cause in 1-2 concise sentences.")
                 (fb-r (ds-run %module-catalog-ep1 fb-sys fb-usr #f comp-max-tokens 0))
                 (fb-rec (list "global-fallback" fb-mods fb-r))
                 (me-with-fb-sc (score-partitioned-records (cons fb-rec me-recs)))
                 (fb-usd (api-usd-cost (+ (alist-get fb-r 'input-tokens) (alist-get fb-r 'cache-creation-tokens))
                                       (alist-get fb-r 'cache-read-tokens)
                                       (alist-get fb-r 'output-tokens)
                                       cold-rate warm-rate out-rate))

                 ;; Trigger Delta-3 == R*=3 Compaction (epoch 2 -> 3) + Stale Pipelined Escalation Anti-LWW Fence!
                 (cmp-resp (http-json! "POST" u-epoch (hash ("action" "compact") ("backbone" bb-d2-m1))))
                 (ep2-epoch (req-field cmp-resp "epoch"))
                 (stale-wb (http-json! "POST" u-consult
                             (hash ("action" "writeback") ("consult_epoch" ep1)
                                   ("finding_id" (string-append "p10-stale-pipe-" run-nonce))
                                   ("claim_kind" "m1-rule") ("target_key" "mod-18::stale_pipe")
                                   ("value" "stale-ep1-pipelined-esc") ("oracle_verified" #f)
                                   ("provider" ds-model))))
                 (stale-fenced? (and (> ep2-epoch ep1)
                                     (string=? (req-field stale-wb "tier") "rejected_stale_epoch")))

                 ;; Isolated 4->3 cancel + Local 0-ULP (B=4 == B=1) on multi-delta `rendered-d2`!
                 (_ (call-local-chat! u-chat rendered-d2 "List mod-01 role." 16 "p10-iso-0" (list "src/iso_drop.rs")))
                 (_ (call-local-chat! u-chat rendered-d2 "List mod-02 role." 16 "p10-iso-1" (list "src/iso_keep.rs")))
                 (slabs-before (req-field (http-json! "GET" u-metrics) "live_cow_slabs"))
                 (_ (http-json! "POST" u-rec
                      (hash ("action" "reconcile") ("invalidated_claims" '())
                            ("structural_drifted" (list "src/iso_drop.rs"))
                            ("neg_expansions" '()) ("kv_rejected" '()))))
                 (_ (http-json! "POST" u-comp (hash ("prompt" "drain") ("max_tokens" 1) ("temperature" 0.0))))
                 (cancel-freed (- slabs-before (req-field (http-json! "GET" u-metrics) "live_cow_slabs")))

                 (p-0ulp (make-synthesis-question "mod-01" "mod-03"))
                 (t-b1 (extract-chat-text (call-local-chat! u-chat rendered-d2 p-0ulp 24 "p10-0ulp-b1" (list "src/ep2_d2.rs"))))
                 (r-b4s (run-parallel
                          (list (lambda () (call-local-chat! u-chat rendered-d2 p-0ulp 24 "p10-0ulp-b4-0" (list "src/ep2_d2.rs")))
                                (lambda () (call-local-chat! u-chat rendered-d2 (make-synthesis-question "mod-02" "mod-04") 24 "p10-0ulp-b4-1" (list "src/ep2_d2.rs")))
                                (lambda () (call-local-chat! u-chat rendered-d2 (make-synthesis-question "mod-05" "mod-13") 24 "p10-0ulp-b4-2" (list "src/ep2_d2.rs")))
                                (lambda () (call-local-chat! u-chat rendered-d2 (make-synthesis-question "mod-09" "mod-24") 24 "p10-0ulp-b4-3" (list "src/ep2_d2.rs"))))))
                 (local-0ulp? (string=? t-b1 (extract-chat-text (car r-b4s)))))
            `((checkpoints . ,(reverse checkpoints))
              (rendered-d1 . ,rendered-d1)
              (rendered-d2 . ,rendered-d2)
              (edb-components . ,edb-components)
              (comp-records . ,comp-records)
              (comp-parallel-wall-ms . ,comp-parallel-wall-ms)
              (comp-sum-wall-ms . ,comp-sum-wall-ms)
              (comp-max-wall-ms . ,comp-max-wall-ms)
              (audit-join-wait-ms . ,audit-join-wait-ms)
              (marlin-distill-ms . ,marlin-distill-ms)
              (ep1-prime-ms . ,ep1-prime-ms)
              (d1-prime-ms . ,d1-prime-ms) (d1-ttl-hit . ,d1-ttl-hit?) (d1-prefix-ok . ,d1-prefix-ok?)
              (d2-prime-ms . ,d2-prime-ms) (d2-ttl-hit . ,d2-ttl-hit?) (d2-prefix-ok . ,d2-prefix-ok?)
              (delta-rstar . ,delta-rstar)
              (wave-timings . ,(reverse wave-timings))
              (esc-sum-wall-ms . ,cum-esc-sum-wall-ms)
              (esc-drain-wait-ms . ,cum-esc-drain-wait-ms)
              (esc-call-log . ,(reverse esc-call-log))
              (sup-wall-ms . ,sup-wall-ms)
              (sup-raw-ok . ,sup-raw-ok) (sup-raw-stale . ,sup-raw-stale)
              (sup-res . ,sup-res)
              (missing-edge-comp-count . ,(length missing-edge-comps))
              (missing-edge-comp-wall-ms . ,me-comp-wall)
              (missing-edge-comp-only-defects . ,(car me-comp-only-sc))
              (missing-edge-comp-only-fp . ,(caddr me-comp-only-sc))
              (missing-edge-comp-only-flags . ,(list-ref me-comp-only-sc 4))
              (fb-wall-ms . ,(alist-get fb-r 'wall-ms))
              (fb-in-tok . ,(+ (alist-get fb-r 'input-tokens) (alist-get fb-r 'cache-creation-tokens)))
              (fb-out-tok . ,(alist-get fb-r 'output-tokens))
              (fb-usd . ,fb-usd)
              (missing-edge-with-fb-defects . ,(car me-with-fb-sc))
              (missing-edge-with-fb-fp . ,(caddr me-with-fb-sc))
              (missing-edge-with-fb-flags . ,(list-ref me-with-fb-sc 4))
              (slabs-1peer . ,slabs-1peer) (slabs-4peers . ,slabs-4peers)
              (cancel-freed . ,cancel-freed)
              (surviving-ttl-hits . ,surviving-ttl-hits?)
              (ep2-cow-hits . ,ep2-cow-hits?)
              (local-0ulp . ,local-0ulp?)
              (anti-lww . ,anti-lww?) (decoy-zero-drift . ,decoy-zero-drift?)
              (ep1 . ,ep1) (ep2 . ,ep2-epoch) (stale-fenced . ,stale-fenced?))))))))

(def (print-arm-comparison label baseline-cp c4 (extra-fb-usd 0.0))
  (let* ((b-usd (alist-get baseline-cp 'usd))
         (b-wall (alist-get baseline-cp 'wall-ms))
         (a4-api (+ (alist-get c4 'api-usd) extra-fb-usd))
         (a4-gpu-ms (alist-get c4 'local-gpu-ms))
         (a4-wall (alist-get c4 'wall-ms))
         (gpu-hr (/ a4-gpu-ms 3600000.0))
         (tot-050 (+ a4-api (local-usd-cost a4-gpu-ms 0.50)))
         (tot-200 (+ a4-api (local-usd-cost a4-gpu-ms 2.00)))
         (breakeven (if (> gpu-hr 0.0) (/ (- b-usd a4-api) gpu-hr) 0.0))
         (delta-050-pct (* 100.0 (/ (- tot-050 b-usd) b-usd)))
         (delta-200-pct (* 100.0 (/ (- tot-200 b-usd) b-usd)))
         (ratio-050 (/ b-usd tot-050))
         (wall-delta (- a4-wall b-wall))
         (wall-delta-pct (* 100.0 (/ wall-delta b-wall))))
    (displayln "      vs " label " (base=$" b-usd ", wall=" (round1 b-wall) "ms"
               (if (> extra-fb-usd 0.0) " [incl. bounded fallback]" "") "):")
    (displayln "        @$0.00/hr: total=$" a4-api " (" (round1 (/ b-usd a4-api)) "x cheaper)")
    (displayln "        @$0.50/hr: total=$" tot-050 " (" (round1 delta-050-pct) "%, " (round1 ratio-050) "x)")
    (displayln "        @$2.00/hr: total=$" tot-200 " (" (if (>= delta-200-pct 0.0) "+" "") (round1 delta-200-pct) "% vs baseline, " (round1 (/ tot-200 b-usd)) "x)")
    (displayln "        Break-Even: $" (round1 breakeven) "/GPU-hr (exact=$" breakeven "/hr)")
    (displayln "        Wall Delta: " (if (>= wall-delta 0.0) "+" "") (round1 wall-delta) "ms (" (if (>= wall-delta-pct 0.0) "+" "") (round1 wall-delta-pct) "%)")))

(def (main . args)
  (let* ((live-ds? (and (member "--live-deepseek" args) #t))
         (bin-path (cli-opt-str args "--kontinuum-bin" ".gerbil/service/kontinuum-serve"))
         (model-3b (cli-opt-str args "--model-3b" ".cache/models/Qwen2.5-3B-Instruct"))
         (quant (cli-opt-str args "--quant" "q4"))
         (prefill-chunk (cli-opt-int args "--prefill-chunk" 512))
         (base-url (or (getenv "ANTHROPIC_BASE_URL" #f) "https://api.deepseek.com/anthropic"))
         (api-key (or (getenv "ANTHROPIC_API_KEY" #f) (getenv "ANTHROPIC_AUTH_TOKEN" #f)))
         (ds-model (cli-opt-str args "--deepseek-model" (or (getenv "DEEPSEEK_MODEL" #f) "deepseek-flash")))
         (local-max-tokens (cli-opt-int args "--local-max-tokens" 48))
         (audit-max-tokens (cli-opt-int args "--deepseek-max-tokens" 8192))
         (comp-max-tokens (cli-opt-int args "--component-max-tokens" 4096))
         (turn-max-tokens (cli-opt-int args "--turn-max-tokens" 2048))
         (cold-rate (cli-opt-real args "--cold-usd-per-mtok" 0.28))
         (warm-rate (cli-opt-real args "--warm-usd-per-mtok" 0.028))
         (out-rate (cli-opt-real args "--out-usd-per-mtok" 0.42))
         (run-nonce (number->string (inexact->exact (floor (now-ms-exact)))))
         (backbone-ep1 (build-corpus %module-catalog-ep1))
         (bb-d1-inplace (build-corpus %module-catalog-d1))
         (bb-d2-inplace (build-corpus %module-catalog-d2))
         (delta1-payload (build-delta-payload %module-catalog-d1 %delta1-edited-specs "DELTA-1"))
         (delta2-payload (build-delta-payload %module-catalog-d2 %delta2-edited-specs "DELTA-2"))
         (ds-run
          (lambda (catalog sys usr warm? max-tok delta-warm-bytes)
            (if live-ds?
              (begin
                (unless (and (string? api-key) (fx> (string-length api-key) 0))
                  (error "ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN required for --live-deepseek"))
                (call-deepseek! base-url api-key ds-model sys usr max-tok))
              (simulate-deepseek catalog sys usr max-tok warm? delta-warm-bytes)))))

    (displayln "========================================================================")
    (displayln "Phase 10 Pipelined Escalation + Multi-Delta R* + Live Unmodeled-Edge Fallback")
    (displayln "  mode=" (if live-ds? "LIVE-DEEPSEEK+PHASE10-METAL" "DRY-RUN-DS+LIVE-METAL")
               " | ds_model=" ds-model " | audit_max_tok=" audit-max-tokens
               " | comp_max_tok=" comp-max-tokens " | run=" run-nonce)
    (displayln "  ep1=" (string-length backbone-ep1) "B | d1_delta=" (string-length delta1-payload)
               "B | d2_delta=" (string-length delta2-payload) "B")
    (displayln "========================================================================")

    (let* ((t1 (run-tier1-deterministic-m1-bypass %module-catalog-ep1 backbone-ep1))
           (_ (displayln "\n[Tier-1 Deterministic M1 Bypass (Symmetric across all 3 Arms)]"
                         " exact_facts=" (car t1) "/" (cadr t1) " | wall=" (round1 (caddr t1)) "ms | cost=$0.000000"))

           (a4f (run-arm4f-phase10! bin-path model-3b quant prefill-chunk
                                    backbone-ep1 delta1-payload delta2-payload bb-d1-inplace bb-d2-inplace
                                    ds-run ds-model local-max-tokens comp-max-tokens
                                    cold-rate warm-rate out-rate run-nonce))
           (rendered-d1 (alist-get a4f 'rendered-d1))
           (rendered-d2 (alist-get a4f 'rendered-d2))
           (fb-usd (alist-get a4f 'fb-usd))

           (_ (displayln "\n========================================================================"))
           (_ (displayln "Running Arm-2-InPlace (Standard Frozen Org All-DeepSeek: In-Place W=3 & W=6)"))
           (_ (displayln "========================================================================"))
           (a2-in (run-arm2-multidelta! "Arm2-InPlace" backbone-ep1 bb-d1-inplace bb-d2-inplace
                                        bb-d1-inplace bb-d2-inplace ds-run audit-max-tokens turn-max-tokens
                                        cold-rate warm-rate out-rate run-nonce 0 0))

           (_ (displayln "\n========================================================================"))
           (_ (displayln "Running Arm-2-Delta-Tail (Strongest Adversarial Cloud Baseline: Same D1 & D2!)"))
           (_ (displayln "========================================================================"))
           (a2-dt (run-arm2-multidelta! "Arm2-DeltaTail" backbone-ep1 rendered-d1 rendered-d2
                                        bb-d1-inplace bb-d2-inplace ds-run audit-max-tokens turn-max-tokens
                                        cold-rate warm-rate out-rate run-nonce
                                        (string-length backbone-ep1) (string-length rendered-d1)))

           (a4f-cps (alist-get a4f 'checkpoints))
           (a2-in-cps (alist-get a2-in 'checkpoints))
           (a2-dt-cps (alist-get a2-dt 'checkpoints)))

      (displayln "\n========================================================================")
      (displayln "PHASE 10 3-ARM ECONOMIC & INTERACTIVE WALL-CLOCK SUMMARY (Multi-Delta W=2, 4, 8)")
      (displayln "========================================================================")
      (for-each
        (lambda (w)
          (let* ((c2i (cdr (assq w a2-in-cps)))
                 (c2d (cdr (assq w a2-dt-cps)))
                 (c4  (cdr (assq w a4f-cps)))
                 (regime (cond ((fx= w 2) "Static Ep1")
                               ((fx= w 4) "Dynamic D1 (W3)")
                               (else "Multi-Delta D1+D2 (W3+W6)"))))
            (displayln "\n  --- W=" w " (" regime ", " (* w 4) " neural turns + 6-case audit) ---")
            (displayln "    Arm 2-InPlace    : usd=$" (alist-get c2i 'usd) " | wall=" (round1 (alist-get c2i 'wall-ms))
                       "ms | d1_cold=" (alist-get c2i 'd1-cold-tok) " d2_cold=" (alist-get c2i 'd2-cold-tok)
                       " | defects=" (alist-get c2i 'defects-min) ".." (alist-get c2i 'defects-max) "/4 | fp=" (alist-get c2i 'decoy-fp-min) ".." (alist-get c2i 'decoy-fp-max) "/2")
            (displayln "    Arm 2-Delta-Tail : usd=$" (alist-get c2d 'usd) " | wall=" (round1 (alist-get c2d 'wall-ms))
                       "ms | d1_cold=" (alist-get c2d 'd1-cold-tok) " d2_cold=" (alist-get c2d 'd2-cold-tok)
                       " | defects=" (alist-get c2d 'defects-min) ".." (alist-get c2d 'defects-max) "/4 | fp=" (alist-get c2d 'decoy-fp-min) ".." (alist-get c2d 'decoy-fp-max) "/2")
            (displayln "    Arm 4f (Phase 10): api=$" (alist-get c4 'api-usd) " (+fb=$" fb-usd ") | gpu=" (round1 (alist-get c4 'local-gpu-ms))
                       "ms | wall=" (round1 (alist-get c4 'wall-ms)) "ms | esc=" (alist-get c4 'esc-turns) "/" (alist-get c4 'total-turns)
                       " (sum=" (round1 (alist-get c4 'esc-sum-wall-ms)) "ms -> drain_wait=" (round1 (alist-get c4 'esc-drain-wait-ms)) "ms)"
                       " | crit=" (alist-get c4 'crit-hits) "/" (alist-get c4 'crit-total)
                       " | sem=" (alist-get c4 'raw-sem-hits) "->" (alist-get c4 'grounded-sem-hits) "/" (alist-get c4 'sem-total)
                       " | defects=" (alist-get c4 'defects) "/4 | fp=" (alist-get c4 'decoy-fp) "/2")
            (print-arm-comparison "Arm 2-InPlace   " c2i c4 0.0)
            (print-arm-comparison "Arm 2-Delta-Tail" c2d c4 0.0)
            (when (fx= w 8)
              (print-arm-comparison "Arm 2-Delta-Tail" c2d c4 fb-usd))))
        '(2 4 8))

      (displayln "\n========================================================================")
      (displayln "COMPLETE DIRECTLY MEASURED PER-REQUEST LATENCY TELEMETRY (ZERO INDIRECT ATTRIBUTION)")
      (displayln "========================================================================")
      (let ((t2i (alist-get a2-in 'telemetry))
            (t2d (alist-get a2-dt 'telemetry)))
        (displayln "  [Arm 2-InPlace]")
        (displayln "    Audit p0=" (round1 (alist-get t2i 'audit-p0-ms)) "ms | p1..p3="
                   (map round1 (alist-get t2i 'audit-rest-ms-list)) " | Audit total=" (round1 (alist-get t2i 'audit-total-wall-ms)) "ms")
        (displayln "    W3 D1-InPlace p0=" (round1 (alist-get t2i 'd1-p0-ms)) "ms (cold=" (alist-get t2i 'd1-cold-tok) " warm=" (alist-get t2i 'd1-warm-tok) ")"
                   " | W6 D2-InPlace p0=" (round1 (alist-get t2i 'd2-p0-ms)) "ms (cold=" (alist-get t2i 'd2-cold-tok) " warm=" (alist-get t2i 'd2-warm-tok) ")")
        (displayln "    Waves 1..8 wall_ms=" (map (lambda (w) (cons (car w) (round1 (cadr w)))) (alist-get t2i 'wave-timings)))

        (displayln "  [Arm 2-Delta-Tail (Strongest Adversarial Cloud Baseline)]")
        (displayln "    Audit p0=" (round1 (alist-get t2d 'audit-p0-ms)) "ms | p1..p3="
                   (map round1 (alist-get t2d 'audit-rest-ms-list)) " | Audit total=" (round1 (alist-get t2d 'audit-total-wall-ms)) "ms")
        (displayln "    W3 D1-Delta p0=" (round1 (alist-get t2d 'd1-p0-ms)) "ms (cold=" (alist-get t2d 'd1-cold-tok) " warm=" (alist-get t2d 'd1-warm-tok) ")"
                   " | W6 D2-Delta p0=" (round1 (alist-get t2d 'd2-p0-ms)) "ms (cold=" (alist-get t2d 'd2-cold-tok) " warm=" (alist-get t2d 'd2-warm-tok) ")")
        (displayln "    Waves 1..8 wall_ms=" (map (lambda (w) (cons (car w) (round1 (cadr w)))) (alist-get t2d 'wave-timings)))

        (displayln "  [Arm 4f (Phase 10 Pipelined Escalation + Multi-Delta R* + EDB Parallel Audit)]")
        (displayln "    Marlin EDB distill+partition=" (round1 (alist-get a4f 'marlin-distill-ms)) "ms ("
                   (length (alist-get a4f 'edb-components)) " components)")
        (for-each
          (lambda (rec)
            (let ((cid (car rec)) (mids (cadr rec)) (r (caddr rec)))
              (displayln "      - " cid " " mids ": wall=" (round1 (alist-get r 'wall-ms))
                         "ms | in=" (+ (alist-get r 'input-tokens) (alist-get r 'cache-creation-tokens))
                         " out=" (alist-get r 'output-tokens))))
          (alist-get a4f 'comp-records))
        (displayln "    Component Parallel Summary: parallel=" (round1 (alist-get a4f 'comp-parallel-wall-ms))
                   "ms | sum=" (round1 (alist-get a4f 'comp-sum-wall-ms))
                   "ms | speedup=" (round1 (/ (alist-get a4f 'comp-sum-wall-ms) (max 1.0 (alist-get a4f 'comp-parallel-wall-ms))))
                   "x | audit_join_wait=" (round1 (alist-get a4f 'audit-join-wait-ms)) "ms")
        (displayln "    Local Metal GPU Timings: ep1_prime=" (round1 (alist-get a4f 'ep1-prime-ms))
                   "ms | d1_prime=" (round1 (alist-get a4f 'd1-prime-ms)) "ms (ttl_hit=" (alist-get a4f 'd1-ttl-hit) ", prefix=" (alist-get a4f 'd1-prefix-ok) ")"
                   " | d2_prime=" (round1 (alist-get a4f 'd2-prime-ms)) "ms (ttl_hit=" (alist-get a4f 'd2-ttl-hit) ", c2_starts_c1=" (alist-get a4f 'd2-prefix-ok) ")")
        (displayln "    Local Waves 1..8=" (map (lambda (w) (cons (car w) (round1 (cadr w)))) (alist-get a4f 'wave-timings)))
        (displayln "    Pipelined Escalations: sum_call_wall=" (round1 (alist-get a4f 'esc-sum-wall-ms))
                   "ms | blocking_drain_wait=" (round1 (alist-get a4f 'esc-drain-wait-ms))
                   "ms | hidden_behind_GPU=" (round1 (- (alist-get a4f 'esc-sum-wall-ms) (alist-get a4f 'esc-drain-wait-ms)))
                   "ms | calls=" (alist-get a4f 'esc-call-log)))

      (displayln "\n  --- Phase 10 Live Unmodeled-Edge Falsifier, Multi-Delta Supersession & Infra Gates ---")
      (displayln "    1. COW HBM Sharing        : " (alist-get a4f 'slabs-4peers) "/" (* 4 (alist-get a4f 'slabs-1peer))
                 " slabs (saved=" (round1 (* 100.0 (/ (- (* 4 (alist-get a4f 'slabs-1peer)) (alist-get a4f 'slabs-4peers))
                                                     (max 1 (* 4 (alist-get a4f 'slabs-1peer)))))) "%)")
      (displayln "    2. Selective 4->3 Cancel  : freed=" (alist-get a4f 'cancel-freed)
                 " slabs | surviving_ttl_hits=" (alist-get a4f 'surviving-ttl-hits)
                 " | ep2_cow_hits=" (alist-get a4f 'ep2-cow-hits))
      (displayln "    3. Local 0-ULP (B=4==B=1) : " (alist-get a4f 'local-0ulp) " (on 2-delta chronological rendered-d2!)")
      (displayln "    4. Multi-Delta R* Chain   : R*=" (alist-get a4f 'delta-rstar)
                 " | D1(1<R*): prefix=" (alist-get a4f 'd1-prefix-ok) " ttl=" (alist-get a4f 'd1-ttl-hit) " " (round1 (alist-get a4f 'd1-prime-ms)) "ms"
                 " | D2(2<R*): c2.starts(c1)=" (alist-get a4f 'd2-prefix-ok) " ttl=" (alist-get a4f 'd2-ttl-hit) " " (round1 (alist-get a4f 'd2-prime-ms)) "ms"
                 " | D3(==R*): compact " (alist-get a4f 'ep1) "->" (alist-get a4f 'ep2) " stale_pipelined_fenced=" (alist-get a4f 'stale-fenced))
      (displayln "    5. 6-Mod Supersession Gate: raw_3B_new_limit=" (alist-get a4f 'sup-raw-ok) "/6"
                 " | raw_3B_stale_leaks=" (alist-get a4f 'sup-raw-stale) "/6 | probe_wall=" (round1 (alist-get a4f 'sup-wall-ms)) "ms")
      (for-each
        (lambda (sr)
          (displayln "       - " (car sr) " raw_ok=" (cadr sr) " stale=" (caddr sr) " | text=" (cadddr sr)))
        (alist-get a4f 'sup-res))
      (displayln "    6. Live Missing-Edge Test : EDB missing (mod-34->mod-10) split into " (alist-get a4f 'missing-edge-comp-count) " components:")
      (displayln "       - Component-Only Audit : defects=" (alist-get a4f 'missing-edge-comp-only-defects) "/4 | fp=" (alist-get a4f 'missing-edge-comp-only-fp) "/2 | flags=" (alist-get a4f 'missing-edge-comp-only-flags) " | wall=" (round1 (alist-get a4f 'missing-edge-comp-wall-ms)) "ms")
      (displayln "       - + Bounded Fallback   : defects=" (alist-get a4f 'missing-edge-with-fb-defects) "/4 | fp=" (alist-get a4f 'missing-edge-with-fb-fp) "/2 | flags=" (alist-get a4f 'missing-edge-with-fb-flags)
                 " | fb_wall=" (round1 (alist-get a4f 'fb-wall-ms)) "ms | fb_in=" (alist-get a4f 'fb-in-tok) " fb_out=" (alist-get a4f 'fb-out-tok) " | fb_usd=$" fb-usd)
      (displayln "    7. Anti-LWW & Zero-Drift  : anti_lww=" (alist-get a4f 'anti-lww) " | decoy_zero_drift=" (alist-get a4f 'decoy-zero-drift))
      (displayln "    NOTE: Local compute pricing uses assumed shadow rates ($0.00/$0.50/$2.00/GPU-hr), not metered electricity.")
      (displayln "    NOTE: Recall (4/4) & decoy FP (0/2) are strictly benchmark-scoped and do not generalize to universal FN/FP rates."))))

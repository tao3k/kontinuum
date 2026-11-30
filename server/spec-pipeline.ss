;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0006 Step C & ADR-0008 Serving Pipeline Modules:
;;;   1. P4 Multi-Core Zero-Bubble True-SMP Post-Step Worker over lock-free
;;;      Vyukov `:std/sync/channel` (Quint Spec #7 `invSmpFifoTokenOrder`,
;;;      Lean Theorem 28 `smp_zero_bubble_pipeline_order_conservation`).
;;;   2. Graph-Guided 0-ULP COW Speculative Decode Step (`kont_spec_propose_ngram`
;;;      + `kont_engine_spec_verify_step`, Lean Theorems 18 & 26).
;;;   3. Hierarchical Multi-Stratum C4 Prefix-Tree Token Boundary Extractor
;;;      (ADR-0008 Model 1 & Lean Theorems 24--25).
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :std/sync/channel
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/plan-repair
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/kv-tiering)

(export opt-hash-table?
        spec-phase-ctrl
        spec-phase-ctrl-eff-w
        spec-phase-ctrl-eff-w-set!
        spec-phase-ctrl-hit-streak
        spec-phase-ctrl-hit-streak-set!
        spec-phase-ctrl-had-throttle?
        spec-phase-ctrl-had-throttle?-set!
        spec-phase-ctrl-reentry-accepts
        spec-phase-ctrl-reentry-accepts-set!
        spec-phase-ctrl-phase-switches
        spec-phase-ctrl-phase-switches-set!
        spec-phase-ctrl-t1-ewma-ms
        spec-phase-ctrl-t1-ewma-ms-set!
        spec-phase-ctrl-tw-ewma-ms
        spec-phase-ctrl-tw-ewma-ms-set!
        get-or-init-spec-ctrl!
        structural-trigger-piece?
        hard-json-anchor-piece?
        build-history-s32
        get-req-history-s32!
        fnv64-chain
        parse-spec-options
        build-gen-req
        build-kont-response-meta
        start-smp-post-worker!
        smp-post-emit-token!
        smp-post-emit-done!
        sweep-expired-sessions!
        admit-req!
        extract-stratum-prefix-entries
        ensure-lineage-pool!
        clear-lineage-pool!
        lineage-pool-metrics
        req-lineage-key
        maybe-publish-stream-chunk!
        publish-req-trajectory!
        publish-recent-verified-slice!
        run-speculative-decode-step!)

(def (opt-hash-table? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

;; Phase E2 State-Version & Task-Phase Cost-Model Speculation Controller State.
;; Stored per-request outside `serve-types.ss` for O(1) lookup and exact cleanup.
(defstruct spec-phase-ctrl
  ((eff-w           :- :fixnum)
   (hit-streak      :- :fixnum)
   (had-throttle?   :- :boolean)
   (reentry-accepts :- :fixnum)
   (phase-switches  :- :fixnum)
   (t1-ewma-ms      :- :flonum)
   (tw-ewma-ms      :- :flonum))
  final: #t)

(def *spec-ctrl-mu* (make-mutex 'spec-phase-ctrl))
(def *spec-ctrl-tbl* (make-hash-table))

;; Phase H2 O(1) Bigram-Indexed Lineage-Shared Speculative Trajectory Pool
;; (Quint Spec #12 `lineage_trajectory_speculator.qnt` & Lean Thms 43-44).
(def *lineage-pool* #f)
(def *no-lineage-draft-mu* (make-mutex 'no-lineage-draft))
(def *no-lineage-draft-tbl* (make-hash-table))

;; Phase I2 O(1) incremental cached token history buffer per request (eliminates O(plen) copy/step!).
(defstruct req-hist-buf
  ((buf :- :s32vector)
   (len :- :fixnum)
   (cap :- :fixnum))
  final: #t)

(def *req-hist-mu* (make-mutex 'req-hist-buf))
(def *req-hist-tbl* (make-hash-table))

(def (cleanup-req-hist! (rid : :string))
  => :void
  (mutex-lock! *req-hist-mu*)
  (hash-remove! *req-hist-tbl* rid)
  (mutex-unlock! *req-hist-mu*)
  (void))

(def (get-req-history-s32! (req : gen-req))
  (using (r req :- gen-req)
    (let* ((plen (vector-length r.pvec))
           (glen (length r.gen-ids))
           (tot (fx+ plen glen)))
      (mutex-lock! *req-hist-mu*)
      (let ((hb (hash-get *req-hist-tbl* r.id)))
        (mutex-unlock! *req-hist-mu*)
        (if (and hb
                 (not r.contract)
                 (using (h hb :- req-hist-buf)
                   (and (fx<= tot h.cap) (fx>= tot h.len))))
          (using (h hb :- req-hist-buf)
            (let ((delta (fx- tot h.len)))
              (when (fx> delta 0)
                (let fill ((xs r.gen-ids :- :list) (idx (fx- tot 1) :- :fixnum) (rem delta :- :fixnum))
                  (when (and (pair? xs) (fx> rem 0))
                    (s32vector-set! h.buf idx (car xs))
                    (fill (cdr xs) (fx- idx 1) (fx- rem 1))))
                (set! h.len tot)))
            (values h.buf tot))
          (let* ((cap (fxmax (fx+ plen r.max-tokens 32) (fx+ tot 32)))
                 (buf (make-s32vector cap 0)))
            (let lp1 ((i 0 :- :fixnum))
              (when (fx< i plen)
                (s32vector-set! buf i (vector-ref r.pvec i))
                (lp1 (fx+ i 1))))
            (let lp2 ((xs r.gen-ids :- :list) (idx (fx- tot 1) :- :fixnum))
              (when (pair? xs)
                (s32vector-set! buf idx (car xs))
                (lp2 (cdr xs) (fx- idx 1))))
            (let ((fresh (make-req-hist-buf buf tot cap)))
              (mutex-lock! *req-hist-mu*)
              (hash-put! *req-hist-tbl* r.id fresh)
              (mutex-unlock! *req-hist-mu*))
            (values buf tot)))))))

(def *pool-pub-cursor-tbl* (make-hash-table))
(def *pool-stream-chunks*  (make-atomic-fxbox 0))
(def +stream-pub-stride+   4)

(def (ensure-lineage-pool!)
  (unless *lineage-pool*
    (set! *lineage-pool* (c-kont-lineage-pool-create 32 4096)))
  *lineage-pool*)

(def (clear-lineage-pool!)
  => :void
  (set! *pool-pub-cursor-tbl* (make-hash-table))
  (when *lineage-pool*
    (c-kont-lineage-pool-clear-all *lineage-pool*))
  (void))

(def (lineage-pool-metrics)
  (let ((p *lineage-pool*))
    (hash ("hits" (if p (c-kont-lineage-pool-hits p) 0))
          ("appends" (if p (c-kont-lineage-pool-appends p) 0))
          ("active_lineages" (if p (c-kont-lineage-pool-active-lineages p) 0))
          ("stream_chunks" (atomic-fxbox-ref *pool-stream-chunks* (memory-order acquire))))))

(def (mark-disable-lineage-draft! (rid : :string))
  => :void
  (mutex-lock! *no-lineage-draft-mu*)
  (hash-put! *no-lineage-draft-tbl* rid #t)
  (mutex-unlock! *no-lineage-draft-mu*)
  (void))

(def (lineage-draft-disabled? (rid : :string))
  => :boolean
  (mutex-lock! *no-lineage-draft-mu*)
  (let ((v (if (hash-get *no-lineage-draft-tbl* rid) #t #f)))
    (mutex-unlock! *no-lineage-draft-mu*)
    v))

(def (cleanup-lineage-draft-flag! (rid : :string))
  => :void
  (mutex-lock! *no-lineage-draft-mu*)
  (hash-remove! *no-lineage-draft-tbl* rid)
  (mutex-unlock! *no-lineage-draft-mu*)
  (void))

;; Phase K1 (Lean Thm 53 & Quint Spec #15): salt lineage key with `ProducerDigest`
;; key so distinct producers / epochs never alias inside `lineage_pool.c`.
(def (salt-lineage-key-with-producer (base-key : :integer) (prod-key : :string))
  => :integer
  (let ((n (string-length prod-key)))
    (let lp ((i 0 :- :fixnum) (h (bitwise-and base-key #xffffffffffffffff)))
      (if (fx>= i n)
        (if (> h 0) h 1)
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref prod-key i)))
                            1099511628211)
                         #xffffffffffffffff))))))

(def (req-lineage-key (req : gen-req))
  => :integer
  (using (r req :- gen-req)
    (cond
     ((or r.disable-sharing? (lineage-draft-disabled? r.id)) 0)
     ((> r.spine-hash 0)
      (salt-lineage-key-with-producer r.spine-hash r.producer-key))
     (else 0))))

;; Phase K1 (Lean Thm 52 & Quint Spec #15): cursor-tracked verified-only streaming
;; publication across M0..M3 with exact 1-token bigram seam overlap `[max(0, c-1), step)`.
(def (maybe-publish-stream-chunk! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids))
        (let* ((cur-step r.decode-step)
               (prev-pub (:- (or (hash-get *pool-pub-cursor-tbl* r.id) 0) :fixnum)))
          (when (fx>= (fx- cur-step prev-pub) +stream-pub-stride+)
            (let* ((start (if (fx> prev-pub 0) (fx- prev-pub 1) 0))
                   (n (fx- cur-step start)))
              (when (fx>= n 2)
                (let ((buf (make-s32vector n 0)))
                  (let fill ((xs r.gen-ids :- :list) (idx (fx- n 1) :- :fixnum))
                    (when (and (pair? xs) (fx>= idx 0))
                      (s32vector-set! buf idx (car xs))
                      (fill (cdr xs) (fx- idx 1))))
                  (c-kont-lineage-pool-append-s32 (ensure-lineage-pool!) lkey buf n 1)
                  (hash-put! *pool-pub-cursor-tbl* r.id cur-step)
                  (atomic-fxbox-fetch-add! *pool-stream-chunks* 1 (memory-order relaxed)))))))))
    (void)))

(def (publish-req-trajectory! (req : gen-req) (ordered-ids : :list) (reason : :symbol))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req))
          (prev-pub (:- (or (hash-get *pool-pub-cursor-tbl* r.id) 0) :fixnum)))
      (hash-remove! *pool-pub-cursor-tbl* r.id)
      (cleanup-lineage-draft-flag! r.id)
      (cleanup-req-hist! r.id)
      (when (and (> lkey 0)
                 (not r.contract)
                 (not (memq reason '(cancelled timeout oom)))
                 (pair? ordered-ids))
        (let* ((n-tot (length ordered-ids))
               (start (if (fx> prev-pub 0) (fx- prev-pub 1) 0))
               (rem (fx- n-tot start)))
          (when (and (fx> n-tot prev-pub)
                     (or (fx>= rem 2) (and (fx= prev-pub 0) (fx>= rem 1))))
            (let* ((tail (let drop ((xs ordered-ids :- :list) (k start :- :fixnum))
                           => :list
                           (if (or (null? xs) (fx<= k 0)) xs (drop (cdr xs) (fx- k 1)))))
                   (buf (make-s32vector rem 0)))
              (let lp ((xs tail :- :list) (i 0 :- :fixnum))
                (when (and (pair? xs) (fx< i rem))
                  (s32vector-set! buf i (car xs))
                  (lp (cdr xs) (fx+ i 1))))
              (c-kont-lineage-pool-append-s32 (ensure-lineage-pool!) lkey buf rem 1))))))
    (void)))

(def (publish-recent-verified-slice! (req : gen-req) (max-k : :fixnum))
  => :void
  (using (r req :- gen-req)
    (let ((lkey (req-lineage-key req)))
      (when (and (> lkey 0) (not r.contract) (pair? r.gen-ids) (fx> max-k 1))
        (let* ((take-rev
                (let lp ((xs r.gen-ids :- :list) (k max-k :- :fixnum) (acc '() :- :list))
                  => :list
                  (if (or (null? xs) (fx<= k 0))
                    acc
                    (lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))
               (n (length take-rev)))
          (when (fx>= n 2)
            (let ((buf (make-s32vector n 0)))
              (let fill ((xs take-rev :- :list) (i 0 :- :fixnum))
                (when (pair? xs)
                  (s32vector-set! buf i (car xs))
                  (fill (cdr xs) (fx+ i 1))))
              (c-kont-lineage-pool-append-s32 (ensure-lineage-pool!) lkey buf n 1))))))
    (void)))

(def (get-or-init-spec-ctrl! (rid : :string) (init-w : :fixnum))
  => spec-phase-ctrl
  (mutex-lock! *spec-ctrl-mu*)
  (let ((existing (hash-get *spec-ctrl-tbl* rid)))
    (if existing
      (begin
        (mutex-unlock! *spec-ctrl-mu*)
        existing)
      (let ((created (make-spec-phase-ctrl (fxmax 2 (fxmin 6 init-w)) 0 #f 0 0 0.0 0.0)))
        (hash-put! *spec-ctrl-tbl* rid created)
        (mutex-unlock! *spec-ctrl-mu*)
        created))))

(def (take-spec-ctrl! (rid : :string))
  => (Maybe spec-phase-ctrl)
  (mutex-lock! *spec-ctrl-mu*)
  (let ((existing (hash-get *spec-ctrl-tbl* rid)))
    (when existing
      (hash-remove! *spec-ctrl-tbl* rid))
    (mutex-unlock! *spec-ctrl-mu*)
    existing))

(def (structural-trigger-piece? (piece : :string))
  => :boolean
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (if (fx>= i n)
        #f
        (let ((ch (string-ref piece i)))
          (if (or (char=? ch #\{) (char=? ch #\}) (char=? ch #\")
                  (char=? ch #\:) (char=? ch #\,) (char=? ch #\[)
                  (char=? ch #\]) (char=? ch #\=) (char=? ch #\newline)
                  (char=? ch #\#))
            #t
            (lp (fx+ i 1))))))))

(def (hard-json-anchor-piece? (piece : :string))
  => :boolean
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (if (fx>= i n)
        #f
        (let ((ch (string-ref piece i)))
          (if (or (char=? ch #\{) (char=? ch #\") (char=? ch #\:))
            #t
            (lp (fx+ i 1))))))))

;; Unsigned 64-bit FNV-1a chain mix across emitted per-token raw FP32 logit digests.
(def (fnv64-chain (acc : :integer) (val : :integer))
  => :integer
  (bitwise-and (* (bitwise-xor acc val) 1099511628211) #xffffffffffffffff))

;; Extracts Step D / Phase G request options:
;;   (values spec-w spec-branches adaptive-cutoff verify-logits? disable-sharing?)
;; `spec-w`: 0..6 fixed window, -1 => Phase G "auto" mode selector, -2 => "ridge_cap".
(def (parse-spec-options (obj :~ hash-table?) (req-id :? :string))
  (when (and req-id (eq? (json-get obj "disable_lineage_draft") #t))
    (mark-disable-lineage-draft! req-id))
  (let* ((em-raw (json-get obj "execution_mode"))
         (sw-raw (or (json-get obj "speculative_w") (json-get obj "speculative_k")))
         (spec-w (cond
                  ((and (string? em-raw) (string=? em-raw "auto")) -1)
                  ((and (string? em-raw) (string=? em-raw "ridge_cap")) -2)
                  ((and (string? sw-raw) (string=? sw-raw "auto")) -1)
                  ((and (real? sw-raw) (> sw-raw 0)) (fxmin 15 (inexact->exact (floor sw-raw))))
                  (else 0)))
         (sb-raw (json-get obj "speculative_branches"))
         (spec-b (if (and (real? sb-raw) (> sb-raw 1)) (fxmin 4 (inexact->exact (floor sb-raw))) 1))
         (ac-raw (json-get obj "adaptive_cutoff_milli"))
         (ad-flag (eq? (json-get obj "adaptive_spec") #t))
         (adaptive-cut (cond
                        ((and (real? ac-raw) (> ac-raw 0)) (inexact->exact (floor ac-raw)))
                        (ad-flag 1350)
                        (else 0)))
         (verify-logits? (eq? (json-get obj "verify_logits_hash") #t))
         (disable-sharing? (eq? (json-get obj "disable_sharing") #t)))
    (values spec-w spec-b adaptive-cut verify-logits? disable-sharing?)))

(def (build-kont-response-meta (info : :list) (plen : :fixnum)
                               (c4-receipt :~ opt-hash-table?)
                               (sse-flush-ms : :flonum))
  (let* ((ttl-hit? (cdr (assq 'ttl-hit? info)))
         (ttl-cached (cdr (assq 'ttl-cached info)))
         (dram-rest-pair (assq 'dram-restored? info))
         (dram-rest? (and dram-rest-pair (eq? (cdr dram-rest-pair) #t)))
         (dram-ms-pair (assq 'dram-restore-ms info))
         (dram-ms (if (and dram-ms-pair (real? (cdr dram-ms-pair))) (cdr dram-ms-pair) 0.0))
         (global-spine-hit? (cdr (assq 'global-spine-hit? info)))
         (spec-w (cdr (assq 'spec-w info)))
         (spec-b (cdr (assq 'spec-branches info)))
         (ad-cut (cdr (assq 'adaptive-cutoff info)))
         (spec-drafted (cdr (assq 'spec-drafted info)))
         (spec-accepted (cdr (assq 'spec-accepted info)))
         (spec-passes (cdr (assq 'spec-passes info)))
         (spec-tree-hits (cdr (assq 'spec-tree-hits info)))
         (spec-throttled (cdr (assq 'spec-throttled info)))
         (propose-us (cdr (assq 'spec-propose-us info)))
         (propose-calls (cdr (assq 'spec-propose-calls info)))
         (verify-logits? (cdr (assq 'verify-logits? info)))
         (logits-chain (cdr (assq 'logits-chain info)))
         (n-gen (cdr (assq 'n-gen info)))
         (prod-pair (assq 'producer-key info))
         (producer-key (and prod-pair (string? (cdr prod-pair)) (cdr prod-pair)))
         (receipt-obj (cdr (assq 'receipt-obj info)))
         (ht (hash ("decoding_mode" "greedy")
                   ("radix_ttl_hit" ttl-hit?)
                   ("radix_ttl_cached_tokens" ttl-cached)
                   ("dram_restored" dram-rest?)
                   ("dram_restore_ms" dram-ms)
                   ("global_spine_hit" global-spine-hit?)
                   ("batch_invariant_0ulp" #t)
                   ("producer_key" (or producer-key "1:0:1:16"))
                   ("timeline"
                    (hash ("queue_wait_ms" (cdr (assq 'queue-wait-ms info)))
                          ("prefill_ms" (cdr (assq 'prefill-ms info)))
                          ("decode_ms" (cdr (assq 'decode-ms info)))
                          ("pin_ms" (cdr (assq 'pin-ms info)))
                          ("propose_ms" (/ propose-us 1000.0))
                          ("spec_verify_ms" (cdr (assq 'spec-verify-ms info)))
                          ("gpu_active_ms" (cdr (assq 'gpu-active-ms info)))
                          ("gpu_active_union_ms" (cdr (assq 'gpu-union-ms info)))
                          ("gpu_idle_gap_ms" (cdr (assq 'gpu-gap-ms info)))
                          ("gpu_cmds" (cdr (assq 'gpu-cmds info)))
                          ("cpu_sched_ms" (cdr (assq 'cpu-sched-ms info)))
                          ("sse_flush_ms" sse-flush-ms)
                          ("peak_cow_slabs" (cdr (assq 'peak-slabs info))))))))
    (when verify-logits?
      (hash-put! ht "logits_chain_fnv64" (number->string logits-chain 16)))
    (let* ((rid-pair (assq 'req-id info))
           (ctrl (and rid-pair (string? (cdr rid-pair)) (take-spec-ctrl! (cdr rid-pair)))))
      (when (not (fx= spec-w 0))
        (let* ((mean-toks (if (fx> spec-passes 0)
                            (/ (exact->inexact n-gen) (exact->inexact spec-passes))
                            0.0))
               (avg-prop-us (if (fx> propose-calls 0)
                              (/ propose-us (exact->inexact propose-calls))
                              0.0))
               (reentries (if ctrl (using (c ctrl :- spec-phase-ctrl) c.reentry-accepts) 0))
               (pswitches (if ctrl (using (c ctrl :- spec-phase-ctrl) c.phase-switches) 0))
               (final-w (if ctrl (using (c ctrl :- spec-phase-ctrl) c.eff-w) spec-w))
               (t1-ms (if ctrl (using (c ctrl :- spec-phase-ctrl) c.t1-ewma-ms) 0.0))
               (tw-ms (if ctrl (using (c ctrl :- spec-phase-ctrl) c.tw-ewma-ms) 0.0)))
          (hash-put! ht "speculative"
                     (hash ("w" spec-w)
                           ("final_eff_w" final-w)
                           ("branches" spec-b)
                           ("adaptive_cutoff_milli" ad-cut)
                           ("drafted_tokens" spec-drafted)
                           ("accepted_tokens" spec-accepted)
                           ("rejected_steps" (cdr (assq 'spec-rejects info)))
                           ("verify_passes" spec-passes)
                           ("mean_tokens_per_pass" mean-toks)
                           ("tree_branch_hits" spec-tree-hits)
                           ("throttled_steps" spec-throttled)
                           ("reentry_accepts" reentries)
                           ("phase_switches" pswitches)
                           ("t1_ewma_ms" t1-ms)
                           ("tw_ewma_ms" tw-ms)
                           ("propose_avg_us" avg-prop-us))))))
    (when receipt-obj
      (hash-put! ht "plan_verification" receipt-obj))
    (when c4-receipt
      (hash-put! c4-receipt "prompt_tokens" plen)
      (hash-put! c4-receipt "prefix_hit_tokens" ttl-cached)
      (hash-put! c4-receipt "global_spine_hit" global-spine-hit?)
      (hash-put! c4-receipt "prefill_tokens_computed" (fxmax 1 (fx- plen ttl-cached)))
      (hash-put! c4-receipt "prefill_tokens_saved" ttl-cached)
      (hash-put! ht "c4_graph_kv" c4-receipt))
    ht))

;; ============================================================================
;; 1. P4 True-SMP Zero-Bubble Post-Step Async Worker (`:std/sync/channel`)
;; ============================================================================

(def (start-smp-post-worker! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((ch (make-channel 4096)))
      (set! s.post-chan ch)
      (spawn
        (lambda ()
          (let loop ()
            (let ((msg (channel-get ch)))
              (when (vector? msg)
                (let ((tag (vector-ref msg 0))
                      (req (vector-ref msg 1))
                      (arg (vector-ref msg 2)))
                  (cond
                   ((eq? tag 'token)
                    ;; Lock-free stateless detokenize runs on dedicated SMP worker core
                    ;; concurrently while GPU executes the next batch!
                    (let ((piece (c-kont-tok-decode-piece s.tok arg)))
                      (req-push-event! req (cons 'token piece))))
                   ((eq? tag 'done)
                    ;; Strict FIFO barrier guarantees all preceding tokens deliver before done.
                    (req-push-event! req (cons 'done arg))))))
              (loop)))))
      (void))))

(def (smp-post-emit-token! (st : server-state) (req : gen-req) (tok-id : :fixnum))
  => :void
  (using (s st :- server-state)
    (if (Channel? s.post-chan)
      (channel-put s.post-chan (vector 'token req tok-id))
      (req-push-event! req (cons 'token (c-kont-tok-decode-piece s.tok tok-id))))
    (void)))

(def (smp-post-emit-done! (st : server-state) (req : gen-req) (payload : :list))
  => :void
  (using (s st :- server-state)
    (if (Channel? s.post-chan)
      (channel-put s.post-chan (vector 'done req payload))
      (req-push-event! req (cons 'done payload)))
    (void)))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (let ((now (now-ms))
          (tbl s.session-seqs)
          (to-del '()))
      (hash-for-each
        (lambda (sid (entry :- pinned-session))
          (when (or force-all? (>= now entry.expire-ms))
            (set! to-del (cons (cons sid entry) to-del))))
        tbl)
      (for-each
        (lambda (pair)
          (release-pinned-entry! s (cdr pair) #t)
          (hash-remove! tbl (car pair)))
        to-del)
      (sweep-global-spines! s now force-all?)
      (when force-all?
        (clear-lineage-pool!))
      (when (and (or force-all?
                     (and (fx= (hash-length s.session-seqs) 0)
                          (fx= (hash-length s.spine-seqs) 0)))
                 (fx= (c-kont-arena-dram-live-blocks s.arena) 0)
                 (fx> (c-kont-arena-dram-pool-alloc-blocks s.arena) 0))
        (c-kont-arena-trim-dram-pool s.arena))
      (c-kont-radix-evict-lru s.radix (if force-all? (+ now 86400000) now) 256)
      (void))))

(def (admit-req! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((t-admit (now-s))
           (V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (sharing? (not r.disable-sharing?))
           (reused (and sharing? r.session-id (hash-get s.session-seqs r.session-id)))
           (g-spine (and sharing? (lookup-longest-shared-prefix s r now))))
      (set! r.queue-wait-ms (max 0.0 (* (- t-admit r.t-enqueue-s) 1000.0)))
      (set! r.gpu-active-base (c-kont-engine-gpu-active-ms-total s.engine))
      (set! r.gpu-union-base (c-kont-engine-gpu-union-active-ms-total s.engine))
      (set! r.gpu-gap-base (c-kont-engine-gpu-gap-ms-total s.engine))
      (set! r.gpu-cmds-base (c-kont-engine-gpu-cmd-count s.engine))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (c-kont-bitset-create V)))
          (c-kont-bitset-set-all bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let* ((lcp-sess
              (if (and reused
                       (using (ps reused :- pinned-session)
                         (and (< now ps.expire-ms)
                              (string=? ps.producer-key r.producer-key)
                              (or ps.offload
                                  (and ps.seq (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0))))))
                (using (ps reused :- pinned-session) (shared-prefix-len ps.pvec r.pvec))
                0))
             (lcp-glob
              (if (and g-spine
                       (using (gp g-spine :- pinned-session)
                         (and (< now gp.expire-ms)
                              (or gp.seq gp.offload)
                              (string=? gp.producer-key r.producer-key))))
                (using (gp g-spine :- pinned-session) (shared-prefix-len gp.pvec r.pvec))
                0))
             (use-glob? (and (fx> lcp-glob 0) (fx> lcp-glob lcp-sess)))
             (best-lcp (if use-glob? lcp-glob lcp-sess))
             (best-ps (if use-glob? g-spine reused)))
        (if (fx> best-lcp 0)
          (using (ps best-ps :- pinned-session)
            (let-values (((ready? from-dram? rest-ms)
                          (restore-pinned-entry-to-hbm! s ps (not use-glob?) max-blks now)))
              (if (and ready? ps.seq)
                (let* ((start-pos (if (fx= best-lcp r.plen) (fxmax 0 (fx- best-lcp 1)) best-lcp))
                       (tpb s.tokens-per-block)
                       (keep-blks (fxquotient (fx+ start-pos (fx- tpb 1)) tpb)))
                  (set! r.ttl-hit? #t)
                  (set! r.ttl-cached start-pos)
                  (set! r.dram-restored? from-dram?)
                  (set! r.dram-restore-ms rest-ms)
                  (set! r.global-spine-hit? use-glob?)
                  (set! r.seq (c-kont-seq-fork-prefix ps.seq keep-blks))
                  (set! r.prefill-pos start-pos)
                  (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                  (when use-glob?
                    (atomic-fxbox-fetch-add! s.global-spine-hits 1 (memory-order relaxed))))
                (begin
                  (set! r.seq (c-kont-seq-create s.arena max-blks))
                  (set! r.prefill-pos 0)))))
          (begin
            (set! r.seq (c-kont-seq-create s.arena max-blks))
            (set! r.prefill-pos 0)))
        (bind-contract-watch-facts! s r)))))

;; ============================================================================
;; 2. Hierarchical C4 Stratum Prefix-Tree Boundary Tokenizer (ADR-0008 Model 1)
;; ============================================================================

(def (extract-stratum-prefix-entries (tok : :foreign)
                                     (prompt-str : :string)
                                     (c4-receipt :~ opt-hash-table?))
  => :list
  (if (not c4-receipt)
    '()
    (let ((raw (json-get c4-receipt "stratum_prefixes"))
          (plen-chars (string-length prompt-str)))
      (if (not (list? raw))
        '()
        (let lp ((xs raw) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((entry (car xs)))
              (if (hash-table? entry)
                (let ((ph (json-get entry "hash"))
                      (cl (json-get entry "char_len")))
                  (if (and (integer? ph) (> ph 0) (fixnum? cl) (fx> cl 0) (fx<= cl plen-chars))
                    (let ((tlen (vector-length (encode-to-vector tok (substring prompt-str 0 cl)))))
                      (lp (cdr xs)
                          (if (fx> tlen 0) (cons (cons ph tlen) acc) acc)))
                    (lp (cdr xs) acc)))
                (lp (cdr xs) acc)))))))))

;; ============================================================================
;; 3. Graph-Guided 0-ULP COW Speculative Decode Step (Lean Thms 18 & 26)
;; ============================================================================

(def (build-history-s32 (pvec : :vector) (gen-ids-rev : :list))
  (let* ((plen (vector-length pvec))
         (glen (length gen-ids-rev))
         (tot (fx+ plen glen))
         (buf (make-s32vector tot 0)))
    (let lp1 ((i 0 :- :fixnum))
      (when (fx< i plen)
        (s32vector-set! buf i (vector-ref pvec i))
        (lp1 (fx+ i 1))))
    ;; Fill generated tokens directly in reverse (zero `(reverse gen-ids-rev)` list alloc).
    (let lp2 ((xs gen-ids-rev :- :list) (idx (fx- tot 1) :- :fixnum))
      (when (pair? xs)
        (s32vector-set! buf idx (car xs))
        (lp2 (cdr xs) (fx- idx 1))))
    (values buf tot)))

;; Executes one Graph-Guided 0-ULP Multi-Branch COW Speculative Tree verification
;; pass for `req` (supporting active 152k GPU bitset masking, Lean Theorem 33
;; adaptive break-even cutoff, and optional per-token raw FP32 logits FNV64 hashing).
;; Returns `'continue`, `'stop`, `'length`, or `'oom`.
(def (run-speculative-decode-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((t-cpu0 (now-s))
           (cur-pos (fx+ r.plen r.decode-step -1))
           (rem-room (fx- s.max-seq-len cur-pos 1))
           (rem-gen (fx- r.max-tokens r.decode-step 1))
           (rem-cap (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))
           (adaptive-on? (fx> r.adaptive-cutoff 0))
           (ctrl (and adaptive-on? (get-or-init-spec-ctrl! r.id r.speculative-w)))
           (last-piece (if adaptive-on? (c-kont-tok-decode-piece s.tok r.last-tok) ""))
           (struct-trig? (and adaptive-on? (structural-trigger-piece? last-piece)))
           (json-anchor? (and adaptive-on? (hard-json-anchor-piece? last-piece))))
      (cond
       ((req-cancelled-now? r) 'cancelled)
       ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
       ((or (fx>= cur-pos s.max-seq-len) (not r.seq)) 'length)
       (else
        ;; Phase E2 Rule A: Instant structural re-entry on hard JSON anchors (`{`, `"`, `:`)
        ;; once at least one normal-decode fallback step (`had-throttle?`) has occurred.
        (when (and ctrl (fx> r.spec-cooldown 0) json-anchor?)
          (using (c ctrl :- spec-phase-ctrl)
            (when c.had-throttle?
              (set! r.spec-cooldown 0)
              (set! c.eff-w 4)
              (set! c.phase-switches (fx+ c.phase-switches 1)))))
        (let* ((throttled? (and adaptive-on? (fx> r.spec-cooldown 0)))
               (target-w (if ctrl
                           (using (c ctrl :- spec-phase-ctrl) c.eff-w)
                           r.speculative-w))
               (max-w (fxmin (fxmin target-w 15) rem-cap))
               (max-b (fxmax 1 (fxmin 4 r.spec-branches)))
               (stride (fxmax 1 max-w))
               (btoks (make-s32vector (fx* max-b stride) 0))
               (blens (make-u32vector max-b 0))
               (out-acc (make-s32vector (fx+ stride 2) 0))
               (win-box (make-s32vector 1 -1))
               (out-hashes (make-u64vector (fx+ stride 2) 0))
               ;; Keep `min-ngram = 2` so 2-token JSON schema transitions stay active.
               (min-ngram 2)
               (num-b
                (cond
                 ((or (fx<= max-w 0) throttled?)
                  (when throttled?
                    (set! r.spec-cooldown (fx- r.spec-cooldown 1))
                    (set! r.spec-throttled (fx+ r.spec-throttled 1))
                    (atomic-fxbox-fetch-add! s.spec-throttled-t 1 (memory-order relaxed))
                    (when ctrl
                      (using (c ctrl :- spec-phase-ctrl)
                        (set! c.had-throttle? #t))))
                  0)
                 (else
                  (let* ((t-p0 (now-s))
                         (lkey (req-lineage-key req)))
                    (let-values (((hist hlen) (get-req-history-s32! req)))
                      (let* ((nb (if (> lkey 0)
                                   (c-kont-lineage-pool-propose-tree-s32
                                     (ensure-lineage-pool!) lkey hist hlen max-w min-ngram max-b btoks blens)
                                   (c-kont-spec-propose-tree-s32
                                     hist hlen max-w min-ngram max-b btoks blens)))
                             (prop-us (* (- (now-s) t-p0) 1000000.0)))
                        (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                        (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                        nb))))))
               (total-drafted
                (let sum-lp ((b 0 :- :fixnum) (acc-d 0 :- :fixnum))
                  => :fixnum
                  (if (fx>= b num-b) acc-d
                    (sum-lp (fx+ b 1) (fx+ acc-d (u32vector-ref blens b))))))
               (t-gpu0 (now-s))
               (_cpu-pre (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- t-gpu0 t-cpu0) 1000.0))))
               (collect-h (if r.verify-logits? 1 0))
               (acc (if r.bitset
                      (c-kont-engine-spec-tree-verify-masked-s32
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        btoks blens num-b stride r.bitset 1 collect-h
                        out-acc win-box out-hashes)
                      (c-kont-engine-spec-tree-verify-s32
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        btoks blens num-b stride 1 collect-h
                        out-acc win-box out-hashes)))
               (t-gpu1 (now-s))
               (v-ms (* (- t-gpu1 t-gpu0) 1000.0)))
          (set! r.spec-verify-ms (+ r.spec-verify-ms v-ms))
          (set! r.decode-ms (+ r.decode-ms v-ms))
          (cond
           ((fx<= acc 0) 'oom)
           ((req-cancelled-now? r) 'cancelled)
           ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
           (else
            (let* ((t-post0 (now-s))
                   (win-b (s32vector-ref win-box 0))
                   (draft-hits (fxmax 0 (fx- acc 1))))
              (when (and (fx> num-b 0) (fx> total-drafted 0)
                         (fx< draft-hits (u32vector-ref blens (fxmax 0 win-b))))
                (set! r.spec-rejects (fx+ r.spec-rejects 1)))
              (set! r.spec-passes (fx+ r.spec-passes 1))
              (set! r.spec-drafted (fx+ r.spec-drafted total-drafted))
              (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
              (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-drafted-t total-drafted (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed))
              (when (and (fx> num-b 1) (fx> win-b 0))
                (set! r.spec-tree-hits (fx+ r.spec-tree-hits 1))
                (atomic-fxbox-fetch-add! s.spec-tree-hits-t 1 (memory-order relaxed)))
              ;; Phase E2 State-Version / Task-Phase + Measured Cost-Model Controller
              (when ctrl
                (using (c ctrl :- spec-phase-ctrl)
                  (if (fx= num-b 0)
                    (set! c.t1-ewma-ms (if (<= c.t1-ewma-ms 0.0) v-ms (+ (* 0.75 c.t1-ewma-ms) (* 0.25 v-ms))))
                    (begin
                      (set! c.tw-ewma-ms (if (<= c.tw-ewma-ms 0.0) v-ms (+ (* 0.75 c.tw-ewma-ms) (* 0.25 v-ms))))
                      (let ((next-ewma (fxquotient (fx+ (fx* r.spec-ewma-milli 3) (fx* acc 1000)) 4)))
                        (set! r.spec-ewma-milli next-ewma)
                        (if (fx> draft-hits 0)
                          (begin
                            (set! r.spec-miss-streak 0)
                            (set! c.hit-streak (fx+ c.hit-streak 1))
                            (when c.had-throttle?
                              (set! c.reentry-accepts (fx+ c.reentry-accepts 1)))
                            (let ((new-w (cond
                                          ((or (fx>= draft-hits 3)
                                               (and (fx>= c.hit-streak 2) struct-trig?))
                                           6)
                                          ((fx< c.eff-w 4) 4)
                                          (else c.eff-w))))
                              (when (not (fx= new-w c.eff-w))
                                (set! c.eff-w new-w)
                                (set! c.phase-switches (fx+ c.phase-switches 1)))))
                          (begin
                            (set! c.hit-streak 0)
                            (set! r.spec-miss-streak (fx+ r.spec-miss-streak 1))
                            (let ((cost-heavy? (and (> c.t1-ewma-ms 0.0)
                                                    (> c.tw-ewma-ms (* 1.15 c.t1-ewma-ms)))))
                              (cond
                               ((fx= r.spec-miss-streak 1)
                                ;; Smooth hysteresis: high-acceptance schema runs keep `w=4..6`
                                ;; across single field-value edits instead of collapsing to `w=2`.
                                (let ((drop-w (if (fx>= next-ewma 2000) 4 2)))
                                  (when (fx> c.eff-w drop-w)
                                    (set! c.eff-w drop-w)
                                    (set! c.phase-switches (fx+ c.phase-switches 1)))))
                               ((fx= r.spec-miss-streak 2)
                                (set! c.eff-w 2)
                                (when (or cost-heavy? (fx< next-ewma r.adaptive-cutoff) (fx< next-ewma 2200))
                                  (set! r.spec-cooldown 2)
                                  (set! c.phase-switches (fx+ c.phase-switches 1))))
                               (else
                                (set! r.spec-miss-streak 3)
                                (set! r.spec-cooldown 3)
                                (set! c.phase-switches (fx+ c.phase-switches 1))))))))))))
              (let ((res
                     (let commit-loop ((i 0))
                       (if (fx>= i acc)
                         'continue
                         (let ((nt (s32vector-ref out-acc i)))
                           (cond
                            ((fx= nt eos) 'stop)
                            (else
                             (when r.verify-logits?
                               (set! r.logits-chain
                                     (fnv64-chain r.logits-chain (u64vector-ref out-hashes i))))
                             (set! r.gen-ids (cons nt r.gen-ids))
                             (set! r.last-tok nt)
                             (set! r.decode-step (fx+ r.decode-step 1))
                             (when r.stream?
                               (smp-post-emit-token! s r nt))
                             (if (fx>= r.decode-step r.max-tokens)
                               'length
                               (commit-loop (fx+ i 1))))))))))
                (when (eq? res 'continue)
                  (maybe-publish-stream-chunk! r))
                (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- (now-s) t-post0) 1000.0)))
                res))))))))))

(def %ascent-enqueue-seq (make-atomic-fxbox 0))

;; Canonical `gen-req` constructor shared by both direct GPU serving and
;; `causal_context` Tier-1/Tier-2 miss fallback (ensuring C4 spine/stratum KV
;; reuse, Radix-TTL pinning, `ProducerDigest` salting, `ban_substr` bitsets,
;; and `plan_contract` enforcement never diverge across paths).
(def (build-gen-req (st : server-state)
                    (req-id : :string)
                    (prompt-str : :string)
                    (max-toks : :fixnum)
                    (stream? : :boolean)
                    (ban-substr :? :string)
                    (session-id :? :string)
                    (tool-ttl-ms :? :fixnum)
                    (timeout-ms :? :real)
                    (contract :? plan-contract)
                    (c4-receipt :~ opt-hash-table?)
                    (producer-key : :string)
                    (spec-w : :fixnum)
                    (spec-b : :fixnum)
                    (ad-cut : :fixnum)
                    (verify-logits? : :boolean)
                    (disable-sharing? : :boolean)
                    (cdfa #f)
                    (dfa-owned? #f)
                    (stop-seqs '())
                    (sampling #f)
                    (priority-boost 0))
  (using (s st :- server-state)
    (let* ((t-tok0 (now-s))
           (pvec (encode-to-vector s.tok prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
           (s-hash (if (and c4-receipt (integer? (json-get c4-receipt "spine_hash")))
                     (json-get c4-receipt "spine_hash") 0))
           (s-clen (if (and c4-receipt (fixnum? (json-get c4-receipt "spine_char_len")))
                     (json-get c4-receipt "spine_char_len") 0))
           (s-tlen (if (and (> s-hash 0) (fx> s-clen 0) (fx<= s-clen (string-length prompt-str)))
                     (vector-length (encode-to-vector s.tok (substring prompt-str 0 s-clen)))
                     0))
           (p-entries (extract-stratum-prefix-entries s.tok prompt-str c4-receipt))
           (tok-ms (* (- (now-s) t-tok0) 1000.0))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms)))))
           (eseq (atomic-fxbox-fetch-add! %ascent-enqueue-seq 1 (memory-order relaxed)))
           (pboost (if (fixnum? priority-boost) (fxmax -2 (fxmin 2 priority-boost)) 0))
           (dfa-start (if cdfa (c-kont-dfa-start-state cdfa) -1))
           (host-samp? (sampling-params-needs-host-sampler? sampling))
           (req (make-gen-req
                  req-id pvec-safe plen (hash-bytes-fnv1a-salted pvec-safe producer-key) producer-key
                  (fxmax 1 max-toks) ban-substr stop-seqs sampling '() session-id tool-ttl-ms dl eseq pboost stream? contract
                  (make-atomic-fxbox 0)
                  #f #f #f cdfa (and cdfa dfa-owned? #t) dfa-start dfa-start '() 0 0 0 '() #f 0 #f 0.0 s-hash s-tlen p-entries #f
                  (if (or cdfa (pair? stop-seqs) host-samp?) 0 (fxmax -2 spec-w)) (fxmax 1 spec-b) (fxmax 0 ad-cut)
                  verify-logits? disable-sharing?
                  0 0 0 0 0 2000 0 0 0.0 0 14695981039346656037
                  (now-s) 0.0 tok-ms 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
                  #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                  '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
                  (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f)))
      (values req plen))))
